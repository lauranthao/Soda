import SwiftUI

/// "找到 N 首匹配歌曲" above an in-list search's results, and the empty state
/// once a finished list has no match. Shared by the playlist and cloud pages.
struct SongSearchSummary: View {
    let count: Int
    /// Loading has finished without error, so no match means none.
    let isSettled: Bool
    var emptySubtitle: LocalizedStringKey = "试试其他歌名、歌手或专辑"
    /// Shown as 清空搜索 when the search field itself is out of sight.
    var onClear: (() -> Void)?
    var horizontalPadding: CGFloat

    var body: some View {
        HStack {
            Text("找到 \(count) 首匹配歌曲")
            if let onClear {
                Spacer()
                Button("清空搜索", action: onClear)
            }
        }
        .font(Theme.Typography.secondary)
        .foregroundStyle(.secondary)
        .padding(.horizontal, horizontalPadding)

        if count == 0 && isSettled {
            EmptyStateView(icon: "magnifyingglass", title: "没有匹配的歌曲", subtitle: emptySubtitle)
                .frame(minHeight: 180)
        }
    }
}

#if os(iOS)
/// The revealed search row of a song list: the capsule search bar and 取消.
/// Built on PlaylistSearchBar — the one search surface — so the field, its
/// glass, its icon and its hint match every other in-list search. The old
/// UISearchBar implementation (PlaylistSearchField) is already gone: a
/// repo-wide check finds no definition and no use of it, only this comment.
struct ListSearchBar: View {
    @Binding var text: String
    @Binding var isFocused: Bool
    var placeholder = String(localized: "搜索歌单内歌曲")
    var hint = String(localized: "按歌名、歌手或专辑搜索")
    var identifier = "likedSongsSearch"
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.tight) {
            PlaylistSearchBar(text: $text, placeholder: placeholder,
                              hint: hint, identifier: identifier, isFocused: $isFocused)
            Button("取消", action: onCancel)
                .buttonStyle(.plain)
                .font(Theme.Typography.body)
                .padding(.trailing, Theme.Spacing.small)
        }
        .frame(height: 44)
    }
}
#endif

#if os(macOS)
/// The desktop in-list search capsule, at the trailing end of a
/// list's action row: the same glass capsule as PlaylistSearchBar
/// (the one search surface), at the small-capsule height.
struct ListFilterField: View {
    let placeholder: LocalizedStringKey
    @Binding var text: String
    var width: CGFloat? = 130

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(Theme.Typography.secondary)
                .frame(width: width)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, Theme.Spacing.control)
        .frame(height: Theme.Layout.capsuleButtonHeight)
        .compatGlass(interactive: true, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.Surface.hairline, lineWidth: 0.5))
    }
}
#endif
