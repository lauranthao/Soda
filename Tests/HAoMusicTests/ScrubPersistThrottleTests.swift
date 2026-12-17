import Foundation
import XCTest

@testable import HAoMusic

/// R4 scrub persist throttling tests (Phase 8 B leg).
///
/// Xcode-only: `PlayerService` imports AVFoundation, Combine and UIKit,
/// none of which exists in the Linux Swift toolchain, so these tests
/// cannot compile on Linux. Run them with `xcodebuild test` (see the
/// Bitrise plan in the coordinator's report). No audio is ever played
/// here: the tests only drive the real `seek(to:)` on the real
/// `PlayerService.shared` (engine seek on a possibly empty item is a
/// no-op) and the real `PlaybackStateStorage` against temp files.
///
/// Isolation: every seek test records the player's progress and
/// `isScrubbing` first and restores both afterwards; the count
/// assertions are synchronous on `@MainActor`, so the 0.2 s time
/// observer (main queue, and it only persists after a 20 s checkpoint
/// gap anyway) cannot interleave between the before/after reads.
/// The counting payload's `encodeCount` is reset at the start of each
/// storage test; `PlaybackStateStorage.flush()` is synchronous, so no
/// test waits on the 150 ms coalescing timer.
@MainActor
final class ScrubPersistThrottleTests: XCTestCase {

    // MARK: - seek(to:) skips persistState while scrubbing

    func testScrubSeekDoesNotPersist() {
        let player = PlayerService.shared
        let originalProgress = player.progress
        let before = player.persistStateCallCount
        player.isScrubbing = true
        defer {
            player.isScrubbing = false
            player.seek(to: originalProgress)
        }

        player.seek(to: 30)

        XCTAssertEqual(player.persistStateCallCount, before,
                       "a seek issued while scrubbing must not call persistState — a continuous scrub would otherwise enqueue a full session encode per tick (R4)")
        XCTAssertEqual(player.progress, 30,
                       "skipping the write must not skip the seek itself — progress, engine and lock screen still move")
    }

    func testExplicitSeekPersistsOnce() {
        let player = PlayerService.shared
        let originalProgress = player.progress
        let before = player.persistStateCallCount
        defer { player.seek(to: originalProgress) }

        player.seek(to: 40)

        XCTAssertEqual(player.persistStateCallCount, before + 1,
                       "an explicit seek (not scrubbing) must persist exactly once — the final position must reach disk (R4)")
    }

    func testDragEndSeekPersistsAfterScrubFlagClears() {
        // Pins the UI contract: both scrub UIs clear `isScrubbing`
        // BEFORE calling seek on drag end, so the drag-end seek is an
        // explicit seek and persists. If a UI ever seeks while the flag
        // is still set, testScrubSeekDoesNotPersist covers that case.
        let player = PlayerService.shared
        let originalProgress = player.progress
        let before = player.persistStateCallCount
        defer { player.seek(to: originalProgress) }

        player.isScrubbing = true
        player.isScrubbing = false
        player.seek(to: 50)

        XCTAssertEqual(player.persistStateCallCount, before + 1,
                       "the drag-end seek (flag already cleared) must persist — otherwise the final scrub position is only saved at the next 20 s checkpoint or pause (R4)")
    }

    // MARK: - PlaybackStateStorage 150 ms coalescing

    /// A payload whose `encode(to:)` counts invocations. Encoding runs
    /// inside `writePending`, once per disk write, so the count is the
    /// disk-write count for the test's URL — not the save-call count.
    private struct CountingPayload: Encodable {
        nonisolated(unsafe) static var encodeCount = 0
        let value: Int

        func encode(to encoder: Encoder) throws {
            Self.encodeCount += 1
            var container = encoder.singleValueContainer()
            try container.encode(value)
        }
    }

    /// A fresh temp file per test, removed afterwards.
    private func fileURL() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScrubPersistThrottleTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("state.json")
    }

    func testBurstOfSavesCoalescesToOneWrite() {
        CountingPayload.encodeCount = 0
        let url = fileURL()
        for value in 1...20 {
            PlaybackStateStorage.save(CountingPayload(value: value), to: url)
        }
        PlaybackStateStorage.flush()

        XCTAssertEqual(CountingPayload.encodeCount, 1,
                       "20 saves inside one 150 ms window must cost exactly 1 disk write — later saves only replace the pending snapshot (R4)")
        let data = try? Data(contentsOf: url)
        let decoded = data.flatMap { try? JSONDecoder().decode(Int.self, from: $0) }
        XCTAssertEqual(decoded, 20,
                       "the single coalesced write must carry the LATEST snapshot, not the first")
    }

    func testSeparateFlushCyclesWriteOnceEach() {
        CountingPayload.encodeCount = 0
        let url = fileURL()
        for value in 1...5 {
            PlaybackStateStorage.save(CountingPayload(value: value), to: url)
            PlaybackStateStorage.flush()
        }

        XCTAssertEqual(CountingPayload.encodeCount, 5,
                       "5 saves in 5 separate flush cycles must cost 5 writes — coalescing merges only within one window, never across flushes (R4)")
        let data = try? Data(contentsOf: url)
        let decoded = data.flatMap { try? JSONDecoder().decode(Int.self, from: $0) }
        XCTAssertEqual(decoded, 5,
                       "the last cycle's snapshot must be the one on disk")
    }
}
