import CryptoKit
import Foundation
import XCTest

@testable import HAoMusic

/// Phase 7 download follow-up (0.3.0): the trial guard for provisional
/// download resources (QQ vkey / unlock / Kugou playback flow).
///
/// No Kugou playback channel reports a trial flag this machine can read
/// (v5/url 20028, tracker 20028, web 30020 from the server egress — see
/// docs/0.3.0/phase-7-download-report.md), and `SongURLResult` carries no
/// duration, so the Kugou step has no field-based pre-download trial
/// check. The backstop is `OfflineAudioValidator.validate`: it decodes the
/// downloaded file and, for a provisional descriptor, throws
/// `.invalidAudio` when the measured duration disagrees with the track by
/// more than max(5s, 10%) — so a trial clip can never be stored as a
/// complete download; the job fails instead (`DownloadManager.fail`
/// marks `.invalidAudio` terminal, no retry loop).
///
/// These tests synthesize real WAV files (no fixtures, no network) and
/// prove that backstop both ways, plus that the catalog's downloads row
/// now matches the restored Kugou/Bodian steps.
final class DownloadTrialGuardTests: XCTestCase {

    // MARK: - WAV synthesis (8 kHz mono 16-bit PCM silence)

    private func wavFile(seconds: Int) throws -> URL {
        let sampleRate: UInt32 = 8000
        let frames = seconds * Int(sampleRate)
        let dataSize = frames * 2
        var data = Data()
        func append(_ value: UInt32) {
            data.append(UInt8(value & 0xFF))
            data.append(UInt8((value >> 8) & 0xFF))
            data.append(UInt8((value >> 16) & 0xFF))
            data.append(UInt8((value >> 24) & 0xFF))
        }
        func append16(_ value: UInt16) {
            data.append(UInt8(value & 0xFF))
            data.append(UInt8((value >> 8) & 0xFF))
        }
        data.append(contentsOf: "RIFF".utf8)
        append(UInt32(36 + dataSize))
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        append(16)
        append16(1) // PCM
        append16(1) // mono
        append(sampleRate)
        append(sampleRate * 2) // byte rate
        append16(2) // block align
        append16(16) // bits per sample
        data.append(contentsOf: "data".utf8)
        append(UInt32(dataSize))
        data.append(Data(repeating: 0, count: dataSize))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("trial-guard-\(UUID().uuidString).wav")
        try data.write(to: url)
        return url
    }

    private func descriptor(file: URL, duration: TimeInterval, provisional: Bool, md5: String? = nil) throws -> OfflineAudioDescriptor {
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize.map(Int64.init) ?? 0
        let checksum = md5 ?? OfflineAudioIdentity.provisionalMD5(for: URL(string: "https://example.invalid/kugou-trial-probe")!)
        let identity = OfflineAudioIdentity(accountScope: "test", trackID: -123, source: "酷狗音乐",
                                            quality: AudioQuality.standard.rawValue, format: .mp3,
                                            contentMD5: checksum, md5Provisional: provisional)
        return OfflineAudioDescriptor(identity: identity, byteCount: size, duration: duration)
    }

    private func md5Hex(of file: URL) throws -> String {
        let digest = Insecure.MD5.hash(data: try Data(contentsOf: file))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Validator: trial-length provisional file is rejected

    func testProvisionalTrialLengthFileIsRejected() throws {
        // A 60 s clip filed under a 269 s track (晴天's real length):
        // mismatch 209 s, far outside the provisional band max(5 s, 10%).
        let file = try wavFile(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let descriptor = try descriptor(file: file, duration: 269, provisional: true)
        XCTAssertThrowsError(try OfflineAudioValidator.validate(url: file, descriptor: descriptor)) { error in
            XCTAssertEqual(error as? OfflineAudioError, .invalidAudio)
        }
    }

    func testProvisionalFullLengthFileIsAccepted() throws {
        let file = try wavFile(seconds: 10)
        defer { try? FileManager.default.removeItem(at: file) }
        let descriptor = try descriptor(file: file, duration: 10, provisional: true)
        let checksum = try OfflineAudioValidator.validate(url: file, descriptor: descriptor)
        XCTAssertEqual(checksum.count, 32)
        XCTAssertTrue(checksum.allSatisfy { $0.isHexDigit })
    }

    func testNonProvisionalDurationMismatchIsAcceptedWithMatchingChecksum() throws {
        // Trustworthy-checksum branch: the MD5 matches, so a duration
        // mismatch is only logged and the file is accepted.
        let file = try wavFile(seconds: 10)
        defer { try? FileManager.default.removeItem(at: file) }
        let descriptor = try descriptor(file: file, duration: 269, provisional: false, md5: try md5Hex(of: file))
        let checksum = try OfflineAudioValidator.validate(url: file, descriptor: descriptor)
        XCTAssertEqual(checksum, try md5Hex(of: file))
    }

    // MARK: - Catalog: downloads row matches the restored steps

    func testCatalogDownloadSupportMatchesRestoredBranches() {
        XCTAssertTrue(MusicProvider.netease.supportsDownloads)
        XCTAssertTrue(MusicProvider.qq.supportsDownloads)
        XCTAssertTrue(MusicProvider.kugou.supportsDownloads)
        XCTAssertTrue(MusicProvider.bodian.supportsDownloads)
        XCTAssertFalse(MusicProvider.qishui.supportsDownloads)
    }
}
