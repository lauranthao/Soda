import Combine
import SwiftUI

/// The merged 「我喜欢」 page (Phase 5, N10): every enabled platform's liked
/// list, merged rank-round-robin with dedup by track id. Platform picker,
/// search filter, sort, per-platform marks. Cover Flow-ready (Phase 9,
/// N11): the sorted queue is published under this page's destination
/// through the `.phoneCoverFlow` modifier below.
///
/// The old single-platform liked list is unchanged: it stays reachable from
/// the 创建的歌单 rows (PlaylistDetailView, isLikedList).
struct LikedSongsView: View {
    @StateObject private var holder = LikedSongsSources()
    @ObservedObject private var mode = AggregateMode.shared
    @EnvironmentObject private var account: AccountStore
    @State private var providerFilter: MusicProvider?
    @State private var searchText = ""
    @State private var sort: Sort = .original
    /// 本机红心分类筛选（平台不给风格标签，见 LikedClassifier）。
    @State private var categoryFilter: LikedCategory?
    #if os(iOS)
    @State private var showSearch = false
    @State private var searchFocused = false
    #endif
    /// Multi-select download (batch leg A item 17); see PlaylistDetailView.
    @State private var isSelecting = false
    @State private var showLogin = false
    @State private var selectedIDs: Set<Int> = []

    private let player = PlayerService.shared

    enum Sort: String, CaseIterable {
        case original = "原始顺序"
        case title = "标题"
        case artist = "歌手"
    }

    private var isSearchActive: Bool {
        #if os(iOS)
        return showSearch
        #else
        return false
        #endif
    }

    private var isFiltering: Bool { TrackSearch.query(searchText) != nil }

    /// The merged pairs in the selected sort order (search not applied:
    /// a search result plays in its place in the sorted list). Cached
    /// in the holder by revision: a body pass reads this many times
    /// and must not re-merge or re-sort on every read.
    private var sortedPairs: [(track: Track, provider: MusicProvider)] {
        holder.sortedPairs(sort: sort, filter: providerFilter)
    }

    /// The rows on screen: sorted pairs, narrowed by the search text.
    private var displayed: [Track] {
        let categorized = LikedClassifier.filter(
            sortedPairs.map(\.track), category: categoryFilter)
        guard let query = TrackSearch.query(searchText) else { return categorized }
        return categorized.filter { TrackSearch.matches($0, query: query) }
    }

    /// Provider badge per track id, in the merged view only.
    private var marks: [Int: String] { holder.marks(filter: providerFilter) }

    /// What a row tap plays from: the whole sorted list, so a search result
    /// plays in its place rather than as a queue of matches.
    private var queue: [Track] { sortedPairs.map(\.track) }

    private var playSource: PlaySource {
        guard let providerFilter, let source = holder.sources.first(where: { $0.provider == providerFilter }) else { return .none }
        return .playlist(source.playlist.id)
    }

    /// Everything outside the page that can change its sources:
    /// base account, its library revision, and each aggregate
    /// library's identity, size, liked count and error.
    private var librarySignature: String {
        let libraries = mode.libraries
            .map { "\($0.key.rawValue):\($0.value.userID):\($0.value.playlists.count):\($0.value.likedIDs.count):\($0.value.error ?? "")" }
            .sorted().joined(separator: "|")
        return "\(account.provider.rawValue):\(account.isLoggedIn):\(account.libraryRevision):\(libraries)"
    }

    private var playContext: PlayContext? {
        guard let providerFilter, let source = holder.sources.first(where: { $0.provider == providerFilter }) else { return nil }
        return .playlist(id: source.playlist.id, name: source.playlist.name)
    }

    var body: some View {
        ScrollViewReader { proxy in
            list
                #if os(macOS)
                .navigationTitle("我喜欢的音乐")
                #endif
                #if os(iOS)
                .scrollDismissesKeyboard(.interactively)
                .toolbar {
                    if !displayed.isEmpty {
                        if !isSearchActive {
                            ToolbarItem(placement: .navigationBarTrailing) {
                                Button {
                                    withAnimation(AppAnimation.spring) {
                                        showSearch = true
                                        proxy.scrollTo("likedTop", anchor: .top)
                                    }
                                    searchFocused = true
                                } label: {
                                    Label("在喜欢的歌曲内查找", systemImage: "magnifyingglass")
                                }
                                .accessibilityIdentifier("likedSearchButton")
                            }
                        }
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button(isSelecting ? "完成" : "多选") { toggleSelectionMode() }
                                .accessibilityIdentifier("likedMultiSelectButton")
                        }
                    }
                }
                #endif
        }
        // The page takes its tint from the first liked cover, the
        // same artwork background the detail and downloaded pages
        // use; with no songs there is no cover and the page keeps
        // its own surface.
        .detailArtworkBackground(queue.first?.album.picUrl)
        .task { await holder.load() }
        .sheet(isPresented: $showLogin) { UnifiedLoginSheet() }
        // Account switches, library arrivals and like changes while
        // the page is open reconcile incrementally instead of
        // leaving the page on the old account's list.
        .onChange(of: librarySignature) { _ in
            Task { await holder.reconcileAndLoad() }
        }
        // Landscape Cover Flow (Phase 9, N11): the sorted queue, so a
        // search result plays in its place in the sorted list.
        .phoneCoverFlow(title: String(localized: "我喜欢的音乐"), tracks: queue,
                        isLoading: holder.isLoading, cover: nil,
                        source: playSource, context: playContext)
        .onChange(of: mode.browsingProviders) { _ in
            // A platform was enabled/disabled in settings: reload the liked set.
            Task { await holder.load() }
        }
        .onChange(of: holder.sources.map(\.provider)) { _ in
            if let filter = providerFilter, !holder.sources.contains(where: { $0.provider == filter }) {
                providerFilter = nil
            }
        }
    }

    private var list: some View {
        TrackListScrollView(trackIDs: displayed.map(\.id), style: .compact, spacing: Theme.Layout.sectionSpacing) {
            VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                #if os(iOS)
                PageTitleHeader(title: "我喜欢的音乐")
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.top, Theme.Layout.pageTopPadding)
                #endif
                header
            }
            .id("likedTop")
            #if os(iOS)
            .background {
                if !holder.sources.isEmpty {
                    PlaylistSearchScrollGesture(isSearchActive: showSearch, onPullDown: {
                        withAnimation(AppAnimation.spring) { showSearch = true }
                        searchFocused = true
                    }, onScrollUp: {
                        searchFocused = false
                        withAnimation(AppAnimation.spring) { showSearch = false }
                    })
                }
            }
            #endif
        } rows: { layout in
            TrackListView(tracks: displayed, style: .compact, source: playSource, context: playContext,
                          selection: isSelecting ? $selectedIDs : nil,
                          layout: layout, queue: queue, rowTrailingText: marks,
                          cardFace: true)
                .padding(.horizontal, Theme.Layout.trackListInset)
        } footer: {
            VStack(spacing: Theme.Layout.sectionSpacing) {
                status
                if isSelecting {
                    // Room for the multi-select bar, so the last rows
                    // scroll clear of it (the clearance spacer below
                    // only covers the mini player / tab bar).
                    Color.clear.frame(height: TrackMultiSelectBar.reservedHeight)
                }
                PlayerClearanceSpacer()
                    .padding(.bottom, Theme.Layout.pageBottomPadding)
            }
        }
        .trackMultiSelectBar(isSelecting: isSelecting, tracks: displayed,
                             selectedIDs: $selectedIDs, owner: "likedSongs",
                             name: String(localized: "我喜欢的音乐")) {
            exitSelectionMode()
        }
    }

    /// Enters or leaves multi-select download (item 17); either way
    /// the checked set is cleared first.
    private func toggleSelectionMode() {
        withAnimation(AppAnimation.spring) {
            isSelecting.toggle()
            selectedIDs.removeAll()
        }
    }

    private func exitSelectionMode() {
        withAnimation(AppAnimation.spring) {
            isSelecting = false
            selectedIDs.removeAll()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            #if os(iOS)
            if isSearchActive {
                ListSearchBar(text: $searchText, isFocused: $searchFocused,
                              placeholder: String(localized: "搜索喜欢的歌曲"),
                              identifier: "likedSearch") {
                    searchText = ""
                    searchFocused = false
                    withAnimation(AppAnimation.spring) { showSearch = false }
                }
                .padding(.horizontal, Theme.Spacing.component)
                .padding(.top, Theme.Spacing.small)
                .transition(.opacity)
            } else {
                if !sortedPairs.isEmpty { heroPanel }
                actionRow
            }
            #else
            if !sortedPairs.isEmpty { heroPanel }
            actionRow
            #endif

            if !sortedPairs.isEmpty, !isSearchActive {
                categoryChips
                LikedRoastView(tracks: sortedPairs.map(\.track))
                    .padding(.horizontal, Theme.Layout.contentInset)
            }

            if sortedPairs.isEmpty, !holder.isSettled {
                // Skeleton only while there is nothing to show yet:
                // with songs on screen the footer carries the
                // still-loading note, never skeleton rows under them.
                SongRowsSkeleton(rows: 4)
            } else if sortedPairs.isEmpty {
                // Every platform failed: that is a failure, not an empty
                // library. A partial failure keeps the footnote +
                // retry in `status` below.
                if mode.providers.isEmpty {
                    VStack(spacing: Theme.Spacing.component) {
                        EmptyStateView(icon: "heart", title: "登录后查看喜欢的歌曲",
                                       subtitle: "登录任意平台账号，它喜欢的歌曲会出现在这里")
                        Button("登录") { showLogin = true }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("likedLoginButton")
                    }
                    .frame(minHeight: 300)
                } else if let message = holder.sources.compactMap({ $0.model.errorMessage }).first
                            ?? holder.failedProviders.values.first {
                    ErrorStateView(message: message) { Task { await holder.load() } }
                        .frame(minHeight: 300)
                } else {
                    EmptyStateView(icon: "heart", title: "还没有喜欢的歌曲",
                                   subtitle: "在歌曲上点爱心，它会出现在这里")
                        .frame(minHeight: 300)
                }
            } else if isFiltering {
                SongSearchSummary(
                    count: displayed.count,
                    isSettled: holder.isSettled,
                    onClear: isSearchActive ? nil : { searchText = "" },
                    horizontalPadding: Theme.Layout.contentInset
                )
            }
        }
    }

    /// 本机分类筛选 chips：计数来自当前红心列表，点选只筛
    /// 显示行，播放队列仍是完整排序列表。
    private var categoryChips: some View {
        let summary = LikedClassifier.summary(of: sortedPairs.map(\.track))
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.small) {
                Spacer().frame(width: Theme.Layout.contentInset - Theme.Spacing.small)
                DiscoverChipButton(
                    title: "全部 \(sortedPairs.count)",
                    isSelected: categoryFilter == nil) {
                    categoryFilter = nil
                }
                ForEach(summary, id: \.category) { entry in
                    DiscoverChipButton(
                        title: "\(entry.category.rawValue) \(entry.count)",
                        icon: entry.category.icon,
                        isSelected: categoryFilter == entry.category) {
                        categoryFilter = categoryFilter == entry.category
                            ? nil : entry.category
                    }
                }
                Spacer().frame(width: Theme.Layout.contentInset - Theme.Spacing.small)
            }
            .padding(.vertical, Theme.Spacing.micro)
        }
        .accessibilityIdentifier("likedCategoryChips")
    }

    /// The summary panel: first liked cover, the count as a hero
    /// figure, and the current platform / sort as the quiet line.
    /// Hidden until songs land — a zero count while loading or
    /// after a failure would state something untrue; the skeleton
    /// and the empty/error states below carry those moments.
    private var heroPanel: some View {
        CollectionHeroPanel(
            icon: "heart.fill",
            eyebrow: String(localized: "喜欢的歌曲"),
            count: sortedPairs.count,
            unit: String(localized: "首"),
            subtitle: "\(providerFilter?.name ?? String(localized: "全部平台")) · \(sort.rawValue)",
            coverURL: sortedPairs.first?.track.album.picUrl)
            .padding(.horizontal, Theme.Layout.contentInset)
    }

    /// Two tiers: the play actions as the detail pages' 60pt
    /// capsules (accent play, glass roam), then the platform /
    /// sort filters as quiet glass capsules. The filters stay
    /// reachable with an empty result, so a platform filter that
    /// lands on nothing can always be switched back.
    private var actionRow: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.control) {
            HStack(spacing: Theme.Spacing.control) {
                Button(action: playAll) {
                    Label("播放全部", systemImage: "play.fill")
                        .font(Theme.Typography.body.weight(.semibold))
                        .tracking(-0.2)
                        .frame(maxWidth: .infinity)
                        .frame(height: 60)
                        .foregroundStyle(Theme.onAccent)
                        .background(Theme.accentGradient, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5))
                        .themeShadow(Theme.Shadow.accent)
                }
                .buttonStyle(.pressable)
                .disabled(sortedPairs.isEmpty)
                .opacity(sortedPairs.isEmpty ? 0.45 : 1)
                .accessibilityIdentifier("likedPlayAllButton")
                // 喜爱歌曲漫游：shuffle the liked list and loop it
                // (reshuffle at each natural tail).
                Button(action: roam) {
                    Label("漫游", systemImage: "shuffle")
                        .font(Theme.Typography.body.weight(.semibold))
                        .tracking(-0.2)
                        .frame(maxWidth: .infinity)
                        .frame(height: 60)
                        .foregroundStyle(Theme.accentText)
                        .compatGlass(interactive: true, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        .themeShadow(Theme.Shadow.cover)
                }
                .buttonStyle(.pressable)
                .disabled(sortedPairs.isEmpty)
                .opacity(sortedPairs.isEmpty ? 0.45 : 1)
                .accessibilityIdentifier("likedRoamButton")
            }
            .frame(maxWidth: 328)

            HStack(spacing: Theme.Spacing.small) {
                if holder.sources.count > 1 {
                    Menu {
                        Button("全部平台") { providerFilter = nil }
                        ForEach(holder.sources, id: \.provider) { source in
                            Button(source.provider.name) { providerFilter = source.provider }
                        }
                    } label: {
                        filterCapsuleLabel(providerFilter?.name ?? String(localized: "全部平台"))
                    }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("likedProviderFilter")
                }
                Menu {
                    ForEach(Sort.allCases, id: \.self) { option in
                        Button(option.rawValue) { sort = option }
                    }
                } label: {
                    filterCapsuleLabel(sort.rawValue)
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("likedSortMenu")
                Spacer(minLength: Theme.Spacing.small)
                #if os(macOS)
                // Multi-select download (item 17): macOS has no toolbar
                // entry on this page, so the button lives in the action row.
                Button {
                    toggleSelectionMode()
                } label: {
                    Label(isSelecting ? "完成" : "多选", systemImage: "checkmark.circle")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(Theme.accentText)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("likedMultiSelectButton")
                ListFilterField(placeholder: "搜索喜欢的歌曲", text: $searchText)
                #endif
            }
        }
        .padding(.horizontal, Theme.Layout.contentInset)
    }

    /// One filter capsule: caption label and chevron on interactive
    /// glass, at the shared capsule height.
    private func filterCapsuleLabel(_ title: String) -> some View {
        Label(title, systemImage: "chevron.up.chevron.down")
            .font(Theme.Typography.caption.weight(.semibold))
            .tracking(-0.1)
            .foregroundStyle(Theme.accentText)
            .padding(.horizontal, Theme.Spacing.control)
            .frame(height: Theme.Layout.capsuleButtonHeight)
            .compatGlass(interactive: true, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            .themeShadow(Theme.Shadow.cover)
    }

    /// Pending, failed and still-loading platforms, in the footer:
    /// a failed platform never empties the others' songs, and a
    /// platform that has not arrived yet is named, not silent.
    @ViewBuilder
    private var status: some View {
        let failedModels = holder.sources.filter { $0.model.errorMessage != nil }.map(\.provider)
        let failed = Array(Set(failedModels + Array(holder.failedProviders.keys)))
        if !failed.isEmpty, !sortedPairs.isEmpty {
            ShelfErrorRow(message: failed.map(\.name).sorted().joined(separator: "、") + "喜欢列表") {
                Task { await holder.load() }
            }
        }
        if !holder.pendingProviders.isEmpty {
            HStack(spacing: Theme.Spacing.small) {
                Spacer()
                ProgressView().controlSize(.small)
                Text(String(localized: "正在加载\(holder.pendingProviders.map(\.name).joined(separator: "、"))喜欢列表…"))
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, Theme.Spacing.control)
        } else if !sortedPairs.isEmpty, !holder.isSettled {
            HStack(spacing: Theme.Spacing.small) {
                Spacer()
                ProgressView().controlSize(.small)
                Text(String(localized: "正在加载喜欢列表…"))
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, Theme.Spacing.control)
        }
    }

    private func playAll() {
        let tracks = sortedPairs.map(\.track)
        guard !tracks.isEmpty else { return }
        player.play(tracks: tracks, source: playSource, context: playContext)
    }

    private func roam() {
        let tracks = sortedPairs.map(\.track)
        guard !tracks.isEmpty else { return }
        player.startLikedRoam(tracks: tracks)
        ToastCenter.shared.show(String(localized: "已开启漫游播放"))
    }
}

/// One platform's liked list, loaded in parallel with the others. The base
/// platform keeps its exact current loader; a non-base platform loads under
/// its own scope, with a provider-scoped snapshot key, so a QQ liked list
/// opened while the base is NetEase loads from QQ, not NetEase.
///
/// Sources are built from whatever libraries are already known and load
/// at once; the aggregate refresh runs behind them and only adds the
/// platforms that were not ready yet — a slow platform never holds back
/// the rest, and no liked list is fetched twice for one opening.
@MainActor
final class LikedSongsSources: ObservableObject {
    struct Source {
        let provider: MusicProvider
        let playlist: PlaylistSummary
        let model: PlaylistContent
        let scope: String
    }

    @Published private(set) var sources: [Source] = []
    /// True from the start: the first frame is loading, not empty.
    @Published private(set) var isLoading = true
    /// Signed-in platforms whose liked list is not known yet.
    @Published private(set) var pendingProviders: [MusicProvider] = []
    /// Platforms whose library failed to load, with the reason.
    @Published private(set) var failedProviders: [MusicProvider: String] = [:]
    /// Bumped whenever anything the merged list reads changes; the
    /// view's caches key on it, so a body pass never re-merges or
    /// re-sorts more than once per change.
    @Published private(set) var revision = 0

    private var generation = 0
    private var loadTask: Task<Void, Never>?
    private var subscriptions: [MusicProvider: AnyCancellable] = [:]
    private var loadingModels: Set<MusicProvider> = []
    /// Tracks un-liked while the page is open: removed locally at
    /// once, without waiting for a refetch to agree.
    private var removedIDs: [MusicProvider: Set<Int>] = [:]
    private var knownLikedIDs: [MusicProvider: Set<Int>] = [:]
    private var mergedCache: (key: String, pairs: [(track: Track, provider: MusicProvider)])?
    private var sortedCache: (key: String, pairs: [(track: Track, provider: MusicProvider)])?
    private var marksCache: (key: String, marks: [Int: String])?

    /// Rank-round-robin merge: each platform's list contributes its next
    /// track in turn; a track id already seen is skipped, never duplicated.
    nonisolated static func merge(_ inputs: [(provider: MusicProvider, tracks: [Track])]) -> [(track: Track, provider: MusicProvider)] {
        var out: [(track: Track, provider: MusicProvider)] = []
        var seen: Set<Int> = []
        var index = 0
        var active = inputs.filter { !$0.tracks.isEmpty }
        while !active.isEmpty {
            var next: [(provider: MusicProvider, tracks: [Track])] = []
            for (provider, tracks) in active where index < tracks.count {
                let track = tracks[index]
                if seen.insert(track.id).inserted { out.append((track: track, provider: provider)) }
                next.append((provider: provider, tracks: tracks))
            }
            active = next
            index += 1
        }
        return out
    }

    // MARK: - Cached merged list

    func merged(filter: MusicProvider?) -> [(track: Track, provider: MusicProvider)] {
        let key = "\(revision)|\(filter?.rawValue ?? "all")"
        if let mergedCache, mergedCache.key == key { return mergedCache.pairs }
        let inputs = sources
            .filter { filter == nil || $0.provider == filter }
            .map { source in
                (provider: source.provider,
                 tracks: source.model.orderedTracks.filter {
                     !(removedIDs[source.provider]?.contains($0.id) ?? false)
                 })
            }
        let pairs = Self.merge(inputs)
        mergedCache = (key, pairs)
        return pairs
    }

    func sortedPairs(sort: LikedSongsView.Sort, filter: MusicProvider?) -> [(track: Track, provider: MusicProvider)] {
        let key = "\(revision)|\(filter?.rawValue ?? "all")|\(sort.rawValue)"
        if let sortedCache, sortedCache.key == key { return sortedCache.pairs }
        let base = merged(filter: filter)
        let pairs: [(track: Track, provider: MusicProvider)]
        switch sort {
        case .original:
            pairs = base
        case .title, .artist:
            // Sort keys are computed once per track, not per comparison.
            let decorated = base.map { pair in
                (key: (sort == .title ? pair.track.name : pair.track.artistNames).lowercased(), pair: pair)
            }
            pairs = decorated.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
                .map(\.pair)
        }
        sortedCache = (key, pairs)
        return pairs
    }

    func marks(filter: MusicProvider?) -> [Int: String] {
        guard filter == nil else { return [:] }
        let key = "\(revision)"
        if let marksCache, marksCache.key == key { return marksCache.marks }
        var marks: [Int: String] = [:]
        for pair in merged(filter: nil) { marks[pair.track.id] = pair.provider.shortName }
        marksCache = (key, marks)
        return marks
    }

    var isSettled: Bool {
        !isLoading && pendingProviders.isEmpty
            && !sources.contains { $0.model.isLoading || $0.model.isLoadingMore }
    }

    // MARK: - Loading

    /// Coalesced: a second call while one runs joins it instead of
    /// clearing the page and re-asking every platform.
    func load() async {
        if let loadTask { await loadTask.value; return }
        let task = Task { await performLoad() }
        loadTask = task
        await task.value
        loadTask = nil
    }

    private func performLoad() async {
        generation += 1
        let generation = generation
        isLoading = true
        defer { if generation == self.generation { isLoading = false } }
        // Build from what is already known and load those at once;
        // the refresh behind them adds whatever was not ready.
        let ready = reconcile(retryFailed: true)
        async let refreshed: Void = refreshAndReconcile(generation: generation)
        await loadModels(ready)
        await refreshed
    }

    private func refreshAndReconcile(generation: Int) async {
        await AggregateMode.shared.refresh()
        guard generation == self.generation, !Task.isCancelled else { return }
        await loadModels(reconcile())
    }

    /// Account / library / like changes while the page is open:
    /// add newly-ready platforms, drop signed-out ones, remove
    /// un-liked tracks locally, reload a platform that gained likes.
    func reconcileAndLoad() async {
        let changed = reconcile()
        applyLikedChanges()
        await loadModels(changed)
    }

    private func loadModels(_ providers: [MusicProvider]) async {
        let targets = providers.filter { loadingModels.insert($0).inserted }
        guard !targets.isEmpty else { return }
        await withTaskGroup(of: MusicProvider.self) { group in
            for provider in targets {
                guard let source = sources.first(where: { $0.provider == provider }) else { continue }
                group.addTask {
                    await source.model.load()
                    return provider
                }
            }
            for await provider in group { loadingModels.remove(provider) }
        }
        revision += 1
    }

    /// Brings `sources` in line with the signed-in enabled platforms.
    /// Existing sources with the same playlist and scope are kept
    /// (their songs stay on screen); returns the providers whose
    /// model still needs loading.
    @discardableResult
    private func reconcile(retryFailed: Bool = false) -> [MusicProvider] {
        let mode = AggregateMode.shared
        let account = AccountStore.shared
        let desired = mode.providers
        var next: [Source] = []
        var toLoad: [MusicProvider] = []
        var pending: [MusicProvider] = []
        var failed: [MusicProvider: String] = [:]
        for provider in desired {
            guard let playlist = mode.likedPlaylist(of: provider) else {
                if let error = mode.libraries[provider]?.error {
                    failed[provider] = error
                } else {
                    pending.append(provider)
                }
                continue
            }
            let scope = "\(provider.rawValue):\(mode.userID(of: provider) ?? "guest")"
            if let existing = sources.first(where: { $0.provider == provider }),
               existing.playlist.id == playlist.id, existing.scope == scope {
                next.append(existing)
                if existing.model.detail == nil,
                   existing.model.errorMessage == nil || retryFailed,
                   !loadingModels.contains(provider) {
                    toLoad.append(provider)
                }
                continue
            }
            let model: PlaylistContent
            if provider == account.provider {
                model = PlaylistContent(
                    playlistID: playlist.id,
                    detailPageLoader: { id, onPage in
                        try await MusicAPI.playlistDetail(id: id, onPage: onPage)
                    })
            } else {
                model = PlaylistContent(
                    playlistID: playlist.id,
                    accountScope: { "\(provider.rawValue):\(mode.userID(of: provider) ?? "guest")" },
                    detailLoader: { id in
                        try await MusicProviderContext.scope(provider) {
                            if id < 0 { return try await PlatformMusicAPI.shared.playlistDetail(id: id) }
                            return try await MusicAPI.playlistDetail(id: id)
                        }
                    },
                    detailPageLoader: { id, onPage in
                        try await MusicProviderContext.scope(provider) {
                            if id < 0 {
                                return try await PlatformMusicAPI.shared.playlistDetail(id: id, onPage: onPage)
                            }
                            return try await MusicAPI.playlistDetail(id: id, onPage: onPage)
                        }
                    },
                    tracksLoader: { ids in
                        try await MusicProviderContext.scope(provider) {
                            try await MusicAPI.songDetails(ids: ids)
                        }
                    })
            }
            next.append(Source(provider: provider, playlist: playlist, model: model, scope: scope))
            toLoad.append(provider)
            removedIDs[provider] = nil
            knownLikedIDs[provider] = nil
        }
        let dropped = Set(sources.map(\.provider)).subtracting(next.map(\.provider))
        for provider in dropped {
            subscriptions[provider] = nil
            removedIDs[provider] = nil
            knownLikedIDs[provider] = nil
        }
        // Forward each list's changes so the merged view refreshes as pages land.
        for source in next where subscriptions[source.provider] == nil
            || sources.first(where: { $0.provider == source.provider })?.model !== source.model {
            subscriptions[source.provider] = source.model.objectWillChange.sink { [weak self] in
                guard let self else { return }
                self.revision += 1
                self.objectWillChange.send()
            }
        }
        if next.map(\.provider) != sources.map(\.provider)
            || zip(next, sources).contains(where: { $0.model !== $1.model }) {
            revision += 1
        }
        sources = next
        pendingProviders = pending
        failedProviders = failed
        return toLoad
    }

    private func applyLikedChanges() {
        let mode = AggregateMode.shared
        let account = AccountStore.shared
        for source in sources {
            let provider = source.provider
            // Only trust the liked set once that platform's library
            // has actually loaded; an empty set before that is
            // "unknown", not "un-liked everything".
            let known = provider == account.provider
                ? account.likedSongsPlaylist != nil
                : !(mode.libraries[provider]?.playlists.isEmpty ?? true)
            guard known else { continue }
            let current = mode.likedIDs(of: provider)
            guard let previous = knownLikedIDs[provider] else {
                knownLikedIDs[provider] = current
                continue
            }
            guard current != previous else { continue }
            knownLikedIDs[provider] = current
            let unliked = previous.subtracting(current)
            if !unliked.isEmpty {
                removedIDs[provider, default: []].formUnion(unliked)
                revision += 1
            }
            if !current.subtracting(previous).isEmpty {
                // A newly liked track is not in the loaded list yet.
                Task { await loadModels([provider]) }
            }
        }
    }
}
