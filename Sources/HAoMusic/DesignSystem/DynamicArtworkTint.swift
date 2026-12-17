import SwiftUI

/// Dynamic tint derived from the current track's cover (leg 4, item 5):
/// the cover's primary hue, pressed down in saturation and pinned to a
/// brightness band that stays readable as an accent on both schemes.
/// Purple is never produced — a purple cover is pushed toward blue or
/// pink, the same rule the accent presets follow (no purple anywhere).
///
/// Pure value math, no singletons, so tests cover every band directly.
struct DynamicArtworkTint: Equatable {
    var hue: Double
    var saturation: Double
    var brightness: Double

    var color: Color {
        Color(hue: hue, saturation: saturation, brightness: brightness)
    }

    /// "#RRGGBB" of the tint, for animation identity and the Live
    /// Activity payload (the widget extension has no Theme).
    var hex: String {
        let rgb = Self.rgb(hue: hue, saturation: saturation, brightness: brightness)
        return String(
            format: "#%02X%02X%02X",
            Int((rgb.r * 255).rounded()),
            Int((rgb.g * 255).rounded()),
            Int((rgb.b * 255).rounded())
        )
    }

    /// Accent gradient in this tint: the colour into a deeper step
    /// of itself, the same shape `Theme.accentGradient` takes. The
    /// top is capped darker than the chrome tint so white glyphs on
    /// the play capsule stay readable on a bright cover.
    var gradient: LinearGradient {
        let top = min(brightness, 0.52)
        return LinearGradient(
            colors: [Color(hue: hue, saturation: saturation, brightness: top),
                     Color(hue: hue, saturation: saturation,
                           brightness: max(top - 0.14, 0.1))],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var red: Double { Self.rgb(hue: hue, saturation: saturation, brightness: brightness).r }
    var green: Double { Self.rgb(hue: hue, saturation: saturation, brightness: brightness).g }
    var blue: Double { Self.rgb(hue: hue, saturation: saturation, brightness: brightness).b }

    /// The purple band, in hue turns: roughly 252°–317°. Anything the
    /// cover gives inside it is remapped out before it can tint chrome.
    static let purpleBand: ClosedRange<Double> = 0.70...0.88

    /// Builds the chrome tint from a cover's primary HSV, or nil when
    /// the cover is too neutral to carry a hue (grey / black / white
    /// covers keep the user's chosen accent instead of inventing one).
    ///
    /// - Saturation is pressed to at most 0.55 (light) / 0.62 (dark):
    ///   a neon cover must not shout over the glass chrome, and the
    ///   selected tab label sits on a material, not on white.
    /// - Brightness is pinned to 0.42–0.60 on light (dark enough for
    ///   glyphs on a light bar) and 0.68–0.88 on dark (bright enough
    ///   on a dark bar), whatever the cover's own value was.
    static func make(hue: Double, saturation: Double, brightness: Double,
                     darkScheme: Bool) -> DynamicArtworkTint? {
        guard saturation >= 0.14, brightness >= 0.08 else { return nil }
        let pressedSaturation = min(max(saturation * 0.72, 0.30),
                                    darkScheme ? 0.62 : 0.55)
        var pinnedBrightness = darkScheme
            ? min(max(0.62 + brightness * 0.34, 0.68), 0.88)
            : min(max(0.34 + brightness * 0.42, 0.42), 0.60)
        let safeHue = hueOutsidePurpleBand(hue)
        // Contrast press, the same doctrine as `Theme.accentText`:
        // the pinned band alone lets a yellow / green cover sit at
        // ~3.5:1 on a light bar and a deep blue at ~2.7:1 on a
        // dark one. Step brightness away from the background
        // until the tint clears 4.5:1 against the scheme extreme.
        var steps = 0
        while contrastRatio(hue: safeHue, saturation: pressedSaturation,
                            brightness: pinnedBrightness,
                            darkScheme: darkScheme) < 4.5, steps < 24 {
            pinnedBrightness += darkScheme ? 0.03 : -0.03
            pinnedBrightness = min(max(pinnedBrightness, 0.24), 1.0)
            steps += 1
        }
        return DynamicArtworkTint(
            hue: safeHue,
            saturation: pressedSaturation,
            brightness: pinnedBrightness
        )
    }

    /// Convenience over the palette the artwork store already holds.
    static func make(from colors: ArtworkColors, darkScheme: Bool) -> DynamicArtworkTint? {
        make(hue: colors.primaryHue,
             saturation: colors.primarySaturation,
             brightness: colors.primaryBrightness,
             darkScheme: darkScheme)
    }

    /// WCAG contrast of an HSV colour against the scheme extreme
    /// (white on light, black on dark).
    static func contrastRatio(hue: Double, saturation: Double,
                              brightness: Double, darkScheme: Bool) -> Double {
        let c = rgb(hue: hue, saturation: saturation, brightness: brightness)
        let luminance = Color.relativeLuminance(red: c.r, green: c.g, blue: c.b)
        return darkScheme
            ? (luminance + 0.05) / 0.05
            : 1.05 / (luminance + 0.05)
    }

    /// Pushes a hue out of the purple band toward the nearer safe
    /// neighbour: the blue half lands on blue (0.66), the magenta half
    /// on pink (0.92, the pink accent preset's neighbourhood). Hues
    /// outside the band pass through untouched, so a blue or red cover
    /// tints exactly its own colour.
    static func hueOutsidePurpleBand(_ hue: Double) -> Double {
        let wrapped = hue - floor(hue)
        guard purpleBand.contains(wrapped) else { return wrapped }
        let midpoint = (purpleBand.lowerBound + purpleBand.upperBound) / 2
        return wrapped < midpoint ? 0.66 : 0.92
    }

    /// HSV → sRGB components (0...1). Pure math: no UIKit/AppKit, so
    /// the widget payload and the tests share one derivation.
    static func rgb(hue: Double, saturation: Double, brightness: Double)
        -> (r: Double, g: Double, b: Double) {
        let h = (hue - floor(hue)) * 6
        let s = min(max(saturation, 0), 1)
        let v = min(max(brightness, 0), 1)
        let sector = Int(floor(h)) % 6
        let fraction = h - floor(h)
        let p = v * (1 - s)
        let q = v * (1 - s * fraction)
        let t = v * (1 - s * (1 - fraction))
        switch sector {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }
}

private struct DynamicArtworkTintKey: EnvironmentKey {
    static let defaultValue: DynamicArtworkTint? = nil
}

extension EnvironmentValues {
    /// The current track's pressed cover tint, set at the app root.
    /// Nil when nothing is playing or the cover is neutral — chrome
    /// then keeps `Theme.accentText`, the user's chosen accent.
    var dynamicArtworkTint: DynamicArtworkTint? {
        get { self[DynamicArtworkTintKey.self] }
        set { self[DynamicArtworkTintKey.self] = newValue }
    }
}
