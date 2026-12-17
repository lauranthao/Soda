import SwiftUI

enum RegularColumnPage: Hashable {
    case lyrics, comments
}

/// 歌词 | 评论 above the regular page's right column.
struct RegularColumnSwitch: View {
    @Binding var selection: RegularColumnPage

    var body: some View {
        HStack(spacing: Theme.Spacing.micro) {
            option("歌词", page: .lyrics)
            option("评论", page: .comments)
        }
        .padding(Theme.Spacing.tight)
        .background(Theme.Surface.onDarkGlassFill, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        .accessibilityElement(children: .contain)
    }

    private func option(_ title: LocalizedStringKey, page: RegularColumnPage) -> some View {
        let isSelected = selection == page
        return Button {
            selection = page
        } label: {
            Text(title)
                .font(Theme.Typography.caption.weight(.semibold))
                .foregroundStyle(isSelected ? Theme.OnDarkSelection.foreground : Theme.OnDark.secondary)
                .padding(.horizontal, Theme.Spacing.component)
                .padding(.vertical, Theme.Spacing.small)
                .background {
                    if isSelected {
                        Capsule().fill(Theme.OnDarkSelection.fill)
                            .themeShadow(Theme.Shadow.cover)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The playing song's comments in the regular page's right column,
/// with the cross-platform switch bar.
struct RegularCommentsPanel: View {
    let track: Track

    var body: some View {
        CrossPlatformCommentsPanel(track: track)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, Theme.Spacing.small)
            .accessibilityIdentifier("regularNowPlayingComments")
    }
}
