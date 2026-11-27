import AppKit
import SwiftUI

enum Ink {
    static let base = Color(red: 13/255, green: 12/255, blue: 11/255)
    static let sidebar = Color(red: 33/255, green: 29/255, blue: 25/255)
    static let paper = Color(red: 245/255, green: 237/255, blue: 228/255)
    static let accent = Color(red: 1, green: 92/255, blue: 40/255)
    static let subtle = paper.opacity(0.65)
    static let line = paper.opacity(0.15)
}

enum PulseBrand {
    static let artwork: NSImage? = Bundle.main.url(forResource: "PulseLogo", withExtension: "png")
        .flatMap(NSImage.init(contentsOf:))
}

struct BrandImage: View {
    var size: CGFloat
    var body: some View {
        if let artwork = PulseBrand.artwork {
            Image(nsImage: artwork).resizable().interpolation(.high).scaledToFit()
                .frame(width: size, height: size)
                .accessibilityLabel("Pulse")
        }
    }
}

struct Registry: View {
    var text: String
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .medium, design: .monospaced))
            .tracking(1.2).foregroundStyle(Ink.subtle)
    }
}

struct PanelSegments<Value: Hashable>: View {
    let label: String
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String

    var body: some View {
        HStack(spacing: 1) {
            ForEach(options, id: \.self) { option in
                Button { selection = option } label: {
                    Text(title(option)).font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .foregroundStyle(selection == option ? Ink.base : Ink.paper)
                        .background(selection == option ? Ink.paper : Ink.sidebar)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityAddTraits(selection == option ? [.isSelected] : [])
            }
        }
        .padding(1).background(Ink.line)
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}

/// A measured grid for the studio artwork and live input display.
struct GraphPaper: View {
    var body: some View {
        Canvas { ctx, size in
            var path = Path()
            for x in stride(from: 0, to: size.width, by: 28) {
                path.move(to: CGPoint(x: x,y: 0)); path.addLine(to: CGPoint(x: x,y: size.height))
            }
            for y in stride(from: 0, to: size.height, by: 28) {
                path.move(to: CGPoint(x: 0,y: y)); path.addLine(to: CGPoint(x: size.width,y: y))
            }
            ctx.stroke(path, with: .color(.white.opacity(0.038)), lineWidth: 0.7)
        }.accessibilityHidden(true)
    }
}

struct WelcomeView: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 22) {
                BrandImage(size: 100)
                Text("Audio-reactive desktop")
                    .font(.system(size: 34, weight: .heavy)).tracking(-1.5)
                Spacer()
            }.padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Ink.sidebar)
            Rectangle().fill(Ink.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 17) {
                Registry(text: "System audio")
                Text("Connect your sound.").font(.system(size: 31, weight: .medium)).tracking(-1)
                Text("Let PULSE respond to the music, videos and other sound playing on your Mac. macOS will ask for permission to access system audio.")
                    .font(.system(size: 14)).foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 550, alignment: .leading)
                Label("Audio is analyzed in memory on this Mac.", systemImage: "lock")
                    .font(.system(size: 12)).foregroundStyle(Ink.accent).padding(.top, 2)
                HStack(spacing: 15) {
                    Button("Enable System Audio") { studio.finishSetup(connect: true) }
                        .buttonStyle(.borderedProminent).tint(Ink.accent).foregroundStyle(.black).keyboardShortcut(.defaultAction)
                    Button("Set Up Later") { studio.finishSetup(connect: false) }.buttonStyle(.link).foregroundStyle(.secondary)
                }.controlSize(.large).padding(.top, 5)
            }.padding(.horizontal, 42).padding(.vertical, 31)
        }
        .background(Ink.base)
    }
}

struct StudioRoot: View {
    @ObservedObject var studio: Studio
    var body: some View {
        Group {
            if studio.prefs.setupFinished { StudioWindow(studio: studio) }
            else { WelcomeView(studio: studio) }
        }
        .preferredColorScheme(.dark)
        .tint(Ink.accent)
        .frame(minWidth: 700, minHeight: 475)
    }
}

struct StudioWindow: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                BrandImage(size: 36).padding(.trailing, 6)
                ForEach(StudioPage.allCases) { page in navigation(page) }
                Spacer(minLength: 10)
                Circle().fill(studio.signalActive ? Ink.accent : Ink.subtle).frame(width: 5, height: 5)
                Text(studio.statusText).lineLimit(1).font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Ink.subtle).frame(maxWidth: 135, alignment: .leading)
            }.padding(.horizontal, 17).padding(.vertical, 7).background(Ink.sidebar)
            Rule()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        Text(studio.page.rawValue).font(.system(size: 35, weight: .heavy)).tracking(-1.7)
                        Spacer()
                        if let key = effectKey {
                            Toggle("Enable " + studio.page.rawValue, isOn: $studio.prefs[dynamicMember: key])
                                .toggleStyle(.switch).labelsHidden().controlSize(.small)
                        }
                    }
                    Rule()
                    switch studio.page {
                    case .overview: OverviewView(studio: studio)
                    case .glow: GlowSettings(studio: studio)
                    case .notch: NotchSettings(studio: studio, music: studio.music)
                    case .lyrics: LyricSettings(studio:studio, controller:studio.lyrics, music:studio.music)
                    case .general: GeneralSettings(studio: studio)
                    }
                }.padding(.horizontal, 30).padding(.top, 24).padding(.bottom, 28).frame(maxWidth: .infinity, alignment: .leading)
            }.background(Ink.base).id(studio.page)
        }
    }
    var effectKey: WritableKeyPath<Preferences, Bool>? {
        switch studio.page {
        case .notch: return \.notch
        case .glow: return \.glow
        case .lyrics: return \.lyrics
        default: return nil
        }
    }
    func navigation(_ page: StudioPage) -> some View {
        let selected = studio.page == page
        return Button { studio.page = page } label: {
            Text(page.rawValue)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Ink.paper : Ink.subtle)
                .padding(.horizontal, 8).frame(height: 31)
                .background(alignment: .bottom) {
                    if selected { Rectangle().fill(Ink.accent).frame(height: 2) }
                }
                .contentShape(Rectangle())
        }.buttonStyle(.borderless).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct Rule: View { var body: some View { Rectangle().fill(Ink.line).frame(height: 1) } }
struct Caption: View {
    var text: String
    var body: some View { Text(text).font(.system(size: 12)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
}
struct ControlLine<Control: View>: View {
    var title: String
    var note: String?
    @ViewBuilder var control: () -> Control
    init(_ title: String, note: String? = nil, @ViewBuilder control: @escaping () -> Control) {
        self.title = title; self.note = note; self.control = control
    }
    var body: some View {
        HStack(spacing: 15) {
            VStack(alignment: .leading,spacing: 4) {
                Text(title).font(.system(size: 13,weight: .medium))
                if let note { Caption(text: note) }
            }
            Spacer(minLength: 6)
            control()
        }.padding(.vertical, 9)
    }
}
struct DialRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var unit = "%"
    var body: some View {
        HStack(spacing: 14) {
            Text(title).font(.system(size: 12.5)).frame(width: 93,alignment: .leading)
            Slider(value: $value, in: range).controlSize(.small).tint(Ink.accent).accessibilityLabel(title)
            Text(readout).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Ink.paper)
                .frame(width: 48,alignment: .trailing).monospacedDigit()
        }.padding(.vertical, 3)
    }
    var readout: String {
        if unit == "×" { return String(format: "%.2f×",value) }
        return String(Int((unit == "%" ? value*100 : value).rounded())) + unit
    }
}

struct OverviewView: View {
    @ObservedObject var studio: Studio
    var body: some View {
        InputMonitor(studio: studio)
        if !studio.prefs.captureRequested {
            ControlLine("System audio", note: "Enable access to start the desktop effects.") {
                Button("Enable Audio") { studio.connectAudio() }
            }
        } else if case .failed(let reason) = studio.captureStatus {
            VStack(alignment: .leading, spacing: 10) {
                Caption(text: reason)
                HStack {
                    Button("Audio Privacy Settings") { studio.openPrivacy() }
                    Button("Retry") { studio.connectAudio() }
                }
            }
        }
        VStack(alignment: .leading, spacing: 0) {
            Registry(text: "Desktop effects").padding(.bottom, 7)
            effect(.notch, "Track details and playback controls", $studio.prefs.notch)
            Rule()
            effect(.glow, "Ambient light around your display", $studio.prefs.glow)
            Rule()
            effect(.lyrics, "Synchronized lyrics from timed LRC", $studio.prefs.lyrics)
        }
        HStack {
            Label(studio.prefs.preset.capitalized, systemImage: "dial.medium").foregroundStyle(.secondary)
            Spacer()
            if !studio.prefs.enabled {
                Button("Turn On PULSE") { studio.prefs.enabled = true }
            } else {
                Button(studio.paused ? "Resume Effects" : "Pause Effects") { studio.paused.toggle() }
            }
        }.font(.system(size: 12))
    }
    private func effect(_ page: StudioPage, _ description: String, _ binding: Binding<Bool>) -> some View {
        HStack(spacing: 13) {
            Button { studio.page = page } label: {
                HStack(spacing: 13) {
                    Image(systemName: page.symbol).font(.system(size: 17)).frame(width: 29).foregroundStyle(Ink.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(page.rawValue).font(.system(size: 13,weight: .medium))
                        Caption(text: description)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.tertiary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Toggle(page.rawValue, isOn: binding).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.padding(.vertical, 11)
    }
}

struct InputMonitor: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Registry(text: "System input")
                Spacer()
                Text(studio.statusText).font(.system(size: 10,design: .monospaced)).foregroundStyle(Ink.accent)
            }
            TimelineView(.animation(minimumInterval: studio.prefs.batterySaver ? 1/12 : 1/24, paused: !studio.signalActive)) { _ in
                let frame = studio.audio.snapshot()
                let levels = [frame.subBass,frame.bass,frame.lowMids,frame.mids,frame.highMids,frame.treble]
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(0..<6,id: \.self) { i in
                        VStack(alignment: .leading,spacing: 6) {
                            Canvas { ctx, size in
                                for j in 0..<12 {
                                    let active = Double(j) < Double(levels[i])*12
                                    let rect = CGRect(x: 0,y: size.height - CGFloat(j+1)*size.height/12,
                                                      width: size.width,height: max(1,size.height/12-1.3))
                                    ctx.fill(Path(rect),with: .color(active ? Ink.accent.opacity(0.60+Double(j)/30) : .white.opacity(0.055)))
                                }
                            }.frame(height: 51)
                            Text(["SUB","BASS","LO MID","MID","HI MID","AIR"][i])
                                .font(.system(size: 8,design: .monospaced)).foregroundStyle(Ink.subtle)
                        }
                    }
                }
            }
        }.padding(16).background(Color(red: 0.084,green: 0.105,blue: 0.104))
        .overlay(Rectangle().strokeBorder(Ink.line, lineWidth: 1))
        .accessibilityElement(children: .ignore).accessibilityLabel("Six-band input meter. " + studio.statusText)
    }
}
