import Foundation
import XCTest

@testable import HAoMusic

/// Tests for the Phase 5 (0.2.0) Smart Playlist evaluator: every rule
/// field, AND / OR combination, and the boundaries (empty rules, no
/// match, all match, exact duration / date edges). Pure logic — no
/// audio, no singletons, no network.
final class SmartPlaylistEvaluatorTests: XCTestCase {
    // durationMS 180_000 = exactly 3 minutes; artist "Artist 1".
    private func candidate(
        id: Int = 1, name: String = "Song", artist: String = "Artist 1",
        album: String = "Album", durationMS: Int = 180_000,
        addedDate: Date? = nil, lastPlayedAt: Date? = nil, playCount: Int = 0
    ) -> SmartPlaylistCandidate {
        let track = Track(localID: id, name: name, artist: artist, album: album, durationMS: durationMS)
        return SmartPlaylistCandidate(track: track, addedDate: addedDate, lastPlayedAt: lastPlayedAt, playCount: playCount, source: .local)
    }

    private func playlist(mode: SmartPlaylistMatchMode = .all, rules: [SmartPlaylistRule]) -> SmartPlaylist {
        SmartPlaylist(name: "test", matchMode: mode, rules: rules)
    }

    // MARK: - Text fields

    func testTitleContainsCaseInsensitive() {
        let rule = SmartPlaylistRule(field: .title, op: .contains, text: "SONG")
        XCTAssertTrue(SmartPlaylistEvaluator.matches(candidate(), rule: rule))
        XCTAssertFalse(SmartPlaylistEvaluator.matches(candidate(name: "Other"), rule: rule))
    }

    func testTitleEqualsWholeString() {
        let rule = SmartPlaylistRule(field: .title, op: .equals, text: "song")
        XCTAssertTrue(SmartPlaylistEvaluator.matches(candidate(), rule: rule))
        XCTAssertFalse(SmartPlaylistEvaluator.matches(candidate(name: "Song 2"), rule: rule))
        XCTAssertFalse(SmartPlaylistEvaluator.matches(candidate(name: "Son"), rule: rule))
    }

    func testArtistAndAlbum() {
        XCTAssertTrue(SmartPlaylistEvaluator.matches(
            candidate(), rule: SmartPlaylistRule(field: .artist, op: .contains, text: "artist 1")))
        XCTAssertTrue(SmartPlaylistEvaluator.matches(
            candidate(), rule: SmartPlaylistRule(field: .album, op: .equals, text: "ALBUM")))
        XCTAssertFalse(SmartPlaylistEvaluator.matches(
            candidate(), rule: SmartPlaylistRule(field: .album, op: .equals, text: "Other")))
    }

    // MARK: - Duration (boundaries are strict)

    func testDurationBoundaries() {
        // Exactly 3:00 is neither longer nor shorter than 3 minutes.
        XCTAssertFalse(SmartPlaylistEvaluator.matches(
            candidate(), rule: SmartPlaylistRule(field: .duration, op: .longerThan, number: 3)))
        XCTAssertFalse(SmartPlaylistEvaluator.matches(
            candidate(), rule: SmartPlaylistRule(field: .duration, op: .shorterThan, number: 3)))
        XCTAssertTrue(SmartPlaylistEvaluator.matches(
            candidate(), rule: SmartPlaylistRule(field: .duration, op: .longerThan, number: 2)))
        XCTAssertTrue(SmartPlaylistEvaluator.matches(
            candidate(), rule: SmartPlaylistRule(field: .duration, op: .shorterThan, number: 4)))
    }

    // MARK: - Dates (unknown dates never match; boundary is inclusive)

    func testAddedDateWithinDays() {
        let threeDaysAgo = Date().addingTimeInterval(-3 * 86_400)
        XCTAssertTrue(SmartPlaylistEvaluator.matches(
            candidate(addedDate: threeDaysAgo),
            rule: SmartPlaylistRule(field: .addedDate, op: .withinLastDays, number: 7)))
        XCTAssertFalse(SmartPlaylistEvaluator.matches(
            candidate(addedDate: threeDaysAgo),
            rule: SmartPlaylistRule(field: .addedDate, op: .withinLastDays, number: 2)))
    }

    func testDateBoundaryInclusive() {
        // Exactly N days ago still counts as "within the last N days".
        // The clock is injected so the boundary is exact: the evaluator
        // and the test share one `now` — two separate Date() reads can
        // never hit the boundary, because time moves between them.
        let now = Date()
        let sevenDaysAgo = now.addingTimeInterval(-7 * 86_400)
        XCTAssertTrue(SmartPlaylistEvaluator.matches(
            candidate(lastPlayedAt: sevenDaysAgo),
            rule: SmartPlaylistRule(field: .lastPlayed, op: .withinLastDays, number: 7),
            now: now))
        // Just past the boundary does not.
        let justOver = now.addingTimeInterval(-7 * 86_400 - 60)
        XCTAssertFalse(SmartPlaylistEvaluator.matches(
            candidate(lastPlayedAt: justOver),
            rule: SmartPlaylistRule(field: .lastPlayed, op: .withinLastDays, number: 7),
            now: now))
    }

    func testMissingDateNeverMatches() {
        XCTAssertFalse(SmartPlaylistEvaluator.matches(
            candidate(addedDate: nil),
            rule: SmartPlaylistRule(field: .addedDate, op: .withinLastDays, number: 7)))
        XCTAssertFalse(SmartPlaylistEvaluator.matches(
            candidate(lastPlayedAt: nil),
            rule: SmartPlaylistRule(field: .lastPlayed, op: .withinLastDays, number: 7)))
    }

    // MARK: - Invalid rules

    func testInvalidRuleNeverMatches() {
        // An empty text must not fall through to contains("") — that
        // would match every song.
        XCTAssertFalse(SmartPlaylistEvaluator.matches(
            candidate(), rule: SmartPlaylistRule(field: .title, op: .contains, text: "")))
        XCTAssertFalse(SmartPlaylistEvaluator.matches(
            candidate(), rule: SmartPlaylistRule(field: .duration, op: .longerThan, number: nil)))
    }

    // MARK: - AND / OR, empty, all, none

    func testEmptyRulesMatchNothing() {
        XCTAssertTrue(SmartPlaylistEvaluator.evaluate([candidate()], playlist: playlist(rules: [])).isEmpty)
        XCTAssertTrue(SmartPlaylistEvaluator.evaluate(
            [candidate()], playlist: playlist(mode: .any, rules: [])).isEmpty)
    }

    func testAllInvalidRulesMatchNothing() {
        let rules = [SmartPlaylistRule(field: .title, op: .contains, text: "")]
        XCTAssertTrue(SmartPlaylistEvaluator.evaluate([candidate()], playlist: playlist(rules: rules)).isEmpty)
    }

    func testAndRequiresEveryRule() {
        let rules = [
            SmartPlaylistRule(field: .title, op: .contains, text: "Song"),
            SmartPlaylistRule(field: .artist, op: .contains, text: "Nobody"),
        ]
        XCTAssertTrue(SmartPlaylistEvaluator.evaluate([candidate()], playlist: playlist(rules: rules)).isEmpty)
        let matching = [
            SmartPlaylistRule(field: .title, op: .contains, text: "Song"),
            SmartPlaylistRule(field: .artist, op: .contains, text: "Artist"),
        ]
        XCTAssertEqual(SmartPlaylistEvaluator.evaluate([candidate()], playlist: playlist(rules: matching)).count, 1)
    }

    func testOrRequiresOneRule() {
        let rules = [
            SmartPlaylistRule(field: .title, op: .contains, text: "Song"),
            SmartPlaylistRule(field: .artist, op: .contains, text: "Nobody"),
        ]
        XCTAssertEqual(
            SmartPlaylistEvaluator.evaluate([candidate()], playlist: playlist(mode: .any, rules: rules)).count, 1)
        let none = [
            SmartPlaylistRule(field: .title, op: .contains, text: "Zebra"),
            SmartPlaylistRule(field: .artist, op: .contains, text: "Nobody"),
        ]
        XCTAssertTrue(SmartPlaylistEvaluator.evaluate([candidate()], playlist: playlist(mode: .any, rules: none)).isEmpty)
    }

    func testEvaluateDeduplicatesAndPreservesOrder() {
        let a = candidate(id: 1, name: "A")
        let b = candidate(id: 2, name: "B")
        let duplicateA = SmartPlaylistCandidate(track: a.track, addedDate: nil, lastPlayedAt: nil, playCount: 0, source: .liked)
        let result = SmartPlaylistEvaluator.evaluate(
            [a, b, duplicateA],
            playlist: playlist(mode: .any, rules: [SmartPlaylistRule(field: .title, op: .contains, text: "A")]))
        // Only A matches, once — the duplicate from another source
        // does not double-list it.
        XCTAssertEqual(result.map(\.id), [1])
        let all = SmartPlaylistEvaluator.evaluate(
            [b, a],
            playlist: playlist(mode: .any, rules: [SmartPlaylistRule(field: .album, op: .equals, text: "Album")]))
        XCTAssertEqual(all.map(\.id), [2, 1])
    }

    func testEvaluateEmptyCandidates() {
        XCTAssertTrue(SmartPlaylistEvaluator.evaluate(
            [], playlist: playlist(rules: [SmartPlaylistRule(field: .title, op: .contains, text: "x")])).isEmpty)
    }

    // MARK: - Play count (Phase 4, 0.3.0)

    func testPlayCountAtLeastBoundary() {
        // Exactly N plays counts as "at least N".
        XCTAssertTrue(SmartPlaylistEvaluator.matches(
            candidate(playCount: 5),
            rule: SmartPlaylistRule(field: .playCount, op: .atLeast, number: 5)))
        XCTAssertFalse(SmartPlaylistEvaluator.matches(
            candidate(playCount: 4),
            rule: SmartPlaylistRule(field: .playCount, op: .atLeast, number: 5)))
        // Never played never matches an at-least rule.
        XCTAssertFalse(SmartPlaylistEvaluator.matches(
            candidate(playCount: 0),
            rule: SmartPlaylistRule(field: .playCount, op: .atLeast, number: 1)))
    }

    func testPlayCountAtMostBoundary() {
        XCTAssertTrue(SmartPlaylistEvaluator.matches(
            candidate(playCount: 5),
            rule: SmartPlaylistRule(field: .playCount, op: .atMost, number: 5)))
        XCTAssertFalse(SmartPlaylistEvaluator.matches(
            candidate(playCount: 6),
            rule: SmartPlaylistRule(field: .playCount, op: .atMost, number: 5)))
        // Never played matches "at most N" — 0 is at most anything.
        XCTAssertTrue(SmartPlaylistEvaluator.matches(
            candidate(playCount: 0),
            rule: SmartPlaylistRule(field: .playCount, op: .atMost, number: 1)))
    }

    func testPlayCountOperatorsIgnoreOtherFields() {
        // A count operator on a text field, or a date operator on the
        // count field, never matches — the editor cannot build such a
        // rule, but a hand-edited rule must not match by accident.
        XCTAssertFalse(SmartPlaylistEvaluator.matches(
            candidate(playCount: 10),
            rule: SmartPlaylistRule(field: .title, op: .atLeast, number: 1)))
        XCTAssertFalse(SmartPlaylistEvaluator.matches(
            candidate(playCount: 10),
            rule: SmartPlaylistRule(field: .playCount, op: .withinLastDays, number: 7)))
    }

    func testPlayCountCombinesWithOtherRules() {
        let list = playlist(rules: [
            SmartPlaylistRule(field: .playCount, op: .atLeast, number: 3),
            SmartPlaylistRule(field: .artist, op: .contains, text: "Artist 1"),
        ])
        XCTAssertTrue(SmartPlaylistEvaluator.matches(candidate(playCount: 3), playlist: list))
        XCTAssertFalse(SmartPlaylistEvaluator.matches(candidate(playCount: 2), playlist: list))
        XCTAssertFalse(SmartPlaylistEvaluator.matches(candidate(artist: "Other", playCount: 9), playlist: list))
    }
}
