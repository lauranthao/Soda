import XCTest

@testable import HAoMusic

/// 一起听：纯逻辑单测——邀请链接解析、进度对齐数学、
/// 本地播放变化检测、回声抑制、签名变化检测。网络部分（建房 /
/// 加入 / 状态同步端点）不在这里测，见真机验证清单。
final class ListenTogetherTests: XCTestCase {
    // MARK: - 邀请链接解析

    func testInvitationParsesFullShareLink() throws {
        let invitation = try ListenTogetherInvitation(
            text: "https://st.music.163.com/listen-together/share/?songId=123&roomId=456&inviterId=789"
        )
        XCTAssertEqual(invitation.roomID, "456")
        XCTAssertEqual(invitation.inviterID, "789")
        XCTAssertEqual(invitation.songID, 123)
    }

    func testInvitationParsesLinkEmbeddedInChatText() throws {
        let invitation = try ListenTogetherInvitation(
            text: "来一起听歌 https://st.music.163.com/listen-together/share/?songId=1&roomId=99&inviterId=7 快进来"
        )
        XCTAssertEqual(invitation.roomID, "99")
        XCTAssertEqual(invitation.inviterID, "7")
        XCTAssertEqual(invitation.songID, 1)
    }

    func testInvitationParsesBareQueryString() throws {
        let invitation = try ListenTogetherInvitation(text: "roomId=42&inviterId=8&songId=5")
        XCTAssertEqual(invitation.roomID, "42")
        XCTAssertEqual(invitation.inviterID, "8")
        XCTAssertEqual(invitation.songID, 5)
    }

    func testInvitationAcceptsInviterUidAlias() throws {
        let invitation = try ListenTogetherInvitation(text: "roomId=42&inviterUid=8")
        XCTAssertEqual(invitation.inviterID, "8")
        XCTAssertNil(invitation.songID)
    }

    func testInvitationThrowsWithoutRoomID() {
        XCTAssertThrowsError(
            try ListenTogetherInvitation(text: "https://st.music.163.com/listen-together/share/?inviterId=8")
        ) { error in
            XCTAssertTrue(error is ListenTogetherInvitationError)
        }
    }

    func testInvitationThrowsWithoutInviterID() {
        XCTAssertThrowsError(
            try ListenTogetherInvitation(text: "https://st.music.163.com/listen-together/share/?roomId=42")
        ) { error in
            XCTAssertTrue(error is ListenTogetherInvitationError)
        }
    }

    func testInvitationThrowsWhenEmpty() {
        XCTAssertThrowsError(try ListenTogetherInvitation(text: "   ")) { error in
            XCTAssertEqual(error as? ListenTogetherInvitationError, .empty)
        }
    }

    // MARK: - 进度对齐数学

    func testExpectedRemoteProgressAdvancesWhilePlaying() {
        XCTAssertEqual(
            ListenTogetherSync.expectedRemoteProgress(
                commandProgress: 30, commandIsPlaying: true, secondsSinceCommand: 2.5
            ),
            32.5, accuracy: 0.001
        )
    }

    func testExpectedRemoteProgressFrozenWhilePaused() {
        XCTAssertEqual(
            ListenTogetherSync.expectedRemoteProgress(
                commandProgress: 30, commandIsPlaying: false, secondsSinceCommand: 60
            ),
            30, accuracy: 0.001
        )
    }

    func testShouldSeekOnlyPastThreshold() {
        XCTAssertFalse(ListenTogetherSync.shouldSeek(localProgress: 31, expectedRemoteProgress: 30))
        XCTAssertFalse(ListenTogetherSync.shouldSeek(localProgress: 32, expectedRemoteProgress: 30))
        XCTAssertTrue(ListenTogetherSync.shouldSeek(localProgress: 32.1, expectedRemoteProgress: 30))
        XCTAssertTrue(ListenTogetherSync.shouldSeek(localProgress: 27, expectedRemoteProgress: 30))
    }

    func testSeekTargetIsNilInsideThreshold() {
        XCTAssertNil(ListenTogetherSync.seekTarget(localProgress: 31.5, remoteProgress: 30))
        XCTAssertEqual(ListenTogetherSync.seekTarget(localProgress: 40, remoteProgress: 30), 30)
    }

    // MARK: - 本地播放变化检测

    private func snapshot(trackID: Int?, isPlaying: Bool, progress: TimeInterval, at: Date) -> ListenTogetherPlaybackSnapshot {
        ListenTogetherPlaybackSnapshot(trackID: trackID, isPlaying: isPlaying, progress: progress, at: at)
    }

    func testLocalChangeIgnoresOneSecondOfPlayback() {
        let now = Date()
        let previous = snapshot(trackID: 1, isPlaying: true, progress: 10, at: now)
        let current = snapshot(trackID: 1, isPlaying: true, progress: 11, at: now.addingTimeInterval(1))
        XCTAssertEqual(
            ListenTogetherSync.localChange(from: previous, to: current, queueIDs: [1, 2]),
            .none
        )
    }

    func testLocalChangeDetectsPause() {
        let now = Date()
        let previous = snapshot(trackID: 1, isPlaying: true, progress: 10, at: now)
        let current = snapshot(trackID: 1, isPlaying: false, progress: 10.2, at: now.addingTimeInterval(1))
        XCTAssertEqual(
            ListenTogetherSync.localChange(from: previous, to: current, queueIDs: [1, 2]),
            .playStateChanged(isPlaying: false, progress: 10.2)
        )
    }

    func testLocalChangeDetectsSeekWhilePaused() {
        let now = Date()
        let previous = snapshot(trackID: 1, isPlaying: false, progress: 10, at: now)
        let current = snapshot(trackID: 1, isPlaying: false, progress: 45, at: now.addingTimeInterval(1))
        XCTAssertEqual(
            ListenTogetherSync.localChange(from: previous, to: current, queueIDs: [1, 2]),
            .seeked(progress: 45)
        )
    }

    func testLocalChangeDetectsNextTrack() {
        let now = Date()
        let previous = snapshot(trackID: 1, isPlaying: true, progress: 200, at: now)
        let current = snapshot(trackID: 2, isPlaying: true, progress: 0, at: now.addingTimeInterval(1))
        XCTAssertEqual(
            ListenTogetherSync.localChange(from: previous, to: current, queueIDs: [1, 2, 3]),
            .trackChanged(type: .next, formerSongID: 1, targetSongID: 2, isPlaying: true, progress: 0)
        )
    }

    func testLocalChangeDetectsPreviousTrack() {
        let now = Date()
        let previous = snapshot(trackID: 2, isPlaying: true, progress: 3, at: now)
        let current = snapshot(trackID: 1, isPlaying: true, progress: 0, at: now.addingTimeInterval(1))
        XCTAssertEqual(
            ListenTogetherSync.localChange(from: previous, to: current, queueIDs: [1, 2, 3]),
            .trackChanged(type: .previous, formerSongID: 2, targetSongID: 1, isPlaying: true, progress: 0)
        )
    }

    func testLocalChangeReportsGoToForAJump() {
        let now = Date()
        let previous = snapshot(trackID: 1, isPlaying: true, progress: 50, at: now)
        let current = snapshot(trackID: 3, isPlaying: true, progress: 0, at: now.addingTimeInterval(1))
        XCTAssertEqual(
            ListenTogetherSync.localChange(from: previous, to: current, queueIDs: [1, 2, 3]),
            .trackChanged(type: .goTo, formerSongID: 1, targetSongID: 3, isPlaying: true, progress: 0)
        )
    }

    func testLocalChangeReportsNothingWhenPlaybackDrains() {
        let now = Date()
        let previous = snapshot(trackID: 1, isPlaying: true, progress: 200, at: now)
        let current = snapshot(trackID: nil, isPlaying: false, progress: 0, at: now.addingTimeInterval(1))
        XCTAssertEqual(
            ListenTogetherSync.localChange(from: previous, to: current, queueIDs: [1]),
            .none
        )
    }

    func testCommandTypeForTrackChangeFromNowhereIsGoTo() {
        XCTAssertEqual(
            ListenTogetherSync.commandTypeForTrackChange(from: nil, to: 9, queueIDs: [1, 9]),
            .goTo
        )
        XCTAssertEqual(
            ListenTogetherSync.commandTypeForTrackChange(from: 1, to: 9, queueIDs: [1, 2]),
            .goTo
        )
    }

    // MARK: - 回声抑制与房主判断

    func testIsEchoOnlyForOwnReportedSequence() throws {
        let command = try decodeCommand(
            #"{"userId": "123", "commandType": "PLAY", "targetSongId": "9", "progress": 1000, "playStatus": "PLAY", "clientSeq": 7, "serverSeq": 55}"#
        )
        XCTAssertTrue(
            ListenTogetherSync.isEcho(command: command, localUserID: 123, reportedSequences: [5, 7])
        )
        XCTAssertFalse(
            ListenTogetherSync.isEcho(command: command, localUserID: 123, reportedSequences: [5, 6])
        )
        XCTAssertFalse(
            ListenTogetherSync.isEcho(command: command, localUserID: 999, reportedSequences: [7])
        )
        XCTAssertFalse(
            ListenTogetherSync.isEcho(command: nil, localUserID: 123, reportedSequences: [7])
        )
    }

    func testIsHostComparesCreatorIDAsString() {
        XCTAssertTrue(ListenTogetherSync.isHost(roomCreatorID: "123", localUserID: 123))
        XCTAssertFalse(ListenTogetherSync.isHost(roomCreatorID: "124", localUserID: 123))
    }

    func testQueueNeedsRepairOnAnyDifference() {
        XCTAssertFalse(ListenTogetherSync.queueNeedsRepair(localIDs: [1, 2], serverIDs: [1, 2]))
        XCTAssertTrue(ListenTogetherSync.queueNeedsRepair(localIDs: [1, 2, 3], serverIDs: [1, 2]))
        XCTAssertTrue(ListenTogetherSync.queueNeedsRepair(localIDs: [2, 1], serverIDs: [1, 2]))
    }

    // MARK: - 签名变化检测

    func testPlaylistSignatureChangesWithSongList() throws {
        let first = try decodePlaylist(
            #"{"displayList": {"result": ["1", "2"]}, "version": [{"userId": "7", "version": 1}]}"#
        )
        let same = try decodePlaylist(
            #"{"displayList": {"result": ["1", "2"]}, "version": [{"userId": "7", "version": 1}]}"#
        )
        let reordered = try decodePlaylist(
            #"{"displayList": {"result": ["2", "1"]}, "version": [{"userId": "7", "version": 1}]}"#
        )
        let bumped = try decodePlaylist(
            #"{"displayList": {"result": ["1", "2"]}, "version": [{"userId": "7", "version": 2}]}"#
        )
        XCTAssertEqual(
            ListenTogetherSync.signature(for: first),
            ListenTogetherSync.signature(for: same)
        )
        XCTAssertNotEqual(
            ListenTogetherSync.signature(for: first),
            ListenTogetherSync.signature(for: reordered)
        )
        XCTAssertNotEqual(
            ListenTogetherSync.signature(for: first),
            ListenTogetherSync.signature(for: bumped)
        )
        XCTAssertNil(ListenTogetherSync.signature(for: nil as MusicAPI.ListenTogetherPlaylistSnapshot?))
    }

    func testCommandSignatureChangesOnNewCommand() throws {
        let first = try decodeCommand(
            #"{"userId": "7", "commandType": "PLAY", "targetSongId": "9", "progress": 1000, "playStatus": "PLAY", "clientSeq": 1, "serverSeq": 10}"#
        )
        let same = try decodeCommand(
            #"{"userId": "7", "commandType": "PLAY", "targetSongId": "9", "progress": 1000, "playStatus": "PLAY", "clientSeq": 1, "serverSeq": 10}"#
        )
        let paused = try decodeCommand(
            #"{"userId": "7", "commandType": "PAUSE", "targetSongId": "9", "progress": 1200, "playStatus": "PAUSE", "clientSeq": 2, "serverSeq": 11}"#
        )
        XCTAssertEqual(
            ListenTogetherSync.signature(for: first),
            ListenTogetherSync.signature(for: same)
        )
        XCTAssertNotEqual(
            ListenTogetherSync.signature(for: first),
            ListenTogetherSync.signature(for: paused)
        )
        XCTAssertNil(ListenTogetherSync.signature(for: nil as MusicAPI.ListenTogetherPlayCommand?))
    }

    func testCommandShouldPlayPrefersPlayStatus() throws {
        let playing = try decodeCommand(
            #"{"commandType": "GOTO", "targetSongId": "9", "progress": 0, "playStatus": "PLAY", "clientSeq": 1, "serverSeq": 1}"#
        )
        XCTAssertEqual(playing.shouldPlay, true)
        let paused = try decodeCommand(
            #"{"commandType": "PLAY", "targetSongId": "9", "progress": 0, "playStatus": "PAUSE", "clientSeq": 1, "serverSeq": 1}"#
        )
        XCTAssertEqual(paused.shouldPlay, false)
        let noStatus = try decodeCommand(
            #"{"commandType": "NEXT", "targetSongId": "9", "progress": 0, "clientSeq": 1, "serverSeq": 1}"#
        )
        XCTAssertEqual(noStatus.shouldPlay, true)
    }

    // MARK: - Helpers

    private func decodeCommand(_ json: String) throws -> MusicAPI.ListenTogetherPlayCommand {
        try JSONDecoder().decode(
            MusicAPI.ListenTogetherPlayCommand.self,
            from: Data(json.utf8)
        )
    }

    private func decodePlaylist(_ json: String) throws -> MusicAPI.ListenTogetherPlaylistSnapshot {
        try JSONDecoder().decode(
            MusicAPI.ListenTogetherPlaylistSnapshot.self,
            from: Data(json.utf8)
        )
    }
}
