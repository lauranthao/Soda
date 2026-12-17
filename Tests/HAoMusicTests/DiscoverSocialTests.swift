import Foundation
import XCTest

@testable import HAoMusic

/// 发现与社交纯逻辑：一句话解析与排序、红心分类与锐评、
/// 故事卡、SongDNA 线索、足迹、每日推荐语与歌词彩蛋、
/// 协作码合并、口味合成。只用构造数据，不联网。
final class DiscoverSocialTests: XCTestCase {

    private func track(
        _ id: Int, _ name: String, artist: String = "歌手",
        album: String = "专辑", durationMS: Int = 200_000
    ) -> Track {
        Track(localID: id, name: name, artist: artist,
              album: album, durationMS: durationMS)
    }

    // MARK: - 一句话生成

    func testPromptParserExtractsDimensionsAndCount() {
        let intent = PlaylistPromptParser.parse("深夜一个人听的治愈民谣 20 首")
        XCTAssertEqual(intent.moods, ["治愈", "孤独"])
        XCTAssertEqual(intent.scenes, ["夜晚"])
        XCTAssertEqual(intent.genres, ["民谣"])
        XCTAssertEqual(intent.trackCount, 20)
        XCTAssertFalse(intent.queries.isEmpty)
        XCTAssertTrue(intent.queries[0].contains("治愈"))
    }

    func testPromptParserDurationAndClamps() {
        let intent = PlaylistPromptParser.parse("跑步热血英文歌 40 分钟 100 首")
        XCTAssertEqual(intent.targetSeconds, 40 * 60)
        XCTAssertEqual(intent.trackCount, 50)
        XCTAssertEqual(intent.languages, ["英文"])
    }

    func testPromptParserFreeTextKeepsArtistName() {
        let intent = PlaylistPromptParser.parse("周杰伦的伤感歌")
        XCTAssertEqual(intent.moods, ["伤感"])
        XCTAssertTrue(intent.freeText.contains("周杰伦"))
    }

    func testRankerDedupsCapsPerArtistAndHonoursCount() {
        let intent = PlaylistPromptParser.parse("治愈 5 首")
        let batch = (1...10).map {
            track(-$0, "治愈之歌\($0)", artist: $0 <= 6 ? "同一人" : "歌手\($0)")
        }
        let ranked = PlaylistPromptRanker.rank(
            batches: [batch, batch], intent: intent)
        XCTAssertEqual(ranked.count, 5)
        XCTAssertEqual(Set(ranked.map(\.id)).count, 5)
        XCTAssertLessThanOrEqual(
            ranked.filter { $0.artistNames == "同一人" }.count, 3)
    }

    func testRankerDurationTargetTrims() {
        var intent = PlaylistPromptParser.parse("安静 10 首")
        intent.targetSeconds = 15 * 60
        let batch = (1...10).map {
            track(-$0, "安静\($0)", artist: "歌手\($0)", durationMS: 240_000)
        }
        let ranked = PlaylistPromptRanker.rank(batches: [batch], intent: intent)
        // 至少五首，之后不再超 15 分钟太多：五首共 20 分钟已超，
        // 第六首起被时长门拦下。
        XCTAssertEqual(ranked.count, 5)
    }

    // MARK: - 红心分类与锐评

    func testClassifierKeywordLanguageAndFallback() {
        XCTAssertEqual(
            LikedClassifier.classify(track(-1, "深夜的月光")).category, .night)
        XCTAssertEqual(
            LikedClassifier.classify(track(-2, "Hello World")).category, .english)
        XCTAssertEqual(
            LikedClassifier.classify(track(-3, "桜の歌")).category, .japaneseKorean)
        XCTAssertEqual(
            LikedClassifier.classify(track(-4, "普通一首")).category, .other)
        let long = LikedClassifier.classify(
            track(-5, "长曲", durationMS: 500_000))
        XCTAssertEqual(long.category, .longInstrumental)
        XCTAssertFalse(long.reason.isEmpty)
    }

    func testClassifierSummaryAndFilter() {
        let tracks = [
            track(-1, "深夜一"), track(-2, "深夜二"), track(-3, "Hello"),
        ]
        let summary = LikedClassifier.summary(of: tracks)
        XCTAssertEqual(summary.first?.category, .night)
        XCTAssertEqual(summary.first?.count, 2)
        XCTAssertEqual(
            LikedClassifier.filter(tracks, category: .english).count, 1)
        XCTAssertEqual(LikedClassifier.filter(tracks, category: nil).count, 3)
    }

    func testRoastUsesRealNumbersAndEmptyState() {
        XCTAssertTrue(LikedRoast.lines(for: []).first?.contains("空") == true)
        let tracks = (1...10).map {
            track(-$0, "深夜\($0)", artist: $0 <= 5 ? "本命" : "歌手\($0)")
        }
        let lines = LikedRoast.lines(for: tracks)
        XCTAssertTrue(lines.contains { $0.contains("10 首") })
        XCTAssertTrue(lines.contains { $0.contains("本命") && $0.contains("50%") })
    }

    // MARK: - 故事卡

    func testStoryCardWithAndWithoutWiki() {
        let song = track(-1, "晴天", artist: "某歌手", album: "某专辑")
        let bare = SongStoryCard.text(track: song, wikiSections: [])
        XCTAssertTrue(bare.contains("晴天"))
        XCTAssertTrue(bare.contains("没有百科材料"))
        let rich = SongStoryCard.text(track: song, wikiSections: [
            SongWikiSection(id: "a", title: nil, rows: [
                .tags(title: "标签", values: ["青春", "校园"]),
                .quote(body: "一句引言", attribution: nil),
            ]),
        ])
        XCTAssertTrue(rich.contains("青春"))
        XCTAssertTrue(rich.contains("一句引言"))
        XCTAssertFalse(rich.contains("没有百科材料"))
    }

    // MARK: - SongDNA

    func testDNARelations() {
        let seed = track(-1, "同名歌", artist: "原唱")
        let candidates = [
            track(-2, "同名歌", artist: "翻唱者"),
            track(-3, "同名歌 (Remix)", artist: "原唱"),
            track(-4, "同名歌", artist: "原唱"),
            track(-5, "完全无关", artist: "别人"),
        ]
        let similar = [track(-6, "相似一首", artist: "邻居")]
        let rows = SongDNA.relate(
            seed: seed, candidates: candidates, similar: similar)
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows.first?.relation, .coverClue)
        XCTAssertTrue(rows.contains { $0.relation == .versionMark })
        XCTAssertTrue(rows.contains { $0.relation == .sameArtist })
        XCTAssertTrue(rows.contains { $0.relation == .similar })
        XCTAssertFalse(rows.contains { $0.track.id == -5 })
        XCTAssertEqual(SongDNA.coreTitle("同名歌 (Remix)"), "同名歌")
    }

    // MARK: - 足迹

    func testFootprintOnlyFromBrief() {
        XCTAssertTrue(ArtistFootprint.points(fromBrief: nil).isEmpty)
        XCTAssertTrue(ArtistFootprint.points(fromBrief: "一位歌手。").isEmpty)
        let points = ArtistFootprint.points(
            fromBrief: "出生于成都，后在北京发展。")
        XCTAssertEqual(Set(points.map(\.place)), ["成都", "北京"])
        XCTAssertTrue(points.allSatisfy { $0.source == "歌手简介提及" })
    }

    // MARK: - 每日推荐语与彩蛋

    func testDailyPhraseStableForSameDayAndTrack() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let song = track(-1, "晴天", artist: "某歌手")
        let first = DailyPhrase.phrase(date: date, track: song)
        XCTAssertEqual(first, DailyPhrase.phrase(date: date, track: song))
        XCTAssertTrue(first.contains("晴天"))
        XCTAssertFalse(DailyPhrase.phrase(date: date, track: nil).isEmpty)
    }

    func testLyricEggPicksTimestampedLine() {
        let lrc = """
        [ti:标题]
        [00:01.00]第一句歌词在这里
        [00:05.00]第二句歌词在这里
        """
        let egg = DailyPhrase.lyricEgg(
            lrc: lrc, date: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertNotNil(egg)
        XCTAssertTrue(egg?.contains("歌词") == true)
        XCTAssertNil(DailyPhrase.lyricEgg(lrc: "[ti:只有标题]", date: Date()))
    }

    // MARK: - 协作码与合并

    func testCollabCodeRoundTripAndMerge() {
        var playlist = CollabPlaylist(name: "我们", ownerName: "甲", members: ["甲"])
        playlist.tracks = [CollabTrack(
            track: track(-1, "一首"), addedBy: "甲", addedAt: Date(),
            reactions: ["❤️": 2], myReactions: ["❤️"])]
        let code = CollabCode.encode(playlist)
        XCTAssertNotNil(code)
        let decoded = CollabCode.decode(code ?? "")
        XCTAssertEqual(decoded?.id, playlist.id)
        XCTAssertEqual(decoded?.tracks.first?.reactions["❤️"], 2)
        XCTAssertNil(CollabCode.decode("不是协作码"))

        var incoming = playlist
        incoming.members = ["甲", "乙"]
        incoming.tracks.append(CollabTrack(
            track: track(-2, "新歌"), addedBy: "乙", addedAt: Date()))
        incoming.tracks[0].reactions = ["❤️": 5]
        let merged = CollabCode.merge(incoming: incoming, into: playlist)
        XCTAssertEqual(merged.added, 1)
        XCTAssertEqual(merged.playlist.tracks.count, 2)
        XCTAssertEqual(merged.playlist.tracks[0].reactions["❤️"], 5)
        XCTAssertTrue(merged.playlist.members.contains("乙"))
    }

    // MARK: - Blend

    func testTasteCodeAndBlend() {
        let mine = [
            track(-1, "我的甲", artist: "共同"),
            track(-2, "我的乙", artist: "只有我"),
        ]
        let theirs = [
            track(-3, "他的甲", artist: "共同"),
            track(-4, "他的乙", artist: "只有他"),
        ]
        let code = TasteCode.encode(TasteProfile(name: "朋友", tracks: theirs))
        XCTAssertEqual(TasteCode.decode(code ?? "")?.tracks.count, 2)
        XCTAssertNil(TasteCode.decode("HAO-TASTE-1:不是base64!!"))

        let result = TasteBlend.blend(mine: mine, theirs: theirs)
        XCTAssertEqual(result.sharedArtists, ["共同"])
        XCTAssertGreaterThan(result.compatibility, 0)
        XCTAssertLessThanOrEqual(result.compatibility, 100)
        XCTAssertEqual(Set(result.tracks.map(\.id)).count, result.tracks.count)
        // 共同歌手的歌排在前面。
        XCTAssertEqual(result.tracks.first?.artistNames, "共同")
    }

    func testBlendEmptySides() {
        let result = TasteBlend.blend(mine: [], theirs: [])
        XCTAssertTrue(result.tracks.isEmpty)
        XCTAssertEqual(result.compatibility, 0)
    }
}
