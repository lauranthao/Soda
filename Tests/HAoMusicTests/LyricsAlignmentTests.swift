import XCTest

@testable import HAoMusic

/// Automatic lyric alignment, pure logic: the duration gate and
/// linear scaling, the multi-source vote, same-song matching, and
/// the vocal-onset offset estimate. No network, no audio file, no
/// player — synthetic scores stand in for the analyzer's output.
final class LyricsAlignmentTests: XCTestCase {

    private func lyrics(lines: [(time: TimeInterval, end: TimeInterval, text: String)],
                        words: Bool = false) -> ParsedLyrics {
        ParsedLyrics(lines: lines.enumerated().map { index, line in
            LyricLine(
                id: index, time: line.time, end: line.end, text: line.text,
                words: words
                    ? [LyricWord(text: line.text, start: line.time,
                                 duration: line.end - line.time)]
                    : nil)
        })
    }

    private func candidate(_ source: LyricSourceKind, nominal: TimeInterval,
                           wordTiming: Bool = false) -> LyricCandidate {
        LyricCandidate(
            source: source,
            lyrics: lyrics(lines: [(10, 13, "first line"), (14, 17, "second line")],
                           words: wordTiming),
            nominalDuration: nominal, hasWordTiming: wordTiming)
    }

    // MARK: - Duration gate

    func testGate_WithinOneSecondIsNormal() {
        XCTAssertEqual(
            LyricsAlignment.gate(actualDuration: 240.8, nominalDuration: 240),
            .normal)
        XCTAssertEqual(
            LyricsAlignment.gate(actualDuration: 239.2, nominalDuration: 240),
            .normal)
    }

    func testGate_OneToEightSecondsScales() {
        XCTAssertEqual(
            LyricsAlignment.gate(actualDuration: 246, nominalDuration: 240),
            .scaled(factor: 246.0 / 240.0))
        XCTAssertEqual(
            LyricsAlignment.gate(actualDuration: 234, nominalDuration: 240),
            .scaled(factor: 234.0 / 240.0))
    }

    func testGate_BeyondEightSecondsIsMismatched() {
        XCTAssertEqual(
            LyricsAlignment.gate(actualDuration: 270, nominalDuration: 240),
            .mismatched)
        XCTAssertEqual(
            LyricsAlignment.gate(actualDuration: 210, nominalDuration: 240),
            .mismatched)
    }

    func testGate_UnknownDurationNeverCorrects() {
        XCTAssertEqual(
            LyricsAlignment.gate(actualDuration: 0, nominalDuration: 240), .normal)
        XCTAssertEqual(
            LyricsAlignment.gate(actualDuration: 240, nominalDuration: 0), .normal)
    }

    // MARK: - Scaling

    func testScaled_MovesLinesAndWordsTogether() {
        let original = lyrics(
            lines: [(10, 14, "hello"), (20, 24, "world")], words: true)
        let scaled = LyricsAlignment.scaled(original, by: 1.05)
        // Anchored at the first sung line: it does not move, the
        // spacing after it scales.
        XCTAssertEqual(scaled.lines[0].time, 10, accuracy: 0.0001)
        XCTAssertEqual(scaled.lines[0].end, 14.2, accuracy: 0.0001)
        XCTAssertEqual(scaled.lines[1].time, 20.5, accuracy: 0.0001)
        let word = scaled.lines[0].words?.first
        XCTAssertEqual(word?.start ?? -1, 10, accuracy: 0.0001)
        XCTAssertEqual(word?.duration ?? -1, 4.2, accuracy: 0.0001)
        XCTAssertEqual(scaled.lines[0].text, "hello")
    }

    func testScaled_FactorOneIsIdentity() {
        let original = lyrics(lines: [(10, 14, "hello")])
        XCTAssertEqual(LyricsAlignment.scaled(original, by: 1), original)
    }

    // MARK: - Vote

    func testVote_WordTimingWinsWhenDurationFitIsClose() {
        let ttml = candidate(.ttml, nominal: 240, wordTiming: true)
        let netease = candidate(.netease, nominal: 239.6)
        XCTAssertEqual(
            LyricsAlignment.best(of: [netease, ttml], referenceDuration: 240)?.source,
            .ttml)
    }

    func testVote_DurationFitBeatsWordTimingWhenFarOff() {
        // The word-timed sheet belongs to a 6 s longer recording; the
        // line-timed one matches the audio. Fit wins.
        let ttml = candidate(.ttml, nominal: 246, wordTiming: true)
        let qq = candidate(.qq, nominal: 240.2)
        XCTAssertEqual(
            LyricsAlignment.best(of: [ttml, qq], referenceDuration: 240)?.source,
            .qq)
    }

    func testVote_MismatchedRecordingLosesToAnyFit() {
        let ttml = candidate(.ttml, nominal: 285, wordTiming: true)
        let kugou = candidate(.kugou, nominal: 247)
        XCTAssertEqual(
            LyricsAlignment.best(of: [ttml, kugou], referenceDuration: 240)?.source,
            .kugou)
    }

    func testVote_SourceQualityBreaksTies() {
        let kugou = candidate(.kugou, nominal: 240)
        let netease = candidate(.netease, nominal: 240)
        XCTAssertEqual(
            LyricsAlignment.best(of: [kugou, netease], referenceDuration: 240)?.source,
            .netease)
    }

    func testVote_EmptyLyricsNeverWin() {
        let empty = LyricCandidate(
            source: .ttml, lyrics: ParsedLyrics(),
            nominalDuration: 240, hasWordTiming: true)
        let real = candidate(.kugou, nominal: 250)
        XCTAssertEqual(
            LyricsAlignment.best(of: [empty, real], referenceDuration: 240)?.source,
            .kugou)
        XCTAssertNil(LyricsAlignment.best(of: [empty], referenceDuration: 240))
        XCTAssertNil(LyricsAlignment.best(of: [], referenceDuration: 240))
    }

    // MARK: - Same-song matching

    func testMatch_TitleAndArtistRequired() {
        XCTAssertTrue(LyricsAlignment.titleArtistMatches(
            trackName: "Blue Sky", trackArtists: ["A Singer"],
            candidateName: "blue sky", candidateArtistsText: "A Singer / Guest"))
        XCTAssertFalse(LyricsAlignment.titleArtistMatches(
            trackName: "Blue Sky", trackArtists: ["A Singer"],
            candidateName: "Blue Sky", candidateArtistsText: "Someone Else"))
        XCTAssertFalse(LyricsAlignment.titleArtistMatches(
            trackName: "Blue Sky", trackArtists: ["A Singer"],
            candidateName: "Blue Sky (Live)", candidateArtistsText: "A Singer"))
    }

    // MARK: - First sung line

    func testFirstSungLine_SkipsCreditsAndBlanks() {
        let sheet = lyrics(lines: [
            (0, 2, "x"), (2, 4, "词：someone"), (12, 15, "real first line"),
        ])
        XCTAssertEqual(
            LyricsAlignment.firstSungLine(in: sheet)?.time ?? -1, 12, accuracy: 0.0001)
    }

    // MARK: - Vocal onset

    private func scores(fps: Double, seconds: Double,
                        vocalFrom: TimeInterval?, level: Float = 0.85) -> [Float] {
        (0..<Int(fps * seconds)).map { index in
            guard let vocalFrom, Double(index) / fps >= vocalFrom else { return 0.05 }
            return level
        }
    }

    func testOnset_FindsDelayedVocal() {
        let onset = LyricsAlignment.vocalOnset(
            scores: scores(fps: 50, seconds: 60, vocalFrom: 21.5),
            fps: 50, expected: 20)
        XCTAssertNotNil(onset)
        XCTAssertEqual(onset?.time ?? -1, 21.5, accuracy: 0.35)
        XCTAssertGreaterThan(onset?.confidence ?? 0, 0.5)
    }

    func testOnset_FindsEarlyVocal() {
        let onset = LyricsAlignment.vocalOnset(
            scores: scores(fps: 50, seconds: 60, vocalFrom: 17),
            fps: 50, expected: 20)
        XCTAssertEqual(onset?.time ?? -1, 17, accuracy: 0.35)
    }

    func testOnset_WeakScoresFindNothing() {
        XCTAssertNil(LyricsAlignment.vocalOnset(
            scores: scores(fps: 50, seconds: 60, vocalFrom: 20, level: 0.3),
            fps: 50, expected: 20))
        XCTAssertNil(LyricsAlignment.vocalOnset(
            scores: scores(fps: 50, seconds: 60, vocalFrom: nil),
            fps: 50, expected: 20))
    }

    func testOnset_LoudFromWindowStartIsNotConfident() {
        // Something scores like a voice from long before the first
        // line: the crossing is pinned to the window edge and the
        // confidence gate must reject the resulting offset.
        let onset = LyricsAlignment.vocalOnset(
            scores: scores(fps: 50, seconds: 60, vocalFrom: 0),
            fps: 50, expected: 20)
        XCTAssertNotNil(onset)
        XCTAssertNil(LyricsAlignment.autoOffset(
            firstLineTime: 20, detectedOnset: onset?.time ?? 0,
            confidence: onset?.confidence ?? 0))
    }

    // MARK: - Offset gate

    func testAutoOffset_SignAndGates() {
        // Vocal later than the sheet: lyrics must be held back.
        XCTAssertEqual(
            LyricsAlignment.autoOffset(
                firstLineTime: 20, detectedOnset: 21.5, confidence: 0.9) ?? 99,
            -1.5, accuracy: 0.0001)
        // Vocal earlier: lyrics run ahead.
        XCTAssertEqual(
            LyricsAlignment.autoOffset(
                firstLineTime: 20, detectedOnset: 18.8, confidence: 0.9) ?? 99,
            1.2, accuracy: 0.0001)
        // Under the confidence gate: no offset.
        XCTAssertNil(LyricsAlignment.autoOffset(
            firstLineTime: 20, detectedOnset: 21.5, confidence: 0.4))
        // Implausibly large: a wrong detection, not a wrong sheet.
        XCTAssertNil(LyricsAlignment.autoOffset(
            firstLineTime: 20, detectedOnset: 29, confidence: 0.95))
        // Tiny: exactly zero, so the cache stores a settled answer.
        XCTAssertEqual(
            LyricsAlignment.autoOffset(
                firstLineTime: 20, detectedOnset: 20.04, confidence: 0.9) ?? 99,
            0, accuracy: 0.0001)
    }

    func testOnset_RejectsNonFiniteInputs() {
        let valid = scores(fps: 50, seconds: 60, vocalFrom: 20)
        XCTAssertNil(LyricsAlignment.vocalOnset(
            scores: valid, fps: .infinity, expected: 20))
        XCTAssertNil(LyricsAlignment.vocalOnset(
            scores: valid, fps: .nan, expected: 20))
        XCTAssertNil(LyricsAlignment.vocalOnset(
            scores: valid, fps: 50, expected: .infinity))
        XCTAssertNil(LyricsAlignment.vocalOnset(
            scores: valid, fps: 50, expected: .nan))
        XCTAssertNil(LyricsAlignment.vocalOnset(
            scores: valid, fps: 50, expected: -5))
        XCTAssertNil(LyricsAlignment.autoOffset(
            firstLineTime: .nan, detectedOnset: 20, confidence: 0.9))
        XCTAssertNil(LyricsAlignment.autoOffset(
            firstLineTime: 20, detectedOnset: .infinity, confidence: 0.9))
    }
}
