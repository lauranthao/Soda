import Combine
import Foundation
#if os(iOS)
import SwiftUI
#endif

// One data layer for the three surfaces (编辑推荐 + 自定义首页 /
// 标签栏 / 音乐库): each page hides and reorders its own sections;
// HAo keeps chen's plan C as the default —
// every switch starts ON, every tab in its shipped order — and the
// switches only ever hide or reorder, never add a section that does not
// already exist. Nothing here is read until a page opts in (HomeView,
// AggregateHomeView, IOSMainWindow, IOSLibraryView), so a fresh install
// renders exactly plan C.
//
// Persistence is plain UserDefaults under `music.homeCustomization.*`,
// the same shape as AggregateMode — no SettingsManager edit, so this
// leg never touches another leg's file. `init(defaults:)` takes an
// injected suite so tests can round-trip without touching the app's
// defaults.
@MainActor
final class HomeCustomizationStore: ObservableObject {
    static let shared = HomeCustomizationStore()

    private static let hiddenShelvesKey = "music.homeCustomization.hiddenShelves"
    private static let hiddenLibrarySectionsKey = "music.homeCustomization.hiddenLibrarySections"
    private static let tabOrderKey = "music.homeCustomization.tabOrder"
    private static let hiddenTabsKey = "music.homeCustomization.hiddenTabs"

    private let defaults: UserDefaults

    /// Plan-C home shelves the user has hidden (empty = plan C, all shown).
    @Published private(set) var hiddenShelves: Set<HomeShelf> {
        didSet { defaults.set(hiddenShelves.map(\.rawValue).sorted(), forKey: Self.hiddenShelvesKey) }
    }
    /// Library sections the user has hidden (empty = everything shown).
    @Published private(set) var hiddenLibrarySections: Set<LibraryCustomSection> {
        didSet { defaults.set(hiddenLibrarySections.map(\.rawValue).sorted(), forKey: Self.hiddenLibrarySectionsKey) }
    }
    /// Tab order as raw keys. Always exactly the five tabs, each once;
    /// a stored value that is not is replaced by the default.
    @Published private(set) var tabOrder: [String] {
        didSet { defaults.set(tabOrder, forKey: Self.tabOrderKey) }
    }
    /// Tabs the user has hidden, as raw keys (empty = all five shown).
    @Published private(set) var hiddenTabs: Set<String> {
        didSet { defaults.set(hiddenTabs.sorted(), forKey: Self.hiddenTabsKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hiddenShelves = Set((defaults.stringArray(forKey: Self.hiddenShelvesKey) ?? []).compactMap(HomeShelf.init(rawValue:)))
        hiddenLibrarySections = Set((defaults.stringArray(forKey: Self.hiddenLibrarySectionsKey) ?? []).compactMap(LibraryCustomSection.init(rawValue:)))
        let storedOrder = defaults.stringArray(forKey: Self.tabOrderKey) ?? []
        tabOrder = Self.sanitizedTabOrder(storedOrder)
        let storedHidden = Set(defaults.stringArray(forKey: Self.hiddenTabsKey) ?? [])
            .intersection(Self.defaultTabKeys)
        // A stored set hiding every tab (corrupt or from an older
        // build) would leave no tab to select and an empty bar:
        // start from all shown instead.
        hiddenTabs = storedHidden.count >= Self.defaultTabKeys.count ? [] : storedHidden
    }

    // MARK: - Home shelves (item 20)

    func isShelfVisible(_ shelf: HomeShelf) -> Bool { !hiddenShelves.contains(shelf) }

    func setShelfVisible(_ shelf: HomeShelf, visible: Bool) {
        if visible { hiddenShelves.remove(shelf) } else { hiddenShelves.insert(shelf) }
    }

    // MARK: - Library sections (item 21)

    func isLibrarySectionVisible(_ section: LibraryCustomSection) -> Bool {
        !hiddenLibrarySections.contains(section)
    }

    func setLibrarySectionVisible(_ section: LibraryCustomSection, visible: Bool) {
        if visible { hiddenLibrarySections.remove(section) } else { hiddenLibrarySections.insert(section) }
    }

    // MARK: - Tabs (item 21)

    /// The shipped tab order, as raw keys.
    static let defaultTabKeys = ["home", "explore", "fm", "search", "library"]

    private static func sanitizedTabOrder(_ stored: [String]) -> [String] {
        guard Set(stored) == Set(defaultTabKeys), stored.count == defaultTabKeys.count else {
            return defaultTabKeys
        }
        return stored
    }

    func isTabVisible(key: String) -> Bool { !hiddenTabs.contains(key) }

    /// Hiding the last visible tab would leave the tab bar empty, so
    /// the sheet disables that toggle and this setter refuses it too.
    func canHideTab(key: String) -> Bool {
        tabOrder.filter { !hiddenTabs.contains($0) }.count > 1 || hiddenTabs.contains(key)
    }

    @discardableResult
    func setTabVisible(key: String, visible: Bool) -> Bool {
        guard Self.defaultTabKeys.contains(key) else { return false }
        if visible {
            hiddenTabs.remove(key)
            return true
        }
        guard canHideTab(key: key) else { return false }
        hiddenTabs.insert(key)
        return true
    }

    /// Reorder for the sheet's List onMove. The list shows all five
    /// tabs in `tabOrder` (visible and hidden alike, so a hidden tab
    /// can always be found and re-shown); the move applies to that
    /// same full order, and the tab bar filters it to the visible ones.
    func moveTab(from source: IndexSet, to destination: Int) {
        tabOrder.move(fromOffsets: source, toOffset: destination)
    }

    /// Back to plan C: every shelf, tab and library section shown, tabs
    /// in their shipped order. The one reset for the whole sheet.
    func resetToPlanC() {
        hiddenShelves = []
        hiddenLibrarySections = []
        hiddenTabs = []
        tabOrder = Self.defaultTabKeys
    }

    #if os(iOS)
    /// All five tabs in the user's order, visible and hidden alike —
    /// what the edit sheet lists, so a hidden tab can always be found
    /// and re-shown.
    var allTabsOrdered: [IOSTab] {
        tabOrder.compactMap(IOSTab.init(key:))
    }

    /// Visible tabs in the user's order, for the tab bar. The selected
    /// tab is the caller's job: hiding the selected tab must reselect
    /// `firstVisibleTab` (IOSMainWindow does this on change).
    var visibleTabsOrdered: [IOSTab] {
        Self.visibleTabs(tabOrder: tabOrder, hiddenTabs: hiddenTabs)
    }

    /// Visible tabs from raw stored values, for callers holding the
    /// publisher payloads (which arrive before the stored values land).
    static func visibleTabs(tabOrder: [String], hiddenTabs: Set<String>) -> [IOSTab] {
        tabOrder.compactMap(IOSTab.init(key:)).filter { !hiddenTabs.contains($0.key) }
    }

    /// The tab to select when the current one disappears (hidden, or a
    /// stale launch selection). Always exists: at least one tab stays
    /// visible by the `canHideTab` guard.
    var firstVisibleTab: IOSTab {
        visibleTabsOrdered.first ?? .home
    }
    #endif
}

/// The five plan-C home shelves (item 20). The titles are the shelf
/// titles on the page, so the sheet and the page can never disagree
/// about what a switch hides.
enum HomeShelf: String, CaseIterable, Identifiable {
    case recommendedPlaylists
    case radarPlaylists
    case toplists
    case newAlbums
    case topArtists

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recommendedPlaylists: return String(localized: "推荐歌单")
        case .radarPlaylists: return String(localized: "雷达歌单")
        case .toplists: return String(localized: "排行榜")
        case .newAlbums: return String(localized: "新碟上架")
        case .topArtists: return String(localized: "推荐歌手")
        }
    }
}

/// The six 我的-page sections (item 21). Named `LibraryCustomSection`
/// because `LibrarySection` already means the created/subscribed full
/// list pages.
enum LibraryCustomSection: String, CaseIterable, Identifiable {
    case recents
    case createdPlaylists
    case subscribedPlaylists
    case smartPlaylists
    case likedAlbums
    case likedArtists

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recents: return String(localized: "最近播放")
        case .createdPlaylists: return String(localized: "创建的歌单")
        case .subscribedPlaylists: return String(localized: "收藏的歌单")
        case .smartPlaylists: return String(localized: "智能歌单")
        case .likedAlbums: return String(localized: "收藏的专辑")
        case .likedArtists: return String(localized: "收藏的歌手")
        }
    }
}

#if os(iOS)
extension IOSTab {
    /// Stable key for the stored tab order. The tab bar's titles and
    /// icons live here too, so the system TabView and the custom
    /// GlassTabBar can never disagree about a tab.
    var key: String {
        switch self {
        case .home: return "home"
        case .explore: return "explore"
        case .fm: return "fm"
        case .search: return "search"
        case .library: return "library"
        }
    }

    init?(key: String) {
        switch key {
        case "home": self = .home
        case "explore": self = .explore
        case "fm": self = .fm
        case "search": self = .search
        case "library": self = .library
        default: return nil
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .home: return "推荐"
        case .explore: return "精选"
        case .fm: return "漫游"
        case .search: return "搜索"
        case .library: return "我的"
        }
    }

    /// String twin of `title` — same literals, same localizations.
    /// `String(localized:)` takes a literal, not a
    /// `LocalizedStringKey`, so the iOS 26 `Tab` form with a `role:`
    /// argument (which needs a String title) reads this instead of
    /// `title`. `title` stays the GlassTabBar source (2026-12-06,
    /// build #27: `String(localized: tab.title)` did not compile).
    var titleString: String {
        switch self {
        case .home: return String(localized: "推荐")
        case .explore: return String(localized: "精选")
        case .fm: return String(localized: "漫游")
        case .search: return String(localized: "搜索")
        case .library: return String(localized: "我的")
        }
    }

    var icon: String {
        switch self {
        case .home: return "house"
        case .explore: return "safari"
        case .fm: return "wave.3.right.circle"
        case .search: return "magnifyingglass"
        case .library: return "person.crop.circle"
        }
    }
}
#endif
