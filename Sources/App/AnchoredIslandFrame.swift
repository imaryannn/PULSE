import CoreGraphics

enum AnchoredIslandFrame {
    static func make(center: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat, scale: CGFloat = 1) -> CGRect {
        let pixel = max(1, scale)
        func aligned(_ value: CGFloat) -> CGFloat { (value * pixel).rounded() / pixel }
        let left = aligned(center - width / 2)
        let right = aligned(center + width / 2)
        let bottom = aligned(top - height)
        return CGRect(x: left, y: bottom, width: right - left, height: aligned(top) - bottom)
    }
}
