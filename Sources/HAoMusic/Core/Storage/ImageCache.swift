import CryptoKit
import Foundation
import ImageIO
import SwiftUI

/// Two-tier (memory + disk) image cache with in-flight request coalescing.
actor ImageCache {
    static let shared = ImageCache()
    typealias CachedImageHandler = @MainActor @Sendable (PlatformImage) -> Void

    /// 03-F11: the disk tier used to grow without bound — only the memory
    /// `NSCache` had a limit. Same shape as `AudioCache.enforce()`: a
    /// capacity plus least-recently-used eviction by mtime. 500 MB matches
    /// the audio cache default; covers are small, so this is generous and
    /// only bites after long accumulation.
    static let defaultMaximumDiskBytes: Int64 = 500 * 1_000_000

    private nonisolated(unsafe) let memory = NSCache<NSString, PlatformImage>()
    nonisolated let directory: URL
    private let session: URLSession
    private let offlineArtwork: @Sendable (URL) async -> Data?
    private var generation: UInt64 = 0
    /// 0 means unlimited, like `EngineAudioCache.limitBytes`.
    private var maximumDiskBytes: Int64
    /// Running disk-usage estimate; nil until the first scan measures
    /// it. Writes add to it, so the full directory scan only runs
    /// when usage may actually exceed the limit — not per download.
    private var diskBytesEstimate: Int64?
    /// One coalesced fetch. The actor only keeps this registry; the
    /// download, disk read and decode run in the detached task, so one
    /// slow cover never queues every other row behind it (the actor
    /// used to decode serially). `subscribers` counts the callers
    /// still waiting: when the last one is cancelled — a row scrolled
    /// past — the fetch itself is cancelled instead of finishing a
    /// download nobody will show.
    private struct Request {
        let id: UUID
        let generation: UInt64
        let task: Task<FetchOutcome, Never>
        var subscribers: Int
    }
    private struct FetchOutcome {
        let image: PlatformImage?
        /// Bytes this fetch wrote to disk (0 when it wrote nothing, or
        /// a clear invalidated the write). Noted once, by the caller
        /// that created the fetch, to keep the estimate honest.
        let writtenBytes: Int64
    }
    /// Claims a one-shot action from either of two racing paths
    /// (cancellation handler vs. normal completion): exactly one wins.
    private final class OnceClaim: @unchecked Sendable {
        private let lock = NSLock()
        private var claimed = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if claimed { return false }
            claimed = true
            return true
        }
    }
    private var inflight: [String: Request] = [:]
    /// The one directory scan allowed at a time; concurrent writers
    /// join it instead of each scanning the whole cache directory.
    private var evictionTask: (id: UUID, task: Task<Int64?, Never>)?

    init(directory: URL = HAoPaths.imageCache, session: URLSession = .shared,
         maximumDiskBytes: Int64 = ImageCache.defaultMaximumDiskBytes,
         offlineArtwork: @escaping @Sendable (URL) async -> Data? = { await ImageCache.loadOfflineArtwork(for: $0) }) {
        self.directory = directory
        self.session = session
        self.maximumDiskBytes = max(0, maximumDiskBytes)
        self.offlineArtwork = offlineArtwork
        #if os(macOS)
        // Small decoded covers for a large playlist can fit within the byte
        // budget; avoid evicting them after scrolling only a few hundred songs.
        memory.countLimit = 2_000
        #else
        memory.countLimit = 300
        #endif
        memory.totalCostLimit = 64 * 1024 * 1024
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private static func loadOfflineArtwork(for url: URL) async -> Data? {
        // Download metadata lives under the constant device scope
        // (DownloadManager.scope), not the account scope — reading the
        // account scope here never matched a single downloaded cover.
        await OfflineMetadataStore.shared.artwork(url: url, scope: DownloadManager.scope)
    }

    /// Surface local pixels before waiting for a larger version. The returned
    /// image still prefers the requested resolution, including after reconnect.
    func image(for url: URL, onCachedImage: CachedImageHandler? = nil) async -> PlatformImage? {
        let memoryKey = url.absoluteString as NSString
        if let cached = memory.object(forKey: memoryKey) {
            return cached
        }
        let key = Self.cacheKey(for: url)
        // A ByteDance URL carries its requested size in a local
        // fragment; the disk file and the network request use the bare
        // source URL so every size shares one cached response.
        let diskKey = Self.cacheKey(for: url.imageSourceURL)
        let requestGeneration = generation
        // Preview probe off the actor: stat the candidate variants and
        // decode only the first hit, instead of reading and decoding
        // every size on the actor while other rows wait.
        var exact: PlatformImage?
        if let onCachedImage {
            let probe = Task.detached(priority: .userInitiated) { [self] in
                let exact = diskImage(for: diskKey, requestedURL: url)
                return (exact: exact, preview: exact ?? cachedVariant(for: url))
            }
            let probed = await withTaskCancellationHandler {
                await probe.value
            } onCancel: {
                probe.cancel()
            }
            exact = probed.exact
            if let preview = probed.preview {
                // A liked cover's preview is composed too, so the plain cover
                // never flashes before the heart lands. Composition is
                // pixel work: keep it off the actor as well.
                let composed = await Task.detached(priority: .userInitiated) {
                    Self.likedFallback(preview, for: url) ?? preview
                }.value
                await onCachedImage(composed)
            }
        }
        guard !Task.isCancelled else { return nil }
        // Delivering the preview hops to MainActor; another caller may have
        // completed the exact request while this actor was suspended.
        if let cached = memory.object(forKey: memoryKey) { return cached }

        let task: Task<FetchOutcome, Never>
        let requestID: UUID
        let isCreator: Bool
        if var existing = inflight[key], existing.generation == requestGeneration {
            existing.subscribers += 1
            inflight[key] = existing
            task = existing.task
            requestID = existing.id
            isCreator = false
        } else {
            task = makeFetchTask(url: url, diskKey: diskKey,
                                 generation: requestGeneration, exact: exact)
            requestID = UUID()
            isCreator = true
            inflight[key] = Request(id: requestID, generation: requestGeneration,
                                    task: task, subscribers: 1)
        }
        // Each subscriber leaves exactly once: whichever of the
        // cancellation handler and the completion path claims first.
        // Checking `Task.isCancelled` instead would double-leave when
        // cancellation lands just after completion — and the second
        // leave could cancel a fresh request for the same cover.
        let leaveClaim = OnceClaim()
        let outcome = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            // Last subscriber gone: stop the download/decode.
            if leaveClaim.claim() {
                Task { await self.leave(key: key, id: requestID,
                                        cancelIfLast: true) }
            }
        }
        // The creator notes the write, even when it was cancelled
        // after the file landed: it is the one subscriber that is
        // guaranteed to run this path exactly once per fetch.
        if isCreator, outcome.writtenBytes > 0 {
            await noteWritten(bytes: outcome.writtenBytes,
                              generation: requestGeneration)
        }
        if leaveClaim.claim() {
            leave(key: key, id: requestID, cancelIfLast: false)
        }
        if generation == requestGeneration, let result = outcome.image {
            memory.setObject(result, forKey: memoryKey,
                             cost: Int(result.size.width * result.size.height * 4))
        }
        if let result = outcome.image { return result }
        guard !Task.isCancelled else { return nil }
        // Do not store a smaller fallback under the requested size: a later
        // online request must still be able to fetch the full-resolution image.
        let fallback = await Task.detached(priority: .userInitiated) { [self] in
            cachedVariant(for: url)
        }.value
        return await Task.detached(priority: .userInitiated) {
            Self.likedFallback(fallback, for: url)
        }.value
    }

    /// The fetch itself, detached from the actor: disk read, offline
    /// artwork, network and decode all run concurrently with other
    /// covers instead of serialising on the actor. Cancellation is
    /// honoured between stages and inside `URLSession`.
    private func makeFetchTask(url: URL, diskKey: String,
                               generation requestGeneration: UInt64,
                               exact: PlatformImage?) -> Task<FetchOutcome, Never> {
        let directory = directory
        let session = session
        let offlineArtwork = offlineArtwork
        return Task.detached(priority: .userInitiated) { [self] in
            let fileURL = directory.appendingPathComponent(diskKey)
            var source: PlatformImage?
            var writtenBytes: Int64 = 0
            if let image = exact ?? diskImage(for: diskKey, requestedURL: url) {
                source = image
            } else if !Task.isCancelled,
                      let data = await offlineArtwork(url.imageSourceURL),
                      let image = Self.decode(data, for: url) {
                source = image
            } else if !Task.isCancelled,
                      let (data, response) = try? await session.data(from: url.imageSourceURL),
                      (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
                      let image = Self.decode(data, for: url) {
                if await isCurrentGeneration(requestGeneration) {
                    try? data.write(to: fileURL, options: .atomic)
                    // A clear may have landed between the check above
                    // and this write: drop the file again instead of
                    // letting a pre-clear image refill the cache.
                    if await isCurrentGeneration(requestGeneration) {
                        writtenBytes = Int64(data.count)
                    } else {
                        try? FileManager.default.removeItem(at: fileURL)
                    }
                }
                source = image
            }
            // A liked-playlist cover is composed here (first-track cover
            // dimmed + white heart). The disk file keeps the plain source
            // image; only the in-memory result under the marked URL is
            // composed — and every caller sharing this task gets the same
            // composed image.
            if url.isLikedPlaylistCover {
                return FetchOutcome(image: source.flatMap(Self.likedCoverComposed(from:)),
                                    writtenBytes: writtenBytes)
            }
            return FetchOutcome(image: source, writtenBytes: writtenBytes)
        }
    }

    private func isCurrentGeneration(_ candidate: UInt64) -> Bool {
        generation == candidate
    }

    /// One subscriber stopped waiting. When the last one leaves
    /// through cancellation, cancel the fetch and drop the entry so a
    /// later caller starts fresh instead of joining a dead request.
    private func leave(key: String, id: UUID, cancelIfLast: Bool) {
        guard var request = inflight[key], request.id == id else { return }
        request.subscribers -= 1
        if request.subscribers <= 0 {
            if cancelIfLast { request.task.cancel() }
            inflight[key] = nil
        } else {
            inflight[key] = request
        }
    }

    /// Records a finished disk write once per fetch and evicts if the
    /// estimate says the cache may be over its cap. The scan runs
    /// detached; this subscriber awaits it so a completed fetch
    /// leaves the disk tier within its limit, as before.
    private func noteWritten(bytes: Int64, generation: UInt64) async {
        guard self.generation == generation else { return }
        if diskBytesEstimate != nil {
            diskBytesEstimate! += bytes
        }
        await enforceDiskLimit()
    }

    private nonisolated func diskImage(for key: String, requestedURL: URL) -> PlatformImage? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(key)) else { return nil }
        return Self.decode(data, for: requestedURL)
    }

    private static func thumbnailLimit(for url: URL) -> Int? {
        if let limit = url.localImagePixelLimit { return limit }
        guard let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "param" })?.value else { return nil }
        let dimensions = value.split(separator: "y", omittingEmptySubsequences: false)
        guard dimensions.count == 2, let width = Int(dimensions[0]), let height = Int(dimensions[1]),
              width > 0, height > 0 else { return nil }
        return max(width, height)
    }

    /// The largest size any surface requests (detail heroes at
    /// 1536). URLs without a size hint — podcast artwork, avatars,
    /// signed CDN originals — decode bounded by this instead of at
    /// whatever resolution the server sent, so a 52pt row never pays
    /// for a multi-megapixel bitmap.
    private static let maximumDecodePixels = 1536

    /// A CDN size hint is not a decode limit: offline artwork and older cache
    /// variants can contain the original cover. Decode thumbnails off
    /// the actor before SwiftUI displays them, with a bounded pixel
    /// allocation, fully decoded (`ShouldCacheImmediately`) so the
    /// first display never decodes on the main thread.
    private static func decode(_ data: Data, for url: URL) -> PlatformImage? {
        decodeCapped(data, maxPixelSize: thumbnailLimit(for: url) ?? maximumDecodePixels)
    }

    /// Bounded decode for artwork fetched outside the cache (detail
    /// backgrounds, floating lyrics, widget and Live Activity
    /// thumbnails): the same thumbnail path, so no surface decodes a
    /// signed original at full resolution just to shrink it.
    nonisolated static func decodeCapped(_ data: Data, maxPixelSize limit: Int) -> PlatformImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [
            kCGImageSourceShouldCache: false,
        ] as CFDictionary), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary) else {
            // A format ImageIO will not thumbnail but the platform
            // image can still read: keep the old behaviour rather
            // than dropping the cover.
            return PlatformImage(data: data)
        }
        return platformImage(image)
    }

    private static func platformImage(_ image: CGImage) -> PlatformImage {
        #if os(macOS)
        return PlatformImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        #else
        return PlatformImage(cgImage: image)
        #endif
    }

    private static func preview(_ image: PlatformImage, for url: URL) -> PlatformImage? {
        guard let limit = thumbnailLimit(for: url) else { return image }
        #if os(macOS)
        guard let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        #else
        guard let pixels = image.cgImage else { return nil }
        #endif
        guard max(pixels.width, pixels.height) > limit else { return image }
        let scale = Double(limit) / Double(max(pixels.width, pixels.height))
        let width = max(1, Int(Double(pixels.width) * scale))
        let height = max(1, Int(Double(pixels.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(pixels, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let thumbnail = context.makeImage() else { return nil }
        #if os(macOS)
        return platformImage(thumbnail)
        #else
        return PlatformImage(cgImage: thumbnail, scale: 1, orientation: image.imageOrientation)
        #endif
    }

    /// Composes a fallback (uncached-variant) image for a liked cover. The
    /// task result itself is already composed — never run this on it, or
    /// the cover dims and the heart draws twice.
    private static func likedFallback(_ image: PlatformImage?, for url: URL) -> PlatformImage? {
        guard let image, url.isLikedPlaylistCover else { return image }
        return likedCoverComposed(from: image)
    }

    /// Composes a liked-playlist cover in code: the first-track cover dimmed
    /// 20% with a white heart on top. HAo's own heart geometry (0.4x the
    /// shorter side, centered a touch above middle, soft shadow) — the dim
    /// plus the shadow keep the white heart readable on light covers too.
    /// Returns nil if the image can't be drawn.
    private static func likedCoverComposed(from image: PlatformImage) -> PlatformImage? {
        #if os(macOS)
        guard let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        #else
        guard let pixels = image.cgImage else { return nil }
        #endif
        let width = pixels.width, height = pixels.height
        guard width > 0, height > 0 else { return nil }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(pixels, in: rect)
        context.setFillColor(CGColor(gray: 0, alpha: 0.2))
        context.fill(rect)
        let side = min(CGFloat(width), CGFloat(height)) * 0.4
        let center = CGPoint(x: rect.midX, y: rect.midY + rect.height * 0.04)
        context.setShadow(offset: CGSize(width: 0, height: -side * 0.03), blur: side * 0.08,
                          color: CGColor(gray: 0, alpha: 0.35))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.addPath(heartPath(center: center, side: side))
        context.fillPath()
        guard let composed = context.makeImage() else { return nil }
        #if os(macOS)
        return platformImage(composed)
        #else
        return PlatformImage(cgImage: composed, scale: 1, orientation: image.imageOrientation)
        #endif
    }

    /// A heart in the context's (y-up) coordinate space: the bottom tip,
    /// two lobes, back to the tip. HAo's own control points.
    private static func heartPath(center: CGPoint, side: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let cx = center.x, cy = center.y
        let hw = side / 2, hh = side / 2
        path.move(to: CGPoint(x: cx, y: cy - hh))
        path.addCurve(to: CGPoint(x: cx - hw, y: cy + hh * 0.15),
                      control1: CGPoint(x: cx - hw * 0.55, y: cy - hh * 0.55),
                      control2: CGPoint(x: cx - hw, y: cy - hh * 0.35))
        path.addCurve(to: CGPoint(x: cx, y: cy + hh * 0.35),
                      control1: CGPoint(x: cx - hw, y: cy + hh * 0.55),
                      control2: CGPoint(x: cx - hw * 0.45, y: cy + hh * 0.35))
        path.addCurve(to: CGPoint(x: cx + hw, y: cy + hh * 0.15),
                      control1: CGPoint(x: cx + hw * 0.45, y: cy + hh * 0.35),
                      control2: CGPoint(x: cx + hw, y: cy + hh * 0.55))
        path.addCurve(to: CGPoint(x: cx, y: cy - hh),
                      control1: CGPoint(x: cx + hw, y: cy - hh * 0.35),
                      control2: CGPoint(x: cx + hw * 0.55, y: cy - hh * 0.55))
        path.closeSubpath()
        return path
    }

    /// A smaller (or larger) cached size of the same cover, for the
    /// blur-up preview and the offline fallback. Runs off the actor.
    /// Memory is probed for every size first (an `NSCache` lookup);
    /// disk candidates are only stat'ed, in the order that gives the
    /// cheapest adequate preview — smallest size that still covers
    /// the request, then the largest below it — and only the first
    /// existing file is read and decoded. The old probe read and
    /// decoded up to fourteen files per miss, on the actor.
    private nonisolated func cachedVariant(for url: URL) -> PlatformImage? {
        // A liked-cover URL carries a local marker; its variants live under
        // the bare source URL (the disk file is the plain source image, and
        // a memory hit must be the source too — the caller composes exactly
        // once, so a composed variant must never come back through here).
        let url = url.removingLikedPlaylistCoverMarker()
        let sizes = [1536, 1024, 768, 640, 512, 400, 384, 320, 300, 256,
                     200, 192, 160, 144, 128, 120, 96, 80, 64, 48]
        let requested = Self.thumbnailLimit(for: url) ?? 0
        // Cheapest adequate first: ascending at-or-above the request,
        // then descending below it. The unsized original goes last —
        // it is the largest file to read for the same preview.
        let ordered = sizes.filter { $0 >= requested }.sorted()
            + sizes.filter { $0 < requested }.sorted(by: >)

        var candidates: [URL] = []
        if url.localImagePixelLimit != nil {
            // ByteDance sizes live in the local fragment; every size
            // shares the one disk file, so only memory can hold a
            // different size than the exact probe already checked.
            guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            else { return nil }
            for size in ordered {
                components.fragment = "coda-image-pixels=\(size)"
                if let candidate = components.url, candidate != url {
                    candidates.append(candidate)
                }
            }
            for candidate in candidates {
                if let image = memory.object(forKey: candidate.absoluteString as NSString),
                   let preview = Self.preview(image, for: url) { return preview }
            }
            return nil
        }

        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.queryItems?.contains(where: { $0.name == "param" }) == true else { return nil }
        let otherItems = components.queryItems?.filter { $0.name != "param" } ?? []
        for size in ordered.map(Optional.some) + [nil] {
            components.queryItems = otherItems + (size.map { [URLQueryItem(name: "param", value: "\($0)y\($0)")] } ?? [])
            if components.queryItems?.isEmpty == true { components.queryItems = nil }
            if let candidate = components.url, candidate != url {
                candidates.append(candidate)
            }
        }
        for candidate in candidates {
            if let image = memory.object(forKey: candidate.absoluteString as NSString),
               let preview = Self.preview(image, for: url) { return preview }
        }
        for candidate in candidates {
            let key = Self.cacheKey(for: candidate)
            let fileURL = directory.appendingPathComponent(key)
            guard FileManager.default.fileExists(atPath: fileURL.path) else { continue }
            if let image = diskImage(for: key, requestedURL: url) { return image }
        }
        return nil
    }

    func usage() async throws -> CacheUsage {
        let directory = directory
        return try await Task.detached(priority: .utility) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
            let bytes = files.reduce(Int64(0)) { total, file in
                total + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
            return CacheUsage(bytes: bytes)
        }.value
    }

    /// Applies a new disk cap and evicts down to it right away. The
    /// stored setting (SettingsManager.imageCacheSizeMB) flows through
    /// here on launch and whenever it changes; the 500 MB default
    /// stands until then.
    func setMaximumDiskBytes(_ bytes: Int64) async {
        maximumDiskBytes = max(0, bytes)
        diskBytesEstimate = nil
        await enforceDiskLimit()
    }

    /// Deletes least-recently-used disk images (by mtime) until usage fits
    /// `maximumDiskBytes`. The directory scan runs detached — it used
    /// to block the actor, and with it every other cover, after a
    /// write — and only one scan runs at a time. A read never
    /// triggers a scan. Files being written right now are the newest
    /// by mtime, so eviction naturally spares them.
    private func enforceDiskLimit() async {
        guard maximumDiskBytes > 0 else { return }
        if let estimate = diskBytesEstimate, estimate <= maximumDiskBytes { return }
        if let evictionTask {
            if let total = await evictionTask.task.value {
                diskBytesEstimate = total
            }
            return
        }
        let directory = directory
        let limit = maximumDiskBytes
        let task = Task.detached(priority: .utility) { () -> Int64? in
            let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Array(keys)) else { return nil }
            var entries: [(url: URL, size: Int64, modified: Date)] = []
            var total: Int64 = 0
            for url in urls {
                guard let values = try? url.resourceValues(forKeys: keys),
                      (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true else { continue }
                let size = Int64(values.fileSize ?? 0)
                entries.append((url, size, values.contentModificationDate ?? .distantPast))
                total += size
            }
            if total > limit {
                for entry in entries.sorted(by: { $0.modified < $1.modified }) {
                    guard total > limit else { break }
                    if (try? FileManager.default.removeItem(at: entry.url)) != nil { total -= entry.size }
                }
            }
            return total
        }
        let evictionID = UUID()
        evictionTask = (evictionID, task)
        if let total = await task.value {
            diskBytesEstimate = total
        }
        if evictionTask?.id == evictionID { evictionTask = nil }
    }

    /// Existing views may finish loading their image, but requests started
    /// before the clear cannot refill either disk or memory caches afterwards.
    func clear() throws {
        generation += 1
        diskBytesEstimate = 0
        memory.removeAllObjects()
        if FileManager.default.fileExists(atPath: directory.path) {
            let info = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard info.isDirectory == true, info.isSymbolicLink != true else { throw OfflineAudioError.invalidResource }
            try FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Synchronous in-memory lookup — safe off the actor (`NSCache` is
    /// thread-safe). Returns nil unless the image is resident in memory; use
    /// `image(for:)` for disk/network loads.
    nonisolated func cachedImage(for url: URL) -> PlatformImage? {
        // Hashing is only necessary for disk filenames, not hot row lookups.
        memory.object(forKey: url.absoluteString as NSString)
    }

    private static func cacheKey(for url: URL) -> String {
        let digest = Insecure.MD5.hash(data: Data(url.absoluteString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// Keep pixels bound to their source, even while SwiftUI reuses a view for a
/// different URL or a cancelled request finishes after the next one starts.
struct CachedImageState {
    private(set) var url: URL?
    private var image: PlatformImage?
    /// True while the pixels are a smaller cached variant standing in
    /// for the requested size: shown blurred, then sharpened in place
    /// when the full image lands, so covers never flash white or pop.
    private(set) var isPreview = false

    init(url: URL? = nil, image: PlatformImage? = nil, isPreview: Bool = false) {
        self.url = url
        self.image = image
        self.isPreview = isPreview
    }

    func image(for url: URL?) -> PlatformImage? {
        guard let url, self.url == url else { return nil }
        return image
    }

    mutating func finish(_ image: PlatformImage?, for url: URL, isPreview: Bool = false) {
        guard self.url == url else { return }
        // A preview never downgrades an already-sharp image.
        if isPreview, self.image != nil, !self.isPreview { return }
        self.image = image
        self.isPreview = isPreview && image != nil
    }
}

/// AsyncImage replacement backed by `ImageCache`, with a crossfade reveal.
struct CachedAsyncImage<Placeholder: View>: View {
    let url: URL?
    var animated: Bool = true
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var imageState: CachedImageState
    /// True once the loaded cover has finished fading in: the
    /// placeholder leaves the hierarchy then, not under every cover
    /// forever. It stays through the fade so the reveal still
    /// crossfades over the placeholder fill, as before.
    @State private var placeholderGone: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(url: URL?, animated: Bool = true,
         @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
        self.animated = animated
        self.placeholder = placeholder
        // Seed from the in-memory cache so a re-created view (e.g. the iOS 26
        // tab-bar accessory rebuilt on a tab switch, #46) shows already-decoded
        // artwork immediately instead of flashing the placeholder.
        let seeded = url.flatMap { ImageCache.shared.cachedImage(for: $0) }
        _imageState = State(initialValue: CachedImageState(url: url, image: seeded))
        _placeholderGone = State(initialValue: seeded != nil)
    }

    var body: some View {
        // A reused row keeps its State. Resolve an already decoded cover
        // synchronously when the URL changes, before the new task runs.
        let image = imageState.image(for: url)
            ?? url.flatMap { ImageCache.shared.cachedImage(for: $0) }
        ZStack {
            // The placeholder (a GeometryReader and a glyph) leaves
            // once the cover is in; keeping it under every loaded
            // cover cost layout on every row.
            if image == nil || !placeholderGone {
                placeholder()
            }
            if let image {
                let blurred = imageState.isPreview && imageState.url == url
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    // Blur-up: the small cached variant sits blurred and
                    // slightly overscaled (hiding blur edge bleed); the
                    // full image sharpens in place. Reduce Motion keeps
                    // the plain crossfade with no blur animation.
                    .blur(radius: blurred && !reduceMotion ? 12 : 0)
                    .scaleEffect(blurred && !reduceMotion ? 1.08 : 1)
                    .animation(animated && !reduceMotion ? AppAnimation.quick : nil, value: blurred)
                    .transition(animated && !reduceMotion ? .opacity.animation(AppAnimation.quick) : .identity)
            }
        }
        .task(id: url) {
            guard let url else {
                imageState = CachedImageState()
                placeholderGone = false
                return
            }
            // Synchronous memory hit first — no actor hop, no placeholder frame.
            let memoryHit = ImageCache.shared.cachedImage(for: url)
            if imageState.url != url || memoryHit != nil {
                imageState = CachedImageState(url: url, image: memoryHit)
            }
            if memoryHit != nil {
                placeholderGone = true
                return
            }
            placeholderGone = false
            let cached = await ImageCache.shared.image(for: url) { preview in
                guard !Task.isCancelled else { return }
                // Only a genuinely smaller variant blurs; an exact-size
                // disk hit is already sharp and must not blur-then-clear.
                imageState.finish(preview, for: url, isPreview: Self.isSmallerVariant(preview, than: url))
            }
            guard !Task.isCancelled, let cached else { return }
            imageState.finish(cached, for: url)
            // Let the fade-in (AppAnimation.quick, 0.18s) finish over
            // the placeholder, then drop it from the hierarchy.
            if animated && !reduceMotion {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled, imageState.url == url else { return }
            }
            placeholderGone = true
        }
    }
}

extension CachedAsyncImage {
    static func isSmallerVariant(_ image: PlatformImage, than url: URL) -> Bool {
        if let limit = url.localImagePixelLimit {
            return max(image.size.width, image.size.height) < CGFloat(limit)
        }
        guard let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "param" })?.value,
              let limit = value.split(separator: "y").first.flatMap({ Int($0) }) else { return false }
        return max(image.size.width, image.size.height) < CGFloat(limit)
    }
}

extension CachedAsyncImage where Placeholder == AnyView {
    /// Default placeholder: a quiet neutral fill with a music note sized to
    /// the surface — 28% of the smaller side, floored at 12pt, so a 48pt
    /// thumb gets a ~13pt note and a 230pt feature card a ~64pt one,
    /// instead of the old fixed 20pt note at every size.
    init(url: URL?, animated: Bool = true) {
        self.init(url: url, animated: animated) {
            AnyView(
                GeometryReader { proxy in
                    ZStack {
                        Rectangle().fill(Theme.Surface.placeholderFill)
                        Image(systemName: "music.note")
                            .font(.system(size: max(12, min(proxy.size.width, proxy.size.height) * 0.28), weight: .medium))
                            .foregroundStyle(.quaternary)
                    }
                }
            )
        }
    }
}
