import Foundation
import XCTest

@testable import HAoMusic

/// Playback leg: cover swipe decisions, per-track AI tuning
/// and loudness trim, vocal level, ringtone trim ranges, file
/// naming, offline-lyrics bodies and encrypted-container detection.
/// Pure values only — no network, no audio, no localized strings.
final class PlaybackLegTests: XCTestCase {

    // MARK: - Cover swipe

    func testHorizontalSwipeLeftIsNextRightIsPrevious() {
        XCTAssertEqual(
            ArtworkSwipeDecision.decide(
                translation: -120, velocity: -300,
                cardWidth: 320, canGoPrevious: true),
            .next)
        XCTAssertEqual(
            ArtworkSwipeDecision.decide(
                translation: 120, velocity: 300,
                cardWidth: 320, canGoPrevious: true),
            .previous)
    }

    func testSwipeRightAtQueueHeadDoesNotCommit() {
        XCTAssertEqual(
            ArtworkSwipeDecision.decide(
                translation: 160, velocity: 400,
                cardWidth: 320, canGoPrevious: false),
            .none)
    }

    func testShortSwipeDoesNotCommit() {
        XCTAssertEqual(
            ArtworkSwipeDecision.decide(
                translation: -30, velocity: -40,
                cardWidth: 320, canGoPrevious: true),
            .none)
    }

    func testAxisDecisionNeedsHorizontalDominance() {
        XCTAssertEqual(
            ArtworkSwipeAxis.decide(velocityX: -500, velocityY: 100),
            .horizontal)
        XCTAssertNil(
            ArtworkSwipeAxis.decide(velocityX: 100, velocityY: -500))
        XCTAssertNil(
            ArtworkSwipeAxis.decide(velocityX: 300, velocityY: 300))
    }

    // MARK: - Loudness trim

    func testReplayGainAimsAtReference() {
        XCTAssertEqual(
            PerTrackTuning.replayGainDB(loudnessLUFS: -8, peakDBFS: -0.5),
            -6, accuracy: 0.001)
        XCTAssertEqual(
            PerTrackTuning.replayGainDB(loudnessLUFS: -20, peakDBFS: -12),
            6, accuracy: 0.001)
    }

    func testReplayGainBoostRespectsPeakHeadroom() {
        // Quiet master, hot peak: lift stops 1 dB under full scale.
        XCTAssertEqual(
            PerTrackTuning.replayGainDB(loudnessLUFS: -24, peakDBFS: -3),
            2, accuracy: 0.001)
    }

    func testReplayGainClampsAndIgnoresMissingData() {
        XCTAssertEqual(
            PerTrackTuning.replayGainDB(loudnessLUFS: -40, peakDBFS: -30),
            12, accuracy: 0.001)
        XCTAssertEqual(
            PerTrackTuning.replayGainDB(loudnessLUFS: 0, peakDBFS: 0),
            -12, accuracy: 0.001)
        XCTAssertEqual(
            PerTrackTuning.replayGainDB(loudnessLUFS: nil, peakDBFS: nil), 0)
    }

    // MARK: - AI preset

    private func analysis(mel: [Float], bpm: Double = 100,
                          vocal: [Float] = [0.5]) -> TrackAnalysis {
        TrackAnalysis(
            version: TrackAnalysis.currentVersion,
            bpm: bpm, bpmConfidence: 0.9,
            beats: [], downbeats: [], phraseBoundaries: [],
            rmsEnvelope: [], outroFadeStart: nil, introEnd: 0,
            duration: 200, melProfile: mel,
            keyPitchClass: nil, keyIsMinor: false, keyConfidence: 0,
            vocalActivity: vocal)
    }

    private func mel(low: Float, mid: Float, high: Float) -> [Float] {
        (0..<40).map { index in
            switch index {
            case ..<10: return low
            case 14..<26: return mid
            case 30...: return high
            default: return 0
            }
        }
    }

    func testAIPresetReadsSpectrumAndTempo() {
        XCTAssertEqual(
            PerTrackTuning.aiPreset(for: analysis(
                mel: mel(low: 0.6, mid: 0, high: 0), bpm: 140)),
            .electronic)
        XCTAssertEqual(
            PerTrackTuning.aiPreset(for: analysis(
                mel: mel(low: 0.6, mid: 0, high: 0), bpm: 90)),
            .deepBass)
        XCTAssertEqual(
            PerTrackTuning.aiPreset(for: analysis(
                mel: mel(low: -0.2, mid: 0, high: 0.6), bpm: 100)),
            .bright)
        XCTAssertEqual(
            PerTrackTuning.aiPreset(for: analysis(
                mel: mel(low: 0, mid: 0.3, high: 0), bpm: 100,
                vocal: [0.8])),
            .clearVocal)
        XCTAssertEqual(
            PerTrackTuning.aiPreset(for: analysis(
                mel: mel(low: 0, mid: 0, high: 0), bpm: 80,
                vocal: [0.05])),
            .classical)
    }

    func testAIPresetNeedsData() {
        XCTAssertNil(PerTrackTuning.aiPreset(for: analysis(mel: [])))
        XCTAssertNil(PerTrackTuning.aiPreset(for: analysis(mel: [0.1, 0.2])))
    }

    // MARK: - Vocal level

    func testVocalCutAmountMapping() {
        XCTAssertEqual(VocalCutDSP.cutAmount(vocalLevel: 1), 0, accuracy: 0.001)
        // The old accompaniment switch: level 0.3 subtracted 0.7.
        XCTAssertEqual(VocalCutDSP.cutAmount(vocalLevel: 0.3), 0.7, accuracy: 0.001)
        XCTAssertEqual(VocalCutDSP.cutAmount(vocalLevel: 0), 0.85, accuracy: 0.001)
        XCTAssertEqual(VocalCutDSP.cutAmount(vocalLevel: .nan), 0, accuracy: 0.001)
    }

    func testEffectsParametersVocalLevelRoundTrip() {
        let parameters = EffectsParameters(
            spatial: .off, reverb: .off, vocalLevel: 0.42, dynamics: .off)
        EffectsParameterStore.publish(parameters)
        XCTAssertEqual(EffectsParameterStore.load().vocalLevel, 0.42, accuracy: 0.001)
        EffectsParameterStore.reset()
        XCTAssertEqual(EffectsParameterStore.load().vocalLevel, 1, accuracy: 0.001)
    }

    func testSoundEffectParametersFoldTrimIntoPreamp() {
        let flat = SoundEffectParameters(
            preset: .original, custom: .flat, replayGainDB: -6)
        XCTAssertFalse(flat.isBypassed)
        XCTAssertEqual(flat.preampDB, -6, accuracy: 0.001)
        let unity = SoundEffectParameters(preset: .original, custom: .flat)
        XCTAssertTrue(unity.isBypassed)
        XCTAssertEqual(unity.preampDB, 0, accuracy: 0.001)
    }

    // MARK: - Ringtone trim

    func testRingtoneTrimClamps() {
        let clamped = RingtoneTrim.clamped(start: 190, length: 60, duration: 200)
        XCTAssertEqual(clamped.length, 40, accuracy: 0.001)
        XCTAssertEqual(clamped.start, 160, accuracy: 0.001)
        let short = RingtoneTrim.clamped(start: -5, length: 1, duration: 200)
        XCTAssertEqual(short.start, 0, accuracy: 0.001)
        XCTAssertEqual(short.length, 5, accuracy: 0.001)
    }

    // MARK: - File naming

    func testTrackFileNaming() {
        XCTAssertEqual(
            TrackFileNaming.baseName(artistNames: "A / B", title: "Song: One"),
            "A、B - Song One")
        XCTAssertEqual(
            TrackFileNaming.baseName(artistNames: "", title: "Solo"),
            "Solo")
        XCTAssertEqual(
            TrackFileNaming.uniqueFileName(
                "A - Song.flac", existing: ["A - Song.flac", "A - Song 2.flac"]),
            "A - Song 3.flac")
        XCTAssertEqual(
            TrackFileNaming.uniqueFileName("A - Song.flac", existing: []),
            "A - Song.flac")
    }

    // MARK: - Offline lyrics body

    func testLRCBodyNeedsTimedLines() {
        let timed = LyricResponse(
            lrc: .init(lyric: "[00:01.00]line"),
            tlyric: nil, romalrc: nil, yrc: nil, ytlrc: nil,
            yromalrc: nil, lyricUser: nil, transUser: nil,
            nolyric: nil, uncollected: nil)
        XCTAssertEqual(DocumentsDownloadMirror.lrcBody(from: timed),
                       "[00:01.00]line")
        let untimed = LyricResponse(
            lrc: .init(lyric: "no timestamps here"),
            tlyric: nil, romalrc: nil, yrc: nil, ytlrc: nil,
            yromalrc: nil, lyricUser: nil, transUser: nil,
            nolyric: nil, uncollected: nil)
        XCTAssertNil(DocumentsDownloadMirror.lrcBody(from: untimed))
    }

    // MARK: - Encrypted containers

    func testEncryptedContainerDetection() {
        XCTAssertEqual(
            AudioProbe.encryptedContainer(
                url: URL(string: "https://x.test/a.mgg")!, header: Data()),
            ".mgg")
        XCTAssertEqual(
            AudioProbe.encryptedContainer(
                url: URL(string: "https://x.test/a.bin")!,
                header: Data("CTENFDAM".utf8)),
            ".ncm")
        XCTAssertEqual(
            AudioProbe.encryptedContainer(
                url: URL(string: "https://x.test/a.qmcflac")!, header: Data()),
            ".qmcflac")
        XCTAssertNil(
            AudioProbe.encryptedContainer(
                url: URL(string: "https://x.test/a.flac")!,
                header: Data("fLaC".utf8)))
        XCTAssertNil(
            AudioProbe.encryptedContainer(
                url: URL(string: "https://x.test/a.mp3")!,
                header: Data("ID3".utf8)))
    }
}
