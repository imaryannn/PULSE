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
                .frame(maxWidth: .infinity).frame(height: 143)
                .background(Ink.sidebar)
                .clipShape(RoundedRectangle(cornerRadius: 17))
                .accessibilityLabel("Word animation preview")
        }
        VStack(alignment: .leading, spacing: 11) {
            Registry(text: "Appearance")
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
        }.modifier(StudioSettingsSurface())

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
        }.toggleStyle(.switch).controlSize(.small).modifier(StudioSettingsSurface())
    }

    private func fontPicker(_ label: String, selection: Binding<String>, inherits: Bool = false) -> some View {
        LyricFontPicker(label: label, selection: selection, inherits: inherits,
                        look: studio.prefs.lyricAppearance)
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

private struct LyricFontPicker: View {
    let label: String
    @Binding var selection: String
    let inherits: Bool
    let look: LyricAppearance
    @State private var isOpen = false
    @State private var query = ""

    private struct FontRow: Identifiable {
        let value: String
        let heading: Bool
        var id: String { (heading ? "heading:" : "family:") + value }
    }

    private var options: [FontRow] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaults = inherits ? ["", "System"] : ["System"]
        let groups = LyricAppearance.fontGroups + [("Installed on this Mac", LyricAppearance.installedFonts)]
        var rows = defaults.filter { term.isEmpty || title($0).localizedCaseInsensitiveContains(term) }
            .map { FontRow(value: $0, heading: false) }
        for group in groups {
            let fonts = term.isEmpty || group.name.localizedCaseInsensitiveContains(term) ? group.fonts :
                group.fonts.filter { $0.localizedCaseInsensitiveContains(term) }
            if fonts.isEmpty { continue }
            rows.append(FontRow(value: group.name, heading: true))
            rows += fonts.map { FontRow(value: $0, heading: false) }
        }
        return rows
    }

    var body: some View {
        Button {
            query = ""
            isOpen.toggle()
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.paper)
                    Text(title(selection)).font(.system(size: 11)).foregroundStyle(Ink.subtle).lineLimit(1)
                }
                Spacer(minLength: 12)
                specimen(selection, points: 17)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(Ink.subtle)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.paper.opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(title(selection))
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Text(label).font(.system(size: 14, weight: .semibold))
                TextField("Search fonts or styles", text: $query).textFieldStyle(.roundedBorder)
                if options.isEmpty {
                    Text("No matching fonts").foregroundStyle(.secondary).frame(height: 84)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(options) { row in
                                if row.heading {
                                    Registry(text: row.value)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.leading, 8).padding(.top, 8).padding(.bottom, 4)
                                        .accessibilityAddTraits(.isHeader)
                                } else {
                                let name = row.value
                                Button {
                                    selection = name
                                    isOpen = false
                                } label: {
                                    HStack(spacing: 10) {
                                        Text(title(name)).font(.system(size: 11)).lineLimit(1)
                                        Spacer(minLength: 8)
                                        specimen(name, points: 18)
                                            .frame(width: 126, alignment: .trailing)
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(Ink.accent)
                                            .opacity(selection == name ? 1 : 0)
                                            .frame(width: 13)
                                    }
                                    .padding(.horizontal, 8).frame(minHeight: 36)
                                    .background {
                                        if selection == name {
                                            RoundedRectangle(cornerRadius: 7).fill(Ink.paper.opacity(0.10))
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(title(name))
                                .accessibilityAddTraits(selection == name ? .isSelected : [])
                                }
                            }
                        }
                    }.frame(height: 266)
                }
            }.padding(14).frame(width: 346)
        }
    }

    private func title(_ name: String) -> String {
        name.isEmpty ? "Use Main Font (\(look.fontName))" : name
    }

    private func specimen(_ name: String, points: Double) -> some View {
        let family = name.isEmpty ? look.fontName : name
        let font = look.font(scale: points / max(1, look.size), family: family)
        return Text(family == "Noto Sans Gurmukhi" ? "ਸੰਗੀਤ ਚਲਾਓ" : "Turn it up")
            .font(label == "Headline font" ? font.bold() : font)
            .foregroundStyle(Ink.paper)
            .lineLimit(1).minimumScaleFactor(0.75)
            .accessibilityHidden(true)
    }
}
