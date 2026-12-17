import SwiftUI

/// Soda sidebar (iPad; macOS shares the view): 搜索 and 歌单 rows,
/// with 设置 in the footer on iOS. There is no account in Soda, so
/// there is no account footer, no account-gated section and no
/// other browsing entry. 歌单 routes to the
/// device-local playlist list (`.smartPlaylists`, the only
/// playlist-list page `MainWindow` can select without an account).
struct SidebarView: View {
    @Binding var selection: SidebarItem
    /// Kept for the existing `MainWindow` call sites; Soda never
    /// presents a login sheet from the sidebar, so nothing writes it.
    @Binding var showLogin: Bool

#if os(iOS)
    // iPad renders this sidebar layout (IOSMainWindow routes .pad to
    // MainWindow) and, unlike the iPhone tab bar, had no Settings
    // entry — leaving audio quality and other options unreachable
    // (#67/#59). Surface it in the footer.
    @Environment(\.presentSettingsSheet) private var presentSettingsSheet
#endif

    var body: some View {
        List {
            Section {
                row(.search, title: "搜索", icon: "magnifyingglass")
                row(.smartPlaylists, title: "歌单", icon: "music.note.list")
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
#if os(macOS)
        // Unlike .hidden, .never also applies when a mouse is connected.
        .scrollIndicators(.never)
#endif
        .safeAreaInset(edge: .bottom, spacing: 0) {
            settingsFooter
        }
        .onAppear {
            // MainWindow still starts on `.home`, which Soda no
            // longer offers: land on 搜索 instead of a page with no
            // sidebar row. Any other stale selection does the same.
            switch selection {
            case .search, .smartPlaylists:
                break
            default:
                selection = .search
            }
        }
    }

    private func row(_ item: SidebarItem, title: LocalizedStringKey, icon: String) -> some View {
        SidebarRow(
            title: title, icon: icon, isSelected: selection == item,
            action: { selection = item }
        )
    }

    @ViewBuilder
    private var settingsFooter: some View {
#if os(iOS)
        VStack(spacing: 0) {
            Rectangle().fill(Theme.Surface.hairline).frame(height: 0.5)
            Button {
                presentSettingsSheet()
            } label: {
                HStack(spacing: Theme.Spacing.small) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 17))
                        .foregroundStyle(.secondary)
                    Text("设置")
                        .font(Theme.Typography.caption.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .padding(.horizontal, Theme.Spacing.control)
                .padding(.vertical, Theme.Spacing.small)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("设置"))
        }
        .background(.ultraThinMaterial)
#else
        // macOS reaches Settings through the Cmd+, scene instead.
        Color.clear.frame(height: 0)
#endif
    }
}

// MARK: - Rows

private struct SidebarRow: View {
    let title: LocalizedStringKey
    let icon: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text(title)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            } icon: {
                Image(systemName: icon)
                    .font(.system(size: 17))
                    .foregroundStyle(isSelected ? Theme.accentText : .secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.small)
            .padding(.vertical, Theme.Spacing.small)
            .background(selectionBackground)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: Theme.Spacing.small))
    }

    @ViewBuilder
    private var selectionBackground: some View {
        if isSelected {
            RoundedRectangle(cornerRadius: Theme.Radius.standard, style: .continuous)
                .fill(Theme.Surface.wash)
        }
    }
}
