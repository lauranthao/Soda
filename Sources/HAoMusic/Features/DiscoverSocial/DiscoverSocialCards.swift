import SwiftUI

/// 发现与社交的可复用卡片：故事卡、SongDNA、足迹、锐评、
/// 语音评论、协作歌单、Blend、在听人数。中心页与各原页面
/// 共用同一份，不各写一套。颜色全走 Theme 语义色，
/// 四主题与亮暗都跟随。

struct DiscoverCard<Content: View>: View {
    var title: String
    var icon: String
    var subtitle: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.control) {
            HStack(spacing: Theme.Spacing.small) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                    .frame(width: 30, height: 30)
                    .background(Theme.accent.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                    Text(title)
                        .font(Theme.Typography.cardTitle)
                        .foregroundStyle(.primary)
                    if let subtitle {
                        Text(subtitle)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            content()
        }
        .padding(Theme.Spacing.component)
        .background(Theme.Surface.cardFill,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
        .themeShadow(Theme.Shadow.card)
    }
}

/// 小号胶囊按钮，中心页各处共用。
struct DiscoverChipButton: View {
    var title: String
    var icon: String? = nil
    var isSelected: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.tight) {
                if let icon {
                    Image(systemName: icon).font(.caption.weight(.semibold))
                }
                Text(title).font(Theme.Typography.caption.weight(.semibold))
            }
            .foregroundStyle(isSelected ? Theme.onAccent : Theme.accentText)
            .padding(.horizontal, Theme.Spacing.control)
            .padding(.vertical, Theme.Spacing.small)
            .background(
                isSelected ? AnyShapeStyle(Theme.accentGradient)
                    : AnyShapeStyle(Theme.Surface.wash),
                in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        }
        .buttonStyle(.pressable)
    }
}

// MARK: - 歌曲故事卡

struct SongStoryCardView: View {
    let track: Track
    /// 百科页已加载的段落直接传进来，不重复请求；nil 时自己加载。
    var preloaded: [SongWikiSection]? = nil

    @StateObject private var wiki = SongWikiModel()

    private var sections: [SongWikiSection] {
        if let preloaded { return preloaded }
        if case .loaded(let loaded) = wiki.state { return loaded }
        return []
    }

    private var cardText: String {
        SongStoryCard.text(track: track, wikiSections: sections)
    }

    var body: some View {
        DiscoverCard(title: "歌曲故事卡", icon: "rectangle.on.rectangle.angled",
                     subtitle: "只用专辑信息与百科材料拼卡，没有材料就明说") {
            HStack(alignment: .top, spacing: Theme.Spacing.control) {
                CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(256))
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(
                        cornerRadius: Theme.Radius.detail, style: .continuous))
                    .overlay(
                        RoundedRectangle(
                            cornerRadius: Theme.Radius.detail, style: .continuous)
                            .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                Text(cardText)
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.primary)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if preloaded == nil, case .failed(let message) = wiki.state {
                Text("百科没加载出来：\(message)")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: Theme.Spacing.small) {
                ShareLink(item: cardText) {
                    Label("分享故事卡", systemImage: "square.and.arrow.up")
                        .font(Theme.Typography.caption.weight(.semibold))
                }
                .buttonStyle(.pressable)
                DiscoverChipButton(title: "存文字", icon: "doc.on.doc") {
                    Platform.copyToPasteboard(string: cardText)
                    ToastCenter.shared.show(String(localized: "故事卡文字已存到剪贴板"))
                }
                Spacer(minLength: 0)
            }
        }
        .task(id: track.id) {
            if preloaded == nil { await wiki.load(track: track) }
        }
    }
}

// MARK: - SongDNA

struct SongDNAView: View {
    let track: Track

    @State private var rows: [SongDNARow] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var didLoad = false
    private let player = PlayerService.shared

    var body: some View {
        DiscoverCard(title: "SongDNA", icon: "waveform.path.ecg",
                     subtitle: "采样与翻唱没有平台数据库可查，这里只列可核对的线索") {
            if isLoading {
                HStack(spacing: Theme.Spacing.small) {
                    ProgressView().controlSize(.small)
                    Text("正在找同名与版本线索…")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                }
            } else if let errorMessage {
                VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                    Text(errorMessage)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                    DiscoverChipButton(title: "重试", icon: "arrow.clockwise") {
                        Task { await load() }
                    }
                }
            } else if rows.isEmpty {
                Text(didLoad
                     ? "没找到同名、版本标记或相似线索。"
                     : "点下面按钮开始查找。")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                DiscoverChipButton(title: "查找关系线索", icon: "magnifyingglass") {
                    Task { await load() }
                }
            } else {
                ForEach(rows.prefix(12)) { row in
                    Button {
                        player.play(tracks: rows.map(\.track), source: .none,
                                    startAt: row.track)
                    } label: {
                        HStack(spacing: Theme.Spacing.control) {
                            CachedAsyncImage(url: row.track.album.picUrl?.resizedImageURL(128))
                                .frame(width: 44, height: 44)
                                .clipShape(RoundedRectangle(
                                    cornerRadius: Theme.Radius.standard, style: .continuous))
                            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                                Text(row.track.name)
                                    .font(Theme.Typography.trackTitle)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text("\(row.relation.rawValue) · \(row.note)")
                                    .font(Theme.Typography.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: row.relation.icon)
                                .foregroundStyle(Theme.accentText)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Text("线索不等于已证实：同名可能是翻唱，也可能只是撞名。")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false; didLoad = true }
        let provider = track.provider ?? MusicProviderContext.shared.current
        var candidates: [Track] = []
        var similar: [Track] = []
        var failures: [String] = []
        do {
            let result = try await MusicProviderContext.scope(provider) {
                try await MusicAPI.search(track.name, type: .songs, limit: 30)
            }
            candidates = result.songs ?? []
        } catch {
            failures.append(error.localizedDescription)
        }
        do {
            similar = try await MusicAPI.similarSongs(seed: track, limit: 15)
        } catch {
            // 相似推荐只有部分平台有；没有就只用同名线索，
            // 两边都失败才算真失败。
            if candidates.isEmpty { failures.append(error.localizedDescription) }
        }
        if candidates.isEmpty, similar.isEmpty, !failures.isEmpty {
            errorMessage = failures.joined(separator: "；")
            return
        }
        rows = SongDNA.relate(seed: track, candidates: candidates, similar: similar)
    }
}

// MARK: - 歌手音乐足迹

struct ArtistFootprintView: View {
    var artistName: String
    var artistKey: String
    var brief: String? = nil
    /// 已加载的专辑直接传进来；nil 时按 artistID 自己拉。
    var albums: [AlbumSummary]? = nil
    var artistID: Int? = nil
    var provider: MusicProvider? = nil

    @ObservedObject private var store = DiscoverSocialStore.shared
    @State private var loadedAlbums: [AlbumSummary] = []
    @State private var newPlace = ""
    @State private var loadError: String?

    private var effectiveAlbums: [AlbumSummary] { albums ?? loadedAlbums }

    private var points: [ArtistFootprintPoint] {
        var out = ArtistFootprint.points(fromBrief: brief)
        for place in store.footprintNotes[artistKey] ?? []
        where !out.contains(where: { $0.place == place }) {
            out.append(ArtistFootprint.point(forPlace: place, source: "本机补记"))
        }
        return out
    }

    var body: some View {
        DiscoverCard(title: "音乐足迹", icon: "map",
                     subtitle: "平台不给歌手地点：地图点只来自简介提及与你的补记") {
            mapCanvas
            if points.isEmpty {
                Text("简介里没提到地点，也还没有补记。可以在下面补一个你知道的城市。")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(points) { point in
                    HStack(spacing: Theme.Spacing.small) {
                        Image(systemName: "mappin.circle.fill")
                            .foregroundStyle(Theme.accentText)
                        Text(point.place)
                            .font(Theme.Typography.secondary.weight(.medium))
                        Text(point.source)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                        if point.source == "本机补记" {
                            Button {
                                store.removeFootprintNote(
                                    artistKey: artistKey, place: point.place)
                            } label: {
                                Image(systemName: "xmark.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("删除补记")
                        }
                    }
                }
            }
            HStack(spacing: Theme.Spacing.small) {
                TextField("补记一个地点，如 成都", text: $newPlace)
                    .font(Theme.Typography.secondary)
                    .padding(.horizontal, Theme.Spacing.control)
                    .padding(.vertical, Theme.Spacing.small)
                    .background(Theme.Surface.wash, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                DiscoverChipButton(title: "补记", icon: "plus") {
                    store.addFootprintNote(artistKey: artistKey, place: newPlace)
                    newPlace = ""
                }
            }
            timelineView
            if let loadError {
                Text("专辑年份没加载出来：\(loadError)")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: artistKey) {
            guard albums == nil, let artistID, artistID > 0 else { return }
            do {
                let response = try await MusicAPI.artistAlbums(
                    provider: provider ?? MusicProviderContext.shared.current,
                    id: artistID, limit: 100)
                loadedAlbums = response.hotAlbums
            } catch {
                loadError = error.localizedDescription
            }
        }
    }

    private var mapCanvas: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                    .fill(Theme.accent.opacity(0.07))
                // 经纬示意线，只作地图感，不代表真实边界。
                ForEach(1..<6, id: \.self) { index in
                    Path { path in
                        let x = geo.size.width * CGFloat(index) / 6
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: geo.size.height))
                    }
                    .stroke(Theme.Surface.hairline, lineWidth: 0.5)
                    Path { path in
                        let y = geo.size.height * CGFloat(index) / 6
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: geo.size.width, y: y))
                    }
                    .stroke(Theme.Surface.hairline, lineWidth: 0.5)
                }
                ForEach(points) { point in
                    VStack(spacing: 1) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Theme.accentText)
                        Text(point.place)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 4)
                            .background(Theme.Surface.cardFill, in: Capsule())
                    }
                    .position(x: geo.size.width * point.x,
                              y: geo.size.height * point.y)
                }
            }
        }
        .frame(height: 170)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        .accessibilityLabel("\(artistName) 的音乐足迹地图，共 \(points.count) 个地点")
    }

    @ViewBuilder
    private var timelineView: some View {
        let timeline = ArtistFootprint.timeline(albums: effectiveAlbums)
        if !timeline.isEmpty {
            let maxCount = timeline.map(\.count).max() ?? 1
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                Text("专辑年份")
                    .font(Theme.Typography.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: Theme.Spacing.small) {
                        ForEach(timeline, id: \.year) { entry in
                            VStack(spacing: Theme.Spacing.micro) {
                                Text("\(entry.count)")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Theme.accentText)
                                Capsule()
                                    .fill(Theme.accentGradient)
                                    .frame(width: 14,
                                           height: 12 + 44 * CGFloat(entry.count) / CGFloat(maxCount))
                                Text(String(entry.year))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, Theme.Spacing.tight)
                }
            }
        }
    }
}

// MARK: - 锐评

struct LikedRoastView: View {
    let tracks: [Track]
    @State private var showsRoast = false

    var body: some View {
        DiscoverCard(title: "锐评红心歌单", icon: "text.bubble",
                     subtitle: "按歌手集中度、风格构成与时长在本机算，句句带数字") {
            if showsRoast {
                ForEach(LikedRoast.lines(for: tracks), id: \.self) { line in
                    HStack(alignment: .top, spacing: Theme.Spacing.small) {
                        Image(systemName: "quote.opening")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.accentText)
                        Text(line)
                            .font(Theme.Typography.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: Theme.Spacing.small) {
                    ShareLink(item: LikedRoast.lines(for: tracks).joined(separator: "\n")) {
                        Label("分享锐评", systemImage: "square.and.arrow.up")
                            .font(Theme.Typography.caption.weight(.semibold))
                    }
                    .buttonStyle(.pressable)
                    DiscoverChipButton(title: "收起", icon: "chevron.up") {
                        showsRoast = false
                    }
                    Spacer(minLength: 0)
                }
            } else {
                DiscoverChipButton(title: tracks.isEmpty ? "先去点几颗红心" : "开始锐评",
                                   icon: "flame") {
                    showsRoast = true
                }
            }
        }
    }
}

// MARK: - 语音评论（本机）

struct VoiceCommentSection: View {
    let track: Track

    @ObservedObject private var store = DiscoverSocialStore.shared
    @StateObject private var recorder = VoiceCommentRecorder()

    var body: some View {
        DiscoverCard(title: "语音评论", icon: "mic",
                     subtitle: "平台评论接口只有文字，语音只存本机、不上传") {
            let notes = store.voiceNotes(for: track)
            if notes.isEmpty {
                Text("这首歌还没有本机语音评论。")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
            }
            ForEach(notes) { note in
                HStack(spacing: Theme.Spacing.control) {
                    Button {
                        recorder.togglePlay(note: note, store: store)
                    } label: {
                        Image(systemName: recorder.playingID == note.id
                              ? "stop.circle.fill" : "play.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(Theme.accentText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(recorder.playingID == note.id ? "停止" : "播放语音评论")
                    VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                        Text("\(Int(note.durationSeconds.rounded())) 秒语音")
                            .font(Theme.Typography.secondary.weight(.medium))
                        Text(note.createdAt.formatted(
                            date: .abbreviated, time: .shortened))
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                    Button(role: .destructive) {
                        store.deleteVoiceNote(id: note.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除语音评论")
                }
            }
            if recorder.isRecording {
                HStack(spacing: Theme.Spacing.control) {
                    Circle().fill(Color.red).frame(width: 10, height: 10)
                    Text("录制中 \(Int(recorder.elapsed)) 秒，最长 60 秒")
                        .font(Theme.Typography.secondary)
                    Spacer(minLength: 0)
                    DiscoverChipButton(title: "停下保存", icon: "stop.fill") {
                        recorder.stop(store: store)
                    }
                }
            } else {
                DiscoverChipButton(title: "录一条语音评论", icon: "mic.fill") {
                    Task { await recorder.start(store: store, track: track) }
                }
            }
            if let error = recorder.errorMessage {
                Text(error)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 协作歌单

struct CollabPlaylistSection: View {
    @ObservedObject private var store = DiscoverSocialStore.shared
    @ObservedObject private var player = PlayerService.shared
    @State private var newName = ""
    @State private var importText = ""
    @State private var selectedID: UUID?
    @State private var notice: String?

    private static let emojis = ["❤️", "🔥", "😂", "😢", "👏"]

    var body: some View {
        DiscoverCard(title: "协作歌单", icon: "person.2",
                     subtitle: "没有实时服务器：用协作码和朋友离线合并，表情随码一起走") {
            HStack(spacing: Theme.Spacing.small) {
                TextField("新歌单名", text: $newName)
                    .font(Theme.Typography.secondary)
                    .padding(.horizontal, Theme.Spacing.control)
                    .padding(.vertical, Theme.Spacing.small)
                    .background(Theme.Surface.wash, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                DiscoverChipButton(title: "新建", icon: "plus") {
                    let playlist = store.createCollab(name: newName)
                    selectedID = playlist.id
                    newName = ""
                }
            }
            HStack(spacing: Theme.Spacing.small) {
                Text("我的名字")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                TextField("我", text: $store.myName)
                    .font(Theme.Typography.secondary)
                    .frame(maxWidth: 120)
                    .padding(.horizontal, Theme.Spacing.control)
                    .padding(.vertical, Theme.Spacing.small)
                    .background(Theme.Surface.wash, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                Spacer(minLength: 0)
            }
            if store.collabPlaylists.isEmpty {
                Text("还没有协作歌单，先新建一个，或粘贴朋友的协作码导入。")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
            }
            ForEach(store.collabPlaylists) { playlist in
                collabRow(playlist)
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                TextField("粘贴朋友的协作码", text: $importText, axis: .vertical)
                    .lineLimit(1...3)
                    .font(Theme.Typography.caption)
                    .padding(Theme.Spacing.control)
                    .background(Theme.Surface.wash,
                                in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                            .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                DiscoverChipButton(title: "导入合并", icon: "arrow.down.doc") {
                    if let result = store.importCollab(code: importText) {
                        selectedID = result.playlist.id
                        notice = "已合并「\(result.playlist.name)」，新增 \(result.added) 首。"
                        importText = ""
                    } else {
                        notice = "协作码不对，检查是不是完整粘贴了。"
                    }
                }
            }
            if let notice {
                Text(notice)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            if let saveError = store.saveError {
                Text("本机保存失败：\(saveError)")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func collabRow(_ playlist: CollabPlaylist) -> some View {
        let isSelected = selectedID == playlist.id
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            Button {
                selectedID = isSelected ? nil : playlist.id
            } label: {
                HStack(spacing: Theme.Spacing.control) {
                    Image(systemName: "person.2.fill")
                        .foregroundStyle(Theme.accentText)
                    VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                        Text(playlist.name)
                            .font(Theme.Typography.trackTitle)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text("\(playlist.tracks.count) 首 · 成员 \(playlist.members.joined(separator: "、"))")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: isSelected ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isSelected {
                HStack(spacing: Theme.Spacing.small) {
                    DiscoverChipButton(title: "播放全部", icon: "play.fill") {
                        player.play(tracks: playlist.tracks.map(\.track), source: .none)
                    }
                    DiscoverChipButton(title: "加入正在播放", icon: "plus") {
                        if let current = player.currentTrack {
                            let added = store.addToCollab(id: playlist.id, tracks: [current])
                            notice = added > 0 ? "已加入《\(current.name)》。" : "这首已经在歌单里了。"
                        } else {
                            notice = "先播放一首歌，再把它加进来。"
                        }
                    }
                    if let code = CollabCode.encode(playlist) {
                        ShareLink(item: code) {
                            Label("发协作码", systemImage: "square.and.arrow.up")
                                .font(Theme.Typography.caption.weight(.semibold))
                        }
                        .buttonStyle(.pressable)
                    }
                    Spacer(minLength: 0)
                    Button(role: .destructive) {
                        store.deleteCollab(id: playlist.id)
                        selectedID = nil
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除协作歌单")
                }
                if playlist.tracks.isEmpty {
                    Text("歌单还是空的，播放一首歌后点「加入正在播放」。")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(playlist.tracks) { entry in
                    VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                        HStack(spacing: Theme.Spacing.control) {
                            CachedAsyncImage(url: entry.track.album.picUrl?.resizedImageURL(128))
                                .frame(width: 40, height: 40)
                                .clipShape(RoundedRectangle(
                                    cornerRadius: Theme.Radius.standard, style: .continuous))
                            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                                Text(entry.track.name)
                                    .font(Theme.Typography.secondary.weight(.semibold))
                                    .lineLimit(1)
                                Text("\(entry.track.artistNames) · \(entry.addedBy) 加入")
                                    .font(Theme.Typography.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Button {
                                player.play(
                                    tracks: playlist.tracks.map(\.track),
                                    source: .none, startAt: entry.track)
                            } label: {
                                Image(systemName: "play.circle")
                                    .foregroundStyle(Theme.accentText)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("播放")
                            Button(role: .destructive) {
                                store.removeFromCollab(id: playlist.id, trackID: entry.id)
                            } label: {
                                Image(systemName: "minus.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("移出歌单")
                        }
                        HStack(spacing: Theme.Spacing.tight) {
                            ForEach(Self.emojis, id: \.self) { emoji in
                                let count = entry.reactions[emoji] ?? 0
                                let mine = entry.myReactions.contains(emoji)
                                Button {
                                    store.toggleReaction(
                                        id: playlist.id, trackID: entry.id, emoji: emoji)
                                } label: {
                                    Text(count > 0 ? "\(emoji) \(count)" : emoji)
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, Theme.Spacing.small)
                                        .padding(.vertical, Theme.Spacing.tight)
                                        .background(
                                            mine ? AnyShapeStyle(Theme.accent.opacity(0.18))
                                                : AnyShapeStyle(Theme.Surface.wash),
                                            in: Capsule())
                                        .overlay(Capsule().strokeBorder(
                                            Theme.Surface.glassRim, lineWidth: 0.5))
                                }
                                .buttonStyle(.pressable)
                                .accessibilityLabel("表情 \(emoji)，共 \(count) 个")
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
        .padding(Theme.Spacing.control)
        .background(Theme.Surface.wash,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
    }
}

// MARK: - Blend 口味合成

struct TasteBlendSection: View {
    @ObservedObject private var store = DiscoverSocialStore.shared
    @ObservedObject private var history = LocalPlaybackHistory.shared
    @ObservedObject private var player = PlayerService.shared
    @State private var friendCode = ""
    @State private var friendName = ""
    @State private var friendTracks: [Track] = []
    @State private var result: BlendResult?
    @State private var notice: String?

    private var myTracks: [Track] {
        Array(history.records.prefix(50).map(\.song))
    }

    var body: some View {
        DiscoverCard(title: "Blend 口味合成", icon: "person.2.wave.2",
                     subtitle: "你的最近播放 + 朋友的口味码，共同歌手优先穿插") {
            Text("你的口味来自本机最近播放 \(myTracks.count) 首。把你的口味码发给朋友，或粘贴朋友的口味码合成。")
                .font(Theme.Typography.secondary)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Theme.Spacing.small) {
                if let code = TasteCode.encode(
                    TasteProfile(name: store.myName, tracks: Array(myTracks.prefix(30)))) {
                    ShareLink(item: code) {
                        Label("发我的口味码", systemImage: "square.and.arrow.up")
                            .font(Theme.Typography.caption.weight(.semibold))
                    }
                    .buttonStyle(.pressable)
                    DiscoverChipButton(title: "存口味码", icon: "doc.on.doc") {
                        Platform.copyToPasteboard(string: code)
                        ToastCenter.shared.show(String(localized: "口味码已存到剪贴板"))
                    }
                }
                Spacer(minLength: 0)
            }
            TextField("粘贴朋友的口味码", text: $friendCode, axis: .vertical)
                .lineLimit(1...3)
                .font(Theme.Typography.caption)
                .padding(Theme.Spacing.control)
                .background(Theme.Surface.wash,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                        .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            HStack(spacing: Theme.Spacing.small) {
                DiscoverChipButton(title: "合成 Blend", icon: "sparkles") {
                    synthesize()
                }
                if !store.collabPlaylists.isEmpty {
                    Menu {
                        ForEach(store.collabPlaylists) { playlist in
                            Button(playlist.name) {
                                friendName = playlist.name
                                friendTracks = playlist.tracks.map(\.track)
                                synthesize()
                            }
                        }
                    } label: {
                        Label("用协作歌单合成", systemImage: "person.2")
                            .font(Theme.Typography.caption.weight(.semibold))
                    }
                    .buttonStyle(.pressable)
                }
                Spacer(minLength: 0)
            }
            if let notice {
                Text(notice)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            if let result {
                VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                    Text("口味契合度 \(result.compatibility)%")
                        .font(Theme.Typography.cardTitle)
                        .foregroundStyle(Theme.accentText)
                    if !result.sharedArtists.isEmpty {
                        Text("共同歌手：\(result.sharedArtists.prefix(6).joined(separator: "、"))")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !result.sharedCategories.isEmpty {
                        Text("共同风格：\(result.sharedCategories.map(\.rawValue).joined(separator: "、"))")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: Theme.Spacing.small) {
                        DiscoverChipButton(title: "播放 Blend", icon: "play.fill") {
                            player.play(tracks: result.tracks, source: .none)
                        }
                        DiscoverChipButton(title: "存为歌单", icon: "square.and.arrow.down") {
                            store.saveGenerated(
                                name: "Blend · \(friendName.isEmpty ? "朋友" : friendName)",
                                prompt: "口味合成", tracks: result.tracks)
                            notice = "已存到生成歌单里。"
                        }
                        Spacer(minLength: 0)
                    }
                    ForEach(Array(result.tracks.prefix(10).enumerated()), id: \.element.id) { _, track in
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
                    if result.tracks.count > 10 {
                        Text("还有 \(result.tracks.count - 10) 首，播放时一起进队列。")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private func synthesize() {
        if !friendCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let profile = TasteCode.decode(friendCode) else {
                notice = "口味码不对，检查是不是完整粘贴了。"
                return
            }
            friendName = profile.name
            friendTracks = profile.tracks
        }
        guard !myTracks.isEmpty else {
            notice = "本机还没有最近播放，先听几首歌再合成。"
            return
        }
        guard !friendTracks.isEmpty else {
            notice = "先粘贴朋友的口味码，或选一个协作歌单。"
            return
        }
        result = TasteBlend.blend(mine: myTracks, theirs: friendTracks)
        notice = nil
    }
}

// MARK: - 在听人数与邀同听

struct ListeningPresenceCard: View {
    @ObservedObject private var together = ListenTogetherStore.shared
    @ObservedObject private var player = PlayerService.shared
    @State private var showsRoom = false

    var body: some View {
        DiscoverCard(title: "在听人数 · 邀同听", icon: "person.wave.2",
                     subtitle: "平台只给一起听房间成员数，全站有多少人在听这首歌没有接口，不编数字") {
            if let room = together.room {
                HStack(spacing: Theme.Spacing.control) {
                    Image(systemName: "person.3.fill")
                        .font(.title3)
                        .foregroundStyle(Theme.accentText)
                    VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                        Text("房间里 \(room.users.count) 人在听")
                            .font(Theme.Typography.cardTitle)
                        if let track = player.currentTrack {
                            Text("正在听《\(track.name)》")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: Theme.Spacing.small) {
                    if let url = together.invitationURL {
                        ShareLink(item: url) {
                            Label("邀请朋友同听", systemImage: "square.and.arrow.up")
                                .font(Theme.Typography.caption.weight(.semibold))
                        }
                        .buttonStyle(.pressable)
                    }
                    DiscoverChipButton(title: "打开房间", icon: "person.2") {
                        showsRoom = true
                    }
                    Spacer(minLength: 0)
                }
            } else {
                Text(player.currentTrack == nil
                     ? "先播放一首歌，再创建一起听房间邀请朋友。"
                     : "还没在房间里。创建房间后，这里会显示真实的房间人数。")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                DiscoverChipButton(title: "创建或加入一起听", icon: "person.badge.plus") {
                    showsRoom = true
                }
            }
        }
        .sheet(isPresented: $showsRoom) {
            ListenTogetherView()
        }
    }
}
