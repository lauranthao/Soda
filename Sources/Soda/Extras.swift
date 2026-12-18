import SwiftUI
import Network
import AVFoundation

/// Car mode: big cover, live lyric line, progress, transport,
/// like / shuffle / repeat / queue / volume — all oversized
/// targets so a glance and one tap is enough while driving.
/// Every size scales with the screen so the whole page fits
/// one screen on any iPhone, portrait or landscape.
private struct CarMetrics {
    let unit: CGFloat
    let cover: CGFloat
    let landscape: Bool
    init(size: CGSize) {
        landscape = size.width > size.height
        if landscape {
            unit = min(max(min(size.height / 430, size.width / 920), 0.62), 1.0)
            cover = min(250 * unit, size.height * 0.52, size.width * 0.34)
        } else {
            unit = min(max(min(size.height / 860, size.width / 380), 0.62), 1.08)
            cover = min(215 * unit, size.width * 0.62, size.height * 0.27)
        }
    }
    func s(_ value: CGFloat) -> CGFloat { value * unit }
    func font(_ value: CGFloat, min minimum: CGFloat = 12) -> CGFloat {
        max(minimum, value * unit)
    }
}

struct CarModeView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) var dismiss
    @State private var showQueue = false
    var body: some View {
        GeometryReader { geo in
            let m = CarMetrics(size: geo.size)
            ZStack {
                Color.black.ignoresSafeArea()
                if let song = player.current {
                    CoverImage(cover: song.cover, large: true)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped().blur(radius: 60).opacity(0.55)
                        .ignoresSafeArea()
                    LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.55), .black.opacity(0.85)],
                                   startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea()
                }
                VStack(spacing: m.s(12)) {
                    topBar(m)
                    if let song = player.current {
                        if m.landscape {
                            HStack(alignment: .center, spacing: m.s(28)) {
                                VStack(spacing: m.s(12)) {
                                    cover(song, m)
                                    titles(song, m)
                                }
                                .frame(maxWidth: .infinity)
                                VStack(spacing: m.s(12)) {
                                    CarLyricLine(clock: player.clock, m: m)
                                    CarProgress(clock: player.clock, m: m)
                                    transport(m)
                                    toggles(song, m)
                                    volume(m)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .frame(maxHeight: .infinity)
                        } else {
                            cover(song, m)
                            titles(song, m)
                            CarLyricLine(clock: player.clock, m: m)
                            CarProgress(clock: player.clock, m: m)
                            transport(m)
                            toggles(song, m)
                            volume(m)
                            Spacer(minLength: 0)
                        }
                    } else {
                        Spacer()
                        Image(systemName: "car.fill")
                            .font(.system(size: m.s(64))).foregroundStyle(.white.opacity(0.4))
                        Text("还没播放").font(.system(size: m.font(30), weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                        Text("先选一首歌，再进车载模式")
                            .font(.system(size: m.font(20))).foregroundStyle(.white.opacity(0.5))
                        Spacer()
                    }
                }
                .padding(.horizontal, max(16, m.s(24)))
                .padding(.top, m.s(8))
                .padding(.bottom, m.s(12))
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showQueue) { carQueue }
    }
    private func topBar(_ m: CarMetrics) -> some View {
        HStack {
            Label("车载模式", systemImage: "car.fill")
                .font(.system(size: m.font(16), weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, m.s(16)).padding(.vertical, m.s(10))
                .background(Capsule().fill(.white.opacity(0.12)))
                .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: m.font(20), weight: .bold)).foregroundStyle(.white.opacity(0.9))
                    .frame(width: max(44, m.s(52)), height: max(44, m.s(52)))
                    .background(Circle().fill(.white.opacity(0.12)))
                    .overlay(Circle().stroke(.white.opacity(0.14), lineWidth: 1))
                    .contentShape(Circle())
            }
            .accessibilityLabel("退出车载模式")
        }
    }
    private func cover(_ song: Song, _ m: CarMetrics) -> some View {
        CoverImage(cover: song.cover, large: true)
            .frame(width: m.cover, height: m.cover)
            .clipShape(RoundedRectangle(cornerRadius: m.s(28), style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: m.s(28), style: .continuous)
                .stroke(.white.opacity(0.16), lineWidth: 1))
            .shadow(color: .black.opacity(0.55), radius: m.s(28), y: m.s(14))
    }
    private func titles(_ song: Song, _ m: CarMetrics) -> some View {
        VStack(spacing: m.s(6)) {
            Text(song.name).font(.system(size: m.font(30), weight: .bold))
                .foregroundStyle(.white).lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(song.artist).font(.system(size: m.font(19), weight: .medium))
                .foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
    private func transport(_ m: CarMetrics) -> some View {
        HStack(spacing: m.s(28)) {
            carButton("backward.fill", label: "上一首", m: m) { player.previous() }
            Button { player.toggle() } label: {
                Group {
                    if player.isLoading {
                        ProgressView().tint(.black).scaleEffect(1.6 * m.unit)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: m.s(60))).foregroundStyle(.black)
                    }
                }
                .frame(width: m.s(112), height: m.s(112))
                .background(Circle().fill(.white))
                .shadow(color: .black.opacity(0.4), radius: m.s(18), y: m.s(8))
                .contentShape(Circle())
            }
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            carButton("forward.fill", label: "下一首", m: m) { player.next() }
        }
    }
    private func toggles(_ song: Song, _ m: CarMetrics) -> some View {
        HStack(spacing: m.s(14)) {
            carToggle("shuffle", label: "随机", active: player.shuffle, m: m) {
                player.shuffle.toggle()
                if player.shuffle { player.repeatOne = false }
            }
            carToggle(library.isLiked(song) ? "heart.fill" : "heart",
                      label: "我喜欢", active: library.isLiked(song),
                      tint: .pink, m: m) { library.toggleLike(song) }
            carToggle("repeat.1", label: "单曲循环", active: player.repeatOne, m: m) {
                player.repeatOne.toggle()
                if player.repeatOne { player.shuffle = false }
            }
            carToggle("list.bullet", label: "队列", active: false, m: m) {
                showQueue = true
            }
        }
    }
    private func volume(_ m: CarMetrics) -> some View {
        HStack(spacing: m.s(14)) {
            Image(systemName: "speaker.fill")
                .font(.system(size: m.font(20))).foregroundStyle(.white.opacity(0.7))
            Slider(value: $player.volume, in: 0...1)
                .tint(.white)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: m.font(20))).foregroundStyle(.white.opacity(0.7))
        }
        .frame(minHeight: max(44, m.s(56)))
        .padding(.horizontal, m.s(20))
        .background(Capsule().fill(.white.opacity(0.10)))
        .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 1))
    }
    private var carQueue: some View {
        NavigationStack {
            List(player.queue) { song in
                Button { player.play(song, in: player.queue) } label: {
                    HStack(spacing: 14) {
                        CoverImage(cover: song.cover)
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(song.name)
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(player.current?.id == song.id ? sodaColor : .primary)
                                .lineLimit(1)
                            Text(song.artist).font(.system(size: 16))
                                .foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if player.current?.id == song.id {
                            Image(systemName: "waveform").foregroundStyle(sodaColor)
                        }
                    }
                    .frame(minHeight: 72).contentShape(Rectangle())
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle("播放队列")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showQueue = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
    private func carButton(_ icon: String, label: String, m: CarMetrics,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: m.s(36))).foregroundStyle(.white)
                .frame(width: m.s(88), height: m.s(88))
                .background(Circle().fill(.white.opacity(0.14)))
                .overlay(Circle().stroke(.white.opacity(0.14), lineWidth: 1))
                .contentShape(Circle())
        }
        .accessibilityLabel(label)
    }
    private func carToggle(_ icon: String, label: String, active: Bool,
                           tint: Color = .white, m: CarMetrics,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: m.s(4)) {
                Image(systemName: icon).font(.system(size: m.font(28), weight: .semibold))
                Text(label).font(.system(size: m.font(15), weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(active ? tint : .white.opacity(0.75))
            .frame(maxWidth: .infinity, minHeight: max(52, m.s(72)))
            .background(RoundedRectangle(cornerRadius: m.s(20), style: .continuous)
                .fill(active ? tint.opacity(0.24) : .white.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: m.s(20), style: .continuous)
                .stroke(active ? tint.opacity(0.35) : .white.opacity(0.12), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityValue(active ? "已开启" : "")
    }
}

/// Current + next lyric line, large enough to read at a glance.
private struct CarLyricLine: View {
    @EnvironmentObject var player: Player
    @ObservedObject var clock: PlaybackClock
    let m: CarMetrics
    var body: some View {
        let lines = player.lyrics.lines
        let i = clock.activeLyricIndex
        VStack(spacing: m.s(4)) {
            Text(current(lines, i))
                .font(.system(size: m.font(24), weight: .bold))
                .foregroundStyle(.white).lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)
                .frame(minHeight: m.s(60))
            Text(next(lines, i))
                .font(.system(size: m.font(18)))
                .foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minHeight: m.s(24))
        }
        .animation(.easeInOut(duration: 0.25), value: i)
    }
    private func current(_ lines: [SodaLyricLine], _ i: Int?) -> String {
        guard let i, lines.indices.contains(i) else {
            return player.lyricsLoading ? "歌词加载中…" : " "
        }
        return lines[i].text
    }
    private func next(_ lines: [SodaLyricLine], _ i: Int?) -> String {
        guard let i, lines.indices.contains(i + 1) else { return " " }
        return lines[i + 1].text
    }
}

/// Seek bar with elapsed / remaining, thick target for driving.
private struct CarProgress: View {
    @EnvironmentObject var player: Player
    @ObservedObject var clock: PlaybackClock
    let m: CarMetrics
    @State private var scrubbing: Double?
    var body: some View {
        let catalog = Double(player.current?.durationMS ?? 0) / 1000
        let duration = max(catalog > 0 ? catalog : clock.duration, 1)
        let value = scrubbing ?? min(clock.position, duration)
        VStack(spacing: m.s(2)) {
            Slider(value: Binding(get: { value },
                                  set: { scrubbing = $0 }),
                   in: 0...duration) { editing in
                if !editing, let target = scrubbing {
                    player.seek(target); scrubbing = nil
                }
            }
            .tint(.white)
            .frame(minHeight: max(40, m.s(48)))
            HStack {
                Text(Self.time(value)).monospacedDigit()
                Spacer()
                Text("-\(Self.time(max(duration - value, 0)))").monospacedDigit()
            }
            .font(.system(size: m.font(17), weight: .semibold))
            .foregroundStyle(.white.opacity(0.7))
        }
    }
    private static func time(_ s: Double) -> String {
        let v = max(Int(s), 0)
        return String(format: "%d:%02d", v / 60, v % 60)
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
                poster
                    .scaleEffect(min(1, (SodaLayout.screenWidth - 48) / 300))
                    .frame(width: min(300, SodaLayout.screenWidth - 48),
                           height: min(400, (SodaLayout.screenWidth - 48) * 4 / 3))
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
                        .listRowBackground(Color.clear)
                        Section("已下载") {
                            ForEach(library.downloads) { song in
                                SongRow(song: song, list: library.downloads)
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .ambientBackground()
            .navigationTitle("离线")
        }
    }
}

/// Ringtone maker: trim a clip (max 40s) and export .m4r.
/// iOS does not let apps set a ringtone directly, so the file is
/// shared out with the steps to finish in GarageBand / Files.
struct RingtoneView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) var dismiss
    @State private var start: Double = 0
    @State private var length: Double = 30
    @State private var busy = false
    @State private var stage = ""
    @State private var previewing = false
    @State private var previewTask: Task<Void, Never>?
    @State private var exported: URL?
    @State private var message: String?
    private var total: Double { max(player.duration, 1) }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let song = player.current {
                        HStack(spacing: 12) {
                            CoverImage(cover: song.cover, large: false)
                                .frame(width: 52, height: 52)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.name).lineLimit(1)
                                Text(song.artist).font(.subheadline)
                                    .foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
                Section("截取片段") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("开始").foregroundStyle(.secondary)
                            Spacer()
                            Text(Self.timeText(start)).monospacedDigit()
                        }
                        Slider(value: $start, in: 0...max(total - 5, 1), step: 1)
                        HStack {
                            Text("长度").foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(length)) 秒").monospacedDigit()
                        }
                        Picker("长度", selection: $length) {
                            Text("15 秒").tag(15.0)
                            Text("20 秒").tag(20.0)
                            Text("30 秒").tag(30.0)
                            Text("40 秒").tag(40.0)
                        }
                        .pickerStyle(.segmented)
                        Text("铃声最长 40 秒，片段 \(Self.timeText(start)) – \(Self.timeText(min(start + length, total)))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    Button {
                        if previewing { stopPreview() } else { preview() }
                    } label: {
                        Label(previewing ? "停止试听" : "试听片段",
                              systemImage: previewing ? "stop.circle" : "play.circle")
                    }
                    .disabled(player.current == nil)
                    Button {
                        Task { await export() }
                    } label: {
                        if busy {
                            HStack { ProgressView(); Text(stage.isEmpty ? "正在生成铃声…" : stage) }
                        } else {
                            Label("生成铃声文件", systemImage: "bell.badge")
                        }
                    }
                    .disabled(busy || player.current == nil)
                    if let exported {
                        ShareLink(item: exported) {
                            Label("分享 / 保存铃声文件", systemImage: "square.and.arrow.up")
                        }
                    }
                    if let message {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("设为铃声") {
                    Text("iOS 不允许 App 直接换铃声，要多走一步：\n1. 点上面分享，把铃声文件存到「文件」或发到库乐队（GarageBand）。\n2. 在库乐队打开这个文件，分享 → 电话铃声 → 导出。\n3. 到设置 → 声音与触感 → 电话铃声，选刚导出的那首。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .ambientBackground()
            .navigationTitle("做铃声")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { start = min(player.position, max(total - 5, 0)) }
            .onDisappear { stopPreview() }
        }
    }
    private static func timeText(_ s: Double) -> String {
        let v = max(Int(s), 0)
        return String(format: "%d:%02d", v / 60, v % 60)
    }
    private func preview() {
        previewTask?.cancel()
        player.seek(start)
        if !player.isPlaying { player.toggle() }
        previewing = true
        let clip = length
        previewTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(clip * 1_000_000_000))
            if !Task.isCancelled { stopPreview() }
        }
    }
    private func stopPreview() {
        previewTask?.cancel(); previewTask = nil
        if previewing && player.isPlaying { player.toggle() }
        previewing = false
    }
    @MainActor private func export() async {
        guard let song = player.current else { return }
        stopPreview()
        busy = true; exported = nil; message = nil
        defer { busy = false; stage = "" }
        do {
            stage = "正在下载歌曲文件…"
            let saved = try await withTimeout(90) { try await player.download(song) }
            library.addDownload(saved)
            guard let path = saved.localFile else { throw RingtoneError.noFile }
            stage = "正在截取片段…"
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard !tracks.isEmpty else { throw RingtoneError.unsupported }
            guard let session = AVAssetExportSession(asset: asset,
                                                     presetName: AVAssetExportPresetAppleM4A)
            else { throw RingtoneError.unsupported }
            let safe = song.name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>"))
                .joined(separator: " ")
            let out = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(safe.isEmpty ? "铃声" : safe).m4r")
            try? FileManager.default.removeItem(at: out)
            session.outputURL = out
            session.outputFileType = .m4a
            let clip = min(length, max(total - start, 1))
            session.timeRange = CMTimeRange(
                start: CMTime(seconds: start, preferredTimescale: 600),
                duration: CMTime(seconds: clip, preferredTimescale: 600))
            try await withTimeout(60) {
                await session.export()
                guard session.status == .completed else {
                    throw session.error ?? RingtoneError.failed
                }
            }
            exported = out
            message = "已生成 \(Int(clip)) 秒铃声，点分享保存，再按下面步骤设为铃声。"
        } catch {
            message = "生成失败：\(error.localizedDescription)，换个开始位置或稍后再试。"
        }
    }
    private func withTimeout<T>(_ seconds: Double,
                                _ work: @escaping () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw RingtoneError.timeout
            }
            guard let result = try await group.next() else { throw RingtoneError.failed }
            group.cancelAll()
            return result
        }
    }
    enum RingtoneError: LocalizedError {
        case noFile, unsupported, failed, timeout
        var errorDescription: String? {
            switch self {
            case .noFile: return "歌曲文件没拿到"
            case .unsupported: return "这首歌的格式不支持截取"
            case .failed: return "导出失败"
            case .timeout: return "超时了"
            }
        }
    }
}
