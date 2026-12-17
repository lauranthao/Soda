import SwiftUI

/// 个人主页（batch 腿 A item 10 + item 22）。
///
/// 网易登录账号的对外展示页：头像 / 昵称 / 简介、他创建与收藏的歌单、
/// 听歌时长统计（本周 / 全部）。不是设置页，也不是「我的」页的复刻：
/// 「我的」页是账号管理与快捷入口，这里只展示他的歌单与数据。
///
/// 入口只在网易登录时出现（「我的」页账号头，见接线说明）：未登录、
/// 非网易账号打开本页时只显示一行说明，不提供可点进死页面的按钮。
/// 听歌时长 = Σ playCount × 歌曲时长（MusicAPI.playRecords），未登录
/// 不显示该模块、不显示 0 或假数；登录后暂无记录时显示“暂无听歌记录”。
struct UserProfileView: View {
    @EnvironmentObject private var account: AccountStore
    @StateObject private var model = UserProfileModel()

    /// 本页只服务网易登录态：其他平台的 profile 结构与歌单/排行接口
    /// 都不一样，不硬套。
    private var profile: UserProfile? {
        guard account.provider == .netease, account.isLoggedIn else { return nil }
        return account.profile
    }

    var body: some View {
        ScrollView {
            if let profile {
                profileContent(profile)
            } else {
                EmptyStateView(icon: "person.crop.circle", title: "登录网易账号后查看个人主页")
                    .frame(minHeight: 300)
                    .padding(.top, Theme.Layout.pageTopPadding)
            }
            PlayerClearanceSpacer()
        }
        .padding(.bottom, Theme.Layout.pageBottomPadding)
        #if os(macOS)
        .navigationTitle("个人主页")
        #endif
        .task(id: profile?.userId) {
            if let profile { await model.load(profile: profile, provider: account.provider) }
        }
    }

    @ViewBuilder
    private func profileContent(_ profile: UserProfile) -> some View {
        VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
            #if os(iOS)
            // No title-row avatar here (2026-12-06 visual leg): the
            // profile hero directly below carries the avatar — a second
            // one in the title row would duplicate it on the same page.
            PageTitleHeader(title: "个人主页", showAvatar: false)
                .padding(.horizontal, Theme.Layout.contentInset)
            #endif
            profileHero(profile)
                .padding(.horizontal, Theme.Layout.contentInset)
            listeningModule
            playlistsSection(title: "创建的歌单", playlists: model.created)
            playlistsSection(title: "收藏的歌单", playlists: model.subscribed)
        }
        .padding(.top, Theme.Layout.pageTopPadding)
    }

    private func profileHero(_ profile: UserProfile) -> some View {
        HStack(alignment: .center, spacing: Theme.Spacing.component) {
            Group {
                if let avatarURL = profile.avatarUrl?.resizedImageURL(256) {
                    CachedAsyncImage(url: avatarURL)
                        .frame(width: Theme.Layout.profileAvatarSize, height: Theme.Layout.profileAvatarSize)
                        .clipShape(Circle())
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: Theme.Layout.profileAvatarSize))
                        .foregroundStyle(.tertiary)
                }
            }
            .overlay(Circle().strokeBorder(Theme.Surface.hairline, lineWidth: 0.5))
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                Text(profile.nickname)
                    .font(Theme.Typography.detailTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                HStack(spacing: Theme.Spacing.tight) {
                    Text("网易云音乐")
                        .font(Theme.Typography.caption.weight(.semibold))
                        .padding(.horizontal, Theme.Spacing.small)
                        .padding(.vertical, 2)
                        .background(Theme.accent.opacity(0.12), in: Capsule())
                        .foregroundStyle(Theme.accentText)
                }
                if let signature = profile.signature, !signature.isEmpty {
                    Text(signature)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                if model.playlistsLoaded {
                    Text("创建 \(model.created.count) 个歌单 · 收藏 \(model.subscribed.count) 个歌单")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    /// 听歌时长统计（item 22）：本周 / 全部两档，时长 = Σ 播放次数 ×
    /// 歌曲时长。只在网易登录时加载；未登录时本页根本不走到这里。
    @ViewBuilder
    private var listeningModule: some View {
        VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
            SectionHeader(title: "听歌时长", largeTitle: true)
                .padding(.horizontal, Theme.Layout.contentInset)
            Picker("", selection: $model.listeningRange) {
                ForEach(UserProfileModel.ListeningRange.allCases, id: \.self) { range in
                    Text(range.rawValue).tag(range)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, Theme.Layout.contentInset)
            .onChange(of: model.listeningRange) { _ in
                if let uid = profile?.userId {
                    Task { await model.loadListening(uid: uid) }
                }
            }
            if model.isLoadingListening {
                SongRowsSkeleton(rows: 3)
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .top)
            } else if let error = model.listeningError {
                ErrorStateView(message: error) {
                    if let uid = profile?.userId {
                        Task { await model.loadListening(uid: uid) }
                    }
                }
                .frame(minHeight: 120)
            } else if model.topRecords.isEmpty {
                Text("暂无听歌记录")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .padding(.horizontal, Theme.Layout.contentInset)
            } else {
                VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                    Text(UserProfileModel.formattedListeningDuration(model.listeningSeconds ?? 0))
                        .font(Theme.Typography.pageTitle)
                        .foregroundStyle(.primary)
                    Text("共 \(model.rankedCount) 首上榜 · \(model.totalPlays) 次播放")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                    topRecordRows
                }
                .padding(.horizontal, Theme.Layout.contentInset)
            }
        }
    }

    /// 播放次数最多的 5 首：点一行播那首（在上榜歌曲里接着播）。
    private var topRecordRows: some View {
        VStack(spacing: 0) {
            ForEach(Array(model.topRecords.prefix(5).enumerated()), id: \.element.song.id) { index, record in
                Button {
                    PlayerService.shared.play(tracks: model.topRecords.map(\.song), source: .none,
                                              startAt: record.song)
                } label: {
                    HStack(spacing: Theme.Spacing.control) {
                        Text("\(index + 1)")
                            .font(Theme.Typography.rankNumber)
                            .foregroundStyle(.secondary)
                            .frame(width: 28, alignment: .leading)
                        VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                            Text(record.song.name)
                                .font(Theme.Typography.body.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if !record.song.artistNames.isEmpty {
                                Text(record.song.artistNames)
                                    .font(Theme.Typography.secondary)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Text("\(record.playCount) 次")
                            .font(Theme.Typography.secondary.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, Theme.Spacing.control)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if index < min(model.topRecords.count, 5) - 1 {
                    Divider()
                        .padding(.leading, 28 + Theme.Spacing.control)
                }
            }
        }
    }

    @ViewBuilder
    private func playlistsSection(title: String, playlists: [PlaylistSummary]) -> some View {
        if model.isLoadingPlaylists {
            SongRowsSkeleton(rows: 3)
                .frame(maxWidth: .infinity, minHeight: 120, alignment: .top)
        } else if let error = model.playlistsError {
            ErrorStateView(message: error) {
                if let profile { Task { await model.load(profile: profile, provider: account.provider) } }
            }
            .frame(minHeight: 120)
        } else if !playlists.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                SectionHeader(title: LocalizedStringKey(title),
                              subtitle: "\(playlists.count) 个", largeTitle: true)
                    .padding(.horizontal, Theme.Layout.contentInset)
                CardGrid(minWidth: Theme.Layout.cardSize) {
                    ForEach(playlists) { playlist in
                        NavigationLink(value: Destination.playlist(playlist.id, nil)) {
                            CoverCardBody(
                                coverURL: playlist.coverURL?.resizedImageURL(384),
                                coverFlight: true,
                                title: playlist.name,
                                subtitle: "\(playlist.trackCount) 首",
                                playCount: playlist.playCount,
                                titleLineLimit: Theme.Layout.shelfTitleLineLimit,
                                titleFont: Theme.Typography.homeCardTitle
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Theme.Layout.contentInset)
            }
        }
    }
}

@MainActor
final class UserProfileModel: ObservableObject {
    enum ListeningRange: String, CaseIterable {
        case week = "本周"
        case all = "全部"
    }

    @Published var created: [PlaylistSummary] = []
    @Published var subscribed: [PlaylistSummary] = []
    @Published var playlistsLoaded = false
    @Published var isLoadingPlaylists = false
    @Published var playlistsError: String?
    @Published var listeningRange: ListeningRange = .week
    @Published var listeningSeconds: TimeInterval?
    @Published var topRecords: [PlayRecordItem] = []
    @Published var rankedCount = 0
    @Published var totalPlayCount = 0
    @Published var isLoadingListening = false
    @Published var listeningError: String?

    var totalPlays: Int { totalPlayCount }

    /// 听歌总时长（秒）= Σ 播放次数 × 歌曲时长。纯函数，可单测。
    static nonisolated func listeningSeconds(for records: [PlayRecordItem]) -> TimeInterval {
        records.reduce(0) { $0 + TimeInterval($1.playCount) * $1.song.duration }
    }

    /// 时长文案：不到 1 分钟不写 0（没法按 0 播）；满 1 小时写“X 小时 Y 分钟”。
    /// 纯函数，可单测。
    static nonisolated func formattedListeningDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "不到 1 分钟" }
        if minutes < 60 { return "\(minutes) 分钟" }
        return "\(minutes / 60) 小时 \(minutes % 60) 分钟"
    }

    func load(profile: UserProfile, provider: MusicProvider) async {
        guard provider == .netease else { return }
        isLoadingPlaylists = true
        playlistsError = nil
        defer { isLoadingPlaylists = false }
        do {
            let playlists = try await MusicAPI.userPlaylists(uid: profile.userId)
            guard !Task.isCancelled else { return }
            created = playlists.filter { $0.creator?.userId == profile.userId && !$0.isLikedSongsList }
            subscribed = playlists.filter { $0.creator?.userId != profile.userId }
            playlistsLoaded = true
        } catch {
            guard !Task.isCancelled else { return }
            playlistsError = error.localizedDescription
        }
        await loadListening(uid: profile.userId)
    }

    func loadListening(uid: Int) async {
        isLoadingListening = true
        listeningError = nil
        defer { isLoadingListening = false }
        do {
            let records = try await MusicAPI.playRecords(uid: uid, week: listeningRange == .week)
            guard !Task.isCancelled else { return }
            topRecords = Array(records.prefix(5))
            rankedCount = records.count
            totalPlayCount = records.reduce(0) { $0 + $1.playCount }
            listeningSeconds = Self.listeningSeconds(for: records)
        } catch {
            guard !Task.isCancelled else { return }
            listeningError = error.localizedDescription
        }
    }
}
