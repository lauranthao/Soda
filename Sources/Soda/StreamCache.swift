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

    /// Cache identity is the song plus the requested tier: the
    /// remote address itself is signed and changes per resolve,
    /// so it cannot be the key.
    static func key(songID: String, tier: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in (songID + "|" + tier).utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    static func fileURL(songID: String, tier: String, ext: String) -> URL {
        directory.appendingPathComponent("\(key(songID: songID, tier: tier)).\(ext)")
    }

    static func metaURL(for file: URL) -> URL {
        file.appendingPathExtension("meta")
    }

    /// A fully cached file for this song and tier, if one exists.
    static func completeFile(songID: String, tier: String) -> URL? {
        let prefix = key(songID: songID, tier: tier) + "."
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name.hasPrefix(prefix) && !name.hasSuffix(".meta") {
            let file = directory.appendingPathComponent(name)
            if let meta = Meta.load(from: metaURL(for: file)), meta.isComplete {
                return file
            }
        }
        return nil
    }

    /// Register a whole file downloaded ahead of time (the next
    /// song staged before the seam) as a complete cache entry,
    /// so replaying it later needs no network either. A hard
    /// link keeps this free of a second copy.
    static func adopt(file: URL, songID: String, tier: String) {
        let ext = file.pathExtension.isEmpty ? "mp3" : file.pathExtension
        let dest = fileURL(songID: songID, tier: tier, ext: ext)
        guard dest.path != file.path else { return }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard bytes > 0 else { return }
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.linkItem(at: file, to: dest)
        } catch {
            guard (try? FileManager.default.copyItem(at: file, to: dest)) != nil else { return }
        }
        var meta = Meta()
        meta.total = bytes
        meta.ranges = [[0, bytes]]
        meta.save(to: metaURL(for: dest))
    }

    /// Keep the cache bounded; oldest entries go first. Files in
    /// `keep` (the song playing now) are never removed.
    static func prune(limitBytes: Int64 = 500 * 1024 * 1024, keep: Set<String> = []) {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
        var entries: [(name: String, bytes: Int64, modified: Date)] = []
        var total: Int64 = 0
        for name in names where !name.hasSuffix(".meta") {
            let path = directory.appendingPathComponent(name).path
            let attrs = try? fm.attributesOfItem(atPath: path)
            let bytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let modified = (attrs?[.modificationDate] as? Date) ?? .distantPast
            entries.append((name, bytes, modified))
            total += bytes
        }
        guard total > limitBytes else { return }
        for entry in entries.sorted(by: { $0.modified < $1.modified }) {
            if total <= limitBytes { break }
            if keep.contains(entry.name) { continue }
            let file = directory.appendingPathComponent(entry.name)
            try? fm.removeItem(at: file)
            try? fm.removeItem(at: metaURL(for: file))
            total -= entry.bytes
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
        }
        return headers
    }

    struct Meta: Codable {
        var total: Int64 = 0
        var contentType: String?
        /// Half-open byte ranges present in the file, sorted.
        var ranges: [[Int64]] = []

        var isComplete: Bool {
            total > 0 && ranges.count == 1 && ranges[0].count == 2
                && ranges[0][0] == 0 && ranges[0][1] >= total
        }

        func covers(_ start: Int64, _ end: Int64) -> Bool {
            ranges.contains { $0.count == 2 && $0[0] <= start && $0[1] >= end }
        }

        mutating func add(_ start: Int64, _ end: Int64) {
            guard end > start else { return }
            ranges = ranges.filter { $0.count == 2 && $0[1] > $0[0] && $0[0] >= 0 }
            ranges.append([start, end])
            ranges.sort { $0[0] < $1[0] }
            var merged: [[Int64]] = []
            for range in ranges {
                if let last = merged.last, range[0] <= last[1] {
                    merged[merged.count - 1][1] = max(last[1], range[1])
                } else {
                    merged.append(range)
                }
            }
            ranges = merged
        }

        static func load(from url: URL) -> Meta? {
            guard let data = try? Data(contentsOf: url),
                  var meta = try? JSONDecoder().decode(Meta.self, from: data)
            else { return nil }
            // Damaged metadata must not crash range maths or mark
            // a partial file complete.
            meta.ranges = meta.ranges.filter {
                $0.count == 2 && $0[0] >= 0 && $0[1] > $0[0]
            }
            if meta.total < 0 { meta.total = 0 }
            return meta
        }

        func save(to url: URL) {
            if let data = try? JSONEncoder().encode(self) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}

/// Resource loader behind one playing item. The player retains
/// it for as long as the item can be asked for bytes.
final class StreamCacheLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate {
    private let remoteURL: URL
    private let fileURL: URL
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
        var awaitingRetry = false

        init(request: AVAssetResourceLoadingRequest, start: Int64, length: Int64, toEnd: Bool) {
            self.request = request
            self.wantedStart = start
            self.wantedLength = length
            self.toEnd = toEnd
            self.fetchStart = start
        }
    }

    init(remoteURL: URL, songID: String, tier: String, discardExisting: Bool = false) {
        self.remoteURL = remoteURL.httpsUpgraded
        let allowed = Set(["mp3", "flac", "m4a", "aac", "ogg", "wav", "ape"])
        var ext = remoteURL.pathExtension.lowercased()
        if !allowed.contains(ext) { ext = "mp3" }
        self.fileURL = StreamCache.fileURL(songID: songID, tier: tier, ext: ext)
        self.meta = StreamCache.Meta.load(from: StreamCache.metaURL(for: fileURL)) ?? StreamCache.Meta()
        super.init()
        if discardExisting {
            // Recovery resolved a fresh address because the old
            // stream died or was a truncated preview. Keeping the
            // old bytes (whose recorded total is the preview
            // length) made the new item replay the same short
            // file and die at the same spot until attempts ran
            // out and the queue skipped or stopped.
            try? FileManager.default.removeItem(at: fileURL)
            try? FileManager.default.removeItem(
                at: StreamCache.metaURL(for: fileURL))
            meta = StreamCache.Meta()
        }
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            FileManager.default.createFile(atPath: fileURL.path, contents: nil)
            meta = StreamCache.Meta()
        }
    }

    var cacheFileName: String { fileURL.lastPathComponent }

    func makeAsset() -> AVURLAsset {
        var components = URLComponents(url: remoteURL, resolvingAgainstBaseURL: false)
        components?.scheme = "soda-cache"
        let asset = AVURLAsset(url: components?.url ?? remoteURL)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    func invalidate() {
        queue.async { [weak self] in
            guard let self else { return }
            for entry in pending.values { entry.task?.cancel() }
            pending.removeAll()
            session?.invalidateAndCancel()
            session = nil
        }
    }

    // MARK: AVAssetResourceLoaderDelegate

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        let dataRequest = loadingRequest.dataRequest
        let start = dataRequest?.requestedOffset ?? 0
        let toEnd = dataRequest?.requestsAllDataToEndOfResource ?? false
        let length = toEnd ? Int64.max : Int64(dataRequest?.requestedLength ?? 2)
        let end = toEnd ? meta.total : start + length
        if meta.total > 0, end > start, meta.covers(start, end),
           let dataRequest {
            fillContentInfo(loadingRequest)
            if serveFromFile(dataRequest, start: start, end: end) >= end - start {
                loadingRequest.finishLoading()
                return true
            }
            // Short read despite the recorded range: the bytes
            // already responded cannot be taken back, so finish
            // with an error and let the player re-ask cleanly
            // rather than report a truncated file as whole.
            loadingRequest.finishLoading(with: URLError(.cannotDecodeContentData))
            return true
        }
        let entry = Pending(request: loadingRequest, start: start, length: length, toEnd: toEnd)
        pending[ObjectIdentifier(loadingRequest)] = entry
        // Serve the contiguous cached prefix first and fetch only
        // the remainder: re-downloading bytes already on disk
        // wasted the buffer that keeps playback alive on a weak
        // network, and every extra byte was another chance to
        // drop mid-song.
        let wantedEnd = toEnd ? (meta.total > 0 ? meta.total : Int64.max)
                              : start + length
        if let range = meta.ranges.first(where: { $0[0] <= start && $0[1] > start }) {
            let cachedEnd = min(range[1], wantedEnd)
            if cachedEnd > start {
                fillContentInfo(loadingRequest)
                if let dataRequest {
                    let served = serveFromFile(dataRequest, start: start, end: cachedEnd)
                    entry.delivered = served
                    entry.fetchStart = start + served
                    if served >= wantedEnd - start {
                        finish(entry, error: nil)
                        return true
                    }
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
        entry.awaitingRetry = false
        var request = URLRequest(url: remoteURL, timeoutInterval: 60)
        for (field, value) in StreamCache.headers(for: remoteURL) {
            request.setValue(value, forHTTPHeaderField: field)
        }
        if entry.toEnd || entry.wantedLength == Int64.max {
            request.setValue("bytes=\(entry.fetchStart)-", forHTTPHeaderField: "Range")
        } else {
            request.setValue(
                "bytes=\(entry.fetchStart)-\(entry.wantedStart + entry.wantedLength - 1)",
                forHTTPHeaderField: "Range")
        }
        if session == nil {
            let config = URLSessionConfiguration.default
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            // Wi-Fi/cellular handover instead of a hard drop when
            // the network path changes mid-song.
            config.multipathServiceType = .handover
            config.timeoutIntervalForRequest = 30
            session = URLSession(configuration: config, delegate: self, delegateQueue: OperationQueue())
        }
        let task = session?.dataTask(with: request)
        entry.task = task
        task?.resume()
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
            guard let http = response as? HTTPURLResponse,
                  http.statusCode == 200 || http.statusCode == 206 else {
                completionHandler(.cancel)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                // 403/404/410 mean the signed address itself is
                // dead: fail fast so the player re-resolves a
                // fresh one instead of retrying a corpse.
                if code == 403 || code == 404 || code == 410 {
                    finish(entry, error: URLError(.badServerResponse))
                } else {
                    retryOrFinish(entry, error: URLError(.badServerResponse))
                }
                return
            }
            entry.sawResponse = true
            var total: Int64 = 0
            var rangeStart: Int64 = 0
            if let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
               let slash = contentRange.lastIndex(of: "/") {
                total = Int64(contentRange[contentRange.index(after: slash)...]) ?? 0
                let bounds = contentRange[..<slash].split(separator: "-")
                if let first = bounds.first {
                    rangeStart = Int64(first.filter { $0.isNumber }) ?? 0
                }
            }
            if total == 0, http.statusCode == 200 {
                total = http.expectedContentLength
            }
            if total > 0 {
                if meta.total > 0, meta.total != total {
                    // A different encode of the same song: cached
                    // bytes no longer line up, start the file over.
                    meta = StreamCache.Meta()
                    if let handle = try? FileHandle(forWritingTo: fileURL) {
                        try? handle.truncate(atOffset: 0)
                        try? handle.close()
                    }
                }
                meta.total = total
            }
            if let mime = http.mimeType, mime.hasPrefix("audio/"),
               let uti = UTType(mimeType: mime) {
                meta.contentType = uti.identifier
            }
            if http.statusCode == 206 {
                entry.writeOffset = rangeStart
                entry.skip = max(0, entry.fetchStart - rangeStart)
            } else {
                entry.writeOffset = 0
                entry.skip = entry.fetchStart
            }
            fillContentInfo(entry.request)
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        queue.async { [weak self] in
            guard let self, let entry = entry(for: dataTask) else { return }
            var wrote = false
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                do {
                    try handle.seek(toOffset: UInt64(entry.writeOffset))
                    try handle.write(contentsOf: data)
                    wrote = true
                } catch { wrote = false }
                try? handle.close()
            }
            if wrote {
                meta.add(entry.writeOffset, entry.writeOffset + Int64(data.count))
            }
            entry.writeOffset += Int64(data.count)

            var deliverable = data
            if entry.skip > 0 {
                let skipped = min(entry.skip, Int64(data.count))
                entry.skip -= skipped
                deliverable = data.dropFirst(Int(skipped))
            }
            if !entry.toEnd {
                let remaining = entry.wantedLength - entry.delivered
                if Int64(deliverable.count) > remaining {
                    deliverable = deliverable.prefix(Int(max(remaining, 0)))
                }
            }
            if !deliverable.isEmpty, let dataRequest = entry.request.dataRequest {
                dataRequest.respond(with: Data(deliverable))
                entry.delivered += Int64(deliverable.count)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        queue.async { [weak self] in
            guard let self, let entry = entry(for: task) else { return }
            meta.save(to: StreamCache.metaURL(for: fileURL))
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
            let reachedEnd = entry.toEnd
                ? (meta.total <= 0
                   || entry.wantedStart + entry.delivered >= meta.total)
                : entry.delivered >= entry.wantedLength
            let satisfied = error == nil && entry.sawResponse && reachedEnd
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
        entry.attempts += 1
        guard entry.attempts <= 6 else {
            finish(entry, error: error)
            return
        }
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
        meta.save(to: StreamCache.metaURL(for: fileURL))
        if let error {
            entry.request.finishLoading(with: error)
        } else {
            entry.request.finishLoading()
        }
    }
}
