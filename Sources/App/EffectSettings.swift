import AppKit
import ServiceManagement
import SwiftUI

struct GlowSettings: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            let c = studio.configuration()
            GlowPreview(configuration: c)
            PanelSegments(label: "Glow preset", options: GlowPreset.allCases.map(\.rawValue),
                          selection: Binding(get: { studio.prefs.preset }, set: {
                              if let preset = GlowPreset(rawValue: $0) { studio.prefs.apply(preset) }
                          }), title: { $0.capitalized })
        }
        VStack(alignment: .leading, spacing: 2) {
            Registry(text: "Motion").padding(.bottom, 5)
            PanelSegments(label: "Motion pattern", options: GlowMotion.allCases.map(\.rawValue),
                          selection: $studio.prefs.glowMotion,
                          title: { GlowMotion(rawValue: $0)?.label ?? "" })
            DialRow(title: "Flow speed", value: $studio.prefs.glowSpeed, range: 0.25...2, unit: "×")
            Registry(text: "Light").padding(.top, 8).padding(.bottom, 5)
            DialRow(title: "Thickness",value: $studio.prefs.thickness,range: 4...100,unit: " pt")
            DialRow(title: "Brightness",value: $studio.prefs.brightness,range: 0...1)
            DialRow(title: "Softness",value: $studio.prefs.softness,range: 0...1)
            DialRow(title: "Intensity",value: $studio.prefs.intensity,range: 0...1)
        }.modifier(StudioSettingsSurface())
        ColourSettings(studio: studio)
    }
}

/// Renders a representative audio signal using the same shader as the desktop overlay.
private struct GlowPreview: View {
    let configuration: VisualConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Registry(text: "Edge Glow Preview")
                Spacer()
                Text("Sample audio").font(.system(size: 11)).foregroundStyle(Ink.subtle)
            }
            GeometryReader { proxy in
                let width: CGFloat = 900
                let height: CGFloat = 560
                let scale = min(proxy.size.width / width, proxy.size.height / height)
                ZStack {
                    let screen = RoundedRectangle(cornerRadius: 9)
                    ZStack {
                        screen.fill(Ink.base)
                        GlowPreviewRenderer(configuration: configuration)
                    }
                    .clipShape(screen)
                    .padding(5)
                }
                .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 14))
                .overlay {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Ink.paper.opacity(0.17), lineWidth: 2)
                }
                .frame(width: width, height: height)
                .scaleEffect(max(0, scale))
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
            .frame(height: 208)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Edge Glow preview using sample audio")
    }
}

private struct GlowPreviewRenderer: NSViewRepresentable {
    let configuration: VisualConfiguration

    private var previewConfiguration: VisualConfiguration {
        var result = configuration
        result.glowEnabled = true
        result.batterySaver = true
        // The thumbnail loses the faintest edge light at reduced scale.
        // Adjust display exposure only; zero brightness and intensity stay zero.
        if result.preset == .minimal {
            result.intensity = min(1, result.intensity * 1.8)
        }
        return result
    }

    func makeNSView(context: Context) -> NSView {
        EffectMetalView(configuration: previewConfiguration) ?? NSView()
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard let glow = view as? EffectMetalView else { return }
        glow.update(previewConfiguration)
        glow.receive(AudioFrame(subBass: 0.40, bass: 0.54, lowMids: 0.31, mids: 0.36,
                                highMids: 0.22, treble: 0.27, energy: 0.48, isSilent: false))
        glow.redraw()
    }

    static func dismantleNSView(_ view: NSView, coordinator: ()) {
        if let glow = view as? EffectMetalView {
            glow.isPaused = true
            glow.releaseDrawables()
        }
    }
}

struct ColourSettings: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Registry(text: "Palette")
            ControlLine("Colour source") {
                Picker("Colour source",selection: $studio.prefs.colourSource) {
                    ForEach(ColourSource.allCases,id: \.self) { Text($0.label).tag($0) }
                }.labelsHidden().frame(width: 123)
            }
            if studio.prefs.colourSource == .custom {
                HStack(spacing: 22) {
                    ColorPicker("Primary",selection: colour(\.primary),supportsOpacity: false)
                    ColorPicker("Secondary",selection: colour(\.secondary),supportsOpacity: false)
                    Spacer()
                }.font(.system(size: 12)).padding(.bottom, 6)
            } else if studio.prefs.colourSource == .artwork {
                Caption(text: studio.prefs.metadata ? "Uses the Studio palette until a player supplies artwork." : "Connect a music player in Dynamic Notch to use its artwork. The Studio palette is active meanwhile.")
            }
            Rule()
            Toggle("Animate the gradient with playback",isOn: $studio.prefs.animatedGradient).toggleStyle(.switch).controlSize(.small)
                .font(.system(size: 13)).padding(.top, 4)
        }.modifier(StudioSettingsSurface())
    }
    func colour(_ path: WritableKeyPath<Preferences, RGB>) -> Binding<Color> {
        Binding(get: { Color(nsColor: studio.prefs[keyPath: path].native) },
                set: { studio.prefs[keyPath: path] = RGB(NSColor($0)) })
    }
}

struct NotchSettings: View {
    @ObservedObject var studio: Studio
    @ObservedObject var music: MusicController
    @State private var expandedPreview = true

    private var previewScreen: NSScreen? {
        studio.selectedScreens.first ?? NSScreen.main
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 14) {
                Registry(text: "Notch Preview")
                Spacer(minLength: 0)
                PanelSegments(label: "Notch preview size", options: [false, true],
                              selection: $expandedPreview, title: { $0 ? "Expanded" : "Compact" })
                    .frame(width: 168)
            }
            GeometryReader { proxy in
                let neck = cameraWidth
                let dockHeight = neck > 0 ? previewScreen?.safeAreaInsets.top ?? 0 : 0
                let baseWidth: CGFloat = neck > 0 ? max(230, min(neck + 74, 310)) : 220
                let fullWidth: CGFloat = neck > 0 ? min((previewScreen?.frame.width ?? 550) - 32, max(500, neck + 260)) : 350
                let width = min(proxy.size.width, expandedPreview ? fullWidth : baseWidth)
                let height: CGFloat = expandedPreview ? (music.track == nil ? 128 : 154) : (neck > 0 ? dockHeight : 38)
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 17).fill(Ink.paper.opacity(0.075))
                    NotchPreviewFace(neck: neck, dockHeight: dockHeight, expanded: expandedPreview,
                                     track: music.track, artwork: music.artwork, accent: music.palette.first)
                        .frame(width: width, height: height)
                        .padding(.top, neck > 0 ? 0 : 12)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .clipShape(RoundedRectangle(cornerRadius: 17))
            }
            .frame(height: 168)
            .accessibilityLabel(expandedPreview ? "Expanded notch preview" : "Compact notch preview")
            Caption(text: "Preview only. Hover over your actual notch to open playback controls.")
        }
        VStack(alignment: .leading,spacing: 6) {
            Registry(text: "Playback")
            ControlLine("Connect music players",note: "Show artwork and track details, and control Spotify and Music. Each running player can request Automation access.") {
                Toggle("Connect music players",isOn: $studio.prefs.metadata).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            if music.automationDenied {
                HStack {
                    Button("Automation Settings") { studio.openPrivacy(automation: true) }
                    Button("Retry Connection") { music.refresh() }
                }
            }
            Rule()
            ControlLine("Current source") {
                Text(music.track?.source.name ?? "System audio").font(.system(size: 12)).foregroundStyle(Ink.accent)
            }
            Caption(text: "Browsers and other apps drive the waveform through system audio. Track details and transport controls appear when a connected player supplies them.")
        }.modifier(StudioSettingsSurface())
    }

    private var cameraWidth: CGFloat {
        guard let screen = previewScreen, screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
              !left.isEmpty, !right.isEmpty else { return 0 }
        return max(0, right.minX - left.maxX)
    }

}

/// Uses the same drawing and sizing model as the overlay without wiring playback actions.
private struct NotchPreviewFace: NSViewRepresentable {
    var neck: CGFloat
    var dockHeight: CGFloat
    var expanded: Bool
    var track: PlayingTrack?
    var artwork: NSImage?
    var accent: NSColor?

    func makeNSView(context: Context) -> NotchFace {
        NotchFace(frame: .zero)
    }

    func updateNSView(_ face: NotchFace, context: Context) {
        face.dockWidth = neck
        face.dockHeight = dockHeight
        face.track = track
        face.artwork = artwork
        face.accent = accent ?? NSColor(srgbRed: 0.71, green: 0.81, blue: 0.90, alpha: 1)
        face.bands = [0.44, 0.65, 0.39, 0.44, 0.24, 0.32]
        face.expansion = expanded ? 1 : 0
    }
}

struct GeneralSettings: View {
    @ObservedObject var studio: Studio
    @State private var confirmsReset = false
    var body: some View {
        VStack(alignment: .leading,spacing: 2) {
            Registry(text: "System").padding(.bottom, 6)
            ControlLine("Enable PULSE") { Toggle("Enable PULSE",isOn: $studio.prefs.enabled).labelsHidden() }
            Rule()
            ControlLine("Start at login") {
                Toggle("Start at login",isOn: Binding(get: { studio.loginStatus == .enabled || studio.loginStatus == .requiresApproval },set: studio.toggleLogin)).labelsHidden()
            }
            if let issue = studio.loginFeedback { Caption(text: issue).padding(.vertical, 6) }
            if studio.loginStatus == .requiresApproval {
                Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }
            Rule()
            ControlLine("Battery saver",note: "Lower the effects’ frame rate and render resolution.") {
                Toggle("Battery saver",isOn: $studio.prefs.batterySaver).labelsHidden()
            }
            Rule()
            ControlLine("Display") {
                Picker("Display",selection: $studio.prefs.display) {
                    Text("All displays").tag("all")
                    ForEach(studio.screens,id: \.pulseID) { Text($0.localizedName).tag($0.pulseID) }
                    if studio.prefs.display != "all" && studio.selectedScreens.isEmpty {
                        Text("Disconnected display").tag(studio.prefs.display)
                    }
                }.labelsHidden().frame(maxWidth: 200)
            }
        }.toggleStyle(.switch).controlSize(.small).modifier(StudioSettingsSurface())
        VStack(alignment: .leading,spacing: 7) {
            Registry(text: "System audio")
            DialRow(title: "Sensitivity",value: $studio.prefs.sensitivity,range: 0.25...3,unit: "×")
            Rule()
            ControlLine("Audio connection",note: studio.statusText) {
                Button(studio.prefs.captureRequested ? "Reconnect" : "Enable Audio") { studio.connectAudio() }
            }
            if case .failed(let reason) = studio.captureStatus { Caption(text: reason) }
            Caption(text: "If the meter stays silent during playback, allow PULSE in Privacy & Security → Screen & System Audio Recording, then reconnect or reopen the app.")
            HStack {
                Button("Audio Privacy Settings…") { studio.openPrivacy() }
                if studio.prefs.captureRequested {
                    Button("Disconnect") { studio.prefs.captureRequested = false }
                }
            }.padding(.top, 4)
            if let error = studio.visuals.renderingError { Caption(text: error) }
        }.modifier(StudioSettingsSurface())
        ControlLine("Restore defaults", note: "Reset the effects and lyric appearance.") {
            Button("Reset All Settings…") { confirmsReset = true }
                .alert("Reset all PULSE settings?", isPresented: $confirmsReset) {
                    Button("Cancel", role: .cancel) {}
                    Button("Reset All Settings", role: .destructive) { studio.resetSettings() }
                } message: {
                    Text("Restores the default effect settings and lyric appearance. Your audio and music connections, lyric sources, imported files and login item are kept.")
                }
        }
    }
}
