import SwiftUI
import UniformTypeIdentifiers

/// 本地音乐：已拷进 Documents/LocalMusic 的音频文件，不用登录、不用联网就能听。
/// 只播 iPhone 原生能解的格式；行上不挂下载、喜欢按钮，长按菜单只留播放、下一首播放、移除。

struct LocalMusicView: View {
    @ObservedObject private var store = LocalMusicStore.shared
    private let player = PlayerService.shared
    @StateObject private var filePicker = FilePicker()

    @State private var tab: LocalMusicTab = .songs
    @State private var sort: LocalMusicSort = .recentlyAdded
    @State private var searchText = ""
    @State private var isSearchFocused = false
    @State private var isSelecting = false
    @State private var selectedIDs: Set<Int> = []
    @State private var confirmRemoval = false
    @State private var pendingRemoval: Set<Int> = []
    @State private var confirmClearAll = false
    @State private var importTask: Task<Void, Never>?

    /// Scroll position for the root ScrollView (pop-back jump): the
    /// `.scrollPosition` anchor (build 3) did not hold on device, so
    /// the page keeps its offset at the UIKit level instead — see
    /// ScrollOffsetKeeper.
    @StateObject private var offsetKeeper = ScrollOffsetKeeper()

    private var query: String? { TrackSearch.query(searchText) }
    private var isSearching: Bool { query != nil }

    private var sortedTracks: [Track] {
        switch sort {
        case .recentlyAdded:
            return store.tracks
        case .songName:
            return store.tracks.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .albumName:
            return store.tracks.sorted { $0.album.name.localizedCaseInsensitiveCompare($1.album.name) == .orderedAscending }
        case .artistName:
            return store.tracks.sorted { $0.artistNames.localizedCaseInsensitiveCompare($1.artistNames) == .orderedAscending }
        }
    }

    private var searchedTracks: [Track] {
        guard let query else { return sortedTracks }
        return sortedTracks.filter { TrackSearch.matches($0, query: query) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                #if os(iOS)
                // Big title + avatar on the 24pt content edge (see
                // PageTitleHeader); the title header carries the page-top
                // padding now, so the header rows below drop their own.
                PageTitleHeader(title: "本地音乐")
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.top, Theme.Layout.pageTopPadding)
                #endif
                if isSelecting { selectionHeader } else { header }

                searchField
                    .padding(.horizontal, Theme.Layout.contentInset)

                Picker("", selection: $tab) {
                    ForEach(LocalMusicTab.allCases) { tab in
                        Text(LocalizedStringKey(tab.rawValue)).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, Theme.Layout.contentInset)

                if isSearching {
                    SongSearchSummary(count: searchedTracks.count, isSettled: true, onClear: { searchText = "" }, horizontalPadding: Theme.Layout.contentInset)
                }

                if store.tracks.isEmpty {
                    VStack(spacing: Theme.Spacing.component) {
                        EmptyStateView(icon: "music.note", title: "还没有本地歌曲",
                                       subtitle: "导入音频文件，或把文件放进“文件 App > 我的 iPhone > HAo Music > LocalMusic”文件夹")
                        Button(action: startImport) {
                            Label("导入歌曲", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(.primaryCapsule)
                    }
                    .frame(minHeight: DownloadedMusicView.stateMinHeight)
                } else if isSearching {
                    trackRows(searchedTracks)
                } else {
                    switch tab {
                    case .songs:
                        songsTab
                    case .albums:
                        albumsTab
                    case .artists:
                        artistsTab
                    }
                }

                folderHint
                PlayerClearanceSpacer()
                    .padding(.bottom, Theme.Layout.pageBottomPadding)
            }
            .scrollOffsetKeeping(keeper: offsetKeeper)
        }
        // No system title on iOS: the big title is the in-content
        // PageTitleHeader above (chen 2026-12-02: a small title next to
        // the big one reads the name twice at rest). macOS keeps the
        // title: the desktop band reads it from the window title.
        #if os(macOS)
        .navigationTitle("本地音乐")
        #endif
        .filePickerHost(filePicker)
        .onAppear { store.refresh() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(isSelecting ? String(localized: "完成") : String(localized: "选择")) {
                    selectedIDs = []
                    isSelecting.toggle()
                }
                .disabled(!isSelecting && store.tracks.isEmpty)
                .accessibilityIdentifier("select-local-music")
            }
        }
        .onChange(of: store.tracks.map(\.id)) { ids in
            selectedIDs.formIntersection(ids)
            if ids.isEmpty { isSelecting = false }
        }
        .alert("移除所选的 \(pendingRemoval.count) 首本地歌曲？", isPresented: $confirmRemoval) {
            Button("移除", role: .destructive) { removePending() }
            Button("取消", role: .cancel) { pendingRemoval = [] }
        } message: {
            Text(removalMessage(for: pendingRemoval))
        }
        .alert("清空全部本地歌曲？", isPresented: $confirmClearAll) {
            Button("全部移除", role: .destructive) { clearAll() }
            Button("取消", role: .cancel) {}
        } message: {
            Text((store.importProgress != nil ? "正在导入，将取消剩余导入。\n" : "")
                 + removalMessage(for: Set(store.tracks.map(\.id))))
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.control) {
            summaryCard
            HStack(spacing: Theme.Spacing.small) {
                importButton
                if store.importProgress != nil {
                    Button(action: { importTask?.cancel() }) {
                        HStack(spacing: Theme.Spacing.small) {
                            Image(systemName: "xmark")
                            Text("取消")
                        }
                    }
                    .buttonStyle(.smallCapsule())
                    .accessibilityIdentifier("cancel-local-music-import")
                }
                NavigationLink(destination: LocalMusicRecentView()) {
                    HStack(spacing: Theme.Spacing.small) {
                        Image(systemName: "clock")
                        Text("最近播放")
                    }
                }
                .buttonStyle(.smallCapsule())
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Layout.contentInset)
        #if os(macOS)
        // iOS drops this: the in-content "本地音乐" title header above
        // carries the page-top padding there.
        .padding(.top, Theme.Layout.sectionHeaderSpacing)
        #endif
    }

    /// Library summary over an accent gradient: counts, total time,
    /// and the two whole-library plays. The page's one colored block;
    /// everything below stays quiet.
    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            HStack(spacing: Theme.Spacing.group) {
                summaryStat(value: store.tracks.count, label: "首歌曲")
                summaryStat(value: store.albums.count, label: "张专辑")
                summaryStat(value: store.artists.count, label: "位歌手")
                Spacer(minLength: 0)
                Image(systemName: "music.note.list")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(Color.white.opacity(0.16), in: Circle())
                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            }
            HStack(spacing: Theme.Spacing.small) {
                Button {
                    player.play(tracks: sortedTracks, source: .none)
                } label: {
                    Label("播放全部", systemImage: "play.fill")
                }
                .buttonStyle(.smallCapsule(.onAccent))
                .disabled(sortedTracks.isEmpty)
                Button {
                    player.play(tracks: sortedTracks.shuffled(), source: .none)
                } label: {
                    Label("随机播放", systemImage: "shuffle")
                }
                .buttonStyle(.smallCapsule(.onAccentQuiet))
                .disabled(sortedTracks.isEmpty)
                Spacer(minLength: 0)
                if let totalDurationText {
                    Text(totalDurationText)
                        .font(Theme.Typography.caption.weight(.medium))
                        .foregroundStyle(Theme.OnDark.primary)
                        .monospacedDigit()
                }
            }
        }
        .padding(Theme.Spacing.component)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentGradient,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        .themeShadow(Theme.Shadow.accent)
    }

    private func summaryStat(value: Int, label: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
            Text(String(value))
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .tracking(-0.5)
                .foregroundStyle(.white)
                .monospacedDigit()
            Text(label)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.OnDark.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var totalDurationText: String? {
        let minutes = store.tracks.reduce(0) { $0 + $1.durationMS } / 60_000
        guard minutes > 0 else { return nil }
        if minutes >= 60 {
            return String(localized: "共 \(minutes / 60) 小时 \(minutes % 60) 分钟")
        }
        return String(localized: "共 \(minutes) 分钟")
    }

    private var importButton: some View {
        Button(action: startImport) {
            HStack(spacing: Theme.Spacing.small) {
                Image(systemName: "square.and.arrow.down")
                if let progress = store.importProgress {
                    Text("正在导入 \(progress.done)/\(progress.total)")
                        .monospacedDigit()
                } else {
                    Text("导入")
                }
            }
        }
        .buttonStyle(.smallCapsule())
        .accessibilityIdentifier("import-local-music")
    }

    /// The tracks "全选" operates on: exactly the rows on screen right now.
    /// Searching shows `searchedTracks` while the old code still selected
    /// `sortedTracks` (the whole library), so a search for two songs and
    /// "全选 → 移除" deleted everything. The albums/artists tabs show group
    /// cards, not song rows, so there is no visible list to select there
    /// and 全选 stays empty rather than silently taking the whole library.
    private var selectionVisibleTracks: [Track] {
        if isSearching { return searchedTracks }
        guard tab == .songs else { return [] }
        return sortedTracks
    }

    private var selectionHeader: some View {
        HStack(spacing: Theme.Spacing.control) {
            Text("已选择 \(selectedIDs.count) 首")
                .font(Theme.Typography.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
            Spacer(minLength: Theme.Spacing.small)
            let ids = Set(selectionVisibleTracks.map(\.id))
            let allSelected = !ids.isEmpty && ids.isSubset(of: selectedIDs)
            Button(allSelected ? String(localized: "取消全选") : String(localized: "全选")) {
                selectedIDs = allSelected ? [] : ids
            }
            .keyboardShortcut("a", modifiers: .command)
            .accessibilityIdentifier("select-all-local-music")
            .disabled(ids.isEmpty)
            Button("移除", role: .destructive) {
                pendingRemoval = selectedIDs.intersection(Set(store.tracks.map(\.id)))
                confirmRemoval = true
            }
            .foregroundStyle(Theme.destructiveText)
            .disabled(selectedIDs.isEmpty)
            .accessibilityIdentifier("remove-selected-local-music")
            Button("清空全部", role: .destructive) {
                confirmClearAll = true
            }
            .foregroundStyle(Theme.destructiveText)
            .disabled(store.tracks.isEmpty)
        }
        .font(Theme.Typography.caption.weight(.medium))
        .buttonStyle(.borderless)
        .padding(.horizontal, Theme.Layout.contentInset)
        #if os(macOS)
        // iOS drops this: the in-content "本地音乐" title header above
        // carries the page-top padding there.
        .padding(.top, Theme.Layout.sectionHeaderSpacing)
        #endif
    }

    // MARK: - Search

    @ViewBuilder
    private var searchField: some View {
        #if os(iOS)
        ListSearchBar(text: $searchText, isFocused: $isSearchFocused,
                      placeholder: String(localized: "搜索本地歌曲"),
                      hint: String(localized: "按歌名、歌手或专辑搜索"),
                      identifier: "localMusicSearch") {
            searchText = ""
            isSearchFocused = false
        }
        #else
        ListFilterField(placeholder: "搜索本地歌曲", text: $searchText, width: nil)
        #endif
    }

    // MARK: - Tabs

    private var songsTab: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            sortMenu
                .padding(.horizontal, Theme.Layout.contentInset)
            trackRows(sortedTracks)
        }
    }

    private var albumsTab: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            ForEach(store.albums, id: \.name) { group in
                NavigationLink(destination: LocalMusicGroupView(kind: .album, initialTitle: group.name, trackIDs: group.tracks.map(\.id))) {
                    groupCard(name: group.name, count: group.tracks.count, icon: "square.stack")
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(.horizontal, Theme.Layout.contentInset)
    }

    private var artistsTab: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            ForEach(store.artists, id: \.name) { group in
                NavigationLink(destination: LocalMusicGroupView(kind: .artist, initialTitle: group.name, trackIDs: group.tracks.map(\.id))) {
                    groupCard(name: group.name, count: group.tracks.count, icon: "music.microphone")
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(.horizontal, Theme.Layout.contentInset)
    }

    private func groupCard(name: String, count: Int, icon: String) -> some View {
        HStack(spacing: Theme.Spacing.control) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 48, height: 48)
                .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                        .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(Theme.Shadow.accent)
            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                Text(name)
                    .font(Theme.Typography.trackTitle)
                    .tracking(-0.2)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("\(count) 首")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: Theme.Spacing.small)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(Theme.Spacing.control)
        .background(Theme.Surface.cardFill,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        .themeShadow(Theme.Shadow.cover)
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name)，\(count) 首")
    }

    private var sortMenu: some View {
        Menu {
            ForEach(LocalMusicSort.allCases) { option in
                Button {
                    sort = option
                } label: {
                    Label(option.rawValue, systemImage: sort == option ? "checkmark" : "")
                }
            }
        } label: {
            HStack(spacing: Theme.Spacing.micro) {
                Image(systemName: "arrow.up.arrow.down")
                Text(sort.rawValue)
            }
            .font(Theme.Typography.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.Spacing.control)
            .frame(height: Theme.Layout.capsuleButtonHeight)
            .background(Theme.Surface.wash, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            .themeShadow(Theme.Shadow.cover)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("排序方式")
    }

    // MARK: - Rows

    private func trackRows(_ tracks: [Track]) -> some View {
        LazyVStack(spacing: 1) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                LocalTrackRow(
                    track: track,
                    index: index + 1,
                    queue: tracks,
                    isSelecting: isSelecting,
                    isSelected: selectedIDs.contains(track.id),
                    onToggleSelect: { toggleSelect(track) },
                    onRemove: { requestRemoval($0) }
                )
            }
        }
        .padding(.horizontal, Theme.Layout.contentInset - 10)
    }

    private var folderHint: some View {
        HStack(spacing: Theme.Spacing.control) {
            Image(systemName: "folder.fill")
                .font(.system(size: 16))
                .foregroundStyle(Theme.accentText)
            Text("歌放在 文件 App > 我的 iPhone > HAo Music > LocalMusic，放进去打开就有")
                .font(Theme.Typography.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.control)
        .background(Theme.Surface.cardFill,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        .themeShadow(Theme.Shadow.cover)
        .padding(.horizontal, Theme.Layout.contentInset)
        .padding(.top, Theme.Spacing.small)
    }

    // MARK: - Actions

    private func toggleSelect(_ track: Track) {
        if selectedIDs.contains(track.id) { selectedIDs.remove(track.id) }
        else { selectedIDs.insert(track.id) }
    }

    private func requestRemoval(_ track: Track) {
        pendingRemoval = [track.id]
        confirmRemoval = true
    }

    private func removePending() {
        let ids = pendingRemoval
        guard !ids.isEmpty else { return }
        let note = movePlaybackOffDeletedTracks(ids)
        let failed = store.delete(ids: ids)
        selectedIDs.subtract(ids)
        pendingRemoval = []
        if !failed.isEmpty {
            ToastCenter.shared.show("\(failed.count) 首未能删除，已保留在曲库")
        } else if let note {
            ToastCenter.shared.show(note)
        }
    }

    private func clearAll() {
        // An import still running would write the just-cleared songs back:
        // stop the batch first (its in-flight copy drops its file instead
        // of appending), then delete. The confirm alert's message already
        // says the import will be cancelled when one is running.
        if store.importProgress != nil {
            importTask?.cancel()
            store.cancelImport()
        }
        // Every track in the queue is being deleted, so there is no next
        // track to advance to: stop playback outright instead.
        var note: String? = nil
        if let current = player.currentTrack, LocalMusicStore.shared.isLocal(current.id) {
            player.pause()
            note = String(localized: "正在播放的歌曲已停止")
        }
        let failed = store.delete(ids: Set(store.tracks.map(\.id)))
        selectedIDs = []
        isSelecting = false
        if !failed.isEmpty {
            ToastCenter.shared.show("\(failed.count) 首未能删除，已保留在曲库")
        } else if let note {
            ToastCenter.shared.show(note)
        }
    }

    private func startImport() {
        if store.importProgress != nil {
            ToastCenter.shared.show(String(localized: "正在导入本地歌曲，请稍候"))
            return
        }
        filePicker.present(contentTypes: [.audio, .data], asCopy: true, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                guard !urls.isEmpty else { return }
                // Kept so the header's 取消 button can stop the batch: the
                // store checks Task.isCancelled between files and inside the
                // copy loop, and reports the partial result.
                importTask = Task {
                    let report = await store.importFiles(urls)
                    reportImport(report)
                    importTask = nil
                }
            case .failure(let error):
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    private func reportImport(_ report: ImportResult) {
        var parts: [String] = []
        if report.imported > 0 {
            parts.append("已导入 \(report.imported) 首")
        }
        if report.duplicates > 0 {
            if report.duplicateNames.isEmpty {
                parts.append("\(report.duplicates) 首已存在")
            } else {
                let shown = report.duplicateNames.prefix(3).joined(separator: "、")
                let extra = report.duplicateNames.count > 3 ? "等 \(report.duplicateNames.count) 首" : ""
                parts.append("已存在：\(shown)\(extra)")
            }
        }
        if !report.unsupported.isEmpty {
            parts.append("不支持：\(report.unsupported.joined(separator: "、"))")
        }
        if !report.unreadable.isEmpty {
            parts.append("无法读取：\(report.unreadable.joined(separator: "、"))")
        }
        if parts.isEmpty {
            ToastCenter.shared.show(String(localized: "没有导入任何歌曲"))
        } else {
            ToastCenter.shared.show(parts.joined(separator: "；"))
        }
    }
}

/// If the track now playing is among the ids about to be deleted, move
/// playback off it before the file goes: advance to the next track when
/// that lands on a different song, otherwise pause. The file is deleted
/// immediately afterwards, so a paused item must not be resumed onto a
/// missing file — the caller toasts the returned note so the user knows
/// playback moved or stopped. Returns nil when playback was untouched.
/// (No lease like the download side exists for local files; whether an
/// already-open AVPlayer item would have survived to the end of the song
/// is a real-device question — see the W4 report.)
/// Free function outside the @MainActor View, so it needs the annotation
/// itself: it reads PlayerService.currentTrack and calls next()/pause().
@MainActor
private func movePlaybackOffDeletedTracks(_ ids: Set<Int>) -> String? {
    let player = PlayerService.shared
    guard let current = player.currentTrack,
          ids.contains(current.id),
          LocalMusicStore.shared.isLocal(current.id) else { return nil }
    let before = current.id
    player.next()
    if player.currentTrack?.id != before {
        return String(localized: "正在播放的歌曲已切到下一首")
    }
    player.pause()
    return String(localized: "正在播放的歌曲已停止")
}

/// Confirm-dialog body for a deletion: the first few song names, so the
/// user can see the scope instead of only a count, plus the warning that
/// the files leave the phone.
/// Free function outside the @MainActor View: annotated for the same
/// reason (it reads LocalMusicStore.tracks).
@MainActor
private func removalMessage(for ids: Set<Int>) -> String {
    let names = LocalMusicStore.shared.tracks.filter { ids.contains($0.id) }.map(\.name)
    guard !names.isEmpty else { return "文件会从手机上删除。" }
    let shown = names.prefix(3).joined(separator: "、")
    let extra = names.count > 3 ? "等 \(names.count) 首" : ""
    return "\(shown)\(extra)\n文件会从手机上删除。"
}

private enum LocalMusicTab: String, CaseIterable, Identifiable {
    case songs = "歌曲"
    case albums = "专辑"
    case artists = "歌手"

    var id: String { rawValue }
}

private enum LocalMusicSort: String, CaseIterable, Identifiable {
    case recentlyAdded = "最近添加"
    case songName = "歌名"
    case albumName = "专辑名"
    case artistName = "歌手名"

    var id: String { rawValue }
}

/// One local track row: tap plays from its list, long-press only offers
/// play / play-next / remove. No download or like affordance lives here.
private struct LocalTrackRow: View {
    let track: Track
    let index: Int
    let queue: [Track]
    var isSelecting: Bool = false
    var isSelected: Bool = false
    var onToggleSelect: (() -> Void)? = nil
    var onRemove: ((Track) -> Void)? = nil

    private let player = PlayerService.shared
    private let store = LocalMusicStore.shared

    private var isCurrent: Bool { player.currentTrack?.id == track.id }

    /// Local files carry no cover art in the index, so the tile is a
    /// designed placeholder: an accent-derived gradient picked by the track id
    /// (stable per song) with a note glyph. The playing song swaps
    /// the glyph for a speaker badge.
    private var artworkTile: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous)
                .fill(LinearGradient(colors: Self.tilePalette[abs(track.id) % Self.tilePalette.count],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: isCurrent ? "speaker.wave.2.fill" : "music.note")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
        }
        .frame(width: Theme.Layout.trackArtworkSize, height: Theme.Layout.trackArtworkSize)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous)
                .strokeBorder(isCurrent ? AnyShapeStyle(Theme.accent.opacity(0.55))
                                        : AnyShapeStyle(Theme.Surface.glassRim),
                              lineWidth: isCurrent ? 1.5 : 0.5))
        .themeShadow(Theme.Shadow.cover)
        .accessibilityHidden(true)
    }

    /// Accent-derived tile shades: stable per song, but the whole
    /// shelf stays in the chosen accent family instead of a
    /// rainbow of unrelated hues.
    private static var tilePalette: [[Color]] {
        [
            [Theme.accent.lighter(by: 0.18), Theme.accentDeep],
            [Theme.accent, Theme.accent.darker(by: 0.28)],
            [Theme.accent.lighter(by: 0.32), Theme.accent.darker(by: 0.12)],
            [Theme.accent.darker(by: 0.10), Theme.accentDeep.darker(by: 0.18)],
        ]
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.control) {
            if isSelecting {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(isSelected ? Theme.accentText : Color.secondary)
                    .frame(width: Theme.Layout.trackArtworkSize)
            } else {
                artworkTile
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                Text(track.name)
                    .font(Theme.Typography.trackTitle)
                    .tracking(-0.2)
                    .foregroundStyle(isCurrent ? Theme.accentText : .primary)
                    .lineLimit(1)
                if !track.artistNames.isEmpty {
                    Text(track.artistNames)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: Theme.Spacing.small)

            if track.durationMS > 0 {
                Text(Formatters.duration(track.duration))
                    .font(Theme.Typography.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, Theme.Spacing.small)
        .padding(.horizontal, Theme.Spacing.small)
        .contentShape(Rectangle())
        .background {
            if isCurrent {
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .fill(Theme.Surface.currentRowWash)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                            .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(Theme.accentGradient)
                            .frame(width: 3, height: 28)
                            .padding(.leading, 3)
                    }
            } else if isSelected {
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .fill(Theme.accent.opacity(0.07))
            }
        }
        .onTapGesture {
            if isSelecting {
                onToggleSelect?()
            } else {
                player.play(tracks: queue, source: .none, startAt: track)
            }
        }
        .contextMenu {
            Button("播放") {
                player.play(tracks: queue, source: .none, startAt: track)
            }
            Button("下一首播放") {
                player.addToPlayNext(track)
            }
            if track.durationMS == 0 {
                Button("重新读取信息") {
                    Task { await store.retryMetadata(for: track.id) }
                }
            }
            Button("移除", role: .destructive) {
                onRemove?(track)
            }
        }
        .accessibilityLabel(track.artistNames.isEmpty ? Text(track.name) : Text("\(track.name), \(track.artistNames)"))
    }
}

/// Local recent plays as their own page, opened from the button next to
/// 导入. The songs tab no longer shows recents above the list.
private struct LocalMusicRecentView: View {
    @ObservedObject private var store = LocalMusicStore.shared
    private let player = PlayerService.shared
    @State private var confirmRemoval = false
    @State private var pendingRemoval: Set<Int> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                #if os(iOS)
                // Big title + avatar on the 24pt content edge (see
                // PageTitleHeader); the title header carries the page-top
                // padding now, so the count row below drops its own.
                PageTitleHeader(title: "最近播放")
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.top, Theme.Layout.pageTopPadding)
                #endif
                HStack(spacing: Theme.Spacing.small) {
                    Text("最近播放 \(store.recentlyPlayed.count) 首")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer(minLength: Theme.Spacing.small)
                    Button {
                        player.play(tracks: store.recentlyPlayed, source: .none)
                    } label: {
                        Label("播放全部", systemImage: "play.fill")
                    }
                    .buttonStyle(.smallCapsule(.accent))
                    .disabled(store.recentlyPlayed.isEmpty)
                }
                .padding(.horizontal, Theme.Layout.contentInset)
                #if os(macOS)
                // iOS drops this: the in-content "最近播放" title header
                // above carries the page-top padding there.
                .padding(.top, Theme.Layout.sectionHeaderSpacing)
                #endif

                if store.recentlyPlayed.isEmpty {
                    EmptyStateView(icon: "clock", title: "还没有最近播放",
                                   subtitle: "播过的本地歌曲会显示在这里")
                        .frame(minHeight: DownloadedMusicView.stateMinHeight)
                } else {
                    LazyVStack(spacing: 1) {
                        ForEach(Array(store.recentlyPlayed.enumerated()), id: \.element.id) { index, track in
                            LocalTrackRow(
                                track: track,
                                index: index + 1,
                                queue: store.recentlyPlayed,
                                onRemove: { pendingRemoval = [$0.id]; confirmRemoval = true }
                            )
                        }
                    }
                    .padding(.horizontal, Theme.Layout.contentInset - 10)
                }

                PlayerClearanceSpacer()
                    .padding(.bottom, Theme.Layout.pageBottomPadding)
            }
        }
        // No system title on iOS: the big title is the in-content
        // PageTitleHeader above (chen 2026-12-02: a small title next to
        // the big one reads the name twice at rest). macOS keeps the
        // title: the desktop band reads it from the window title.
        #if os(macOS)
        .navigationTitle("最近播放")
        #endif
        .alert("移除这首本地歌曲？", isPresented: $confirmRemoval) {
            Button("移除", role: .destructive) {
                let note = movePlaybackOffDeletedTracks(pendingRemoval)
                let failed = store.delete(ids: pendingRemoval)
                pendingRemoval = []
                if !failed.isEmpty {
                    ToastCenter.shared.show("\(failed.count) 首未能删除，已保留在曲库")
                } else if let note {
                    ToastCenter.shared.show(note)
                }
            }
            Button("取消", role: .cancel) { pendingRemoval = [] }
        } message: {
            Text(removalMessage(for: pendingRemoval))
        }
    }
}

/// One album / artist group as its own list page: header, play-all, rows.
///
/// The page keeps only the group's identity (kind + the track ids it had
/// when opened), never a `[Track]` snapshot: rows and title are derived
/// live from the store on every render, so metadata filled in after the
/// page opened (title/artist/album/duration) shows up here. The title
/// follows the album/artist the member tracks currently share (most common
/// value wins) and falls back to the title the page opened with when the
/// group is empty, so the title can never be orphaned from its rows.
/// (Anchored on member ids rather than the opening group name on purpose:
/// deriving strictly by name would empty the page the moment metadata
/// renames the group — "未知专辑" becoming the real album name is the most
/// common case, and it happens while the user is looking at the page.)
private struct LocalMusicGroupView: View {
    enum Kind { case album, artist }

    let kind: Kind
    let initialTitle: String
    let trackIDs: [Int]

    @ObservedObject private var store = LocalMusicStore.shared
    private let player = PlayerService.shared
    @State private var confirmRemoval = false
    @State private var pendingRemoval: Set<Int> = []

    private var tracks: [Track] {
        let ids = Set(trackIDs)
        return store.tracks.filter { ids.contains($0.id) }
    }

    private var liveTitle: String {
        let names = trackIDs.compactMap { id in
            store.entries.first(where: { $0.id == id }).map {
                kind == .album ? $0.displayAlbum : $0.displayArtist
            }
        }
        guard !names.isEmpty else { return initialTitle }
        var counts: [String: Int] = [:]
        var best = initialTitle
        var bestCount = 0
        for name in names {
            counts[name, default: 0] += 1
            if counts[name, default: 0] > bestCount {
                bestCount = counts[name, default: 0]
                best = name
            }
        }
        return best
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                #if os(iOS)
                // Big title + avatar on the 24pt content edge (see
                // PageTitleHeader); the title header carries the page-top
                // padding now, so the count row below drops its own.
                PageTitleHeader(title: liveTitle)
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.top, Theme.Layout.pageTopPadding)
                #endif
                HStack(spacing: Theme.Spacing.small) {
                    Text("\(tracks.count) 首")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer(minLength: Theme.Spacing.small)
                    Button {
                        player.play(tracks: tracks, source: .none)
                    } label: {
                        Label("播放全部", systemImage: "play.fill")
                    }
                    .buttonStyle(.smallCapsule(.accent))
                    .disabled(tracks.isEmpty)
                }
                .padding(.horizontal, Theme.Layout.contentInset)
                #if os(macOS)
                // iOS drops this: the in-content title header above carries
                // the page-top padding there.
                .padding(.top, Theme.Layout.sectionHeaderSpacing)
                #endif

                LazyVStack(spacing: 1) {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                        LocalTrackRow(
                            track: track,
                            index: index + 1,
                            queue: tracks,
                            onRemove: { pendingRemoval = [$0.id]; confirmRemoval = true }
                        )
                    }
                }
                .padding(.horizontal, Theme.Layout.contentInset - 10)

                PlayerClearanceSpacer()
                    .padding(.bottom, Theme.Layout.pageBottomPadding)
            }
        }
        // No system title on iOS: the big title is the in-content
        // PageTitleHeader above (chen 2026-12-02: a small title next to
        // the big one reads the name twice at rest). macOS keeps the
        // title: the desktop band reads it from the window title.
        #if os(macOS)
        .navigationTitle(liveTitle)
        #endif
        .alert("移除这首本地歌曲？", isPresented: $confirmRemoval) {
            Button("移除", role: .destructive) {
                let note = movePlaybackOffDeletedTracks(pendingRemoval)
                let failed = store.delete(ids: pendingRemoval)
                pendingRemoval = []
                if !failed.isEmpty {
                    ToastCenter.shared.show("\(failed.count) 首未能删除，已保留在曲库")
                } else if let note {
                    ToastCenter.shared.show(note)
                }
            }
            Button("取消", role: .cancel) { pendingRemoval = [] }
        } message: {
            Text(removalMessage(for: pendingRemoval))
        }
    }
}
