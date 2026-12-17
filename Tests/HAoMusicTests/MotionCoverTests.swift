import Foundation
import XCTest

@testable import HAoMusic

/// Motion-cover matching and playlist parsing, plus the Kugou SMS
/// credential mapping. Pure functions only: no network, no Chinese
/// copy asserted (the CI test host runs in English).
final class MotionCoverTests: XCTestCase {

    // MARK: - Matching

    func testNormalizedDropsPunctuationAndCase() {
        XCTAssertEqual(MotionCoverMatch.normalized("Midnights (3am Edition)"),
                       "midnights3amedition")
        XCTAssertEqual(MotionCoverMatch.normalized("稻香 - Single"), "稻香single")
    }

    func testSameAlbumIgnoresSingleSuffix() {
        XCTAssertTrue(MotionCoverMatch.sameAlbum("稻香 - Single", "稻香"))
        XCTAssertTrue(MotionCoverMatch.sameAlbum("叶惠美", "叶惠美"))
        XCTAssertFalse(MotionCoverMatch.sameAlbum("叶惠美", "八度空间"))
        XCTAssertFalse(MotionCoverMatch.sameAlbum("", ""))
    }

    func testSameTitleIgnoresBracketSuffix() {
        XCTAssertTrue(MotionCoverMatch.sameTitle("晴天 (Live)", "晴天"))
        XCTAssertTrue(MotionCoverMatch.sameTitle("晴天", "晴天（伴奏）"))
        XCTAssertFalse(MotionCoverMatch.sameTitle("晴天", "阴天"))
    }

    func testArtistsOverlap() {
        XCTAssertTrue(MotionCoverMatch.artistsOverlap(["周杰伦"], ["周杰伦"]))
        XCTAssertTrue(MotionCoverMatch.artistsOverlap(["周杰伦 / 蔡依林"], ["蔡依林"]))
        XCTAssertFalse(MotionCoverMatch.artistsOverlap(["周杰伦"], ["林俊杰"]))
        XCTAssertFalse(MotionCoverMatch.artistsOverlap([], ["林俊杰"]))
    }

    func testAcceptsRequiresAlbumSongArtistAndDuration() {
        let album = MotionCoverPage.Album(
            id: "1", title: "叶惠美", artists: ["周杰伦"],
            tracks: [MotionCoverPage.AlbumTrack(
                title: "晴天", artist: "周杰伦", duration: 269)],
            tallVideo: nil, squareVideo: nil)
        XCTAssertTrue(MotionCoverMatch.accepts(
            album: album, songTitle: "晴天", artists: ["周杰伦"],
            albumTitle: "叶惠美", duration: 270))
        XCTAssertFalse(MotionCoverMatch.accepts(
            album: album, songTitle: "晴天", artists: ["周杰伦"],
            albumTitle: "叶惠美", duration: 200))
        XCTAssertFalse(MotionCoverMatch.accepts(
            album: album, songTitle: "以父之名", artists: ["周杰伦"],
            albumTitle: "叶惠美", duration: 0))
        XCTAssertFalse(MotionCoverMatch.accepts(
            album: album, songTitle: "晴天", artists: ["林俊杰"],
            albumTitle: "叶惠美", duration: 0))
    }

    // MARK: - Page parsing

    private func pageHTML(sections: String) -> String {
        "<html><script id=\"serialized-server-data\">"
            + "[{\"data\":{\"sections\":[\(sections)]}}]"
            + "</script></html>"
    }

    func testSearchParsing() {
        let html = pageHTML(sections: """
        {"id":"search-results - albums","items":[
          {"title":"叶惠美","subtitleLinks":[{"title":"周杰伦"}],
           "contentDescriptor":{"kind":"album",
             "identifiers":{"storeAdamID":"123"},
             "url":"https://music.apple.com/cn/album/x/123"}},
          {"title":"晴天","subtitleLinks":[{"title":"周杰伦"}],
           "contentDescriptor":{"kind":"song",
             "identifiers":{"storeAdamID":"456"},
             "url":"https://music.apple.com/cn/album/x/123?i=456"}},
          {"title":"无歌手行","subtitleLinks":[],
           "contentDescriptor":{"kind":"album",
             "identifiers":{"storeAdamID":"789"},"url":""}}
        ]}
        """)
        let hits = MotionCoverPage.search(html)
        XCTAssertEqual(hits?.albums.map(\.id), ["123"])
        XCTAssertEqual(hits?.songs.map(\.albumID), ["123"])
        XCTAssertNil(MotionCoverPage.search("<html>no data</html>"))
    }

    func testAlbumParsingReadsMotionVideo() {
        let html = pageHTML(sections: """
        {"id":"album-detail-header - 1","items":[
          {"title":"叶惠美","subtitleLinks":[{"title":"周杰伦"}],
           "contentDescriptor":{"kind":"album",
             "identifiers":{"storeAdamID":"123"},"url":""},
           "tallVideoArtwork":{"dictionary":{"motionDetailTall":
             {"video":"https://example.com/tall.m3u8"}}},
           "videoArtwork":{"dictionary":{"motionDetailSquare":
             {"video":"https://example.com/square.m3u8"}}}}
        ]},
        {"id":"track-list - 1","items":[
          {"title":"晴天","artistName":"周杰伦","duration":269000}
        ]}
        """)
        let album = MotionCoverPage.album(html)
        XCTAssertEqual(album?.id, "123")
        XCTAssertEqual(album?.tracks.first?.duration, 269)
        XCTAssertEqual(album?.tallVideo?.absoluteString,
                       "https://example.com/tall.m3u8")
        XCTAssertEqual(album?.squareVideo?.absoluteString,
                       "https://example.com/square.m3u8")
    }

    // MARK: - Playlist parsing

    func testVariantPicksSharpestSDRWithinLimits() {
        let master = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=540x720,CODECS="avc1.64001f",VIDEO-RANGE=SDR
        small.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1080x1440,CODECS="hvc1.2.4",VIDEO-RANGE=SDR
        big.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=9000000,RESOLUTION=1080x1440,CODECS="hvc1.2.4",VIDEO-RANGE=PQ
        hdr.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=2160x2880,CODECS="hvc1.2.4",VIDEO-RANGE=SDR
        huge.m3u8
        """
        let base = URL(string: "https://example.com/master.m3u8")!
        XCTAssertEqual(
            MotionCoverPlaylist.variant(in: master, at: base)?.absoluteString,
            "https://example.com/big.m3u8")
    }

    func testMediaFileRequiresContiguousSingleFile() {
        let base = URL(string: "https://example.com/variant.m3u8")!
        let good = """
        #EXTM3U
        #EXT-X-MAP:URI="movie.mp4",BYTERANGE="100@0"
        #EXT-X-BYTERANGE:200@100
        movie.mp4
        #EXT-X-BYTERANGE:50@300
        movie.mp4
        """
        let media = MotionCoverPlaylist.mediaFile(in: good, at: base)
        XCTAssertEqual(media?.length, 350)
        XCTAssertEqual(media?.url.absoluteString, "https://example.com/movie.mp4")

        let gapped = good.replacingOccurrences(of: "50@300", with: "50@400")
        XCTAssertNil(MotionCoverPlaylist.mediaFile(in: gapped, at: base))
    }

    func testStorefrontCode() {
        XCTAssertEqual(
            MotionCoverStore.storefrontCode(
                in: URL(string: "https://music.apple.com/us/search")),
            "us")
        XCTAssertNil(MotionCoverStore.storefrontCode(
            in: URL(string: "https://music.apple.com/search")))
        XCTAssertNil(MotionCoverStore.storefrontCode(in: nil))
    }

    // MARK: - Kugou SMS

    func testMaskedMobile() {
        XCTAssertEqual(KugouMusicAPI.maskedMobile("13800138000"), "13*****0")
        XCTAssertEqual(KugouMusicAPI.maskedMobile("123"), "123")
    }

    func testSMSCredentialsMapping() throws {
        let json: [String: Any] = [
            "status": 1,
            "data": [
                "userid": 12345,
                "token": "token-value",
                "nickname": "nick",
                "vip_type": 2,
            ],
        ]
        let credentials = try KugouMusicAPI.smsCredentials(
            from: json, tempKey: "0123456789abcdef",
            base: ["KUGOU_API_GUID": "guid"])
        XCTAssertEqual(credentials["userid"], "12345")
        XCTAssertEqual(credentials["token"], "token-value")
        XCTAssertEqual(credentials["nickname"], "nick")
        XCTAssertEqual(credentials["KUGOU_API_GUID"], "guid")
    }

    func testSMSCredentialsRejectsFailureAndPartial() {
        XCTAssertThrowsError(try KugouMusicAPI.smsCredentials(
            from: ["status": 0, "error_code": 34175],
            tempKey: "0123456789abcdef", base: [:]))
        XCTAssertThrowsError(try KugouMusicAPI.smsCredentials(
            from: ["status": 1, "data": ["userid": 1]],
            tempKey: "0123456789abcdef", base: [:]))
    }

    // MARK: - Widget snapshot channel

    @MainActor
    func testWidgetSnapshotRoundTripAndEquality() throws {
        let snapshot = WidgetBridge.Snapshot(
            title: "Toosie Slide", artist: "Drake", album: "Dark Lane",
            isPlaying: true, artwork: Data([0xFF, 0xD8, 0xFF]),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(
            WidgetBridge.Snapshot.self, from: data)
        XCTAssertEqual(decoded, snapshot)
        XCTAssertEqual(decoded.title, "Toosie Slide")
        XCTAssertTrue(decoded.isPlaying)
        // Equality ignores updatedAt so republishing the same
        // state does not rewrite or reload.
        var later = snapshot
        later.updatedAt = Date(timeIntervalSince1970: 1_700_000_600)
        XCTAssertEqual(later, snapshot)
        var paused = snapshot
        paused.isPlaying = false
        XCTAssertNotEqual(paused, snapshot)
    }

    @MainActor
    func testWidgetChannelConstants() {
        XCTAssertEqual(WidgetBridge.appGroupID, "group.com.haostudio.music")
        XCTAssertEqual(WidgetBridge.snapshotKey, "widget.nowPlaying.v2")
        XCTAssertEqual(WidgetBridge.widgetKind, "HAoNowPlayingWidget")
        let status = WidgetBridge.probe()
        XCTAssertEqual(status.isChannelOpen,
                       status.containerAvailable && status.suiteAvailable)
    }

    func testMotionAspectRoute() {
        // Tall 3:4 fills the lock-screen variant as-is.
        XCTAssertEqual(MotionCoverAspect.route(width: 720, height: 960), .tall)
        XCTAssertEqual(MotionCoverAspect.route(width: 1080, height: 1440), .tall)
        // Square and wide cuts are cropped to 3:4.
        XCTAssertEqual(MotionCoverAspect.route(width: 720, height: 720),
                       .cropToTall)
        XCTAssertEqual(MotionCoverAspect.route(width: 1280, height: 720),
                       .cropToTall)
        XCTAssertEqual(MotionCoverAspect.route(width: 0, height: 0),
                       .cropToTall)
        XCTAssertTrue(MotionCoverAspect.isSquare(width: 720, height: 720))
        XCTAssertFalse(MotionCoverAspect.isSquare(width: 720, height: 960))
    }
}
