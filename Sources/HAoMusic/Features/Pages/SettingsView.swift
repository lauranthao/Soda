import SwiftUI
#if os(macOS)
import Combine
#endif

#if os(iOS)
/// The iOS Settings sheet: its navigation stack, title and 完成 button around
/// `SettingsView`. Present it from the app's root (`presentSettingsSheet`).
///
/// Presented from inside the Library tab, the sheet was re-hosted whenever
/// the tab view updated, so changing a setting from a pushed page (picking a
/// sound effect, say) reset the stack and popped the page back to the root.
/// It also keeps the stack apart from `SettingsView`, which re-renders on
/// every settings change.
struct SettingsSheet: View {
    // Large, not inline: a Form cannot host the in-content
    // PageTitleHeader the browsing pages use (a title row above the Form
    // would be pinned chrome, not a scrolling title, and the brief
    // forbids changing Form sizes) — so the sheet keeps the system large
    // title, which is Apple's own pattern over a grouped Form (the Form's
    // inset matches the title's edge there). No avatar: this sheet IS the
    // account avatar's destination, and a system large title cannot carry
    // a trailing avatar.
    var titleDisplayMode: NavigationBarItem.TitleDisplayMode = .large
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openDestination) private var openDestination
    @State private var path: [SettingsView.SettingsPage] = []
    // Observed (not the sheet helper): the wallpaper itself is changed
    // from a pushed page inside this stack, so the background must
    // follow live while the sheet is open.
    @ObservedObject private var wallpaperLoader = WallpaperImageLoader.shared

    var body: some View {
        NavigationStack(path: $path) {
            SettingsView()
                .navigationTitle("设置")
                .navigationBarTitleDisplayMode(titleDisplayMode)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") { dismiss() }
                    }
                }
                .navigationDestination(for: SettingsView.SettingsPage.self) { page in
                    Group {
                        switch page {
                        case .storage:
                            StorageSpaceView {
                                dismiss()
                                openDestination(.downloaded)
                            }
                        case .audioSources:
                            AudioSourcesPage()
                        case .soundEffects:
                            SoundEffectsPage()
                        case .licenses:
                            OpenSourceLicensesView()
                        case .wallpaper:
                            WallpaperSettingsView()
                        case .customizeHome:
                            HomeCustomizationSheet()
                        case .playback:
                            SettingsPlaybackPage()
                        case .playerAppearance:
                            SettingsPlayerAppearancePage()
                        case .lyrics:
                            SettingsLyricsPage()
                        case .systemPlayback:
                            SettingsSystemPlaybackPage()
                        case .floatingLyrics:
                            SettingsFloatingLyricsPage()
                        case .contentFeatures:
                            SettingsContentFeaturesPage()
                        case .musicSources:
                            SettingsMusicSourcesPage()
                        case .content:
                            SettingsContentPage()
                        case .blockedContent:
                            BlockedContentSettingsView()
                        case .general:
                            SettingsGeneralPage()
                        case .about:
                            SettingsAboutPage()
                        case .storageSettings:
                            SettingsStoragePage()
                        case .toolsPersonal:
                            ToolsPersonalView()
                        }
                    }
                    // No background here: a background on this Group
                    // does not render behind a pushed Form (the
                    // Playback page showed the system background
                    // instead of the wallpaper), so every destination
                    // carries its own layer on its root view —
                    // SettingsSubPage for the catalog pages, and
                    // .sheetWallpaperBackground() on the standalone
                    // pages. The sheet observes the loader, so a
                    // wallpaper picked on the Wallpaper page follows
                    // live while the sheet is open.
                }
        }
        // Sheets had no wallpaper at all (2026-12-06 sheet-wallpaper
        // leg). This background sits behind the stack's root Form only —
        // pushed sub-pages keep the system background, so each of those
        // carries its own layer in navigationDestination below (same
        // rule as the main stack's DestinationsModifier). Every page
        // must still be transparent too (see settingsForm and the
        // sub-pages).
        .background { WallpaperBackgroundView(image: wallpaperLoader.image) }
    }
}
#endif

struct SettingsView: View {
    @Environment(\.openDestination) private var openDestination
    @StateObject private var accountsPresentation = MusicAccountsPresentation()
    #if os(macOS)
    @State private var navigationPath: [SettingsPage] = []
    #endif

    enum SettingsPage: Hashable {
        case storage
        case audioSources
        case licenses
        #if os(iOS)
        case soundEffects
        case wallpaper
        case customizeHome
        #endif
        #if os(macOS)
        case shortcuts
        #endif
        // Catalog routes (directory home, chen 2026-12-06):
        // each opens a sub-page holding the rows that used to live in
        // the one long settings Form.
        case playback
        case playerAppearance
        case lyrics
        case systemPlayback
        case floatingLyrics
        case contentFeatures
        case musicSources
        case content
        case blockedContent
        case general
        case about
        case storageSettings
        case toolsPersonal
    }

    var body: some View {
        #if os(macOS)
        NavigationStack(path: $navigationPath) { settingsForm }
            .toolbar {
                if !navigationPath.isEmpty {
                    ToolbarItem(placement: .navigation) {
                        Button {
                            _ = navigationPath.popLast()
                        } label: {
                            Label("返回", systemImage: "chevron.backward")
                        }
                        .labelStyle(.iconOnly)
                    }
                }
            }
            .background(SettingsWindowToolbar(onClose: { navigationPath.removeAll() }))
            .overlay(alignment: .top) { SettingsToastOverlay() }
            // F2: the presenter (which owns the login sheets) sits on the
            // NavigationStack, not on the Form, so a background/foreground
            // cycle cannot rebuild the sheet's host out from under it.
            .modifier(MusicAccountsPresenter(presentation: accountsPresentation))
        #else
        // Navigation lives in `SettingsSheet`, which observes no settings.
        // F2: same rule as macOS — the presenter sits on a plain VStack
        // around the Form, never on the Form itself.
        VStack { settingsForm }
            .modifier(MusicAccountsPresenter(presentation: accountsPresentation))
        #endif
    }

    // Catalog home (directory, chen 2026-12-06): the account
    // section on top, then one grouped card per route group, each row a
    // link to its sub-page. The old long Form's rows all moved into the
    // sub-pages in SettingsCatalog.swift — nothing was added or removed.
    @State private var searchText = ""

    private var showsAccountSection: Bool {
        false
    }

    private var filteredGroups: [SettingsCatalogGroup] {
        SettingsCatalog.filteredGroups(matching: searchText).map { group in SettingsCatalogGroup(title: group.title, items: group.items.filter { [.playback, .lyrics, .musicSources, .storageSettings, .about].contains($0.route) }) }.filter { !$0.items.isEmpty }
    }

    private var settingsForm: some View {
        Form {
            if showsAccountSection {
                MusicAccountsSection(presentation: accountsPresentation)
            }
            #if os(macOS)
            // macOS has no .searchable in this window's toolbar: a plain
            // search row at the top of the home does the same filtering.
            Section {
                PlaylistSearchBar(text: $searchText,
                                  placeholder: String(localized: "搜索设置"),
                                  identifier: "settingsSearch")
            }
            .settingsGlassRow()
            #endif
            ForEach(filteredGroups) { group in
                Section(group.title) {
                    ForEach(group.items) { item in
                        NavigationLink(value: item.route) {
                            SettingsCatalogRow(item: item)
                        }
                    }
                }
                .settingsGlassRow()
            }
            if filteredGroups.isEmpty && !showsAccountSection {
                Section {
                    VStack(spacing: Theme.Spacing.small) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(Theme.accentText)
                            .frame(width: 56, height: 56)
                            .background(Theme.Surface.wash, in: Circle())
                            .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        Text("没有找到相关设置")
                            .font(Theme.Typography.body.weight(.semibold))
                            .tracking(-0.2)
                            .foregroundStyle(.primary)
                        Text("换个关键词试试，例如“播放”“歌词”或“音源”")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Spacing.section)
                }
                .settingsGlassRow()
            }
        }
        .formStyle(.grouped)
        // Form 默认是不透明底，会盖住身后的壁纸（2026-12-06
        // sheet-wallpaper leg，同播客搜索）。去底，行走
        // settingsGlassRow 的玻璃面（round 2 leg 4）。
        .scrollContentBackground(.hidden)
        .tint(Theme.accentText)
        #if os(iOS)
        .searchable(text: $searchText, prompt: "搜索设置")
        #endif
        #if os(macOS)
        .navigationDestination(for: SettingsPage.self) { page in
            Group {
                switch page {
                case .storage:
                    StorageSpaceView {
                        openDestination(.downloaded)
                    }
                case .audioSources:
                    AudioSourcesPage()
                case .shortcuts:
                    ShortcutSettingsView()
                case .licenses:
                    OpenSourceLicensesView()
                case .playback:
                    SettingsPlaybackPage()
                case .playerAppearance:
                    SettingsPlayerAppearancePage()
                case .lyrics:
                    SettingsLyricsPage()
                case .systemPlayback:
                    SettingsSystemPlaybackPage()
                case .floatingLyrics:
                    SettingsFloatingLyricsPage()
                case .contentFeatures:
                    SettingsContentFeaturesPage()
                case .musicSources:
                    SettingsMusicSourcesPage()
                case .content:
                    SettingsContentPage()
                case .blockedContent:
                    BlockedContentSettingsView()
                case .general:
                    SettingsGeneralPage()
                case .about:
                    SettingsAboutPage()
                case .storageSettings:
                    SettingsStoragePage()
                case .toolsPersonal:
                    ToolsPersonalView()
                }
            }
            .navigationBarBackButtonHidden()
            .toolbar(removing: .title)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    switch page {
                    case .storage: Text("存储空间").font(Theme.Typography.cardTitle)
                    case .audioSources: Text("更新音源").font(Theme.Typography.cardTitle)
                    case .shortcuts: Text("快捷键").font(Theme.Typography.cardTitle)
                    case .licenses: Text("开源许可与致谢").font(Theme.Typography.cardTitle)
                    case .playback: Text("播放").font(Theme.Typography.cardTitle)
                    case .playerAppearance: Text("播放器外观").font(Theme.Typography.cardTitle)
                    case .lyrics: Text("歌词").font(Theme.Typography.cardTitle)
                    case .systemPlayback: Text("系统播放").font(Theme.Typography.cardTitle)
                    case .floatingLyrics: Text("悬浮歌词").font(Theme.Typography.cardTitle)
                    case .contentFeatures: Text("功能开关").font(Theme.Typography.cardTitle)
                    case .musicSources: Text("音乐来源").font(Theme.Typography.cardTitle)
                    case .content: Text("内容").font(Theme.Typography.cardTitle)
                    case .blockedContent: Text("不感兴趣与屏蔽").font(Theme.Typography.cardTitle)
                    case .general: Text("通用").font(Theme.Typography.cardTitle)
                    case .about: Text("关于").font(Theme.Typography.cardTitle)
                    case .storageSettings: Text("存储").font(Theme.Typography.cardTitle)
                    case .toolsPersonal: Text("工具与个性化").font(Theme.Typography.cardTitle)
                    }
                }
            }
        }
        #endif
    }

}

#if os(macOS)
private struct SettingsToastOverlay: View {
    @ObservedObject private var toasts = ToastCenter.shared

    var body: some View {
        Group {
            if let toast = toasts.current {
                ToastView(toast: toast)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .padding(.top, Theme.Spacing.control)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .animation(AppAnimation.spring, value: toasts.current)
        .allowsHitTesting(false)
    }
}

/// Keep navigation and the title in the native, compact titlebar toolbar.
/// Settings scenes retain their view state when closed, so reset the path here.
struct SettingsWindowToolbar: NSViewRepresentable {
    let onClose: () -> Void

    func makeNSView(context: Context) -> ToolbarHost {
        let view = ToolbarHost()
        view.onClose = onClose
        return view
    }

    func updateNSView(_ nsView: ToolbarHost, context: Context) {
        nsView.onClose = onClose
        nsView.updateToolbar()
    }

    final class ToolbarHost: NSView {
        var onClose: () -> Void = {}
        private var closeObserver: AnyCancellable?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            closeObserver = window.map { window in
                NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: window)
                    .sink { [weak self] _ in self?.onClose() }
            }
            updateToolbar()
        }

        func updateToolbar() {
            guard let window, window.toolbarStyle != .unifiedCompact else { return }
            DispatchQueue.main.async { [weak self] in
                guard let window = self?.window, window.toolbarStyle != .unifiedCompact else { return }
                window.toolbarStyle = .unifiedCompact
            }
        }
    }
}
#endif
