import Foundation
import XCTest

@testable import HAoMusic

#if os(iOS)
import CoreMotion
#endif

/// Phase 10: the hand-built duration label, the liked-
/// cover marker round-trip, the unified song-shelf column width, the
/// shake-to-rotate jolt detector, and the CoverFlow album-version Hashable
/// fix (primary #12: a tuple array can't be Hashable). Pure logic only:
/// no network, no audio, no catalog writes. @MainActor like the other
/// phase test files; awaited calls never sit inside an XCTAssert.
@MainActor
final class Phase10PolishTests: XCTestCase {

    // MARK: - I13: hand-built duration label

    func testDurationFormatsMinutesAndSeconds() {
        XCTAssertEqual(Formatters.duration(0), "0:00")
        XCTAssertEqual(Formatters.duration(65), "1:05")
        XCTAssertEqual(Formatters.duration(185), "3:05")
        XCTAssertEqual(Formatters.duration(600), "10:00")
        XCTAssertEqual(Formatters.duration(3599), "59:59")
    }

    func testDurationRoundsToNearestSecond() {
        XCTAssertEqual(Formatters.duration(64.6), "1:05")
        XCTAssertEqual(Formatters.duration(64.4), "1:04")
    }

    func testDurationNegativeKeepsTheOldFormatPath() {
        // A seek overshoot: the old String(format:) output, unchanged.
        XCTAssertEqual(Formatters.duration(-65), "-1:-5")
    }

    // MARK: - N1: liked-cover marker

    func testMixedScriptSpacingInsertsThinSpaceAtScriptBoundaries() {
        XCTAssertEqual(Formatters.mixedScriptSpaced("abc"), "abc")
        XCTAssertEqual(Formatters.mixedScriptSpaced("123"), "123")
        let spaced = Formatters.mixedScriptSpaced("A\u{4E2D}B")
        XCTAssertEqual(spaced.count, 5)
        XCTAssertTrue(spaced.contains("\u{2009}"))
        // Fullwidth punctuation keeps its own bearings: no added space.
        XCTAssertFalse(Formatters.mixedScriptSpaced("A\u{3002}").contains("\u{2009}"))
    }

    func testLikedCoverMarkerRoundTrip() {
        let cover = URL(string: "https://example.com/cover.jpg")!
        let marked = cover.markedAsLikedPlaylistCover()
        XCTAssertTrue(marked.isLikedPlaylistCover)
        XCTAssertFalse(cover.isLikedPlaylistCover)
        // Marking twice is idempotent; unmarking restores the bare URL.
        XCTAssertEqual(marked.markedAsLikedPlaylistCover(), marked)
        XCTAssertEqual(marked.removingLikedPlaylistCoverMarker(), cover)
    }

    func testLikedCoverMarkerNeverReachesFetchOrDiskKey() {
        let cover = URL(string: "https://example.com/cover.jpg")!
        let marked = cover.markedAsLikedPlaylistCover()
        XCTAssertEqual(marked.imageSourceURL, cover)
    }

    func testLikedCoverMarkerSurvivesResize() {
        let marked = URL(string: "https://example.com/cover.jpg")!
            .markedAsLikedPlaylistCover().absoluteString
        let resized = marked.resizedImageURL(384)
        XCTAssertNotNil(resized)
        XCTAssertEqual(resized?.isLikedPlaylistCover, true)
    }

    // MARK: - I10: one song-shelf column width

    func testSongShelfColumnWidth() {
        // 420pt phone: 86% of the screen minus the insets, 240pt floor.
        XCTAssertEqual(Theme.Layout.songShelfColumnWidth(availableWidth: 420),
                       319.92, accuracy: 0.01)
        XCTAssertEqual(Theme.Layout.songShelfColumnWidth(availableWidth: 200),
                       240, accuracy: 0.01)
        XCTAssertEqual(Theme.Layout.songShelfColumnWidth(availableWidth: 1000),
                       818.72, accuracy: 0.01)
    }

    // MARK: - #12: album versions are Hashable (tuples are not)

    func testAlbumTargetIsHashable() {
        let a = CoverFlowTarget.album(
            [CoverFlowAlbumVersion(provider: .netease, id: 3)], name: "叶惠美")
        let b = CoverFlowTarget.album(
            [CoverFlowAlbumVersion(provider: .netease, id: 3)], name: "叶惠美")
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.hashValue, b.hashValue)
        var seen: Set<CoverFlowTarget> = []
        seen.insert(a)
        XCTAssertTrue(seen.contains(b))
    }

    // MARK: - Design-token convergence

    func testCoverRadiusIsTheMediumTier() {
        // Round 2 corner scale: covers sit one tier above rows.
        XCTAssertEqual(Theme.Radius.cover, Theme.Radius.medium)
        XCTAssertEqual(Theme.Radius.cover, 10)
        XCTAssertLessThan(Theme.Radius.standard, Theme.Radius.cover)
        XCTAssertLessThan(Theme.Radius.cover, Theme.Radius.large)
        XCTAssertLessThan(Theme.Radius.large, Theme.Radius.detail)
        XCTAssertLessThan(Theme.Radius.detail, Theme.Radius.panel)
    }

    func testCoverShelfHeightMirrorsCardText() {
        // Shelf reserve = card + text block, both platforms; the
        // detail/search mirrors hardcode the same totals.
        XCTAssertEqual(Theme.Layout.coverShelfHeight,
                       Theme.Layout.cardSize + Theme.Layout.coverCardTextHeight)
        XCTAssertGreaterThan(Theme.Layout.shelfVerticalBreathing, 0)
    }

    func testSectionRhythmOpenedOneStep() {
        #if os(iOS)
        XCTAssertEqual(Theme.Layout.sectionSpacing, 32)
        XCTAssertEqual(Theme.Layout.sectionHeaderSpacing, 12)
        #else
        XCTAssertEqual(Theme.Layout.sectionSpacing, 36)
        #endif
    }

    func testPageBottomPaddingDerivesFromContentInset() {
        XCTAssertEqual(Theme.Layout.pageBottomPadding,
                       Theme.Layout.contentInset - Theme.Spacing.small)
        XCTAssertEqual(Theme.Layout.shelfEdgeSpacer,
                       Theme.Layout.contentInset - Theme.Spacing.small)
    }

    func testMinTouchTargetIs44() {
        XCTAssertEqual(Theme.Layout.minTouchTarget, 44)
        XCTAssertEqual(AppDesignTokens.Chrome.minTouchTarget, 44)
    }

    // MARK: - Home / explore / search / FM polish

    func testLargeArtistShelfHeightFitsLargeCards() {
        // 160pt artwork + 10pt gap + one name line; the 128pt-cell
        // reserve must never be used for these cards again.
        XCTAssertGreaterThanOrEqual(Theme.Layout.largeArtistShelfHeight,
                                    Theme.Layout.cardSize + 30)
        #if os(iOS)
        XCTAssertEqual(Theme.Layout.largeArtistShelfHeight, 190)
        XCTAssertEqual(Theme.Layout.artistShelfHeight, 160)
        #endif
    }

    func testSceneTileSizeIncludesPadding() {
        XCTAssertEqual(Theme.Layout.sceneTileWidth, 120)
        XCTAssertEqual(Theme.Layout.sceneTileHeight, 88)
        // Content framed inside the 12pt padding stays positive.
        XCTAssertGreaterThan(Theme.Layout.sceneTileWidth - Theme.Spacing.control * 2, 0)
        XCTAssertGreaterThan(Theme.Layout.sceneTileHeight - Theme.Spacing.control * 2, 0)
    }

    func testShadowTextTiersAreTighterThanCard() {
        XCTAssertLessThan(Theme.Shadow.text.radius, Theme.Shadow.card.radius)
        XCTAssertLessThan(Theme.Shadow.textStrong.radius, Theme.Shadow.card.radius)
        XCTAssertEqual(Theme.Shadow.accent.radius, 14)
        XCTAssertEqual(Theme.Shadow.accent.y, 6)
    }

#if os(iOS)
    // MARK: - N12: shake-to-rotate jolt detection

    func testIsJoltNeedsPastThreshold() {
        XCTAssertTrue(ShakeToRotate.isJolt(userAcceleration: CMAcceleration(x: 1.2, y: 0, z: 0)))
        XCTAssertTrue(ShakeToRotate.isJolt(userAcceleration: CMAcceleration(x: 0, y: 0, z: -1.5)))
        XCTAssertFalse(ShakeToRotate.isJolt(userAcceleration: CMAcceleration(x: 0.5, y: 0.5, z: 0.5)))
        XCTAssertFalse(ShakeToRotate.isJolt(userAcceleration: CMAcceleration(x: 0, y: 0, z: 0)))
        // Exactly at the threshold is not a jolt (strictly greater).
        XCTAssertFalse(ShakeToRotate.isJolt(userAcceleration: CMAcceleration(x: 1.1, y: 0, z: 0)))
    }

    func testRecentJoltsDropsStaleOnes() {
        let now = Date()
        let times = [now.addingTimeInterval(-1.0), now.addingTimeInterval(-0.3), now]
        XCTAssertEqual(ShakeToRotate.recentJolts(times, at: now).count, 2)
        XCTAssertEqual(ShakeToRotate.recentJolts([], at: now).count, 0)
    }
#endif

    // MARK: - Library / settings / player polish tokens

    func testCapsuleAndRowArtworkTokens() {
        XCTAssertEqual(Theme.Layout.capsuleButtonHeight, 32)
        XCTAssertEqual(Theme.Layout.trackArtworkSize, 52)
        XCTAssertEqual(Theme.Layout.queueArtworkSize, 48)
        XCTAssertEqual(Theme.Layout.artistShelfWithSubtitleHeight,
                       Theme.Layout.artistShelfHeight + Theme.Spacing.group)
    }

    func testPlayerChromeTokens() {
        XCTAssertEqual(Theme.Layout.Player.horizontalInset,
                       Theme.Layout.contentInset)
        XCTAssertEqual(Theme.Layout.Player.roundButtonSize, 40)
        XCTAssertEqual(Theme.Layout.Player.actionSize, 44)
        XCTAssertGreaterThan(Theme.Layout.Player.actionSize,
                             Theme.Layout.Player.roundButtonSize)
    }

    func testCloudListStateSearchOutranksEmptyDrive() {
        // A no-match search over a loaded drive reaches the
        // searching branch, never the empty-drive branch.
        XCTAssertEqual(
            CloudView.listState(isLoading: false, itemsEmpty: false,
                                hasError: false, isFiltering: true,
                                filteredEmpty: true),
            .searching)
        XCTAssertEqual(
            CloudView.listState(isLoading: false, itemsEmpty: true,
                                hasError: false, isFiltering: false,
                                filteredEmpty: true),
            .empty)
        XCTAssertEqual(
            CloudView.listState(isLoading: true, itemsEmpty: true,
                                hasError: true, isFiltering: true,
                                filteredEmpty: true),
            .loading)
        XCTAssertEqual(
            CloudView.listState(isLoading: false, itemsEmpty: true,
                                hasError: true, isFiltering: false,
                                filteredEmpty: true),
            .error)
        XCTAssertEqual(
            CloudView.listState(isLoading: false, itemsEmpty: false,
                                hasError: false, isFiltering: false,
                                filteredEmpty: false),
            .content)
    }

    // Round 2 leg 4 tokens: sheet corner one step rounder than
    // the panel radius, so sheets read concentric with the
    // floating bars; the settings/player glass fills exist as
    // gradients (compile-time shape, values ride the theme).
    func testSheetRadiusToken() {
        XCTAssertEqual(Theme.Radius.sheet, 28)
        XCTAssertGreaterThan(Theme.Radius.sheet, Theme.Radius.panel)
        _ = Theme.Surface.settingsGlassFill
        _ = Theme.Surface.onDarkGlassFill
        _ = Theme.Surface.currentRowWash
    }

    func testQueueCountMatchesListedRows() {
        XCTAssertEqual(QueueCount.value(upcoming: 3, hasCurrent: true,
                                        includesCurrent: true), 4)
        XCTAssertEqual(QueueCount.value(upcoming: 3, hasCurrent: true,
                                        includesCurrent: false), 3)
        XCTAssertEqual(QueueCount.value(upcoming: 3, hasCurrent: false,
                                        includesCurrent: true), 3)
        XCTAssertEqual(QueueCount.value(upcoming: 0, hasCurrent: false,
                                        includesCurrent: true), 0)
    }
}
