// AggregateExplore.swift — the aggregate explore page's model: merged
// categories from every browsing platform, per-category loading round by
// round from all its platforms at once, and the all-platform toplists shelf.
import Combine
import Foundation

/// One kind of playlist, gathered from every platform that offers it.
struct ExploreCategory: Identifiable, Equatable {
    struct Source: Hashable {
        let provider: MusicProvider
        let feed: ExploreFeed
    }

    let title: String
    var sources: [Source]
    var id: String { title }

    private static let neteaseStyles = [
        "华语", "流行", "摇滚", "民谣", "电子", "轻音乐", "说唱", "爵士", "古典",
        "影视原声", "ACG", "古风", "怀旧", "治愈", "放松", "伤感", "快乐",
        "学习", "工作", "运动", "驾车", "夜晚",
    ]

    /// Platforms name the same kind differently; the shelf uses one name for all.
    private static let aliases = [
        "国语": "华语", "电音": "电子", "嘻哈": "说唱", "动漫": "ACG", "老歌": "怀旧", "官方歌单": "官方",
    ]

    /// `qqCategories` come from the server; they join existing shelves or follow them.
    static func all(of providers: [MusicProvider], qqCategories: [QQMusicCatalogOption] = []) -> [ExploreCategory] {
        var result: [ExploreCategory] = []
        func add(_ title: String, _ provider: MusicProvider, _ feed: ExploreFeed) {
            let title = aliases[title] ?? title
            let source = Source(provider: provider, feed: feed)
            if let index = result.firstIndex(where: { $0.title == title }) {
                // Two of one platform's kinds may share a name here; the first one stands.
                if !result[index].sources.contains(where: { $0.provider == provider }) { result[index].sources.append(source) }
            } else {
                result.append(.init(title: title, sources: [source]))
            }
        }
        for provider in providers {
            add("推荐歌单", provider, provider == .kugou ? .kugou(.recommended) : .recommended)
        }
        if providers.contains(.netease) {
            add("热门歌单", .netease, .netease("全部"))
        }
        if providers.contains(.kugou) {
            add("热门歌单", .kugou, .kugou(.hottest))
        }
        if providers.contains(.netease) {
            add("精品歌单", .netease, .highQuality)
            add("官方", .netease, .netease("官方"))
        }
        if providers.contains(.kugou) {
            add("最新", .kugou, .kugou(.newest))
            add("热藏", .kugou, .kugou(.mostCollected))
            add("飙升", .kugou, .kugou(.rising))
        }
        if providers.contains(.netease) {
            for style in neteaseStyles { add(style, .netease, .netease(style)) }
        }
        if providers.contains(.bodian) {
            for category in BodianMusicAPI.playlistCategories { add(category.name, .bodian, .bodian(category.id)) }
        }
        if providers.contains(.qq) {
            for category in qqCategories { add(category.name, .qq, .qq(category.id)) }
        }
        return result.map { category in
            var category = category
            category.sources.sort { order(of: $0.provider, in: providers) < order(of: $1.provider, in: providers) }
            return category
        }
    }

    private static func order(of provider: MusicProvider, in providers: [MusicProvider]) -> Int {
        providers.firstIndex(of: provider) ?? providers.count
    }
}

/// Where one platform keeps one kind of playlist.
enum ExploreFeed: Hashable {
    /// The platform's recommended playlists (one-shot, limit 100).
    case recommended
    /// NetEase 精品歌单, paged by `before`.
    case highQuality
    /// A NetEase style category, paged by item offset.
    case netease(String)
    /// A QQ server category, paged by page number.
    case qq(Int)
    /// A Kugou sort (one-shot: the server always returns 40, no pages).
    case kugou(KugouMusicAPI.PlaylistSort)
    /// A Bodian category, paged by item offset.
    case bodian(Int)
}

/// Where a platform's next page starts.
struct ExploreCursor: Equatable {
    var offset = 0
    var before = 0
    var exposureIDs: [UInt64] = []
}

struct ExplorePage {
    var playlists: [PlaylistSummary]
    /// Nil after the last page.
    var next: ExploreCursor?
}

/// One category's playlists, page by page from all its platforms at once.
@MainActor
final class ExploreCategoryModel: ObservableObject {
    typealias Fetch = @MainActor (ExploreCategory.Source, ExploreCursor) async throws -> ExplorePage

    struct Item: Identifiable {
        let playlist: PlaylistSummary
        let provider: MusicProvider
        /// The numeric id alone collides across platforms — two
        /// different playlists, one per platform, can share it. The
        /// identity carries the provider, so both stay in the mix.
        var id: String { "\(provider.rawValue)-\(playlist.id)" }
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var isLoading = false
    /// Whether the category has answered once, successfully or not.
    @Published private(set) var isSettled = false
    @Published private var states: [Key: State] = [:]

    /// One source's loaded playlists, keyed by source only. The account
    /// id used to be part of the key, but it is read from account
    /// singletons whose storage can change while the page loads, so it
    /// never belonged in a hash key. The build 19/build 23 crash (same
    /// EXC_BAD_ACCESS in String hash) was first blamed on the QQ cookie
    /// jar and lock-guarded in build 24 — but build 24 still crashed, so
    /// the QQ jar was not the (only) cause. A second unprotected jar in
    /// the same fetch path was the Kugou credential jar
    /// (`KugouMusicAuth.auth`): read from background fetch tasks and
    /// written by device registration, with no lock. It is now
    /// lock-guarded the same way (`KugouMusicAuth.authLock`). The
    /// account change is already covered: refreshKey includes the
    /// account id, so a guest-to-account settle triggers a fresh
    /// refresh that rebuilds the states anyway — the key never needed
    /// the account id.
    private struct Key: Hashable {
        let source: ExploreCategory.Source
    }
    private struct State {
        var next: ExploreCursor? = .init()
        var error: String?
    }

    private var keys: [Key] = []
    /// Each round holds one page of every platform that still has one, so later
    /// pages never move the cards already shown.
    private var rounds: [[Key: [PlaylistSummary]]] = []
    private let gate = PanelRefreshGate()
    private var generation = UUID()
    private let fetch: Fetch
    /// The refresh now in flight, so a newer call can cancel it. Build 2
    /// refused to start while loading and gated on the static title, so two
    /// refreshes could never overlap. The rewrite dropped the guard and made
    /// the gate key dynamic (account id + ticket), so when the account
    /// settles the key changes, the gate lets a second refresh through while
    /// the first is still fetching, and their fetch tasks race on shared
    /// state. Cancelling keeps exactly one refresh in flight.
    private var refreshTask: Task<Void, Never>?

    init(fetch: @escaping Fetch = ExploreCategoryModel.request) { self.fetch = fetch }

    /// A shelf and the page behind its header share what is already loaded.
    private static var models: [String: ExploreCategoryModel] = [:]
    static func shared(_ title: String) -> ExploreCategoryModel {
        if let model = models[title] { return model }
        let model = ExploreCategoryModel()
        models[title] = model
        return model
    }

    private var eligible: [Key] { keys.filter { states[$0]?.next != nil && states[$0]?.error == nil } }
    private var failed: [Key] { keys.filter { states[$0]?.error != nil } }
    var hasMore: Bool { !eligible.isEmpty }
    /// A failed platform only interrupts once the others have nothing left.
    var errorMessage: String? { !isLoading && eligible.isEmpty ? failed.first.flatMap { states[$0]?.error } : nil }
    /// The platform behind the shown error, when that error is an
    /// expired login — so the shelf can offer "重新登录" for the right
    /// platform instead of a retry that would just fail again on the
    /// dead session.
    var expiredProvider: MusicProvider? {
        guard !isLoading, eligible.isEmpty, let first = failed.first else { return nil }
        let provider = first.source.provider
        return AuthExpiryCenter.shared.isExpired(provider) ? provider : nil
    }
    /// Not the shown count: a page of known playlists must still let the next one load.
    private(set) var revision = 0

    static func refreshKey(of category: ExploreCategory) -> String {
        category.sources.map { "\( $0.provider.rawValue):\(AggregateMode.shared.userID(of: $0.provider) ?? ""):\(MusicProviderContext.shared.authEpoch(of: $0.provider).uuidString)" }
            .joined(separator: "|") + ":\(MusicProviderContext.shared.ticket)"
    }

    /// Drops one platform's loaded cards from every category model, so
    /// an expired login never keeps showing that platform's stale
    /// shelves. The keys stay — their state is marked failed with the
    /// expired message, so the shelf shows the re-login prompt instead
    /// of an empty gap — and the gate is invalidated so a retry after
    /// re-login is not blocked by the old success.
    static func clearCachedContent(for provider: MusicProvider) {
        for model in models.values { model.clearCachedContent(for: provider) }
    }

    private func clearCachedContent(for provider: MusicProvider) {
        gate.invalidate()
        // An in-flight refresh must not write the cleared platform's
        // pages back when it lands: supersede its generation and stop
        // it, and settle the loading state it owned.
        generation = UUID()
        refreshTask?.cancel()
        refreshTask = nil
        isLoading = false
        for key in keys where key.source.provider == provider {
            rounds = rounds.map { round in
                round.filter { $0.key.source.provider != provider }
            }
            var state = states[key] ?? .init()
            state.next = nil
            state.error = String(localized: "登录已过期，请重新登录")
            states[key] = state
        }
        mix()
        revision += 1
    }

    /// Not cancelled by the shelf that asked for it, which may scroll away.
    /// A newer refresh cancels the one in flight instead of running beside
    /// it: the two `.task(id: refreshKey)` triggers plus a key that changes
    /// when the account settles can otherwise start a second refresh while
    /// the first is still fetching, and their fetch tasks race.
    func refresh(_ category: ExploreCategory, force: Bool = false) async {
        // The gate decides first: a same-key load already in flight (the
        // shelf and the page behind it share this model, and a shelf
        // scrolling back into view re-triggers the task) must keep
        // running. Cancelling it before asking the gate left nobody
        // loading and isLoading stuck true forever.
        let key = Self.refreshKey(of: category)
        guard let ticket = gate.begin(key: key, lifetime: 900, force: force) else { return }
        refreshTask?.cancel()
        let task = Task {
            keys = category.sources.map { Key(source: $0) }
            generation = UUID()
            states = Dictionary(keys.map { ($0, State()) }, uniquingKeysWith: { first, _ in first })
            // The first cards stay until their platform answers again.
            // A settle (guest to account id) changes the refresh key, so
            // refresh rebuilds the states — matching by source keeps the
            // shown cards instead of flashing the shelf back to its
            // skeleton while the new round loads.
            let firstRound = rounds.first ?? [:]
            var kept: [Key: [PlaylistSummary]] = [:]
            for key in keys {
                if let oldKey = firstRound.keys.first(where: { $0.source == key.source }) {
                    kept[key] = firstRound[oldKey]
                }
            }
            rounds = [kept]
            mix()
            await run(keys, round: 0)
            gate.finish(ticket, success: failed.isEmpty && !Task.isCancelled)
        }
        refreshTask = task
        await task.value
    }

    func loadMore() async {
        guard !isLoading else { return }
        let targets = eligible.isEmpty ? failed : eligible
        guard !targets.isEmpty else { return }
        rounds.append([:])
        await run(targets, round: rounds.count - 1)
    }

    private func run(_ targets: [Key], round: Int) async {
        let request = generation
        isLoading = true
        // Every early exit (superseded, cancelled, round gone) settles
        // the loading state this round owns; a newer generation owns
        // isLoading itself and must not be cleared from here.
        defer { if generation == request { isLoading = false } }
        for key in targets { states[key]?.error = nil }
        // One source at a time, in the category's platform order.
        // The parallel task group is gone on purpose: five platforms
        // fetching at once raced on shared state in the platform APIs
        // (credential jars, the catalog write path) and crashed the
        // page in String hash / Dictionary setValue — build 3, which
        // never crashed here, fetched from a quieter player, and the
        // player has since grown background work (AutoMix analysis,
        // prefetch) that runs beside the explore load. Sequential
        // fetching keeps exactly one platform's fetch in flight, so a
        // single platform's failure or bad data is isolated to its own
        // entry and can never corrupt another platform's result or the
        // shared dictionaries. The shelves load lazily, so only the
        // visible shelves fetch; the per-shelf cost is a few seconds
        // instead of a crash.
        var pages: [Key: ExplorePage] = [:]
        var failures: [Key: Error] = [:]
        for key in targets {
            guard generation == request else { return }
            guard !Task.isCancelled else { return }
            let cursor = states[key]?.next ?? .init()
            do {
                pages[key] = try await fetch(key.source, cursor)
            } catch {
                if error is CancellationError { return }
                failures[key] = error
            }
        }
        guard generation == request else { return }
        guard rounds.indices.contains(round) else { return }
        for (key, page) in pages {
            rounds[round][key] = page.playlists
            states[key]?.next = page.next
        }
        for (key, error) in failures {
            if error.isAuthExpired {
                states[key]?.error = String(localized: "登录已过期，请重新登录")
                AuthExpiryCenter.shared.noteExpired(key.source.provider)
            } else {
                states[key]?.error = error.localizedDescription
            }
        }
        mix()
        revision += 1
        isSettled = true
        isLoading = false
    }

    /// Platforms take turns, so each appears near the start.
    private func mix() {
        var seen = Set<String>()
        items = rounds.flatMap { round -> [Item] in
            let groups = keys.map { key in (round[key] ?? []).map { Item(playlist: $0, provider: key.source.provider) } }
            return (0..<(groups.map(\.count).max() ?? 0)).flatMap { index in
                groups.compactMap { $0.indices.contains(index) ? $0[index] : nil }
            }
        }.filter { seen.insert($0.id).inserted }
    }

    static func request(_ source: ExploreCategory.Source, _ cursor: ExploreCursor) async throws -> ExplorePage {
        try await MusicProviderContext.scope(source.provider) {
            let api = PlatformMusicAPI.shared
            let size = 50
            var next = cursor
            next.offset += size
            switch source.feed {
            case .recommended where source.provider == .qishui:
                let page = try await api.qishuiFeaturedPlaylists(excluding: cursor.exposureIDs)
                var seen = Set(cursor.exposureIDs)
                let fresh = page.exposureIDs.filter { seen.insert($0).inserted }
                next.exposureIDs += fresh
                return .init(playlists: page.playlists, next: page.hasMore && !fresh.isEmpty ? next : nil)
            case .recommended:
                return .init(playlists: try await MusicAPI.personalizedPlaylists(limit: 100), next: nil)
            case .highQuality:
                let page = try await MusicAPI.highQualityPlaylists(before: cursor.before)
                next.before = page.lasttime ?? 0
                return .init(playlists: page.playlists, next: page.more == true && next.before != cursor.before ? next : nil)
            case .netease(let category):
                let page = try await MusicAPI.topPlaylists(category: category, limit: size, offset: cursor.offset)
                return .init(playlists: page.playlists, next: page.more == true && next.offset < 500 ? next : nil)
            case .qq(let id):
                // QQ counts pages.
                let page = try await api.qqCategoryPlaylists(id: id, page: cursor.offset)
                next.offset = cursor.offset + 1
                return .init(playlists: page.items, next: page.more && !page.items.isEmpty ? next : nil)
            case .kugou(let sort):
                // Kugou returns a fixed 40 with no next page.
                return .init(playlists: try await api.kugouSortedPlaylists(sort), next: nil)
            case .bodian(let id):
                let page = try await api.bodianCategoryPlaylists(id: id, limit: size, offset: cursor.offset)
                return .init(playlists: page.playlists, next: page.hasMore ? next : nil)
            }
        }
    }
}

/// One chart in the aggregate toplists shelf, tagged with its platform.
struct AggregateToplistItem: Identifiable {
    let provider: MusicProvider
    let toplist: ToplistItem
    var id: String { "\(provider.rawValue)-\(toplist.id)" }
}

/// The aggregate explore page's shared state: merged categories (QQ's
/// dynamic categories cached across syncs) and the all-platform charts.
@MainActor
final class AggregateExploreModel: ObservableObject {
    static let shared = AggregateExploreModel()

    @Published private(set) var categories: [ExploreCategory] = []
    @Published private(set) var qqCategoriesFailed = false
    @Published private(set) var toplists: [AggregateToplistItem] = []
    @Published private(set) var toplistsFailedProviders: Set<MusicProvider> = []
    @Published private(set) var toplistsLoading = false

    private var cachedQQOptions: [QQMusicCatalogOption] = []
    private let qqGate = PanelRefreshGate()
    private var toplistGates: [MusicProvider: PanelRefreshGate] = [:]
    private var toplistsLoadCount = 0
    private var toplistsByProvider: [MusicProvider: [ToplistItem]] = [:]

    /// Per-provider chart lists in the user's platform order, for the
    /// aggregate toplists page.
    var toplistsByProviderList: [(provider: MusicProvider, items: [ToplistItem])] {
        AggregateMode.shared.browsingProviders.compactMap { provider in
            toplistsByProvider[provider].map { (provider, $0) }
        }
    }

    /// Rebuilds the merged categories from the currently known providers
    /// and the cached QQ options. Fast: no network. QQ's dynamic
    /// categories refresh in the background (refreshQQCategories) and
    /// rebuild the shelves when they answer — the catalog load runs
    /// beside the toplists load, never in front of it: awaiting the
    /// QQ list here held the whole page (toplists + every shelf) behind
    /// one musicu call that occasionally hangs (timeout 20s).
    func sync() async {
        rebuildCategories()
        // Fire-and-forget: the 900s gate dedups concurrent refreshes.
        Task { await refreshQQCategories() }
    }

    /// QQ's dynamic categories, refreshed at most once per 3600s; between
    /// refreshes the last-known list is reused so a sync never drops QQ's
    /// categories. A fresh list rebuilds the shelves. Without the answer
    /// QQ still takes part in 「推荐歌单」; the next visit asks again.
    /// The gate key carries QQ's auth generation, so a re-login after an
    /// expired session refetches instead of sitting out the 3600s.
    private func refreshQQCategories() async {
        guard AggregateMode.shared.browsingProviders.contains(.qq),
              let ticket = qqGate.begin(key: "qq:\(MusicProviderContext.shared.authEpoch(of: .qq).uuidString)", lifetime: 3600) else { return }
        await Task {
            do {
                let fresh = try await MusicProviderContext.scope(.qq) { try await QQMusicAPI.shared.playlistCategories() }
                if qqGate.accepts(ticket), fresh.map(\.id) != cachedQQOptions.map(\.id) {
                    cachedQQOptions = fresh
                    rebuildCategories()
                }
                qqGate.finish(ticket, success: true)
                qqCategoriesFailed = false
            } catch {
                guard qqGate.isCurrent(ticket) else { return }
                qqGate.finish(ticket, success: false)
                qqCategoriesFailed = cachedQQOptions.isEmpty
                if !(error is CancellationError), error.isAuthExpired {
                    AuthExpiryCenter.shared.noteExpired(.qq)
                }
            }
        }.value
    }

    /// Drops one platform's cached charts and QQ categories, so an
    /// expired login never keeps showing that platform's stale lists.
    /// Called by AuthExpiryCenter on expiry / sign-out.
    func clearCachedContent(for provider: MusicProvider) {
        toplistGates[provider]?.invalidate()
        toplistsByProvider.removeValue(forKey: provider)
        if provider == .qq {
            qqGate.invalidate()
            cachedQQOptions = []
            rebuildCategories()
        }
        rebuildToplists()
    }

    /// Merged categories from the current providers and cached QQ
    /// options. Category models live in ExploreCategoryModel.shared,
    /// keyed by title — a shelf and the page behind its header share
    /// what is already loaded.
    private func rebuildCategories() {
        let providers = AggregateMode.shared.browsingProviders
        categories = ExploreCategory.all(of: providers, qqCategories: cachedQQOptions)
    }

    /// Loads every browsing platform's charts in parallel, each behind
    /// its own 1800s gate. A provider whose gate blocks keeps its
    /// already-loaded charts; a provider that fails keeps its old charts
    /// and is recorded for the failure footnote. Not cancelled by the
    /// page that asked for it: the load runs in a detached task, so
    /// leaving the page mid-load doesn't throw its results away and
    /// force a full restart.
    func loadToplists(force: Bool = false) async {
        await Task {
            let providers = AggregateMode.shared.browsingProviders.filter { $0.supports(.toplists) }
            // Counted: a second trigger whose gates all block returns
            // at once and must not clear the running load's state.
            toplistsLoadCount += 1
            toplistsLoading = true
            defer {
                toplistsLoadCount -= 1
                if toplistsLoadCount == 0 { toplistsLoading = false }
            }
            var tickets: [MusicProvider: PanelRefreshGate.Ticket] = [:]
            var gates: [MusicProvider: PanelRefreshGate] = [:]
            var jobs: [MusicProvider] = []
            for provider in providers {
                let gate = toplistGates[provider, default: PanelRefreshGate()]
                toplistGates[provider] = gate
                if let ticket = gate.begin(key: "toplists:\(MusicProviderContext.shared.authEpoch(of: provider).uuidString)", lifetime: 1800, force: force) {
                    tickets[provider] = ticket
                    gates[provider] = gate
                    jobs.append(provider)
                }
            }
            guard !jobs.isEmpty else { return }
            // Progressive publish, one provider at a time: each
            // platform's charts are stored and re-mixed + published
            // the moment they arrive, so the shelf fills in platform
            // by platform instead of waiting for the slowest one. A
            // provider that fails keeps its old charts and is recorded
            // for the failure footnote. Sequential on purpose, same as
            // the category fetch: parallel toplist fetches ran beside
            // the category fetches and the account sync, and the page
            // crashed in String hash / Dictionary setValue. One
            // platform in flight keeps a single platform's failure or
            // bad data isolated to its own entry.
            for provider in jobs {
                guard let ticket = tickets[provider], let gate = gates[provider] else { continue }
                do {
                    let items = try await MusicProviderContext.scope(provider) {
                        try await MusicAPI.toplists()
                    }
                    // A cache clear during the fetch invalidates the
                    // gate: the stale charts must not come back.
                    guard gate.isCurrent(ticket) else { continue }
                    gate.finish(ticket, success: true)
                    toplistsByProvider[provider] = items
                    toplistsFailedProviders.remove(provider)
                } catch {
                    guard gate.isCurrent(ticket) else { continue }
                    gate.finish(ticket, success: false)
                    if !(error is CancellationError) {
                        toplistsFailedProviders.insert(provider)
                        if error.isAuthExpired {
                            AuthExpiryCenter.shared.noteExpired(provider)
                        }
                    }
                }
                rebuildToplists()
            }
        }.value
    }

    /// Pure: round-robin interleave of the per-provider chart lists, in
    /// the user's platform order.
    static func interleaveToplists(_ lists: [(provider: MusicProvider, items: [ToplistItem])])
        -> [AggregateToplistItem] {
        var mixed: [AggregateToplistItem] = []
        let maxCount = lists.map { $0.items.count }.max() ?? 0
        for index in 0..<maxCount {
            for (provider, items) in lists where items.indices.contains(index) {
                mixed.append(AggregateToplistItem(provider: provider, toplist: items[index]))
            }
        }
        return mixed
    }

    private func rebuildToplists() {
        let lists = AggregateMode.shared.browsingProviders.compactMap { provider in
            toplistsByProvider[provider].map { (provider, $0) }
        }
        toplists = Self.interleaveToplists(lists)
    }
}
