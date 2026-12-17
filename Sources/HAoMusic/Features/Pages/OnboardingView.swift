import SwiftUI

// First-launch onboarding for Soda.
//
// A no-login welcome page, shown only while
// `SettingsManager.hasSeenOnboarding` is false. Soda has no account
// to sign into: search, playlist import and downloads all work as
// they are, and "开始使用" is the only exit. Finishing sets
// `hasSeenOnboarding`, so this appears exactly once; swiping it away
// is disabled outright, so a half-seen onboarding can never strand
// the flag at false with the page gone.
//
// No launch animation (iron rule): this is a page the user reads and
// dismisses, not an animated intro.
struct OnboardingView: View {
    var onDone: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                header

                VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                    featureRow(icon: "magnifyingglass", title: "统一搜索",
                               subtitle: "网易、QQ、酷狗、汽水、波点五家一次搜全，结果合并成一份列表。")
                    featureRow(icon: "music.note.list", title: "导入歌单",
                               subtitle: "把其他平台的歌单导入进来，存成本机歌单，随时打开听。")
                    featureRow(icon: "arrow.down.circle", title: "下载离线听",
                               subtitle: "喜欢的歌下载到手机，没网也能放。")
                }

                Button(action: finish) {
                    Text("开始使用")
                        .font(Theme.Typography.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(.white)
                        .background(Theme.accentDeep, in: Capsule())
                }
                .buttonStyle(.plain)

                Text("不需要登录账号，歌单与下载都保存在本机。")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .padding(.horizontal, Theme.Layout.contentInset)
            .padding(.top, Theme.Layout.pageTopPadding + 32)
            .padding(.bottom, Theme.Layout.contentInset)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .interactiveDismissDisabled(true)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            Text("Soda")
                .font(Theme.Typography.pageTitle)
            Text("不用登录，打开就能听。")
                .font(Theme.Typography.secondary)
                .foregroundStyle(.secondary)
        }
    }

    private func featureRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.component) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Theme.accentText)
                .frame(width: 44, height: 44)
                .background(Theme.accent.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                Text(title)
                    .font(Theme.Typography.body.weight(.semibold))
                Text(subtitle)
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The button marks the onboarding seen before dismissing, so it
    /// never reappears.
    private func finish() {
        SettingsManager.shared.hasSeenOnboarding = true
        onDone()
    }
}
