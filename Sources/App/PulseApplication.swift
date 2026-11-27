import AppKit
import Combine
import SwiftUI

@main
@MainActor
enum PulseApplication {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = PulseDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class PulseDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let studio = Studio()
    private var status: PulseMenu?
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let main = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit PULSE", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        main.addItem(appItem)
        let edit = NSMenu(title: "Edit")
        for (title, action, key) in [("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        let editItem = NSMenuItem()
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
        status = PulseMenu(studio: studio, show: { [weak self] page in self?.showSettings(page) })
        studio.begin()
        showSettings(.overview)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(studio.page)
        return true
    }
    private func showSettings(_ page: StudioPage) {
        studio.page = page
        if window == nil {
            let rect = NSRect(x: 0, y: 0, width: 758, height: 525)
            let window = NSWindow(contentRect: rect,styleMask: [.titled,.closable,.miniaturizable,.resizable],
                                  backing: .buffered,defer: false)
            window.title = "PULSE"
            window.titlebarAppearsTransparent = true
            window.backgroundColor = NSColor(Ink.base)
            window.contentMinSize = NSSize(width: 700,height: 475)
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("PulseStudioFrame")
            window.contentView = NSHostingView(rootView: StudioRoot(studio: studio))
            window.delegate = self
            window.isRestorable = false
            if UserDefaults.standard.string(forKey: "NSWindow Frame PulseStudioFrame") == nil { window.center() }
            self.window = window
        }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        window = nil
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { studio.finish() }
}

@MainActor
private final class ActionItem: NSMenuItem {
    private var handler: () -> Void
    init(_ title: String, key: String = "", checked: Bool? = nil, _ action: @escaping () -> Void) {
        handler = action
        super.init(title: title, action: #selector(performAction), keyEquivalent: key)
        target = self
        if let checked { state = checked ? .on : .off }
    }
    required init(coder: NSCoder) { fatalError("ActionItem is constructed in code") }
    @objc private func performAction() { handler() }
}

@MainActor
final class PulseMenu: NSObject, NSMenuDelegate {
    private let studio: Studio
    private let show: (StudioPage) -> Void
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu(title: "PULSE")

    init(studio: Studio, show: @escaping (StudioPage) -> Void) {
        self.studio = studio
        self.show = show
        super.init()
        let mark = NSImage(size: NSSize(width: 19, height: 16), flipped: false) { _ in
            let points = [
                NSPoint(x: 1, y: 8), NSPoint(x: 4, y: 8), NSPoint(x: 6.2, y: 12.2),
                NSPoint(x: 8.8, y: 2), NSPoint(x: 11.9, y: 14.2),
                NSPoint(x: 14.5, y: 8), NSPoint(x: 18, y: 8)
            ]
            let path = NSBezierPath()
            path.move(to: points[0])
            points.dropFirst().forEach { path.line(to: $0) }
            path.lineWidth = 1.8
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        mark.isTemplate = true
        mark.accessibilityDescription = "Pulse"
        item.button?.image = mark
        item.button?.toolTip = "PULSE · Desktop audio"
        item.button?.setAccessibilityLabel("PULSE menu")
        item.menu = menu
        menu.autoenablesItems = false
        menu.delegate = self
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        menu.removeAllItems()
        let state = NSMenuItem(title: "Pulse · " + studio.statusText,action: nil,keyEquivalent: "")
        state.isEnabled = false
        menu.addItem(state)
        menu.addItem(ActionItem("Settings…", key: ",") { [show] in show(.overview) })
        menu.addItem(.separator())
        let p = studio.prefs
        menu.addItem(ActionItem("Enable PULSE",checked: p.enabled) { [studio] in studio.prefs.enabled.toggle() })
        if !p.captureRequested {
            menu.addItem(ActionItem("Connect System Audio…") { [show] in show(.general) })
        }
        let pause = ActionItem(studio.paused ? "Resume Effects" : "Pause Effects") { [studio] in studio.paused.toggle() }
        pause.isEnabled = p.enabled && (p.captureRequested || p.lyrics)
        menu.addItem(pause)
        menu.addItem(.separator())
        toggle("Dynamic Notch", \.notch, in: menu)
        toggle("Edge Glow", \.glow, in: menu)
        menu.addItem(ActionItem("Live Lyrics", checked: p.lyrics) { [studio, show] in
            studio.prefs.lyrics.toggle()
            if studio.prefs.lyrics && !studio.prefs.metadata { show(.lyrics) }
        })
        if p.lyrics {
            menu.addItem(ActionItem("Lyrics Settings…") { [show] in show(.lyrics) })
        }
        menu.addItem(.separator())
        let presets = submenu("Visual Preset")
        for value in GlowPreset.allCases {
            presets.addItem(ActionItem(value.rawValue.capitalized,checked: p.preset == value.rawValue) { [studio] in studio.prefs.apply(value) })
        }
        let colours = submenu("Colour Palette")
        for source in ColourSource.allCases {
            colours.addItem(ActionItem(source.label,checked: p.colourSource == source) { [studio] in studio.prefs.colourSource = source })
        }
        colours.addItem(.separator())
        colours.addItem(ActionItem("Edit Custom Colours…") { [studio,show] in studio.prefs.colourSource = .custom; show(.glow) })
        let response = submenu("Audio Sensitivity")
        for gain in [0.5,1.0,1.5,2.0,3.0] {
            response.addItem(ActionItem(String(format: "%.1f×", gain), checked: abs(gain-p.sensitivity)<0.01) { [studio] in studio.prefs.sensitivity = gain })
        }
        response.addItem(ActionItem("Adjust…") { [show] in show(.general) })
        let light = submenu("Glow Intensity")
        for n in [25,50,75,100] {
            light.addItem(ActionItem(String(n) + "%",checked: Int((p.intensity*100).rounded()) == n) { [studio] in studio.prefs.intensity = Double(n)/100 })
        }
        light.addItem(ActionItem("Adjust…") { [show] in show(.glow) })
        let displays = submenu("Displays")
        displays.addItem(ActionItem("All Displays",checked: p.display == "all") { [studio] in studio.prefs.display = "all" })
        for screen in studio.screens {
            displays.addItem(ActionItem(screen.localizedName,checked: p.display == screen.pulseID) { [studio] in studio.prefs.display = screen.pulseID })
        }
        menu.addItem(.separator())
        toggle("Battery Saver",\.batterySaver,in: menu)
        let login = studio.loginStatus == .enabled || studio.loginStatus == .requiresApproval
        menu.addItem(ActionItem("Start at Login",checked: login) { [studio,show] in
            studio.toggleLogin(!login)
            if studio.loginFeedback != nil || studio.loginStatus == .requiresApproval { show(.general) }
        })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Quit PULSE",key: "q") { NSApp.terminate(nil) })
    }
    private func toggle(_ title: String, _ key: WritableKeyPath<Preferences,Bool>, in menu: NSMenu) {
        menu.addItem(ActionItem(title,checked: studio.prefs[keyPath: key]) { [studio] in studio.prefs[keyPath: key].toggle() })
    }
    private func submenu(_ title: String) -> NSMenu {
        let item = NSMenuItem(title: title,action: nil,keyEquivalent: "")
        let child = NSMenu(title: title)
        child.autoenablesItems = false
        item.submenu = child
        menu.addItem(item)
        return child
    }
}
