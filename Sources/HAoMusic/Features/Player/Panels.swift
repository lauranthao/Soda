import SwiftUI

// MARK: - Lyrics panel

struct LyricsPanel: View {
    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var lyricsCursor = PlayerService.shared.lyricsCursor
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @ObservedObject private var blurGate = LyricBlurGate.shared

    @State private var activeIndex: Int?
    @State private var isUserScrolling = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Theme.Surface.hairline.frame(height: 0.5)
            content
        }
        .frame(width: 320)
        .frame(maxHeight: .infinity)
        .compatGlass(interactive: true, in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
        .themeShadow(Theme.Shadow.floating)
    }

    private var header: some View {
        HStack {
            Text("歌词")
                .font(Theme.Typography.cardTitle)
                .tracking(-0.3)
            Spacer()
            Button {
                player.activePanel = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Theme.Surface.controlFill, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            }
            .buttonStyle(.pressable)
            .frame(width: 44, height: 44)
        }
        .padding(.horizontal, Theme.Spacing.component)
        .padding(.vertical, Theme.Spacing.control)
    }

    @ViewBuilder
    private var content: some View {
        if let lyrics = player.lyrics, !lyrics.isEmpty {
            ScrollViewReader { proxy in
                // One inset rule for every lyrics list: half the viewport
                // above and below the lines, so the active line can sit
                // mid-viewport at any window size.
                GeometryReader { geo in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            Color.clear.frame(height: geo.size.height / 2)
                            ForEach(lyrics.lines) { line in
                                Group {
                                    if let interlude = lyrics.interludeBefore(lineAt: line.id) {
                                        LyricInterludeRow(interlude: interlude)
                                    }
                                    lyricLine(line, isActive: line.id == activeIndex,
                                              distance: activeIndex.map { line.id - $0 })
                                }
                                .id(line.id)
                            }
                            Color.clear.frame(height: geo.size.height / 2)
                        }
                        .padding(.horizontal, Theme.Spacing.section)
                    }
                }
                .onChange(of: lyricsCursor.activeIndex) { index in
                    guard index != activeIndex else { return }
                    activeIndex = index
                    guard !isUserScrolling, let index else { return }
                    withAnimation(AppAnimation.spring) {
                        proxy.scrollTo(index, anchor: .center)
                    }
                }
                .onAppear {
                    adoptCursor(proxy: proxy)
                }
                .onChange(of: player.currentTrack?.id) { _ in
                    activeIndex = nil
                    proxy.scrollTo(0, anchor: .top)
                }
                .lyricsScrollTracking(isUserScrolling: $isUserScrolling) {
                    guard let activeIndex else { return }
                    withAnimation(reduceMotion ? nil : AppAnimation.spring) {
                        proxy.scrollTo(activeIndex, anchor: .center)
                    }
                }
            }
        } else if player.lyrics?.isInstrumental == true {
            EmptyStateView(icon: "music.quarternote.3", title: "纯音乐", subtitle: "请欣赏")
        } else if player.lyrics == nil, player.hasCurrentTrack {
            VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                SkeletonView().frame(height: 20)
                SkeletonView().frame(width: 220, height: 20)
                SkeletonView().frame(width: 160, height: 20)
                Text("歌词加载中…")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.section)
        } else {
            // No lyrics matched this song: show nothing.
            EmptyView()
        }
    }


    /// Jump straight to the line the song is on. Used when the view appears,
    /// where waiting for the next line change would leave the lyrics parked at
    /// the top. Scrolling is deferred a turn: the list has not laid out yet
    /// while `onAppear` runs, and `scrollTo` on an unlaid list does nothing.
    private func adoptCursor(proxy: ScrollViewProxy) {
        let index = lyricsCursor.activeIndex
        activeIndex = index
        guard let index else { return }
        DispatchQueue.main.async {
            proxy.scrollTo(index, anchor: .center)
        }
    }

    private func lyricLine(_ line: LyricLine, isActive: Bool, distance: Int?) -> some View {
        let visualDistance = LyricRowTreatment.clampedDistance(distance)
        let rowBlur = LyricRowTreatment.blur(
            distance: visualDistance, isBrowsing: isUserScrolling, reduceMotion: reduceMotion,
            increasedContrast: contrast == .increased, gateSuppressed: blurGate.suppressed
        )
        let rowOpacity = LyricRowTreatment.opacity(
            distance: visualDistance, isActive: isActive, isBrowsing: isUserScrolling,
            increasedContrast: contrast == .increased
        )
        let fontScale = settings.lyricsFontScale
        return Button {
            player.seek(to: line.time)
        } label: {
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                if settings.lyricsAnnotation == .romaji, let romaji = line.romaji {
                    Text(romaji)
                        .font(.system(size: isActive ? 12 * fontScale : 11 * fontScale))
                        .foregroundStyle(.secondary)
                }
                LyricText(
                    line: line,
                    size: isActive ? 16 * fontScale : 14 * fontScale,
                    weight: isActive ? .bold : .medium,
                    // Core Text needs a resolved colour, so the hierarchical
                    // styles the other rows use are spelled out here. The row
                    // opacity below is the only dimming — the text itself
                    // renders at full strength.
                    color: .primary
                )
                if settings.showLyricsTranslation, let translation = line.displayTranslation {
                    Text(translation)
                        .font(.system(size: isActive ? 12 * fontScale : 11 * fontScale))
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(rowOpacity)
            .scaleEffect(LyricRowTreatment.scale(isActive: isActive, isBrowsing: isUserScrolling), anchor: .leading)
            .shadow(color: .white.opacity(isActive ? 0.14 : 0), radius: isActive ? 12 : 0)
            .animation(reduceMotion ? nil : AppAnimation.spring, value: rowOpacity)
            .blur(radius: rowBlur)
            .animation(reduceMotion || blurGate.suppressed ? nil : .timingCurve(0.33, 0, 0.2, 0.1, duration: 0.12), value: rowBlur)
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: isUserScrolling)
    }
}

// MARK: - Queue panel

struct QueuePanel: View {
    @EnvironmentObject private var player: PlayerService

    var body: some View {
        VStack(spacing: 0) {
            header
            Theme.Surface.hairline.frame(height: 0.5)
            if let current = player.currentTrack {
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                        PlaybackHandoffList()
                            .padding(.bottom, Theme.Spacing.tight)
                        QueueSectionLabel("正在播放")
                        QueueRow(track: current, isCurrent: true)

                        if !player.upcomingTracks.isEmpty {
                            QueueSectionLabel("即将播放")
                                .padding(.top, Theme.Spacing.small)
                            ForEach(Array(player.upcomingTracks.enumerated()),
                                    id: \.offset) { index, track in
                                QueueRow(track: track, isCurrent: false, upcomingIndex: index)
                            }
                        }
                    }
                    .padding(Theme.Spacing.control)
                }
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: Theme.Spacing.control) {
                        PlaybackHandoffList()
                        QueueEmptyState(title: "继续播放")
                    }
                    .padding(Theme.Spacing.control)
                }
            }
        }
        .frame(width: 320)
        .frame(maxHeight: .infinity)
        .compatGlass(interactive: true, in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
        .themeShadow(Theme.Shadow.floating)
    }

    private var header: some View {
        HStack {
            Text("播放队列")
                .font(Theme.Typography.cardTitle)
                .tracking(-0.3)
            Text(QueueCount.text(upcoming: player.upcomingTracks.count,
                                 hasCurrent: player.hasCurrentTrack,
                                 includesCurrent: true))
                .font(Theme.Typography.badge)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, Theme.Spacing.small)
                .padding(.vertical, Theme.Spacing.micro)
                .background(Theme.Surface.wash, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.Surface.hairline, lineWidth: 0.5))
            Spacer()
            Button {
                player.activePanel = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Theme.Surface.controlFill, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            }
            .buttonStyle(.pressable)
            .frame(width: 44, height: 44)
        }
        .padding(.horizontal, Theme.Spacing.component)
        .padding(.vertical, Theme.Spacing.control)
    }

}

/// Queue count text, one rule for every queue presentation: the
/// count is the rows that presentation lists. The sheet and the
/// mac panel list the current song plus upcoming, so they count
/// both; the in-player queue lists upcoming only under 继续播放，
/// so it counts upcoming only.
enum QueueCount {
    nonisolated static func value(upcoming: Int, hasCurrent: Bool,
                                  includesCurrent: Bool) -> Int {
        upcoming + (includesCurrent && hasCurrent ? 1 : 0)
    }

    nonisolated static func text(upcoming: Int, hasCurrent: Bool,
                                 includesCurrent: Bool) -> String {
        "\(value(upcoming: upcoming, hasCurrent: hasCurrent, includesCurrent: includesCurrent)) 首"
    }
}

/// Section label above a queue group （正在播放 / 即将播放）, shared
/// by the sheet and the mac panel.
struct QueueSectionLabel: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) {
        self.text = text
    }

    var body: some View {
        // Eyebrow + accent bar, the shared section language
        // (round 2 leg 4).
        HStack(spacing: Theme.Spacing.small) {
            Capsule()
                .fill(Theme.accentGradient)
                .frame(width: 3, height: 14)
            Text(text)
                .font(Theme.Typography.eyebrow)
                .tracking(0.4)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Theme.Spacing.small)
        .padding(.vertical, Theme.Spacing.tight)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The queue empty state, one shape for the sheet, the mac panel
/// and the in-player queue: icon, title, optional action.
struct QueueEmptyState: View {
    let title: LocalizedStringKey
    var actionTitle: LocalizedStringKey? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: Theme.Spacing.small) {
            Image(systemName: "list.bullet")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(Theme.accentText)
                .frame(width: 56, height: 56)
                .background(Theme.Surface.wash, in: Circle())
                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            Text(title)
                .font(Theme.Typography.cardTitle)
                .tracking(-0.3)
                .foregroundStyle(.secondary)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(Theme.Typography.secondary.weight(.semibold))
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, Theme.Spacing.component)
                        .padding(.vertical, Theme.Spacing.small)
                        .background(Theme.accentGradient, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        .themeShadow(Theme.Shadow.accent)
                }
                .buttonStyle(.pressable)
                .minTouchTarget()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Layout.emptyStateVerticalPadding)
    }
}

/// The one queue row, every presentation: 48pt cover
/// (`Layout.queueArtworkSize`), track-title / caption text,
/// duration or playing indicator in a fixed trailing slot.
/// `onDark` is the in-player queue over artwork; `panel` is the
/// sheet and the mac panel on a material. Only colours and the
/// remove affordance differ (hover x on mac, long-press menu
/// in-player) — the metrics are the same.
struct QueueRow: View {
    enum Style {
        case panel
        case onDark
    }

    let track: Track
    let isCurrent: Bool
    var upcomingIndex: Int? = nil
    var style: Style = .panel

    @EnvironmentObject private var player: PlayerService
    @State private var isHovering = false

    private var titleColor: Color {
        if isCurrent { return Theme.accentText }
        return style == .onDark ? Theme.OnDark.primary : .primary
    }

    private var artistColor: Color {
        style == .onDark ? Theme.OnDark.tertiary : .secondary
    }

    var body: some View {
        // The long-press remove menu is the in-player affordance
        // only; attaching an empty menu to the panel rows would
        // still claim the long press.
        if style == .onDark {
            rowContent.contextMenu {
                if let upcomingIndex, track.id != player.currentTrack?.id {
                    Button(role: .destructive) {
                        player.removeUpcoming(at: upcomingIndex, matching: track.id)
                    } label: {
                        Label("从队列中删除", systemImage: "trash")
                    }
                }
            }
        } else {
            rowContent
        }
    }

    private var rowContent: some View {
        HStack(spacing: Theme.Spacing.control) {
            Button {
                guard !isCurrent else { return }
                if let upcomingIndex { player.jumpToUpcoming(at: upcomingIndex, matching: track.id) }
                else { player.jumpTo(track) }
            } label: {
                HStack(spacing: Theme.Spacing.control) {
                    CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(144), animated: false)
                        .frame(width: Theme.Layout.queueArtworkSize,
                               height: Theme.Layout.queueArtworkSize)
                        .haoCoverTreatment()
                        .overlay {
                            if isCurrent {
                                RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous)
                                    .strokeBorder(Theme.accent.opacity(0.55), lineWidth: 1)
                            }
                        }
                    VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                        Text(track.name)
                            .font(Theme.Typography.trackTitle)
                            .tracking(-0.2)
                            .foregroundStyle(titleColor)
                            .lineLimit(1)
                        if !track.artistNames.isEmpty {
                            Text(track.artistNames)
                                .font(Theme.Typography.caption)
                                .foregroundStyle(artistColor)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            #if os(macOS)
            if style == .panel {
                TrackDownloadButton(track: track, isVisible: isHovering)
            }
            #endif

            ZStack {
                if isCurrent {
                    PlayingIndicator(animating: player.isPlaying)
                } else if style == .panel && isHovering {
                    Button {
                        if let upcomingIndex { player.removeUpcoming(at: upcomingIndex, matching: track.id) }
                        else { player.removeFromUpcoming(track) }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("移除")
                    .help("移除")
                } else {
                    Text(Formatters.duration(track.duration))
                        .font(Theme.Typography.badge.monospacedDigit())
                        .foregroundStyle(style == .onDark ? Theme.OnDark.tertiary : Color.secondary)
                }
            }
            .frame(width: 36, alignment: .trailing)
        }
        .padding(.horizontal, Theme.Spacing.small)
        .padding(.vertical, Theme.Spacing.small)
        .background {
            // Current row: accent wash gradient + glass rim +
            // leading accent bar (round 2 leg 4), the same
            // current-row language as the track lists. Hover on
            // the panel keeps the quiet hairline fill.
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .fill(rowBackground)
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                            .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                    }
                }
                .overlay(alignment: .leading) {
                    if isCurrent {
                        Capsule()
                            .fill(Theme.accentGradient)
                            .frame(width: 3, height: 28)
                            .padding(.leading, Theme.Spacing.micro)
                    }
                }
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .accessibilityLabel(track.artistNames.isEmpty ? track.name : "\(track.name)，\(track.artistNames)")
    }

    private var rowBackground: AnyShapeStyle {
        if isCurrent {
            return AnyShapeStyle(Theme.Surface.currentRowWash)
        }
        if style == .panel && isHovering { return AnyShapeStyle(Theme.Surface.hairline) }
        return AnyShapeStyle(Color.clear)
    }
}
