import SwiftUI

/// First-launch guide: three short pages, no login, no permission
/// requests. Shown once; existing libraries are never interrupted
/// because ContentView only presents it on an empty library.
struct OnboardingView: View {
    @AppStorage("soda.onboardingDone") private var onboardingDone = false
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    private struct Page {
        let icon: String
        let title: String
        let detail: String
    }

    private let pages = [
        Page(icon: "magnifyingglass",
             title: "打开就能听",
             detail: "不用注册账号。在搜索页输入歌名或歌手名，点一首歌就开始播放。"),
        Page(icon: "heart.fill",
             title: "喜欢都存在本机",
             detail: "收藏、歌单、最近播放和听歌记录保存在这台手机上。换手机或重装前，先在设置里导出一份备份。"),
        Page(icon: "arrow.down.circle.fill",
             title: "下载后断网也能播",
             detail: "把常听的歌下载到本机，打开离线模式，没网也能继续听。歌单也可以一键导入。"),
    ]

    var body: some View {
        VStack(spacing: 24) {
            HStack {
                Spacer()
                Button("跳过") { finish() }
                    .frame(minWidth: SodaLayout.touchTarget,
                           minHeight: SodaLayout.touchTarget)
            }
            TabView(selection: $page) {
                ForEach(Array(pages.enumerated()), id: \.offset) { index, item in
                    VStack(spacing: 18) {
                        Image(systemName: item.icon)
                            .font(.system(size: 44, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 104, height: 104)
                            .background(sodaGradient, in: Circle())
                            .shadow(color: sodaColor.opacity(0.30), radius: 18, y: 8)
                            .accessibilityHidden(true)
                        Text(item.title)
                            .font(.title2.weight(.bold))
                        Text(item.detail)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 32)
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            Button {
                if page < pages.count - 1 {
                    withAnimation { page += 1 }
                } else {
                    finish()
                }
            } label: {
                Text(page < pages.count - 1 ? "下一步" : "开始听歌")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .foregroundStyle(.white)
                    .background(sodaGradient, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .ambientBackground()
        .interactiveDismissDisabled()
    }

    private func finish() {
        onboardingDone = true
        dismiss()
    }
}
