import SwiftUI
import Combine

/// The embedded in-player queue. Its rows are the shared
/// `QueueRow` (onDark style) — the same row the queue sheet and
/// the mac panel use, so metrics, count and empty state match.
#if os(iOS)
struct CompactQueueContent: View {
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            HStack(spacing: Theme.Spacing.small) {
                modeButton(
                    icon: "arrow.right",
                    label: "顺序播放",
                    isActive: !player.shuffleEnabled && player.repeatMode == .off,
                    action: enableSequentialPlayback
                )
                modeButton(
                    icon: "shuffle",
                    label: shuffleModeLabel,
                    isActive: player.shuffleEnabled,
                    action: player.toggleShuffle
                )
                modeButton(
                    icon: "repeat",
                    label: "列表循环",
                    isActive: player.repeatMode == .all
                ) {
                    player.repeatMode = player.repeatMode == .all ? .off : .all
                }
                modeButton(
                    icon: "repeat.1",
                    label: "单曲循环",
                    isActive: player.repeatMode == .one
                ) {
                    player.repeatMode = player.repeatMode == .one ? .off : .one
                }
            }

            // AutoMix and similar-autoplay: the two tail behaviours the
            // player runs but the queue page never showed. AutoMix is the
            // master switch (same as Settings); similar-autoplay extends
            // a natural tail with similar songs, and does nothing in FM
            // or 心动模式, so it is greyed there.
            HStack(spacing: Theme.Spacing.small) {
                Toggle("AutoMix", isOn: $settings.automixEnabled)
                    .toggleStyle(.switch)
                    .tint(Theme.accentText)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.OnDark.secondary)
                Spacer()
                Toggle("自动续播", isOn: $settings.similarAutoplay)
                    .toggleStyle(.switch)
                    .tint(Theme.accentText)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.OnDark.secondary)
                    .disabled(player.isFMMode || player.currentContext?.kind == .heartbeat)
            }

            // 喜爱漫游：从喜欢的歌 + 最近播放里漫游（和喜欢页的漫游
            // 按钮同一个入口）。漫游进行中时这里显示“漫游中”，点它
            // 退出漫游回到普通队列。
            HStack(spacing: Theme.Spacing.small) {
                Button {
                    if player.isLikedRoam {
                        player.stopLikedRoam()
                    } else {
                        startLikedRoam()
                    }
                } label: {
                    Label(
                        player.isLikedRoam ? "漫游中 · 点按退出" : "喜爱漫游",
                        systemImage: player.isLikedRoam ? "heart.fill" : "heart"
                    )
                    .font(Theme.Typography.caption)
                    .foregroundStyle(player.isLikedRoam
                        ? Theme.OnDarkSelection.foreground
                        : Theme.OnDark.secondary)
                    .padding(.horizontal, Theme.Spacing.small)
                    .padding(.vertical, Theme.Spacing.tight)
                    .background(
                        player.isLikedRoam
                            ? AnyShapeStyle(Theme.OnDarkSelection.fill)
                            : AnyShapeStyle(Theme.Surface.onDarkGlassFill),
                        in: Capsule()
                    )
                    .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(player.isLikedRoam ? "退出喜爱漫游" : "开始喜爱漫游")
                Spacer()
                // Smart shuffle: plain shuffle stays plain while this
                // is off; on, one similar song is inserted after
                // every few queue songs. It only acts while shuffle
                // is on, and stands down in FM / 心动模式 / 喜爱漫游,
                // so it greys out there like 自动续播 does.
                Toggle("智能随机", isOn: $settings.smartShuffleEnabled)
                    .toggleStyle(.switch)
                    .tint(Theme.accentText)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.OnDark.secondary)
                    .disabled(player.isFMMode || player.isLikedRoam
                              || player.currentContext?.kind == .heartbeat)
            }

            HStack(alignment: .firstTextBaseline) {
                Text("继续播放")
                    .font(Theme.Typography.sectionTitle)
                    .tracking(-0.4)
                    .foregroundStyle(.white)
                // Where this queue came from (playlist / 心动模式 /
                // 私人漫游 / 喜爱漫游), so the listener can tell at a
                // glance what is playing — the player never said.
                if let contextName = queueContextName {
                    Text(contextName)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.OnDark.tertiary)
                        .lineLimit(1)
                }
                Spacer()
                Text(QueueCount.text(upcoming: player.upcomingTracks.count,
                                     hasCurrent: player.currentTrack != nil,
                                     includesCurrent: false))
                    .font(Theme.Typography.caption.monospacedDigit())
                    .foregroundStyle(Theme.OnDark.secondary)
                    .padding(.horizontal, Theme.Spacing.small)
                    .padding(.vertical, Theme.Spacing.micro)
                    .background(Theme.Surface.onDarkGlassFill, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            }

            if player.upcomingTracks.isEmpty {
                VStack(spacing: Theme.Spacing.small) {
                    PlaybackHandoffList()
                    QueueEmptyState(title: "暂无待播歌曲")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: Theme.Spacing.micro) {
                        PlaybackHandoffList()
                            .padding(.bottom, Theme.Spacing.tight)
                        ForEach(
                            Array(player.upcomingTracks.enumerated()),
                            id: \.offset
                        ) { index, track in
                            QueueRow(track: track, isCurrent: false, upcomingIndex: index, style: .onDark)
                        }
                    }
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: 0.85),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
        }
        .padding(.top, Theme.Spacing.small)
    }

    private func modeButton(
        icon: String,
        label: LocalizedStringKey,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            // 模式按钮：title3 半粗，选中走共享的暗底选中令牌
            // （白胶囊 + 近黑字形），未选是 resting fill。四枚按钮
            // 仍是 HAo 的顺序/随机/列表循环/单曲循环——自动播放/
            // AutoMix 按钮没有对应功能，不加。
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(isActive ? Theme.OnDarkSelection.foreground : Theme.OnDark.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(
                    isActive ? AnyShapeStyle(Theme.OnDarkSelection.fill)
                             : AnyShapeStyle(Theme.Surface.onDarkGlassFill),
                    in: Capsule()
                )
                .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(isActive ? Theme.Shadow.cover : Theme.Shadow.text)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    /// The shuffle button's spoken name: plain shuffle and smart
    /// shuffle are the same button, so the label says which one a
    /// press would turn off.
    private var shuffleModeLabel: LocalizedStringKey {
        if !player.shuffleEnabled { return "随机播放" }
        return settings.smartShuffleEnabled ? "智能随机播放" : "关闭随机播放"
    }

    /// Where the current queue came from, for the header: the playlist
    /// name, or the running mode (心动模式 / 私人漫游 / 喜爱漫游).
    /// Nil for an ad-hoc queue with no context.
    private var queueContextName: String? {
        if player.isFMMode { return "私人漫游" }
        if player.isLikedRoam { return "喜爱漫游" }
        return player.currentContext?.name
    }

    private func enableSequentialPlayback() {
        if player.shuffleEnabled {
            player.toggleShuffle()
        }
        player.repeatMode = .off
    }

    /// Starts a liked-roam from the liked playlist (same source as the
    /// liked page's roam button). The seed is the liked list; the player
    /// mixes in recent plays when the roam starts.
    private func startLikedRoam() {
        guard let liked = AccountStore.shared.likedSongsPlaylist else {
            ToastCenter.shared.show(String(localized: "先收藏一些喜欢的歌曲吧"))
            return
        }
        Task {
            do {
                let tracks: [Track]
                if liked.id < 0 {
                    tracks = try await PlatformMusicAPI.shared.playlistDetail(id: liked.id).playlist.tracks
                } else {
                    tracks = try await MusicAPI.playlistDetail(id: liked.id).playlist.tracks
                }
                guard !tracks.isEmpty else {
                    ToastCenter.shared.show(String(localized: "先收藏一些喜欢的歌曲吧"))
                    return
                }
                player.startLikedRoam(tracks: tracks)
                ToastCenter.shared.show(String(localized: "已开启漫游播放"))
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }
}

#endif
