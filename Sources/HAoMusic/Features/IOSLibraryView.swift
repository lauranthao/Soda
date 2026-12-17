import SwiftUI
#if os(iOS)
import UIKit
#endif

#if os(iOS)
// MARK: - iOS Library View

/// 我的-page section gap comes from the shared
/// `Theme.Layout.sectionSpacing` (28pt iOS / 34pt macOS), like
/// home / Explore.

/// 我的 page: a 100pt bare account row on top, then
/// quick-access circles, a recent-plays shelf and horizontal cover
/// shelves for playlists/collections.
struct IOSLibraryView: View {
    @Binding var showLogin: Bool
    @EnvironmentObject private var account: AccountStore
    @Environment(\.presentSettingsSheet) private var presentSettingsSheet
    @Environment(\.openDestination) private var openDestination
    @State private var showNewPlaylist = false
    @State private var newPlaylistName = ""
    @State private var recentPlays: [RecentPlay] = []
    @State private var isLoadingRecents = true
    @ObservedObject private var smartPlaylists = SmartPlaylistStore.shared
    /// Aggregate browsing (Phase 5, N2): the merged library. Off = the
    /// current platform only, exactly as before.
    @ObservedObject private var mode = AggregateMode.shared
    @StateObject private var collections = AggregateCollections()
    /// The local recents store the shelf reads directly in local mode.
    @ObservedObject private var localHistory = LocalPlaybackHistory.shared
    /// Which recents source the shelf shows (local by default).
    @ObservedObject private var recentsSource = RecentsSource.shared
    @EnvironmentObject private var settings: SettingsManager
    /// Batch leg A, items 20/21: the library-section switches. All
    /// default ON, so with no user change this page is exactly as before.
    @StateObject private var customization = HomeCustomizationStore.shared
    @State private var editingSmartPlaylistDraft: SmartPlaylist?
    /// Merged library display: one flat shelf across platforms, or
    /// grouped by platform. Only matters in aggregate browsing.
    @AppStorage("library.mergedDisplay") private var mergedDisplay = true

    /// Scroll position for the root ScrollView (pop-back jump, chen's
    /// video 2026-12-03 20:46): returning from a playlist detail in the
    /// embedded 创建的歌单 section, the whole 我的 page first landed
    /// ~118pt too far down and ~0.3s later snapped back. SwiftUI's
    /// `.scrollPosition` anchor (build 5/6) did not hold it on device,
    /// and keeping the library position at the UIKit level instead —
    /// a probe that saves the UIScrollView's contentOffset and restores
    /// it. This keeper does the same for this page: the probe watches
    /// the real scroll view and puts the offset back (without animation)
    /// when the page comes back.
    @StateObject private var offsetKeeper = ScrollOffsetKeeper()
    private let player = PlayerService.shared

    /// The liked list first, then the user's own playlists (the
    /// phoneCreatedPlaylists).
    private var phoneCreatedPlaylists: [PlaylistSummary] {
        guard let liked = account.likedSongsPlaylist else { return account.createdPlaylists }
        return [liked] + account.createdPlaylists.filter { $0.id != liked.id }
    }

    /// Signed-in accounts for the I3 header (empty when no account exists).
    private var accountEntries: [LibraryAccountEntry] { LibraryAccountEntry.entries() }

    var body: some View {
        ScrollView {
            // One spacing rule, like home / Explore (W4): 28pt between
            // sections, 10pt between a section header and its content
            // (each header + content pair is wrapped in its own VStack).
            VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                HStack(alignment: .top, spacing: Theme.Spacing.component) {
                    PageTitleHeader(title: "我的", showAvatar: false)
                    Button {
                        presentSettingsSheet()
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 21, weight: .medium))
                            .frame(width: 56, height: 56)
                            .compatGlass(interactive: true, in: Circle())
                            .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                            .themeShadow(Theme.Shadow.card)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("设置")
                }
                .padding(.horizontal, Theme.Layout.contentInset)
                .padding(.top, Theme.Layout.pageTopPadding)

                // Aggregate browsing (Phase 5, N2): one switch for the
                // whole library — merged collections, per-platform
                // playlist groups. Per-platform homes stay as they are.
                // Item 12: the picker sits at the top of the page, under
                // the title row and above the account header (the picker
                // sits at the top, not in the middle of content).
                if mode.providers.count > 1 {
                    Picker("音乐库", selection: $mode.isAggregateBrowsing) {
                        Text("当前平台").tag(false)
                        Text("全部平台").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, Theme.Layout.contentInset)
                    if mode.isAggregateBrowsing {
                        Picker("显示方式", selection: $mergedDisplay) {
                            Text("合并显示").tag(true)
                            Text("按平台分组").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, Theme.Layout.contentInset)
                    }
                }

                // I3: the account header replaces the old single-account
                // profile card whenever any account is saved (the header
                // itself shows the current one); the login card stays
                // when no account exists at all.
                if !accountEntries.isEmpty {
                    LibraryAccountHeader(
                        entries: accountEntries,
                        onSelectProvider: { provider in
                            Task { try? await MusicAccountManager.shared.selectProvider(provider) }
                        }
                    )
                    .padding(.horizontal, Theme.Layout.contentInset)
                } else {
                    loginCard
                        .padding(.horizontal, Theme.Layout.contentInset)
                }

                SyncedLoginButtons()
                    .padding(.horizontal, Theme.Layout.contentInset)

                quickGrid

                if showsRecentsSection, customization.isLibrarySectionVisible(.recents) {
                    VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                        // No trailing closure with largeTitle: the action
                        // must be explicit (see the W1 memberwise-init lesson).
                        SectionHeader(title: "最近播放", action: { openDestination(.recents) }, largeTitle: true)
                            .padding(.horizontal, Theme.Layout.contentInset)

                        if displayedRecentsLoading {
                            SkeletonShelf(cardSize: Theme.Layout.cardSize,
                                          rowHeight: Theme.Layout.coverShelfHeight + 20, titleHeight: 28)
                                .padding(.horizontal, Theme.Layout.contentInset)
                        } else if displayedRecents.isEmpty {
                            ShelfEmptyRow(title: "暂无播放记录")
                        } else {
                            recentShelf
                        }
                    }
                }

                if account.hasAuthCookie {
                    // 02-F-15: the last library load failed — say so in
                    // the library content area (not on the login card) and
                    // offer a retry instead of a silently empty list.
                    // Cleared by the next successful load.
                    if let libraryError = account.libraryErrorMessage {
                        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                            Text(libraryError)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Button("刷新歌单列表") {
                                Task { await account.refreshLibrary() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(.horizontal, Theme.Layout.contentInset)
                    }

                    if customization.isLibrarySectionVisible(.createdPlaylists) {
                        VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                            HStack {
                                SectionHeader(title: "创建的歌单", action: { openDestination(.librarySection(.createdPlaylists)) }, largeTitle: true)
                                Spacer()
                                Button {
                                    showNewPlaylist = true
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(Theme.accentText)
                                        .frame(width: 36, height: 36)
                                        .compatGlass(interactive: true, in: Circle())
                                        .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                                        .themeShadow(Theme.Shadow.cover)
                                        .minTouchTarget()
                                }
                                .buttonStyle(.pressable)
                                .accessibilityLabel("新建歌单")
                            }
                            .padding(.horizontal, Theme.Layout.contentInset)

                            if mode.isAggregateBrowsing && mergedDisplay {
                                let merged = mode.providers.flatMap { provider in
                                    mode.createdPlaylists(of: provider).map { (provider, $0) }
                                }
                                if merged.isEmpty {
                                    ShelfEmptyRow(title: "还没有创建歌单")
                                } else {
                                    mergedPlaylistShelf(merged)
                                }
                            } else if mode.isAggregateBrowsing {
                                ForEach(mode.providers, id: \.self) { provider in
                                    let lists = mode.createdPlaylists(of: provider)
                                    if !lists.isEmpty {
                                        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                                            Text(provider.name)
                                                .font(Theme.Typography.eyebrow)
                                                .tracking(0.6)
                                                .foregroundStyle(.secondary)
                                                .padding(.horizontal, Theme.Layout.contentInset)
                                            createdPlaylistList(lists, provider: provider)
                                        }
                                    }
                                }
                                if mode.providers.allSatisfy({ mode.createdPlaylists(of: $0).isEmpty }) {
                                    ShelfEmptyRow(title: "还没有创建歌单")
                                }
                            } else if phoneCreatedPlaylists.isEmpty {
                                ShelfEmptyRow(title: "还没有创建歌单")
                            } else {
                                createdPlaylistList(phoneCreatedPlaylists)
                            }
                        }
                    }

                    if customization.isLibrarySectionVisible(.subscribedPlaylists) {
                        VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                            SectionHeader(title: "收藏的歌单", action: { openDestination(.librarySection(.subscribedPlaylists)) }, largeTitle: true)
                                .padding(.horizontal, Theme.Layout.contentInset)
                            if mode.isAggregateBrowsing && mergedDisplay {
                                let merged = mode.providers.flatMap { provider in
                                    mode.subscribedPlaylists(of: provider).map { (provider, $0) }
                                }
                                if merged.isEmpty {
                                    ShelfEmptyRow(title: "暂无收藏歌单")
                                } else {
                                    mergedPlaylistShelf(merged)
                                }
                            } else if mode.isAggregateBrowsing {
                                ForEach(mode.providers, id: \.self) { provider in
                                    let lists = mode.subscribedPlaylists(of: provider)
                                    if !lists.isEmpty {
                                        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                                            Text(provider.name)
                                                .font(Theme.Typography.eyebrow)
                                                .tracking(0.6)
                                                .foregroundStyle(.secondary)
                                                .padding(.horizontal, Theme.Layout.contentInset)
                                            playlistShelf(lists, provider: provider)
                                        }
                                    }
                                }
                                if mode.providers.allSatisfy({ mode.subscribedPlaylists(of: $0).isEmpty }) {
                                    ShelfEmptyRow(title: "暂无收藏歌单")
                                }
                            } else if account.subscribedPlaylists.isEmpty {
                                ShelfEmptyRow(title: "暂无收藏歌单")
                            } else {
                                playlistShelf(account.subscribedPlaylists)
                            }
                        }
                    }

                    // Smart playlists (Phase 5): device-local rule sets,
                    // shown whether or not the user is logged in.
                    if customization.isLibrarySectionVisible(.smartPlaylists) {
                        VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                            HStack {
                                SectionHeader(title: "智能歌单", action: { openDestination(.smartPlaylists) }, largeTitle: true)
                                Spacer()
                                Button {
                                    editingSmartPlaylistDraft = SmartPlaylist(name: "", rules: [])
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(Theme.accentText)
                                        .frame(width: 36, height: 36)
                                        .compatGlass(interactive: true, in: Circle())
                                        .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                                        .themeShadow(Theme.Shadow.cover)
                                        .minTouchTarget()
                                }
                                .buttonStyle(.pressable)
                                .accessibilityLabel("新建智能歌单")
                            }
                            .padding(.horizontal, Theme.Layout.contentInset)

                            if smartPlaylists.playlists.isEmpty {
                                ShelfEmptyRow(title: "还没有智能歌单")
                            } else {
                                smartPlaylistList(SmartPlaylist.sorted(smartPlaylists.playlists, by: settings.smartPlaylistSort, matches: smartPlaylists.matches))
                            }
                        }
                    }

                    if customization.isLibrarySectionVisible(.likedAlbums) {
                        VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                            SectionHeader(title: "收藏的专辑", action: { openDestination(.collections(.albums)) }, largeTitle: true)
                                .padding(.horizontal, Theme.Layout.contentInset)
                            if mode.isAggregateBrowsing {
                                if collections.albums.isEmpty {
                                    ShelfEmptyRow(title: "还没有收藏专辑")
                                } else {
                                    aggregateAlbumShelf(collections.albums)
                                }
                            } else if account.likedAlbums.isEmpty {
                                ShelfEmptyRow(title: "还没有收藏专辑")
                            } else {
                                albumShelf(account.likedAlbums)
                            }
                        }
                    }

                    if customization.isLibrarySectionVisible(.likedArtists) {
                        VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                            SectionHeader(title: "收藏的歌手", action: { openDestination(.collections(.artists)) }, largeTitle: true)
                                .padding(.horizontal, Theme.Layout.contentInset)
                            if mode.isAggregateBrowsing {
                                if collections.artists.isEmpty {
                                    ShelfEmptyRow(title: "还没有收藏歌手")
                                } else {
                                    aggregateArtistShelf(collections.artists)
                                }
                            } else if account.likedArtists.isEmpty {
                                ShelfEmptyRow(title: "还没有收藏歌手")
                            } else {
                                artistShelf(account.likedArtists)
                            }
                        }
                    }
                }

                PlayerClearanceSpacer()
            }
            // Same bottom breathing as the home page (contentInset − 8
            // below the clearance spacer).
            .padding(.bottom, Theme.Layout.pageBottomPadding)
            .scrollOffsetKeeping(keeper: offsetKeeper)
        }
        .task(id: "\(account.provider.rawValue)-\(recentsSource.effectiveKind(for: account.provider))") {
            await smartPlaylists.refresh()
            await loadRecents()
        }
        .task(id: mode.isAggregateBrowsing) {
            if mode.isAggregateBrowsing {
                await mode.refresh()
                await collections.refresh()
            }
        }
        .onChange(of: mode.browsingProviders) { _ in
            if mode.isAggregateBrowsing {
                Task { await mode.refresh(); await collections.refresh() }
            }
        }
        .onReceive(localHistory.$records) { _ in
            if recentsSource.effectiveKind(for: account.provider) == .local {
                smartPlaylists.applyRecents(localRecentPlays)
            }
        }
        #if os(macOS)
        .navigationTitle("我的")
        #endif
        .alert("新建歌单", isPresented: $showNewPlaylist) {
            TextField("歌单名称", text: $newPlaylistName)
            Button("创建") {
                let name = newPlaylistName.trimmingCharacters(in: .whitespaces)
                newPlaylistName = ""
                guard !name.isEmpty else { return }
                Task {
                    do {
                        try await MusicAPI.createPlaylist(name: name, isPrivate: false)
                        await account.refreshLibrary()
                        ToastCenter.shared.show(String(localized: "歌单已创建"))
                    } catch {
                        ToastCenter.shared.show(error.localizedDescription)
                    }
                }
            }
            Button("取消", role: .cancel) { newPlaylistName = "" }
        }
        .sheet(item: $editingSmartPlaylistDraft) { draft in
            SmartPlaylistEditor(playlist: draft, isNew: smartPlaylists.playlist(id: draft.id) == nil) { saved in
                smartPlaylists.savePlaylist(saved)
            } onDelete: {
                if smartPlaylists.playlist(id: draft.id) != nil {
                    smartPlaylists.deletePlaylist(draft)
                }
            }
        }
    }

    private var loginCard: some View {
        HStack(spacing: Theme.Spacing.component) {
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                Text("登录\(account.provider.name)")
                    .font(Theme.Typography.sectionTitle)
                    .tracking(-0.4)
                Text("同步我喜欢的音乐、歌单与收藏")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button { showLogin = true } label: {
                Text("登录\(account.provider.name)")
                    .font(Theme.Typography.secondary.weight(.semibold))
                    .frame(minWidth: 116)
                    .frame(height: 44)
                    .foregroundStyle(Theme.onAccent)
                    .background(Theme.accentGradient, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5))
                    .themeShadow(Theme.Shadow.accent)
            }
            .buttonStyle(.pressable)
        }
        .padding(Theme.Spacing.component)
        .compatGlass(in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
        .themeShadow(Theme.Shadow.card)
    }

    private func logout() {
        Task {
            do { try await account.logout() }
            catch { ToastCenter.shared.show(error.localizedDescription) }
        }
    }

    /// One row of 48pt shortcut circles. The account header used
    /// to carry its own row （云盘 / 最近 / 下载 / 更多） above this
    /// one （本地音乐 / 我的收藏 / 喜欢 / 听歌报告 / 私信）; the two
    /// rows are one horizontally scrolling row now, every entry
    /// kept and labelled. The account entries appear only with a
    /// signed-in account, as the header row did.
    private var quickGrid: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: Theme.Spacing.component) {
                quickCircle(icon: "music.note", title: "本地音乐") { openDestination(.localMusic) }
                quickCircle(icon: "star", title: "我的收藏") { openDestination(.collections(.albums)) }
                quickCircle(icon: "heart", title: "喜欢") { openDestination(.likedSongs) }
                quickCircle(icon: "chart.bar", title: "听歌报告") { openDestination(.listeningReport) }
                if MusicProviderContext.shared.current == .netease {
                    quickCircle(icon: "bubble.left.and.bubble.right", title: "私信") {
                        if isNeteaseLoggedIn {
                            openDestination(.privateMessages)
                        } else {
                            showLogin = true
                        }
                    }
                }
                if !accountEntries.isEmpty {
                    quickCircle(icon: "icloud", title: "云盘") {
                        if account.provider.supports(.cloud) {
                            openDestination(.cloud)
                        } else {
                            let providers = MusicProvider.allCases
                                .filter { $0.supports(.cloud) }
                                .map(\.shortName).joined(separator: "、")
                            ToastCenter.shared.show("云盘仅支持\(providers)")
                        }
                    }
                    .opacity(account.provider.supports(.cloud) ? 1 : 0.4)
                    quickCircle(icon: "clock", title: "最近") { openDestination(.recents) }
                    quickCircle(icon: "arrow.down", title: "下载") { openDestination(.downloaded) }
                    Menu {
                        if account.isLoggedIn, account.provider == .netease {
                            Button { openDestination(.userProfile) } label: {
                                Label("个人主页", systemImage: "person")
                            }
                        }
                        Button { presentSettingsSheet() } label: {
                            Label("账号管理", systemImage: "person.crop.circle")
                        }
                        if account.isLoggedIn {
                            Button(role: .destructive) { logout() } label: {
                                Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                            }
                        }
                    } label: {
                        quickCircleLabel(icon: "ellipsis", title: "更多")
                    }
                    .accessibilityLabel("更多操作")
                }
            }
            .padding(.horizontal, Theme.Layout.contentInset)
            .padding(.vertical, Theme.Layout.shelfVerticalBreathing)
        }
        .compatScrollClipDisabled()
        .shelfEdgeClip()
    }

    private func quickCircleLabel(icon: String, title: String) -> some View {
        VStack(spacing: Theme.Spacing.small) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 52, height: 52)
                .background(Theme.accentGradient, in: Circle())
                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(Theme.Shadow.accent)
            Text(title)
                .font(Theme.Typography.caption.weight(.medium))
                .tracking(-0.1)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 56)
        .contentShape(Rectangle())
    }

    private var isNeteaseLoggedIn: Bool {
        MusicProviderContext.shared.current == .netease && MusicClient.shared.isLoggedIn
    }

    private func quickCircle(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            quickCircleLabel(icon: icon, title: title)
        }
        .buttonStyle(.pressable)
    }

    /// The shared shelf scroll (breathing room + clip off, so the
    /// card shadow and press scale never clip) with the shared
    /// cover card — the same pair every other shelf on this page
    /// uses. This shelf used to spell its own ScrollView and card,
    /// which clipped both.
    private var recentShelf: some View {
        // Recents sit on a tinted panel per card (accent wash
        // falling into the card fill), so the shelf reads as
        // "yours" against the plain cover shelves below it. The
        // row reserve grows by the panel padding (10 x 2).
        SectionShelfScroll(rowHeight: Theme.Layout.coverShelfHeight + 20) {
            ForEach(Array(displayedRecents.enumerated()), id: \.offset) { _, play in
            Button {
                player.play(tracks: displayedRecents.map(\.song), source: .none, startAt: play.song, context: .recents)
            } label: {
                CoverCardBody(
                    coverURL: play.song.album.picUrl?.resizedImageURL(384),
                    title: play.song.name,
                    subtitle: play.song.artistNames.isEmpty ? nil : play.song.artistNames,
                    titleLineLimit: Theme.Layout.shelfTitleLineLimit,
                    titleFont: Theme.Typography.homeCardTitle
                )
                .padding(10)
                .background(
                    LinearGradient(colors: [Theme.accent.opacity(0.09), Theme.Surface.cardFill],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                        .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(Theme.Shadow.cover)
            }
            .buttonStyle(.interactiveCard)
            }
        }
    }

    private var showsRecentsSection: Bool {
        if recentsSource.effectiveKind(for: MusicProviderContext.shared.current) == .local { return true }
        return account.hasAuthCookie && MusicProviderContext.shared.current != .qq
    }

    private var displayedRecents: [RecentPlay] {
        if recentsSource.effectiveKind(for: MusicProviderContext.shared.current) == .local {
            return Array(localHistory.records.prefix(10).map {
                RecentPlay(song: $0.song, playedAt: $0.playedAt)
            })
        }
        return recentPlays
    }

    private var displayedRecentsLoading: Bool {
        recentsSource.effectiveKind(for: MusicProviderContext.shared.current) == .local ? false : isLoadingRecents
    }

    private var localRecentPlays: [RecentPlay] {
        localHistory.records.map { RecentPlay(song: $0.song, playedAt: $0.playedAt) }
    }

    private func loadRecents() async {
        if recentsSource.effectiveKind(for: MusicProviderContext.shared.current) == .local {
            smartPlaylists.applyRecents(localRecentPlays)
            isLoadingRecents = false
            return
        }
        let firstLoad = recentPlays.isEmpty
        if firstLoad { isLoadingRecents = true }
        defer { isLoadingRecents = false }
        guard account.hasAuthCookie else { recentPlays = []; return }
        guard MusicProviderContext.shared.current != .qq else { recentPlays = []; return }
        guard let plays = try? await MusicAPI.recentSongs() else { return }
        guard !Task.isCancelled else { return }
        recentPlays = Array(plays.prefix(10))
        smartPlaylists.applyRecents(plays)
    }

    private func createdPlaylistList(_ playlists: [PlaylistSummary], provider: MusicProvider? = nil) -> some View {
        SectionShelfScroll(rowHeight: Theme.Layout.coverShelfHeight) {
            ForEach(playlists) { playlist in
                NavigationLink(value: Destination.playlist(playlist.id, provider)) {
                    CoverCardBody(
                        coverURL: playlist.coverURL?.resizedImageURL(384),
                        coverFlight: true,
                        title: playlist.name,
                        subtitle: "\(playlist.trackCount) 首",
                        playCount: playlist.playCount,
                        titleLineLimit: Theme.Layout.shelfTitleLineLimit,
                        titleFont: Theme.Typography.homeCardTitle
                    )
                }
                .buttonStyle(.interactiveCard)
            }
        }
    }

    private func smartPlaylistList(_ playlists: [SmartPlaylist]) -> some View {
        LazyVStack(spacing: Theme.Spacing.small) {
            ForEach(playlists) { playlist in
                NavigationLink(value: Destination.smartPlaylist(playlist.id)) {
                    HStack(spacing: Theme.Spacing.small) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: 56, height: 56)
                            .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                                    .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                            )
                            .themeShadow(Theme.Shadow.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(playlist.name)
                                .font(Theme.Typography.trackTitle)
                                .tracking(-0.2)
                                .lineLimit(1)
                            Text("\(playlist.summary) · \(smartPlaylists.matches[playlist.id]?.count ?? 0) 首")
                                .font(Theme.Typography.secondary)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(Theme.Spacing.control)
                    .background(Theme.Surface.cardFill,
                                in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                            .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    .themeShadow(Theme.Shadow.cover)
                    .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(.horizontal, Theme.Layout.contentInset)
    }

    /// One flat shelf across platforms; each card names its platform
    /// and opens under that platform.
    private func mergedPlaylistShelf(_ items: [(MusicProvider, PlaylistSummary)]) -> some View {
        SectionShelfScroll(rowHeight: Theme.Layout.coverShelfHeight) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                NavigationLink(value: Destination.playlist(item.1.id, item.0)) {
                    CoverCardBody(
                        coverURL: item.1.coverURL?.resizedImageURL(384),
                        coverFlight: true,
                        title: item.1.name,
                        subtitle: "\(item.0.shortName) · \(item.1.trackCount) 首",
                        playCount: item.1.playCount,
                        titleLineLimit: Theme.Layout.shelfTitleLineLimit,
                        titleFont: Theme.Typography.homeCardTitle
                    )
                }
                .buttonStyle(.interactiveCard)
            }
        }
    }

    private func playlistShelf(_ playlists: [PlaylistSummary], provider: MusicProvider? = nil) -> some View {
        SectionShelfScroll(rowHeight: Theme.Layout.coverShelfHeight) {
            ForEach(playlists) { playlist in
                NavigationLink(value: Destination.playlist(playlist.id, provider)) {
                    CoverCardBody(
                        coverURL: playlist.coverURL?.resizedImageURL(384),
                        coverFlight: true,
                        title: playlist.name,
                        playCount: playlist.playCount,
                        titleLineLimit: Theme.Layout.shelfTitleLineLimit,
                        titleFont: Theme.Typography.homeCardTitle
                    )
                }
                .buttonStyle(.interactiveCard)
            }
        }
    }

    private func aggregateAlbumShelf(_ albums: [CollectedItem<AlbumSummary>]) -> some View {
        SectionShelfScroll(rowHeight: Theme.Layout.coverShelfHeight) {
            ForEach(albums) { collected in
                let album = collected.item
                NavigationLink(value: Destination.album(album.id, collected.hits.first?.provider)) {
                    CoverCardBody(
                        coverURL: album.picUrl?.resizedImageURL(384),
                        coverFlight: true,
                        title: album.name,
                        subtitle: [album.artistName, collected.platforms.map(\.shortName).joined(separator: "/")]
                            .filter { !$0.isEmpty }.joined(separator: " · "),
                        titleLineLimit: Theme.Layout.shelfTitleLineLimit,
                        titleFont: Theme.Typography.homeCardTitle
                    )
                }
                .buttonStyle(.interactiveCard)
            }
        }
    }

    private func aggregateArtistShelf(_ artists: [CollectedItem<ArtistSummary>]) -> some View {
        SectionShelfScroll(rowHeight: Theme.Layout.artistShelfWithSubtitleHeight) {
            ForEach(artists) { collected in
                ArtistCard(
                    artist: collected.item,
                    subtitle: collected.platforms.map(\.shortName).joined(separator: "/")
                ) {
                    openDestination(.artist(collected.item.id, collected.hits.first?.provider))
                }
            }
        }
    }

    private func albumShelf(_ albums: [AlbumSummary]) -> some View {
        SectionShelfScroll(rowHeight: Theme.Layout.coverShelfHeight) {
            ForEach(albums) { album in
                NavigationLink(value: Destination.album(album.id, nil)) {
                    CoverCardBody(
                        coverURL: album.picUrl?.resizedImageURL(384),
                        coverFlight: true,
                        title: album.name,
                        subtitle: album.artistName,
                        titleLineLimit: Theme.Layout.shelfTitleLineLimit,
                        titleFont: Theme.Typography.homeCardTitle
                    )
                }
                .buttonStyle(.interactiveCard)
            }
        }
    }

    private func artistShelf(_ artists: [ArtistSummary]) -> some View {
        SectionShelfScroll(rowHeight: Theme.Layout.artistShelfHeight) {
            ForEach(artists) { artist in
                ArtistCard(artist: artist) {
                    openDestination(.artist(artist.id, nil))
                }
            }
        }
    }
}

/// One library section as a full list page (created / subscribed playlists).
struct LibrarySectionView: View {
    let section: LibrarySection

    @EnvironmentObject private var account: AccountStore
    @ObservedObject private var mode = AggregateMode.shared
    @ObservedObject private var organization = PlaylistOrganizationStore.shared

    @StateObject private var offsetKeeper = ScrollOffsetKeeper()
    @State private var newFolderTarget: PlaylistSummary?
    @State private var newFolderName = ""
    @State private var collapsedFolders: Set<String> = []

    private var playlists: [PlaylistSummary] {
        switch section {
        case .createdPlaylists: return account.createdPlaylists
        case .subscribedPlaylists: return account.subscribedPlaylists
        }
    }

    private var groupedPlaylists: [(provider: MusicProvider, playlists: [PlaylistSummary])] {
        mode.providers.compactMap { provider in
            let lists = section == .createdPlaylists
                ? mode.createdPlaylists(of: provider)
                : mode.subscribedPlaylists(of: provider)
            return lists.isEmpty ? nil : (provider, lists)
        }
    }

    private var sectionTitle: String {
        section == .createdPlaylists ? String(localized: "创建的歌单") : String(localized: "收藏的歌单")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear
                    .frame(height: Theme.Layout.pageTopPadding)
                PageTitleHeader(title: sectionTitle)
                    .padding(.bottom, Theme.Layout.sectionSpacing - Theme.Spacing.control)

                if mode.isAggregateBrowsing {
                    if groupedPlaylists.isEmpty {
                        EmptyStateView(icon: "music.note.list",
                                       title: section == .createdPlaylists ? "还没有创建歌单" : "暂无收藏歌单")
                            .frame(minHeight: 300)
                    } else {
                        ForEach(groupedPlaylists, id: \.provider) { group in
                            Text(group.provider.name)
                                .font(Theme.Typography.eyebrow)
                                .tracking(0.6)
                                .foregroundStyle(.secondary)
                                .padding(.top, Theme.Spacing.component)
                                .padding(.bottom, Theme.Spacing.small)
                            ForEach(organized(group.playlists, provider: group.provider)) { playlist in
                                sectionPlaylistRow(playlist, provider: group.provider)
                                    .padding(.bottom, Theme.Spacing.small)
                                    .contextMenu {
                                        PlaylistOrganizationMenu(
                                            provider: group.provider,
                                            playlist: playlist,
                                            newFolderTarget: $newFolderTarget)
                                    }
                            }
                        }
                    }
                } else if playlists.isEmpty {
                    EmptyStateView(icon: "music.note.list",
                                   title: section == .createdPlaylists ? "还没有创建歌单" : "暂无收藏歌单")
                        .frame(minHeight: 300)
                } else {
                    ForEach(folderGroups, id: \.folder?.id) { group in
                        if let folder = group.folder {
                            folderHeader(folder, count: group.items.count)
                        }
                        if group.folder == nil || !collapsedFolders.contains(group.folder!.id) {
                            ForEach(group.items) { playlist in
                                playlistRow(playlist)
                            }
                        }
                    }
                }
                PlayerClearanceSpacer()
            }
            .scrollOffsetKeeping(keeper: offsetKeeper)
            .padding(.horizontal, Theme.Layout.contentInset)
            .padding(.bottom, Theme.Layout.pageBottomPadding)
        }
        #if os(macOS)
        .navigationTitle(sectionTitle)
        #endif
        .task {
            if mode.isAggregateBrowsing {
                await mode.refresh()
            }
        }
        .alert("新建文件夹", isPresented: Binding(
            get: { newFolderTarget != nil },
            set: { if !$0 { newFolderTarget = nil; newFolderName = "" } }
        )) {
            TextField("文件夹名称", text: $newFolderName)
            Button("取消", role: .cancel) {
                newFolderTarget = nil
                newFolderName = ""
            }
            Button("创建并移入") {
                if let target = newFolderTarget,
                   let folder = organization.createFolder(name: newFolderName) {
                    organization.assign(
                        provider: MusicProviderContext.shared.current,
                        playlistID: target.id, toFolder: folder.id)
                }
                newFolderTarget = nil
                newFolderName = ""
            }
        } message: {
            Text("文件夹只在本机整理歌单，不改变平台上的歌单。")
        }
    }

    /// 置顶在前（聚合模式按平台分组内排序）。
    private func organized(_ playlists: [PlaylistSummary], provider: MusicProvider) -> [PlaylistSummary] {
        PlaylistOrganizationStore.pinnedFirst(
            playlists,
            key: { PlaylistOrganizationStore.key(provider: provider, playlistID: $0.id) },
            pinnedKeys: organization.pinnedKeys)
    }

    /// 单平台：先置顶排序，再按文件夹分组。
    private var folderGroups: [(folder: PlaylistFolder?, items: [PlaylistSummary])] {
        let provider = MusicProviderContext.shared.current
        return PlaylistOrganizationStore.grouped(
            organized(playlists, provider: provider),
            key: { PlaylistOrganizationStore.key(provider: provider, playlistID: $0.id) },
            folders: organization.folders,
            assignments: organization.assignments)
    }

    private func folderHeader(_ folder: PlaylistFolder, count: Int) -> some View {
        Button {
            if collapsedFolders.contains(folder.id) {
                collapsedFolders.remove(folder.id)
            } else {
                collapsedFolders.insert(folder.id)
            }
        } label: {
            HStack(spacing: Theme.Spacing.small) {
                Image(systemName: collapsedFolders.contains(folder.id) ? "folder" : "folder.fill")
                    .foregroundStyle(Theme.accentText)
                Text(folder.name)
                    .font(Theme.Typography.body.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(count) 个歌单")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: collapsedFolders.contains(folder.id)
                      ? "chevron.right" : "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.top, Theme.Spacing.component)
            .padding(.bottom, Theme.Spacing.small)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .contextMenu {
            Button(role: .destructive) {
                organization.deleteFolder(id: folder.id)
            } label: {
                Label("删除文件夹（歌单保留）", systemImage: "trash")
            }
        }
    }

    private func playlistRow(_ playlist: PlaylistSummary) -> some View {
        let provider = MusicProviderContext.shared.current
        return sectionPlaylistRow(playlist, provider: provider)
            .overlay(alignment: .topTrailing) {
                if organization.isPinned(provider: provider, playlistID: playlist.id) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accentText)
                        .padding(8)
                }
            }
            .padding(.bottom, Theme.Spacing.small)
            .contextMenu {
                PlaylistOrganizationMenu(
                    provider: provider,
                    playlist: playlist,
                    newFolderTarget: $newFolderTarget)
            }
    }

    private func sectionPlaylistRow(_ playlist: PlaylistSummary, provider: MusicProvider) -> some View {
        NavigationLink(value: Destination.playlist(playlist.id, provider)) {
            HStack(spacing: Theme.Spacing.small) {
                CachedAsyncImage(url: playlist.coverURL?.resizedImageURL(80), animated: false)
                    .frame(width: 56, height: 56)
                    .haoCoverTreatment()
                    .coverFlightSource(coverURL: playlist.coverURL?.resizedImageURL(384))
                VStack(alignment: .leading, spacing: 1) {
                    Text(playlist.name)
                        .font(Theme.Typography.trackTitle)
                        .tracking(-0.2)
                        .lineLimit(1)
                    Text("\(playlist.trackCount) 首")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(Theme.Spacing.control)
            .background(Theme.Surface.cardFill,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                    .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            .themeShadow(Theme.Shadow.cover)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
        }
        .buttonStyle(.pressable)
    }
}
#endif
