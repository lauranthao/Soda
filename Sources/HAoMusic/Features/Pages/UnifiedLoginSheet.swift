// 导入歌单 sheet。
// UnifiedLoginSheet 是纯导入页：NavigationStack + PlaylistTransferView，
// 标题「导入歌单」，导入结果存本地歌单、无需登录。各处原来弹登录
// sheet 的入口现在都打开它（初始化参数保留，调用点不用改）。
// PlatformLoginPanel 仍供首次启动引导（OnboardingView）使用：
// 五个平台共用一个面板，顶部切换选平台，下方是对应登录面板。
import SwiftUI

/// The switcher + login panel, reusable outside a sheet (e.g. a future
/// first-launch onboarding). `addsAccount` adds the scanned account to
/// the list instead of switching to it; NetEase always switches (single
/// session by design) and ignores the flag.
struct PlatformLoginPanel: View {
    var initialProvider: MusicProvider = .netease
    var addsAccount: Bool = false
    @Binding var isBusy: Bool
    var onDone: (() -> Void)? = nil

    @State private var provider: MusicProvider

    init(initialProvider: MusicProvider = .netease, addsAccount: Bool = false, isBusy: Binding<Bool>, onDone: (() -> Void)? = nil) {
        self.initialProvider = initialProvider
        self.addsAccount = addsAccount
        _isBusy = isBusy
        self.onDone = onDone
        _provider = State(initialValue: initialProvider)
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.section) {
            HStack(spacing: Theme.Spacing.small) {
                ForEach(MusicProvider.allCases) { item in
                    Button {
                        guard !isBusy else { return }
                        provider = item
                    } label: {
                        PlatformMark(provider: item, size: 20)
                            .frame(width: 44, height: 44)
                            .background(provider == item ? AnyShapeStyle(AccountBannerPalette.theme(for: item, isLoggedIn: true).gradient) : AnyShapeStyle(Theme.accent.opacity(0.08)), in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
                            .foregroundStyle(provider == item ? .white : .primary)
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                                .strokeBorder(provider == item ? .white.opacity(0.20) : Theme.Surface.hairlineStrong, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                }
            }
            .padding(.horizontal, Theme.Layout.contentInset)

            Group {
                if provider == .netease {
                    LoginSheet(isBusy: $isBusy, onDone: onDone)
                } else {
                    PlatformLoginSheet(provider: provider, addsAccount: addsAccount, isBusy: $isBusy, onDone: onDone)
                }
            }
            .id(provider)
        }
    }
}

/// 纯导入页 sheet：标题「导入歌单」+ 导入表单 + 取消。
/// 初始化参数与旧登录 sheet 保持一致，现有调用点不用改；
/// `onDone` 在导入成功存入本地歌单后回调。
struct UnifiedLoginSheet: View {
    var initialProvider: MusicProvider = .netease
    var addsAccount: Bool = false
    var onDone: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var toasts: ToastCenter
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    /// Sheet width rule: 320 compact, 480 regular width (iPad/Mac
    /// split), 400 on macOS. Minimums only — the form may grow.
    var sheetWidth: CGFloat {
        #if os(iOS)
        horizontalSizeClass == .regular ? 480 : 320
        #else
        400
        #endif
    }

    var body: some View {
        NavigationStack {
            PlaylistTransferView(onImported: onDone)
                .navigationTitle("导入歌单")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                    }
                }
        }
        .frame(minWidth: sheetWidth, minHeight: 480)
        .sheetWallpaperBackground()
        .overlay(alignment: .top) {
            if let toast = toasts.current { ToastView(toast: toast).padding(.top, Theme.Spacing.control) }
        }
    }
}
