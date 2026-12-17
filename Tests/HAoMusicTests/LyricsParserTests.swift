import Foundation
import XCTest

@testable import HAoMusic

/// Stage-3 leg 2: lyric parser boundaries + fallback matching.
final class LyricsParserTests: XCTestCase {

    private func response(lrc: String? = nil, yrc: String? = nil,
                          tlyric: String? = nil, ytlrc: String? = nil,
                          nolyric: Bool? = nil) -> LyricResponse {
        LyricResponse(lrc: lrc.map { .init(lyric: $0) },
                      tlyric: tlyric.map { .init(lyric: $0) },
                      romalrc: nil,
                      yrc: yrc.map { .init(lyric: $0) },
                      ytlrc: ytlrc.map { .init(lyric: $0) },
                      yromalrc: nil, lyricUser: nil, transUser: nil,
                      nolyric: nolyric, uncollected: nil)
    }

    func testParseYRC_UnsortedLinesAreSorted() {
        let parsed = LyricsParser.parse(response(yrc: "[20000,3000](20000,500,0)二\n[10000,3000](10000,500,0)一"))
        XCTAssertEqual(parsed.lines.map(\.text), ["一", "二"])
        XCTAssertEqual(parsed.activeIndex(at: 15), 0)
    }

    func testParseLRC_EmptyTextLinesDropped() {
        let parsed = LyricsParser.parse(response(lrc: "[00:01.00]甲\n[00:02.00]\n[00:03.00]乙"))
        XCTAssertEqual(parsed.lines.map(\.text), ["甲", "乙"])
    }

    func testParse_EmptyYtlrcFallsBackToTlyric() {
        let parsed = LyricsParser.parse(response(
            lrc: "[00:01.00]hello",
            tlyric: "[00:01.00]你好",
            ytlrc: ""))
        XCTAssertEqual(parsed.lines.first?.translation, "你好")
    }

    func testParseYRC_ParenthesisInWordKept() {
        let parsed = LyricsParser.parse(response(yrc: "[10000,3000](10000,500,0)(yeah) (10500,500,0)go"))
        XCTAssertTrue(parsed.lines.first?.text.contains("(yeah)") ?? false)
    }

    func testParse_LargePositiveOffsetClampsToZero() {
        let parsed = LyricsParser.parse(response(lrc: "[offset:60000]\n[00:01.00]甲"))
        XCTAssertEqual(parsed.lines.first?.time, 0)
    }

    private func track(id: Int, name: String, artist: String, seconds: TimeInterval) -> Track {
        let song = ProviderSong(id: id, name: name, artists: artist, album: "a",
                                coverURL: nil, duration: seconds, source: .qq)
        return Track(id: id, song: song, artists: [ArtistRef(id: 0, name: artist)],
                     album: AlbumRef(id: 0, name: "a", picUrl: nil))
    }

    func testLyricsFallback_MatchesTitleArtistAndDuration() {
        let foreign = track(id: -9, name: "晴天", artist: "周杰伦", seconds: 269)
        let sameTitleOtherArtist = track(id: 100, name: "晴天", artist: "别人", seconds: 269)
        let sameAllWrongDuration = track(id: 101, name: "晴天", artist: "周杰伦", seconds: 200)
        let right = track(id: 102, name: "晴天", artist: "周杰伦", seconds: 270)
        XCTAssertEqual(
            LyricsFallbackMatcher.match(track: foreign,
                                        candidates: [sameTitleOtherArtist, sameAllWrongDuration, right])?.id,
            102)
        XCTAssertNil(LyricsFallbackMatcher.match(
            track: foreign, candidates: [sameTitleOtherArtist, sameAllWrongDuration]))
    }
}


final class LyricScriptTests: XCTestCase {
    func testConversion() {
        XCTAssertEqual("繁體中文".lyricConverted(to: .simplified), "繁体中文")
        XCTAssertEqual("简体中文".lyricConverted(to: .traditional), "簡體中文")
        XCTAssertEqual("原文".lyricConverted(to: .original), "原文")
        XCTAssertEqual(LyricScript.original.next, .simplified)
        XCTAssertEqual(LyricScript.traditional.next, .original)
    }
}


final class ChorusDetectorTests: XCTestCase {
    func testRepeatedBlockIsChorus() {
        let texts = ["主歌一", "主歌二", "主歌三", "副歌一", "副歌二", "副歌三",
                     "主歌四", "主歌五", "副歌一", "副歌二", "副歌三"]
        let lines = texts.enumerated().map {
            LyricLine(id: $0.offset, time: Double($0.offset) * 10,
                      end: Double($0.offset) * 10 + 5, text: $0.element)
        }
        XCTAssertEqual(ChorusDetector.chorusStart(in: lines), 30)
    }

    func testNoRepeatNoChorus() {
        let lines = (0..<8).map {
            LyricLine(id: $0, time: Double($0) * 10, end: Double($0) * 10 + 5,
                      text: "行\($0)")
        }
        XCTAssertNil(ChorusDetector.chorusStart(in: lines))
    }
}


final class TTMLLyricsParserTests: XCTestCase {
    func testWordTimingTranslationAndBackground() {
        let ttml = """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><body><div>
        <p begin="00:10.000" end="00:13.000"><span begin="00:10.000" end="00:10.500">Hello </span><span begin="00:10.500" end="00:11.000">world</span><span ttm:role="x-bg"><span begin="00:11.000" end="00:12.000">ooh</span></span><span ttm:role="x-translation">你好世界</span></p>
        <p begin="00:13.000" end="00:15.000"><span begin="00:13.000" end="00:14.000">Again</span></p>
        </div></body></tt>
        """
        let parsed = TTMLLyricsParser.parse(Data(ttml.utf8))
        XCTAssertEqual(parsed?.lines.count, 3)
        XCTAssertEqual(parsed?.lines.first?.text, "Hello world")
        XCTAssertEqual(parsed?.lines.first?.words?.count, 2)
        XCTAssertEqual(parsed?.lines.first?.words?.first?.start, 10)
        XCTAssertNotNil(parsed?.lines.first?.translation)
        XCTAssertEqual(parsed?.lines[1].isBackground, true)
        XCTAssertEqual(parsed?.lines[2].time, 13)
    }

    func testEmptyDocumentIsNil() {
        XCTAssertNil(TTMLLyricsParser.parse(Data("<tt></tt>".utf8)))
    }

    func testSecondsRejectsNonFiniteAndNegative() {
        XCTAssertNil(TTMLLyricsParser.seconds("inf"))
        XCTAssertNil(TTMLLyricsParser.seconds("nan"))
        XCTAssertNil(TTMLLyricsParser.seconds("-5"))
        XCTAssertNil(TTMLLyricsParser.seconds("1:-30"))
        XCTAssertNil(TTMLLyricsParser.seconds("1::30"))
        XCTAssertEqual(TTMLLyricsParser.seconds("01:30.500"), 90.5)
        XCTAssertEqual(TTMLLyricsParser.seconds("12.250"), 12.25)
    }

    func testLineLevelTTMLIsKept() {
        let ttml = """
        <tt><body><div>
        <p begin="00:01.000" end="00:03.000">hello world</p>
        <p begin="00:04.000" end="00:06.000">again</p>
        </div></body></tt>
        """
        let parsed = TTMLLyricsParser.parse(Data(ttml.utf8))
        XCTAssertEqual(parsed?.lines.map(\.text), ["hello world", "again"])
        XCTAssertEqual(parsed?.lines.first?.time, 1)
        for line in parsed?.lines ?? [] {
            XCTAssertEqual(line.words?.map(\.text).joined(), line.text)
        }
    }

    func testInvalidWordTimeKeepsTextAndJoinedInvariant() {
        let ttml = """
        <tt><body><div>
        <p begin="00:10.000" end="00:13.000"> <span begin="inf" end="00:11.000">hello </span><span begin="00:11.000" end="00:12.000">world </span> </p>
        </div></body></tt>
        """
        let parsed = TTMLLyricsParser.parse(Data(ttml.utf8))
        XCTAssertEqual(parsed?.lines.first?.text, "hello world")
        XCTAssertEqual(
            parsed?.lines.first?.words?.map(\.text).joined(),
            parsed?.lines.first?.text)
        XCTAssertTrue(parsed?.lines.allSatisfy { $0.time.isFinite } ?? false)
    }

    func testLRCAndYRCTimesPastAnHourAreDropped() {
        let lrc = LyricsParser.parseLRC(
            "[00:01.00]first\n[61:00.00]late\n[00:02.00]second")
        XCTAssertEqual(lrc.map(\.text), ["first", "second"])
        let yrc = LyricsParser.parseYRC(
            "[1000,2000](1000,500,0)first\n[3660000,2000](3660000,500,0)late")
        XCTAssertEqual(yrc.map(\.text), ["first"])
    }
}
