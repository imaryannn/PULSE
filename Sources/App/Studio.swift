import AppKit
import Combine
import ServiceManagement
import SwiftUI

enum StudioPage: String, CaseIterable, Identifiable {
    case overview = "Overview", tools = "Quick Tools", files = "File Actions"
    case notch = "Music & Notch", glow = "Edge Glow", lyrics = "Live Lyrics", general = "General"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .overview: return "house"
        case .tools: return "square.grid.2x2"
        case .files: return "doc.on.doc"
        case .notch: return "menubar.rectangle"
        case .glow: return "rectangle.inset.filled"
        case .lyrics: return "text.quote"
        case .general: return "gearshape"
        }
    }
}

@MainActor
final class Studio: ObservableObject {
    let audio = AudioEngine()
    let lyrics = LyricsController()
    private var lyricDisplays = [NSScreen]()
    private var lastLyricTick = 0.0
    let music = MusicController()
    let visuals = VisualEffectsController()
    private(set) lazy var notch = NotchController(music: music)
    @Published var prefs = Preferences.read() {
        didSet { prefs.write(); scheduleConfiguration() }
    }
    @Published var page = StudioPage.overview
    @Published var paused = false { didSet { reconcile() } }
    @Published private(set) var screens = NSScreen.screens
    @Published private(set) var signalActive = false
    @Published private(set) var captureStatus = AudioCaptureStatus.stopped
    @Published private(set) var loginStatus = SMAppService.mainApp.status
    @Published var loginFeedback: String?
    @Published private(set) var paletteRevision = 0

    private var subscriptions = Set<AnyCancellable>()
    private var timer: Timer?
    private var timerRate = 0.0
    private var lastActive = 0.0
    private var configurationPending = false
    private var requested = false
    private var sleeping = false
    private var terminating = false
    private var observers = [(NotificationCenter, NSObjectProtocol)]()

    func begin() {
        audio.$status.receive(on: DispatchQueue.main).sink { [weak self] state in
            guard let self, !self.terminating else { return }
            self.captureStatus = state
            self.updateOverlays()
        }.store(in: &subscriptions)
        music.$palette.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.paletteRevision += 1
            self?.updateOverlays()
        }.store(in: &subscriptions)
        observe(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in
            self?.screens = NSScreen.screens
            self?.reconcile()
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observe(workspace, name) { [weak self] in self?.sleeping = true; self?.reconcile() }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observe(workspace, name) { [weak self] in self?.sleeping = false; self?.reconcile() }
        }
        observe(.default, NSApplication.didBecomeActiveNotification) { [weak self] in
            self?.loginStatus = SMAppService.mainApp.status
        }
        // Studio is created before NSApp.run(), when NSScreen can still expose
        // incomplete safe-area data. Refresh after launch so the notch panel
        // starts at the camera area instead of its notchless fallback position.
        screens = NSScreen.screens
        reconcile()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ handler: @escaping @MainActor () -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { handler() }
        }
        observers.append((center, token))
    }
    func finish() {
        terminating = true
        observers.forEach { $0.0.removeObserver($0.1) }
        subscriptions.removeAll()
        setRate(0)
        lyrics.stop()
        notch.stop()
        visuals.stop()
        music.setEnabled(false)
        audio.shutdown()
    }
    private func scheduleConfiguration() {
        guard !configurationPending, !terminating else { return }
        configurationPending = true
        DispatchQueue.main.async { [weak self] in
            self?.configurationPending = false
            self?.reconcile()
        }
    }

    var selectedScreens: [NSScreen] {
        if prefs.display == "all" { return screens }
        return screens.filter { $0.pulseID == prefs.display }
    }

    private var effectsActive: Bool { prefs.enabled && !paused && !sleeping && !selectedScreens.isEmpty }

    private var wantsCapture: Bool {
        effectsActive && prefs.captureRequested && (prefs.notch || prefs.glow)
    }

    private var wantsLyrics: Bool { effectsActive && prefs.lyrics && prefs.metadata }

    private func reconcile() {
        guard !terminating else { return }
        let want = wantsCapture
        audio.sensitivity = Float(prefs.sensitivity)
        if requested != want {
            requested = want
            if want { audio.start() } else { audio.stop() }
        }
        music.setEnabled(wantsLyrics || (want && prefs.metadata && (prefs.notch || prefs.colourSource == .artwork)),
                         responsive: wantsLyrics)
        updateOverlays()
    }

    func configuration() -> VisualConfiguration {
        var c = VisualConfiguration()
        c.glowEnabled = prefs.glow
        c.preset = GlowPreset(rawValue: prefs.preset) ?? .ambient
        c.primaryColor = RGB.jade.native
        c.secondaryColor = RGB.iris.native
        if prefs.colourSource == .artwork, music.palette.count >= 2 {
            c.primaryColor = music.palette[0]
            c.secondaryColor = music.palette[1]
        } else if prefs.colourSource == .custom {
            c.primaryColor = prefs.primary.native
            c.secondaryColor = prefs.secondary.native
        }
        c.thickness = prefs.thickness
        c.brightness = prefs.brightness
        c.softness = prefs.softness
        c.intensity = prefs.intensity
        c.animatedGradient = prefs.animatedGradient
        c.glowMotion = GlowMotion(rawValue: prefs.glowMotion) ?? .aurora
        c.glowSpeed = prefs.glowSpeed
        c.batterySaver = prefs.batterySaver || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        return c
    }
    private func updateOverlays() {
        guard !terminating else { return }
        var listening = false
        if case .listening = captureStatus { listening = wantsCapture }
        lyricDisplays = selectedScreens
        if !wantsLyrics { lyrics.stop() }
        var c = configuration()
        c.glowEnabled = listening && c.glowEnabled
        visuals.configure(c, screens: selectedScreens)
        notch.configure(screens: selectedScreens, enabled: prefs.enabled && prefs.notch && !sleeping, playbackEnabled: listening)
        if !listening {
            signalActive = false
            visuals.receive(.silence)
            notch.updateAudio(bands: Array(repeating: 0, count: 6), energy: 0)
        }
        if listening || wantsLyrics {
            if timer == nil { setRate(12) }
        } else {
            setRate(0)
        }
    }
    private func setRate(_ rate: Double) {
        guard rate != timerRate else { return }
        timer?.invalidate()
        timer = nil
        timerRate = rate
        guard rate > 0 else { return }
        let t = Timer(timeInterval: 1/rate, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.deliver() }
        }
        t.tolerance = 0.15/rate
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    private func deliver() {
        let frame = audio.snapshot()
        let now = ProcessInfo.processInfo.systemUptime
        if !frame.isSilent { lastActive = now }
        let active = now-lastActive < 0.7
        if signalActive != active { signalActive = active }
        if wantsLyrics && now - lastLyricTick >= 0.025 {
            lyrics.tick(prefs, track: music.track, screens: lyricDisplays)
            lastLyricTick = now
        }
        if prefs.glow { visuals.receive(frame) }
        if prefs.notch {
            notch.updateAudio(bands: [frame.subBass, frame.bass, frame.lowMids, frame.mids, frame.highMids, frame.treble], energy: frame.energy)
        }
        let animatingLyrics = wantsLyrics && lyrics.presentation.isVisible
        if animatingLyrics || active { setRate(prefs.batterySaver ? 18 : 30) }
        else { setRate(wantsLyrics ? 14 : 6) }
    }

    func resetSettings() {
        prefs = prefs.restoringDefaults()
        if paused { paused = false }
    }

    func finishSetup(connect: Bool) {
        var p = prefs
        p.setupFinished = true
        p.captureRequested = connect
        prefs = p
        page = .overview
    }
    func connectAudio() {
        if prefs.captureRequested && wantsCapture { audio.retry() }
        else {
            var p = prefs
            p.captureRequested = true
            p.enabled = true
            if !p.glow && !p.notch && !p.lyrics { p.glow = true }
            prefs = p
            paused = false
        }
    }
    var statusText: String {
        if !prefs.captureRequested { return "Audio access needed" }
        if !prefs.enabled { return "PULSE is off" }
        if paused { return "Effects paused" }
        if selectedScreens.isEmpty { return "Display disconnected" }
        if !prefs.notch && !prefs.glow && !prefs.lyrics { return "All effects off" }
        switch captureStatus {
        case .stopped: return "Standby"
        case .starting: return "Connecting audio"
        case .listening: return signalActive ? "Receiving audio" : "Listening for playback"
        case .failed: return "Audio unavailable"
        }
    }
    func toggleLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginFeedback = nil
        } catch {
            loginFeedback = error.localizedDescription + " Place PULSE in Applications and try again."
        }
        loginStatus = SMAppService.mainApp.status
    }
    func openPrivacy(automation: Bool = false) {
        let anchor = automation ? "Privacy_Automation" : "Privacy_ScreenCapture"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + anchor) {
            NSWorkspace.shared.open(url)
        }
    }
}
