import SwiftUI
import UIKit

/// 本机听歌报告：只用本机播放记录，不联网、不读账号。
///
/// 数据来自 `ListeningLogStore`：每次听歌会话一条事件（开始时间 +
/// 实际听到的秒数）。周期切换（周 / 月 / 年 / 全部）+ 前后翻期，
/// 分享卡片用 ImageRenderer 渲染成图。一条会话算一次播放的口径：
/// 听到 30 秒，或短歌听到一半。
struct ListeningReportView: View {
    @ObservedObject private var log = ListeningLogStore.shared
    @ObservedObject private var history = LocalPlaybackHistory.shared
    @State private var period: ReportPeriod = .week
    @State private var weekOffset = 0
    @State private var monthOffset = 0
    @State private var yearOffset = 0
    /// The rendered share picture, in one value: the sheet is driven
    /// by this single optional (`.sheet(item:)`), and its content is
    /// built only from it. The old shape drove the sheet by a boolean
    /// and read the picture from a separately-set value, set
    /// back-to-back in the button — on the first tap the sheet could
    /// open before that value landed and present a blank sheet.
    @State private var shareTarget: ReportShareTarget?
    @State private var showClearConfirm = false
    /// Share-picture rendering failed: shown as an alert instead
    /// of the button silently doing nothing.
    @State private var shareError: String?
    /// Cached report + label: recomputed only when the period, the
    /// offset or the log changes — never on every body evaluation.
    @State private var cachedReport: PeriodListeningReport?
    @State private var cachedReportKey = ""
    @State private var cachedPeriodLabel: String?
    /// Pre-rendered share picture for the current report, rendered
    /// when the content changes so the tap only has to assign it.
    @State private var cachedShareImage: UIImage?
    @State private var cachedShareImageKey = ""
    private let player = PlayerService.shared

    /// One rendered report picture for one share-sheet opening, in a
    /// single value so the sheet can never open with a stale or missing
    /// picture.
    private struct ReportShareTarget: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    /// 周从周日开始，与参照的周视图一致。
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 1
        calendar.timeZone = .current
        return calendar
    }

    private var periodInterval: DateInterval? {
        let now = Date()
        switch period {
        case .week:
            let ref = calendar.date(byAdding: .weekOfYear, value: weekOffset, to: now) ?? now
            return calendar.dateInterval(of: .weekOfYear, for: ref)
        case .month:
            let ref = calendar.date(byAdding: .month, value: monthOffset, to: now) ?? now
            return calendar.dateInterval(of: .month, for: ref)
        case .year:
            let ref = calendar.date(byAdding: .year, value: yearOffset, to: now) ?? now
            return calendar.dateInterval(of: .year, for: ref)
        case .all:
            return nil
        }
    }

    private var filteredEvents: [ListeningLogStore.Event] {
        guard let interval = periodInterval else { return log.events }
        return log.events.filter { interval.contains($0.startedAt) }
    }

    /// Cache key: period + offset + log fingerprint. Events only
    /// append (or clear/seed), so count + last event id notices
    /// every change.
    private var reportCacheKey: String {
        "\(period.rawValue)|\(weekOffset)|\(monthOffset)|\(yearOffset)|\(log.events.count)|\(log.events.last?.id ?? "-")"
    }

    /// Share-picture key: the report key plus whether the top cover
    /// is already in the image cache, so the picture is re-rendered
    /// with the real cover once it lands instead of keeping the
    /// music-note placeholder.
    private var shareImageKey: String {
        "\(reportCacheKey)|\(shareCoverImage() != nil)"
    }

    /// The report, from cache when the key still matches. The first
    /// frame after a key change computes it directly; the refresh
    /// task below then stores it so later body evaluations reuse it
    /// instead of re-running the full statistics over the events.
    private var report: PeriodListeningReport {
        if let cachedReport, cachedReportKey == reportCacheKey { return cachedReport }
        return computeReport()
    }

    private func computeReport() -> PeriodListeningReport {
        PeriodListeningReport(events: filteredEvents, period: period,
                              interval: periodInterval, calendar: calendar)
    }

    private var periodLabel: String {
        if let cachedPeriodLabel, cachedReportKey == reportCacheKey { return cachedPeriodLabel }
        return computePeriodLabel()
    }

    private func computePeriodLabel() -> String {
        switch period {
        case .week:
            if weekOffset == 0 { return "本周" }
            guard let interval = periodInterval else { return "本周" }
            let formatter = ReportFormatters.monthDay
            return "\(formatter.string(from: interval.start)) – \(formatter.string(from: interval.end.addingTimeInterval(-1)))"
        case .month:
            if monthOffset == 0 { return "本月" }
            guard let interval = periodInterval else { return "本月" }
            return ReportFormatters.periodLabel.string(from: interval.start)
        case .year:
            if yearOffset == 0 { return "今年" }
            guard let interval = periodInterval else { return "今年" }
            return ReportFormatters.year.string(from: interval.start)
        case .all:
            return "全部时间"
        }
    }

    private var canGoNext: Bool {
        switch period {
        case .week: return weekOffset < 0
        case .month: return monthOffset < 0
        case .year: return yearOffset < 0
        case .all: return false
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                PageTitleHeader(title: "听歌报告")
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.top, Theme.Layout.pageTopPadding)

                // The period switcher is always on the page: with no
                // data (or none in this period) it used to vanish
                // with the content, leaving no way to switch period.
                periodPicker
                if log.events.isEmpty {
                    EmptyStateView(icon: "chart.bar", title: "暂无播放记录")
                        .frame(minHeight: 300)
                } else if report.isEmpty {
                    EmptyStateView(icon: "calendar", title: "这段时间没有听歌")
                        .frame(minHeight: 300)
                } else {
                    heroCard
                    ReportInsightsSection(report: report, calendar: calendar)
                        .padding(.horizontal, Theme.Layout.contentInset)
                    trendSection
                    topSongsSection
                    topArtistsSection
                    footnote
                }

                PlayerClearanceSpacer()
                    .padding(.bottom, Theme.Layout.pageBottomPadding)
            }
        }
        #if os(macOS)
        .navigationTitle("听歌报告")
        #endif
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label("清除听歌记录", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert("生成分享卡片失败", isPresented: Binding(
            get: { shareError != nil },
            set: { if !$0 { shareError = nil } }
        )) {
            Button("好", role: .cancel) { shareError = nil }
        } message: {
            Text(shareError ?? "")
        }
        .alert("清除听歌记录？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) { log.clear() }
        } message: {
            Text("只清除这台设备上的听歌记录，不影响歌单和收藏。")
        }
        .sheet(item: $shareTarget) { target in
            shareSheet(image: target.image)
        }
        .task {
            log.seedIfEmpty(from: history)
        }
        .task(id: reportCacheKey) {
            cachedReport = computeReport()
            cachedPeriodLabel = computePeriodLabel()
            cachedReportKey = reportCacheKey
        }
        .task(id: shareImageKey) {
            // Pre-render when the report content changes (or the top
            // cover lands in the cache), so the tap finds the picture
            // already rendered instead of rasterizing 1080x1920
            // inside the tap handler.
            guard !report.isEmpty else { return }
            if let image = renderShareImage() {
                cachedShareImage = image
                cachedShareImageKey = shareImageKey
            }
        }
    }

    // MARK: - 周期选择

    private var periodPicker: some View {
        VStack(spacing: Theme.Spacing.component) {
            Picker("周期", selection: $period) {
                ForEach(ReportPeriod.allCases, id: \.self) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: period) { _ in
                weekOffset = 0
                monthOffset = 0
                yearOffset = 0
            }

            if period != .all {
                HStack {
                    Button {
                        stepPeriod(by: -1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(Theme.Typography.secondary.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .compatGlass(interactive: true, in: Circle())
                            .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                            .themeShadow(Theme.Shadow.cover)
                    }
                    .buttonStyle(.pressable)
                    Spacer()
                    Text(periodLabel)
                        .font(Theme.Typography.body.weight(.semibold))
                        .tracking(-0.2)
                        .monospacedDigit()
                    Spacer()
                    Button {
                        stepPeriod(by: 1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(Theme.Typography.secondary.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .compatGlass(interactive: true, in: Circle())
                            .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                            .themeShadow(Theme.Shadow.cover)
                    }
                    .buttonStyle(.pressable)
                    .disabled(!canGoNext)
                    .opacity(canGoNext ? 1 : 0.3)
                }
            } else {
                Text(periodLabel)
                    .font(Theme.Typography.body.weight(.semibold))
                    .tracking(-0.2)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .padding(Theme.Spacing.component)
        .background(Theme.Surface.cardFill,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        .themeShadow(Theme.Shadow.cover)
        .padding(.horizontal, Theme.Layout.contentInset)
    }

    private func stepPeriod(by step: Int) {
        switch period {
        case .week: weekOffset += step
        case .month: monthOffset += step
        case .year: yearOffset += step
        case .all: break
        }
    }

    // MARK: - 大卡

    private var heroCard: some View {
        ZStack {
            // 底：强调色深端到黑的渐变；有头名歌曲时盖一层模糊封面。
            LinearGradient(
                colors: [Theme.accentDeep, Color.black.opacity(0.85)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            if let coverURL = report.topSongs.first?.track.album.picUrl {
                CachedAsyncImage(url: coverURL.resizedImageURL(400), animated: false)
                    .scaledToFill()
                    .blur(radius: 20)
                    .opacity(0.45)
            }
            Color.black.opacity(0.25)

            VStack(alignment: .leading, spacing: 12) {
                Text(periodLabel)
                    .font(Theme.Typography.eyebrow)
                    .tracking(1.2)
                    .foregroundStyle(Theme.OnDark.secondary)

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(report.totalMinutes)")
                        .font(.system(size: 56, weight: .bold, design: .rounded))
                        .tracking(-1)
                        .monospacedDigit()
                    Text("分钟")
                        .font(Theme.Typography.body.weight(.semibold))
                }
                .foregroundStyle(.white)

                Text("约 \(report.totalMinutes) 分钟 · 听歌的日子平均每天 \(report.avgMinutesPerDay) 分钟")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(Theme.OnDark.secondary)

                HStack(spacing: 0) {
                    heroStat(value: "\(report.totalPlays)", label: "次播放")
                    heroDivider
                    heroStat(value: "\(report.uniqueSongs)", label: "首歌")
                    heroDivider
                    heroStat(value: "\(report.uniqueArtists)", label: "位歌手")
                    heroDivider
                    heroStat(value: "\(report.daysListened)", label: "天")
                }
                .padding(.vertical, 4)

                if report.longestStreak > 0 {
                    Label("最长连续听歌 \(report.longestStreak) 天", systemImage: "flame.fill")
                        .font(Theme.Typography.caption.weight(.semibold))
                        .foregroundStyle(Theme.OnDark.primary)
                        .padding(.horizontal, Theme.Spacing.control)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                }

                if let persona = report.persona {
                    // In the flow, not floating over the hero number:
                    // a glass row under the stats, so a long total
                    // can never run underneath it.
                    HStack(spacing: Theme.Spacing.control) {
                        Image(systemName: persona.icon)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.16), in: Circle())
                            .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(persona.name)
                                .font(Theme.Typography.secondary.weight(.semibold))
                                .tracking(-0.1)
                                .foregroundStyle(.white)
                            Text("最常在 \(report.peakHour ?? 0) 点听歌")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(Theme.OnDark.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(Theme.Spacing.control)
                    .background(Color.white.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                            .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                }

                Button {
                    // The picture is usually pre-rendered already (see
                    // the share-image task): assign it and open the
                    // sheet in one step, so the tap shows the image at
                    // once. If it is not ready yet, render it now and
                    // open — still one tap, no blank sheet.
                    if let image = cachedShareImage, cachedShareImageKey == shareImageKey {
                        shareTarget = ReportShareTarget(image: image)
                    } else if let image = renderShareImage() {
                        cachedShareImage = image
                        cachedShareImageKey = shareImageKey
                        shareTarget = ReportShareTarget(image: image)
                    } else {
                        shareError = "图片渲染没有返回结果，请稍后再试。"
                    }
                } label: {
                    Text("生成分享卡片")
                        .font(Theme.Typography.body)
                        .fontWeight(.semibold)
                        .tracking(-0.2)
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(.white, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        .themeShadow(Theme.Shadow.cover)
                }
                .buttonStyle(.pressable)
                .padding(.top, 4)
            }
            .padding(Theme.Spacing.group)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        .themeShadow(Theme.Shadow.card)
        .padding(.horizontal, Theme.Layout.contentInset)
    }

    private func heroStat(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
                .tracking(-0.3)
                .foregroundStyle(.white)
            Text(label)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.OnDark.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var heroDivider: some View {
        Divider()
            .frame(height: 28)
            .background(.white.opacity(0.25))
    }

    // MARK: - 趋势

    private var trendSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.small) {
                Text("听歌趋势")
                    .font(Theme.Typography.cardTitle)
                    .tracking(-0.3)
                Spacer(minLength: Theme.Spacing.small)
                Text(report.trendPeakLabel)
                    .font(Theme.Typography.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            TrendBarChart(buckets: report.trend)
        }
        .padding(Theme.Spacing.component)
        .background(Theme.Surface.cardFill,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        .themeShadow(Theme.Shadow.cover)
        .padding(.horizontal, Theme.Layout.contentInset)
    }

    // MARK: - 最常听的歌 / 歌手

    private var topSongsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            HStack {
                Text("最常听的歌曲")
                    .font(Theme.Typography.cardTitle)
                    .tracking(-0.3)
                Spacer()
                Button("播放") {
                    player.play(
                        tracks: report.topSongs.map(\.track),
                        source: .none,
                        context: .recents
                    )
                }
                .font(Theme.Typography.secondary.weight(.semibold))
                .tracking(-0.1)
                .foregroundStyle(Theme.accentText)
                .padding(.horizontal, Theme.Spacing.control)
                .frame(height: Theme.Layout.capsuleButtonHeight)
                .background(Theme.Surface.wash, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(Theme.Shadow.cover)
                .buttonStyle(.pressable)
            }
            .padding(.horizontal, Theme.Layout.contentInset)
            LazyVStack(spacing: 1) {
                ForEach(Array(report.topSongs.enumerated()), id: \.offset) { index, entry in
                    TrackRow(
                        track: entry.track,
                        index: index + 1,
                        style: .compact,
                        trailingText: "\(entry.plays) 次 · \(entry.minutes) 分钟"
                    ) {
                        player.play(
                            tracks: report.topSongs.map(\.track),
                            source: .none,
                            startAt: entry.track,
                            context: .recents
                        )
                    }
                }
            }
            .padding(.vertical, Theme.Spacing.small)
            .padding(.horizontal, Theme.Spacing.tight)
            .background(Theme.Surface.cardFill,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                    .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            .themeShadow(Theme.Shadow.cover)
            .padding(.horizontal, Theme.Layout.contentInset - Theme.Spacing.small)
        }
    }

    private var topArtistsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            Text("最常听的歌手")
                .font(Theme.Typography.cardTitle)
                .tracking(-0.3)
                .padding(.horizontal, Theme.Layout.contentInset)
            LazyVGrid(
                columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                spacing: Theme.Spacing.component
            ) {
                ForEach(Array(report.topArtists.enumerated()), id: \.offset) { index, entry in
                    VStack(spacing: Theme.Spacing.small) {
                        ZStack(alignment: .topLeading) {
                            artistAvatar(entry: entry)
                            if index < 3 {
                                Text("\(index + 1)")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundStyle(Theme.onAccent)
                                    .frame(width: 22, height: 22)
                                    .background(Theme.accentGradient, in: Circle())
                                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                                    .themeShadow(Theme.Shadow.accent)
                                    .offset(x: -4, y: -4)
                            }
                        }
                        Text(entry.name)
                            .font(Theme.Typography.secondary.weight(.semibold))
                            .tracking(-0.1)
                            .lineLimit(1)
                        Text("\(entry.plays) 次 · \(entry.minutes) 分钟")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .padding(.vertical, Theme.Spacing.component)
                    .padding(.horizontal, Theme.Spacing.small)
                    .frame(maxWidth: .infinity)
                    .background(Theme.Surface.cardFill,
                                in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                            .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    .themeShadow(Theme.Shadow.cover)
                }
            }
            .padding(.horizontal, Theme.Layout.contentInset)
        }
    }

    private func artistAvatar(entry: PeriodListeningReport.ArtistEntry) -> some View {
        Group {
            if let coverURL = entry.coverURL {
                CachedAsyncImage(url: coverURL.resizedImageURL(160), animated: false)
                    .scaledToFill()
            } else {
                Color.gray.opacity(0.3)
                    .overlay(
                        Text(String(entry.name.prefix(1)))
                            .font(Theme.Typography.cardTitle)
                            .foregroundStyle(.secondary)
                    )
            }
        }
        .frame(width: 76, height: 76)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        .themeShadow(Theme.Shadow.cover)
    }

    private var footnote: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.small) {
            Image(systemName: "info.circle")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.accentText)
            Text("仅统计在本机听歌的歌曲，播放满 30 秒（短歌曲为一半）计为一次播放；分钟数按实际听到的时长计。")
                .font(Theme.Typography.caption)
                .foregroundStyle(.secondary)
                .lineSpacing(2)
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.control)
        .background(Theme.Surface.cardFill,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        .padding(.horizontal, Theme.Layout.contentInset)
    }

    // MARK: - 分享

    /// The top song's cover, if it is already in the image cache (the
    /// hero card loads the same 400px URL, so it usually is). The share
    /// card shows a music-note placeholder when it is not — the card
    /// never waits on a network load.
    private func shareCoverImage() -> UIImage? {
        guard let url = report.topSongs.first?.track.album.picUrl?.resizedImageURL(400) else { return nil }
        return ImageCache.shared.cachedImage(for: url)
    }

    /// The calendar range behind the period label, for the share
    /// card: "本周" alone means nothing once the picture leaves
    /// the app, so the card also carries the dates.
    private var periodRangeText: String {
        guard let interval = periodInterval else { return "全部时间" }
        let formatter = ReportFormatters.monthDay
        let start = formatter.string(from: interval.start)
        let end = formatter.string(from: interval.end.addingTimeInterval(-1))
        return start == end ? start : "\(start) – \(end)"
    }

    private func renderShareImage() -> UIImage? {
        let card = ListeningReportShareCardView(
            periodTitle: periodLabel,
            periodRangeText: periodRangeText,
            totalMinutesText: "\(report.totalMinutes) 分钟",
            stats: [
                ("\(report.totalPlays)", "次播放"),
                ("\(report.uniqueSongs)", "首歌"),
                ("\(report.uniqueArtists)", "位歌手"),
                ("\(report.daysListened)", "天"),
            ],
            topTracks: report.topSongs.prefix(3).map {
                ListeningReportShareCardView.TopEntry(
                    title: $0.track.name,
                    subtitle: $0.track.artistNames,
                    plays: $0.plays)
            },
            topArtists: report.topArtists.prefix(3).map {
                ListeningReportShareCardView.TopEntry(
                    title: $0.name, subtitle: "", plays: $0.plays)
            },
            coverImage: shareCoverImage()
        )
        .frame(width: 360, height: 640)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        return renderer.uiImage
    }

    private func shareSheet(image: UIImage) -> some View {
        NavigationStack {
            VStack(spacing: Theme.Spacing.section) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                            .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    .themeShadow(Theme.Shadow.card)
                    .padding(.horizontal, Theme.Layout.contentInset)
                ShareLink(item: Image(uiImage: image),
                          preview: SharePreview("我的听歌报告", image: Image(uiImage: image))) {
                    Label("分享图片", systemImage: "square.and.arrow.up")
                        .font(Theme.Typography.body)
                        .fontWeight(.semibold)
                        .tracking(-0.2)
                        .foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Theme.accentGradient, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5))
                        .themeShadow(Theme.Shadow.accent)
                }
                .buttonStyle(.pressable)
                .padding(.horizontal, Theme.Layout.contentInset)
                Spacer()
            }
            .padding(.top, Theme.Layout.pageTopPadding)
            .navigationTitle("分享卡片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { shareTarget = nil }
                }
            }
        }
        .sheetChrome()
    }
}

// MARK: - 周期

enum ReportPeriod: String, CaseIterable {
    case week, month, year, all

    var title: String {
        switch self {
        case .week: return "周"
        case .month: return "月"
        case .year: return "年"
        case .all: return "全部"
        }
    }
}

// MARK: - 报告模型

/// 从一期内的播放事件算出的报告。纯计算，不读 store。
struct PeriodListeningReport {
    struct SongEntry {
        let track: Track
        let plays: Int
        let minutes: Int
    }

    struct ArtistEntry {
        let name: String
        let plays: Int
        let minutes: Int
        let coverURL: String?
    }

    struct TrendBucket {
        let label: String
        let minutes: Double
    }

    let events: [ListeningLogStore.Event]
    let totalMinutes: Int
    let totalPlays: Int
    let uniqueSongs: Int
    let uniqueArtists: Int
    let daysListened: Int
    let longestStreak: Int
    let avgMinutesPerDay: Int
    let peakHour: Int?
    let topSongs: [SongEntry]
    let topArtists: [ArtistEntry]
    let trend: [TrendBucket]
    let trendPeakLabel: String

    var isEmpty: Bool { events.isEmpty }

    /// Vector icon (SF Symbol) for the persona, not an emoji: the
    /// report renders the badge as a glyph, and an emoji renders as a
    /// raster picture here.
    var persona: (icon: String, name: String)? {
        guard let peakHour else { return nil }
        switch peakHour {
        case 0..<5: return ("moon.stars", "深夜守望者")
        case 5..<9: return ("sunrise", "清晨聆听者")
        case 9..<12: return ("sun.max", "上午漫步者")
        case 12..<15: return ("cloud.sun", "午后小憩者")
        case 15..<18: return ("leaf", "午后漫步者")
        case 18..<21: return ("sunset", "傍晚放松者")
        default: return ("moon.stars", "夜晚沉浸者")
        }
    }

    init(events: [ListeningLogStore.Event], period: ReportPeriod,
         interval: DateInterval?, calendar: Calendar) {
        self.events = events
        totalMinutes = Int(events.reduce(0) { $0 + $1.listenedSeconds } / 60)
        totalPlays = events.filter(\.isPlay).count
        uniqueSongs = Set(events.map { "\($0.provider):\($0.song.id)" }).count
        let artistNames = events.flatMap { $0.song.artists.map(\.name) }.filter { !$0.isEmpty }
        uniqueArtists = Set(artistNames).count

        let days = Set(events.map { calendar.startOfDay(for: $0.startedAt) })
        daysListened = days.count
        avgMinutesPerDay = daysListened > 0 ? totalMinutes / daysListened : 0
        longestStreak = Self.longestStreak(days: days, calendar: calendar)

        // 常听小时：按听到分钟数取峰值。
        var minutesByHour = [Int: Double]()
        for event in events {
            let hour = calendar.component(.hour, from: event.startedAt)
            minutesByHour[hour, default: 0] += event.listenedSeconds / 60
        }
        peakHour = minutesByHour.max { $0.value < $1.value }?.key

        // 最常听的歌：按播放次数，再按分钟数。
        var songStats: [String: (track: Track, plays: Int, seconds: TimeInterval)] = [:]
        for event in events {
            let key = "\(event.provider):\(event.song.id)"
            var stat = songStats[key] ?? (track: event.song, plays: 0, seconds: 0)
            if event.isPlay { stat.plays += 1 }
            stat.seconds += event.listenedSeconds
            songStats[key] = stat
        }
        topSongs = songStats.values
            .map { SongEntry(track: $0.track, plays: $0.plays, minutes: Int($0.seconds / 60)) }
            .sorted { ($0.plays, $0.minutes) > ($1.plays, $1.minutes) }
            .prefix(10)
            .map { $0 }

        // 最常听的歌手：每个署名歌手都计全首的播放与分钟。
        var artistStats: [String: (plays: Int, seconds: TimeInterval, coverURL: String?)] = [:]
        for event in events {
            for artist in event.song.artists where !artist.name.isEmpty {
                var stat = artistStats[artist.name] ?? (plays: 0, seconds: 0, coverURL: nil)
                if event.isPlay { stat.plays += 1 }
                stat.seconds += event.listenedSeconds
                if stat.coverURL == nil { stat.coverURL = event.song.album.picUrl }
                artistStats[artist.name] = stat
            }
        }
        topArtists = artistStats
            .map { ArtistEntry(name: $0.key, plays: $0.value.plays,
                               minutes: Int($0.value.seconds / 60), coverURL: $0.value.coverURL) }
            .sorted { ($0.plays, $0.minutes) > ($1.plays, $1.minutes) }
            .prefix(10)
            .map { $0 }

        // 趋势：按周期分桶，分钟数。
        let trendData = Self.trend(events: events, period: period, interval: interval, calendar: calendar)
        trend = trendData.buckets
        trendPeakLabel = trendData.peakLabel
    }

    private static func longestStreak(days: Set<Date>, calendar: Calendar) -> Int {
        guard !days.isEmpty else { return 0 }
        let sorted = days.sorted()
        var best = 1
        var run = 1
        for index in sorted.indices.dropFirst() {
            let prev = sorted[index - 1]
            let day = sorted[index]
            if calendar.date(byAdding: .day, value: 1, to: prev) == day {
                run += 1
                best = max(best, run)
            } else {
                run = 1
            }
        }
        return best
    }

    private static func trend(events: [ListeningLogStore.Event], period: ReportPeriod,
                              interval: DateInterval?, calendar: Calendar)
    -> (buckets: [TrendBucket], peakLabel: String) {
        switch period {
        case .week:
            guard let interval else { return ([], "—") }
            var buckets: [TrendBucket] = []
            let labels = ["日", "一", "二", "三", "四", "五", "六"]
            for offset in 0..<7 {
                let day = calendar.date(byAdding: .day, value: offset, to: interval.start) ?? interval.start
                let minutes = minutes(on: day, events: events, calendar: calendar)
                buckets.append(TrendBucket(label: labels[offset], minutes: minutes))
            }
            return (buckets, peakLabel(buckets: buckets, interval: interval, calendar: calendar))
        case .month:
            guard let interval else { return ([], "—") }
            let days = calendar.range(of: .day, in: .month, for: interval.start)?.count ?? 30
            var buckets: [TrendBucket] = []
            for day in 1...days {
                let date = calendar.date(bySetting: .day, value: day, of: interval.start) ?? interval.start
                let minutes = minutes(on: date, events: events, calendar: calendar)
                let label = (day == 1 || (day - 1) % 7 == 0) ? "\(day)" : ""
                buckets.append(TrendBucket(label: label, minutes: minutes))
            }
            return (buckets, peakLabel(buckets: buckets, interval: interval, calendar: calendar))
        case .year:
            guard let interval else { return ([], "—") }
            var buckets: [TrendBucket] = []
            for month in 1...12 {
                let date = calendar.date(bySetting: .month, value: month, of: interval.start) ?? interval.start
                let minutes = minutes(inMonthOf: date, events: events, calendar: calendar)
                let label = month % 2 == 1 ? "\(month)月" : ""
                buckets.append(TrendBucket(label: label, minutes: minutes))
            }
            if let peak = buckets.enumerated().max(by: { $0.element.minutes < $1.element.minutes }),
               peak.element.minutes > 0 {
                let monthDate = calendar.date(bySetting: .month, value: peak.offset + 1, of: interval.start) ?? interval.start
                return (buckets, "听得最多的一个月 \(ReportFormatters.monthShort.string(from: monthDate)) \(Int(peak.element.minutes)) 分钟")
            }
            return (buckets, "—")
        case .all:
            // 最近 30 天。
            let today = calendar.startOfDay(for: Date())
            var buckets: [TrendBucket] = []
            for offset in (0..<30).reversed() {
                let day = calendar.date(byAdding: .day, value: -offset, to: today) ?? today
                let minutes = minutes(on: day, events: events, calendar: calendar)
                let dayNumber = calendar.component(.day, from: day)
                let label = (offset == 29 || offset % 7 == 0) ? "\(dayNumber)" : ""
                buckets.append(TrendBucket(label: label, minutes: minutes))
            }
            return (buckets, peakLabel(buckets: buckets, interval: nil, calendar: calendar))
        }
    }

    private static func minutes(on day: Date, events: [ListeningLogStore.Event], calendar: Calendar) -> Double {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return events
            .filter { $0.startedAt >= start && $0.startedAt < end }
            .reduce(0) { $0 + $1.listenedSeconds } / 60
    }

    private static func minutes(inMonthOf date: Date, events: [ListeningLogStore.Event], calendar: Calendar) -> Double {
        guard let interval = calendar.dateInterval(of: .month, for: date) else { return 0 }
        return events
            .filter { interval.contains($0.startedAt) }
            .reduce(0) { $0 + $1.listenedSeconds } / 60
    }

    private static func peakLabel(buckets: [TrendBucket], interval: DateInterval?,
                                  calendar: Calendar) -> String {
        guard let peak = buckets.enumerated().max(by: { $0.element.minutes < $1.element.minutes }),
              peak.element.minutes > 0 else { return "—" }
        let formatter = ReportFormatters.monthDay
        if let interval {
            let day = calendar.date(byAdding: .day, value: peak.offset, to: interval.start) ?? interval.start
            return "听得最多的一天 \(formatter.string(from: day)) \(Int(peak.element.minutes)) 分钟"
        }
        // 全部：最近 30 天，第 offset 天。
        let today = calendar.startOfDay(for: Date())
        let day = calendar.date(byAdding: .day, value: peak.offset - 29, to: today) ?? today
        return "听得最多的一天 \(formatter.string(from: day)) \(Int(peak.element.minutes)) 分钟"
    }
}

// MARK: - 趋势柱状图

/// 简单柱状图：最大值那根用实色强调，其余用浅色。标签只在有值的桶下标出。
struct TrendBarChart: View {
    let buckets: [PeriodListeningReport.TrendBucket]

    var body: some View {
        let maxMinutes = buckets.map(\.minutes).max() ?? 0
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(buckets.enumerated()), id: \.offset) { _, bucket in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(bucket.minutes == maxMinutes && maxMinutes > 0
                              ? AnyShapeStyle(Theme.accentGradient)
                              : AnyShapeStyle(LinearGradient(
                                    colors: [Theme.accent.opacity(0.45), Theme.accent.opacity(0.22)],
                                    startPoint: .top, endPoint: .bottom)))
                        .frame(height: maxMinutes > 0
                               ? max(CGFloat(bucket.minutes / maxMinutes) * 110, bucket.minutes > 0 ? 4 : 0)
                               : 0)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 110)
            Divider().overlay(Theme.Surface.hairline)
            HStack(spacing: 3) {
                ForEach(Array(buckets.enumerated()), id: \.offset) { _, bucket in
                    Text(bucket.label)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

// MARK: - 报告格式化

/// 复用的 DateFormatter：`periodLabel` 原来每次求值都新建一个。
/// 三个格式各一个静态实例；只在主线程使用（报告在主 actor 上算）。
private enum ReportFormatters {
    static let periodLabel: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月"
        return formatter
    }()

    static let monthDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    static let year: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年"
        return formatter
    }()

    static let monthShort: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月"
        return formatter
    }()
}

// MARK: - 分享卡片

/// 纯展示分享卡片：只接收已算好的统计快照与已准备好的 UIImage 封面，
/// 卡片内不放 AsyncImage、不做异步网络请求，ImageRenderer 一次成图。
struct ListeningReportShareCardView: View {
    /// One ranked row on the card: a song (with its artists) or an
    /// artist, and how often it played in the period.
    struct TopEntry {
        let title: String
        let subtitle: String
        let plays: Int
    }

    let periodTitle: String
    let periodRangeText: String
    let totalMinutesText: String
    /// (value, label) pairs: plays, songs, artists, days.
    let stats: [(String, String)]
    let topTracks: [TopEntry]
    let topArtists: [TopEntry]
    let coverImage: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Group {
                    if let coverImage {
                        Image(uiImage: coverImage)
                            .resizable()
                            .scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                            .fill(Color.white.opacity(0.12))
                            .overlay {
                                Image(systemName: "music.note")
                                    .font(.title2)
                                    .foregroundStyle(Theme.OnDark.secondary)
                            }
                    }
                }
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                        .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(Theme.Shadow.heroCover)

                VStack(alignment: .leading, spacing: 4) {
                    Text("听歌报告")
                        .font(.caption.weight(.semibold))
                        .tracking(1.2)
                        .foregroundStyle(Theme.OnDark.tertiary)
                    Text(periodTitle)
                        .font(.title3.weight(.bold))
                        .tracking(-0.4)
                        .foregroundStyle(.white)
                    Text(periodRangeText)
                        .font(.caption)
                        .foregroundStyle(Theme.OnDark.secondary)
                }
            }

            Text(totalMinutesText)
                .font(.system(size: 48, weight: .bold, design: .rounded))
                .tracking(-1)
                .monospacedDigit()
                .foregroundStyle(.white)

            HStack(spacing: 0) {
                ForEach(Array(stats.enumerated()), id: \.offset) { _, stat in
                    VStack(spacing: 2) {
                        Text(stat.0)
                            .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
                            .tracking(-0.3)
                            .foregroundStyle(.white)
                        Text(stat.1)
                            .font(.caption)
                            .foregroundStyle(Theme.OnDark.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, Theme.Spacing.control)
            .background(Color.white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                    .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))

            if !topTracks.isEmpty {
                topSection(title: "最常听的歌曲", entries: topTracks)
            }
            if !topArtists.isEmpty {
                topSection(title: "最常听的歌手", entries: topArtists)
            }

            Spacer(minLength: 0)

            HStack(spacing: Theme.Spacing.small) {
                Capsule()
                    .fill(Theme.accentGradient)
                    .frame(width: 28, height: 4)
                Text("HAo Music")
                    .font(.caption.weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(Theme.OnDark.tertiary)
            }
        }
        .padding(24)
        .frame(width: 360, height: 640, alignment: .topLeading)
        .background {
            // Same dye as the in-app hero: accent-deep gradient,
            // the top cover blurred over it, a quiet dark veil.
            ZStack {
                LinearGradient(
                    colors: [Theme.accentDeep, Color.black.opacity(0.85)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing)
                if let coverImage {
                    Image(uiImage: coverImage)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 24)
                        .opacity(0.4)
                }
                Color.black.opacity(0.25)
            }
            .frame(width: 360, height: 640)
            .clipped()
        }
    }

    private func topSection(title: String, entries: [TopEntry]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .tracking(-0.2)
                .foregroundStyle(Theme.OnDark.secondary)
            ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                HStack(spacing: 10) {
                    Text("\(index + 1)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.onAccent)
                        .frame(width: 22, height: 22)
                        .background(Theme.accentGradient, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if !entry.subtitle.isEmpty {
                            Text(entry.subtitle)
                                .font(.caption)
                                .foregroundStyle(Theme.OnDark.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Text("\(entry.plays) 次")
                        .font(.caption)
                        .foregroundStyle(Theme.OnDark.tertiary)
                        .monospacedDigit()
                }
            }
        }
        .padding(Theme.Spacing.control)
        .background(Color.white.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
    }
}
