import XCTest

@testable import HAoMusic

/// Phase 1 (0.3.0): HomeViewModel behaviour that is pure logic — the
/// chart ordering, the radar interleaving, the seed picker, the fresh
/// model's initial state, and the signed-out recent-plays guard. No
/// network, no UserDefaults writes: the state-machine transitions
/// (idle -> loading -> loaded / error), the 1800s reload guard and the
/// retry path all drive MusicAPI, so they are not unit-testable here —
/// they are verified by code inspection in the Phase 1 report and need
/// a live run (or a network seam, Phase 7/8) to execute.
///
/// Xcode-only (Bitrise): HomeViewModel is @MainActor and imports
/// Combine / SwiftUI, which the Linux toolchain does not ship. The
/// class is marked @MainActor so its isolated members are callable
/// from the tests.
@MainActor
final class HomeViewModelTests: XCTestCase {

    // MARK: - Helpers

    /// ToplistItem has no memberwise init (custom Decodable init), so
    /// charts are built from JSON like SearchViewModelTests does.
    private func toplist(id: Int, name: String) throws -> ToplistItem {
        let json = #"{"id":\#(id),"name":"\#(name)","coverImgUrl":null,"updateFrequency":null,"tracks":[],"playCount":0}"#
        return try JSONDecoder().decode(ToplistItem.self, from: Data(json.utf8))
    }

    private func tracks(_ ids: Int...) -> [Track] {
        ids.map { HAoTestSupport.track(id: $0) }
    }

    // MARK: - Initial state

    func testInitialState_IsIdleWithEmptyShelves() {
        let model = HomeViewModel()
        guard case .idle = model.state else {
            return XCTFail("Fresh model should start idle, got \(model.state)")
        }
        XCTAssertTrue(model.recommendPlaylists.isEmpty)
        XCTAssertTrue(model.toplists.isEmpty)
        XCTAssertTrue(model.trendingSongs.isEmpty)
        XCTAssertTrue(model.newAlbums.isEmpty)
        XCTAssertTrue(model.topArtists.isEmpty)
        XCTAssertTrue(model.dailySongs.isEmpty)
        XCTAssertTrue(model.recentPlays.isEmpty)
    }

    // MARK: - orderedToplists

    func testOrderedToplists_LeadingChartsFirstInFixedOrder() throws {
        let charts = try [
            toplist(id: 3779629, name: "新歌榜"),
            toplist(id: 99, name: "其他榜"),
            toplist(id: 3778678, name: "热歌榜"),
            toplist(id: 19723756, name: "飙升榜"),
            toplist(id: 100, name: "又一榜"),
        ]
        let ordered = HomeViewModel.orderedToplists(charts)
        XCTAssertEqual(ordered.map(\.id), [19723756, 3778678, 3779629, 99, 100])
    }

    func testOrderedToplists_MissingLeadingIDsAreSkipped() throws {
        let charts = try [
            toplist(id: 99, name: "其他榜"),
            toplist(id: 19723756, name: "飙升榜"),
        ]
        XCTAssertEqual(HomeViewModel.orderedToplists(charts).map(\.id), [19723756, 99])
    }

    func testOrderedToplists_EmptyInputReturnsEmpty() {
        XCTAssertTrue(HomeViewModel.orderedToplists([]).isEmpty)
    }

    // MARK: - interleaveSongs

    func testInterleaveSongs_RoundRobinMergesGroups() {
        let merged = HomeViewModel.interleaveSongs([
            tracks(1, 2, 3),
            tracks(4, 5),
            tracks(6),
        ], limit: 10)
        XCTAssertEqual(merged.map(\.id), [1, 4, 6, 2, 5, 3])
    }

    func testInterleaveSongs_DedupesAcrossGroups() {
        let merged = HomeViewModel.interleaveSongs([tracks(1, 2), tracks(2, 3)], limit: 10)
        XCTAssertEqual(merged.map(\.id), [1, 2, 3])
    }

    func testInterleaveSongs_LimitCapsResult() {
        let merged = HomeViewModel.interleaveSongs([tracks(1, 2, 3), tracks(4, 5, 6)], limit: 3)
        XCTAssertEqual(merged.map(\.id), [1, 4, 2])
    }

    func testInterleaveSongs_EmptyGroupsReturnEmpty() {
        XCTAssertTrue(HomeViewModel.interleaveSongs([], limit: 10).isEmpty)
        XCTAssertTrue(HomeViewModel.interleaveSongs([[], []], limit: 10).isEmpty)
    }

    // MARK: - pickSeeds

    func testPickSeeds_PrefersUnusedThenFallsBackToPrevious() {
        XCTAssertEqual(HomeViewModel.pickSeeds(from: [1, 2, 3, 4], avoiding: [1, 2], limit: 3),
                       [3, 4, 1])
    }

    func testPickSeeds_LimitRespected() {
        XCTAssertEqual(HomeViewModel.pickSeeds(from: [1, 2, 3, 4], avoiding: [], limit: 2).count, 2)
    }

    func testPickSeeds_EmptyCandidatesReturnEmpty() {
        XCTAssertTrue(HomeViewModel.pickSeeds(from: [], avoiding: [], limit: 3).isEmpty)
    }

    // MARK: - notePlayed guard

    /// The test host starts signed out (no auth cookie in any provider
    /// singleton), so a played track must not land in recents. The
    /// signed-in prepend path (prepend, cap at 12, dedupe) is covered
    /// by the live behaviour, not by a unit test — it reads
    /// AccountStore / MusicProviderContext singletons.
    func testNotePlayed_SignedOutDoesNothing() {
        let model = HomeViewModel()
        model.notePlayed(track: HAoTestSupport.track(id: 1))
        XCTAssertTrue(model.recentPlays.isEmpty,
                      "Signed out, notePlayed must not record anything")
    }
}
