import Foundation
import XCTest

@testable import HAoMusic

/// Tests for the Phase 4 (0.3.0) local play-count store: counting,
/// persistence across "relaunch", and tolerant load of a missing /
/// corrupt / future-version file. No audio, no accounts, no network.
@MainActor
final class PlayCountStoreTests: XCTestCase {
    /// A fresh temp file per test, removed afterwards. A helper instead
    /// of setUp/tearDown: overriding those from a @MainActor class is
    /// a needless isolation question.
    private func fileURL() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PlayCountStoreTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("play-counts.json")
    }

    func testCountIsZeroForUnknownTrack() {
        let store = PlayCountStore(fileURL: fileURL())
        XCTAssertEqual(store.count(for: 123), 0)
        XCTAssertNil(store.lastPlayedAt(for: 123))
    }

    func testRecordPlayedIncrements() {
        let store = PlayCountStore(fileURL: fileURL())
        let track = HAoTestSupport.track(id: 7)
        store.recordPlayed(track)
        XCTAssertEqual(store.count(for: 7), 1)
        store.recordPlayed(track)
        XCTAssertEqual(store.count(for: 7), 2)
    }

    func testCountsAreIndependentPerTrack() {
        let store = PlayCountStore(fileURL: fileURL())
        store.recordPlayed(HAoTestSupport.track(id: 1))
        store.recordPlayed(HAoTestSupport.track(id: 2))
        store.recordPlayed(HAoTestSupport.track(id: 2))
        XCTAssertEqual(store.count(for: 1), 1)
        XCTAssertEqual(store.count(for: 2), 2)
    }

    func testLastPlayedAtUpdatesOnEachPlay() throws {
        let store = PlayCountStore(fileURL: fileURL())
        let track = HAoTestSupport.track(id: 5)
        store.recordPlayed(track)
        let first = try XCTUnwrap(store.lastPlayedAt(for: 5))
        store.recordPlayed(track)
        let second = try XCTUnwrap(store.lastPlayedAt(for: 5))
        XCTAssertTrue(second >= first)
        XCTAssertEqual(store.count(for: 5), 2)
    }

    func testPersistsAcrossRelaunch() {
        let url = fileURL()
        let store = PlayCountStore(fileURL: url)
        store.recordPlayed(HAoTestSupport.track(id: 9))
        store.recordPlayed(HAoTestSupport.track(id: 9))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        // A new instance on the same file is a relaunch: the counts
        // are still there.
        let reloaded = PlayCountStore(fileURL: url)
        XCTAssertEqual(reloaded.count(for: 9), 2)
        XCTAssertNotNil(reloaded.lastPlayedAt(for: 9))
    }

    func testMissingFileLoadsEmpty() {
        let store = PlayCountStore(fileURL: fileURL())
        XCTAssertEqual(store.count(for: 1), 0)
    }

    func testCorruptFileLoadsEmpty() {
        let url = fileURL()
        try? "not json".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(PlayCountStore(fileURL: url).count(for: 1), 0)
    }

    func testFutureVersionLoadsEmpty() {
        let url = fileURL()
        let json = #"{"version":99,"records":[{"trackID":1,"count":5,"lastPlayedAt":0}]}"#
        try? json.write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(PlayCountStore(fileURL: url).count(for: 1), 0)
    }
}
