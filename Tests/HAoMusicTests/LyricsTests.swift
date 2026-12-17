import SwiftUI
import XCTest

@testable import HAoMusic

/// Phase 3 (0.3.0) lyrics tests: the pure lyric math — the karaoke wipe
/// alphas and the distance-graded row treatment — plus the lyric main
/// typography tokens (standing scale: 28 semibold sung, 22 regular
/// otherwise). No singleton, no network, no audio, no UI.
///
/// The weights are pinned by the token definition itself
/// (`Theme.Typography.lyricMainActiveWeight` / `lyricMainInactiveWeight`);
/// the tests pin the sizes, which are the values the standing scale
/// actually states.
final class LyricsTests: XCTestCase {

    // MARK: - LyricRowTreatment.blur

    func testBlur_ActiveLineIsSharp() {
        XCTAssertEqual(blur(distance: 0), 0)
    }

    func testBlur_GradesByDistanceAndOnlyNearestTwoRowsBlur() {
        // Only the nearest two rows blur (perf: every blurred row is its
        // own offscreen pass). Rows 3+ keep the opacity fade instead.
        XCTAssertEqual(blur(distance: 1), 0.8, accuracy: 0.001)
        XCTAssertEqual(blur(distance: 2), 1.6, accuracy: 0.001)
        XCTAssertEqual(blur(distance: 3), 0, accuracy: 0.001)
        XCTAssertEqual(blur(distance: 6), 0, accuracy: 0.001)
        XCTAssertEqual(blur(distance: -2), 1.6, accuracy: 0.001)
    }

    func testBlur_ZeroWhileBrowsingOrSuppressedOrWithNoLine() {
        XCTAssertEqual(LyricRowTreatment.blur(distance: 2, isBrowsing: true, reduceMotion: false, increasedContrast: false, gateSuppressed: false), 0)
        XCTAssertEqual(LyricRowTreatment.blur(distance: 2, isBrowsing: false, reduceMotion: true, increasedContrast: false, gateSuppressed: false), 0)
        XCTAssertEqual(LyricRowTreatment.blur(distance: 2, isBrowsing: false, reduceMotion: false, increasedContrast: true, gateSuppressed: false), 0)
        XCTAssertEqual(LyricRowTreatment.blur(distance: 2, isBrowsing: false, reduceMotion: false, increasedContrast: false, gateSuppressed: true), 0)
        XCTAssertEqual(LyricRowTreatment.blur(distance: nil, isBrowsing: false, reduceMotion: false, increasedContrast: false, gateSuppressed: false), 0)
    }

    private func blur(distance: Int?) -> CGFloat {
        LyricRowTreatment.blur(distance: distance, isBrowsing: false, reduceMotion: false,
                               increasedContrast: false, gateSuppressed: false)
    }

    // MARK: - LyricRowTreatment.opacity

    func testOpacity_ActiveLineIsFull() {
        XCTAssertEqual(LyricRowTreatment.opacity(distance: 3, isActive: true, isBrowsing: false, increasedContrast: false), 1)
    }

    func testOpacity_BrowsingAndNoLineHoldAtPointSevenTwo() {
        XCTAssertEqual(LyricRowTreatment.opacity(distance: 2, isActive: false, isBrowsing: true, increasedContrast: false), 0.72)
        XCTAssertEqual(LyricRowTreatment.opacity(distance: 2, isActive: false, isBrowsing: false, increasedContrast: true), 0.72)
        XCTAssertEqual(LyricRowTreatment.opacity(distance: nil, isActive: false, isBrowsing: false, increasedContrast: false), 0.72)
    }

    func testOpacity_SungLinesSitAtPointThreeZero() {
        XCTAssertEqual(LyricRowTreatment.opacity(distance: -1, isActive: false, isBrowsing: false, increasedContrast: false), 0.30, accuracy: 0.001)
        XCTAssertEqual(LyricRowTreatment.opacity(distance: -6, isActive: false, isBrowsing: false, increasedContrast: false), 0.30, accuracy: 0.001)
    }

    func testOpacity_UpcomingLinesFadeByDistance() {
        XCTAssertEqual(LyricRowTreatment.opacity(distance: 1, isActive: false, isBrowsing: false, increasedContrast: false), 0.525, accuracy: 0.001)
        XCTAssertEqual(LyricRowTreatment.opacity(distance: 5, isActive: false, isBrowsing: false, increasedContrast: false), 0.305, accuracy: 0.001)
    }

    // MARK: - LyricRowTreatment.scale / clampedDistance

    func testScale_ActiveAndBrowsingStayFullSize() {
        XCTAssertEqual(LyricRowTreatment.scale(isActive: true, isBrowsing: false), 1)
        XCTAssertEqual(LyricRowTreatment.scale(isActive: false, isBrowsing: true), 1)
        XCTAssertEqual(LyricRowTreatment.scale(isActive: false, isBrowsing: false), 0.98)
    }

    func testClampedDistance_CapsAtSix() {
        XCTAssertEqual(LyricRowTreatment.clampedDistance(3), 3)
        XCTAssertEqual(LyricRowTreatment.clampedDistance(10), 6)
        XCTAssertEqual(LyricRowTreatment.clampedDistance(-10), -6)
        XCTAssertNil(LyricRowTreatment.clampedDistance(nil))
    }

    // MARK: - LyricMainText.alphas

    private func line(text: String, words: [LyricWord]) -> LyricLine {
        LyricLine(id: 0, time: 0, end: 5, text: text,
                  translation: nil, romaji: nil, furigana: nil, words: words)
    }

    /// XCTest has no `[Double]`-with-accuracy overload: the accuracy
    /// overload is generic over `T: FloatingPoint`, so an array accuracy
    /// fails with "'[Double]' does not conform to 'FloatingPoint'"
    /// (Bitrise #86). Compare element by element with the scalar
    /// overload instead.
    private func assertAlphasEqual(_ actual: [Double], _ expected: [Double],
                                   accuracy: Double = 0.001,
                                   file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, "alphas count mismatch", file: file, line: line)
        for (a, e) in zip(actual, expected) {
            XCTAssertEqual(a, e, accuracy: accuracy, file: file, line: line)
        }
    }

    func testAlphas_BeforeWordStartsEverythingIsDim() {
        let line = line(text: "hi", words: [LyricWord(text: "hi", start: 1.0, duration: 1.0)])
        assertAlphasEqual(LyricMainText.alphas(for: line, words: line.words!, at: 0.0),
                          [0.28, 0.28])
    }

    func testAlphas_MidWordLightsLetterByLetter() {
        let line = line(text: "hi", words: [LyricWord(text: "hi", start: 1.0, duration: 1.0)])
        // Halfway through the first letter's 0.5 s slot: 0.28 + 0.72 * 0.5.
        assertAlphasEqual(LyricMainText.alphas(for: line, words: line.words!, at: 1.25),
                          [0.64, 0.28])
    }

    func testAlphas_AfterWordEndsEverythingIsBright() {
        let line = line(text: "hi", words: [LyricWord(text: "hi", start: 1.0, duration: 1.0)])
        assertAlphasEqual(LyricMainText.alphas(for: line, words: line.words!, at: 2.0),
                          [1.0, 1.0])
        assertAlphasEqual(LyricMainText.alphas(for: line, words: line.words!, at: 3.0),
                          [1.0, 1.0])
    }

    func testAlphas_PunctuationLightsWithPreviousLetter() {
        let line = line(text: "hi!", words: [LyricWord(text: "hi!", start: 0, duration: 1.0)])
        assertAlphasEqual(LyricMainText.alphas(for: line, words: line.words!, at: 0.25),
                          [0.64, 0.28, 0.28])
        assertAlphasEqual(LyricMainText.alphas(for: line, words: line.words!, at: 1.0),
                          [1.0, 1.0, 1.0])
    }

    func testAlphas_EmptyWordsReturnEmpty() {
        let line = line(text: "hi", words: [])
        XCTAssertEqual(LyricMainText.alphas(for: line, words: [], at: 0.5), [])
    }

    // MARK: - Lyric typography tokens

    func testLyricMainTokenMatchesStandingScale() {
        XCTAssertEqual(Theme.Typography.lyricMainActiveSize, 28)
        XCTAssertEqual(Theme.Typography.lyricMainInactiveSize, 22)
    }
}
