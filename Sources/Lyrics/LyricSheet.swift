import Foundation

struct LyricWord: Equatable {
    let text: String
    let startsAt: Double
    let revealDuration: Double

    func progress(at time: Double) -> Double {
        let progress = min(1, max(0, (time - startsAt) / revealDuration))
        return progress * progress * (3 - 2 * progress)
    }
}

struct LyricCue {
    let startsAt: Double
    let text: String
    let words: [LyricWord]
}

struct LyricSheet {
    let cues: [LyricCue]
    private static let lineTime = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
    private static let wordTime = try! NSRegularExpression(pattern: #"<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>"#)
    private static let offsetTag = try! NSRegularExpression(pattern: #"(?i)\[offset:\s*([+-]?\d+)\]"#)

    init(_ text: String) {
        let offsetMatch = Self.offsetTag.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length))
        let offset = (offsetMatch.flatMap { Double((text as NSString).substring(with: $0.range(at: 1))) } ?? 0) / 1_000
        var lines: [(time: Double, source: String, shift: Double)] = []
        for row in text.components(separatedBy: .newlines) {
            let value = row.trimmingCharacters(in: .whitespaces)
            let ns = value as NSString
            var prefixEnd = 0
            let matches = Self.lineTime.matches(in: value, range: NSRange(location: 0, length: ns.length))
            let times = matches.prefix { match in
                guard match.range.location == prefixEnd else { return false }
                prefixEnd = NSMaxRange(match.range)
                return true
            }.map { Self.seconds($0, in: ns) }
            guard let original = times.first else { continue }
            let source = ns.substring(from: prefixEnd)
            for time in times { lines.append((time - offset, source, time - original - offset)) }
        }
        lines.sort { $0.time < $1.time }
        cues = lines.enumerated().map { index, line in
            let end = lines.dropFirst(index + 1).first?.time
            return Self.makeCue(line.source, start: line.time, next: end, shift: line.shift)
        }
    }

    private static func seconds(_ match: NSTextCheckingResult, in value: NSString) -> Double {
        let minutes = Double(value.substring(with: match.range(at: 1))) ?? 0
        let seconds = Double(value.substring(with: match.range(at: 2))) ?? 0
        let milliseconds = match.range(at: 3)
        let fraction = milliseconds.location == NSNotFound ? 0 : Double("0." + value.substring(with: milliseconds)) ?? 0
        return minutes * 60 + seconds + fraction
    }

    private static func makeCue(_ source: String, start: Double, next: Double?, shift: Double) -> LyricCue {
        let ns = source as NSString
        let tags = wordTime.matches(in: source, range: NSRange(location: 0, length: ns.length))
        var chunks: [(time: Double, words: [String])] = []
        func append(from: Int, to: Int, time: Double) {
            let words = ns.substring(with: NSRange(location: from, length: to - from))
                .split(whereSeparator: \.isWhitespace).map(String.init)
            if !words.isEmpty { chunks.append((time, words)) }
        }
        var cursor = 0
        var current = start
        for tag in tags {
            append(from: cursor, to: tag.range.location, time: current)
            current = max(current, seconds(tag, in: ns) + shift)
            cursor = NSMaxRange(tag.range)
        }
        append(from: cursor, to: ns.length, time: current)

        var words: [LyricWord] = []
        for (index, chunk) in chunks.enumerated() {
            let following = chunks.dropFirst(index + 1).first?.time ?? next
            let natural = min(7, max(0.35, Double(chunk.words.count) * 0.42))
            let window = following.map { max(0.06, $0 - chunk.time) } ?? natural
            let span = min(window, natural * 1.55)
            let weights = chunk.words.map { Double(min(9, max(2, $0.count))) }
            let total = weights.reduce(0, +)
            var position = chunk.time
            for (text, weight) in zip(chunk.words, weights) {
                let hold = span * weight / total
                words.append(LyricWord(text: text, startsAt: position,
                                       revealDuration: min(0.19, max(0.055, hold * 0.65))))
                position += hold
            }
        }
        return LyricCue(startsAt: start, text: words.map(\.text).joined(separator: " "), words: words)
    }

    func cue(at time: Double) -> LyricCue? {
        var lo = 0, hi = cues.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if cues[mid].startsAt <= time { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? nil : cues[lo - 1]
    }

    func displayCue(at time: Double) -> LyricCue? {
        let current = cue(at: time)
        if let lastWord = current?.words.last, time < lastWord.startsAt + lastWord.revealDuration {
            return current
        }
        // Give the eye a short lead. The renderer still highlights on the actual word clock.
        guard let upcoming = cue(at: time + 0.16), upcoming.startsAt > time,
              !upcoming.words.isEmpty else { return current }
        return upcoming
    }

    func line(at time: Double) -> String { cue(at: time)?.text ?? "" }
}
