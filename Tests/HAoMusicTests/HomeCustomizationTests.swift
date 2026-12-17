import XCTest
@testable import HAoMusic

/// The home-customization store — defaults are
/// plan C (everything shown, shipped tab order), hide/show round-trips
/// through the injected defaults, the last visible tab cannot be hidden,
/// and reset restores plan C. No singletons are mutated: every test
/// runs against its own UserDefaults suite.
@MainActor
final class HomeCustomizationTests: XCTestCase {
    private var defaults: UserDefaults!
    private var store: HomeCustomizationStore!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "test.homeCustomization")!
        defaults.removePersistentDomain(forName: "test.homeCustomization")
        store = HomeCustomizationStore(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: "test.homeCustomization")
        store = nil
        defaults = nil
        super.tearDown()
    }

    // MARK: - Defaults are plan C

    func testDefaultsShowEverythingInShippedOrder() {
        for shelf in HomeShelf.allCases {
            XCTAssertTrue(store.isShelfVisible(shelf), "\(shelf) hidden by default")
        }
        for section in LibraryCustomSection.allCases {
            XCTAssertTrue(store.isLibrarySectionVisible(section), "\(section) hidden by default")
        }
        XCTAssertEqual(store.tabOrder, HomeCustomizationStore.defaultTabKeys)
        for key in HomeCustomizationStore.defaultTabKeys {
            XCTAssertTrue(store.isTabVisible(key: key), "\(key) hidden by default")
        }
    }

    // MARK: - Shelves

    func testHideAndRestoreShelf() {
        store.setShelfVisible(.toplists, visible: false)
        XCTAssertFalse(store.isShelfVisible(.toplists))
        XCTAssertTrue(store.isShelfVisible(.newAlbums))

        // A fresh store over the same defaults sees the same state.
        let reloaded = HomeCustomizationStore(defaults: defaults)
        XCTAssertFalse(reloaded.isShelfVisible(.toplists))

        store.setShelfVisible(.toplists, visible: true)
        XCTAssertTrue(store.isShelfVisible(.toplists))
    }

    // MARK: - Library sections

    func testHideAndRestoreLibrarySection() {
        store.setLibrarySectionVisible(.smartPlaylists, visible: false)
        XCTAssertFalse(store.isLibrarySectionVisible(.smartPlaylists))
        let reloaded = HomeCustomizationStore(defaults: defaults)
        XCTAssertFalse(reloaded.isLibrarySectionVisible(.smartPlaylists))
        store.setLibrarySectionVisible(.smartPlaylists, visible: true)
        XCTAssertTrue(store.isLibrarySectionVisible(.smartPlaylists))
    }

    // MARK: - Tabs

    func testHideTabAndRefuseHidingTheLastVisibleTab() {
        XCTAssertTrue(store.setTabVisible(key: "fm", visible: false))
        XCTAssertFalse(store.isTabVisible(key: "fm"))

        for key in ["home", "explore", "search", "library"] where key != "library" {
            XCTAssertTrue(store.setTabVisible(key: key, visible: false))
        }
        // One tab left: hiding it is refused, and the guard says so.
        XCTAssertFalse(store.canHideTab(key: "library"))
        XCTAssertFalse(store.setTabVisible(key: "library", visible: false))
        XCTAssertTrue(store.isTabVisible(key: "library"))

        // Re-showing a hidden tab is always allowed.
        XCTAssertTrue(store.setTabVisible(key: "fm", visible: true))
    }

    func testMoveTabReorders() {
        // List onMove's destination counts the moved items when they
        // sit before it (same rule as CustomSourceStore.move): moving
        // index 0 to offset 2 lands it at final index 1, swapping
        // with "explore" — it does NOT land at index 2.
        store.moveTab(from: IndexSet(integer: 0), to: 2)
        XCTAssertEqual(store.tabOrder, ["explore", "home", "fm", "search", "library"])
    }

    func testGarbageStoredOrderFallsBackToDefault() {
        defaults.set(["home", "home", "nope"], forKey: "music.homeCustomization.tabOrder")
        let reloaded = HomeCustomizationStore(defaults: defaults)
        XCTAssertEqual(reloaded.tabOrder, HomeCustomizationStore.defaultTabKeys)
    }

    // MARK: - Reset

    func testResetToPlanCRestoresEverything() {
        store.setShelfVisible(.radarPlaylists, visible: false)
        store.setLibrarySectionVisible(.recents, visible: false)
        XCTAssertTrue(store.setTabVisible(key: "search", visible: false))
        store.moveTab(from: IndexSet(integer: 4), to: 0)

        store.resetToPlanC()

        for shelf in HomeShelf.allCases {
            XCTAssertTrue(store.isShelfVisible(shelf))
        }
        for section in LibraryCustomSection.allCases {
            XCTAssertTrue(store.isLibrarySectionVisible(section))
        }
        XCTAssertEqual(store.tabOrder, HomeCustomizationStore.defaultTabKeys)
        for key in HomeCustomizationStore.defaultTabKeys {
            XCTAssertTrue(store.isTabVisible(key: key))
        }
    }

    func testStoredAllTabsHiddenFallsBackToAllShown() {
        defaults.set(HomeCustomizationStore.defaultTabKeys,
                     forKey: "music.homeCustomization.hiddenTabs")
        let reloaded = HomeCustomizationStore(defaults: defaults)
        for key in HomeCustomizationStore.defaultTabKeys {
            XCTAssertTrue(reloaded.isTabVisible(key: key), "\(key) still hidden")
        }
    }
}
