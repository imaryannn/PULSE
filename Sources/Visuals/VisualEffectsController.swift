import AppKit
import CoreGraphics

private final class EffectsPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(frame: NSRect, content: NSView) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        worksWhenModal = true
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        contentView = content
    }
}

private extension NSScreen {
    var pulseDisplayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

}

@MainActor
final class VisualEffectsController {
    private struct Surface {
        let panel: EffectsPanel
        let view: EffectMetalView
    }
    private var glows: [CGDirectDisplayID: Surface] = [:]
    private var currentFrame = AudioFrame.silence
    var renderingError: String? { EffectMetalView.renderingError }

    func configure(_ value: VisualConfiguration, screens: [NSScreen]) {
        let wanted: Set<CGDirectDisplayID> = value.glowEnabled ? Set(screens.map(\.pulseDisplayID)) : []
        for id in Array(glows.keys) where !wanted.contains(id) {
            if let surface = glows.removeValue(forKey: id) { release(surface) }
        }
        if value.glowEnabled {
            for screen in screens {
                let id = screen.pulseDisplayID
                if let existing = glows[id] {
                    existing.view.update(value)
                    if existing.panel.frame != screen.frame {
                        existing.panel.setFrame(screen.frame, display: true)
                    }
                } else if let view = EffectMetalView(configuration: value) {
                    let panel = EffectsPanel(frame: screen.frame, content: view)
                    panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
                    panel.setAccessibilityElement(false)
                    panel.orderFrontRegardless()
                    view.receive(currentFrame)
                    view.redraw()
                    glows[id] = Surface(panel: panel, view: view)
                }
            }
        }
    }

    func receive(_ frame: AudioFrame) {
        currentFrame = frame
        for surface in glows.values { surface.view.receive(frame) }
    }

    func stop() {
        for surface in glows.values { release(surface) }
        glows.removeAll()
        currentFrame = .silence
    }

    private func release(_ surface: Surface) {
        surface.view.isPaused = true
        surface.panel.orderOut(nil)
        surface.panel.contentView = nil
        surface.view.releaseDrawables()
        surface.panel.close()
    }
}
