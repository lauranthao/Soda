import XCTest

@testable import HAoMusic

/// 搜索/发现组：纯逻辑单测——QQ 建议 chips 的触发规则、
/// 听歌时长换算与文案、百科 blocks → sections 的映射。网络部分
/// （QQ 建议接口、/v1/artist/songs、百科端点、playRecords）不在这里
/// 测，见真机验证清单。
final class SearchDiscoveryLegATests: XCTestCase {
    // MARK: - Item 4：QQ 建议 chips 触发规则

    func testQQChipsNeededWhenQQFailedAndOtherSongsExist() {
        XCTAssertTrue(SearchViewModel.qqChipsNeeded(qqFailed: true, qqEmpty: true,
                                                    isSettling: false, songsEmpty: false))
    }

    func testQQChipsNotNeededWhenPageHasNoSongs() {
        // 空页走已有的建议行，chips 不重复出现。
        XCTAssertFalse(SearchViewModel.qqChipsNeeded(qqFailed: true, qqEmpty: true,
                                                     isSettling: false, songsEmpty: true))
    }

    func testQQChipsNotNeededWhileQQStillSettling() {
        // QQ 还没回来、只是没数据：不是“返回空”，不等它。
        XCTAssertFalse(SearchViewModel.qqChipsNeeded(qqFailed: false, qqEmpty: true,
                                                     isSettling: true, songsEmpty: false))
    }

    func testQQChipsNeededWhenQQSettledEmpty() {
        XCTAssertTrue(SearchViewModel.qqChipsNeeded(qqFailed: false, qqEmpty: true,
                                                    isSettling: false, songsEmpty: false))
    }

    func testQQChipsNotNeededWhenQQReturnedSongs() {
        XCTAssertFalse(SearchViewModel.qqChipsNeeded(qqFailed: false, qqEmpty: false,
                                                     isSettling: false, songsEmpty: false))
    }

    // MARK: - Item 22：听歌时长

    func testListeningSecondsSumsPlayCountTimesDuration() {
        let records = [
            PlayRecordItem(song: HAoTestSupport.track(id: 1), playCount: 2),
            PlayRecordItem(song: HAoTestSupport.track(id: 2), playCount: 3),
        ]
        // 每首 180 秒：2×180 + 3×180 = 900 秒。
        XCTAssertEqual(UserProfileModel.listeningSeconds(for: records), 900, accuracy: 0.001)
    }

    func testListeningDurationFormatting() {
        XCTAssertEqual(UserProfileModel.formattedListeningDuration(0), "不到 1 分钟")
        XCTAssertEqual(UserProfileModel.formattedListeningDuration(59), "不到 1 分钟")
        XCTAssertEqual(UserProfileModel.formattedListeningDuration(90), "1 分钟")
        XCTAssertEqual(UserProfileModel.formattedListeningDuration(3599), "59 分钟")
        XCTAssertEqual(UserProfileModel.formattedListeningDuration(3600), "1 小时 0 分钟")
        XCTAssertEqual(UserProfileModel.formattedListeningDuration(7260), "2 小时 1 分钟")
    }

    // MARK: - Item 9：百科 blocks → sections

    func testWikiSectionsMapTagsAndQuotes() throws {
        let json = """
        {"code":"SONG_PLAY_ABOUT_SONG_BASIC","uiElement":{"mainTitle":{"title":"歌曲信息"}},"creatives":[
        {"creativeType":"songtag","uiElement":{"mainTitle":{"title":"标签"}},"resources":[{"uiElement":{"mainTitle":{"title":"流行"}}}]},
        {"creativeType":"songcomment","uiElement":{"mainTitle":{"title":"乐评"}},"resources":[{"uiElement":{"mainTitle":{"title":"某刊"},"descriptions":[{"description":"好听"}]}}]}
        ]}
        """
        let block = try JSONDecoder().decode(SongWikiBlock.self, from: Data(json.utf8))
        let sections = SongWikiModel.sections(from: [block])
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].title, "歌曲信息")
        XCTAssertEqual(sections[0].rows.count, 2)
        XCTAssertEqual(sections[0].rows[0], .tags(title: "标签", values: ["流行"]))
        XCTAssertEqual(sections[0].rows[1], .quote(body: "好听", attribution: "某刊"))
    }

    func testWikiSectionsSkipEmptyBlocks() throws {
        let json = """
        {"code":"SONG_PLAY_ABOUT_EMPTY","creatives":[
        {"creativeType":"songtag","uiElement":{"mainTitle":{"title":"标签"}},"resources":[]}
        ]}
        """
        let block = try JSONDecoder().decode(SongWikiBlock.self, from: Data(json.utf8))
        XCTAssertTrue(SongWikiModel.sections(from: [block]).isEmpty)
    }
}
