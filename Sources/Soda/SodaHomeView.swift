import SwiftUI

// Soda home (centre tab): six sections — 发现 / 场景 / 画像 /
// 记忆 / 音频实验室 / 智能资料库. Every entry reuses the
// existing destination view unchanged; this page only arranges
// the doors. There is no hub card stacking the same discovery /
// radio / mood entries a second time, and backup / EQ /
// AutoMix are direct cards here instead of buried in settings.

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
                    SodaPageHeader(eyebrow: "SODA · YOUR MUSIC SPACE",
                                   title: "发现属于你的音乐",
                                   subtitle: "从最近播放开始，也可以探索新的声音与灵感。")
                    SodaHomeDynamicStrip()
                    coverFlowFeature
                    discoverySection
                    sceneSection
                    profileSection
                    memorySection
                    audioLabSection
                    smartLibrarySection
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

    private func grid<Content: View>(
        @ViewBuilder content: () -> Content) -> some View {
        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 160),
                               spacing: SodaSpacing.md)],
            spacing: SodaSpacing.md) {
            content()
        }
    }

    // Cover Flow is a signature browsing mode, not a utility
    // buried among secondary scene shortcuts. Keep it directly
    // below the dynamic strip so it is visible without scrolling
    // through the rest of the hub.
    private var coverFlowFeature: some View {
        Button { cover = .coverFlow } label: {
            HStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(0.16))
                        .frame(width: 58, height: 58)
                    Image(systemName: "rectangle.stack.fill")
                        .font(.system(size: 25, weight: .medium))
                        .foregroundStyle(sodaOnAccent)
                        .symbolRenderingMode(.hierarchical)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("COVER FLOW")
                        .font(.caption2.weight(.bold))
                        .tracking(1.8)
                        .foregroundStyle(sodaOnAccent.opacity(0.76))
                    Text("用封面发现音乐")
                        .font(.title3.weight(.bold))
                        .tracking(-0.35)
                        .foregroundStyle(sodaOnAccent)
                    Text("专辑、歌手与歌单，像翻唱片一样浏览")
                        .font(.caption)
                        .foregroundStyle(sodaOnAccent.opacity(0.82))
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(sodaOnAccent.opacity(0.82))
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [sodaDeep, sodaColor, sodaColor.opacity(0.78)],
                    startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.7)
            }
            .shadow(color: sodaDeep.opacity(0.22), radius: 18, x: 0, y: 9)
            .contentShape(RoundedRectangle(
                cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开 Cover Flow，用封面浏览专辑、歌手与歌单")
    }

    private var discoverySection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "发现",
                              subtitle: "从你的听歌记录出发，接着往下听")
            NavigationLink { SodaNowView() } label: {
                SodaQuickAction(
                    title: "Soda Now",
                    detail: player.current.map {
                        "正在播放 \($0.name) · \($0.artist)"
                    } ?? "现在听什么，一眼看清",
                    icon: "waveform.circle.fill", emphasized: true)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
            grid {
                NavigationLink { SodaDiscoveryView() } label: {
                    SodaQuickAction(title: "智能发现",
                                    detail: "每日推荐与相似歌曲",
                                    icon: "sparkles")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { SodaRadioView() } label: {
                    SodaQuickAction(title: "Soda 电台",
                                    detail: "一直播下去",
                                    icon: "dot.radiowaves.left.and.right")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var sceneSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "场景",
                              subtitle: "按现在的状态选歌、看歌")
            grid {
                NavigationLink { SodaMoodView() } label: {
                    SodaQuickAction(title: "心情",
                                    detail: "按现在的心情选歌",
                                    icon: "face.smiling")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                Button { cover = .visualizer } label: {
                    SodaQuickAction(title: "律动工坊",
                                    detail: "跟着真实声音律动",
                                    icon: "waveform")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var profileSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "画像",
                              subtitle: "只用这台手机上的听歌记录")
            grid {
                NavigationLink { SodaDNAView() } label: {
                    SodaQuickAction(title: "音乐基因",
                                    detail: "你的听歌画像",
                                    icon: "waveform.path.ecg")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { SodaIntelligenceView() } label: {
                    SodaQuickAction(title: "听歌洞察",
                                    detail: "日周月趋势",
                                    icon: "chart.bar.fill")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { ReportView() } label: {
                    SodaQuickAction(title: "听歌报告",
                                    detail: "你的听歌足迹",
                                    icon: "chart.bar.doc.horizontal.fill")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var memorySection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "记忆",
                              subtitle: "以前听过的歌，还在这里")
            grid {
                NavigationLink { SodaMemoriesView() } label: {
                    SodaQuickAction(title: "音乐回忆",
                                    detail: "以前听过的歌",
                                    icon: "clock.arrow.circlepath")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var audioLabSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "音频实验室",
                              subtitle: "均衡器和切歌方式，直接在这里调")
            grid {
                NavigationLink { SodaAudioLabView() } label: {
                    SodaQuickAction(title: "均衡器",
                                    detail: "音质信息与均衡器",
                                    icon: "slider.horizontal.3")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                // AutoMix is a switch, not a page: the card
                // itself toggles it, no trip into settings.
                VStack(alignment: .leading, spacing: SodaSpacing.md) {
                    HStack {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(sodaColor)
                            .frame(width: 38, height: 38)
                        Spacer()
                        Toggle("AutoMix", isOn: $player.autoMix)
                            .labelsHidden()
                            .controlSize(.small)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AutoMix").font(.headline)
                            .foregroundStyle(.primary).lineLimit(1)
                        Text(player.autoMix ? "切歌交叉淡化已开"
                             : "切歌交叉淡化已关")
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(SodaSpacing.lg)
                .frame(maxWidth: .infinity, minHeight: 112,
                       alignment: .leading)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(
                                cornerRadius: SodaRadius.card,
                                style: .continuous))
                .overlay(RoundedRectangle(
                    cornerRadius: SodaRadius.card, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08),
                                  lineWidth: 0.5))
            }
        }
    }

    private var smartLibrarySection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "智能资料库",
                              subtitle: "整理、智能歌单和备份")
            grid {
                NavigationLink { SodaSmartLibraryView() } label: {
                    SodaQuickAction(title: "智能资料库",
                                    detail: "整理与智能歌单",
                                    icon: "music.note.list")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { SodaBackupView() } label: {
                    SodaQuickAction(title: "备份",
                                    detail: "导出、预览与恢复",
                                    icon: "externaldrive.fill")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
}
