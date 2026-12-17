import XCTest
@testable import HAoMusic

/// Phase 7 (0.2.0): the new settings values and the smart-playlist sort.
/// Pure logic only — no singletons, no UserDefaults, no network.
/// (SettingsManager's own defaults live in its private init and are
/// covered by the Phase 7 report's defaults table, not by tests.)
final class SettingsTests: XCTestCase {
    // MARK: - VisualizerPosition

    func testVisualizerPositionRawRoundTrip() {
        for position in VisualizerPosition.allCases {
            XCTAssertEqual(VisualizerPosition(rawValue: position.rawValue), position)
        }
    }

    func testVisualizerPositionCaseCount() {
        XCTAssertEqual(VisualizerPosition.allCases.count, 2)
    }

    func testVisualizerPositionDisplayNamesAreNonEmpty() {
        for position in VisualizerPosition.allCases {
            XCTAssertFalse(position.displayName.isEmpty)
        }
    }

    // MARK: - LyricsFontScale

    func testLyricsFontScaleClamp() {
        XCTAssertEqual(SettingsManager.clampedLyricsFontScale(1.0), 1.0)
        XCTAssertEqual(SettingsManager.clampedLyricsFontScale(0.8), 0.8)
        XCTAssertEqual(SettingsManager.clampedLyricsFontScale(1.6), 1.6)
        XCTAssertEqual(SettingsManager.clampedLyricsFontScale(0.5), 0.8)
        XCTAssertEqual(SettingsManager.clampedLyricsFontScale(2.0), 1.6)
    }

    func testLyricsFontScaleRange() {
        XCTAssertEqual(SettingsManager.lyricsFontScaleRange.lowerBound, 0.8)
        XCTAssertEqual(SettingsManager.lyricsFontScaleRange.upperBound, 1.6)
        XCTAssertEqual(SettingsManager.lyricsFontScaleDefault, 1.0)
    }

    // MARK: - SmartPlaylistSortOrder

    func testSmartPlaylistSortOrderRawRoundTrip() {
        for order in SmartPlaylistSortOrder.allCases {
            XCTAssertEqual(SmartPlaylistSortOrder(rawValue: order.rawValue), order)
        }
    }

    func testSmartPlaylistSortOrderCaseCount() {
        XCTAssertEqual(SmartPlaylistSortOrder.allCases.count, 3)
    }

    // MARK: - SmartPlaylist.sorted

    func testSortCreatedKeepsSavedOrder() {
        let a = SmartPlaylist(name: "A", rules: [], createdAt: Date(timeIntervalSince1970: 300))
        let b = SmartPlaylist(name: "B", rules: [], createdAt: Date(timeIntervalSince1970: 100))
        let c = SmartPlaylist(name: "C", rules: [], createdAt: Date(timeIntervalSince1970: 200))
        let sorted = SmartPlaylist.sorted([a, b, c], by: .created, matches: [:])
        XCTAssertEqual(sorted.map(\.id), [a.id, b.id, c.id])
    }

    func testSortNameOrdersCaseInsensitively() {
        let banana = SmartPlaylist(name: "banana", rules: [])
        let apple = SmartPlaylist(name: "Apple", rules: [])
        let cherry = SmartPlaylist(name: "Cherry", rules: [])
        let sorted = SmartPlaylist.sorted([banana, cherry, apple], by: .name, matches: [:])
        XCTAssertEqual(sorted.map(\.name), ["Apple", "banana", "Cherry"])
    }

    func testSortMatchCountOrdersDescendingWithNameTieBreak() {
        let a = SmartPlaylist(name: "Beta", rules: [])
        let b = SmartPlaylist(name: "Alpha", rules: [])
        let c = SmartPlaylist(name: "Gamma", rules: [])
        let matches: [UUID: [Track]] = [
            a.id: [HAoTestSupport.track(id: 1), HAoTestSupport.track(id: 2)],
            b.id: [HAoTestSupport.track(id: 3), HAoTestSupport.track(id: 4)],
            c.id: [HAoTestSupport.track(id: 5), HAoTestSupport.track(id: 6), HAoTestSupport.track(id: 7)],
        ]
        let sorted = SmartPlaylist.sorted([a, b, c], by: .matchCount, matches: matches)
        XCTAssertEqual(sorted.map(\.name), ["Gamma", "Alpha", "Beta"])
    }

    func testSortEmptyStaysEmpty() {
        XCTAssertTrue(SmartPlaylist.sorted([], by: .name, matches: [:]).isEmpty)
        XCTAssertTrue(SmartPlaylist.sorted([], by: .matchCount, matches: [:]).isEmpty)
    }

    func testSortMissingMatchesCountAsZero() {
        let a = SmartPlaylist(name: "A", rules: [])
        let b = SmartPlaylist(name: "B", rules: [])
        let matches: [UUID: [Track]] = [b.id: [HAoTestSupport.track(id: 1)]]
        let sorted = SmartPlaylist.sorted([a, b], by: .matchCount, matches: matches)
        XCTAssertEqual(sorted.map(\.name), ["B", "A"])
    }
}
