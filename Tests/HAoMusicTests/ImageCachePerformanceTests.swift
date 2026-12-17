import CryptoKit
import XCTest

@testable import HAoMusic

/// Phase 9 tests: `ImageCache` observable performance behaviour — disk
/// growth stays bounded, in-flight requests coalesce, a clear invalidates
/// stale fetches, and a memory hit never re-fetches.
///
/// The cache's own limits are the contract under test: memory
/// `totalCostLimit` 64 MB / `countLimit` 300 (iOS), disk
/// `defaultMaximumDiskBytes` 500 MB with LRU eviction by mtime. These tests
/// pin the disk side through the public API with a stubbed `URLSession`
/// and a tiny injected `maximumDiskBytes`, so no real network is involved.
///
/// Xcode-only (Bitrise): `ImageCache` decodes through CoreGraphics /
/// AppKit/UIKit and hashes with CryptoKit, which the Linux toolchain does
/// not ship. No production code was copied into a harness.
final class ImageCachePerformanceTests: XCTestCase {

    /// A 1x1 transparent PNG (70 bytes on disk).
    private static let pngData = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!

    /// Serves `pngData` for every request through the injected session,
    /// after an optional delay. Only requests made through a session built
    /// with this class ever reach it.
    private final class StubURLProtocol: URLProtocol {
        static var delay: TimeInterval = 0
        static var requestCount = 0

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            Self.requestCount += 1
            if Self.delay > 0 { Thread.sleep(forTimeInterval: Self.delay) }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200,
                                           httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: ImageCachePerformanceTests.pngData)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private var dir: URL!

    override func setUp() {
        super.setUp()
        StubURLProtocol.delay = 0
        StubURLProtocol.requestCount = 0
        dir = HAoTestSupport.tempDirectory()
    }

    override func tearDown() {
        if let dir { HAoTestSupport.remove(dir) }
        dir = nil
        super.tearDown()
    }

    private func url(_ n: Int) -> URL {
        URL(string: "https://example.com/cover\(n).jpg")!
    }

    /// The disk filename `ImageCache` derives for a URL (MD5 hex of the
    /// absolute string — the same rule the cache uses for its disk key).
    private func diskName(for url: URL) -> String {
        Insecure.MD5.hash(data: Data(url.absoluteString.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    private func fileNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .map(\.lastPathComponent).sorted()
    }

    private func makeCache(maximumDiskBytes: Int64,
                           delay: TimeInterval = 0,
                           offlineArtwork: (@Sendable (URL) async -> Data?)? = nil) -> ImageCache {
        StubURLProtocol.delay = delay
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        return ImageCache(directory: dir, session: session,
                          maximumDiskBytes: maximumDiskBytes,
                          offlineArtwork: offlineArtwork ?? { _ in nil })
    }

    // MARK: - Disk limit + LRU eviction

    func testDiskWrite_StaysWithinLimit() async throws {
        let bytes = Self.pngData.count
        // 3 writes would exceed the limit, so each write past the second
        // must evict the oldest file first.
        let cache = makeCache(maximumDiskBytes: Int64(bytes * 3 - 1))
        for n in 1...5 {
            let image = await cache.image(for: url(n))
            XCTAssertNotNil(image, "Fetch \(n) must decode")
        }
        let usage = try await cache.usage()
        XCTAssertEqual(usage.bytes, Int64(bytes * 2),
                       "Two files must remain after LRU eviction, got \(usage.bytes) bytes")
        XCTAssertEqual(try fileNames().count, 2)
        XCTAssertTrue(try fileNames().contains(diskName(for: url(5))),
                      "The newest file must never be evicted by its own write")
    }

    func testUsage_ReportsDiskBytes() async throws {
        let cache = makeCache(maximumDiskBytes: ImageCache.defaultMaximumDiskBytes)
        for n in 1...2 {
            let image = await cache.image(for: url(n))
            XCTAssertNotNil(image)
        }
        let usage = try await cache.usage()
        XCTAssertEqual(usage.bytes, Int64(Self.pngData.count * 2))
    }

    // MARK: - In-flight coalescing

    func testInflight_CoalescesConcurrentFetches() async throws {
        let cache = makeCache(maximumDiskBytes: ImageCache.defaultMaximumDiskBytes, delay: 0.2)
        let first = Task { await cache.image(for: url(1)) }
        // Let the first call register its in-flight request before the
        // second call checks; the stub still sleeps 200ms, so the second
        // call must join the same request rather than start another.
        try await Task.sleep(nanoseconds: 50_000_000)
        let second = Task { await cache.image(for: url(1)) }
        let firstImage = await first.value
        let secondImage = await second.value
        XCTAssertNotNil(firstImage)
        XCTAssertNotNil(secondImage)
        XCTAssertEqual(StubURLProtocol.requestCount, 1,
                       "Two concurrent fetches for one URL must share one request")
    }

    // MARK: - Cancellation

    /// A row scrolled past cancels its fetch: the sole subscriber
    /// leaving cancels the download, nothing is cached, and a later
    /// caller starts a fresh request instead of joining the dead one.
    func testCancelledSoleSubscriber_StopsFetchAndRefetches() async throws {
        let cache = makeCache(maximumDiskBytes: ImageCache.defaultMaximumDiskBytes, delay: 0.3)
        let fetch = Task { await cache.image(for: url(1)) }
        try await Task.sleep(nanoseconds: 50_000_000)
        fetch.cancel()
        let cancelled = await fetch.value
        XCTAssertNil(cancelled, "A cancelled fetch must not deliver an image")
        XCTAssertNil(cache.cachedImage(for: url(1)),
                     "A cancelled fetch must not fill the memory cache")
        StubURLProtocol.delay = 0
        let retry = await cache.image(for: url(1))
        XCTAssertNotNil(retry, "A later fetch must start fresh and succeed")
        XCTAssertEqual(StubURLProtocol.requestCount, 2,
                       "The retry must be a second request, not the cancelled one")
    }

    // MARK: - Clear + generation

    func testClear_InvalidatesStaleFetch() async throws {
        let cache = makeCache(maximumDiskBytes: ImageCache.defaultMaximumDiskBytes, delay: 0.3)
        let fetch = Task { await cache.image(for: url(1)) }
        try await Task.sleep(nanoseconds: 50_000_000)
        try await cache.clear()
        let fetched = await fetch.value
        XCTAssertNotNil(fetched,
                        "The fetch itself still returns its image")
        XCTAssertNil(cache.cachedImage(for: url(1)),
                     "A fetch started before the clear must not refill memory")
        XCTAssertEqual(try fileNames().count, 0,
                       "A fetch started before the clear must not refill disk")
    }

    func testClear_RemovesDiskAndMemory() async throws {
        let cache = makeCache(maximumDiskBytes: ImageCache.defaultMaximumDiskBytes)
        let image = await cache.image(for: url(1))
        XCTAssertNotNil(image)
        XCTAssertNotNil(cache.cachedImage(for: url(1)))
        let usageBefore = try await cache.usage()
        XCTAssertEqual(usageBefore.bytes, Int64(Self.pngData.count))
        try await cache.clear()
        XCTAssertNil(cache.cachedImage(for: url(1)))
        let usageAfter = try await cache.usage()
        XCTAssertEqual(usageAfter.bytes, 0)
        XCTAssertEqual(try fileNames().count, 0)
    }

    // MARK: - Memory hit

    /// Counts `offlineArtwork` invocations from a `@Sendable` closure.
    /// File scope, not a local type: actor declarations inside a test
    /// function are a needless compile risk.
    private actor FetchCounter {
        var count = 0
        func increment() { count += 1 }
    }

    func testMemoryHit_ServesWithoutRefetch() async {
        let counter = FetchCounter()
        let cache = ImageCache(directory: dir,
                               maximumDiskBytes: ImageCache.defaultMaximumDiskBytes,
                               offlineArtwork: { [counter] _ in
                                   await counter.increment()
                                   return Self.pngData
                               })
        let first = await cache.image(for: url(1))
        XCTAssertNotNil(first)
        let second = await cache.image(for: url(1))
        XCTAssertNotNil(second)
        let count = await counter.count
        XCTAssertEqual(count, 1,
                       "The second fetch must be served from memory")
    }
}
