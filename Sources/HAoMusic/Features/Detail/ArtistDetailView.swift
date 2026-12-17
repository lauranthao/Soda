import SwiftUI

#if os(iOS)
private let detailCoverShelfHeight: CGFloat = 222
#else
private let detailCoverShelfHeight: CGFloat = 230
#endif

struct ArtistDetailView: View {
    let artistID: Int
    var pageProvider: MusicProvider? = nil

    private var effectiveProvider: MusicProvider {
        pageProvider ?? account.provider(for: artistID)
    }

    private var canSaveOnPage: Bool {
        if effectiveProvider == MusicProviderContext.shared.current {
            return account.isLoggedIn
        }
        return MusicAccountManager.shared.accounts.contains { $0.provider == effectiveProvider }
    }

    @State private var artist: ArtistSummary?
    @State private var hotSongs: [Track] = []
    @State private var albums: [AlbumSummary] = []
    @State private var epsAndSingles: [AlbumSummary] = []
    @State private var similar: [ArtistSummary] = []
    @State private var isFollowed = false
    @State private var isUpdatingFollow = false
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var refreshGate = PanelRefreshGate()
    @State private var authentication: String?

    private let player = PlayerService.shared
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openDestination) private var openDestination
    @Environment(\.replaceDestination) private var replaceDestination
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var isCompact: Bool {
        #if os(iOS)
        return LayoutSizeClass.isCompact(horizontal: horizontalSizeClass, vertical: verticalSizeClass,
                                         fallback: UIDevice.current.userInterfaceIdiom == .phone)
        #else
        return false
        #endif
    }

    var body: some View {
        TrackListScrollView(trackIDs: hotSongs.map(\.id), style: .compact, spacing: Theme.Layout.sectionSpacing) {
            VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                if let artist {
                    if isCompact {
                        compactHeader(artist)
                            .padding(.top, Theme.Layout.pageTopPadding)
                    } else {
                        regularHeader(artist)
                            .padding(.horizontal, Theme.Layout.contentInset)
                            .padding(.top, Theme.Spacing.component)
                    }
                    if !hotSongs.isEmpty {
                        SectionHeader(title: "热门单曲", action: { openDestination(.artistSection(artistID, .songs, pageProvider)) }, largeTitle: true)
                            .padding(.horizontal, Theme.Layout.contentInset)
                    }
                } else if isLoading {
                    if isCompact {
                        PlaylistDetailHero(coverURL: nil, title: "", subtitle: nil, avatarURL: nil,
                                           metadataText: nil, circularArtwork: true, showsAvatar: false,
                                           isLoading: true) { EmptyView() }
                            .padding(.top, Theme.Layout.pageTopPadding)
                    } else {
                        DetailWideHeader(coverURL: nil, circularArtwork: true, isLoading: true, title: "") { EmptyView() }
                            .padding(.horizontal, Theme.Layout.contentInset)
                            .padding(.top, Theme.Spacing.component)
                    }
                } else if let errorMessage {
                    ErrorStateView(message: errorMessage) { Task { await load() } }
                        .frame(minHeight: 400)
                }
            }
        } rows: { layout in
            TrackListView(tracks: hotSongs, style: .compact, source: .artist(artistID),
                          context: artist.map { .artist(id: artistID, name: $0.name) }, layout: layout)
                .padding(.horizontal, Theme.Layout.trackListInset)
        } footer: {
            VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                    if let artist, artist.musicSize > 0 || !hotSongs.isEmpty {
                        SectionHeader(title: "全部歌曲",
                                      subtitle: "\(artist.musicSize > 0 ? artist.musicSize : hotSongs.count) 首",
                                      action: { openDestination(.artistSection(artistID, .allSongs, pageProvider)) },
                                      largeTitle: true)
                            .padding(.horizontal, Theme.Layout.contentInset)
                    }

                    if !albums.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                            SectionHeader(title: "专辑", action: { openDestination(.artistSection(artistID, .albums, pageProvider)) }, largeTitle: true)
                                .padding(.horizontal, Theme.Layout.contentInset)

                            SectionShelfScroll(edgeInset: Theme.Layout.contentInset,
                                               rowHeight: detailCoverShelfHeight) {
                                ForEach(Array(albums.enumerated()), id: \.element.id) { index, album in
                                    albumCard(album)
                                        .staggeredAppearance(index: index, id: "artist-album-\(album.id)")
                                }
                            }
                        }
                    }

                    if !epsAndSingles.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                            SectionHeader(title: "EP 与单曲", action: { openDestination(.artistSection(artistID, .singles, pageProvider)) }, largeTitle: true)
                                .padding(.horizontal, Theme.Layout.contentInset)

                            SectionShelfScroll(edgeInset: Theme.Layout.contentInset,
                                               rowHeight: detailCoverShelfHeight) {
                                ForEach(Array(epsAndSingles.enumerated()), id: \.element.id) { index, album in
                                    albumCard(album)
                                        .staggeredAppearance(index: index, id: "artist-single-\(album.id)")
                                }
                            }
                        }
                    }

                    if !similar.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                            SectionHeader(title: "相似歌手", action: { openDestination(.artistSection(artistID, .similar, pageProvider)) }, largeTitle: true)
                                .padding(.horizontal, Theme.Layout.contentInset)

                            SectionShelfScroll(edgeInset: Theme.Layout.contentInset,
                                               rowHeight: Theme.Layout.artistShelfHeight) {
                                ForEach(Array(similar.enumerated()), id: \.element.id) { index, sim in
                                    SimilarArtistCell(artist: sim, pageProvider: pageProvider)
                                        .staggeredAppearance(index: index, id: "artist-similar-\(sim.id)")
                                }
                            }
                        }
                    }

                    if let artist {
                        ArtistFootprintView(
                            artistName: artist.name,
                            artistKey: artistID > 0
                                ? "id:\(artistID)" : "name:\(artist.name)",
                            brief: artist.briefDesc,
                            albums: albums + epsAndSingles)
                            .padding(.horizontal, Theme.Layout.contentInset)
                    }

                    if artist != nil, hotSongs.isEmpty, albums.isEmpty, epsAndSingles.isEmpty, similar.isEmpty,
                       (artist?.musicSize ?? 0) == 0 {
                        EmptyStateView(icon: "music.microphone", title: "暂无相关内容")
                            .frame(minHeight: 200)
                    }
                }
                PlayerClearanceSpacer()
            }
            .padding(.bottom, Theme.Layout.pageBottomPadding)
        }
        #if os(macOS)
        .navigationTitle(artist?.name ?? String(localized: "歌手"))
        #else
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .panelRefresh(key: "artist:\(artistID):\(account.libraryRevision):\(MusicProviderContext.shared.authenticationKey ?? "guest")") {
            await load(force: $0)
        }
        .task(id: artist?.id ?? 0) {
            guard artist != nil else { return }
            try? await Task.sleep(for: .seconds(1))
            preparePlatforms()
        }
        .detailArtworkBackground(artist?.picUrl)
        .detailHeroCollapsingTitle(artist?.name ?? "")
    }

    private func preparePlatforms() {
        guard let artist else { return }
        PlatformPages.shared.prepare(kind: .artist, id: artistID, provider: effectiveProvider,
                                     identity: SearchIdentity.artist(artist), name: artist.name)
    }

    private func load(force: Bool = true) async {
        let binding = MusicProviderContext.shared.authenticationKey
        if authentication != binding {
            authentication = binding
            isFollowed = false
            similar = []
            albums = []
            epsAndSingles = []
        }
        let key = "\(artistID):\(binding ?? "guest"):\(account.libraryRevision)"
        guard let ticket = refreshGate.begin(key: key, lifetime: 300, force: force) else { return }
        var success = false
        isLoading = artist == nil
        errorMessage = nil
        defer {
            if refreshGate.isCurrent(ticket) { isLoading = false }
            refreshGate.finish(ticket, success: success)
        }
        do {
            let response = try await MusicAPI.artist(provider: effectiveProvider, id: artistID)
            guard refreshGate.accepts(ticket), binding == MusicProviderContext.shared.authenticationKey else { return }
            artist = response.artist
            hotSongs = response.hotSongs
            isFollowed = response.artist.followed
            if effectiveProvider == MusicProviderContext.shared.current {
                isFollowed = isFollowed || account.likedArtists.contains { $0.id == artistID }
            }
            isLoading = false

            if effectiveProvider == .qq, canSaveOnPage {
                if let followed = try? await PlatformMusicAPI.shared.qqArtistFollowed(id: artistID) {
                    guard refreshGate.accepts(ticket), binding == MusicProviderContext.shared.authenticationKey else { return }
                    isFollowed = followed
                }
            } else if effectiveProvider == MusicProviderContext.shared.current, account.isLoggedIn {
                await account.refreshSublists()
                guard refreshGate.accepts(ticket), binding == MusicProviderContext.shared.authenticationKey else { return }
                isFollowed = account.likedArtists.contains {
                    $0.id == artistID || (account.provider == .kugou && $0.name == response.artist.name)
                } || response.artist.followed
            }

            if let result = try? await MusicAPI.artistAlbums(provider: effectiveProvider, id: artistID, limit: 60) {
                guard refreshGate.accepts(ticket), binding == MusicProviderContext.shared.authenticationKey else { return }
                albums = result.hotAlbums.filter { $0.size > 1 }
                epsAndSingles = result.hotAlbums.filter { $0.size <= 1 }
            }
            if canSaveOnPage && effectiveProvider.supports(.similarArtists) {
                similar = (try? await MusicAPI.similarArtists(provider: effectiveProvider, id: artistID)) ?? []
                guard refreshGate.accepts(ticket), binding == MusicProviderContext.shared.authenticationKey else { return }
            } else { similar = [] }
            success = refreshGate.accepts(ticket) && binding == MusicProviderContext.shared.authenticationKey
        } catch {
            guard refreshGate.accepts(ticket), binding == MusicProviderContext.shared.authenticationKey else { return }
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Compact Header

    private func compactHeader(_ artist: ArtistSummary) -> some View {
        PlaylistDetailHero(
            coverURL: artist.picUrl,
            title: artist.name,
            subtitle: artist.alias.isEmpty ? nil : artist.alias.joined(separator: " / "),
            avatarURL: nil,
            metadataText: artist.musicSize == 0 && artist.albumSize == 0
                ? nil : "\(artist.musicSize) 首歌曲 · \(artist.albumSize) 张专辑",
            provider: effectiveProvider,
            circularArtwork: true,
            showsAvatar: false
        ) {
            PlaylistPrimaryActions(
                isSaved: isFollowed,
                canSave: canSaveOnPage && !isLoading,
                canPlay: !hotSongs.isEmpty,
                isSaving: isUpdatingFollow,
                onToggleSaved: toggleFollow,
                onPlayAll: {
                    player.play(tracks: hotSongs, source: .artist(artistID),
                                context: .artist(id: artistID, name: artist.name))
                },
                onShuffle: { playShuffled() },
                canShuffle: !hotSongs.isEmpty,
                shareText: artistShareText,
                showsSaveButton: canSaveOnPage,
                saveAccessibilityLabel: isFollowed ? String(localized: "取消关注歌手") : String(localized: "关注歌手")
            ) {
                Menu {
                    DownloadCollectionButton(tracks: hotSongs, owner: "artist:\(artistID)",
                                             name: "\(artist.name) · 热门单曲", menuPresentation: true)
                    if effectiveProvider == .netease, account.authenticatedAccountID != nil, artistID > 0 {
                        MusicBlacklistButton(target: .artist(artistID), title: "减少推荐")
                    }
                    PlatformPageMenuContent(kind: .artist, currentProvider: effectiveProvider) { page in
                        replaceDestination(.artist(page.id, page.provider))
                    }
                } label: {
                    PlaylistMoreLabel()
                }
                .accessibilityLabel("更多操作")
            }
        }
    }

    // MARK: - Regular Header

    private func regularHeader(_ artist: ArtistSummary) -> some View {
        DetailWideHeader(
            coverURL: artist.picUrl,
            circularArtwork: true,
            eyebrow: String(localized: "歌手"),
            provider: effectiveProvider,
            title: artist.name,
            alias: artist.alias.isEmpty ? nil : artist.alias.joined(separator: " / "),
            metadataText: artist.musicSize == 0 && artist.albumSize == 0
                ? nil : "\(artist.musicSize) 首歌曲 · \(artist.albumSize) 张专辑"
        ) {
            HStack(spacing: Theme.Spacing.small) {
                DetailPlayButton(disabled: hotSongs.isEmpty) {
                    player.play(tracks: hotSongs, source: .artist(artistID),
                                context: .artist(id: artistID, name: artist.name))
                }

                DetailSecondaryButton(title: String(localized: "随机播放"), systemImage: "shuffle",
                                      disabled: hotSongs.isEmpty) {
                    playShuffled()
                }

                if canSaveOnPage {
                    DetailSecondaryButton(
                        title: isFollowed ? String(localized: "已关注") : String(localized: "关注"),
                        systemImage: isFollowed ? "checkmark" : "plus"
                    ) {
                        toggleFollow()
                    }
                    blacklistMenu
                }

                DetailShareButton(shareText: artistShareText)
            }
        }
    }

    private func playShuffled() {
        guard !hotSongs.isEmpty else { return }
        if !player.shuffleEnabled { player.toggleShuffle() }
        player.play(tracks: hotSongs, source: .artist(artistID),
                    startAt: hotSongs.randomElement(),
                    context: artist.map { .artist(id: artistID, name: $0.name) })
    }

    private var artistShareText: String {
        guard let artist else { return String(localized: "歌手") }
        var text = artist.name
        var parts: [String] = []
        if artist.musicSize > 0 { parts.append("\(artist.musicSize) 首歌曲") }
        if artist.albumSize > 0 { parts.append("\(artist.albumSize) 张专辑") }
        if !parts.isEmpty { text += " · " + parts.joined(separator: " · ") }
        if effectiveProvider == .netease, artistID > 0,
           let url = Upstream.webURL("/#/artist?id=\(artistID)") {
            text += "\n\(url.absoluteString)"
        }
        return text
    }

    @ViewBuilder
    private var blacklistMenu: some View {
        if effectiveProvider == .netease, account.authenticatedAccountID != nil, artistID > 0 {
            Menu {
                MusicBlacklistButton(target: .artist(artistID), title: "减少推荐")
            } label: {
                PlaylistMoreLabel()
            }
            #if os(macOS)
            .menuStyle(.borderlessButton)
            #endif
            .fixedSize()
            .accessibilityLabel("更多操作")
        }
    }

    private func albumCard(_ album: AlbumSummary) -> some View {
        NavigationLink(value: Destination.album(album.id, pageProvider)) {
            CoverCardBody(
                coverURL: album.picUrl?.resizedImageURL(512),
                coverFlight: true,
                title: album.name,
                subtitle: album.publishYear,
                titleLineLimit: Theme.Layout.shelfTitleLineLimit,
                titleFont: Theme.Typography.homeCardTitle
            )
        }
        .buttonStyle(.interactiveCard)
    }

    private func toggleFollow() {
        guard !isUpdatingFollow, canSaveOnPage else { return }
        isUpdatingFollow = true
        Task {
            defer { isUpdatingFollow = false }
            do {
                try await MusicAPI.subscribeArtist(provider: effectiveProvider, id: artistID, subscribe: !isFollowed)
                isFollowed.toggle()
                if effectiveProvider == MusicProviderContext.shared.current {
                    await account.refreshSublists()
                }
                ToastCenter.shared.show(isFollowed ? String(localized: "已关注歌手") : String(localized: "已取消关注"))
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }
}

enum ArtistSection: String, Hashable {
    case songs, albums, singles, similar
    case allSongs

    var title: String {
        switch self {
        case .songs: return String(localized: "热门单曲")
        case .albums: return String(localized: "专辑")
        case .singles: return String(localized: "EP 与单曲")
        case .similar: return String(localized: "相似歌手")
        case .allSongs: return String(localized: "全部歌曲")
        }
    }
}

/// Sort order for the artist "全部歌曲" list. NetEase is the only
/// provider whose endpoint takes an order parameter; the other
/// providers have no server-side latest sort (and Track carries no
/// date to sort by client-side), so the switch only appears for NetEase.
enum ArtistSongOrder: String, CaseIterable {
    case hot = "hot"
    case latest = "new"

    var title: String {
        switch self {
        case .hot: return String(localized: "热门")
        case .latest: return String(localized: "最新")
        }
    }
}

struct ArtistSectionView: View {
    let artistID: Int
    let section: ArtistSection
    var pageProvider: MusicProvider? = nil

    private var effectiveProvider: MusicProvider {
        pageProvider ?? PlatformMusicAPI.shared.provider(ofID: artistID) ?? MusicProviderContext.shared.current
    }

    @State private var artistName: String?
    @State private var songs: [Track] = []
    @State private var albums: [AlbumSummary] = []
    @State private var artists: [ArtistSummary] = []
    @State private var offset = 0
    @State private var hasMore = true
    @State private var isLoading = false
    @State private var didLoad = false
    @State private var error: String?
    @State private var songOrder: ArtistSongOrder = .hot
    /// Bumped when the sort order changes so an in-flight page load for
    /// the old order is discarded instead of mixed into the new list.
    @State private var loadGeneration = 0

    private var emptyState: (icon: String, title: LocalizedStringKey) {
        switch section {
        case .songs: return ("music.note", "暂无热门单曲")
        case .albums: return ("square.stack", "暂无专辑")
        case .singles: return ("square.stack", "暂无 EP 与单曲")
        case .similar: return ("music.microphone", "暂无相似歌手")
        case .allSongs: return ("music.note", "暂无歌曲")
        }
    }

    @State private var filterText = ""

    private var displayedSongs: [Track] {
        let trimmed = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return songs }
        return songs.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.artistNames.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                #if os(iOS)
                PageTitleHeader(title: section.title)
                    .padding(.horizontal, Theme.Layout.contentInset)
                #endif
                if section == .songs || section == .allSongs {
                    if section == .allSongs {
                        PlaylistSearchBar(text: $filterText,
                                          placeholder: String(localized: "搜索全部歌曲"),
                                          identifier: "artistAllSongsSearch")
                        .padding(.horizontal, Theme.Layout.contentInset)
                        if effectiveProvider == .netease {
                            Picker("排序", selection: $songOrder) {
                                ForEach(ArtistSongOrder.allCases, id: \.self) { order in
                                    Text(order.title).tag(order)
                                }
                            }
                            .pickerStyle(.segmented)
                            .padding(.horizontal, Theme.Layout.contentInset)
                            .onChange(of: songOrder) { _ in
                                loadGeneration += 1
                                songs = []
                                offset = 0
                                hasMore = true
                                didLoad = false
                                error = nil
                                Task { await loadMore() }
                            }
                        }
                        if !songs.isEmpty {
                            Text(filterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                 ? "共 \(songs.count) 首" : "\(displayedSongs.count) / \(songs.count) 首")
                                .font(Theme.Typography.secondary)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, Theme.Layout.contentInset)
                        }
                    }
                    TrackListView(tracks: displayedSongs, style: .compact, source: .artist(artistID),
                                  context: artistName.map { .artist(id: artistID, name: $0) })
                        .padding(.horizontal, Theme.Layout.trackListInset)
                } else {
                    CardGrid(minWidth: Theme.Layout.cardSize) {
                        if section == .similar {
                            ForEach(Array(artists.enumerated()), id: \.element.id) { index, artist in
                                SimilarArtistCell(artist: artist, pageProvider: pageProvider)
                                    .staggeredAppearance(index: index, id: "artist-section-similar-\(artist.id)")
                            }
                        } else {
                            ForEach(Array(albums.enumerated()), id: \.element.id) { index, album in
                                NavigationLink(value: Destination.album(album.id, pageProvider)) {
                                    CoverCardBody(
                                        coverURL: album.picUrl?.resizedImageURL(512),
                                        coverFlight: true,
                                        title: album.name,
                                        subtitle: album.publishYear,
                                        titleLineLimit: Theme.Layout.shelfTitleLineLimit,
                                        titleFont: Theme.Typography.homeCardTitle
                                    )
                                }
                                .buttonStyle(.interactiveCard)
                                .staggeredAppearance(index: index, id: "artist-section-album-\(album.id)")
                            }
                        }
                    }
                    .padding(.horizontal, Theme.Layout.contentInset)
                }
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else if let error {
                    ErrorStateView(message: error) { Task { await loadMore() } }
                } else if section == .allSongs, !songs.isEmpty, displayedSongs.isEmpty {
                    EmptyStateView(icon: "magnifyingglass", title: "没有找到相关结果")
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else if hasMore {
                    Button("加载更多") { Task { await loadMore() } }
                        .font(Theme.Typography.body)
                        .frame(maxWidth: .infinity, minHeight: 44)
                } else if songs.isEmpty && albums.isEmpty && artists.isEmpty {
                    EmptyStateView(icon: emptyState.icon, title: emptyState.title)
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
                PlayerClearanceSpacer()
            }
            .padding(.top, Theme.Layout.pageTopPadding)
            .padding(.bottom, Theme.Layout.pageBottomPadding)
        }
        #if os(macOS)
        .navigationTitle(section.title)
        #endif
        .task { if !didLoad { await loadMore() } }
    }

    private func loadMore() async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            switch section {
            case .allSongs:
                let generation = loadGeneration
                let page = try await ArtistAllSongsLoader.load(provider: effectiveProvider,
                                                               artistID: artistID, name: artistName, offset: offset,
                                                               order: songOrder)
                guard generation == loadGeneration else { return }
                try Task.checkCancellation()
                artistName = page.name ?? artistName
                var existing = Set(songs.map(\.id))
                songs += page.tracks.filter { existing.insert($0.id).inserted }
                offset += page.tracks.count
                hasMore = page.hasMore && !page.tracks.isEmpty
            case .songs:
                if effectiveProvider == .qishui {
                    let page = try await PlatformMusicAPI.shared.qishuiArtistTracks(id: artistID, limit: 50, offset: offset)
                    try Task.checkCancellation()
                    artistName = page.name
                    songs += page.tracks
                    offset += page.tracks.count
                    hasMore = page.hasMore && !page.tracks.isEmpty
                } else {
                    let result = try await MusicAPI.artist(provider: effectiveProvider, id: artistID)
                    try Task.checkCancellation()
                    artistName = result.artist.name
                    songs = result.hotSongs
                    hasMore = false
                }
            case .similar:
                let result = try await MusicAPI.similarArtists(provider: effectiveProvider, id: artistID)
                try Task.checkCancellation()
                artists = result
                hasMore = false
            case .albums, .singles:
                let result = try await MusicAPI.artistAlbums(provider: effectiveProvider, id: artistID, limit: 60, offset: offset)
                try Task.checkCancellation()
                let existing = Set(albums.map(\.id))
                albums += result.hotAlbums.filter {
                    !existing.contains($0.id) && (section == .albums ? $0.size > 1 : $0.size <= 1)
                }
                offset += result.hotAlbums.count
                hasMore = !result.hotAlbums.isEmpty && (result.more ?? (result.hotAlbums.count == 60))
            }
            didLoad = true
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

private struct SimilarArtistCell: View {
    let artist: ArtistSummary
    var pageProvider: MusicProvider? = nil

    var body: some View {
        NavigationLink(value: Destination.artist(artist.id, pageProvider)) {
            VStack(spacing: 10) {
                RetryableArtworkImage(url: artist.picUrl?.resizedImageURL(384))
                    .frame(width: 128, height: 128)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    .themeShadow(Theme.Shadow.cover)
                Text(artist.name)
                    .font(Theme.Typography.artistName)
                    .tracking(-0.2)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(width: 140)
            .contentShape(Rectangle())
        }
        .buttonStyle(.interactiveCard)
    }
}

enum ArtistAllSongsLoader {
    struct Page {
        let name: String?
        let tracks: [Track]
        let hasMore: Bool
    }

    private static let pageSize = 100

    static func load(provider: MusicProvider, artistID: Int, name: String?,
                     offset: Int, order: ArtistSongOrder = .hot) async throws -> Page {
        switch provider {
        case .netease:
            return try await loadNetease(artistID: artistID, offset: offset, order: order)
        case .qq:
            let resolved = try await resolvedName(provider: provider, artistID: artistID, name: name)
            let songs = try await QQMusicAPI.shared.artistHotSongs(mid: nil, name: resolved, limit: 500)
            return Page(name: resolved, tracks: try await PlatformMusicAPI.shared.tracks(songs), hasMore: false)
        case .kugou:
            return try await loadKugou(artistID: artistID, name: name, offset: offset)
        case .bodian:
            let resolved = try await resolvedName(provider: provider, artistID: artistID, name: name)
            let page = try await BodianMusicAPI.shared.searchSongs(keyword: resolved, limit: pageSize, offset: offset)
            let tracks = try await PlatformMusicAPI.shared.tracks(page.songs)
                .filter { $0.artists.contains { $0.name.localizedCaseInsensitiveCompare(resolved) == .orderedSame } }
            let total = page.total ?? 0
            return Page(name: resolved, tracks: tracks,
                        hasMore: total > 0 ? offset + pageSize < total : page.songs.count == pageSize)
        case .qishui:
            let page = try await PlatformMusicAPI.shared.qishuiArtistTracks(id: artistID, limit: pageSize, offset: offset)
            return Page(name: page.name, tracks: page.tracks, hasMore: page.hasMore)
        }
    }

    private static func loadNetease(artistID: Int, offset: Int, order: ArtistSongOrder) async throws -> Page {
        let data = try await MusicClient.shared.eapi(
            "/v1/artist/songs",
            ["id": artistID, "limit": pageSize, "offset": offset,
             "private_cloud": true, "work_type": 1, "order": order.rawValue])
        let resp = try MusicClient.shared.decoded(NeteaseArtistSongsResponse.self, from: data)
        let songs = resp.songs ?? []
        return Page(name: nil, tracks: songs,
                    hasMore: resp.more ?? (songs.count == pageSize))
    }

    private static func loadKugou(artistID: Int, name: String?, offset: Int) async throws -> Page {
        let resolved = try await resolvedName(provider: .kugou, artistID: artistID, name: name)
        if let match = try? await KugouMusicAPI.shared.searchArtists(keyword: resolved).first(where: {
            $0.name.localizedCaseInsensitiveCompare(resolved) == .orderedSame
        }) {
            let songs = try await KugouMusicAPI.shared.artistSongs(
                authorID: match.id, page: offset / pageSize + 1, limit: pageSize)
            return Page(name: resolved, tracks: try await PlatformMusicAPI.shared.tracks(songs),
                        hasMore: songs.count == pageSize)
        }
        let songs = try await KugouMusicAPI.shared.searchSongs(keyword: resolved, limit: pageSize)
        let tracks = try await PlatformMusicAPI.shared.tracks(songs)
            .filter { $0.artists.contains { $0.name.localizedCaseInsensitiveCompare(resolved) == .orderedSame } }
        return Page(name: resolved, tracks: tracks, hasMore: false)
    }

    private static func resolvedName(provider: MusicProvider, artistID: Int, name: String?) async throws -> String {
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return name }
        return try await MusicAPI.artist(provider: provider, id: artistID).artist.name
    }
}

private struct NeteaseArtistSongsResponse: Decodable {
    let songs: [Track]?
    let more: Bool?
    let total: Int?
}
