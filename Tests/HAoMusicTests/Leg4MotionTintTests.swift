import XCTest
@testable import HAoMusic

/// Leg 4: dynamic artwork tint (item 5), detail hero scroll motion
/// (item 2) and cover-flight identity (item 1). Pure derivations only
/// — no singletons, no views, no localized strings.
final class Leg4MotionTintTests: XCTestCase {

    // MARK: - Dynamic tint: purple never survives

    func testPurpleHuesArePushedOutOfTheBand() {
        for step in 0...100 {
            let hue = Double(step) / 100
            let adjusted = DynamicArtworkTint.hueOutsidePurpleBand(hue)
            XCTAssertFalse(
                DynamicArtworkTint.purpleBand.contains(adjusted),
                "hue \(hue) stayed purple at \(adjusted)")
        }
    }

    func testPurpleHalvesLandOnBlueAndPink() {
        XCTAssertEqual(DynamicArtworkTint.hueOutsidePurpleBand(0.72), 0.66, accuracy: 0.0001)
        XCTAssertEqual(DynamicArtworkTint.hueOutsidePurpleBand(0.86), 0.92, accuracy: 0.0001)
    }

    func testNonPurpleHuesPassThrough() {
        for hue in [0.0, 0.08, 0.33, 0.58, 0.66, 0.92, 0.99] {
            XCTAssertEqual(DynamicArtworkTint.hueOutsidePurpleBand(hue), hue, accuracy: 0.0001)
        }
    }

    // MARK: - Palette extraction off the main thread

    /// `extractAsync` samples off the main thread, coalesces per
    /// key, and leaves the result in the cache for synchronous
    /// readers. A solid red cover must come back red-hued.
    @MainActor
    func testExtractAsync_CachesAndMatchesSync() async throws {
        // 16x16 solid red PNG (RGB 255,0,0).
        let data = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAF0lEQVR4nGP8z0AaYCJR/aiGUQ1DSAMAQC4BH2bjRnMAAAAASUVORK5CYII="))
        let image = try XCTUnwrap(PlatformImage(data: data))
        let key = "palette-async-test-\(UUID().uuidString)"
        XCTAssertNil(ArtworkPalette.cachedColors(forKey: key))
        let colors = await ArtworkPalette.extractAsync(from: image, cacheKey: key)
        XCTAssertEqual(colors.primaryHue, 0, accuracy: 0.05)
        XCTAssertEqual(ArtworkPalette.cachedColors(forKey: key), colors)
        XCTAssertEqual(ArtworkPalette.extract(from: image, cacheKey: key), colors)
    }

    // MARK: - Dynamic tint: saturation pressed, brightness pinned

    func testSaturationIsPressedForBothSchemes() {
        let light = DynamicArtworkTint.make(hue: 0.0, saturation: 1, brightness: 1,
                                            darkScheme: false)
        let dark = DynamicArtworkTint.make(hue: 0.0, saturation: 1, brightness: 1,
                                           darkScheme: true)
        XCTAssertEqual(light?.saturation ?? 0, 0.55, accuracy: 0.0001)
        XCTAssertEqual(dark?.saturation ?? 0, 0.62, accuracy: 0.0001)
    }

    func testBrightnessStaysInReadableBands() {
        for brightness in [0.1, 0.3, 0.5, 0.8, 1.0] {
            let light = DynamicArtworkTint.make(hue: 0.58, saturation: 0.8,
                                                brightness: brightness, darkScheme: false)
            let dark = DynamicArtworkTint.make(hue: 0.58, saturation: 0.8,
                                               brightness: brightness, darkScheme: true)
            XCTAssertTrue((0.42...0.60).contains(light?.brightness ?? -1),
                          "light brightness \(light?.brightness ?? -1) for cover \(brightness)")
            XCTAssertTrue((0.68...0.88).contains(dark?.brightness ?? -1),
                          "dark brightness \(dark?.brightness ?? -1) for cover \(brightness)")
        }
    }

    func testNeutralCoversKeepTheChosenAccent() {
        XCTAssertNil(DynamicArtworkTint.make(hue: 0.58, saturation: 0.05,
                                             brightness: 0.5, darkScheme: false))
        XCTAssertNil(DynamicArtworkTint.make(hue: 0.58, saturation: 0.8,
                                             brightness: 0.03, darkScheme: true))
        XCTAssertNotNil(DynamicArtworkTint.make(hue: 0.58, saturation: 0.2,
                                                brightness: 0.5, darkScheme: false))
    }

    func testTintHexMatchesComponents() {
        let tint = DynamicArtworkTint(hue: 0, saturation: 1, brightness: 1)
        XCTAssertEqual(tint.hex, "#FF0000")
        XCTAssertEqual(tint.red, 1, accuracy: 0.0001)
        XCTAssertEqual(tint.green, 0, accuracy: 0.0001)
        XCTAssertEqual(tint.blue, 0, accuracy: 0.0001)
    }

    // MARK: - Hero scroll motion

    func testProgressClamps() {
        XCTAssertEqual(DetailHeroMotionMath.progress(delta: -50, collapseDistance: 380), 0)
        XCTAssertEqual(DetailHeroMotionMath.progress(delta: 0, collapseDistance: 380), 0)
        XCTAssertEqual(DetailHeroMotionMath.progress(delta: 190, collapseDistance: 380), 0.5,
                       accuracy: 0.0001)
        XCTAssertEqual(DetailHeroMotionMath.progress(delta: 900, collapseDistance: 380), 1)
        XCTAssertEqual(DetailHeroMotionMath.progress(delta: 100, collapseDistance: 0), 0)
    }

    func testCoverShrinksBlursAndFadesWhileCollapsing() {
        XCTAssertEqual(DetailHeroMotionMath.coverScale(delta: 0, collapseDistance: 380), 1,
                       accuracy: 0.0001)
        XCTAssertEqual(DetailHeroMotionMath.coverScale(delta: 380, collapseDistance: 380), 0.82,
                       accuracy: 0.0001)
        XCTAssertEqual(DetailHeroMotionMath.coverBlur(delta: 0, collapseDistance: 380), 0,
                       accuracy: 0.0001)
        XCTAssertGreaterThan(DetailHeroMotionMath.coverBlur(delta: 380, collapseDistance: 380), 0)
        XCTAssertLessThan(DetailHeroMotionMath.coverOpacity(delta: 380, collapseDistance: 380), 1)
        XCTAssertGreaterThan(DetailHeroMotionMath.coverOpacity(delta: 380, collapseDistance: 380), 0)
    }

    func testOverscrollStretchesWithoutBlur() {
        XCTAssertGreaterThan(DetailHeroMotionMath.coverScale(delta: -100, collapseDistance: 380), 1)
        XCTAssertLessThanOrEqual(DetailHeroMotionMath.coverScale(delta: -500, collapseDistance: 380), 1.18)
        XCTAssertEqual(DetailHeroMotionMath.coverBlur(delta: -100, collapseDistance: 380), 0,
                       accuracy: 0.0001)
        XCTAssertEqual(DetailHeroMotionMath.parallaxOffset(delta: -100, collapseDistance: 380), 0,
                       accuracy: 0.0001)
    }

    func testParallaxLagsAndCaps() {
        XCTAssertEqual(DetailHeroMotionMath.parallaxOffset(delta: 100, collapseDistance: 380), 28,
                       accuracy: 0.0001)
        XCTAssertEqual(DetailHeroMotionMath.parallaxOffset(delta: 900, collapseDistance: 380),
                       380 * 0.28, accuracy: 0.0001)
    }

    func testTitleHandoverIsMirrored() {
        XCTAssertEqual(DetailHeroMotionMath.heroTitleOpacity(progress: 0), 1, accuracy: 0.0001)
        XCTAssertEqual(DetailHeroMotionMath.navigationTitleOpacity(progress: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(DetailHeroMotionMath.heroTitleOpacity(progress: 1), 0, accuracy: 0.0001)
        XCTAssertEqual(DetailHeroMotionMath.navigationTitleOpacity(progress: 1), 1, accuracy: 0.0001)
        // Mid-collapse both are partway: no frame with neither title.
        let mid: CGFloat = 0.7
        XCTAssertGreaterThan(DetailHeroMotionMath.heroTitleOpacity(progress: mid), 0)
        XCTAssertGreaterThan(DetailHeroMotionMath.navigationTitleOpacity(progress: mid), 0)
    }

    // MARK: - Cover flight identity

    func testFlightKeyIgnoresSizeQuery() {
        let card = CoverFlightKey.key(for: "https://p1.music.126.net/abc/cover.jpg?param=384y384")
        let hero = CoverFlightKey.key(for: "https://p1.music.126.net/abc/cover.jpg?param=1536y1536")
        XCTAssertNotNil(card)
        XCTAssertEqual(card, hero)
    }

    func testFlightKeyDistinguishesCoversAndRejectsJunk() {
        XCTAssertNotEqual(
            CoverFlightKey.key(for: "https://p1.music.126.net/abc/one.jpg"),
            CoverFlightKey.key(for: "https://p1.music.126.net/abc/two.jpg"))
        XCTAssertNil(CoverFlightKey.key(for: nil as String?))
        XCTAssertNil(CoverFlightKey.key(for: ""))
        XCTAssertNil(CoverFlightKey.key(for: "not a url"))
    }

    @MainActor
    func testFlightStartsFromHeroOnlyWithFreshSource() {
        let store = CoverFlightStore()
        let key = "https://p1.music.126.net/abc/cover.jpg"
        // No registered card: ordinary push, no flight.
        store.beginFromHero(key: key, coverURL: nil,
                            targetFrame: CGRect(x: 40, y: 120, width: 300, height: 300))
        XCTAssertNil(store.flight)
        // A card on screen moments ago: the hero landing flies it.
        store.registerSource(key: key, coverURL: nil,
                             frame: CGRect(x: 20, y: 200, width: 150, height: 150),
                             circular: false)
        store.beginFromHero(key: key, coverURL: nil,
                            targetFrame: CGRect(x: 40, y: 120, width: 300, height: 300))
        XCTAssertEqual(store.flight?.targetFrame,
                       CGRect(x: 40, y: 120, width: 300, height: 300))
    }

    @MainActor
    func testFlightPrefersVisibleTabSourceAndFiresOnce() {
        let store = CoverFlightStore()
        let key = "https://p1.music.126.net/abc/shared.jpg"
        let hiddenFrame = CGRect(x: 20, y: 200, width: 150, height: 150)
        let visibleFrame = CGRect(x: 220, y: 200, width: 150, height: 150)
        // Same cover in two places: the hidden tab registers last
        // and must not win over the visible tab's card.
        store.registerSource(key: key, coverURL: nil, frame: visibleFrame,
                             circular: false, sourceID: UUID(), isVisibleTab: true)
        store.registerSource(key: key, coverURL: nil, frame: hiddenFrame,
                             circular: false, sourceID: UUID(), isVisibleTab: false)
        store.beginFromHero(key: key, coverURL: nil,
                            targetFrame: CGRect(x: 40, y: 120, width: 300, height: 300))
        XCTAssertEqual(store.flight?.sourceFrame, visibleFrame)
        // The push keeps reporting the source frame and the hero
        // keeps reporting on scroll: no second flight for this key.
        store.cancel()
        store.registerSource(key: key, coverURL: nil, frame: visibleFrame,
                             circular: false, sourceID: UUID(), isVisibleTab: true)
        store.beginFromHero(key: key, coverURL: nil,
                            targetFrame: CGRect(x: 40, y: 120, width: 300, height: 300))
        XCTAssertNil(store.flight)
    }

    func testDuplicateDestinationStacksDetailAndReportsOthers() {
        var path: [Destination] = [.recents]
        XCTAssertFalse(path.appendIfNotCurrent(.recents))
        XCTAssertEqual(path, [.recents])
        XCTAssertTrue(path.appendIfNotCurrent(.album(7, nil)))
        // A detail page opened again stacks, as its card does.
        XCTAssertTrue(path.appendIfNotCurrent(.album(7, nil)))
        XCTAssertEqual(path.count, 3)
    }
}
