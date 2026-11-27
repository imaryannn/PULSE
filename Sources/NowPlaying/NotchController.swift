import AppKit
import Combine

private final class NowPlayingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class NotchSurface {
    let face = NotchFace(frame: .zero)
    private let panel: NSPanel
    private var screen: NSScreen
    private var motion: Timer?
    private var collapse: DispatchWorkItem?
    private var position: CGFloat = 0
    private var target: CGFloat = 0
    private var velocity: CGFloat = 0
    private var lastTick = 0.0

    private var cameraArea: NSRect? {
        guard screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea, !left.isEmpty,
              let right = screen.auxiliaryTopRightArea, !right.isEmpty,
              left.maxX < right.minX else { return nil }
        return NSRect(x: left.maxX, y: screen.frame.maxY - screen.safeAreaInsets.top,
                      width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
    }

    var isNotched: Bool { cameraArea != nil }


    init(screen: NSScreen, music: MusicController) {
        self.screen = screen
        panel = NowPlayingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isExcludedFromWindowsMenu = true
        panel.title = "Now playing"
        panel.contentView = face
        face.hover = { [weak self] entered in
            guard let self, !self.isNotched else { return }
            self.setHover(entered)
        }
        face.control = { [weak music] action in music?.perform(action) }
        place()
    }

    func move(to screen: NSScreen) {
        let wasNotched = isNotched
        self.screen = screen
        if wasNotched != isNotched { hide() }
        place()
    }

    // No window is needed over the camera housing to detect the pointer.
    func updatePointer(_ pointer: NSPoint) {
        guard let cameraArea else { return }
        let trigger = cameraArea.insetBy(dx: 0, dy: -3)
        if trigger.contains(pointer) || (panel.isVisible && panel.frame.contains(pointer)) {
            if !panel.isVisible {
                place()
                panel.alphaValue = 0
                panel.orderFrontRegardless()
            }
            if target != 1 || collapse != nil { setHover(true) }
        } else if panel.isVisible && target != 0 && collapse == nil {
            setHover(false)
        }
    }

    func showFallback() {
        guard !isNotched, !panel.isVisible else { return }
        panel.alphaValue = 1
        panel.ignoresMouseEvents = false
        place()
        panel.orderFrontRegardless()
        if panel.frame.contains(NSEvent.mouseLocation) { setHover(true) }
    }

    func hide() {
        collapse?.cancel()
        collapse = nil
        motion?.invalidate()
        motion = nil
        position = 0
        velocity = 0
        target = 0
        if panel.isVisible { panel.orderOut(nil) }
    }

    func close() {
        hide()
        panel.close()
    }

    private func setHover(_ entered: Bool) {
        collapse?.cancel()
        collapse = nil
        guard panel.isVisible else { return }
        if entered {
            panel.ignoresMouseEvents = false
            spring(to: 1)
            return
        }
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.collapse = nil
            let pointer = NSEvent.mouseLocation
            guard self.panel.isVisible, !self.panel.frame.contains(pointer),
                  self.cameraArea?.insetBy(dx: 0, dy: -3).contains(pointer) != true else { return }
            self.panel.ignoresMouseEvents = self.isNotched
            self.spring(to: 0)
        }
        collapse = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: task)
    }

    private func spring(to newTarget: CGFloat) {
        guard newTarget != target else { return }
        target = newTarget
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            position = target
            velocity = 0
            settleFrame()
            return
        }
        guard motion == nil else { return }
        lastTick = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        motion = timer
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let step = min(1 / 30, max(0.001, now - lastTick))
        lastTick = now
        let acceleration = 360 * (target - position) - 32 * velocity
        velocity += acceleration * step
        position += velocity * step
        if abs(position - target) < 0.001 && abs(velocity) < 0.025 {
            position = target
            velocity = 0
            motion?.invalidate()
            motion = nil
        }
        settleFrame()
    }

    private func settleFrame() {
        place()
        guard isNotched else { return }
        if motion == nil && target == 0 {
            panel.orderOut(nil)
        } else {
            panel.alphaValue = min(1, max(0, position) * 3)
        }
    }

    private func place() {
        let f = screen.frame
        let camera = cameraArea
        let neck = camera?.width ?? 0
        let centerX = camera?.midX ?? f.midX
        // Leave the whole menu row free, including auto-hidden menu bars.
        let top = camera?.minY ??
            min(f.maxY - NSStatusBar.system.thickness, screen.visibleFrame.maxY) - 7
        let p = max(0, position)
        let compactWidth = camera != nil ? max(210, min(neck + 34, 260)) : 220
        let width = min(f.width - 12, compactWidth + (326 - compactWidth) * p)
        let compactHeight: CGFloat = camera != nil ? 39 : 38
        let expandedHeight: CGFloat = face.track != nil ? 132 : 115
        let height = compactHeight + (expandedHeight - compactHeight) * p
        let scale = max(1, screen.backingScaleFactor)
        func align(_ point: CGFloat) -> CGFloat { (point * scale).rounded() / scale }
        let frame = NSRect(x: align(centerX - width / 2), y: align(top - height), width: align(width), height: align(height))
        face.dockWidth = neck
        if frame != panel.frame { panel.setFrame(frame, display: false) }
        face.expansion = position
    }

    func set(track: PlayingTrack?) {
        let changedLayout = (face.track == nil) != (track == nil)
        face.track = track
        if changedLayout { place() }
    }

    func updateProgress() {
        if panel.isVisible && position > 0.8 && face.track?.isPlaying == true { face.needsDisplay = true }
    }
}

@MainActor
final class NotchController {
    private let music: MusicController
    private var subscriptions = Set<AnyCancellable>()
    private var surfaces = [CGDirectDisplayID: NotchSurface]()
    private var track: PlayingTrack?
    private var bands = Array(repeating: CGFloat(0), count: 6)
    private var activeUntil: TimeInterval = 0
    private var pausedUntil: TimeInterval = 0
    private var timer: Timer?
    private var pointerTimer: Timer?
    private var showing = false
    private var displayedTrackID: String?

    init(music: MusicController) {
        self.music = music
        music.$track.sink { [weak self] next in
            guard let self else { return }
            if self.track?.isPlaying == true && next?.isPlaying == false {
                self.pausedUntil = ProcessInfo.processInfo.systemUptime + 2.2
            }
            self.track = next
            self.reconcile(refreshTrack: true)
        }.store(in: &subscriptions)
        music.$artwork.sink { [weak self] artwork in
            self?.surfaces.values.forEach { $0.face.artwork = artwork }
        }.store(in: &subscriptions)
        music.$palette.sink { [weak self] palette in
            let accent = palette.first ?? Self.defaultAccent
            self?.surfaces.values.forEach { $0.face.accent = accent }
        }.store(in: &subscriptions)
    }

    private static let defaultAccent = NSColor(srgbRed: 0.71, green: 0.81, blue: 0.90, alpha: 1)

    func configure(screens: [NSScreen], enabled: Bool) {
        guard enabled else { stop(); return }
        let chosen = screens.compactMap { screen -> (CGDirectDisplayID, NSScreen)? in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return nil }
            return (number.uint32Value, screen)
        }
        let ids = Set(chosen.map(\.0))
        for key in Array(surfaces.keys) where !ids.contains(key) {
            surfaces.removeValue(forKey: key)?.close()
        }
        for (id, screen) in chosen {
            if let existing = surfaces[id] { existing.move(to: screen); continue }
            let surface = NotchSurface(screen: screen, music: music)
            surface.face.artwork = music.artwork
            surface.face.accent = music.palette.first ?? Self.defaultAccent
            surface.face.bands = bands
            surfaces[id] = surface
        }
        reconcile(refreshTrack: true)
    }

    func updateAudio(bands input: [Float], energy: Float) {
        guard !surfaces.isEmpty else { return }
        if energy.isFinite && energy > 0.012 { activeUntil = ProcessInfo.processInfo.systemUptime + 1.7 }
        let next = (0..<6).map { index -> CGFloat in
            guard index < input.count, input[index].isFinite else { return 0 }
            return CGFloat(min(1, max(0, input[index])))
        }
        reconcile()
        guard next != bands else { return }
        bands = next
        if showing { surfaces.values.forEach { $0.face.bands = next } }
    }

    private func reconcile(refreshTrack: Bool = false) {
        guard !surfaces.isEmpty else { stopClock(); return }
        let now = ProcessInfo.processInfo.systemUptime
        let current = track.flatMap { ($0.isPlaying || pausedUntil > now) ? $0 : nil }
        let visible = current != nil || activeUntil > now
        if refreshTrack || displayedTrackID != current?.id {
            displayedTrackID = current?.id
            surfaces.values.forEach { $0.set(track: current) }
        }
        if visible {
            refreshPointerMonitor()
            if !showing || refreshTrack {
                for item in surfaces.values {
                    item.face.bands = bands
                    item.showFallback()
                }
            }
            if timer == nil {
                let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.reconcile()
                        self?.surfaces.values.forEach { $0.updateProgress() }
                    }
                }
                timer.tolerance = 0.08
                RunLoop.main.add(timer, forMode: .common)
                self.timer = timer
            }
        } else {
            if showing { surfaces.values.forEach { $0.hide() } }
            stopClock()
        }
        showing = visible
    }

    private func refreshPointerMonitor() {
        guard surfaces.values.contains(where: \.isNotched) else {
            pointerTimer?.invalidate()
            pointerTimer = nil
            return
        }
        guard pointerTimer == nil else { return }
        let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let pointer = NSEvent.mouseLocation
                self.surfaces.values.forEach { $0.updatePointer(pointer) }
            }
        }
        timer.tolerance = 0.01
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
        timer.fire()
    }

    private func stopClock() {
        timer?.invalidate()
        timer = nil
        pointerTimer?.invalidate()
        pointerTimer = nil
    }

    func stop() {
        stopClock()
        surfaces.values.forEach { $0.close() }
        surfaces.removeAll()
        bands = Array(repeating: 0, count: 6)
        activeUntil = 0
        pausedUntil = 0
        displayedTrackID = nil
        showing = false
    }
}
