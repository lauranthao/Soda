import Foundation

enum DownloadStatus: String, Codable {
    case queued, resolving, downloading, waitingNetwork, paused
    case verifying, complete, failed, unavailable, cancelled

    /// An unknown raw value — a status a newer or older build wrote, such as
    /// the retired `.waitingAccount` — decodes as `.queued` instead of
    /// failing the whole catalog read. The job re-queues on the normal path.
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = DownloadStatus(rawValue: raw) ?? .queued
    }

    var label: String {
        switch self {
        case .queued: return String(localized: "排队中")
        case .resolving: return String(localized: "获取下载地址")
        case .downloading: return String(localized: "下载中")
        case .waitingNetwork: return String(localized: "等待可用网络")
        case .paused: return String(localized: "已暂停")
        case .verifying: return String(localized: "校验中")
        case .complete: return String(localized: "已下载")
        case .failed: return String(localized: "下载失败")
        case .unavailable: return String(localized: "暂不可下载")
        case .cancelled: return String(localized: "已取消")
        }
    }

    var isWorking: Bool { [.resolving, .downloading, .verifying].contains(self) }
    var isInProgress: Bool { [.queued, .resolving, .downloading, .waitingNetwork, .verifying].contains(self) }
    var canResume: Bool { [.paused, .failed, .unavailable, .cancelled, .waitingNetwork].contains(self) }
}

struct DownloadJob: Codable, Identifiable {
    let id: UUID
    let track: Track
    let quality: String
    var owners: Set<String>
    var status: DownloadStatus = .queued
    var allowsMetered = false
    /// The network policy the live transfer's request was built with. Approval
    /// can widen mid-transfer without restarting it; nil in older catalogs.
    var transferAllowsMetered: Bool?
    var attempt: UUID?
    var descriptor: OfflineAudioDescriptor?
    var assetID: String?
    var receivedBytes: Int64 = 0
    var expectedBytes: Int64 = 0
    var errorMessage: String?
    var metadataPending = true
    var retries = 0
    let createdAt: Date
    /// The custom source this download is pinned to (Phase 7, N14):
    /// a retry re-asks the same script, platform and tier instead of
    /// re-racing. Nil = automatic (the unlock race picks). Optional,
    /// so older catalogs decode it as nil.
    var pin: CustomSourcePin?
    /// Set when a downloaded file failed verification: the next resolve
    /// skips the custom sources and asks only the track's own platform,
    /// so one bad third-party file cannot fail the job while the
    /// official address was never tried. A manual resume clears it.
    /// Optional, so older catalogs decode it as nil.
    var triedCustomSources: Bool?
    /// True while the live transfer resumes from saved resume data
    /// whose resource identity could not be checksum-confirmed
    /// (provisional sources). Best-effort resume, never claimed as
    /// guaranteed; completion verification decides success.
    var resumeBestEffort: Bool?
    /// Independent retry budgets per failure kind, so one kind of
    /// error never consumes another kind's retry. Optional for old
    /// catalogs; nil reads as zero.
    var authRetries: Int?
    var incompleteRetries: Int?
    var busyRetries: Int?
    var serverRetries: Int?

    /// Downloads belong to the device, not to an account (Phase 2): a job
    /// carries no scope, so it survives an account switch. Older catalogs
    /// decode fine — their `accountScope` key is simply ignored.
    init(track: Track, quality: String, owner: String, allowsMetered: Bool, pin: CustomSourcePin? = nil) {
        id = UUID()
        self.track = track
        self.quality = quality
        owners = [owner]
        self.allowsMetered = allowsMetered
        self.pin = pin
        createdAt = Date()
    }

    var token: String? { attempt.map { "\(id.uuidString).\($0.uuidString)" } }
    var liveTransferAllowsMetered: Bool { transferAllowsMetered ?? allowsMetered }
    var retentionOwner: String { "download:\(id.uuidString)" }

    mutating func resetTransferState() {
        attempt = nil
        descriptor = nil
        assetID = nil
        receivedBytes = 0
        expectedBytes = 0
    }

    var progress: Double? {
        guard expectedBytes > 0 else { return nil }
        return min(1, max(0, Double(receivedBytes) / Double(expectedBytes)))
    }
}

struct DownloadCollection: Codable, Identifiable {
    let id: String
    let name: String
    let tracks: [Track]
    let savedAt: Date
}

struct OfflineLibraryTrack: Identifiable {
    let track: Track
    let assets: [OfflineAudioRecord]
    var id: Int { track.id }
    var isDownloaded: Bool { assets.contains { !$0.retainedBy.isEmpty } }
    var byteCount: Int64 { assets.reduce(0) { $0 + $1.descriptor.byteCount } }
}

struct DownloadCatalog: Codable {
    var version = 1
    var revision: UInt64 = 0
    var jobs: [DownloadJob] = []
    var collections: [DownloadCollection] = []
}

/// The source answered a download probe or transfer with something other
/// than audio. Lives here (not in the manager) because the resolver in
/// `MusicAPI` throws it from the probe path as well as the manager from
/// the receipt path; both surface it as 「音源拒绝了下载请求」.
struct RejectedResponse: Error, Equatable {
    let statusCode: Int
    let mimeType: String?
}

struct DownloadNetworkState: Equatable {
    var connected: Bool
    var expensive: Bool
    var constrained: Bool
    var isKnown = true
    func permits(_ job: DownloadJob) -> Bool { connected && (job.allowsMetered || (!expensive && !constrained)) }
    /// Whole albums and queues confirm on any metered path; one song only asks in Low Data Mode.
    func needsMeteredConfirmation(bulk: Bool) -> Bool { bulk ? expensive || constrained : constrained }
    static let unknown = Self(connected: false, expensive: false, constrained: false, isKnown: false)
}

/// Monotonic revisions prevent slower, older saves overwriting a newer pause,
/// cancellation or account switch. Writes are serialized off the main actor.
actor DownloadCatalogStore {
    nonisolated let directory: URL
    private var lastRevision: UInt64 = 0
    init(directory: URL) { self.directory = directory }

    private var catalogURL: URL { directory.appendingPathComponent("downloads.json") }
    private var backupURL: URL { directory.appendingPathComponent("downloads.json.bak") }

    private func decodeCatalog(at url: URL) throws -> DownloadCatalog {
        let catalog = try JSONDecoder().decode(DownloadCatalog.self, from: Data(contentsOf: url))
        guard catalog.version == 1 else { throw OfflineAudioError.database("Unsupported download catalog") }
        return catalog
    }

    func load() throws -> DownloadCatalog {
        guard FileManager.default.fileExists(atPath: catalogURL.path) else {
            // Main file gone (interrupted move, cleanup): the backup
            // is the catalog, restored back to the main path so the
            // next save rotates a real file, not an empty one.
            guard FileManager.default.fileExists(atPath: backupURL.path) else { return DownloadCatalog() }
            let backup = try decodeCatalog(at: backupURL)
            try DownloadFileProtection.prepareDirectory(directory)
            try JSONEncoder().encode(backup).write(to: catalogURL, options: .atomic)
            lastRevision = backup.revision
            return backup
        }
        do {
            let catalog = try decodeCatalog(at: catalogURL)
            lastRevision = catalog.revision
            return catalog
        } catch {
            // Corrupt main file: fall back to the backup only if the
            // backup itself decodes; quarantine the corrupt file so
            // the next save cannot rotate it over the good backup.
            guard let backup = try? decodeCatalog(at: backupURL) else { throw error }
            let quarantine = directory.appendingPathComponent("downloads.json.corrupt")
            try? FileManager.default.removeItem(at: quarantine)
            try? FileManager.default.moveItem(at: catalogURL, to: quarantine)
            try? JSONEncoder().encode(backup).write(to: catalogURL, options: .atomic)
            lastRevision = backup.revision
            return backup
        }
    }

    func save(_ catalog: DownloadCatalog) throws {
        // A stale revision is dropped silently: a newer save already
        // landed, so the newer state is on disk and nothing is lost.
        // Throwing here would surface a false "无法保存下载任务"
        // for a benign race (the manager fails the operation on a
        // persist error), so the drop stays silent.
        guard catalog.revision >= lastRevision else { return }
        try DownloadFileProtection.prepareDirectory(directory)
        // Rotate the current file into the backup only when it still
        // decodes — a corrupt current file must never poison the
        // backup. Both writes are atomic (temp file + rename).
        if FileManager.default.fileExists(atPath: catalogURL.path),
           (try? decodeCatalog(at: catalogURL)) != nil,
           let current = try? Data(contentsOf: catalogURL) {
            try current.write(to: backupURL, options: .atomic)
        }
        try JSONEncoder().encode(catalog).write(to: catalogURL, options: .atomic)
        lastRevision = catalog.revision
    }

    func resumeData(jobID: UUID) -> Data? { try? Data(contentsOf: resumeURL(jobID)) }
    func saveResumeData(_ data: Data?, jobID: UUID) throws {
        if let data {
            try DownloadFileProtection.prepareDirectory(directory)
            try data.write(to: resumeURL(jobID), options: .atomic)
            try DownloadFileProtection.protect(resumeURL(jobID))
        } else if FileManager.default.fileExists(atPath: resumeURL(jobID).path) {
            try FileManager.default.removeItem(at: resumeURL(jobID))
        }
    }
    private func resumeURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).resume") }
}

/// URLSession failures that mean the network is unusable right now, as
/// opposed to a server that answered and refused.
/// A request that failed in transit and is worth sending again: the
/// connection dropped or timed out, or the server had a moment (HTTP 5xx).
/// Being offline is not one; there is nothing to retry until it returns.
enum TransientRequestFailure {
    static func matches(_ error: Error) -> Bool {
        if case MusicAPIError.http(let status) = error { return (500..<600).contains(status) }
        var value = error as NSError
        for _ in 0..<4 {
            if value.domain == NSURLErrorDomain,
               [NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut, NSURLErrorCannotConnectToHost,
                NSURLErrorSecureConnectionFailed].contains(value.code) { return true }
            guard let underlying = value.userInfo[NSUnderlyingErrorKey] as? NSError else { break }
            value = underlying
        }
        return false
    }
}

enum ConnectivityFailure {
    /// Unwraps the error out of any player/network wrapper before the
    /// error code is read. HAoMusic has no such wrapper types (no
    /// AudioPlayerError / NetworkError), so this returns the error
    /// unchanged — it exists as the seam where unwrapping would live.
    static func unwrapped(_ error: Error) -> Error { error }

    static func matches(_ error: Error) -> Bool {
        var value = unwrapped(error) as NSError
        for _ in 0..<4 {
            if value.domain == NSURLErrorDomain,
               [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut,
                NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed,
                NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff].contains(value.code) { return true }
            guard let underlying = value.userInfo[NSUnderlyingErrorKey] as? NSError else { break }
            value = underlying
        }
        return false
    }
}
