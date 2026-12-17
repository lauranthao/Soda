import Foundation
import MediaPlayer
import XCTest

@testable import HAoMusic

/// Lock-screen metadata truth tests (Phase 10).
///
/// Xcode-only: `NowPlayingManager` imports AVFoundation, Combine and
/// MediaPlayer, none of which exists in the Linux Swift toolchain, so these
/// tests cannot compile on Linux. Run them with `xcodebuild test`.
///
/// Same pattern as `NowPlayingRateTests`: call the real
/// `updateMetadata(for:duration:playbackRate:)` / `updateElapsed(_:rate:)` /
/// `clear()` on the real `NowPlayingManager.shared` and read back the center
/// the manager actually publishes to (`publishedInfoCenter`) — the same
/// surface the lock screen and Control Center read. NOTE: do NOT read
/// `MPNowPlayingInfoCenter.default()` here: the test host launches the app,
/// PlayerService attaches with a real AVPlayer, so a session exists and the
/// manager publishes to the session's own center, not the default one.
///
/// The track is built with `Track(localID:...)`, whose album has no cover
/// URL, so `updateMetadata` returns after publishing (no artwork fetch,
/// no network, no `ImageCache` traffic).
@MainActor
final class NowPlayingMetadataTests: XCTestCase {

    private func makeTrack() -> Track {
        Track(localID: -999, name: "测试歌曲", artist: "测试歌手", album: "测试专辑", durationMS: 200_000)
    }

    private var info: [String: Any]? {
        NowPlayingManager.shared.publishedInfoCenter.nowPlayingInfo
    }

    private var state: MPNowPlayingPlaybackState {
        NowPlayingManager.shared.publishedInfoCenter.playbackState
    }

    override func setUp() {
        super.setUp()
        NowPlayingManager.shared.clear()
    }

    override func tearDown() {
        NowPlayingManager.shared.clear()
        super.tearDown()
    }

    // MARK: - Metadata fields

    func testMetadataPublishesTitleArtistAlbumDuration() {
        NowPlayingManager.shared.updateMetadata(for: makeTrack(), duration: 200, playbackRate: 1)
        XCTAssertEqual(info?[MPMediaItemPropertyTitle] as? String, "测试歌曲")
        XCTAssertEqual(info?[MPMediaItemPropertyArtist] as? String, "测试歌手")
        XCTAssertEqual(info?[MPMediaItemPropertyAlbumTitle] as? String, "测试专辑")
        XCTAssertEqual(info?[MPMediaItemPropertyPlaybackDuration] as? Double, 200)
    }

    func testMetadataElapsedStartsAtZero() {
        NowPlayingManager.shared.updateMetadata(for: makeTrack(), duration: 200, playbackRate: 1)
        XCTAssertEqual(info?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, 0)
    }

    func testMetadataDeclaresAudioMediaType() {
        NowPlayingManager.shared.updateMetadata(for: makeTrack(), duration: 200, playbackRate: 1)
        let mediaType = (info?[MPNowPlayingInfoPropertyMediaType] as? NSNumber)?.uintValue
        XCTAssertEqual(mediaType, MPNowPlayingInfoMediaType.audio.rawValue)
    }

    // MARK: - Playback state

    func testMetadataPausedRateShowsPausedState() {
        NowPlayingManager.shared.updateMetadata(for: makeTrack(), duration: 200, playbackRate: 0)
        XCTAssertEqual(state, .paused)
        XCTAssertEqual(info?[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 0)
    }

    func testMetadataPlayingRateShowsPlayingState() {
        NowPlayingManager.shared.updateMetadata(for: makeTrack(), duration: 200, playbackRate: 1)
        XCTAssertEqual(state, .playing)
        XCTAssertEqual(info?[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 1)
    }

    // MARK: - Elapsed updates and cleanup

    func testUpdateElapsedKeepsMetadata() {
        NowPlayingManager.shared.updateMetadata(for: makeTrack(), duration: 200, playbackRate: 1)
        NowPlayingManager.shared.updateElapsed(10, rate: 1.0)
        XCTAssertEqual(info?[MPMediaItemPropertyTitle] as? String, "测试歌曲")
        XCTAssertEqual(info?[MPMediaItemPropertyAlbumTitle] as? String, "测试专辑")
        XCTAssertEqual(info?[MPMediaItemPropertyPlaybackDuration] as? Double, 200)
        XCTAssertEqual(info?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, 10)
        XCTAssertEqual(info?[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 1)
    }

    func testClearRemovesMetadataAndStopsState() {
        NowPlayingManager.shared.updateMetadata(for: makeTrack(), duration: 200, playbackRate: 1)
        NowPlayingManager.shared.clear()
        XCTAssertNil(NowPlayingManager.shared.publishedInfoCenter.nowPlayingInfo)
        XCTAssertEqual(state, .stopped)
    }
}
