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
    var selectPage: ((IslandTool) -> Void)? { didSet { layoutButtons() } }
    var dockWidth: CGFloat = 0
    var dockHeight: CGFloat = 0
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
    private let nextPage = TransportButton(symbol: "chevron.right", label: "Next Island page")
    private let outputGlyph = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(hierarchicalColor: .white))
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
        nextPage.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        nextPage.contentTintColor = NSColor(white: 0.76, alpha: 1)
        nextPage.toolTip = "Calendar · Swipe with two fingers to switch tools"
        nextPage.setAccessibilityHelp("Opens Calendar. You can also swipe sideways with two fingers to switch tools.")
        nextPage.isHidden = true
        nextPage.target = self
        nextPage.action = #selector(didPressNextPage)
        addSubview(nextPage)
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

    private func coverSide(at progress: CGFloat) -> CGFloat {
        let compact = dockWidth > 0 ? min(22, max(16, bounds.height - 10)) : 23
        return compact + (68 - compact) * progress
    }

    private func layoutButtons() {
        let buttons = [previous, play, next]
        let p = min(1, max(0, expansion))
        let arrowVisible = selectPage != nil && p >= 0.72
        nextPage.isHidden = !arrowVisible
        nextPage.alphaValue = min(1, max(0, (p - 0.72) / 0.28))
        nextPage.frame = NSRect(x: bounds.width - 34, y: bounds.height - 37, width: 23, height: 27)
        let inset = 18 + 82 * p
        let center = (inset + bounds.width - 18) / 2
        for (index, button) in buttons.enumerated() {
            button.isHidden = track == nil || p < 0.72
            guard !button.isHidden else { continue }
            button.alphaValue = min(1, max(0, (p - 0.72) / 0.28))
            button.frame = NSRect(x: center - 15 + CGFloat(index - 1) * 43,
                                  y: bounds.height - 38, width: 30, height: 29)
        }
    }

    override func layout() {
        super.layout()
        layoutButtons()
    }

    @objc private func didPressNextPage() { selectPage?(.calendar) }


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
        let t = max(0, min(1, expansion))
        guard dockWidth > 0 else {
            let r = 19 + 3 * t
            return NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: r, yRadius: r)
        }

        // A MacBook notch does not use a symmetric rounded-rectangle profile:
        // the shallow top flares meet the bezel, while the lower corners turn
        // more deeply into the display. AppKit supplies the physical cutout
        // dimensions per display. The glass cutout is about 4/8 pt at its top
        // and bottom; keep that small outward top flare while letting only the
        // lower corners grow into the expanded player shape.
        let physicalScale = min(dockWidth / 179, dockHeight / 32)
        let topRadius = 4 * physicalScale
        let hardwareBottomRadius = 8 * physicalScale
        let bottomRadius = hardwareBottomRadius + (42 * physicalScale - hardwareBottomRadius) * t
        let rect = bounds
        let left = rect.minX, right = rect.maxX
        let top = rect.minY, bottom = rect.maxY
        let k: CGFloat = 0.55228475
        let path = NSBezierPath()

        path.move(to: NSPoint(x: left + topRadius, y: top))
        path.line(to: NSPoint(x: right - topRadius, y: top))
        // The top corner curves flare out toward the bezel instead of cutting
        // inward like the top half of a standard rounded rectangle.
        let flare: CGFloat = 0.18
        path.curve(to: NSPoint(x: right, y: top + topRadius),
                   controlPoint1: NSPoint(x: right - topRadius * flare, y: top),
                   controlPoint2: NSPoint(x: right, y: top + topRadius * flare))
        path.line(to: NSPoint(x: right, y: bottom - bottomRadius))
        path.curve(to: NSPoint(x: right - bottomRadius, y: bottom),
                   controlPoint1: NSPoint(x: right, y: bottom - bottomRadius + k * bottomRadius),
                   controlPoint2: NSPoint(x: right - bottomRadius + k * bottomRadius, y: bottom))
        path.line(to: NSPoint(x: left + bottomRadius, y: bottom))
        path.curve(to: NSPoint(x: left, y: bottom - bottomRadius),
                   controlPoint1: NSPoint(x: left + bottomRadius - k * bottomRadius, y: bottom),
                   controlPoint2: NSPoint(x: left, y: bottom - bottomRadius + k * bottomRadius))
        path.line(to: NSPoint(x: left, y: top + topRadius))
        path.curve(to: NSPoint(x: left + topRadius, y: top),
                   controlPoint1: NSPoint(x: left, y: top + topRadius * flare),
                   controlPoint2: NSPoint(x: left + topRadius * flare, y: top))
        path.close()
        return path
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = background()
        NSColor.black.setFill()
        shape.fill()
        if dockWidth > 0 {
            // Seal the screen-edge seam against subpixel antialiasing so the
            // island reads as one continuous black surface with the hardware.
            let pixel = 1 / max(1, window?.backingScaleFactor ?? 2)
            NSBezierPath(rect: NSRect(x: bounds.minX - pixel, y: bounds.minY,
                                      width: bounds.width + 2 * pixel, height: 2 * pixel)).fill()
        }
        if dockWidth == 0 {
            NSColor(white: 1, alpha: 0.17).setStroke()
            shape.lineWidth = 0.7
            shape.stroke()
        }
        let p = min(1, max(0, expansion))
        func lerp(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * p }
        let pad = lerp(10, 18)
        let compactSide = dockWidth > 0 ? min(22, max(16, bounds.height - 10)) : 23
        let side = coverSide(at: p)
        let coverY = bounds.midY - side / 2
        drawCover(in: NSRect(x: pad, y: coverY, width: side, height: side), radius: lerp(5, 10))
        let x = pad + side + lerp(8, 14)
        let width = max(0, bounds.width - x - pad - lerp(37, 0))
        let titleY = dockWidth > 0 ? dockHeight + 8 : lerp(7.5, 25)
        let secondaryY = dockWidth > 0 ? titleY + 21 : lerp(20, 46)
        let progressY = dockWidth > 0 ? titleY + 49 : lerp(40, 76)
        let titleFade = track == nil ? min(1, max(0, (p - 0.30) / 0.62)) : min(1, max(0, (p - 0.5) / 0.32))
        let textAlpha = dockWidth > 0 ? titleFade : 1
        if textAlpha > 0 {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.cgContext.setAlpha(textAlpha)
            let audioTop = max(dockHeight + 4, coverY + side / 2 - 19)
            let audioLabelWidth = min(width, 115)
            label(track?.title ?? "System Audio",
                  rect: NSRect(x: x, y: track == nil ? audioTop : titleY,
                               width: track == nil ? audioLabelWidth : width, height: 20),
                  size: lerp(11, 14), weight: .semibold, colour: .white)
            let secondary: String
            if let track { secondary = track.artist.isEmpty ? track.source.name : track.artist }
            else { secondary = "Live output" }
            label(secondary, rect: NSRect(x: x, y: track == nil ? audioTop + 22 : secondaryY,
                                          width: track == nil ? audioLabelWidth : width, height: 17),
                  size: lerp(9, 11), weight: .regular, colour: NSColor(white: 0.72, alpha: 1))
            NSGraphicsContext.restoreGraphicsState()
        }
        let waveStride: CGFloat = 5.2
        let waveWidth = 2.8 + 3 * waveStride
        let waveX = bounds.width - (pad + compactSide / 2) - waveWidth / 2
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.cgContext.setAlpha(1 - p)
        drawWave(x: waveX, midY: bounds.midY, size: lerp(12, 19))
        NSGraphicsContext.restoreGraphicsState()

        let detailStart = dockWidth > 0 ? (track == nil ? 0.40 : 0.62) : 0.4
        guard p > detailStart else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.cgContext.setAlpha(min(1, (p - detailStart) / (1 - detailStart)))
        if let track {
            let time = track.elapsed(at: ProcessInfo.processInfo.systemUptime)
            let rail = NSRect(x: x, y: progressY, width: max(0, bounds.width - x - pad), height: 2.5)
            fillRound(rail, colour: NSColor(white: 0.25, alpha: 1))
            let fraction = track.duration > 0 ? min(1, time / track.duration) : 0
            if fraction > 0 {
                fillRound(NSRect(x: rail.minX, y: rail.minY, width: rail.width * fraction, height: 2.5), colour: accent)
            }
            let y = rail.maxY + 7
            label(clock(time), rect: NSRect(x: x, y: y, width: 50, height: 14), size: 10,
                  weight: .regular, colour: .lightGray, mono: true)
            let remaining = track.duration > 0 ? "−" + clock(max(0, track.duration - time)) : "Live"
            label(remaining, rect: NSRect(x: bounds.width - pad - 54, y: y, width: 54, height: 14),
                  size: 10, weight: .regular, colour: .lightGray, alignment: .right, mono: true)
        } else {
            let meterX = x + 122
            let right = bounds.maxX - 32
            drawOutputMeter(in: NSRect(x: meterX, y: coverY, width: right - meterX, height: side))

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
        for i in 0..<4 {
            let level: CGFloat
            switch i {
            case 0: level = (bands[0] + bands[1]) * 0.5
            case 1: level = (bands[2] + bands[3]) * 0.5
            case 2: level = bands[4]
            default: level = bands[5]
            }
            let h = 2 + size * sqrt(level)
            let colour = accent.withAlphaComponent(0.55 + 0.45 * level)
            fillRound(NSRect(x: x + CGFloat(i) * 5.2, y: midY - h / 2, width: 2.8, height: h), colour: colour)
        }
    }

    private func drawOutputMeter(in rect: NSRect) {
        guard rect.width >= 30 else { return }
        let count = 18
        let spacing = min(7, rect.width / CGFloat(count))
        let thickness = min(3, spacing * 0.48)
        let center = rect.midX - CGFloat(count - 1) * spacing / 2
        let peak = min(48, rect.height * 0.72)
        for index in 0..<count {
            let sample = CGFloat(index) * 5 / CGFloat(count - 1)
            let left = Int(sample), right = min(5, left + 1)
            let blend = sample - CGFloat(left)
            let energy = bands[left] * (1 - blend) + bands[right] * blend
            let level = min(1, max(0, energy.isFinite ? energy : 0))
            let height = 3 + sqrt(level) * peak
            let pill = NSRect(x: center + CGFloat(index) * spacing - thickness / 2,
                              y: rect.midY - height / 2, width: thickness, height: height)
            let brightness = 0.23 + 0.77 * sqrt(level)
            fillRound(pill, colour: NSColor(white: brightness, alpha: 1))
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
        } else if track == nil, let outputGlyph {
            NSColor(white: 0.12, alpha: 1).setFill()
            shape.fill()
            let size = rect.width * 0.46
            outputGlyph.draw(in: NSRect(x: rect.midX - size / 2, y: rect.midY - size / 2, width: size, height: size),
                             from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else {
            NSColor(white: 0.105, alpha: 1).setFill()
            shape.fill()

            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = .byClipping
            let noteSize = rect.width * 0.72
            let note = NSAttributedString(string: "♪", attributes: [
                .font: NSFont.systemFont(ofSize: noteSize, weight: .medium),
                .foregroundColor: NSColor.white,
                .paragraphStyle: paragraph
            ])
            note.draw(in: rect.insetBy(dx: 0, dy: rect.height * 0.12))
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}
