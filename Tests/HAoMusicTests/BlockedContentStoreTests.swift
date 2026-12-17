import Foundation
import XCTest

@testable import HAoMusic

/// The local block list: persistence through injected defaults,
/// cross-platform song matching, artist matching by name, and the
/// filtering helpers the recommendation/search surfaces call.
/// Assertions stay on ids and counts, never on localized text.
@MainActor
final class BlockedContentStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var store: BlockedContentStore!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "test.blockedContent")!
        defaults.removePersistentDomain(forName: "test.blockedContent")
        store = BlockedContentStore(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: "test.blockedContent")
        store = nil
        defaults = nil
        super.tearDown()
    }

    private func makeTrack(id: Int, name: String, artists: [String],
                           source: ProviderSongSource = .netease) -> Track {
        let song = ProviderSong(id: id, name: name, artists: artists.joined(separator: " / "),
                                album: "A", coverURL: nil, duration: 180, source: source)
        return Track(id: id, song: song, artists: artists.map { ArtistRef(id: 0, name: $0) },
                     album: AlbumRef(id: 0, name: "A", picUrl: nil))
    }

    func testBlockSongPersistsAndFilters() {
        let track = makeTrack(id: 11, name: "Song One", artists: ["Artist A"])
        let other = makeTrack(id: 12, name: "Song Two", artists: ["Artist B"])
        XCTAssertTrue(store.blockSong(track))
        XCTAssertFalse(store.blockSong(track), "second block is a no-op")
        XCTAssertTrue(store.isBlocked(track))
        XCTAssertFalse(store.isBlocked(other))
        XCTAssertEqual(store.filtering([track, other]).map(\.id), [12])

        let reloaded = BlockedContentStore(defaults: defaults)
        XCTAssertEqual(reloaded.songs.count, 1)
        XCTAssertTrue(reloaded.isBlocked(track))
    }

    func testBlockedSongMatchesOtherPlatformVersion() {
        let netease = makeTrack(id: 11, name: "Song One", artists: ["Artist A"])
        let qqVersion = makeTrack(id: -99, name: "song one", artists: ["artist a"], source: .qq)
        let cover = makeTrack(id: -98, name: "Song One", artists: ["Someone Else"], source: .qq)
        store.blockSong(netease)
        XCTAssertTrue(store.isBlocked(qqVersion), "same title + artist on another platform")
        XCTAssertFalse(store.isBlocked(cover), "same title, different artist stays")
    }

    func testBlockArtistMatchesByNameAcrossPlatforms() {
        let track = makeTrack(id: -5, name: "Anything", artists: ["Artist A"], source: .kugou)
        XCTAssertTrue(store.blockArtist(ArtistRef(id: 0, name: "Artist A"), provider: .netease))
        XCTAssertFalse(store.blockArtist(ArtistRef(id: 7, name: "artist a"), provider: .qq),
                       "name already listed")
        XCTAssertTrue(store.isBlocked(track))
        XCTAssertFalse(store.isSongBlocked(track), "artist block is not a song block")

        store.unblockArtist(named: "ARTIST A")
        XCTAssertFalse(store.isBlocked(track))
        XCTAssertTrue(store.isEmpty)
    }

    func testUnblockSongMatchingAndClearAll() {
        let track = makeTrack(id: 11, name: "Song One", artists: ["Artist A"])
        store.blockSong(track)
        store.blockArtist(ArtistRef(id: 0, name: "Artist B"), provider: .qq)
        store.unblockSong(matching: track)
        XCTAssertFalse(store.isSongBlocked(track))
        XCTAssertEqual(store.artists.count, 1)
        store.clearAll()
        XCTAssertTrue(store.isEmpty)
        XCTAssertTrue(BlockedContentStore(defaults: defaults).isEmpty)
    }

    func testFilteringArtistsDropsBlockedNames() throws {
        store.blockArtist(ArtistRef(id: 0, name: "Artist A"), provider: .netease)
        let blocked = try JSONDecoder().decode(
            ArtistSummary.self, from: Data(#"{"id":1,"name":"Artist A"}"#.utf8))
        let kept = try JSONDecoder().decode(
            ArtistSummary.self, from: Data(#"{"id":2,"name":"Artist B"}"#.utf8))
        XCTAssertEqual(store.filteringArtists([blocked, kept]).map(\.id), [2])
    }

    func testEmptyStoreFilteringIsIdentity() {
        let tracks = [makeTrack(id: 1, name: "One", artists: ["A"]),
                      makeTrack(id: 2, name: "Two", artists: ["B"])]
        XCTAssertEqual(store.filtering(tracks).map(\.id), [1, 2])
    }

    func testBlockedArtistFiltersAlbumsAndPlaylists() throws {
        store.blockArtist(ArtistRef(id: 5, name: "Artist A"), provider: .netease)
        let album = try JSONDecoder().decode(AlbumSummary.self, from: Data(
            #"{"id":1,"name":"Al","artist":{"name":"Artist A"},"size":3}"#.utf8))
        let otherAlbum = try JSONDecoder().decode(AlbumSummary.self, from: Data(
            #"{"id":2,"name":"Al2","artist":{"name":"Artist B"},"size":3}"#.utf8))
        XCTAssertEqual(store.filteringAlbums([album, otherAlbum]).map(\.id), [2])
        let playlist = try JSONDecoder().decode(PlaylistSummary.self, from: Data(
            #"{"id":3,"name":"P","creator":{"userId":5,"nickname":"Artist A"}}"#.utf8))
        let anonymous = try JSONDecoder().decode(PlaylistSummary.self, from: Data(
            #"{"id":4,"name":"P2"}"#.utf8))
        XCTAssertEqual(store.filteringPlaylists([playlist, anonymous]).map(\.id), [4])
    }
}

/// Scene radio aggregation: serial fastest-first, nil/throw fall
/// through to the next platform, and an all-platform failure reports
/// every reason. The fetch is injected; no network.
@MainActor
final class SceneRadioServiceTests: XCTestCase {
    private func makeResult(provider: MusicProvider) throws -> SceneRadioResult {
        let playlist = try JSONDecoder().decode(
            PlaylistSummary.self, from: Data(#"{"id":42,"name":"P"}"#.utf8))
        let song = ProviderSong(id: 1, name: "One", artists: "A", album: "A",
                                coverURL: nil, duration: 180, source: .netease)
        let track = Track(id: 1, song: song, artists: [ArtistRef(id: 0, name: "A")],
                          album: AlbumRef(id: 0, name: "A", picUrl: nil))
        return SceneRadioResult(scene: .study, provider: provider,
                                playlist: playlist, tracks: [track])
    }

    func testFirstPlayablePlatformWinsAndLaterOnesAreNotAsked() async throws {
        var asked: [MusicProvider] = []
        let result = try await SceneRadioService.start(
            scene: .study, providers: [.netease, .qq, .kugou]) { provider, _ in
            asked.append(provider)
            if provider == .netease { return nil }
            return try self.makeResult(provider: provider)
        }
        XCTAssertEqual(result.provider, .qq)
        XCTAssertEqual(asked, [.netease, .qq], "kugou never asked after qq answered")
    }

    func testThrowingPlatformFallsThrough() async throws {
        let result = try await SceneRadioService.start(
            scene: .night, providers: [.netease, .bodian]) { provider, _ in
            if provider == .netease { throw URLError(.notConnectedToInternet) }
            return try self.makeResult(provider: provider)
        }
        XCTAssertEqual(result.provider, .bodian)
    }

    func testAllPlatformsFailingReportsEveryReason() async {
        do {
            _ = try await SceneRadioService.start(
                scene: .workout, providers: [.netease, .qq]) { provider, _ in
                if provider == .netease { throw URLError(.timedOut) }
                return nil
            }
            XCTFail("expected unavailable")
        } catch let error as SceneRadioError {
            guard case .unavailable(let scene, let reasons) = error else {
                return XCTFail("wrong case")
            }
            XCTAssertEqual(scene, .workout)
            XCTAssertEqual(reasons.count, 2)
        } catch {
            XCTFail("wrong error: \(error)")
        }
    }

    func testFirstPlaylistFailingFallsThroughToNext() async throws {
        func playlist(_ id: Int) throws -> PlaylistSummary {
            try JSONDecoder().decode(
                PlaylistSummary.self,
                from: Data("{\"id\":\(id),\"name\":\"P\(id)\"}".utf8))
        }
        let playlists = try [playlist(1), playlist(2)]
        let result = try makeResult(provider: .netease)
        let found = try await SceneRadioService.firstPlayable(
            playlists: playlists, provider: .netease) { playlist in
            if playlist.id == 1 { throw URLError(.timedOut) }
            return result.tracks
        }
        XCTAssertEqual(found?.playlist.id, 2)
        XCTAssertEqual(found?.tracks.count, 1)
    }

    func testAllPlaylistsFailingThrowsLastError() async throws {
        let playlist = try JSONDecoder().decode(
            PlaylistSummary.self, from: Data(#"{"id":7,"name":"P"}"#.utf8))
        do {
            _ = try await SceneRadioService.firstPlayable(
                playlists: [playlist], provider: .qq) { _ in
                throw URLError(.notConnectedToInternet)
            }
            XCTFail("expected the playlist error to surface")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }
    }

    func testSceneKeywordsAreDistinct() {
        let keywords = SceneRadioKind.allCases.map(\.keyword)
        XCTAssertEqual(Set(keywords).count, SceneRadioKind.allCases.count)
        XCTAssertEqual(SceneRadioKind.allCases.count, 4)
    }
}
