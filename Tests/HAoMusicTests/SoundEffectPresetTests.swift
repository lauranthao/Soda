import XCTest

@testable import HAoMusic

/// Sound-effect presets: pure-logic unit tests — the 8 new preset
/// curves (hiphop, dance, folk, rnb, lightMusic, lateNight, podcast,
/// bright) and the standard-preset list. No audio hardware, no
/// network, no localized-string assertions (the English test host
/// resolves English strings).
final class SoundEffectPresetTests: XCTestCase {
    private let newPresets: [SoundEffectPreset] = [
        .hiphop, .dance, .folk, .rnb, .lightMusic, .lateNight, .podcast, .bright,
    ]

    func testNewPresetsYieldTenBandsWithinGainRange() {
        for preset in newPresets {
            let gains = preset.configuration(custom: .flat).gains
            XCTAssertEqual(gains.count, EqualizerConfiguration.bandCount, "\(preset.rawValue) must have 10 bands")
            XCTAssertTrue(gains.allSatisfy { (-12...12).contains($0) }, "\(preset.rawValue) gains must stay in -12...12 dB")
        }
    }

    func testNewPresetsDifferFromFlat() {
        for preset in newPresets {
            XCTAssertNotEqual(preset.configuration(custom: .flat).gains, EqualizerConfiguration.flat.gains,
                              "\(preset.rawValue) must not be flat")
        }
    }

    func testHiphopBoostsLowsAndCutsMids() {
        let gains = SoundEffectPreset.hiphop.configuration(custom: .flat).gains
        XCTAssertEqual(gains, [5, 4, 3, 0, -1, 0, 1, 2, 3, 1])
    }

    func testDanceBoostsLowsAndHighs() {
        let gains = SoundEffectPreset.dance.configuration(custom: .flat).gains
        XCTAssertEqual(gains, [3, 4, 2, 0, -2, -1, 1, 3, 4, 3])
    }

    func testFolkStaysGentle() {
        let gains = SoundEffectPreset.folk.configuration(custom: .flat).gains
        XCTAssertEqual(gains, [1, 1, 2, 1, 0, 0, 1, 2, 1, 0])
        XCTAssertTrue(gains.allSatisfy { abs($0) <= 2 }, "folk must stay within +/-2 dB")
    }

    func testRnbBoostsLowsAndRollsOffTop() {
        let gains = SoundEffectPreset.rnb.configuration(custom: .flat).gains
        XCTAssertEqual(gains, [3, 3, 2, 1, 0, 1, 2, 1, 0, -1])
    }

    func testLightMusicLiftsHighsOnly() {
        let gains = SoundEffectPreset.lightMusic.configuration(custom: .flat).gains
        XCTAssertEqual(gains, [0, 0, 1, 0, 0, 0, 1, 2, 3, 2])
    }

    func testLateNightLiftsBothEnds() {
        let gains = SoundEffectPreset.lateNight.configuration(custom: .flat).gains
        XCTAssertEqual(gains, [4, 3, 2, 0, -1, -1, 0, 2, 3, 3])
    }

    func testPodcastCutsLowsAndLiftsMids() {
        let gains = SoundEffectPreset.podcast.configuration(custom: .flat).gains
        XCTAssertEqual(gains, [-4, -3, -2, -1, 0, 2, 3, 3, 1, -1])
    }

    func testBrightLiftsHighsAndCutsMids() {
        let gains = SoundEffectPreset.bright.configuration(custom: .flat).gains
        XCTAssertEqual(gains, [0, 0, 0, -1, -1, 0, 2, 3, 4, 3])
    }

    func testStandardPresetListIncludesNewPresets() {
        let standard = SoundEffectPreset.allCases.filter { $0 != .custom }
        XCTAssertEqual(standard.count, 16)
        for preset in newPresets {
            XCTAssertTrue(standard.contains(preset), "\(preset.rawValue) must appear in the preset list")
        }
    }

    func testCustomPresetReturnsCustomConfiguration() {
        let custom = EqualizerConfiguration(gains: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
        XCTAssertEqual(SoundEffectPreset.custom.configuration(custom: custom).gains, custom.gains)
    }
}
