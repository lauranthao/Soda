import SwiftUI
import Network

/// Car mode: huge type and touch targets, nothing else.
struct CarModeView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) var dismiss
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 28) {
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 40)).foregroundStyle(.white.opacity(0.7))
                            .frame(width: 72, height: 72).contentShape(Rectangle())
                    }
                    .accessibilityLabel("退出车载模式")
                }
                if let song = player.current {
                    CoverImage(cover: song.cover, large: true)
                        .frame(width: 220, height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    VStack(spacing: 8) {
                        Text(song.name).font(.system(size: 34, weight: .bold))
                            .foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.center)
                        Text(song.artist).font(.system(size: 24))
                            .foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    }
                    HStack(spacing: 36) {
                        carButton("backward.fill", label: "上一首") { player.previous() }
                        Button { player.toggle() } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 64)).foregroundStyle(.black)
                                .frame(width: 132, height: 132)
                                .background(Circle().fill(.white))
                                .contentShape(Circle())
                        }
                        .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
                        carButton("forward.fill", label: "下一首") { player.next() }
                    }
                    Button { library.toggleLike(song) } label: {
                        Label(library.isLiked(song) ? "已喜欢" : "我喜欢",
                              systemImage: library.isLiked(song) ? "heart.fill" : "heart")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(library.isLiked(song) ? .pink : .white)
                            .frame(minWidth: 220, minHeight: 76)
                            .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(.white.opacity(0.14)))
                            .contentShape(Rectangle())
                    }
                } else {
                    Spacer()
                    Text("还没播放").font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                    Spacer()
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 36)
        }
        .preferredColorScheme(.dark)
    }
    private func carButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(.white)
                .frame(width: 104, height: 104)
                .background(Circle().fill(.white.opacity(0.14)))
                .contentShape(Circle())
        }
        .accessibilityLabel(label)
    }
}

/// Lyric poster: pick a line, render a shareable card with the
/// cover, song and artist.
struct LyricPosterView: View {
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) var dismiss
    @State private var selected: String = ""
    @State private var cover: UIImage?
    @State private var rendered: UIImage?
    private var lines: [String] {
        var seen = Set<String>()
        return player.lyrics.lines.map { $0.text.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                poster.frame(width: 300, height: 400)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(radius: 16, y: 6)
                if lines.isEmpty {
                    Text("这首歌还没有歌词").foregroundStyle(.secondary)
                } else {
                    List(lines, id: \.self) { line in
                        Button { selected = line } label: {
                            HStack {
                                Text(line).foregroundStyle(.primary).lineLimit(2)
                                Spacer()
                                if selected == line {
                                    Image(systemName: "checkmark").foregroundStyle(sodaColor)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
                if let rendered {
                    ShareLink(item: Image(uiImage: rendered),
                              preview: SharePreview("歌词海报", image: Image(uiImage: rendered))) {
                        Label("分享海报", systemImage: "square.and.arrow.up")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent).tint(sodaColor)
                    .padding(.horizontal)
                }
            }
            .padding(.top, 12)
            .navigationTitle("歌词海报")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                if selected.isEmpty {
                    if let i = player.activeLyricIndex, player.lyrics.lines.indices.contains(i) {
                        selected = player.lyrics.lines[i].text
                    } else { selected = lines.first ?? "" }
                }
                cover = await CoverCache.shared.image(for: player.current?.cover, large: true)
                render()
            }
            .onChange(of: selected) { _ in render() }
        }
    }
    private var poster: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.05, green: 0.35, blue: 0.42),
                                    Color(red: 0.02, green: 0.10, blue: 0.16)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let cover {
                Image(uiImage: cover).resizable().scaledToFill()
                    .frame(width: 300, height: 400).clipped().blur(radius: 30)
                    .overlay(Color.black.opacity(0.45))
            }
            VStack(spacing: 18) {
                if let cover {
                    Image(uiImage: cover).resizable().scaledToFill()
                        .frame(width: 120, height: 120)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Text(selected.isEmpty ? "选一句歌词" : selected)
                    .font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center).lineLimit(4)
                    .padding(.horizontal, 24)
                Spacer(minLength: 0)
                VStack(spacing: 4) {
                    Text(player.current?.name ?? "").font(.headline).foregroundStyle(.white)
                        .lineLimit(1)
                    Text(player.current?.artist ?? "").font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    Text("Soda").font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.5)).padding(.top, 6)
                }
                .padding(.horizontal, 20)
            }
            .padding(.vertical, 28)
            .frame(width: 300, height: 400)
        }
        .frame(width: 300, height: 400)
    }
    @MainActor private func render() {
        let renderer = ImageRenderer(content: poster)
        renderer.scale = 3
        rendered = renderer.uiImage
    }
}

/// Connectivity watch for offline mode: no network means the app
/// shows downloads only and stays quiet instead of erroring.
@MainActor
final class NetworkMonitor: ObservableObject {
    static let shared = NetworkMonitor()
    @Published var isOffline = false
    private let monitor = NWPathMonitor()
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in self?.isOffline = path.status != .satisfied }
        }
        monitor.start(queue: DispatchQueue(label: "soda.network"))
    }
}

struct OfflineView: View {
    @EnvironmentObject var library: Library
    var body: some View {
        NavigationStack {
            Group {
                if library.downloads.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "wifi.slash").font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        Text("离线模式").font(.headline)
                        Text("还没有已下载的歌曲，联网后下载就能离线听。")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(32)
                } else {
                    List {
                        Section {
                            Label("离线模式，只显示已下载", systemImage: "wifi.slash")
                                .foregroundStyle(.secondary)
                        }
                        Section("已下载") {
                            ForEach(library.downloads) { song in
                                SongRow(song: song, list: library.downloads)
                            }
                        }
                    }
                }
            }
            .navigationTitle("离线")
        }
    }
}
