import SwiftUI
import Combine

enum NowPlayingPage: String, CaseIterable {
    case artwork
    case lyrics
    case queue
}

#if os(iOS)
struct NowPlayingPageSelector: View {
    @Binding var page: NowPlayingPage
    @ObservedObject private var floatingLyrics = FloatingLyricsController.shared
    @EnvironmentObject private var player: PlayerService

    var body: some View {
        HStack {
            pageButton(
                page: .lyrics,
                systemImage: "quote.bubble",
                accessibilityLabel: "歌词"
            )

            Spacer()

            Button {
                FloatingLyricsController.shared.toggle()
            } label: {
                PlayerRoundButtonLabel(
                    systemImage: floatingLyrics.isActive ? "pip.fill" : "pip",
                    isSelected: floatingLyrics.isActive)
            }
            .buttonStyle(.pressable)
            .disabled(player.currentTrack == nil)
            .accessibilityLabel(floatingLyrics.isActive ? "关闭悬浮窗歌词" : "悬浮窗歌词")
            .accessibilityAddTraits(floatingLyrics.isActive ? .isSelected : [])

            Spacer()

            pageButton(
                page: .queue,
                systemImage: "list.bullet",
                accessibilityLabel: "播放队列"
            )
        }
        .padding(.horizontal, Theme.Layout.Player.horizontalInset)
        .frame(height: 50)
    }

    private func pageButton(
        page destination: NowPlayingPage,
        systemImage: String,
        accessibilityLabel: String
    ) -> some View {
        let isSelected = page == destination

        return Button {
            page = isSelected ? .artwork : destination
        } label: {
            PlayerRoundButtonLabel(systemImage: systemImage, isSelected: isSelected)
                .symbolVariant(isSelected ? .fill : .none)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct NowPlayingLyricsUtilityControls: View {
    let hasTranslations: Bool
    let hasRomanizations: Bool

    @EnvironmentObject private var settings: SettingsManager
    @EnvironmentObject private var player: PlayerService
    @State private var shareTarget: ShareTarget?

    private struct ShareTarget: Identifiable {
        let track: Track
        let line: LyricLine
        let artwork: PlatformImage?
        var id: String { "\(track.id)-\(line.id)-\(line.time)" }
    }

    private var activeLineNow: LyricLine? {
        guard let lyrics = player.lyrics, !lyrics.lines.isEmpty else { return nil }
        if let index = PlayerService.shared.lyricsCursor.activeIndex,
           lyrics.lines.indices.contains(index) {
            return lyrics.lines[index]
        }
        if let index = lyrics.activeIndex(at: player.lyricPlaybackTime) {
            return lyrics.lines[index]
        }
        return lyrics.lines.first
    }

    var body: some View {
        HStack(spacing: 8) {
            if hasTranslations || hasRomanizations {
                if hasTranslations {
                    utilityButton(
                        title: "翻译",
                        isActive: settings.showLyricsTranslation
                    ) {
                        settings.showLyricsTranslation.toggle()
                    }
                }
                if hasRomanizations {
                    utilityButton(
                        title: "读音",
                        isActive: settings.lyricsAnnotation != .off
                    ) {
                        settings.lyricsAnnotation =
                            settings.lyricsAnnotation == .off ? .romaji : .off
                    }
                }
            }

            Spacer()

            if let track = player.currentTrack {
                Button {
                    if let line = activeLineNow {
                        let artwork = LyricShareSheet.cachedArtwork(for: track)
                        LyricShareCardCache.shared.warm(track: track, line: line, artwork: artwork)
                        shareTarget = ShareTarget(track: track, line: line, artwork: artwork)
                    } else {
                        ToastCenter.shared.show("当前没有歌词行")
                    }
                } label: {
                    Label("分享歌词", systemImage: "square.and.arrow.up")
                        .font(Theme.Typography.badge.weight(.semibold))
                        .foregroundStyle(Theme.OnDark.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(Theme.Surface.onDarkGlassFill)
                                .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        )
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("分享当前歌词")
            }
        }
        .frame(height: 62, alignment: .top)
        .onAppear { warmShareCard() }
        .sheet(item: $shareTarget) { target in
            LyricShareSheet(track: target.track, line: target.line, initialArtwork: target.artwork)
        }
    }

    private func warmShareCard() {
        guard let track = player.currentTrack, let line = activeLineNow else { return }
        LyricShareCardCache.shared.warm(
            track: track, line: line,
            artwork: LyricShareSheet.cachedArtwork(for: track)
        )
    }

    private func utilityButton(
        title: LocalizedStringKey,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.Typography.badge.weight(.semibold))
                .foregroundStyle(isActive ? Theme.OnDarkSelection.foreground : Theme.OnDark.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(isActive ? AnyShapeStyle(Theme.OnDarkSelection.fill)
                                       : AnyShapeStyle(Theme.Surface.onDarkGlassFill))
                        .overlay(Capsule().strokeBorder(
                            isActive ? AnyShapeStyle(Color.clear)
                                     : AnyShapeStyle(Theme.Surface.glassRim), lineWidth: 0.5))
                )
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
#endif
