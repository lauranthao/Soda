import Foundation
import XCTest

@testable import HAoMusic

/// Leg 3 features: lyric search snippet + explicit flag parsing,
/// floating-lyrics opacity clamp, sleep fade curve, and which
/// platforms the lyric tab may ask. Pure values only — no network,
/// no audio, no localized-string assertions.
final class Leg3FeatureTests: XCTestCase {

    // MARK: - Lyric snippet

    func testLyricSnippetPicksHighlightedLineAndStripsTags() {
        let lines = ["first line", "<b>matched line</b> continues", "third line"]
        XCTAssertEqual(Track.lyricSnippet(from: lines), "matched line continues")
    }

    func testLyricSnippetNilWithoutHighlight() {
        XCTAssertNil(Track.lyricSnippet(from: ["plain", "lines"]))
        XCTAssertNil(Track.lyricSnippet(from: []))
        XCTAssertNil(Track.lyricSnippet(from: nil))
        XCTAssertNil(Track.lyricSnippet(from: ["<b></b>"]))
    }

    // MARK: - Explicit flag (NetEase mark bit 20)

    private func decodeTrack(mark: Int?) throws -> Track {
        var object: [String: Any] = [
            "id": 42, "name": "Song",
            "ar": [["id": 1, "name": "Artist"]],
            "al": ["id": 2, "name": "Album", "picUrl": "https://example.com/a.jpg"],
            "dt": 200_000,
        ]
        if let mark { object["mark"] = mark }
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(Track.self, from: data)
    }

    func testExplicitMarkBitDecodes() throws {
        // Bit 20 set (the shape explicit rows return live).
        XCTAssertTrue(try decodeTrack(mark: 17_181_188_096).isExplicit)
        // Bits 13/18/34 without bit 20 (clean rows return this).
        XCTAssertFalse(try decodeTrack(mark: 17_180_139_520).isExplicit)
        XCTAssertFalse(try decodeTrack(mark: nil).isExplicit)
        XCTAssertFalse(try decodeTrack(mark: 0).isExplicit)
    }

    func testExplicitAndSnippetSurviveRoundTrip() throws {
        var track = try decodeTrack(mark: 1_048_576)
        track.lyricSnippet = "matched line"
        let data = try JSONEncoder().encode(track)
        let restored = try JSONDecoder().decode(Track.self, from: data)
        XCTAssertTrue(restored.isExplicit)
        XCTAssertEqual(restored.lyricSnippet, "matched line")
    }

    func testLyricSearchRowDecodesSnippetFromLyricsArray() throws {
        let object: [String: Any] = [
            "id": 7, "name": "Song",
            "ar": [["id": 1, "name": "Artist"]],
            "al": ["id": 2, "name": "Album"],
            "dt": 180_000,
            "lyrics": ["<b>matched</b>", "next line"],
        ]
        let data = try JSONSerialization.data(withJSONObject: object)
        let track = try JSONDecoder().decode(Track.self, from: data)
        XCTAssertEqual(track.lyricSnippet, "matched")
    }

    // MARK: - Lyric tab platform support

    @MainActor
    func testLyricTabOnlyAsksNetEase() {
        XCTAssertTrue(SearchViewModel.supports(.lyrics, provider: .netease))
        for provider in [MusicProvider.qq, .kugou, .qishui, .bodian] {
            XCTAssertFalse(SearchViewModel.supports(.lyrics, provider: provider),
                           "lyric search must not claim \(provider) support")
        }
        XCTAssertEqual(SearchViewModel.lyricSearchProviders, [.netease])
    }

    // MARK: - Floating lyrics opacity

    func testFloatingLyricsOpacityClamp() {
        XCTAssertEqual(SettingsManager.clampedFloatingLyricsOpacity(1.0), 1.0)
        XCTAssertEqual(SettingsManager.clampedFloatingLyricsOpacity(0.65), 0.65, accuracy: 0.0001)
        XCTAssertEqual(SettingsManager.clampedFloatingLyricsOpacity(0.0),
                       SettingsManager.floatingLyricsOpacityRange.lowerBound)
        XCTAssertEqual(SettingsManager.clampedFloatingLyricsOpacity(2.0),
                       SettingsManager.floatingLyricsOpacityRange.upperBound)
    }

    #if os(iOS)
    /// A replacement frame (opacity slider while paused, a seek, a
    /// forced resync) stamped at or before the queued frame must
    /// flush first; only a strictly later stamp may stack.
    func testFloatingLyricsFlushBeforeDuplicateTimestamp() {
        XCTAssertFalse(FloatingLyricsController.needsFlushBeforeEnqueue(
            presentationSeconds: 12, lastEnqueuedSeconds: nil))
        XCTAssertTrue(FloatingLyricsController.needsFlushBeforeEnqueue(
            presentationSeconds: 12, lastEnqueuedSeconds: 12))
        XCTAssertTrue(FloatingLyricsController.needsFlushBeforeEnqueue(
            presentationSeconds: 11.5, lastEnqueuedSeconds: 12))
        XCTAssertFalse(FloatingLyricsController.needsFlushBeforeEnqueue(
            presentationSeconds: 12.04, lastEnqueuedSeconds: 12))
    }
    #endif

    // MARK: - Sleep fade curve

    func testSleepFadeCurveEndsAtSilenceAndNeverExceedsBase() {
        XCTAssertEqual(SleepFade.level(base: 0.8, progress: 0), 0.8, accuracy: 0.0001)
        XCTAssertEqual(SleepFade.level(base: 0.8, progress: 1), 0, accuracy: 0.0001)
        XCTAssertEqual(SleepFade.level(base: 0.8, progress: 2), 0, accuracy: 0.0001)
        XCTAssertEqual(SleepFade.level(base: 0.8, progress: -1), 0.8, accuracy: 0.0001)
        var previous: Float = 1
        for step in 0...SleepFade.steps {
            let level = SleepFade.level(base: 1, progress: Double(step) / Double(SleepFade.steps))
            XCTAssertLessThanOrEqual(level, previous, "fade must only go down")
            XCTAssertGreaterThanOrEqual(level, 0)
            previous = level
        }
        XCTAssertGreaterThan(SleepFade.duration, 0)
        XCTAssertGreaterThan(SleepFade.steps, 0)
    }
}
