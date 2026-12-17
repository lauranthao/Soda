import SwiftUI

/// Smart Playlist list + detail (Phase 5, 0.2.0).
///
/// The list shows every saved rule set with its live match count; the
/// detail shows the rules as chips and the matching tracks in the shared
/// `TrackListView` (same row style and missing-cover placeholder as
/// every other song list). Playing uses `source: .none, context: nil`:
/// a smart playlist is a dynamic local list, not a reloadable place,
/// so no `PlayContext` kind fits it and nothing is recorded as a place.
///
/// Deleting here deletes only the rule record — tracks, downloads and
/// local audio files are untouched (see `SmartPlaylistStore`).
struct SmartPlaylistListView: View {
    @ObservedObject private var store = SmartPlaylistStore.shared
    @EnvironmentObject private var settings: SettingsManager

    /// The draft being edited, or a fresh draft for "new". Editing a
    /// draft never touches the saved playlist until Save.
    @State private var editingDraft: SmartPlaylist?
    @State private var pendingDelete: SmartPlaylist?

    var body: some View {
        Group {
            if store.playlists.isEmpty {
                #if os(iOS)
                // Big title + avatar on the 24pt content edge (see
                // PageTitleHeader). The empty state below fills the
                // remaining space; the button stays at the bottom.
                PageTitleHeader(title: "智能歌单")
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.top, Theme.Layout.pageTopPadding)
                #endif
                EmptyStateView(
                    icon: "wand.and.stars",
                    title: "还没有智能歌单",
                    subtitle: "按规则自动收集歌曲，比如「最近 7 天播放过的歌」或「时长超过 5 分钟的歌」。")
                VStack {
                    Button("新建智能歌单") {
                        editingDraft = SmartPlaylist(name: "", rules: [])
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, Theme.Spacing.group)
            } else {
                List {
                    #if os(iOS)
                    // Big title + avatar on the 24pt content edge (see
                    // PageTitleHeader); the row scrolls with the list
                    // like every other browsing page's title. Separator
                    // hidden: the title is chrome, not a row. The whole
                    // 28pt section gap below it lives in this row: the
                    // first playlist row has no top padding of its own.
                    PageTitleHeader(title: "智能歌单")
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: Theme.Layout.pageTopPadding,
                                                  leading: Theme.Layout.contentInset,
                                                  bottom: Theme.Layout.sectionSpacing,
                                                  trailing: Theme.Layout.contentInset))
                    #endif
                    ForEach(SmartPlaylist.sorted(store.playlists, by: settings.smartPlaylistSort, matches: store.matches)) { playlist in
                        NavigationLink(value: Destination.smartPlaylist(playlist.id)) {
                            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                                Text(playlist.name)
                                    .font(Theme.Typography.trackTitle)
                                    .lineLimit(1)
                                Text("\(playlist.summary) · \(store.matches[playlist.id]?.count ?? 0) 首")
                                    .font(Theme.Typography.secondary)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .listRowBackground(Color.clear)
                        .contextMenu {
                            Button("编辑") {
                                editingDraft = playlist
                            }
                            Button("删除", role: .destructive) {
                                pendingDelete = playlist
                            }
                        }
                    }
                }
                .listStyle(.plain)
                // List 默认是不透明底，会盖住身后的壁纸（2026-12-06，播客搜索同款
                // 问题）。去底 + 行透明，整页透出壁纸。
                .scrollContentBackground(.hidden)
            }
        }
        // No system title on iOS: the big title is the in-content
        // PageTitleHeader above (chen 2026-12-02: a small title next to
        // the big one reads the name twice at rest). macOS keeps the
        // title: the desktop band reads it from the window title.
        #if os(macOS)
        .navigationTitle("智能歌单")
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    editingDraft = SmartPlaylist(name: "", rules: [])
                } label: {
                    Label("新建智能歌单", systemImage: "plus")
                }
            }
        }
        .sheet(item: $editingDraft) { draft in
            SmartPlaylistEditor(playlist: draft, isNew: store.playlist(id: draft.id) == nil) { saved in
                store.savePlaylist(saved)
            } onDelete: {
                if store.playlist(id: draft.id) != nil {
                    store.deletePlaylist(draft)
                }
            }
        }
        .confirmationDialog(
            "删除智能歌单",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let playlist = pendingDelete {
                    store.deletePlaylist(playlist)
                }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除这条规则，不会删除任何歌曲。")
        }
        .task {
            await store.refresh()
            await loadRecents()
        }
    }

    /// Same guards as the library's recents shelf: a cookie is required
    /// and QQ has no recents endpoint. The store merges the list into
    /// its candidates; it never fetches it itself.
    private func loadRecents() async {
        let account = AccountStore.shared
        guard account.hasAuthCookie, account.provider != .qq else { return }
        guard let plays = try? await MusicAPI.recentSongs() else { return }
        store.applyRecents(plays)
    }
}

/// One smart playlist: its rules as chips, then the matching tracks.
/// The list is dynamic — an empty result is a state, not an error, so
/// it gets an explicit hint instead of a blank page.
struct SmartPlaylistDetailView: View {
    let playlistID: UUID

    @ObservedObject private var store = SmartPlaylistStore.shared
    @State private var editingDraft: SmartPlaylist?
    @State private var showDeleteConfirm = false

    private var playlist: SmartPlaylist? { store.playlist(id: playlistID) }
    private var tracks: [Track] { store.matches[playlistID] ?? [] }

    var body: some View {
        Group {
            if let playlist {
                detail(playlist)
            } else {
                EmptyStateView(
                    icon: "music.note.list",
                    title: "歌单不存在",
                    subtitle: "这个智能歌单可能已被删除。")
            }
        }
        // No system title on iOS: the big title is the in-content
        // PageTitleHeader above (chen 2026-12-02: a small title next to
        // the big one reads the name twice at rest). macOS keeps the
        // title: the desktop band reads it from the window title.
        #if os(macOS)
        .navigationTitle(playlist?.name ?? "智能歌单")
        #endif
        .toolbar {
            if playlist != nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("编辑规则") {
                            editingDraft = playlist
                        }
                        Button("删除智能歌单", role: .destructive) {
                            showDeleteConfirm = true
                        }
                    } label: {
                        Label("更多", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
        .sheet(item: $editingDraft) { draft in
            SmartPlaylistEditor(playlist: draft, isNew: false) { saved in
                store.savePlaylist(saved)
            } onDelete: {
                store.deletePlaylist(draft)
            }
        }
        .confirmationDialog(
            "删除智能歌单",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let playlist {
                    store.deletePlaylist(playlist)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除这条规则，不会删除任何歌曲。")
        }
        .task {
            await store.refresh()
        }
    }

    @ViewBuilder
    private func detail(_ playlist: SmartPlaylist) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.group) {
                #if os(iOS)
                // Big title + avatar on the 24pt content edge (see
                // PageTitleHeader). The outer stack's top padding is
                // the page-top padding (4pt iOS / 16pt macOS), so the
                // title needs no padding of its own.
                PageTitleHeader(title: playlist.name)
                    .padding(.horizontal, Theme.Layout.contentInset)
                #endif
                VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                    Text(playlist.summary)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                    // Rule chips, one quiet capsule per rule.
                    VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                        ForEach(playlist.rules) { rule in
                            Text(rule.summary)
                                .font(Theme.Typography.secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Theme.Surface.wash, in: Capsule())
                                .overlay(Capsule().strokeBorder(Theme.Surface.hairline, lineWidth: 0.5))
                        }
                    }
                    HStack(spacing: Theme.Spacing.component) {
                        DetailPlayButton(disabled: tracks.isEmpty) {
                            PlayerService.shared.play(tracks: tracks, source: .none)
                        }
                        Text("\(tracks.count) 首")
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(.secondary)
                    }
                }
                // 24pt group spacing + this 4pt = the 28pt section gap
                // below the title that every browsing page uses.
                .padding(.top, Theme.Spacing.tight)
                .padding(.horizontal, Theme.Layout.contentInset)

                if tracks.isEmpty {
                    EmptyStateView(
                        icon: "music.note.list",
                        title: "没有匹配的歌曲",
                        subtitle: "没有歌曲符合这些规则。试试放宽条件，或先播放几首歌再回来。")
                    .padding(.top, Theme.Spacing.group)
                } else {
                    TrackListView(tracks: tracks, style: .full, source: .none)
                }
            }
            // Page-top padding (4pt iOS / 16pt macOS): on iOS it is the
            // title's top inset; on macOS it is the content's top
            // inset, unchanged from the 16pt it had before.
            .padding(.top, Theme.Layout.pageTopPadding)
        }
    }
}
