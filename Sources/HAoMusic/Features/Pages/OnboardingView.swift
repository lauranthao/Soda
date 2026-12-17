import SwiftUI

// Batch leg A, item 19: first-launch onboarding.
//
// Welcome page + login entry + skip, shown only while
// `SettingsManager.hasSeenOnboarding` is false. Login is optional —
// the panel below is the same unified login panel the settings sheet
// uses (UnifiedLoginSheet.swift: `PlatformLoginPanel`, built to be
// reusable here), and "开始使用" finishes without any account. Finishing
// or skipping sets `hasSeenOnboarding`, so this appears exactly once;
// swiping it away is disabled while a login is in flight, and disabled
// outright otherwise — the only exits are the button or a completed
// login, so a half-seen onboarding can never strand the flag at false
// with the page gone.
//
// No launch animation (iron rule): this is a page the user reads and
// dismisses, not an animated intro.
struct OnboardingView: View {
    var onDone: () -> Void

    @State private var isBusy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                header

                VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                    featureRow(icon: "music.note.list", title: "五个平台，一处可听",
                               subtitle: "网易、QQ、酷狗、汽水、波点，一次搜全，各平台首页互不干扰。")
                    featureRow(icon: "person.crop.circle", title: "登录同步你的歌单",
                               subtitle: "登录后同步歌单、喜欢与收藏；不登录也能听歌，随时可以在「我的」里登录。")
                    featureRow(icon: "arrow.down.circle", title: "下载下来离线听",
                               subtitle: "喜欢的歌下载到手机，没网也能放。")
                }

                VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                    Text("登录账号（可选）")
                        .font(Theme.Typography.sectionTitle)
                    Text("登录后推荐与精选按该平台的来；跳过也不会少任何听歌功能。")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                    PlatformLoginPanel(isBusy: $isBusy, onDone: finish)
                }

                Button(action: finish) {
                    Text("开始使用")
                        .font(Theme.Typography.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(.white)
                        .background(Theme.accentDeep, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
                .opacity(isBusy ? 0.5 : 1)

                Text("不登录也能听歌。登录信息只保存在本机。")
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
            Text("HAo Music")
                .font(Theme.Typography.pageTitle)
            Text("好音乐，不设限。")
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

    /// Both exits — the button and a completed login — mark the
    /// onboarding seen before dismissing, so it never reappears.
    private func finish() {
        SettingsManager.shared.hasSeenOnboarding = true
        onDone()
    }
}
