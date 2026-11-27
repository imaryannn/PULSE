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
        }
        ColourSettings(studio: studio)
    }
}

/// Low-rate settings preview. The desktop effect continues to use the Metal renderer.
private struct GlowPreview: View {
    let configuration: VisualConfiguration
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduceMotion || !configuration.animatedGradient)) { clock in
            let time = reduceMotion ? 0 : clock.date.timeIntervalSinceReferenceDate - 800_000_000
            let orbit = configuration.glowMotion == .orbit
            let ripple = configuration.glowMotion == .ripple
            let rate = orbit ? 0.31 : ripple ? 0.23 : 0.15
            let phase = (time * configuration.glowSpeed * rate).truncatingRemainder(dividingBy: 1)
            let light = configuration.brightness * configuration.intensity
            let colors = [Color(nsColor: configuration.primaryColor), Color(nsColor: configuration.secondaryColor)]
            let thickness = max(1, configuration.thickness * 0.09)
            ZStack {
                Ink.sidebar
                GraphPaper()
                Rectangle().strokeBorder(
                    AngularGradient(colors: orbit ? [colors[0], .clear, .clear, colors[1], colors[0]]
                                    : ripple ? [colors[0], .clear, colors[1], .clear, colors[0]]
                                    : [colors[0], colors[1].opacity(0.25), colors[1], colors[0]],
                                    center: .center, angle: .degrees(phase * 360)),
                    lineWidth: thickness
                )
                .blur(radius: configuration.softness * 5)
                .opacity(light)
                .padding(2)
                Text(configuration.preset.rawValue.uppercased())
                    .font(.system(size: 23, weight: .heavy)).tracking(-0.4)
            }
        }
        .frame(height: 72).clipped()
        .accessibilityLabel("Sample lighting preview")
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
        }
    }
    func colour(_ path: WritableKeyPath<Preferences, RGB>) -> Binding<Color> {
        Binding(get: { Color(nsColor: studio.prefs[keyPath: path].native) },
                set: { studio.prefs[keyPath: path] = RGB(NSColor($0)) })
    }
}

struct NotchSettings: View {
    @ObservedObject var studio: Studio
    @ObservedObject var music: MusicController
    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            ZStack {
                Ink.sidebar
                GraphPaper()
                VStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 8).fill(.black).frame(width: 121,height: 24).offset(y: -6)
                    HStack(spacing: 9) {
                        if let image = music.artwork {
                            Image(nsImage: image).resizable().scaledToFill().frame(width: 26,height: 26).clipShape(RoundedRectangle(cornerRadius: 5))
                        } else {
                            Image(systemName: "music.note").foregroundStyle(Ink.accent).frame(width: 26,height: 26)
                        }
                        VStack(alignment: .leading,spacing: 2) {
                            Text(music.track?.title ?? "System playback").font(.system(size: 11,weight: .semibold)).lineLimit(1)
                            Text(music.track?.artist ?? "Compact layout").font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                        }.frame(maxWidth: 135,alignment: .leading)
                    }.padding(.horizontal, 15).padding(.vertical, 8).background(Capsule().fill(.black))
                    Spacer()
                }
                VStack { Spacer(); Registry(text: "Notch layout").padding(.bottom, 11) }
            }.frame(height: 123).clipped()
            Caption(text: "Hover over the camera cutout to reveal the player. Move away to hide it. Displays without a cutout use a floating pill below the menu bar.")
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
        }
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
        }.toggleStyle(.switch).controlSize(.small)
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
        }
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
