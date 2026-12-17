import Foundation
import XCTest

@testable import HAoMusic

/// 工具 + 个性化 + 系统纯逻辑：歌单导入解析与匹配、
/// 海报行选取、报告颜色/四格/心情、插件声明与校验、
/// 文件夹分组与置顶、五星评分存储。只用构造数据，不联网。
final class ToolsPersonalTests: XCTestCase {

    private func track(
        _ id: Int, _ name: String, artist: String = "歌手",
        durationMS: Int = 200_000
    ) -> Track {
        Track(localID: id, name: name, artist: artist,
              album: "专辑", durationMS: durationMS)
    }

    // MARK: - 歌单文本解析

    func testParseTextList() throws {
        let playlist = try TransferPlaylist.parseText("""
        # 我的歌单
        1. 晴天 - 周杰伦
        2、夜曲 — 周杰伦
        稻香
        """, fallbackName: "未命名")
        XCTAssertEqual(playlist.name, "我的歌单")
        XCTAssertEqual(playlist.entries.count, 3)
        XCTAssertEqual(playlist.entries[0].name, "晴天")
        XCTAssertEqual(playlist.entries[0].artists, ["周杰伦"])
        XCTAssertEqual(playlist.entries[1].name, "夜曲")
        XCTAssertEqual(playlist.entries[2].name, "稻香")
        XCTAssertTrue(playlist.entries[2].artists.isEmpty)
    }

    func testParseTextEmptyThrows() {
        XCTAssertThrowsError(try TransferPlaylist.parseText("  \n\n", fallbackName: "x"))
    }

    func testTransferJSONRoundTrip() throws {
        let original = TransferPlaylist(
            name: "测试歌单", provider: "netease",
            entries: [.init(name: "晴天", artists: ["周杰伦"], album: "叶惠美",
                            durationMS: 269_000, provider: "netease", sourceID: 186016)],
            exportedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let parsed = try TransferPlaylist.parse(try original.jsonData(), fallbackName: "x")
        XCTAssertEqual(parsed.name, "测试歌单")
        XCTAssertEqual(parsed.entries.first?.sourceID, 186016)
        XCTAssertEqual(parsed.entries.first?.artists, ["周杰伦"])
    }

    func testTextListExport() {
        let playlist = TransferPlaylist(
            name: "歌单", provider: nil,
            entries: [.init(name: "晴天", artists: ["周杰伦"], album: nil,
                            durationMS: nil, provider: nil, sourceID: nil)])
        XCTAssertEqual(playlist.textList, "# 歌单\n晴天 - 周杰伦\n")
    }

    // MARK: - 导入匹配

    func testMatcherExactTitleAndArtist() {
        let entry = TransferPlaylist.Entry(
            name: "晴天", artists: ["周杰伦"], album: nil,
            durationMS: 269_000, provider: nil, sourceID: nil)
        let candidates = [
            track(1, "晴天", artist: "别人", durationMS: 269_000),
            track(2, "晴天", artist: "周杰伦", durationMS: 270_000),
            track(3, "晴天 (伴奏)", artist: "周杰伦", durationMS: 269_000),
        ]
        XCTAssertEqual(TransferMatcher.bestMatch(entry: entry, candidates: candidates)?.id, 2)
    }

    func testMatcherRejectsWrongArtist() {
        let entry = TransferPlaylist.Entry(
            name: "晴天", artists: ["周杰伦"], album: nil,
            durationMS: nil, provider: nil, sourceID: nil)
        XCTAssertNil(TransferMatcher.bestMatch(
            entry: entry, candidates: [track(1, "晴天", artist: "翻唱歌手")]))
    }

    func testMatcherTitleOnlyEntry() {
        let entry = TransferPlaylist.Entry(
            name: "稻香", artists: [], album: nil,
            durationMS: nil, provider: nil, sourceID: nil)
        XCTAssertEqual(
            TransferMatcher.bestMatch(entry: entry, candidates: [track(9, "稻香")])?.id, 9)
    }

    func testNormalizedStripsBracketsAndPunctuation() {
        XCTAssertEqual(TransferMatcher.normalized("晴天 (Live)！"), "晴天")
        XCTAssertEqual(TransferMatcher.normalized("Hello, World"), "helloworld")
    }

    // MARK: - 海报行选取

    func testPosterWindowCentersAndClamps() {
        let lines = (0..<10).map {
            LyricLine(id: $0, time: TimeInterval($0), end: TimeInterval($0 + 1),
                      text: "第\($0)句", translation: nil, romaji: nil,
                      furigana: nil, words: nil)
        }
        let middle = LyricsPosterSelection.window(lines: lines, center: 5, count: 3)
        XCTAssertEqual(middle.lines.map(\.id), [4, 5, 6])
        XCTAssertEqual(middle.highlight, 1)
        let head = LyricsPosterSelection.window(lines: lines, center: 0, count: 5)
        XCTAssertEqual(head.lines.map(\.id), [0, 1, 2, 3, 4])
        XCTAssertEqual(head.highlight, 0)
        let tail = LyricsPosterSelection.window(lines: lines, center: 9, count: 3)
        XCTAssertEqual(tail.lines.map(\.id), [7, 8, 9])
        XCTAssertEqual(tail.highlight, 2)
    }

    // MARK: - 报告洞察

    func testColorName() {
        XCTAssertEqual(ReportInsights.colorName(hue: 0.0, saturation: 0.8), "红")
        XCTAssertEqual(ReportInsights.colorName(hue: 0.35, saturation: 0.8), "绿")
        XCTAssertEqual(ReportInsights.colorName(hue: 0.62, saturation: 0.8), "蓝")
        XCTAssertEqual(ReportInsights.colorName(hue: 0.62, saturation: 0.05), "灰")
    }

    func testMusicColorPicksDominantGroup() {
        let color = ReportInsights.musicColor(samples: [
            (hue: 0.60, saturation: 0.7, brightness: 0.6, weight: 5),
            (hue: 0.63, saturation: 0.6, brightness: 0.5, weight: 3),
            (hue: 0.0, saturation: 0.8, brightness: 0.6, weight: 1),
        ])
        XCTAssertEqual(color?.name, "蓝")
        XCTAssertEqual(color?.coverCount, 3)
        XCTAssertEqual(color?.share ?? 0, 8.0 / 9.0, accuracy: 0.001)
    }

    private func event(hour: Int, listened: TimeInterval, durationMS: Int = 200_000,
                       seeded: Bool = false) -> ListeningLogStore.Event {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 1, hour: hour))!
        return ListeningLogStore.Event(
            provider: "netease",
            song: track(1, "歌", durationMS: durationMS),
            startedAt: date,
            listenedSeconds: listened,
            seeded: seeded ? true : nil)
    }

    func testMoodNightOwl() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let events = (0..<8).map { _ in event(hour: 23, listened: 190) }
        let mood = ReportInsights.mood(events: events, calendar: calendar)
        XCTAssertEqual(mood?.name, "夜里想事情")
    }

    func testMoodSkipper() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        // 一半听完、一半秒切：切歌率 50% 触发心绪浮动。
        var events = (0..<5).map { _ in event(hour: 14, listened: 190) }
        events += (0..<5).map { _ in event(hour: 14, listened: 5) }
        let mood = ReportInsights.mood(events: events, calendar: calendar)
        XCTAssertEqual(mood?.name, "心绪浮动")
    }

    func testMoodNeedsEnoughPlays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        XCTAssertNil(ReportInsights.mood(
            events: [event(hour: 10, listened: 190)], calendar: calendar))
    }

    // MARK: - 插件

    func testPluginManifestParse() {
        let manifest = PluginManifest.parse(source: """
        // @name 我的插件
        // @version 2.1
        // @description 做点小事
        function onTrackChange(track) {}
        """, fallbackName: "file")
        XCTAssertEqual(manifest.name, "我的插件")
        XCTAssertEqual(manifest.version, "2.1")
        XCTAssertEqual(manifest.summary, "做点小事")
    }

    func testPluginValidate() {
        XCTAssertNil(PluginStore.validate(source: "function onTrackChange(track) { hao.log(track.name); }"))
        XCTAssertNotNil(PluginStore.validate(source: "function onTrackChange(track) {"))
        XCTAssertNotNil(PluginStore.validate(source: "var x = 1;"))
    }

    @MainActor
    func testPluginInstallRejectsBrokenScript() {
        let defaults = UserDefaults(suiteName: "tools-personal-tests-\(UUID().uuidString)")!
        let store = PluginStore(defaults: defaults)
        XCTAssertThrowsError(try store.install(source: "function onTrackChange(t) {", fallbackName: "坏插件"))
        let plugin = try! store.install(
            source: "// @name 好插件\nfunction onTrackChange(t) {}",
            fallbackName: "x")
        XCTAssertEqual(plugin.name, "好插件")
        XCTAssertTrue(store.plugins.contains { $0.id == plugin.id && $0.enabled })
        // 内置插件在列且不可删。
        XCTAssertTrue(store.plugins.contains { $0.isBuiltIn })
        let builtIn = store.plugins.first { $0.isBuiltIn }!
        store.remove(id: builtIn.id)
        XCTAssertTrue(store.plugins.contains { $0.id == builtIn.id })
    }

    // MARK: - 工具插件（歌单去重 / 音质检测）

    func testDuplicateFinderGroupsVersionsAndSameID() {
        let tracks = [
            Track(localID: 1, name: "晴天", artist: "周杰伦", album: "叶惠美", durationMS: 269000),
            Track(localID: 2, name: "晴天 (Live)", artist: "周杰伦", album: "演唱会", durationMS: 300000),
            Track(localID: 3, name: "稻香", artist: "周杰伦", album: "魔杰座", durationMS: 223000),
            Track(localID: 3, name: "稻香", artist: "周杰伦", album: "魔杰座", durationMS: 223000),
            Track(localID: 4, name: "晴天", artist: "别人", album: "x", durationMS: 1000),
        ]
        let groups = PlaylistDuplicateFinder.groups(in: tracks)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].entries.map(\.index), [0, 1])
        XCTAssertFalse(groups[0].sameTrackID)
        XCTAssertEqual(groups[1].entries.map(\.index), [2, 3])
        XCTAssertTrue(groups[1].sameTrackID)
    }

    func testDuplicateFinderNoDuplicates() {
        let tracks = [
            Track(localID: 1, name: "a", artist: "x", album: "", durationMS: 1),
            Track(localID: 2, name: "b", artist: "x", album: "", durationMS: 1),
        ]
        XCTAssertTrue(PlaylistDuplicateFinder.groups(in: tracks).isEmpty)
    }

    func testAudioQualityClassify() {
        XCTAssertEqual(AudioQualityAnalyzer.classify(
            isLosslessFormat: false, cutoffHz: 16000, sampleRate: 44100).verdict,
            .lossyFormat)
        XCTAssertEqual(AudioQualityAnalyzer.classify(
            isLosslessFormat: true, cutoffHz: 15000, sampleRate: 44100).verdict,
            .likelyFakeLossless)
        XCTAssertEqual(AudioQualityAnalyzer.classify(
            isLosslessFormat: true, cutoffHz: 17500, sampleRate: 44100).verdict,
            .suspicious)
        XCTAssertEqual(AudioQualityAnalyzer.classify(
            isLosslessFormat: true, cutoffHz: 21000, sampleRate: 44100).verdict,
            .noCutoffSeen)
        XCTAssertEqual(AudioQualityAnalyzer.classify(
            isLosslessFormat: nil, cutoffHz: nil, sampleRate: 44100).verdict,
            .unknown)
        XCTAssertEqual(AudioQualityAnalyzer.classify(
            isLosslessFormat: true, cutoffHz: nil, sampleRate: 44100).verdict,
            .unknown)
    }

    func testToolPluginManifestAndValidate() {
        let manifest = PluginManifest.parse(
            source: BuiltInPluginScripts.playlistDedupe, fallbackName: "x")
        XCTAssertEqual(manifest.name, "歌单去重清理")
        XCTAssertEqual(manifest.tool, "playlist-dedupe")
        XCTAssertNil(PluginStore.validate(source: BuiltInPluginScripts.playlistDedupe))
        XCTAssertNil(PluginStore.validate(source: BuiltInPluginScripts.audioQuality))
        XCTAssertNil(PluginStore.validate(source: BuiltInPluginScripts.appleMusic))
        XCTAssertNotNil(PluginStore.validate(
            source: "// @name 假工具\n// @tool no-such-tool\nfunction onTrackChange(t) {}"))
        let tools = BuiltInPlugins.all.compactMap(\.tool)
        XCTAssertEqual(Set(tools), ["playlist-dedupe", "audio-quality", "apple-music"])
    }

    func testAppleMusicMatchPick() {
        let candidates = [
            Track(localID: 1, name: "晴天 (Live)", artist: "周杰伦", album: "演唱会", durationMS: 300000),
            Track(localID: 2, name: "晴天", artist: "别人", album: "x", durationMS: 269000),
            Track(localID: 3, name: "晴天", artist: "周杰伦", album: "叶惠美", durationMS: 269000),
        ]
        let picked = AppleMusicMatch.pick(
            from: candidates, title: "晴天", artist: "周杰伦", duration: 269)
        XCTAssertEqual(picked?.id, 3)
        XCTAssertNil(AppleMusicMatch.pick(
            from: candidates, title: "不存在的歌", artist: "周杰伦", duration: nil))
    }

    // MARK: - 文件夹与置顶

    func testPinnedFirstOrder() {
        let items = ["a", "b", "c", "d"]
        let sorted = PlaylistOrganizationStore.pinnedFirst(
            items, key: { $0 }, pinnedKeys: ["c", "a"])
        XCTAssertEqual(sorted, ["c", "a", "b", "d"])
    }

    func testGroupedByFolder() {
        let folder = PlaylistFolder(id: "f1", name: "通勤", createdAt: Date())
        let groups = PlaylistOrganizationStore.grouped(
            ["a", "b", "c"], key: { $0 },
            folders: [folder], assignments: ["b": "f1"])
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].folder?.name, "通勤")
        XCTAssertEqual(groups[0].items, ["b"])
        XCTAssertNil(groups[1].folder)
        XCTAssertEqual(groups[1].items, ["a", "c"])
    }

    @MainActor
    func testOrganizationStoreRoundTrip() {
        let defaults = UserDefaults(suiteName: "tools-personal-tests-\(UUID().uuidString)")!
        let store = PlaylistOrganizationStore(defaults: defaults)
        let folder = store.createFolder(name: "睡前")!
        store.assign(provider: .netease, playlistID: 42, toFolder: folder.id)
        store.togglePin(provider: .netease, playlistID: 42)
        XCTAssertEqual(store.folderID(provider: .netease, playlistID: 42), folder.id)
        XCTAssertTrue(store.isPinned(provider: .netease, playlistID: 42))
        // 同名文件夹不重复建。
        XCTAssertEqual(store.createFolder(name: "睡前")?.id, folder.id)
        // 删文件夹歌单回未分组。
        store.deleteFolder(id: folder.id)
        XCTAssertNil(store.folderID(provider: .netease, playlistID: 42))
    }

    // MARK: - 五星评分

    @MainActor
    func testRatingStore() {
        let defaults = UserDefaults(suiteName: "tools-personal-tests-\(UUID().uuidString)")!
        let store = TrackRatingStore(defaults: defaults)
        let song = track(7, "晴天")
        XCTAssertEqual(store.rating(for: song), 0)
        store.setRating(5, for: song)
        XCTAssertEqual(store.rating(for: song), 5)
        store.setRating(9, for: song)
        XCTAssertEqual(store.rating(for: song), 5)
        store.setRating(0, for: song)
        XCTAssertEqual(store.rating(for: song), 0)
        XCTAssertEqual(store.ratedCount, 0)
    }
}
