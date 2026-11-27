import AppKit

private final class TransportButton: NSButton {
    private var inside = false
    private var hoverArea: NSTrackingArea?

    init(symbol: String, label: String) {
        super.init(frame: .zero)
        isBordered = false
        title = ""
        imagePosition = .imageOnly
        focusRingType = .none
        setButtonType(.momentaryChange)
        setSymbol(symbol, label: label)
    }

    required init?(coder: NSCoder) { nil }

    func setSymbol(_ symbol: String, label: String) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
        contentTintColor = .white
        toolTip = label
        setAccessibilityLabel(label)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { inside = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { inside = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        if inside || isHighlighted {
            NSColor(white: 1, alpha: isHighlighted ? 0.19 : 0.11).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8).fill()
        }
        super.draw(dirtyRect)
    }
}

final class NotchFace: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    var hover: ((Bool) -> Void)?
    var control: ((TransportAction) -> Void)?
    var dockWidth: CGFloat = 0
    var expansion: CGFloat = 0 { didSet { layoutButtons(); needsDisplay = true } }
    var artwork: NSImage? { didSet { needsDisplay = true } }
    var accent = NSColor(srgbRed: 0.71, green: 0.81, blue: 0.9, alpha: 1) { didSet { needsDisplay = true } }
    var bands = Array(repeating: CGFloat(0), count: 6) { didSet { needsDisplay = true } }
    var track: PlayingTrack? {
        didSet {
            if oldValue?.id != track?.id || oldValue?.isPlaying != track?.isPlaying {
                play.setSymbol(track?.isPlaying == true ? "pause.fill" : "play.fill",
                               label: track?.isPlaying == true ? "Pause" : "Play")
                setAccessibilityLabel(track.map { "\($0.title) by \($0.artist), \($0.source.name)" } ?? "System audio")
            }
            layoutButtons()
            needsDisplay = true
        }
    }
    private var hoverArea: NSTrackingArea?
    private let previous = TransportButton(symbol: "backward.end.fill", label: "Previous track")
    private let play = TransportButton(symbol: "pause.fill", label: "Pause")
    private let next = TransportButton(symbol: "forward.end.fill", label: "Next track")

    override init(frame: NSRect) {
        super.init(frame: frame)
        appearance = NSAppearance(named: .darkAqua)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("System audio")
        for button in [previous, play, next] {
            button.isHidden = true
            button.target = self
            button.action = #selector(didPress(_:))
            addSubview(button)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { hover?(true) }
    override func mouseExited(with event: NSEvent) { hover?(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func layoutButtons() {
        let buttons = [previous, play, next]
        for (index, button) in buttons.enumerated() {
            button.isHidden = track == nil || expansion < 0.83
            guard !button.isHidden else { continue }
            button.alphaValue = min(1, (expansion - 0.83) / 0.17)
            button.frame = NSRect(x: bounds.midX - 16 + CGFloat(index - 1) * 43,
                                  y: bounds.height - 40, width: 32, height: 29)
        }
    }

    override func layout() {
        super.layout()
        layoutButtons()
    }

    @objc private func didPress(_ sender: NSButton) {
        control?(sender === previous ? .previous : sender === next ? .next : .toggle)
    }

    private func label(_ string: String, rect: NSRect, size: CGFloat, weight: NSFont.Weight,
                       colour: NSColor, alignment: NSTextAlignment = .left, mono: Bool = false) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.alignment = alignment
        let font = mono ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        (string as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: colour, .paragraphStyle: paragraph])
    }

    private func background() -> NSBezierPath {
        let w = bounds.width, h = bounds.height
        let t = max(0, min(1, expansion))
        guard dockWidth > 0 else {
            let r = 19 + 3 * t
            return NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: r, yRadius: r)
        }
        let neck = min(w - 22, dockWidth + 1)
        let l = (w - neck) / 2, r = w - l
        let radius = 12 + 7 * t
        // The neck meets only the camera housing. All event-handling pixels
        // sit below the safe area so the neighboring menu items stay usable.
        let path = NSBezierPath()
        path.move(to: NSPoint(x: l - 5, y: 4))
        path.curve(to: NSPoint(x: l, y: 0), controlPoint1: NSPoint(x: l - 2, y: 4), controlPoint2: NSPoint(x: l, y: 2))
        path.line(to: NSPoint(x: r, y: 0))
        path.curve(to: NSPoint(x: r + 5, y: 4), controlPoint1: NSPoint(x: r, y: 2), controlPoint2: NSPoint(x: r + 2, y: 4))
        path.line(to: NSPoint(x: w - 8, y: 4))
        path.curve(to: NSPoint(x: w, y: 12), controlPoint1: NSPoint(x: w - 3, y: 4), controlPoint2: NSPoint(x: w, y: 7))
        path.line(to: NSPoint(x: w, y: h - radius))
        path.curve(to: NSPoint(x: w - radius, y: h), controlPoint1: NSPoint(x: w, y: h - radius * 0.39),
                   controlPoint2: NSPoint(x: w - radius * 0.39, y: h))
        path.line(to: NSPoint(x: radius, y: h))
        path.curve(to: NSPoint(x: 0, y: h - radius), controlPoint1: NSPoint(x: radius * 0.39, y: h),
                   controlPoint2: NSPoint(x: 0, y: h - radius * 0.39))
        path.line(to: NSPoint(x: 0, y: 12))
        path.curve(to: NSPoint(x: 8, y: 4), controlPoint1: NSPoint(x: 0, y: 7), controlPoint2: NSPoint(x: 3, y: 4))
        path.close()
        return path
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = background()
        NSColor.black.setFill()
        shape.fill()
        if dockWidth == 0 {
            NSColor(white: 1, alpha: 0.17).setStroke()
            shape.lineWidth = 0.7
            shape.stroke()
        }
        let p = min(1, max(0, expansion))
        func lerp(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * p }
        let pad = lerp(10, 16), top = lerp(dockWidth > 0 ? 9 : 8, 14)
        let side = lerp(23, 40)
        drawCover(in: NSRect(x: pad, y: top, width: side, height: side), radius: lerp(5, 8))
        let x = pad + side + lerp(8, 12)
        let width = max(0, bounds.width - x - pad - 37)
        label(track?.title ?? "System audio", rect: NSRect(x: x, y: top + lerp(-1.5, 6), width: width, height: 20),
              size: lerp(11, 14), weight: .semibold, colour: .white)
        let secondary: String
        if let track { secondary = track.artist.isEmpty ? track.source.name : track.artist }
        else { secondary = "Live output" }
        label(secondary, rect: NSRect(x: x, y: top + lerp(11, 25), width: width, height: 17),
              size: lerp(9, 11), weight: .regular, colour: NSColor(white: 0.72, alpha: 1))
        let waveX = bounds.width - pad - 26
        drawWave(x: waveX, midY: top + side / 2, size: lerp(12, 19))

        guard p > 0.5 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.cgContext.setAlpha(min(1, (p - 0.5) / 0.4))
        if let track {
            let time = track.elapsed(at: ProcessInfo.processInfo.systemUptime)
            let rail = NSRect(x: pad, y: lerp(40, 69), width: bounds.width - 2 * pad, height: 3)
            fillRound(rail, colour: NSColor(white: 0.21, alpha: 1))
            let fraction = track.duration > 0 ? min(1, time / track.duration) : 0
            if fraction > 0 {
                fillRound(NSRect(x: rail.minX, y: rail.minY, width: rail.width * fraction, height: 3), colour: accent)
            }
            let y = bounds.height - 32
            label(clock(time), rect: NSRect(x: pad, y: y, width: 50, height: 16), size: 10,
                  weight: .regular, colour: .lightGray, mono: true)
            let remaining = track.duration > 0 ? "−" + clock(max(0, track.duration - time)) : "Live"
            label(remaining, rect: NSRect(x: bounds.width - pad - 54, y: y, width: 54, height: 16),
                  size: 10, weight: .regular, colour: .lightGray, alignment: .right, mono: true)
        } else {
            let names = ["Sub", "Bass", "Low mid", "Mid", "High mid", "Treble"]
            let gap: CGFloat = 6
            let width = (bounds.width - 2 * pad - gap * 5) / 6
            let y = lerp(45, 77)
            for i in 0..<6 {
                let x = pad + CGFloat(i) * (width + gap)
                let rail = NSRect(x: x, y: y, width: width, height: 3)
                fillRound(rail, colour: NSColor(white: 0.19, alpha: 1))
                if bands[i] > 0.005 {
                    fillRound(NSRect(x: x, y: y, width: width * bands[i], height: 3), colour: accent)
                }
                label(names[i], rect: NSRect(x: x - 2, y: y + 10, width: width + 4, height: 17),
                      size: 9, weight: .regular, colour: .lightGray)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func clock(_ seconds: Double) -> String {
        let total = Int(min(359999, max(0, seconds.rounded(.down))))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func fillRound(_ rect: NSRect, colour: NSColor) {
        colour.setFill()
        NSBezierPath(roundedRect: rect, xRadius: min(rect.height, rect.width) / 2,
                     yRadius: min(rect.height, rect.width) / 2).fill()
    }

    private func drawWave(x: CGFloat, midY: CGFloat, size: CGFloat) {
        for i in 0..<6 {
            let h = 2 + size * sqrt(bands[i])
            let colour = accent.withAlphaComponent(0.55 + 0.45 * bands[i])
            fillRound(NSRect(x: x + CGFloat(i) * 4.3, y: midY - h / 2, width: 2.65, height: h), colour: colour)
        }
    }

    private func drawCover(in rect: NSRect, radius: CGFloat) {
        let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        if let artwork, track != nil, artwork.size.width > 0, artwork.size.height > 0 {
            let size = artwork.size
            let side = min(size.width, size.height)
            let crop = NSRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
            artwork.draw(in: rect, from: crop, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else {
            NSColor(white: 0.105, alpha: 1).setFill()
            shape.fill()
            for inset in [0.15, 0.25] {
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: rect.width * inset, dy: rect.height * inset))
                NSColor(white: 0.34, alpha: 0.8).setStroke()
                ring.lineWidth = 0.7
                ring.stroke()
            }
            NSColor(white: 0.8, alpha: 1).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: rect.width * 0.425, dy: rect.height * 0.425)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}
