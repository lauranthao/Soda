import XCTest

@testable import HAoMusic

/// Private messages: pure-logic tests only —
/// conversation ordering, unread counts, participant picking, payload
/// decoding and contact display names. No network, no login.
final class MessagesTests: XCTestCase {

    private func conversationJSON(
        fromID: Int, fromName: String,
        toID: Int, toName: String,
        lastMsgTime: Int64, lastMsg: String, unread: Int
    ) -> String {
        let escaped = lastMsg
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return """
        {"fromUser": {"userId": \(fromID), "nickname": "\(fromName)"},
         "toUser": {"userId": \(toID), "nickname": "\(toName)"},
         "lastMsgTime": \(lastMsgTime),
         "lastMsg": "\(escaped)",
         "newMsgCount": \(unread)}
        """
    }

    private func decodeConversation(_ json: String) throws -> PrivateConversation {
        try JSONDecoder().decode(PrivateConversation.self, from: Data(json.utf8))
    }

    // MARK: - Ordering + unread counts

    func testConversationsSortNewestFirst() throws {
        let older = try decodeConversation(conversationJSON(
            fromID: 2, fromName: "B", toID: 1, toName: "Me",
            lastMsgTime: 1_000, lastMsg: "{\"msg\":\"old\"}", unread: 0))
        let newer = try decodeConversation(conversationJSON(
            fromID: 3, fromName: "C", toID: 1, toName: "Me",
            lastMsgTime: 2_000, lastMsg: "{\"msg\":\"new\"}", unread: 1))
        let sorted = PrivateConversation.sortedByRecency([older, newer])
        XCTAssertEqual(sorted.map(\.lastMessageTime), [2_000, 1_000])
    }

    func testTotalUnreadCountSumsAndClampsNegative() throws {
        let a = try decodeConversation(conversationJSON(
            fromID: 2, fromName: "B", toID: 1, toName: "Me",
            lastMsgTime: 1_000, lastMsg: "{\"msg\":\"a\"}", unread: 3))
        let b = try decodeConversation(conversationJSON(
            fromID: 3, fromName: "C", toID: 1, toName: "Me",
            lastMsgTime: 2_000, lastMsg: "{\"msg\":\"b\"}", unread: -1))
        XCTAssertEqual(PrivateConversation.totalUnreadCount([a, b]), 3)
        XCTAssertEqual(PrivateConversation.totalUnreadCount([]), 0)
    }

    // MARK: - Participant

    func testParticipantIsTheOtherParty() throws {
        let conversation = try decodeConversation(conversationJSON(
            fromID: 2, fromName: "B", toID: 1, toName: "Me",
            lastMsgTime: 1_000, lastMsg: "{\"msg\":\"hi\"}", unread: 0))
        XCTAssertEqual(conversation.participant(currentUserID: 1).id, 2)
        XCTAssertEqual(conversation.participant(currentUserID: 2).id, 1)
    }

    func testParticipantFallsBackWhenBothSidesAreSelf() throws {
        let conversation = try decodeConversation(conversationJSON(
            fromID: 1, fromName: "Me", toID: 1, toName: "Me",
            lastMsgTime: 1_000, lastMsg: "{\"msg\":\"hi\"}", unread: 0))
        // Still opens: falls back to whichever side exists.
        XCTAssertEqual(conversation.participant(currentUserID: 1).id, 1)
    }

    // MARK: - Payload

    func testPayloadDecodesText() {
        let payload = MessagePayload.decode("{\"msg\":\"hello\"}")
        XCTAssertEqual(payload.text, "hello")
        XCTAssertNil(payload.resource)
        XCTAssertEqual(payload.summary, "hello")
    }

    func testPayloadDecodesSongCard() {
        let payload = MessagePayload.decode(
            "{\"msg\":\"\",\"song\":{\"id\":123,\"name\":\"Song\",\"ar\":[{\"id\":1,\"name\":\"Singer\"}],\"al\":{\"id\":10,\"name\":\"Album\",\"picUrl\":\"https://example.com/c.jpg\"}}}")
        XCTAssertEqual(payload.resource?.kind, .song)
        XCTAssertEqual(payload.resource?.id, 123)
        XCTAssertEqual(payload.resource?.title, "Song")
        XCTAssertEqual(payload.resource?.subtitle, "Singer")
        XCTAssertEqual(payload.resource?.coverURL?.absoluteString, "https://example.com/c.jpg")
        XCTAssertEqual(payload.summary, "分享了歌曲：Song")
    }

    func testPayloadFallsBackToRawText() {
        let payload = MessagePayload.decode("not json at all")
        XCTAssertEqual(payload.text, "not json at all")
        XCTAssertNil(payload.resource)
        XCTAssertEqual(payload.summary, "not json at all")
    }

    // MARK: - Contact display name + share resource

    func testContactDisplayNamePrefersRemark() {
        let remarked = MessageContact(id: 7, nickname: "Nick", remarkName: "  Rem  ")
        XCTAssertEqual(remarked.displayName, "Rem")
        let blank = MessageContact(id: 7, nickname: "Nick", remarkName: "   ")
        XCTAssertEqual(blank.displayName, "Nick")
    }

    func testShareResourceTypes() {
        let track = Track(localID: -1, name: "Song", artist: "Singer", album: "Album", durationMS: 180_000)
        let song = MessageShareResource.song(track)
        XCTAssertEqual(song.resourceType, "song")
        XCTAssertEqual(song.resourceID, -1)
        XCTAssertTrue(song.supportsTimelineSharing)

        let playlist = MessageShareResource.playlist(
            id: 42, name: "List", coverURL: nil, creatorName: "Creator")
        XCTAssertEqual(playlist.resourceType, "playlist")
        XCTAssertEqual(playlist.resourceID, 42)
        XCTAssertTrue(playlist.supportsTimelineSharing)

        let album = MessageShareResource.album(
            id: 9, name: "Al", artistName: nil, coverURL: nil)
        XCTAssertEqual(album.resourceType, "album")
        XCTAssertFalse(album.supportsTimelineSharing)
    }
}
