import SwiftUI
import Combine

/// Phase 3 (0.2.0): the title / artist / actions row — moved out of
/// `NowPlayingView.swift` (`trackMetaView` became `NowPlayingTrackMetaView`).
struct NowPlayingTrackMetaView: View {
    var width: CGFloat? = nil
    var onOpenDestination: (Destination) -> Void
    var onOpenSoundEffects: () -> Void
    var onOpenSourcePicker: () -> Void
    var onOpenRecognition: () -> Void
    var onOpenSongWiki: (Track) -> Void

    @EnvironmentObject private var player: PlayerService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.control) {
            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                HStack(spacing: Theme.Spacing.small) {
                    Text(player.currentTrack?.name ?? "")
                        .font(Theme.Typography.playerTitle)
                        .tracking(-0.3)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    NowPlayingQualityBadge()
                }
                if let track = player.currentTrack {
                    NowPlayingTrackDestinationLinks(
                        track: track,
                        font: Theme.Typography.playerArtist,
                        color: Theme.OnDark.tertiary,
                        onOpenDestination: onOpenDestination
                    )
                }
            }
            .id(player.currentTrack?.id)
            .transition(.opacity)
            .animation(reduceMotion ? nil : AppAnimation.quick, value: player.currentTrack?.id)
            .frame(maxWidth: .infinity, alignment: .leading)

            #if os(iOS)
            if let track = player.currentTrack {
                HStack(spacing: Theme.Spacing.small) {
                    TrackFavoriteButton(track: track)
                    TrackMoreMenu(track: track, onOpenSoundEffects: onOpenSoundEffects,
                                  onOpenSourcePicker: onOpenSourcePicker,
                                  onOpenRecognition: onOpenRecognition,
                                  onOpenSongWiki: onOpenSongWiki)
                }
            }
            #endif
        }
        .frame(width: width ?? 400, alignment: .leading)
    }
}

struct NowPlayingQualityBadge: View {
    @EnvironmentObject private var player: PlayerService

    var body: some View {
        if let level = player.servedQuality, let quality = AudioQuality(rawValue: level) {
            QualityTag(text: quality.badge)
        } else if player.unblockSource != nil {
            QualityTag(text: String(localized: "音源"))
        }
    }
}

struct TrackFavoriteButton: View {
    let track: Track

    @EnvironmentObject private var account: AccountStore

    var body: some View {
        let liked = account.isLiked(track.id)
        return Button {
            Task { await account.toggleLike(trackID: track.id) }
        } label: {
            PlayerRoundButtonLabel(
                systemImage: liked ? "heart.fill" : "heart",
                foreground: liked ? Theme.accentText : nil)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(liked ? "取消收藏" : "收藏")
        .accessibilityIdentifier("immersiveFavoriteButton")
    }
}

/// 苹果模式的收藏星：与 TrackFavoriteButton 同一个收藏状态
/// （AccountStore.isLiked / toggleLike），只是画成无底圆的白星
/// （plain action slot），而不是红心圆钮。
struct TrackFavoriteStar: View {
    let track: Track

    @EnvironmentObject private var account: AccountStore

    var body: some View {
        let liked = account.isLiked(track.id)
        return Button {
            Task { await account.toggleLike(trackID: track.id) }
        } label: {
            PlayerPlainActionLabel(systemImage: liked ? "star.fill" : "star")
        }
        .buttonStyle(.plain)
        .accessibilityLabel(liked ? "取消收藏" : "收藏")
        .accessibilityIdentifier("appleFavoriteStar")
    }
}

struct TrackMoreMenu: View {
    let track: Track
    let onOpenSoundEffects: () -> Void
    let onOpenSourcePicker: () -> Void
    let onOpenRecognition: () -> Void
    let onOpenSongWiki: (Track) -> Void
    /// 苹果模式：… 不带圆底，直接画在封面上（参考图的样子）。
    var plainLabel: Bool = false

    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var settings: SettingsManager
    @State private var showAddToPlaylist = false
    @State private var showPoster = false
    @State private var commentsTrack: Track?
    #if os(iOS)
    @State private var ringtoneTrack: Track?
    #endif

    var body: some View {
        Menu {
            TrackDownloadActions(track: track, showsIcons: true)
            TrackBlacklistMenu(track: track, showsIcons: true)
            SongCommentsMenuButton(track: track, showsIcons: true) {
                commentsTrack = track
            }
            Divider()
            Button {
                player.addToPlayNext(track)
            } label: {
                Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
            }

            #if os(iOS)
            ManualMixMenuButton(player: player)

            Button {
                ringtoneTrack = track
            } label: {
                Label("截取铃声…", systemImage: "bell.fill")
            }
            #endif

            Button {
                showAddToPlaylist = true
            } label: {
                Label("加入歌单…", systemImage: "music.note.list")
            }

            Menu {
                ForEach(1...5, id: \.self) { star in
                    Button {
                        TrackRatingStore.shared.setRating(star, for: track)
                    } label: {
                        Label(String(repeating: "★", count: star),
                              systemImage: TrackRatingStore.shared.rating(for: track) == star
                                  ? "checkmark" : "star")
                    }
                }
                if TrackRatingStore.shared.rating(for: track) > 0 {
                    Divider()
                    Button(role: .destructive) {
                        TrackRatingStore.shared.setRating(0, for: track)
                    } label: {
                        Label("清除评分", systemImage: "star.slash")
                    }
                }
            } label: {
                Label(TrackRatingStore.shared.rating(for: track) > 0
                      ? "评分 \(TrackRatingStore.shared.rating(for: track)) 星"
                      : "五星评分",
                      systemImage: "star")
            }

            if player.lyrics?.isEmpty == false {
                Button {
                    showPoster = true
                } label: {
                    Label("歌词海报…", systemImage: "photo.artframe")
                }
            }

            Divider()

            #if os(iOS)
            SleepTimerMenu(player: player)

            Divider()
            #endif

            Button {
                onOpenSoundEffects()
            } label: {
                Label("音效", systemImage: "waveform")
            }

            PlaybackPlatformMenuContent(track: track)
            Button {
                onOpenSourcePicker()
            } label: {
                Label("音源优选", systemImage: "arrow.up.arrow.down")
            }

            Button {
                onOpenRecognition()
            } label: {
                Label("听歌识曲", systemImage: "waveform.badge.magnifyingglass")
            }

            if track.isNetEaseResolvable {
                Button {
                    onOpenSongWiki(track)
                } label: {
                    Label("歌曲百科", systemImage: "book")
                }
            }

            #if os(iOS)
            ListenTogetherMenuButton()
            #endif

            Menu {
                Picker("模式", selection: $settings.visualizerMode) {
                    ForEach(VisualizerMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                Toggle("显示可视化", isOn: $settings.visualizerEnabled)
            } label: {
                Label("可视化", systemImage: "waveform.circle")
            }

            Divider()

            if track.id > 0 {
                Button {
                    Platform.copyToPasteboard(
                        string: Upstream.songPageURL(id: track.id)?.absoluteString ?? ""
                    )
                    ToastCenter.shared.show(String(localized: "链接已复制"))
                } label: {
                    Label("复制链接", systemImage: "link")
                }
            }
        } label: {
            if plainLabel {
                PlayerPlainActionLabel(systemImage: "ellipsis")
            } else {
                PlayerRoundButtonLabel(systemImage: "ellipsis")
            }
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("更多操作")
        .accessibilityIdentifier("immersiveMoreMenu")
        .sheet(isPresented: $showAddToPlaylist) {
            AddToPlaylistSheet(track: track)
        }
        .sheet(item: $commentsTrack) { track in
            SongCommentsView(track: track)
        }
        .sheet(isPresented: $showPoster) {
            if let lyrics = player.lyrics, !lyrics.lines.isEmpty {
                LyricsPosterSheet(
                    track: track,
                    allLines: lyrics.lines,
                    centerIndex: lyrics.activeIndex(at: player.progress) ?? 0)
            }
        }
        #if os(iOS)
        .sheet(item: $ringtoneTrack) { track in
            RingtoneTrimView(track: track)
        }
        #endif
    }
}

#if os(iOS)
struct CompactTrackHeader: View {
    @EnvironmentObject private var player: PlayerService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let showsExpandedArtwork: Bool
    let onOpenDestination: (Destination) -> Void
    var onTapArtwork: (() -> Void)? = nil
    var onExpandLyrics: (() -> Void)? = nil
    let onOpenSoundEffects: () -> Void
    let onOpenSourcePicker: () -> Void
    let onOpenRecognition: () -> Void
    let onOpenSongWiki: (Track) -> Void

    var body: some View {
        HStack(spacing: ImmersiveArtworkTransition.compactHeaderSpacing) {
            Color.clear
                .frame(
                    width: ImmersiveArtworkTransition.compactArtworkDimension,
                    height: ImmersiveArtworkTransition.compactArtworkDimension
                )
                .anchorPreference(
                    key: ImmersiveArtworkFramePreferenceKey.self,
                    value: .bounds
                ) { [.compact: $0] }
                .contentShape(Rectangle())
                .onTapGesture { onTapArtwork?() }

            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                HStack(spacing: Theme.Spacing.small) {
                    Text(player.currentTrack?.name ?? "")
                        .font(Theme.Typography.playerTitle)
                        .tracking(-0.3)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    NowPlayingQualityBadge()
                }
                if let track = player.currentTrack {
                    NowPlayingTrackDestinationLinks(
                        track: track,
                        font: Theme.Typography.playerArtist,
                        color: Theme.OnDark.tertiary,
                        onOpenDestination: onOpenDestination
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .offset(
                x: showsExpandedArtwork
                    ? ImmersiveArtworkTransition.expandedMetadataOffset
                    : 0
            )
            .id(player.currentTrack?.id)
            .transition(.opacity)
            .animation(reduceMotion ? nil : AppAnimation.quick, value: player.currentTrack?.id)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("immersiveTrackMetadata")

            if let track = player.currentTrack {
                HStack(spacing: Theme.Spacing.small) {
                    TrackFavoriteButton(track: track)

                    if let onExpandLyrics {
                        Button(action: onExpandLyrics) {
                            PlayerRoundButtonLabel(
                                systemImage: "arrow.up.left.and.arrow.down.right")
                        }
                        .buttonStyle(.pressable)
                        .accessibilityLabel("全屏歌词")
                    }

                    TrackMoreMenu(track: track, onOpenSoundEffects: onOpenSoundEffects,
                                  onOpenSourcePicker: onOpenSourcePicker,
                                  onOpenRecognition: onOpenRecognition,
                                  onOpenSongWiki: onOpenSongWiki)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

struct MinimalTrackInfoRow: View {
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onOpenAddToPlaylist: () -> Void
    let onOpenComments: (Track) -> Void
    @State private var airPlayRequest = 0
    #if os(iOS)
    @State private var ringtoneTrack: Track?
    #endif
    let onOpenDestination: (Destination) -> Void
    let onOpenSoundEffects: () -> Void
    var onExpandLyrics: (() -> Void)? = nil
    /// Leaves the lyrics page; shown in the actions row while the
    /// lyrics are up, since a blank tap now toggles the controls.
    var onToggleLyrics: (() -> Void)? = nil
    var metadataOnly = false
    var actionsOnly = false

    var body: some View {
        Group {
            if metadataOnly {
                metadata(alignment: .center, textAlignment: .center)
                    .padding(.horizontal, Theme.Spacing.group)
            } else if actionsOnly {
                if let track = player.currentTrack {
                    HStack {
                        favoriteButton(for: track)
                        Spacer()
                        if onToggleLyrics != nil {
                            lyricsButton()
                        }
                        if onExpandLyrics != nil {
                            expandButton()
                        }
                        moreMenu(for: track)
                    }
                }
            } else {
                HStack(spacing: Theme.Spacing.small) {
                    metadata(alignment: .leading, textAlignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let track = player.currentTrack {
                        favoriteButton(for: track)
                        if onExpandLyrics != nil {
                            expandButton()
                        }
                        moreMenu(for: track)
                    }
                }
            }
        }
        #if os(iOS)
        .sheet(item: $ringtoneTrack) { track in
            RingtoneTrimView(track: track)
        }
        #endif
    }

    private func metadata(
        alignment: HorizontalAlignment,
        textAlignment: TextAlignment
    ) -> some View {
        VStack(alignment: alignment, spacing: Theme.Spacing.micro) {
            HStack(spacing: Theme.Spacing.small) {
                Text(player.currentTrack?.name ?? "")
                    .font(Theme.Typography.playerTitle)
                    .tracking(-0.3)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                NowPlayingQualityBadge()
            }
            if let track = player.currentTrack {
                NowPlayingTrackDestinationLinks(
                    track: track,
                    font: Theme.Typography.playerArtist,
                    color: Theme.OnDark.tertiary,
                    onOpenDestination: onOpenDestination
                )
            }
        }
        .id(player.currentTrack?.id)
        .transition(.opacity)
        .animation(reduceMotion ? nil : AppAnimation.quick, value: player.currentTrack?.id)
        .multilineTextAlignment(textAlignment)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("immersiveTrackMetadata")
    }

    private func lyricsButton() -> some View {
        Button(action: { onToggleLyrics?() }) {
            PlayerPlainActionLabel(systemImage: "quote.bubble")
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("关闭歌词")
    }

    private func expandButton() -> some View {
        Button(action: { onExpandLyrics?() }) {
            PlayerPlainActionLabel(systemImage: "arrow.up.left.and.arrow.down.right")
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("全屏歌词")
    }

    private func favoriteButton(for track: Track) -> some View {
        let liked = account.isLiked(track.id)
        return Button {
            Task { await account.toggleLike(trackID: track.id) }
        } label: {
            PlayerPlainActionLabel(systemImage: liked ? "heart.fill" : "heart",
                                   foreground: liked ? Theme.accentText : nil)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(liked ? "取消收藏" : "收藏")
        .accessibilityIdentifier("immersiveFavoriteButton")
    }

    private func moreMenu(for track: Track) -> some View {
        Menu {
            TrackDownloadActions(track: track, showsIcons: true)
            TrackBlacklistMenu(track: track, showsIcons: true)
            SongCommentsMenuButton(track: track, showsIcons: true) {
                onOpenComments(track)
            }
            Divider()
            Button {
                airPlayRequest += 1
            } label: {
                Label("AirPlay", systemImage: "airplayaudio")
            }

            Button {
                player.addToPlayNext(track)
            } label: {
                Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
            }

            #if os(iOS)
            ManualMixMenuButton(player: player)

            Button {
                ringtoneTrack = track
            } label: {
                Label("截取铃声…", systemImage: "bell.fill")
            }
            #endif

            Button {
                onOpenAddToPlaylist()
            } label: {
                Label("加入歌单…", systemImage: "music.note.list")
            }

            Divider()

            #if os(iOS)
            SleepTimerMenu(player: player)

            Divider()
            #endif

            Button {
                onOpenSoundEffects()
            } label: {
                Label("音效", systemImage: "waveform")
            }

            ListenTogetherMenuButton()

            Menu {
                Picker("模式", selection: $settings.visualizerMode) {
                    ForEach(VisualizerMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                Toggle("显示可视化", isOn: $settings.visualizerEnabled)
            } label: {
                Label("可视化", systemImage: "waveform.circle")
            }

            Divider()

            if track.id > 0 {
                Button {
                    Platform.copyToPasteboard(
                        string: Upstream.songPageURL(id: track.id)?.absoluteString ?? ""
                    )
                    ToastCenter.shared.show(String(localized: "链接已复制"))
                } label: {
                    Label("复制链接", systemImage: "link")
                }
            }
        } label: {
            PlayerPlainActionLabel(systemImage: "ellipsis")
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("更多操作")
        .accessibilityIdentifier("immersiveMoreMenu")
        .background {
            RoutePickerButton(
                diameter: 1, glyphSize: 1, request: airPlayRequest,
                tint: .clear, background: .clear
            )
            .opacity(0.01)
        }
    }
}
#endif


#if os(iOS)
/// Manual mix: blend into the next song now, AutoMix switch or not.
/// Shared by the player's two more-menus so the feedback wording
/// cannot drift between modes.
struct ManualMixMenuButton: View {
    let player: PlayerService

    var body: some View {
        Button {
            switch player.manualMixToNext() {
            case .started:
                ToastCenter.shared.show(String(localized: "正在混音到下一首"))
            case .preparing:
                ToastCenter.shared.show(String(localized: "下一首准备好就混音过去"))
            case .unavailable:
                ToastCenter.shared.show(String(localized: "现在无法混音转场"))
            }
        } label: {
            Label("立即混音到下一首", systemImage: "waveform.path.ecg")
        }
        .accessibilityIdentifier("manualMixToNext")
    }
}
#endif
