import XCTest

@testable import HAoMusic

/// Forced alignment of known lyrics against a recognized
/// transcript, pure logic: the trigger decision, recognition
/// windows, locale choice, and the character alignment that
/// retimes lines. Synthetic transcripts stand in for the
/// recognizer — shifted, with characters dropped and misheard,
/// the way singing actually comes back.
final class LyricsForcedAlignmentTests: XCTestCase {

    private let texts = [
        "walking down the quiet river road",
        "morning light is breaking over hills",
        "every shadow turns to gold again",
        "carry me beyond the silver tide",
        "singing softly through the falling rain",
        "homeward bound beneath a paper moon",
        "all the stars are listening tonight",
        "hold the moment let it never fade",
    ]

    private func lines(shift: TimeInterval = 0) -> [ForcedAlignmentLine] {
        texts.enumerated().map { index, text in
            let time = 10 + Double(index) * 5 + shift
            return ForcedAlignmentLine(
                text: text, time: time, end: time + 4, isSung: true)
        }
    }

    /// The transcript of the same lines sung `shift` seconds away
    /// from where the lyric sheet puts them, with every fifth
    /// character dropped and a few misheard.
    private func transcript(shift: TimeInterval) -> [RecognizedSegment] {
        texts.enumerated().map { index, text in
            var characters = Array(text)
            for position in characters.indices where position % 5 == 4 {
                characters[position] = " "
            }
            if characters.count > 3 { characters[2] = "x" }
            return RecognizedSegment(
                text: String(characters),
                start: 10 + Double(index) * 5 + shift, duration: 4)
        }
    }

    // MARK: - Trigger

    func testShouldRun_MismatchedVoteRuns() {
        XCTAssertTrue(LyricsForcedAlignment.shouldRun(
            voteMismatched: true, onsetConfident: true,
            winnerHasWordTiming: false, gateNormal: false,
            sungLineCount: 20))
    }

    func testShouldRun_UnconfidentOnsetRuns() {
        XCTAssertTrue(LyricsForcedAlignment.shouldRun(
            voteMismatched: false, onsetConfident: false,
            winnerHasWordTiming: false, gateNormal: true,
            sungLineCount: 20))
    }

    func testShouldRun_ConfidentOnsetAndFittingVoteSkips() {
        XCTAssertFalse(LyricsForcedAlignment.shouldRun(
            voteMismatched: false, onsetConfident: true,
            winnerHasWordTiming: false, gateNormal: true,
            sungLineCount: 20))
    }

    func testShouldRun_WordTimedFittingLyricsAreTrusted() {
        XCTAssertFalse(LyricsForcedAlignment.shouldRun(
            voteMismatched: false, onsetConfident: true,
            winnerHasWordTiming: true, gateNormal: true,
            sungLineCount: 20))
    }

    func testShouldRun_ScaledSheetRunsEvenWhenOnsetConfident() {
        XCTAssertTrue(LyricsForcedAlignment.shouldRun(
            voteMismatched: false, onsetConfident: true,
            winnerHasWordTiming: true, gateNormal: false,
            sungLineCount: 20))
    }

    func testShouldRun_TooFewLinesSkips() {
        XCTAssertFalse(LyricsForcedAlignment.shouldRun(
            voteMismatched: true, onsetConfident: false,
            winnerHasWordTiming: false, gateNormal: false,
            sungLineCount: 3))
    }

    // MARK: - Windows

    func testChunks_ShortSongIsOneWindow() {
        let chunks = LyricsForcedAlignment.chunks(duration: 40)
        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks[0].acceptStart, 0)
        XCTAssertEqual(chunks[0].acceptEnd, 40)
    }

    func testChunks_AcceptWindowsTileTheSong() {
        let chunks = LyricsForcedAlignment.chunks(duration: 240)
        XCTAssertGreaterThan(chunks.count, 3)
        XCTAssertEqual(chunks.first?.acceptStart, 0)
        XCTAssertEqual(chunks.last?.acceptEnd, 240)
        for index in 1..<chunks.count {
            XCTAssertEqual(chunks[index].acceptStart,
                           chunks[index - 1].acceptEnd, accuracy: 0.001)
            XCTAssertLessThan(chunks[index].start, chunks[index].acceptStart)
            XCTAssertLessThanOrEqual(chunks[index].end - chunks[index].start,
                                     LyricsForcedAlignment.chunkWindow)
        }
    }

    func testChunks_NoDurationNoWindows() {
        XCTAssertTrue(LyricsForcedAlignment.chunks(duration: 0).isEmpty)
    }

    // MARK: - Locale

    private func scriptText(_ scalarValue: UInt32, count: Int) -> String {
        String(repeating: String(UnicodeScalar(scalarValue)!), count: count)
    }

    func testLocale_ByDominantScript() {
        XCTAssertEqual(
            LyricsForcedAlignment.localeIdentifier(
                forTexts: [scriptText(0x6B4C, count: 40)]), "zh-CN")
        XCTAssertEqual(
            LyricsForcedAlignment.localeIdentifier(
                forTexts: [scriptText(0x3042, count: 40)]), "ja-JP")
        XCTAssertEqual(
            LyricsForcedAlignment.localeIdentifier(
                forTexts: [scriptText(0xAC00, count: 40)]), "ko-KR")
        XCTAssertEqual(
            LyricsForcedAlignment.localeIdentifier(
                forTexts: ["walking down the river"]), "en-US")
    }

    // MARK: - Retiming

    func testRetime_RecoversConstantShiftThroughNoise() {
        let result = LyricsForcedAlignment.retime(
            lines: lines(), segments: transcript(shift: 6),
            audioDuration: 90)
        guard let unwrapped = result else {
            XCTFail("expected a retiming")
            return
        }
        XCTAssertEqual(unwrapped.medianShift, 6, accuracy: 0.6)
        XCTAssertGreaterThanOrEqual(unwrapped.coverage, 0.75)
        for (index, time) in unwrapped.lineTimes.enumerated() {
            XCTAssertEqual(time, 16 + Double(index) * 5, accuracy: 0.8)
        }
    }

    func testRetime_AgreeingTranscriptShiftsNothing() {
        let result = LyricsForcedAlignment.retime(
            lines: lines(), segments: transcript(shift: 0),
            audioDuration: 90)
        XCTAssertEqual(result?.medianShift ?? 99, 0, accuracy: 0.6)
    }

    func testRetime_UnrelatedTranscriptIsRejected() {
        let segments = (0..<8).map { index in
            RecognizedSegment(
                text: "zzzz qqqq xxxx jjjj vvvv",
                start: 10 + Double(index) * 5, duration: 4)
        }
        XCTAssertNil(LyricsForcedAlignment.retime(
            lines: lines(), segments: segments, audioDuration: 90))
    }

    func testRetime_EmptyTranscriptIsRejected() {
        XCTAssertNil(LyricsForcedAlignment.retime(
            lines: lines(), segments: [], audioDuration: 90))
    }

    func testRetime_UnanchoredLineInterpolatesMonotonically() {
        // The middle line is not recognized at all (a mumbled
        // verse); its neighbours anchor 8 s late, so it must land
        // between them, 8 s late as well.
        var segments = transcript(shift: 8)
        segments.remove(at: 3)
        let result = LyricsForcedAlignment.retime(
            lines: lines(), segments: segments, audioDuration: 100)
        guard let result else {
            XCTFail("expected a retiming")
            return
        }
        XCTAssertEqual(result.lineTimes[3], 10 + 3 * 5 + 8, accuracy: 1.0)
        for index in 1..<result.lineTimes.count {
            XCTAssertGreaterThanOrEqual(
                result.lineTimes[index], result.lineTimes[index - 1])
            XCTAssertGreaterThan(result.lineEnds[index], result.lineTimes[index])
        }
    }

    func testRetime_RepeatedChorusAnchorsToItsOwnOccurrence() {
        // Chorus lines repeat after a longer gap in the audio than
        // the sheet allows: the second occurrence must anchor
        // late, not collapse onto the first.
        let chorus = [
            "we are shining like the morning",
            "we are rising with the sun",
        ]
        var sheet: [ForcedAlignmentLine] = []
        var sung: [RecognizedSegment] = []
        let sheetTimes: [TimeInterval] = [10, 15, 20, 25, 30, 35, 40, 45]
        let sungTimes: [TimeInterval] = [10, 15, 20, 25, 42, 47, 52, 57]
        let verse = [
            "walking down the quiet river road",
            "morning light is breaking over hills",
            "every shadow turns to gold again",
            "carry me beyond the silver tide",
        ]
        for index in 0..<8 {
            let text = index < 4 ? verse[index] : chorus[index % 2]
            sheet.append(ForcedAlignmentLine(
                text: text, time: sheetTimes[index],
                end: sheetTimes[index] + 4, isSung: true))
            sung.append(RecognizedSegment(
                text: text, start: sungTimes[index], duration: 4))
        }
        let result = LyricsForcedAlignment.retime(
            lines: sheet, segments: sung, audioDuration: 80)
        guard let result else {
            XCTFail("expected a retiming")
            return
        }
        XCTAssertEqual(result.lineTimes[4], 42, accuracy: 1.0)
        XCTAssertEqual(result.lineTimes[7], 57, accuracy: 1.0)
        XCTAssertEqual(result.lineTimes[0], 10, accuracy: 1.0)
    }

    func testNormalizedCharacters_DropsPunctuationAndCase() {
        XCTAssertEqual(
            LyricsForcedAlignment.normalizedCharacters(of: "Hello, World! 123"),
            Array("helloworld123"))
    }
}
