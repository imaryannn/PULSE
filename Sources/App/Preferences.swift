import AppKit
import Combine
import SwiftUI

enum ColourSource: String, Codable, CaseIterable {
    case studio, artwork, custom
    var label: String { self == .studio ? "Studio" : rawValue.capitalized }
}

struct RGB: Codable, Equatable {
    var r: Double
    var g: Double
    var b: Double

    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? .white
        self.init(c.redComponent, c.greenComponent, c.blueComponent)
    }
    var native: NSColor {
        NSColor(srgbRed: min(1, max(0, r)), green: min(1, max(0, g)), blue: min(1, max(0, b)), alpha: 1)
    }
    static let jade = RGB(0.49, 0.89, 0.77)
    static let iris = RGB(0.56, 0.50, 0.91)
}

struct Preferences: Codable {
    var setupFinished = false
    var captureRequested = false
    var enabled = true
    var notch = true
    var glow = true
    var lyrics = true
    var lyricOnline = true
    var lyricAppearance = LyricAppearance()
    var lyricOffset = 0.0
    var metadata = false
    var batterySaver = false
    var preset = "energetic"
    var thickness = 47.0
    var brightness = 0.88
    var softness = 0.55
    var intensity = 0.75
    var sensitivity = 0.5
    var animatedGradient = true
    var glowMotion = 0
    var glowSpeed = 1.0
    var colourSource = ColourSource.artwork
    var primary = RGB.jade
    var secondary = RGB.iris
    var display = "all"

    mutating func apply(_ preset: GlowPreset) {
        self.preset = preset.rawValue
        switch preset {
        case .ambient: (thickness, brightness, softness, intensity) = (30, 0.67, 0.78, 0.58)
        case .energetic: (thickness, brightness, softness, intensity) = (47, 0.88, 0.55, 0.75)
        case .minimal: (thickness, brightness, softness, intensity) = (14, 0.48, 0.87, 0.4)
        }
    }

    mutating func resetLyricSettings() {
        lyricAppearance = LyricAppearance()
        lyricOffset = 0
    }

    func restoringDefaults() -> Preferences {
        var defaults = Preferences()
        defaults.setupFinished = setupFinished
        defaults.captureRequested = captureRequested
        defaults.metadata = metadata
        defaults.lyricOnline = lyricOnline
        return defaults
    }

    static let defaultsKey = "PulsePreferences.v1"
    static func read(from defaults: UserDefaults = .standard) -> Preferences {
        let base = Preferences()
        guard let saved = defaults.dictionary(forKey: defaultsKey),
              let defaultData = try? JSONEncoder().encode(base),
              let baseObject = try? JSONSerialization.jsonObject(with: defaultData) as? [String: Any],
              let merged = try? JSONSerialization.data(withJSONObject: baseObject.merging(saved) { _, new in new }),
              var p = try? JSONDecoder().decode(Preferences.self, from: merged) else { return base }
        if saved["lyricOnline"] == nil && saved["lyricSource"] as? String == "timed" { p.lyricOnline = false }
        if let legacy = saved["lyricAppearance"] as? [String: Any], legacy["fontName"] == nil {
            switch legacy["typeface"] as? String {
            case "Custom": p.lyricAppearance.fontName = legacy["customFamily"] as? String ?? "System"
            case "Serif": p.lyricAppearance.fontName = "Georgia"
            case "Mono": p.lyricAppearance.fontName = "Menlo"
            default: break
            }
        } else if saved["lyricAppearance"] == nil, let size = saved["lyricSize"] as? Double {
            p.lyricAppearance.size = size
        }
        p.lyricAppearance.size = min(76, max(18, p.lyricAppearance.size))
        p.glowSpeed = min(2, max(0.25, p.glowSpeed))
        p.thickness = min(100, max(4, p.thickness))
        p.brightness = min(1, max(0, p.brightness))
        p.softness = min(1, max(0, p.softness))
        p.intensity = min(1, max(0, p.intensity))
        p.sensitivity = min(3, max(0.25, p.sensitivity))
        p.preset = GlowPreset(rawValue: p.preset)?.rawValue ?? base.preset
        return p
    }
    func write(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        defaults.set(object, forKey: Self.defaultsKey)
    }
}

extension NSScreen {
    var pulseID: String {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else {
            return localizedName
        }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
