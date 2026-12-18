import SwiftUI

struct IslandTrimFilmstrip: View {
    let frames: [CGImage?]
    let duration: Double
    let start: Double
    let end: Double
    var updateStart: (Double) -> Void
    var updateEnd: (Double) -> Void
    var moveRange: (Double, Double, Double) -> Void
    var scrub: (Double) -> Void
    @State private var startingEdge: Double?
    @State private var startingRange: (Double, Double)?
    private let inset: CGFloat = 9
    private let trackHeight: CGFloat = 49
    private let coordinateName = "Trim timeline"

    var body: some View {
        GeometryReader { geometry in
            let trackWidth = max(1, geometry.size.width - inset * 2)
            let slotWidth = trackWidth / CGFloat(max(1, frames.count))
            let left = inset + trackWidth * fraction(start)
            let right = inset + trackWidth * fraction(end)
            let selectionWidth = max(1, right - left)
            let totalHeight = geometry.size.height
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(frames.indices, id: \.self) { index in
                        ZStack {
                            Rectangle().fill(.white.opacity(index.isMultiple(of: 2) ? 0.10 : 0.075))
                            if let frame = frames[index] {
                                Image(decorative: frame, scale: 1).resizable().scaledToFill()
                            } else {
                                Image(systemName: "film").font(.system(size: 10)).foregroundStyle(.tertiary)
                            }
                        }
                        .frame(width: slotWidth, height: trackHeight).clipped()
                    }
                }
                .frame(width: trackWidth, height: trackHeight)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .position(x: inset + trackWidth / 2, y: totalHeight / 2)
                .accessibilityHidden(true)

                dim(width: left - inset, x: inset, centerY: totalHeight / 2)
                dim(width: inset + trackWidth - right, x: right, centerY: totalHeight / 2)
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(.yellow, lineWidth: 2)
                    .frame(width: selectionWidth + 8, height: trackHeight + 4)
                    .position(x: (left + right) / 2, y: totalHeight / 2)
                    .allowsHitTesting(false)

                Rectangle().fill(.clear).contentShape(Rectangle())
                    .frame(width: trackWidth, height: trackHeight)
                    .position(x: inset + trackWidth / 2, y: totalHeight / 2)
                    .gesture(SpatialTapGesture(coordinateSpace: .named(coordinateName)).onEnded { tap in
                        scrub(max(0, min(duration, Double((tap.location.x - inset) / trackWidth) * duration)))
                    })
                    .accessibilityHidden(true)

                if selectionWidth > 18 {
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .frame(width: selectionWidth, height: trackHeight - 12)
                        .position(x: (left + right) / 2, y: totalHeight / 2)
                        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named(coordinateName))
                            .onChanged { drag in
                                let origin = startingRange ?? (start, end)
                                if startingRange == nil { startingRange = origin }
                                moveRange(origin.0, origin.1, Double(drag.translation.width / trackWidth) * duration)
                            }.onEnded { _ in startingRange = nil })
                        .simultaneousGesture(SpatialTapGesture(coordinateSpace: .named(coordinateName)).onEnded { tap in
                            scrub(max(0, min(duration, Double((tap.location.x - inset) / trackWidth) * duration)))
                        })
                        .accessibilityLabel("Selected clip. Drag to move the selection.")
                }

                handle(isStart: true, at: left, y: totalHeight / 2, trackWidth: trackWidth)
                handle(isStart: false, at: right, y: totalHeight / 2, trackWidth: trackWidth)
            }
            .frame(width: geometry.size.width, height: totalHeight)
            .coordinateSpace(name: coordinateName)
        }.frame(height: 55)
    }

    private func fraction(_ time: Double) -> CGFloat {
        CGFloat(duration > 0 ? max(0, min(1, time / duration)) : 0)
    }

    private func dim(width: CGFloat, x: CGFloat, centerY: CGFloat) -> some View {
        Rectangle().fill(.black.opacity(0.57)).frame(width: max(0, width), height: trackHeight)
            .position(x: x + max(0, width) / 2, y: centerY)
            .allowsHitTesting(false)
    }

    private func handle(isStart: Bool, at x: CGFloat, y: CGFloat, trackWidth: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(.yellow)
            .frame(width: 11, height: trackHeight + 4)
            .overlay {
                Capsule().fill(.black.opacity(0.66)).frame(width: 2, height: 13)
            }
            .frame(width: 19, height: trackHeight + 6)
            .contentShape(Rectangle())
            .position(x: x, y: y)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateName))
                .onChanged { drag in
                    let origin = startingEdge ?? (isStart ? start : end)
                    if startingEdge == nil { startingEdge = origin }
                    let time = origin + Double(drag.translation.width / trackWidth) * duration
                    if isStart { updateStart(time) } else { updateEnd(time) }
                }.onEnded { _ in startingEdge = nil })
            .accessibilityLabel(isStart ? "Trim start handle" : "Trim end handle")
            .accessibilityValue(String(format: "%.2f seconds", isStart ? start : end))
            .accessibilityAdjustableAction { direction in
                let step = min(0.5, max(0.033, duration / 200))
                let value = isStart ? start : end
                let next: Double
                switch direction {
                case .increment: next = value + step
                case .decrement: next = value - step
                @unknown default: return
                }
                if isStart { updateStart(next) } else { updateEnd(next) }
            }
    }
}
