import AppKit
import Combine

/// All public entry points and published values are main-thread confined.
final class MusicController: ObservableObject, @unchecked Sendable {
    @Published private(set) var track: PlayingTrack?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var palette: [NSColor] = []
    @Published private(set) var automationDenied = false

    private let events = DispatchQueue(label: "pulse.players.events", qos: .utility)
    private let decoding = DispatchQueue(label: "pulse.players.artwork", qos: .utility)
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()
    private var timer: Timer?
    private var download: URLSessionDataTask?
    private var generation = 0
    private var busy = false
    private var blocked = Set<LocalPlayer>()
    private var lastCoverAttempt: TimeInterval = -.infinity

    func setEnabled(_ enabled: Bool, responsive: Bool = false) {
        let interval = responsive ? 0.65 : 2.5
        let wasEnabled = timer != nil
        guard wasEnabled != enabled || (enabled && timer?.timeInterval != interval) else { return }
        timer?.invalidate()
        timer = nil
        if wasEnabled != enabled {
            generation += 1
            busy = false
            blocked.removeAll()
            automationDenied = false
        }
        guard enabled else {
            clearCover()
            track = nil
            return
        }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.poll() }
        timer.tolerance = interval * 0.12
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        poll()
    }

    /// Retry after the user changes Automation in System Settings.
    func refresh() {
        blocked.removeAll()
        automationDenied = false
        poll()
    }

    private func poll() {
        guard timer != nil, !busy else { return }
        let blocked = self.blocked
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let prior = track
        let targets = LocalPlayer.allCases.compactMap { source -> PlayerEvents? in
            guard !blocked.contains(source),
                  let app = NSRunningApplication.runningApplications(withBundleIdentifier: source.rawValue)
                    .first(where: { !$0.isTerminated }) else { return nil }
            return PlayerEvents(source: source, pid: app.processIdentifier)
        }.sorted { lhs, rhs in
            func priority(_ player: LocalPlayer) -> Int {
                if player.rawValue == front { return 2 }
                return player == prior?.source ? 1 : 0
            }
            return priority(lhs.source) > priority(rhs.source)
        }
        guard !targets.isEmpty else {
            if track != nil { clearCover(); track = nil }
            return
        }
        busy = true
        let generation = self.generation
        let needsCover = artwork == nil && ProcessInfo.processInfo.systemUptime - lastCoverAttempt > 45
        events.async { [weak self] in
            var denied = Set<LocalPlayer>()
            var picked: (PlayingTrack, PlayerEvents)?
            var paused: PlayerEvents?
            for target in targets {
                do {
                    let state = try target.state()
                    if state == PlayerEvents.code("kPSP"), let track = try target.read(playing: true, previous: prior) {
                        picked = (track, target)
                        break
                    }
                    if state == PlayerEvents.code("kPSp"), target.source == prior?.source, prior?.isPlaying == true {
                        paused = target
                    }
                } catch let error as NSError {
                    if error.code == -1743 { denied.insert(target.source) }
                }
            }
            if picked == nil, let paused, let track = try? paused.read(playing: false, previous: prior) {
                picked = (track, paused)
            }
            let selected = picked?.0
            let requestCover = selected != nil && (selected?.id != prior?.id || needsCover)
            let cover: PlayerCover? = requestCover ? try? picked?.1.cover() : nil
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == generation, self.timer != nil else { return }
                self.busy = false
                self.blocked.formUnion(denied)
                if self.automationDenied != !self.blocked.isEmpty { self.automationDenied = !self.blocked.isEmpty }
                if self.track?.id != selected?.id { self.clearCover() }
                if self.track != nil || selected != nil { self.track = selected }
                if requestCover, let id = selected?.id {
                    self.lastCoverAttempt = ProcessInfo.processInfo.systemUptime
                    self.load(cover, id: id, generation: generation)
                }
            }
        }
    }

    private func clearCover() {
        download?.cancel()
        download = nil
        if artwork != nil { artwork = nil }
        if !palette.isEmpty { palette = [] }
        lastCoverAttempt = -.infinity
    }

    private func load(_ cover: PlayerCover?, id: String, generation: Int) {
        let consume: @Sendable (Data) -> Void = { [weak self] data in
            guard data.count <= 16 * 1024 * 1024 else { return }
            self?.decoding.async { [weak self] in
                guard let result = AlbumArtwork(data: data) else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == generation, self.track?.id == id else { return }
                    self.artwork = NSImage(cgImage: result.image, size: .zero)
                    self.palette = result.palette
                }
            }
        }
        switch cover {
        case let .embedded(data):
            consume(data)
        case let .remote(url):
            download = session.dataTask(with: url) { data, response, error in
                guard error == nil, let response = response as? HTTPURLResponse,
                      (200..<300).contains(response.statusCode), let data else { return }
                consume(data)
            }
            download?.resume()
        case nil:
            break
        }
    }

    func perform(_ action: TransportAction) {
        guard timer != nil, let track,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: track.source.rawValue)
                .first(where: { !$0.isTerminated }) else { return }
        let target = PlayerEvents(source: track.source, pid: app.processIdentifier)
        let generation = self.generation
        events.async { [weak self] in
            do {
                try target.perform(action)
            } catch let error as NSError where error.code == -1743 {
                DispatchQueue.main.async { [weak self] in
                    guard self?.generation == generation else { return }
                    self?.blocked.insert(target.source)
                    self?.automationDenied = true
                }
            } catch { }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in self?.poll() }
        }
    }

    deinit {
        timer?.invalidate()
        download?.cancel()
        session.invalidateAndCancel()
    }
}
