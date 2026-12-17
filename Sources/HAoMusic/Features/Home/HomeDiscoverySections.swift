// Renders the current platform's home slots from HomeDiscoveryModel,
// in the platform's own order, with HAo shelves. Slots the platform left
// out (e.g. a Bodian module) render nothing; login-gated slots show a
// login prompt when signed out.
import SwiftUI

struct HomeDiscoverySections: View {
    @ObservedObject var model: HomeDiscoveryModel
    let provider: MusicProvider
    let isLoggedIn: Bool
    let onLogin: () -> Void
    let playPlaylist: (Int) -> Void
    // Same navigation environment HomeView uses (IOSMainWindow provides
    // it to every home tab, including QishuiHomeView which shares this view).
    @Environment(\.openDestination) private var openDestination

    var body: some View {
        ForEach(provider.homeDiscoverySlots, id: \.self) { slot in
            section(slot)
        }
    }

    @ViewBuilder
    private func section(_ slot: HomeDiscoverySlot) -> some View {
        if slot.requiresLogin(on: provider), !isLoggedIn {
            HomeLoginPrompt(title: LocalizedStringKey(slot.title),
                            message: "登录后查看",
                            onLogin: onLogin)
        } else if let content = model.contents[slot], !content.isEmpty {
            switch content {
            case .playlists(let lists): playlistShelf(title: slot.title, lists: lists)
            case .songs(let songs): songShelf(title: slot.title, songs: songs)
            }
        } else if model.failedSlots.contains(slot) {
            VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                SectionHeader(title: LocalizedStringKey(slot.title), largeTitle: true)
                    .padding(.horizontal, Theme.Layout.contentInset)
                ShelfErrorRow(message: String(localized: "网络连接失败")) { Task { await model.load(loggedIn: isLoggedIn, force: true) } }
            }
        } else if model.loadingSlots.contains(slot) {
            switch slot {
            case .trending, .regional, .encounterSongs, .similarSongs:
                VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                    SectionHeader(title: LocalizedStringKey(slot.title), largeTitle: true)
                        .padding(.horizontal, Theme.Layout.contentInset)
                    SongRowsSkeleton()
                }
            default:
                // Title bar matches the real 22pt section-title line
                // (≈ 28), so the shelf does not jump when it lands.
                SkeletonShelf(cardSize: 160, rowHeight: Theme.Layout.coverShelfHeight, titleHeight: 28)
                    .padding(.horizontal, Theme.Layout.contentInset)
            }
        } else {
            // The slot exists on this platform but came back empty — and it
            // is neither loading nor failed. Slots the platform left out
            // never reach here: ForEach only iterates
            // provider.homeDiscoverySlots.
            if slot.showsSongRows {
                VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                    SectionHeader(title: LocalizedStringKey(slot.title), largeTitle: true)
                        .padding(.horizontal, Theme.Layout.contentInset)
                    ShelfEmptyRow(title: "暂无歌曲")
                }
            } else {
                VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                    SectionHeader(title: LocalizedStringKey(slot.title), largeTitle: true)
                        .padding(.horizontal, Theme.Layout.contentInset)
                    EmptyStateView(icon: slot == .radios ? "radio" : "music.note.list",
                                   title: LocalizedStringKey(slot == .radios ? "暂无电台" : "暂无歌单"))
                }
            }
        }
    }

    private func playlistShelf(title: String, lists: [PlaylistSummary]) -> some View {
        Shelf(title: LocalizedStringKey(title), largeTitle: true, rowHeight: Theme.Layout.coverShelfHeight) {
            ForEach(Array(lists.prefix(12).enumerated()), id: \.element.id) { index, playlist in
                NavigationLink(value: Destination.playlist(playlist.id, nil)) {
                    CoverCardBody(
                        coverURL: playlist.coverURL?.resizedImageURL(384),
                        coverFlight: true,
                        title: playlist.name,
                        subtitle: playlist.copywriter,
                        playCount: playlist.playCount,
                        titleLineLimit: Theme.Layout.shelfTitleLineLimit,
                        titleFont: Theme.Typography.homeCardTitle
                    ) {
                        playPlaylist(playlist.id)
                    }
                }
                .buttonStyle(.plain)
                .staggeredAppearance(index: index, id: "home-slot-\(playlist.id)")
            }
        }
    }

    /// Songs per column, columns scrolling horizontally — same shape as the
    /// NetEase song shelves (three songs per column).
    private func songShelf(title: String, songs: [Track]) -> some View {
        let tracks = Array(songs.prefix(30))
        let columns = stride(from: 0, to: tracks.count, by: 3)
            .map { Array(tracks[$0..<min($0 + 3, tracks.count)]) }
        let width = Platform.screenWidth
        let columnWidth = Theme.Layout.songShelfColumnWidth(availableWidth: width)
        return VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
            SectionHeader(title: LocalizedStringKey(title),
                          action: { openDestination(.aggregateHomeSection(.songs(provider: provider, title: title))) },
                          largeTitle: true)
                .padding(.horizontal, Theme.Layout.contentInset)
            SectionShelfScroll(edgeInset: Theme.Layout.trackListInset) {
                ForEach(columns.indices, id: \.self) { index in
                    TrackListView(tracks: columns[index], style: .compact, source: .none)
                        .frame(width: columnWidth)
                }
            }
        }
    }
}

/// The login-gated slot block: icon + title
/// + message + the primary capsule button, at least 160pt tall.
/// Replaces the old inline "登录后查看" + borderless 登录 text, whose tap
/// target was ~20pt. Shared with QishuiHomeView.
struct HomeLoginPrompt: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let onLogin: () -> Void

    var body: some View {
        VStack(spacing: Theme.Spacing.component) {
            EmptyStateDisc(icon: "person.crop.circle")
            Text(title)
                .font(Theme.Typography.emptyTitle)
                .tracking(-0.3)
            Text(message)
                .font(Theme.Typography.secondary)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("登录", action: onLogin)
                .buttonStyle(.primaryCapsule)
                .frame(minHeight: Theme.Layout.minTouchTarget)
        }
        .frame(maxWidth: .infinity, minHeight: 160)
        .padding(Theme.Spacing.group)
        .background(Theme.Surface.cardFill,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
        .themeShadow(Theme.Shadow.card)
        .padding(.horizontal, Theme.Layout.contentInset)
    }
}
