import SwiftUI
import XCTest
@testable import HAoMusic

/// Accent-as-text contrast (Phase 6a): the raw accent fails WCAG AA on
/// light backgrounds, so `Theme.accentText` / `Theme.destructiveText`
/// derive a text-safe variant per scheme. These tests cover the pure
/// derivation (`Color.textSafeHex`, `Color.contrastRatio`) — the dynamic
/// `Color` itself resolves per trait collection and is verified on
/// device, not here. No singletons, no UserDefaults, no await.
final class AccentTextContrastTests: XCTestCase {
    /// The accent values the app can show without a custom pick: the
    /// 5 presets in Settings → 外观 → 强调色 (the first is the default red).
    private var allAccents: [(name: String, hex: String)] {
        Theme.accentPresets
    }

    /// One custom hex composited over another at `alpha` (0...1),
    /// as "#RRGGBB". Models the accent washes behind glyphs
    /// (`Theme.accent.opacity(0.12)` tiles, 0.10 capsules).
    private func compositeHex(foreground: String, background: String, alpha: Double) -> String {
        guard let fg = Color.rgbComponents(ofHex: foreground),
              let bg = Color.rgbComponents(ofHex: background) else {
            XCTFail("bad fixture hex: \(foreground) / \(background)")
            return background
        }
        func mix(_ f: Double, _ b: Double) -> Int { Int((f * alpha + b * (1 - alpha)) * 255 + 0.5) }
        return String(format: "#%02X%02X%02X", mix(fg.r, bg.r), mix(fg.g, bg.g), mix(fg.b, bg.b))
    }

    private func ratio(_ fg: String, _ bg: String, _ label: String) -> Double {
        guard let value = Color.contrastRatio(betweenHex: fg, andHex: bg) else {
            XCTFail("contrastRatio nil for \(fg) vs \(bg) (\(label))")
            return 0
        }
        return value
    }

    // MARK: - The gap (audit §6.1, re-measured, not copied)

    func testRawAccentFailsLightBackground() {
        // Audit said "about 3.7:1": the default red measures 3.74:1 vs
        // white. Every preset fails 4.5:1 on a light background.
        let red = ratio(Theme.defaultAccentHex, "FFFFFF", "default red vs white")
        XCTAssertTrue(red > 3.7 && red < 3.8, "default red vs white is \(red), expected ~3.74")
        for preset in Theme.accentPresets {
            XCTAssertLessThan(ratio(preset.hex, "FFFFFF", preset.name), 4.5, preset.name)
        }
    }

    func testRawAccentPassesDarkBackground() {
        // The gap is light-mode only: every preset already clears 4.5:1
        // vs black, which is why the dark variant keeps the raw value.
        for preset in Theme.accentPresets {
            XCTAssertGreaterThanOrEqual(ratio(preset.hex, "000000", preset.name), 4.5, preset.name)
        }
    }

    // MARK: - Light variant (>= 4.5:1 on every real light surface)

    func testTextSafeLightPassesWhite() {
        for accent in allAccents {
            let safe = Color.textSafeHex(for: accent.hex, darkBackground: false)
            XCTAssertGreaterThanOrEqual(ratio(safe, "FFFFFF", accent.name), 4.5, accent.name)
        }
    }

    func testTextSafeLightPassesGroupedBackground() {
        // Form rows sit on grouped #F2F2F7, not pure white.
        for accent in allAccents {
            let safe = Color.textSafeHex(for: accent.hex, darkBackground: false)
            XCTAssertGreaterThanOrEqual(ratio(safe, "F2F2F7", accent.name), 4.5, accent.name)
        }
    }

    func testTextSafeLightPassesAccentWash() {
        // Glyphs on 12% accent washes (library tile, handoff capsule).
        for accent in allAccents {
            let safe = Color.textSafeHex(for: accent.hex, darkBackground: false)
            let wash = compositeHex(foreground: accent.hex, background: "FFFFFF", alpha: 0.12)
            XCTAssertGreaterThanOrEqual(ratio(safe, wash, accent.name), 4.5, accent.name)
        }
    }

    func testTextSafeLightDarkensEveryAccent() {
        // The light variant is always a darker derivation of the base —
        // never the raw accent, never a different hue family.
        for accent in allAccents {
            let safe = Color.textSafeHex(for: accent.hex, darkBackground: false)
            XCTAssertNotEqual(safe.uppercased(), "#\(accent.hex.uppercased())", accent.name)
        }
    }

    // MARK: - Dark variant (raw for presets, lightened only when needed)

    func testTextSafeDarkUnchangedForPresets() {
        // Zero visual change in dark mode: every preset + the default red
        // already clear the internal 5.6:1 target vs black.
        for accent in allAccents {
            XCTAssertEqual(
                Color.textSafeHex(for: accent.hex, darkBackground: true).uppercased(),
                "#\(accent.hex.uppercased())", accent.name)
        }
    }

    func testTextSafeDarkPassesBlackAndGrouped() {
        for accent in allAccents {
            let safe = Color.textSafeHex(for: accent.hex, darkBackground: true)
            XCTAssertGreaterThanOrEqual(ratio(safe, "000000", accent.name), 4.5, accent.name)
            XCTAssertGreaterThanOrEqual(ratio(safe, "1C1C1E", accent.name), 4.5, accent.name)
            let wash = compositeHex(foreground: accent.hex, background: "000000", alpha: 0.12)
            XCTAssertGreaterThanOrEqual(ratio(safe, wash, accent.name), 4.5, accent.name)
        }
    }

    // MARK: - Arbitrary custom colors (ColorPicker is free-form)

    func testTextSafeArbitraryCustomColors() {
        let customs = ["FFFF00", "FFD700", "FF69B4", "00FFFF", "800080",
                       "000080", "FFFFFF", "CCCCCC", "7CFC00", "FFA500",
                       "8B4513", "123456", "00FF00", "FF0000"]
        for hex in customs {
            let light = Color.textSafeHex(for: hex, darkBackground: false)
            XCTAssertGreaterThanOrEqual(ratio(light, "FFFFFF", hex), 4.5, hex)
            XCTAssertGreaterThanOrEqual(ratio(light, "F2F2F7", hex), 4.5, hex)
            let dark = Color.textSafeHex(for: hex, darkBackground: true)
            XCTAssertGreaterThanOrEqual(ratio(dark, "000000", hex), 4.5, hex)
            XCTAssertGreaterThanOrEqual(ratio(dark, "1C1C1E", hex), 4.5, hex)
        }
    }

    func testTextSafeDarkLightensVeryDarkCustom() {
        // A navy custom is far below 4.5:1 vs black raw, so the dark
        // variant must lighten it — the hue stays, the value moves.
        let safe = Color.textSafeHex(for: "000080", darkBackground: true)
        XCTAssertNotEqual(safe.uppercased(), "#000080")
        XCTAssertGreaterThanOrEqual(ratio(safe, "000000", "navy dark"), 4.5)
    }

    // MARK: - Robustness

    func testTextSafeFallsBackOnInvalidHex() {
        // An invalid stored hex behaves exactly like the default red,
        // in both schemes — never a crash, never an unparseable output.
        for dark in [false, true] {
            XCTAssertEqual(
                Color.textSafeHex(for: "not-a-color", darkBackground: dark),
                Color.textSafeHex(for: Theme.defaultAccentHex, darkBackground: dark))
        }
    }

    func testTextSafeHexOutputIsValidHex() {
        for accent in allAccents {
            for dark in [false, true] {
                let safe = Color.textSafeHex(for: accent.hex, darkBackground: dark)
                XCTAssertNotNil(Color(hex: safe), "\(accent.name) dark=\(dark): \(safe)")
            }
        }
    }

    func testContrastRatioRejectsInvalidHex() {
        XCTAssertNil(Color.contrastRatio(betweenHex: "ZZZZZZ", andHex: "FFFFFF"))
        XCTAssertNil(Color.contrastRatio(betweenHex: "FFFFFF", andHex: ""))
        XCTAssertEqual(Color.contrastRatio(betweenHex: "FFFFFF", andHex: "000000") ?? 0, 21, accuracy: 0.001)
        XCTAssertEqual(Color.contrastRatio(betweenHex: "000000", andHex: "000000") ?? 0, 1, accuracy: 0.001)
    }
}
