import SwiftUI

/// 歌曲百科（batch 腿 A item 9）。
///
/// 端点：网易 `/api/song/play/about/block/page`（eapi，songId）。响应是 blocks → creatives →
/// resources 三层，uiElement 里带标题/描述/图片；类型按 creativeType
/// 分：songtag/songbiztag 是标签组，songcomment 是引言，sheet 是属性行，
/// 其余按标题 + 正文渲染。未知 creativeType 不崩：有内容就按默认行
/// 显示，没内容就跳过。
///
/// 只对网易歌曲开放：Track.isNetEaseResolvable 为 false（QQ/酷狗/汽水/
/// 波点曲目）或 id <= 0 时不发请求，直接说明“百科仅支持网易歌曲”。
/// 端点调不通 / 返回空时显示空态或错误 + 重试，不编百科正文。
struct SongWikiView: View {
    let track: Track

    @StateObject private var model = SongWikiModel()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    private let player = PlayerService.shared

    var body: some View {
        #if os(iOS)
        NavigationStack {
            wikiContent
                .navigationTitle("歌曲百科")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("完成") { dismiss() }
                    }
                }
        }
        .sheetWallpaperBackground()
        .sheetChrome()
        .task { await model.load(track: track) }
        #else
        wikiContent
            .navigationTitle("歌曲百科")
            .sheetWallpaperBackground()
            .task { await model.load(track: track) }
        #endif
    }

    private var wikiContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                songHero
                    .padding(.horizontal, Theme.Layout.contentInset)
                switch model.state {
                case .loading:
                    wikiSkeleton
                case .loaded(let sections):
                    ForEach(sections) { section in
                        VStack(alignment: .leading,
                               spacing: Theme.Layout.sectionHeaderSpacing) {
                            if let title = section.title {
                                wikiSectionHeader(title: title)
                                    .padding(.horizontal, Theme.Layout.contentInset)
                            }
                            wikiSectionCard(rows: section.rows)
                                .padding(.horizontal, Theme.Layout.contentInset)
                        }
                    }
                case .empty(let reason):
                    EmptyStateView(icon: "book", title: LocalizedStringKey(reason))
                        .frame(minHeight: 200)
                case .failed(let message):
                    ErrorStateView(message: message) { Task { await model.load(track: track) } }
                        .frame(minHeight: 200)
                }
                // 故事卡与 SongDNA 跟着这首歌：百科加载完就用
                // 已加载段落拼卡，空/失败时只写专辑信息。
                if case .loading = model.state {
                    EmptyView()
                } else {
                    SongStoryCardView(track: track, preloaded: loadedSections)
                        .padding(.horizontal, Theme.Layout.contentInset)
                    SongDNAView(track: track)
                        .padding(.horizontal, Theme.Layout.contentInset)
                    VoiceCommentSection(track: track)
                        .padding(.horizontal, Theme.Layout.contentInset)
                }
            }
            .padding(.top, Theme.Layout.pageTopPadding)
            .padding(.bottom, Theme.Layout.pageBottomPadding)
        }
        // Sheets had no wallpaper at all (2026-12-06 sheet-wallpaper
        // leg). The content is a ScrollView, transparent by default.
    }

    private var loadedSections: [SongWikiSection] {
        if case .loaded(let sections) = model.state { return sections }
        return []
    }

    // MARK: - Hero

    /// The song itself, on its own cover: the artwork blurred into a
    /// tinted glass backdrop, a scheme veil over it so text stays
    /// readable in every theme and both schemes, the cover and
    /// titles in front, meta as quiet chips, play and favourite
    /// below. No purple anywhere — the tint is the cover's own.
    private var songHero: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            HStack(alignment: .top, spacing: Theme.Spacing.component) {
                CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(384))
                    .frame(width: 112, height: 112)
                    .clipShape(RoundedRectangle(
                        cornerRadius: Theme.Radius.detail, style: .continuous))
                    .overlay(
                        RoundedRectangle(
                            cornerRadius: Theme.Radius.detail, style: .continuous)
                            .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                    )
                    .themeShadow(Theme.Shadow.heroCover)
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    HStack(spacing: Theme.Spacing.tight) {
                        PlatformMark(provider: .netease, size: 16)
                        Text("歌曲百科")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                    }
                    Text(track.name)
                        .font(Theme.Typography.detailHeroTitle)
                        .foregroundStyle(.primary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    if !track.artistNames.isEmpty {
                        Text(track.artistNames)
                            .font(Theme.Typography.secondary.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            metaChips

            HStack(spacing: Theme.Spacing.control) {
                DetailPlayButton {
                    let source: PlaySource = track.album.id > 0 ? .album(track.album.id) : .none
                    player.play(tracks: [track], source: source)
                    dismiss()
                }
                TrackFavoriteStar(track: track)
                Spacer(minLength: 0)
            }
        }
        .padding(Theme.Spacing.component)
        .background { heroBackdrop }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
        .themeShadow(Theme.Shadow.heroCover)
    }

    private var heroBackdrop: some View {
        ZStack {
            CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(384))
                .blur(radius: 44)
                .saturation(1.25)
            // The veil: white in light, black in dark, stronger at
            // the bottom where the chips and controls sit. The cover
            // tints through it; the text never fights the artwork.
            LinearGradient(
                colors: [
                    veilColor.opacity(0.52),
                    veilColor.opacity(0.72),
                    veilColor.opacity(0.86),
                ],
                startPoint: .top, endPoint: .bottom)
            Theme.Surface.settingsGlassFill
        }
    }

    private var veilColor: Color {
        colorScheme == .dark ? .black : .white
    }

    private var metaChips: some View {
        HStack(spacing: Theme.Spacing.small) {
            if !track.album.name.isEmpty {
                metaChip(icon: "opticaldisc", text: track.album.name)
            }
            metaChip(icon: "clock", text: Formatters.duration(track.duration))
            if track.trackNo > 0 {
                metaChip(icon: "list.number",
                         text: String(localized: "第 \(track.trackNo) 首"))
            }
            Spacer(minLength: 0)
        }
    }

    private func metaChip(icon: String, text: String) -> some View {
        HStack(spacing: Theme.Spacing.micro) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
            Text(text)
                .font(.caption.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, Theme.Spacing.control)
        .padding(.vertical, 6)
        .background(Theme.Surface.wash, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
    }

    // MARK: - Sections

    /// Section title with an accent tick: one hierarchy step below
    /// the hero, above the card rows.
    private func wikiSectionHeader(title: String) -> some View {
        HStack(spacing: Theme.Spacing.small) {
            Capsule()
                .fill(Theme.accent)
                .frame(width: 3, height: 18)
            Text(title)
                .font(Theme.Typography.sectionTitle)
                .tracking(-0.4)
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// One section as a glass card: material, the settings glass
    /// fill over it, a glass-rim stroke. Rows inside, hairlines
    /// between them. Rides semantic tokens, so all four themes and
    /// both schemes follow.
    private func wikiSectionCard(rows: [SongWikiRow]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Divider().overlay(Theme.Surface.hairline)
                }
                wikiRow(row)
            }
        }
        .padding(Theme.Spacing.component)
        .background(.ultraThinMaterial,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .background(Theme.Surface.settingsGlassFill,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
    }

    /// Text-shaped loading skeleton: two glass cards shaped like the
    /// sections that will load (not song rows).
    private var wikiSkeleton: some View {
        VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
            ForEach(0..<2, id: \.self) { _ in
                GeometryReader { geo in
                    VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                        SkeletonView(cornerRadius: Theme.Radius.badge)
                            .frame(width: geo.size.width * 0.8, height: 12)
                        SkeletonView(cornerRadius: Theme.Radius.badge)
                            .frame(width: geo.size.width * 0.6, height: 12)
                        SkeletonView(cornerRadius: Theme.Radius.badge)
                            .frame(width: geo.size.width * 0.45, height: 12)
                    }
                    .padding(Theme.Spacing.component)
                }
                .frame(height: 84)
                .background(.ultraThinMaterial,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                        .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                )
            }
        }
        .padding(.horizontal, Theme.Layout.contentInset)
    }

    @ViewBuilder
    private func wikiRow(_ row: SongWikiRow) -> some View {
        switch row {
        case .text(let title, let body):
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                if let title, !title.isEmpty {
                    Text(title)
                        .font(Theme.Typography.cardTitle)
                        .foregroundStyle(.primary)
                }
                Text(body)
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .tags(let title, let values):
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                if !title.isEmpty {
                    Text(title)
                        .font(Theme.Typography.cardTitle)
                        .foregroundStyle(.primary)
                }
                // Chips flow: wraps onto multiple lines, same capsule
                // metrics as the search history chips.
                TagFlowLayout(spacing: Theme.Spacing.small) {
                    ForEach(values, id: \.self) { value in
                        Text(value)
                            .font(.system(size: 15, weight: .semibold))
                            .padding(.horizontal, Theme.Spacing.component)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(Theme.accent.opacity(0.12)))
                            .overlay(Capsule().strokeBorder(
                                Theme.accent.opacity(0.22), lineWidth: 0.5))
                            .foregroundStyle(Theme.accentText)
                    }
                }
            }
        case .quote(let body, let attribution):
            HStack(alignment: .top, spacing: Theme.Spacing.control) {
                Image(systemName: "quote.opening")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    Text(body)
                        .font(Theme.Typography.body)
                        .foregroundStyle(.primary)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                    if let attribution, !attribution.isEmpty {
                        Text(attribution)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(Theme.Spacing.component)
            .background(Theme.accent.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(0.16), lineWidth: 0.5)
            )
        }
    }
}

/// 一行百科内容：正文、标签组或引言。
enum SongWikiRow: Identifiable, Hashable {
    case text(title: String?, body: String)
    case tags(title: String, values: [String])
    case quote(body: String, attribution: String?)

    var id: String {
        switch self {
        case .text(let title, let body): return "text:\(title ?? ""):\(body)"
        case .tags(let title, let values): return "tags:\(title):\(values.joined(separator: ","))"
        case .quote(let body, let attribution): return "quote:\(body):\(attribution ?? "")"
        }
    }
}

struct SongWikiSection: Identifiable, Hashable {
    let id: String
    /// Nil when the block has no title: the section renders as a
    /// bare card, never a second "歌曲百科" heading.
    let title: String?
    let rows: [SongWikiRow]
}

/// 标签 chips 的自动换行布局：系统没有现成的 flow layout，用
/// Layout 协议按行排（宽了就换行），行间距与列间距都用传入值。
private struct TagFlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        layout(proposal: proposal, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let placements = layout(proposal: proposal, subviews: subviews).placements
        for (index, point) in placements.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                                  proposal: ProposedViewSize(subviews[index].sizeThatFits(.unspecified)))
        }
    }

    private func layout(proposal: ProposedViewSize, subviews: Subviews)
        -> (size: CGSize, placements: [CGPoint]) {
        let width = proposal.width ?? .infinity
        var placements: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            placements.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: width, height: y + rowHeight), placements)
    }
}

@MainActor
final class SongWikiModel: ObservableObject {
    enum State {
        case loading
        case loaded([SongWikiSection])
        case empty(reason: String)
        case failed(String)
    }

    @Published private(set) var state: State = .loading

    func load(track: Track) async {
        state = .loading
        guard track.isNetEaseResolvable, track.id > 0 else {
            state = .empty(reason: "百科仅支持网易歌曲")
            return
        }
        do {
            let data = try await MusicClient.shared.eapi(
                "/song/play/about/block/page", ["songId": track.id])
            let resp = try MusicClient.shared.decoded(SongWikiResponse.self, from: data)
            guard let payload = resp.data else {
                state = .empty(reason: "暂无百科内容")
                return
            }
            let sections = SongWikiModel.sections(from: payload.blocks)
            state = sections.isEmpty ? .empty(reason: "暂无百科内容") : .loaded(sections)
        } catch {
            if !Task.isCancelled { state = .failed(error.localizedDescription) }
        }
    }

    /// blocks → 展示用的 sections：只留有内容的 creative，未知类型按
    /// 默认行处理。纯函数，可单测。
    nonisolated static func sections(from blocks: [SongWikiBlock]) -> [SongWikiSection] {
        var sections: [SongWikiSection] = []
        for (blockIndex, block) in blocks.enumerated() {
            var rows: [SongWikiRow] = []
            for creative in block.creatives {
                // `rows` here is the local array; the builder is
                // `SongWikiModel.rows(for:)` — qualify it, or the
                // local shadows the function (build #28).
                rows += Self.rows(for: creative)
            }
            guard !rows.isEmpty else { continue }
            let title = block.uiElement?.mainTitle?.title?.nonEmpty
                ?? block.creatives.first?.uiElement?.mainTitle?.title?.nonEmpty
            sections.append(SongWikiSection(id: "\(block.code)-\(blockIndex)", title: title, rows: rows))
        }
        return sections
    }

    private nonisolated static func rows(for creative: SongWikiCreative) -> [SongWikiRow] {
        let type = creative.creativeType?.lowercased() ?? ""
        let title = creative.uiElement?.mainTitle?.title?.nonEmpty
        let bodyTexts = creative.uiElement?.bodyTexts ?? []
        switch type {
        case "songtag", "songbiztag":
            let values = unique(
                creative.resources.compactMap { $0.uiElement?.mainTitle?.title?.nonEmpty } + bodyTexts)
            guard !values.isEmpty else { return [] }
            return [.tags(title: title ?? "标签", values: values)]
        case "songcomment":
            return creative.resources.compactMap { resource in
                guard let body = resource.uiElement?.descriptions.first?.description?.nonEmpty
                        ?? resource.uiElement?.bodyTexts.first else { return nil }
                return .quote(body: body, attribution: resource.uiElement?.mainTitle?.title?.nonEmpty)
            }
        case "sheet":
            // The "共 N 项" row is dead content: not tappable, no
            // detail, and this sheet has no working destination for
            // it — so the row is dropped instead of shown.
            return []
        default:
            var rows: [SongWikiRow] = []
            if !bodyTexts.isEmpty {
                rows.append(.text(title: title, body: bodyTexts.joined(separator: "\n")))
            }
            for resource in creative.resources {
                guard let resourceTitle = resource.uiElement?.mainTitle?.title?.nonEmpty else { continue }
                let resourceBody = resource.uiElement?.bodyTexts.joined(separator: "\n") ?? ""
                rows.append(.text(title: resourceTitle, body: resourceBody))
            }
            return rows
        }
    }

    private nonisolated static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

// MARK: - 百科响应（只按实际返回的字段解，缺字段就按空处理）

private struct SongWikiResponse: Decodable {
    let code: Int?
    let data: SongWikiPayload?
    let message: String?

    private enum CodingKeys: String, CodingKey { case code, data, message, msg }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try? c.decode(Int.self, forKey: .code)
        data = try? c.decode(SongWikiPayload.self, forKey: .data)
        message = (try? c.decode(String.self, forKey: .message))
            ?? (try? c.decode(String.self, forKey: .msg))
    }
}

struct SongWikiPayload: Decodable {
    let blocks: [SongWikiBlock]

    private enum CodingKeys: String, CodingKey { case blocks }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        blocks = (try? c.decode([SongWikiBlock].self, forKey: .blocks)) ?? []
    }
}

struct SongWikiBlock: Decodable {
    let code: String
    let uiElement: SongWikiUIElement?
    let creatives: [SongWikiCreative]

    private enum CodingKeys: String, CodingKey { case code, uiElement, creatives }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = (try? c.decode(String.self, forKey: .code)) ?? ""
        uiElement = try? c.decode(SongWikiUIElement.self, forKey: .uiElement)
        creatives = (try? c.decode([SongWikiCreative].self, forKey: .creatives)) ?? []
    }
}

struct SongWikiCreative: Decodable {
    let creativeType: String?
    let uiElement: SongWikiUIElement?
    let resources: [SongWikiResource]

    private enum CodingKeys: String, CodingKey { case creativeType, uiElement, resources }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        creativeType = try? c.decode(String.self, forKey: .creativeType)
        uiElement = try? c.decode(SongWikiUIElement.self, forKey: .uiElement)
        resources = (try? c.decode([SongWikiResource].self, forKey: .resources)) ?? []
    }
}

struct SongWikiResource: Decodable {
    let resourceType: String?
    let resourceID: String?
    let uiElement: SongWikiUIElement?

    private enum CodingKeys: String, CodingKey { case resourceType, resourceId, uiElement }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        resourceType = try? c.decode(String.self, forKey: .resourceType)
        if let string = try? c.decode(String.self, forKey: .resourceId) {
            resourceID = string
        } else if let number = try? c.decode(Int64.self, forKey: .resourceId) {
            resourceID = String(number)
        } else {
            resourceID = nil
        }
        uiElement = try? c.decode(SongWikiUIElement.self, forKey: .uiElement)
    }
}

struct SongWikiUIElement: Decodable {
    let mainTitle: SongWikiTitle?
    let subTitles: [SongWikiTitle]
    let descriptions: [SongWikiDescription]
    let buttons: [SongWikiButton]

    private enum CodingKeys: String, CodingKey {
        case mainTitle, subTitle, subTitles, descriptions, buttons
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mainTitle = try? c.decode(SongWikiTitle.self, forKey: .mainTitle)
        var subs = (try? c.decode([SongWikiTitle].self, forKey: .subTitles)) ?? []
        if subs.isEmpty, let single = try? c.decode(SongWikiTitle.self, forKey: .subTitle) {
            subs = [single]
        }
        subTitles = subs
        descriptions = (try? c.decode([SongWikiDescription].self, forKey: .descriptions)) ?? []
        buttons = (try? c.decode([SongWikiButton].self, forKey: .buttons)) ?? []
    }

    /// 正文行：描述 + 副标题，去空去重。
    var bodyTexts: [String] {
        var seen = Set<String>()
        return (descriptions.compactMap(\.description?.nonEmpty)
                + subTitles.compactMap(\.title?.nonEmpty))
            .filter { seen.insert($0).inserted }
    }
}

struct SongWikiTitle: Decodable {
    let title: String?
}

struct SongWikiDescription: Decodable {
    let description: String?
}

struct SongWikiButton: Decodable {
    let text: String?
}

private extension String {
    /// 空白串按 nil 算（标题/正文去空用）。
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
