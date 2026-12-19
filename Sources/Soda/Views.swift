import SwiftUI
import UIKit
import QuartzCore
import AVKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers
import CoreImage
import PhotosUI

let sodaColor = Color(red: 0.898, green: 0.278, blue: 0.302) // accent #E5474D
let sodaDeep = Color(red: 0.761, green: 0.180, blue: 0.220) // #C22E38
let sodaLight = Color(red: 0.937, green: 0.388, blue: 0.408) // #EF6368
// Settings controls use a muted version of the accent: the full
// saturated red on every switch and picker value shouted against
// the pale ambient wash.
let sodaMuted = Color(red: 0.84, green: 0.45, blue: 0.47)
var sodaGradient: LinearGradient {
    LinearGradient(colors: [sodaLight, sodaColor, sodaDeep],
                   startPoint: .topLeading, endPoint: .bottomTrailing)
}

// Ambient theme: every page background takes a pale wash from the
// playing song's cover. The cover is averaged in two halves (top
// and bottom) and softened (desaturated) so the whole page is one
// light gradient with no colour blocks; list rows are clear so
// they blend into it. Intensity is user-adjustable, 0 turns it off.
@MainActor
final class AmbientTheme: ObservableObject {
    static let shared = AmbientTheme()
    @Published private(set) var primary: Color = sodaColor
    @Published private(set) var secondary: Color = sodaDeep
    @Published private(set) var revision = 0
    // Intensity lives on the theme itself, not in per-view
    // AppStorage: the settings slider and every page background
    // observe the same published value, so dragging the slider
    // recolours the main interface in the same frame.
    @Published var intensity: Double {
        didSet { UserDefaults.standard.set(intensity, forKey: "soda.ambientIntensity") }
    }
    private var cache: [String: (Color, Color)] = [:]
    private var currentKey: String?
    private var generation = 0

    init() {
        let defaults = UserDefaults.standard
        intensity = defaults.object(forKey: "soda.ambientIntensity") == nil
            ? 0.35 : defaults.double(forKey: "soda.ambientIntensity")
    }

    func update(song: Song?) async {
        generation += 1
        let ticket = generation
        guard let song, let cover = song.cover, !cover.isEmpty else {
            currentKey = nil
            apply(sodaColor, sodaDeep)
            return
        }
        if cover == currentKey, cache[cover] != nil { return }
        if let hit = cache[cover] {
            currentKey = cover
            apply(hit.0, hit.1)
            return
        }
        // A cover already on screen (mini player / rows) recolours
        // instantly from memory; only a cold cover waits on fetch.
        // The key is claimed only after colours land, so a failed
        // or slow fetch never locks the theme on the old song.
        let image: UIImage?
        if let warm = CoverCache.shared.peek(cover) {
            image = warm
        } else {
            image = await CoverCache.shared.image(for: cover)
        }
        guard ticket == generation else { return }
        guard let image, let cg = image.cgImage else {
            if currentKey == cover { currentKey = nil }
            return
        }
        let colors = await Task.detached(priority: .userInitiated) {
            AmbientTheme.averageColors(cg)
        }.value
        guard ticket == generation, let colors else { return }
        let boosted = (Self.soften(colors.0), Self.soften(colors.1))
        if cache.count >= 60 { cache.removeAll() }
        cache[cover] = boosted
        currentKey = cover
        apply(boosted.0, boosted.1)
    }

    private func apply(_ first: Color, _ second: Color) {
        primary = first
        secondary = second
        revision += 1
    }

    // Cover averages can be muddy brown-grey; pull saturation well
    // down and keep brightness in a light band so the wash stays
    // pale and text contrast holds on every page.
    private nonisolated static func soften(_ color: Color) -> Color {
        var hue: CGFloat = 0, saturation: CGFloat = 0
        var brightness: CGFloat = 0, alpha: CGFloat = 0
        guard UIColor(color).getHue(&hue, saturation: &saturation,
                                    brightness: &brightness, alpha: &alpha)
        else { return color }
        return Color(hue: Double(hue),
                     saturation: Double(min(0.42, saturation * 0.7)),
                     brightness: Double(min(0.95, max(0.55, brightness))))
    }

    nonisolated static func averageColors(_ cg: CGImage) -> (Color, Color)? {
        let context = CIContext(options: nil)
        let input = CIImage(cgImage: cg)
        func average(_ rect: CGRect) -> Color? {
            guard let filter = CIFilter(name: "CIAreaAverage") else { return nil }
            filter.setValue(input.cropped(to: rect), forKey: kCIInputImageKey)
            filter.setValue(CIVector(cgRect: rect), forKey: kCIInputExtentKey)
            guard let output = filter.outputImage else { return nil }
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(output, toBitmap: &pixel, rowBytes: 4,
                           bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return Color(red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255,
                         blue: Double(pixel[2]) / 255)
        }
        let extent = input.extent
        let top = CGRect(x: extent.minX, y: extent.midY,
                         width: extent.width, height: extent.height / 2)
        let bottom = CGRect(x: extent.minX, y: extent.minY,
                            width: extent.width, height: extent.height / 2)
        guard let primary = average(top), let secondary = average(bottom) else { return nil }
        return (primary, secondary)
    }
}

struct AmbientBackground: View {
    @ObservedObject private var theme = AmbientTheme.shared
    @Environment(\.colorScheme) private var scheme
    private var intensity: Double { theme.intensity }
    var body: some View {
        ZStack {
            Color(.systemBackground)
            if intensity > 0.01 {
                // One smooth pale gradient over the whole page, no
                // blobs and no hard edge. Even at 100% the wash
                // stays light enough for primary/secondary text.
                let strength = min(max(intensity, 0), 1)
                LinearGradient(
                    stops: [
                        .init(color: theme.primary.opacity(
                            (scheme == .dark ? 0.26 : 0.18) * strength), location: 0),
                        .init(color: theme.secondary.opacity(
                            (scheme == .dark ? 0.18 : 0.12) * strength), location: 0.55),
                        .init(color: theme.secondary.opacity(
                            (scheme == .dark ? 0.10 : 0.06) * strength), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.35), value: theme.revision)
        .accessibilityHidden(true)
    }
}

private struct AmbientBackgroundModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background { AmbientBackground() }
            .scrollContentBackground(.hidden)
    }
}

extension View {
    func ambientBackground() -> some View {
        modifier(AmbientBackgroundModifier())
    }
}

// Form rows default to opaque white, which sat as hard blocks on
// the pale ambient gradient. Settings and storage cards use a
// translucent wash of the same ambient colour instead, so the
// card edge melts into the page and follows the playing cover.
struct AmbientCardBackground: View {
    @ObservedObject private var theme = AmbientTheme.shared
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            scheme == .dark ? Color.white.opacity(0.07)
                            : Color.white.opacity(0.5)
            theme.primary.opacity(
                (scheme == .dark ? 0.12 : 0.08) * min(max(theme.intensity, 0), 1))
        }
        .animation(.easeInOut(duration: 0.35), value: theme.revision)
        .accessibilityHidden(true)
    }
}

extension View {
    func ambientCardRow() -> some View {
        listRowBackground(AmbientCardBackground())
            .listRowSeparatorTint(Color.primary.opacity(0.08))
    }
}

// layout values: content inset 24, track artwork 52, row 68,
// hero cover min(width*0.72, 340) radius 18, section title 22 bold.
enum SodaLayout {
    // Every page scales with the screen: insets and artwork grow
    // on wide screens and shrink on narrow ones, content stops
    // stretching past a readable column on large screens.
    static var screenWidth: CGFloat { UIScreen.main.bounds.width }
    static var inset: CGFloat { min(28, max(16, screenWidth * 0.06)) }
    static var trackArtwork: CGFloat { min(56, max(44, screenWidth * 0.13)) }
    static var rowHeight: CGFloat { trackArtwork + 16 }
    static let contentMaxWidth: CGFloat = 680
}

private struct AdaptiveContentModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: SodaLayout.contentMaxWidth)
            .frame(maxWidth: .infinity)
    }
}

extension View {
    /// Centre the page in a column that fits the screen: full
    /// width on phones, capped and centred on large screens so
    /// rows and forms never stretch or overflow.
    func adaptiveContent() -> some View {
        modifier(AdaptiveContentModifier())
    }
}

struct PageTitleHeader: View {
    let title: String
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title).font(.largeTitle.bold()).tracking(-0.5).lineLimit(1).minimumScaleFactor(0.7)
            Spacer()
        }
    }
}

struct SodaSectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(title).font(.title2.bold()).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.7)
            }
            if let subtitle {
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// detail hero: big centred artwork, title2 bold title,
// secondary subtitle, metadata capsule, 60pt play/shuffle capsules.
struct DetailHero<Actions: View>: View {
    let cover: String?
    let title: String
    var subtitle: String? = nil
    var metadata: String? = nil
    var circular = false
    @ViewBuilder var actions: () -> Actions
    var body: some View {
        let side = min(SodaLayout.screenWidth * 0.78, SodaLayout.screenWidth - SodaLayout.inset * 2, 340)
        VStack(spacing: 0) {
                CoverImage(cover: cover, large: true)
                    .frame(width: side, height: side).clipped()
                    .clipShape(circular ? SodaAnyShape(Circle())
                               : SodaAnyShape(RoundedRectangle(cornerRadius: 18, style: .continuous)))
                    .overlay {
                        if circular {
                            Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        } else {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        }
                    }
                    .shadow(color: .black.opacity(0.20), radius: 20, y: 12)
                Text(title).font(.title2.bold()).tracking(-0.5)
                    .multilineTextAlignment(.center).lineLimit(2)
                    .padding(.top, 24).padding(.horizontal, SodaLayout.inset)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(1).padding(.top, 8)
                        .padding(.horizontal, SodaLayout.inset)
                }
                if let metadata, !metadata.isEmpty {
                    Text(metadata).font(.footnote.weight(.semibold)).tracking(0.2)
                        .foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                        .padding(.top, 12)
                }
                actions().padding(.top, 16)
                    .padding(.horizontal, SodaLayout.inset)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20).padding(.bottom, 20)
    }
}

struct SodaAnyShape: Shape {
    private let pathFn: (CGRect) -> Path
    init<S: Shape>(_ shape: S) { pathFn = { shape.path(in: $0) } }
    func path(in rect: CGRect) -> Path { pathFn(rect) }
}

// primary actions: 60pt capsules, accent gradient play,
// glass shuffle, spacing 12.
struct PlayShuffleActions: View {
    @EnvironmentObject var player: Player
    let songs: [Song]
    var body: some View {
        HStack(spacing: 12) {
            Button {
                player.shuffle = false
                if let first = songs.first { player.play(first, in: songs) }
            } label: {
                Label("播放", systemImage: "play.fill")
                    .font(.body.weight(.semibold)).tracking(-0.2)
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .foregroundStyle(.white)
                    .background(sodaGradient, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.5))
                    .shadow(color: sodaColor.opacity(0.22), radius: 10, y: 4)
            }
            .buttonStyle(.plain).disabled(songs.isEmpty)
            Button {
                player.shuffle = true
                if let song = songs.randomElement() { player.play(song, in: songs) }
            } label: {
                Label("随机播放", systemImage: "shuffle")
                    .font(.body.weight(.semibold)).tracking(-0.2)
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .foregroundStyle(sodaColor)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
            }
            .buttonStyle(.plain).disabled(songs.isEmpty)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var network = NetworkMonitor.shared
    @AppStorage("offlineMode") private var offlineMode = false
    private var offline: Bool { offlineMode || network.isOffline }
    @State private var showPlayer = false
    @State private var selectedTab = 0
    @State private var showBackupReminder = false
    var body: some View {
        tabInterface
        .background { AmbientBackground() }
        // Keyed on cover too: the same song can gain a cover after
        // matching or local enrichment, and the wash must follow
        // that change immediately, not on the next song.
        .task(id: "\(player.current?.id ?? "-")|\(player.current?.cover ?? "-")") {
            await AmbientTheme.shared.update(song: player.current)
        }
        .overlay(alignment: .top) {
            if let song = player.downloadSongs.values.first,
               let fraction = player.downloadProgress[song.id] {
                HStack(spacing: 8) {
                    if fraction >= 0 {
                        ProgressView(value: fraction).frame(width: 70)
                        Text("下载中 \(Int(fraction * 100))% · \(song.name)")
                    } else {
                        ProgressView().controlSize(.small)
                        Text("下载中… · \(song.name)")
                    }
                }
                .font(.caption.weight(.medium)).lineLimit(1)
                .frame(maxWidth: SodaLayout.screenWidth - 32)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.top, 6)
            }
        }
        .tint(sodaColor)
        .modifier(MiniPlayerAccessory(showPlayer: $showPlayer))
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: player.current != nil)
        .fullScreenCover(isPresented: $showPlayer) { PlayerView() }
        .alert("播放失败", isPresented: Binding(get: { player.error != nil && !showPlayer }, set: { if !$0 { player.error = nil } })) {
            Button("一键换线") { player.switchSource() }
            Button("好", role: .cancel) { player.error = nil }
        } message: { Text(player.error ?? "") }
        .alert("该备份歌单了", isPresented: $showBackupReminder) {
            Button("去设置导出") { selectedTab = 3 }
            Button("稍后", role: .cancel) {}
        } message: { Text("已经一个月没导出歌单数据了，导出一份存好，换手机也不丢。在设置 → 通用里导出。") }
        .onAppear {
            if library.backupDue { showBackupReminder = true }
            if UserDefaults.standard.bool(forKey: "soda.weeklyReport") {
                library.scheduleWeeklyReport()
            }
        }
    }

    // Offline covers the page instead of replacing it, so search
    // text, results and scroll state survive a connectivity flip.
    @ViewBuilder
    private func offlineAware<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack {
            content()
                .opacity(offline ? 0 : 1)
                .allowsHitTesting(!offline)
                .accessibilityHidden(offline)
            if offline { OfflineView() }
        }
    }

    // iOS 26: system tab bar capsule that minimizes on scroll down,
    // with the mini player riding as the bottom accessory — inline
    // beside the minimized bar, expanded above it otherwise. Search
    // stays inside the one capsule (no detached search circle).
    @ViewBuilder
    private var tabInterface: some View {
        if #available(iOS 26.0, *) {
            TabView(selection: $selectedTab) {
                Tab("搜索", systemImage: "magnifyingglass", value: 0) { offlineAware { SearchView() }.adaptiveContent() }
                Tab("漫游", systemImage: "dot.radiowaves.left.and.right", value: 1) { offlineAware { RoamView() }.adaptiveContent() }
                Tab("资料库", systemImage: "music.note.list", value: 2) { LibraryView().adaptiveContent() }
                Tab("设置", systemImage: "gearshape", value: 3) { SettingsView().adaptiveContent() }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
        } else {
            TabView(selection: $selectedTab) {
                offlineAware { SearchView() }.adaptiveContent().tabItem { Label("搜索", systemImage: "magnifyingglass") }.tag(0)
                offlineAware { RoamView() }.adaptiveContent().tabItem { Label("漫游", systemImage: "dot.radiowaves.left.and.right") }.tag(1)
                LibraryView().adaptiveContent().tabItem { Label("资料库", systemImage: "music.note.list") }.tag(2)
                SettingsView().adaptiveContent().tabItem { Label("设置", systemImage: "gearshape") }.tag(3)
            }
        }
    }
}


// Cover loader with browser headers + cache: platform CDNs reject bare AsyncImage requests.
final class CoverCache {
    static let shared = CoverCache()
    private let cache = NSCache<NSString, UIImage>()
    init() {
        cache.countLimit = 120
        cache.totalCostLimit = 48 * 1024 * 1024
    }
    func clearMemory() { cache.removeAllObjects() }
    private func store(_ image: UIImage, for key: NSString) {
        let cost = Int(image.size.width * image.size.height * 4)
        cache.setObject(image, forKey: key, cost: max(cost, 1))
    }
    private static func downsampled(_ image: UIImage) -> UIImage {
        // Cap at 1200px: the player cover is ~350pt (1050px on a
        // 3x screen), so the old 800 cap visibly softened it.
        let side = max(image.size.width, image.size.height)
        guard side > 1200, side > 0 else { return image }
        let scale = 1200 / side
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
    /// Memory only: disk read + decode here ran on the main
    /// thread from every row and now-playing write.
    func peek(_ raw: String?, large: Bool = false) -> UIImage? {
        if let raw, raw.hasPrefix("/") {
            return cache.object(forKey: raw as NSString)
        }
        guard let url = Self.normalized(raw, large: large) else { return nil }
        return cache.object(forKey: url.absoluteString as NSString)
    }
    func image(for raw: String?, large: Bool = false) async -> UIImage? {
        // Embedded local covers live as files in the sandbox.
        if let raw, raw.hasPrefix("/") {
            if let hit = cache.object(forKey: raw as NSString) { return hit }
            // Stored absolute paths die with the old container;
            // the file itself lives on under Documents/local-covers.
            let docs = FileManager.default.urls(
                for: .documentDirectory, in: .userDomainMask)[0]
            let fallback = docs.appendingPathComponent("local-covers")
                .appendingPathComponent((raw as NSString).lastPathComponent).path
            let path = FileManager.default.fileExists(atPath: raw) ? raw : fallback
            let loaded = await Task.detached(priority: .userInitiated) {
                UIImage(contentsOfFile: path).map(Self.downsampled)
            }.value
            if let loaded { store(loaded, for: raw as NSString) }
            return loaded
        }
        guard let url = Self.normalized(raw, large: large) else { return nil }
        if let hit = await fetch(url) { return hit }
        // The HD size rewrite is a guess per CDN; if that size does
        // not exist the original URL still serves the cover.
        if let plain = Self.normalized(raw, large: large, upgrade: false), plain != url,
           let hit = await fetch(plain) { return hit }
        // Last resort: the pre-HD sizes every CDN is known to serve.
        if let down = Self.downgraded(url), down != url {
            return await fetch(down)
        }
        return nil
    }
    private static func downgraded(_ url: URL) -> URL? {
        var text = url.absoluteString
        func swap(_ pattern: String, _ replacement: String) {
            text = text.replacingOccurrences(of: pattern, with: replacement,
                                             options: .regularExpression)
        }
        swap("param=[0-9]+y[0-9]+", "param=400y400")
        swap("R[0-9]+x[0-9]+", "R300x300")
        swap("(stdmusic/)[0-9]+(/)", "${1}300${2}")
        swap("(albumcover/)[0-9]+(/)", "${1}300${2}")
        return URL(string: text)
    }
    private func fetch(_ url: URL) async -> UIImage? {
        let key = url.absoluteString as NSString
        if let hit = cache.object(forKey: key) { return hit }
        // Disk read, decode and downsample off the main thread:
        // scrolling rows used to decode 500px covers inline.
        let diskHit = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let disk = Self.diskURL(for: key as String)
            guard let data = try? Data(contentsOf: disk),
                  data.count <= 8 * 1024 * 1024,
                  let img = UIImage(data: data) else { return nil }
            return Self.downsampled(img)
        }.value
        if let diskHit { store(diskHit, for: key); return diskHit }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        if let host = url.host {
            if host.contains("126.net") { req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer") }
            else if host.contains("gtimg.cn") { req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer") }
            else if host.contains("kugou") { req.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer") }
        }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              data.count <= 8 * 1024 * 1024,
              (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true
        else { return nil }
        let small = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let img = UIImage(data: data) else { return nil }
            try? data.write(to: Self.diskURL(for: key as String), options: .atomic)
            return Self.downsampled(img)
        }.value
        guard let small else { return nil }
        store(small, for: key)
        return small
    }
    static func diskURL(for key: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var hash: UInt64 = 5381
        for byte in key.utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return dir.appendingPathComponent("\(hash).img")
    }
    /// Cover URLs arrive small (NetEase was pinned to 400px, QQ
    /// and Kugou to 300px) while the player/hero artwork renders
    /// at ~1050px, so every big cover looked blurred. Rewrite to
    /// the CDN's HD size: list rows 500px, big artwork 1200px
    /// (QQ tops out at 800px; verified live, 1000px 404s). Old
    /// stored 300px URLs upgrade here too, and the new URL is a
    /// new cache key, so no stale blurry file is ever reused.
    static func normalized(_ raw: String?, large: Bool = false, upgrade: Bool = true) -> URL? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if text.hasPrefix("//") { text = "https:" + text }
        if text.hasPrefix("http://") { text = "https://" + text.dropFirst(7) }
        guard upgrade else { return URL(string: text) }
        func swap(_ pattern: String, _ replacement: String) {
            text = text.replacingOccurrences(of: pattern, with: replacement,
                                             options: .regularExpression)
        }
        if text.contains("126.net") {
            let size = large ? "1200y1200" : "500y500"
            if text.contains("param=") { swap("param=[0-9]+y[0-9]+", "param=" + size) }
            else { text += (text.contains("?") ? "&" : "?") + "param=" + size }
        } else if text.contains("gtimg.cn") {
            swap("R[0-9]+x[0-9]+", large ? "R800x800" : "R500x500")
        } else if text.contains("kugou") {
            let size = large ? "800" : "400"
            text = text.replacingOccurrences(of: "{size}", with: size)
            swap("(stdmusic/)[0-9]+(/)", "${1}" + size + "${2}")
        } else if text.contains("kuwo") {
            swap("(albumcover/)[0-9]+(/)", "${1}500${2}")
        }
        return URL(string: text)
    }
}

struct CoverImage: View {
    let cover: String?
    var large = false
    @State private var image: UIImage?
    init(cover: String?, large: Bool = false) {
        self.cover = cover
        self.large = large
        // Seed from memory so cached covers paint on first frame
        // instead of flashing the placeholder and re-rendering.
        _image = State(initialValue: CoverCache.shared.peek(cover, large: large))
    }
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [sodaLight.opacity(0.35), sodaDeep.opacity(0.45)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .task(id: (cover ?? "") + (large ? "#hd" : "")) {
            // A changed cover must not keep showing the previous
            // song while loading, and a slow stale load must not
            // land over the new one.
            if let seeded = CoverCache.shared.peek(cover, large: large) {
                image = seeded
            } else if image != nil {
                image = nil
            }
            let loaded = await CoverCache.shared.image(for: cover, large: large)
            if !Task.isCancelled { image = loaded }
        }
    }
}

struct MiniPlayerAccessory: ViewModifier {
    @EnvironmentObject var player: Player
    @Binding var showPlayer: Bool
    // Reference behaviour: attach the accessory only while a track is
    // loaded. Leaving tabViewBottomAccessory on with empty content still
    // renders an empty translucent platter above the tab bar when idle,
    // so the whole modifier switches off instead. The modifier keeps
    // the TabView identity stable across the toggle.
    @ViewBuilder
    func body(content: Content) -> some View {
        if player.current != nil {
            if #available(iOS 26.0, *) {
                content.tabViewBottomAccessory {
                    InlineAwareMiniPlayer { showPlayer = true }
                }
            } else {
                content.safeAreaInset(edge: .bottom) {
                    MiniPlayer { showPlayer = true }
                        .padding(.bottom, 52)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        } else {
            content
        }
    }
}

@available(iOS 26.0, *)
private struct InlineAwareMiniPlayer: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @State private var lastKnownInline: Bool?
    let open: () -> Void
    var body: some View {
        MiniPlayer(open: open, inline: placement.map { $0 == .inline } ?? lastKnownInline ?? false)
            .onChange(of: placement.map { $0 == .inline }, initial: true) { _, isInline in
                if let isInline { lastKnownInline = isInline }
            }
    }
}

struct CoverView: View {
    let song: Song; var size: CGFloat = 48
    var body: some View {
        CoverImage(cover: song.cover)
            .frame(width: size, height: size).clipped()
            .clipShape(RoundedRectangle(cornerRadius: size > 60 ? 18 : 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size > 60 ? 18 : 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.14), radius: size > 60 ? 14 : 5, y: size > 60 ? 8 : 2)
    }
}

struct SongRow: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    let song: Song; let list: [Song]
    var index: Int? = nil // album style: track number instead of artwork
    @State private var message: String?
    // One sheet slot for the whole row: three separate sheet
    // modifiers on every row made long lists carry hundreds of
    // presentation registrations.
    private enum RowSheet: Identifiable {
        case comments, artist(ArtistHit), album(AlbumHit)
        var id: String {
            switch self {
            case .comments: return "comments"
            case .artist(let hit): return "artist-\(hit.id)"
            case .album(let hit): return "album-\(hit.id)"
            }
        }
    }
    @State private var rowSheet: RowSheet?
    var body: some View {
        HStack(spacing: 12) {
            if let index {
                Group {
                    if player.current?.id == song.id {
                        Image(systemName: "waveform").foregroundStyle(sodaColor)
                    } else {
                        Text("\(index)").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .font(.body).frame(width: 28)
            } else {
                CoverView(song: song, size: SodaLayout.trackArtwork)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(song.name).font(.body.weight(.medium)).tracking(-0.2).lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(player.current?.id == song.id ? sodaColor : .primary)
                Text(song.artist).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                if let fraction = player.downloadProgress[song.id] {
                    HStack(spacing: 6) {
                        if fraction >= 0 {
                            ProgressView(value: fraction).frame(width: 90)
                            Text("下载中 \(Int(fraction * 100))%")
                                .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                        } else {
                            ProgressView().controlSize(.small)
                            Text("下载中…")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            if player.current?.id == song.id, index == nil {
                Image(systemName: "waveform").font(.caption.weight(.semibold)).foregroundStyle(sodaColor)
            } else {
                Text(song.durationText).font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            Button { library.toggleLike(song) } label: {
                Image(systemName: library.isLiked(song) ? "heart.fill" : "heart")
                    .foregroundStyle(library.isLiked(song) ? sodaColor : .secondary)
                    .frame(width: 36, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .frame(minHeight: SodaLayout.rowHeight)
        .padding(.horizontal, 10)
        .background {
            if player.current?.id == song.id {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [sodaColor.opacity(0.11), sodaColor.opacity(0.04)],
                                         startPoint: .leading, endPoint: .trailing))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(sodaColor.opacity(0.18), lineWidth: 0.5))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { player.play(song, in: list) }
        .contextMenu {
            Button { player.playNext(song); message = "已设为下一首播放" } label: {
                Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Button { library.toggleLike(song) } label: { Label(library.isLiked(song) ? "取消喜欢" : "我喜欢", systemImage: "heart") }
            ForEach(library.playlists) { playlist in
                Button { library.addToPlaylist(playlist.id, song: song) } label: {
                    Label("加入「\(playlist.name)」", systemImage: "plus")
                }
            }
            Button {
                Task {
                    let name = song.artist.components(separatedBy: CharacterSet(charactersIn: "/、&")).first ?? song.artist
                    if let hit = await SearchService.searchArtists(name.trimmingCharacters(in: .whitespaces)).first {
                        rowSheet = .artist(hit)
                    } else { message = "没找到歌手页" }
                }
            } label: { Label("看歌手", systemImage: "person") }
            if !song.album.isEmpty {
                Button {
                    Task {
                        if let hit = await SearchService.searchAlbums(song.album).first {
                            rowSheet = .album(hit)
                        } else { message = "没找到专辑页" }
                    }
                } label: { Label("看专辑", systemImage: "square.stack") }
            }
            Button { player.switchSource(song, in: list) } label: {
                Label("换条线路播", systemImage: "arrow.triangle.2.circlepath")
            }
            Button { rowSheet = .comments } label: { Label("评论", systemImage: "text.bubble") }
            if song.localFile == nil {
                Button {
                    Task {
                        do { library.addDownload(try await player.download(song)); message = "已下载" }
                        catch { message = "下载失败：\(error.localizedDescription)" }
                    }
                } label: { Label("下载", systemImage: "arrow.down.circle") }
            }
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: { Text(message ?? "") }
        .sheet(item: $rowSheet) { sheet in
            switch sheet {
            case .comments: CommentsView(song: song)
            case .artist(let hit): NavigationStack { ArtistView(artist: hit) }
            case .album(let hit): NavigationStack { AlbumView(album: hit) }
            }
        }
    }
}

struct SearchView: View {
    @State private var keyword = ""
    @State private var results: [Song] = []
    @State private var artists: [ArtistHit] = []
    @State private var albums: [AlbumHit] = []
    @State private var playlists: [PlaylistHit] = []
    @State private var searching = false
    @State private var searched = false
    @State private var generation = 0
    @State private var tab = 0
    @State private var searchedKeyword = ""
    @State private var platformPages: [String: Int] = [:]
    @State private var hasMore = false
    @State private var loadingMore = false
    @State private var loadMoreStalled = false
    @State private var failedPlatforms: [String] = []
    @State private var history: [String] = UserDefaults.standard.stringArray(forKey: "soda.searchHistory") ?? []
    @State private var hotWords: [String] = []
    @State private var hotLoaded = false
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                PageTitleHeader(title: "搜索")
                    .padding(.horizontal, SodaLayout.inset)
                    .padding(.top, 4).padding(.bottom, 8)
                if searched {
                    Picker("", selection: $tab) {
                        Text("单曲").tag(0)
                        Text("歌手").tag(1)
                        Text("专辑").tag(2)
                        Text("歌单").tag(3)
                    }
                    .pickerStyle(.segmented).controlSize(.large).labelsHidden()
                    .padding(.horizontal, SodaLayout.inset)
                    .padding(.vertical, 8)
                }
                if !failedPlatforms.isEmpty {
                    Text("\(failedPlatforms.joined(separator: "、")) 搜索失败，结果不完整，点重试")
                        .font(.caption).foregroundStyle(.orange)
                        .onTapGesture { runSearch() }
                        .padding(.bottom, 6)
                }
                content
            }
            .ambientBackground()
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $keyword, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "搜索歌曲、歌手、专辑、歌单")
            .onSubmit(of: .search) { recordHistory(); runSearch() }
            .onChange(of: keyword) { _ in
                generation += 1
                let gen = generation
                Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    if gen == generation { runSearch() }
                }
            }
        }
    }
    @ViewBuilder private var content: some View {
        if searching && results.isEmpty && artists.isEmpty {
            ProgressView("搜索中").frame(maxHeight: .infinity)
        } else if !searched {
            List {
                if !history.isEmpty {
                    Section {
                        ForEach(history, id: \.self) { word in
                            Button {
                                keyword = word; recordHistory(word); runSearch()
                            } label: {
                                Label(word, systemImage: "clock.arrow.circlepath")
                                    .foregroundStyle(.primary)
                            }
                        }
                    } header: {
                        HStack {
                            Text("搜索历史")
                            Spacer()
                            Button("清空") {
                                history = []
                                UserDefaults.standard.removeObject(forKey: "soda.searchHistory")
                            }.font(.caption)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
                if !hotWords.isEmpty {
                    Section {
                        ForEach(Array(hotWords.prefix(20).enumerated()), id: \.offset) { index, word in
                            Button {
                                keyword = word; recordHistory(word); runSearch()
                            } label: {
                                HStack(spacing: 12) {
                                    Text("\(index + 1)")
                                        .font(.body.weight(.semibold)).monospacedDigit()
                                        .foregroundStyle(index < 3 ? sodaColor : .secondary)
                                        .frame(width: 24, alignment: .trailing)
                                    Text(word).foregroundStyle(.primary).lineLimit(1)
                                    Spacer()
                                    if index < 3 {
                                        Image(systemName: "flame.fill")
                                            .font(.caption).foregroundStyle(sodaColor)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("热门搜索")
                    }
                    .listRowBackground(Color.clear)
                } else if !hotLoaded {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("加载热门搜索").foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("热门搜索")
                    }
                    .listRowBackground(Color.clear)
                }
                Color.clear.frame(height: 90).listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onAppear { loadHotWords() }
            .refreshable { await refreshHotWords() }
        } else {
            List {
              Section {
                switch tab {
                case 1:
                    if artists.isEmpty { Text("没搜到歌手").foregroundStyle(.secondary) }
                    ForEach(artists) { artist in
                        NavigationLink { ArtistView(artist: artist) } label: {
                            HStack(spacing: 12) {
                                CoverImage(cover: artist.cover)
                                    .frame(width: 52, height: 52).clipped().clipShape(Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(artist.name).font(.body.weight(.semibold)).tracking(-0.2).lineLimit(1)
                                    Text(artist.detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                case 2:
                    if albums.isEmpty { Text("没搜到专辑").foregroundStyle(.secondary) }
                    ForEach(albums) { album in
                        NavigationLink { AlbumView(album: album) } label: {
                            HStack(spacing: 12) {
                                CoverImage(cover: album.cover)
                                    .frame(width: 52, height: 52).clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(album.name).font(.body.weight(.semibold)).tracking(-0.2).lineLimit(1)
                                    Text(album.artist + " · " + album.detail)
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                case 3:
                    if playlists.isEmpty { Text("没搜到歌单").foregroundStyle(.secondary) }
                    ForEach(playlists) { hit in
                        NavigationLink { PlaylistHitView(hit: hit) } label: {
                            HStack(spacing: 12) {
                                CoverImage(cover: hit.cover)
                                    .frame(width: 52, height: 52).clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(hit.name).font(.body.weight(.semibold)).tracking(-0.2).lineLimit(1)
                                    Text(hit.detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                default:
                    if results.isEmpty && !searching { Text("没搜到歌曲").foregroundStyle(.secondary) }
                    if !results.isEmpty {
                        Text("已显示 \(results.count) 首\(hasMore ? "，下滑继续加载" : "")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(results) { song in
                        SongRow(song: song, list: results)
                            .onAppear {
                                // Infinite scroll: start the next page when
                                // one of the last rows appears, no manual
                                // button hunt under the mini player.
                                if hasMore, !loadingMore, !loadMoreStalled,
                                   let idx = results.firstIndex(where: { $0.id == song.id }),
                                   idx >= results.count - 8 {
                                    loadMore()
                                }
                            }
                    }
                    if hasMore {
                        HStack {
                            Spacer()
                            if loadingMore { ProgressView() }
                            Button(loadingMore ? "加载中…" : "加载更多") { loadMoreStalled = false; loadMore() }
                                .disabled(loadingMore)
                            Spacer()
                        }
                        .onAppear { if !loadingMore, !loadMoreStalled { loadMore() } }
                    }
                    Color.clear.frame(height: 90).listRowSeparator(.hidden)
                }
              }
              .listRowBackground(Color.clear)
            }.listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }
    func loadHotWords(force: Bool = false) {
        guard force || !hotLoaded else { return }
        Task { await refreshHotWords() }
    }
    func refreshHotWords() async {
        let words = await SearchService.hotKeywords()
        if !words.isEmpty { hotWords = words }
        hotLoaded = true
    }
    func recordHistory(_ word: String? = nil) {
        let key = (word ?? keyword).trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return }
        history.removeAll { $0 == key }
        history.insert(key, at: 0)
        history = Array(history.prefix(20))
        UserDefaults.standard.set(history, forKey: "soda.searchHistory")
    }
    func runSearch() {
        tab = 0
        let key = keyword.trimmingCharacters(in: .whitespaces)
        searchedKeyword = key
        guard !key.isEmpty else {
            results = []; artists = []; albums = []; playlists = []
            searched = false; failedPlatforms = []; hasMore = false; platformPages = [:]
            return
        }
        generation += 1
        let gen = generation
        searched = true
        platformPages = [:]; hasMore = false; failedPlatforms = []; loadMoreStalled = false
        if let hit = SearchService.cached(key) { results = hit; searching = false; hasMore = true }
        searching = results.isEmpty
        Task {
            async let foundArtists = SearchService.searchArtists(key)
            async let foundAlbums = SearchService.searchAlbums(key)
            async let foundPlaylists = SearchService.searchPlaylists(key)
            let (a, al, pl) = await (foundArtists, foundAlbums, foundPlaylists)
            if gen == generation { artists = a; albums = al; playlists = pl }
        }
        Task {
            let found = await SearchService.searchPage(key, page: 0) { partial in
                Task { @MainActor in
                    if gen == generation { results = partial; searching = false }
                }
            }
            if gen == generation {
                results = found.songs; searching = false
                failedPlatforms = found.failedPlatforms; hasMore = found.hasMore
                platformPages = found.nextPages
            }
        }
    }
    func loadMore() {
        let key = searchedKeyword
        guard !key.isEmpty, hasMore, !loadingMore else { return }
        loadingMore = true
        let gen = generation
        let pages = platformPages.isEmpty
            ? ["线路一": 1, "线路二": 1, "线路三": 1] : platformPages
        Task {
            let found = await SearchService.searchPage(key, pages: pages)
            if gen == generation {
                var seen = Set(results.map(\.id))
                let added = found.songs.filter { seen.insert($0.id).inserted }
                results += added
                // A round that added nothing because a platform failed
                // must not auto-retry in a loop; manual tap retries it.
                loadMoreStalled = added.isEmpty && !found.failedPlatforms.isEmpty
                platformPages = found.nextPages
                // Keep paging while any platform still has pages, even if
                // this round added nothing new (failed platform retries
                // its own page; exhausted ones are skipped).
                hasMore = found.hasMore
                failedPlatforms = found.failedPlatforms
            }
            loadingMore = false
        }
    }
}

/// Document picker that copies picked files into the app sandbox.
final class LocalAudioPicker: NSObject, UIDocumentPickerDelegate {
    private static var retained: LocalAudioPicker?
    private let onPick: ([URL]) -> Void
    private init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }
    static func present(types: [UTType], multiple: Bool = true,
                        onPick: @escaping ([URL]) -> Void) {
        let picker = LocalAudioPicker(onPick: onPick)
        retained = picker
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        controller.allowsMultipleSelection = multiple
        controller.delegate = picker
        guard let top = topViewController() else { retained = nil; return }
        top.present(controller, animated: true)
    }
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
    func documentPicker(_ controller: UIDocumentPickerViewController,
                        didPickDocumentsAt urls: [URL]) {
        onPick(urls)
        Self.retained = nil
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        Self.retained = nil
    }
}

struct LibraryView: View {
    // .audio alone greys out flac/aac files in the picker; list extensions too.
    static let audioTypes: [UTType] = {
        var types: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff]
        for ext in ["flac", "aac", "m4a", "alac", "caf", "mp4", "mov", "m4r", "aif"] {
            if let t = UTType(filenameExtension: ext) { types.append(t) }
        }
        return types
    }()
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var showAlbumFlow = false
    @State private var showImport = false
    @State private var showCreate = false
    @State private var newName = ""
    @State private var message: String?
    @State private var coverTargetID: String?
    @State private var importDone = 0
    @State private var importTotal = 0
    @State private var showCoverPicker = false
    @State private var coverItem: PhotosPickerItem?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { SongListView(title: "我喜欢的音乐", songs: library.liked) } label: {
                        libraryRow("我喜欢的音乐", icon: "heart.fill", color: sodaColor, count: library.liked.count)
                    }
                    NavigationLink { SongListView(title: "最近播放", songs: library.recent) } label: {
                        libraryRow("最近播放", icon: "clock.fill", color: .gray, count: library.recent.count)
                    }
                    NavigationLink { DownloadsView() } label: {
                        libraryRow("已下载 / 本地", icon: "arrow.down.circle.fill", color: .blue, count: library.downloads.count)
                    }
                    NavigationLink { ReportView() } label: {
                        libraryRow("听歌报告", icon: "chart.bar.fill", color: .orange, count: nil)
                    }
                    Button { showAlbumFlow = true } label: {
                        libraryRow("专辑流", icon: "square.stack.3d.up.fill", color: .purple,
                                   count: AlbumFlowView.groups(library: library, queue: player.queue).count)
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(Color.clear)
                Section("我的歌单") {
                    ForEach(library.playlists) { playlist in
                        NavigationLink { SongListView(title: playlist.name, songs: playlist.songs) } label: {
                            HStack(spacing: 12) {
                                if let coverFile = playlist.coverFile {
                                    // Cached loader, not a synchronous
                                    // file decode in the row body on
                                    // every render while scrolling.
                                    CoverImage(cover: Library.coverURL(coverFile).path)
                                        .frame(width: 52, height: 52).clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                } else if let first = playlist.songs.first {
                                    CoverView(song: first, size: 52)
                                } else {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.secondary.opacity(0.15))
                                        Image(systemName: "music.note.list").foregroundStyle(.secondary)
                                    }.frame(width: 52, height: 52)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name).lineLimit(1)
                                    Text("\(playlist.songs.count) 首").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical, 2)
                        }
                        .contextMenu {
                            Button {
                                coverTargetID = playlist.id
                                showCoverPicker = true
                            } label: { Label("更换封面", systemImage: "photo") }
                            if playlist.coverFile != nil {
                                Button(role: .destructive) {
                                    library.clearPlaylistCover(playlist.id)
                                } label: { Label("恢复默认封面", systemImage: "arrow.uturn.backward") }
                            }
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { library.playlists[$0].id }
                        ids.forEach { library.deletePlaylist($0) }
                    }
                }
                .listRowBackground(Color.clear)
                Section {
                    Button { showImport = true } label: { Label("导入歌单", systemImage: "link") }
                    Button { showCreate = true } label: { Label("新建歌单", systemImage: "plus") }
                    Button { presentLocalAudioPicker() } label: { Label(importTotal > 0 ? "正在导入 \(importDone)/\(importTotal)" : "导入本地音频", systemImage: "folder") }.disabled(importTotal > 0)
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .ambientBackground()
            .overlay(alignment: .top) {
                if importTotal > 0 {
                    HStack(spacing: 8) {
                        ProgressView(value: Double(importDone), total: Double(max(importTotal, 1)))
                            .frame(width: 90)
                        Text("正在导入本地音频 \(importDone)/\(importTotal)")
                            .font(.caption.weight(.medium)).monospacedDigit()
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 6)
                }
            }
            .navigationTitle("资料库")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showImport) { ImportView() }
            .fullScreenCover(isPresented: $showAlbumFlow) { AlbumFlowView() }
            .photosPicker(isPresented: $showCoverPicker, selection: $coverItem, matching: .images)
            .onChange(of: coverItem) { item in
                guard let item, let target = coverTargetID else { return }
                Task { @MainActor in
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data),
                       let jpeg = image.jpegData(compressionQuality: 0.85) {
                        library.setPlaylistCover(target, jpeg: jpeg)
                    } else {
                        message = "封面读取失败，换一张试试"
                    }
                    coverItem = nil; coverTargetID = nil
                }
            }
            .alert("新建歌单", isPresented: $showCreate) {
                TextField("歌单名", text: $newName)
                Button("取消", role: .cancel) { newName = "" }
                Button("创建") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { library.addPlaylist(name: name, songs: []) }
                    newName = ""
                }
            }
            .background {
                Color.clear
                    .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                        Button("好") { message = nil }
                    } message: { Text(message ?? "") }
            }
        }
    }
    // UIKit document picker with asCopy: the system hands over a
    // copy inside the app sandbox (iCloud files are downloaded by
    // the system first), so no security-scope dance can silently
    // fail after tapping Open. The SwiftUI fileImporter stacked
    // with the sheet/alerts on this page swallowed the callback.
    private func presentLocalAudioPicker() {
        guard importTotal == 0 else { return }
        LocalAudioPicker.present(types: Self.audioTypes) { urls in
            Task { @MainActor in
                // Let the picker finish dismissing before any alert.
                try? await Task.sleep(nanoseconds: 400_000_000)
                importDone = 0; importTotal = urls.count
                var ok = 0; var failed: [String] = []
                for url in urls {
                    if await importLocal(url) { ok += 1 }
                    else { failed.append(url.lastPathComponent) }
                    importDone += 1
                }
                importTotal = 0; importDone = 0
                message = failed.isEmpty
                    ? "已导入 \(ok) 个文件，在「已下载 / 本地」里"
                    : "导入成功 \(ok) 个，失败 \(failed.count) 个：\(failed.joined(separator: "、"))"
            }
        }
    }
    private func libraryRow(_ title: String, icon: String, color: Color, count: Int?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(LinearGradient(colors: [color.opacity(0.85), color],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .shadow(color: color.opacity(0.30), radius: 5, y: 2)
            Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
            Spacer()
            if let count {
                Text("\(count)").font(.caption.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
        }.padding(.vertical, 3)
        .contentShape(Rectangle())
    }
    @MainActor
    func importLocal(_ url: URL) async -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var ext = url.pathExtension.lowercased()
        if ext.isEmpty { ext = "m4a" }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var dest = dir.appendingPathComponent(url.lastPathComponent)
        if dest.pathExtension.isEmpty { dest = dest.appendingPathExtension(ext) }
        if FileManager.default.fileExists(atPath: dest.path) {
            let stem = url.deletingPathExtension().lastPathComponent
            dest = dir.appendingPathComponent("\(stem)-\(Int(Date().timeIntervalSince1970)).\(ext)")
        }
        // The picker already copied the file into our sandbox;
        // move it into Downloads (copy as fallback).
        let copied: Bool = await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if (try? FileManager.default.copyItem(at: url, to: dest)) != nil { return true }
            if let data = try? Data(contentsOf: url), !data.isEmpty {
                return (try? data.write(to: dest, options: .atomic)) != nil
            }
            return false
        }.value
        guard copied else { return false }
        // A file the player cannot decode must not import as a
        // song that only fails on tap: check playability now,
        // transcode what the system can read but not stream,
        // and report the rest as a failed import.
        var playableDest = dest
        let probe = AVURLAsset(url: dest)
        let isPlayable = (try? await probe.load(.isPlayable)) ?? false
        let hasAudio = ((try? await probe.loadTracks(
            withMediaType: .audio)) ?? []).isEmpty == false
        if !isPlayable || !hasAudio {
            let converted = dest.deletingPathExtension()
                .appendingPathExtension("m4a")
            let session = AVAssetExportSession(
                asset: probe, presetName: AVAssetExportPresetAppleM4A)
            var convertedOK = false
            if let session {
                try? FileManager.default.removeItem(at: converted)
                session.outputURL = converted
                session.outputFileType = .m4a
                convertedOK = await withCheckedContinuation { cont in
                    session.exportAsynchronously {
                        cont.resume(returning: session.status == .completed)
                    }
                }
            }
            if convertedOK,
               FileManager.default.fileExists(atPath: converted.path) {
                try? FileManager.default.removeItem(at: dest)
                playableDest = converted
            } else {
                try? FileManager.default.removeItem(at: dest)
                try? FileManager.default.removeItem(at: converted)
                return false
            }
        }
        var name = url.deletingPathExtension().lastPathComponent
        var artist = "本地"
        var album = ""
        var cover: String? = nil
        var durationMS = 0
        let asset = AVURLAsset(url: playableDest)
        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                if item.commonKey == .commonKeyTitle,
                   let v = try? await item.load(.stringValue), !v.isEmpty { name = v }
                if item.commonKey == .commonKeyArtist,
                   let v = try? await item.load(.stringValue), !v.isEmpty { artist = v }
                if item.commonKey == .commonKeyAlbumName,
                   let v = try? await item.load(.stringValue), !v.isEmpty { album = v }
                if item.commonKey == .commonKeyArtwork,
                   let data = try? await item.load(.dataValue), !data.isEmpty {
                    // Embedded cover saved beside the downloads so
                    // rows and the player can show it offline.
                    let dir = FileManager.default.urls(
                        for: .documentDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("local-covers", isDirectory: true)
                    try? FileManager.default.createDirectory(
                        at: dir, withIntermediateDirectories: true)
                    let file = dir.appendingPathComponent(
                        playableDest.deletingPathExtension().lastPathComponent + ".jpg")
                    if (try? data.write(to: file, options: .atomic)) != nil {
                        cover = file.path
                    }
                }
            }
        }
        if let d = try? await asset.load(.duration), d.isNumeric {
            durationMS = Int(CMTimeGetSeconds(d) * 1000)
        }
        // "歌手 - 歌名" file names with no embedded tags: split
        // so the online match has a real title and artist.
        if artist == "本地" {
            for separator in [" - ", " – ", " — "] {
                let parts = name.components(separatedBy: separator)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                if parts.count == 2 {
                    artist = parts[0]; name = parts[1]
                    break
                }
            }
        }
        var song = Song(name: name, artist: artist, album: album, cover: cover,
                        durationMS: durationMS,
                        platform: .local, handle: playableDest.lastPathComponent,
                        localFile: playableDest.lastPathComponent)
        // Whatever the file itself does not carry (cover, album,
        // artist) is filled from an online same-song match.
        song = await SearchService.enrichLocal(song)
        library.addDownload(song)
        return true
    }
}

struct SongListView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @State private var downloading = false
    @State private var downloadDone = 0
    @State private var downloadTotal = 0
    @State private var message: String?
    let title: String; let songs: [Song]
    var cover: String? = nil
    var subtitle: String? = nil
    var circular = false
    var albumStyle = false
    var loadingMore = false
    var body: some View {
        Group {
            if songs.isEmpty {
                EmptyState(title: "还没有歌曲", icon: "music.note")
            } else {
                List {
                    Section {
                        DetailHero(cover: cover ?? songs.first?.cover, title: title,
                                   subtitle: subtitle,
                                   metadata: "\(songs.count) 首歌曲",
                                   circular: circular) {
                            PlayShuffleActions(songs: songs)
                        }
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets())
                    }
                    .listRowBackground(Color.clear)
                    if downloading {
                        Section {
                            let current = max(0, songs.compactMap { player.downloadProgress[$0.id] }.first ?? 0)
                            let overall = downloadTotal > 0
                                ? (Double(downloadDone) + current) / Double(downloadTotal) : 0
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("批量下载 \(downloadDone)/\(downloadTotal) 首")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text("\(Int(overall * 100))%")
                                        .font(.subheadline).monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                                ProgressView(value: overall)
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                    Section {
                        if albumStyle {
                            ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                                SongRow(song: song, list: songs, index: i + 1)
                            }
                        } else {
                            ForEach(songs) { song in SongRow(song: song, list: songs) }
                        }
                    }
                    .listRowBackground(Color.clear)
                    if loadingMore {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在加载全部歌曲…")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                    Color.clear.frame(height: 90).listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }.listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .ambientBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if albumStyle {
                        Button {
                            library.addPlaylist(name: title, songs: songs)
                            message = "整张专辑已收藏到我的歌单"
                        } label: { Label("收藏整张专辑", systemImage: "heart") }
                    }
                    Button { batchDownload() } label: {
                        Label(downloading ? "下载中 \(downloadDone)/\(downloadTotal) · \(downloadTotal > 0 ? Int(Double(downloadDone) / Double(downloadTotal) * 100) : 0)%" : "批量下载全部",
                              systemImage: "arrow.down.circle")
                    }.disabled(downloading)
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: { Text(message ?? "") }
    }
    private func batchDownload() {
        let pending = songs.filter { song in
            song.localFile == nil && !library.downloads.contains { $0.id == song.id }
        }
        guard !pending.isEmpty else { message = "这个歌单已经全部下载过了"; return }
        downloading = true; downloadDone = 0; downloadTotal = pending.count
        Task {
            var failed = 0
            for song in pending {
                do { library.addDownload(try await player.download(song)) }
                catch { failed += 1 }
                downloadDone += 1
            }
            downloading = false
            message = failed == 0
                ? "全部下载完成，共 \(pending.count) 首"
                : "下载完成：成功 \(pending.count - failed) 首，失败 \(failed) 首，失败的可以单独重试"
        }
    }
}

// Album flow: the library grouped by album, covers in a
// three-dimensional stream. Swipe or tap a side cover to bring
// it to the centre, tap the centre (or the play capsule) to
// play that album. Data is the listener's own library — recent,
// liked, downloads, playlists and the current queue — grouped
// and de-duplicated, newest first.
struct AlbumGroup: Identifiable {
    let id: String
    let title: String
    let artist: String
    let cover: String?
    let songs: [Song]
}

struct AlbumFlowView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var index = 0
    @State private var position: CGFloat = 0
    @State private var dragOrigin: CGFloat?
    @GestureState private var isTouching = false
    @State private var positioned = false
    // Grouped once on entry: recomputing from the whole library
    // on every drag frame would stutter the row.
    @State private var albums: [AlbumGroup] = []

    static func groups(library: Library, queue: [Song]) -> [AlbumGroup] {
        var order: [String] = []
        var byKey: [String: (title: String, artist: String, cover: String?, songs: [Song], ids: Set<String>)] = [:]
        let sources = library.recent + library.liked + library.downloads
            + library.playlists.flatMap { $0.songs } + queue
        for song in sources {
            let album = song.album.trimmingCharacters(in: .whitespaces)
            let key = album.isEmpty
                ? "single:" + song.id
                : album.lowercased() + "|" + song.artist.lowercased()
            if byKey[key] == nil {
                order.append(key)
                byKey[key] = (album.isEmpty ? song.name : album,
                              song.artist, song.cover, [], [])
            }
            if byKey[key]?.cover == nil, let cover = song.cover {
                byKey[key]?.cover = cover
            }
            if byKey[key]?.ids.contains(song.id) == false {
                byKey[key]?.ids.insert(song.id)
                byKey[key]?.songs.append(song)
            }
        }
        return order.prefix(60).compactMap { key in
            guard let entry = byKey[key], !entry.songs.isEmpty else { return nil }
            return AlbumGroup(id: key, title: entry.title, artist: entry.artist,
                              cover: entry.cover, songs: entry.songs)
        }
    }

    // Black in dark mode, white in light: the row stands on a
    // plain floor, no blurred backdrop behind it.
    private var floor: CGFloat { colorScheme == .dark ? 0 : 1 }
    private var ink: Color { Color(white: Double(1 - floor)) }

    private var current: AlbumGroup? {
        albums.indices.contains(index) ? albums[index] : albums.first
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(white: floor).ignoresSafeArea()
                VStack(spacing: 0) {
                    header
                    if !positioned {
                        Spacer()
                    } else if albums.isEmpty {
                        Spacer()
                        VStack(spacing: 12) {
                            Image(systemName: "square.stack.3d.up.fill")
                                .font(.system(size: 44)).foregroundStyle(ink.opacity(0.9))
                            Text("还没有专辑").font(.title3.bold()).foregroundStyle(ink)
                            Text("听过的歌、喜欢的歌和歌单里的专辑会出现在这里")
                                .font(.subheadline).foregroundStyle(ink.opacity(0.65))
                                .multilineTextAlignment(.center).padding(.horizontal, 40)
                        }
                        Spacer()
                    } else {
                        flow(size: CGSize(width: geo.size.width,
                                          height: max(1, geo.size.height - 190)))
                        caption
                        actions
                        dots
                        Spacer(minLength: 8)
                    }
                }
            }
        }
        .onAppear {
            guard !positioned else { return }
            positioned = true
            albums = Self.groups(library: library, queue: player.queue)
            if let playingID = player.current?.id,
               let found = albums.firstIndex(where: { group in
                   group.songs.contains { $0.id == playingID }
               }) {
                index = found
            }
            position = CGFloat(index)
        }
        .onChange(of: isTouching) { touching in
            // A cancelled touch never reports its end.
            guard !touching, dragOrigin != nil else { return }
            DispatchQueue.main.async {
                guard dragOrigin != nil else { return }
                dragOrigin = nil
                settle(velocity: 0)
            }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("专辑流").font(.title2.bold()).foregroundStyle(ink)
                Text(albums.isEmpty ? "" : "\(albums.count) 张专辑")
                    .font(.caption).foregroundStyle(ink.opacity(0.6))
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold)).foregroundStyle(ink)
                    .frame(width: 38, height: 38)
                    .background(ink.opacity(0.08), in: Circle())
                    .overlay(Circle().strokeBorder(ink.opacity(0.18), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭专辑流")
        }
        .padding(.horizontal, 20).padding(.top, 10)
    }

    // The classic row: the centered cover faces the viewer, the
    // rest turn 66 degrees towards it and overlap, each standing
    // on its own fading reflection.
    private func flow(size: CGSize) -> some View {
        let geometry = AlbumFlowGeometry(size: size)
        return ZStack(alignment: .topLeading) {
            ForEach(geometry.visible(around: position, count: albums.count), id: \.self) { i in
                let album = albums[i]
                let distance = CGFloat(i) - position
                AlbumFlowCover(album: album, side: geometry.side, floor: floor)
                    .overlay(Color(white: floor).opacity(geometry.dimming(distance))
                        .allowsHitTesting(false))
                    .contentShape(Rectangle())
                    .onTapGesture { tap(i) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(album.title)，\(album.artist)，\(album.songs.count) 首")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { tap(i) }
                    .overlay(alignment: .topTrailing) {
                        if abs(distance) < 0.5 {
                            Button { play(album, shuffle: false) } label: {
                                Image(systemName: "play.fill")
                                    .font(.system(size: max(13, geometry.side * 0.09), weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: max(34, geometry.side * 0.2),
                                           height: max(34, geometry.side * 0.2))
                                    .background(sodaGradient, in: Circle())
                                    .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
                                    .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
                            }
                            .buttonStyle(.plain)
                            .padding(8)
                            .opacity(Double(1 - abs(distance) * 2))
                            .accessibilityLabel("播放专辑")
                        }
                    }
                    .projectionEffect(ProjectionTransform(geometry.transform(distance)))
                    .offset(x: geometry.center.x - geometry.side / 2 + geometry.x(distance),
                            y: geometry.center.y - geometry.side / 2)
                    .zIndex(-Double(abs(distance)))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .gesture(drag(geometry))
        .accessibilityAdjustableAction { direction in
            move(to: position.rounded() + (direction == .increment ? 1 : -1))
        }
    }

    private var caption: some View {
        VStack(spacing: 3) {
            Text(current?.title ?? "")
                .font(.body.weight(.semibold)).foregroundStyle(ink)
            Text(current.map { "\($0.artist) · \($0.songs.count) 首" } ?? "")
                .font(.caption).foregroundStyle(ink.opacity(0.6))
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 28)
        .shadow(color: Color(white: floor).opacity(0.8), radius: 4)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button { if let current { play(current, shuffle: false) } } label: {
                Label("播放专辑", systemImage: "play.fill")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .foregroundStyle(.white)
                    .background(sodaGradient, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.30), lineWidth: 0.5))
                    .shadow(color: sodaColor.opacity(0.40), radius: 14, y: 6)
            }
            .buttonStyle(.plain)
            Button { if let current { play(current, shuffle: true) } } label: {
                Label("随机播放", systemImage: "shuffle")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .foregroundStyle(ink)
                    .background(ink.opacity(0.08), in: Capsule())
                    .overlay(Capsule().strokeBorder(ink.opacity(0.18), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 28).padding(.top, 14)
    }

    private var dots: some View {
        let start = min(max(index - 7, 0), max(albums.count - 15, 0))
        return HStack(spacing: 5) {
            ForEach(Array(albums.dropFirst(start).prefix(15).enumerated()), id: \.offset) { i, _ in
                Capsule()
                    .fill(ink.opacity(start + i == index ? 0.95 : 0.3))
                    .frame(width: start + i == index ? 16 : 5, height: 5)
            }
        }
        .padding(.top, 12)
        .animation(.easeInOut(duration: 0.25), value: index)
        .accessibilityHidden(true)
    }

    private var lastIndex: CGFloat { CGFloat(max(0, albums.count - 1)) }

    private func tap(_ i: Int) {
        guard albums.indices.contains(i) else { return }
        if abs(position - CGFloat(i)) < 0.5 { play(albums[i], shuffle: false) }
        else { move(to: CGFloat(i)) }
    }

    private func drag(_ geometry: AlbumFlowGeometry) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .updating($isTouching) { _, touching, _ in touching = true }
            .onChanged { value in
                let origin = dragOrigin ?? position
                dragOrigin = origin
                follow(origin - value.translation.width / geometry.dragStep)
            }
            .onEnded { value in
                dragOrigin = nil
                // SwiftUI predicts a quarter second ahead of the release.
                settle(velocity: -(value.predictedEndTranslation.width - value.translation.width) / geometry.dragStep / 0.25)
            }
    }

    // Past either end the row follows reluctantly.
    private func follow(_ next: CGFloat) {
        let bounded = min(lastIndex, max(0, next))
        let target = bounded + (next - bounded) * 0.25
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { position = target }
        publish(target)
    }

    // Coasts to the cover the release speed reaches.
    private func settle(velocity: CGFloat) {
        move(to: (position + velocity * 0.22).rounded(), velocity: velocity)
    }

    private func move(to target: CGFloat, velocity: CGFloat = 0) {
        let target = min(lastIndex, max(0, target))
        let from = position
        publish(target)
        if reduceMotion {
            follow(target)
            return
        }
        let distance = target - from
        guard distance != 0 else { position = target; return }
        // Critically damped, so the row never swings past its cover.
        let frequency: Double = abs(distance) > 4 ? 7 : 10
        let initial = max(-frequency, min(frequency, Double(velocity / distance)))
        withAnimation(.interpolatingSpring(mass: 1, stiffness: frequency * frequency,
                                           damping: 2 * frequency, initialVelocity: initial)) {
            position = target
        }
    }

    private func publish(_ value: CGFloat) {
        guard !albums.isEmpty else { return }
        let next = min(albums.count - 1, max(0, Int(value.rounded())))
        guard next != index else { return }
        index = next
        if !reduceMotion { UISelectionFeedbackGenerator().selectionChanged() }
    }

    private func play(_ album: AlbumGroup, shuffle: Bool) {
        player.shuffle = shuffle
        let song = shuffle ? (album.songs.randomElement() ?? album.songs[0])
                           : album.songs[0]
        player.play(song, in: album.songs)
        dismiss()
    }
}

/// Where each cover stands, in multiples of the cover's side: the
/// centered cover faces the viewer, the rest turn towards it and
/// overlap. Interpolating one slot in between keeps every position
/// continuous while the row is dragged.
private struct AlbumFlowGeometry {
    static let reflectionRatio: CGFloat = 0.42
    private static let sideAngle: Double = 66
    private static let sideScale: CGFloat = 0.9
    private static let firstGap: CGFloat = 0.62
    private static let step: CGFloat = 0.25
    private static let perspective: CGFloat = 0.24

    let side: CGFloat
    let center: CGPoint
    let reach: Int

    init(size: CGSize) {
        side = max(60, min(size.height * 0.66, size.width * 0.46))
        center = CGPoint(x: size.width / 2, y: max(side / 2 + 8, size.height * 0.46))
        let slots = (size.width / 2 / side - Self.firstGap) / Self.step
        reach = max(2, Int(slots.rounded(.up)) + 2)
    }

    func x(_ distance: CGFloat) -> CGFloat {
        let near = min(1, max(-1, distance))
        return (near * Self.firstGap + (distance - near) * Self.step) * side
    }

    var dragStep: CGFloat { side * 0.42 }

    func dimming(_ distance: CGFloat) -> Double {
        let distance = abs(distance)
        return Double(min(0.6, min(1, distance) * 0.16 + max(0, distance - 1) * 0.05))
    }

    func transform(_ distance: CGFloat) -> CATransform3D {
        let near = min(1, max(-1, distance))
        let scale = 1 - abs(near) * (1 - Self.sideScale)
        let angle = -Double(near) * Self.sideAngle
        var turn = CATransform3DIdentity
        turn.m34 = -Self.perspective / side
        turn = CATransform3DRotate(turn, angle * .pi / 180, 0, 1, 0)
        let pose = CATransform3DScale(turn, scale, scale, 1)
        let toOrigin = CATransform3DMakeTranslation(-side / 2, -side / 2, 0)
        let back = CATransform3DMakeTranslation(side / 2, side / 2, 0)
        return CATransform3DConcat(CATransform3DConcat(toOrigin, pose), back)
    }

    func visible(around position: CGFloat, count: Int) -> [Int] {
        guard count > 0 else { return [] }
        let middle = min(count - 1, max(0, Int(position.rounded())))
        return Array(max(0, middle - reach)..<min(count, middle + reach + 1))
    }
}

/// A cover standing on a polished floor: square face, hairline
/// edge, reflection below fading into the solid floor.
private struct AlbumFlowCover: View {
    let album: AlbumGroup
    let side: CGFloat
    let floor: CGFloat

    var body: some View {
        VStack(spacing: 1) {
            face
            Color(white: floor)
                .frame(width: side, height: side * AlbumFlowGeometry.reflectionRatio)
                .overlay(alignment: .top) { face.scaleEffect(x: 1, y: -1) }
                .overlay {
                    LinearGradient(stops: [
                        .init(color: Color(white: floor).opacity(0.55), location: 0),
                        .init(color: Color(white: floor).opacity(0.9), location: 0.55),
                        .init(color: Color(white: floor), location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                }
                .clipped()
                .allowsHitTesting(false)
        }
        .frame(width: side)
        .background { Color(white: floor) }
    }

    private var face: some View {
        CoverImage(cover: album.cover, large: true)
            .frame(width: side, height: side)
            .clipped()
            .overlay(Rectangle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }
}

struct DownloadsView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    var body: some View {
        Group {
            if !player.downloadSongs.isEmpty {
                List {
                    Section("下载中") {
                        ForEach(Array(player.downloadSongs.values), id: \.id) { song in
                            SongRow(song: song, list: Array(player.downloadSongs.values))
                        }
                    }
                    .listRowBackground(Color.clear)
                    if !library.downloads.isEmpty {
                        Section("已下载 / 本地") {
                            ForEach(library.downloads) { song in SongRow(song: song, list: library.downloads) }
                        }
                        .listRowBackground(Color.clear)
                    }
                }.listStyle(.plain)
                .scrollContentBackground(.hidden)
            } else if library.downloads.isEmpty {
                EmptyState(title: "还没有本地歌曲", icon: "arrow.down.circle", detail: "下载的歌和导入的音频都在这里")
            } else {
                List {
                    ForEach(library.downloads) { song in SongRow(song: song, list: library.downloads) }
                        .onDelete { offsets in
                            let songs = offsets.map { library.downloads[$0] }
                            songs.forEach { library.deleteDownload($0) }
                        }
                        .listRowBackground(Color.clear)
                }.listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .ambientBackground()
        .navigationTitle("已下载 / 本地")
    }
}

struct ImportView: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var library: Library
    @State private var text = ""
    @State private var busy = false
    @State private var message: String?
    @State private var imported: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("粘贴歌单链接或歌曲文本") {
                    TextEditor(text: $text).frame(minHeight: 140)
                        .scrollContentBackground(.hidden)
                    Text("支持主流音乐服务公开歌单链接；文本每行一首「歌名 - 歌手」。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
                Button(busy ? "导入中…" : "一键导入") {
                    busy = true
                    Task {
                        do {
                            let playlist = try await SearchService.importPlaylist(text)
                            library.addPlaylist(name: playlist.name, songs: playlist.songs)
                            let dropped = playlist.importDropped ?? 0
                            imported = dropped > 0
                                ? "已导入「\(playlist.name)」\(playlist.songs.count) 首，有 \(dropped) 首没读进来。"
                                : "已导入「\(playlist.name)」\(playlist.songs.count) 首。"
                        } catch { message = error.localizedDescription }
                        busy = false
                    }
                }.disabled(busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .ambientBackground()
            .navigationTitle("导入歌单")
            .toolbar { Button("取消") { dismiss() } }
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") { message = nil }
            } message: { Text(message ?? "") }
            .alert("导入完成", isPresented: Binding(get: { imported != nil }, set: { if !$0 { imported = nil } })) {
                Button("好") { imported = nil; dismiss() }
            } message: { Text(imported ?? "") }
        }
    }
}

// Mini player and player page follow Apple-mode layout values:
// mini 30pt cover / 12pt title / 44pt controls / 2pt progress line;
// player inset 24, controls width min(available-16, 420), metric scale
// clamped 0.95...1.15, scrubber 52, transport 82, volume 32, utility 50,
// gaps 24 / 36 / 4 (all scaled).

private struct MiniControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .opacity(configuration.isPressed ? 0.62 : 1.0)
            .animation(configuration.isPressed
                ? .spring(response: 0.23, dampingFraction: 0.7)
                : .spring(response: 0.22, dampingFraction: 0.7),
                value: configuration.isPressed)
    }
}

private struct MiniProgress: View {
    @ObservedObject var clock: PlaybackClock
    var body: some View {
        // Visible track + fill, inset from the capsule edges: a bare
        // 2pt line flush with the bottom edge was clipped by the
        // rounded accessory surface and read as no progress bar.
        GeometryReader { geo in
            let fraction = clock.duration > 0
                ? min(max(clock.position / clock.duration, 0), 1) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.16))
                Capsule().fill(sodaGradient)
                    .frame(width: max(geo.size.width * fraction, fraction > 0 ? 3 : 0))
            }
        }
        .frame(height: 3)
    }
}

struct MiniPlayer: View {
    @EnvironmentObject var player: Player
    let open: () -> Void
    var inline = false
    var body: some View {
        if let song = player.current {
            content(song)
        }
    }
    @ViewBuilder private func content(_ song: Song) -> some View {
        if #available(iOS 26.0, *) {
            // System accessory owns the glass surface; no own background.
            bar(song, inline: inline)
        } else {
            bar(song, inline: false)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
                .padding(.horizontal, 12)
        }
    }
    private func bar(_ song: Song, inline: Bool) -> some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(alignment: .top, spacing: 8) {
                    CoverImage(cover: song.cover)
                        .frame(width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.name)
                            .font(inline ? .caption2.weight(.semibold)
                                         : .system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(player.isLoading ? "加载中…" : song.artist)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .contentShape(Rectangle())
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(song.name)，\(song.artist)")
            .accessibilityHint("打开正在播放")
            if !inline {
                Button { player.previous() } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(MiniControlButtonStyle())
                .accessibilityLabel("上一首")
            }
            Button { player.toggle() } label: {
                Group {
                    if player.isLoading {
                        ProgressView().progressViewStyle(.circular)
                            .tint(.primary).controlSize(.small)
                    } else if #available(iOS 17.0, *) {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .semibold))
                    }
                }
                .foregroundStyle(.primary)
                .background(Circle().fill(Color.primary.opacity(0.08)))
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(MiniControlButtonStyle())
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            if !inline {
                Button { player.next() } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(MiniControlButtonStyle())
                .accessibilityLabel("下一首")
            }
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .padding(.top, 4).padding(.bottom, 9)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) {
            MiniProgress(clock: player.clock)
                .padding(.horizontal, 14)
                .padding(.bottom, 3)
        }
        .simultaneousGesture(DragGesture(minimumDistance: 8).onEnded { value in
            if value.translation.height < -24 { open() }
        })
    }
}

private struct AppleControlMetrics {
    let scale: CGFloat
    // Width sets the natural size; height caps it on short screens
    // and lets the rhythm breathe a little on tall ones, so the
    // page adapts instead of stretching one fixed layout.
    init(width: CGFloat, height: CGFloat) {
        let widthScale = min(1.15, max(0.90, width / 356))
        let heightScale = min(1.14, max(0.78, height / 740))
        scale = min(widthScale, heightScale)
    }
    var progressHeight: CGFloat { 52 * scale }
    var progressGap: CGFloat { 24 * scale }
    var transportHeight: CGFloat { 82 * scale }
    var transportGap: CGFloat { 36 * scale }
    var volumeHeight: CGFloat { 32 * scale }
    var utilityGap: CGFloat { 4 * scale }
    var utilityHeight: CGFloat { 50 * scale }
    var trackHeight: CGFloat { 7 * scale }
    var totalHeight: CGFloat { 280 * scale }
    var controlsHeight: CGFloat {
        progressHeight + progressGap + transportHeight + transportGap
            + volumeHeight + utilityGap + utilityHeight
    }
}

// System volume, one source of truth: the value shown is always
// AVAudioSession.outputVolume, observed live so hardware buttons
// and Control Center move the bar too. Dragging writes back
// through a real MPVolumeView slider (the only public route to
// the device volume). The bare MPVolumeView alone could sit at
// zero on entry: created before the session was active, its
// internal slider never refreshed until first touched.
@MainActor
final class SystemVolume: ObservableObject {
    static let shared = SystemVolume()
    @Published private(set) var value: Float
    private var observation: NSKeyValueObservation?

    init() {
        let session = AVAudioSession.sharedInstance()
        value = session.outputVolume
        observation = session.observe(\.outputVolume, options: [.initial, .new]) { [weak self] session, _ in
            let level = session.outputVolume
            Task { @MainActor in self?.value = level }
        }
    }

    func refresh() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        value = AVAudioSession.sharedInstance().outputVolume
    }

    func show(_ level: Float) { value = min(max(level, 0), 1) }
}

/// Hidden MPVolumeView kept in the hierarchy purely as the write
/// path to the device volume; the visible bar is drawn by
/// SystemVolumeSlider from the observed system value.
private struct VolumeWriteBridge: UIViewRepresentable {
    final class Writer {
        weak var slider: UISlider?
        func set(_ level: Float) {
            guard let slider else { return }
            slider.setValue(level, animated: false)
            slider.sendActions(for: .valueChanged)
        }
    }
    let writer: Writer
    func makeUIView(context: Context) -> MPVolumeView {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 120, height: 32))
        view.showsRouteButton = false
        view.showsVolumeSlider = true
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        writer.slider = view.subviews.first { $0 is UISlider } as? UISlider
        return view
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        if writer.slider == nil {
            writer.slider = uiView.subviews.first { $0 is UISlider } as? UISlider
        }
    }
}

struct SystemVolumeSlider: View {
    var trackHeight: CGFloat = AppleSliderStyle.trackHeight
    @ObservedObject private var volume = SystemVolume.shared
    @State private var bridge = VolumeWriteBridge.Writer()

    var body: some View {
        AppleSlider(fraction: Double(volume.value), trackHeight: trackHeight) { fraction in
            let level = Float(fraction)
            volume.show(level)
            bridge.set(level)
        } onEnded: { fraction in
            bridge.set(Float(fraction))
            volume.refresh()
        }
        .background {
            VolumeWriteBridge(writer: bridge)
                .frame(width: 120, height: 32)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .onAppear { volume.refresh() }
    }
}

private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = UIColor(sodaColor)
        return picker
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = .white
        uiView.activeTintColor = UIColor(sodaColor)
    }
}

private enum AppleSliderStyle {
    static let trackHeight: CGFloat = 5
    static let trackOpacity: Double = 0.25
    static let draggingThumbDiameter: CGFloat = 13
    static let hoveringThumbDiameter: CGFloat = 11
    static let thumbShadowOpacity: Double = 0.3
    static let thumbShadowRadius: CGFloat = 2
    static let thumbShadowOffset: CGFloat = 1
}

private struct AppleSliderRail: View {
    var fraction: Double
    var fillColor: Color = .white
    var trackColor: Color = .white.opacity(AppleSliderStyle.trackOpacity)
    var trackHeight: CGFloat = AppleSliderStyle.trackHeight
    var thumbDiameter: CGFloat = AppleSliderStyle.draggingThumbDiameter
    var showsThumb = false

    var body: some View {
        GeometryReader { geometry in
            let length = max(0, geometry.size.width)
            let value = fraction.isFinite ? min(max(fraction, 0), 1) : 0
            let filledLength = length * value
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor)
                    .frame(width: length, height: trackHeight)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [fillColor, fillColor.opacity(0.82)],
                            startPoint: .leading, endPoint: .trailing)
                    )
                    .frame(width: filledLength, height: trackHeight)
                    .opacity(value > 0 ? 1 : 0)
                Circle()
                    .fill(.white)
                    .frame(width: thumbDiameter, height: thumbDiameter)
                    .overlay(Circle().strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0.06), .primary.opacity(0.05)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.5))
                    .animation(.spring(response: 0.24, dampingFraction: 0.72), value: thumbDiameter)
                    .shadow(color: .black.opacity(AppleSliderStyle.thumbShadowOpacity),
                            radius: AppleSliderStyle.thumbShadowRadius,
                            y: AppleSliderStyle.thumbShadowOffset)
                    .offset(x: filledLength - thumbDiameter / 2)
                    .opacity(showsThumb ? 1 : 0)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .accessibilityHidden(true)
    }
}

private struct AppleSlider: View {
    var fraction: Double
    var fillColor: Color = .white
    var trackColor: Color = .white.opacity(AppleSliderStyle.trackOpacity)
    var trackHeight: CGFloat = AppleSliderStyle.trackHeight
    var alwaysShowThumb = false
    var onChanged: (Double) -> Void
    var onEnded: (Double) -> Void = { _ in }
    var onCancelled: () -> Void = { }

    @State private var isHovering = false
    @State private var isDragging = false
    @State private var acceptedGesture = false
    @GestureState private var gestureIsActive = false

    var body: some View {
        GeometryReader { geometry in
            AppleSliderRail(
                fraction: fraction, fillColor: fillColor, trackColor: trackColor,
                trackHeight: trackHeight,
                thumbDiameter: isDragging ? AppleSliderStyle.draggingThumbDiameter
                    : AppleSliderStyle.hoveringThumbDiameter,
                showsThumb: alwaysShowThumb || isDragging || isHovering
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($gestureIsActive) { _, active, _ in active = true }
                    .onChanged { value in
                        guard acceptedGesture || CGRect(origin: .zero, size: geometry.size)
                            .contains(value.startLocation),
                              let fraction = fraction(at: value.location, size: geometry.size) else { return }
                        acceptedGesture = true
                        isDragging = true
                        onChanged(fraction)
                    }
                    .onEnded { value in
                        if acceptedGesture, let fraction = fraction(at: value.location, size: geometry.size) {
                            onEnded(fraction)
                        }
                        isDragging = false
                        acceptedGesture = false
                    }
            )
        }
        .onHover { isHovering = $0 }
        .onChange(of: gestureIsActive) { active in
            guard !active else { return }
            DispatchQueue.main.async {
                guard !gestureIsActive else { return }
                if acceptedGesture { onCancelled() }
                acceptedGesture = false
                isDragging = false
            }
        }
        .onDisappear {
            if acceptedGesture { onCancelled() }
            acceptedGesture = false
            isDragging = false
        }
    }

    private func fraction(at point: CGPoint, size: CGSize) -> Double? {
        let length = size.width
        let position = point.x
        guard length.isFinite, length > 0, position.isFinite else { return nil }
        return Double(min(max(position / length, 0), 1))
    }
}


// Player page styles, picked in Settings > Appearance. Classic
// is the original page; each other style restyles the whole page
// (backdrop, artwork, title, scrubber, transport, utility row)
// after its reference render.
enum PlayerStyle: String, CaseIterable, Identifiable {
    case classic, fullscreen, poster, turntable, glass, vinyl
    var id: String { rawValue }
    var name: String {
        switch self {
        case .classic: return "经典"
        case .fullscreen: return "全屏封面"
        case .poster: return "海报"
        case .turntable: return "唱机俯视"
        case .glass: return "毛玻璃卡片"
        case .vinyl: return "黑胶唱片"
        }
    }
}

// Spinning record wrapper. The angle state lives here, not in
// PlayerView: updating it 20 times a second used to re-render
// the whole player page, which broke the top-bar menu in the
// vinyl and turntable styles (items would not respond).
struct DiscSpin<Content: View>: View {
    let spinning: Bool
    @ViewBuilder var content: () -> Content
    @State private var angle: Double = 0

    var body: some View {
        content()
            .rotationEffect(.degrees(angle))
            .task(id: spinning) {
                guard spinning else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(50)) }
                    catch { return }
                    angle += 2.25
                }
            }
    }
}

struct PlayerView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    // Apple-mode structure: one page, three panels
    // (lyrics / queue / comments) behind the controls. The artwork
    // state and the lyrics state share the same controls tree; queue
    // and comments replace the artwork area in-page (no sheets) and
    // leave only the utility bar at the bottom. No top chrome: the
    // page dismisses by swiping down, like the reference.
    private enum Panel { case lyrics, queue, comments }
    @State private var panel: Panel = .lyrics
    @State private var showLyrics = false
    @State private var controlsCollapsed = false
    @State private var controlsGeneration = 0
    @State private var scrubbing: Double?
    // While the progress bar is being dragged (and briefly after it
    // ends, whichever gesture reports first), the page-level swipe
    // that closes the player must not fire: a rightward scrub is
    // not a request to leave the page.
    @State private var scrubGestureActive = false
    @State private var scrubGestureEndedAt: Date?
    @State private var bounceScale: CGFloat = 1
    @State private var breathScale: CGFloat = 1
    @State private var artistHit: ArtistHit?
    @State private var showCarMode = false
    @State private var showPoster = false
    @State private var showRingtone = false
    @State private var editingQueue = false
    @State private var resolvingArtist = false
    @State private var artistMessage: String?
    @State private var comments: [SongComment] = []
    @State private var commentsLoading = false
    @State private var backdropPrimary: Color = .black
    @State private var backdropSecondary: Color = .black
    @State private var backdropDrift = false
    @AppStorage("soda.playerStyle") private var playerStyleRaw = PlayerStyle.classic.rawValue
    @ObservedObject private var systemVolume = SystemVolume.shared
    @State private var knobWriter = VolumeWriteBridge.Writer()
    @State private var knobStartLevel: Float?
    @Environment(\.scenePhase) private var scenePhase
    private var playerStyle: PlayerStyle { PlayerStyle(rawValue: playerStyleRaw) ?? .classic }

    private var glassRim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0.06), .primary.opacity(0.05)],
                       startPoint: .top, endPoint: .bottom)
    }
    private var onDarkGlassFill: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.07)],
                       startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        GeometryReader { geo in
            let metrics = AppleControlMetrics(
                width: max(0, min(max(0, min(geo.size.width - 48, 960)) - 16, 420)),
                height: geo.size.height)
            ZStack {
                backdrop(size: CGSize(
                    width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
                    height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom),
                    styled: playerStyle != .classic)
                    .offset(x: (geo.safeAreaInsets.trailing - geo.safeAreaInsets.leading) / 2,
                            y: (geo.safeAreaInsets.bottom - geo.safeAreaInsets.top) / 2)
                if let song = player.current {
                    page(song, size: geo.size, metrics: metrics)
                } else {
                    EmptyState(title: "还没播放", icon: "music.note")
                        .foregroundStyle(.white)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            // The close swipe covers the page but never starts in
            // the bottom controls: dragging the progress bar (or the
            // volume slider) rightward used to close the player.
            .simultaneousGesture(dismissDrag(
                pageHeight: geo.size.height,
                excludedBottomHeight: (panel == .lyrics
                    ? metrics.controlsHeight : metrics.utilityHeight) + 32,
                // Down-swipe closes only from the cover state; in
                // lyrics/queue/comments a downward drag is scroll.
                allowDown: panel == .lyrics && !showLyrics))
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $showCarMode) {
            CarModeView().environmentObject(player).environmentObject(library)
        }
        .sheet(isPresented: $showPoster) {
            LyricPosterView().environmentObject(player)
        }
        .sheet(isPresented: $showRingtone) {
            RingtoneView().environmentObject(player).environmentObject(library)
        }
        .sheet(item: $artistHit) { artist in
            NavigationStack {
                ArtistView(artist: artist)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { artistHit = nil }
                        }
                    }
            }
            .environmentObject(player)
            .environmentObject(library)
            .tint(sodaColor)
        }
        // Playback failures surface on the player page itself;
        // the root alert sits under this full-screen cover.
        .alert("播放失败", isPresented: Binding(get: { player.error != nil },
                                              set: { if !$0 { player.error = nil } })) {
            Button("一键换线") { player.switchSource() }
            Button("好", role: .cancel) { player.error = nil }
        } message: { Text(player.error ?? "") }
        .alert("提示", isPresented: Binding(get: { artistMessage != nil },
                                           set: { if !$0 { artistMessage = nil } })) {
            Button("好") { artistMessage = nil }
        } message: { Text(artistMessage ?? "") }
        .onChange(of: player.current?.id) { _ in
            scrubbing = nil
            registerControlsActivity()
        }
        .onChange(of: player.isPlaying) { _ in registerControlsActivity() }
        .onChange(of: panel) { _ in registerControlsActivity() }
        .task(id: controlsGeneration) {
            guard showLyrics, panel == .lyrics, player.isPlaying, !controlsCollapsed else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard !Task.isCancelled, showLyrics, panel == .lyrics, player.isPlaying else { return }
            withAnimation(smoothAnim(0.34)) {
                controlsCollapsed = true
            }
        }
    }

    private func smoothAnim(_ duration: Double) -> Animation? {
        guard !reduceMotion else { return nil }
        if #available(iOS 17, *) { return .smooth(duration: duration) }
        return .spring(response: duration, dampingFraction: 1)
    }

    private func registerControlsActivity() {
        if controlsCollapsed {
            withAnimation(smoothAnim(0.34)) {
                controlsCollapsed = false
            }
        }
        controlsGeneration += 1
    }

    /// Tapping blank lyric space toggles the floating controls.
    private func toggleControlsFromLyrics() {
        if controlsCollapsed {
            registerControlsActivity()
        } else {
            withAnimation(smoothAnim(0.24)) {
                controlsCollapsed = true
            }
        }
    }

    // Backdrop: the cover itself blown up 1.24x, blurred hard
    // (radius 80) at full saturation, under a black gradient that is
    // light at the top (0.30), lightest mid-page (0.12) and deep at
    // the bottom (0.82). Crossfades on track change.
    private func backdrop(size: CGSize, styled: Bool) -> some View {
        ZStack {
            if styled {
                styledBackdrop(size: size)
            } else {
            Color.black
            if let song = player.current, song.cover != nil {
                CoverImage(cover: song.cover)
                    .frame(width: size.width / 4, height: size.height / 4)
                    .clipped()
                    .blur(radius: 20)
                    .saturation(1.0)
                    .scaleEffect(4 * 1.24)
                    .frame(width: size.width, height: size.height)
                    .id(song.id)
                    .transition(.opacity)
            } else {
                LinearGradient(colors: [backdropPrimary, backdropSecondary],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .transition(.opacity)
            }
            backdropFlowLight(size: size)
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.30), location: 0),
                    .init(color: .black.opacity(0.12), location: 0.5),
                    .init(color: .black.opacity(0.82), location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3),
                   value: player.current?.id)
        .accessibilityHidden(true)
    }

    private var backdropShouldDrift: Bool {
        !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
            && scenePhase == .active
    }

    private func backdropFlowLight(size: CGSize) -> some View {
        ZStack {
            Ellipse()
                .fill(RadialGradient(colors: [backdropPrimary, backdropPrimary.opacity(0)],
                                     center: .center, startRadius: 0,
                                     endRadius: size.width * 0.45))
                .frame(width: size.width * 0.9, height: size.height * 0.6)
                .offset(x: -size.width * 0.18 + (backdropDrift ? 24 : -24),
                        y: -size.height * 0.22 + (backdropDrift ? -16 : 16))
            Ellipse()
                .fill(RadialGradient(colors: [backdropSecondary, backdropSecondary.opacity(0)],
                                     center: .center, startRadius: 0,
                                     endRadius: size.width * 0.42))
                .frame(width: size.width * 0.85, height: size.height * 0.55)
                .offset(x: size.width * 0.22 + (backdropDrift ? -24 : 24),
                        y: size.height * 0.2 + (backdropDrift ? 16 : -16))
            Ellipse()
                .fill(RadialGradient(colors: [.white, .white.opacity(0)],
                                     center: .center, startRadius: 0,
                                     endRadius: size.width * 0.28))
                .frame(width: size.width * 0.55, height: size.height * 0.38)
                .offset(x: size.width * 0.05 + (backdropDrift ? 18 : -18),
                        y: -size.height * 0.05 + (backdropDrift ? -12 : 12))
        }
        .frame(width: size.width, height: size.height)
        .opacity(0.36)
        .clipped()
        .onAppear { backdropDrift = backdropShouldDrift }
        .onChange(of: scenePhase) { _ in backdropDrift = backdropShouldDrift }
        .onChange(of: reduceMotion) { _ in backdropDrift = backdropShouldDrift }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6),
                   value: backdropDrift)
        .task(id: player.current?.id) { await loadBackdropColors() }
    }

    private func loadBackdropColors() async {
        guard let song = player.current,
              let image = await CoverCache.shared.image(for: song.cover),
              let cg = image.cgImage else { return }
        let colors = await Task.detached(priority: .utility) {
            AmbientTheme.averageColors(cg)
        }.value
        guard player.current?.id == song.id, let colors else { return }
        backdropPrimary = colors.0
        backdropSecondary = colors.1
    }

    @ViewBuilder
    private func page(_ song: Song, size: CGSize, metrics: AppleControlMetrics) -> some View {
        let inset = min(24, max(16, size.width * 0.06))
        let width = max(0, min(size.width - inset * 2, 960))
        let controlsWidth = max(0, min(width - 16, 420))
        // Vertical rhythm follows the actual height: compact on
        // short screens, a little more air on tall ones, and the
        // utility row never hugs the bottom edge.
        let topPadding = min(34, max(10, size.height * 0.038))
        let bottomPadding = min(20, max(8, size.height * 0.02))
        let titleTop = min(22, max(8, size.height * 0.024))
        let titleBottom = min(14, max(4, size.height * 0.014))
        let titleBlockHeight = 56 + titleTop + titleBottom
        let availableHeight = size.height - topPadding - bottomPadding
        let coverSize = max(0, min(width,
            availableHeight - metrics.controlsHeight - titleBlockHeight))
        let showsArtwork = panel == .lyrics && !showLyrics
        let showsFullControls = panel == .lyrics
        if size.width > size.height {
            landscapePage(song, size: size, metrics: metrics)
        } else if playerStyle != .classic {
            if showsArtwork {
                styledPage(song, size: size, metrics: metrics)
            } else {
                styledPanelPage(song, size: size, metrics: metrics)
            }
        } else {
        ZStack(alignment: .bottom) {
            // Header + panel layer (lyrics / queue / comments). The
            // header slides away in the artwork state.
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    artworkPlaceholder(side: 72, expanded: false)
                    titleRow(song).frame(maxWidth: .infinity)
                }
                .frame(width: controlsWidth)
                .frame(minHeight: 72)
                .fixedSize(horizontal: false, vertical: true)
                .offset(y: showsArtwork && !reduceMotion ? 40 : 0)
                .opacity(showsArtwork ? 0 : 1)
                .animation(reduceMotion ? nil : (showsArtwork ? smoothAnim(0.24) : smoothAnim(0.40)?.delay(0.08)), value: showsArtwork)
                .gesture(dismissDrag())

                panelContent(song, metrics: metrics)
                    .frame(width: controlsWidth)
                    .frame(maxHeight: .infinity)
                    .padding(.bottom, showsFullControls ? 0 : metrics.utilityHeight)
                    .scaleEffect(!showsArtwork || reduceMotion ? 1 : 0.90)
                    .animation(reduceMotion ? nil : .interpolatingSpring(mass: 1, stiffness: 350, damping: 40, initialVelocity: 0), value: showsArtwork)
                    .opacity(showsArtwork ? 0 : 1)
                    .animation(reduceMotion ? nil : .timingCurve(0.42, 0, 0.58, 1, duration: 0.18), value: showsArtwork)
            }
            .frame(width: controlsWidth)
            .allowsHitTesting(!showsArtwork)
            .accessibilityHidden(showsArtwork)

            // Artwork layer: cover fills the space above the title
            // row; the controls' height is reserved underneath.
            VStack(spacing: 0) {
                artworkPlaceholder(side: coverSize, expanded: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                titleRow(song)
                    .frame(width: controlsWidth, alignment: .leading)
                    .frame(minHeight: 56)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, titleTop)
                    .padding(.bottom, titleBottom)
                Color.clear.frame(height: metrics.controlsHeight)
                    .accessibilityHidden(true)
            }
            .frame(width: width)
            .offset(y: showsArtwork || reduceMotion ? 0 : -300)
            .opacity(showsArtwork ? 1 : 0)
            .allowsHitTesting(showsArtwork)
            .accessibilityHidden(!showsArtwork)
            .animation(smoothAnim(showsArtwork ? 0.22 : 0.24)?.delay(showsArtwork ? 0.07 : 0),
                value: showsArtwork)

            sharedArtwork(song, width: width, controlsWidth: controlsWidth,
                          coverSize: coverSize, availableHeight: availableHeight,
                          titleBlockHeight: titleBlockHeight,
                          metrics: metrics, expanded: showsArtwork)

            // One controls tree for both presentations. Queue and
            // comments keep only the utility bar.
            Group {
                if showsFullControls {
                    controls(width: controlsWidth, metrics: metrics)
                } else {
                    utilityBar
                        .frame(width: controlsWidth, height: metrics.utilityHeight)
                }
            }
            .allowsHitTesting(!showsFullControls || !controlsCollapsed)
            .accessibilityHidden(showsFullControls && controlsCollapsed)
        }
        .frame(width: width)
        .padding(.top, topPadding)
        .padding(.bottom, bottomPadding)
        // Cap the page at the safe-area size the GeometryReader
        // reported. The backdrop ignores the safe area and
        // expands the surrounding stack to the full screen; without
        // this cap the page stretches with it, the utility row ends
        // up 8pt from the screen edge instead of 8pt above the home
        // indicator, and the cover floats far above the title.
        .frame(width: size.width, height: size.height)
        .foregroundStyle(.white)
        }
    }


    // Landscape player: artwork on the left, title and controls
    // on the right, the same two-column shape as the reference
    // landscape page. Every style uses it: the styled pages are
    // portrait compositions and clipped sideways, and a listener
    // who turns the phone must keep cover, title, scrubber,
    // transport, lyrics, queue and comments all reachable.
    private func landscapePage(_ song: Song, size: CGSize,
                               metrics: AppleControlMetrics) -> some View {
        let side = max(120, min(size.height - 64, size.width * 0.40))
        let rightWidth = max(260, size.width - side - 72)
        let showsArtwork = panel == .lyrics && !showLyrics
        return HStack(spacing: 24) {
            VStack(spacing: 12) {
                artwork(song, side: side, expanded: true)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                            if panel == .lyrics {
                                showLyrics.toggle()
                            } else {
                                panel = .lyrics
                                showLyrics = false
                            }
                        }
                        registerControlsActivity()
                    }
                    .accessibilityLabel(showsArtwork ? "显示歌词" : "显示封面")
                qualityPill(border: .white.opacity(0.28), text: .white.opacity(0.92))
            }
            .frame(width: side)
            VStack(spacing: 8) {
                titleRow(song)
                if showsArtwork {
                    Spacer(minLength: 0)
                    controls(width: rightWidth, metrics: metrics)
                } else {
                    panelContent(song, metrics: metrics)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if panel == .lyrics {
                        scrubber(metrics: metrics)
                        transport(width: rightWidth, height: metrics.transportHeight)
                    }
                    utilityBar.frame(height: metrics.utilityHeight)
                }
            }
            .frame(width: rightWidth)
        }
        .padding(.horizontal, 24)
        .frame(width: size.width, height: size.height)
        .foregroundStyle(.white)
    }

    private func dismissDrag(pageHeight: CGFloat = 0,
                             excludedBottomHeight: CGFloat = 0,
                             allowDown: Bool = true) -> some Gesture {
        DragGesture(minimumDistance: 24).onEnded { value in
            // A drag that started on the progress bar is a scrub,
            // however far right it travelled. The end timestamp
            // covers the case where the scrubber reports its end
            // before this gesture does.
            if scrubGestureActive { return }
            if let endedAt = scrubGestureEndedAt,
               Date().timeIntervalSince(endedAt) < 0.6 { return }
            if excludedBottomHeight > 0, pageHeight > 0,
               value.startLocation.y >= pageHeight - excludedBottomHeight {
                return
            }
            let w = value.translation.width, h = value.translation.height
            // Swipe down or swipe right (rightward-dominant) closes
            // the player page; vertical lyric scrolling keeps its
            // own gesture via simultaneous use, and the scrubber is
            // excluded above.
            if (allowDown && h > 90 && h > abs(w)) || (w > 80 && w > abs(h) * 1.5) { dismiss() }
        }
    }

    private func noteScrubGesture(active: Bool) {
        if active {
            scrubGestureActive = true
            scrubGestureEndedAt = nil
        } else {
            scrubGestureActive = false
            scrubGestureEndedAt = Date()
        }
    }

    @ViewBuilder
    private func panelContent(_ song: Song, metrics: AppleControlMetrics) -> some View {
        switch panel {
        case .lyrics:
            if player.lyrics.isInstrumental {
                VStack(spacing: 12) {
                    Image(systemName: "music.quarternote.3")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 56, height: 56)
                        .background(onDarkGlassFill, in: Circle())
                        .overlay(Circle().strokeBorder(glassRim, lineWidth: 0.5))
                    Text("纯音乐，请欣赏")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !player.lyrics.isEmpty {
                LyricsView(bottomOverlayHeight: controlsCollapsed ? 0 : metrics.controlsHeight,
                           onTapBlank: { toggleControlsFromLyrics() },
                           onSeek: { registerControlsActivity() },
                           onControlsVisibility: { visible in
                               if visible {
                                   registerControlsActivity()
                               } else if !controlsCollapsed {
                                   withAnimation(smoothAnim(0.24)) {
                                       controlsCollapsed = true
                                   }
                               }
                           })
                    .id(song.id)
            } else if player.lyricsLoading {
                ProgressView().controlSize(.small).tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("暂无歌词")
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .queue:
            queuePanel(accent: sodaColor)
        case .comments:
            commentsPanel(song)
        }
    }

    private func queuePanel(accent: Color) -> some View {
        // Header stays fixed; only the rows scroll. The editing
        // List must not nest inside a ScrollView: nested scrolling
        // broke row dragging and deletion gestures.
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                queueModeButton(icon: "arrow.right", label: "顺序播放",
                                active: !player.shuffle && !player.repeatOne) {
                    player.shuffle = false; player.repeatOne = false
                }
                queueModeButton(icon: "shuffle", label: "随机播放",
                                active: player.shuffle) {
                    player.shuffle.toggle()
                }
                queueModeButton(icon: "repeat.1", label: "单曲循环",
                                active: player.repeatOne) {
                    player.repeatOne.toggle()
                }
                Spacer()
            }
            HStack(spacing: 8) {
                Toggle("AutoMix", isOn: $player.autoMix)
                    .toggleStyle(.switch)
                    .tint(accent)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                Spacer()
            }
            HStack {
                Text("继续播放")
                    .font(.title3.bold()).tracking(-0.4)
                    .foregroundStyle(.white)
                Spacer()
                Button(editingQueue ? "完成" : "编辑队列") { editingQueue.toggle() }
                    .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
            }
            if editingQueue {
                List {
                    ForEach(player.queue) { song in queueRow(song, accent: accent) }
                        .onMove { player.moveQueue(from: $0, to: $1) }
                        .onDelete { player.removeFromQueue(at: $0) }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.editMode, .constant(.active))
                .frame(maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(player.queue) { song in
                            queueRow(song, accent: accent)
                        }
                    }
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private func queueModeButton(icon: String, label: String, active: Bool,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(active ? Color.black.opacity(0.85) : .white.opacity(0.8))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(active ? AnyShapeStyle(Color.white.opacity(0.85))
                                   : AnyShapeStyle(onDarkGlassFill),
                            in: Capsule())
                .overlay(Capsule().strokeBorder(glassRim, lineWidth: 0.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(active ? "已开启" : "")
    }

    private func queueRow(_ song: Song, accent: Color) -> some View {
        let isCurrent = player.current?.id == song.id
        return Button {
            registerControlsActivity()
            player.play(song, in: player.queue)
        } label: {
            HStack(spacing: 12) {
                CoverImage(cover: song.cover)
                    .frame(width: 48, height: 48).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(isCurrent ? accent : .white)
                        .lineLimit(1)
                    Text(song.artist)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                Spacer()
                if isCurrent {
                    Image(systemName: "waveform")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                }
                Text(song.durationText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.45))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background {
                if isCurrent {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(
                            colors: [accent.opacity(0.16), accent.opacity(0.05)],
                            startPoint: .leading, endPoint: .trailing))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func commentsPanel(_ song: Song) -> some View {
        Group {
            if commentsLoading {
                ProgressView().tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if comments.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 56, height: 56)
                        .background(onDarkGlassFill, in: Circle())
                        .overlay(Circle().strokeBorder(glassRim, lineWidth: 0.5))
                    Text("暂无评论")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.45))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(comments) { comment in
                            HStack(alignment: .top, spacing: 10) {
                                CoverImage(cover: comment.avatar)
                                    .frame(width: 36, height: 36).clipped()
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(comment.nickname)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Spacer()
                                        Label("\(comment.liked)", systemImage: "hand.thumbsup")
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.6))
                                    }
                                    Text(comment.content)
                                        .font(.body)
                                        .foregroundStyle(.white.opacity(0.9))
                                    Text(comment.timeText)
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                            }
                        }
                    }
                    .padding(.bottom, 16)
                }
            }
        }
        .task(id: song.id) {
            guard panel == .comments else { return }
            commentsLoading = true
            comments = []
            let loaded = await SearchService.comments(for: song)
            if !Task.isCancelled {
                comments = loaded
                commentsLoading = false
            }
        }
    }

    private func artworkPlaceholder(side: CGFloat, expanded: Bool) -> some View {
        Color.clear
            .frame(width: side, height: side)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onTapGesture {
                registerControlsActivity()
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                    if expanded {
                        showLyrics = true
                    } else {
                        panel = .lyrics
                        showLyrics = false
                    }
                }
            }
            .gesture(dismissDrag())
            .accessibilityLabel(expanded ? "显示歌词" : "显示大封面")
    }

    // One artwork overlay travels between the large page frame and
    // the 72pt header frame; page details animate underneath it.
    private func sharedArtwork(_ song: Song, width: CGFloat, controlsWidth: CGFloat,
                               coverSize: CGFloat, availableHeight: CGFloat,
                               titleBlockHeight: CGFloat,
                               metrics: AppleControlMetrics, expanded: Bool) -> some View {
        let areaHeight = max(0, availableHeight - metrics.controlsHeight - titleBlockHeight)
        // Extra height goes a little more above the cover than
        // below it, keeping cover and title grouped on tall screens.
        let largeFrame = CGRect(x: (width - coverSize) / 2,
                                y: max(0, (areaHeight - coverSize) * 0.58),
                                width: coverSize, height: coverSize)
        let frame = expanded ? largeFrame
            : CGRect(x: (width - controlsWidth) / 2, y: 0, width: 72, height: 72)
        let pausedInset = expanded && !player.isPlaying ? frame.width * (1 - 0.74) / 2 : 0
        let displayed = frame.insetBy(dx: pausedInset, dy: pausedInset)
        return artwork(song, side: displayed.width, expanded: expanded)
            .position(x: displayed.midX, y: displayed.midY)
            .animation(smoothAnim(0.30), value: expanded)
            .animation(smoothAnim(0.48), value: player.isPlaying)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // Artwork card: square, radius 12, placeholder white 0.06 +
    // music.note 48pt, shadow by play state (playing 0.34/26/15,
    // paused 0.18/14/8), paused shrink to 0.74, bounce on play.
    private func artwork(_ song: Song, side: CGFloat, expanded: Bool) -> some View {
        let displayed = side
        return ZStack {
            Rectangle().fill(.white.opacity(0.06))
                .overlay {
                    if song.cover == nil {
                        Image(systemName: "music.note")
                            .font(.system(size: 48, weight: .light))
                            .foregroundStyle(.white.opacity(0.32))
                    }
                }
            if song.cover != nil {
                CoverImage(cover: song.cover, large: true)
                    .id(song.id)
                    .transition(.opacity)
                    // Dynamic cover on the player page: a slow push
                    // inside the frame while playing (the same
                    // motion as the lock-screen loop), still when
                    // paused, off, or Reduce Motion is on.
                    .scaleEffect(expanded && player.dynamicCover && !reduceMotion ? breathScale : 1)
            }
        }
        .frame(width: displayed, height: displayed)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(glassRim, lineWidth: 0.5))
        .background {
            if expanded {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(backdropPrimary.opacity(player.isPlaying ? 0.45 : 0.25))
                    .frame(width: displayed, height: displayed)
                    .scaleEffect(0.92)
                    .offset(y: 18)
                    .blur(radius: 36)
            }
        }
        .shadow(color: .black.opacity(expanded ? (player.isPlaying ? 0.34 : 0.18) : 0),
                radius: expanded ? (player.isPlaying ? 26 : 14) : 0,
                y: expanded ? (player.isPlaying ? 15 : 8) : 0)
        .scaleEffect(expanded ? bounceScale : 1)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: song.id)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: player.isPlaying)
        .task(id: expanded && player.isPlaying && !reduceMotion) { await bounce() }
        .task(id: expanded && player.isPlaying && player.dynamicCover && !reduceMotion) {
            await breathe()
        }
    }

    private func breathe() async {
        breathScale = 1
        guard player.isPlaying, player.dynamicCover, !reduceMotion else { return }
        await Task.yield()
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 6).repeatForever(autoreverses: true)) {
            breathScale = 1.08
        }
    }

    private func bounce() async {
        bounceScale = 1
        guard player.isPlaying, !reduceMotion else { return }
        await Task.yield()
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.17)) { bounceScale = 1.055 }
        do { try await Task.sleep(for: .milliseconds(170)) } catch { return }
        guard !Task.isCancelled else { return }
        if #available(iOS 17, *) {
            withAnimation(.spring(duration: 0.42, bounce: 0.24)) { bounceScale = 1 }
        } else {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.76)) { bounceScale = 1 }
        }
    }


    // MARK: - Player styles (whole page, after the reference renders)

    private var cream: Color { Color(red: 0.96, green: 0.92, blue: 0.85) }
    private var amber: Color { Color(red: 0.98, green: 0.62, blue: 0.25) }
    private var gold: Color { Color(red: 0.85, green: 0.68, blue: 0.42) }

    private func styledBackdrop(size: CGSize) -> some View {
        Group {
            switch playerStyle {
            case .vinyl:
                ZStack {
                    Color(red: 0.035, green: 0.030, blue: 0.028)
                    RadialGradient(colors: [amber.opacity(0.16), .clear],
                                   center: UnitPoint(x: 0.18, y: 0.10),
                                   startRadius: 0, endRadius: size.width * 0.85)
                    RadialGradient(colors: [backdropPrimary.opacity(0.20), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.38),
                                   startRadius: 0, endRadius: size.width * 0.75)
                    RadialGradient(colors: [.clear, .black.opacity(0.55)],
                                   center: .center,
                                   startRadius: size.width * 0.42,
                                   endRadius: size.height * 0.72)
                }
            case .poster:
                ZStack {
                    Color(red: 0.02, green: 0.02, blue: 0.02)
                    RadialGradient(colors: [Color(red: 0.45, green: 0.36, blue: 0.26).opacity(0.16), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.34),
                                   startRadius: 0, endRadius: size.width * 0.8)
                }
            case .turntable:
                woodBackground(size: size)
            case .glass:
                bokehBackdrop(size: size)
            case .fullscreen:
                ZStack {
                    Color.black
                    if let song = player.current, song.cover != nil {
                        CoverImage(cover: song.cover, large: true)
                            .frame(width: size.width, height: size.height)
                            .clipped()
                            .id(song.id)
                            .transition(.opacity)
                    }
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.38), location: 0),
                            .init(color: .black.opacity(0.04), location: 0.32),
                            .init(color: .black.opacity(0.10), location: 0.62),
                            .init(color: .black.opacity(0.62), location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom)
                }
            case .classic:
                Color.black
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3),
                   value: player.current?.id)
        .accessibilityHidden(true)
    }

    // Walnut plinth: horizontal grain drawn once per size, warm
    // browns with darker streaks and a soft top light.
    private func woodBackground(size: CGSize) -> some View {
        Canvas { context, canvasSize in
            let rect = CGRect(origin: .zero, size: canvasSize)
            context.fill(Path(rect), with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.47, green: 0.29, blue: 0.17),
                    Color(red: 0.39, green: 0.23, blue: 0.13),
                    Color(red: 0.31, green: 0.18, blue: 0.10),
                ]),
                startPoint: .zero,
                endPoint: CGPoint(x: canvasSize.width * 0.3, y: canvasSize.height)))
            func rnd(_ i: Int) -> Double {
                let v = sin(Double(i) * 127.1 + 311.7) * 43758.5453
                return v - floor(v)
            }
            for i in 0..<120 {
                let baseY = canvasSize.height * CGFloat(i) / 120
                    + CGFloat(rnd(i)) * 6 - 3
                let phase = rnd(i + 500) * 6.28
                let amp = 1.5 + rnd(i + 900) * 3.5
                var path = Path()
                path.move(to: CGPoint(x: -12, y: baseY))
                var x: CGFloat = -12
                while x < canvasSize.width + 12 {
                    x += 26
                    let y = baseY + CGFloat(sin(Double(x) * 0.012 + phase)) * amp
                        + CGFloat(sin(Double(x) * 0.003 + phase * 2)) * amp * 1.6
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                let dark = i % 3 != 0
                context.stroke(path, with: .color(
                    dark ? Color(red: 0.16, green: 0.08, blue: 0.04)
                        .opacity(0.10 + rnd(i + 77) * 0.16)
                        : Color(red: 0.62, green: 0.42, blue: 0.26)
                        .opacity(0.06 + rnd(i + 31) * 0.08)),
                    lineWidth: i % 9 == 0 ? 2.0 : 0.9)
            }
            // A few grain knots.
            for i in 0..<5 {
                let cx = canvasSize.width * CGFloat(0.15 + rnd(i + 41) * 0.7)
                let cy = canvasSize.height * CGFloat(0.12 + rnd(i + 63) * 0.76)
                for ring in 0..<4 {
                    let w = CGFloat(26 + ring * 18)
                    let h = w * 0.36
                    context.stroke(
                        Path(ellipseIn: CGRect(x: cx - w / 2, y: cy - h / 2,
                                               width: w, height: h)),
                        with: .color(Color(red: 0.15, green: 0.08, blue: 0.04)
                            .opacity(0.16 - Double(ring) * 0.03)),
                        lineWidth: 1.1)
                }
            }
            context.fill(Path(rect), with: .linearGradient(
                Gradient(colors: [.white.opacity(0.10), .clear, .black.opacity(0.28)]),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: canvasSize.height)))
        }
    }

    // Frosted cover with warm bokeh orbs, like the glass render.
    private func bokehBackdrop(size: CGSize) -> some View {
        let orbs: [(CGFloat, CGFloat, CGFloat, Double)] = [
            (0.12, 0.16, 0.34, 0.20), (0.86, 0.10, 0.26, 0.16),
            (0.78, 0.42, 0.40, 0.22), (0.08, 0.55, 0.30, 0.18),
            (0.30, 0.78, 0.44, 0.24), (0.92, 0.82, 0.32, 0.18),
            (0.55, 0.24, 0.22, 0.14), (0.18, 0.92, 0.28, 0.16),
        ]
        return ZStack {
            Color(red: 0.10, green: 0.11, blue: 0.13)
            if let song = player.current, song.cover != nil {
                CoverImage(cover: song.cover)
                    .frame(width: size.width / 4, height: size.height / 4)
                    .clipped()
                    .blur(radius: 18)
                    .saturation(1.05)
                    .scaleEffect(4 * 1.3)
                    .frame(width: size.width, height: size.height)
                    .id(song.id)
                    .transition(.opacity)
            }
            ForEach(Array(orbs.enumerated()), id: \.offset) { _, orb in
                Circle()
                    .fill(RadialGradient(
                        colors: [Color(red: 1.0, green: 0.82, blue: 0.62)
                            .opacity(orb.3), .clear],
                        center: .center, startRadius: 0,
                        endRadius: size.width * orb.2 / 2))
                    .frame(width: size.width * orb.2, height: size.width * orb.2)
                    .position(x: size.width * orb.0, y: size.height * orb.1)
                    .blur(radius: 18)
            }
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.30), location: 0),
                    .init(color: .clear, location: 0.30),
                    .init(color: .black.opacity(0.18), location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
        }
    }

    private func styledPage(_ song: Song, size: CGSize,
                            metrics: AppleControlMetrics) -> some View {
        Group {
            switch playerStyle {
            case .vinyl: vinylPage(song, size: size, metrics: metrics)
            case .fullscreen: fullscreenPage(song, size: size, metrics: metrics)
            case .poster: posterPage(song, size: size, metrics: metrics)
            case .turntable: turntablePage(song, size: size, metrics: metrics)
            case .glass: glassPage(song, size: size, metrics: metrics)
            case .classic: EmptyView()
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .foregroundStyle(.white)
        .onAppear { SystemVolume.shared.refresh() }
    }

    // MARK: - Styled lyrics / queue / comments pages
    //
    // The five styles keep their own page in every state: opening
    // lyrics or the queue no longer falls back to the classic
    // layout. Same backdrop, ink, accent and transport as the
    // artwork page of the chosen style.

    private var styledInk: Color {
        switch playerStyle {
        case .vinyl, .poster, .turntable: return cream
        default: return .white
        }
    }

    private var styledAccent: Color {
        switch playerStyle {
        case .vinyl: return amber
        case .turntable: return gold
        case .poster: return cream
        default: return .white
        }
    }

    private var styledPlayGlyph: Color {
        switch playerStyle {
        case .vinyl: return Color(red: 0.10, green: 0.08, blue: 0.06)
        case .turntable: return Color(red: 0.16, green: 0.10, blue: 0.05)
        default: return .black
        }
    }

    private var styledSerif: Bool {
        switch playerStyle {
        case .glass, .classic: return false
        default: return true
        }
    }

    private var styledPanelTitle: String {
        switch panel {
        case .lyrics: return "歌词"
        case .queue: return "播放列表"
        case .comments: return "评论"
        }
    }

    private var styledTopLabel: String {
        switch playerStyle {
        case .poster, .glass: return "NOW PLAYING"
        case .turntable: return "WALNUT TURNTABLE"
        case .vinyl: return "黑胶唱片"
        default: return "正在播放"
        }
    }

    private func styledPanelPage(_ song: Song, size: CGSize,
                                 metrics: AppleControlMetrics) -> some View {
        let s = metrics.scale
        return VStack(spacing: 0) {
            styledTopBar(song, glassCircles: playerStyle == .glass) {
                VStack(spacing: 3) {
                    Text(styledTopLabel)
                        .font(.system(size: playerStyle == .poster || playerStyle == .glass
                                      ? 12 : 13, weight: .medium))
                        .tracking(playerStyle == .poster || playerStyle == .glass ? 4 : 1)
                        .foregroundStyle(styledInk.opacity(0.85))
                    Text(styledPanelTitle)
                        .font(.system(size: 15, weight: .semibold,
                                      design: styledSerif ? .serif : .default))
                        .foregroundStyle(styledInk)
                }
                .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
            }
            .padding(.horizontal, 18)
            styledPanelHeader(song, s: s)
                .padding(.horizontal, 24)
                .padding(.top, 8 * s)
                .padding(.bottom, 12 * s)
            styledPanelContent(song, metrics: metrics)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 16)
            styledPanelBottom(song, metrics: metrics, s: s)
                .padding(.top, 12 * s)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .foregroundStyle(.white)
        .padding(.bottom, 10)
        .onAppear { SystemVolume.shared.refresh() }
    }

    private func styledPanelHeader(_ song: Song, s: CGFloat) -> some View {
        let thumbWidth: CGFloat = playerStyle == .poster ? 42 : 56
        let thumbRadius: CGFloat = playerStyle == .vinyl || playerStyle == .turntable
            ? 28 : playerStyle == .poster ? 6 : playerStyle == .glass ? 14 : 12
        return HStack(spacing: 14) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                    panel = .lyrics
                    showLyrics = false
                }
            } label: {
                CoverImage(cover: song.cover)
                    .frame(width: thumbWidth, height: 56)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: thumbRadius,
                                                style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: thumbRadius,
                                              style: .continuous)
                        .strokeBorder(styledAccent.opacity(0.45), lineWidth: 0.7)
                        .allowsHitTesting(false))
                    .shadow(color: .black.opacity(0.4), radius: 10, y: 5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("回到封面")
            VStack(alignment: .leading, spacing: 3) {
                Text(song.name)
                    .font(.system(size: 21 * s, weight: .semibold,
                                  design: styledSerif ? .serif : .default))
                    .foregroundStyle(styledInk)
                    .lineLimit(1).minimumScaleFactor(0.65)
                artistButton(song,
                             font: styledSerif
                                 ? .system(size: 14 * s, design: .serif).italic()
                                 : .system(size: 14 * s),
                             color: styledInk.opacity(0.78))
                if playerStyle == .turntable {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(player.isPlaying
                                  ? Color(red: 1.0, green: 0.82, blue: 0.45)
                                  : cream.opacity(0.35))
                            .frame(width: 6, height: 6)
                        Text("Model T-01 · 33⅓ RPM")
                            .font(.system(size: 10)).tracking(1.2)
                            .foregroundStyle(cream.opacity(0.65))
                    }
                }
            }
            .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
            Spacer(minLength: 8)
            likeButton(song, color: styledInk,
                       filled: playerStyle == .vinyl || playerStyle == .turntable
                           ? styledAccent : sodaColor,
                       size: 21, glassCircle: playerStyle == .glass)
        }
    }

    @ViewBuilder
    private func styledPanelContent(_ song: Song,
                                    metrics: AppleControlMetrics) -> some View {
        Group {
            switch panel {
            case .lyrics:
                if player.lyrics.isInstrumental {
                    VStack(spacing: 12) {
                        Image(systemName: "music.quarternote.3")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(styledInk.opacity(0.85))
                        Text("纯音乐，请欣赏")
                            .font(.system(size: 15,
                                          design: styledSerif ? .serif : .default))
                            .foregroundStyle(styledInk.opacity(0.6))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !player.lyrics.isEmpty {
                    LyricsView(tint: styledInk, serif: styledSerif)
                        .id(song.id)
                        .padding(.horizontal, 14)
                } else if player.lyricsLoading {
                    ProgressView().controlSize(.small).tint(styledInk)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Text("暂无歌词")
                        .font(.system(size: 15,
                                      design: styledSerif ? .serif : .default))
                        .foregroundStyle(styledInk.opacity(0.5))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .queue:
                queuePanel(accent: styledAccent)
                    .padding(.horizontal, 8)
            case .comments:
                commentsPanel(song)
                    .padding(.horizontal, 8)
            }
        }
        .background { styledPanelContainer }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .strokeBorder(styledAccent.opacity(0.28), lineWidth: 0.6)
            .allowsHitTesting(false))
    }

    @ViewBuilder
    private var styledPanelContainer: some View {
        switch playerStyle {
        case .fullscreen, .glass:
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(LinearGradient(
                    colors: [.black.opacity(0.22), .black.opacity(0.10)],
                    startPoint: .top, endPoint: .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: 24,
                                                style: .continuous)))
                .allowsHitTesting(false)
        case .turntable:
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color(red: 0.14, green: 0.08, blue: 0.05).opacity(0.62))
                .allowsHitTesting(false)
        case .vinyl:
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.white.opacity(0.045))
                .allowsHitTesting(false)
        default:
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.white.opacity(0.04))
                .allowsHitTesting(false)
        }
    }

    private func styledPanelBottom(_ song: Song,
                                   metrics: AppleControlMetrics,
                                   s: CGFloat) -> some View {
        let controls = VStack(spacing: 0) {
            styledScrubber(metrics: metrics, fill: styledAccent,
                           thin: playerStyle != .glass)
                .padding(.horizontal, 10)
            styledTransport(s: s, icon: styledInk, playFill: styledInk,
                            playGlyph: styledPlayGlyph, accent: styledAccent)
            HStack(spacing: 0) {
                styledUtilityButton(
                    icon: "photo", label: "封面",
                    color: styledInk.opacity(0.55), s: s,
                    glassCircle: playerStyle == .glass) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .lyrics
                        showLyrics = false
                    }
                }
                styledUtilityButton(
                    icon: "quote.bubble", label: "歌词",
                    color: panel == .lyrics ? styledAccent : styledInk.opacity(0.55),
                    s: s, glassCircle: playerStyle == .glass) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .lyrics
                        showLyrics = true
                    }
                }
                styledUtilityButton(
                    icon: "list.bullet", label: "播放列表",
                    color: panel == .queue ? styledAccent : styledInk.opacity(0.55),
                    s: s, glassCircle: playerStyle == .glass) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .queue
                    }
                }
                styledUtilityButton(
                    icon: "text.bubble", label: "评论",
                    color: panel == .comments ? styledAccent : styledInk.opacity(0.55),
                    s: s, glassCircle: playerStyle == .glass) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .comments
                    }
                }
                airplayUtility(label: "AirPlay", color: styledInk.opacity(0.8),
                               s: s, glassCircle: playerStyle == .glass)
            }
            .padding(.horizontal, 6)
        }
        return Group {
            if playerStyle == .fullscreen || playerStyle == .glass {
                controls
                    .padding(.horizontal, 10)
                    .padding(.top, 8 * s)
                    .padding(.bottom, 10 * s)
                    .background(.ultraThinMaterial,
                                in: RoundedRectangle(cornerRadius: 28,
                                                     style: .continuous))
                    .overlay {
                        LinearGradient(colors: [.white.opacity(0.14), .clear],
                                       startPoint: .topLeading, endPoint: .center)
                            .clipShape(RoundedRectangle(cornerRadius: 28,
                                                        style: .continuous))
                            .allowsHitTesting(false)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 28,
                                              style: .continuous)
                        .strokeBorder(.white.opacity(0.38), lineWidth: 0.6)
                        .allowsHitTesting(false))
                    .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                    .padding(.horizontal, 16)
            } else {
                controls
                    .padding(.horizontal, 14)
            }
        }
    }

    private func showLyricsFromArtwork() {
        registerControlsActivity()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
            showLyrics = true
        }
    }

    private func styledTopBar<Center: View>(
        _ song: Song, glassCircles: Bool = false,
        @ViewBuilder center: () -> Center
    ) -> some View {
        HStack(spacing: 0) {
            Button { dismiss() } label: {
                ZStack {
                    if glassCircles {
                        Circle().fill(.ultraThinMaterial).frame(width: 42, height: 42)
                            .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 16, weight: .medium))
                }
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起播放页")
            Spacer(minLength: 8)
            center()
            Spacer(minLength: 8)
            Menu {
                moreMenuItems(song, includeAddPlaylist: true)
            } label: {
                ZStack {
                    if glassCircles {
                        Circle().fill(.ultraThinMaterial).frame(width: 42, height: 42)
                            .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
                    }
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .medium))
                }
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("更多")
        }
        .frame(height: 48)
    }

    private func qualityPill(border: Color, text: Color, icon: String = "waveform") -> some View {
        Menu {
            ForEach(Quality.allCases) { q in
                Button { player.setQuality(q) } label: {
                    if player.quality == q {
                        Label("\(q.name) · \(q.detail)", systemImage: "checkmark")
                    } else { Text("\(q.name) · \(q.detail)") }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(player.quality.name)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(text)
            .padding(.horizontal, 13).padding(.vertical, 6)
            .background {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(LinearGradient(
                    colors: [.white.opacity(0.30), .white.opacity(0.06)],
                    startPoint: .top, endPoint: .bottom))
            }
            .overlay(Capsule().strokeBorder(
                LinearGradient(colors: [.white.opacity(0.55), border],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: 0.6))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        }
        .accessibilityLabel("选择音质，当前\(player.quality.name)，拿不到时自动降档")
    }

    private func styledScrubber(metrics: AppleControlMetrics, fill: Color,
                                thin: Bool = true) -> some View {
        PlayerScrubber(clock: player.clock, metrics: metrics,
                       scrubbing: $scrubbing,
                       onActivity: registerControlsActivity,
                       onScrubbingChanged: noteScrubGesture,
                       fillColor: fill,
                       trackHeightOverride: thin ? 3 : 6,
                       badgeCenter: false, rightTotal: true,
                       alwaysThumb: true, timeSize: 12.5)
    }

    private func styledTransport(s: CGFloat, icon: Color, playFill: Color,
                                 playGlyph: Color, accent: Color,
                                 height: CGFloat? = nil) -> some View {
        let h = height ?? 76 * s
        let playSide = min(68 * s, h - 6)
        return HStack(spacing: 0) {
            Button {
                registerControlsActivity(); player.shuffle.toggle()
            } label: {
                VStack(spacing: 5) {
                    Image(systemName: "shuffle")
                        .font(.system(size: 19 * s, weight: .medium))
                    Circle().fill(player.shuffle ? accent : .clear)
                        .frame(width: 4, height: 4)
                }
                .foregroundStyle(icon.opacity(player.shuffle ? 1 : 0.85))
                .frame(maxWidth: .infinity).frame(height: h).contentShape(Rectangle())
            }
            .buttonStyle(TransportButtonStyle(diameter: 52 * s))
            .accessibilityLabel("随机播放")
            .accessibilityValue(player.shuffle ? "已开启" : "")
            Button {
                registerControlsActivity(); player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 30 * s, weight: .medium))
                    .foregroundStyle(icon)
                    .frame(maxWidth: .infinity).frame(height: h).contentShape(Rectangle())
            }
            .buttonStyle(TransportButtonStyle(diameter: 56 * s))
            .accessibilityLabel("上一首")
            Button {
                registerControlsActivity(); player.toggle()
            } label: {
                ZStack {
                    Circle().fill(playFill)
                        .frame(width: playSide, height: playSide)
                        .shadow(color: playFill.opacity(0.35), radius: 18, y: 6)
                    if player.isLoading {
                        ProgressView().tint(playGlyph).scaleEffect(1.3)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 26 * s, weight: .semibold))
                            .foregroundStyle(playGlyph)
                            .offset(x: player.isPlaying ? 0 : 2)
                    }
                }
                .frame(maxWidth: .infinity).frame(height: h).contentShape(Rectangle())
            }
            .buttonStyle(TransportButtonStyle(diameter: playSide))
            .accessibilityLabel(player.isLoading ? "正在加载" : (player.isPlaying ? "暂停" : "播放"))
            Button {
                registerControlsActivity(); player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 30 * s, weight: .medium))
                    .foregroundStyle(icon)
                    .frame(maxWidth: .infinity).frame(height: h).contentShape(Rectangle())
            }
            .buttonStyle(TransportButtonStyle(diameter: 56 * s))
            .accessibilityLabel("下一首")
            Button {
                registerControlsActivity(); player.repeatOne.toggle()
            } label: {
                VStack(spacing: 5) {
                    Image(systemName: "repeat")
                        .font(.system(size: 19 * s, weight: .medium))
                        .overlay(alignment: .bottomTrailing) {
                            if player.repeatOne {
                                Text("1")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.black)
                                    .frame(width: 13, height: 13)
                                    .background(Circle().fill(icon))
                                    .offset(x: 7, y: 5)
                            }
                        }
                    Circle().fill(player.repeatOne ? accent : .clear)
                        .frame(width: 4, height: 4)
                }
                .foregroundStyle(icon.opacity(player.repeatOne ? 1 : 0.85))
                .frame(maxWidth: .infinity).frame(height: h).contentShape(Rectangle())
            }
            .buttonStyle(TransportButtonStyle(diameter: 52 * s))
            .accessibilityLabel("单曲循环")
            .accessibilityValue(player.repeatOne ? "已开启" : "")
        }
    }

    private func styledUtilityButton(icon: String, label: String, color: Color,
                                     s: CGFloat, glassCircle: Bool = false,
                                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    if glassCircle {
                        Circle().fill(.ultraThinMaterial)
                            .frame(width: 46 * s, height: 46 * s)
                            .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
                    }
                    Image(systemName: icon)
                        .font(.system(size: 20 * s, weight: .medium))
                }
                .frame(height: glassCircle ? 46 * s : 30 * s)
                if !label.isEmpty {
                    Text(label).font(.system(size: 11 * s))
                }
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label.isEmpty ? icon : label)
    }

    private func airplayUtility(label: String, color: Color, s: CGFloat,
                                glassCircle: Bool = false) -> some View {
        VStack(spacing: 6) {
            ZStack {
                if glassCircle {
                    Circle().fill(.ultraThinMaterial)
                        .frame(width: 56 * s, height: 56 * s)
                        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
                }
                RoutePicker().frame(width: 36, height: 36)
            }
            .frame(height: glassCircle ? 46 * s : 30 * s)
            if !label.isEmpty {
                Text(label).font(.system(size: 11 * s))
            }
        }
        .foregroundStyle(color)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("隔空播放")
    }

    private func likeButton(_ song: Song, color: Color, filled: Color,
                            size: CGFloat, glassCircle: Bool = false) -> some View {
        Button { library.toggleLike(song) } label: {
            ZStack {
                if glassCircle {
                    Circle().fill(.ultraThinMaterial)
                        .frame(width: 48, height: 48)
                        .overlay(Circle().strokeBorder(.white.opacity(0.4), lineWidth: 0.5))
                }
                Image(systemName: library.isLiked(song) ? "heart.fill" : "heart")
                    .font(.system(size: size, weight: .medium))
                    .foregroundStyle(library.isLiked(song) ? filled : color)
            }
            .frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(library.isLiked(song) ? "取消喜欢" : "我喜欢")
    }

    // Current lyric line, observing the playback clock directly so
    // it advances without republishing the whole player.
    private struct StyledLyricLine: View {
        @ObservedObject var clock: PlaybackClock
        let lyrics: SodaLyrics
        var font: Font = .system(size: 14)
        var color: Color = .white.opacity(0.75)
        var body: some View {
            Text(currentText)
                .font(font).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        private var currentText: String {
            guard let i = clock.activeLyricIndex,
                  lyrics.lines.indices.contains(i) else { return "" }
            return lyrics.lines[i].text
        }
    }

    // A real record: grooved black disc, printed label from the
    // cover, rim lettering, fixed light sheen, metal spindle.
    // Grooves and label rotate; the sheen stays with the room.
    private func discView(_ song: Song, side: CGFloat,
                          creamLabel: Bool) -> some View {
        let labelSide = side * 0.35
        return ZStack {
            DiscSpin(spinning: player.isPlaying && !reduceMotion) {
            ZStack {
                Circle().fill(RadialGradient(
                    colors: [Color(white: 0.17), Color(white: 0.05), .black],
                    center: .center, startRadius: 0, endRadius: side / 2))
                ForEach(0..<30, id: \.self) { i in
                    Circle()
                        .strokeBorder(.white.opacity(i % 5 == 0 ? 0.09 : 0.038),
                                      lineWidth: i % 5 == 0 ? 1.4 : 0.7)
                        .padding(side * (0.018 + CGFloat(i) * 0.0102))
                }
                ZStack {
                    CoverImage(cover: song.cover, large: true)
                        .frame(width: labelSide, height: labelSide)
                        .clipped()
                    (creamLabel
                        ? Color(red: 0.93, green: 0.85, blue: 0.70).opacity(0.52)
                        : Color(red: 0.55, green: 0.30, blue: 0.14).opacity(0.38))
                        .frame(width: labelSide, height: labelSide)
                    LinearGradient(colors: [.black.opacity(0.22), .clear, .black.opacity(0.30)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(width: labelSide, height: labelSide)
                    if creamLabel {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.artist)
                                .font(.system(size: max(9, side * 0.030), design: .serif))
                            Text(song.name)
                                .font(.system(size: max(9, side * 0.030), design: .serif))
                        }
                        .foregroundStyle(Color(red: 0.30, green: 0.20, blue: 0.12))
                        .lineLimit(1)
                        .frame(width: labelSide * 0.72, alignment: .leading)
                        .offset(x: -labelSide * 0.06, y: -labelSide * 0.24)
                        Text("SIDE A 33⅓ RPM STEREO")
                            .font(.system(size: max(6, side * 0.017)))
                            .tracking(1)
                            .foregroundStyle(Color(red: 0.35, green: 0.24, blue: 0.15).opacity(0.85))
                            .offset(y: labelSide * 0.34)
                    } else {
                        VStack(spacing: 2) {
                            Text(song.name)
                                .font(.system(size: max(10, side * 0.034), weight: .medium, design: .serif))
                            Text(song.artist)
                                .font(.system(size: max(8, side * 0.026), design: .serif).italic())
                                .opacity(0.85)
                        }
                        .foregroundStyle(cream)
                        .lineLimit(1)
                        .frame(width: labelSide * 0.8)
                        .offset(y: -labelSide * 0.26)
                    }
                    Circle().strokeBorder(.white.opacity(0.28), lineWidth: 0.6)
                        .padding(labelSide * 0.045)
                        .frame(width: labelSide, height: labelSide)
                }
                .frame(width: labelSide, height: labelSide)
                .clipShape(Circle())
                Text("STEREO 33⅓ RPM · SIDE A")
                    .font(.system(size: max(7, side * 0.021)))
                    .tracking(2)
                    .foregroundStyle(.white.opacity(0.38))
                    .rotationEffect(.degrees(90))
                    .offset(x: side * 0.435)
                Text("SODA RECORDS")
                    .font(.system(size: max(6, side * 0.018)))
                    .tracking(1.6)
                    .foregroundStyle(.white.opacity(0.30))
                    .rotationEffect(.degrees(-38))
                    .offset(x: -side * 0.335, y: side * 0.335)
            }
            .frame(width: side, height: side)
            }
            Circle().fill(AngularGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .white.opacity(0.05), location: 0.16),
                    .init(color: .clear, location: 0.30),
                    .init(color: .clear, location: 0.58),
                    .init(color: .white.opacity(0.17), location: 0.74),
                    .init(color: .clear, location: 0.88),
                    .init(color: .clear, location: 1),
                ],
                center: .center))
                .frame(width: side, height: side)
            Circle().strokeBorder(.white.opacity(0.20), lineWidth: 1)
                .frame(width: side, height: side)
            ZStack {
                Circle().fill(RadialGradient(
                    colors: [Color(white: 0.92), Color(white: 0.38)],
                    center: UnitPoint(x: 0.38, y: 0.36),
                    startRadius: 0, endRadius: side * 0.028))
                    .frame(width: side * 0.045, height: side * 0.045)
                    .overlay(Circle().strokeBorder(.black.opacity(0.45), lineWidth: 0.6))
                Circle().fill(Color(white: 0.06))
                    .frame(width: side * 0.016, height: side * 0.016)
            }
        }
        .frame(width: side, height: side)
        .shadow(color: .black.opacity(0.55), radius: 30, y: 18)
    }

    // Tonearm with pivot base, counterweight, metal tube and
    // headshell; parked outward when paused, on the record when
    // playing.
    private func tonearmView(pivot: CGPoint, needle: CGPoint, frame: CGSize,
                             s: CGFloat, bigBase: Bool) -> some View {
        let dx = needle.x - pivot.x
        let dy = needle.y - pivot.y
        let length = max(hypot(dx, dy), 1)
        let angle = atan2(dx, dy) * 180 / Double.pi
        let dirX = dx / length
        let dirY = dy / length
        let baseSide = (bigBase ? 94 : 66) * s
        return ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(LinearGradient(colors: [Color(white: 0.30), Color(white: 0.08)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: 23 * s, height: 42 * s)
                    .rotationEffect(.degrees(Double(angle)))
                    .position(x: pivot.x - dirX * 32 * s,
                              y: pivot.y - dirY * 32 * s)
                Capsule()
                    .fill(LinearGradient(
                        colors: [Color(white: 0.84), Color(white: 0.38), Color(white: 0.66)],
                        startPoint: .leading, endPoint: .trailing))
                    .frame(width: 6 * s, height: length)
                    .rotationEffect(.degrees(Double(angle)))
                    .position(x: pivot.x + dx / 2, y: pivot.y + dy / 2)
                ZStack {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color(white: 0.13))
                        .frame(width: 17 * s, height: 34 * s)
                        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                    Circle().fill(.white.opacity(0.75))
                        .frame(width: 3.5 * s, height: 3.5 * s)
                        .offset(x: -4 * s, y: -9 * s)
                    Circle().fill(.white.opacity(0.75))
                        .frame(width: 3.5 * s, height: 3.5 * s)
                        .offset(x: 4 * s, y: -9 * s)
                    Circle().fill(Color(red: 0.98, green: 0.55, blue: 0.18))
                        .frame(width: 5 * s, height: 5 * s)
                        .offset(y: 19 * s)
                }
                .rotationEffect(.degrees(Double(angle) + 16))
                .position(x: needle.x + dirX * 8 * s,
                          y: needle.y + dirY * 8 * s)
            }
            .frame(width: frame.width, height: frame.height)
            .rotationEffect(.degrees(player.isPlaying ? 0 : 9),
                            anchor: UnitPoint(x: pivot.x / frame.width,
                                              y: pivot.y / frame.height))
            .animation(smoothAnim(0.55), value: player.isPlaying)
            ZStack {
                Circle().fill(RadialGradient(
                    colors: [Color(white: 0.34), Color(white: 0.10)],
                    center: .center, startRadius: 0, endRadius: baseSide / 2))
                    .frame(width: baseSide, height: baseSide)
                Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1)
                    .frame(width: baseSide, height: baseSide)
                Circle().fill(AngularGradient(
                    colors: [Color(white: 0.78), Color(white: 0.36),
                             Color(white: 0.72), Color(white: 0.32),
                             Color(white: 0.78)],
                    center: .center))
                    .frame(width: baseSide * 0.62, height: baseSide * 0.62)
                Circle().fill(RadialGradient(
                    colors: [Color(white: 0.58), Color(white: 0.18)],
                    center: UnitPoint(x: 0.4, y: 0.38),
                    startRadius: 0, endRadius: baseSide * 0.2))
                    .frame(width: baseSide * 0.38, height: baseSide * 0.38)
                Circle().fill(Color(white: 0.08))
                    .frame(width: 8 * s, height: 8 * s)
                if bigBase {
                    Text("TONEARM")
                        .font(.system(size: 7 * s)).tracking(1.2)
                        .foregroundStyle(.white.opacity(0.5))
                        .offset(y: -baseSide * 0.40)
                    Text("AUTO")
                        .font(.system(size: 7 * s)).tracking(1.2)
                        .foregroundStyle(.white.opacity(0.5))
                        .offset(x: baseSide * 0.36, y: baseSide * 0.22)
                }
            }
            .position(pivot)
        }
        .frame(width: frame.width, height: frame.height)
        .shadow(color: .black.opacity(0.45), radius: 8, y: 5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func vinylPage(_ song: Song, size: CGSize,
                           metrics: AppleControlMetrics) -> some View {
        let s = metrics.scale
        let discSide = min(size.width * 0.94, size.height * 0.455)
        let artHeight = discSide + 10
        return VStack(spacing: 0) {
            styledTopBar(song) {
                VStack(spacing: 2) {
                    Text("正在播放")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(cream)
                    Text("黑胶唱片 · \(player.quality.name)")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .padding(.horizontal, 18)
            Color.clear.frame(height: 10)
            ZStack(alignment: .topLeading) {
                discView(song, side: discSide, creamLabel: false)
                    .position(x: size.width / 2, y: artHeight / 2)
                tonearmView(
                    pivot: CGPoint(x: size.width * 0.97, y: 24),
                    needle: CGPoint(x: size.width / 2 + discSide * 0.295,
                                    y: artHeight / 2 - discSide * 0.20),
                    frame: CGSize(width: size.width, height: artHeight),
                    s: s, bigBase: false)
            }
            .frame(width: size.width, height: artHeight)
            .contentShape(Rectangle())
            .onTapGesture { showLyricsFromArtwork() }
            .accessibilityLabel("显示歌词")
            Spacer(minLength: 8)
            VStack(spacing: 7) {
                Text(song.name)
                    .font(.system(size: 38 * s, weight: .medium, design: .serif))
                    .foregroundStyle(cream)
                    .lineLimit(1).minimumScaleFactor(0.6)
                HStack(spacing: 0) {
                    Spacer()
                    artistButton(song,
                                 font: .system(size: 18 * s, design: .serif).italic(),
                                 color: cream.opacity(0.82))
                    Spacer()
                }
                qualityPill(border: .white.opacity(0.28), text: cream.opacity(0.9))
                    .padding(.top, 3)
            }
            .padding(.horizontal, 28)
            HStack(spacing: 14) {
                Rectangle().fill(.white.opacity(0.22)).frame(height: 0.6)
                StyledLyricLine(clock: player.clock, lyrics: player.lyrics,
                                font: .system(size: 14),
                                color: .white.opacity(0.72))
                    .layoutPriority(1)
                Rectangle().fill(.white.opacity(0.22)).frame(height: 0.6)
            }
            .frame(height: 30 * s)
            .padding(.horizontal, 34)
            .padding(.top, 6 * s)
            styledScrubber(metrics: metrics, fill: amber)
                .padding(.horizontal, 24)
            styledTransport(s: s, icon: cream, playFill: cream,
                            playGlyph: Color(red: 0.10, green: 0.08, blue: 0.06),
                            accent: amber)
                .padding(.horizontal, 14)
            HStack(spacing: 0) {
                likeButton(song, color: cream, filled: amber, size: 21)
                    .frame(maxWidth: .infinity)
                styledUtilityButton(icon: "quote.bubble", label: "", color: cream, s: s) {
                    showLyricsFromArtwork()
                }
                airplayUtility(label: "", color: cream, s: s)
                styledUtilityButton(icon: "list.bullet", label: "", color: cream, s: s) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .queue
                    }
                }
                styledUtilityButton(icon: "square.and.arrow.up", label: "", color: cream, s: s) {
                    showPoster = true
                }
            }
            .frame(height: 48 * s)
            .padding(.horizontal, 22)
        }
        .padding(.bottom, 10)
    }

    private func fullscreenPage(_ song: Song, size: CGSize,
                                metrics: AppleControlMetrics) -> some View {
        let s = metrics.scale
        return VStack(spacing: 0) {
            styledTopBar(song) {
                VStack(spacing: 2) {
                    Text("正在播放")
                        .font(.system(size: 16, weight: .semibold))
                    Text(song.album.isEmpty ? song.artist : "\(song.name) · \(song.album)")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }
                .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
            }
            .padding(.horizontal, 18)
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { showLyricsFromArtwork() }
                .accessibilityLabel("显示歌词")
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(song.name)
                        .font(.system(size: 38 * s, weight: .semibold, design: .serif))
                        .lineLimit(1).minimumScaleFactor(0.6)
                    artistButton(song,
                                 font: .system(size: 18 * s, design: .serif).italic(),
                                 color: .white.opacity(0.88))
                }
                .shadow(color: .black.opacity(0.5), radius: 8, y: 2)
                Spacer(minLength: 8)
                likeButton(song, color: .white, filled: sodaColor, size: 22)
                Button { showPoster = true } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 20, weight: .medium))
                        .frame(width: 48, height: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("分享")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20 * s)
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    styledTransport(s: s, icon: .white, playFill: .white,
                                    playGlyph: .black, accent: .white,
                                    height: 68 * s)
                        .padding(.horizontal, 8)
                    HStack(spacing: 0) {
                        styledUtilityButton(icon: "quote.bubble", label: "歌词",
                                            color: .white, s: s) {
                            showLyricsFromArtwork()
                        }
                        styledUtilityButton(icon: "list.bullet", label: "播放队列",
                                            color: .white, s: s) {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                                panel = .queue
                            }
                        }
                        airplayUtility(label: "AirPlay", color: .white, s: s)
                        Menu {
                            ForEach(EQPreset.allCases) { preset in
                                Button { player.eqPreset = preset } label: {
                                    if player.eqPreset == preset {
                                        Label(preset.name, systemImage: "checkmark")
                                    } else { Text(preset.name) }
                                }
                            }
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 20 * s, weight: .medium))
                                    .frame(height: 30 * s)
                                Text("音效").font(.system(size: 11 * s))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel("音效")
                        styledUtilityButton(icon: "text.bubble", label: "评论",
                                            color: .white, s: s) {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                                panel = .comments
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .padding(.top, 38 * s)
                .padding(.bottom, 14 * s)
                .background(.ultraThinMaterial,
                            in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                // Sheen and rim are decoration only: as plain
                // overlays they cover the whole card and swallow
                // every tap meant for the buttons underneath.
                .overlay {
                    LinearGradient(colors: [.black.opacity(0.20), .white.opacity(0.08)],
                                   startPoint: .top, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .allowsHitTesting(false)
                }
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(.white.opacity(0.38), lineWidth: 0.6)
                    .allowsHitTesting(false))
                .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                styledScrubber(metrics: metrics, fill: .white)
                    .padding(.horizontal, 20)
                    .offset(y: -13)
            }
            .padding(.horizontal, 14)
        }
        .padding(.bottom, 12)
    }

    private func posterPage(_ song: Song, size: CGSize,
                            metrics: AppleControlMetrics) -> some View {
        let s = metrics.scale
        let posterHeight = min(size.height * 0.605, (size.width - 28) / 0.72)
        let posterWidth = posterHeight * 0.72
        let titleChars = Array(song.name.prefix(8))
        let verticalSize = min(46, max(24, posterHeight * 0.44
            / CGFloat(max(titleChars.count, 1))))
        let trackNumber = (player.queue.firstIndex { $0.id == song.id } ?? 0) + 1
        return VStack(spacing: 0) {
            styledTopBar(song) {
                VStack(spacing: 6) {
                    Text("NOW PLAYING")
                        .font(.system(size: 13, weight: .medium)).tracking(5)
                        .foregroundStyle(cream.opacity(0.92))
                    Rectangle().fill(cream.opacity(0.5))
                        .frame(width: 30, height: 1)
                }
            }
            .padding(.horizontal, 18)
            Spacer(minLength: 6)
            ZStack {
                CoverImage(cover: song.cover, large: true)
                    .frame(width: posterWidth, height: posterHeight)
                    .clipped()
                    .saturation(0.72)
                    .scaleEffect(player.dynamicCover && player.isPlaying && !reduceMotion ? breathScale : 1)
                    .task(id: player.isPlaying && player.dynamicCover && !reduceMotion) {
                        await breathe()
                    }
                LinearGradient(
                    stops: [
                        .init(color: Color(red: 0.36, green: 0.30, blue: 0.24).opacity(0.20), location: 0),
                        .init(color: .clear, location: 0.45),
                        .init(color: .black.opacity(0.62), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
                    .frame(width: posterWidth, height: posterHeight)
                    .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 7) {
                    Text("A SILENT FILM FOR LISTENING")
                        .font(.system(size: 9, weight: .medium)).tracking(2.2)
                    Rectangle().fill(cream.opacity(0.65)).frame(width: 26, height: 1)
                    Text("一张关于沉默的电影原声")
                        .font(.system(size: 11, design: .serif))
                }
                .foregroundStyle(cream.opacity(0.9))
                .frame(width: posterWidth, height: posterHeight,
                       alignment: .topLeading)
                .padding(18)
                .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 9) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("MUSIC BY").font(.system(size: 8)).tracking(1.6)
                            .opacity(0.75)
                        Text(song.artist).font(.system(size: 12, design: .serif))
                    }
                    if !song.album.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("ALBUM").font(.system(size: 8)).tracking(1.6)
                                .opacity(0.75)
                            Text(song.album).font(.system(size: 12, design: .serif))
                                .lineLimit(1)
                        }
                    }
                    Text("SODA · ORIGINAL SOUNDTRACK")
                        .font(.system(size: 8)).tracking(1.4).opacity(0.8)
                }
                .foregroundStyle(cream.opacity(0.92))
                .frame(width: posterWidth, height: posterHeight,
                       alignment: .bottomLeading)
                .padding(18)
                .allowsHitTesting(false)
                VStack(spacing: 10) {
                    VStack(spacing: 6) {
                        ForEach(Array(titleChars.enumerated()), id: \.offset) { _, ch in
                            Text(String(ch))
                                .font(.system(size: verticalSize, weight: .medium, design: .serif))
                        }
                    }
                    .foregroundStyle(cream)
                    .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
                    Rectangle().fill(cream.opacity(0.6)).frame(width: 1, height: 54)
                    Text("IN THE SILENCE")
                        .font(.system(size: 9)).tracking(3)
                        .foregroundStyle(cream.opacity(0.85))
                        .fixedSize()
                        .rotationEffect(.degrees(90))
                        .frame(width: 14, height: 118)
                    Rectangle().fill(cream.opacity(0.6)).frame(width: 1, height: 40)
                    VStack(spacing: 1) {
                        Text("NO.").font(.system(size: 8)).tracking(1.4)
                        Text(String(format: "%02d", trackNumber))
                            .font(.system(size: 15, design: .serif))
                    }
                    .foregroundStyle(cream.opacity(0.92))
                    Text("✦ OFFICIAL SELECTION")
                        .font(.system(size: 7.5)).tracking(1.2)
                        .foregroundStyle(cream.opacity(0.8))
                        .fixedSize()
                }
                .frame(width: posterWidth, height: posterHeight,
                       alignment: .topTrailing)
                .padding(.top, 20)
                .padding(.trailing, 16)
                .allowsHitTesting(false)
            }
            .frame(width: posterWidth, height: posterHeight)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 0.6)
                .allowsHitTesting(false))
            .shadow(color: .black.opacity(0.55), radius: 28, y: 16)
            .contentShape(Rectangle())
            .onTapGesture { showLyricsFromArtwork() }
            .accessibilityLabel("显示歌词")
            Spacer(minLength: 8)
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.name)
                        .font(.system(size: 26 * s, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.65)
                    HStack(spacing: 4) {
                        artistButton(song, font: .system(size: 16 * s),
                                     color: .white.opacity(0.75))
                        if !song.album.isEmpty {
                            Text("— \(song.album)")
                                .font(.system(size: 16 * s))
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(1)
                        }
                    }
                    if !song.album.isEmpty {
                        Text("\(song.album) · \(player.quality.name)")
                            .font(.system(size: 14 * s))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                likeButton(song, color: cream, filled: sodaColor, size: 22)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 6 * s)
            styledScrubber(metrics: metrics, fill: cream)
                .padding(.horizontal, 24)
            styledTransport(s: s, icon: cream, playFill: cream,
                            playGlyph: .black, accent: cream,
                            height: 64 * s)
                .padding(.horizontal, 14)
            HStack(spacing: 0) {
                styledUtilityButton(icon: "mic", label: "歌词", color: cream, s: s) {
                    showLyricsFromArtwork()
                }
                airplayUtility(label: "隔空播放", color: cream, s: s)
                styledUtilityButton(icon: "list.bullet", label: "播放队列",
                                    color: cream, s: s) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .queue
                    }
                }
                styledUtilityButton(icon: "square.and.arrow.up", label: "分享",
                                    color: cream, s: s) {
                    showPoster = true
                }
            }
            .padding(.horizontal, 26)
        }
        .padding(.bottom, 10)
    }

    private func turntablePage(_ song: Song, size: CGSize,
                               metrics: AppleControlMetrics) -> some View {
        let s = metrics.scale
        let platter = min(size.width * 0.90, size.height * 0.44)
        let artHeight = platter + 6
        return VStack(spacing: 0) {
            styledTopBar(song) {
                qualityPill(border: cream.opacity(0.45), text: cream)
            }
            .padding(.horizontal, 18)
            ZStack(alignment: .topLeading) {
                discView(song, side: platter, creamLabel: true)
                    .position(x: size.width * 0.375, y: artHeight / 2)
                tonearmView(
                    pivot: CGPoint(x: size.width * 0.86, y: platter * 0.28),
                    needle: CGPoint(x: size.width * 0.375 + platter * 0.32,
                                    y: platter * 0.62),
                    frame: CGSize(width: size.width, height: artHeight),
                    s: s, bigBase: true)
            }
            .frame(width: size.width, height: artHeight)
            .contentShape(Rectangle())
            .onTapGesture { showLyricsFromArtwork() }
            .accessibilityLabel("显示歌词")
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(player.isPlaying
                                  ? Color(red: 1.0, green: 0.82, blue: 0.45)
                                  : cream.opacity(0.35))
                            .frame(width: 7, height: 7)
                            .shadow(color: amber.opacity(player.isPlaying ? 0.9 : 0),
                                    radius: 6)
                        Text("POWER")
                            .font(.system(size: 10)).tracking(2)
                    }
                    Text("WALNUT\nTURNTABLE")
                        .font(.system(size: 13, weight: .medium)).tracking(2.4)
                        .lineSpacing(3)
                    Rectangle().fill(cream.opacity(0.45))
                        .frame(width: 118, height: 0.7)
                    Text("Model T-01\n33⅓ RPM")
                        .font(.system(size: 11)).lineSpacing(3)
                        .opacity(0.85)
                }
                .foregroundStyle(cream.opacity(0.92))
                .padding(.top, 8)
                Spacer(minLength: 8)
                volumeKnob(s: s)
            }
            .frame(height: 118 * s)
            .padding(.horizontal, 28)
            ZStack {
                VStack(spacing: 5) {
                    Text(song.name)
                        .font(.system(size: 34 * s, weight: .medium, design: .serif))
                        .foregroundStyle(cream)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    artistButton(song, font: .system(size: 17 * s),
                                 color: cream.opacity(0.85))
                    Text(song.album.isEmpty ? "\(player.quality.name)"
                         : "《\(song.album)》 · \(player.quality.name)")
                        .font(.system(size: 14 * s))
                        .foregroundStyle(cream.opacity(0.65))
                        .lineLimit(1)
                }
                .padding(.horizontal, 64)
                HStack(spacing: 0) {
                    Spacer()
                    likeButton(song, color: cream, filled: amber, size: 21)
                }
                .padding(.trailing, 24)
            }
            .padding(.bottom, 6 * s)
            styledScrubber(metrics: metrics, fill: gold)
                .padding(.horizontal, 36)
            styledTransport(s: s, icon: cream, playFill: cream,
                            playGlyph: Color(red: 0.16, green: 0.10, blue: 0.05),
                            accent: gold, height: 70 * s)
                .padding(.horizontal, 14)
            HStack(spacing: 0) {
                styledUtilityButton(icon: "music.note.list", label: "歌词",
                                    color: cream, s: s) {
                    showLyricsFromArtwork()
                }
                airplayUtility(label: "AirPlay", color: cream, s: s)
                styledUtilityButton(icon: "list.bullet", label: "播放列表",
                                    color: cream, s: s) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .queue
                    }
                }
                styledUtilityButton(icon: "square.and.arrow.up", label: "分享",
                                    color: cream, s: s) {
                    showPoster = true
                }
            }
            .padding(.horizontal, 28)
        }
        .padding(.bottom, 10)
        .background {
            VolumeWriteBridge(writer: knobWriter)
                .frame(width: 120, height: 32)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // Brass-ringed volume knob: drag vertically to turn it, the
    // indicator and arc follow the real system volume.
    private func volumeKnob(s: CGFloat) -> some View {
        let level = Double(systemVolume.value)
        let angle = level * 270 - 135
        return VStack(spacing: 4) {
            ZStack {
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(gold.opacity(0.75),
                            style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .frame(width: 92 * s, height: 92 * s)
                    .rotationEffect(.degrees(135))
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 12 * s))
                    .foregroundStyle(cream.opacity(0.85))
                    .offset(x: 52 * s, y: -34 * s)
                Image(systemName: "speaker.fill")
                    .font(.system(size: 10 * s))
                    .foregroundStyle(cream.opacity(0.7))
                    .offset(x: -46 * s, y: 38 * s)
                ZStack {
                    Circle().fill(RadialGradient(
                        colors: [Color(white: 0.30), Color(white: 0.07)],
                        center: UnitPoint(x: 0.42, y: 0.38),
                        startRadius: 0, endRadius: 40 * s))
                    Circle().strokeBorder(
                        LinearGradient(colors: [gold, gold.opacity(0.45), gold],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 2.6)
                    Capsule().fill(cream)
                        .frame(width: 2.6, height: 13 * s)
                        .offset(y: -27 * s)
                        .rotationEffect(.degrees(angle))
                }
                .frame(width: 72 * s, height: 72 * s)
                .shadow(color: .black.opacity(0.5), radius: 10, y: 6)
            }
            .frame(width: 106 * s, height: 98 * s)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if knobStartLevel == nil {
                            knobStartLevel = SystemVolume.shared.value
                            noteScrubGesture(active: true)
                        }
                        let start = knobStartLevel ?? 0.5
                        let next = min(max(start - Float(value.translation.height / 160), 0), 1)
                        SystemVolume.shared.show(next)
                        knobWriter.set(next)
                    }
                    .onEnded { _ in
                        knobStartLevel = nil
                        noteScrubGesture(active: false)
                        SystemVolume.shared.refresh()
                    }
            )
            .accessibilityLabel("音量")
            .accessibilityValue("\(Int(level * 100))%")
            VStack(spacing: 1) {
                Text("音量").font(.system(size: 12 * s))
                Text("VOLUME").font(.system(size: 8 * s)).tracking(2).opacity(0.75)
            }
            .foregroundStyle(cream.opacity(0.92))
        }
    }

    private func glassPage(_ song: Song, size: CGSize,
                           metrics: AppleControlMetrics) -> some View {
        let s = metrics.scale
        let coverSide = min(size.width * 0.62, size.height * 0.32)
        return VStack(spacing: 0) {
            styledTopBar(song, glassCircles: true) {
                VStack(spacing: 6) {
                    Text("NOW PLAYING")
                        .font(.system(size: 14, weight: .medium)).tracking(4)
                        .foregroundStyle(.white.opacity(0.92))
                    Rectangle().fill(.white.opacity(0.55))
                        .frame(width: 34, height: 1.4)
                }
            }
            .padding(.horizontal, 18)
            Color.clear.frame(height: 18)
            ZStack(alignment: .bottomLeading) {
                CoverImage(cover: song.cover, large: true)
                    .frame(width: coverSide, height: coverSide)
                    .clipped()
                    .scaleEffect(player.dynamicCover && player.isPlaying && !reduceMotion ? breathScale : 1)
                    .task(id: player.isPlaying && player.dynamicCover && !reduceMotion) {
                        await breathe()
                    }
                LinearGradient(colors: [.clear, .black.opacity(0.42)],
                               startPoint: .center, endPoint: .bottom)
                    .frame(width: coverSide, height: coverSide)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.name)
                        .font(.system(size: 24, weight: .medium, design: .serif))
                    Text(song.artist.uppercased())
                        .font(.system(size: 9)).tracking(2.4).opacity(0.9)
                }
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(16)
            }
            .frame(width: coverSide, height: coverSide)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(.white.opacity(0.30), lineWidth: 0.6))
            .shadow(color: .black.opacity(0.38), radius: 30, y: 18)
            .contentShape(Rectangle())
            .onTapGesture { showLyricsFromArtwork() }
            .accessibilityLabel("显示歌词")
            Spacer(minLength: 8)
            ZStack {
                VStack(spacing: 6) {
                    Text(song.name)
                        .font(.system(size: 36 * s, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.6)
                    artistButton(song, font: .system(size: 18 * s),
                                 color: .white.opacity(0.88))
                    qualityPill(border: .white.opacity(0.45), text: .white, icon: "sparkles")
                        .padding(.top, 3)
                }
                .padding(.horizontal, 76)
                HStack(spacing: 0) {
                    Spacer()
                    likeButton(song, color: .white, filled: sodaColor,
                               size: 22, glassCircle: true)
                }
                .padding(.trailing, 24)
            }
            .padding(.bottom, 10 * s)
            styledScrubber(metrics: metrics, fill: .white, thin: false)
                .padding(.horizontal, 30)
            styledTransport(s: s, icon: .white, playFill: .white,
                            playGlyph: .black, accent: .white,
                            height: 76 * s)
                .padding(.horizontal, 12)
                .frame(height: 82 * s)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    LinearGradient(colors: [.white.opacity(0.16), .clear],
                                   startPoint: .topLeading, endPoint: .center)
                        .clipShape(Capsule())
                        .allowsHitTesting(false)
                }
                .overlay(Capsule().strokeBorder(.white.opacity(0.42), lineWidth: 0.7)
                    .allowsHitTesting(false))
                .shadow(color: .black.opacity(0.28), radius: 22, y: 12)
                .padding(.horizontal, 24)
                .padding(.top, 14 * s)
            HStack(spacing: 0) {
                styledUtilityButton(icon: "music.note.list", label: "歌词",
                                    color: .white, s: s, glassCircle: true) {
                    showLyricsFromArtwork()
                }
                styledUtilityButton(icon: "list.bullet", label: "播放队列",
                                    color: .white, s: s, glassCircle: true) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .queue
                    }
                }
                styledUtilityButton(icon: "square.and.arrow.up", label: "分享",
                                    color: .white, s: s, glassCircle: true) {
                    showPoster = true
                }
                airplayUtility(label: "隔空播放", color: .white, s: s,
                               glassCircle: true)
            }
            .padding(.horizontal, 26)
            .padding(.top, 18 * s)
            HStack(spacing: 14) {
                Image(systemName: "speaker.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.85))
                SystemVolumeSlider(trackHeight: 5)
                    .frame(maxWidth: .infinity).frame(height: 32)
                    .accessibilityLabel("音量")
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(.horizontal, 22)
            .frame(width: size.width * 0.62, height: 50 * s)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.40), lineWidth: 0.6)
                .allowsHitTesting(false))
            .padding(.top, 18 * s)
            HStack(spacing: 10) {
                StyledLyricLine(clock: player.clock, lyrics: player.lyrics,
                                font: .system(size: 15),
                                color: .white.opacity(0.92))
                Image(systemName: "waveform")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(player.isPlaying ? 0.9 : 0.45))
            }
            .frame(height: 32 * s)
            .padding(.horizontal, 30)
            .padding(.top, 12 * s)
        }
        .padding(.bottom, 10)
    }

    private func artistNames(_ artist: String) -> [String] {
        var parts = [artist]
        for separator in [" / ", "/", "、", " & ", " feat. ", " feat ", " ft. ", "，", ","] {
            parts = parts.flatMap { $0.components(separatedBy: separator) }
        }
        var seen = Set<String>()
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    @ViewBuilder
    private func artistButton(_ song: Song,
                              font: Font = .subheadline.weight(.medium),
                              color: Color = .white.opacity(0.6)) -> some View {
        let names = artistNames(song.artist)
        let label = HStack(spacing: 5) {
            Text(song.artist)
                .font(font)
                .foregroundStyle(color).lineLimit(1)
            if resolvingArtist {
                ProgressView().tint(.white).scaleEffect(0.65)
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        Group {
            if names.count > 1 {
                Menu {
                    ForEach(names, id: \.self) { name in
                        Button(name) { openArtist(name, from: song) }
                    }
                } label: { label }
            } else {
                Button {
                    if let name = names.first { openArtist(name, from: song) }
                } label: { label }
                .buttonStyle(.plain)
            }
        }
        .disabled(resolvingArtist || song.platform == .local || names.isEmpty)
        .accessibilityLabel("查看歌手 \(song.artist)")
        .accessibilityHint("打开歌手页")
    }

    private func openArtist(_ name: String, from song: Song) {
        guard !resolvingArtist else { return }
        resolvingArtist = true
        Task { @MainActor in
            let hit = await SearchService.resolveArtist(name)
            resolvingArtist = false
            guard player.current?.artist == song.artist else { return }
            if let hit { artistHit = hit }
            else { artistMessage = "没找到歌手「\(name)」" }
        }
    }

    // Every player action in one menu: the classic title row and
    // the styled top bars share it, so no style loses a feature.
    @ViewBuilder
    private func moreMenuItems(_ song: Song, includeAddPlaylist: Bool) -> some View {
        if includeAddPlaylist {
            Menu {
                ForEach(library.playlists) { playlist in
                    Button { library.addToPlaylist(playlist.id, song: song) } label: {
                        Label("加入「\(playlist.name)」", systemImage: "plus")
                    }
                }
                if library.playlists.isEmpty {
                    Text("还没有歌单")
                }
            } label: { Label("添加到歌单", systemImage: "text.badge.plus") }
        }
            Button { library.toggleLike(song) } label: {
                Label(library.isLiked(song) ? "取消喜欢" : "我喜欢", systemImage: "heart")
            }
            Menu {
                ForEach(Quality.allCases) { q in
                    Button { player.setQuality(q) } label: {
                        if player.quality == q {
                            Label("\(q.name) · \(q.detail)", systemImage: "checkmark")
                        } else { Text("\(q.name) · \(q.detail)") }
                    }
                }
            } label: { Label("音质", systemImage: "waveform") }
            Menu {
                ForEach(EQPreset.allCases) { preset in
                    Button { player.eqPreset = preset } label: {
                        if player.eqPreset == preset {
                            Label(preset.name, systemImage: "checkmark")
                        } else { Text(preset.name) }
                    }
                }
            } label: { Label("音效", systemImage: "slider.horizontal.3") }
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                    panel = .comments
                }
            } label: {
                Label("歌曲评论", systemImage: "text.bubble")
            }
            Menu {
                Button("15 分钟") { player.setSleep(minutes: 15) }
                Button("30 分钟") { player.setSleep(minutes: 30) }
                Button("60 分钟") { player.setSleep(minutes: 60) }
                Button("播完这首停") { player.setSleepAfterCurrent() }
                if player.sleepLabel != nil {
                    Button("取消定时", role: .destructive) { player.clearSleep() }
                }
            } label: {
                Label(player.sleepLabel.map { "睡眠定时 · " + $0 } ?? "睡眠定时",
                      systemImage: "moon.zzz")
            }
            Button { player.switchSource() } label: {
                Label("一键换线", systemImage: "arrow.triangle.2.circlepath")
            }
            Button { showPoster = true } label: {
                Label("歌词海报", systemImage: "photo.on.rectangle")
            }
            Button { showCarMode = true } label: {
                Label("车载模式", systemImage: "car.fill")
            }
            Button { showRingtone = true } label: {
                Label("截取铃声…", systemImage: "bell.fill")
            }
            if song.localFile == nil {
                Button {
                    Task {
                        do {
                            library.addDownload(try await player.download(song))
                            artistMessage = "已下载"
                        } catch {
                            artistMessage = error.localizedDescription
                        }
                    }
                } label: { Label("下载", systemImage: "arrow.down.circle") }
            }
    }

    private func titleRow(_ song: Song) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(song.name)
                    .font(.title3.weight(.semibold)).tracking(-0.3)
                    .foregroundStyle(.white).lineLimit(1)
                artistButton(song)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(song.id)
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: song.id)
            Menu {
                ForEach(library.playlists) { playlist in
                    Button { library.addToPlaylist(playlist.id, song: song) } label: {
                        Label("加入「\(playlist.name)」", systemImage: "plus")
                    }
                }
                if library.playlists.isEmpty {
                    Text("还没有歌单")
                }
            } label: {
                Image(systemName: "text.badge.plus")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("添加到歌单")
            Button { library.toggleLike(song) } label: {
                Image(systemName: library.isLiked(song) ? "star.fill" : "star")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("我喜欢")
            Menu {
                moreMenuItems(song, includeAddPlaylist: false)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("更多")
        }
    }

    // Controls (Apple rhythm): scrubber 52, transport 82, volume 32,
    // utility 50 — gaps 24 / 36 / 4, all scaled by AppleControlMetrics.
    // Over the lyrics each layer fades and slides on its own
    // stagger when the controls auto-hide.
    private func controls(width: CGFloat, metrics: AppleControlMetrics) -> some View {
        VStack(spacing: 0) {
            controlLayer(offset: 180, showDelay: 0.025, hideDelay: 0.075) {
                scrubber(metrics: metrics)
            }
            Color.clear.frame(height: metrics.progressGap)
            controlLayer(offset: 165, showDelay: 0.05, hideDelay: 0.05) {
                transport(width: width, height: metrics.transportHeight)
            }
            Color.clear.frame(height: metrics.transportGap)
            controlLayer(offset: 148, showDelay: 0.075, hideDelay: 0.025) {
                volumeRow.frame(height: metrics.volumeHeight)
            }
            Color.clear.frame(height: metrics.utilityGap)
            controlLayer(offset: 128, showDelay: 0.10, hideDelay: 0) {
                utilityBar.frame(height: metrics.utilityHeight)
            }
        }
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func controlLayer<Content: View>(
        offset: CGFloat, showDelay: Double, hideDelay: Double,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .offset(y: controlsCollapsed && !reduceMotion ? offset : 0)
            .opacity(controlsCollapsed ? 0 : 1)
            .animation(smoothAnim(0.24)?.delay(controlsCollapsed ? hideDelay : showDelay),
                value: controlsCollapsed)
    }

    private func scrubber(metrics: AppleControlMetrics) -> some View {
        PlayerScrubber(clock: player.clock, metrics: metrics,
                       scrubbing: $scrubbing,
                       onActivity: registerControlsActivity,
                       onScrubbingChanged: noteScrubGesture)
    }
}

private struct PlayerScrubber: View {
    @EnvironmentObject var player: Player
    @ObservedObject var clock: PlaybackClock
    let metrics: AppleControlMetrics
    @Binding var scrubbing: Double?
    let onActivity: () -> Void
    let onScrubbingChanged: (Bool) -> Void
    var fillColor: Color = .white
    var trackHeightOverride: CGFloat? = nil
    var badgeCenter = true
    var rightTotal = false
    var alwaysThumb = false
    var timeSize: CGFloat = 11
    private var glassRim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0.06), .primary.opacity(0.05)],
                       startPoint: .top, endPoint: .bottom)
    }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                                paused: !player.isPlaying || scrubbing != nil)) { _ in
            let total = max(player.duration, 1)
            let interpolated = player.isPlaying
                ? min(player.position + min(Date().timeIntervalSince(player.clock.stamp), 0.5),
                      player.duration)
                : player.position
            let value = scrubbing ?? interpolated
            let fraction = min(max(value / total, 0), 1)
            VStack(spacing: 5) {
                AppleSlider(fraction: fraction, fillColor: fillColor,
                           trackColor: .white.opacity(AppleSliderStyle.trackOpacity),
                           trackHeight: trackHeightOverride ?? metrics.trackHeight,
                           alwaysShowThumb: alwaysThumb, onChanged: { value in
                    onScrubbingChanged(true)
                    onActivity()
                    scrubbing = value * total
                }, onEnded: { value in
                    player.seek(value * total)
                    scrubbing = nil
                    onScrubbingChanged(false)
                    onActivity()
                }, onCancelled: {
                    scrubbing = nil
                    onScrubbingChanged(false)
                })
                .frame(height: 24)
                HStack {
                    Text(Self.timeText(value))
                    Spacer()
                    if badgeCenter {
                        qualityBadge
                        Spacer()
                    }
                    Text(rightTotal ? Self.timeText(player.duration)
                         : "−" + Self.timeText(max(player.duration - value, 0)))
                }
                .font(.system(size: timeSize).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
            }
            .frame(height: metrics.progressHeight)
        }
    }

    private var qualityBadge: some View {
        Menu {
            ForEach(Quality.allCases) { q in
                Button { player.setQuality(q) } label: {
                    if player.quality == q {
                        Label("\(q.name) · \(q.detail)", systemImage: "checkmark")
                    } else {
                        Text("\(q.name) · \(q.detail)")
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "waveform")
                    .font(.system(size: 10, weight: .semibold))
                Text(player.quality.name)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 11).padding(.vertical, 5)
            .background {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(LinearGradient(
                    colors: [.white.opacity(0.30), .white.opacity(0.06)],
                    startPoint: .top, endPoint: .bottom))
            }
            .overlay(Capsule().strokeBorder(glassRim, lineWidth: 0.6))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        }
        .accessibilityLabel("选择音质，当前\(player.quality.name)，拿不到时自动降档")
    }

    private static func timeText(_ s: Double) -> String {
        let total = max(0, Int(s.isFinite ? s : 0))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

extension PlayerView {
    private func transport(width: CGFloat, height: CGFloat) -> some View {
        let glyphScale = min(1, width / 280)
        let slot = width / 5
        return HStack(spacing: 0) {
            transportButton(icon: "shuffle", label: "随机播放",
                            size: 17 * glyphScale, width: slot, height: height,
                            active: player.shuffle) {
                registerControlsActivity(); player.shuffle.toggle()
            }
            transportButton(icon: "backward.fill", label: "上一首",
                            size: 28 * glyphScale, width: slot, height: height) {
                registerControlsActivity(); player.previous()
            }
            Button {
                registerControlsActivity(); player.toggle()
            } label: {
                Group {
                    if player.isLoading {
                        ProgressView().tint(.white).scaleEffect(1.4)
                    } else if #available(iOS 17.0, *) {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 40 * glyphScale, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 40 * glyphScale, weight: .semibold))
                    }
                }
                .frame(width: slot, height: height).contentShape(Rectangle())
                .foregroundStyle(.white)
            }
            .buttonStyle(TransportButtonStyle(diameter: min(slot, height, 40 * glyphScale + 16)))
            .accessibilityLabel(player.isLoading ? "正在加载" : (player.isPlaying ? "暂停" : "播放"))
            transportButton(icon: "forward.fill", label: "下一首",
                            size: 28 * glyphScale, width: slot, height: height) {
                registerControlsActivity(); player.next()
            }
            transportButton(icon: player.repeatOne ? "repeat.1" : "repeat",
                            label: "循环模式", size: 17 * glyphScale,
                            width: slot, height: height,
                            active: player.repeatOne) {
                registerControlsActivity(); player.repeatOne.toggle()
            }
        }
    }

    private func transportButton(icon: String, label: String, size: CGFloat,
                                 width: CGFloat, height: CGFloat,
                                 active: Bool = false,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: width, height: height)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(active ? AnyShapeStyle(onDarkGlassFill)
                                     : AnyShapeStyle(Color.clear))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(active ? AnyShapeStyle(glassRim)
                                                 : AnyShapeStyle(Color.clear), lineWidth: 0.5))
                        .frame(width: min(width, size + 16), height: min(height, size + 12))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(TransportButtonStyle(diameter: min(width, height, size + 16)))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: active)
        .accessibilityLabel(label)
        .accessibilityValue(active ? "已开启" : "")
    }

    private var volumeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 13)).accessibilityHidden(true)
            SystemVolumeSlider()
                .frame(maxWidth: .infinity).frame(height: 32)
                .layoutPriority(1)
                .accessibilityLabel("音量")
        }
        .foregroundStyle(.white.opacity(0.6))
    }

    private var utilityBar: some View {
        HStack(spacing: 0) {
            RoutePicker().frame(width: 44, height: 44)
                .accessibilityLabel("隔空播放")
                .layoutPriority(-1)
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                utilityButton("歌曲评论", icon: "text.bubble", selected: panel == .comments) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = panel == .comments ? .lyrics : .comments
                    }
                }
                utilityButton("待播清单", icon: "list.bullet", selected: panel == .queue) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = panel == .queue ? .lyrics : .queue
                    }
                }
                utilityButton("歌词", icon: "quote.bubble",
                              selected: panel == .lyrics && showLyrics) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        if panel == .lyrics {
                            showLyrics.toggle()
                        } else {
                            panel = .lyrics
                            showLyrics = true
                        }
                    }
                    registerControlsActivity()
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func utilityButton(_ label: String, icon: String, selected: Bool,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(selected ? .white : .white.opacity(0.6))
                .frame(width: 44, height: 44)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(onDarkGlassFill)
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(glassRim, lineWidth: 0.5))
                            .padding(4)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: selected)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func timeText(_ s: Double) -> String {
        let v = s.isFinite ? max(Int(min(s, 86400)), 0) : 0
        return String(format: "%d:%02d", v / 60, v % 60)
    }
}

private struct TransportButtonStyle: ButtonStyle {
    var diameter: CGFloat = 44
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
            .background {
                Circle()
                    .fill(Color.white.opacity(configuration.isPressed ? 0.1 : 0))
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            }
            .animation(reduceMotion ? nil
                : .easeOut(duration: configuration.isPressed ? 0.1 : 0.24),
                value: configuration.isPressed)
    }
}

// Online update: ask GitHub for the newest published release of
// lauranthao/Soda and compare it with the running build. A release
// tag may carry a plain version (v0.1.1), a build number
// (v0.1.0-build110) or both; whichever parts are present take part
// in the comparison, so a same-version rebuild still counts.
struct SodaUpdate {
    let versionLabel: String
    let notes: String?
    let downloadURL: URL
    let releaseURL: URL
}

enum SodaUpdateChecker {
    static let websiteURL = URL(string: "https://lauranthao.github.io/Soda/")!
    static let repositoryURL = URL(string: "https://github.com/lauranthao/Soda")!
    private static let latestReleaseURL =
        URL(string: "https://api.github.com/repos/lauranthao/Soda/releases/latest")!

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }
    static var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browserDownloadURL: URL
            enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
            }
        }
        let tagName: String
        let name: String?
        let body: String?
        let htmlURL: URL
        let assets: [Asset]
        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name, body, assets
            case htmlURL = "html_url"
        }
    }

    enum CheckError: LocalizedError {
        case noRelease
        case badResponse(Int)
        var errorDescription: String? {
            switch self {
            case .noRelease: return "还没有发布过发行版。"
            case .badResponse(let code): return "GitHub 返回了 \(code)，稍后再试。"
            }
        }
    }

    /// Returns the newer release, or nil when already up to date.
    static func check() async throws -> SodaUpdate? {
        var request = URLRequest(url: latestReleaseURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Soda/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            if http.statusCode == 404 { throw CheckError.noRelease }
            throw CheckError.badResponse(http.statusCode)
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard isNewer(tag: release.tagName) else { return nil }
        let package = release.assets.first { $0.name.lowercased().hasSuffix(".ipa") }
        let notes = release.body?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return SodaUpdate(
            versionLabel: release.name?.isEmpty == false ? release.name! : release.tagName,
            notes: notes?.isEmpty == true ? nil : notes,
            downloadURL: package?.browserDownloadURL ?? release.htmlURL,
            releaseURL: release.htmlURL)
    }

    private static func isNewer(tag: String) -> Bool {
        let lowered = tag.lowercased()
        let releaseBuild = firstNumber(in: lowered, pattern: #"build[-_ ]?(\d+)"#)
        let currentBuildNumber = Int(currentBuild) ?? 0
        if let core = versionCore(in: lowered) {
            let current = versionCore(in: currentVersion) ?? [0, 0, 0]
            if core != current { return core.lexicographicallyPrecedes(current) == false }
            // Same version: only a higher build number is an update.
            guard let releaseBuild else { return false }
            return releaseBuild > currentBuildNumber
        }
        if let releaseBuild { return releaseBuild > currentBuildNumber }
        // Unrecognised tag shape: surface it rather than hide a release.
        return lowered != "v\(currentVersion)" && lowered != currentVersion
    }

    private static func versionCore(in text: String) -> [Int]? {
        guard let match = firstMatch(in: text, pattern: #"(\d+)\.(\d+)(?:\.(\d+))?"#) else {
            return nil
        }
        var parts = [match[1], match[2]].compactMap { $0.flatMap(Int.init) }
        parts.append(match.count > 3 ? (match[3].flatMap(Int.init) ?? 0) : 0)
        return parts
    }

    private static func firstNumber(in text: String, pattern: String) -> Int? {
        firstMatch(in: text, pattern: pattern)?[1].flatMap(Int.init)
    }

    private static func firstMatch(in text: String, pattern: String) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }
        return (0..<match.numberOfRanges).map { index in
            let range = match.range(at: index)
            guard range.location != NSNotFound,
                  let swiftRange = Range(range, in: text) else { return nil }
            return String(text[swiftRange])
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var player: Player
    @Environment(\.openURL) private var openURL
    @State private var message: String?
    @State private var checkingUpdate = false
    @State private var availableUpdate: SodaUpdate?
    @State private var updatingSource = false
    @State private var checkingLines = false
    @State private var lineResults: [NativeLine: NativeLineProbeResult] = [:]
    @State private var lastSourceUpdate: Date? = NativeSourceProvider.lastConfigurationUpdate
    @State private var sourceConfig: NativeSourceConfig = .current
    @State private var expandedSections: Set<String> = ["音质", "播放", "外观"]
    @State private var showCarMode = false
    @State private var exportURL: URL?
    @State private var showExportShare = false
    @AppStorage("showTranslation") private var showTranslation = true
    @AppStorage("showRomaji") private var showRomaji = true
    @AppStorage("offlineMode") private var offlineMode = false
    @AppStorage("soda.weeklyReport") private var weeklyReport = false
    @ObservedObject private var ambientTheme = AmbientTheme.shared
    @AppStorage("soda.lyricFontScale") private var lyricFontScale = 1.0
    @AppStorage("soda.playerStyle") private var playerStyleRaw = PlayerStyle.classic.rawValue
    private func sectionBinding(_ name: String) -> Binding<Bool> {
        Binding(get: { expandedSections.contains(name) },
                set: { if $0 { expandedSections.insert(name) } else { expandedSections.remove(name) } })
    }
    private func sectionLabel(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(LinearGradient(colors: [sodaLight, sodaMuted],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(title).font(.headline)
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("音质")) {
                    Picker("播放音质", selection: Binding(
                        get: { player.quality },
                        set: { player.setQuality($0) })) {
                        ForEach(Quality.allCases) { q in Text(q.name).tag(q) }
                    }
                    Picker("下载音质", selection: $player.downloadQuality) {
                        ForEach(Quality.allCases) { q in Text(q.name).tag(q) }
                    }
                    Text("这首歌拿不到所选音质时自动降到能播的档，不会把低档冒充高档。")
                        .font(.caption).foregroundStyle(.secondary)
                    } label: {
                        sectionLabel("音质", "waveform")
                    }
                }
                .ambientCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("播放")) {
                    Toggle("AutoMix 交叉淡化", isOn: $player.autoMix).controlSize(.small)
                    Toggle("动态封面（播放页 + 锁屏）", isOn: $player.dynamicCover).controlSize(.small)
                    Toggle("锁屏显示歌词", isOn: $player.lockLyrics).controlSize(.small)
                    Toggle("音量均衡", isOn: $player.loudnessNormalize).controlSize(.small)
                    Toggle("歌词翻译", isOn: $showTranslation).controlSize(.small)
                    Toggle("歌词罗马音", isOn: $showRomaji).controlSize(.small)
                    Menu {
                        Button("15 分钟") { player.setSleep(minutes: 15) }
                        Button("30 分钟") { player.setSleep(minutes: 30) }
                        Button("60 分钟") { player.setSleep(minutes: 60) }
                        Button("播完这首停") { player.setSleepAfterCurrent() }
                        if player.sleepLabel != nil {
                            Button("取消定时", role: .destructive) { player.clearSleep() }
                        }
                    } label: {
                        HStack {
                            Text("睡眠定时").foregroundStyle(.primary)
                            Spacer()
                            Text(player.sleepLabel ?? "关").foregroundStyle(.secondary)
                        }
                    }
                    } label: {
                        sectionLabel("播放", "play.circle.fill")
                    }
                }
                .ambientCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("外观")) {
                    Picker("播放器样式", selection: $playerStyleRaw) {
                        ForEach(PlayerStyle.allCases) { style in
                            Text(style.name).tag(style.rawValue)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("环境色强度")
                            Spacer()
                            Text(ambientTheme.intensity < 0.01 ? "关" : "\(Int(ambientTheme.intensity * 100))%")
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                        Slider(value: $ambientTheme.intensity, in: 0...1, step: 0.05) {
                            Text("环境色强度")
                        } minimumValueLabel: {
                            Text("关").font(.caption).foregroundStyle(.secondary)
                        } maximumValueLabel: {
                            Text("强").font(.caption).foregroundStyle(.secondary)
                        }
                        Text("整页淡色渐变跟着正在播放歌曲的封面变色，拉到最左关闭。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("歌词字号")
                            Spacer()
                            Text("\(Int(lyricFontScale * 100))%")
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                        Slider(value: $lyricFontScale, in: 0.8...1.6, step: 0.05) {
                            Text("歌词字号")
                        } minimumValueLabel: {
                            Text("小").font(.caption).foregroundStyle(.secondary)
                        } maximumValueLabel: {
                            Text("大").font(.caption).foregroundStyle(.secondary)
                        }
                        Text("歌词预览这一行")
                            .font(.system(size: 20 * lyricFontScale, weight: .bold))
                            .lineLimit(1)
                    }
                    } label: {
                        sectionLabel("外观", "paintpalette.fill")
                    }
                }
                .ambientCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("音效")) {
                    Picker("均衡器", selection: $player.eqPreset) {
                        ForEach(EQPreset.allCases) { preset in Text(preset.name).tag(preset) }
                    }
                    } label: {
                        sectionLabel("音效", "slider.horizontal.3")
                    }
                }
                .ambientCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("解析服务")) {
                    Button {
                        updateSource()
                    } label: {
                        HStack {
                            Text(updatingSource ? "更新中…" : "更新线路配置")
                            Spacer()
                            if updatingSource { ProgressView() }
                        }
                    }.disabled(updatingSource)
                    HStack {
                        Text("配置版本").foregroundStyle(.secondary)
                        Spacer()
                        Text("v\(sourceConfig.version)").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("同歌匹配容差").foregroundStyle(.secondary)
                        Spacer()
                        Text("\(sourceConfig.matchTier1Seconds) 秒 / \(sourceConfig.matchTier2Seconds) 秒")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("歌手匹配").foregroundStyle(.secondary)
                        Spacer()
                        Text(sourceConfig.artistMode == "exact" ? "精确" : "任一名").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("竞速对冲").foregroundStyle(.secondary)
                        Spacer()
                        Text("\(sourceConfig.hedgeFastMS)/\(sourceConfig.hedgeNormalMS)ms").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("下一首预解析").foregroundStyle(.secondary)
                        Spacer()
                        Text("提前 \(sourceConfig.preresolveLeadSeconds) 秒").foregroundStyle(.secondary)
                    }
                    if let lastSourceUpdate {
                        HStack {
                            Text("上次更新").foregroundStyle(.secondary)
                            Spacer()
                            Text(lastSourceUpdate.formatted(date: .abbreviated, time: .shortened))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button {
                        checkLines()
                    } label: {
                        HStack {
                            Text(checkingLines ? "检测中…" : "检测线路")
                            Spacer()
                            if checkingLines { ProgressView() }
                        }
                    }.disabled(checkingLines)
                    Text("检测的是固定测试歌能不能拿到播放地址和耗时，不代表每首歌都能播；不通时下面写明原因。")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(NativeLine.allCases) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(line.displayName)
                                Spacer()
                                if let result = lineResults[line] {
                                    Text(result.isReachable ? "测试歌通 \(result.milliseconds)ms" : "测试歌不通 \(result.milliseconds)ms")
                                        .foregroundStyle(result.isReachable ? .green : .red)
                                } else {
                                    Text(checkingLines ? "检测中" : "未检测")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if let result = lineResults[line], !result.isReachable {
                                Text(result.displayReason)
                                    .font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    } label: {
                        sectionLabel("解析服务", "antenna.radiowaves.left.and.right")
                    }
                }
                .ambientCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("通用")) {
                    NavigationLink {
                        StorageSpaceView()
                    } label: {
                        Label("存储空间", systemImage: "internaldrive")
                    }
                    Button { showCarMode = true } label: {
                        Label("车载模式", systemImage: "car.fill")
                    }
                    Toggle("离线模式", isOn: $offlineMode).controlSize(.small)
                    Toggle("听歌周报推送（每周一）", isOn: $weeklyReport).controlSize(.small)
                        .onChange(of: weeklyReport) { on in
                            if on { Library.shared.scheduleWeeklyReport() }
                            else { Library.shared.cancelWeeklyReport() }
                        }
                    Button { exportBackup() } label: {
                        Label("导出歌单数据", systemImage: "square.and.arrow.up")
                    }
                    Button { pickBackupFile() } label: {
                        Label("导入歌单数据", systemImage: "square.and.arrow.down")
                    }
                    Text("导出包含我喜欢、本地歌单、最近播放和听歌记录，存成文件换手机也不丢。导入是合并去重，不覆盖现有数据。")
                        .font(.caption).foregroundStyle(.secondary)
                    } label: {
                        sectionLabel("通用", "gearshape.fill")
                    }
                }
                .ambientCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("关于")) {
                    HStack {
                        Text("Soda"); Spacer()
                        Text("\(SodaUpdateChecker.currentVersion) (\(SodaUpdateChecker.currentBuild))")
                            .foregroundStyle(.secondary)
                    }
                    HStack { Text("发行人"); Spacer(); Text("HAo Studio").foregroundStyle(.secondary) }
                    Link(destination: SodaUpdateChecker.websiteURL) {
                        HStack {
                            Text("官网"); Spacer()
                            Text("lauranthao.github.io/Soda")
                                .font(.subheadline).foregroundStyle(.secondary)
                                .lineLimit(1)
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                    Link(destination: SodaUpdateChecker.repositoryURL) {
                        HStack {
                            Text("GitHub"); Spacer()
                            Text("github.com/lauranthao/Soda")
                                .font(.subheadline).foregroundStyle(.secondary)
                                .lineLimit(1)
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                    Button {
                        checkForUpdate()
                    } label: {
                        HStack {
                            Label("检查更新", systemImage: "arrow.down.circle")
                            Spacer()
                            if checkingUpdate { ProgressView() }
                        }
                    }.disabled(checkingUpdate)
                    if let availableUpdate {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("新版本 \(availableUpdate.versionLabel)")
                                .font(.headline)
                            if let notes = availableUpdate.notes, !notes.isEmpty {
                                Text(notes)
                                    .font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(6)
                            }
                            HStack(spacing: 12) {
                                Button {
                                    openURL(availableUpdate.downloadURL)
                                } label: {
                                    Label("下载更新", systemImage: "arrow.down.to.line")
                                        .font(.body.weight(.semibold))
                                }
                                Button("查看发行页") {
                                    openURL(availableUpdate.releaseURL)
                                }
                            }
                            Text("下载后用 TrollStore 或自签工具安装，覆盖旧版即可，歌单和喜欢不会丢。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    Text("无登录，歌单和喜欢都存在本机。")
                        .font(.caption).foregroundStyle(.secondary)
                    } label: {
                        sectionLabel("关于", "info.circle.fill")
                    }
                }
                .ambientCardRow()
            }
            .ambientBackground()
            .tint(sodaMuted)
            .animation(.easeInOut(duration: 0.25), value: expandedSections)
            .sheet(isPresented: $showExportShare) {
                VStack(spacing: 18) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 40)).foregroundStyle(sodaColor)
                    Text("歌单备份已生成").font(.headline)
                    Text(exportURL?.lastPathComponent ?? "")
                        .font(.caption).foregroundStyle(.secondary)
                    if let exportURL {
                        ShareLink(item: exportURL,
                                  preview: SharePreview("Soda 歌单备份")) {
                            Label("保存或分享备份文件", systemImage: "square.and.arrow.up")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity).frame(height: 50)
                                .foregroundStyle(.white)
                                .background(sodaGradient, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Button("关闭") { showExportShare = false }
                }
                .padding(24)
                .presentationDetents([.medium])
            }
            .fullScreenCover(isPresented: $showCarMode) {
                CarModeView().environmentObject(player).environmentObject(Library.shared)
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
            .background {
                Color.clear
                    .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                        Button("好") { message = nil }
                    } message: { Text(message ?? "") }
            }
        }
    }
    private func exportBackup() {
        do {
            exportURL = try Library.shared.exportBackupFile()
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "soda.lastBackupExport")
            showExportShare = true
        } catch {
            message = "导出失败：\(error.localizedDescription)"
        }
    }
    // Same route as local audio import: the system picker copies the
    // file into the sandbox first (iCloud files included). The SwiftUI
    // fileImporter stacked with the share sheet, car-mode cover and
    // alert on this page swallowed the pick, so the backup never read.
    private func pickBackupFile() {
        LocalAudioPicker.present(types: [.json, .plainText, .data],
                                 multiple: false) { urls in
            guard let url = urls.first else { return }
            Task { @MainActor in
                // Let the picker finish dismissing before the alert,
                // or the result dialog is swallowed with it.
                try? await Task.sleep(nanoseconds: 400_000_000)
                do {
                    let data = try Data(contentsOf: url)
                    let outcome = try Library.shared.importBackup(data: data)
                    message = outcome.summary
                } catch {
                    message = "导入失败：\(error.localizedDescription)"
                }
            }
        }
    }
    private func checkForUpdate() {
        checkingUpdate = true
        Task {
            do {
                if let update = try await SodaUpdateChecker.check() {
                    availableUpdate = update
                } else {
                    availableUpdate = nil
                    message = "已是最新版（\(SodaUpdateChecker.currentVersion) build \(SodaUpdateChecker.currentBuild)）。"
                }
            } catch {
                message = "检查更新失败：\(error.localizedDescription)"
            }
            checkingUpdate = false
        }
    }
    private func updateSource() {
        updatingSource = true
        Task {
            do {
                let update = try await NativeSourceProvider.refreshConfiguration()
                lastSourceUpdate = update.updatedAt
                sourceConfig = update.config
                message = "已更新到配置 v\(update.config.version)，线路 \(update.lines.count) 条，匹配容差 \(update.config.matchTier1Seconds)/\(update.config.matchTier2Seconds) 秒"
                updatingSource = false
                checkLines()
                return
            } catch {
                message = "更新失败：\(error.localizedDescription)"
            }
            updatingSource = false
        }
    }
    private func checkLines() {
        checkingLines = true
        lineResults = [:]
        Task {
            await withTaskGroup(of: NativeLineProbeResult.self) { group in
                for line in NativeLine.allCases {
                    group.addTask { await NativeSourceProvider.probe(line: line) }
                }
                for await result in group {
                    lineResults[result.line] = result
                }
            }
            checkingLines = false
        }
    }
}

struct EmptyState: View {
    let title: String; let icon: String; var detail: String? = nil
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 38, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 88, height: 88)
                .background(sodaGradient, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.30), lineWidth: 0.5))
                .shadow(color: sodaColor.opacity(0.32), radius: 16, y: 8)
            Text(title).font(.title3.weight(.bold)).tracking(-0.3)
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 32)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ArtistView: View {
    let artist: ArtistHit
    @State private var songs: [Song] = []
    @State private var loading = true
    var body: some View {
        Group {
            if songs.isEmpty && loading {
                // Header paints immediately; songs stream in behind it.
                ScrollView {
                    VStack(spacing: 16) {
                        DetailHero(cover: artist.cover, title: artist.name,
                                   subtitle: artist.detail, circular: true) {
                            EmptyView()
                        }
                        ProgressView("加载歌曲")
                    }
                    .padding(.bottom, 110)
                }
            }
            else if songs.isEmpty { EmptyState(title: "暂无歌曲", icon: "person") }
            else {
                SongListView(title: artist.name, songs: songs, cover: artist.cover,
                             subtitle: artist.detail, circular: true,
                             loadingMore: loading)
            }
        }
        .ambientBackground()
        .navigationTitle(artist.name)
        .task(id: artist.id) {
            loading = true
            for await batch in SearchService.artistSongsStream(artist.id) {
                if Task.isCancelled { return }
                songs = batch.songs
                if batch.done { loading = false }
            }
            loading = false
        }
    }
}

struct AlbumView: View {
    let album: AlbumHit
    @State private var songs: [Song] = []
    @State private var loading = true
    var body: some View {
        Group {
            if loading { ProgressView("加载中") }
            else if songs.isEmpty { EmptyState(title: "暂无歌曲", icon: "square.stack") }
            else { SongListView(title: album.name, songs: songs, cover: album.cover, subtitle: album.artist, albumStyle: true) }
        }
        .ambientBackground()
        .navigationTitle(album.name)
        .task { songs = await SearchService.albumSongs(album.id); loading = false }
    }
}

struct PlaylistHitView: View {
    @EnvironmentObject var library: Library
    let hit: PlaylistHit
    @State private var songs: [Song] = []
    @State private var loading = true
    @State private var saved = false
    var body: some View {
        Group {
            if loading { ProgressView("加载中") }
            else if songs.isEmpty { EmptyState(title: "暂无歌曲", icon: "music.note.list") }
            else {
                VStack {
                    SongListView(title: hit.name, songs: songs, cover: hit.cover, subtitle: hit.detail)
                    Button(saved ? "已收藏到我的歌单" : "收藏到我的歌单") {
                        library.addPlaylist(name: hit.name, songs: songs); saved = true
                    }.disabled(saved).padding()
                }
            }
        }
        .ambientBackground()
        .navigationTitle(hit.name)
        .task {
            songs = (try? await SearchService.neteasePlaylist(hit.id))?.songs ?? []
            loading = false
        }
    }
}

struct CommentsView: View {
    @Environment(\.dismiss) var dismiss
    let song: Song
    @State private var comments: [SongComment] = []
    @State private var loading = true
    var body: some View {
        NavigationStack {
            Group {
                if loading { ProgressView("加载评论") }
                else if comments.isEmpty { EmptyState(title: "暂无评论", icon: "text.bubble") }
                else {
                    List(comments) { comment in
                        HStack(alignment: .top, spacing: 10) {
                            CoverImage(cover: comment.avatar)
                                .frame(width: 36, height: 36).clipped().clipShape(Circle())
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(comment.nickname).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Spacer()
                                    Label("\(comment.liked)", systemImage: "hand.thumbsup")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Text(comment.content).font(.body)
                                Text(comment.timeText).font(.caption).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 2)
                        .listRowBackground(Color.clear)
                    }.listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .ambientBackground()
            .navigationTitle("评论")
            .toolbar { Button("关闭") { dismiss() } }
            .task(id: song.id) {
                loading = true; comments = []
                let loaded = await SearchService.comments(for: song)
                if !Task.isCancelled { comments = loaded; loading = false }
            }
        }
    }
}

struct ReportView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var shareURL: URL?
    @State private var posterCover: UIImage?

    private var maxArtistCount: Int { library.topArtists.first?.1 ?? 1 }
    private var maxSongCount: Int { library.topSongs.first?.count ?? 1 }
    private var distinctSongs: Int { library.stats.count }
    private var distinctArtists: Int { Set(library.stats.map { $0.song.artist }).count }
    private var topCover: String? { library.topSongs.first?.song.cover }
    private var todayText: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"; return f.string(from: Date())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                PageTitleHeader(title: "听歌报告")
                heroCard
                shareButton
                statGrid
                if !library.topArtists.isEmpty { artistsSection }
                if !library.topSongs.isEmpty { songsSection }
                if library.totalPlays == 0 { emptyCard }
                Text("数据只保存在这台手机上")
                    .font(.caption).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 4)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, 8)
            .padding(.bottom, 110)
        }
        .ambientBackground()
        .navigationTitle("听歌报告")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let shareURL {
                    ShareLink(item: shareURL) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
        }
        .task(id: shareKey) { await renderShareImage() }
    }

    private var shareKey: String {
        "\(library.totalPlays)-\(library.todayCount)-\(library.liked.count)-\(library.topSongs.first?.song.id ?? "none")-\(library.topArtists.first?.0 ?? "none")"
    }

    @ViewBuilder
    private var shareButton: some View {
        if let shareURL {
            ShareLink(item: shareURL,
                      preview: SharePreview("Soda 听歌报告")) {
                Label("分享报告图片", systemImage: "square.and.arrow.up")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .foregroundStyle(.white)
                    .background(sodaGradient, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.5))
                    .shadow(color: sodaColor.opacity(0.3), radius: 14, y: 6)
            }
            .buttonStyle(.plain)
        } else {
            HStack(spacing: 8) {
                ProgressView()
                Text("正在生成分享图片").font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity).frame(height: 54)
            .foregroundStyle(.secondary)
            .background(Color.primary.opacity(0.05), in: Capsule())
        }
    }

    @MainActor
    private func renderShareImage() async {
        posterCover = await CoverCache.shared.image(for: topCover)
        let totalMinutes = library.stats.reduce(0) {
            $0 + $1.count * max($1.song.durationMS / 60000, 1)
        }
        let poster = ReportPosterView(
            dateText: todayText,
            totalMinutes: totalMinutes,
            totalPlays: library.totalPlays,
            distinctSongs: distinctSongs,
            distinctArtists: distinctArtists,
            likedCount: library.liked.count,
            topSongs: library.topSongs.prefix(3).map {
                ReportPosterView.TopEntry(title: $0.song.name, subtitle: $0.song.artist, plays: $0.count)
            },
            topArtists: library.topArtists.prefix(3).map {
                ReportPosterView.TopEntry(title: $0.0, subtitle: "", plays: $0.1)
            },
            cover: posterCover)
        let renderer = ImageRenderer(content: poster)
        renderer.scale = 3
        guard let image = renderer.uiImage, let data = image.pngData() else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Soda听歌报告.png")
        do {
            try data.write(to: url, options: .atomic)
            shareURL = url
        } catch {
            shareURL = nil
        }
    }

    // Hero: blurred top cover under accent gradient, big total.
    private var heroCard: some View {
        ZStack(alignment: .bottomLeading) {
            CoverImage(cover: topCover)
                .frame(height: 210).clipped()
                .blur(radius: 36).saturation(1.4)
                .overlay(sodaGradient.opacity(0.72))
                .overlay(LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.45)],
                                        startPoint: .top, endPoint: .bottom))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "chart.bar.fill").font(.caption.weight(.bold))
                    Text(todayText).font(.footnote.weight(.semibold))
                }
                .foregroundStyle(.white.opacity(0.85))
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(library.totalPlays)")
                        .font(.system(size: 64, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("首累计播放").font(.headline)
                }
                .foregroundStyle(.white)
                Text(library.totalPlays == 0
                     ? "播几首歌，这里就会有你的听歌报告"
                     : "听过 \(distinctSongs) 首歌 · \(distinctArtists) 位歌手 · 今日 \(library.todayCount) 首")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.88))
                    .lineLimit(2)
            }
            .padding(20)
        }
        .frame(height: 210)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
        .shadow(color: sodaColor.opacity(0.35), radius: 22, y: 10)
    }

    private var statGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12)], spacing: 12) {
            statCard(icon: "play.circle.fill", color: sodaColor,
                     value: library.todayCount, unit: "首", label: "今日播放")
            statCard(icon: "heart.fill", color: .pink,
                     value: library.liked.count, unit: "首", label: "我喜欢的音乐")
            statCard(icon: "arrow.down.circle.fill", color: .blue,
                     value: library.downloads.count, unit: "首", label: "已下载 / 本地")
            statCard(icon: "music.note.list", color: .orange,
                     value: library.playlists.count, unit: "个", label: "我的歌单")
        }
    }

    private func statCard(icon: String, color: Color, value: Int, unit: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(color, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .shadow(color: color.opacity(0.35), radius: 8, y: 4)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(value)").font(.title.bold()).monospacedDigit()
                Text(unit).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            }
            Text(label).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
    }

    private var artistsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SodaSectionHeader(title: "最常听歌手", subtitle: "按播放次数")
            VStack(spacing: 18) {
                ForEach(Array(library.topArtists.enumerated()), id: \.offset) { index, item in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            rankBadge(index)
                            Text(item.0).font(.body.weight(.semibold)).tracking(-0.2).lineLimit(1)
                            Spacer()
                            Text("\(item.1) 次").font(.footnote.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.07))
                                Capsule().fill(sodaGradient)
                                    .frame(width: max(10, geo.size.width * CGFloat(item.1) / CGFloat(max(maxArtistCount, 1))))
                            }
                        }
                        .frame(height: 8)
                        .padding(.leading, 40)
                    }
                }
            }
            .padding(18)
            .background(Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
        }
    }

    private var songsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SodaSectionHeader(title: "最常听歌曲", subtitle: "点一首直接播放")
            VStack(spacing: 0) {
                ForEach(Array(library.topSongs.enumerated()), id: \.element.song.id) { index, stat in
                    Button {
                        player.play(stat.song, in: library.topSongs.map { $0.song })
                    } label: {
                        HStack(spacing: 12) {
                            rankBadge(index)
                            CoverView(song: stat.song, size: SodaLayout.trackArtwork)
                                .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(stat.song.name).font(.body.weight(.semibold)).tracking(-0.2)
                                    .foregroundStyle(player.current?.id == stat.song.id ? sodaColor : .primary)
                                    .lineLimit(1)
                                Text(stat.song.artist).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.primary.opacity(0.07))
                                        Capsule().fill(sodaGradient)
                                            .frame(width: max(8, geo.size.width * CGFloat(stat.count) / CGFloat(max(maxSongCount, 1))))
                                    }
                                }
                                .frame(height: 5)
                            }
                            Spacer(minLength: 4)
                            VStack(alignment: .trailing, spacing: 3) {
                                if player.current?.id == stat.song.id {
                                    Image(systemName: "waveform")
                                        .font(.caption.weight(.bold)).foregroundStyle(sodaColor)
                                }
                                Text("\(stat.count) 次")
                                    .font(.footnote.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if index < library.topSongs.count - 1 {
                        Divider().padding(.leading, 92)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
        }
    }

    private func rankBadge(_ index: Int) -> some View {
        Text("\(index + 1)")
            .font(.footnote.weight(.bold).monospacedDigit())
            .foregroundStyle(index < 3 ? .white : .secondary)
            .frame(width: 28, height: 28)
            .background {
                if index == 0 { Circle().fill(Color.orange) }
                else if index == 1 { Circle().fill(Color.gray) }
                else if index == 2 { Circle().fill(Color.brown) }
                else { Circle().fill(Color.primary.opacity(0.07)) }
            }
    }

    private var emptyCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "music.note")
                .font(.title.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(sodaGradient, in: Circle())
                .shadow(color: sodaColor.opacity(0.35), radius: 14, y: 6)
            Text("还没有听歌记录").font(.headline)
            Text("去搜索一首喜欢的歌，报告会自动生成")
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30).padding(.horizontal, 20)
        .background(Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
    }
}

// Shareable listening-report card, same layout as HAo Music:
// 360x640, cover header, big minutes, four stats, ranked lists.
struct ReportPosterView: View {
    struct TopEntry {
        let title: String
        let subtitle: String
        let plays: Int
    }
    let dateText: String
    let totalMinutes: Int
    let totalPlays: Int
    let distinctSongs: Int
    let distinctArtists: Int
    let likedCount: Int
    let topSongs: [TopEntry]
    let topArtists: [TopEntry]
    let cover: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Group {
                    if let cover {
                        Image(uiImage: cover).resizable().scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.white.opacity(0.12))
                            .overlay {
                                Image(systemName: "music.note")
                                    .font(.title2)
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                    }
                }
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(0.28), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 8)

                VStack(alignment: .leading, spacing: 4) {
                    Text("听歌报告")
                        .font(.caption.weight(.semibold)).tracking(1.2)
                        .foregroundStyle(.white.opacity(0.55))
                    Text("全部时间")
                        .font(.title3.weight(.bold)).tracking(-0.4)
                        .foregroundStyle(.white)
                    Text(dateText)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                }
            }

            Text("\(totalMinutes) 分钟")
                .font(.system(size: 48, weight: .bold, design: .rounded))
                .tracking(-1).monospacedDigit()
                .foregroundStyle(.white)

            HStack(spacing: 0) {
                posterStat(value: totalPlays, label: "次播放")
                posterStat(value: distinctSongs, label: "首歌")
                posterStat(value: distinctArtists, label: "位歌手")
                posterStat(value: likedCount, label: "我喜欢")
            }
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.28), lineWidth: 0.5))

            if !topSongs.isEmpty { topSection(title: "最常听的歌曲", entries: topSongs) }
            if !topArtists.isEmpty { topSection(title: "最常听的歌手", entries: topArtists) }
            if totalPlays == 0 {
                Text("播几首歌，这里就会有你的听歌报告")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Capsule().fill(sodaGradient).frame(width: 28, height: 4)
                Text("Soda")
                    .font(.caption.weight(.semibold)).tracking(0.6)
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(24)
        .frame(width: 360, height: 640, alignment: .topLeading)
        .background {
            ZStack {
                LinearGradient(colors: [sodaDeep, Color.black.opacity(0.85)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if let cover {
                    Image(uiImage: cover).resizable().scaledToFill()
                        .blur(radius: 24).opacity(0.4)
                }
                Color.black.opacity(0.25)
            }
            .frame(width: 360, height: 640)
            .clipped()
        }
    }

    private func posterStat(value: Int, label: String) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
                .tracking(-0.3).foregroundStyle(.white)
            Text(label).font(.caption).foregroundStyle(.white.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
    }

    private func topSection(title: String, entries: [TopEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold)).tracking(-0.2)
                .foregroundStyle(.white.opacity(0.75))
            ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                HStack(spacing: 10) {
                    Text("\(index + 1)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(sodaGradient, in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.28), lineWidth: 0.5))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white).lineLimit(1)
                        if !entry.subtitle.isEmpty {
                            Text(entry.subtitle)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Text("\(entry.plays) 次")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                        .monospacedDigit()
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(.white.opacity(0.28), lineWidth: 0.5))
    }
}

// MARK: - 存储空间

/// Same shape as the HAoMusic storage page: device capacity bar,
/// app total, then one row per category with its size and a
/// trailing clear button. Downloads clear separately and never
/// ride along with the one-tap cache clear; liked songs and
/// playlists (soda-library.json) are never touched.
struct StorageSpaceView: View {
    @State private var sizes: [String: Int64] = [:]
    @State private var deviceUsed: Int64 = 0
    @State private var deviceTotal: Int64 = 0
    @State private var pendingClear: String?
    @State private var clearing = false

    private var cachesDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }
    private var documentsDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    private var categories: [(key: String, title: String, icon: String, dir: URL?)] {
        [
            ("covers", "封面缓存", "photo.on.rectangle", cachesDir.appendingPathComponent("covers", isDirectory: true)),
            ("dynamic", "动态封面缓存", "play.rectangle", cachesDir.appendingPathComponent("dynamic-cover", isDirectory: true)),
            ("other", "其他缓存", "tray", nil),
            ("downloads", "已下载", "arrow.down.circle", documentsDir.appendingPathComponent("Downloads", isDirectory: true)),
            ("appdata", "应用数据", "internaldrive", nil),
        ]
    }
    private var appBytes: Int64 { sizes.values.reduce(0, +) }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")
                            .font(.headline)
                        Spacer()
                        Text("已用 \(format(deviceUsed))，共 \(format(deviceTotal))")
                            .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.2))
                            if deviceTotal > 0 {
                                Capsule().fill(Color.accentColor)
                                    .frame(width: geo.size.width * CGFloat(min(1, Double(deviceUsed) / Double(deviceTotal))))
                            }
                        }
                    }
                    .frame(height: 8)
                }
                .padding(.vertical, 4)
                HStack {
                    Text("Soda 占用")
                    Spacer()
                    Text(format(appBytes)).fontWeight(.semibold).monospacedDigit()
                }
                ForEach(categories, id: \.key) { category in
                    HStack(spacing: 12) {
                        Label(category.title, systemImage: category.icon)
                        Spacer()
                        Text(format(sizes[category.key] ?? 0))
                            .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                        if category.key != "appdata" {
                            Button("清除") { pendingClear = category.key }
                                .buttonStyle(.plain)
                                .font(.subheadline)
                                .foregroundStyle(.red)
                                .disabled(clearing || (sizes[category.key] ?? 0) == 0)
                        }
                    }
                }
                Button(role: .destructive) { pendingClear = "allcache" } label: {
                    Text("清理全部缓存")
                }
                .disabled(clearing || cacheBytes == 0)
            } header: {
                Text("存储空间")
            } footer: {
                Text("清理全部缓存只删封面、动态封面和其他缓存，已下载的歌曲、我喜欢的音乐和歌单不受影响。已下载单独清除。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .ambientCardRow()
        }
        .ambientBackground()
        .navigationTitle("存储空间")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .alert("清除？", isPresented: Binding(get: { pendingClear != nil }, set: { if !$0 { pendingClear = nil } })) {
            Button("清除", role: .destructive) {
                if let key = pendingClear { clear(key) }
                pendingClear = nil
            }
            Button("取消", role: .cancel) { pendingClear = nil }
        } message: {
            Text(pendingClear == "downloads"
                 ? "清除已下载的歌曲文件，我喜欢的音乐和歌单记录保留。"
                 : "清除缓存，已下载的歌曲不受影响。")
        }
    }

    private var cacheBytes: Int64 {
        (sizes["covers"] ?? 0) + (sizes["dynamic"] ?? 0) + (sizes["other"] ?? 0)
    }
    private func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
    private func reload() async {
        let caches = cachesDir, documents = documentsDir
        let result = await Task.detached(priority: .utility) { () -> ([String: Int64], Int64, Int64) in
            func size(of url: URL) -> Int64 {
                var total: Int64 = 0
                let keys: [URLResourceKey] = [.fileSizeKey, .isDirectoryKey]
                if let enumerator = FileManager.default.enumerator(
                    at: url, includingPropertiesForKeys: keys) {
                    for case let file as URL in enumerator {
                        let values = try? file.resourceValues(forKeys: Set(keys))
                        if values?.isDirectory != true { total += Int64(values?.fileSize ?? 0) }
                    }
                }
                return total
            }
            let covers = size(of: caches.appendingPathComponent("covers", isDirectory: true))
            let dynamic = size(of: caches.appendingPathComponent("dynamic-cover", isDirectory: true))
            let other = max(0, size(of: caches) - covers - dynamic)
            let downloads = size(of: documents.appendingPathComponent("Downloads", isDirectory: true))
            let library = size(of: documents.appendingPathComponent("soda-library.json"))
            let values = try? documents.resourceValues(forKeys: [
                .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
            let total = Int64(values?.volumeTotalCapacity ?? 0)
            let available = values?.volumeAvailableCapacityForImportantUsage ?? 0
            return (["covers": covers, "dynamic": dynamic, "other": other,
                     "downloads": downloads, "appdata": library],
                    max(0, total - available), total)
        }.value
        sizes = result.0
        deviceUsed = result.1
        deviceTotal = result.2
    }
    private func clear(_ key: String) {
        clearing = true
        let targets: [URL]
        switch key {
        case "allcache":
            targets = categories.filter { ["covers", "dynamic"].contains($0.key) }.compactMap(\.dir)
        case "other":
            targets = []
        default:
            targets = categories.first { $0.key == key }?.dir.map { [$0] } ?? []
        }
        let caches = cachesDir
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            if key == "other" || key == "allcache" {
                let keep = ["covers", "dynamic-cover"]
                for item in (try? fm.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil)) ?? []
                where !keep.contains(item.lastPathComponent) {
                    try? fm.removeItem(at: item)
                }
                URLCache.shared.removeAllCachedResponses()
            }
            for dir in targets {
                for item in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
                    try? fm.removeItem(at: item)
                }
            }
            await MainActor.run {
                if key == "downloads" { Library.shared.clearDownloadRecords() }
                clearing = false
                Task { await reload() }
            }
        }
    }
}
