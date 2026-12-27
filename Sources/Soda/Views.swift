import SwiftUI
import UIKit
import QuartzCore
import AVKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers
import CoreImage
import PhotosUI


/// Non-blocking confirmation for actions that already
/// succeeded ("已设为下一首播放", "已下载"): a brief capsule
/// instead of a modal alert the listener must dismiss.
/// One slot app-wide: a new message replaces the old, the
/// same message repeated only extends its stay, so rapid
/// taps never stack or flash a queue of prompts.
@MainActor
final class SodaToastCenter: ObservableObject {
    static let shared = SodaToastCenter()
    @Published private(set) var text: String?
    private var generation = 0
    func show(_ message: String) {
        generation += 1
        let current = generation
        if text != message {
            withAnimation(.easeOut(duration: 0.22)) { text = message }
            UIAccessibility.post(notification: .announcement,
                                 argument: message)
        }
        SodaHaptics.light()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            guard current == generation else { return }
            withAnimation(.easeIn(duration: 0.2)) { text = nil }
        }
    }
}

struct SodaToastOverlay: View {
    @ObservedObject private var center = SodaToastCenter.shared
    @Environment(\.accessibilityReduceTransparency)
    private var reduceTransparency
    var body: some View {
        if let text = center.text {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(sodaAccentText)
                Text(text).lineLimit(2)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(reduceTransparency
                        ? AnyShapeStyle(Color(uiColor: .secondarySystemBackground))
                        : AnyShapeStyle(.ultraThinMaterial),
                        in: Capsule())
            .overlay(Capsule().strokeBorder(
                Color.primary.opacity(0.10),
                lineWidth: SodaElevation.hairline))
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
            .padding(.horizontal, 24)
            .transition(.move(edge: .bottom)
                .combined(with: .opacity))
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var network = NetworkMonitor.shared
    @ObservedObject private var themeStore = ThemeStore.shared
    @AppStorage("offlineMode") private var offlineMode = false
    private var offline: Bool { offlineMode || network.isOffline }
    @State private var showPlayer = false
    @Namespace private var playerTransition
    @State private var selectedTab = 2
    @AppStorage("soda.onboardingDone") private var onboardingDone = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// One sheet slot for onboarding and shared links, and
    /// one alert slot below: separate modifiers on the same
    /// view silently swallow whichever presentation loses.
    private enum RootSheet: Identifiable {
        case onboarding
        case deepLink(SodaDeepLink)
        var id: String {
            switch self {
            case .onboarding: return "onboarding"
            case .deepLink(let link): return "link-" + link.id
            }
        }
    }
    @State private var rootSheet: RootSheet?
    /// A shared link that arrived while the player cover was
    /// up; presented when the cover closes instead of being
    /// dropped under it.
    @State private var pendingLink: SodaDeepLink?
    @State private var scriptMessage: String?
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        tabInterface
        .background { ThemeBackground() }
        // Opaque bar: a translucent tab bar composites the
        // scrolling list under it every frame.
        .toolbarBackground(themeStore.palette.background, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .overlay(alignment: .top) {
            if let song = player.downloadSongs.values
                .sorted(by: { $0.id < $1.id })
                .first(where: { player.downloadProgress[$0.id] != nil }),
               let fraction = player.downloadProgress[song.id] {
                HStack(spacing: 8) {
                    if fraction >= 0 {
                        SodaProgressBar(fraction: fraction).frame(width: 70)
                        Text("下载中 \(Int(min(max(fraction, 0), 1) * 100))% · \(song.name)")
                    } else {
                        ProgressView().controlSize(.small)
                        Text("下载中… · \(song.name)")
                    }
                }
                .font(.caption.weight(.medium)).lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(reduceTransparency
                            ? AnyShapeStyle(themeStore.palette.card)
                            : AnyShapeStyle(.ultraThinMaterial),
                            in: Capsule())
                .overlay(Capsule().strokeBorder(
                    themeStore.palette.text.opacity(0.08),
                    lineWidth: SodaElevation.hairline))
                .shadow(color: .black.opacity(
                            SodaElevation.floatingShadowOpacity),
                        radius: SodaElevation.floatingShadowRadius,
                        y: SodaElevation.floatingShadowY)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("正在下载\(song.name)")
                .accessibilityValue(fraction >= 0
                    ? "\(Int(min(max(fraction, 0), 1) * 100))%"
                    : "正在获取下载进度")
            }
        }
        .modifier(MiniPlayerAccessory(showPlayer: $showPlayer,
                                      transition: playerTransition))
        .animation(SodaMotion.animation(reduceMotion: reduceMotion, kind: .emphasis), value: player.current != nil)
        .fullScreenCover(isPresented: $showPlayer) {
            playerCover
        }
        .overlay(alignment: .bottom) {
            SodaToastOverlay().padding(.bottom, 132)
        }
        .sheet(item: $rootSheet) { sheet in
            switch sheet {
            case .onboarding:
                OnboardingView().sodaBottomSheet(.large)
            case .deepLink(let link):
            switch link {
            case .artist(let hit):
                NavigationStack { ArtistView(artist: hit) }.sodaBottomSheet(.large)
            case .album(let hit):
                NavigationStack { AlbumView(album: hit) }.sodaBottomSheet(.large)
            case .playlist(let hit):
                NavigationStack { PlaylistHitView(hit: hit) }.sodaBottomSheet(.large)
            case .ownPlaylist(let list):
                NavigationStack { SharedPlaylistView(playlist: list) }.sodaBottomSheet(.large)
            case .song:
                EmptyView()
            }
            }
        }
        .onOpenURL { url in
            if url.isFileURL {
                importScriptFile(url)
                return
            }
            guard let link = SodaDeepLink.parse(url) else { return }
            openShared(link)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { checkClipboardShare() }
        }
        .onChange(of: showPlayer) { showing in
            if !showing, let pendingLink {
                self.pendingLink = nil
                rootSheet = .deepLink(pendingLink)
            }
        }
        // One alert slot, highest priority first; a lower
        // alert waits behind it instead of competing with it.
        .alert(rootAlertTitle, isPresented: Binding(
            get: { rootAlert != nil },
            set: { if !$0 { dismissRootAlert() } })) {
            if rootAlert == .playback {
                Button("一键换线") { player.switchSource() }
            }
            Button("好", role: .cancel) { dismissRootAlert() }
        } message: { Text(rootAlertMessage) }
        .onAppear {
            // First launch only: an existing library means this is
            // not a new user, never interrupt with the guide.
            if !onboardingDone {
                if library.liked.isEmpty, library.playlists.isEmpty,
                   library.recent.isEmpty, library.downloads.isEmpty {
                    rootSheet = .onboarding
                } else {
                    onboardingDone = true
                }
            }
            checkClipboardShare()
            if UserDefaults.standard.bool(forKey: "soda.weeklyReport") {
                library.scheduleWeeklyReport()
            }
        }
    }

    private enum RootAlert: Equatable {
        case script, save, playback
    }
    private var rootAlert: RootAlert? {
        if scriptMessage != nil { return .script }
        if library.saveError != nil { return .save }
        if player.error != nil && !showPlayer { return .playback }
        return nil
    }
    private var rootAlertTitle: String {
        switch rootAlert {
        case .script: return "解析脚本"
        case .save: return "资料保存"
        case .playback, nil: return "播放失败"
        }
    }
    private var rootAlertMessage: String {
        switch rootAlert {
        case .script: return scriptMessage ?? ""
        case .save: return library.saveError ?? ""
        case .playback, nil: return player.error ?? ""
        }
    }
    private func dismissRootAlert() {
        switch rootAlert {
        case .script: scriptMessage = nil
        case .save: library.saveError = nil
        case .playback: player.error = nil
        case nil: break
        }
    }

    private func importScriptFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try LXScriptFiles.readCoordinatedData(url)
            guard let text = LXScriptFiles.decodeText(data) else {
                scriptMessage = "文件内容不是可读文本，导入失败。"
                return
            }
            Task {
                do {
                    let entry = try await LXScriptStore.shared.importScript(
                        text: text,
                        fallbackName: url.deletingPathExtension().lastPathComponent)
                    scriptMessage = "已导入「\(entry.name)」，播放时先用它。"
                } catch {
                    scriptMessage = "导入失败：\(error.localizedDescription)"
                }
            }
        } catch {
            scriptMessage = "文件读不了：\(error.localizedDescription)"
        }
    }

    /// The player is a true full-screen cover, edge to
    /// edge, as in build 176. The iOS 18 zoom morph
    /// turned it into a floating card and later left
    /// it unclosable, so it is gone; the drag-to-close
    /// follows the finger inside the page.
    private var playerCover: some View {
        PlayerView()
            .sodaClearPresentationBackground()
    }

    private func openShared(_ link: SodaDeepLink) {
        if case .song(let song) = link {
            player.play(song, in: [song], source: "share")
            showPlayer = true
        } else if showPlayer {
            pendingLink = link
        } else {
            rootSheet = .deepLink(link)
        }
    }

    /// Share targets block every share-page domain tried, so
    /// sharing there rides a copy code: the recipient
    /// copies the share text, opens Soda, and the code
    /// is read off the clipboard here. The pasteboard
    /// change count gates the read so it happens once
    /// per copy, never on every foreground, and our
    /// own just-shared code is skipped.
    private func checkClipboardShare() {
        let defaults = UserDefaults.standard
        let count = UIPasteboard.general.changeCount
        guard count != defaults.integer(
            forKey: "soda.shareClipboardChange") else { return }
        defaults.set(count, forKey: "soda.shareClipboardChange")
        guard let text = UIPasteboard.general.string,
              text.contains("SODA口令"),
              let link = SodaDeepLink.parse(text: text)
        else { return }
        let code = text.components(separatedBy: "SODA口令")
            .last ?? ""
        guard !code.contains(
                defaults.string(forKey: "soda.shareLastShared")
                    ?? "\u{1}"),
              defaults.string(
                forKey: "soda.shareClipboardHandled") != code
        else { return }
        defaults.set(code, forKey: "soda.shareClipboardHandled")
        openShared(link)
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
                Tab("主页", systemImage: "house", value: 2) { SodaHomeView().adaptiveContent() }
                Tab("漫游", systemImage: "dot.radiowaves.left.and.right", value: 1) { offlineAware { RoamView(onSearch: { selectedTab = 0 }, onLibrary: { selectedTab = 3 }) }.adaptiveContent() }
                Tab("资料库", systemImage: "rectangle.stack", value: 3) { LibraryView().adaptiveContent() }
                Tab("设置", systemImage: "gearshape", value: 4) { SettingsView().adaptiveContent() }
                Tab("搜索", systemImage: "magnifyingglass", value: 0, role: .search) { offlineAware { SearchView() }.adaptiveContent() }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
        } else {
            TabView(selection: $selectedTab) {
                SodaHomeView().adaptiveContent().tabItem { Label("主页", systemImage: "house") }.tag(2)
                offlineAware { RoamView(onSearch: { selectedTab = 0 }, onLibrary: { selectedTab = 3 }) }.adaptiveContent().tabItem { Label("漫游", systemImage: "dot.radiowaves.left.and.right") }.tag(1)
                LibraryView().adaptiveContent().tabItem { Label("资料库", systemImage: "rectangle.stack") }.tag(3)
                SettingsView().adaptiveContent().tabItem { Label("设置", systemImage: "gearshape") }.tag(4)
                offlineAware { SearchView() }.adaptiveContent().tabItem { Label("搜索", systemImage: "magnifyingglass") }.tag(0)
            }
        }
    }
}


// Cover loader with browser headers + cache: platform CDNs reject bare AsyncImage requests.
final class CoverCache {
    static let shared = CoverCache()
    /// Memory ceiling for decoded covers. The cost charged per
    /// image is its true pixel footprint, so the ceiling holds
    /// on retina artwork instead of being under-counted by the
    /// point size; disk copies are untouched.
    static let memoryCountLimit = 100
    static let memoryByteLimit = 40 * 1024 * 1024
    static func cost(pixelWidth: CGFloat, pixelHeight: CGFloat) -> Int {
        guard pixelWidth > 0, pixelHeight > 0 else { return 1 }
        return max(Int(pixelWidth * pixelHeight * 4), 1)
    }
    private let cache = NSCache<NSString, UIImage>()
    /// Loads already running, by cache key: a list of rows
    /// sharing one cover (an album's tracks, a playlist) used
    /// to fetch, decode and write that cover once per row.
    private var inFlight: [String: (UUID, Task<UIImage?, Never>)] = [:]
    private let inFlightLock = NSLock()
    /// Negative cache: a cover URL that just failed (404 size
    /// variant, dead CDN) is not refetched by every row that
    /// scrolls past for the next few minutes.
    private var failures: [String: Date] = [:]
    private static let failureTTL: TimeInterval = 300
    private func recentlyFailed(_ key: String) -> Bool {
        inFlightLock.lock(); defer { inFlightLock.unlock() }
        guard let at = failures[key] else { return false }
        if Date().timeIntervalSince(at) > Self.failureTTL {
            failures.removeValue(forKey: key)
            return false
        }
        return true
    }
    private func noteFailure(_ key: String) {
        inFlightLock.lock()
        if failures.count > 512 { failures.removeAll() }
        failures[key] = Date()
        inFlightLock.unlock()
    }
    init() {
        cache.countLimit = Self.memoryCountLimit
        cache.totalCostLimit = Self.memoryByteLimit
    }
    func clearMemory() { cache.removeAllObjects() }
    private func store(_ image: UIImage, for key: NSString) {
        let cost = Self.cost(pixelWidth: image.size.width * image.scale,
                             pixelHeight: image.size.height * image.scale)
        cache.setObject(image, forKey: key, cost: cost)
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
            if recentlyFailed(raw) { return nil }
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
            else { noteFailure(raw) }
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
        if recentlyFailed(key as String) { return nil }
        inFlightLock.lock()
        if let running = inFlight[key as String] {
            inFlightLock.unlock()
            return await running.1.value
        }
        let token = UUID()
        let task = Task { await self.load(url, key: key) }
        inFlight[key as String] = (token, task)
        inFlightLock.unlock()
        let image = await task.value
        if image == nil { noteFailure(key as String) }
        inFlightLock.lock()
        if inFlight[key as String]?.0 == token {
            inFlight.removeValue(forKey: key as String)
        }
        inFlightLock.unlock()
        return image
    }

    private func load(_ url: URL, key: NSString) async -> UIImage? {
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
    /// Cover URLs arrive small (some lines pin 300-400px)
    /// while the player/hero artwork renders at ~1050px, so
    /// every big cover looked blurred. Rewrite to the CDN's
    /// HD size: list rows 500px, big artwork 1200px (one line
    /// tops out at 800px; verified live, 1000px 404s). Old
    /// stored 300px URLs upgrade here too, and the new URL is a
    /// new cache key, so no stale blurry file is ever reused.
    static func normalized(_ raw: String?, large: Bool = false, upgrade: Bool = true) -> URL? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if text.hasPrefix("//") { text = "https:" + text }
        if text.hasPrefix("http://") { text = "https://" + text.dropFirst(7) }
        text = text.replacingOccurrences(of: " ", with: "%20")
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
    @Environment(\.sodaPalette) private var sodaPalette
    let cover: String?
    var large = false
    @State private var image: UIImage?
    init(cover: String?, large: Bool = false) {
        self.cover = cover
        self.large = large
        // Seed from memory so cached covers paint on first frame
        // instead of flashing the placeholder and re-rendering.
        _image = State(initialValue: CoverCache.shared.peek(cover, large: large) ?? (large ? CoverCache.shared.peek(cover) : nil))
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
            if let seeded = CoverCache.shared.peek(cover, large: large)
                ?? (large ? CoverCache.shared.peek(cover) : nil) {
                image = seeded
            } else if image != nil {
                image = nil
            }
            let loaded = await CoverCache.shared.image(for: cover, large: large)
            if !Task.isCancelled { image = loaded }
        }
    }
}

/// Cover artwork pre-blurred once per cover and cached as a
/// small bitmap. A live `.blur(radius: 60...80)` over a
/// full-screen image re-runs the gaussian on every composite
/// (scroll, drag, backdrop drift); a 96px pre-blurred bitmap
/// stretched to fill looks the same and costs one draw.
final class BlurredCoverCache {
    static let shared = BlurredCoverCache()
    private let cache = NSCache<NSString, UIImage>()
    private let context = CIContext(options: [.useSoftwareRenderer: false])
    private var failures: [String: Date] = [:]
    init() { cache.countLimit = 24 }
    func peek(_ cover: String?) -> UIImage? {
        guard let cover, !cover.isEmpty else { return nil }
        return cache.object(forKey: cover as NSString)
    }
    func blurred(for cover: String?) async -> UIImage? {
        guard let cover, !cover.isEmpty else { return nil }
        if let hit = peek(cover) { return hit }
        if let at = failures[cover],
           Date().timeIntervalSince(at) < 300 { return nil }
        guard let source = await CoverCache.shared.image(for: cover),
              let cg = source.cgImage else { return nil }
        let context = self.context
        let result = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let ci = CIImage(cgImage: cg)
            let extent = ci.extent
            guard extent.width > 0, extent.height > 0 else { return nil }
            // Shrink first: at 96px the blur is nearly free and
            // the upscale hides any pixelation.
            let scale = 96 / max(extent.width, extent.height)
            let small = ci.transformed(by: CGAffineTransform(
                scaleX: scale, y: scale))
            // Desaturate and darken while we are here: the
            // backdrop sits under white controls, and a vivid
            // cover at full saturation fought them.
            guard let blur = CIFilter(
                name: "CIGaussianBlur",
                parameters: [kCIInputImageKey: small.clampedToExtent(),
                             kCIInputRadiusKey: 14]),
                  let blurred = blur.outputImage,
                  let tone = CIFilter(
                    name: "CIColorControls",
                    parameters: [kCIInputImageKey: blurred,
                                 kCIInputSaturationKey: 0.68,
                                 kCIInputBrightnessKey: -0.06,
                                 kCIInputContrastKey: 0.96]),
                  let output = tone.outputImage?
                    .cropped(to: small.extent),
                  let rendered = context.createCGImage(
                    output, from: small.extent) else { return nil }
            return UIImage(cgImage: rendered)
        }.value
        if let result {
            cache.setObject(result, forKey: cover as NSString)
        } else {
            if failures.count > 256 { failures.removeAll() }
            failures[cover] = Date()
        }
        return result
    }
}

struct BlurredCoverImage: View {
    let cover: String?
    @State private var image: UIImage?
    init(cover: String?) {
        self.cover = cover
        _image = State(initialValue: BlurredCoverCache.shared.peek(cover))
    }
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                LinearGradient(
                    colors: [sodaDeep.opacity(0.55),
                             Color.black.opacity(0.75)],
                    startPoint: .top, endPoint: .bottom)
            }
        }
        .task(id: cover ?? "") {
            if let seeded = BlurredCoverCache.shared.peek(cover) {
                image = seeded
            } else if image != nil {
                image = nil
            }
            let loaded = await BlurredCoverCache.shared
                .blurred(for: cover)
            if !Task.isCancelled, let loaded { image = loaded }
        }
        .accessibilityHidden(true)
    }
}

private struct PlayerTransitionSource: ViewModifier {
    var transition: Namespace.ID?
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let transition {
            content.matchedTransitionSource(
                id: "sodaPlayerSurface", in: transition)
        } else {
            content
        }
    }
}

struct MiniPlayerAccessory: ViewModifier {
    @EnvironmentObject var player: Player
    @Binding var showPlayer: Bool
    var transition: Namespace.ID? = nil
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
                        .modifier(PlayerTransitionSource(
                            transition: transition))
                }
            } else {
                content.safeAreaInset(edge: .bottom) {
                    MiniPlayer { showPlayer = true }
                        .modifier(PlayerTransitionSource(
                            transition: transition))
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
    @Environment(\.sodaPalette) private var sodaPalette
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
    @Environment(\.sodaPalette) private var sodaPalette
    let song: Song; var size: CGFloat = 48
    var body: some View {
        SodaArtwork(cover: song.cover, size: size)
    }
}

struct SongRow: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    let song: Song; let list: [Song]
    var index: Int? = nil // album style: track number instead of artwork
    /// Set only on recommendation surfaces (discovery / mood /
    /// roam): tapping the row is accepting that recommendation,
    /// recorded once in the event stream. Plain lists leave it
    /// nil so library plays never inflate the profile.
    var recommendationSource: String? = nil
    /// Artist ranking rows name the album under the title
    /// instead of repeating the artist.
    var subtitleOverride: String? = nil
    /// Ranking rows end in an ellipsis menu (the same
    /// actions as the long-press menu) instead of the
    /// duration.
    var ellipsisMenu = false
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
    private func playRow() {
        if let recommendationSource {
            SodaEventStore.shared.record(.recommendationAccepted,
                                         song: song,
                                         source: recommendationSource)
        }
        player.play(song, in: list)
    }
    @ViewBuilder
    private var rowMenuItems: some View {
        Button {
            if player.current?.id == song.id {
                SodaToastCenter.shared.show("正在播放这首")
            } else {
                player.playNext(song)
                SodaToastCenter.shared.show("已设为下一首播放")
            }
        } label: {
            Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
        }
        Button { library.toggleLike(song) } label: { Label(library.isLiked(song) ? "取消喜欢" : "我喜欢", systemImage: "heart") }
        ForEach(library.playlists) { playlist in
            Button {
                let added = library.addToPlaylist(playlist.id, song: song)
                SodaToastCenter.shared.show(added
                    ? "已加入「\(playlist.name)」"
                    : "「\(playlist.name)」里已经有这首了")
            } label: {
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
        // A local file has no handle the recipient can
        // resolve; sharing it produced a code that opened
        // nothing on the other phone.
        if song.platform != .local, song.localFile == nil {
            Button { SodaShare.present(.song(song)) } label: {
                Label("分享歌曲", systemImage: "square.and.arrow.up")
            }
        }
        Button { rowSheet = .comments } label: { Label("评论", systemImage: "text.bubble") }
        if song.localFile == nil {
            Button {
                Task {
                    do {
                        library.addDownload(try await player.download(song))
                        SodaToastCenter.shared.show("已下载")
                    }
                    catch { message = sodaHumanMessage(error, fallback: "下载失败，检查网络后重试。") }
                }
            } label: { Label("下载", systemImage: "arrow.down.circle") }
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            // The play area is a real Button with dim-only press
            // feedback (scaling a full-width row reads as the
            // list moving), and the ellipsis menu is its sibling,
            // never nested inside it. A Button also lets the
            // scroll view cancel the press when a scroll starts,
            // where a tap gesture fought it.
            Button { playRow() } label: {
                HStack(spacing: 12) {
                    if let index {
                        Group {
                            if player.current?.id == song.id {
                                Image(systemName: "waveform").foregroundStyle(sodaAccentText)
                            } else {
                                Text("\(index)").foregroundStyle(sodaPalette.secondary).monospacedDigit()
                            }
                        }
                        .font(.body).frame(width: 28)
                    } else {
                        SodaArtwork(cover: song.cover, size: SodaLayout.trackArtwork,
                                    isPlaying: player.current?.id == song.id && player.isPlaying)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(song.name).font(.body.weight(.medium)).tracking(-0.2).lineLimit(1)
                            .truncationMode(.tail)
                            .foregroundStyle(player.current?.id == song.id ? sodaAccentText : sodaPalette.text)
                        Text(subtitleOverride ?? song.artist).font(.footnote).foregroundStyle(sodaPalette.secondary).lineLimit(1)
                        if let fraction = player.downloadProgress[song.id] {
                            HStack(spacing: 6) {
                                if fraction >= 0 {
                                    SodaProgressBar(fraction: fraction, height: 3).frame(width: 90)
                                    Text("下载中 \(Int(min(max(fraction, 0), 1) * 100))%")
                                        .font(.caption2).foregroundStyle(sodaPalette.secondary).monospacedDigit()
                                } else {
                                    ProgressView().controlSize(.small)
                                    Text("下载中…")
                                        .font(.caption2).foregroundStyle(sodaPalette.secondary)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(SodaPressButtonStyle(variant: .dim))
            .accessibilityLabel("\(song.name)，\(song.artist)")
            .accessibilityValue(player.current?.id == song.id
                                ? (player.isPlaying ? "正在播放" : "已暂停") : "")
            .accessibilityHint("点按播放")
            if ellipsisMenu, player.current?.id == song.id {
                Image(systemName: "waveform").font(.caption.weight(.semibold)).foregroundStyle(sodaAccentText)
            }
            // One menu for every row kind; the ellipsisMenu flag
            // only adds the playing waveform beside it.
            Menu {
                rowMenuItems
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(sodaPalette.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("\(song.name) 的更多操作")
        }
        .frame(minHeight: SodaLayout.rowHeight)
        .padding(.horizontal, 10)
        .contentShape(Rectangle())
        .contextMenu {
            rowMenuItems
        }
        .alert("提示", isPresented: Binding(
            get: { message != nil && rowSheet == nil },
            set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: { Text(message ?? "") }
        .sheet(item: $rowSheet) { sheet in
            switch sheet {
            case .comments: CommentsView(song: song).sodaBottomSheet(.medium)
            case .artist(let hit): NavigationStack { ArtistView(artist: hit) }.sodaBottomSheet(.large)
            case .album(let hit): NavigationStack { AlbumView(album: hit) }.sodaBottomSheet(.large)
            }
        }
    }
}
