import SwiftUI

struct LyricSettings: View {
    @ObservedObject var studio: Studio
    @ObservedObject var controller: LyricsController
    @ObservedObject var music: MusicController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmsReset = false

    private static let sample = LyricSheet("[00:00]<00:00>Turn <00:00.45>the <00:00.72>music <00:01.36>up").cues[0]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion)) { timeline in
            LyricTypography(cue: Self.sample, time: reduceMotion ? 2 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.8),
                            look: studio.prefs.lyricAppearance, scale: 0.78)
                .frame(height: 122)
                .background(Ink.sidebar)
                .overlay { Rectangle().strokeBorder(Ink.line) }
                .accessibilityLabel("Word animation preview")
        }
        VStack(alignment: .leading, spacing: 11) {
            PanelSegments(label: "Lyric style", options: LyricMotion.allCases,
                          selection: Binding(get: { studio.prefs.lyricAppearance.effectiveMotion },
                                             set: { studio.prefs.lyricAppearance.motion = $0 }),
                          title: { $0.rawValue })
            fontPicker("Main font", selection: $studio.prefs.lyricAppearance.fontName)
            DialRow(title: "Overall size", value: $studio.prefs.lyricAppearance.size, range: 18...76, unit: " pt")

            HStack(spacing: 20) {
                ColorPicker("Text", selection: colour(\.lyricColour, fallback: \.textColour), supportsOpacity: false)
                if studio.prefs.lyricAppearance.effectiveMotion.usesHeadline {
                    ColorPicker("Headline", selection: colour(\.headlineColour, fallback: \.accentColour), supportsOpacity: false)
                }
            }
            if studio.prefs.lyricAppearance.effectiveMotion.usesHeadline {
                fontPicker("Headline font", selection: wordFont(\.headlineFontName), inherits: true)
                fontPicker("Small-word font", selection: wordFont(\.detailFontName), inherits: true)
                DialRow(title: "Headline size", value: wordSize(\.headlineScale, fallback: \.headlineSize), range: 0.85...1.55)
                DialRow(title: "Small-word size", value: wordSize(\.detailScale, fallback: \.detailSize), range: 0.55...1.15)
            }
            Button("Reset Lyrics Settings…") { confirmsReset = true }
                .disabled(studio.prefs.lyricAppearance == LyricAppearance() && studio.prefs.lyricOffset == 0)
                .alert("Reset lyrics settings?", isPresented: $confirmsReset) {
                    Button("Cancel", role: .cancel) {}
                    Button("Reset", role: .destructive) { studio.prefs.resetLyricSettings() }
                } message: {
                    Text("Restores the default fonts, colours, sizes, style and timing. Your lyric sources and imported files are kept.")
                }
        }

        VStack(alignment: .leading, spacing: 8) {
            Registry(text: "Lyrics source")
            Toggle("Connect Spotify and Music", isOn: $studio.prefs.metadata)
            Toggle("Find timed lyrics on LRCLIB", isOn: $studio.prefs.lyricOnline)
            ControlLine(music.track?.title ?? "Current track") {
                Button("Import LRC…") { controller.openFile(track: music.track) }.disabled(music.track == nil)
            }
            Caption(text: studio.prefs.metadata ? controller.message : "Connect a player to sync lyrics to playback.")
            HStack {
                Text("Timing correction").font(.system(size: 12.5)).frame(width: 122, alignment: .leading)
                Slider(value: $studio.prefs.lyricOffset, in: -2...2, step: 0.05)
                    .accessibilityLabel("Timing correction")
                Text(String(format: "%+.2fs", studio.prefs.lyricOffset))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Ink.accent).frame(width: 55, alignment: .trailing)
                Button("Reset") { studio.prefs.lyricOffset = 0 }.disabled(studio.prefs.lyricOffset == 0)
            }
        }.toggleStyle(.switch).controlSize(.small)
    }

    private func fontPicker(_ label: String, selection: Binding<String>, inherits: Bool = false) -> some View {
        Picker(label, selection: selection) {
            if inherits { Text("Use Main Font").tag("") }
            ForEach(LyricAppearance.recommendedFonts, id: \.self) { Text($0).tag($0) }
            Divider()
            ForEach(LyricAppearance.installedFonts, id: \.self) { Text($0).tag($0) }
        }
    }

    private func wordFont(_ key: WritableKeyPath<LyricAppearance, String?>) -> Binding<String> {
        Binding(get: { studio.prefs.lyricAppearance[keyPath: key] ?? "" },
                set: { studio.prefs.lyricAppearance[keyPath: key] = $0.isEmpty ? nil : $0 })
    }

    private func wordSize(_ key: WritableKeyPath<LyricAppearance, Double?>,
                          fallback: KeyPath<LyricAppearance, Double>) -> Binding<Double> {
        Binding(get: { studio.prefs.lyricAppearance[keyPath: fallback] },
                set: { studio.prefs.lyricAppearance[keyPath: key] = $0 })
    }

    private func colour(_ key: WritableKeyPath<LyricAppearance, RGB?>,
                        fallback: KeyPath<LyricAppearance, RGB>) -> Binding<Color> {
        Binding(get: { Color(nsColor: studio.prefs.lyricAppearance[keyPath: fallback].native) },
                set: { studio.prefs.lyricAppearance[keyPath: key] = RGB(NSColor($0)) })
    }

}
