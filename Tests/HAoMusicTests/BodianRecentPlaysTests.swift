import Foundation
import XCTest

@testable import HAoMusic

/// Phase 7 E (0.3.0): Bodian's 最近播放 has no play time — the read
/// endpoint returns plain song objects and the dispatcher passes
/// `playedAt: nil`. These tests pin the downstream contract that makes
/// the annotation effective: an undated play must never count as
/// recently played, must not overwrite a known play time, and must
/// still join the candidate pool for non-date rules. No network, no
/// accounts: the store merge is the seam the dispatcher feeds.
@MainActor
final class BodianRecentPlaysTests: XCTestCase {
    private func fileURL() -> URL {
        let dir = HAoTestSupport.tempDirectory()
        addTeardownBlock { HAoTestSupport.remove(dir) }
        return dir.appendingPathComponent("smart-playlists.json")
    }

    private func lastPlayedPlaylist() -> SmartPlaylist {
        SmartPlaylist(name: "最近常听", rules: [
            SmartPlaylistRule(field: .lastPlayed, op: .withinLastDays, number: 7),
        ])
    }

    func testUndatedRecentDoesNotMatchLastPlayedRule() {
        let store = SmartPlaylistStore(fileURL: fileURL())
        store.savePlaylist(lastPlayedPlaylist())
        store.applyRecents([RecentPlay(song: HAoTestSupport.track(id: 42, name: "Undated Song"), playedAt: nil)])
        XCTAssertEqual(store.matches.values.flatMap { $0 }.map(\.id), [])
        // The song still joins the pool — only its play time is unknown.
        let candidate = store.candidates.first { $0.track.id == 42 }
        XCTAssertNotNil(candidate)
        XCTAssertNil(candidate?.lastPlayedAt)
    }

    func testUndatedRecentStillMatchesTitleRule() {
        let store = SmartPlaylistStore(fileURL: fileURL())
        store.savePlaylist(SmartPlaylist(name: "按名", rules: [
            SmartPlaylistRule(field: .title, op: .contains, text: "Undated"),
        ]))
        store.applyRecents([RecentPlay(song: HAoTestSupport.track(id: 42, name: "Undated Song"), playedAt: nil)])
        XCTAssertEqual(store.matches.values.flatMap { $0 }.map(\.id), [42])
    }

    func testUndatedRecentDoesNotOverwriteKnownPlayTime() {
        let store = SmartPlaylistStore(fileURL: fileURL())
        let playedAt = Date()
        store.applyRecents([RecentPlay(song: HAoTestSupport.track(id: 42, name: "Known Song"), playedAt: playedAt)])
        let before = store.candidates.first { $0.track.id == 42 }?.lastPlayedAt
        XCTAssertEqual(before, playedAt)

        // A later undated merge for the same track leaves the known time alone.
        store.applyRecents([RecentPlay(song: HAoTestSupport.track(id: 42, name: "Known Song"), playedAt: nil)])
        let after = store.candidates.first { $0.track.id == 42 }?.lastPlayedAt
        XCTAssertEqual(after, playedAt)
    }

    func testDatedRecentStillMerges() {
        // Regression guard for the merge edit: the dated path is unchanged.
        let store = SmartPlaylistStore(fileURL: fileURL())
        store.savePlaylist(lastPlayedPlaylist())
        store.applyRecents([RecentPlay(song: HAoTestSupport.track(id: 42, name: "Recent Song"), playedAt: Date())])
        XCTAssertEqual(store.matches.values.flatMap { $0 }.map(\.id), [42])
    }
}
