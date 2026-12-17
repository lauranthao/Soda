import Combine
import SwiftUI

enum TrackRowStyle {
    /// Artwork + album column (playlists, search, daily).
    case full
    /// Track number, no artwork (album pages).
    case albumTrack
    /// Compact with artwork, no album column (artist hot songs, panels).
    case compact

    /// One row height for every style:
    /// 68pt compact, 56pt desktop. Album rows used to be shorter (50 / 46)
    /// for the same two-line content.
    /// Mirrored by HomeToplistsSection.chartRowHeight and SongRowsSkeleton:
    /// change those in the same commit, or the home chart cards (reserved
    /// height) and the song-row skeletons drift from real rows.
    var desktopRowHeight: CGFloat { 56 }
}

enum RecommendationContext {
    case daily
    case radar
}

/// One row's slice of playback / like state.
///
/// TrackRow used to observe the whole PlayerService + AccountStore, so
/// every queue edit, pause, like or library load re-evaluated every
/// visible row. This subscribes only to the three values a row reads —
/// whether this track is current, whether the playing indicator should
/// animate, whether this track is liked — each deduplicated, so unrelated
/// changes never reach the row. Actions (play next, toggle like) go
/// through the shared stores directly and need no observation.
/// Rebound rows (macOS native-table cell reuse rebinds the row graph to
/// a new song without recreating it) re-point the subscriptions via
/// `retarget(to:)`; see the `onChange(of: track.id)` in TrackRow.
@MainActor
private final class TrackRowPlaybackState: ObservableObject {
    @Published private(set) var isCurrent = false
    @Published private(set) var indicatorAnimating = false
    @Published private(set) var isLiked = false

    private var cancellables: Set<AnyCancellable> = []

    init(trackID: Int) {
        retarget(to: trackID)
    }

    func retarget(to trackID: Int) {
        cancellables.removeAll()
        let player = PlayerService.shared
        // NOTE: `assign(to: &$isCurrent)` returns Void, not an
        // AnyCancellable — it cannot be stored or cancelled, so a
        // retarget could never drop the old subscriptions. sink +
        // [weak self] keeps the subscription cancellable (and avoids
        // the self -> cancellables -> subscriber -> self retain cycle
        // that `assign(to:on:)` would build); the Task hop keeps the
        // write on the main actor.
        player.$currentTrack
            .map { $0?.id == trackID }
            .removeDuplicates()
            .sink { [weak self] value in
                Task { @MainActor in self?.isCurrent = value }
            }
            .store(in: &cancellables)
        player.$isPlaying
            .combineLatest(player.$showNowPlaying)
            .map { isPlaying, showNowPlaying in isPlaying && !showNowPlaying }
            .removeDuplicates()
            .sink { [weak self] value in
                Task { @MainActor in self?.indicatorAnimating = value }
            }
            .store(in: &cancellables)
        AccountStore.shared.$likedTrackIDs
            .map { $0.contains(trackID) }
            .removeDuplicates()
            .sink { [weak self] value in
                Task { @MainActor in self?.isLiked = value }
            }
            .store(in: &cancellables)
    }
}

// MARK: - Row

struct TrackRow: View {
    /// Shared with the home chart header to keep its disclosure on the rank centerline.
    static let chartRankColumnWidth: CGFloat = 52

    let track: Track
    let index: Int
    var style: TrackRowStyle = .full
    var playability: TrackPlayability = .playable
    /// Extra trailing text (e.g. play count for recents).
    var trailingText: String?
    /// Set when the row lives inside a user's own playlist (enables 删除).
    var removableFromPlaylistID: Int?
    var onRemoved: (() -> Void)?
    var onRecommendationReplaced: ((Track) -> Void)?
    /// Set when the row offers a remove action of its own (local songs):
    /// the long-press menu shows "移除" only when this is provided.
    var onRemove: (() -> Void)?
    /// Chart rank (1-based). Set on ranking rows: the leading index hides and
    /// the trailing column shows the rank + movement instead of the duration.
    var chartRank: Int?
    var chartGrowthRatio: Double?
    var previousChartRank: Int?
    /// Other platforms' copies of this track (merged search): the
    /// long-press menu offers each as "在{平台}播放". Empty outside
    /// merged search — the menu section only appears with versions.
    var versions: [AggregateHit<Track>] = []
    /// Plays one of `versions` in the shown track's queue place.
    var onPlayVersion: ((Track) -> Void)?
    /// The row sits on its own glass card face (collection pages:
    /// 我喜欢 / 最近播放）, instead of flat on the page. Opt-in:
    /// rows already inside a card (chart shelves) stay flat, so
    /// no surface ever stacks a card on a card.
    var cardFace = false
    let onPlay: () -> Void

    /// Narrow playback/like state (see TrackRowPlaybackState): the row
    /// no longer observes the whole PlayerService + AccountStore.
    @StateObject private var rowState: TrackRowPlaybackState
    @Environment(\.openDestination) private var openDestination
    @Environment(\.openLogin) private var openLogin
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ScaledMetric(relativeTo: .body) private var trackArtworkSize: CGFloat = 52
    @ScaledMetric(relativeTo: .body) private var compactRowHeight: CGFloat = 68
    // Native cells retain this view graph when rebound to another song. Scope
    // transient state and asynchronous completions to the song they belong to.
    @State private var hoveredTrackID: Int?
    @State private var addToPlaylistTrack: Track?
    @State private var commentsTrack: Track?
    /// 歌曲百科（batch 腿 A item 9）：与 commentsTrack 同款 sheet 模式——
    /// TrackList 行内弹 SongWikiView，不走 Destination，改动最小。
    @State private var songWikiTrack: Track?
    /// 私信分享（batch 腿 B，功能第 4 项）：同款 sheet 模式，
    /// 行内弹 MessageShareSheet。
    @State private var messageShareTrack: Track?
    @State private var replacingRecommendationIDs: Set<Int> = []
    /// Only this track's download state, so another row's transfer cannot
    /// re-evaluate this body four times a second.
    @ObservedObject private var downloadState: TrackDownloadState

    init(track: Track, index: Int, style: TrackRowStyle = .full, playability: TrackPlayability = .playable,
         trailingText: String? = nil, removableFromPlaylistID: Int? = nil, onRemoved: (() -> Void)? = nil,
         onRecommendationReplaced: ((Track) -> Void)? = nil,
         chartRank: Int? = nil, previousChartRank: Int? = nil, chartGrowthRatio: Double? = nil,
         onRemove: (() -> Void)? = nil,
         versions: [AggregateHit<Track>] = [],
         onPlayVersion: ((Track) -> Void)? = nil,
         cardFace: Bool = false,
         onPlay: @escaping () -> Void) {
        self.track = track
        self.index = index
        self.style = style
        self.playability = playability
        self.trailingText = trailingText
        self.removableFromPlaylistID = removableFromPlaylistID
        self.onRemoved = onRemoved
        self.onRecommendationReplaced = onRecommendationReplaced
        self.onRemove = onRemove
        self.chartRank = chartRank
        self.previousChartRank = previousChartRank
        self.chartGrowthRatio = chartGrowthRatio
        self.versions = versions
        self.onPlayVersion = onPlayVersion
        self.cardFace = cardFace
        self.onPlay = onPlay
        _downloadState = ObservedObject(wrappedValue: DownloadManager.shared.trackState(for: track.id))
        _rowState = StateObject(wrappedValue: TrackRowPlaybackState(trackID: track.id))
    }

    private var isCurrent: Bool { rowState.isCurrent }
    /// A song imported on this device: no download, like, playlist or
    /// share affordances apply to it (see likeAndDuration, contextMenuItems).
    private var isLocal: Bool { LocalMusicStore.shared.isLocal(track.id) }
    private var isHovering: Bool { hoveredTrackID == track.id }
    private var isReplacingRecommendation: Bool { replacingRecommendationIDs.contains(track.id) }
    private var isOffline: Bool { downloadState.isOffline }
    private var isPlayable: Bool { playability == .playable || isOffline }
    private var needsNetwork: Bool { downloadState.needsNetwork }
    private var showsArtwork: Bool { style != .albumTrack }

    private var hidesLeadingIndex: Bool {
        // Chart rows show the rank in the trailing column, not up front.
        if chartRank != nil { return true }
        #if os(iOS)
        return isCompact && showsArtwork
        #else
        return false
        #endif
    }

    private var isCompact: Bool {
        #if os(iOS)
        return LayoutSizeClass.isCompact(horizontal: horizontalSizeClass, vertical: verticalSizeClass,
                                         fallback: UIDevice.current.userInterfaceIdiom == .phone)
        #else
        return false
        #endif
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.control) {
            if !hidesLeadingIndex {
                leadingIndicator
            }

            if showsArtwork {
                artwork
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                HStack(spacing: 6) {
                    Text(Formatters.mixedScriptSpaced(track.name))
                        .font(Theme.Typography.trackTitle)
                        .tracking(-0.2)
                        .foregroundStyle(isCurrent ? Theme.accentText : .primary)
                        .lineLimit(1)
                    if let subtitle = track.subtitle, !isCompact {
                        Text("(\(subtitle))")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    if track.isExplicit {
                        // Boxed E, the explicit-lyrics mark. Only
                        // shown when the platform itself reported
                        // the flag (Track.isExplicit) — never
                        // inferred from title or lyrics.
                        Text("E")
                            .font(Theme.Typography.badge.weight(.bold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, Theme.Spacing.micro)
                            .background(Theme.Surface.placeholderFill,
                                        in: RoundedRectangle(cornerRadius: Theme.Radius.badge))
                            .accessibilityLabel("显性歌词")
                    }
                }
                if chartRank != nil, !track.album.name.isEmpty {
                    // Chart rows read "artist - album": both halves stay
                    // tappable, in the same caption style as the plain
                    // text they replace (batch leg A item 18).
                    HStack(spacing: 0) {
                        artistNameLinks
                        Text(" - ")
                        if track.album.id != 0 {
                            Button {
                                openDestination(.album(track.album.id, nil))
                            } label: {
                                Text(track.album.name)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("打开专辑：\(track.album.name)")
                        } else {
                            Text(track.album.name)
                        }
                    }
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                } else {
                    artistLinks
                }
                if let snippet = track.lyricSnippet {
                    // The lyric line that matched a lyric search,
                    // as the platform returned it.
                    Text(snippet)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.accentText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if style == .full && !isCompact {
                if track.album.id != 0, !track.album.name.isEmpty {
                    Button {
                        openDestination(.album(track.album.id, nil))
                    } label: {
                        Text(track.album.name)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("打开专辑：\(track.album.name)")
                    .frame(maxWidth: 220, alignment: .leading)
                } else if !track.album.name.isEmpty {
                    Text(track.album.name)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: 220, alignment: .leading)
                } else {
                    // No album name: keep the column's width so rows stay
                    // aligned, but show nothing instead of an empty label.
                    Color.clear
                        .frame(maxWidth: 220, alignment: .leading)
                }
            }

            if let reason = playability.reason, !isOffline {
                Text(reason)
                    .font(Theme.Typography.badge)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, Theme.Spacing.tight)
                    .padding(.vertical, Theme.Spacing.micro)
                    .background(Theme.Surface.placeholderFill, in: RoundedRectangle(cornerRadius: Theme.Radius.badge))
            }

            if let trailingText {
                Text(trailingText)
                    .font(Theme.Typography.badge.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            // Merged search: the platforms offering this recording, as
            // glyphs. Only when more than one platform has it — a single
            // glyph would only restate the row itself.
            if versions.count > 1 {
                PlatformMarkRow(providers: versions.map(\.provider))
            }

            likeAndDuration
                .padding(.leading, isCompact ? Theme.Spacing.control : 0)
        }
        .padding(.horizontal, Theme.Layout.trackRowHorizontalInset)
        .padding(.vertical, isCompact ? 6 : Theme.Spacing.tight)
        // Keep the row and its virtual scroll extent in agreement (#3).
        .frame(height: rowHeight)
        .opacity(isPlayable && !needsNetwork ? 1 : 0.45)
        .background {
            // Card-face rows rest on the grouped-card fill under
            // the top-light glass fill, rimmed like every other
            // glass surface. The current row dyes that face with
            // the accent wash falling off to the trailing edge,
            // plus a short accent bar at the leading edge; hover
            // keeps the flat quiet wash on flat rows and deepens
            // the card face on card rows.
            let radius = cardFace ? Theme.Radius.large : Theme.Radius.medium
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            ZStack {
                if cardFace {
                    shape.fill(Theme.Surface.cardFill)
                    shape.fill(Theme.Surface.settingsGlassFill)
                }
                if isCurrent {
                    shape.fill(Theme.Surface.currentRowWash)
                } else if isHovering {
                    shape.fill(Theme.Surface.wash)
                }
                if cardFace || isCurrent {
                    shape.strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                }
                if isCurrent {
                    Capsule()
                        .fill(Theme.accentGradient)
                        .frame(width: 3, height: 28)
                        .padding(.leading, 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            // Scrolling moves many rows beneath the pointer. Avoid starting a
            // new implicit animation for every row crossed during a scroll.
            hoveredTrackID = hovering ? track.id : nil
        }
        #if os(macOS)
        .onTapGesture(count: 2) {
            playSelectedTrack()
        }
        #else
        .onTapGesture {
            playSelectedTrack()
        }
        #endif
        .contextMenu { contextMenuItems }
        .longPressMenuHaptic()
        .sheet(item: $addToPlaylistTrack) { selectedTrack in
            AddToPlaylistSheet(track: selectedTrack)
        }
        .sheet(item: $commentsTrack) { selectedTrack in
            SongCommentsView(track: selectedTrack)
        }
        .sheet(item: $songWikiTrack) { selectedTrack in
            SongWikiView(track: selectedTrack)
        }
        .sheet(item: $messageShareTrack) { selectedTrack in
            MessageShareSheet(resource: .song(selectedTrack))
        }
        .onChange(of: track.id) { _ in
            hoveredTrackID = nil
            addToPlaylistTrack = nil
            commentsTrack = nil
            songWikiTrack = nil
            messageShareTrack = nil
            rowState.retarget(to: track.id)
        }
    }

    private func playSelectedTrack() {
        if needsNetwork { ToastCenter.shared.show(String(localized: "此歌曲需要联网播放")) }
        else if isPlayable { onPlay() }
    }

    @ViewBuilder
    private var artwork: some View {
        #if os(iOS)
        Button(action: onPlay) {
            artworkImage
        }
        .buttonStyle(.plain)
        .disabled(!isPlayable)
        .accessibilityLabel("播放：\(track.name)")
        #else
        if track.album.id != 0, !track.album.name.isEmpty {
            Button {
                openDestination(.album(track.album.id, nil))
            } label: {
                artworkImage
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开专辑：\(track.album.name)")
        } else {
            artworkImage
        }
        #endif
    }

    @ViewBuilder
    private var artworkImage: some View {
        if isCompact {
            RetryableArtworkImage(url: track.album.picUrl?.resizedImageURL(160), compact: true)
                .frame(width: trackArtworkSize, height: trackArtworkSize)
                .overlay(alignment: .bottomTrailing) {
                    if hidesLeadingIndex, isCurrent {
                        PlayingIndicator(animating: rowState.indicatorAnimating)
                            .padding(Theme.Spacing.tight)
                            .background(
                                .ultraThinMaterial,
                                in: RoundedRectangle(cornerRadius: Theme.Spacing.tight, style: .continuous)
                            )
                            .padding(Theme.Spacing.tight)
                    }
                }
                .compositingGroup()
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous)
                        .strokeBorder(isCurrent ? AnyShapeStyle(Theme.accent.opacity(0.55))
                                                : AnyShapeStyle(Theme.Surface.glassRim),
                                      lineWidth: isCurrent ? 1.5 : 0.5)
                )
        } else {
            RetryableArtworkImage(url: track.album.picUrl?.resizedImageURL(160), compact: true)
                .frame(width: trackArtworkSize, height: trackArtworkSize)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous)
                        .strokeBorder(isCurrent ? AnyShapeStyle(Theme.accent.opacity(0.55))
                                                : AnyShapeStyle(Theme.Surface.glassRim),
                                      lineWidth: isCurrent ? 1.5 : 0.5)
                )
        }
    }

    /// The artist line: one tappable name per credited artist
    /// (" / "-separated), in the row's secondary caption style (batch
    /// leg A item 18 — the text keeps its colour, only the tap is new).
    /// A name without a usable id stays plain text, never a dead link;
    /// the row tap itself still plays the song.
    @ViewBuilder
    private var artistLinks: some View {
        artistNameLinks
            .font(Theme.Typography.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    @ViewBuilder
    private var artistNameLinks: some View {
        let artists = track.artists.filter { $0.id != 0 && !$0.name.isEmpty }
        if artists.isEmpty {
            if !track.artistNames.isEmpty {
                Text(Formatters.mixedScriptSpaced(track.artistNames))
            }
        } else {
            HStack(spacing: 0) {
                ForEach(Array(artists.enumerated()), id: \.offset) { index, artist in
                    if index > 0 {
                        Text(" / ")
                    }
                    Button {
                        openDestination(.artist(artist.id, nil))
                    } label: {
                        Text(artist.name)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("打开歌手：\(artist.name)")
                }
            }
        }
    }

    private var rowHeight: CGFloat {
        // A matched lyric line adds a third text line; the row
        // grows by one caption line instead of clipping it.
        (isCompact ? compactRowHeight : style.desktopRowHeight)
            + (track.lyricSnippet == nil ? 0 : 20)
    }

    @ViewBuilder
    private var leadingIndicator: some View {
        ZStack {
            if isCurrent {
                PlayingIndicator(animating: rowState.indicatorAnimating)
            } else if isHovering, isPlayable {
                Button(action: onPlay) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.pressable)
            } else {
                // Track numbers sit one tier up from the captions:
                // rounded semibold digits, so the album order reads
                // as a column instead of footnotes.
                Text(String(index))
                    .font(.system(.subheadline, design: .rounded).weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 28)
    }

    private var likeAndDuration: some View {
        HStack(spacing: Theme.Spacing.small) {
            // Local songs are already on this device: no download button.
            if !isLocal {
                #if os(macOS)
                // A saved track already keeps the button visible through its own state.
                TrackDownloadButton(track: track, isVisible: isHovering)
                    // Keep download confirmation and in-flight button state bound
                    // to their original song without replacing the whole row.
                    .id(track.id)
                #else
                // No hover on touch: the playing row shows its download
                // affordance; every other row keeps it for a download in
                // progress or a downloaded track (via the button's own state),
                // and the context menu. The heart next to it is always visible.
                TrackDownloadButton(track: track, isVisible: isCurrent)
                #endif
            }
            if let chartRank {
                chartRankColumn(rank: chartRank)
            } else {
                // Local songs have no platform identity to like.
                if !isLocal {
                    let liked = rowState.isLiked
                    Button {
                        Task { await AccountStore.shared.toggleLike(trackID: track.id) }
                    } label: {
                        Image(systemName: liked ? "heart.fill" : "heart")
                            .font(.system(size: 12))
                            .foregroundStyle(liked ? AnyShapeStyle(Theme.accentText) : AnyShapeStyle(.secondary))
                    }
                    .buttonStyle(.pressable)
                    .frame(width: 28, height: 28)
                    #if os(iOS)
                    // No hover on touch: an unliked track still shows its heart,
                    // quieter, so the affordance is discoverable.
                    .opacity(liked ? 1 : 0.45)
                    #else
                    .opacity(liked || isHovering ? 1 : 0)
                    #endif
                }

                Text(Formatters.duration(track.duration))
                    .font(Theme.Typography.badge.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: 36, alignment: .trailing)
            }
        }
    }

    /// Ranking column: the rank number (red for the top 3, gray after) with
    /// the movement underneath — growth %, NEW, rank change, or —.
    private func chartRankColumn(rank: Int) -> some View {
        ZStack(alignment: .center) {
            if isCurrent {
                PlayingIndicator(animating: rowState.indicatorAnimating)
            } else {
                VStack(alignment: .center, spacing: Theme.Spacing.micro) {
                    // Top three carry the hero figure treatment;
                    // the rest stay one tier down, rounded digits
                    // either way so the column aligns.
                    Text(String(rank))
                        .font(rank <= 3
                              ? .system(.title3, design: .rounded).weight(.bold).monospacedDigit()
                              : .system(.body, design: .rounded).weight(.semibold).monospacedDigit())
                        .foregroundStyle(rank <= 3 ? Theme.accentText : Color.secondary)
                    chartMovement(rank: rank)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Theme.Surface.wash, in: Capsule())
                }
            }
        }
        .frame(width: Self.chartRankColumnWidth, alignment: .center)
    }

    @ViewBuilder
    private func chartMovement(rank: Int) -> some View {
        if let ratio = chartGrowthRatio, ratio.isFinite {
            HStack(spacing: Theme.Spacing.micro) {
                if ratio != 0 {
                    Image(systemName: ratio > 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                        .font(.system(size: 7))
                }
                Text("\(abs(ratio).formatted(.number.precision(.fractionLength(0...1))))%")
                    .font(Theme.Typography.badge.monospacedDigit())
            }
            .foregroundStyle(ratio > 0 ? Theme.destructiveText : ratio < 0 ? Theme.successText : Color.secondary)
            .accessibilityLabel("涨跌幅 \(ratio.formatted())%")
        } else if let previousChartRank {
            if previousChartRank <= 0 {
                Text("NEW")
                    .font(Theme.Typography.badge.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
                    .accessibilityLabel("新上榜")
            } else {
                let change = previousChartRank - rank
                HStack(spacing: Theme.Spacing.micro) {
                    if change != 0 {
                        Image(systemName: change > 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                            .font(.system(size: 7))
                    }
                    Text(change == 0 ? "—" : String(abs(change)))
                        .font(Theme.Typography.badge.monospacedDigit())
                }
                .foregroundStyle(change > 0 ? Theme.destructiveText : change < 0 ? Theme.successText : Color.secondary)
                .accessibilityLabel(change == 0 ? "排名不变" : "\(change > 0 ? "上升" : "下降") \(abs(change)) 名")
            }
        } else {
            Text("—")
                .font(Theme.Typography.badge)
                .foregroundStyle(.tertiary)
                .accessibilityLabel("暂无排名变化数据")
        }
    }

    @ViewBuilder
    private var contextMenuItems: some View {
        if isLocal {
            // A song imported on this device: only play, play next, and
            // remove. Download / like / add-to-playlist / share have no
            // meaning for it; the remaining entries below are already
            // excluded for it by their own guards (negative id, album id 0,
            // artist id 0), so they are not listed here either.
            Button("播放") { onPlay() }
            Button("下一首播放") {
                PlayerService.shared.addToPlayNext(track)
            }
            if let onRemove {
                Button("移除", role: .destructive) { onRemove() }
            }
        } else {
        Button("播放") { onPlay() }
        TrackDownloadActions(track: track)
        Button("下一首播放") {
            PlayerService.shared.addToPlayNext(track)
        }
        // Other platforms' copies of this recording (merged search):
        // one entry per platform that has it, never the shown copy.
        // No section when this is the only copy — a version menu with
        // a single entry would only restate the row itself.
        let otherVersions = versions.filter { $0.item.id != track.id }
        if !otherVersions.isEmpty, let onPlayVersion {
            Divider()
            ForEach(otherVersions, id: \.item.id) { hit in
                Button("在\(hit.provider.name)播放") {
                    onPlayVersion(hit.item)
                }
            }
        }
        Divider()
        let liked = rowState.isLiked
        Button(liked ? String(localized: "从「我喜欢」中移除") : String(localized: "添加到「我喜欢」")) {
            Task { await AccountStore.shared.toggleLike(trackID: track.id) }
        }
        Button("收藏到歌单…") {
            addToPlaylistTrack = track
        }
        // 私信分享（batch 腿 B，功能第 4 项）：只对网易歌曲开放
        // （私信端点是网易的；QQ/酷狗等曲目的 id 在网易侧无意义），
        // 且只在网易云平台下显示（2026-12-06，chen：其他平台不要加
        // 私信选项——QQ 登录下点它只会进死路，联系人加载直接报未登录）。
        // 未登录时点它弹统一登录 sheet，绝不留死入口。
        if MusicProviderContext.shared.current == .netease, track.isNetEaseResolvable, track.id > 0 {
            Button("发私信…") {
                if MusicClient.shared.isLoggedIn {
                    messageShareTrack = track
                } else {
                    openLogin()
                }
            }
        }
        if let pid = removableFromPlaylistID {
            Button("从歌单中删除", role: .destructive) {
                Task {
                    do {
                        try await MusicAPI.playlistTracks(op: "del", playlistID: pid, trackIDs: [track.id])
                        onRemoved?()
                        ToastCenter.shared.show(String(localized: "已从歌单中删除"))
                    } catch {
                        ToastCenter.shared.show(error.localizedDescription)
                    }
                }
            }
        }
        // 不感兴趣 / 屏蔽歌手: HAo's local list (BlockedContentStore),
        // consulted by 推荐 / 漫游 / 搜索 only — a playlist or artist
        // page the listener opened still shows the song. Local songs
        // never enter those feeds, so they get no entry. On the daily
        // recommendations the same tap also asks NetEase for a
        // replacement, as before; the local block lands either way, so
        // a failed replacement request never loses the mark.
        if !isLocal {
            if BlockedContentStore.shared.isSongBlocked(track) {
                Button(String(localized: "取消不感兴趣")) {
                    BlockedContentStore.shared.unblockSong(matching: track)
                    ToastCenter.shared.show(String(localized: "已取消不感兴趣"))
                }
            } else {
                Button(String(localized: "不感兴趣")) {
                    BlockedContentStore.shared.blockSong(track)
                    if !rowState.isLiked, let onRecommendationReplaced {
                        guard !isReplacingRecommendation else { return }
                        let trackID = track.id
                        replacingRecommendationIDs.insert(trackID)
                        Task {
                            defer { replacingRecommendationIDs.remove(trackID) }
                            do {
                                let replacement = try await MusicAPI.dislikeRecommendedSong(id: track.id)
                                onRecommendationReplaced(replacement)
                                ToastCenter.shared.show(String(localized: "已减少推荐"))
                            } catch {
                                ToastCenter.shared.show(error.localizedDescription)
                            }
                        }
                    } else {
                        ToastCenter.shared.show(String(localized: "已加入不感兴趣，推荐、漫游和搜索不再出现"))
                    }
                }
                .disabled(isReplacingRecommendation)
            }
            let blockableArtists = track.artists.filter {
                !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            if !blockableArtists.isEmpty {
                Menu {
                    // Artist ids can repeat (0 on some platforms'
                    // search tracks), so identity is the position.
                    ForEach(Array(blockableArtists.enumerated()), id: \.offset) { _, artist in
                        if BlockedContentStore.shared.isArtistBlocked(name: artist.name) {
                            Button(String(localized: "解除屏蔽：\(artist.name)")) {
                                BlockedContentStore.shared.unblockArtist(named: artist.name)
                                ToastCenter.shared.show(String(localized: "已解除屏蔽 \(artist.name)"))
                            }
                        } else {
                            Button(String(localized: "屏蔽歌手：\(artist.name)")) {
                                BlockedContentStore.shared.blockArtist(
                                    artist, provider: track.provider ?? .netease)
                                ToastCenter.shared.show(String(localized: "已屏蔽 \(artist.name)，推荐、漫游和搜索不再出现"))
                            }
                        }
                    }
                } label: {
                    Text("屏蔽歌手")
                }
            }
        }
        TrackBlacklistMenu(track: track)
        SongCommentsMenuButton(track: track) {
            commentsTrack = track
        }
        // 歌曲百科（batch 腿 A item 9）：只对网易歌曲开放——百科端点是
        // 网易的，非网易曲目不出现，绝不留点了没反应的死入口。
        if track.isNetEaseResolvable {
            Button("歌曲百科") { songWikiTrack = track }
        }
        Divider()
        if track.album.id != 0 {
            Button("查看专辑") {
                openDestination(.album(track.album.id, nil))
            }
        }
        ForEach(track.artists.filter { $0.id != 0 && !$0.name.isEmpty }.prefix(3)) { artist in
            Button("查看歌手：\(artist.name)") {
                openDestination(.artist(artist.id, nil))
            }
        }
        Divider()
        // The shared link is a NetEase song page: platform tracks carry
        // stable negative ids, for which that URL is a dead link, so the
        // entry only appears for NetEase ids.
        if track.id > 0 {
            Button("复制链接") {
                Platform.copyToPasteboard(string: Upstream.songPageURL(id: track.id)?.absoluteString ?? "")
                ToastCenter.shared.show(String(localized: "链接已复制"))
            }
        }
        }
    }
}

// MARK: - Playing indicator

/// The four bars beside the row that's playing.
///
/// Deliberately not a SwiftUI animation. Driving these from `TimelineView` —
/// as this did for a long time — makes SwiftUI re-evaluate and re-lay-out the
/// enclosing tree on every tick, and with the now-playing page presented as an
/// overlay that tree is the entire window. Profiling put the cost at roughly
/// 30% of a core, for four 14pt bars.
///
/// Scaling plain `CALayer`s instead is a compositing change: no `draw`, no
/// layout invalidation, nothing above it in the tree ever learns a frame
/// happened.
struct PlayingIndicator: View {
    var animating: Bool

    var body: some View {
        SpectrumBars(animating: animating)
            .frame(width: SpectrumBarsView.width, height: SpectrumBarsView.maxHeight)
    }
}

#if os(macOS)
private struct SpectrumBars: NSViewRepresentable {
    var animating: Bool
    func makeNSView(context: Context) -> SpectrumBarsView { SpectrumBarsView() }
    func updateNSView(_ view: SpectrumBarsView, context: Context) {
        view.animating = animating
    }
    static func dismantleNSView(_ view: SpectrumBarsView, coordinator: ()) {
        view.animating = false
    }
}
#else
private struct SpectrumBars: UIViewRepresentable {
    var animating: Bool
    func makeUIView(context: Context) -> SpectrumBarsView { SpectrumBarsView() }
    func updateUIView(_ view: SpectrumBarsView, context: Context) {
        view.animating = animating
    }
    static func dismantleUIView(_ view: SpectrumBarsView, coordinator: ()) {
        view.animating = false
    }
}
#endif

final class SpectrumBarsView: PlatformView {
    static let minHeight: CGFloat = 3
    static let maxHeight: CGFloat = 14
    static let barWidth: CGFloat = 2.5
    static let spacing: CGFloat = 2
    static let width =
        CGFloat(AudioSpectrum.bandCount) * barWidth
        + CGFloat(AudioSpectrum.bandCount - 1) * spacing

    private var bars: [CALayer] = []
    private var timer: Timer?
    private var startedAt = CACurrentMediaTime()

    var animating = false {
        didSet {
            guard animating != oldValue else { return }
            animating ? start() : stop()
        }
    }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.width, height: Self.maxHeight))
        #if os(macOS)
        wantsLayer = true
        #endif
        buildBars()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { timer?.invalidate() }

    /// `NSView.layer` is optional; `UIView.layer` is not.
    private var hostLayer: CALayer? { layer }

    private func buildBars() {
        guard let host = hostLayer else { return }
        let color = PlatformColor(Theme.accentText).cgColor
        for _ in 0..<AudioSpectrum.bandCount {
            let bar = CALayer()
            bar.backgroundColor = color
            bar.cornerRadius = 1
            // Centered anchor so a scale grows the bar symmetrically.
            bar.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            bar.bounds = CGRect(x: 0, y: 0, width: Self.barWidth, height: Self.maxHeight)
            host.addSublayer(bar)
            bars.append(bar)
        }
        apply(scaleForAll: Self.minHeight / Self.maxHeight)
    }

    #if os(macOS)
    override func layout() {
        super.layout()
        positionBars()
    }
    #else
    override func layoutSubviews() {
        super.layoutSubviews()
        positionBars()
    }
    #endif

    private func positionBars() {
        for (i, bar) in bars.enumerated() {
            bar.position = CGPoint(
                x: CGFloat(i) * (Self.barWidth + Self.spacing) + Self.barWidth / 2,
                y: bounds.midY)
        }
    }

    private func start() {
        guard timer == nil else { return }
        startedAt = CACurrentMediaTime()
        // Common mode so the bars keep moving while a list is being scrolled.
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        apply(scaleForAll: Self.minHeight / Self.maxHeight)
    }

    @MainActor
    private func tick() {
        let spectrum = AudioSpectrum.shared
        let live: Bool
        switch spectrum.tapState {
        case .tapped:
            // Samples may still be a few hundred milliseconds out while the
            // source buffers. Hold still through that rather than animating,
            // which reads as a glitch right as a song starts.
            live = spectrum.isLive
            guard live else {
                apply(scaleForAll: Self.minHeight / Self.maxHeight)
                return
            }
        case .untappable:
            live = false
        case .idle, .preparing:
            // Not yet known whether this source can be tapped.
            apply(scaleForAll: Self.minHeight / Self.maxHeight)
            return
        }

        let elapsed = CACurrentMediaTime() - startedAt
        let span = Self.maxHeight - Self.minHeight

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, bar) in bars.enumerated() {
            // Real band levels when the tap is feeding us; otherwise the old
            // decorative sine, so untappable sources still look alive.
            let level = live
                ? CGFloat(spectrum.level(at: i))
                : CGFloat(abs(sin(elapsed * 2.4 + Double(i) * 0.9)))
            let height = Self.minHeight + span * level
            bar.transform = CATransform3DMakeScale(1, height / Self.maxHeight, 1)
        }
        CATransaction.commit()
    }

    private func apply(scaleForAll scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for bar in bars {
            bar.transform = CATransform3DMakeScale(1, scale, 1)
        }
        CATransaction.commit()
    }
}

// MARK: - Track list

struct TrackListView: View {
    enum Layout {
        case stack
        #if os(macOS)
        /// One reusable native table cell, retaining the complete playback queue.
        case singleRow(Int)
        #endif
    }

    /// Flat rows sit 1pt apart (one continuous list); card-face
    /// rows breathe at the small spacing step so each card reads
    /// as its own surface.
    private var rowSpacing: CGFloat { cardFace ? Theme.Spacing.small : 1 }

    let tracks: [Track]
    var style: TrackRowStyle = .full
    var privileges: [Int: TrackPrivilege] = [:]
    var source: PlaySource = .none
    /// The place this list belongs to, for the Dock menu's recents.
    var context: PlayContext?
    var removableFromPlaylistID: Int?
    var onRemoved: ((Track) -> Void)?
    /// Row-level remove action for local songs (long-press menu "移除").
    var onRemove: ((Track) -> Void)?
    var recommendationContext: RecommendationContext?
    var onRecommendationReplaced: ((Track, Track) -> Void)?
    var selection: Binding<Set<Int>>?
    var layout: Layout = .stack
    /// What a row tap plays, starting at that row; defaults to `tracks`. A
    /// search shows a subset but passes the whole list, so a result plays in
    /// its place in the playlist rather than as a queue of matches.
    var queue: [Track]?
    /// Other platforms' copies of each track, keyed by every copy's id
    /// (merged search): the row's long-press menu offers them as
    /// "在{平台}播放". Empty everywhere else — no menu section appears.
    var versions: [SearchVersionKey: [AggregateHit<Track>]] = [:]
    /// Trailing badge per track id (e.g. the platform a merged row came
    /// from — Phase 5 aggregate pages). Empty everywhere else.
    var rowTrailingText: [Int: String] = [:]
    /// Every row on its own glass card face (see TrackRow.cardFace).
    var cardFace = false

    // Playback state belongs to TrackRow; the list only starts playback.
    private let player = PlayerService.shared

    /// Version groups keyed by every version's track id, built once
    /// per body evaluation. Each row used to scan every group to
    /// find its own — rows × groups on every render of a merged
    /// search list. Empty outside merged search, so the table
    /// costs nothing there.
    private var versionsByTrackID: [Int: [AggregateHit<Track>]] {
        guard !versions.isEmpty else { return [:] }
        return Dictionary(
            versions.values.flatMap { hits in hits.map { ($0.item.id, hits) } },
            uniquingKeysWith: { first, _ in first })
    }

    @ViewBuilder
    var body: some View {
        let versionsByID = versionsByTrackID
        switch layout {
        case .stack:
            LazyVStack(spacing: rowSpacing) { rows(in: tracks.indices, versionsByID: versionsByID) }
        #if os(macOS)
        case .singleRow(let index):
            // The native table already provides one reusable cell. A keyed
            // ForEach here would discard the entire row graph on every reuse.
            if tracks.indices.contains(index) {
                row(at: index, track: tracks[index], versionsByID: versionsByID)
            }
        #endif
        }
    }

    private func rows(in range: Range<Int>, versionsByID: [Int: [AggregateHit<Track>]]) -> some View {
        // The row gets its track, never an index back into the live
        // array: the snapshot and the array can disagree while a load
        // lands, and `tracks[index]` then traps. The id is the offset,
        // not the track id — the same song can appear twice in a list.
        ForEach(range.map { (index: $0, track: tracks[$0]) }, id: \.index) { index, track in
            row(at: index, track: track, versionsByID: versionsByID)
        }
    }

    private func row(at index: Int, track: Track, versionsByID: [Int: [AggregateHit<Track>]]) -> some View {
        let recommendationHandler = onRecommendationReplaced
        let row = TrackRow(
            track: track,
            index: style == .albumTrack ? (track.trackNo > 0 ? track.trackNo : index + 1) : index + 1,
            style: style,
            playability: playability(of: track),
            trailingText: rowTrailingText[track.id],
            removableFromPlaylistID: removableFromPlaylistID,
            onRemoved: { onRemoved?(track) },
            onRecommendationReplaced: recommendationContext == nil || recommendationHandler == nil
                ? nil
                : { replacement in recommendationHandler?(track, replacement) },
            onRemove: onRemove == nil ? nil : { onRemove?(track) },
            versions: versionsByID[track.id] ?? [],
            onPlayVersion: { version in self.playVersion(shown: track, version: version) },
            cardFace: cardFace
        ) {
            player.play(tracks: playableTracks, source: source, startAt: track,
                        context: context)
        }
        return VStack(spacing: 0) {
            if let selection {
                let selected = selection.wrappedValue.contains(track.id)
                Button {
                    if selected { selection.wrappedValue.remove(track.id) }
                    else { selection.wrappedValue.insert(track.id) }
                } label: {
                    HStack(spacing: 0) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20))
                            .foregroundStyle(selected ? Theme.accentText : Color.secondary)
                            .frame(width: 32)
                        row.disabled(true).allowsHitTesting(false).accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                    .background(Theme.accent.opacity(selected ? 0.07 : 0),
                                in: RoundedRectangle(cornerRadius: cardFace ? Theme.Radius.large : Theme.Radius.medium,
                                                     style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(track.artistNames.isEmpty ? Text(track.name) : Text("\(track.name), \(track.artistNames)"))
                .accessibilityValue(selected ? Text("已选择") : Text("未选择"))
                .accessibilityIdentifier("select-download-\(track.id)")
            } else { row }
        }
    }

    private var playableTracks: [Track] {
        (queue ?? tracks).filter { playability(of: $0) == .playable }
    }

    /// Play another platform's copy of the shown track: the copy takes
    /// the shown track's place in the queue, so the rest of the queue
    /// is untouched and playback starts at the copy. When the shown
    /// track is not in the playable queue (a VIP-locked row, or a
    /// search subset), the copy plays on its own.
    private func playVersion(shown: Track, version: Track) {
        var queue = playableTracks
        if let index = queue.firstIndex(of: shown) {
            queue[index] = version
            player.play(tracks: queue, source: source, startAt: version, context: context)
        } else {
            player.play(tracks: [version], source: source, startAt: version, context: context)
        }
    }

    private func playability(of track: Track) -> TrackPlayability {
        // Read, not observed: each row watches its own download state, so a
        // transfer elsewhere must not rebuild the whole list.
        if DownloadManager.shared.offlineTracksByID[track.id] != nil { return .playable }
        // With unblock enabled, gray tracks resolve from third-party sources.
        if SettingsManager.shared.canResolveUnblockedTracks { return .playable }
        // The song's own platform judges it: a QQ song is playable when
        // the QQ account is a member, even when the base is NetEase
        // without VIP — and a VIP-locked NetEase song is not playable
        // just because the base is QQ with VIP. The base account's
        // login/membership used to decide for every row.
        let provider = track.provider ?? MusicProviderContext.shared.current
        let state = PlaybackPlatforms.loginState(of: provider)
        return track.playability(
            privilege: privileges[track.id],
            isLoggedIn: state.isLoggedIn,
            vipType: state.vipType
        )
    }
}

// MARK: - Add to playlist

struct AddToPlaylistSheet: View {
    let track: Track

    @EnvironmentObject private var account: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var creating = false
    @State private var busyPlaylistID: Int?
    @State private var statusMessage: String?
    @State private var showRefreshPlaylists = false

    private var isBusy: Bool { creating || busyPlaylistID != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let statusMessage {
                Text(statusMessage)
                    .font(Theme.Typography.secondary.weight(.medium))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Spacing.control)
                    .background(Theme.Surface.wash,
                                in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
                    .padding(.horizontal, Theme.Spacing.component)
                    .padding(.bottom, Theme.Spacing.control)
                    .accessibilityIdentifier("addToPlaylistStatus")
            }
            if showRefreshPlaylists {
                Button("刷新歌单列表") {
                    showRefreshPlaylists = false
                    Task { await account.refreshLibrary() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.horizontal, Theme.Spacing.component)
                .padding(.bottom, Theme.Spacing.control)
            }
            // Favorite panel: 我喜欢 and playlists in one place.
            Button {
                Task { await account.toggleLike(trackID: track.id) }
            } label: {
                HStack(spacing: Theme.Spacing.control) {
                    Image(systemName: account.isLiked(track.id) ? "heart.fill" : "heart")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(account.isLiked(track.id)
                                         ? AnyShapeStyle(Theme.accentText)
                                         : AnyShapeStyle(.secondary))
                        .frame(width: 48, height: 48)
                        .background(Theme.Surface.wash,
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
                    VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                        Text("我喜欢的音乐")
                            .font(Theme.Typography.body.weight(.medium))
                            .foregroundStyle(.primary)
                        Text(account.isLiked(track.id) ? "已收藏，点按取消" : "点按收藏")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if account.isLiked(track.id) {
                        Image(systemName: "checkmark")
                            .foregroundStyle(Theme.accentText)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Theme.Spacing.component)
            .padding(.bottom, Theme.Spacing.small)
            .accessibilityIdentifier("favoritePanelLikedRow")
            if account.createdPlaylists.isEmpty {
                // 空列表分两种：真没歌单，还是曲库没加载出来。后者显示
                // 错误文案 + 重试，而不是一句“还没有创建歌单”。
                if let libraryError = account.libraryErrorMessage {
                    ShelfErrorRow(message: libraryError,
                                  retry: { Task { await account.refreshLibrary() } },
                                  actionLabel: "刷新歌单列表")
                    .frame(maxWidth: .infinity)
                    .frame(height: 200)
                } else {
                    EmptyStateView(icon: "music.note.list", title: "还没有创建歌单")
                        .frame(height: 200)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: Theme.Spacing.small) {
                        ForEach(account.createdPlaylists) { playlist in
                            playlistRow(playlist)
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.component)
                    .padding(.vertical, Theme.Spacing.small)
                }
                #if os(macOS)
                .frame(height: 280)
                #endif
            }
            newPlaylistBar
        }
        #if os(macOS)
        .frame(width: 340)
        #endif
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
        // Sheets had no wallpaper at all (2026-12-06 sheet-wallpaper
        // leg). The ScrollView inside is transparent by default.
        .sheetWallpaperBackground()
    }

    /// Title plus the song being added, so the sheet says what is
    /// being collected before it asks where.
    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.control) {
            HStack {
                Text("收藏到歌单")
                    .font(Theme.Typography.sectionTitle)
                Spacer(minLength: 0)
                SheetCloseButton { dismiss() }
            }
            HStack(spacing: Theme.Spacing.control) {
                CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(120), animated: false)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous))
                VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                    Text(Formatters.mixedScriptSpaced(track.name))
                        .font(Theme.Typography.trackTitle)
                        .lineLimit(1)
                    Text(Formatters.mixedScriptSpaced(track.artistNames))
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.Spacing.control)
            .background(Theme.Surface.wash,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        }
        .padding(.horizontal, Theme.Spacing.component)
        .padding(.top, Theme.Spacing.group)
        .padding(.bottom, Theme.Spacing.small)
    }

    private func playlistRow(_ playlist: PlaylistSummary) -> some View {
        Button {
            add(to: playlist)
        } label: {
            HStack(spacing: Theme.Spacing.control) {
                CachedAsyncImage(url: playlist.coverURL?.resizedImageURL(120), animated: false)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous))
                VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                    Text(playlist.name)
                        .font(Theme.Typography.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("\(playlist.trackCount) 首")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if busyPlaylistID == playlist.id {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.accentText)
                }
            }
            .padding(Theme.Spacing.control)
            .background(Theme.Surface.wash,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        }
        .buttonStyle(.interactiveRow)
        // The sheet hands first responder to this row on
        // open, and macOS 27 draws its blue focus ring
        // there before a key has been pressed (#97).
        .noFocusRing()
        .disabled(isBusy)
    }

    private var newPlaylistBar: some View {
        HStack(spacing: Theme.Spacing.control) {
            HStack(spacing: Theme.Spacing.small) {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("新建歌单", text: $newName)
                    .textFieldStyle(.plain)
                    .onSubmit { createAndAdd() }
            }
            .padding(.horizontal, Theme.Spacing.control)
            .padding(.vertical, 11)
            .background(Theme.Surface.hairline,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            Button("创建并收藏") {
                createAndAdd()
            }
            .font(Theme.Typography.body.weight(.semibold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, Theme.Spacing.component)
            .padding(.vertical, 11)
            .background(Theme.accentGradient,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            .opacity(newName.trimmingCharacters(in: .whitespaces).isEmpty || isBusy ? 0.4 : 1)
            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || isBusy)
        }
        .padding(.horizontal, Theme.Spacing.component)
        .padding(.top, Theme.Spacing.small)
        .padding(.bottom, Theme.Spacing.component)
    }

    private func add(to playlist: PlaylistSummary) {
        guard !isBusy else { return }
        statusMessage = nil
        showRefreshPlaylists = false
        busyPlaylistID = playlist.id
        Task {
            defer { busyPlaylistID = nil }
            do {
                try await MusicAPI.playlistTracks(op: "add", playlistID: playlist.id, trackIDs: [track.id])
                await finishSuccess(playlistName: playlist.name)
            } catch {
                await finishFailure(error)
            }
        }
    }

    private func createAndAdd() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !isBusy else { return }
        statusMessage = nil
        showRefreshPlaylists = false
        creating = true
        Task {
            defer { creating = false }
            do {
                if let id = try await MusicAPI.createPlaylist(name: name, isPrivate: false) {
                    try await MusicAPI.playlistTracks(op: "add", playlistID: id, trackIDs: [track.id])
                    await finishSuccess(playlistName: name)
                }
            } catch {
                // 歌单可能其实已建（服务端已确认、只是回读慢）：给一个
                // “刷新歌单列表”按钮，别让用户直接再建一个重名的。
                await finishFailure(error, offersRefresh: true)
            }
        }
    }

    @MainActor
    private func finishSuccess(playlistName: String) async {
        let message = String(localized: "已收藏到「\(playlistName)」")
        // Dismiss first so the toast is not trapped behind this sheet or the
        // Now Playing cover (see #182).
        dismiss()
        ToastCenter.shared.show(message)
        await account.refreshLibrary()
    }

    @MainActor
    private func finishFailure(_ error: Error, offersRefresh: Bool = false) async {
        if PlaylistAddError.isAlreadyInPlaylist(error) {
            let message = String(localized: "歌单中已有此歌曲")
            dismiss()
            ToastCenter.shared.show(message)
            return
        }
        let message = error.localizedDescription
        statusMessage = message
        showRefreshPlaylists = offersRefresh
        ToastCenter.shared.show(message)
    }
}

enum PlaylistAddError {
    /// NetEase (and mirrored clients) report an already-present track with a
    /// business code or a Chinese/English "already exists" message.
    static func isAlreadyInPlaylist(_ error: Error) -> Bool {
        if case MusicAPIError.business(_, let message) = error,
           let message, looksLikeDuplicate(message) {
            return true
        }
        return looksLikeDuplicate(error.localizedDescription)
    }

    private static func looksLikeDuplicate(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return text.contains("重复")
            || text.contains("已存在")
            || text.contains("已在歌单")
            || lowered.contains("already")
            || lowered.contains("duplicate")
    }
}
