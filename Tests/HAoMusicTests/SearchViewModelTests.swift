import XCTest

@testable import HAoMusic

/// Phase 6 (0.2.0): search behaviour that is pure logic — the 综合-tab
/// emptiness rule, the per-platform tab support contract, and the history
/// insert rules. No singletons, no network, no UserDefaults: the history
/// tests drive the pure `inserting` step, not `record` (which writes the
/// shared defaults). The async cancellation chain (generation guards,
/// stored tasks) is not unit-testable here — its cases are listed as
/// real-device cases in the phase-6 report.
final class SearchViewModelTests: XCTestCase {
    // MARK: - 综合 tab emptiness (allTabIsEmpty)

    /// The summary decoders only require `id`; everything else has a
    /// default, so a one-key object is a valid one-element lane.
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    private func oneSong() -> [Track] { [HAoTestSupport.track(id: 1)] }

    private func oneArtist() throws -> [ArtistSummary] {
        [try decode(ArtistSummary.self, #"{"id":1,"name":"A"}"#)]
    }

    private func oneAlbum() throws -> [AlbumSummary] {
        [try decode(AlbumSummary.self, #"{"id":1,"name":"A"}"#)]
    }

    private func onePlaylist() throws -> [PlaylistSummary] {
        [try decode(PlaylistSummary.self, #"{"id":1,"name":"P"}"#)]
    }

    func testAllTabIsEmptyWhenAllLanesEmpty() {
        XCTAssertTrue(SearchViewModel.allTabIsEmpty(songs: [], artists: [], albums: [], playlists: []))
    }

    func testAllTabIsNotEmptyWhenOnlySongsMatch() {
        XCTAssertFalse(SearchViewModel.allTabIsEmpty(songs: oneSong(), artists: [], albums: [], playlists: []))
    }

    func testAllTabIsNotEmptyWhenOnlyArtistsMatch() throws {
        XCTAssertFalse(SearchViewModel.allTabIsEmpty(songs: [], artists: try oneArtist(), albums: [], playlists: []))
    }

    func testAllTabIsNotEmptyWhenOnlyAlbumsMatch() throws {
        // Regression: the old rule only checked songs + artists, so an
        // albums-only result showed the "no results" empty state under
        // its own shelf.
        XCTAssertFalse(SearchViewModel.allTabIsEmpty(songs: [], artists: [], albums: try oneAlbum(), playlists: []))
    }

    func testAllTabIsNotEmptyWhenOnlyPlaylistsMatch() throws {
        // Same regression as the albums case, for the playlists lane.
        XCTAssertFalse(SearchViewModel.allTabIsEmpty(songs: [], artists: [], albums: [], playlists: try onePlaylist()))
    }

    // MARK: - Per-platform tab support

    func testEveryPlatformSupportsEverySearchTab() {
        // The catalog maps all four search types for all five platforms,
        // so none of those tabs is ever hidden. If a platform loses an
        // endpoint, this test must be updated deliberately — not by
        // silently hiding a tab. The lyrics tab is the one deliberate
        // exception: only NetEase has a verified lyric-search endpoint,
        // so it is covered separately (testLyricTabOnlyAsksNetEase).
        for provider in MusicProvider.allCases {
            for tab in SearchViewModel.Tab.allCases where tab != .lyrics {
                XCTAssertTrue(
                    SearchViewModel.supports(tab, provider: provider),
                    "\(provider) should support \(tab)")
            }
        }
    }

    // MARK: - Provider-change reload (pop-back jump)

    /// The .task(id: authenticationKey) that calls reloadForProviderChange
    /// re-runs on every appear, not only when the provider changes. A
    /// same-key call must be a no-op: it used to clear every result and
    /// re-fetch them on every return to the page, which made the whole
    /// page jump. (0.3.0 build 11, chen's "很多页面估计也是这个问题".)
    /// @MainActor: SearchViewModel is MainActor-isolated, so its init,
    /// reload and published properties can only be touched from the main
    /// actor — a plain sync test fails to compile (#134).
    @MainActor
    func testReloadForProviderChangeIsNoopOnSameAuthKey() {
        let model = SearchViewModel(query: "test")
        // First call records the current key (nothing to clear yet).
        model.reloadForProviderChange()
        // Simulate loaded results, as after a successful search.
        model.songs = oneSong()
        model.loadedTabs = [.all]
        // Second call with the same key is the pop-back case: the
        // results must stay on screen, not be cleared and re-fetched.
        model.reloadForProviderChange()
        XCTAssertFalse(model.songs.isEmpty, "same-key reload must keep results on screen")
        XCTAssertTrue(model.loadedTabs.contains(.all), "same-key reload must keep the tab loaded")
    }

    // MARK: - History insert rules (pure step behind record)

    func testHistoryInsertingIgnoresEmptyQuery() {
        XCTAssertEqual(SearchHistory.inserting("   ", into: ["a"]), ["a"])
        XCTAssertEqual(SearchHistory.inserting("", into: []), [])
    }

    func testHistoryInsertingTrimsAndPrepends() {
        XCTAssertEqual(SearchHistory.inserting("  周杰伦 ", into: ["a", "b"]), ["周杰伦", "a", "b"])
    }

    func testHistoryInsertingMovesDuplicateToFront() {
        XCTAssertEqual(SearchHistory.inserting("b", into: ["a", "b", "c"]), ["b", "a", "c"])
    }

    func testHistoryInsertingKeepsSingleCopyOfDuplicate() {
        XCTAssertEqual(SearchHistory.inserting("a", into: ["a", "b"]).count, 2)
        XCTAssertEqual(SearchHistory.inserting("a", into: ["b", "a"]).first, "a")
    }

    func testHistoryInsertingCapsAtTen() {
        let records = (1...10).map { "q\($0)" }
        let next = SearchHistory.inserting("new", into: records)
        XCTAssertEqual(next.count, 10)
        XCTAssertEqual(next.first, "new")
        XCTAssertFalse(next.contains("q10"))
    }
}
