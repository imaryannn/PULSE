import AppKit
import ImageIO

struct AlbumArtwork {
    let image: CGImage
    let palette: [NSColor]

    init?(data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 256
              ] as CFDictionary) else { return nil }
        self.image = image
        self.palette = Self.colours(in: image)
    }

    // Quantize chromatic pixels by hue. A small brightly-coloured title should
    // contribute, but should not overpower an entire softly tinted photograph.
    private static func colours(in image: CGImage) -> [NSColor] {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
        return pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                            CGBitmapInfo.byteOrder32Big.rawValue) else { return [] }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            var weights = [CGFloat](repeating: 0, count: 24)
            var saturations = weights
            var brightnesses = weights
            for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i + 3] > 180 {
                let rgb = NSColor(srgbRed: CGFloat(bytes[i]) / 255, green: CGFloat(bytes[i+1]) / 255,
                                  blue: CGFloat(bytes[i+2]) / 255, alpha: 1)
                var hue: CGFloat = 0, saturation: CGFloat = 0, value: CGFloat = 0
                rgb.getHue(&hue, saturation: &saturation, brightness: &value, alpha: nil)
                guard saturation > 0.10, value > 0.12 else { continue }
                let bin = min(23, Int(hue * 24))
                let weight = (0.2 + saturation) * min(value, 0.9)
                weights[bin] += weight
                saturations[bin] += saturation * weight
                brightnesses[bin] += value * weight
            }
            guard let bin = weights.indices.max(by: { weights[$0] < weights[$1] }), weights[bin] > 3 else {
                return [.init(srgbRed: 0.74, green: 0.76, blue: 0.81, alpha: 1),
                        .init(srgbRed: 0.43, green: 0.46, blue: 0.52, alpha: 1)]
            }
            let hue = (CGFloat(bin) + 0.5) / 24
            let sat = min(0.82, max(0.30, saturations[bin] / weights[bin]))
            let val = min(0.98, max(0.65, brightnesses[bin] / weights[bin] + 0.12))
            return [NSColor(calibratedHue: hue, saturation: sat, brightness: val, alpha: 1),
                    NSColor(calibratedHue: (hue + 0.50).truncatingRemainder(dividingBy: 1),
                            saturation: sat * 0.72, brightness: min(1, val + 0.07), alpha: 1)]
        }
    }
}
