import SwiftUI

// Soda 3.0 discovery surfaces: hub, Smart Discovery, Soda Radio
// and Mood. Candidates come from the same Roam engine and public
// search the rest of the app uses, seeded by what is actually
// played and liked on this device. Feedback is stored locally
// and filters later lists.

struct Soda30HubView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var route: Soda30Route?
    @State private var showVisualizer = false

    private enum Soda30Route: String, Identifiable {
        case discovery, radio, mood, dna, memories, intelligence
        case audioLab, smartLibrary, backup
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "Soda 4.0", title: "发现",
                               subtitle: "电台、心情、音乐基因和音频实验室，都从你自己的听歌记录出发。")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: SodaSpacing.md)],
                          spacing: SodaSpacing.md) {
                    entry(.discovery, "智能发现", "每日推荐与相似歌曲", "sparkles", emphasized: true)
                    entry(.radio, "Soda 电台", "一直播下去", "dot.radiowaves.left.and.right")
                    entry(.mood, "心情", "按现在的心情选歌", "face.smiling")
                    Button { showVisualizer = true } label: {
                        SodaQuickAction(title: "律动工坊", detail: "跟着真实声音律动",
                                        icon: "waveform")
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    entry(.dna, "音乐基因", "你的听歌画像", "waveform.path.ecg")
                    entry(.memories, "音乐回忆", "以前听过的歌", "clock.arrow.circlepath")
                    entry(.intelligence, "听歌洞察", "日周月趋势", "chart.bar.fill")
                    entry(.audioLab, "音频实验室", "音质信息与均衡器", "slider.horizontal.3")
                    entry(.smartLibrary, "智能资料库", "整理与智能歌单", "music.note.list")
                    entry(.backup, "备份", "导出、预览与恢复", "externaldrive.fill")
                }
                if let current = player.current {
                    VStack(alignment: .leading, spacing: SodaSpacing.md) {
                        SodaSectionHeader(title: "正在播放", subtitle: "点开律动工坊看声音的样子")
                        HStack(spacing: SodaSpacing.lg) {
                            CoverView(song: current, size: 56)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(current.name).font(.headline).lineLimit(1)
                                Text(current.artist).font(.subheadline)
                                    .foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            SodaIconButton(icon: player.isPlaying ? "pause.fill" : "play.fill",
                                           label: player.isPlaying ? "暂停" : "播放",
                                           filled: true, diameter: 48) {
                                player.toggle()
                            }
                        }
                        .padding(SodaSpacing.lg)
                        .background(Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
                    }
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle("发现")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: Binding(
            get: { route != nil },
            set: { if !$0 { route = nil } }
        )) {
            switch route ?? .discovery {
            case .discovery: SodaDiscoveryView()
            case .radio: SodaRadioView()
            case .mood: SodaMoodView()
            case .dna: SodaDNAView()
            case .memories: SodaMemoriesView()
            case .intelligence: SodaIntelligenceView()
            case .audioLab: SodaAudioLabView()
            case .smartLibrary: SodaSmartLibraryView()
            case .backup: SodaBackupView()
            }
        }
        .fullScreenCover(isPresented: $showVisualizer) {
            SodaVisualizerView()
                .environmentObject(player)
                .environmentObject(library)
        }
    }

    private func entry(_ target: Soda30Route, _ title: String,
                       _ detail: String, _ icon: String,
                       emphasized: Bool = false) -> some View {
        return Button { route = target } label: {
            SodaQuickAction(title: title, detail: detail, icon: icon,
                            emphasized: emphasized)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// Feedback menu attached to recommendation rows.
struct Soda30FeedbackMenu: View {
    let song: Song
    var onFeedback: () -> Void = {}
    @ObservedObject private var store = SodaFeedbackStore.shared

    var body: some View {
        Menu {
            Button {
                store.dislike(song)
                onFeedback()
            } label: { Label("不喜欢", systemImage: "hand.thumbsdown") }
            Button {
                store.reduceArtist(song)
                onFeedback()
            } label: { Label("减少这位歌手", systemImage: "person.crop.circle.badge.minus") }
            Button(role: .destructive) {
                store.neverRecommend(song)
                onFeedback()
            } label: { Label("不再推荐这首", systemImage: "eye.slash") }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("对 \(song.name) 的反馈")
    }
}

/// A titled song section with play-all and optional reasons.
struct Soda30SongSection: View {
    let title: String
    var subtitle: String? = nil
    let items: [RoamItem]
    var showFeedback: Bool = false
    var onFeedback: () -> Void = {}

    private var songs: [Song] { return items.map(\.song) }

    var body: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: title, subtitle: subtitle)
            if items.isEmpty {
                SodaEmptyState(title: "暂时没有歌", icon: "music.note",
                               message: "多播几首，或换一批再看看。")
            } else {
                PlayShuffleActions(songs: songs)
                VStack(spacing: SodaSpacing.sm) {
                    ForEach(items) { item in
                        HStack(spacing: 0) {
                            VStack(alignment: .leading, spacing: 0) {
                                SongRow(song: item.song, list: songs)
                                if !item.reason.isEmpty {
                                    Text(item.reason).font(.caption2)
                                        .foregroundStyle(.tertiary).lineLimit(1)
                                        .padding(.leading, SodaLayout.trackArtwork + 22)
                                        .padding(.bottom, 4)
                                }
                            }
                            if showFeedback {
                                Soda30FeedbackMenu(song: item.song, onFeedback: onFeedback)
                            }
                        }
                        .padding(.horizontal, SodaSpacing.xs)
                        .background(Color.primary.opacity(0.025),
                                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
                    }
                }
            }
        }
    }
}

// MARK: - Smart Discovery

struct SodaDiscoveryView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var feedbackStore = SodaFeedbackStore.shared
    @State private var roamItems: [RoamItem] = []
    @State private var dailyItems: [RoamItem] = []
    @State private var similarItems: [RoamItem] = []
    @State private var artistItems: [RoamItem] = []
    @State private var selectedArtist: String?
    @State private var loading = false
    @State private var batch = 0

    private var hasHistory: Bool {
        return !library.stats.isEmpty || !library.liked.isEmpty || !library.recent.isEmpty
    }

    private var gemItems: [RoamItem] {
        let tail = Array(roamItems.dropFirst(30).prefix(20))
        if !tail.isEmpty { return tail }
        return library.stats.filter { $0.count == 1 }.prefix(20).map {
            RoamItem(song: $0.song, reason: "只听过一次，再听听看")
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "Soda 3.0", title: "智能发现",
                               subtitle: "推荐原因都写在歌下面，不喜欢就点右边的菜单告诉 Soda。")
                if loading && roamItems.isEmpty && dailyItems.isEmpty {
                    SodaLoadingState(text: "按你常听的歌找歌")
                } else if !hasHistory {
                    SodaEmptyState(title: "先播放几首歌", icon: "sparkles",
                                   message: "有播放记录后，这里会出现更合口味的推荐。")
                    Soda30SongSection(title: "今日热门", subtitle: "先从大家都在听的开始",
                                      items: dailyItems, showFeedback: true,
                                      onFeedback: { applyFeedback() })
                } else {
                    Soda30SongSection(title: "每日推荐",
                                      subtitle: "按今天的日期和你的收藏与常听排的",
                                      items: dailyItems, showFeedback: true,
                                      onFeedback: { applyFeedback() })
                    if let current = player.current {
                        Soda30SongSection(title: "与正在播放相似",
                                          subtitle: "因为你在听《\(current.name)》",
                                          items: similarItems, showFeedback: true,
                                          onFeedback: { applyFeedback() })
                    }
                    artistSection
                    Soda30SongSection(title: "冷门宝藏",
                                      subtitle: "不那么热门，但可能正合口味",
                                      items: gemItems, showFeedback: true,
                                      onFeedback: { applyFeedback() })
                    Soda30SongSection(title: "为你漫游",
                                      subtitle: "根据常听的歌和歌手",
                                      items: Array(roamItems.prefix(30)),
                                      showFeedback: true,
                                      onFeedback: { applyFeedback() })
                }
                if feedbackStore.blockedCount > 0 {
                    SodaButton(title: "清除推荐反馈（\(feedbackStore.blockedCount) 条）",
                               icon: "arrow.uturn.backward", kind: .secondary) {
                        feedbackStore.reset()
                        batch += 1
                        load()
                    }
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle("智能发现")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { batch += 1; load() } label: {
                    Label("换一批", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(loading)
            }
        }
        .onAppear { if roamItems.isEmpty && dailyItems.isEmpty { load() } }
    }

    private var artistSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "歌手探索", subtitle: "你常听的歌手，还有没听过的歌")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SodaSpacing.sm) {
                    ForEach(library.topArtists.map { $0.0 }, id: \.self) { artist in
                        Button { loadArtist(artist) } label: {
                            SodaChip(title: artist, icon: "person.fill",
                                     selected: selectedArtist == artist)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            if selectedArtist != nil {
                Soda30SongSection(title: selectedArtist ?? "",
                                  subtitle: "这位歌手的更多歌曲",
                                  items: artistItems, showFeedback: true,
                                  onFeedback: { applyFeedback() })
            }
        }
    }

    private func applyFeedback() {
        let now = Date()
        let feedback = feedbackStore.feedback
        roamItems = feedback.filterItems(roamItems, now: now)
        dailyItems = feedback.filterItems(dailyItems, now: now)
        similarItems = feedback.filterItems(similarItems, now: now)
        artistItems = feedback.filterItems(artistItems, now: now)
    }

    private func load() {
        guard !loading else { return }
        loading = true
        Task { @MainActor in
            if hasHistory {
                let result = await RoamService.recommend(
                    stats: library.stats, liked: library.liked,
                    recent: library.recent, downloads: library.downloads,
                    batch: batch)
                roamItems = result.items
            }
            await loadDaily()
            await loadSimilar()
            applyFeedback()
            // Never recommend what is already queued or liked in
            // the discovery lists.
            let queued = Set(player.queue.map(\.id))
            roamItems = roamItems.filter { !queued.contains($0.song.id) }
            loading = false
        }
    }

    private func loadDaily() async {
        if hasHistory {
            let pool = Soda30Logic.deduped(
                library.liked + library.recent
                + library.stats.sorted { $0.count > $1.count }.prefix(40).map(\.song)
                + roamItems.prefix(40).map(\.song))
            let shuffled = Soda30Logic.seededShuffle(pool, seed: Soda30Logic.dateSeed(Date()))
            dailyItems = shuffled.prefix(20).map {
                RoamItem(song: $0, reason: "每日推荐 · 来自你的收藏与常听")
            }
        } else {
            let page = await SearchService.searchPage("热门歌曲", page: 0)
            dailyItems = Soda30Logic.deduped(page.songs).prefix(20).map {
                RoamItem(song: $0, reason: "今日热门搜索")
            }
        }
    }

    private func loadSimilar() async {
        guard let current = player.current else {
            similarItems = []
            return
        }
        let fromRoam = roamItems.filter { $0.reason.contains(current.name) }
        if fromRoam.count >= 5 {
            similarItems = Array(fromRoam.prefix(20))
            return
        }
        let artist = Soda30Logic.primaryArtist(current.artist)
        let page = await SearchService.searchPage(artist, page: 0)
        let songs = Soda30Logic.deduped(page.songs)
            .filter { $0.id != current.id }
        similarItems = songs.prefix(20).map {
            RoamItem(song: $0, reason: "与 \(artist) 的歌相近")
        }
    }

    private func loadArtist(_ artist: String) {
        selectedArtist = artist
        Task { @MainActor in
            let page = await SearchService.searchPage(artist, page: batch % 4)
            let songs = Soda30Logic.deduped(page.songs).filter {
                Soda30Logic.normalize($0.artist)
                    .contains(Soda30Logic.normalize(artist))
            }
            artistItems = songs.prefix(30).map {
                RoamItem(song: $0, reason: "你常听 \(artist)")
            }
            applyFeedback()
        }
    }
}

// MARK: - Soda Radio

struct SodaRadioView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var feedbackStore = SodaFeedbackStore.shared
    @State private var stationName: String?
    @State private var savedQueue: [Song] = []
    @State private var savedCurrent: Song?
    @State private var loading = false
    @State private var batch = 0
    @State private var message: String?

    private let styles = ["流行", "摇滚", "民谣", "电子", "爵士", "古典", "说唱", "轻音乐"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "Soda 3.0", title: "Soda 电台",
                               subtitle: "选一个电台，一直播下去；退出会恢复原来的队列。")
                if let stationName {
                    activeSection(stationName)
                }
                stationSection
                styleSection
                moodSection
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle("Soda 电台")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: player.current?.id) { _ in refillIfNeeded() }
    }

    private func activeSection(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: name, subtitle: "队列里还有 \(player.queue.count) 首")
            if let current = player.current {
                HStack(spacing: SodaSpacing.lg) {
                    CoverView(song: current, size: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(current.name).font(.headline).lineLimit(1)
                        Text(current.artist).font(.subheadline)
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(SodaSpacing.lg)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
                HStack(spacing: SodaSpacing.sm) {
                    SodaButton(title: player.isPlaying ? "暂停" : "播放",
                               icon: player.isPlaying ? "pause.fill" : "play.fill",
                               kind: .primary) { player.toggle() }
                    SodaButton(title: "跳过", icon: "forward.fill", kind: .secondary) {
                        player.next()
                    }
                }
                HStack(spacing: SodaSpacing.sm) {
                    SodaButton(title: library.isLiked(current) ? "已喜欢" : "喜欢",
                               icon: library.isLiked(current) ? "heart.fill" : "heart",
                               kind: .secondary) { library.toggleLike(current) }
                    SodaButton(title: "不喜欢", icon: "hand.thumbsdown", kind: .secondary) {
                        feedbackStore.dislike(current)
                        player.next()
                    }
                }
                HStack(spacing: SodaSpacing.sm) {
                    SodaButton(title: "重新生成", icon: "arrow.triangle.2.circlepath",
                               kind: .secondary, isLoading: loading) {
                        regenerate()
                    }
                    SodaButton(title: "退出电台", icon: "xmark", kind: .ghost) {
                        exitStation()
                    }
                }
            }
            VStack(spacing: SodaSpacing.sm) {
                ForEach(player.queue) { song in
                    SongRow(song: song, list: player.queue)
                }
            }
        }
    }

    private var stationSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "电台", subtitle: "从你的记录和正在播放出发")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: SodaSpacing.md)],
                      spacing: SodaSpacing.md) {
                stationCard("我的电台", "按常听的歌一直播", "person.wave.2.fill") {
                    start(name: "我的电台") { await roamCandidates() }
                }
                stationCard("相似电台", "和正在播放的歌相近", "waveform") {
                    start(name: "相似电台") { await similarCandidates() }
                }
                stationCard("歌手电台", "常听歌手的歌", "person.fill") {
                    start(name: "歌手电台") { await artistCandidates() }
                }
                stationCard("专辑电台", "正在播放的专辑", "square.stack.fill") {
                    start(name: "专辑电台") { await albumCandidates() }
                }
            }
            if loading {
                SodaLoadingState(text: "正在准备电台")
            }
        }
    }

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "风格电台", subtitle: "按风格找歌")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: SodaSpacing.sm)],
                      spacing: SodaSpacing.sm) {
                ForEach(styles, id: \.self) { style in
                    Button {
                        start(name: "\(style)电台") {
                            await searchCandidates(style + " 歌曲")
                        }
                    } label: {
                        SodaChip(title: style)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var moodSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "心情电台", subtitle: "按现在的心情")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: SodaSpacing.sm)],
                      spacing: SodaSpacing.sm) {
                ForEach(SodaMood.allCases) { mood in
                    Button {
                        start(name: "\(mood.title)电台") {
                            await moodCandidates(mood)
                        }
                    } label: {
                        SodaChip(title: mood.title, icon: mood.icon)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func stationCard(_ title: String, _ detail: String,
                             _ icon: String,
                             action: @escaping () -> Void) -> some View {
        return Button(action: action) {
            SodaQuickAction(title: title, detail: detail, icon: icon)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(loading)
    }

    private func start(name: String,
                       candidates: @escaping () async -> [Song]) {
        guard !loading else { return }
        loading = true
        message = nil
        Task { @MainActor in
            let songs = feedbackStore.feedback.filterSongs(
                Soda30Logic.deduped(await candidates()), now: Date())
            loading = false
            guard let first = songs.first else {
                message = "这个电台暂时没找着歌，先播几首再来。"
                return
            }
            if stationName == nil {
                savedQueue = player.queue
                savedCurrent = player.current
            }
            stationName = name
            let window = SodaRadioLogic.refill(queue: [], candidates: songs)
            player.play(first, in: window)
        }
    }

    private func regenerate() {
        guard let name = stationName, !loading else { return }
        batch += 1
        loading = true
        Task { @MainActor in
            let songs = feedbackStore.feedback.filterSongs(
                Soda30Logic.deduped(await roamCandidates()), now: Date())
            loading = false
            guard let first = songs.first else {
                message = "没找着新歌，电台继续播现在的。"
                return
            }
            let window = SodaRadioLogic.refill(queue: [], candidates: songs)
            player.play(first, in: window)
            message = "\(name) 已重新生成。"
        }
    }

    private func exitStation() {
        stationName = nil
        if let savedCurrent {
            player.play(savedCurrent, in: savedQueue.isEmpty ? [savedCurrent] : savedQueue)
            message = "已退出电台，恢复原来的队列。"
        } else {
            player.queue = savedQueue
            message = "已退出电台。"
        }
        savedQueue = []
        savedCurrent = nil
    }

    private func refillIfNeeded() {
        guard stationName != nil, !loading,
              let current = player.current,
              let index = player.queue.firstIndex(where: { $0.id == current.id }),
              SodaRadioLogic.shouldRefill(currentIndex: index,
                                          queueCount: player.queue.count)
        else { return }
        loading = true
        Task { @MainActor in
            batch += 1
            let songs = feedbackStore.feedback.filterSongs(
                Soda30Logic.deduped(await roamCandidates()), now: Date())
            // Keep a finite window: drop already-played songs
            // before the current one, then top up.
            let played = Array(player.queue.prefix(index))
            let remaining = Array(player.queue.dropFirst(index))
            let topped = SodaRadioLogic.refill(queue: remaining, candidates: songs)
            player.queue = played.suffix(5) + topped
            loading = false
        }
    }

    private func roamCandidates() async -> [Song] {
        let result = await RoamService.recommend(
            stats: library.stats, liked: library.liked,
            recent: library.recent, downloads: library.downloads,
            batch: batch)
        if result.items.isEmpty {
            return Soda30Logic.deduped(library.liked + library.recent)
        }
        return result.items.map(\.song)
    }

    private func similarCandidates() async -> [Song] {
        guard let current = player.current else { return await roamCandidates() }
        let artist = Soda30Logic.primaryArtist(current.artist)
        let page = await SearchService.searchPage(artist, page: batch % 4)
        let songs = Soda30Logic.deduped(page.songs).filter { $0.id != current.id }
        return songs.isEmpty ? await roamCandidates() : songs
    }

    private func artistCandidates() async -> [Song] {
        guard let artist = library.topArtists.first?.0 else {
            return await roamCandidates()
        }
        let page = await SearchService.searchPage(artist, page: batch % 4)
        let songs = Soda30Logic.deduped(page.songs).filter {
            Soda30Logic.normalize($0.artist).contains(Soda30Logic.normalize(artist))
        }
        return songs.isEmpty ? await roamCandidates() : songs
    }

    private func albumCandidates() async -> [Song] {
        guard let current = player.current, !current.album.isEmpty else {
            return await roamCandidates()
        }
        let local = SodaLibraryLogic.allSongs(
            liked: library.liked, recent: library.recent,
            downloads: library.downloads, playlists: library.playlists,
            stats: library.stats)
            .filter { $0.album == current.album }
        if local.count >= 3 { return local }
        let page = await SearchService.searchPage(current.album, page: 0)
        let songs = Soda30Logic.deduped(page.songs)
            .filter { $0.album == current.album }
        return songs.isEmpty ? local + [current] : songs
    }

    private func searchCandidates(_ term: String) async -> [Song] {
        let page = await SearchService.searchPage(term, page: batch % 4)
        return Soda30Logic.deduped(page.songs)
    }

    private func moodCandidates(_ mood: SodaMood) async -> [Song] {
        var songs = mood.localMatches(in: SodaLibraryLogic.allSongs(
            liked: library.liked, recent: library.recent,
            downloads: library.downloads, playlists: library.playlists,
            stats: library.stats))
        for term in mood.searchTerms {
            let page = await SearchService.searchPage(term, page: batch % 4)
            songs += page.songs
        }
        return Soda30Logic.deduped(songs)
    }
}

// MARK: - Mood

struct SodaMoodView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var route: SodaMood?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "Soda 3.0", title: "心情",
                               subtitle: "选一个现在的心情，Soda 从你的资料库和搜索里配歌。")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: SodaSpacing.md)],
                          spacing: SodaSpacing.md) {
                    ForEach(SodaMood.allCases) { mood in
                        Button {
                            route = mood
                            SodaEventStore.shared.record(.moodSelected,
                                                         detail: mood.rawValue,
                                                         source: "mood")
                        } label: {
                            SodaQuickAction(title: mood.title, detail: mood.detail,
                                            icon: mood.icon)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle("心情")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: Binding(
            get: { route != nil },
            set: { if !$0 { route = nil } }
        )) {
            if let route {
                SodaMoodDetailView(mood: route)
            } else {
                SodaEmptyState(title: "选个心情", icon: "face.smiling")
            }
        }
    }
}

struct SodaMoodDetailView: View {
    let mood: SodaMood
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var feedbackStore = SodaFeedbackStore.shared
    @State private var items: [RoamItem] = []
    @State private var loading = false
    @State private var batch = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "心情", title: mood.title,
                               subtitle: mood.detail)
                if loading && items.isEmpty {
                    SodaLoadingState(text: "正在配歌")
                } else {
                    Soda30SongSection(title: "\(mood.title)的歌",
                                      subtitle: "先是你资料库里的，再补搜索到的",
                                      items: items, showFeedback: true,
                                      onFeedback: { applyFeedback() })
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle(mood.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { batch += 1; load() } label: {
                    Label("换一批", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(loading)
            }
        }
        .onAppear { if items.isEmpty { load() } }
    }

    private func applyFeedback() {
        items = feedbackStore.feedback.filterItems(items, now: Date())
    }

    private func load() {
        guard !loading else { return }
        loading = true
        Task { @MainActor in
            let all = SodaLibraryLogic.allSongs(
                liked: library.liked, recent: library.recent,
                downloads: library.downloads, playlists: library.playlists,
                stats: library.stats)
            var collected: [RoamItem] = mood.localMatches(in: all).map {
                RoamItem(song: $0, reason: "你资料库里的\(mood.title)歌")
            }
            for term in mood.searchTerms {
                let page = await SearchService.searchPage(term, page: batch % 4)
                collected += page.songs.map {
                    RoamItem(song: $0, reason: "按「\(mood.title)」找到")
                }
            }
            var seen = Set<String>()
            items = collected.filter { seen.insert($0.song.id).inserted }
            items = Array(items.prefix(50))
            applyFeedback()
            loading = false
        }
    }
}
