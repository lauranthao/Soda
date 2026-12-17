import SwiftUI

// The one edit sheet for the whole HomeCustomizationStore — the
// 推荐栏目 switches (item 20) and the tab-bar / library switches
// (item 21) live in one sheet on purpose, so there is no second,
// half-empty sheet to maintain and no orphan entry that opens one
// without the other.
//
// The sheet is a plain view over the shared store: it takes no binding
// and owns no state of its own. The settings entry is NOT wired here —
// the coordinator connects it (see the report: Settings → 外观 →
// 自定义首页， presenting `HomeCustomizationSheet()` in a sheet).
// Until then the sheet is reachable from nowhere, which is deliberate:
// a switch with no entry point is dead UI, and a sheet with no entry
// point is just a view.
struct HomeCustomizationSheet: View {
    @ObservedObject private var customization = HomeCustomizationStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // No inner NavigationStack (2026-12-06 crash fix): this view is
        // PUSHED inside the Settings sheet's NavigationStack, and a
        // NavigationStack inside a pushed destination crashed on tap.
        // The title + toolbar hang directly on the List, like the other
        // five Settings destinations (all stack-less Forms). "完成"
        // still works: dismiss() pops in a push context.
        List {
                Section {
                    ForEach(HomeShelf.allCases) { shelf in
                        Toggle(shelf.title, isOn: shelfBinding(shelf))
                    }
                } header: {
                    Text("首页推荐栏目")
                } footer: {
                    Text("关闭后首页不再显示该栏目，随时可以恢复。默认全部开启，与方案 C 一致。")
                }
                .settingsGlassRow()

                #if os(iOS)
                Section {
                    ForEach(customization.allTabsOrdered, id: \.self) { tab in
                        Toggle(tab.title, isOn: tabBinding(tab))
                            .disabled(!customization.canHideTab(key: tab.key) && customization.isTabVisible(key: tab.key))
                    }
                    .onMove { source, destination in
                        customization.moveTab(from: source, to: destination)
                    }
                } header: {
                    Text("底部标签栏")
                } footer: {
                    Text("点右上角「编辑」拖动排序；至少保留一个标签。隐藏后对应页面入口也随之消失，取消隐藏即恢复。")
                }
                .settingsGlassRow()
                #endif

                Section {
                    ForEach(LibraryCustomSection.allCases) { section in
                        Toggle(section.title, isOn: libraryBinding(section))
                    }
                } header: {
                    Text("音乐库分区")
                } footer: {
                    Text("「我的」页面里隐藏对应分区，内容本身不受影响。")
                }
                .settingsGlassRow()

                Section {
                    Button("恢复默认") {
                        customization.resetToPlanC()
                    }
                    .foregroundStyle(Theme.accentText)
                } footer: {
                    Text("恢复到方案 C：全部栏目、标签与分区显示，标签栏回到推荐、精选、漫游、搜索、我的的顺序。")
                }
                .settingsGlassRow()
            }
            // List 默认是不透明底，会盖住设置栈身后的壁纸（2026-12-06
            // sheet-wallpaper leg，同播客搜索）。去底 + 行透明。
            .scrollContentBackground(.hidden)
            .sheetWallpaperBackground()
            .tint(Theme.accentText)
            .navigationTitle("自定义首页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                #if os(iOS)
                ToolbarItem(placement: .primaryAction) {
                    EditButton()
                }
                #endif
            }
    }

    private func shelfBinding(_ shelf: HomeShelf) -> Binding<Bool> {
        Binding(
            get: { customization.isShelfVisible(shelf) },
            set: { customization.setShelfVisible(shelf, visible: $0) }
        )
    }

    private func libraryBinding(_ section: LibraryCustomSection) -> Binding<Bool> {
        Binding(
            get: { customization.isLibrarySectionVisible(section) },
            set: { customization.setLibrarySectionVisible(section, visible: $0) }
        )
    }

    #if os(iOS)
    private func tabBinding(_ tab: IOSTab) -> Binding<Bool> {
        Binding(
            get: { customization.isTabVisible(key: tab.key) },
            set: { _ = customization.setTabVisible(key: tab.key, visible: $0) }
        )
    }
    #endif
}
