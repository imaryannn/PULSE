import AppKit
import CoreText
import SwiftUI

enum LyricMotion: String, Codable, CaseIterable, Identifiable {
    case kinetic = "Kinetic"
    case clean = "Clean"
    case editorial = "Editorial"
    var id: Self { self }
    var usesHeadline: Bool { self != .clean }
}

struct LyricAppearance: Codable, Equatable {
    var motion: LyricMotion? = .kinetic
    var effectiveMotion: LyricMotion { motion ?? .kinetic }
    var fontName = "System"
    var size = 46.0
    var headlineFontName: String?
    var detailFontName: String?
    var headlineScale: Double?
    var detailScale: Double?
    var lyricColour: RGB?
    var headlineColour: RGB?

    var headlineSize: Double { min(1.55, max(0.85, headlineScale ?? 1.16)) }
    var detailSize: Double { min(1.15, max(0.55, detailScale ?? 0.77)) }
    var textColour: RGB { lyricColour ?? RGB(0.94, 0.95, 0.97) }
    var accentColour: RGB { headlineColour ?? RGB(1, 1, 1) }

    static let fontGroups: [(name: String, fonts: [String])] = [
        ("Rounded & Soft", ["Poppins", "Nunito", "Quicksand"]),
        ("Clean & Modern", ["Manrope", "Space Grotesk", "DM Sans", "Cabin", "Helvetica Neue", "Avenir Next"]),
        ("Bold & Poster", ["Anton", "Archivo Black", "Barlow Condensed"]),
        ("Editorial & Classic", ["Fraunces", "Playfair Display", "Baskervville", "Libre Caslon Text", "IM Fell English", "Georgia"]),
        ("Handwritten & Decorative", ["Caveat", "Pirata One"]),
        ("Monospace", ["Space Mono", "Menlo"]),
        ("Punjabi", ["Noto Sans Gurmukhi"])
    ]
    static let recommendedFonts = ["System"] + fontGroups.flatMap { $0.fonts }

    static func registerBundledFonts() {
        guard let directory = Bundle.main.resourceURL?.appendingPathComponent("LyricFonts"),
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return }
        for file in files where file.pathExtension.lowercased() == "ttf" {
            // Process-only: no fonts installed into the user's system collection.
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
    }
    static let installedFonts = NSFontManager.shared.availableFontFamilies
        .filter { !recommendedFonts.contains($0) }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    func font(scale: Double, family override: String? = nil) -> Font {
        let points = size * scale
        let family = override ?? fontName
        if family != "System",
           let selected = NSFontManager.shared.font(withFamily: family, traits: [], weight: 7, size: points)
                ?? NSFont(name: family, size: points) {
            return Font(selected)
        }
        return .system(size: points, weight: .semibold)
    }
}

@MainActor
final class LyricPresentation: ObservableObject {
    @Published private(set) var cue: LyricCue?
    @Published private(set) var time = 0.0

    var isVisible: Bool { cue?.words.isEmpty == false }

    func update(_ next: LyricCue?, time: Double) {
        if cue?.startsAt != next?.startsAt || cue?.words != next?.words { cue = next }
        guard let cue, let last = cue.words.last else { return }
        let normalizedTime = min(time, last.startsAt + last.revealDuration)
        if self.time != normalizedTime { self.time = normalizedTime }
    }
}

struct LyricTypography: View {
    let cue: LyricCue
    let time: Double
    let look: LyricAppearance
    var scale = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if look.effectiveMotion.usesHeadline {
                kinetic
            } else {
                clean
            }
        }
        .shadow(color: .black.opacity(0.9), radius: 3, x: 0, y: 1)
        .shadow(color: .black.opacity(0.6), radius: 10)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cue.text)
    }

    private var clean: some View {
        var typeset = AttributedString()
        for (index, word) in cue.words.enumerated() {
            var run = AttributedString((index == 0 ? "" : " ") + word.text)
            run.foregroundColor = Color(nsColor: look.textColour.native).opacity(wordOpacity(word))
            typeset += run
        }
        return Text(typeset)
            .font(look.font(scale: scale))
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .minimumScaleFactor(0.68)
    }

    private var kinetic: some View {
        KineticWordLayout(spacing: look.size * scale * 0.14) {
            ForEach(cue.words.indices, id: \.self) { index in
                let word = cue.words[index]
                let prominence = emphasis(word.text, at: index)
                let progress = reduceMotion ? 1 : word.progress(at: time)
                let editorial = look.effectiveMotion == .editorial
                let size = scale * (prominence == .headline ? look.headlineSize : prominence == .detail ? look.detailSize : 0.93)
                let color = prominence == .headline ? look.accentColour : look.textColour
                Text(prominence == .headline ? word.text.uppercased() : word.text)
                    .font(kineticFont(prominence, scale: size))
                    .lineLimit(1)
                    .minimumScaleFactor(0.52)
                    .foregroundStyle(Color(nsColor: color.native).opacity(wordOpacity(word)))
                    .offset(y: editorial ? 0 : (1 - progress) * 2.5)
                    .scaleEffect(editorial ? 1 : 0.975 + 0.025 * progress, anchor: .bottom)
            }
        }
    }

    private func wordOpacity(_ word: LyricWord) -> Double {
        let progress = reduceMotion ? (time >= word.startsAt ? 1.0 : 0.0) : word.progress(at: time)
        return 0.34 + 0.66 * progress
    }

    private enum Prominence { case headline, regular, detail }

    private func emphasis(_ word: String, at index: Int) -> Prominence {
        let letters = word.filter(\.isLetter)
        if cue.words.count == 1 || index == cue.words.count - 1 { return .headline }
        if look.effectiveMotion == .editorial { return index == 0 ? .headline : .regular }
        if letters.count <= 3 { return .detail }
        return index % 3 == 1 || letters.count >= 7 ? .headline : .regular
    }

    private func kineticFont(_ prominence: Prominence, scale: Double) -> Font {
        let family: String
        switch prominence {
        case .headline: family = look.headlineFontName ?? look.fontName
        case .detail: family = look.detailFontName ?? look.fontName
        case .regular: family = look.fontName
        }
        if family != "System" {
            let base = look.font(scale: scale, family: family)
            switch prominence {
            case .headline: return base.bold()
            case .detail: return base
            case .regular: return base
            }
        }

        switch prominence {
        case .headline: return .system(size: look.size * scale, weight: .black).width(.condensed)
        case .detail: return .system(size: look.size * scale, weight: .medium)
        case .regular: return .system(size: look.size * scale, weight: .semibold)
        }
    }
}

/// Keeps a word on the same baseline and in the same position throughout the reveal.
private struct KineticWordLayout: Layout {
    var spacing: CGFloat

    private struct Word {
        let index: Int
        let width: CGFloat
        let height: CGFloat
        let baseline: CGFloat
    }

    private struct Row {
        var words = [Word]()
        var width: CGFloat = 0
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var height: CGFloat { ascent + descent }
    }

    private func rows(_ subviews: Subviews, availableWidth: CGFloat) -> [Row] {
        var result = [Row]()
        var row = Row()
        for index in subviews.indices {
            let subview = subviews[index]
            let size = subview.sizeThatFits(.unspecified)
            let width = min(size.width, availableWidth)
            let dimensions = subview.dimensions(in: ProposedViewSize(width: width, height: nil))
            let word = Word(index: index, width: width, height: dimensions.height,
                            baseline: dimensions[VerticalAlignment.firstTextBaseline])
            if !row.words.isEmpty, row.width + spacing + width > availableWidth {
                result.append(row)
                row = Row()
            }
            row.width += row.words.isEmpty ? width : spacing + width
            row.ascent = max(row.ascent, word.baseline)
            row.descent = max(row.descent, word.height - word.baseline)
            row.words.append(word)
        }
        if !row.words.isEmpty { result.append(row) }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = rows(subviews, availableWidth: proposal.width ?? .greatestFiniteMagnitude)
        return CGSize(width: lines.map(\.width).max() ?? 0,
                      height: lines.reduce(0) { $0 + $1.height } + CGFloat(max(0, lines.count - 1)) * spacing * 0.65)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let lines = rows(subviews, availableWidth: bounds.width + 0.01)
        var y = bounds.minY
        for line in lines {
            var x = bounds.midX - line.width / 2
            for word in line.words {
                subviews[word.index].place(at: CGPoint(x: x, y: y + line.ascent - word.baseline),
                                          anchor: .topLeading, proposal: ProposedViewSize(width: word.width, height: word.height))
                x += word.width + spacing
            }
            y += line.height + spacing * 0.65
        }
    }
}

struct PlayingLyrics: View {
    @ObservedObject var presentation: LyricPresentation
    let look: LyricAppearance

    var body: some View {
        if let cue = presentation.cue {
            LyricTypography(cue: cue, time: presentation.time, look: look)
        }
    }
}
