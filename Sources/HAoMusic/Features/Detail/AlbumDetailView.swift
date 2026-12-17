import SwiftUI

#if os(iOS)
private let detailCoverShelfHeight: CGFloat = 222
#else
private let detailCoverShelfHeight: CGFloat = 230
#endif

struct AlbumDetailView: View {
    let albumID: Int
    var pageProvider: MusicProvider? = nil

    private var effectiveProvider: MusicProvider {
        pageProvider ?? account.provider(for: albumID)
    }

    private var canSaveOnPage: Bool {
        guard effectiveProvider != .kugou else { return false }
        if effectiveProvider == MusicProviderContext.shared.current {
            return account.isLoggedIn
        }
        return MusicAccountManager.shared.accounts.contains { $0.provider == effectiveProvider }
    }

    @State private var album: AlbumDetail?
    @State private var tracks: [Track] = []
    @State private var otherAlbums: [AlbumSummary] = []
    @State private var isSubscribed = false
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showFullDescription = false
    @State private var isSubscribing = false
    @State private var searchText = ""
    @State private var loadGeneration = 0
    @State private var refreshGate = PanelRefreshGate()
    @State private var authentication: String?
    @State private var isSelecting = false
    @State private var selectedIDs: Set<Int> = []
    @ObservedObject private var downloads = DownloadManager.shared

    private let player = PlayerService.shared
    @EnvironmentObject private var account: AccountStore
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

    private var savedCollectionID: String? {
        let id = "album:\(albumID)"
        return downloads.downloadedSongs(in: id).isEmpty ? nil : id
    }

    var body: some View {
        Group {
            if let savedCollectionID, !downloads.network.connected || errorMessage != nil {
                DownloadedMusicView(collectionID: savedCollectionID)
            } else { onlineContent }
        }
        .panelRefresh(key: "album:\(albumID):\(account.libraryRevision):\(MusicProviderContext.shared.authenticationKey ?? "guest")") { force in
            if downloads.network.connected || savedCollectionID == nil { await load(force: force) }
        }
        .task(id: album?.id ?? 0) {
            guard album != nil else { return }
            try? await Task.sleep(for: .seconds(1))
            preparePlatforms()
        }
        .toolbar {
            if errorMessage != nil, downloads.network.connected, album != nil || savedCollectionID != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("重试")
                        .help("重试")
                }
            }
            if album != nil, !tracks.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button(isSelecting ? "完成" : "多选") { toggleSelectionMode() }
                        .accessibilityIdentifier("albumMultiSelectButton")
                }
            }
        }
        .phoneCoverFlow(title: album?.name ?? String(localized: "专辑"), tracks: displayedTracks,
                        isLoading: isLoading && errorMessage == nil, cover: album?.picUrl,
                        source: .album(albumID),
                        context: .album(id: albumID, name: album?.name ?? String(localized: "专辑")))
    }

    private var displayedTracks: [Track] {
        guard let query = TrackSearch.query(searchText) else { return tracks }
        return tracks.filter { TrackSearch.matches($0, query: query) }
    }

    private var onlineContent: some View {
        TrackListScrollView(trackIDs: displayedTracks.map(\.id)) {
            if let album {
                if isCompact {
                    compactHeader(album)
                        .padding(.top, Theme.Layout.pageTopPadding)
                } else {
                    regularHeader(album)
                        .padding(.horizontal, Theme.Layout.contentInset)
                        .padding(.top, Theme.Spacing.component)
                }
            } else if isLoading {
                if isCompact {
                    PlaylistHeader(filter: $searchText, placeholder: String(localized: "在专辑中搜索")) {
                        PlaylistDetailHero(coverURL: nil, title: "", subtitle: nil, avatarURL: nil,
                                           metadataText: nil, isLoading: true) { EmptyView() }
                    }
                    .padding(.top, Theme.Layout.pageTopPadding)
                } else {
                    DetailWideHeader(coverURL: nil, isLoading: true, title: "") { EmptyView() }
                        .padding(.horizontal, Theme.Layout.contentInset)
                        .padding(.top, Theme.Spacing.component)
                }
            } else if let errorMessage {
                ErrorStateView(message: errorMessage) { Task { await load() } }
                    .frame(minHeight: 400)
            } else {
                EmptyStateView(icon: "square.stack", title: "无法载入专辑")
                    .frame(minHeight: 400)
            }
        } rows: { layout in
            TrackListView(tracks: displayedTracks, style: .albumTrack, source: .album(albumID),
                          context: album.map { .album(id: albumID, name: $0.name) },
                          selection: isSelecting ? $selectedIDs : nil, layout: layout)
                .padding(.horizontal, Theme.Layout.trackListInset)
        } footer: {
            VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                    if !isLoading, errorMessage == nil {
                        if tracks.isEmpty {
                            ShelfEmptyRow(title: "专辑暂无歌曲")
                        } else if displayedTracks.isEmpty {
                            ShelfEmptyRow(title: "没有匹配的歌曲")
                        }
                    }
                    if !otherAlbums.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                            SectionHeader(title: "该歌手的其他专辑", largeTitle: true)
                                .padding(.horizontal, Theme.Layout.contentInset)

                            SectionShelfScroll(edgeInset: Theme.Layout.contentInset,
                                               rowHeight: detailCoverShelfHeight) {
                                ForEach(Array(otherAlbums.enumerated()), id: \.element.id) { index, item in
                                    NavigationLink(value: Destination.album(item.id, pageProvider)) {
                                        CoverCardBody(
                                            coverURL: item.picUrl?.resizedImageURL(512),
                                            coverFlight: true,
                                            title: item.name,
                                            subtitle: Formatters.date(fromMS: item.publishTime),
                                            titleLineLimit: Theme.Layout.shelfTitleLineLimit,
                                            titleFont: Theme.Typography.homeCardTitle
                                        )
                                    }
                                    .buttonStyle(.interactiveCard)
                                    .staggeredAppearance(index: index, id: "album-other-\(item.id)")
                                }
                            }
                        }
                    }
                }
                if isSelecting {
                    Color.clear.frame(height: TrackMultiSelectBar.reservedHeight)
                }
                PlayerClearanceSpacer()
            }
            .padding(.bottom, Theme.Layout.pageBottomPadding)
        }
        #if os(macOS)
        .navigationTitle(album?.name ?? String(localized: "专辑"))
        #else
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .detailArtworkBackground(album?.picUrl)
        .detailHeroCollapsingTitle(album?.name ?? "")
        .trackMultiSelectBar(isSelecting: isSelecting, tracks: displayedTracks,
                             selectedIDs: $selectedIDs, owner: "album:\(albumID)",
                             name: album?.name ?? String(localized: "专辑")) {
            exitSelectionMode()
        }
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

    private func preparePlatforms() {
        guard let album else { return }
        let identity = SearchIdentity.album(named: album.name, artist: headerArtist?.name ?? "", trackCount: tracks.count)
        PlatformPages.shared.prepare(kind: .album, id: albumID, provider: effectiveProvider, identity: identity, name: album.name)
    }

    private func load(force: Bool = true) async {
        loadGeneration += 1
        let generation = loadGeneration
        let binding = MusicProviderContext.shared.authenticationKey
        if authentication != binding {
            authentication = binding
            isSubscribed = false
            otherAlbums = []
        }
        let key = "\(albumID):\(binding ?? "guest"):\(account.libraryRevision):\(downloads.network.connected)"
        guard let ticket = refreshGate.begin(key: key, lifetime: 300, force: force) else { return }
        var success = false
        isLoading = album == nil
        errorMessage = nil
        defer {
            if generation == loadGeneration { isLoading = false }
            refreshGate.finish(ticket, success: success)
        }
        do {
            let response = try await MusicAPI.album(provider: effectiveProvider, id: albumID)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            album = response.album
            tracks = response.songs
            isLoading = false
            if let dynamic = try? await MusicAPI.albumDynamic(provider: effectiveProvider, id: albumID) {
                guard generation == loadGeneration, !Task.isCancelled else { return }
                isSubscribed = dynamic.isSub ?? false
            }
            let headerArtist = Self.resolvedHeaderArtist(album: response.album, tracks: response.songs)
            if let artistID = headerArtist.flatMap({ $0.id }),
               let albums = try? await MusicAPI.artistAlbums(provider: effectiveProvider, id: artistID, limit: 12) {
                guard generation == loadGeneration, !Task.isCancelled else { return }
                otherAlbums = albums.hotAlbums.filter { $0.id != albumID }
            }
            success = refreshGate.accepts(ticket) && binding == MusicProviderContext.shared.authenticationKey
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Compact Header

    private func compactHeader(_ album: AlbumDetail) -> some View {
        PlaylistHeader(filter: $searchText, placeholder: String(localized: "在专辑中搜索")) {
            PlaylistDetailHero(
                coverURL: album.picUrl,
                title: album.name,
                subtitle: headerArtist?.name,
                avatarURL: headerArtist?.picUrl,
                metadataText: album.publishTime > 0
                    ? "\(tracks.count) 首歌曲 · \(totalDuration) · \(Formatters.date(fromMS: album.publishTime))"
                    : "\(tracks.count) 首歌曲 · \(totalDuration)",
                provider: effectiveProvider,
                subtitleDestination: headerArtist.flatMap { $0.id }.map { Destination.artist($0, pageProvider) }
            ) {
                PlaylistPrimaryActions(
                    isSaved: isSubscribed,
                    canSave: canSaveOnPage && !isLoading,
                    canPlay: !displayedTracks.isEmpty,
                    isSaving: isSubscribing,
                    onToggleSaved: toggleSubscribe,
                    onPlayAll: {
                        player.play(tracks: displayedTracks, source: .album(albumID),
                                    context: .album(id: albumID, name: album.name))
                    },
                    onShuffle: { playShuffled() },
                    canShuffle: !displayedTracks.isEmpty,
                    shareText: albumShareText,
                    saveAccessibilityLabel: isSubscribed ? String(localized: "取消收藏专辑") : String(localized: "收藏专辑")
                ) {
                    Menu {
                        if let description = album.description, !description.isEmpty {
                            Button { showFullDescription = true } label: {
                                Label("专辑简介", systemImage: "text.alignleft")
                            }
                        }
                        DownloadCollectionButton(tracks: tracks, owner: "album:\(albumID)",
                                                 name: album.name, menuPresentation: true)
                        PlatformPageMenuContent(kind: .album, currentProvider: effectiveProvider) { page in
                            replaceDestination(.album(page.id, page.provider))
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
                    Text(album.description ?? "")
                        .font(Theme.Typography.secondary)
                        .padding(Theme.Spacing.section)
                }
                .navigationTitle("专辑简介")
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
    }

    // MARK: - Regular Header

    private func regularHeader(_ album: AlbumDetail) -> some View {
        DetailWideHeader(
            coverURL: album.picUrl,
            eyebrow: album.subType?.isEmpty == false ? album.subType! : String(localized: "专辑"),
            provider: effectiveProvider,
            title: album.name,
            artistName: headerArtist?.name,
            artistDestination: headerArtist.flatMap { $0.id }.map { Destination.artist($0, pageProvider) },
            metadataText: album.publishTime > 0
                ? "\(tracks.count) 首 · \(totalDuration) · \(Formatters.date(fromMS: album.publishTime))"
                : "\(tracks.count) 首 · \(totalDuration)",
            description: album.description
        ) {
            HStack(spacing: Theme.Spacing.small) {
                DetailPlayButton(disabled: tracks.isEmpty) {
                    player.play(tracks: tracks, source: .album(albumID),
                                context: .album(id: albumID, name: album.name))
                }

                DetailSecondaryButton(title: String(localized: "随机播放"), systemImage: "shuffle",
                                      disabled: tracks.isEmpty) {
                    playShuffled()
                }

                DownloadCollectionButton(tracks: tracks, owner: "album:\(albumID)", name: album.name)

                if canSaveOnPage {
                    DetailSecondaryButton(
                        title: isSubscribed ? String(localized: "已收藏") : String(localized: "收藏"),
                        systemImage: isSubscribed ? "checkmark" : "plus"
                    ) {
                        toggleSubscribe()
                    }
                }

                DetailShareButton(shareText: albumShareText)
            }
        }
    }

    private func playShuffled() {
        guard !displayedTracks.isEmpty else { return }
        if !player.shuffleEnabled { player.toggleShuffle() }
        player.play(tracks: displayedTracks, source: .album(albumID),
                    startAt: displayedTracks.randomElement(),
                    context: album.map { .album(id: albumID, name: $0.name) })
    }

    private var albumShareText: String {
        guard let album else { return String(localized: "专辑") }
        var text = album.name
        if let artist = headerArtist?.name { text += " · \(artist)" }
        text += " · \(tracks.count) 首歌曲"
        if effectiveProvider == .netease, albumID > 0,
           let url = Upstream.webURL("/#/album?id=\(albumID)") {
            text += "\n\(url.absoluteString)"
        }
        return text
    }

    private var totalDuration: String {
        let totalMS = tracks.reduce(into: 0) { $0 += $1.durationMS }
        return Formatters.longDuration(TimeInterval(totalMS) / 1000)
    }

    private struct HeaderArtist {
        let id: Int?
        let name: String
        let picUrl: String?
    }

    private var headerArtist: HeaderArtist? {
        return Self.resolvedHeaderArtist(album: album, tracks: tracks)
    }

    private static func resolvedHeaderArtist(album: AlbumDetail?, tracks: [Track]) -> HeaderArtist? {
        if let artist = album?.artist, !artist.name.isEmpty, artist.id != 0 {
            return HeaderArtist(id: artist.id, name: artist.name, picUrl: artist.picUrl)
        }
        if let ref = commonArtist(in: tracks), ref.id != 0 {
            return HeaderArtist(id: ref.id, name: ref.name, picUrl: nil)
        }
        if let artist = album?.artist, !artist.name.isEmpty {
            return HeaderArtist(id: nil, name: artist.name, picUrl: artist.picUrl)
        }
        if let ref = commonArtist(in: tracks) {
            return HeaderArtist(id: nil, name: ref.name, picUrl: nil)
        }
        return nil
    }

    private static func commonArtist(in tracks: [Track]) -> ArtistRef? {
        var counts: [String: Int] = [:]
        var first: [String: ArtistRef] = [:]
        var order: [String] = []
        for track in tracks {
            for artist in track.artists where !artist.name.isEmpty {
                if first[artist.name] == nil {
                    first[artist.name] = artist
                    order.append(artist.name)
                }
                counts[artist.name, default: 0] += 1
            }
        }
        var best: ArtistRef?
        var bestCount = 0
        for name in order {
            let count = counts[name, default: 0]
            if count > bestCount {
                bestCount = count
                best = first[name]
            }
        }
        return best
    }

    private func toggleSubscribe() {
        guard !isSubscribing else { return }
        isSubscribing = true
        Task {
            defer { isSubscribing = false }
            do {
                try await MusicAPI.subscribeAlbum(provider: effectiveProvider, id: albumID, subscribe: !isSubscribed)
                isSubscribed.toggle()
                if effectiveProvider == MusicProviderContext.shared.current {
                    await account.refreshSublists()
                }
                ToastCenter.shared.show(isSubscribed ? String(localized: "已收藏专辑") : String(localized: "已取消收藏"))
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }
}
