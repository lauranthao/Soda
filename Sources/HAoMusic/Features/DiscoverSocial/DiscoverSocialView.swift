import SwiftUI

/// 发现与社交中心：一句话生成歌单、红心分类与锐评、每日
/// 推荐语与歌词彩蛋、当前歌曲的故事卡 / SongDNA / 足迹 /
/// 语音评论、协作歌单、Blend、在听人数邀同听。
///
/// 能联网查的走真实接口（搜索、相似推荐、歌词、一起听房间）；
/// 平台没有端点的在本机算或本机存，卡片上都写明了边界。
struct DiscoverSocialView: View {
    @ObservedObject private var store = DiscoverSocialStore.shared
    @ObservedObject private var player = PlayerService.shared
    @StateObject private var likedHolder = LikedSongsSources()
    @StateObject private var offsetKeeper = ScrollOffsetKeeper()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                #if os(iOS)
                PageTitleHeader(title: "发现与社交")
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.top, Theme.Layout.pageTopPadding)
                #endif
                VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                    PromptPlaylistSection()
                    DailyPhraseCard()
                    LikedClassifySection(holder: likedHolder)
                    if let track = player.currentTrack {
                        SongStoryCardView(track: track)
                        SongDNAView(track: track)
                        if let artist = track.artists.first {
                            ArtistFootprintView(
                                artistName: artist.name,
                                artistKey: artist.id > 0
                                    ? "id:\(artist.id)" : "name:\(artist.name)",
                                artistID: artist.id > 0 ? artist.id : nil,
                                provider: track.provider)
                        }
                        VoiceCommentSection(track: track)
                    } else {
                        DiscoverCard(title: "当前歌曲", icon: "music.note",
                                     subtitle: "故事卡、SongDNA、足迹与语音评论都跟着正在播放的歌") {
                            Text("先播放一首歌，这里会出现它的故事卡、关系线索、歌手足迹和语音评论。")
                                .font(Theme.Typography.secondary)
                                .foregroundStyle(.secondary)
                        }
                    }
                    ListeningPresenceCard()
                    CollabPlaylistSection()
                    TasteBlendSection()
                    GeneratedPlaylistsSection()
                }
                .padding(.horizontal, Theme.Layout.contentInset)
                PlayerClearanceSpacer()
            }
            .padding(.bottom, Theme.Layout.pageBottomPadding)
            .scrollOffsetKeeping(keeper: offsetKeeper)
        }
        #if os(macOS)
        .navigationTitle("发现与社交")
        #endif
        .task { await likedHolder.load() }
    }
}

// MARK: - 一句话生成歌单

struct PromptPlaylistSection: View {
    @ObservedObject private var store = DiscoverSocialStore.shared
    @ObservedObject private var player = PlayerService.shared
    @State private var prompt = ""
    @State private var intent: PlaylistPromptIntent?
    @State private var tracks: [Track] = []
    @State private var isGenerating = false
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var isSavingToPlatform = false

    private static let examples = [
        "深夜一个人听的治愈民谣 20 首",
        "跑步用的热血英文歌 40 分钟",
        "下雨天适合看书的安静钢琴",
        "90年代怀旧华语老歌",
    ]

    var body: some View {
        DiscoverCard(title: "一句话生成歌单", icon: "wand.and.stars",
                     subtitle: "拆出心情、场景、风格与首数，再用真实搜索组单") {
            HStack(spacing: Theme.Spacing.small) {
                TextField("如：深夜治愈民谣 20 首", text: $prompt, axis: .vertical)
                    .lineLimit(1...2)
                    .font(Theme.Typography.secondary)
                    .padding(.horizontal, Theme.Spacing.control)
                    .padding(.vertical, Theme.Spacing.small)
                    .background(Theme.Surface.wash,
                                in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                            .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    .onSubmit { Task { await generate() } }
                DiscoverChipButton(title: isGenerating ? "生成中" : "生成",
                                   icon: "sparkles", isSelected: true) {
                    Task { await generate() }
                }
                .disabled(isGenerating
                          || prompt.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Spacing.small) {
                    ForEach(Self.examples, id: \.self) { example in
                        DiscoverChipButton(title: example) {
                            prompt = example
                            Task { await generate() }
                        }
                    }
                }
                .padding(.vertical, Theme.Spacing.micro)
            }
            if isGenerating {
                HStack(spacing: Theme.Spacing.small) {
                    ProgressView().controlSize(.small)
                    Text("正在按「\(intent?.summary ?? prompt)」搜索组单…")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                }
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
            }
            if !tracks.isEmpty {
                Text("已生成 \(tracks.count) 首 · \(intent?.summary ?? "")")
                    .font(Theme.Typography.caption.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
                HStack(spacing: Theme.Spacing.small) {
                    DiscoverChipButton(title: "播放全部", icon: "play.fill") {
                        player.play(tracks: tracks, source: .none)
                    }
                    DiscoverChipButton(title: "存本机", icon: "square.and.arrow.down") {
                        store.saveGenerated(
                            name: intent?.summary ?? prompt,
                            prompt: prompt, tracks: tracks)
                        notice = "已存到本机生成歌单。"
                    }
                    DiscoverChipButton(
                        title: isSavingToPlatform ? "保存中" : "存到平台歌单",
                        icon: "music.note.list") {
                        Task { await saveToPlatform() }
                    }
                    .disabled(isSavingToPlatform)
                    Spacer(minLength: 0)
                }
                ForEach(Array(tracks.prefix(8).enumerated()), id: \.element.id) { _, track in
                    HStack(spacing: Theme.Spacing.control) {
                        CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(128))
                            .frame(width: 36, height: 36)
                            .clipShape(RoundedRectangle(
                                cornerRadius: Theme.Radius.small, style: .continuous))
                        VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                            Text(track.name)
                                .font(Theme.Typography.secondary.weight(.semibold))
                                .lineLimit(1)
                            Text(track.artistNames)
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
                if tracks.count > 8 {
                    Text("还有 \(tracks.count - 8) 首，播放时一起进队列。")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            if let notice {
                Text(notice)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func generate() async {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isGenerating else { return }
        let parsed = PlaylistPromptParser.parse(text)
        intent = parsed
        isGenerating = true
        errorMessage = nil
        notice = nil
        defer { isGenerating = false }
        var batches: [[Track]] = Array(repeating: [], count: parsed.queries.count)
        var failures: [String] = []
        await withTaskGroup(of: (Int, [Track], String?).self) { group in
            for (index, query) in parsed.queries.enumerated() {
                group.addTask {
                    do {
                        let result = try await MusicAPI.search(
                            query, type: .songs, limit: 30)
                        return (index, result.songs ?? [], nil)
                    } catch {
                        return (index, [], error.localizedDescription)
                    }
                }
            }
            for await (index, songs, failure) in group {
                batches[index] = songs
                if let failure { failures.append(failure) }
            }
        }
        let ranked = PlaylistPromptRanker.rank(batches: batches, intent: parsed)
        if ranked.isEmpty {
            tracks = []
            errorMessage = failures.isEmpty
                ? "没搜到合适的歌，换个说法再试。"
                : "搜索失败：\(failures.joined(separator: "；"))"
            return
        }
        tracks = ranked
    }

    private func saveToPlatform() async {
        guard !tracks.isEmpty, !isSavingToPlatform else { return }
        isSavingToPlatform = true
        defer { isSavingToPlatform = false }
        do {
            let name = intent?.summary ?? prompt
            guard let playlistID = try await MusicAPI.createPlaylist(
                name: name, isPrivate: false) else {
                notice = "平台没有返回新歌单编号，歌单可能没建好。"
                return
            }
            try await MusicAPI.playlistTracks(
                op: "add", playlistID: playlistID, trackIDs: tracks.map(\.id))
            notice = "已存到平台歌单「\(name)」，共 \(tracks.count) 首。"
        } catch {
            notice = "存到平台失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 每日推荐语与歌词彩蛋

/// 每日卡片：推荐语按日期与歌曲定种子；歌词彩蛋点开才拉
/// 真实歌词挑一行。每日推荐页传真实日推歌曲进来；
/// 中心页不传时用正在播放或最近播放的第一首。
struct DailyPhraseCard: View {
    var dailyTracks: [Track]? = nil

    @ObservedObject private var player = PlayerService.shared
    @ObservedObject private var history = LocalPlaybackHistory.shared
    @State private var eggLine: String?
    @State private var eggError: String?
    @State private var isRevealing = false
    @State private var revealed = false

    private var pick: Track? {
        dailyTracks?.first ?? player.currentTrack ?? history.records.first?.song
    }

    var body: some View {
        DiscoverCard(title: "每日推荐语", icon: "sun.max",
                     subtitle: "同一天同一首歌，推荐语不变") {
            Text(DailyPhrase.phrase(date: Date(), track: pick))
                .font(Theme.Typography.body.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            if let pick {
                HStack(spacing: Theme.Spacing.control) {
                    CachedAsyncImage(url: pick.album.picUrl?.resizedImageURL(128))
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(
                            cornerRadius: Theme.Radius.standard, style: .continuous))
                    VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                        Text(pick.name)
                            .font(Theme.Typography.trackTitle)
                            .lineLimit(1)
                        Text(pick.artistNames)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    DiscoverChipButton(title: "播放", icon: "play.fill") {
                        if let dailyTracks, !dailyTracks.isEmpty {
                            player.play(tracks: dailyTracks, source: .daily,
                                        startAt: pick, context: .daily)
                        } else {
                            player.play(tracks: [pick], source: .none)
                        }
                    }
                }
            }
            if revealed {
                if isRevealing {
                    HStack(spacing: Theme.Spacing.small) {
                        ProgressView().controlSize(.small)
                        Text("正在打开歌词彩蛋…")
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(.secondary)
                    }
                } else if let eggLine {
                    HStack(alignment: .top, spacing: Theme.Spacing.small) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(Theme.accentText)
                        Text("今日歌词彩蛋：「\(eggLine)」")
                            .font(Theme.Typography.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if let eggError {
                    Text(eggError)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                }
            } else {
                DiscoverChipButton(title: "打开今日歌词彩蛋", icon: "gift") {
                    revealed = true
                    Task { await revealEgg() }
                }
            }
        }
    }

    private func revealEgg() async {
        guard let pick else {
            eggError = "还没有可挑的歌，先听一首再来开彩蛋。"
            return
        }
        if let snippet = pick.lyricSnippet, !snippet.isEmpty {
            eggLine = snippet
            return
        }
        guard pick.isNetEaseResolvable, pick.id > 0 else {
            eggError = "这首歌的平台歌词不在本机可取范围，彩蛋先空着。"
            return
        }
        isRevealing = true
        defer { isRevealing = false }
        do {
            let response = try await MusicProviderContext.scope(.netease) {
                try await MusicAPI.lyric(id: pick.id)
            }
            let lrc = response.lrc?.lyric ?? ""
            if let line = DailyPhrase.lyricEgg(lrc: lrc, date: Date()) {
                eggLine = line
            } else {
                eggError = "这首歌没有带时间轴的歌词行，彩蛋开不出来。"
            }
        } catch {
            eggError = "歌词没拉下来：\(error.localizedDescription)"
        }
    }
}

// MARK: - 红心分类与锐评

struct LikedClassifySection: View {
    @ObservedObject var holder: LikedSongsSources
    @ObservedObject private var player = PlayerService.shared
    @State private var selected: LikedCategory?

    private var likedTracks: [Track] {
        holder.sortedPairs(sort: .original, filter: nil).map(\.track)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
            DiscoverCard(title: "红心分类", icon: "heart.text.square",
                         subtitle: "平台不给风格标签，本机按歌名用词与文字系统分类，理由可见") {
                if likedTracks.isEmpty {
                    Text(holder.isSettled
                         ? "还没有红心歌曲，或还没登录。登录后点亮几颗心，这里会自动分类。"
                         : "正在加载红心歌曲…")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                } else {
                    let summary = LikedClassifier.summary(of: likedTracks)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Theme.Spacing.small) {
                            DiscoverChipButton(
                                title: "全部 \(likedTracks.count)",
                                isSelected: selected == nil) {
                                selected = nil
                            }
                            ForEach(summary, id: \.category) { entry in
                                DiscoverChipButton(
                                    title: "\(entry.category.rawValue) \(entry.count)",
                                    icon: entry.category.icon,
                                    isSelected: selected == entry.category) {
                                    selected = selected == entry.category
                                        ? nil : entry.category
                                }
                            }
                        }
                        .padding(.vertical, Theme.Spacing.micro)
                    }
                    let filtered = LikedClassifier.filter(likedTracks, category: selected)
                    HStack(spacing: Theme.Spacing.small) {
                        DiscoverChipButton(title: "播放这一类", icon: "play.fill") {
                            player.play(tracks: filtered, source: .none)
                        }
                        Text("共 \(filtered.count) 首")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    ForEach(Array(filtered.prefix(8).enumerated()), id: \.element.id) { _, track in
                        let classification = LikedClassifier.classify(track)
                        HStack(spacing: Theme.Spacing.control) {
                            CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(128))
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(
                                    cornerRadius: Theme.Radius.small, style: .continuous))
                            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                                Text(track.name)
                                    .font(Theme.Typography.secondary.weight(.semibold))
                                    .lineLimit(1)
                                Text("\(classification.category.rawValue) · \(classification.reason)")
                                    .font(Theme.Typography.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    if filtered.count > 8 {
                        Text("还有 \(filtered.count - 8) 首，播放时一起进队列。")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            LikedRoastView(tracks: likedTracks)
        }
    }
}

// MARK: - 本机生成歌单

struct GeneratedPlaylistsSection: View {
    @ObservedObject private var store = DiscoverSocialStore.shared
    @ObservedObject private var player = PlayerService.shared

    var body: some View {
        if !store.generatedPlaylists.isEmpty {
            DiscoverCard(title: "本机生成歌单", icon: "music.note.list",
                         subtitle: "一句话与 Blend 存下来的都在这里") {
                ForEach(store.generatedPlaylists) { playlist in
                    HStack(spacing: Theme.Spacing.control) {
                        CachedAsyncImage(
                            url: playlist.tracks.first?.album.picUrl?.resizedImageURL(128))
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(
                                cornerRadius: Theme.Radius.standard, style: .continuous))
                        VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                            Text(playlist.name)
                                .font(Theme.Typography.trackTitle)
                                .lineLimit(1)
                            Text("\(playlist.tracks.count) 首 · \(playlist.prompt)")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Button {
                            player.play(tracks: playlist.tracks, source: .none)
                        } label: {
                            Image(systemName: "play.circle.fill")
                                .font(.title3)
                                .foregroundStyle(Theme.accentText)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("播放")
                        Button(role: .destructive) {
                            store.deleteGenerated(id: playlist.id)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("删除生成歌单")
                    }
                }
            }
        }
    }
}

/// 精选页的发现与社交入口行，与播客入口同款式。
struct DiscoverSocialEntryRow: View {
    var body: some View {
        HStack(spacing: Theme.Spacing.component) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 44, height: 44)
                .background(Theme.accentGradient,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                        .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                )
                .themeShadow(Theme.Shadow.accent)
            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                Text("发现与社交")
                    .font(Theme.Typography.cardTitle)
                    .tracking(-0.2)
                Text("一句话歌单 · 红心分类 · 协作与 Blend")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .background(Theme.Surface.wash, in: Circle())
                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        }
        .padding(Theme.Spacing.component)
        .background(Theme.Surface.cardFill,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
        .themeShadow(Theme.Shadow.card)
        .contentShape(Rectangle())
    }
}
