import SwiftUI

/// Member rows + sync status for 一起听. Own layout on HAo's Theme
/// tokens (avatar + nickname + host mark, connection state + last sync).
struct ListenTogetherMemberRows: View {
    let room: MusicAPI.ListenTogetherRoom

    @ObservedObject private var store = ListenTogetherStore.shared

    /// Whether the member list is fresh enough to call anyone online:
    /// the server only returns the current members, but a stale list
    /// (no sync for a while, or reconnecting) may still show people
    /// who already left. The dot follows the sync, not the row.
    private var isListFresh: Bool {
        guard store.connectionState == .connected,
              let lastSyncDate = store.lastSyncDate else { return false }
        return Date().timeIntervalSince(lastSyncDate) < 10
    }

    var body: some View {
        if room.users.isEmpty {
            Label("正在加载成员…", systemImage: "person.fill")
                .foregroundStyle(.secondary)
        } else {
            ForEach(room.users) { user in
                ListenTogetherMemberRow(
                    user: user,
                    isHost: user.id == room.creatorID,
                    isOnline: isListFresh
                )
            }
        }
    }
}

private struct ListenTogetherMemberRow: View {
    let user: MusicAPI.ListenTogetherUser
    let isHost: Bool
    let isOnline: Bool

    var body: some View {
        HStack(spacing: Theme.Spacing.control) {
            ZStack(alignment: .bottomTrailing) {
                CachedAsyncImage(url: user.avatarURL)
                    .frame(width: 40, height: 40)
                    .clipShape(Circle())
                    .background(.quaternary, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.Surface.hairline, lineWidth: 0.5))
                    .accessibilityHidden(true)
                // Online dot follows the server list's freshness: the
                // server returns the room's current members, but only a
                // recently synced list can claim anyone is online now.
                Circle()
                    .fill(isOnline ? Color.green : Color.gray.opacity(0.45))
                    .frame(width: 10, height: 10)
                    .overlay(Circle().stroke(.white, lineWidth: 1.5))
            }

            Text(user.nickname)
                .font(Theme.Typography.trackTitle)
                .lineLimit(1)

            Spacer()

            if isHost {
                Text("房主")
                    .font(Theme.Typography.badge)
                    .foregroundStyle(Theme.accentText)
                    .padding(.horizontal, Theme.Spacing.small)
                    .padding(.vertical, Theme.Spacing.tight)
                    .background(Theme.accent.opacity(0.12), in: Capsule())
            }
        }
        .padding(.vertical, Theme.Spacing.micro)
        .accessibilityElement(children: .combine)
    }
}

/// Connection state + last sync + manual refresh, for the room sheet's
/// sync section.
struct ListenTogetherSyncStatusView: View {
    @ObservedObject private var store = ListenTogetherStore.shared

    @State private var isRefreshing = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            HStack(spacing: Theme.Spacing.control) {
                statusIcon

                VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                    Text(statusTitle)
                        .font(Theme.Typography.cardTitle)
                    Text(statusDetail)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: Theme.Spacing.small)

                Text(store.isHost ? "房主" : "成员")
                    .font(Theme.Typography.badge)
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, Theme.Spacing.small)
                    .padding(.vertical, Theme.Spacing.tight)
                    .background(statusColor.opacity(0.12), in: Capsule())
            }

            Divider()

            HStack(spacing: Theme.Spacing.control) {
                lastSyncLabel
                    .font(Theme.Typography.caption)
                Spacer()
                Button {
                    refresh()
                } label: {
                    if isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("正在同步")
                    } else {
                        Label("立即同步", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isRefreshing)
            }
        }
        .padding(.vertical, Theme.Spacing.tight)
    }

    @ViewBuilder
    private var statusIcon: some View {
        ZStack {
            Circle()
                .fill(statusColor.opacity(0.14))
            if store.connectionState == .reconnecting {
                ProgressView()
                    .tint(statusColor)
                    .controlSize(.small)
            } else {
                Image(systemName: statusSystemImage)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(statusColor)
            }
        }
        .frame(width: 42, height: 42)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var lastSyncLabel: some View {
        if let lastSyncDate = store.lastSyncDate {
            Label {
                HStack(spacing: Theme.Spacing.micro) {
                    Text("上次同步")
                    Text(lastSyncDate, style: .relative)
                }
            } icon: {
                Image(systemName: "clock")
            }
            .foregroundStyle(.secondary)
        } else {
            Label("等待首次同步", systemImage: "clock")
                .foregroundStyle(.secondary)
        }
    }

    private var statusTitle: String {
        switch store.connectionState {
        case .idle:
            "正在准备同步"
        case .connected:
            "播放已同步"
        case .reconnecting:
            "正在恢复连接"
        }
    }

    private var statusDetail: String {
        switch store.connectionState {
        case .idle:
            "正在读取房间的播放状态"
        case .connected:
            store.isHost ? "你是房主，你的播放会同步给所有成员" : "正在跟随房主的播放"
        case .reconnecting:
            "同步失败了，本地继续播放，正在重试"
        }
    }

    private var statusSystemImage: String {
        switch store.connectionState {
        case .idle:
            "clock"
        case .connected:
            "checkmark.circle.fill"
        case .reconnecting:
            "arrow.triangle.2.circlepath"
        }
    }

    private var statusColor: Color {
        switch store.connectionState {
        case .idle:
            .secondary
        case .connected:
            Theme.successText
        case .reconnecting:
            Theme.warningText
        }
    }

    private func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task { @MainActor in
            await store.refresh()
            isRefreshing = false
        }
    }
}
