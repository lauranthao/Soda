// Unified login sheet (Phase 8, I2).
// Five providers share one sheet: a top switcher picks the provider and
// the matching login panel (NetEase's own sheet, or PlatformLoginSheet
// for the other four) shows underneath. Each platform keeps its own
// login logic untouched; only the chrome (title, cancel, width, toast)
// moved up here, so the settings sheet and a future first-launch
// onboarding can share this panel. Switching provider recreates the
// content (.id(provider)), which cancels the old QR and its polling.
// While a login attempt is in flight the switcher is locked and the
// sheet cannot be dismissed. The switcher tiles show each platform's
// own drawn mark (PlatformMark, chen 2026-12-06: platforms may use
// their logo, HAo draws its own glyphs) — the selected tile keeps the
// platform's own banner gradient (AccountBannerPalette, same hues as
// the settings account banners), the mark itself carries the provider
// name for accessibility.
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

/// One login sheet for all five providers: panel + Cancel + sheet width
/// + toast, with dismissal locked while a login is in flight.
struct UnifiedLoginSheet: View {
    var initialProvider: MusicProvider = .netease
    var addsAccount: Bool = false
    var onDone: (() -> Void)? = nil

    @State private var isBusy = false
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var toasts: ToastCenter
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    /// Sheet width rule (shared by the old per-platform sheets):
    /// 320 compact, 480 regular width (iPad/Mac split), 400 on macOS.
    var sheetWidth: CGFloat {
        #if os(iOS)
        horizontalSizeClass == .regular ? 480 : 320
        #else
        400
        #endif
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.section) {
            Text("导入歌单")
                .font(.title3.weight(.semibold))
                .padding(.top, Theme.Layout.contentInset)

            PlaylistTransferView()

            Button("取消") {
                dismiss()
            }
            .buttonStyle(.plain)
            .font(Theme.Typography.caption)
            .foregroundStyle(.secondary)
            .padding(.bottom, Theme.Spacing.section)
            .disabled(isBusy)
        }
        .frame(width: sheetWidth)
        .interactiveDismissDisabled(isBusy)
        // Sheets had no wallpaper at all (2026-12-06 sheet-wallpaper
        // leg): the layer lives only on tab roots and pushed pages.
        // One change here covers all seven login call sites — they all
        // present this sheet.
        .sheetWallpaperBackground()
        .overlay(alignment: .top) {
            if let toast = toasts.current { ToastView(toast: toast).padding(.top, Theme.Spacing.control) }
        }
    }
}
