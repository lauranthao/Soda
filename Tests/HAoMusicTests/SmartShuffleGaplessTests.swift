import Foundation
import XCTest

@testable import HAoMusic

/// Smart-shuffle insert rules and same-album gapless eligibility.
/// Assertions stay on ids and booleans, never on localized text.
final class SmartShuffleGaplessTests: XCTestCase {

    private func makeTrack(id: Int, albumID: Int = 10, albumName: String = "Album",
                           artist: String = "Artist", trackNo: Int = 0) -> Track {
        let json = """
        {"id":\(id),"name":"Song \(id)",
         "ar":[{"id":1,"name":"\(artist)"}],
         "al":{"id":\(albumID),"name":"\(albumName)"},
         "dt":180000,"no":\(trackNo)}
        """
        return try! JSONDecoder().decode(Track.self, from: Data(json.utf8))
    }

    // MARK: - Smart shuffle

    func testInsertDueAfterThreeQueueSongs() {
        XCTAssertFalse(SmartShufflePlanner.insertDue(queueSongsSinceInsert: 0, hasUpcomingQueueSong: true))
        XCTAssertFalse(SmartShufflePlanner.insertDue(queueSongsSinceInsert: 2, hasUpcomingQueueSong: true))
        XCTAssertTrue(SmartShufflePlanner.insertDue(queueSongsSinceInsert: 3, hasUpcomingQueueSong: true))
        // A finished queue is similar-autoplay's job, not smart shuffle's.
        XCTAssertFalse(SmartShufflePlanner.insertDue(queueSongsSinceInsert: 3, hasUpcomingQueueSong: false))
    }

    func testPickSkipsSeedKnownAndBlocked() {
        let seed = makeTrack(id: 1)
        let known = makeTrack(id: 2)
        let blocked = makeTrack(id: 3)
        let usable = makeTrack(id: 4)
        let later = makeTrack(id: 5)
        let pick = SmartShufflePlanner.pick(
            candidates: [seed, known, blocked, usable, later],
            seedID: 1, knownIDs: [1, 2, 9],
            isBlocked: { $0.id == 3 })
        XCTAssertEqual(pick?.id, 4, "first usable candidate wins, order preserved")
    }

    func testPickReturnsNilWhenNothingUsable() {
        let pick = SmartShufflePlanner.pick(
            candidates: [makeTrack(id: 1), makeTrack(id: 2)],
            seedID: 1, knownIDs: [2],
            isBlocked: { _ in false })
        XCTAssertNil(pick)
    }

    // MARK: - Same-album adjacency

    func testSameAlbumConsecutiveTrackNumbers() {
        let first = makeTrack(id: 1, trackNo: 1)
        let second = makeTrack(id: 2, trackNo: 2)
        let fourth = makeTrack(id: 4, trackNo: 4)
        XCTAssertTrue(AlbumGaplessPlanner.isSameAlbumAdjacent(first, second))
        XCTAssertFalse(AlbumGaplessPlanner.isSameAlbumAdjacent(second, fourth),
                       "track 2 to track 4 is not an album seam")
        XCTAssertFalse(AlbumGaplessPlanner.isSameAlbumAdjacent(second, first),
                       "backwards is not adjacent")
    }

    func testDifferentAlbumNeverMatches() {
        let first = makeTrack(id: 1, albumID: 10, trackNo: 1)
        let other = makeTrack(id: 2, albumID: 11, trackNo: 2)
        XCTAssertFalse(AlbumGaplessPlanner.isSameAlbumAdjacent(first, other))
    }

    func testAlbumNameFallbackNeedsSharedArtist() {
        // No album id (QQ search tracks, local imports): name plus a
        // shared artist decides, a same-named album by someone else
        // does not match.
        let first = makeTrack(id: 1, albumID: 0, albumName: "Greatest", artist: "Artist A")
        let second = makeTrack(id: 2, albumID: 0, albumName: "greatest", artist: "Artist A")
        let stranger = makeTrack(id: 3, albumID: 0, albumName: "Greatest", artist: "Artist B")
        XCTAssertTrue(AlbumGaplessPlanner.isSameAlbumAdjacent(first, second))
        XCTAssertFalse(AlbumGaplessPlanner.isSameAlbumAdjacent(first, stranger))
    }

    func testEmptyAlbumNameNeverMatches() {
        let first = makeTrack(id: 1, albumID: 0, albumName: "")
        let second = makeTrack(id: 2, albumID: 0, albumName: "")
        XCTAssertFalse(AlbumGaplessPlanner.isSameAlbumAdjacent(first, second))
    }

    // MARK: - Gapless eligibility and AutoMix priority

    private func eligible(autoMix: Bool = false, shuffle: Bool = false,
                          gapless: Bool = true, repeatOne: Bool = false,
                          playNext: Bool = false, fm: Bool = false,
                          offline: Bool = false, roam: Bool = false,
                          heartbeat: Bool = false) -> Bool {
        AlbumGaplessPlanner.isEligible(
            current: makeTrack(id: 1, trackNo: 1),
            next: makeTrack(id: 2, trackNo: 2),
            gaplessEnabled: gapless, autoMixEnabled: autoMix,
            shuffleEnabled: shuffle, repeatOne: repeatOne,
            hasPlayNext: playNext, isFM: fm, usesOfflineQueue: offline,
            isLikedRoam: roam, isHeartbeat: heartbeat)
    }

    func testGaplessEligibleForPlainAlbumStep() {
        XCTAssertTrue(eligible())
    }

    func testAutoMixWinsTheSeam() {
        XCTAssertFalse(eligible(autoMix: true),
                       "AutoMix on: gapless never arms for the same pair")
    }

    func testGaplessStandsDownInOtherModes() {
        XCTAssertFalse(eligible(gapless: false), "switch off")
        XCTAssertFalse(eligible(shuffle: true), "shuffle")
        XCTAssertFalse(eligible(repeatOne: true), "repeat one")
        XCTAssertFalse(eligible(playNext: true), "play-next queued")
        XCTAssertFalse(eligible(fm: true), "FM")
        XCTAssertFalse(eligible(offline: true), "offline queue")
        XCTAssertFalse(eligible(roam: true), "liked roam")
        XCTAssertFalse(eligible(heartbeat: true), "heartbeat")
    }
}
