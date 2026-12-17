// Account management section: saved accounts, guest cards, add / import / export.
//
// Licence attribution: see ThirdPartyNotices. One gradient banner
// per platform, in platform order.
import SwiftUI

/// Presentation state for the account section. Sheets, alerts and dialogs are
/// hosted on the settings Form (see `MusicAccountsPresenter`): on iOS a
/// presentation attached to a Section/row is torn down when the List re-renders.
@MainActor
final class MusicAccountsPresentation: ObservableObject {
    @Published var addingProvider: MusicProvider?
    @Published var errorMessage: String?
    @Published var pendingRemoval: MusicAccount?
    @Published var showingPlatformOrder = false
    /// Which provider's long-press menu is open. The menu is driven by
    /// explicit state: the per-banner `.contextMenu` always showed the
    /// first banner's menu (NetEase) for a long-press on any card, so
    /// long-press could only remove the NetEase account.
    @Published var menuProvider: MusicProvider?
}

struct MusicAccountsSection: View {
    @ObservedObject private var manager = MusicAccountManager.shared
    @ObservedObject var presentation: MusicAccountsPresentation
    /// Aggregate mode (Phase 5, N2): the cards' switches enable/disable
    /// each account for aggregate browsing.
    @ObservedObject private var mode = AggregateMode.shared
    /// The listener's platform order (Phase 4, N17): the card row
    /// follows it, so reordering in 排序与优选 moves the cards.
    @ObservedObject private var orderStore = PlatformOrderStore.shared

    var body: some View {
        Section {
            // One gradient banner per platform, in platform order —
            // the row itself follows the order, not "saved first,
            // guests last".
            VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                ForEach(orderStore.order, id: \.self) { provider in
                    providerBanner(provider)
                }
            }
            .listRowInsets(EdgeInsets())
            .accessibilityIdentifier("musicAccountCards")
            AccountActionGroupCard(
                onSortPlatforms: { presentation.showingPlatformOrder = true },
                onAddAccount: { presentation.addingProvider = $0 },
                onExportClipboard: {
                    do {
                        Platform.copySensitiveToPasteboard(string: try manager.exportLoginData())
                        ToastCenter.shared.show("登录数据已复制到剪贴板")
                    } catch { presentation.errorMessage = error.localizedDescription }
                },
                onImportClipboard: {
                    do {
                        let count = try manager.importLoginData(Platform.pasteboardString() ?? "")
                        ToastCenter.shared.show(count > 0 ? "已导入 \(count) 个账号，可在列表中切换" : "当前账号已登录，无需重复导入")
                    } catch { presentation.errorMessage = error.localizedDescription }
                }
            )
            .disabled(manager.isSwitching)
            if manager.isSwitching { ProgressView("正在切换账号…") }
        } header: {
            Text("账号管理")
        } footer: {
            // Bottom padding keeps the note clear of the floating
            // search bar, which overlays the form's last rows.
            Text("圆勾表示该平台参与聚合浏览；未登录的平台可游客浏览，聚合搜索范围跟随已启用的平台。去“排序与优选”里拖动可调整平台顺序，长按卡片可切换或移除账号。")
                .padding(.bottom, Theme.Spacing.group)
        }
        .task(id: "\(manager.currentID ?? "guest")|\(manager.accounts.map { "\($0.id):\($0.credentials.hashValue)" }.sorted().joined(separator: "|"))") {
            do { try manager.rememberCurrent() } catch { presentation.errorMessage = error.localizedDescription }
            await manager.refreshMemberships()
        }
        // F1: fill in real QQ nicknames/avatars for saved accounts that
        // still show the placeholder (runs when the list opens).
        .task { await manager.backfillMissingQQProfiles() }
        // Settings Form 行透明（2026-12-06 sheet-wallpaper leg）：这
        // 一节在设置 Form 里，行底不透明会盖住壁纸。
        .listRowBackground(Color.clear)
    }

    /// One gradient banner per platform, in platform order. The banner
    /// shows the account now in use for the platform (or its last saved
    /// one); other saved accounts for the same platform switch or remove
    /// from the long-press menu. Tap selects/browses; the check badge
    /// toggles aggregate use — the same two targets the old cards had.
    private func providerBanner(_ provider: MusicProvider) -> some View {
        let saved = manager.accounts.filter { $0.provider == provider }
        let shown = saved.first(where: { $0.id == manager.currentID }) ?? saved.last
        let isCurrent = shown.map { $0.id == manager.currentID } ?? manager.isBrowsingAsGuest(provider)
        let isEnabled = shown.map { mode.isUsing($0) } ?? mode.isUsingGuest(provider)
        let theme = AccountBannerPalette.theme(for: provider, isLoggedIn: shown != nil)
        let subtitle = shown.map { "\($0.nickname) · \(membershipTitle($0))" } ?? String(localized: "未登录")
        return Button {
            // A long-press also ends as a tap on release; skip the
            // switch when the long-press menu just opened for this card.
            guard presentation.menuProvider == nil else { return }
            guard !isCurrent else { return }
            Task {
                if let shown { await perform { try await manager.select(shown) } }
                else { await perform { try await manager.browseAsGuest(provider) } }
            }
        } label: {
            HStack(spacing: 14) {
                bannerAvatar(for: shown, isCurrent: isCurrent)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        PlatformMark(provider: provider, size: 16)
                            .foregroundStyle(.white)
                        Text(provider.name)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    HStack(spacing: 6) {
                        Circle()
                            .fill(theme.statusDotColor)
                            .frame(width: 8, height: 8)
                        Text(subtitle)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(Theme.OnDark.primary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                enableBadge(isEnabled: isEnabled) {
                    if let shown { Task { await perform { try await mode.toggle(shown) } } }
                    else { mode.toggleGuest(provider) }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                ZStack {
                    theme.gradient
                    LinearGradient(
                        colors: [.black.opacity(0.08), .black.opacity(0.28)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    // The light end of the banner sits under the
                    // white name / subtitle: shade it from the
                    // leading edge so the text clears contrast on
                    // the palest platform gradients too.
                    LinearGradient(
                        colors: [.black.opacity(0.34), .black.opacity(0.05)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
            )
            .themeShadow(Theme.Shadow.card)
        }
        .buttonStyle(.plain)
        // Long-press opens the menu for THIS card's provider (see
        // `menuProvider`): a `.contextMenu` per banner showed the first
        // banner's menu for every card. Must be `simultaneousGesture`:
        // `.onLongPressGesture` on a Button never fires — the Button's
        // own tap gesture swallows the touch.
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5)
                .onEnded { _ in presentation.menuProvider = provider }
        )
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [.isButton])
        .accessibilityLabel("\(provider.name)，\(subtitle)")
        .accessibilityHint(isCurrent ? "使用中" : "轻点切换到此账号")
    }

    /// Round avatar when logged in, dashed ring + person when not.
    /// The validity dot rides on the avatar's corner, as it did on the
    /// old card's corner.
    private func bannerAvatar(for item: MusicAccount?, isCurrent: Bool) -> some View {
        ZStack {
            if let item {
                CachedAsyncImage(url: item.avatarURL.flatMap(URL.init(string:))) {
                    ZStack {
                        Circle().fill(.white.opacity(0.25))
                        Text(String(item.nickname.prefix(1)))
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(isCurrent ? .white.opacity(0.9) : .white.opacity(0.35), lineWidth: 2))
                .overlay(alignment: .topLeading) {
                    AccountValidityBadge(status: manager.validity(for: item))
                        .offset(x: -2, y: -2)
                }
            } else {
                ZStack {
                    Circle()
                        .strokeBorder(.white.opacity(0.65), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    Image(systemName: "person.fill")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Theme.OnDark.secondary)
                }
                .frame(width: 48, height: 48)
                .overlay(Circle().strokeBorder(isCurrent ? .white.opacity(0.9) : .clear, lineWidth: 2))
            }
        }
    }

    /// The aggregate-use badge: the old Toggle's action in the
    /// screenshot's round checkmark. A separate tap target from the
    /// banner itself, disabled while an account switch runs.
    private func enableBadge(isEnabled: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            ZStack {
                Circle()
                    .fill(isEnabled ? .white.opacity(0.25) : .black.opacity(0.25))
                    .frame(width: 28, height: 28)
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(isEnabled ? .white : Theme.OnDark.quaternary)
            }
        }
        .buttonStyle(.plain)
        .disabled(manager.isSwitching)
        .accessibilityLabel(isEnabled ? "已启用聚合浏览" : "未启用聚合浏览")
    }

    private func perform(_ action: () async throws -> Void) async {
        do { try await action() } catch { presentation.errorMessage = error.localizedDescription }
    }
    private func membershipTitle(_ item: MusicAccount) -> String { manager.membershipTitle(for: item) }
}

/// The banner gradient per platform: the screenshot's hues, keyed by
/// provider so a reorder in 排序与优选 never recolors a platform.
struct AccountBannerTheme {
    let gradient: LinearGradient
    let statusDotColor: Color
}

enum AccountBannerPalette {
    static func theme(for provider: MusicProvider, isLoggedIn: Bool) -> AccountBannerTheme {
        let pair: (Color, Color)
        switch provider {
        case .netease:
            pair = (Color(red: 0.90, green: 0.36, blue: 0.36), Color(red: 0.56, green: 0.16, blue: 0.22))
        case .qq:
            pair = (Color(red: 0.56, green: 0.78, blue: 0.18), Color(red: 0.10, green: 0.52, blue: 0.36))
        case .kugou:
            pair = (Color(red: 0.16, green: 0.45, blue: 0.88), Color(red: 0.12, green: 0.24, blue: 0.62))
        case .qishui:
            pair = (Color(red: 0.24, green: 0.72, blue: 0.22), Color(red: 0.08, green: 0.38, blue: 0.26))
        case .bodian:
            pair = (Color(red: 0.28, green: 0.76, blue: 0.46), Color(red: 0.10, green: 0.45, blue: 0.42))
        }
        return AccountBannerTheme(
            gradient: LinearGradient(
                colors: [pair.0.opacity(0.92), pair.1.opacity(0.95)],
                startPoint: .leading,
                endPoint: .trailing
            ),
            statusDotColor: isLoggedIn ? Color(red: 0.22, green: 0.84, blue: 0.45) : Color.white.opacity(0.55)
        )
    }
}

/// The four account actions in one glass group card: platform
/// order, log in (per-provider menu), export login data, import
/// login data. Icon bricks carry the accent; titles stay in the
/// normal text colour — red is reserved for destructive actions
/// (removing an account), never for these rows.
struct AccountActionGroupCard: View {
    var onSortPlatforms: () -> Void
    var onAddAccount: (MusicProvider) -> Void
    var onExportClipboard: () -> Void
    var onImportClipboard: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: onSortPlatforms) {
                actionRowContent(icon: "arrow.up.arrow.down", title: "排序与优选")
            }
            .buttonStyle(.plain)
            divider
            Menu {
                ForEach(MusicProvider.allCases.filter { $0.supports(.login) }) { provider in
                    Button(provider.name) { onAddAccount(provider) }
                }
            } label: {
                actionRowContent(icon: "person.badge.plus", title: "登录账号")
            }
            #if os(macOS)
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            #endif
            divider
            Button(action: onExportClipboard) {
                actionRowContent(icon: "square.and.arrow.up", title: "导出登录数据到剪贴板")
            }
            .buttonStyle(.plain)
            divider
            Button(action: onImportClipboard) {
                actionRowContent(icon: "square.and.arrow.down", title: "从剪贴板导入登录数据")
            }
            .buttonStyle(.plain)
        }
        .background {
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(Theme.Surface.settingsGlassFill)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
        .themeShadow(Theme.Shadow.card)
        .listRowInsets(EdgeInsets())
    }

    private var divider: some View {
        Divider()
            .overlay(Theme.Surface.hairline)
            .padding(.leading, 60)
    }

    private func actionRowContent(icon: String, title: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.accentText)
                .frame(width: 32, height: 32)
                .background(Theme.accent.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.medium,
                                                 style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.medium,
                                     style: .continuous)
                        .strokeBorder(Theme.accent.opacity(0.18), lineWidth: 0.5))
            Text(title)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(.primary)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

/// Whether the saved login still works on its platform: green valid, red expired,
/// gray while checking or when the platform cannot tell.
struct AccountValidityBadge: View {
    let status: MusicAccountValidity

    var body: some View {
        StatusDot(color: color, isChecking: status == .checking, help: status.rawValue,
                  accessibilityLabel: "登录状态：\(status.rawValue)")
    }

    private var color: Color {
        switch status {
        case .valid: return Theme.success
        case .invalid: return Theme.destructive
        case .checking, .unknown: return .secondary
        }
    }
}

/// An 8 pt status dot. Checking is a static dimmed dot, not a 30 fps pulse:
/// the state change (dim → solid) is the feedback.
struct StatusDot: View {
    let color: Color
    var isChecking = false
    let help: String
    let accessibilityLabel: String

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .opacity(isChecking ? 0.5 : 1)
            .animation(AppAnimation.quick, value: color)
            .animation(AppAnimation.quick, value: isChecking)
        #if os(macOS)
        .help(help)
        #endif
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
    }
}

/// macOS Forms draw Buttons bordered and Menus as native pop-up buttons with
/// their own icon metrics; render all account actions through one button style
/// and one label layout so icons share a column and titles line up.
struct AccountActionStyle: ViewModifier {
    var isMenu = false

    func body(content: Content) -> some View {
        #if os(macOS)
        Group {
            if isMenu {
                content.menuStyle(.button).menuIndicator(.hidden)
            } else {
                content
            }
        }
        // Plain lets a Menu render its SwiftUI label instead of a native pop-up button.
        .buttonStyle(.plain)
        .labelStyle(AccountActionLabelStyle())
        .foregroundStyle(Theme.accentText)
        .tint(Theme.accentText)
        #else
        content
            .labelStyle(AccountActionLabelStyle())
            .foregroundStyle(Theme.accentText)
            .tint(Theme.accentText)
        #endif
    }
}

/// Fixed 20pt icon column so row labels start on one line on both platforms
/// (was macOS-only). Shared by Settings/About/Storage rows.
struct AccountActionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Theme.Spacing.small) {
            configuration.icon
                .frame(width: 20, alignment: .center)
            configuration.title
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// Apply to the settings Form, not to a Section, so presentations survive List updates.
struct MusicAccountsPresenter: ViewModifier {
    @ObservedObject var presentation: MusicAccountsPresentation
    @ObservedObject private var manager = MusicAccountManager.shared

    func body(content: Content) -> some View {
        content
            .sheet(item: $presentation.addingProvider) { provider in
                AccountLoginSheet(provider: provider, addsAccount: true)
            }
            .sheet(isPresented: $presentation.showingPlatformOrder) {
                PlatformOrderSheet()
            }
            .alert("账号操作失败", isPresented: Binding(get: { presentation.errorMessage != nil }, set: { if !$0 { presentation.errorMessage = nil } })) {
                Button("好", role: .cancel) { presentation.errorMessage = nil }
            } message: { Text(presentation.errorMessage ?? "") }
            .confirmationDialog("移除此账号？", isPresented: Binding(get: { presentation.pendingRemoval != nil }, set: { if !$0 { presentation.pendingRemoval = nil } }), titleVisibility: .visible) {
                if let item = presentation.pendingRemoval {
                    Button("移除账号", role: .destructive) {
                        Task {
                            do { try await manager.remove(item) } catch { presentation.errorMessage = error.localizedDescription }
                            presentation.pendingRemoval = nil
                        }
                    }
                }
                Button("取消", role: .cancel) { presentation.pendingRemoval = nil }
            } message: { Text("移除本机保存的登录凭证，之后可以重新登录。") }
            // Long-press menu for one provider, driven by `menuProvider`
            // (the card that was pressed). The title is the provider's
            // name so it is visible that the menu belongs to that card.
            // Same actions the old per-banner context menu had: switch to
            // another saved account of this platform, browse as a guest,
            // log in, remove each saved account. Removal only sets the
            // pending item; the dialog above confirms it.
            .confirmationDialog(
                presentation.menuProvider?.name ?? "",
                isPresented: Binding(get: { presentation.menuProvider != nil }, set: { if !$0 { presentation.menuProvider = nil } }),
                titleVisibility: .visible
            ) {
                if let provider = presentation.menuProvider {
                    let saved = manager.accounts.filter { $0.provider == provider }
                    ForEach(saved.filter { $0.id != manager.currentID }) { other in
                        Button("切换到 \(other.nickname)", systemImage: "arrow.left.arrow.right") {
                            presentation.menuProvider = nil
                            Task { do { try await manager.select(other) } catch { presentation.errorMessage = error.localizedDescription } }
                        }
                    }
                    if saved.isEmpty {
                        Button("以游客身份浏览", systemImage: "arrow.left.arrow.right") {
                            presentation.menuProvider = nil
                            Task { do { try await manager.browseAsGuest(provider) } catch { presentation.errorMessage = error.localizedDescription } }
                        }
                    } else if !manager.isBrowsingAsGuest(provider) {
                        // 退出登录：只清本机当前会话，账号仍保存在列表里，
                        // 随时可以再切回来；和“移除账号”（删掉保存的凭证）不同。
                        Button("退出登录", systemImage: "rectangle.portrait.and.arrow.right") {
                            presentation.menuProvider = nil
                            Task { do { try await manager.browseAsGuest(provider) } catch { presentation.errorMessage = error.localizedDescription } }
                        }
                    }
                    if provider.supports(.login) {
                        Button("登录\(provider.name)", systemImage: "person.badge.plus") {
                            presentation.menuProvider = nil
                            // 菜单弹窗先关，再开登录页：两个呈现同一次改会丢后一个。
                            DispatchQueue.main.async { presentation.addingProvider = provider }
                        }
                    }
                    ForEach(saved) { item in
                        Button("移除 \(item.nickname)", systemImage: "minus.circle", role: .destructive) {
                            presentation.menuProvider = nil
                            // 同上：菜单弹窗先关，再弹移除确认。
                            DispatchQueue.main.async { presentation.pendingRemoval = item }
                        }
                    }
                }
                Button("取消", role: .cancel) { presentation.menuProvider = nil }
            } message: { Text("切换、登录或移除此平台的账号。") }
    }
}

/// Dispatches the login sheet by provider: one unified sheet for all
/// five providers, opening on the requested one (I2). NetEase still
/// switches to the scanned account (single session by design).
struct AccountLoginSheet: View {
    let provider: MusicProvider
    var addsAccount = false

    var body: some View {
        UnifiedLoginSheet(initialProvider: provider, addsAccount: addsAccount)
    }
}
