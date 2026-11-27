import AppKit
import CryptoKit
import OSLog
import SwiftUI
import UniformTypeIdentifiers

private final class LyricPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class LyricsController: ObservableObject {
    @Published var message = "Play a track in Spotify or Music to see synced lyrics."
    private let logger = Logger(subsystem: "studio.pulse.desktop", category: "LiveLyrics")
    private func report(_ text: String) {
        if message != text { message = text }
    }
    private var panels: [String:NSPanel] = [:]
    let presentation = LyricPresentation()
    private var lastLook: LyricAppearance?
    private var lookedOnline: Bool?
    private var trackKey: String?
    private var sheet: LyricSheet?
    private var loadID = UUID()
    private let syncedLookup = SyncedLyricsLookup()
    private var lookupTask: URLSessionDataTask?
    private var nextLookupAt = 0.0
    private var syncedCache: [String: LyricSheet] = [:]
    private let fileQueue = DispatchQueue(label: "pulse.lyrics.files", qos: .utility)
    private let library: URL
    init(library: URL? = nil) {
        self.library = library ?? FileManager.default.urls(for: .applicationSupportDirectory,in: .userDomainMask)[0].appendingPathComponent("PULSE/Lyrics")
    }
    private func url(_ id: String) -> URL {
        let hash = SHA256.hash(data: Data(id.utf8)).map { String(format:"%02x",$0) }.joined()
        return library.appendingPathComponent(hash+".lrc")
    }
    func openFile(track: PlayingTrack?) {
        guard let track else { message = "Play a song in a connected player first."; return }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [UTType(filenameExtension:"lrc") ?? .plainText]
        guard picker.runModal() == .OK, let file = picker.url else { return }
        let dest = url(track.id)
        fileQueue.async {
            do {
                let data = try Data(contentsOf: file,options: .mappedIfSafe)
                guard data.count < 2_000_000, let text = String(data: data,encoding:.utf8), !LyricSheet(text).cues.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(),withIntermediateDirectories:true)
                try data.write(to:dest,options:.atomic)
                DispatchQueue.main.async { self.trackKey = nil; self.message = "Timed lyrics imported." }
            } catch { DispatchQueue.main.async { self.message = error.localizedDescription } }
        }
    }
    func stop() {
        for panel in panels.values { panel.close() }
        panels.removeAll()
        lookupTask?.cancel()
        lookupTask = nil
        presentation.update(nil, time: 0)
        lastLook = nil
        trackKey = nil
        lookedOnline = nil
        sheet = nil
        loadID = UUID()
    }

    func tick(_ p: Preferences, track: PlayingTrack?, screens: [NSScreen]) {
        if trackKey != track?.id || lookedOnline != p.lyricOnline {
            lookupTask?.cancel()
            lookupTask = nil
            trackKey = track?.id
            lookedOnline = p.lyricOnline
            sheet = nil
            loadID = UUID()
            if let track {
                loadSheet(for: track, online: p.lyricOnline, token: loadID)
            } else {
                report("Play a track in Spotify or Music to see synced lyrics.")
            }
        }

        guard let track, track.isPlaying, let sheet else {
            render(nil, time: 0, look: p.lyricAppearance, screens: screens)
            return
        }
        let position = track.elapsed(at: ProcessInfo.processInfo.systemUptime) + p.lyricOffset
        render(sheet.displayCue(at: position), time: position, look: p.lyricAppearance, screens: screens)
    }

    private func loadSheet(for track: PlayingTrack, online: Bool, token: UUID) {
        report("Checking for timed lyrics…")
        let path = url(track.id)
        let player = track.source == .music
            ? NSRunningApplication.runningApplications(withBundleIdentifier: track.source.rawValue).first.map {
                PlayerEvents(source: .music, pid: $0.processIdentifier)
            } : nil
        fileQueue.async { [weak self] in
            var loaded = (try? String(contentsOf: path, encoding: .utf8)).map(LyricSheet.init)
            if loaded?.cues.isEmpty == true { loaded = nil }
            if loaded == nil, let embedded = try? player?.embeddedLyrics(for: track) {
                let candidate = LyricSheet(embedded)
                if !candidate.cues.isEmpty { loaded = candidate }
            }
            let resolved = loaded
            DispatchQueue.main.async {
                guard let self, token == self.loadID else { return }
                self.sheet = resolved
                if resolved != nil {
                    self.report("Following timed lyrics from the player clock.")
                } else if online {
                    self.findSyncedLyrics(for: track, token: token)
                } else {
                    self.report("Import a timed LRC file for this track.")
                }
            }
        }
    }

    private func findSyncedLyrics(for track: PlayingTrack, token: UUID) {
        if let cached = syncedCache[track.id] {
            sheet = cached
            report("Following synced lyrics from LRCLIB.")
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= nextLookupAt else {
            DispatchQueue.main.asyncAfter(deadline: .now() + (nextLookupAt - now)) { [weak self] in
                guard let self, self.loadID == token else { return }
                self.findSyncedLyrics(for: track, token: token)
            }
            return
        }
        nextLookupAt = now + 3
        logger.info("Looking up synced lyrics for the reported track")
        lookupTask = syncedLookup.find(title: track.title, artist: track.artist, duration: track.duration) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.loadID == token else { return }
                self.lookupTask = nil
                guard let result else {
                    self.report("No timed match found. Import an LRC file for this track.")
                    self.logger.info("No matching synced lyrics for the reported track")
                    return
                }
                if self.syncedCache.count >= 24 { self.syncedCache.removeAll(keepingCapacity: true) }
                self.syncedCache[track.id] = result
                self.sheet = result
                self.report("Following synced lyrics from LRCLIB.")
                self.logger.info("Matched synced lyrics to the player clock")
            }
        }
    }

    private func render(_ cue: LyricCue?, time: Double, look: LyricAppearance, screens: [NSScreen]) {
        let ids = Set(screens.map(\.pulseID))
        for id in Array(panels.keys) where !ids.contains(id) {
            panels.removeValue(forKey: id)?.close()
        }
        let wasShowing = presentation.isVisible
        presentation.update(cue, time: time)
        guard presentation.isVisible else {
            if wasShowing { panels.values.forEach { $0.orderOut(nil) } }
            return
        }

        for screen in screens {
            let rect = panelFrame(on: screen, look: look)
            let panel = panels[screen.pulseID] ?? makePanel(frame: rect)
            if panel.contentView == nil || lastLook != look || panels[screen.pulseID] == nil {
                panel.contentView = NSHostingView(rootView: PlayingLyrics(presentation: presentation, look: look))
            }
            if panel.frame != rect { panel.setFrame(rect, display: true) }
            if !panel.isVisible {
                panel.orderFrontRegardless()
                logger.info("Synced lyric overlay shown")
            }
            panels[screen.pulseID] = panel
        }
        lastLook = look
    }

    private func panelFrame(on screen: NSScreen, look: LyricAppearance) -> NSRect {
        let area = screen.visibleFrame.insetBy(dx: 24, dy: 18)
        let width = min(area.width, 960)
        let heightFactor = look.effectiveMotion.usesHeadline ? max(4.1, look.headlineSize * 3.5) : 3.25
        let height = min(area.height * 0.48, max(84, ceil(look.size * heightFactor)))
        return NSRect(x: area.midX - width / 2, y: area.minY + 18, width: width, height: height)
    }

    private func makePanel(frame: NSRect) -> LyricPanel {
        let panel = LyricPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.title = "PULSE Live Lyrics"
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        return panel
    }

}
