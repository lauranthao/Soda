// Qishui home: listening modes + charts + radios. No PanelResource (plain
// @State + Task), no ListeningModeGrid/Tile/Icons (simple tiles with SF
// Symbols), no pending-scene tracking in PlayerService (local selected
// state only).
import SwiftUI

struct QishuiHomeView: View {
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var player: PlayerService
    @Environment(\.openDestination) private var openDestination
    @Environment(\.presentSettingsSheet) private var presentSettingsSheet
    @StateObject private var charts = HomeViewModel.qishui
    @StateObject private var discovery = HomeDiscoveryModel.shared
    @State private var scenes: [QishuiListeningScene] = []
    @State private var scenesFailed = false
    @State private var selectedMode: String?
    @State private var showingLogin = false
    @ObservedObject private var mode = AggregateMode.shared

    /// Scroll position for the root ScrollView (pop-back jump): this
    /// page never had the `.scrollPosition` anchor the other home pages
    /// got in build 6, and it pushes playlist / toplist details through
    /// HomeToplistsSection + HomeDiscoverySections, so it would jump
    /// the same way. Same ScrollOffsetKeeper as the other pages.
    @StateObject private var offsetKeeper = ScrollOffsetKeeper()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                // Big greeting title + avatar, like home on every other
                // platform: the small nav "推荐" is gone on iOS (same
                // reason as HomeView — it duplicated the big title).
                HomeGreetingHeader(
                    greeting: HomeGreeting.text(),
                    avatarURL: account.profile?.avatarUrl.flatMap { URL(string: $0) },
                    onPersonalTap: {
                        if account.isLoggedIn {
                            presentSettingsSheet()
                        } else {
                            showingLogin = true
                        }
                    }
                )
                .padding(.horizontal, Theme.Layout.contentInset)

                if mode.providers.count > 1 {
                    AggregateModePicker(label: "首页", isAggregate: $mode.isAggregateHome)
                }

                listeningModes

                if !charts.toplists.isEmpty {
                    HomeToplistsSection(model: charts)
                }

                HomeDiscoverySections(model: discovery, provider: .qishui, isLoggedIn: account.isLoggedIn,
                                      onLogin: { showingLogin = true },
                                      playPlaylist: { playPlaylist($0) })
                PlayerClearanceSpacer()
            }
            .padding(.top, Theme.Layout.pageTopPadding)
            .padding(.bottom, Theme.Layout.pageBottomPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .scrollOffsetKeeping(keeper: offsetKeeper)
        }
        // No system title on iOS: the 34pt greeting above is the page
        // title (same as home). macOS keeps the title: the desktop band
        // reads it from the window title.
        #if os(macOS)
        .navigationTitle("推荐")
        #endif
        .task(id: account.sessionRevision) {
            await charts.load(loggedIn: account.isLoggedIn)
            await discovery.load(loggedIn: account.isLoggedIn)
            await loadScenes()
        }
        .sheet(isPresented: $showingLogin) {
            UnifiedLoginSheet(initialProvider: .qishui)
        }
    }

    /// Listening modes are personal feeds; the server rejects them without a session.
    private var listeningModes: some View {
        VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
            SectionHeader(title: "听歌模式", largeTitle: true)
                .padding(.horizontal, Theme.Layout.contentInset)
            if !account.isLoggedIn {
                HomeLoginPrompt(title: "听歌模式",
                                message: "登录后使用",
                                onLogin: { showingLogin = true })
            } else if scenesFailed {
                ShelfErrorRow(message: String(localized: "网络连接失败")) { Task { await loadScenes() } }
            } else {
                sceneGrid
            }
        }
    }

    private var sceneGrid: some View {
        let items = scenes.isEmpty ? QishuiListeningScene.preferences : scenes
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.component) {
                ForEach(items) { scene in
                    Button {
                        selectedMode = scene.mode
                        player.playQishuiScene(scene)
                    } label: {
                        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                            Image(systemName: icon(for: scene.mode))
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(selectedMode == scene.mode ? .white : Theme.accentText)
                                .frame(width: 34, height: 34)
                                .background(
                                    selectedMode == scene.mode
                                        ? AnyShapeStyle(Theme.accentGradient)
                                        : AnyShapeStyle(Theme.Surface.wash),
                                    in: Circle())
                                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                                .themeShadow(selectedMode == scene.mode
                                             ? Theme.Shadow.accent : Theme.Shadow.cover)
                            Text(scene.title)
                                .font(Theme.Typography.secondary.weight(.semibold))
                                .tracking(-0.2)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        // The tile is 120x88 including its padding
                        // (Theme.Layout.sceneTileWidth/Height): frame
                        // the content inside the padding, not outside
                        // it — framing 120x88 first and padding after
                        // rendered a 144x112 tile.
                        .frame(width: Theme.Layout.sceneTileWidth - Theme.Spacing.control * 2,
                               height: Theme.Layout.sceneTileHeight - Theme.Spacing.control * 2,
                               alignment: .leading)
                        .padding(Theme.Spacing.control)
                        .background(
                            selectedMode == scene.mode
                                ? AnyShapeStyle(Theme.accent.opacity(0.10))
                                : AnyShapeStyle(Theme.Surface.cardFill),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                            .strokeBorder(selectedMode == scene.mode
                                          ? AnyShapeStyle(Theme.accent.opacity(0.55))
                                          : AnyShapeStyle(Theme.Surface.glassRim),
                                          lineWidth: selectedMode == scene.mode ? 1 : 0.5))
                        .themeShadow(Theme.Shadow.cover)
                        .animation(AppAnimation.fade, value: selectedMode)
                    }
                    .buttonStyle(.pressable)
                }
            }
            .padding(.horizontal, Theme.Layout.contentInset)
        }
        .compatScrollClipDisabled()
        .shelfEdgeClip()
    }

    private func icon(for mode: String) -> String {
        switch mode {
        case "familiar": return "heart.fill"
        case "fresh": return "sparkles"
        default: return "waveform"
        }
    }

    private func loadScenes() async {
        guard account.isLoggedIn else { return }
        do {
            scenes = try await QishuiMusicAPI.shared.listeningScenes()
            scenesFailed = false
        } catch {
            scenesFailed = true
        }
    }

    private func playPlaylist(_ id: Int) {
        Task {
            guard let detail = try? await PlatformMusicAPI.shared.playlistDetail(id: id) else { return }
            let tracks = detail.playlist.tracks
            guard !tracks.isEmpty else { return }
            player.play(tracks: tracks, source: .playlist(id),
                        context: .playlist(id: id, name: detail.playlist.name))
        }
    }
}
