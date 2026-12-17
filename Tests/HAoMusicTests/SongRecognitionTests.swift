import XCTest

@testable import HAoMusic

/// Dual-engine recognition: window shaping, gain normalisation,
/// PCM encoding, and the Kugou candidate gate/mapping. No network,
/// no mic — payloads mirror the live gateway shapes verified
/// 2026-12-13.
final class SongRecognitionTests: XCTestCase {

    // MARK: - Normalisation

    func testQuietWindowIsRaisedToTargetRMS() {
        // Amplitude 0.03 (RMS ~0.021) needs ~8.5x gain, inside the
        // 12x cap; a 0.01 window would need ~25x and is covered by
        // the gain-cap test below instead.
        let quiet = (0..<24_000).map {
            Float(0.03) * sin(Float($0) * 0.1)
        }
        let normalized = SongRecognitionAudioProcessing.normalized(quiet)
        let rms = (normalized.reduce(Float(0)) { $0 + $1 * $1 }
            / Float(normalized.count)).squareRoot()
        XCTAssertEqual(
            rms, SongRecognitionAudioProcessing.targetRMS, accuracy: 0.01)
    }

    func testGainIsCappedForNearSilence() {
        let faint = [Float](repeating: 0.0005, count: 24_000)
        let normalized = SongRecognitionAudioProcessing.normalized(faint)
        XCTAssertLessThanOrEqual(
            normalized.map(abs).max() ?? 0,
            0.0005 * SongRecognitionAudioProcessing.maximumGain + 0.0001)
    }

    func testLoudWindowDoesNotClip() {
        let loud = (0..<24_000).map {
            Float(0.99) * sin(Float($0) * 0.05)
        }
        let normalized = SongRecognitionAudioProcessing.normalized(loud)
        XCTAssertLessThanOrEqual(
            normalized.map(abs).max() ?? 0,
            SongRecognitionAudioProcessing.peakCeiling + 0.0001)
    }

    func testSilenceStaysSilence() {
        let silence = [Float](repeating: 0, count: 24_000)
        XCTAssertEqual(
            SongRecognitionAudioProcessing.normalized(silence), silence)
    }

    // MARK: - Windows

    func testWindowsAreWholeThreeSeconds() {
        let sevenSeconds = [Float](repeating: 0.1, count: 56_000)
        let windows = SongRecognitionAudioProcessing.windows(
            from: sevenSeconds)
        XCTAssertEqual(windows.count, 2)
        XCTAssertTrue(windows.allSatisfy { $0.count == 24_000 })
    }

    func testShortCaptureFormsNoWindow() {
        XCTAssertTrue(SongRecognitionAudioProcessing.windows(
            from: [Float](repeating: 0.1, count: 8_000)).isEmpty)
    }

    // MARK: - PCM

    func testPCM16LittleEndian() {
        let data = SongRecognitionAudioProcessing.pcm16Data(
            from: [0, 1, -1, 0.5])
        XCTAssertEqual(data.count, 8)
        XCTAssertEqual(Array(data[0..<2]), [0, 0])
        XCTAssertEqual(Array(data[2..<4]), [0xFF, 0x7F])
        XCTAssertEqual(Array(data[4..<6]), [0x01, 0x80])
    }

    // MARK: - Kugou gate and mapping

    private func candidate(
        hit: Int, fpHit: Int, peakHit: Int, source: String = "origin"
    ) -> [String: Any] {
        [
            "songname": "屋顶",
            "singername": "温岚、周杰伦",
            "hash_128": "347BDED53FF74C06DCB59BD2838E3E86",
            "hash_320": "9E14F093F09BB1A04AF1AA6A70D7CF21",
            "timelength_128": 319_085,
            "mixsongid": 32_076_640,
            "album_id": "964127",
            "union_cover": "http://imge.kugou.com/stdmusic/{size}/20250125/x.jpg",
            "album": [["albumname": "爱回温", "albumid": "964127"]],
            "hit": hit, "FpHit": fpHit, "PeakHit": peakHit,
            "dist": "0.000", "source": source,
        ]
    }

    func testStrongCandidateMapsToPlayableKugouTrack() throws {
        let json: [String: Any] = [
            "status": 1, "error_code": 0,
            "data": [candidate(hit: 125, fpHit: 48, peakHit: 77)],
        ]
        let track = try KugouMusicAPI.recognitionTrack(from: json)
        XCTAssertEqual(track?.name, "屋顶")
        XCTAssertEqual(
            track?.kugouHash, "347BDED53FF74C06DCB59BD2838E3E86")
        XCTAssertEqual(track?.provider, .kugou)
        XCTAssertEqual(track?.durationMS, 319_085)
    }

    func testWeakCandidateIsRejected() throws {
        let json: [String: Any] = [
            "status": 1, "error_code": 0,
            "data": [candidate(hit: 20, fpHit: 5, peakHit: 15)],
        ]
        XCTAssertNil(try KugouMusicAPI.recognitionTrack(from: json))
    }

    func testRelatedFillerIsRejected() throws {
        let json: [String: Any] = [
            "status": 1, "error_code": 0,
            "data": [candidate(
                hit: 0, fpHit: 0, peakHit: 0, source: "related")],
        ]
        XCTAssertNil(try KugouMusicAPI.recognitionTrack(from: json))
    }

    func testNoMatchPayloadReturnsNil() throws {
        let json: [String: Any] = [
            "status": 1, "error_code": 0, "data": [String: Any](),
        ]
        XCTAssertNil(try KugouMusicAPI.recognitionTrack(from: json))
    }

    func testGatewayErrorThrows() {
        let json: [String: Any] = [
            "status": 0, "error_code": 20006, "data": [String: Any](),
        ]
        XCTAssertThrowsError(
            try KugouMusicAPI.recognitionTrack(from: json))
    }

    func testSignatureCoversPCMBytes() {
        let params = ["appid": "3116", "fpid": "1"]
        let one = KugouMusicAPI.recognitionSignature(
            params: params, pcm: Data([1, 2, 3]), signKey: "k")
        let two = KugouMusicAPI.recognitionSignature(
            params: params, pcm: Data([1, 2, 4]), signKey: "k")
        XCTAssertNotEqual(one, two)
        XCTAssertEqual(one.count, 32)
    }

    // MARK: - Uploaded file window plan

    #if os(iOS)
    func testFilePlanRejectsTooShortAudio() {
        XCTAssertTrue(SongRecognitionFilePlan.windowStarts(duration: 2.9).isEmpty)
        XCTAssertTrue(SongRecognitionFilePlan.windowStarts(duration: 0).isEmpty)
        XCTAssertTrue(SongRecognitionFilePlan.windowStarts(duration: .nan).isEmpty)
    }

    func testFilePlanWalksShortClipSequentially() {
        XCTAssertEqual(
            SongRecognitionFilePlan.windowStarts(duration: 3), [0])
        XCTAssertEqual(
            SongRecognitionFilePlan.windowStarts(duration: 10), [0, 3, 6])
        XCTAssertEqual(
            SongRecognitionFilePlan.windowStarts(duration: 15),
            [0, 3, 6, 9, 12])
    }

    func testFilePlanSamplesAcrossFullSong() {
        let starts = SongRecognitionFilePlan.windowStarts(duration: 240)
        XCTAssertEqual(starts.count, SongRecognitionFilePlan.maximumWindows)
        XCTAssertEqual(starts, starts.sorted())
        // Skips the opening seconds (often silence or a fade) and
        // every window fits inside the file.
        XCTAssertGreaterThan(starts[0], 0)
        for start in starts {
            XCTAssertLessThanOrEqual(start + 3, 240)
        }
    }

    func testFileErrorsAreHumanReadable() {
        for error in [SongRecognitionFileError.unreadable, .tooShort,
                      .silent, .decodeFailed] {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty)
        }
    }
    #endif
}
