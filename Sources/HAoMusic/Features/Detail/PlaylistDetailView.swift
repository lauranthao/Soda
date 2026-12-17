import SwiftUI

struct PlaylistDetailView: View {
    let playlistID: Int
    var isLikedList = false
    var recommendationContext: RecommendationContext?
    /// Which platform this playlist belongs to (Phase 5): nil = the
    /// current platform (every link that does not switch). A set provider
    /// scopes the detail + track loads to that platform, so a QQ playlist
    /// opened while the base is NetEase loads from QQ, not NetEase.
    var pageProvider: MusicProvider?

    @StateObject private var model: PlaylistContent
    @ObservedObject private var downloads = DownloadManager.shared
    /// The page provider's login id lives on the account manager (via
    /// AggregateMode), not on the base AccountStore — so the view
    /// observes it too: a late settle of a non-base login recomputes
    /// the body, the refresh key restarts the load under the settled
    /// scope, and the queue gate re-evaluates.
    @ObservedObject private var musicAccounts = MusicAccountManager.shared
    // This page only sends playback commands; individual rows observe playback.
    private let player = PlayerService.shared
    @EnvironmentObject private var account: AccountStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.openLogin) private var openLogin
    @State private var showFullDescription = false
    @State private var isSubscribing = false
    @State private var isStartingHeartbeat = false
    @State private var showDeleteConfirm = false
    /// 私信分享（batch 腿 B，功能第 4 项）：歌单发私信 / 转发到动态。
    @State private var showMessageShare = false
    /// Multi-select download (batch leg A item 17): the checkbox rows
    /// come from `TrackListView.selection`; entering or leaving clears
    /// the set, so a stale checked set never survives into the next entry.
    @State private var isSelecting = false
    @State private var selectedIDs: Set<Int> = []
    /// The detail load's refresh gate: a restart within 300s with the
    /// same key is a no-op.
    @State private var refreshGate = PanelRefreshGate()
    /// The auth generation of the platform this playlist belongs to
    /// (the page provider, not the base): a re-login after an expired
    /// session changes the refresh keys, so the detail refetches
    /// instead of sitting on the old gate.
    private var pageAuthEpoch: String {
        let provider = pageProvider ?? MusicProviderContext.shared.current
        return MusicProviderContext.shared.authEpoch(of: provider).uuidString
    }
    @Environment(\.dismiss) private var dismiss

    init(playlistID: Int, isLikedList: Bool = false, recommendationContext: RecommendationContext? = nil,
         pageProvider: MusicProvider? = nil) {
        self.playlistID = playlistID
        self.isLikedList = isLikedList
        self.recommendationContext = recommendationContext
        self.pageProvider = pageProvider
        if let pageProvider {
            _model = StateObject(wrappedValue: PlaylistContent(
                playlistID: playlistID,
                accountScope: { "\(pageProvider.rawValue):\(AggregateMode.shared.userID(of: pageProvider) ?? "guest")" },
                detailLoader: { id in
                    try await MusicProviderContext.scope(pageProvider) {
                        if id < 0 { return try await PlatformMusicAPI.shared.playlistDetail(id: id) }
                        return try await MusicAPI.playlistDetail(id: id)
                    }
                },
                detailPageLoader: { id, onPage in
                    try await MusicProviderContext.scope(pageProvider) {
                        if id < 0 { return try await PlatformMusicAPI.shared.playlistDetail(id: id, onPage: onPage) }
                        return try await MusicAPI.playlistDetail(id: id, onPage: onPage)
                    }
                },
                tracksLoader: { ids in
                    try await MusicProviderContext.scope(pageProvider) {
                        try await MusicAPI.songDetails(ids: ids)
                    }
                }))
        } else {
            _model = StateObject(wrappedValue: PlaylistContent(
                playlistID: playlistID,
                detailPageLoader: { id, onPage in try await MusicAPI.playlistDetail(id: id, onPage: onPage) }))
        }
    }

    private var isOwnPlaylist: Bool {
        model.detail?.creator?.userId == account.profile?.userId
    }

    private var isCompact: Bool {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .phone || horizontalSizeClass == .compact
        #else
        return false
        #endif
    }

    /// The in-list search is permanent on iOS (macOS keeps its search field
    /// in the action row).
    private var supportsPlaylistSearch: Bool {
        #if os(iOS)
        return model.detail != nil
        #else
        return false
        #endif
    }

    private var isSearching: Bool { TrackSearch.query(model.filter) != nil }

    var body: some View {
        TrackListScrollView(trackIDs: model.filteredTracks.map(\.id)) {
            headerContent
        } rows: { layout in
            trackList(model.filteredTracks, layout: layout)
                .padding(.horizontal, Theme.Layout.trackListInset)
        } footer: {
            // Same bottom breathing as the home page: a section gap
            // above the clearance spacer, contentInset − 8 below it.
            VStack(spacing: Theme.Layout.sectionSpacing) {
                if let detail = model.detail {
                    playlistStatus(detail)
                }
                if isSelecting {
                    // Room for the multi-select bar, so the last rows
                    // scroll clear of it (the clearance spacer below
                    // only covers the mini player / tab bar).
                    Color.clear.frame(height: TrackMultiSelectBar.reservedHeight)
                }
                PlayerClearanceSpacer()
            }
            .padding(.bottom, Theme.Layout.pageBottomPadding)
        }
        .id("playlistTop")
        #if os(macOS)
        .navigationTitle(model.detail?.name ?? String(localized: "歌单"))
        #else
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .panelRefresh(key: "playlist:\(playlistID):\(model.currentScope ?? "pending"):\(account.libraryRevision):\(pageAuthEpoch):\(downloads.network.isKnown):\(downloads.network.connected)") {
            await loadPlaylist(force: $0)
        }
        .toolbar {
            if model.errorMessage != nil, downloads.network.connected, model.detail != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await loadPlaylist() } } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("重试")
                        .help("重试")
                }
            }
            if model.detail != nil, !model.tracks.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button(isSelecting ? "完成" : "多选") { toggleSelectionMode() }
                        .accessibilityIdentifier("playlistMultiSelectButton")
                }
            }
        }
        .detailArtworkBackground(tintCoverURL)
        .detailHeroCollapsingTitle(isLikedList ? String(localized: "我喜欢的音乐") : (model.detail?.name ?? ""))
        .trackMultiSelectBar(isSelecting: isSelecting, tracks: model.filteredTracks,
                             selectedIDs: $selectedIDs, owner: "playlist:\(playlistID)",
                             name: model.detail?.name ?? String(localized: "歌单")) {
            exitSelectionMode()
        }
        .phoneCoverFlow(title: model.detail?.name ?? "", tracks: model.loadedScope == model.currentScope ? model.orderedTracks : [],
                        isLoading: model.isLoading, cover: model.detail?.coverImgUrl,
                        source: model.detail?.playSource ?? .playlist(playlistID),
                        context: .playlist(id: playlistID, name: model.detail?.name ?? ""))
    }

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

    private func loadPlaylist(force: Bool = true) async {
        let isOffline = downloads.network.isKnown && !downloads.network.connected
        let key = "\(playlistID):\(model.currentScope ?? "pending"):\(account.libraryRevision):\(pageAuthEpoch):\(isOffline)"
        guard let ticket = refreshGate.begin(key: key, lifetime: 300, force: force) else { return }
        let allowNetwork = !isOffline
        await model.load(allowNetwork: allowNetwork,
                         summary: account.userPlaylists.first { $0.id == playlistID })
        refreshGate.finish(ticket, success: allowNetwork && model.errorMessage == nil && model.detail != nil)
    }

    @ViewBuilder
    private var headerContent: some View {
        if model.loadedScope == model.currentScope, let detail = model.detail {
            if isCompact {
                compactHeader(detail)
                    .padding(.top, Theme.Layout.pageTopPadding)
            } else {
                regularHeader(detail)
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.top, Theme.Spacing.component)
            }

            #if os(iOS)
            if supportsPlaylistSearch && TrackSearch.query(model.filter) != nil {
                SongSearchSummary(
                    count: model.filteredTracks.count,
                    isSettled: !model.isLoadingMore && model.errorMessage == nil,
                    onClear: { model.filter = "" },
                    horizontalPadding: Theme.Layout.contentInset
                )
            }
            #endif
        } else if model.isLoading {
            if isCompact {
                PlaylistHeader(filter: $model.filter, placeholder: String(localized: "在歌单中搜索")) {
                    PlaylistDetailHero(coverURL: nil, title: "", subtitle: nil, avatarURL: nil,
                                       metadataText: nil, isLoading: true) { EmptyView() }
                }
                .padding(.top, Theme.Layout.pageTopPadding)
            } else {
                DetailWideHeader(coverURL: nil, isLoading: true, title: "") { EmptyView() }
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.top, Theme.Spacing.component)
            }
        } else if let message = model.errorMessage {
            ErrorStateView(message: message) {
                Task { await loadPlaylist() }
            }
            .frame(minHeight: 400)
        } else {
            EmptyStateView(icon: "music.note.list", title: "无法载入歌单")
                .frame(minHeight: 400)
        }
    }

    private func trackList(_ tracks: [Track], layout: TrackListView.Layout = .stack) -> some View {
        TrackListView(
            tracks: tracks,
            privileges: model.privileges,
            source: model.detail?.playSource ?? .playlist(playlistID),
            context: model.detail.map { .playlist(id: playlistID, name: $0.name) },
            removableFromPlaylistID: isOwnPlaylist ? playlistID : nil,
            onRemoved: { track in Task { await model.remove(track) } },
            recommendationContext: recommendationContext,
            onRecommendationReplaced: { model.replaceRecommendation($0, with: $1) },
            selection: isSelecting ? $selectedIDs : nil,
            layout: layout,
            queue: model.orderedTracks
        )
    }

    @ViewBuilder
    private func playlistStatus(_ detail: PlaylistDetail) -> some View {
        if model.isLoading || model.isLoadingMore {
            HStack {
                Spacer()
                ProgressView().controlSize(.small)
                Text(isSearching ? String(localized: "正在加载歌单，搜索结果会继续更新…")
                                 : String(localized: "正在加载歌单…"))
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, Theme.Spacing.control)
        } else if model.tracks.isEmpty {
            ShelfEmptyRow(title: LocalizedStringKey(
                detail.trackCount == 0 ? "歌单暂无歌曲" : "联网后载入歌曲"))
        } else if model.tracks.count < detail.trackCount {
            Text("已载入 \(model.tracks.count)/\(detail.trackCount) 首")
                .font(Theme.Typography.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, Theme.Layout.contentInset)
        }
    }

    private var heroCoverURL: String? {
        guard isLikedList, let first = playable.first?.album.picUrl else {
            return model.detail?.coverImgUrl
        }
        return first
    }

    private var tintCoverURL: String? {
        if let first = model.orderedTracks.first?.album.picUrl, !first.isEmpty {
            return first
        }
        return model.detail?.coverImgUrl
    }

    // MARK: - Compact (Mobile) Header

    private func compactHeader(_ detail: PlaylistDetail) -> some View {
        PlaylistHeader(filter: $model.filter, placeholder: String(localized: "在歌单中搜索")) {
            PlaylistDetailHero(
                coverURL: heroCoverURL,
                title: isLikedList ? String(localized: "我喜欢的音乐") : detail.name,
                subtitle: creatorName(for: detail),
                avatarURL: detail.creator?.avatarUrl,
                metadataText: "\(detail.trackCount) 首歌曲 · \(Formatters.playCount(detail.playCount)) 次播放",
                provider: pageProvider ?? MusicProviderContext.shared.current,
                showsAvatar: detail.creator != nil
            ) {
                PlaylistPrimaryActions(
                    isSaved: detail.subscribed,
                    canSave: account.isLoggedIn && !isOwnPlaylist,
                    canPlay: !playable.isEmpty,
                    isSaving: isSubscribing,
                    onToggleSaved: { toggleSubscribe(detail) },
                    onPlayAll: {
                        player.play(tracks: playable, source: detail.playSource,
                                    context: model.detail.map { .playlist(id: playlistID, name: $0.name) })
                    },
                    onShuffle: { playShuffled() },
                    canShuffle: !playable.isEmpty,
                    shareText: detailShareText,
                    showsSaveButton: !isOwnPlaylist && account.isLoggedIn,
                    saveAccessibilityLabel: detail.subscribed ? String(localized: "取消收藏歌单") : String(localized: "收藏歌单")
                ) {
                    Menu {
                        if let description = detail.description, !description.isEmpty {
                            Button { showFullDescription = true } label: {
                                Label("歌单简介", systemImage: "text.alignleft")
                            }
                        }
                        if isLikedList {
                            Button(action: startHeartbeat) {
                                Label("心动模式", systemImage: "heart.circle")
                            }
                            .disabled(playable.isEmpty)
                        }
                        if isOwnPlaylist, !isLikedList {
                            Button("删除歌单", role: .destructive) { showDeleteConfirm = true }
                        }
                        Menu {
                            Picker("排序方式", selection: $model.sortOrder) {
                                ForEach(PlaylistTrackSort.allCases, id: \.self) { order in
                                    Text(LocalizedStringKey(order.rawValue)).tag(order)
                                }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        } label: {
                            Label("排序方式", systemImage: "arrow.up.arrow.down")
                        }
                        DownloadCollectionButton(tracks: model.tracks, owner: "playlist:\(playlistID)",
                                                 name: detail.name, enabled: model.canDownloadAll,
                                                 menuPresentation: true)
                        if MusicProviderContext.shared.current == .netease, playlistID > 0 {
                            Button {
                                if MusicClient.shared.isLoggedIn {
                                    showMessageShare = true
                                } else {
                                    openLogin()
                                }
                            } label: {
                                Label("发私信", systemImage: "bubble.left.and.bubble.right")
                            }
                        }
                    } label: {
                        PlaylistMoreLabel()
                    }
                    .accessibilityLabel("更多操作")
                }
            }
        }
        .sheet(isPresented: $showFullDescription) {
            NavigationStack {
                ScrollView {
                    Text(detail.description ?? "")
                        .font(Theme.Typography.secondary)
                        .padding(Theme.Spacing.section)
                }
                .navigationTitle("歌单简介")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("完成") { showFullDescription = false }
                    }
                }
            }
            .sheetWallpaperBackground()
            .sheetChrome()
        }
        .sheet(isPresented: $showMessageShare) {
            MessageShareSheet(resource: .playlist(
                id: playlistID,
                name: isLikedList ? String(localized: "我喜欢的音乐") : detail.name,
                coverURL: detail.coverImgUrl,
                creatorName: creatorName(for: detail)))
        }
        .alert("删除歌单", isPresented: $showDeleteConfirm) {
            Button("删除", role: .destructive) { deletePlaylist() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("确定要删除“\(detail.name)”吗？")
        }
    }

    private func creatorName(for detail: PlaylistDetail) -> String? {
        guard let nickname = detail.creator?.nickname, !nickname.isEmpty else { return nil }
        return nickname
    }

    private func deletePlaylist() {
        Task {
            do {
                try await MusicAPI.deletePlaylist(id: playlistID)
                await account.refreshLibrary()
                ToastCenter.shared.show(String(localized: "歌单已删除"))
                dismiss()
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    // MARK: - Regular (Desktop / iPad) Header

    private func regularHeader(_ detail: PlaylistDetail) -> some View {
        DetailWideHeader(
            coverURL: heroCoverURL,
            eyebrow: String(localized: "歌单"),
            provider: pageProvider ?? MusicProviderContext.shared.current,
            title: detail.name,
            creatorName: creatorName(for: detail),
            creatorAvatarURL: detail.creator?.avatarUrl,
            metadataText: "\(detail.trackCount) 首 · \(Formatters.playCount(detail.playCount)) 次播放 · 更新于 \(Formatters.date(fromMS: detail.updateTime))",
            description: detail.description
        ) {
            actionRow(detail)
        }
    }

    private func actionRow(_ detail: PlaylistDetail) -> some View {
        HStack(spacing: Theme.Spacing.small) {
            DetailPlayButton(disabled: playable.isEmpty) {
                player.play(tracks: playable, source: detail.playSource,
                            context: .playlist(id: playlistID, name: detail.name))
            }

            DetailSecondaryButton(title: String(localized: "随机播放"), systemImage: "shuffle",
                                  disabled: playable.isEmpty) {
                playShuffled()
            }

            if isLikedList {
                DetailSecondaryButton(title: String(localized: "心动模式"), systemImage: "heart.circle") {
                    startHeartbeat()
                }
            } else if !isOwnPlaylist, account.isLoggedIn {
                DetailSecondaryButton(
                    title: detail.subscribed ? String(localized: "已收藏") : String(localized: "收藏"),
                    systemImage: detail.subscribed ? "checkmark" : "plus"
                ) {
                    toggleSubscribe(detail)
                }
            }

            downloadButton(detail)

            DetailShareButton(shareText: detailShareText)

            if MusicProviderContext.shared.current == .netease, playlistID > 0 {
                DetailSecondaryButton(title: String(localized: "发私信"), systemImage: "bubble.left.and.bubble.right") {
                    if MusicClient.shared.isLoggedIn {
                        showMessageShare = true
                    } else {
                        openLogin()
                    }
                }
            }

            #if os(macOS)
            Spacer()

            ListFilterField(placeholder: "搜索歌单内歌曲", text: $model.filter)
            #endif
        }
    }

    private func playShuffled() {
        guard !playable.isEmpty else { return }
        if !player.shuffleEnabled { player.toggleShuffle() }
        player.play(tracks: playable, source: model.detail?.playSource ?? .playlist(playlistID),
                    startAt: playable.randomElement(),
                    context: model.detail.map { .playlist(id: playlistID, name: $0.name) })
    }

    private var detailShareText: String {
        let title = isLikedList ? String(localized: "我喜欢的音乐") : (model.detail?.name ?? String(localized: "歌单"))
        var text = title
        if let detail = model.detail {
            text += " · \(detail.trackCount) 首歌曲"
            if let creator = creatorName(for: detail) { text += " · \(creator)" }
        }
        if account.provider == .netease, playlistID > 0,
           let url = Upstream.webURL("/#/playlist?id=\(playlistID)") {
            text += "\n\(url.absoluteString)"
        }
        return text
    }

    private var playable: [Track] {
        let tracks = model.orderedTracks
        if SettingsManager.shared.canResolveUnblockedTracks { return tracks }
        return tracks.filter { track in
            if downloads.offlineTracksByID[track.id] != nil { return true }
            let provider = track.provider ?? MusicProviderContext.shared.current
            let state = PlaybackPlatforms.loginState(of: provider)
            return track.playability(privilege: model.privileges[track.id],
                                     isLoggedIn: state.isLoggedIn,
                                     vipType: state.vipType) == .playable
        }
    }

    private func startHeartbeat() {
        guard !isStartingHeartbeat else { return }
        isStartingHeartbeat = true
        Task {
            defer { isStartingHeartbeat = false }
            guard let seed = playable.randomElement() else { return }
            do {
                let tracks = try await MusicAPI.intelligenceList(songID: seed.id, playlistID: playlistID)
                guard !tracks.isEmpty else {
                    ToastCenter.shared.show(String(localized: "心动模式暂时不可用"))
                    return
                }
                player.play(tracks: tracks, source: .playlist(playlistID), context: .heartbeat)
                ToastCenter.shared.show(String(localized: "已开启心动模式"))
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    private func toggleSubscribe(_ detail: PlaylistDetail) {
        guard !isSubscribing else { return }
        isSubscribing = true
        Task {
            defer { isSubscribing = false }
            do {
                try await MusicAPI.subscribePlaylist(id: detail.id, subscribe: !detail.subscribed)
                model.detail?.subscribed.toggle()
                await account.refreshLibrary()
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    private func downloadButton(_ detail: PlaylistDetail, compact: Bool = false) -> some View {
        DownloadCollectionButton(tracks: model.tracks, owner: "playlist:\(playlistID)", name: detail.name,
                                 enabled: model.canDownloadAll, compact: compact)
            .accessibilityHint("等待歌单完整加载后下载全部歌曲")
    }
}
