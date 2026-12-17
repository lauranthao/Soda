import Foundation
import XCTest

@testable import HAoMusic

/// Stage-3 leg 1: resume identity, catalog backup self-healing.
final class Stage3DownloadTests: XCTestCase {

    private func descriptor(source: String = "qq", trackID: Int = -42,
                            quality: String = "320k", format: OfflineAudioFormat = .mp3,
                            md5: String, provisional: Bool,
                            byteCount: Int64 = 10_000_000, duration: TimeInterval = 240) -> OfflineAudioDescriptor {
        OfflineAudioDescriptor(
            identity: OfflineAudioIdentity(accountScope: "device", trackID: trackID,
                                          source: source, quality: quality, format: format,
                                          contentMD5: md5, md5Provisional: provisional),
            byteCount: byteCount, duration: duration)
    }

    /// Provisional re-resolve: new signed URL, new placeholder MD5,
    /// everything else identical — best-effort resume, not mismatch.
    func testProvisionalResume_SameIdentity_IsBestEffort() {
        let old = descriptor(md5: String(repeating: "a", count: 32), provisional: true)
        let fresh = descriptor(md5: String(repeating: "b", count: 32), provisional: true)
        XCTAssertEqual(old.resumeMatch(with: fresh), .bestEffort)
    }

    /// Size alone never suffices: same byte count but a different
    /// track, source, quality, format or duration is a mismatch.
    func testResumeMatch_SizeAloneIsNotEnough() {
        let base = descriptor(md5: String(repeating: "a", count: 32), provisional: true)
        XCTAssertEqual(base.resumeMatch(with: descriptor(trackID: -43, md5: String(repeating: "b", count: 32), provisional: true)), .mismatch)
        XCTAssertEqual(base.resumeMatch(with: descriptor(source: "kugou", md5: String(repeating: "b", count: 32), provisional: true)), .mismatch)
        XCTAssertEqual(base.resumeMatch(with: descriptor(quality: "128k", md5: String(repeating: "b", count: 32), provisional: true)), .mismatch)
        XCTAssertEqual(base.resumeMatch(with: descriptor(format: .flac, md5: String(repeating: "b", count: 32), provisional: true)), .mismatch)
        XCTAssertEqual(base.resumeMatch(with: descriptor(md5: String(repeating: "b", count: 32), provisional: true, duration: 300)), .mismatch)
        XCTAssertEqual(base.resumeMatch(with: descriptor(md5: String(repeating: "b", count: 32), provisional: true, byteCount: 9_000_000)), .mismatch)
    }

    /// Real checksums on both sides: equal confirms, different rejects.
    func testResumeMatch_RealChecksumConfirmsOrRejects() {
        let old = descriptor(source: "netease", trackID: 123, md5: String(repeating: "c", count: 32), provisional: false)
        let same = descriptor(source: "netease", trackID: 123, md5: String(repeating: "c", count: 32), provisional: false)
        let other = descriptor(source: "netease", trackID: 123, md5: String(repeating: "d", count: 32), provisional: false)
        XCTAssertEqual(old.resumeMatch(with: same), .confirmed)
        XCTAssertEqual(old.resumeMatch(with: other), .mismatch)
    }

    /// Corrupt main catalog falls back to a decodable backup and
    /// quarantines the corrupt file.
    func testCatalogCorrupt_FallsBackToBackup() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("stage3-catalog-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadCatalogStore(directory: dir)
        var catalog = DownloadCatalog()
        catalog.revision = 1
        try await store.save(catalog)
        catalog.revision = 2
        try await store.save(catalog)
        // Main file corrupted after the good backup exists.
        try Data("not json".utf8).write(to: dir.appendingPathComponent("downloads.json"))
        let loaded = try await store.load()
        XCTAssertEqual(loaded.revision, 1)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: dir.appendingPathComponent("downloads.json.corrupt").path))
    }

    /// A corrupt current file is never rotated over the good backup.
    func testSaveIndexDoesNotRotateCorruptIntoBackup() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("stage3-catalog-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadCatalogStore(directory: dir)
        var catalog = DownloadCatalog()
        catalog.revision = 1
        try await store.save(catalog)
        catalog.revision = 2
        try await store.save(catalog)
        let backupBefore = try Data(contentsOf: dir.appendingPathComponent("downloads.json.bak"))
        try Data("garbage".utf8).write(to: dir.appendingPathComponent("downloads.json"))
        catalog.revision = 3
        try await store.save(catalog)
        let backupAfter = try Data(contentsOf: dir.appendingPathComponent("downloads.json.bak"))
        XCTAssertEqual(backupBefore, backupAfter)
    }

    /// Legacy display-name sources normalize to stable ids, so a
    /// language switch or upgrade keeps the resume match.
    func testSourceIdentity_LegacyNamesNormalizeToStableIDs() {
        XCTAssertTrue(OfflineAudioDescriptor.sameSource("QQ 音乐", "qq"))
        XCTAssertTrue(OfflineAudioDescriptor.sameSource("酷狗音乐", "kugou"))
        XCTAssertTrue(OfflineAudioDescriptor.sameSource("波点音乐", "bodian"))
        XCTAssertTrue(OfflineAudioDescriptor.sameSource("网易云音乐", "netease"))
        XCTAssertTrue(OfflineAudioDescriptor.sameSource("汽水音乐", "qishui"))
        XCTAssertFalse(OfflineAudioDescriptor.sameSource("QQ 音乐", "kugou"))
        XCTAssertFalse(OfflineAudioDescriptor.sameSource("qq", "netease"))
        let old = descriptor(source: "QQ 音乐", md5: String(repeating: "a", count: 32), provisional: true)
        let fresh = descriptor(source: "qq", md5: String(repeating: "b", count: 32), provisional: true)
        XCTAssertEqual(old.resumeMatch(with: fresh), .bestEffort)
    }

    /// Retry budgets are independent fields: consuming the auth
    /// budget leaves incomplete/busy/server budgets untouched, and
    /// old catalogs without the fields decode as zero.
    func testRetryBudgets_AreIndependentAndBackwardCompatible() throws {
        let song = ProviderSong(id: 1, name: "x", artists: "y", album: "z",
                                coverURL: nil, duration: 240, source: .qq)
        let track = Track(id: -1, song: song, artists: [ArtistRef(id: 0, name: "y")],
                          album: AlbumRef(id: 0, name: "z", picUrl: nil))
        var job = DownloadJob(track: track, quality: "320k", owner: "test", allowsMetered: true)
        job.authRetries = 1
        XCTAssertNil(job.incompleteRetries)
        XCTAssertNil(job.busyRetries)
        XCTAssertNil(job.serverRetries)
        let data = try JSONEncoder().encode(job)
        let decoded = try JSONDecoder().decode(DownloadJob.self, from: data)
        XCTAssertEqual(decoded.authRetries, 1)
        XCTAssertNil(decoded.resumeBestEffort)
    }

    /// Main catalog file missing: the backup is restored and
    /// written back to the main path.
    func testCatalogMissingMain_RestoresBackup() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("stage3-catalog-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DownloadCatalogStore(directory: dir)
        var catalog = DownloadCatalog()
        catalog.revision = 1
        try await store.save(catalog)
        catalog.revision = 2
        try await store.save(catalog)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("downloads.json"))
        let loaded = try await store.load()
        XCTAssertEqual(loaded.revision, 1)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: dir.appendingPathComponent("downloads.json").path))
    }
}
