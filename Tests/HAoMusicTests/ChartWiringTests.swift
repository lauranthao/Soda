import XCTest

@testable import HAoMusic

/// Phase 7 D (0.3.0): Qishui / Bodian chart wiring — the pure cells of the
/// audit §7.1 grid. No network, no singletons: the catalog endpoints, the
/// Explore categories, the home-slot split and the chart ordering are all
/// static. The live behaviour (charts appear on the home page, preview
/// counts, real chart content) needs a phone run — see the Phase 7 report.
///
/// Xcode-only (Bitrise): like HomeViewModelTests, this file touches
/// @MainActor types (HomeViewModel) and SwiftUI-adjacent code, which the
/// Linux toolchain does not ship.
@MainActor
final class ChartWiringTests: XCTestCase {

    // MARK: - Helpers

    /// ToplistItem has no memberwise init (custom Decodable init), so
    /// charts are built from JSON like HomeViewModelTests does.
    private func toplist(id: Int, name: String) throws -> ToplistItem {
        let json = #"{"id":\#(id),"name":"\#(name)","coverImgUrl":null,"updateFrequency":null,"tracks":[],"playCount":0}"#
        return try JSONDecoder().decode(ToplistItem.self, from: Data(json.utf8))
    }

    // MARK: - Catalog: each platform's own chart endpoints

    /// Audit §7.1: the 0.2.0 directory said Qishui / Bodian charts were
    /// nil. The catalog says otherwise — each platform has its own
    /// endpoint, and the dispatcher (PlatformMusicAPI.topLists) calls
    /// exactly these: Qishui `luna/pc/discover`, Bodian
    /// `service/home/bangNew`. No cross-platform fallback anywhere.
    func testToplistsCatalog_QishuiAndBodianHaveOwnEndpoints() {
        XCTAssertEqual(MusicServiceCatalog.mappings[.toplists]?.endpoint(for: .qishui), "luna/pc/discover")
        XCTAssertEqual(MusicServiceCatalog.mappings[.toplists]?.endpoint(for: .bodian), "service/home/bangNew")
        XCTAssertEqual(MusicServiceCatalog.mappings[.toplistSongs]?.endpoint(for: .qishui), "luna/pc/charts/{id}")
        XCTAssertEqual(MusicServiceCatalog.mappings[.toplistSongs]?.endpoint(for: .bodian), "service/bang/{id}/musics")
    }

    func testToplistsCatalog_OtherProvidersUnchanged() {
        XCTAssertEqual(MusicServiceCatalog.mappings[.toplists]?.endpoint(for: .netease), "toplists")
        XCTAssertEqual(MusicServiceCatalog.mappings[.toplists]?.endpoint(for: .qq), "topLists")
        XCTAssertEqual(MusicServiceCatalog.mappings[.toplists]?.endpoint(for: .kugou), "topLists")
        XCTAssertEqual(MusicServiceCatalog.mappings[.toplistSongs]?.endpoint(for: .netease), "toplistPreviewTracks / playlistDetail")
        XCTAssertEqual(MusicServiceCatalog.mappings[.toplistSongs]?.endpoint(for: .qq), "topListSongs")
        XCTAssertEqual(MusicServiceCatalog.mappings[.toplistSongs]?.endpoint(for: .kugou), "rankSongs")
    }

    func testSupportsToplists_AllFiveProviders() {
        for provider in MusicProvider.allCases {
            XCTAssertTrue(provider.supports(.toplists), "\(provider) should support .toplists")
            XCTAssertTrue(provider.supports(.toplistSongs), "\(provider) should support .toplistSongs")
        }
    }

    // MARK: - The real gap behind the stale directory row

    /// The 0.2.0 directory's 排行榜 row cited `.playRanking` — personal
    /// listening rank (playRecords / ListenReportSvr / listeningRanking),
    /// not charts (`.toplists`). That feature genuinely is nil for
    /// Qishui / Bodian; charts are not. Pin both halves so the two are
    /// never conflated again.
    func testPlayRanking_GenuinelyAbsentForQishuiAndBodian() {
        XCTAssertNil(MusicServiceCatalog.mappings[.playRanking]?.endpoint(for: .qishui))
        XCTAssertNil(MusicServiceCatalog.mappings[.playRanking]?.endpoint(for: .bodian))
        XCTAssertFalse(MusicProvider.qishui.supports(.playRanking))
        XCTAssertFalse(MusicProvider.bodian.supports(.playRanking))
        XCTAssertTrue(MusicProvider.netease.supports(.playRanking))
        XCTAssertTrue(MusicProvider.qq.supports(.playRanking))
        XCTAssertTrue(MusicProvider.kugou.supports(.playRanking))
    }

    // MARK: - Explore: every platform offers the 排行榜 category

    /// The Explore loader's `(_, "排行榜", _)` case is provider-agnostic
    /// (MusicAPI.toplists() routes by platform), but Qishui's category
    /// list omitted it while Bodian / Kugou / QQ / NetEase all had it —
    /// so Qishui charts were reachable from home but not from Explore.
    /// Phase 7 D adds it; this test guards all five.
    func testExploreCategories_AllFiveProvidersIncludeToplists() {
        for provider in MusicProvider.allCases {
            XCTAssertTrue(provider.exploreCategories.contains("排行榜"),
                          "\(provider) Explore categories should include 排行榜")
        }
    }

    // MARK: - Home: charts ride HomeViewModel, not the discovery slots

    /// Neither platform's home-discovery slots carry charts by design:
    /// Qishui home is radios only, Bodian home is its five
    /// service/home/index modules. The 排行榜 row on both homes comes
    /// from HomeViewModel.toplists (MusicAPI.toplists() -> the
    /// per-platform dispatcher), rendered by HomeToplistsSection.
    func testHomeDiscoverySlots_QishuiAndBodianCarryNoToplistSlot() {
        XCTAssertEqual(MusicProvider.qishui.homeDiscoverySlots, [.radios])
        XCTAssertEqual(MusicProvider.bodian.homeDiscoverySlots,
                       [.personalPlaylists, .encounterSongs, .treasurePlaylists, .similarSongs, .themePlaylists])
        XCTAssertTrue(MusicProvider.qishui.supports(.toplists))
        XCTAssertTrue(MusicProvider.bodian.supports(.toplists))
    }

    func testBodianModuleTypes_MapToSlots() {
        XCTAssertEqual(HomeDiscoverySlot.bodian(moduleType: 3), .encounterSongs)
        XCTAssertEqual(HomeDiscoverySlot.bodian(moduleType: 4), .personalPlaylists)
        XCTAssertEqual(HomeDiscoverySlot.bodian(moduleType: 5), .treasurePlaylists)
        XCTAssertEqual(HomeDiscoverySlot.bodian(moduleType: 10), .similarSongs)
        XCTAssertEqual(HomeDiscoverySlot.bodian(moduleType: 11), .themePlaylists)
    }

    func testBodianModuleTypes_UnknownTypeReturnsNil() {
        XCTAssertNil(HomeDiscoverySlot.bodian(moduleType: 0))
        XCTAssertNil(HomeDiscoverySlot.bodian(moduleType: 99))
    }

    // MARK: - Ordering: the non-NetEase load path keeps API order

    /// HomeViewModel.load applies orderedToplists only on the NetEase
    /// path (it pins NetEase's positive leading IDs). Qishui / Bodian
    /// chart IDs are the dispatcher's stable negative IDs, so ordering
    /// must be a no-op for them — the home row shows the API order.
    func testOrderedToplists_NegativeIDsKeepApiOrder() throws {
        let charts = try [
            toplist(id: -123456, name: "热歌榜"),
            toplist(id: -234567, name: "新歌榜"),
            toplist(id: -345678, name: "欧美榜"),
        ]
        XCTAssertEqual(HomeViewModel.orderedToplists(charts).map(\.id), [-123456, -234567, -345678])
    }
}
