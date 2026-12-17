import Foundation
import XCTest

@testable import HAoMusic

/// Tests for the Phase 5 (0.2.0) Smart Playlist model: Codable
/// round-trip, tolerant decode of old / hand-edited JSON, and rule
/// validity. Pure logic — no audio, no singletons, no network.
final class SmartPlaylistModelTests: XCTestCase {
    func testRoundTrip() throws {
        let playlist = SmartPlaylist(
            name: "最近常听",
            matchMode: .any,
            rules: [
                SmartPlaylistRule(field: .lastPlayed, op: .withinLastDays, number: 7),
                SmartPlaylistRule(field: .title, op: .contains, text: "爱"),
            ])
        let data = try JSONEncoder().encode(playlist)
        let decoded = try JSONDecoder().decode(SmartPlaylist.self, from: data)
        XCTAssertEqual(decoded, playlist)
    }

    func testTolerantDecodeMissingKeys() throws {
        // An old save without matchMode / rules / dates still loads.
        let json = #"{"id":"\(UUID().uuidString)","name":"旧歌单"}"#
        let decoded = try JSONDecoder().decode(SmartPlaylist.self, from: json.data(using: .utf8)!)
        XCTAssertEqual(decoded.name, "旧歌单")
        XCTAssertEqual(decoded.matchMode, .all)
        XCTAssertTrue(decoded.rules.isEmpty)
    }

    func testTolerantDecodeUnknownField() throws {
        // A field value from a newer version falls back to title.
        let json = #"{"field":"bogus","op":"contains","text":"x"}"#
        let rule = try JSONDecoder().decode(SmartPlaylistRule.self, from: json.data(using: .utf8)!)
        XCTAssertEqual(rule.field, .title)
        XCTAssertEqual(rule.op, .contains)
        XCTAssertTrue(rule.isValid)
    }

    func testTolerantDecodeMismatchedOperatorResets() throws {
        // A duration operator on a text field is meaningless — the
        // decoder resets it to the field's first operator.
        let json = #"{"field":"title","op":"longerThan","number":5}"#
        let rule = try JSONDecoder().decode(SmartPlaylistRule.self, from: json.data(using: .utf8)!)
        XCTAssertEqual(rule.field, .title)
        XCTAssertEqual(rule.op, .contains)
        XCTAssertFalse(rule.isValid)
    }

    func testRuleValidity() {
        XCTAssertTrue(SmartPlaylistRule(field: .title, op: .contains, text: "爱").isValid)
        XCTAssertTrue(SmartPlaylistRule(field: .duration, op: .longerThan, number: 5).isValid)
        XCTAssertTrue(SmartPlaylistRule(field: .lastPlayed, op: .withinLastDays, number: 7).isValid)
        // Empty / blank text never counts as a value.
        XCTAssertFalse(SmartPlaylistRule(field: .title, op: .contains, text: nil).isValid)
        XCTAssertFalse(SmartPlaylistRule(field: .title, op: .contains, text: "").isValid)
        XCTAssertFalse(SmartPlaylistRule(field: .title, op: .contains, text: "   ").isValid)
        // Numbers must be positive.
        XCTAssertFalse(SmartPlaylistRule(field: .duration, op: .longerThan, number: nil).isValid)
        XCTAssertFalse(SmartPlaylistRule(field: .duration, op: .longerThan, number: 0).isValid)
        XCTAssertFalse(SmartPlaylistRule(field: .addedDate, op: .withinLastDays, number: -1).isValid)
    }

    func testSummaries() {
        // Summaries compose the localized field/operator names, so the
        // assertions pin the composition (order, brackets, values)
        // against those names instead of hard-coding one locale's
        // words — the test host may run in any locale.
        let titleRule = SmartPlaylistRule(field: .title, op: .contains, text: "爱")
        XCTAssertEqual(
            titleRule.summary,
            "\(SmartPlaylistField.title.displayName)\(SmartPlaylistOperator.contains.displayName)「爱」")
        let durationRule = SmartPlaylistRule(field: .duration, op: .longerThan, number: 5)
        XCTAssertEqual(
            durationRule.summary,
            "\(SmartPlaylistField.duration.displayName)\(SmartPlaylistOperator.longerThan.displayName)5 分钟")
        let playedRule = SmartPlaylistRule(field: .lastPlayed, op: .withinLastDays, number: 7)
        XCTAssertEqual(
            playedRule.summary,
            "\(SmartPlaylistField.lastPlayed.displayName)\(SmartPlaylistOperator.withinLastDays.displayName)7 天")
        XCTAssertEqual(
            SmartPlaylist(name: "x", matchMode: .all, rules: [
                SmartPlaylistRule(field: .title, op: .contains, text: "a"),
                SmartPlaylistRule(field: .title, op: .contains, text: "b"),
            ]).summary,
            "\(SmartPlaylistMatchMode.all.displayName) · 2 条规则")
        XCTAssertEqual(
            SmartPlaylist(name: "x", matchMode: .any, rules: []).summary,
            "\(SmartPlaylistMatchMode.any.displayName) · 0 条规则")
    }

    func testFieldOperators() {
        XCTAssertEqual(SmartPlaylistField.title.operators, [.contains, .equals])
        XCTAssertEqual(SmartPlaylistField.artist.operators, [.contains, .equals])
        XCTAssertEqual(SmartPlaylistField.album.operators, [.contains, .equals])
        XCTAssertEqual(SmartPlaylistField.duration.operators, [.longerThan, .shorterThan])
        XCTAssertEqual(SmartPlaylistField.addedDate.operators, [.withinLastDays])
        XCTAssertEqual(SmartPlaylistField.lastPlayed.operators, [.withinLastDays])
        XCTAssertEqual(SmartPlaylistField.playCount.operators, [.atLeast, .atMost])
        // Play count is backed by the local store since Phase 4 (0.3.0);
        // the v1 rejection is gone.
        XCTAssertEqual(SmartPlaylistField.allCases.count, 7)
    }

    func testPlayCountRuleValidity() {
        XCTAssertTrue(SmartPlaylistRule(field: .playCount, op: .atLeast, number: 1).isValid)
        XCTAssertTrue(SmartPlaylistRule(field: .playCount, op: .atMost, number: 100).isValid)
        // Zero or missing times would match everything (at least 0) or
        // nothing meaningful — the rule is invalid, like duration 0.
        XCTAssertFalse(SmartPlaylistRule(field: .playCount, op: .atLeast, number: 0).isValid)
        XCTAssertFalse(SmartPlaylistRule(field: .playCount, op: .atLeast, number: nil).isValid)
    }

    func testPlayCountSummary() {
        let rule = SmartPlaylistRule(field: .playCount, op: .atLeast, number: 5)
        XCTAssertEqual(
            rule.summary,
            "\(SmartPlaylistField.playCount.displayName)\(SmartPlaylistOperator.atLeast.displayName)5 次")
    }

    func testTolerantDecodePlayCountRule() throws {
        let json = #"{"field":"playCount","op":"atLeast","number":5}"#
        let rule = try JSONDecoder().decode(SmartPlaylistRule.self, from: json.data(using: .utf8)!)
        XCTAssertEqual(rule.field, .playCount)
        XCTAssertEqual(rule.op, .atLeast)
        XCTAssertTrue(rule.isValid)
        // A text operator on the count field resets to the field's
        // first operator.
        let bad = #"{"field":"playCount","op":"contains","text":"x"}"#
        let reset = try JSONDecoder().decode(SmartPlaylistRule.self, from: bad.data(using: .utf8)!)
        XCTAssertEqual(reset.field, .playCount)
        XCTAssertEqual(reset.op, .atLeast)
        XCTAssertFalse(reset.isValid)
    }
}
