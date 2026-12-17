import XCTest

@testable import HAoMusic

/// Phase 8 persistence-review tests: the queue-order rules `restoreState()`
/// depends on, pinned at the pure layer (`PlaybackQueuePlan.next` +
/// `PrefetchLimits.window`). `PlayerService.restoreState()` itself is
/// private and the player is an AVFoundation-backed singleton, so the
/// review evidence for the restore path lives in `PlaybackSessionTests`
/// (session codec, account gate, legacy shape, recents-survive-corrupt)
/// and here (play-next drains first, upcoming cap, FM list, prefetch
/// window).
///
/// Xcode-only (Bitrise): the test target links the app module, which the
/// Linux toolchain does not build. No production code was copied into a
/// harness.
final class PlaybackQueuePlanTests: XCTestCase {

    private func tracks(_ ids: Int...) -> [Track] {
        ids.map { HAoTestSupport.track(id: $0) }
    }

    private func longTrack(id: Int, seconds: Int) -> Track {
        Track(localID: id, name: "Long \(id)", artist: "Artist", album: "Album",
              durationMS: seconds * 1_000)
    }

    // MARK: - PlaybackQueuePlan.next: play-next drains first

    func testNext_InsertedDrainFirst() {
        let queue = tracks(1, 2, 3)
        let inserted = tracks(9, 8)
        let candidates = PlaybackQueuePlan.next(queue: queue, currentIndex: 0, inserted: inserted,
                                                fm: [], isFM: false, repeatAll: false)
        XCTAssertEqual(candidates.map(\.track.id), [9, 8, 2, 3],
                       "Inserted (play-next) tracks must come before the rest of the queue")
        XCTAssertEqual(candidates.map(\.origin),
                       [.inserted(0), .inserted(1), .queue(1), .queue(2)])
    }

    func testNext_LimitCapsTotalAcrossInsertedAndQueue() {
        let queue = tracks(1, 2, 3)
        let candidates = PlaybackQueuePlan.next(queue: queue, currentIndex: 0, inserted: tracks(9, 8),
                                                fm: [], isFM: false, repeatAll: false, limit: 3)
        XCTAssertEqual(candidates.map(\.track.id), [9, 8, 2],
                       "The limit bounds inserted + queue together, not each half")
    }

    func testNext_ZeroLimitReturnsEmpty() {
        let candidates = PlaybackQueuePlan.next(queue: tracks(1, 2), currentIndex: 0, inserted: tracks(9),
                                                fm: [], isFM: false, repeatAll: false, limit: 0)
        XCTAssertTrue(candidates.isEmpty)
    }

    // MARK: - PlaybackQueuePlan.next: repeat-all wraps, otherwise stops

    func testNext_RepeatAllWrapsToHead() {
        let queue = tracks(1, 2, 3)
        let candidates = PlaybackQueuePlan.next(queue: queue, currentIndex: 2, inserted: [],
                                                fm: [], isFM: false, repeatAll: true)
        XCTAssertEqual(candidates.map(\.track.id), [1, 2, 3],
                       "At the tail with repeat-all, the plan wraps to the head of the queue")
        XCTAssertEqual(candidates.map(\.origin), [.queue(0), .queue(1), .queue(2)])
    }

    func testNext_NoRepeatStopsAtTail() {
        let queue = tracks(1, 2, 3)
        let candidates = PlaybackQueuePlan.next(queue: queue, currentIndex: 2, inserted: [],
                                                fm: [], isFM: false, repeatAll: false)
        XCTAssertTrue(candidates.isEmpty, "At the tail without repeat-all there is nothing next")
    }

    func testNext_CurrentIndexMinusOneStartsAtHead() {
        let queue = tracks(1, 2)
        let candidates = PlaybackQueuePlan.next(queue: queue, currentIndex: -1, inserted: [],
                                                fm: [], isFM: false, repeatAll: false)
        XCTAssertEqual(candidates.map(\.track.id), [1, 2])
    }

    // MARK: - PlaybackQueuePlan.next: FM has its own list

    func testNext_FMReturnsOnlyFMList() {
        let queue = tracks(1, 2, 3)
        let fm = tracks(7, 6)
        let candidates = PlaybackQueuePlan.next(queue: queue, currentIndex: 0, inserted: tracks(9),
                                                fm: fm, isFM: true, repeatAll: true)
        XCTAssertEqual(candidates.map(\.track.id), [7, 6],
                       "In FM the plan is the FM upcoming list only — queue, play-next and repeat-all are ignored")
        XCTAssertEqual(candidates.map(\.origin), [.fm(0), .fm(1)])
    }

    // MARK: - PrefetchLimits.window: bounded prefetch ahead

    func testPrefetchWindow_CapsTrackCount() {
        // HAoTestSupport tracks are 180s each: 6 x 180s = 1080s fits the
        // 20-minute window, so only the 5-track cap bites.
        let candidates = tracks(1, 2, 3, 4, 5, 6)
        XCTAssertEqual(PrefetchLimits().window(candidates).map(\.id), [1, 2, 3, 4, 5])
    }

    func testPrefetchWindow_CapsTotalSeconds() {
        let candidates = [longTrack(id: 1, seconds: 700), longTrack(id: 2, seconds: 700)]
        XCTAssertEqual(PrefetchLimits().window(candidates).map(\.id), [1],
                       "700s + 700s exceeds the 20-minute window, so only the first track prefetches")
    }

    func testPrefetchWindow_StopsAtZeroDurationTrack() {
        let zero = Track(localID: 1, name: "Zero", artist: "Artist", album: "Album", durationMS: 0)
        let candidates = [zero, HAoTestSupport.track(id: 2)]
        XCTAssertTrue(PrefetchLimits().window(candidates).isEmpty,
                      "A track with no usable duration ends the window instead of being prefetched")
    }
}
