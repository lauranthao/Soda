import SwiftUI

// MARK: - 最近播放

/// 最近播放 lists songs by when they were last played, like the official
/// client; the two ranking tabs are its 听歌排行, ordered by play count.
struct RecentsView: View {
    private enum Mode: Hashable {
        case recent, week, allTime
    }

    /// A row of either list: the song plus what its trailing column shows.
    private struct Record: Hashable {
        let song: Track
        let detail: String?
    }

    @State private var records: [Record] = []
    @State private var mode = Mode.recent
    /// Which tab `records` holds, so a revisit refreshes in place.
    @State private var loadedMode: Mode?
    @State private var isLoading = true
    @State private var loadError: String?
    /// Confirming the local-history clear (local mode, 最近播放 tab).
    @State private var confirmsClear = false
    /// The local recents store the page reads directly in local mode.
    @ObservedObject private var localHistory = LocalPlaybackHistory.shared
    /// The platforms offering a cloud 最近播放 list, for the source
    /// picker (本地 + every provider supporting
    /// recentPlays — QQ has no endpoint, so it never appears).
    @ObservedObject private var aggregateMode = AggregateMode.shared
    /// The picked source, page-local: nil is this device's
    /// history, a provider is that platform's own cloud records.
    @State private var selection: MusicProvider?
    /// Which provider `records` holds (nil = this device), so the
    /// 60-second throttle keys off the shown source as well as the tab.
    @State private var loadedProvider: MusicProvider?
    /// When the current tab's last network load succeeded. Track changes
    /// do not reorder this list (a local prepend used to move the tapped
    /// song to the head at once — chen 2026-12-02); the network load
    /// runs at most once every 60 seconds per tab.
    @State private var lastLoadedAt: Date?

    /// Signed-in, enabled platforms with a 最近播放 endpoint, in the
    /// user's order.
    private var providers: [MusicProvider] { aggregateMode.providers.filter { $0.supports(.recentPlays) } }

    /// A platform switched off meanwhile falls back to this device's
    /// history.
    private var effectiveProvider: MusicProvider? { selection.flatMap { providers.contains($0) ? $0 : nil } }

    @EnvironmentObject private var account: AccountStore
    private let player = PlayerService.shared

    var body: some View {
        TrackListScrollView(trackIDs: records.map { $0.song.id }, style: .compact,
                            spacing: Theme.Layout.sectionSpacing) {
            VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                #if os(iOS)
                // Big title + avatar on the 24pt content edge (see
                // PageTitleHeader); the 16pt stack spacing carries
                // the rhythm into the hero panel and controls.
                PageTitleHeader(title: "最近播放")
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.top, Theme.Layout.pageTopPadding)
                #endif
                if !records.isEmpty { heroPanel }

                // Two tiers instead of one crowded row: the tab
                // picker takes the full width, then the source,
                // clear and play actions sit on their own line at
                // the shared capsule height.
                VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                    Picker("", selection: $mode) {
                        Text("最近播放").tag(Mode.recent)
                        Text("本周排行").tag(Mode.week)
                        Text("总排行").tag(Mode.allTime)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    HStack(spacing: Theme.Spacing.small) {
                        // Source picker: this device's records, or
                        // one platform's own cloud records — each
                        // its own list, not one mixed list (chen
                        // 2026-12-07: 本地和网易云的数据不能是一样的).
                        // Only on the 最近播放 tab; the ranking tabs
                        // keep the current platform, as before.
                        if mode == .recent {
                            Menu {
                                Picker("播放记录来源", selection: $selection) {
                                    Text("本地").tag(MusicProvider?.none)
                                    ForEach(providers) { Text($0.name).tag(MusicProvider?.some($0)) }
                                }
                                .pickerStyle(.inline)
                            } label: {
                                HStack(spacing: Theme.Spacing.small) {
                                    if let provider = effectiveProvider {
                                        PlatformMark(provider: provider, size: 16)
                                    }
                                    Text(effectiveProvider?.name ?? "本地")
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(Theme.Typography.caption)
                                }
                                .font(Theme.Typography.caption.weight(.semibold))
                                .tracking(-0.1)
                                .foregroundStyle(Theme.accentText)
                                .padding(.horizontal, Theme.Spacing.control)
                                .frame(height: Theme.Layout.capsuleButtonHeight)
                                .compatGlass(interactive: true, in: Capsule())
                                .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                                .themeShadow(Theme.Shadow.cover)
                            }
                            .buttonStyle(.pressable)
                            .accessibilityIdentifier("recentsSourceMenu")
                        }

                        Spacer(minLength: Theme.Spacing.small)

                        // Local records clear from the "…" menu, with
                        // a confirm alert (cloud records are the
                        // platform's own, so there is nothing to
                        // clear here).
                        if mode == .recent,
                           effectiveProvider == nil,
                           !records.isEmpty {
                            Menu {
                                Button("清空本地播放记录", role: .destructive) { confirmsClear = true }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(Theme.Typography.body.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 44, height: 44)
                                    .compatGlass(interactive: true, in: Circle())
                                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                                    .themeShadow(Theme.Shadow.cover)
                                    .contentShape(Circle())
                            }
                            .accessibilityIdentifier("recentsClearMenu")
                        }

                        DetailPlayButton(disabled: records.isEmpty) {
                            player.play(tracks: records.map(\.song), source: .none, context: .recents)
                        }
                        .opacity(records.isEmpty ? 0.45 : 1)
                    }
                }
                .padding(.horizontal, Theme.Layout.contentInset)

                if isLoading {
                    // Skeleton rows in the track-row shape (see
                    // SongRowsSkeleton): the bare spinner read as a
                    // stall on a page whose rows are the content.
                    SongRowsSkeleton(rows: 4)
                } else if let loadError, records.isEmpty {
                    ErrorStateView(message: loadError) { Task { await load(force: true) } }
                        .frame(minHeight: 300)
                } else if records.isEmpty {
                    EmptyStateView(icon: "clock", title: "暂无播放记录",
                                   subtitle: "播放过的歌曲会出现在这里")
                        .frame(minHeight: 300)
                }
            }
        } rows: { layout in
            recordList(layout: layout)
                .padding(.horizontal, Theme.Layout.trackListInset)
        } footer: {
            PlayerClearanceSpacer()
                .padding(.bottom, Theme.Layout.pageBottomPadding)
        }
        // No system title on iOS: the big title is the in-content
        // PageTitleHeader above (chen 2026-12-02: a small title next to
        // the big one reads the name twice at rest). macOS keeps the
        // title: the desktop band reads it from the window title.
        #if os(macOS)
        .navigationTitle("最近播放")
        #endif
        // The page takes its tint from the most recent cover, the
        // same artwork background the detail and downloaded pages
        // use; with no records there is no cover and the page
        // keeps its own surface.
        .detailArtworkBackground(records.first?.song.album.picUrl)
        // 最近播放 follows the system light/dark only (chen
        // 2026-12-13): an opaque system base under the artwork
        // tint, so the wallpaper layer every pushed page carries
        // never shows through on this page. Other pages keep
        // their wallpaper.
        .background { Platform.windowBackgroundColor.ignoresSafeArea() }
        .task(id: "\(account.provider.rawValue)-\(mode)-\(effectiveProvider?.rawValue ?? "local")") {
            await load()
        }
        // A play or a cut only refreshes from the network (throttled to
        // once every 60 seconds): the played song used to be prepended to
        // the head of this list at once, so tapping a song deep in the
        // list made it jump to the top of the page (chen 2026-12-02).
        // The home shelf keeps its own instant prepend — it is
        // horizontal, so nothing jumps vertically there.
        .onReceive(player.$currentTrack) { _ in
            Task { await load() }
        }
        // A new local record lands ~0.4s after the song is heard, not
        // on the track change, so the list also follows the store
        // directly in local mode.
        .onReceive(localHistory.$records) { _ in
            if mode == .recent, effectiveProvider == nil {
                applyLocalRecords()
            }
        }
        .alert("清空本地播放记录？", isPresented: $confirmsClear) {
            Button("清空", role: .destructive) { localHistory.clear() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("各音乐平台账号中的播放记录不受影响")
        }
        // Landscape Cover Flow (Phase 9, N11): the records in view order.
        .phoneCoverFlow(title: String(localized: "最近播放"), tracks: records.map(\.song),
                        isLoading: isLoading, cover: records.first?.song.album.picUrl,
                        source: .none, context: .recents)
    }

    /// The summary panel: most recent cover, the count as a hero
    /// figure, and the tab / source as the quiet line. Hidden
    /// until records land — a zero count while loading or after
    /// a failure would state something untrue; the skeleton and
    /// the empty/error states carry those moments.
    private var heroPanel: some View {
        CollectionHeroPanel(
            icon: "clock",
            eyebrow: modeTitle,
            count: records.count,
            unit: String(localized: "首"),
            subtitle: heroSubtitle,
            coverURL: records.first?.song.album.picUrl)
            .padding(.horizontal, Theme.Layout.contentInset)
    }

    private var modeTitle: String {
        switch mode {
        case .recent: return String(localized: "最近播放")
        case .week: return String(localized: "本周排行")
        case .allTime: return String(localized: "总排行")
        }
    }

    private var heroSubtitle: String {
        switch mode {
        case .recent:
            return effectiveProvider?.name ?? String(localized: "本地记录")
        case .week, .allTime:
            return String(localized: "按播放次数")
        }
    }

    @ViewBuilder
    private func recordList(layout: TrackListView.Layout) -> some View {
        switch layout {
        case .stack:
            // Card-face rows breathe at the small spacing step,
            // the same rhythm TrackListView gives its card rows.
            LazyVStack(spacing: Theme.Spacing.small) {
                // The row gets its element, never an index back into the
                // live array: the snapshot and the array can disagree
                // while a load lands, and `records[index]` then traps.
                ForEach(Array(records.enumerated()), id: \.offset) { index, record in
                    recordRow(record, at: index)
                }
            }
        #if os(macOS)
        case .singleRow(let index):
            if records.indices.contains(index) {
                recordRow(records[index], at: index)
            }
        #endif
        }
    }

    private func recordRow(_ record: Record, at index: Int) -> some View {
        return TrackRow(
            track: record.song,
            index: index + 1,
            style: .compact,
            trailingText: record.detail,
            cardFace: true
        ) {
            player.play(tracks: records.map(\.song), source: .none, startAt: record.song,
                        context: .recents)
        }
    }

    /// Maps the local store onto the list. The store loads
    /// synchronously, so there is no loading state here.
    private func applyLocalRecords() {
        records = localHistory.records.map { Record(song: $0.song, detail: Self.relativeTime($0.playedAt)) }
        loadedMode = .recent
        loadedProvider = nil
        loadError = nil
        isLoading = false
    }

    private func load(force: Bool = false) async {
        // Switching tabs shows the skeleton instead of the other tab's rows.
        let requested = mode
        // 加载旗标用 defer 清，只在本次加载仍是当前 tab 时清
        // （gate.isCurrent 的等价写法）——
        // 取消后提前 return 的路（guard !Task.isCancelled）不能把旗标
        // 留在 true，否则页面的菊花一直转；切走 tab 的旧加载不碰新
        // tab 的旗标。
        defer { if requested == mode { isLoading = false } }
        // 最近播放 follows the source picker (nil = this device's
        // records); the ranking tabs follow the current platform, as
        // before. A picked platform that
        // was switched off meanwhile falls back to local (see
        // effectiveProvider).
        let currentProvider = MusicProviderContext.shared.current
        let provider: MusicProvider
        if requested == .recent {
            guard let selected = effectiveProvider else {
                applyLocalRecords()
                return
            }
            provider = selected
        } else {
            provider = currentProvider
        }
        loadError = nil
        // Which provider × tab combinations have a read endpoint
        // (MusicServiceCatalog .recentPlays / .playRanking): 最近播放 has
        // no QQ endpoint, and the ranking tabs have no qishui / bodian
        // endpoint — those combinations show the empty state instead of
        // another account's records. Do not invent an endpoint for them.
        // (The picker only offers providers with a recentPlays
        // endpoint, so the recent tab never hits the QQ branch.)
        let noEndpoint = (provider == .qq && requested == .recent)
            || ((provider == .qishui || provider == .bodian) && requested != .recent)
        if noEndpoint {
            records = []
            loadedMode = requested
            loadedProvider = provider
            isLoading = false
            return
        }
        // Throttle: the same tab's network load runs at most once every
        // 60 seconds — track changes already prepend locally, so the
        // throttle never leaves the list stale. A tab switch
        // (loadedMode != requested) always loads, and the explicit retry
        // passes force: true.
        if !force, loadedMode == requested, loadedProvider == provider,
           let last = lastLoadedAt, Date().timeIntervalSince(last) < 60 {
            isLoading = false
            return
        }
        if provider == .qq && requested != .recent {
            if loadedMode != requested {
                records = []
                loadedMode = nil
                loadedProvider = nil
            }
            isLoading = records.isEmpty
            // 本周 period 2，总排行 period 4。
            do {
                let ranking = try await PlatformMusicAPI.shared.qqListeningRank(period: requested == .week ? 2 : 4)
                let loaded = ranking.map { Record(song: $0.song, detail: String(localized: "\($0.playCount) 次")) }
                guard !Task.isCancelled, requested == mode else { return }
                records = loaded
                loadedMode = requested
                loadedProvider = provider
                lastLoadedAt = Date()
                isLoading = false
            } catch {
                guard !Task.isCancelled, requested == mode else { return }
                loadError = error.localizedDescription
                isLoading = false
            }
            return
        }
        // Only the NetEase ranking path needs a NetEase uid. 最近播放 and
        // the kugou ranking read from the current platform's session, so a
        // kugou / qishui / bodian login with no NetEase uid must not be
        // blocked here. For kugou the uid argument is ignored by the
        // MusicAPI.playRecords dispatch; 0 stands in when the profile
        // carries no uid at all.
        let rankingUID = account.profile?.userId
        if provider == .netease && requested != .recent && rankingUID == nil {
            // No profile, no ranking endpoint: clear the tab instead of
            // leaving the previous tab's records on screen under this
            // tab (same shape as the noEndpoint branch below).
            records = []
            loadedMode = requested
            loadedProvider = provider
            isLoading = false
            return
        }
        if loadedMode != requested {
            records = []
            loadedMode = nil
            loadedProvider = nil
        }
        isLoading = records.isEmpty
        do {
            let loaded: [Record]
            switch requested {
            case .recent:
                // The picked platform's own cloud records, fetched in
                // that platform's session.
                let plays = try await MusicProviderContext.scope(provider) {
                    try await MusicAPI.recentSongs()
                }
                loaded = plays.map { Record(song: $0.song, detail: Self.relativeTime($0.playedAt)) }
            case .week, .allTime:
                let ranking = try await MusicAPI.playRecords(uid: rankingUID ?? 0, week: requested == .week)
                loaded = ranking.map { Record(song: $0.song, detail: String(localized: "\($0.playCount) 次")) }
            }
            guard !Task.isCancelled, requested == mode else { return }
            records = loaded
            loadedMode = requested
            loadedProvider = provider
            lastLoadedAt = Date()
            isLoading = false
        } catch {
            guard !Task.isCancelled, requested == mode else { return }
            loadError = error.localizedDescription
            isLoading = false
        }
    }

    private static func relativeTime(_ date: Date?) -> String? {
        guard let date else { return nil }
        return min(date, Date()).formatted(.relative(presentation: .named))
    }
}

// MARK: - 音乐云盘

struct CloudView: View {
    // Aggregated cloud drives (Phase 5, N9): NetEase + QQ 微云 + Kugou,
    // loaded per platform in parallel. No upload UI anywhere.
    @StateObject private var model = CloudLibraryContent()
    @ObservedObject private var mode = AggregateMode.shared
    @EnvironmentObject private var account: AccountStore
    #if os(iOS)
    @State private var showSearch = false
    @State private var searchFocused = false
    #endif

    private let player = PlayerService.shared

    private var isSearchActive: Bool {
        #if os(iOS)
        return showSearch
        #else
        return false
        #endif
    }

    /// The page title, shared by the navigation title and the in-content
    /// PageTitleHeader below: "搜索云盘歌曲" while the in-list search is
    /// open, "音乐云盘" otherwise.
    private var pageTitle: String {
        isSearchActive ? String(localized: "搜索云盘歌曲") : String(localized: "音乐云盘")
    }

    private var isFiltering: Bool { TrackSearch.query(model.filter) != nil }

    /// Which header state the cloud list is in. Searching outranks
    /// the empty drive: a filtered-to-zero list is a no-match
    /// search, not an empty cloud. Pure, so the branch order is
    /// testable without the model.
    enum ListState: Equatable {
        case loading, error, searching, empty, content
    }

    nonisolated static func listState(isLoading: Bool, itemsEmpty: Bool,
                                      hasError: Bool, isFiltering: Bool,
                                      filteredEmpty: Bool) -> ListState {
        if isLoading { return .loading }
        if itemsEmpty && hasError { return .error }
        if isFiltering { return .searching }
        if filteredEmpty { return .empty }
        return .content
    }

    var body: some View {
        ScrollViewReader { proxy in
            list
                // No system title on iOS: the big title is the in-content
                // PageTitleHeader in list (chen 2026-12-02: a small title
                // next to the big one reads the name twice at rest).
                // macOS keeps the title: the desktop band reads it from
                // the window title.
                #if os(macOS)
                .navigationTitle(pageTitle)
                #endif
                #if os(iOS)
                .scrollDismissesKeyboard(.interactively)
                .toolbar {
                    if !isSearchActive && !model.items.isEmpty {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button {
                                withAnimation(AppAnimation.spring) {
                                    showSearch = true
                                    proxy.scrollTo("cloudTop", anchor: .top)
                                }
                                searchFocused = true
                            } label: {
                                Label("在云盘内查找", systemImage: "magnifyingglass")
                            }
                            .accessibilityIdentifier("cloudSearchButton")
                        }
                    }
                }
                #endif
        }
        .task(id: account.provider) {
            if !model.isComplete {
                await model.load()
            }
        }
        .onChange(of: mode.browsingProviders) { _ in
            // A platform was enabled/disabled in settings: reload the drive set.
            Task { await model.load() }
        }
        .onChange(of: model.providers) { _ in
            if let filter = model.providerFilter, !model.providers.contains(filter) {
                model.providerFilter = nil
            }
        }
        // Landscape Cover Flow (Phase 9, N11): the drive in the
        // provider filter's scope, the same queue 播放全部 starts.
        .phoneCoverFlow(title: String(localized: "音乐云盘"),
                        tracks: model.tracks(for: model.providerFilter),
                        isLoading: model.isLoading,
                        cover: model.tracks(for: model.providerFilter).first?.album.picUrl,
                        source: .cloud, context: .cloud)
    }

    private var list: some View {
        let displayed = model.filteredTracks
        return TrackListScrollView(trackIDs: displayed.map(\.id), style: .compact) {
            VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                #if os(iOS)
                // Big title + avatar on the 24pt content edge (see
                // PageTitleHeader). The 16pt stack spacing + the action
                // row's 12pt top padding = the 28pt section gap below it
                // (24pt while the search bar is open: its top padding is 8).
                PageTitleHeader(title: pageTitle)
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.top, Theme.Layout.pageTopPadding)
                #endif
                header(matchCount: displayed.count)
            }
            .id("cloudTop")
            #if os(iOS)
            .background {
                if !model.items.isEmpty {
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
            // A search result plays the whole cloud list from that song.
            TrackListView(tracks: displayed, style: .compact, source: .cloud, context: .cloud,
                          layout: layout, queue: model.tracks(for: model.providerFilter),
                          rowTrailingText: model.providerFilter == nil ? model.providerMarks : [:])
                .padding(.horizontal, Theme.Layout.trackListInset)
        } footer: {
            VStack(spacing: Theme.Spacing.control) {
                status
                PlayerClearanceSpacer()
                    .padding(.bottom, Theme.Layout.pageBottomPadding)
            }
        }
    }

    @ViewBuilder
    private func header(matchCount: Int) -> some View {
        #if os(iOS)
        if isSearchActive {
            ListSearchBar(text: $model.filter, isFocused: $searchFocused,
                          placeholder: String(localized: "搜索云盘歌曲"),
                          identifier: "cloudSearch") {
                model.filter = ""
                searchFocused = false
                withAnimation(AppAnimation.spring) { showSearch = false }
            }
            .padding(.horizontal, Theme.Spacing.component)
            .padding(.top, Theme.Spacing.small)
            .transition(.opacity)
        } else {
            actionRow
        }
        #else
        actionRow
        #endif

        switch Self.listState(isLoading: model.isLoading,
                              itemsEmpty: model.items.isEmpty,
                              hasError: model.errorMessage != nil,
                              isFiltering: isFiltering,
                              filteredEmpty: model.filteredTracks.isEmpty) {
        case .loading:
            // Skeleton rows in the track-row shape (see
            // SongRowsSkeleton): the bare spinner read as a stall on a
            // page whose rows are the content.
            SongRowsSkeleton(rows: 4)
        case .error:
            ErrorStateView(message: model.errorMessage ?? "") {
                Task { await model.load() }
            }
            .frame(minHeight: 300)
        case .searching:
            // A search with no match says so here (SongSearchSummary's
            // empty state) — it must not fall into the empty-drive
            // branch below, which is what "云盘还没有歌曲" on a
            // no-match search was.
            SongSearchSummary(
                count: matchCount,
                isSettled: !model.isLoadingMore && model.errorMessage == nil,
                onClear: isSearchActive ? nil : { model.filter = "" },
                horizontalPadding: Theme.Layout.contentInset
            )
        case .empty:
            // A selected platform can be empty while the others have songs.
            EmptyStateView(icon: "icloud",
                           title: model.providerFilter == nil ? "云盘还没有歌曲" : "该平台云盘还没有歌曲",
                           subtitle: "在官方客户端上传的歌曲会出现在这里")
                .frame(minHeight: 300)
        case .content:
            EmptyView()
        }
    }

    private var actionRow: some View {
        HStack {
            if let sizeInfo {
                Text(sizeInfo)
                    .font(Theme.Typography.caption.weight(.semibold))
                    .tracking(0.2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .padding(.horizontal, Theme.Spacing.control)
                    .padding(.vertical, 6)
                    .background(Theme.Surface.wash, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            }
            if model.providers.count > 1 {
                Menu {
                    Button("全部云盘") { model.providerFilter = nil }
                    ForEach(model.providers, id: \.self) { provider in
                        Button(provider.name) { model.providerFilter = provider }
                    }
                } label: {
                    Label(model.providerFilter?.name ?? String(localized: "全部云盘"), systemImage: "chevron.up.chevron.down")
                        .font(Theme.Typography.secondary.weight(.semibold))
                        .tracking(-0.1)
                        .foregroundStyle(Theme.accentText)
                        .padding(.horizontal, Theme.Spacing.control)
                        .frame(height: Theme.Layout.capsuleButtonHeight)
                        .background(Theme.Surface.wash, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        .themeShadow(Theme.Shadow.cover)
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("cloudProviderFilter")
            }
            Spacer()
            DetailPlayButton(disabled: model.filteredTracks.isEmpty) {
                player.play(tracks: model.tracks(for: model.providerFilter), source: .cloud, context: .cloud)
            }
            #if os(macOS)
            ListFilterField(placeholder: "搜索云盘歌曲", text: $model.filter)
            #endif
        }
        .padding(.horizontal, Theme.Layout.contentInset)
        .padding(.top, Theme.Spacing.control)
    }

    /// Paging progress and a partial load's retry, so a search's results are
    /// never mistaken for the whole cloud.
    @ViewBuilder
    private var status: some View {
        // A single platform's failure shows even when the others
        // loaded empty: gating on items hid it behind the empty
        // state, with no sign anything had failed.
        if model.items.isEmpty, !model.providerErrors.isEmpty, model.errorMessage == nil {
            ShelfErrorRow(message: model.providerErrors.keys.map(\.name).sorted().joined(separator: "、") + "云盘") {
                Task { await model.retryFailed() }
            }
        }
        if !model.items.isEmpty {
            if model.isLoadingMore {
                HStack(spacing: Theme.Spacing.small) {
                    Spacer()
                    ProgressView().controlSize(.small)
                    Text(isFiltering ? String(localized: "正在加载云盘，搜索结果会继续更新…")
                                     : String(localized: "正在加载云盘…"))
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.vertical, Theme.Spacing.control)
            } else if !model.isComplete, let message = model.errorMessage {
                ShelfErrorRow(message: String(localized: "云盘未完整加载，搜索结果可能不完整") + " " + message) {
                    Task { await model.load() }
                }
            } else if !model.providerErrors.isEmpty {
                // Some platforms failed while the others loaded: footnote,
                // not an error screen — their songs stay on screen.
                ShelfErrorRow(message: model.providerErrors.keys.map(\.name).sorted().joined(separator: "、") + "云盘") {
                    Task { await model.retryFailed() }
                }
            }
        }
    }

    private var sizeInfo: String? {
        guard let size = model.usedBytes, let max = model.maxBytes, max > 0 else { return nil }
        let used = String(format: "%.1f", Double(size) / 1_073_741_824)
        let total = String(format: "%.0f", Double(max) / 1_073_741_824)
        return String(localized: "已使用 \(used) GB / \(total) GB")
    }
}
