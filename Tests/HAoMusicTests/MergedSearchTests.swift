import Foundation
import XCTest

@testable import HAoMusic

/// Merged search (0.3.0 follow-up leg): pure merge rules — provider
/// priority, title+artist dedup, arrival-order independence.
/// No singleton, no network, no audio.
final class MergedSearchTests: XCTestCase {

    private func neteaseTrack(id: Int, name: String, artist: String) -> Track {
        let song = ProviderSong(id: id, name: name, artists: artist, album: "Album",
                                coverURL: nil, duration: 180, source: .netease)
        return Track(id: id, song: song,
                     artists: [ArtistRef(id: 0, name: artist)],
                     album: AlbumRef(id: 0, name: "Album", picUrl: nil))
    }

    private func qqTrack(name: String, artist: String) -> Track {
        let song = ProviderSong(id: 0, name: name, artists: artist, album: "Album",
                                coverURL: nil, duration: 180, source: .qq, qqMid: "mid-\(name)-\(artist)")
        return Track(qqSong: song)
    }

    private func kugouTrack(name: String, artist: String) -> Track {
        let song = ProviderSong(id: 0, name: name, artists: artist, album: "Album",
                                coverURL: nil, duration: 180, source: .kugou, kugouHash: "hash-\(name)-\(artist)")
        return Track(kugouSong: song)
    }

    private func qishuiTrack(name: String, artist: String) -> Track {
        let song = ProviderSong(id: 0, name: name, artists: artist, album: "Album",
                                coverURL: nil, duration: 180, source: .qishui,
                                qishui: QishuiTrackReference(trackID: "qs-\(name)-\(artist)"))
        return Track(qishuiSong: song)
    }

    private func bodianTrack(name: String, artist: String) -> Track {
        let song = ProviderSong(id: 0, name: name, artists: artist, album: "Album",
                                coverURL: nil, duration: 180, source: .bodian,
                                bodian: BodianTrackReference(musicID: "bd-\(name)-\(artist)"))
        return Track(bodianSong: song)
    }

    func testProviderPriorityCoversAllFiveProvidersInOrder() {
        XCTAssertEqual(MergedSearch.providerPriority, [.netease, .qq, .kugou, .qishui, .bodian])
    }

    func testSameSongFromNetEaseAndQQKeepsNetEaseCopy() {
        let netease = neteaseTrack(id: 123456, name: "晴天", artist: "周杰伦")
        let qq = qqTrack(name: "晴天", artist: "周杰伦")
        let merged = MergedSearch.merge([.netease: [netease], .qq: [qq]])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].id, 123456)
    }

    func testQQCopyWinsOverKugouCopy() {
        let qq = qqTrack(name: "晴天", artist: "周杰伦")
        let kugou = kugouTrack(name: "晴天", artist: "周杰伦")
        let merged = MergedSearch.merge([.qq: [qq], .kugou: [kugou]])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].id, qq.id)
    }

    func testBatchesMergeInPriorityOrderRegardlessOfDictionaryOrder() {
        let netease = neteaseTrack(id: 1, name: "歌A", artist: "歌手A")
        let qq = qqTrack(name: "歌B", artist: "歌手B")
        let kugou = kugouTrack(name: "歌C", artist: "歌手C")
        let qishui = qishuiTrack(name: "歌D", artist: "歌手D")
        let bodian = bodianTrack(name: "歌E", artist: "歌手E")
        // Dictionary literal order is Bodian-first here on purpose:
        // the output order must come from the priority list, never
        // from insertion or arrival order.
        let merged = MergedSearch.merge([.bodian: [bodian], .qishui: [qishui], .kugou: [kugou],
                                         .qq: [qq], .netease: [netease]])
        XCTAssertEqual(merged.map(\.id), [1, qq.id, kugou.id, qishui.id, bodian.id])
    }

    func testSameTitleDifferentArtistBothKept() {
        let one = neteaseTrack(id: 1, name: "晴天", artist: "周杰伦")
        let other = qqTrack(name: "晴天", artist: "陈奕迅")
        let merged = MergedSearch.merge([.netease: [one], .qq: [other]])
        XCTAssertEqual(merged.count, 2)
    }

    func testSameArtistDifferentTitleBothKept() {
        let one = neteaseTrack(id: 1, name: "晴天", artist: "周杰伦")
        let other = qqTrack(name: "稻香", artist: "周杰伦")
        let merged = MergedSearch.merge([.netease: [one], .qq: [other]])
        XCTAssertEqual(merged.count, 2)
    }

    func testDedupIgnoresCaseAndSurroundingWhitespace() {
        let one = neteaseTrack(id: 1, name: "Hello", artist: "Adele")
        let other = qqTrack(name: "  hello  ", artist: " adele ")
        let merged = MergedSearch.merge([.netease: [one], .qq: [other]])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].id, 1)
    }

    func testDuplicateWithinOneProviderDeduped() {
        let first = neteaseTrack(id: 1, name: "晴天", artist: "周杰伦")
        let second = neteaseTrack(id: 2, name: "晴天", artist: "周杰伦")
        let merged = MergedSearch.merge([.netease: [first, second]])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].id, 1)
    }

    func testEmptyBatchesMergeToEmpty() {
        XCTAssertTrue(MergedSearch.merge([:]).isEmpty)
        XCTAssertTrue(MergedSearch.merge([.netease: [], .qq: []]).isEmpty)
    }

    func testMissingProvidersAreSkipped() {
        let qq = qqTrack(name: "晴天", artist: "周杰伦")
        let merged = MergedSearch.merge([.qq: [qq]])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].id, qq.id)
    }

    func testDedupKeyNormalization() {
        let base = neteaseTrack(id: 1, name: "Hello", artist: "Adele")
        let cased = neteaseTrack(id: 2, name: "HELLO", artist: "adele")
        let spaced = neteaseTrack(id: 3, name: "  Hello  ", artist: " Adele ")
        XCTAssertEqual(MergedSearch.dedupKey(for: base), MergedSearch.dedupKey(for: cased))
        XCTAssertEqual(MergedSearch.dedupKey(for: base), MergedSearch.dedupKey(for: spaced))
        let otherArtist = neteaseTrack(id: 4, name: "Hello", artist: "Lionel Richie")
        XCTAssertNotEqual(MergedSearch.dedupKey(for: base), MergedSearch.dedupKey(for: otherArtist))
    }

    func testLiveVersionSuffixIsNotDeduped() {
        // "晴天 (Live)" is a different recording from "晴天": the
        // suffix is deliberately NOT stripped, so both stay.
        let studio = neteaseTrack(id: 1, name: "晴天", artist: "周杰伦")
        let live = qqTrack(name: "晴天 (Live)", artist: "周杰伦")
        let merged = MergedSearch.merge([.netease: [studio], .qq: [live]])
        XCTAssertEqual(merged.count, 2)
    }
}
