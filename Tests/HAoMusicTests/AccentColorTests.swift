import SwiftUI
import XCTest
@testable import HAoMusic

/// Accent color (chen 2026-12-02: 设置 → 外观 → 强调色): hex parsing,
/// light/dark variants, and the default-red fallback. Pure logic only —
/// no singletons, no UserDefaults.
final class AccentColorTests: XCTestCase {
    // MARK: - Hex parsing

    func testHexParsesWithAndWithoutHash() {
        XCTAssertEqual(Color(hex: "#EC4949")?.toHexString(), "#EC4949")
        XCTAssertEqual(Color(hex: "EC4949")?.toHexString(), "#EC4949")
        XCTAssertEqual(Color(hex: "ec4949")?.toHexString(), "#EC4949")
    }

    func testHexRejectsInvalid() {
        XCTAssertNil(Color(hex: ""))
        XCTAssertNil(Color(hex: "EC49"))
        XCTAssertNil(Color(hex: "EC49490"))
        XCTAssertNil(Color(hex: "ZZZZZZ"))
        XCTAssertNil(Color(hex: "#ZZZZZZ"))
    }

    func testHexRoundTrip() {
        for hex in ["000000", "FFFFFF", "1A2B3C", "F97316", "22C55E", "0EA5E9", "EC4899"] {
            XCTAssertEqual(Color(hex: hex)?.toHexString(), "#\(hex)")
        }
    }

    // MARK: - Light / dark variants

    func testDarkerReducesComponents() {
        XCTAssertEqual(Color(hex: "808080")?.darker(by: 0.5).toHexString(), "#404040")
        XCTAssertEqual(Color(hex: "808080")?.darker(by: 0).toHexString(), "#808080")
        XCTAssertEqual(Color(hex: "808080")?.darker(by: 1).toHexString(), "#000000")
    }

    func testLighterRaisesComponents() {
        XCTAssertEqual(Color(hex: "000000")?.lighter(by: 0.5).toHexString(), "#808080")
        XCTAssertEqual(Color(hex: "808080")?.lighter(by: 0).toHexString(), "#808080")
        XCTAssertEqual(Color(hex: "808080")?.lighter(by: 1).toHexString(), "#FFFFFF")
    }

    // MARK: - Resolver

    func testResolveAccentDefaultsToRed() {
        XCTAssertEqual(Theme.resolveAccent(customHex: nil).toHexString(), "#EC4949")
    }

    func testResolveAccentUsesCustomHex() {
        XCTAssertEqual(Theme.resolveAccent(customHex: "0EA5E9").toHexString(), "#0EA5E9")
    }

    func testResolveAccentFallsBackOnInvalidHex() {
        XCTAssertEqual(Theme.resolveAccent(customHex: "not-a-color").toHexString(), "#EC4949")
    }

    // MARK: - Presets

    func testPresetsAreValidHex() {
        for preset in Theme.accentPresets {
            XCTAssertNotNil(Color(hex: preset.hex), preset.name)
            XCTAssertFalse(preset.name.isEmpty)
        }
    }

    func testDefaultPresetMatchesDefaultAccent() {
        XCTAssertEqual(Theme.accentPresets.first?.hex, Theme.defaultAccentHex)
        XCTAssertEqual(Color(hex: Theme.defaultAccentHex)?.toHexString(),
                       Theme.defaultAccent.toHexString())
    }
}

/// Accent coordination: custom-colour clamp, on-accent foreground,
/// artwork purple push-out and tint contrast press. Pure logic only.
final class AccentCoordinationTests: XCTestCase {
    func testClampPushesPurpleOut() {
        for hex in ["8A2BFF", "C81F9E", "6A35D0", "FF00FF"] {
            let clamped = Color.clampedAccentHex(for: hex)
            XCTAssertNotNil(clamped)
            let rgb = Color.rgbComponents(ofHex: clamped ?? "")
            XCTAssertNotNil(rgb)
            let hsv = Color.hsvComponents(red: rgb?.r ?? 0, green: rgb?.g ?? 0, blue: rgb?.b ?? 0)
            XCTAssertFalse(DynamicArtworkTint.purpleBand.contains(hsv.hue), hex)
        }
    }

    func testClampAdjustsWhiteBlackAndGrey() {
        for hex in ["FFFFFF", "000000", "808080"] {
            let rgb = Color.rgbComponents(ofHex: Color.clampedAccentHex(for: hex) ?? "")
            XCTAssertNotNil(rgb)
            let hsv = Color.hsvComponents(red: rgb?.r ?? 0, green: rgb?.g ?? 0, blue: rgb?.b ?? 0)
            XCTAssertGreaterThanOrEqual(hsv.saturation, 0.40, hex)
            XCTAssertTrue((0.40...0.98).contains(hsv.brightness), hex)
        }
    }

    func testClampLeavesPresetsUnchanged() {
        for preset in Theme.accentPresets {
            XCTAssertEqual(Color.clampedAccentHex(for: preset.hex), "#\(preset.hex)")
        }
    }

    func testResolveAccentClampsStoredPurple() {
        let resolved = Theme.resolveAccent(customHex: "8A2BFF").toHexString()
        let rgb = Color.rgbComponents(ofHex: resolved)
        let hsv = Color.hsvComponents(red: rgb?.r ?? 0, green: rgb?.g ?? 0, blue: rgb?.b ?? 0)
        XCTAssertFalse(DynamicArtworkTint.purpleBand.contains(hsv.hue))
    }

    func testOnColorPicksReadableForeground() {
        // Bright yellow takes black glyphs; default red takes white.
        let yellow = Color.onColorComponents(red: 1, green: 0.85, blue: 0)
        XCTAssertEqual(yellow.r, 0)
        let red = Color.onColorComponents(red: 0.925, green: 0.286, blue: 0.286)
        XCTAssertEqual(red.r, 1)
    }

    func testPurplePushedComponentsKeepDepth() {
        let pushed = Color.purplePushedComponents(red: 0.54, green: 0.17, blue: 1)
        let hsv = Color.hsvComponents(red: pushed.r, green: pushed.g, blue: pushed.b)
        XCTAssertFalse(DynamicArtworkTint.purpleBand.contains(hsv.hue))
        XCTAssertEqual(hsv.brightness, 1, accuracy: 0.01)
        // Non-purple passes through untouched.
        let plain = Color.purplePushedComponents(red: 0.9, green: 0.3, blue: 0.3)
        XCTAssertEqual(plain.r, 0.9, accuracy: 0.0001)
    }

    func testDetailBackgroundNeverPurple() {
        let mixed = DetailArtworkMath.mixed(red: 0.54, green: 0.17, blue: 1)
        let hsv = Color.hsvComponents(red: mixed.red, green: mixed.green, blue: mixed.blue)
        XCTAssertFalse(DynamicArtworkTint.purpleBand.contains(hsv.hue))
    }

    func testMoodHexesAvoidPurpleAndIndigo() {
        for mood in ListeningModeMood.all {
            for hex in mood.hexes {
                let rgb = Color.rgbComponents(
                    ofHex: String(format: "%06X", hex))
                let hsv = Color.hsvComponents(
                    red: rgb?.r ?? 0, green: rgb?.g ?? 0, blue: rgb?.b ?? 0)
                XCTAssertFalse(DynamicArtworkTint.purpleBand.contains(hsv.hue),
                               "\(mood.id) \(hex)")
                XCTAssertFalse((0.64...0.70).contains(hsv.hue),
                               "\(mood.id) \(hex) indigo")
            }
        }
    }

    func testDynamicTintContrastPress() {
        for hue in [0.0, 0.13, 0.33, 0.58, 0.66, 0.92] {
            for dark in [false, true] {
                let tint = DynamicArtworkTint.make(
                    hue: hue, saturation: 0.9, brightness: 0.9, darkScheme: dark)
                XCTAssertNotNil(tint)
                let ratio = DynamicArtworkTint.contrastRatio(
                    hue: tint?.hue ?? 0, saturation: tint?.saturation ?? 0,
                    brightness: tint?.brightness ?? 0, darkScheme: dark)
                XCTAssertGreaterThanOrEqual(ratio, 4.5, "hue \(hue) dark \(dark)")
            }
        }
    }
}
