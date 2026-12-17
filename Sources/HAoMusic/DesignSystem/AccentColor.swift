import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Hex colors for the customizable accent (chen 2026-12-02: 设置 → 外观 →
/// 强调色). Pure value logic — no singletons — so tests cover it directly.
extension Color {
    /// Parses "#RRGGBB" or "RRGGBB". Anything else (wrong length,
    /// non-hex digits) is nil.
    init?(hex: String) {
        var value = hex
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let rgb = UInt64(value, radix: 16) else { return nil }
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }

    /// "#RRGGBB", uppercase.
    func toHexString() -> String {
        let c = resolvedComponents
        return String(
            format: "#%02X%02X%02X",
            Int((c.r * 255).rounded()),
            Int((c.g * 255).rounded()),
            Int((c.b * 255).rounded())
        )
    }

    private var resolvedComponents: (r: Double, g: Double, b: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        #if os(macOS)
        NSColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        #else
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        #endif
        return (Double(r), Double(g), Double(b))
    }

    /// Darkens toward black by `amount` (0...1, clamped).
    func darker(by amount: Double) -> Color {
        let c = resolvedComponents
        let f = max(0, min(1, 1 - amount))
        return Color(red: c.r * f, green: c.g * f, blue: c.b * f)
    }

    /// Lightens toward white by `amount` (0...1, clamped).
    func lighter(by amount: Double) -> Color {
        let c = resolvedComponents
        let f = max(0, min(1, amount))
        return Color(
            red: c.r + (1 - c.r) * f,
            green: c.g + (1 - c.g) * f,
            blue: c.b + (1 - c.b) * f
        )
    }

    // MARK: - WCAG text contrast (Phase 6a)

    /// sRGB components of a "RRGGBB" hex string (with or without "#"),
    /// or nil when the string is not exactly six hex digits. Pure value
    /// math — no UIKit/AppKit — so tests cover it directly.
    static func rgbComponents(ofHex hex: String) -> (r: Double, g: Double, b: Double)? {
        var value = hex
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let rgb = UInt64(value, radix: 16) else { return nil }
        return (
            r: Double((rgb >> 16) & 0xFF) / 255,
            g: Double((rgb >> 8) & 0xFF) / 255,
            b: Double(rgb & 0xFF) / 255
        )
    }

    /// WCAG 2.x relative luminance of an sRGB color (0...1).
    static func relativeLuminance(red: Double, green: Double, blue: Double) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast ratio between two hex colors (1...21), or nil when
    /// either hex is invalid.
    static func contrastRatio(betweenHex foreground: String, andHex background: String) -> Double? {
        guard let fg = rgbComponents(ofHex: foreground),
              let bg = rgbComponents(ofHex: background) else { return nil }
        let l1 = relativeLuminance(red: fg.r, green: fg.g, blue: fg.b)
        let l2 = relativeLuminance(red: bg.r, green: bg.g, blue: bg.b)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    /// RGB components of a text-safe variant of an accent hex: darkened
    /// for a light background, lightened for a dark one. The internal
    /// target is 5.6:1 against the pure extreme (white / black), not
    /// 4.5:1 — real surfaces sit inside the extremes (light grouped
    /// #F2F2F7, 12% accent washes, dark grouped #1C1C1E), and 5.6
    /// against pure still leaves >= 4.5:1 there. Verified for all 5
    /// presets + the default red + 14 arbitrary custom hexes (see
    /// AccentTextContrastTests). An invalid hex falls back to the
    /// default red; the loop caps at 40 steps and then falls back to
    /// pure black / white, which is 21:1 against the opposite extreme.
    /// Light mode first darkens 20% (a floor, so the result stays
    /// visibly the accent instead of stopping at a borderline 4.5),
    /// then takes 5% compounding steps; dark mode takes 5% lightening
    /// steps with no floor, so every preset keeps its exact raw value
    /// there (all already >= 5.6:1 vs black).
    static func textSafeComponents(
        for hex: String, darkBackground: Bool
    ) -> (r: Double, g: Double, b: Double) {
        var rgb = rgbComponents(ofHex: hex)
            ?? rgbComponents(ofHex: Theme.defaultAccentHex)
            ?? (r: 0.925, g: 0.286, b: 0.286) // #EC4949, if the literal ever broke
        let target = 5.6
        let backgroundLuminance = darkBackground ? 0.0 : 1.0
        func ratio(_ c: (r: Double, g: Double, b: Double)) -> Double {
            let l = relativeLuminance(red: c.r, green: c.g, blue: c.b)
            return (max(l, backgroundLuminance) + 0.05) / (min(l, backgroundLuminance) + 0.05)
        }
        if darkBackground {
            var steps = 0
            while ratio(rgb) < target, steps < 40 {
                rgb = (r: rgb.r + (1 - rgb.r) * 0.05,
                       g: rgb.g + (1 - rgb.g) * 0.05,
                       b: rgb.b + (1 - rgb.b) * 0.05)
                steps += 1
            }
            if ratio(rgb) < 4.5 { rgb = (r: 1, g: 1, b: 1) }
        } else {
            rgb = (r: rgb.r * 0.8, g: rgb.g * 0.8, b: rgb.b * 0.8)
            var steps = 0
            while ratio(rgb) < target, steps < 40 {
                rgb = (r: rgb.r * 0.95, g: rgb.g * 0.95, b: rgb.b * 0.95)
                steps += 1
            }
            if ratio(rgb) < 4.5 { rgb = (r: 0, g: 0, b: 0) }
        }
        return rgb
    }

    /// "#RRGGBB" of the text-safe variant (see `textSafeComponents`).
    static func textSafeHex(for hex: String, darkBackground: Bool) -> String {
        let c = textSafeComponents(for: hex, darkBackground: darkBackground)
        return String(
            format: "#%02X%02X%02X",
            Int((c.r * 255).rounded()),
            Int((c.g * 255).rounded()),
            Int((c.b * 255).rounded())
        )
    }
}

extension Color {
    // MARK: - Accent clamping + on-accent foreground

    /// HSV of sRGB components. Pure math, shared by the accent clamp
    /// and the artwork purple push-out.
    static func hsvComponents(red: Double, green: Double, blue: Double)
        -> (hue: Double, saturation: Double, brightness: Double) {
        let maxC = max(red, max(green, blue))
        let minC = min(red, min(green, blue))
        let delta = maxC - minC
        var hue = 0.0
        if delta > 0.00001 {
            if red == maxC { hue = (green - blue) / delta }
            else if green == maxC { hue = 2 + (blue - red) / delta }
            else { hue = 4 + (red - green) / delta }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        return (hue, maxC == 0 ? 0 : delta / maxC, maxC)
    }

    /// The accent clamp (leg 4): a custom accent may not be purple,
    /// near-white, near-black or grey. Hue leaves the purple band
    /// toward the nearer safe neighbour (the same push the artwork
    /// tint uses); saturation is floored so white / black / grey
    /// picks gain a visible hue instead of washing the chrome out;
    /// brightness stays in a band that reads on both schemes and
    /// under the on-accent foreground. Presets and the default red
    /// pass through unchanged.
    static func clampedAccentComponents(
        red: Double, green: Double, blue: Double
    ) -> (r: Double, g: Double, b: Double) {
        var hsv = hsvComponents(red: red, green: green, blue: blue)
        hsv.hue = DynamicArtworkTint.hueOutsidePurpleBand(hsv.hue)
        // The stored form is 8-bit hex, and rounding a channel can
        // shave saturation back under a 0.40 floor (grey landed at
        // 0.398) or push brightness over a 0.98 cap (white rounded
        // to 250/255). Floor and cap sit one quantization step
        // inside the band so the stored hex itself stays in band;
        // every preset (saturation >= 0.69, brightness <= 0.976)
        // still passes through unchanged.
        hsv.saturation = min(max(hsv.saturation, 0.41), 0.95)
        hsv.brightness = min(max(hsv.brightness, 0.40), 0.977)
        return DynamicArtworkTint.rgb(
            hue: hsv.hue, saturation: hsv.saturation, brightness: hsv.brightness)
    }

    /// "#RRGGBB" of the clamped accent, or nil for an invalid hex.
    /// The colour picker stores this, so a purple / white / black
    /// pick is adjusted at pick time, not just at render time.
    static func clampedAccentHex(for hex: String) -> String? {
        guard let rgb = rgbComponents(ofHex: hex) else { return nil }
        let c = clampedAccentComponents(red: rgb.r, green: rgb.g, blue: rgb.b)
        return String(
            format: "#%02X%02X%02X",
            Int((c.r * 255).rounded()),
            Int((c.g * 255).rounded()),
            Int((c.b * 255).rounded()))
    }

    /// Components with any purple hue pushed out of the band,
    /// saturation and brightness untouched: artwork background
    /// layers keep the cover's depth, never its purple.
    static func purplePushedComponents(
        red: Double, green: Double, blue: Double
    ) -> (r: Double, g: Double, b: Double) {
        let hsv = hsvComponents(red: red, green: green, blue: blue)
        guard DynamicArtworkTint.purpleBand.contains(hsv.hue),
              hsv.saturation >= 0.08 else { return (red, green, blue) }
        return DynamicArtworkTint.rgb(
            hue: DynamicArtworkTint.hueOutsidePurpleBand(hsv.hue),
            saturation: hsv.saturation, brightness: hsv.brightness)
    }

    /// Foreground for glyphs sitting on an accent fill: white,
    /// unless the accent is so bright that white glyphs wash out
    /// (contrast under 2:1), in which case black. Picking the
    /// higher-contrast of the two unconditionally would put black
    /// glyphs on the default red and every preset — black wins
    /// the ratio there (5.6:1 vs 3.7:1 on the red) but breaks the
    /// established white-on-accent look; only a bright custom
    /// accent (yellow, light green) flips to black.
    static func onColorComponents(
        red: Double, green: Double, blue: Double
    ) -> (r: Double, g: Double, b: Double) {
        let luminance = relativeLuminance(red: red, green: green, blue: blue)
        let whiteContrast = 1.05 / (luminance + 0.05)
        return whiteContrast < 2.0 ? (0, 0, 0) : (1, 1, 1)
    }
}
