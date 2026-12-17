import SwiftUI

// MARK: - 全 App 全局布局与 UI 增强（适配 iOS & macOS）

enum AppDesignTokens {
    enum Surface {
        /// 深邃暗色主底色，适合沉浸式播放器与高对比暗色界面
        static let obsidianBase = Color(red: 0.055, green: 0.058, blue: 0.070)
        /// 提升一层的卡片/分组容器底色：跟随主色明暗，亮色下也成立
        /// （旧的白 0.075 在白底上等于没有卡片）。
        static let cardElevated = Theme.Surface.cardFill
        /// 交互按压/悬停表面
        static let interactiveSurface = Color.white.opacity(0.12)
        /// 极细分隔与容器描边
        static let hairline = Theme.Surface.hairline
        static let darkHairline = Color.white.opacity(0.12)
        /// 暗色播放器表面上的 0.5pt 描边 / 无封面占位底色（白 0.08）：
        /// 封面占位、桌面歌词框与评论列胶囊共用同一值。
        static let onDarkHairline = Color.white.opacity(0.08)
    }

    enum Chrome {
        static let pageHorizontalInset: CGFloat = Theme.Layout.contentInset
        static let cardCornerRadius: CGFloat = Theme.Radius.large
        static let panelCornerRadius: CGFloat = Theme.Radius.panel
        static let minTouchTarget: CGFloat = Theme.Layout.minTouchTarget
    }
}

// MARK: - 统一分组卡片容器（用于设置、账号区、歌单/统计块）

struct GroupedSurfaceCard<Content: View>: View {
    var cornerRadius: CGFloat = AppDesignTokens.Chrome.cardCornerRadius
    var padding: CGFloat = Theme.Spacing.component
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(AppDesignTokens.Surface.cardElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
            )
            .themeShadow(Theme.Shadow.card)
    }
}

// MARK: - 统一页面区块头部（带可选副标题与右侧动作）

struct RefinedSectionHeader: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey? = nil
    var actionTitle: LocalizedStringKey = "查看全部"
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.small) {
            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                Text(title)
                    .font(Theme.Typography.sectionTitle)
                    .tracking(-0.4)
                    .foregroundStyle(.primary)

                if let subtitle {
                    Text(subtitle)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: Theme.Spacing.small)

            if let action {
                Button(action: action) {
                    HStack(spacing: 3) {
                        Text(actionTitle)
                            .font(Theme.Typography.caption.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Theme.Spacing.control)
                    .padding(.vertical, 7)
                    .background(Theme.Surface.wash, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    .minTouchTarget()
                }
                .buttonStyle(PressableButtonStyle())
            }
        }
    }
}

// MARK: - 统一列表底部安全留白（自动兼容悬浮 TabBar / MiniPlayer）

struct FloatingChromeBottomClearance: View {
    let hasMiniPlayer: Bool

    var body: some View {
        #if os(iOS)
        let clearance = hasMiniPlayer
            ? Theme.Layout.FloatingChrome.fullChromeClearance
            : Theme.Layout.FloatingChrome.tabBarClearance
        Color.clear.frame(height: clearance)
        #else
        Color.clear.frame(height: Theme.Layout.playerChromeClearance + Theme.Layout.scrollBreathingMargin)
        #endif
    }
}

// MARK: - 便捷修饰器

extension View {
    func haoGroupedCard(
        cornerRadius: CGFloat = AppDesignTokens.Chrome.cardCornerRadius,
        padding: CGFloat = Theme.Spacing.component
    ) -> some View {
        modifier(GroupedCardModifier(cornerRadius: cornerRadius, padding: padding))
    }
}

private struct GroupedCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let padding: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(AppDesignTokens.Surface.cardElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
            )
            .themeShadow(Theme.Shadow.card)
    }
}
