import XCTest

@testable import HAoMusic

/// Phase 2 (0.3.0) B1 tests: `Track.isNetEaseResolvable` — the single
/// statement of the strict per-platform isolation rule ("各平台只用自己
/// 真实数据"): a non-NetEase track's id must never reach the NetEase
/// endpoint. The predicate follows the track's platform handle, never
/// the sign of its id — a foreign track with a positive id is still
/// foreign, and the download path's `id > 0` gate alone would let it
/// through.
///
/// Pure model tests: no singleton, no network, no audio.
final class TrackIdentityTests: XCTestCase {

    private func neteaseSong() -> ProviderSong {
        ProviderSong(id: 123456, name: "NetEase Song", artists: "Artist",
                     album: "Album", coverURL: nil, duration: 180, source: .netease)
    }

    private func artists() -> [ArtistRef] { [ArtistRef(id: 0, name: "Artist")] }
    private func album() -> AlbumRef { AlbumRef(id: 0, name: "Album", picUrl: nil) }

    func testNetEaseTrackIsResolvable() {
        let track = Track(id: 123456, song: neteaseSong(), artists: artists(), album: album())
        XCTAssertTrue(track.isNetEaseResolvable, "a NetEase track's id may go to the NetEase endpoint")
    }

    func testQQTrackIsNotResolvable() {
        let song = ProviderSong(id: 0, name: "QQ Song", artists: "Artist", album: "Album",
                                coverURL: nil, duration: 180, source: .qq, qqMid: "mid-1")
        XCTAssertFalse(Track(qqSong: song).isNetEaseResolvable, "a QQ track carries a mid, not a NetEase id")
    }

    func testKugouTrackIsNotResolvable() {
        let song = ProviderSong(id: 0, name: "Kugou Song", artists: "Artist", album: "Album",
                                coverURL: nil, duration: 180, source: .kugou, kugouHash: "hash-1")
        XCTAssertFalse(Track(kugouSong: song).isNetEaseResolvable, "a Kugou track carries a hash, not a NetEase id")
    }

    func testQishuiTrackIsNotResolvable() {
        let song = ProviderSong(id: 0, name: "Qishui Song", artists: "Artist", album: "Album",
                                coverURL: nil, duration: 180, source: .qishui,
                                qishui: QishuiTrackReference(trackID: "qs-1"))
        XCTAssertFalse(Track(qishuiSong: song).isNetEaseResolvable, "a Qishui track carries a scene handle, not a NetEase id")
    }

    func testBodianTrackIsNotResolvable() {
        let song = ProviderSong(id: 0, name: "Bodian Song", artists: "Artist", album: "Album",
                                coverURL: nil, duration: 180, source: .bodian,
                                bodian: BodianTrackReference(musicID: "bd-1"))
        XCTAssertFalse(Track(bodianSong: song).isNetEaseResolvable, "a Bodian track carries a music id, not a NetEase id")
    }

    func testForeignTrackWithPositiveIDIsNotResolvable() {
        // The case the download path's `id > 0` gate alone would miss: a
        // Qishui track whose id happens to be positive is still foreign.
        let song = ProviderSong(id: 999, name: "Qishui Song", artists: "Artist", album: "Album",
                                coverURL: nil, duration: 180, source: .qishui,
                                qishui: QishuiTrackReference(trackID: "qs-1"))
        let track = Track(id: 999, song: song, artists: artists(), album: album())
        XCTAssertFalse(track.isNetEaseResolvable, "the predicate follows the platform handle, never the id's sign")
    }

    func testLocalTrackReadsResolvable() {
        // No platform handle at all: reads true by the predicate's letter,
        // but local tracks never reach the endpoint in playback — the
        // local-file branch in `resolveAndLoad` returns first — and the
        // prefetcher tolerates the failed lookup.
        let track = Track(localID: -1, name: "Local Song", artist: "Artist", album: "Album", durationMS: 180000)
        XCTAssertTrue(track.isNetEaseResolvable, "a local track carries no foreign handle")
    }

    // MARK: - Phase 7 A (0.3.0): the predicate checks EVERY foreign handle

    private func decodeTrack(json: String) throws -> Track {
        try JSONDecoder().decode(Track.self, from: Data(json.utf8))
    }

    func testDecodedKugouHandleWithoutPlatformSongIsNotResolvable() throws {
        // The case the old predicate missed: a persisted track can carry a
        // foreign handle without its `platformSong` (the decoder reads the
        // handles independently), and a positive id must not rescue it.
        let track = try decodeTrack(json: #"{"id": 123456, "name": "Kugou Song", "kugouHash": "hash-1"}"#)
        XCTAssertFalse(track.isNetEaseResolvable, "a Kugou handle without a platform song is still foreign")
    }

    func testDecodedQishuiHandleWithoutPlatformSongIsNotResolvable() throws {
        let track = try decodeTrack(json: #"{"id": 123456, "name": "Qishui Song", "qishuiTrackID": "qs-1"}"#)
        XCTAssertFalse(track.isNetEaseResolvable, "a Qishui handle without a platform song is still foreign")
    }

    func testDecodedBodianHandleWithoutPlatformSongIsNotResolvable() throws {
        let track = try decodeTrack(json: #"{"id": 123456, "name": "Bodian Song", "bodianMusicID": "bd-1"}"#)
        XCTAssertFalse(track.isNetEaseResolvable, "a Bodian handle without a platform song is still foreign")
    }

    func testDecodedLegacyNetEaseTrackIsResolvable() throws {
        // Control: a positive id with no handle at all is still NetEase.
        let track = try decodeTrack(json: #"{"id": 123456, "name": "NetEase Song"}"#)
        XCTAssertTrue(track.isNetEaseResolvable, "a handle-less track with a positive id is NetEase")
    }

    func testProviderSongDurationIsClamped() throws {
        func song(_ duration: TimeInterval) -> ProviderSong {
            ProviderSong(id: 1, name: "S", artists: "A", album: "A",
                         coverURL: nil, duration: duration, source: .netease)
        }
        XCTAssertEqual(song(-5).duration, 0)
        XCTAssertEqual(song(.infinity).duration, 0)
        XCTAssertEqual(song(.nan).duration, 0)
        XCTAssertEqual(song(100_000).duration, 86_400)
        XCTAssertEqual(song(180).duration, 180)
        let decoded = try JSONDecoder().decode(
            ProviderSong.self,
            from: Data(#"{"id":1,"name":"S","duration":100000}"#.utf8))
        XCTAssertEqual(decoded.duration, 86_400)
    }
}
