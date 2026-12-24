import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum Ink {
    static let base = Color(red: 13/255, green: 12/255, blue: 11/255)
    static let sidebar = Color(red: 33/255, green: 29/255, blue: 25/255)
    static let paper = Color(red: 245/255, green: 237/255, blue: 228/255)
    static let accent = Color(red: 1, green: 92/255, blue: 40/255)
    static let subtle = paper.opacity(0.65)
    static let line = paper.opacity(0.15)
}

enum PulseBrand {
    static let barHeights: [CGFloat] = [7, 14, 23, 17, 9]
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
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                Button { selection = option } label: {
                    Text(title(option))
                        .font(.system(size: 11, weight: selection == option ? .semibold : .medium))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 3)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .foregroundStyle(selection == option ? Ink.paper : Ink.subtle)
                        .background {
                            if selection == option {
                                RoundedRectangle(cornerRadius: 7).fill(Ink.paper.opacity(0.14))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Ink.paper.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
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
                Text("Music and tools for your Mac")
                    .font(.system(size: 34, weight: .heavy)).tracking(-1.5)
                Spacer()
            }.padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Ink.sidebar)
            Rectangle().fill(Ink.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 17) {
                Registry(text: "System audio")
                Text("Connect your sound.").font(.system(size: 31, weight: .medium)).tracking(-1)
                Text("Connect system audio for Live Lyrics, Edge Glow, and playback in your Island. You can use Calendar, timers, the Teleprompter, and File Actions without enabling audio.")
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
    var chooseFiles: (StudioFileKind) -> Void

    var body: some View {
        Group {
            if studio.prefs.setupFinished { StudioWindow(studio: studio, chooseFiles: chooseFiles) }
            else { WelcomeView(studio: studio) }
        }
        .preferredColorScheme(.dark)
        .tint(Ink.accent)
        .frame(minWidth: 700, minHeight: 475)
    }
}

struct StudioWindow: View {
    @ObservedObject var studio: Studio
    var chooseFiles: (StudioFileKind) -> Void

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    HStack(spacing: 3) {
                        ForEach(Array(PulseBrand.barHeights.enumerated()), id: \.offset) { bar in
                            Capsule().fill(Ink.paper.opacity(0.86))
                                .frame(width: 2.5, height: bar.element)
                        }
                    }
                    .accessibilityHidden(true)
                    Text("PULSE").font(.system(size: 15, weight: .bold)).tracking(2)
                }
                .padding(.horizontal, 12).padding(.vertical, 15)
                navigation(.overview)
                sidebarGroup("ISLAND", pages: [.tools, .files])
                sidebarGroup("AUDIO & EFFECTS", pages: [.notch, .lyrics, .glow])
                Spacer(minLength: 8)
                Rule().padding(.horizontal, 9)
                navigation(.general)
            }
            .padding(10)
            .frame(width: 168)
            .modifier(StudioGlassChrome())
            .padding(.leading, 12).padding(.vertical, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if studio.page != .overview {
                        HStack(alignment: .center, spacing: 14) {
                            Image(systemName: studio.page.symbol)
                                .font(.system(size: 19, weight: .medium))
                                .foregroundStyle(Ink.paper)
                                .frame(width: 42, height: 42)
                                .background(Ink.paper.opacity(0.075), in: RoundedRectangle(cornerRadius: 11))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(studio.page.rawValue).font(.system(size: 30, weight: .bold)).tracking(-1)
                                Text(studio.page.subtitle).font(.system(size: 12)).foregroundStyle(Ink.subtle)
                            }
                            Spacer(minLength: 9)
                            if let key = effectKey {
                                Toggle("Enable " + studio.page.rawValue, isOn: $studio.prefs[dynamicMember: key])
                                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    switch studio.page {
                    case .overview: OverviewView(studio: studio)
                    case .tools: StudioToolsPage(studio: studio)
                    case .files: StudioFilesPage(studio: studio, chooseFiles: chooseFiles)
                    case .glow: GlowSettings(studio: studio)
                    case .notch:
                        InputMonitor(studio: studio)
                        AudioConnectionNotice(studio: studio)
                        NotchSettings(studio: studio, music: studio.music)
                    case .lyrics: LyricSettings(studio:studio, controller:studio.lyrics, music:studio.music)
                    case .general: GeneralSettings(studio: studio)
                    }
                }.padding(.horizontal, 30).padding(.top, 24).padding(.bottom, 28).frame(maxWidth: .infinity, alignment: .leading)
            }.id(studio.page)
        }.background(Ink.base)
    }
    var effectKey: WritableKeyPath<Preferences, Bool>? {
        switch studio.page {
        case .notch: return \.notch
        case .glow: return \.glow
        case .lyrics: return \.lyrics
        default: return nil
        }
    }
    private func sidebarGroup(_ title: String, pages: [StudioPage]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 9, weight: .semibold)).tracking(0.8)
                .foregroundStyle(.tertiary).padding(.leading, 10).padding(.bottom, 3)
            ForEach(pages) { navigation($0) }
        }.padding(.top, 11)
    }

    func navigation(_ page: StudioPage) -> some View {
        let selected = studio.page == page
        return Button { studio.page = page } label: {
            Label(page.rawValue, systemImage: page.symbol)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Ink.paper : Ink.subtle)
                .lineLimit(1)
                .padding(.horizontal, 10).frame(height: 33)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 8).fill(Ink.paper.opacity(0.13))
                    }
                }
                .contentShape(Rectangle())
        }.buttonStyle(.borderless).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private extension StudioPage {
    var subtitle: String {
        switch self {
        case .notch: return "Music, quick tools, and file actions at the top of your display"
        case .glow: return "Sound-reactive light around the edge of your display"
        case .lyrics: return "Style and sync lyrics to what’s playing"
        case .general: return "Manage PULSE, connected displays, and system audio"
        case .overview: return "Island tools, playback, and desktop effects"
        case .tools: return "Open an everyday tool directly in your Island."
        case .files: return "Edit and convert files on this Mac."
        }
    }
}

struct StudioSettingsSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.paper.opacity(0.047), in: RoundedRectangle(cornerRadius: 17))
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
            StudioLevelControl(title: title, value: $value, range: range)
            Text(readout).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Ink.paper)
                .frame(width: 48,alignment: .trailing).monospacedDigit()
        }.padding(.vertical, 3)
    }
    var readout: String {
        if unit == "×" { return String(format: "%.2f×",value) }
        return String(Int((unit == "%" ? value*100 : value).rounded())) + unit
    }
}

enum StudioFileKind: String, CaseIterable, Identifiable {
    case mixed = "Any supported files", images = "Images", pdf = "PDFs", media = "Video"
    var id: Self { self }
    var symbol: String {
        switch self { case .mixed: "document.on.document"; case .images: "photo"; case .pdf: "doc.richtext"; case .media: "film" }
    }
    var types: [UTType] {
        switch self { case .mixed: [.image, .pdf, .movie]; case .images: [.image]; case .pdf: [.pdf]; case .media: [.movie] }
    }
    var actions: String {
        switch self {
        case .mixed: "Select images, PDFs and videos together"
        case .images: "Batch PDF, PNG, JPEG and resize; custom crop"
        case .pdf: "Merge, split, rotate, extract pages, PNG and JPEG"
        case .media: "Filmstrip trim, MP3 audio extraction, H.264, HEVC and 720p"
        }
    }
}

struct OverviewView: View {
    @ObservedObject var studio: Studio

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Registry(text: "The PULSE workspace")
            Text("Music, files,\nand everyday tools.")
                .font(.system(size: 39, weight: .semibold)).tracking(-1.65)
                .fixedSize(horizontal: false, vertical: true)
            Caption(text: "One Island at the top of your Mac. Hover to open it, swipe with two fingers to change tools, or drag in a file.")
            HStack(spacing: 8) {
                Image(systemName: "waveform").foregroundStyle(Ink.accent)
                Capsule().fill(.white.opacity(0.13)).frame(width: 28, height: 3)
                Spacer()
                Image(systemName: "calendar")
                Image(systemName: "timer").padding(.leading, 7)
                Image(systemName: "doc.on.doc").padding(.leading, 7)
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Ink.paper.opacity(0.75))
            .padding(.horizontal, 15)
            .frame(width: 200, height: 37)
            .background(.black, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
            .accessibilityHidden(true)
        }
        .padding(23)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 20).fill(Ink.paper.opacity(0.055))
                GraphPaper().clipShape(RoundedRectangle(cornerRadius: 20))
            }
        }
        VStack(alignment: .leading, spacing: 0) {
            Registry(text: "Explore PULSE").padding(.bottom, 4)
            overviewLink(.tools, "Calendar, Timer, Stopwatch, and Teleprompter")
            Rule()
            overviewLink(.files, "Crop images, work with PDFs, and trim or convert video")
            Rule()
            overviewLink(.notch, "Live audio, playback controls, and the Island")
            Rule()
            overviewLink(.lyrics, "Synced lyrics on your desktop")
            Rule()
            overviewLink(.glow, "Sound-reactive light around your screen")
        }
        if !studio.prefs.enabled {
            Button("Turn on PULSE") { studio.prefs.enabled = true }.buttonStyle(.borderedProminent)
        } else {
            Button(studio.paused ? "Resume Audio Effects" : "Pause Audio Effects") { studio.paused.toggle() }
                .buttonStyle(.bordered)
        }
    }

    private func overviewLink(_ page: StudioPage, _ detail: String) -> some View {
        Button { studio.page = page } label: {
            StudioFeatureLabel(title: page.rawValue, detail: detail, icon: page.symbol) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct StudioFeatureLabel<Trailing: View>: View {
    let title: String
    let detail: String
    let icon: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ink.accent)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Caption(text: detail)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 10)
    }
}

private struct StudioToolsPage: View {
    @ObservedObject var studio: Studio
    private var islandEnabled: Bool { studio.prefs.enabled && studio.prefs.notch }

    var body: some View {
        VStack(spacing: 0) {
            tool(.calendar, "See the month and events for the day you choose.")
            Rule()
            tool(.timer, "Start a countdown that keeps running when the Island closes.")
            Rule()
            tool(.stopwatch, "Track elapsed time and record laps.")
            Rule()
            tool(.prompter, "Paste a script, adjust scroll speed or text size, and mirror it.")
        }.modifier(StudioSettingsSurface())
        Caption(text: "Calendar events are read on this Mac only after you allow Calendar access.")
        if !islandEnabled { Caption(text: "Enable PULSE and Dynamic Notch in Music & Notch to open these tools.") }
    }

    private func tool(_ page: IslandTool, _ detail: String) -> some View {
        StudioFeatureLabel(title: page.rawValue, detail: detail, icon: page.icon) {
            Button("Open") { studio.notch.openTools(page: page) }
                .buttonStyle(.bordered).controlSize(.small)
                .accessibilityLabel("Open " + page.rawValue).disabled(!islandEnabled)
        }
    }
}

private struct StudioFilesPage: View {
    @ObservedObject var studio: Studio
    var chooseFiles: (StudioFileKind) -> Void
    private var islandEnabled: Bool { studio.prefs.enabled && studio.prefs.notch }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Drop files on the Island", systemImage: "arrow.down.to.line")
                .font(.system(size: 17, weight: .semibold))
            Caption(text: "Or choose one or more files below. PULSE groups them by type and only exports when you ask.")
        }.modifier(StudioSettingsSurface())
        VStack(spacing: 0) {
            ForEach(StudioFileKind.allCases) { kind in
                StudioFeatureLabel(title: kind.rawValue, detail: kind.actions, icon: kind.symbol) {
                    Button("Choose…") { chooseFiles(kind) }
                        .buttonStyle(.bordered).controlSize(.small)
                        .accessibilityLabel("Choose " + kind.rawValue)
                        .disabled(!islandEnabled)
                }
                if kind != .media { Rule() }
            }
        }
        Label("Exports stay on this Mac. Originals are kept.", systemImage: "lock")
            .font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.subtle)
        Caption(text: "Video and audio exports require FFmpeg.")
        if !islandEnabled { Caption(text: "Enable PULSE and Dynamic Notch in Music & Notch to open File Actions.") }
    }
}

private struct AudioConnectionNotice: View {
    @ObservedObject var studio: Studio

    var body: some View {
        if !studio.prefs.captureRequested {
            ControlLine("System audio", note: "Connect audio to enable playback effects.") {
                Button("Enable Audio") { studio.connectAudio() }
            }
        } else if case .failed(let reason) = studio.captureStatus {
            VStack(alignment: .leading, spacing: 8) {
                Caption(text: reason)
                HStack {
                    Button("Audio Privacy Settings") { studio.openPrivacy() }
                    Button("Retry") { studio.connectAudio() }
                }
            }
        }
    }
}

struct InputMonitor: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Live audio")
                        .font(.system(size: 20, weight: .semibold)).tracking(-0.4)
                    Text("System output").font(.system(size: 13)).foregroundStyle(Ink.subtle)
                }
                Spacer()
                HStack(spacing: 6) {
                    Circle().fill(studio.signalActive ? Ink.accent : Ink.subtle).frame(width: 5, height: 5)
                    Text(studio.statusText).font(.system(size: 11)).foregroundStyle(Ink.subtle)
                        .lineLimit(1)
                }
            }
            TimelineView(.animation(minimumInterval: studio.prefs.batterySaver ? 1/12 : 1/24, paused: !studio.signalActive)) { _ in
                let frame = studio.audio.snapshot()
                let levels = [frame.subBass, frame.bass, frame.lowMids, frame.mids, frame.highMids, frame.treble]
                Canvas { ctx, size in
                    let count = 41
                    let step = size.width / CGFloat(count)
                    let barWidth = min(5, step * 0.43)
                    for i in 0..<count {
                        let t = Double(i) / Double(count - 1)
                        let sample = t * Double(levels.count - 1)
                        let l = Int(sample)
                        let r = min(l + 1, levels.count - 1)
                        let mix = sample - Double(l)
                        let energy: Double = studio.signalActive ? Double(levels[l]) * (1.0 - mix) + Double(levels[r]) * mix : 0.0
                        let envelope: Double = 0.35 + 0.65 * sin(Double.pi * t)
                        let rhythm: Double = 0.46 + 0.54 * abs(sin(t * 19.0 + 0.5))
                        let amplitude: Double = 35.0 + min(max(energy, 0.0), 1.0) * 65.0
                        let height = CGFloat(4.0 + amplitude * envelope * rhythm)
                        let x = (CGFloat(i) + 0.5) * step - barWidth / 2
                        let rect = CGRect(x: x, y: (size.height - height) / 2, width: barWidth, height: height)
                        let tint = studio.signalActive ? Ink.accent.opacity(0.49 + min(max(energy,0),1) * 0.48) : Ink.paper.opacity(0.24)
                        ctx.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(tint))
                    }
                }.frame(height: 112)
            }.accessibilityElement(children: .ignore).accessibilityLabel("Six-band input meter. " + studio.statusText)
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 7)
        .background(Ink.paper.opacity(0.035), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
