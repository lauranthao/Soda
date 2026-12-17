import CryptoKit
import Foundation
import UniformTypeIdentifiers

enum OfflineAudioError: Error, Equatable {
    case invalidResource, unavailable, incomplete, invalidResponse, changedResource
    case checksumMismatch, invalidAudio, busy, retained, insufficientSpace
    case database(String)
}

enum OfflineAudioFormat: String, Codable, CaseIterable {
    case mp3, m4a, flac

    var contentType: String {
        UTType(filenameExtension: rawValue)?.identifier ?? "public.audio"
    }

    /// Whether a transfer's Content-Type could carry audio at all. It cannot
    /// tell the formats apart: the CDN serves FLAC as `audio/mpeg` (#147). The
    /// MD5 and a full decode in `OfflineAudioValidator` prove the file; this
    /// only turns away an error page before it is hashed.
    func accepts(mimeType: String?) -> Bool {
        guard let type = mimeType?.lowercased().split(separator: ";").first?
            .trimmingCharacters(in: .whitespaces), !type.isEmpty else { return true }
        return type.hasPrefix("audio/") || type == "application/octet-stream" || type == "video/mp4"
    }

    /// Format from a download URL: the file extension first (CDNs serve
    /// FLAC as `audio/mpeg`, so the MIME type alone cannot be trusted),
    /// then the Content-Type.
    init?(url: URL, mimeType: String?) {
        if let fromExtension = OfflineAudioFormat(rawValue: url.pathExtension.lowercased()) {
            self = fromExtension
            return
        }
        switch mimeType?.lowercased().split(separator: ";").first?.trimmingCharacters(in: .whitespaces) {
        case "audio/mpeg", "audio/mp3": self = .mp3
        case "audio/mp4", "audio/x-m4a": self = .m4a
        case "audio/flac", "audio/x-flac": self = .flac
        default: return nil
        }
    }
}

/// Stable identity excludes signed/expiring CDN URLs. An MD5 from the source
/// identifies the expected representation; SHA256 is used for local filenames.
struct OfflineAudioIdentity: Codable, Hashable {
    let accountScope: String
    let trackID: Int
    let source: String
    let quality: String
    let format: OfflineAudioFormat
    let contentMD5: String
    /// The `contentMD5` is only a stable placeholder (MD5 of the download
    /// URL — see `provisionalMD5(for:)`) for files whose source reports no
    /// checksum: QQ vkey and unlock URLs. The real checksum is computed
    /// while verifying and replaces it (`OfflineAudioDescriptor.finalized`).
    /// Deliberately NOT part of `id` below, so a provisional record and
    /// its finalized form share the same identity fields and existing
    /// record ids are unchanged. `var`, not `let`: a defaulted `let` is
    /// not a memberwise-init parameter, and the resolver must set this.
    var md5Provisional: Bool = false

    /// Stable placeholder checksum for a URL whose source reports none:
    /// the MD5 of the URL itself. Unique per URL and 32 hex chars, so it
    /// satisfies the descriptor's shape check until verification replaces
    /// it with the file's real checksum.
    static func provisionalMD5(for url: URL) -> String {
        let digest = Insecure.MD5.hash(data: Data(url.absoluteString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    var id: String {
        let fields = [accountScope, String(trackID), source, quality, format.rawValue, contentMD5]
        let data = Data(fields.map { "\($0.utf8.count):\($0)" }.joined().utf8)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    var scopeDirectory: String {
        SHA256.hash(data: Data(accountScope.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

struct OfflineAudioDescriptor: Codable, Equatable {
    let identity: OfflineAudioIdentity
    let byteCount: Int64
    let duration: TimeInterval

    /// Whether saved resume data for `self` may continue against a
    /// freshly resolved descriptor. Signed URLs rotate, so a
    /// provisional descriptor (QQ/Kugou/Bodian/custom sources) never
    /// equals its re-resolved form — its contentMD5 is the old URL's
    /// MD5. Identity therefore rests on platform source, track,
    /// quality, format, byte count and duration together, never size
    /// alone. When both sides carry a real checksum and it matches,
    /// the resource is confirmed; a provisional side can only be
    /// best-effort, and the completed file still has to pass size,
    /// decode and duration verification before it counts as success.
    enum ResumeMatch: Equatable { case confirmed, bestEffort, mismatch }

    /// Stable source identity: provider raw values and custom-source
    /// ids, never localized display names. Legacy catalogs carry
    /// display names, so known names normalize to the stable id and
    /// old jobs keep their resume match after upgrading or switching
    /// app language.
    static func normalizedSource(_ source: String) -> String {
        switch source {
        case "netease", "qq", "kugou", "qishui", "bodian": return source
        case "QQ 音乐", "QQ Music": return "qq"
        case "酷狗音乐", "Kugou": return "kugou"
        case "波点音乐", "Bodian": return "bodian"
        case "汽水音乐", "Qishui": return "qishui"
        case "网易云音乐", "NetEase": return "netease"
        default: return source.hasPrefix("custom:") ? source : "custom:" + source
        }
    }

    static func sameSource(_ a: String, _ b: String) -> Bool {
        normalizedSource(a) == normalizedSource(b)
    }

    func resumeMatch(with fresh: OfflineAudioDescriptor) -> ResumeMatch {
        let a = identity, b = fresh.identity
        guard a.accountScope == b.accountScope, a.trackID == b.trackID,
              Self.sameSource(a.source, b.source), a.quality == b.quality,
              a.format == b.format, byteCount == fresh.byteCount,
              abs(duration - fresh.duration) <= 1 else { return .mismatch }
        if !a.md5Provisional, !b.md5Provisional {
            return a.contentMD5 == b.contentMD5 ? .confirmed : .mismatch
        }
        return .bestEffort
    }

    func validate() throws {
        // QQ-only tracks carry a stable *negative* id (a hash of the
        // songmid, see Track.init(qqSong:)); 0 is the only impossible id.
        guard !identity.accountScope.isEmpty, identity.trackID != 0,
              !identity.source.isEmpty, !identity.quality.isEmpty,
              identity.contentMD5.count == 32,
              identity.contentMD5.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              byteCount > 0, byteCount <= 2_000_000_000,
              duration.isFinite, duration > 0 else { throw OfflineAudioError.invalidResource }
    }

    /// Rebuild the descriptor with the checksum computed while verifying.
    /// A FLAC container is lossless by definition, so a provisional FLAC
    /// file is relabelled lossless instead of keeping the conservative
    /// "standard" floor it was downloaded under; other formats keep the
    /// quality they were resolved with.
    func finalized(checksum: String) -> OfflineAudioDescriptor {
        let quality = identity.format == .flac ? AudioQuality.lossless.rawValue : identity.quality
        let identity = OfflineAudioIdentity(accountScope: identity.accountScope, trackID: identity.trackID,
                                            source: identity.source, quality: quality,
                                            format: identity.format, contentMD5: checksum.lowercased())
        return OfflineAudioDescriptor(identity: identity, byteCount: byteCount, duration: duration)
    }
}

struct OfflineAudioResource {
    let descriptor: OfflineAudioDescriptor
    let url: URL
}

struct OfflineAudioRecord: Codable {
    /// `partial` only appears in indexes written by earlier builds, which
    /// streamed audio into the store; it is retired on the next launch.
    enum State: String, Codable { case partial, verifying, complete, missing, deleting }
    let descriptor: OfflineAudioDescriptor
    var state: State = .verifying
    var retainedBy: Set<String> = []
    /// Orders the offline "recently played" list.
    var lastPlayed: Date?
    var verifiedModificationDate: Date?
    var id: String { descriptor.identity.id }
}

struct OfflinePlaybackLease {
    let token: UUID
    let descriptor: OfflineAudioDescriptor
    let url: URL
}
