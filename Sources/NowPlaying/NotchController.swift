import AppKit
import Combine
import QuartzCore
import SwiftUI

private final class NowPlayingPanel: NSPanel {
    var shelfCanBecomeKey = false
    var pinsToDisplayEdge = false
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        pinsToDisplayEdge ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
    override var canBecomeKey: Bool { shelfCanBecomeKey }
    override var canBecomeMain: Bool { false }
}

private final class IslandPageSnapshot: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// The window has one AppKit root for every expanded page. An NSHostingView
// must not become the window root and renegotiate the frame on page changes.
private final class IslandChromeView: NSView {
    override var isFlipped: Bool { true }
    private let outline = CAShapeLayer()
    private(set) var page: NSView?
    var attachedToCamera = true { didSet { needsLayout = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.mask = outline
    }

    required init?(coder: NSCoder) { nil }

    func install(_ next: NSView?) {
        guard page !== next else { return }
        page?.removeFromSuperview()
        page = next
        guard let next else { return }
        next.frame = bounds
        next.autoresizingMask = [.width, .height]
        addSubview(next)
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        let lower = min(24, h / 2, w / 2)
        let upper = attachedToCamera ? 0 : min(20, h / 2, w / 2)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: upper, y: 0))
        path.addLine(to: CGPoint(x: w - upper, y: 0))
        path.addQuadCurve(to: CGPoint(x: w, y: upper), control: CGPoint(x: w, y: 0))
        path.addLine(to: CGPoint(x: w, y: h - lower))
        path.addQuadCurve(to: CGPoint(x: w - lower, y: h), control: CGPoint(x: w, y: h))
        path.addLine(to: CGPoint(x: lower, y: h))
        path.addQuadCurve(to: CGPoint(x: 0, y: h - lower), control: CGPoint(x: 0, y: h))
        path.addLine(to: CGPoint(x: 0, y: upper))
        path.addQuadCurve(to: CGPoint(x: upper, y: 0), control: .zero)
        path.closeSubpath()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outline.frame = bounds
        outline.path = path
        CATransaction.commit()
    }
}

@MainActor
private final class IslandDisplayTick: NSObject {
    let render: (CFTimeInterval) -> Void

    init(render: @escaping (CFTimeInterval) -> Void) { self.render = render }

    @objc func tick(_ link: CADisplayLink) { render(link.targetTimestamp) }
}

@MainActor
private final class NotchSurface {
    let face = NotchFace(frame: .zero)
    private let panel: NSPanel
    private let chrome = IslandChromeView(frame: .zero)
    private var screen: NSScreen
    private var cameraArea: NSRect?
    private(set) var isShowingShelf = false
    private var islandContentHeight: CGFloat = 48
    private var shelfResizeClock: Timer?
    private var shelfDisplayLink: CADisplayLink?
    private(set) var isShowingTools = false
    var didFinishToolsCollapse: (() -> Void)?
    private var toolsClose: DispatchWorkItem?
    private var toolsLastInside = 0.0
    private weak var outgoingPage: IslandPageSnapshot?
    private var displayedToolsPage: IslandTool?
    private var scrollTotal: CGFloat = 0
    private var scrollUsed = false
    private var lastScroll = 0.0
    private var toolsSuppressed = false
    private var compactTrack: PlayingTrack?
    private var expandedTrack: PlayingTrack?
    var shelfFrame: NSRect? { isShowingShelf ? panel.frame : nil }

    private static func cameraArea(for screen: NSScreen) -> NSRect? {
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
        self.cameraArea = Self.cameraArea(for: screen)
        panel = NowPlayingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isExcludedFromWindowsMenu = true
        panel.title = "Now playing"
        // isFloatingPanel resets a panel's level to .floating, so apply the
        // menu-bar level after configuring the panel to keep it above the bar.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - (isNotched ? 0 : 1))
        panel.contentView = face
        face.control = { [weak music] action in music?.perform(action) }
        place()
    }

    func presentTools(model: IslandToolsModel, manual: Bool = false) {
        guard !isShowingShelf else { return }
        toolsClose?.cancel()
        toolsClose = nil
        model.isCollapsing = false
        panel.alphaValue = 1
        toolsLastInside = ProcessInfo.processInfo.systemUptime + (manual ? 2.0 : 0)
        guard !isShowingTools else { updateToolsPage(model); return }
        // A silent/idle Island may be ordered out. Seed its compact frame
        // before swapping in the expanded content and ordering it front.
        if !panel.isVisible { place() }
        isShowingTools = true
        (panel as? NowPlayingPanel)?.pinsToDisplayEdge = true
        panel.ignoresMouseEvents = false
        panel.alphaValue = 1
        chrome.attachedToCamera = isNotched
        panel.contentView = chrome
        updateToolsPage(model)
        if manual {
            (panel as? NowPlayingPanel)?.shelfCanBecomeKey = true
            panel.becomesKeyOnlyIfNeeded = false
            panel.makeKeyAndOrderFront(nil)
        } else { panel.orderFrontRegardless() }
    }

    private func focusToolsEditor() {
        guard isShowingTools else { return }
        (panel as? NowPlayingPanel)?.shelfCanBecomeKey = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.makeKey()
    }

    func updateToolsPage(_ model: IslandToolsModel, pageChange: Bool = false) {
        guard isShowingTools, toolsClose == nil else { return }
        let leavingCalendar = displayedToolsPage == .calendar && model.page != .calendar
        displayedToolsPage = model.page
        let showMusic = model.page == .music && model.audioAvailable && !model.prefersQuickTools
        let resizeAnimated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let switchesRenderer = showMusic != (chrome.page === face)
        outgoingPage?.removeFromSuperview()
        let snapshot = pageChange && switchesRenderer && resizeAnimated ? snapshotPageContent() : nil
        if showMusic {
            panel.title = "Now playing"
            chrome.install(face)
            face.selectPage = { [weak self, weak model] page in
                guard let self, let model else { return }
                self.toolsLastInside = ProcessInfo.processInfo.systemUptime + 0.55
                model.select(page)
            }
            face.track = expandedTrack ?? compactTrack
        } else if switchesRenderer || chrome.page == nil {
            panel.title = "Dynamic Island Tools"
            let host = NSHostingView(rootView: IslandToolsView(model: model, inset: cameraArea?.height ?? 0,
                               focusEditor: { [weak self] in self?.focusToolsEditor() },
                               close: { [weak self, weak model] in
                                   guard let self, let model else { return }
                                   model.pausePrompt()
                                   self.toolsSuppressed = true
                                   self.collapseTools(model: model)
                               }))
            host.sizingOptions = []
            chrome.install(host)
        }
        // The panel is transparent outside its silhouette. Never fade a
        // whole hosted view: that exposes the desktop above the notch.
        islandContentHeight = model.page.height + (model.page == .music && !isNotched ? 32 : 0)
        placeShelf(animate: resizeAnimated, pageChange: pageChange, directToolChange: pageChange && !switchesRenderer)
        if let snapshot { fadeOutgoingPage(snapshot, duration: leavingCalendar ? 0.15 : 0.26) }
    }

    private func snapshotPageContent() -> IslandPageSnapshot? {
        guard panel.isVisible, let content = chrome.page else { return nil }
        // Exclude the silhouette and the screen edge. This is an in-memory
        // snapshot of the inside of our own window, discarded after the fade.
        let inset = cameraArea?.height ?? 7
        let width = content.bounds.width - 36
        let height = content.bounds.height - inset - 12
        guard width > 0, height > 0 else { return nil }
        let rect = NSRect(x: 18, y: content.isFlipped ? inset : 12, width: width, height: height)
        guard let bitmap = content.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        content.cacheDisplay(in: rect, to: bitmap)
        let image = NSImage(size: rect.size)
        image.addRepresentation(bitmap)
        let snapshot = IslandPageSnapshot(frame: NSRect(origin: .zero, size: rect.size))
        snapshot.image = image
        snapshot.imageScaling = .scaleAxesIndependently
        snapshot.wantsLayer = true
        snapshot.setAccessibilityElement(false)
        return snapshot
    }

    private func fadeOutgoingPage(_ snapshot: IslandPageSnapshot, duration: TimeInterval) {
        let content = chrome
        let size = snapshot.frame.size
        snapshot.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(snapshot, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            snapshot.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            snapshot.topAnchor.constraint(equalTo: content.topAnchor, constant: cameraArea?.height ?? 7),
            snapshot.widthAnchor.constraint(equalToConstant: size.width),
            snapshot.heightAnchor.constraint(equalToConstant: size.height)
        ])
        outgoingPage = snapshot
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            snapshot.animator().alphaValue = 0
        } completionHandler: { [weak snapshot] in
            DispatchQueue.main.async { snapshot?.removeFromSuperview() }
        }
    }

    func followToolsPointer(_ pointer: NSPoint, model: IslandToolsModel) {
        guard !isShowingShelf else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let core: NSRect
        if let camera = cameraArea {
            core = NSRect(x: camera.midX - max(camera.width / 2 + 14, 95),
                          y: camera.minY - 5, width: max(camera.width + 28, 190), height: camera.height + 5)
        } else {
            let top = min(screen.frame.maxY - NSStatusBar.system.thickness, screen.visibleFrame.maxY) - 7
            core = NSRect(x: screen.frame.midX - 96, y: top - 34, width: 192, height: 34)
        }
        // Give the center a few extra points below the cutout for direct
        // approaches. Every part of the hover target responds without a dwell.
        let center = NSRect(x: core.midX - 46, y: core.minY - 10,
                            width: 92, height: core.height + 10)
        let overCenter = center.contains(pointer)
        let overTrigger = overCenter || core.contains(pointer)
        if !overTrigger && !panel.frame.contains(pointer) { toolsSuppressed = false }
        if isShowingTools {
            let inside = overTrigger || panel.frame.insetBy(dx: -4, dy: -4).contains(pointer)
            if inside && !toolsSuppressed {
                toolsLastInside = now
                if model.isCollapsing { presentTools(model: model) }
            } else if model.promptStarted == nil && now - toolsLastInside > 0.16 {
                collapseTools(model: model)
            }
            return
        }
        if overTrigger && !toolsSuppressed && NSEvent.pressedMouseButtons == 0 {
            presentTools(model: model)
        }
    }

    func handleToolScroll(_ event: NSEvent, model: IslandToolsModel) -> Bool {
        guard isShowingTools, event.window === panel, event.hasPreciseScrollingDeltas,
              !model.isCollapsing,
              abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return false }
        if event.momentumPhase != [] { return true }
        let now = event.timestamp
        if event.phase.contains(.began) || now - lastScroll > 0.22 { scrollTotal = 0; scrollUsed = false }
        lastScroll = now
        scrollTotal += event.scrollingDeltaX
        if !scrollUsed, abs(scrollTotal) >= 26 {
            scrollUsed = true
            model.step(scrollTotal < 0 ? 1 : -1)
        }
        return true
    }

    private func collapseTools(model: IslandToolsModel) {
        guard isShowingTools, toolsClose == nil else { return }
        model.isCollapsing = true
        islandContentHeight = 0
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let silent = !model.audioAvailable
        let close = DispatchWorkItem { [weak self, weak model] in
            guard let self else { return }
            self.dismissTools(hideAtEnd: silent && model?.audioAvailable != true)
            model?.isCollapsing = false
            self.didFinishToolsCollapse?()
        }
        toolsClose = close
        placeShelf(animate: !reduce, toHardware: silent) {
            if !close.isCancelled { close.perform() }
        }
    }

    func dismissTools(keepWindow: Bool = false, hideAtEnd: Bool = false) {
        guard isShowingTools else { return }
        // Hide the silent panel before restoring the audio compact frame.
        if hideAtEnd { panel.orderOut(nil) }
        toolsClose?.cancel()
        toolsClose = nil
        stopShelfAnimation()
        isShowingTools = false
        displayedToolsPage = nil
        outgoingPage?.removeFromSuperview()
        chrome.install(nil)
        (panel as? NowPlayingPanel)?.pinsToDisplayEdge = false
        (panel as? NowPlayingPanel)?.shelfCanBecomeKey = false
        panel.becomesKeyOnlyIfNeeded = true
        face.alphaValue = 1
        panel.contentView = face
        panel.title = "Now playing"
        panel.ignoresMouseEvents = isNotched
        face.track = compactTrack
        place()
        if !keepWindow && face.track == nil && !keepCompactAfterTools { panel.orderOut(nil) }
    }

    var keepCompactAfterTools = false

    func presentShelf(focus: Bool, makeContent: (CGFloat, CGFloat, CGFloat) -> NSView) {
        if isShowingTools { dismissTools(keepWindow: true) }
        if focus {
            (panel as? NowPlayingPanel)?.shelfCanBecomeKey = true
            panel.becomesKeyOnlyIfNeeded = false
        }
        if isShowingShelf {
            if focus { panel.makeKeyAndOrderFront(nil) }
            return
        }
        isShowingShelf = true
        (panel as? NowPlayingPanel)?.pinsToDisplayEdge = true
        panel.ignoresMouseEvents = false
        panel.alphaValue = 1
        panel.title = "Dynamic Island File Actions"
        islandContentHeight = 48
        let root = NSView(frame: CGRect(origin: .zero, size: panel.frame.size))
        let hosted = makeContent(cameraArea?.height ?? 0, expandedIslandWidth, maxIslandHeight)
        hosted.frame = root.bounds
        hosted.autoresizingMask = [.width, .height]
        root.addSubview(hosted)
        panel.contentView = root
        placeShelf(animate: panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if focus { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
    }

    var fileShelfIsKey: Bool { isShowingShelf && panel.isKeyWindow }

    func focusFileShelf() {
        guard isShowingShelf else { return }
        (panel as? NowPlayingPanel)?.shelfCanBecomeKey = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.makeKeyAndOrderFront(nil)
    }

    func dismissShelf() {
        guard isShowingShelf else { return }
        stopShelfAnimation()
        panel.orderOut(nil)
        isShowingShelf = false
        (panel as? NowPlayingPanel)?.pinsToDisplayEdge = false
        (panel as? NowPlayingPanel)?.shelfCanBecomeKey = false
        panel.becomesKeyOnlyIfNeeded = true
        face.alphaValue = 1
        panel.contentView = face
        panel.title = "Now playing"
        place()
    }

    func resizeIslandFiles(height: CGFloat) {
        guard isShowingShelf else { return }
        islandContentHeight = height
        placeShelf(animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    private var expandedIslandWidth: CGFloat { min(500, screen.frame.width - 24) }

    private var islandTop: CGFloat {
        cameraArea?.maxY ?? min(screen.frame.maxY - NSStatusBar.system.thickness, screen.visibleFrame.maxY) - 7
    }

    private var maxIslandHeight: CGFloat { max(100, islandTop - screen.visibleFrame.minY - 12) }

    private func stopShelfAnimation() {
        shelfResizeClock?.invalidate()
        shelfResizeClock = nil
        shelfDisplayLink?.invalidate()
        shelfDisplayLink = nil
    }

    private func placeShelf(animate: Bool, pageChange: Bool = false, directToolChange: Bool = false, toHardware: Bool = false,
                            onSettled: (@MainActor () -> Void)? = nil) {
        let screenFrame = screen.frame
        let camera = cameraArea
        let compact = islandContentHeight == 0
        let compactWidth = camera.map { max(230, min($0.width + 74, 310)) } ?? 190
        // A single expanded width for Music, every tool, and file editors.
        // Only the height changes when the user moves between screens.
        let width = compact ? min(toHardware ? camera?.width ?? 12 : compactWidth, screenFrame.width - 24) : expandedIslandWidth
        let height = compact ? (camera?.height ?? (toHardware ? 8 : 32)) : min(maxIslandHeight, islandContentHeight + (camera?.height ?? 0))
        let center = camera?.midX ?? screenFrame.midX
        let top = islandTop
        let scale = max(1, screen.backingScaleFactor)
        let next = AnchoredIslandFrame.make(center: center, top: top, width: width, height: height, scale: scale)
        stopShelfAnimation()
        updateExpandedFace(height: panel.frame.height)
        guard next != panel.frame else { onSettled?(); return }
        // The first tools hover starts from an ordered-out panel. It will
        // be visible before the next animation tick, so don't snap to target.
        guard animate, panel.isVisible || isShowingTools else {
            updateExpandedFace(height: next.height)
            panel.setFrame(next, display: true)
            onSettled?()
            return
        }

        // Animate size only. Reconstruct the origin from the screen edge on
        // every frame, rather than letting AppKit interpolate the window origin.
        let initial = panel.frame.size
        let start = CACurrentMediaTime()
        let systemAudioOpening = !compact && !pageChange && isShowingTools && chrome.page === face && face.track == nil
        let duration = pageChange ? (directToolChange ? 0.29 : 0.38) : (compact ? (toHardware ? 0.39 : 0.33) : (systemAudioOpening ? 0.32 : (isShowingTools ? 0.22 : 0.28)))
        let fileTransition = isShowingShelf
        let render: (CFTimeInterval) -> Void = { [weak self] timestamp in
            guard let self, self.isShowingShelf || self.isShowingTools else { return }
            let progress = min(1, max(0, (timestamp - start) / duration))
            let eased: CGFloat
            if fileTransition {
                eased = (1 - cos(.pi * progress)) / 2
            } else if pageChange {
                eased = progress * progress * progress * (progress * (6 * progress - 15) + 10)
            } else if systemAudioOpening {
                eased = 1 - pow(1 - progress, 2)
            } else if self.isShowingTools && !compact {
                eased = 1 - pow(1 - progress, 3)
            } else {
                eased = progress * progress * (3 - 2 * progress)
            }
            let rect = AnchoredIslandFrame.make(
                center: center, top: top,
                width: initial.width + (width - initial.width) * eased,
                height: initial.height + (height - initial.height) * eased, scale: scale
            )
            self.updateExpandedFace(height: rect.height)
            if self.panel.frame != rect { self.panel.setFrame(rect, display: false) }
            if toHardware && camera == nil {
                self.panel.alphaValue = 1 - min(1, max(0, (eased - 0.58) / 0.42))
            }
            if progress >= 1 {
                self.stopShelfAnimation()
                onSettled?()
            }
        }
        if fileTransition {
            let target = IslandDisplayTick(render: render)
            let link = panel.displayLink(target: target, selector: #selector(IslandDisplayTick.tick(_:)))
            let maxFPS = Float(max(60, screen.maximumFramesPerSecond))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: maxFPS, preferred: maxFPS)
            shelfDisplayLink = link
            link.add(to: .main, forMode: .common)
        } else {
            let clock = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
                MainActor.assumeIsolated { render(CACurrentMediaTime()) }
            }
            clock.tolerance = 0.002
            shelfResizeClock = clock
            RunLoop.main.add(clock, forMode: .common)
        }
    }

    private func updateExpandedFace(height: CGFloat) {
        guard isShowingTools, chrome.page === face else { return }
        let collapsed = cameraArea?.height ?? 32
        let expanded = (cameraArea?.height ?? 32) + IslandTool.music.height
        face.expansion = min(1, max(0, (height - collapsed) / (expanded - collapsed)))
    }

    func move(to screen: NSScreen) {
        let wasNotched = isNotched
        self.screen = screen
        self.cameraArea = Self.cameraArea(for: screen)
        chrome.attachedToCamera = isNotched
        if isShowingTools, toolsClose != nil { return }
        if isShowingShelf || isShowingTools { placeShelf(animate: false); return }
        if wasNotched != isNotched { hide() }
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - (isNotched ? 0 : 1))
        place()
    }

    func showCompact() {
        guard !isShowingShelf, !isShowingTools, !panel.isVisible else { return }
        panel.alphaValue = 1
        panel.ignoresMouseEvents = isNotched
        place()
        panel.orderFrontRegardless()
    }

    func hide() {
        guard !isShowingShelf, !isShowingTools else { return }
        if panel.isVisible { panel.orderOut(nil) }
    }

    func close() {
        dismissTools()
        dismissShelf()
        hide()
        panel.close()
    }

    private func place() {
        guard !isShowingShelf, !isShowingTools else { return }
        let f = screen.frame
        let camera = cameraArea
        let neck = camera?.width ?? 0
        let centerX = camera?.midX ?? f.midX
        let top = camera?.maxY ?? min(f.maxY - NSStatusBar.system.thickness, screen.visibleFrame.maxY) - 7
        let width = min(f.width - 24, camera.map { max(230, min($0.width + 74, 310)) } ?? 190)
        let height = camera?.height ?? 32
        let scale = max(1, screen.backingScaleFactor)
        func align(_ point: CGFloat) -> CGFloat { (point * scale).rounded() / scale }
        let frame = NSRect(x: align(centerX - width / 2), y: align(top - height), width: align(width), height: align(height))
        face.expansion = 0
        face.dockWidth = neck
        face.dockHeight = camera?.height ?? 0
        if frame != panel.frame { panel.setFrame(frame, display: false) }
    }

    func set(track: PlayingTrack?, expandedTrack: PlayingTrack?) {
        compactTrack = track
        self.expandedTrack = expandedTrack
        face.track = isShowingTools && chrome.page === face ? expandedTrack ?? track : track
    }

    func updateProgress() {
        if isShowingTools, chrome.page === face, face.track?.isPlaying == true {
            face.needsDisplay = true
        }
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
    private var playbackEnabled = false
    private let tools = IslandToolsModel()
    private var toolsScrollMonitor: Any?

    init(music: MusicController) {
        self.music = music
        tools.pageChanged = { [weak self] _ in
            guard let self else { return }
            self.surfaces.values.forEach { $0.updateToolsPage(self.tools, pageChange: true) }
        }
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

    func openTools(showQuickTools: Bool = false, page: IslandTool? = nil) {
        guard shelfFrame == nil else { return }
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) })
        let id = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        guard let surface = id.flatMap({ surfaces[$0] }) ?? surfaces.values.first else { return }
        if let page {
            tools.select(page)
        } else if showQuickTools {
            tools.prefersQuickTools = true
            tools.select(.music)
        }
        surface.presentTools(model: tools, manual: true)
    }

    var shelfFrame: NSRect? { surfaces.values.compactMap(\.shelfFrame).first }

    @discardableResult
    func presentShelf(on screen: NSScreen, allowFallback: Bool, makeContent: (CGFloat, CGFloat, CGFloat) -> NSView) -> Bool {
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        guard let surface = id.flatMap({ surfaces[$0] }) ?? (allowFallback ? surfaces.values.first : nil) else { return false }
        tools.pausePrompt()
        tools.isCollapsing = false
        for other in surfaces.values where other !== surface { other.dismissTools(); other.dismissShelf() }
        surface.presentShelf(focus: allowFallback, makeContent: makeContent)
        return true
    }

    var fileShelfIsKey: Bool { surfaces.values.contains { $0.fileShelfIsKey } }

    func focusFileShelf() {
        surfaces.values.forEach { $0.focusFileShelf() }
    }

    func resizeIslandFiles(height: CGFloat) {
        surfaces.values.forEach { $0.resizeIslandFiles(height: height) }
    }

    func dismissShelf() {
        guard shelfFrame != nil else { return }
        surfaces.values.forEach { $0.dismissShelf() }
        reconcile(refreshTrack: true)
    }

    private static let defaultAccent = NSColor(srgbRed: 0.71, green: 0.81, blue: 0.90, alpha: 1)

    func configure(screens: [NSScreen], enabled: Bool, playbackEnabled: Bool) {
        self.playbackEnabled = playbackEnabled
        if !playbackEnabled { activeUntil = 0; pausedUntil = 0 }
        guard enabled else { stop(); return }
        if toolsScrollMonitor == nil {
            toolsScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                let consumed = MainActor.assumeIsolated {
                    guard let self else { return false }
                    return self.surfaces.values.contains { $0.handleToolScroll(event, model: self.tools) }
                }
                return consumed ? nil : event
            }
        }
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
            surface.didFinishToolsCollapse = { [weak self] in
                guard let self, !self.surfaces.values.contains(where: { $0.isShowingTools }) else { return }
                // Reopen to Music, without resetting calendar dates or any timers.
                self.tools.prefersQuickTools = false
                self.tools.select(.music)
            }
            surface.face.artwork = music.artwork
            surface.face.accent = music.palette.first ?? Self.defaultAccent
            surface.face.bands = bands
            surfaces[id] = surface
        }
        refreshPointerMonitor()
        reconcile(refreshTrack: true)
    }

    func updateAudio(bands input: [Float], energy: Float) {
        guard playbackEnabled, !surfaces.isEmpty else { return }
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
        let current = playbackEnabled ? track.flatMap { ($0.isPlaying || pausedUntil > now) ? $0 : nil } : nil
        let visible = playbackEnabled && (current != nil || activeUntil > now)
        if refreshTrack || displayedTrackID != current?.id {
            displayedTrackID = current?.id
            surfaces.values.forEach { $0.set(track: current, expandedTrack: playbackEnabled ? track : nil) }
        }
        let audioAvailable = playbackEnabled && (track?.isPlaying == true || activeUntil > now)
        if tools.audioAvailable != audioAvailable {
            tools.audioAvailable = audioAvailable
            if tools.page == .music {
                surfaces.values.forEach { $0.updateToolsPage(tools, pageChange: true) }
            }
        }
        surfaces.values.forEach { $0.keepCompactAfterTools = visible }
        if visible {
            if !showing || refreshTrack {
                for item in surfaces.values {
                    item.face.bands = bands
                    item.showCompact()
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
            timer?.invalidate()
            timer = nil
        }
        showing = visible
    }

    private func refreshPointerMonitor() {
        guard !surfaces.isEmpty else {
            pointerTimer?.invalidate()
            pointerTimer = nil
            return
        }
        guard pointerTimer == nil else { return }
        let timer = Timer(timeInterval: 0.025, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let pointer = NSEvent.mouseLocation
                for surface in self.surfaces.values {
                    surface.followToolsPointer(pointer, model: self.tools)
                }
            }
        }
        timer.tolerance = 0.004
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
        if let toolsScrollMonitor { NSEvent.removeMonitor(toolsScrollMonitor) }
        toolsScrollMonitor = nil
        tools.pausePrompt()
        tools.isCollapsing = false
        tools.audioAvailable = false
        tools.prefersQuickTools = false
        surfaces.values.forEach { $0.close() }
        surfaces.removeAll()
        bands = Array(repeating: 0, count: 6)
        activeUntil = 0
        pausedUntil = 0
        displayedTrackID = nil
        showing = false
    }
}
