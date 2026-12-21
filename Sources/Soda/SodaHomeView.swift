import SwiftUI

// Soda home (Soda 5.0 centre tab): one layered page that gathers
// the surfaces that used to be stacked at the bottom of Roam.
// Every entry reuses the existing destination view unchanged —
// this page only arranges the doors, it owns no playback or
// library data of its own. Roam keeps continue / recent /
// recommendations; discovery, profile and workshop live here.

struct SodaHomeView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    // One cover slot for both immersive surfaces: two separate
    // fullScreenCover modifiers on one view can swallow each
    // other's presentation, the same trap SongRow avoids.
    private enum HomeCover: Identifiable {
        case visualizer, coverFlow
        var id: String {
            switch self {
            case .visualizer: return "visualizer"
            case .coverFlow: return "coverFlow"
            }
        }
    }
    @State private var cover: HomeCover?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                    SodaPageHeader(eyebrow: "Soda 5.0", title: "Soda",
                                   subtitle: "现在、发现、你的音乐和工坊，都在这里。")
                    nowSection
                    discoverySection
                    profileSection
                    workshopSection
                    Color.clear.frame(height: 96)
                }
                .padding(.horizontal, SodaLayout.inset)
                .padding(.top, SodaSpacing.sm)
            }
            .themeBackground()
            .navigationTitle("Soda")
            .navigationBarTitleDisplayMode(.inline)
        }
        .fullScreenCover(item: $cover) { item in
            switch item {
            case .visualizer:
                SodaVisualizerView()
                    .environmentObject(player)
                    .environmentObject(library)
            case .coverFlow:
                CoverFlowView()
                    .environmentObject(player)
                    .environmentObject(library)
            }
        }
    }

    // First screen focus: what is playing right now, full width,
    // above every other door on the page.
    private var nowSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "此刻", subtitle: "正在听什么，接下来听什么")
            NavigationLink { SodaNowView() } label: {
                SodaQuickAction(
                    title: "Soda Now",
                    detail: player.current.map { "正在播放 \($0.name) · \($0.artist)" }
                        ?? "现在听什么，一眼看清",
                    icon: "waveform.circle.fill", emphasized: true)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

    private var discoverySection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "发现与播放", subtitle: "从你的听歌记录出发，接着往下听")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: SodaSpacing.md)],
                      spacing: SodaSpacing.md) {
                NavigationLink { Soda30HubView() } label: {
                    SodaQuickAction(title: "发现", detail: "智能发现与电台",
                                    icon: "square.stack")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { SodaDiscoveryView() } label: {
                    SodaQuickAction(title: "智能发现", detail: "每日推荐与相似歌曲",
                                    icon: "sparkles")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { SodaRadioView() } label: {
                    SodaQuickAction(title: "Soda 电台", detail: "一直播下去",
                                    icon: "dot.radiowaves.left.and.right")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { SodaMoodView() } label: {
                    SodaQuickAction(title: "心情", detail: "按现在的心情选歌",
                                    icon: "face.smiling")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var profileSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "你的音乐", subtitle: "画像、回忆和整理，都用这台手机上的记录")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: SodaSpacing.md)],
                      spacing: SodaSpacing.md) {
                NavigationLink { SodaDNAView() } label: {
                    SodaQuickAction(title: "音乐基因", detail: "你的听歌画像",
                                    icon: "waveform.path.ecg")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { SodaMemoriesView() } label: {
                    SodaQuickAction(title: "音乐回忆", detail: "以前听过的歌",
                                    icon: "clock.arrow.circlepath")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { ReportView() } label: {
                    SodaQuickAction(title: "听歌报告", detail: "你的听歌足迹",
                                    icon: "chart.bar.fill")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { SodaSmartLibraryView() } label: {
                    SodaQuickAction(title: "智能资料库", detail: "整理与智能歌单",
                                    icon: "music.note.list")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var workshopSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "工坊", subtitle: "看声音的样子，翻封面找歌")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: SodaSpacing.md)],
                      spacing: SodaSpacing.md) {
                Button { cover = .visualizer } label: {
                    SodaQuickAction(title: "律动工坊", detail: "跟着真实声音律动",
                                    icon: "waveform")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { SodaAudioLabView() } label: {
                    SodaQuickAction(title: "音频实验室", detail: "音质信息与均衡器",
                                    icon: "slider.horizontal.3")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                Button { cover = .coverFlow } label: {
                    SodaQuickAction(title: "Cover Flow", detail: "翻封面找歌",
                                    icon: "rectangle.stack.fill")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
}
