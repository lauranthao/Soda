import Foundation
import AVFoundation
import UniformTypeIdentifiers

/// Streaming playback that lands bytes in a local cache file as
/// they arrive. The player asks for byte ranges; each range is
/// served from the cache file when present, otherwise fetched
/// from the remote address and written through to the file on
/// its way to the player. A song that has played through once
/// is a complete local file and replays with no network at all,
/// and a mid-song network drop resumes from cached bytes
/// instead of going silent in the background.
enum StreamCache {
    static var directory: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("stream-cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Bump when the same-song matching rules tighten or
    /// otherwise change what a resolved stream may be: cached
    /// bytes gathered under older rules are then no longer
    /// trusted for direct playback and are re-resolved under
    /// the current rules instead of replayed as-is.
    // 4: the exact handle now always beats a same-song
    // backup, albums must agree and the length ceiling is
    // two seconds; bytes gathered when a fast backup could
    // beat the tapped entry may be a different take filed
    // under this song, so they are re-resolved.
    // 3: responses whose MIME type is a page, a playlist or
    // other non-audio body are no longer accepted as stream
    // bytes; entries gathered before that check may hold an
    // error page recorded as a complete song, so they are
    // re-resolved instead of replayed.
    static let matchRuleVersion = 4

    /// Who a cache entry claims to be. A complete file is only
    /// played straight from disk when every field still matches
    /// the song being asked for: the identity fingerprint of
    /// that exact catalog entry, the matching-rule version and
    /// line-configuration version it was resolved under, and
    /// the tier that actually arrived (never the tier that was
    /// requested). `kbps` is recorded only when the route
    /// measured it; nil means unknown, never estimated here.
    struct Identity: Codable, Equatable {
        var fingerprint: String
        var matchVersion: Int
        var configVersion: Int
        var actualTier: String
        var kbps: Int? = nil

        /// Same entry, same rules, same actual tier. Bitrate is
        /// evidence about the bytes, not part of the identity a
        /// caller can know before resolving, so it is excluded.
        func matches(_ other: Identity) -> Bool {
            fingerprint == other.fingerprint
                && matchVersion == other.matchVersion
                && configVersion == other.configVersion
                && actualTier == other.actualTier
        }

        var isWellFormed: Bool {
            !fingerprint.isEmpty && matchVersion > 0
                && configVersion > 0 && !actualTier.isEmpty
                && (kbps == nil || (kbps ?? 0) > 0)
        }
    }

    /// Stable fingerprint of one catalog entry: platform,
    /// handles, title, artist, album and catalog length.
    /// Two entries that share an id shape but differ in
    /// artist, album or length (a corrected import, the
    /// studio take and the live-album take filed under one
    /// handle) fingerprint differently and never share
    /// bytes. Callers that know the album must pass it;
    /// the default only keeps older call sites compiling,
    /// and an entry fingerprinted without its album does
    /// not match the same entry fingerprinted with it.
    static func fingerprint(platform: String, handle: String,
                            mediaMid: String?, numericID: String?,
                            contentID: String?, name: String,
                            artist: String, album: String = "",
                            durationMS: Int) -> String {
        func norm(_ value: String?) -> String {
            (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
        }
        let parts = [norm(platform), norm(handle), norm(mediaMid),
                     norm(numericID), norm(contentID), norm(name),
                     norm(artist), norm(album),
                     String(max(durationMS, 0))]
        // Length-prefixed fields: a title or artist containing
        // the separator can never shift a field boundary and
        // collide with a different entry.
        let joined = parts.map { "\($0.utf8.count):\($0)" }
            .joined(separator: "|")
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in joined.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    /// Cache identity is the song plus the tier: the remote
    /// address itself is signed and changes per resolve, so it
    /// cannot be the key. The fingerprint rides in the key so
    /// a re-identified entry lands in a different file instead
    /// of inheriting the previous entry's bytes. Files written
    /// before fingerprints existed keep their old names; they
    /// are simply never matched again (and age out through
    /// pruning) rather than being deleted on upgrade, so an
    /// update cannot wipe anything the listener kept.
    static func key(songID: String, tier: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in (songID + "|" + tier).utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    static func key(songID: String, tier: String,
                    fingerprint: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in (songID + "|" + tier + "|" + fingerprint).utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    static func fileURL(songID: String, tier: String, ext: String) -> URL {
        directory.appendingPathComponent("\(key(songID: songID, tier: tier)).\(ext)")
    }

    static func fileURL(songID: String, tier: String, ext: String,
                        fingerprint: String) -> URL {
        directory.appendingPathComponent(
            "\(key(songID: songID, tier: tier, fingerprint: fingerprint)).\(ext)")
    }

    static func fileName(songID: String, tier: String, ext: String,
                         fingerprint: String) -> String {
        "\(key(songID: songID, tier: tier, fingerprint: fingerprint)).\(ext)"
    }

    static func metaURL(for file: URL) -> URL {
        file.appendingPathExtension("meta")
    }

    /// A fully cached file that may play straight from disk:
    /// complete on disk and its recorded identity still
    /// matches the entry, matching rules, configuration and
    /// actual tier being asked for. Anything older or
    /// unidentified returns nil and the caller re-resolves
    /// under current rules; the stale file is left in place
    /// for pruning, never deleted here, so a failed migration
    /// or a downgrade cannot lose data.
    static func completeFile(songID: String, tier: String,
                             identity: Identity) -> URL? {
        guard identity.isWellFormed, identity.actualTier == tier else {
            return nil
        }
        let prefix = key(songID: songID, tier: tier,
                         fingerprint: identity.fingerprint) + "."
        return completeFile(prefix: prefix) { meta in
            guard let recorded = meta.identity else { return false }
            return recorded.matches(identity)
        }
    }

    /// Legacy lookup kept so old call sites compile. Without
    /// an identity there is no way to prove a file on disk is
    /// this entry under current rules, so it returns nil
    /// rather than risk handing unverified (or another
    /// entry's) bytes to a player. Use the identity form.
    static func completeFile(songID: String, tier: String) -> URL? {
        _ = (songID, tier)
        return nil
    }

    private static func completeFile(
        prefix: String, identityOK: (Meta) -> Bool) -> URL? {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
        // Newest first: a stale encode under another extension
        // must not shadow the file written most recently.
        let candidates = names
            .filter { $0.hasPrefix(prefix) && !$0.hasSuffix(".meta") }
            .sorted { lhs, rhs in
                let left = (try? fm.attributesOfItem(
                    atPath: directory.appendingPathComponent(lhs).path))?[.modificationDate] as? Date
                let right = (try? fm.attributesOfItem(
                    atPath: directory.appendingPathComponent(rhs).path))?[.modificationDate] as? Date
                return (left ?? .distantPast) > (right ?? .distantPast)
            }
        for name in candidates {
            let file = directory.appendingPathComponent(name)
            let bytes = (try? fm.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
            if let meta = Meta.load(from: metaURL(for: file)),
               identityOK(meta),
               isComplete(meta: meta, fileBytes: bytes) {
                return file
            }
        }
        return nil
    }

    /// Completeness against the bytes actually on disk: ranges
    /// claiming bytes past the end of the file are clamped away
    /// before the verdict, so a short file is never complete.
    static func isComplete(meta: Meta, fileBytes: Int64) -> Bool {
        guard meta.total > 0, fileBytes >= meta.total else { return false }
        return meta.validated(fileBytes: fileBytes).isComplete
    }

    /// Register a whole file downloaded ahead of time (the next
    /// song staged before the seam) as a complete cache entry,
    /// so replaying it later needs no network either. A hard
    /// link keeps this free of a second copy.
    /// Legacy form without an identity: the bytes cannot be
    /// verified as this entry under current rules, so nothing
    /// is registered as a complete cache entry. Kept so old
    /// call sites compile; playback uses the identity form.
    static func adopt(file: URL, songID: String, tier: String) {
        _ = (file, songID, tier)
    }

    static func adopt(file: URL, songID: String, tier: String,
                      identity: Identity) {
        guard identity.isWellFormed, identity.actualTier == tier else {
            return
        }
        let allowed = Set(["mp3", "flac", "m4a", "aac", "ogg", "wav", "ape"])
        var ext = file.pathExtension.lowercased()
        if !allowed.contains(ext) { ext = "mp3" }
        let dest = fileURL(songID: songID, tier: tier, ext: ext,
                           fingerprint: identity.fingerprint)
        guard dest.path != file.path else { return }
        // Never replace a file a live loader is writing or
        // serving from; the staged deck plays from its own
        // file either way, adoption is only for later replays.
        guard !isInUse(dest.lastPathComponent) else { return }
        let fm = FileManager.default
        let bytes = (try? fm.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard bytes > 0 else { return }
        // Compare before deleting: if the destination changed
        // since it was checked (a newer write landed), leave
        // the newer bytes alone instead of replacing them.
        let destBefore = try? fm.attributesOfItem(atPath: dest.path)
        let destBytesBefore = (destBefore?[.size] as? NSNumber)?.int64Value
        let destModifiedBefore = destBefore?[.modificationDate] as? Date
        if let destBytesBefore, destBytesBefore == bytes,
           let existing = Meta.load(from: metaURL(for: dest)),
           let recorded = existing.identity, recorded.matches(identity),
           isComplete(meta: existing, fileBytes: destBytesBefore) {
            return
        }
        let destNow = try? fm.attributesOfItem(atPath: dest.path)
        let destBytesNow = (destNow?[.size] as? NSNumber)?.int64Value
        let destModifiedNow = destNow?[.modificationDate] as? Date
        guard destBytesNow == destBytesBefore,
              destModifiedNow == destModifiedBefore,
              !isInUse(dest.lastPathComponent) else { return }
        try? fm.removeItem(at: dest)
        do {
            try fm.linkItem(at: file, to: dest)
        } catch {
            guard (try? fm.copyItem(at: file, to: dest)) != nil else { return }
        }
        // A short link or duplicate must not be registered complete.
        let landed = (try? fm.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard landed == bytes else {
            try? fm.removeItem(at: dest)
            try? fm.removeItem(at: metaURL(for: dest))
            return
        }
        var meta = Meta()
        meta.total = bytes
        meta.ranges = [[0, bytes]]
        meta.identity = identity
        meta.save(to: metaURL(for: dest))
    }

    // MARK: In-use registry

    /// Files a live loader is writing or serving from. Pruning
    /// and adoption consult this on top of any caller keep set:
    /// the prepared deck's loader, for instance, is not in the
    /// keep set the playing deck passes, and deleting its file
    /// mid-write corrupted the seam it was staged for.
    private static let inUseLock = NSLock()
    private static var inUseCounts: [String: Int] = [:]

    static func pinInUse(_ name: String) {
        inUseLock.lock()
        inUseCounts[name, default: 0] += 1
        inUseLock.unlock()
    }

    static func unpinInUse(_ name: String) {
        inUseLock.lock()
        if let count = inUseCounts[name] {
            if count <= 1 { inUseCounts.removeValue(forKey: name) }
            else { inUseCounts[name] = count - 1 }
        }
        inUseLock.unlock()
    }

    static func isInUse(_ name: String) -> Bool {
        inUseLock.lock()
        defer { inUseLock.unlock() }
        return (inUseCounts[name] ?? 0) > 0
    }

    static func inUseCount(_ name: String) -> Int {
        inUseLock.lock()
        defer { inUseLock.unlock() }
        return inUseCounts[name] ?? 0
    }

    static var inUseNames: Set<String> {
        inUseLock.lock()
        defer { inUseLock.unlock() }
        return Set(inUseCounts.keys)
    }

    struct PruneEntry: Equatable {
        let name: String
        let bytes: Int64
        let modified: Date
    }

    /// Which entries pruning removes: oldest first until the
    /// total fits, never anything in `keep`. Pure, so the
    /// keep-in-use rule is testable without touching disk.
    static func pruneSelection(entries: [PruneEntry],
                               limitBytes: Int64,
                               keep: Set<String>) -> [String] {
        var total = entries.reduce(Int64(0)) { $0 + max(0, $1.bytes) }
        guard total > limitBytes else { return [] }
        var selected: [String] = []
        let oldestFirst = entries.sorted {
            $0.modified != $1.modified
                ? $0.modified < $1.modified
                : $0.name < $1.name
        }
        for entry in oldestFirst {
            if total <= limitBytes { break }
            if keep.contains(entry.name) { continue }
            selected.append(entry.name)
            total -= max(0, entry.bytes)
        }
        return selected
    }

    /// Keep the cache bounded; oldest entries go first. Files in
    /// `keep` (the song playing now) and files any live loader
    /// has pinned are never removed. Orphan metadata whose data
    /// file is gone is cleaned up as well.
    static func prune(limitBytes: Int64 = 500 * 1024 * 1024, keep: Set<String> = []) {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
        let protected = keep.union(inUseNames)
        var entries: [PruneEntry] = []
        for name in names where !name.hasSuffix(".meta") {
            let path = directory.appendingPathComponent(name).path
            let attrs = try? fm.attributesOfItem(atPath: path)
            let bytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let modified = (attrs?[.modificationDate] as? Date) ?? .distantPast
            entries.append(PruneEntry(name: name, bytes: bytes, modified: modified))
        }
        let listed = Dictionary(uniqueKeysWithValues:
            entries.map { ($0.name, $0) })
        for name in pruneSelection(entries: entries,
                                   limitBytes: limitBytes,
                                   keep: protected) {
            // Re-check at removal time: a loader may have
            // pinned the file since the listing was taken, and
            // a file rewritten since the listing (new bytes
            // under the same name) is not the stale entry that
            // was selected, so it stays.
            guard !isInUse(name), !keep.contains(name) else { continue }
            if let entry = listed[name] {
                let path = directory.appendingPathComponent(name).path
                let attrs = try? fm.attributesOfItem(atPath: path)
                let bytesNow = (attrs?[.size] as? NSNumber)?.int64Value ?? -1
                let modifiedNow = (attrs?[.modificationDate] as? Date)
                    ?? .distantPast
                guard bytesNow == entry.bytes,
                      modifiedNow == entry.modified else { continue }
            }
            let file = directory.appendingPathComponent(name)
            try? fm.removeItem(at: file)
            try? fm.removeItem(at: metaURL(for: file))
        }
        let present = Set(names)
        for name in names where name.hasSuffix(".meta") {
            let base = String(name.dropLast(".meta".count))
            if !present.contains(base), !protected.contains(base) {
                try? fm.removeItem(at: directory.appendingPathComponent(name))
            }
        }
    }

    /// Headers the various CDNs expect; a bare request is
    /// rejected by some of them.
    static func headers(for url: URL) -> [String: String] {
        var headers = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
        ]
        let host = url.host ?? ""
        if host.contains("126.net") || host.contains("music.163") {
            headers["Referer"] = "https://music.163.com/"
        } else if host.contains("gtimg.cn") || host.contains("qq.com") {
            headers["Referer"] = "https://y.qq.com/"
        } else if host.contains("kugou") {
            headers["Referer"] = "https://www.kugou.com/"
        } else if host.contains("kuwo") {
            headers["Referer"] = "https://www.kuwo.cn/"
        } else if host.contains("bilivideo") || host.contains("akamaized") {
            headers["Referer"] = "https://www.bilibili.com/"
        } else if host.contains("migu") {
            headers["Referer"] = "https://music.migu.cn/"
        } else if host.contains("douyin") || host.contains("byteimg")
            || host.contains("ixigua") || host.contains("pstatp")
            || host.contains("zjcdn") {
            headers["Referer"] = "https://www.douyin.com/"
            headers["User-Agent"] =
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"
        } else if host.contains("haitangw") {
            headers["Referer"] = "https://music.haitangw.cc/"
        } else if !host.isEmpty {
            // Generic CDN: its own origin as Referer passes
            // hotlink checks that a bare request fails.
            headers["Referer"] = "https://\(host)/"
        }
        return headers
    }

    struct Meta: Codable, Equatable {
        var total: Int64 = 0
        var contentType: String?
        /// Who these bytes were resolved for. Absent in
        /// metadata written before identities existed; such
        /// entries decode fine (migration never crashes) but
        /// are never trusted for direct playback.
        var identity: Identity? = nil
        /// Half-open byte ranges present in the file, sorted.
        var ranges: [[Int64]] = []

        var isComplete: Bool {
            total > 0 && ranges.count == 1 && ranges[0].count == 2
                && ranges[0][0] == 0 && ranges[0][1] >= total
        }

        func covers(_ start: Int64, _ end: Int64) -> Bool {
            ranges.contains { $0.count == 2 && $0[0] <= start && $0[1] >= end }
        }

        /// Rebuild damaged metadata into a shape range maths can
        /// trust: negative totals dropped, ranges clamped to the
        /// recorded total and to the bytes actually on disk,
        /// overlaps merged. Anything unusable is discarded
        /// rather than believed, so a partial file can never be
        /// rebuilt into a complete one.
        mutating func sanitize(fileBytes: Int64? = nil) {
            if total < 0 { total = 0 }
            if let contentType,
               contentType.isEmpty
                || contentType.contains(where: { $0.isWhitespace }) {
                self.contentType = nil
            }
            if let identity, !identity.isWellFormed {
                self.identity = nil
            }
            var ceiling = Int64.max
            if total > 0 { ceiling = min(ceiling, total) }
            if let fileBytes { ceiling = min(ceiling, max(0, fileBytes)) }
            var cleaned: [[Int64]] = []
            for range in ranges where range.count == 2 {
                let start = range[0]
                let end = min(range[1], ceiling)
                guard start >= 0, end > start, start < ceiling else { continue }
                cleaned.append([start, end])
            }
            cleaned.sort { $0[0] < $1[0] }
            var merged: [[Int64]] = []
            for range in cleaned {
                if let last = merged.last, range[0] <= last[1] {
                    merged[merged.count - 1][1] = max(last[1], range[1])
                } else {
                    merged.append(range)
                }
            }
            ranges = merged
        }

        func validated(fileBytes: Int64) -> Meta {
            var meta = self
            meta.sanitize(fileBytes: fileBytes)
            return meta
        }

        mutating func add(_ start: Int64, _ end: Int64) {
            guard start >= 0, end > start else { return }
            ranges.append([start, end])
            sanitize()
        }

        static func load(from url: URL) -> Meta? {
            guard let data = try? Data(contentsOf: url),
                  var meta = try? JSONDecoder().decode(Meta.self, from: data)
            else { return nil }
            meta.sanitize()
            return meta
        }

        func save(to url: URL) {
            if let data = try? JSONEncoder().encode(self) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    /// Whether a response body may be stream bytes at all.
    /// A 200 carrying an error page, a login wall, a playlist
    /// or a JSON refusal is not a song: accepting it wrote
    /// the page into the cache file, recorded its length as
    /// the song total, and the entry then replayed as a
    /// complete file forever. Audio types pass, and so do
    /// the generic binary labels CDNs legitimately serve
    /// audio under (octet-stream, an mp4 container, or no
    /// label at all); only known non-audio bodies fail.
    static func isPlayableMIME(_ mime: String?) -> Bool {
        guard let mime = mime?.lowercased()
            .split(separator: ";").first
            .map({ $0.trimmingCharacters(in: .whitespaces) }),
              !mime.isEmpty
        else { return true }
        if mime.hasPrefix("audio/") {
            return mime != "audio/x-mpegurl"
                && mime != "audio/mpegurl"
                && mime != "audio/vnd.apple.mpegurl"
        }
        switch mime {
        case "application/octet-stream", "binary/octet-stream",
             "application/ogg", "video/mp4", "video/x-m4v":
            return true
        default:
            return false
        }
    }

    // MARK: Response validation (pure)

    /// A parsed `Content-Range: bytes <start>-<end>/<total>`
    /// header. `total` is nil when the server sent `*`.
    struct ContentRange: Equatable {
        let start: Int64
        let end: Int64
        let total: Int64?
    }

    /// Strict parse: anything malformed is nil, never a
    /// best-effort number scraped out of the header. The old
    /// digit-filter parse turned a broken header into offset
    /// zero and wrote resumed bytes over the head of the file.
    static func parseContentRange(_ header: String) -> ContentRange? {
        let trimmed = header.trimmingCharacters(in: .whitespaces)
        guard trimmed.lowercased().hasPrefix("bytes ") else { return nil }
        let body = String(trimmed.dropFirst("bytes ".count))
            .trimmingCharacters(in: .whitespaces)
        let halves = body.split(separator: "/", omittingEmptySubsequences: false)
        guard halves.count == 2 else { return nil }
        let bounds = halves[0].split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2,
              let start = parseByteCount(bounds[0]),
              let end = parseByteCount(bounds[1]),
              end >= start
        else { return nil }
        var total: Int64?
        if halves[1] != "*" {
            guard let parsed = parseByteCount(halves[1]), parsed > end
            else { return nil }
            total = parsed
        }
        return ContentRange(start: start, end: end, total: total)
    }

    private static func parseByteCount(_ text: Substring) -> Int64? {
        let digits = String(text).trimmingCharacters(in: .whitespaces)
        guard !digits.isEmpty,
              digits.allSatisfy({ $0.isNumber && $0.isASCII })
        else { return nil }
        return Int64(digits)
    }

    /// What a response means for a fetch that wants bytes from
    /// `fetchStart` on. `accept` carries where the first network
    /// byte lands in the file, how many leading bytes to skip
    /// before delivery, the total the response proves (0 when
    /// it proves none), and the last byte the response may
    /// legitimately carry (nil when unbounded).
    enum ResponseVerdict: Equatable {
        case accept(writeOffset: Int64, skip: Int64, total: Int64, rangeEnd: Int64?)
        /// Transient or malformed: resume and try again.
        case retry
        /// The address or the range itself is wrong: fail the
        /// loading request so the player re-resolves instead of
        /// retrying a corpse or delivering bytes at wrong offsets.
        case failFast
    }

    static func verdict(statusCode: Int,
                        contentRange: String?,
                        expectedLength: Int64,
                        fetchStart: Int64) -> ResponseVerdict {
        guard fetchStart >= 0 else { return .failFast }
        switch statusCode {
        case 200:
            // The server ignored the Range header and sends the
            // whole body: write from zero, skip up to fetchStart
            // before delivery.
            var total: Int64 = expectedLength > 0 ? expectedLength : 0
            if let contentRange, let parsed = parseContentRange(contentRange),
               let rangeTotal = parsed.total {
                if total > 0, total != rangeTotal { return .retry }
                total = rangeTotal
            }
            if total > 0, fetchStart > total { return .failFast }
            return .accept(writeOffset: 0, skip: fetchStart, total: total,
                           rangeEnd: total > 0 ? total - 1 : nil)
        case 206:
            // A partial response without a parseable
            // Content-Range cannot be placed in the file.
            guard let contentRange,
                  let parsed = parseContentRange(contentRange)
            else { return .retry }
            // Bytes starting after the wanted offset would leave
            // a gap and be delivered at the wrong position.
            guard parsed.start <= fetchStart, parsed.end >= fetchStart
            else { return .failFast }
            return .accept(writeOffset: parsed.start,
                           skip: fetchStart - parsed.start,
                           total: parsed.total ?? 0,
                           rangeEnd: parsed.end)
        case 403, 404, 410, 416:
            // Dead signed address, or a range the resource
            // cannot satisfy: re-resolving is the only way on.
            return .failFast
        default:
            return .retry
        }
    }

    /// Retry budget for a dropped fetch. Real progress since
    /// the last failure earns a fresh budget, so a long song on
    /// a flaky network is not failed by drops spread over its
    /// whole length; a stream that dies immediately every time
    /// still exhausts the budget and reaches the player.
    static func retryDecision(attempts: Int,
                              progressedBytes: Int64)
        -> (attempts: Int, shouldRetry: Bool) {
        retryDecision(attempts: attempts,
                      progressedBytes: progressedBytes,
                      totalAttempts: attempts)
    }

    /// Hard ceiling across one loading request, on top of the
    /// per-stall budget above: progress used to forgive the
    /// budget forever, so a stream dropping every few hundred
    /// kilobytes retried without limit and never reached the
    /// player as a failure it could recover from.
    static let maxTotalFetchAttempts = 24

    static func retryDecision(attempts: Int,
                              progressedBytes: Int64,
                              totalAttempts: Int)
        -> (attempts: Int, shouldRetry: Bool) {
        var attempts = attempts
        if progressedBytes >= 256 * 1024 { attempts = 0 }
        attempts += 1
        return (attempts,
                attempts <= 6
                    && totalAttempts < maxTotalFetchAttempts)
    }
}

/// Resource loader behind one playing item. The player retains
/// it for as long as the item can be asked for bytes.
final class StreamCacheLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate {
    private let remoteURL: URL
    private let fileURL: URL
    /// Identity the bytes fetched here are recorded under.
    /// Nil only for legacy callers; their entries are never
    /// trusted as complete and existing unverified bytes are
    /// not served.
    private let identity: StreamCache.Identity?
    private let queue = DispatchQueue(label: "soda.stream-cache")
    private var meta: StreamCache.Meta
    private var session: URLSession?
    private var pending: [ObjectIdentifier: Pending] = [:]

    private final class Pending {
        let request: AVAssetResourceLoadingRequest
        let wantedStart: Int64
        let wantedLength: Int64
        let toEnd: Bool
        var task: URLSessionDataTask?
        /// Offset in the cache file the next network byte lands.
        var writeOffset: Int64 = 0
        /// Network bytes still to skip before delivery (a server
        /// that ignored the Range header sends from byte zero).
        var skip: Int64 = 0
        var delivered: Int64 = 0
        var sawResponse = false
        /// Byte offset the next network fetch starts from. A drop
        /// resumes here instead of failing the loading request:
        /// one transient disconnect used to kill the item, and
        /// the whole-song re-resolve that followed is exactly
        /// the audible break (and, silent in the background, the
        /// process suspension behind it).
        var fetchStart: Int64
        var attempts = 0
        /// Every fetch try for this request, progress or not:
        /// the hard ceiling in retryDecision reads this.
        var totalAttempts = 0
        var awaitingRetry = false
        /// 403 header variant: 0 = standard headers + Range,
        /// 1 = different UA + origin Referer, 2 = no Range.
        var headerVariant = 0
        /// Last byte the current response may carry, from its
        /// Content-Range or total. Bytes past it are dropped,
        /// never written or delivered.
        var rangeEnd: Int64?
        /// Delivered count when the current fetch attempt
        /// started; progress past it earns a fresh retry budget.
        var deliveredAtAttemptStart: Int64 = 0
        /// File offset at the last metadata save, so a long
        /// fetch persists its ranges as it goes instead of only
        /// at the end (a kill mid-song used to orphan the bytes).
        var metaSavedAtOffset: Int64 = 0

        init(request: AVAssetResourceLoadingRequest, start: Int64, length: Int64, toEnd: Bool) {
            self.request = request
            self.wantedStart = start
            self.wantedLength = length
            self.toEnd = toEnd
            self.fetchStart = start
        }
    }

    private let pinLock = NSLock()
    private var pinned = true
    private static let queueKey = DispatchSpecificKey<UInt8>()

    convenience init(remoteURL: URL, songID: String, tier: String, discardExisting: Bool = false) {
        self.init(remoteURL: remoteURL, songID: songID, tier: tier,
                  identity: nil, discardExisting: discardExisting)
    }

    init(remoteURL: URL, songID: String, tier: String,
         identity: StreamCache.Identity?,
         discardExisting: Bool = false) {
        self.remoteURL = remoteURL.httpsUpgraded
        self.identity = identity
        let allowed = Set(["mp3", "flac", "m4a", "aac", "ogg", "wav", "ape"])
        var ext = remoteURL.pathExtension.lowercased()
        if !allowed.contains(ext) { ext = "mp3" }
        if let identity {
            self.fileURL = StreamCache.fileURL(
                songID: songID, tier: tier, ext: ext,
                fingerprint: identity.fingerprint)
        } else {
            self.fileURL = StreamCache.fileURL(
                songID: songID, tier: tier, ext: ext)
        }
        self.meta = StreamCache.Meta()
        super.init()
        queue.setSpecific(key: Self.queueKey, value: 1)
        // Pin before touching the file so pruning and adoption
        // can never remove it from under this loader.
        StreamCache.pinInUse(fileURL.lastPathComponent)
        rebuildCacheState(discardExisting: discardExisting)
    }

    deinit {
        releasePin()
    }

    private func releasePin() {
        pinLock.lock()
        let wasPinned = pinned
        pinned = false
        pinLock.unlock()
        if wasPinned {
            StreamCache.unpinInUse(fileURL.lastPathComponent)
        }
    }

    /// Bring file and metadata back into agreement before any
    /// byte is served. Corrupt or missing metadata means the
    /// bytes on disk cannot be trusted (their ranges and total
    /// are unknown), so the file starts over; valid metadata is
    /// clamped to the bytes actually present. A file another
    /// live loader has pinned is never truncated or removed.
    private func rebuildCacheState(discardExisting: Bool) {
        let fm = FileManager.default
        let metaURL = StreamCache.metaURL(for: fileURL)
        let shared = StreamCache.inUseCount(fileURL.lastPathComponent) > 1
        if discardExisting, !shared {
            // Recovery resolved a fresh address because the old
            // stream died or was a truncated preview. Keeping the
            // old bytes (whose recorded total is the preview
            // length) made the new item replay the same short
            // file and die at the same spot until attempts ran
            // out and the queue skipped or stopped.
            try? fm.removeItem(at: fileURL)
            try? fm.removeItem(at: metaURL)
            meta = StreamCache.Meta()
            meta.identity = identity
            fm.createFile(atPath: fileURL.path, contents: nil)
            return
        }
        guard fm.fileExists(atPath: fileURL.path) else {
            fm.createFile(atPath: fileURL.path, contents: nil)
            try? fm.removeItem(at: metaURL)
            meta = StreamCache.Meta()
            meta.identity = identity
            return
        }
        let fileBytes = (try? fm.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard let loaded = StreamCache.Meta.load(from: metaURL) else {
            if !shared, fileBytes > 0,
               let handle = try? FileHandle(forWritingTo: fileURL) {
                try? handle.truncate(atOffset: 0)
                try? handle.close()
            }
            try? fm.removeItem(at: metaURL)
            meta = StreamCache.Meta()
            meta.identity = identity
            return
        }
        // Bytes recorded for another entry, under older
        // matching/configuration rules, or with no identity at
        // all are not served as this song: a partial cache is
        // the same wrong-version risk as a complete one. The
        // file starts over under the current identity. A file
        // another live loader shares is left alone; that
        // loader owns it and this one only reads the stream
        // it was handed.
        if !shared {
            let recorded = loaded.identity
            let trusted = identity != nil && recorded != nil
                && recorded!.matches(identity!)
            if !trusted {
                if fileBytes > 0,
                   let handle = try? FileHandle(forWritingTo: fileURL) {
                    try? handle.truncate(atOffset: 0)
                    try? handle.close()
                }
                try? fm.removeItem(at: metaURL)
                meta = StreamCache.Meta()
                meta.identity = identity
                return
            }
        }
        meta = loaded.validated(fileBytes: fileBytes)
        if meta.identity == nil { meta.identity = identity }
        if meta != loaded {
            saveMeta()
        }
        // A tail past the recorded total is stale bytes from an
        // earlier encode; leaving it made the file longer than
        // the song it claims to hold.
        if !shared, meta.total > 0, fileBytes > meta.total,
           let handle = try? FileHandle(forWritingTo: fileURL) {
            try? handle.truncate(atOffset: UInt64(meta.total))
            try? handle.close()
        }
    }

    var cacheFileName: String { fileURL.lastPathComponent }

    /// Persist metadata only while this loader is the file's
    /// sole owner. With a successor loader already pinned on
    /// the same file, an older loader saving its stale ranges
    /// (or an identity-less record) over the successor's is
    /// exactly how a fresh entry got clobbered back into an
    /// unverified one. Deterministic order: last owner wins,
    /// earlier owners stop writing.
    private func saveMeta() {
        guard StreamCache.inUseCount(fileURL.lastPathComponent) <= 1
        else { return }
        if meta.identity == nil { meta.identity = identity }
        meta.save(to: StreamCache.metaURL(for: fileURL))
    }

    func makeAsset() -> AVURLAsset {
        var components = URLComponents(url: remoteURL, resolvingAgainstBaseURL: false)
        components?.scheme = "soda-cache"
        let asset = AVURLAsset(url: components?.url ?? remoteURL)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    /// Stop every fetch and release the in-use pin before
    /// returning. The old fire-and-forget version left queued
    /// writes able to land in a successor loader's file (same
    /// song, same cache name) after recovery had discarded it,
    /// and left the pin held while the successor decided
    /// whether the file was safe to discard.
    func invalidate() {
        let work = { [self] in
            for entry in pending.values { entry.task?.cancel() }
            pending.removeAll()
            session?.invalidateAndCancel()
            session = nil
            saveMeta()
            releasePin()
        }
        if DispatchQueue.getSpecific(key: Self.queueKey) != nil {
            work()
        } else {
            queue.sync(execute: work)
        }
    }

    // MARK: AVAssetResourceLoaderDelegate

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        let dataRequest = loadingRequest.dataRequest
        let start = max(0, dataRequest?.requestedOffset ?? 0)
        let toEnd = dataRequest?.requestsAllDataToEndOfResource ?? false
        let length = toEnd ? Int64.max
                           : max(0, Int64(dataRequest?.requestedLength ?? 2))
        // A request for content information only, with the total
        // already known, needs no fetch at all.
        if dataRequest == nil, meta.total > 0 {
            fillContentInfo(loadingRequest)
            loadingRequest.finishLoading()
            return true
        }
        let entry = Pending(request: loadingRequest, start: start, length: length, toEnd: toEnd)
        pending[ObjectIdentifier(loadingRequest)] = entry
        // Serve the contiguous cached prefix first and fetch only
        // the remainder: re-downloading bytes already on disk
        // wasted the buffer that keeps playback alive on a weak
        // network, and every extra byte was another chance to
        // drop mid-song. A short read against the recorded
        // range (the file lost bytes the metadata still claims)
        // simply moves the fetch start back to the last byte
        // actually served; the remainder is fetched and the
        // loading request continues, instead of failing a song
        // whose missing bytes are one range request away.
        let wantedEnd: Int64
        if toEnd {
            wantedEnd = meta.total > 0 ? meta.total : Int64.max
        } else {
            let sum = start.addingReportingOverflow(length)
            wantedEnd = sum.overflow ? Int64.max : sum.partialValue
        }
        if let range = meta.ranges.first(where: { $0[0] <= start && $0[1] > start }) {
            let cachedEnd = min(range[1], wantedEnd)
            if cachedEnd > start, let dataRequest {
                fillContentInfo(loadingRequest)
                let served = serveFromFile(dataRequest, start: start, end: cachedEnd)
                entry.delivered = served
                entry.fetchStart = start + served
                if served >= wantedEnd - start {
                    finish(entry, error: nil)
                    return true
                }
                // Cached bytes already reach the end of the
                // resource; asking the network past it only
                // earns a range error and a retry loop.
                if meta.total > 0, start + served >= meta.total {
                    finish(entry, error: nil)
                    return true
                }
            }
        }
        startFetch(entry)
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        if let entry = pending.removeValue(forKey: ObjectIdentifier(loadingRequest)) {
            entry.task?.cancel()
        }
    }

    private func fillContentInfo(_ loadingRequest: AVAssetResourceLoadingRequest) {
        guard let info = loadingRequest.contentInformationRequest, meta.total > 0 else { return }
        info.contentLength = meta.total
        info.isByteRangeAccessSupported = true
        if let type = meta.contentType {
            info.contentType = type
        } else if let uti = UTType(filenameExtension: fileURL.pathExtension) {
            info.contentType = uti.identifier
        }
    }

    /// Bytes actually served; a short read must be reported
    /// honestly or the fetch resumes past a gap in the file.
    private func serveFromFile(_ dataRequest: AVAssetResourceLoadingDataRequest,
                               start: Int64, end: Int64) -> Int64 {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return 0 }
        defer { try? handle.close() }
        var offset = start
        while offset < end {
            let chunk = min(Int64(256 * 1024), end - offset)
            try? handle.seek(toOffset: UInt64(offset))
            guard let data = try? handle.read(upToCount: Int(chunk)), !data.isEmpty else {
                break
            }
            dataRequest.respond(with: data)
            offset += Int64(data.count)
        }
        return offset - start
    }

    // MARK: Network fetch

    private func startFetch(_ entry: Pending) {
        entry.totalAttempts += 1
        entry.awaitingRetry = false
        entry.sawResponse = false
        entry.rangeEnd = nil
        entry.deliveredAtAttemptStart = entry.delivered
        // Nothing left to fetch: the wanted bytes already reach
        // the end of the resource. Asking past it earns a range
        // error, and retrying that looped before failing a song
        // that was in fact fully delivered.
        if meta.total > 0, entry.fetchStart >= meta.total {
            let reached = entry.wantedStart + entry.delivered >= meta.total
            finish(entry, error: reached ? nil : URLError(.badServerResponse))
            return
        }
        var request = URLRequest(url: remoteURL, timeoutInterval: 60)
        var headers = StreamCache.headers(for: remoteURL)
        if entry.headerVariant >= 1 {
            headers["User-Agent"] =
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"
            if let host = remoteURL.host {
                headers["Referer"] = "https://\(host)/"
            }
        }
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        if entry.headerVariant >= 2 {
            // No Range at all: some CDNs 403 ranged requests
            // from unknown clients but serve the whole body;
            // the verdict's skip maths places the bytes.
        } else if entry.toEnd || entry.wantedLength == Int64.max {
            request.setValue("bytes=\(entry.fetchStart)-", forHTTPHeaderField: "Range")
        } else {
            var end = entry.wantedStart + entry.wantedLength - 1
            if meta.total > 0 { end = min(end, meta.total - 1) }
            end = max(end, entry.fetchStart)
            request.setValue(
                "bytes=\(entry.fetchStart)-\(end)",
                forHTTPHeaderField: "Range")
        }
        if session == nil {
            let config = URLSessionConfiguration.default
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            // Wi-Fi/cellular handover instead of a hard drop when
            // the network path changes mid-song.
            config.multipathServiceType = .handover
            config.timeoutIntervalForRequest = 30
            // Serial delegate queue: data chunks must reach the
            // cache queue in arrival order, never reordered by
            // concurrent delegate delivery.
            let delegateQueue = OperationQueue()
            delegateQueue.maxConcurrentOperationCount = 1
            session = URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
        }
        guard let task = session?.dataTask(with: request) else {
            finish(entry, error: URLError(.cannotConnectToHost))
            return
        }
        entry.task = task
        task.resume()
    }

    private func entry(for task: URLSessionTask) -> Pending? {
        pending.values.first { $0.task === task }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        queue.async { [weak self] in
            guard let self, let entry = entry(for: dataTask) else {
                completionHandler(.cancel)
                return
            }
            guard let http = response as? HTTPURLResponse else {
                completionHandler(.cancel)
                retryOrFinish(entry, error: URLError(.badServerResponse))
                return
            }
            // A page, playlist or JSON body behind a 200 is
            // not stream bytes: fail this address at once so
            // the player re-resolves, instead of writing the
            // body into the cache and recording its length
            // as a complete song. Nothing is recorded in the
            // metadata before this check.
            guard StreamCache.isPlayableMIME(http.mimeType) else {
                completionHandler(.cancel)
                finish(entry, error: URLError(.badServerResponse))
                return
            }
            // One verdict decides placement before any byte is
            // accepted: status, Content-Range shape, and the
            // gap check all live in the pure function, so a
            // malformed or misplaced partial response can never
            // be written into the file or delivered at the
            // wrong offset.
            let verdict = StreamCache.verdict(
                statusCode: http.statusCode,
                contentRange: http.value(forHTTPHeaderField: "Content-Range"),
                expectedLength: http.expectedContentLength,
                fetchStart: entry.fetchStart)
            switch verdict {
            case .failFast:
                completionHandler(.cancel)
                // A 403 may be the headers, not the address:
                // retry with variants before failing the item
                // into a whole-song re-resolve.
                if http.statusCode == 403, entry.headerVariant < 2,
                   entry.totalAttempts < StreamCache.maxTotalFetchAttempts,
                   entry.delivered == 0 {
                    entry.headerVariant += 1
                    entry.fetchStart = entry.wantedStart
                    entry.sawResponse = false
                    entry.awaitingRetry = true
                    queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                        guard let self,
                              self.pending[ObjectIdentifier(entry.request)] === entry
                        else { return }
                        self.startFetch(entry)
                    }
                } else {
                    finish(entry, error: URLError(.badServerResponse))
                }
            case .retry:
                completionHandler(.cancel)
                retryOrFinish(entry, error: URLError(.badServerResponse))
            case .accept(let writeOffset, let skip, let total, let rangeEnd):
                if total > 0, meta.total > 0, meta.total != total {
                    // A different encode of the same song: cached
                    // bytes no longer line up. Starting the file
                    // over is only safe while nothing from the
                    // old encode has been delivered and no other
                    // request is reading it; otherwise fail so
                    // the player re-resolves and discards cleanly
                    // instead of truncating a file in use.
                    guard entry.delivered == 0, pending.count == 1 else {
                        completionHandler(.cancel)
                        finish(entry, error: URLError(.badServerResponse))
                        return
                    }
                    meta = StreamCache.Meta()
                    meta.identity = identity
                    if let handle = try? FileHandle(forWritingTo: fileURL) {
                        try? handle.truncate(atOffset: 0)
                        try? handle.close()
                    }
                }
                if total > 0 { meta.total = total }
                // First audio label wins: a resume answered by
                // another node under a different label must
                // not relabel bytes already in the file.
                if meta.contentType == nil,
                   let mime = http.mimeType, mime.hasPrefix("audio/"),
                   let uti = UTType(mimeType: mime) {
                    meta.contentType = uti.identifier
                }
                entry.sawResponse = true
                entry.writeOffset = writeOffset
                entry.skip = skip
                entry.rangeEnd = rangeEnd
                entry.metaSavedAtOffset = writeOffset
                saveMeta()
                fillContentInfo(entry.request)
                completionHandler(.allow)
            }
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        queue.async { [weak self] in
            guard let self, let entry = entry(for: dataTask) else { return }
            // Clamp to what this response may legitimately
            // carry: its Content-Range end and the recorded
            // total. Extra bytes past either used to be written
            // and delivered, stretching the file past the song
            // and feeding the player bytes beyond the resource.
            var allowed = Int64(data.count)
            if let rangeEnd = entry.rangeEnd {
                allowed = min(allowed, max(0, rangeEnd - entry.writeOffset + 1))
            }
            if meta.total > 0 {
                allowed = min(allowed, max(0, meta.total - entry.writeOffset))
            }
            guard allowed > 0 else { return }
            let chunk = Data(data.prefix(Int(allowed)))
            var wrote = false
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                do {
                    try handle.seek(toOffset: UInt64(entry.writeOffset))
                    try handle.write(contentsOf: chunk)
                    wrote = true
                } catch { wrote = false }
                try? handle.close()
            }
            // Only bytes that landed are recorded; a failed
            // write still delivers for playback but leaves a
            // gap in the ranges, so the file is never marked
            // complete over a hole.
            if wrote {
                meta.add(entry.writeOffset, entry.writeOffset + Int64(chunk.count))
            }
            entry.writeOffset += Int64(chunk.count)
            if entry.writeOffset - entry.metaSavedAtOffset >= 1024 * 1024 {
                entry.metaSavedAtOffset = entry.writeOffset
                saveMeta()
            }

            var deliverable = chunk
            if entry.skip > 0 {
                let skipped = min(entry.skip, Int64(chunk.count))
                entry.skip -= skipped
                deliverable = Data(chunk.dropFirst(Int(skipped)))
            }
            var remaining = Int64.max
            if !entry.toEnd {
                remaining = entry.wantedLength - entry.delivered
            }
            if meta.total > 0 {
                remaining = min(remaining,
                                meta.total - entry.wantedStart - entry.delivered)
            }
            if Int64(deliverable.count) > remaining {
                deliverable = Data(deliverable.prefix(Int(max(remaining, 0))))
            }
            if !deliverable.isEmpty, let dataRequest = entry.request.dataRequest {
                dataRequest.respond(with: deliverable)
                entry.delivered += Int64(deliverable.count)
            } else if entry.request.dataRequest == nil {
                // Information-only request: count the bytes so
                // completion can tell a real answer from a drop.
                entry.delivered += Int64(deliverable.count)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        queue.async { [weak self] in
            guard let self, let entry = entry(for: task) else { return }
            saveMeta()
            if let error, (error as? URLError)?.code == .cancelled {
                // Cancelling a bad response to retry it also
                // lands here; that entry is still alive and its
                // scheduled resume must not be thrown away.
                if !entry.awaitingRetry {
                    pending.removeValue(forKey: ObjectIdentifier(entry.request))
                }
                return
            }
            // A clean close short of the recorded total is a
            // dropped stream, not the end of the song: treating
            // it as success made the item "finish" halfway and
            // the queue cut away. Resume from the last byte.
            // A bounded request that reaches the end of the
            // resource is satisfied even when it asked past it.
            let reachedResourceEnd = meta.total > 0
                && entry.wantedStart + entry.delivered >= meta.total
            let reachedEnd = entry.toEnd
                ? (meta.total <= 0 || reachedResourceEnd)
                : (entry.delivered >= entry.wantedLength
                   || reachedResourceEnd)
            // A clean close that delivered nothing (an empty
            // 200, a body that never arrived) is not the end
            // of the song: finishing successfully handed the
            // player an empty resource it could only fail on,
            // with no retry left in this loader.
            let satisfied = error == nil && entry.sawResponse
                && reachedEnd
                && (entry.delivered > 0 || entry.wantedLength == 0)
            if satisfied {
                finish(entry, error: nil)
            } else {
                retryOrFinish(entry, error: error ?? URLError(.networkConnectionLost))
            }
        }
    }

    /// Resume a dropped fetch from the last delivered byte, a
    /// few times with backoff, before the loading request is
    /// allowed to fail. Only a stream that keeps dying reaches
    /// the player as an error and triggers a re-resolve.
    private func retryOrFinish(_ entry: Pending, error: Error) {
        guard pending[ObjectIdentifier(entry.request)] === entry else { return }
        let decision = StreamCache.retryDecision(
            attempts: entry.attempts,
            progressedBytes: entry.delivered - entry.deliveredAtAttemptStart,
            totalAttempts: entry.totalAttempts)
        entry.attempts = decision.attempts
        guard decision.shouldRetry else {
            finish(entry, error: error)
            return
        }
        // Resume exactly where delivery stopped: bytes already
        // served from cache or network are never re-fetched,
        // and the gap a truncated stream left is filled first.
        entry.fetchStart = entry.wantedStart + entry.delivered
        entry.sawResponse = false
        entry.awaitingRetry = true
        let delay = min(0.4 * Double(entry.attempts), 2.0)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self,
                  self.pending[ObjectIdentifier(entry.request)] === entry
            else { return }
            self.startFetch(entry)
        }
    }

    private func finish(_ entry: Pending, error: Error?) {
        pending.removeValue(forKey: ObjectIdentifier(entry.request))
        saveMeta()
        if let error {
            entry.request.finishLoading(with: error)
        } else {
            entry.request.finishLoading()
        }
    }
}
