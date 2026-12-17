import Foundation
import XCTest

@testable import HAoMusic

/// Tests for the Phase 5 (0.2.0) Smart Playlist store: persistence
/// across "relaunch" (a new instance on the same file), create /
/// update / delete of the rule record only, and the recents merge.
/// The store never touches tracks or files, and these tests never
/// touch audio, accounts or the network.
@MainActor
final class SmartPlaylistStoreTests: XCTestCase {
    /// A fresh temp file per test, removed afterwards. A helper instead
    /// of setUp/tearDown: overriding those from a @MainActor class is
    /// a needless isolation question.
    private func fileURL() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartPlaylistStoreTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("smart-playlists.json")
    }

    private func samplePlaylist(name: String = "最近常听") -> SmartPlaylist {
        SmartPlaylist(name: name, rules: [
            SmartPlaylistRule(field: .lastPlayed, op: .withinLastDays, number: 7),
        ])
    }

    func testSavePersistsAcrossRelaunch() {
        let url = fileURL()
        let store = SmartPlaylistStore(fileURL: url)
        XCTAssertTrue(store.playlists.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        store.savePlaylist(samplePlaylist())
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        // A new instance on the same file is a relaunch: the rule is
        // still there.
        let reloaded = SmartPlaylistStore(fileURL: url)
        XCTAssertEqual(reloaded.playlists.count, 1)
        XCTAssertEqual(reloaded.playlists[0].name, "最近常听")
        XCTAssertEqual(reloaded.playlists[0].rules.count, 1)
    }

    func testUpdateReplacesInsteadOfDuplicating() {
        let url = fileURL()
        let store = SmartPlaylistStore(fileURL: url)
        var playlist = samplePlaylist()
        store.savePlaylist(playlist)
        playlist.name = "改名后"
        playlist.matchMode = .any
        store.savePlaylist(playlist)

        XCTAssertEqual(store.playlists.count, 1)
        XCTAssertEqual(store.playlists[0].name, "改名后")
        XCTAssertEqual(store.playlists[0].matchMode, .any)
        XCTAssertEqual(SmartPlaylistStore(fileURL: url).playlists.count, 1)
    }

    func testDeleteRemovesOnlyTheRuleRecord() {
        let url = fileURL()
        let store = SmartPlaylistStore(fileURL: url)
        let playlist = samplePlaylist()
        store.savePlaylist(playlist)
        store.deletePlaylist(playlist)

        XCTAssertTrue(store.playlists.isEmpty)
        XCTAssertNil(store.matches[playlist.id])
        // The file no longer contains the record either.
        XCTAssertTrue(SmartPlaylistStore(fileURL: url).playlists.isEmpty)
    }

    func testDeleteUnknownPlaylistIsHarmless() {
        let store = SmartPlaylistStore(fileURL: fileURL())
        store.savePlaylist(samplePlaylist())
        store.deletePlaylist(SmartPlaylist(name: "不存在"))
        XCTAssertEqual(store.playlists.count, 1)
    }

    func testCorruptFileLoadsEmpty() {
        let url = fileURL()
        try? "not json".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertTrue(SmartPlaylistStore(fileURL: url).playlists.isEmpty)
    }

    func testApplyRecentsMergesPlayTimes() {
        let url = fileURL()
        let store = SmartPlaylistStore(fileURL: url)
        let track = HAoTestSupport.track(id: 42, name: "Recent Song")
        store.savePlaylist(SmartPlaylist(name: "最近播放", rules: [
            SmartPlaylistRule(field: .lastPlayed, op: .withinLastDays, number: 7),
        ]))
        // Before any recents arrive, nothing matches.
        XCTAssertTrue(store.matches.values.allSatisfy(\.isEmpty))

        store.applyRecents([RecentPlay(song: track, playedAt: Date())])
        let matched = store.matches.values.flatMap { $0 }
        XCTAssertEqual(matched.map(\.id), [42])

        // A stale play (30 days ago) does not match a 7-day rule.
        store.applyRecents([RecentPlay(
            song: HAoTestSupport.track(id: 43, name: "Old Song"),
            playedAt: Date().addingTimeInterval(-30 * 86_400))])
        let matchedAfter = store.matches.values.flatMap { $0 }
        XCTAssertEqual(matchedAfter.map(\.id), [42])
    }

    func testRefreshWithEmptyLibraryMatchesNothing() async {
        // The test host has no local music, downloads or liked
        // snapshot, so every playlist matches nothing — but refresh
        // itself must run cleanly and publish an entry per playlist.
        let url = fileURL()
        let store = SmartPlaylistStore(fileURL: url)
        store.savePlaylist(samplePlaylist())
        await store.refresh()
        let matches = store.matches[store.playlists[0].id]
        XCTAssertNotNil(matches)
        XCTAssertEqual(matches?.count, 0)
    }

    // MARK: - Play counts (Phase 4, 0.3.0)

    func testCandidatesCarryPlayCounts() {
        let counts = PlayCountStore(fileURL: fileURL())
        counts.recordPlayed(HAoTestSupport.track(id: 42))
        counts.recordPlayed(HAoTestSupport.track(id: 42))
        let store = SmartPlaylistStore(fileURL: fileURL(), playCountStore: counts)
        store.applyRecents([RecentPlay(song: HAoTestSupport.track(id: 42, name: "Heard Twice"), playedAt: Date())])
        XCTAssertEqual(store.candidates.first { $0.track.id == 42 }?.playCount, 2)
        // And the count feeds matching: an at-least-2 rule matches.
        store.savePlaylist(SmartPlaylist(name: "常听", rules: [
            SmartPlaylistRule(field: .playCount, op: .atLeast, number: 2),
        ]))
        XCTAssertEqual(store.matches.values.flatMap { $0 }.map(\.id), [42])
    }

    func testRefreshRebuildsPlayCountsFromStore() async {
        let counts = PlayCountStore(fileURL: fileURL())
        counts.recordPlayed(HAoTestSupport.track(id: 42))
        let store = SmartPlaylistStore(fileURL: fileURL(), playCountStore: counts)
        store.applyRecents([RecentPlay(song: HAoTestSupport.track(id: 42), playedAt: Date())])
        XCTAssertEqual(store.candidates.first { $0.track.id == 42 }?.playCount, 1)
        // One more play, then a refresh rebuilds the pool: the count
        // comes from the store again, not from the stale candidate.
        counts.recordPlayed(HAoTestSupport.track(id: 42))
        await store.refresh()
        XCTAssertEqual(store.candidates.first { $0.track.id == 42 }?.playCount, 2)
    }
}
