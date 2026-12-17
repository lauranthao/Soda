import SwiftUI

/// 听歌报告升级：音乐颜色、四格、心情。
/// 全部由本机听歌日志现算，不编造：
/// - 音乐颜色：常听歌曲封面的主色调（只用已缓存的封面，
///   没缓存就不显示，不为报告去联网下图）。
/// - 四格：最常听时段、连续聆听、单曲循环王、探索度。
/// - 心情：由时段分布、听完率、切歌率推导的聆听状态，
///   附一句依据说明，推导过程写在代码里可核对。
enum ReportInsights {
    // MARK: - 音乐颜色

    struct MusicColor {
        /// 色名（红 / 橙 / 黄 / 绿 / 青 / 蓝 / 靛蓝 / 粉 / 灰）。
        let name: String
        /// 代表色（常听封面主色的加权平均）。
        let color: Color
        /// 参与计算的封面张数。
        let coverCount: Int
        /// 该色在常听封面中的占比（0…1）。
        let share: Double
    }

    /// 色相（0…1）到色名。饱和度太低算灰。
    static func colorName(hue: Double, saturation: Double) -> String {
        if saturation < 0.14 { return String(localized: "灰") }
        switch hue {
        case ..<0.04, 0.96...: return String(localized: "红")
        case ..<0.10: return String(localized: "橙")
        case ..<0.17: return String(localized: "黄")
        case ..<0.42: return String(localized: "绿")
        case ..<0.52: return String(localized: "青")
        case ..<0.68: return String(localized: "蓝")
        case ..<0.82: return String(localized: "靛蓝")
        default: return String(localized: "粉")
        }
    }

    /// 由一组封面主色（色相 / 饱和 / 明度 + 权重）算音乐颜色：
    /// 按色名分组取权重最大的一组，代表色是组内加权平均。
    static func musicColor(
        samples: [(hue: Double, saturation: Double, brightness: Double, weight: Double)]
    ) -> MusicColor? {
        guard !samples.isEmpty else { return nil }
        var groups: [String: [(hue: Double, saturation: Double, brightness: Double, weight: Double)]] = [:]
        for sample in samples {
            groups[colorName(hue: sample.hue, saturation: sample.saturation), default: []].append(sample)
        }
        let totalWeight = samples.reduce(0) { $0 + $1.weight }
        guard totalWeight > 0,
              let best = groups.max(by: {
                  $0.value.reduce(0) { $0 + $1.weight } < $1.value.reduce(0) { $0 + $1.weight }
              }) else { return nil }
        let groupWeight = best.value.reduce(0) { $0 + $1.weight }
        // 色相是环形量，用单位向量平均，避免红跨 0 点被平均成青。
        var vectorX = 0.0
        var vectorY = 0.0
        var saturation = 0.0
        var brightness = 0.0
        for sample in best.value {
            let angle = sample.hue * 2 * Double.pi
            vectorX += cos(angle) * sample.weight
            vectorY += sin(angle) * sample.weight
            saturation += sample.saturation * sample.weight
            brightness += sample.brightness * sample.weight
        }
        var hue = atan2(vectorY, vectorX) / (2 * Double.pi)
        if hue < 0 { hue += 1 }
        return MusicColor(
            name: best.key,
            color: Color(hue: hue,
                         saturation: min(max(saturation / groupWeight, 0.25), 0.9),
                         brightness: min(max(brightness / groupWeight, 0.45), 0.9)),
            coverCount: samples.count,
            share: groupWeight / totalWeight)
    }

    /// 从报告的常听歌曲取已缓存封面算音乐颜色（不联网）。
    /// Sampling runs off the main thread, one cover at a time; this
    /// used to extract up to ten covers synchronously inside the
    /// report section's `body`.
    @MainActor
    static func musicColor(topSongs: [PeriodListeningReport.SongEntry]) async -> MusicColor? {
        var samples: [(hue: Double, saturation: Double, brightness: Double, weight: Double)] = []
        for entry in topSongs.prefix(10) {
            guard let url = entry.track.album.picUrl?.resizedImageURL(300),
                  let image = ImageCache.shared.cachedImage(for: url) else { continue }
            let colors = await ArtworkPalette.extractAsync(
                from: image, cacheKey: entry.track.album.picUrl ?? "")
            samples.append((hue: colors.primaryHue,
                            saturation: colors.primarySaturation,
                            brightness: colors.primaryBrightness,
                            weight: Double(max(entry.plays, 1))))
        }
        return musicColor(samples: samples)
    }

    // MARK: - 四格

    struct Tile: Identifiable {
        let icon: String
        let title: String
        let value: String
        let detail: String
        var id: String { title }
    }

    /// 四格：最常听时段 / 连续聆听 / 单曲循环王 / 探索度。
    static func tiles(report: PeriodListeningReport) -> [Tile] {
        var tiles: [Tile] = []

        if let peakHour = report.peakHour {
            tiles.append(Tile(
                icon: "clock",
                title: String(localized: "最常听时段"),
                value: String(localized: "\(peakHour) 点"),
                detail: daypartName(hour: peakHour)))
        } else {
            tiles.append(Tile(icon: "clock", title: String(localized: "最常听时段"),
                              value: "—", detail: String(localized: "暂无记录")))
        }

        tiles.append(Tile(
            icon: "flame",
            title: String(localized: "连续聆听"),
            value: String(localized: "\(report.longestStreak) 天"),
            detail: String(localized: "共听了 \(report.daysListened) 天")))

        if let top = report.topSongs.first, top.plays > 0 {
            tiles.append(Tile(
                icon: "repeat",
                title: String(localized: "单曲循环王"),
                value: top.track.name,
                detail: String(localized: "听了 \(top.plays) 次")))
        } else {
            tiles.append(Tile(icon: "repeat", title: String(localized: "单曲循环王"),
                              value: "—", detail: String(localized: "暂无记录")))
        }

        let plays = max(report.totalPlays, 1)
        let exploration = Double(report.uniqueSongs) / Double(plays)
        tiles.append(Tile(
            icon: "safari",
            title: String(localized: "探索度"),
            value: "\(Int((exploration * 100).rounded()))%",
            detail: exploration >= 0.7
                ? String(localized: "一直在听新歌")
                : exploration >= 0.4
                    ? String(localized: "新歌老歌各一半")
                    : String(localized: "偏爱反复听熟悉的歌")))
        return tiles
    }

    static func daypartName(hour: Int) -> String {
        switch hour {
        case 0..<5: return String(localized: "深夜")
        case 5..<9: return String(localized: "清晨")
        case 9..<12: return String(localized: "上午")
        case 12..<15: return String(localized: "午后")
        case 15..<18: return String(localized: "傍晚前")
        case 18..<21: return String(localized: "傍晚")
        default: return String(localized: "夜晚")
        }
    }

    // MARK: - 心情

    struct Mood {
        let icon: String
        let name: String
        /// 依据说明（时段 / 听完率 / 切歌率的真实数字）。
        let reason: String
    }

    /// 心情推导（规则写死、可核对）：
    /// - 夜晚（21 点后 + 5 点前）占比过半 → 夜里想事情；
    /// - 听完率 ≥ 0.8 且切歌率低 → 沉浸；
    /// - 切歌率 ≥ 0.45 → 心绪浮动，在找对的那首；
    /// - 清晨占比最高 → 向阳；
    /// - 其余 → 平稳陪伴。
    /// 听完率 = 每首实际听的秒数 / 歌长（封顶 1）的平均；
    /// 切歌率 = 听了不到 30 秒且不到一半的占比。
    static func mood(events: [ListeningLogStore.Event], calendar: Calendar) -> Mood? {
        let plays = events.filter(\.isPlay)
        guard plays.count >= 5 else { return nil }

        var nightCount = 0
        var morningCount = 0
        var completionSum = 0.0
        var completionCount = 0
        var skipCount = 0
        for event in events {
            let hour = calendar.component(.hour, from: event.startedAt)
            if hour >= 21 || hour < 5 { nightCount += 1 }
            if (5..<9).contains(hour) { morningCount += 1 }
            if event.song.duration > 0, event.listenedSeconds > 0 {
                completionSum += min(event.listenedSeconds / event.song.duration, 1)
                completionCount += 1
            }
            if event.seeded != true, !event.isPlay { skipCount += 1 }
        }
        let total = Double(events.count)
        let nightShare = Double(nightCount) / total
        let morningShare = Double(morningCount) / total
        let completion = completionCount > 0 ? completionSum / Double(completionCount) : 0
        let skipShare = Double(skipCount) / total

        let nightPercent = Int((nightShare * 100).rounded())
        let completionPercent = Int((completion * 100).rounded())
        let skipPercent = Int((skipShare * 100).rounded())

        if nightShare >= 0.5 {
            return Mood(icon: "moon.stars", name: String(localized: "夜里想事情"),
                        reason: String(localized: "\(nightPercent)% 的歌在夜里听，平均听完 \(completionPercent)%"))
        }
        if skipShare >= 0.45 {
            return Mood(icon: "wind", name: String(localized: "心绪浮动"),
                        reason: String(localized: "\(skipPercent)% 的歌没听完就在找下一首"))
        }
        if completion >= 0.8 {
            return Mood(icon: "leaf", name: String(localized: "沉浸其中"),
                        reason: String(localized: "平均每首听完 \(completionPercent)%，很少切歌"))
        }
        if morningShare >= 0.4 {
            return Mood(icon: "sunrise", name: String(localized: "向阳而行"),
                        reason: String(localized: "\(Int((morningShare * 100).rounded()))% 的歌在清晨听"))
        }
        return Mood(icon: "heart", name: String(localized: "平稳陪伴"),
                    reason: String(localized: "平均每首听完 \(completionPercent)%，节奏很稳"))
    }
}

/// 报告页新增三块：音乐颜色横幅、四格、心情卡。
struct ReportInsightsSection: View {
    let report: PeriodListeningReport
    let calendar: Calendar

    @State private var musicColor: ReportInsights.MusicColor?

    /// Recompute only when the top songs actually change, not on
    /// every body evaluation.
    private var musicColorTaskID: String {
        report.topSongs.prefix(10)
            .map { "\($0.track.id):\($0.plays)" }
            .joined(separator: ",")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            if let musicColor {
                musicColorBanner(musicColor)
            }
            tilesGrid
            if let mood = ReportInsights.mood(events: report.events, calendar: calendar) {
                moodCard(mood)
            }
        }
        .task(id: musicColorTaskID) {
            musicColor = await ReportInsights.musicColor(topSongs: report.topSongs)
        }
    }

    private func musicColorBanner(_ musicColor: ReportInsights.MusicColor) -> some View {
        HStack(spacing: Theme.Spacing.component) {
            Circle()
                .fill(musicColor.color)
                .frame(width: 52, height: 52)
                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(Theme.Shadow.card)
            VStack(alignment: .leading, spacing: 2) {
                Text("你的音乐颜色 · \(musicColor.name)")
                    .font(Theme.Typography.body.weight(.semibold))
                    .tracking(-0.2)
                Text("常听歌曲封面里，\(musicColor.name)色占 \(Int((musicColor.share * 100).rounded()))%（按 \(musicColor.coverCount) 张已缓存封面算）")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.component)
        .background(
            LinearGradient(colors: [musicColor.color.opacity(0.28), Theme.Surface.cardFill],
                           startPoint: .leading, endPoint: .trailing),
            in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
    }

    private var tilesGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: Theme.Spacing.small),
                            GridItem(.flexible(), spacing: Theme.Spacing.small)],
                  spacing: Theme.Spacing.small) {
            ForEach(ReportInsights.tiles(report: report)) { tile in
                VStack(alignment: .leading, spacing: 4) {
                    Label(tile.title, systemImage: tile.icon)
                        .font(Theme.Typography.caption.weight(.semibold))
                        .foregroundStyle(Theme.accentText)
                    Text(tile.value)
                        .font(Theme.Typography.cardTitle)
                        .lineLimit(1)
                    Text(tile.detail)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Spacing.component)
                .background(Theme.Surface.cardFill,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                        .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            }
        }
    }

    private func moodCard(_ mood: ReportInsights.Mood) -> some View {
        HStack(spacing: Theme.Spacing.component) {
            Image(systemName: mood.icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 48, height: 48)
                .background(Theme.accentGradient,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                        .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(Theme.Shadow.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("这段时间的聆听心情 · \(mood.name)")
                    .font(Theme.Typography.body.weight(.semibold))
                    .tracking(-0.2)
                Text(mood.reason)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.component)
        .background(Theme.Surface.cardFill,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
    }
}
