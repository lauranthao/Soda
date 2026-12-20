import XCTest
@testable import HAoMusic

final class SodaTests: XCTestCase {
    func testSongDurationText() {
        let song = Song(name: "a", artist: "b", durationMS: 185000, platform: .local, handle: "1")
        XCTAssertEqual(song.durationText, "3:05")
    }
    func testSongDecodesMissingFields() throws {
        let data = Data(#"{"name":"a","artist":"b","platform":"local","handle":"1"}"#.utf8)
        let song = try JSONDecoder().decode(Song.self, from: data)
        XCTAssertEqual(song.album, "")
        XCTAssertEqual(song.durationMS, 0)
    }
    func testLocalFileUsesFileNameOnly() {
        let song = Song(name: "a", artist: "b", platform: .local, handle: "1", localFile: "/etc/passwd")
        XCTAssertEqual(song.localFileURL?.lastPathComponent, "passwd")
        XCTAssertFalse(song.localFileURL?.path.hasPrefix("/etc") ?? true)
    }
    func testQualityNames() {
        XCTAssertEqual(Quality.allCases.count, 5)
        XCTAssertEqual(Quality.master.name, "母带")
    }
}

final class NativeSourceConfigTests: XCTestCase {
    func testDefaultEndpointsAllAllowlisted() {
        for (key, value) in NativeSourceConfig.defaults.endpoints {
            XCTAssertTrue(NativeSourceConfig.isAllowedEndpoint(value), key)
        }
        XCTAssertEqual(NativeSourceConfig.defaults.clamped.endpoints,
                       NativeSourceConfig.defaults.endpoints)
    }
    func testUnknownHostFallsBackToDefault() {
        var config = NativeSourceConfig.defaults
        config.endpoints["wySearch"] = "https://evil.example.com/api"
        XCTAssertEqual(config.clamped.endpoints["wySearch"],
                       NativeSourceConfig.defaults.endpoints["wySearch"])
    }
    func testHttpUserinfoAndPortRejected() {
        XCTAssertFalse(NativeSourceConfig.isAllowedEndpoint("http://music.163.com/api"))
        XCTAssertFalse(NativeSourceConfig.isAllowedEndpoint("https://user@music.163.com/api"))
        XCTAssertFalse(NativeSourceConfig.isAllowedEndpoint("https://music.163.com:8443/api"))
        XCTAssertFalse(NativeSourceConfig.isAllowedEndpoint("https://127.0.0.1/api"))
        XCTAssertTrue(NativeSourceConfig.isAllowedEndpoint("https://music.163.com/api"))
    }
    func testCredentialHeadersStripped() {
        var config = NativeSourceConfig.defaults
        config.headers["wy"] = ["Referer": "https://music.163.com/",
                                "Authorization": "Bearer x", "Cookie": "a=b"]
        let clamped = config.clamped
        XCTAssertNil(clamped.headers["wy"]?["Authorization"])
        XCTAssertNil(clamped.headers["wy"]?["Cookie"])
        XCTAssertNotNil(clamped.headers["wy"]?["Referer"])
    }
    func testUnknownMirrorAndParserHostDropped() {
        var config = NativeSourceConfig.defaults
        config.lists["configMirrors"] = ["https://evil.example.com/c.json",
                                         "https://raw.githubusercontent.com/a/b.json"]
        config.lists["parserHosts"] = ["evil.example.com", "music.haitangw.cc"]
        let clamped = config.clamped
        XCTAssertEqual(clamped.lists["configMirrors"],
                       ["https://raw.githubusercontent.com/a/b.json"])
        XCTAssertEqual(clamped.lists["parserHosts"], ["music.haitangw.cc"])
    }
    func testVersionNeverRollsBack() {
        NativeSourceConfig.resetToDefaults()
        var newer = NativeSourceConfig.defaults
        newer.version = NativeSourceConfig.defaults.version + 5
        newer.save()
        XCTAssertEqual(NativeSourceConfig.current.version, newer.version)
        var older = NativeSourceConfig.defaults
        older.version = NativeSourceConfig.defaults.version
        older.save()
        XCTAssertEqual(NativeSourceConfig.current.version, newer.version)
        NativeSourceConfig.resetToDefaults()
        XCTAssertEqual(NativeSourceConfig.current.version,
                       NativeSourceConfig.defaults.version)
    }
}

final class LineConfigSignatureTests: XCTestCase {
    // Fixture signed with the publisher key; the signature is
    // public data, the private key is not in the repository.
    private let payload = "eyJjb2RlIjoyMDAsImNvbmZpZyI6eyJ2ZXJzaW9uIjo4fSwib2siOnRydWUsInNvdXJjZXMiOlsid3kiXX0="
    private let signature = "ZBEN577qTM6eqnXiMpm9AVr/avcqCVUZctB0TbHT710uoUNjkxDg0nMI3Hqh/G1wENUefJMP/IteTMwU/gi1CA=="

    private func envelope(payload: String, signature: String,
                          keyID: String = LineConfigSignature.keyID)
        -> [String: Any] {
        ["alg": "Ed25519", "keyID": keyID,
         "payload": payload, "signature": signature]
    }

    func testSignedPayloadAccepted() {
        let document = LineConfigSignature.verifiedDocument(
            from: envelope(payload: payload, signature: signature))
        XCTAssertNotNil(document)
        XCTAssertEqual((document?["config"] as? [String: Any])?["version"]
                       as? NSNumber, 8)
    }
    func testOneByteTamperRejected() {
        var bytes = Data(base64Encoded: payload)!
        bytes[10] ^= 1
        let tampered = bytes.base64EncodedString()
        XCTAssertNil(LineConfigSignature.verifiedDocument(
            from: envelope(payload: tampered, signature: signature)))
    }
    func testUnsignedAndWrongKeyRejected() {
        XCTAssertNil(LineConfigSignature.verifiedDocument(
            from: ["code": 200, "ok": true, "sources": ["wy"],
                   "config": ["version": 8]]))
        XCTAssertNil(LineConfigSignature.verifiedDocument(
            from: envelope(payload: payload, signature: signature,
                           keyID: "0000000000000000")))
        XCTAssertFalse(LineConfigSignature.verify(
            payload: Data(payload.utf8), signatureBase64: "AAAA"))
    }
}

final class ATSUpgradeTests: XCTestCase {
    func testHttpUpgradedToHttps() {
        let url = URL(string: "http://music.example.com/a.mp3?x=1")!
        XCTAssertEqual(url.httpsUpgraded.absoluteString,
                       "https://music.example.com/a.mp3?x=1")
        XCTAssertTrue(url.httpsUpgraded.isLoadableNetworkURL)
    }
    func testHttpsAndFileUnchanged() {
        let https = URL(string: "https://music.example.com/a.mp3")!
        XCTAssertEqual(https.httpsUpgraded, https)
        let file = URL(fileURLWithPath: "/tmp/a.mp3")
        XCTAssertEqual(file.httpsUpgraded, file)
        XCTAssertFalse(file.isLoadableNetworkURL)
    }
}

final class DiagnosticsSanitizerTests: XCTestCase {
    func testSanitizerStripsURLsAndTokens() {
        let raw = "播放失败 https://cdn.example.com/a.mp3?token=abcdef0123456789abcdef0123456789 超时"
        let clean = SodaDiagnostics.sanitized(raw)
        XCTAssertFalse(clean.contains("https://"))
        XCTAssertFalse(clean.contains("token="))
        XCTAssertFalse(clean.contains("abcdef0123456789"))
        XCTAssertTrue(clean.contains("播放失败"))
    }
    func testSanitizerKeepsPlainMessage() {
        XCTAssertEqual(SodaDiagnostics.sanitized("线路超时"), "线路超时")
    }
}

final class LyricsPresentationTests: XCTestCase {
    func testSixStylesMapToSixLayouts() {
        let mapped = PlayerStyle.allCases.map(\.lyricsPresentation)
        XCTAssertEqual(mapped.count, 6)
        XCTAssertEqual(Set(mapped.map(\.rawValue)).count, 6)
        XCTAssertEqual(PlayerStyle.fullscreen.lyricsPresentation, .karaoke)
    }
    func testEstimatedLRCWordsAreNotKaraokeTiming() {
        let lyrics = SodaLyricsParser.parse(lrc: "[00:01.00]你好世界", yrc: "", translation: "")
        XCTAssertEqual(lyrics.lines.first?.hasWordTiming, false)
    }
    func testYRCWordsAreRealTiming() {
        let yrc = "[1000,2000](1000,1000,0)你好(2000,1000,0)世界"
        let lyrics = SodaLyricsParser.parse(lrc: "", yrc: yrc, translation: "")
        XCTAssertEqual(lyrics.lines.first?.hasWordTiming, true)
        XCTAssertEqual(lyrics.lines.first?.words?.count, 2)
    }
}

final class LyricsUI21Tests: XCTestCase {
    func testSixLayoutsStructurallyDistinct() {
        let styles = LyricsPresentationStyle.allCases
        XCTAssertEqual(Set(styles.map(\.layoutKind)).count, 6)
        XCTAssertEqual(styles.filter(\.showsTimelineRail), [.turntable])
        XCTAssertEqual(styles.filter(\.showsTrackNumber), [.vinyl])
        XCTAssertEqual(styles.filter(\.showsGlassCard), [.glass])
        XCTAssertEqual(styles.filter(\.showsAccentBar), [.classic])
        XCTAssertEqual(styles.filter(\.showsTimeMark), [.poster])
        XCTAssertEqual(styles.filter(\.showsProgressBar), [.karaoke])
    }
    func testLRCSyncAndReset() {
        let lyrics = SodaLyricsParser.parse(
            lrc: "[00:01.00]第一句\n[00:05.00]第二句", yrc: "", translation: "")
        XCTAssertEqual(lyrics.activeIndex(at: 0), nil)
        XCTAssertEqual(lyrics.activeIndex(at: 2), 0)
        XCTAssertEqual(lyrics.activeIndex(at: 6), 1)
        XCTAssertTrue(SodaLyrics().isEmpty)
        XCTAssertNil(SodaLyrics().activeIndex(at: 10))
    }
    func testInterludeAndInstrumental() {
        let lyrics = SodaLyricsParser.parse(
            lrc: "[00:10.00]开始", yrc: "", translation: "")
        XCTAssertEqual(lyrics.interludeBefore(lineAt: 0)?.isPrelude, true)
        let inst = SodaLyricsParser.parse(
            lrc: "[00:01.00]纯音乐，请欣赏", yrc: "", translation: "")
        XCTAssertTrue(inst.isInstrumental)
    }
    func testTranslationAndRomajiPairing() {
        let lyrics = SodaLyricsParser.parse(
            lrc: "[00:01.00]hello", yrc: "",
            translation: "[00:01.20]你好", romaji: "[00:01.10]haro")
        XCTAssertEqual(lyrics.lines.first?.translation, "你好")
        XCTAssertEqual(lyrics.lines.first?.romaji, "haro")
    }
    func testLongAndEmptyLines() {
        let long = String(repeating: "长", count: 200)
        let lyrics = SodaLyricsParser.parse(
            lrc: "[00:01.00]\(long)\n[00:03.00]\n[00:05.00]尾", yrc: "", translation: "")
        XCTAssertEqual(lyrics.lines.first?.text.count, 200)
        XCTAssertTrue(lyrics.lines.allSatisfy { !$0.text.isEmpty })
    }
    func testDynamicTypeStacksWithAppScale() {
        let base = LyricsView.lyricFontSize(containerWidth: 390, appScale: 1, dynamicFactor: 1)
        let bigger = LyricsView.lyricFontSize(containerWidth: 390, appScale: 1, dynamicFactor: 1.5)
        let appBigger = LyricsView.lyricFontSize(containerWidth: 390, appScale: 1.6, dynamicFactor: 1)
        XCTAssertGreaterThan(bigger, base)
        XCTAssertGreaterThan(appBigger, base)
        XCTAssertLessThanOrEqual(
            LyricsView.lyricFontSize(containerWidth: 390, appScale: 1.6, dynamicFactor: 3), 96)
    }
    func testContainerWidthLayout() {
        XCTAssertLessThan(SodaLayout.heroSide(forContainerWidth: 320), 320)
        XCTAssertEqual(SodaLayout.heroSide(forContainerWidth: 1024), 340)
        XCTAssertLessThan(SodaLayout.posterWidth(forContainerWidth: 320), 300)
        XCTAssertEqual(SodaLayout.posterWidth(forContainerWidth: 1024), 300)
        XCTAssertGreaterThan(SodaLayout.inset(forContainerWidth: 1024),
                             SodaLayout.inset(forContainerWidth: 320))
    }
}
