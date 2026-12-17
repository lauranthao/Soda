import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Platform order + preferred-version opt-out (Phase 4, N17).
///
/// A NavigationStack sheet with its own List + EditButton: the
/// reorder list lives here, not in the Settings Form, so its edit
/// mode never collides with the Form's (inventory C.3.1). The
/// sheet is hosted by MusicAccountsPresenter on the Form (a
/// presentation attached to a Section/row is torn down when the
/// List re-renders).
///
/// Rows are per-provider gradient cards in the account banner's
/// palette, so a reorder never recolors a platform and the page
/// stays visually aligned with the account page. Tapping an
/// order row switches to that platform — the same select-or-guest
/// logic as tapping its account banner — with explicit press
/// feedback (scale + dim + highlight, haptic on press-down); in
/// Edit mode the rows are for dragging only.
struct PlatformOrderSheet: View {
    @ObservedObject private var orderStore = PlatformOrderStore.shared
    @ObservedObject private var manager = MusicAccountManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(orderStore.order, id: \.self) { provider in
                        PlatformOrderRow(provider: provider) { errorMessage = $0 }
                    }
                    .onMove { orderStore.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    Text("平台顺序")
                } footer: {
                    Text("顺序决定搜索结果、播放平台菜单与专辑 / 歌手页切换菜单里各平台的排列，以及找不到可播版本时优先尝试哪个平台。")
                }
                .listRowBackground(Color.clear)

                Section {
                    ForEach(orderStore.order, id: \.self) { provider in
                        replacementRow(provider)
                    }
                } header: {
                    Text("优选替换")
                } footer: {
                    Text("打开时，当前平台的歌播不了，会优先用这个平台的版本代替。关掉后，这个平台的版本永远不用来代替别的平台的歌。")
                }
                .listRowBackground(Color.clear)
            }
            // List 默认是不透明底，会盖住身后的壁纸（2026-12-06
            // sheet-wallpaper leg，同播客搜索）。去底 + 行透明。
            .scrollContentBackground(.hidden)
            .navigationTitle("排序与优选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    EditButton()
                }
            }
            .alert("切换失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
        // Sheets had no wallpaper at all (2026-12-06 sheet-wallpaper leg).
        .sheetWallpaperBackground()
        .sheetChrome()
    }

    /// One preferred-replacement row: same card, the Toggle is the
    /// control (it already gives its own press feedback).
    private func replacementRow(_ provider: MusicProvider) -> some View {
        let saved = manager.accounts.filter { $0.provider == provider }
        return Toggle(isOn: Binding(
            get: { !orderStore.replacementOptOut.contains(provider) },
            set: { orderStore.setReplacementTarget(provider, allowed: $0) }
        )) {
            HStack(spacing: 12) {
                PlatformMark(provider: provider, size: 18)
                    .foregroundStyle(.white)
                Text(provider.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .modifier(PlatformCardShell(provider: provider, isLoggedIn: !saved.isEmpty))
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }
}

/// One platform in the order list, as a gradient card. Tap
/// switches to it (same as tapping its account banner).
///
/// A separate View so it can read `\.editMode` from the List:
/// the sheet itself sits above the NavigationStack, so its own
/// environment never sees the EditButton's toggle — the rows do.
private struct PlatformOrderRow: View {
    let provider: MusicProvider
    var onError: (String) -> Void

    @ObservedObject private var manager = MusicAccountManager.shared
    @Environment(\.editMode) private var editMode
    @State private var isPressed = false

    private var isEditing: Bool { editMode?.wrappedValue == .active }

    var body: some View {
        let saved = manager.accounts.filter { $0.provider == provider }
        let shown = saved.first(where: { $0.id == manager.currentID }) ?? saved.last
        let isCurrent = provider == MusicProviderContext.shared.current
        Button {
            guard !isEditing, !isCurrent else { return }
            #if os(iOS)
            Haptics.selection()
            #endif
            Task {
                do {
                    if let shown { try await manager.select(shown) }
                    else { try await manager.browseAsGuest(provider) }
                } catch { onError(error.localizedDescription) }
            }
        } label: {
            HStack(spacing: 12) {
                PlatformMark(provider: provider, size: 18)
                    .foregroundStyle(.white)
                Text(provider.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 8)
                if isCurrent, !isEditing {
                    Text("使用中")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.22), in: Capsule())
                }
            }
            .modifier(PlatformCardShell(provider: provider, isLoggedIn: shown != nil))
        }
        // Explicit press state: the ButtonStyle press scale (0.98) was
        // too subtle to feel and its isPressed is unreliable inside a
        // List row, so the row tracks the touch itself — scale 0.96 +
        // dim + white highlight + a light haptic on press-down. The
        // visual fires even when the action is a no-op (current
        // platform); only the switch is guarded. Dragging past 12pt
        // (a List scroll) releases the press.
        .buttonStyle(.plain)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard !isEditing else { return }
                    let distance = hypot(value.translation.width, value.translation.height)
                    if distance < 12 {
                        if !isPressed {
                            isPressed = true
                            #if os(iOS)
                            Haptics.selection()
                            #endif
                        }
                    } else {
                        isPressed = false
                    }
                }
                .onEnded { _ in isPressed = false }
        )
        .scaleEffect(isPressed ? 0.96 : 1.0)
        .opacity(isPressed ? 0.72 : 1.0)
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.white.opacity(isPressed ? 0.12 : 0))
        }
        .animation(AppAnimation.spring, value: isPressed)
        .disabled(isEditing)
        .accessibilityLabel("\(provider.name)\(isCurrent ? "，使用中" : "")")
        .accessibilityHint(isCurrent ? "" : "轻点切换到此平台")
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }
}

/// The account banner's card shell (gradient + dark overlay +
/// stroke + shadow), shared by both sections so the two pages
/// stay visually aligned.
private struct PlatformCardShell: ViewModifier {
    let provider: MusicProvider
    let isLoggedIn: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                ZStack {
                    AccountBannerPalette.theme(for: provider, isLoggedIn: isLoggedIn).gradient
                    LinearGradient(
                        colors: [.black.opacity(0.08), .black.opacity(0.28)],
                        startPoint: .top,
                        endPoint: .bottom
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
}
