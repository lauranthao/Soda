import XCTest
@testable import HAoMusic

/// Podcast: pure logic only — pagination merge,
/// duration formatting, episode-to-track mapping, payload decoding and
/// the local subscription store. No network, no player.
final class PodcastTests: XCTestCase {
    // MARK: - Pagination

    func testAppendingUniqueDeduplicatesByID() {
        let first = Podcast(id: 1, name: "A")
        let second = Podcast(id: 2, name: "B")
        let merged = PodcastPagination.appendingUnique([second, first], to: [first])
        XCTAssertEqual(merged.map(\.id), [1, 2])
    }

    func testAppendingUniqueKeepsOrderAndDropsProgramDuplicates() {
        let radio = PodcastProgramRadio(id: 7, name: "R")
        let p1 = PodcastProgram(id: 11, name: "E1", radio: radio)
        let p2 = PodcastProgram(id: 12, name: "E2", radio: radio)
        let merged = PodcastPagination.appendingUnique([p1, p2], to: [p2])
        XCTAssertEqual(merged.map(\.id), [12, 11])
    }

    func testHasMorePrefersServerFlag() {
        XCTAssertTrue(PodcastPagination.hasMore(loadedCount: 30, totalCount: 30, serverMore: true))
        XCTAssertFalse(PodcastPagination.hasMore(loadedCount: 10, totalCount: 100, serverMore: false))
    }

    func testHasMoreFallsBackToTotal() {
        XCTAssertTrue(PodcastPagination.hasMore(loadedCount: 30, totalCount: 31, serverMore: nil))
        XCTAssertFalse(PodcastPagination.hasMore(loadedCount: 30, totalCount: 30, serverMore: nil))
        XCTAssertFalse(PodcastPagination.hasMore(loadedCount: 0, totalCount: nil, serverMore: nil))
    }

    // MARK: - Formatting

    func testDurationText() {
        XCTAssertEqual(PodcastFormatting.durationText(milliseconds: 0), "0:00")
        XCTAssertEqual(PodcastFormatting.durationText(milliseconds: 90_000), "1:30")
        XCTAssertEqual(PodcastFormatting.durationText(milliseconds: 3_661_000), "1:01:01")
        XCTAssertEqual(PodcastFormatting.durationText(milliseconds: -5_000), "0:00")
    }

    // MARK: - Episode -> Track

    func testProgramMapsToNetEaseTrack() {
        let radio = PodcastProgramRadio(id: 7, name: "深夜电台", picURLString: "https://example.com/r.jpg")
        let host = PodcastHost(id: 3, nickname: "主播", avatarURLString: nil)
        let program = PodcastProgram(id: 101, name: "第一期", coverURLString: "https://example.com/c.jpg",
                                     createTime: 1_700_000_000_000, durationMS: 3_600_000,
                                     listenerCount: 12_345, radio: radio, host: host,
                                     mainSong: PodcastMainSong(id: 99_001, fee: 1, durationMS: 3_600_000))
        let track = Track(podcastProgram: program)
        XCTAssertNotNil(track)
        XCTAssertEqual(track?.id, 99_001)
        XCTAssertEqual(track?.name, "第一期")
        XCTAssertEqual(track?.artistNames, "主播")
        XCTAssertEqual(track?.album.name, "深夜电台")
        XCTAssertEqual(track?.durationMS, 3_600_000)
        XCTAssertEqual(track?.fee, 1)
        // No platform song: the track reads as NetEase-resolvable, so the
        // existing resolution chain serves it.
        XCTAssertTrue(track?.isNetEaseResolvable ?? false)
        XCTAssertEqual(track?.provider, .netease)
    }

    func testProgramWithoutMainSongHasNoTrack() {
        let radio = PodcastProgramRadio(id: 7, name: "R")
        let silent = PodcastProgram(id: 1, name: "E", radio: radio, mainSong: nil)
        XCTAssertNil(Track(podcastProgram: silent))
        let zeroID = PodcastProgram(id: 2, name: "E", radio: radio,
                                    mainSong: PodcastMainSong(id: 0))
        XCTAssertNil(Track(podcastProgram: zeroID))
    }

    // MARK: - Program comments (2026-12-06 podcast leg)

    /// The DJ comment thread is `A_DJ_1_<program id>` — the same
    /// `/v1/resource/comments/<thread>` route as songs, proven from
    /// NeteaseCloudMusicApi `module/comment_dj.js`. It must differ from
    /// the song thread, or program comments would read a song's thread.
    func testProgramCommentThreadFormat() {
        XCTAssertEqual(MusicAPI.programCommentThread(programID: 101), "A_DJ_1_101")
        XCTAssertNotEqual(MusicAPI.programCommentThread(programID: 101),
                          MusicAPI.songCommentThread(songID: 101))
    }

    func testProgramFallsBackToRadioNameAndMainSongDuration() {
        let radio = PodcastProgramRadio(id: 7, name: "深夜电台")
        let program = PodcastProgram(id: 5, name: "E", durationMS: 0, radio: radio,
                                     mainSong: PodcastMainSong(id: 42, durationMS: 61_000))
        let track = Track(podcastProgram: program)
        XCTAssertEqual(track?.artistNames, "深夜电台")
        XCTAssertEqual(track?.durationMS, 61_000)
    }

    // MARK: - Payload decoding

    func testPodcastDecodesDjRadioPayload() throws {
        let json = """
        {"id": 123, "name": "故事 FM", "picUrl": "https://example.com/p.jpg",
         "desc": "睡前故事", "rcmdtext": "编辑推荐", "categoryId": 3,
         "category": "故事", "programCount": 42, "subCount": 15000,
         "playCount": 900000, "dj": {"userId": 9, "nickname": "主播",
         "avatarUrl": "https://example.com/a.jpg"}, "subed": true}
        """
        let podcast = try JSONDecoder().decode(Podcast.self, from: Data(json.utf8))
        XCTAssertEqual(podcast.id, 123)
        XCTAssertEqual(podcast.name, "故事 FM")
        XCTAssertEqual(podcast.recommendationText, "编辑推荐")
        XCTAssertEqual(podcast.programCount, 42)
        XCTAssertEqual(podcast.subscriberCount, 15000)
        XCTAssertEqual(podcast.host?.nickname, "主播")
        XCTAssertTrue(podcast.isSubscribed)
        XCTAssertEqual(podcast.subtitle, "编辑推荐")
    }

    func testProgramDecodesByradioPayload() throws {
        let json = """
        {"id": 555, "name": "第 10 期", "coverUrl": "https://example.com/c.jpg",
         "description": "本期聊电影", "createTime": 1700000000000,
         "duration": 3723000, "listenerCount": 8000, "likedCount": 120,
         "commentCount": 33, "serialNum": 10,
         "radio": {"id": 123, "name": "故事 FM", "picUrl": "https://example.com/p.jpg"},
         "dj": {"userId": 9, "nickname": "主播"},
         "mainSong": {"id": 99001, "fee": 0, "dt": 3723000}}
        """
        let program = try JSONDecoder().decode(PodcastProgram.self, from: Data(json.utf8))
        XCTAssertEqual(program.id, 555)
        XCTAssertEqual(program.durationMS, 3_723_000)
        XCTAssertEqual(program.createTime, 1_700_000_000_000)
        XCTAssertEqual(program.serialNumber, 10)
        XCTAssertEqual(program.radio.id, 123)
        XCTAssertEqual(program.mainSong?.id, 99_001)
        XCTAssertEqual(program.playbackTrack?.id, 99_001)
    }

    func testCollectionResponseDecodesDjRadios() throws {
        let json = """
        {"code": 200, "djRadios": [{"id": 1, "name": "A"}, {"id": 2, "name": "B"}],
         "hasMore": true, "count": 40}
        """
        let response = try JSONDecoder().decode(PodcastCollectionResponse.self,
                                                from: Data(json.utf8))
        XCTAssertEqual(response.code, 200)
        XCTAssertEqual(response.podcasts.map(\.id), [1, 2])
        XCTAssertEqual(response.hasMore, true)
        XCTAssertEqual(response.count, 40)
    }

    // MARK: - Subscription store

    func testSubscriptionStorePersistsAcrossInstances() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("podcast-tests-\(UUID().uuidString)", isDirectory: true)
        let store = await PodcastSubscriptionStore(directory: dir)
        let podcast = Podcast(id: 123, name: "故事 FM")
        let subscribedBefore = await store.isSubscribed(id: 123)
        XCTAssertFalse(subscribedBefore)
        await store.setSubscribed(podcast, to: true)
        let subscribedAfter = await store.isSubscribed(id: 123)
        XCTAssertTrue(subscribedAfter)
        // A fresh instance on the same directory reads the file back.
        let reopened = await PodcastSubscriptionStore(directory: dir)
        let reopenedSubscribed = await reopened.isSubscribed(id: 123)
        XCTAssertTrue(reopenedSubscribed)
        let reopenedIDs = await reopened.subscriptions.map(\.id)
        XCTAssertEqual(reopenedIDs, [123])
        await reopened.setSubscribed(podcast, to: false)
        let reopenedUnsubscribed = await reopened.isSubscribed(id: 123)
        XCTAssertFalse(reopenedUnsubscribed)
        try FileManager.default.removeItem(at: dir)
    }

    func testMergeServerSubscriptionsUnionsWithoutDuplicates() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("podcast-tests-\(UUID().uuidString)", isDirectory: true)
        let store = await PodcastSubscriptionStore(directory: dir)
        await store.setSubscribed(Podcast(id: 1, name: "本地订的"), to: true)
        await store.mergeServerSubscriptions([Podcast(id: 1, name: "本地订的"),
                                              Podcast(id: 2, name: "服务端订的")])
        let mergedIDs = await store.subscriptions.map(\.id)
        XCTAssertEqual(mergedIDs, [1, 2])
        try FileManager.default.removeItem(at: dir)
    }
}
