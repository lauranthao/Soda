import CryptoKit
import XCTest

@testable import HAoMusic

/// Phase 8 R5 tests: the lock screen and the player must fetch the same
/// cover URL, so `ImageCache` downloads each cover once.
///
/// What these tests pin, and why:
/// - Same-size fetches share one download (memory hit, then disk hit): this
///   is the dedup the R5 fix relies on — every current-track surface
///   (lock screen, full player, morph cover, FM, artwork store) now
///   requests the same 1024px URL.
/// - Different-size fetches do NOT share a download: the cache keys memory,
///   disk and in-flight requests per sized URL, and `cachedVariant` only
///   delivers the other size as a preview — the exact size is still
///   downloaded. That is the measured pre-fix behaviour (1024 + 768 = two
///   downloads, two disk files, two memory entries per NetEase cover) and
///   the reason the sizes had to be unified instead of trusting the cache.
///
/// Xcode-only (Bitrise): `ImageCache` decodes through CoreGraphics and
/// hashes with CryptoKit, which the Linux toolchain does not ship. No
/// production code was copied into a harness.
final class ImageCacheCrossSizeTests: XCTestCase {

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
            client?.urlProtocol(self, didLoad: ImageCacheCrossSizeTests.pngData)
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

    /// A NetEase cover URL, the platform whose `param=` sizing makes each
    /// size a different URL (and therefore a different cache entry).
    private func coverURL(size: Int) throws -> URL {
        try XCTUnwrap("https://p1.music.126.net/AbCdEfGh1234567890.jpg".resizedImageURL(size),
                      "resizedImageURL(\(size)) must build a URL")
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

    private func makeCache(delay: TimeInterval = 0) -> ImageCache {
        StubURLProtocol.delay = delay
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: config)
        return ImageCache(directory: dir, session: session,
                          maximumDiskBytes: ImageCache.defaultMaximumDiskBytes,
                          offlineArtwork: { _ in nil })
    }

    // MARK: - Same size: one download

    func testSameCover_FetchedTwiceAt1024DownloadsOnce() async throws {
        // The lock screen and the player both request the 1024px URL now.
        let cache = makeCache()
        let url = try coverURL(size: 1024)
        let first = await cache.image(for: url)
        XCTAssertNotNil(first, "First fetch must decode")
        let second = await cache.image(for: url)
        XCTAssertNotNil(second, "Second fetch must decode")
        XCTAssertEqual(StubURLProtocol.requestCount, 1,
                       "Two fetches for one URL must share one download")
        XCTAssertEqual(try fileNames(), [diskName(for: url)],
                       "One URL must leave one disk file")
    }

    func testSameCover_ConcurrentFetchesCoalesce() async throws {
        let cache = makeCache(delay: 0.2)
        let url = try coverURL(size: 1024)
        let first = Task { await cache.image(for: url) }
        // Let the first call register its in-flight request before the
        // second call checks; the stub still sleeps 200ms, so the second
        // call must join the same request rather than start another.
        try await Task.sleep(nanoseconds: 50_000_000)
        let second = Task { await cache.image(for: url) }
        let firstImage = await first.value
        let secondImage = await second.value
        XCTAssertNotNil(firstImage)
        XCTAssertNotNil(secondImage)
        XCTAssertEqual(StubURLProtocol.requestCount, 1,
                       "Two concurrent fetches for one URL must share one request")
    }

    // MARK: - Different sizes: two downloads (the pre-fix behaviour)

    func testDifferentSizes_DownloadSeparately() async throws {
        // The old pair: player 768px, lock screen 1024px. The cache does
        // not dedup across sizes — this pins why the sizes had to be
        // unified rather than left to the cache.
        let cache = makeCache()
        let small = try coverURL(size: 768)
        let large = try coverURL(size: 1024)
        XCTAssertNotEqual(small, large, "The sized URLs must differ")
        let first = await cache.image(for: small)
        XCTAssertNotNil(first, "768px fetch must decode")
        let second = await cache.image(for: large)
        XCTAssertNotNil(second, "1024px fetch must decode")
        XCTAssertEqual(StubURLProtocol.requestCount, 2,
                       "Two sizes must cost two downloads — the cache keys per sized URL")
        XCTAssertEqual(try fileNames().count, 2,
                       "Two sizes must leave two disk files")
        XCTAssertTrue(try fileNames().contains(diskName(for: small)))
        XCTAssertTrue(try fileNames().contains(diskName(for: large)))
    }

    // MARK: - ByteDance local size fragment

    /// Qishui covers are signed: the size travels in a local
    /// fragment on every platform (iOS included), the fetch URL
    /// strips it, and it coexists with the liked-cover marker.
    func testByteDanceCover_SizeFragmentBoundsDecodeOnEveryPlatform() throws {
        let base = "https://p3.douyinpic.com/img/cover~tplv-1.image?x-expires=1&x-signature=abc"
        let sized = try XCTUnwrap(base.resizedImageURL(160))
        XCTAssertEqual(sized.localImagePixelLimit, 160)
        XCTAssertEqual(sized.imageSourceURL.absoluteString, base,
                       "The signed source URL must reach the network untouched")
        let liked = sized.markedAsLikedPlaylistCover()
        XCTAssertTrue(liked.isLikedPlaylistCover)
        XCTAssertEqual(liked.localImagePixelLimit, 160,
                       "The size token must survive the liked-cover marker")
        XCTAssertEqual(liked.imageSourceURL.absoluteString, base)
        let resizedLiked = try XCTUnwrap(
            liked.absoluteString.resizedImageURL(384))
        XCTAssertTrue(resizedLiked.isLikedPlaylistCover,
                      "Resizing must not drop the liked-cover marker")
        XCTAssertEqual(resizedLiked.localImagePixelLimit, 384)
    }

    // MARK: - URL contract: lock screen and player request one URL

    func testCoverURL_LockScreenAndPlayerShareOneURL() {
        let base = "https://p1.music.126.net/AbCdEfGh1234567890.jpg"
        // Both call sites request 1024px; the test pins that the URL
        // builder returns the identical URL for both, so the cache sees
        // one entry — and that a size mismatch would split it.
        let lockScreen = base.resizedImageURL(1024)
        let player = base.resizedImageURL(1024)
        XCTAssertNotNil(lockScreen)
        XCTAssertEqual(lockScreen, player,
                       "Lock screen and player must request the identical cover URL")
        XCTAssertNotEqual(base.resizedImageURL(768), lockScreen,
                          "A 768px player URL would be a second cache entry and a second download")
    }
}
