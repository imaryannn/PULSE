import SwiftUI

/// Glass is reserved for controls; the artwork, graphs and effect canvases keep their own material.
struct StudioGlassChrome: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), !reduceTransparency {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(Ink.sidebar, in: shape)
        }
        #else
        content.background(Ink.sidebar, in: shape)
        #endif
    }
}

struct StudioLevelControl: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    @ViewBuilder var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            StudioInteractiveSlider(title: title, value: $value, range: range)
        } else {
            conventional
        }
        #else
        conventional
        #endif
    }

    private var conventional: some View {
        Slider(value: $value, in: range)
            .controlSize(.small)
            .tint(Ink.accent)
            .accessibilityLabel(title)
    }
}

#if compiler(>=6.2)
@available(macOS 26.0, *)
private struct StudioInteractiveSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.layoutDirection) private var direction
    @GestureState private var motion = Motion()
    @State private var lastWrite = Date.distantPast

    private struct Motion {
        var fraction: CGFloat?
        var speed: CGFloat = 0
    }

    private let thumbWidth: CGFloat = 24
    private var span: Double { max(Double.ulpOfOne, range.upperBound - range.lowerBound) }

    var body: some View {
        GeometryReader { proxy in
            let travel = max(1, proxy.size.width - thumbWidth)
            let resting = min(1, max(0, (value - range.lowerBound) / span))
            let fraction = motion.fraction ?? CGFloat(resting)
            let position = direction == .leftToRight ? fraction : 1 - fraction
            let fillWidth = thumbWidth / 2 + fraction * travel

            ZStack {
                Capsule()
                    .fill(Ink.paper.opacity(0.15))
                    .frame(height: 6)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(Ink.accent.opacity(0.82))
                            .frame(width: fillWidth, height: 6)
                    }
                thumb
                    .scaleEffect(x: 1 + motion.speed * 0.24, y: 1 - motion.speed * 0.08)
                    .animation(reduceMotion ? nil : .interactiveSpring(response: 0.24, dampingFraction: 0.78),
                               value: motion.speed)
                    .position(x: thumbWidth / 2 + position * travel, y: proxy.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($motion) { sample, phase, _ in
                        phase.fraction = fractionAt(sample.location.x, travel: travel)
                        let prediction = abs(sample.predictedEndLocation.x - sample.location.x)
                        phase.speed = reduceMotion ? 0 : min(1, prediction / 72)
                    }
                    .onChanged { sample in
                        guard isEnabled, sample.time.timeIntervalSince(lastWrite) >= 1.0 / 45.0 else { return }
                        lastWrite = sample.time
                        update(fractionAt(sample.location.x, travel: travel))
                    }
                    .onEnded { sample in
                        guard isEnabled else { return }
                        lastWrite = .distantPast
                        update(fractionAt(sample.location.x, travel: travel))
                    }
            )
        }
        .frame(height: 24)
        .opacity(isEnabled ? 1 : 0.45)
        .focusable(isEnabled)
        .onKeyPress(.leftArrow) { move(direction == .leftToRight ? -1 : 1) }
        .onKeyPress(.rightArrow) { move(direction == .leftToRight ? 1 : -1) }
        .accessibilityRepresentation {
            Slider(value: $value, in: range) { Text(title) }
                .disabled(!isEnabled)
        }
    }

    @ViewBuilder private var thumb: some View {
        if reduceTransparency {
            Capsule().fill(Ink.paper).frame(width: thumbWidth, height: 16)
        } else {
            Color.clear.frame(width: thumbWidth, height: 16)
                .glassEffect(.regular.interactive(), in: Capsule())
        }
    }

    private func fractionAt(_ x: CGFloat, travel: CGFloat) -> CGFloat {
        let fraction = min(1, max(0, (x - thumbWidth / 2) / travel))
        return direction == .leftToRight ? fraction : 1 - fraction
    }

    private func update(_ fraction: CGFloat) {
        let next = min(range.upperBound, max(range.lowerBound, range.lowerBound + Double(fraction) * span))
        if value != next { value = next }
    }

    private func move(_ steps: Double) -> KeyPress.Result {
        guard isEnabled else { return .ignored }
        update(CGFloat((value - range.lowerBound) / span + steps / 50))
        return .handled
    }
}
#endif
