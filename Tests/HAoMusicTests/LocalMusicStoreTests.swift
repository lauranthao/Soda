import Foundation
import XCTest

@testable import HAoMusic

/// Stage-3 leg 4: local import correctness on a temp directory.
@MainActor
final class LocalMusicStoreTests: XCTestCase {

    private func tempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LocalMusicStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testImport_SameContentTwiceIsDuplicate() async throws {
        let dir = try tempDirectory()
        let source = dir.appendingPathComponent("song.mp3")
        try Data(repeating: 7, count: 4096).write(to: source)
        let store = LocalMusicStore(directory: dir.appendingPathComponent("lib", isDirectory: true))
        let first = await store.importFiles([source])
        XCTAssertEqual(first.imported, 1)
        let second = await store.importFiles([source])
        XCTAssertEqual(second.imported, 0)
        XCTAssertEqual(second.duplicates, 1)
        XCTAssertEqual(store.entries.count, 1)
    }

    func testSaveIndex_CorruptMainDoesNotPoisonBackup() async throws {
        let dir = try tempDirectory()
        let lib = dir.appendingPathComponent("lib", isDirectory: true)
        let source = dir.appendingPathComponent("a.mp3")
        try Data(repeating: 3, count: 2048).write(to: source)
        let store = LocalMusicStore(directory: lib)
        _ = await store.importFiles([source])
        let indexURL = lib.appendingPathComponent("index.json")
        let backupURL = lib.appendingPathComponent("index.json.bak")
        // Second save rotates the good index into .bak.
        let source2 = dir.appendingPathComponent("b.mp3")
        try Data(repeating: 4, count: 2048).write(to: source2)
        _ = await store.importFiles([source2])
        let goodBackup = try Data(contentsOf: backupURL)
        // Corrupt the main index, then trigger another save via import.
        try Data("not json".utf8).write(to: indexURL)
        let source3 = dir.appendingPathComponent("c.mp3")
        try Data(repeating: 5, count: 2048).write(to: source3)
        _ = await store.importFiles([source3])
        XCTAssertEqual(try Data(contentsOf: backupURL), goodBackup)
    }
}
