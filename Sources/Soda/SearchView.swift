import SwiftUI
import UIKit
import QuartzCore
import AVKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers
import CoreImage
import PhotosUI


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
    @State private var debounceTask: Task<Void, Never>?
    @State private var searchTasks: [Task<Void, Never>] = []
    @State private var loadMoreTask: Task<Void, Never>?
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
                    Button("\(failedPlatforms.joined(separator: "、")) 搜索失败，结果不完整，点重试") {
                        runSearch()
                    }
                    .font(.caption).foregroundStyle(.orange)
                    .frame(minHeight: SodaLayout.touchTarget)
                    .accessibilityHint("重新搜索")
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
                // One cancellable debounce: fast typing cancels
                // the pending search instead of stacking sleeps
                // that only the generation check would discard.
                debounceTask?.cancel()
                if keyword.count > 100 {
                    keyword = String(keyword.prefix(100))
                    return
                }
                generation += 1
                let gen = generation
                debounceTask = Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    guard !Task.isCancelled, gen == generation else { return }
                    runSearch()
                }
            }
            .onDisappear {
                debounceTask?.cancel()
                searchTasks.forEach { $0.cancel() }
                loadMoreTask?.cancel()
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
                                pickWord(word)
                            } label: {
                                Label(word, systemImage: "clock.arrow.circlepath")
                                    .foregroundStyle(.primary)
                            }
                        }
                        .onDelete { offsets in
                            history.remove(atOffsets: offsets)
                            UserDefaults.standard.set(history, forKey: "soda.searchHistory")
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
                                pickWord(word)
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
                    if artists.isEmpty && !searching { Text("没搜到歌手").foregroundStyle(.secondary) }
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
                    if albums.isEmpty && !searching { Text("没搜到专辑").foregroundStyle(.secondary) }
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
                    if playlists.isEmpty && !searching { Text("没搜到歌单").foregroundStyle(.secondary) }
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
                    if searching && !results.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在更新结果").font(.caption).foregroundStyle(.secondary)
                        }
                    }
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
    func pickWord(_ word: String) {
        recordHistory(word)
        // Setting the keyword already triggers the debounced
        // search; calling runSearch too fired every request twice.
        if keyword == word { runSearch() } else { keyword = word }
    }
    func runSearch() {
        // A new search cancels the old one's requests outright;
        // the generation check stays as the second line so a
        // late answer can never overwrite newer results.
        searchTasks.forEach { $0.cancel() }
        searchTasks = []
        loadMoreTask?.cancel()
        if !searched { tab = 0 }
        loadingMore = false
        let key = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        searchedKeyword = key
        guard !key.isEmpty else {
            results = []; artists = []; albums = []; playlists = []
            searched = false; searching = false
            failedPlatforms = []; hasMore = false; platformPages = [:]
            return
        }
        generation += 1
        let gen = generation
        searched = true
        platformPages = [:]; hasMore = false; failedPlatforms = []; loadMoreStalled = false
        // Cached results show at once, marked as updating until
        // the fresh answer lands.
        if let hit = SearchService.cached(key) { results = hit; hasMore = true }
        searching = true
        let metaTask = Task {
            async let foundArtists = SearchService.searchArtists(key)
            async let foundAlbums = SearchService.searchAlbums(key)
            async let foundPlaylists = SearchService.searchPlaylists(key)
            let (a, al, pl) = await (foundArtists, foundAlbums, foundPlaylists)
            guard !Task.isCancelled, gen == generation else { return }
            artists = a; albums = al; playlists = pl
        }
        let songsTask = Task {
            let found = await SearchService.searchPage(key, page: 0) { partial in
                Task { @MainActor in
                    if gen == generation { results = partial }
                }
            }
            guard !Task.isCancelled, gen == generation else { return }
            results = found.songs; searching = false
            failedPlatforms = found.failedPlatforms; hasMore = found.hasMore
            platformPages = found.nextPages
        }
        searchTasks = [metaTask, songsTask]
    }
    func loadMore() {
        let key = searchedKeyword
        guard !key.isEmpty, hasMore, !loadingMore else { return }
        loadingMore = true
        let gen = generation
        let pages = platformPages.isEmpty
            ? ["线路一": 1, "线路二": 1, "线路三": 1] : platformPages
        loadMoreTask = Task {
            let found = await SearchService.searchPage(key, pages: pages)
            if !Task.isCancelled, gen == generation {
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
                loadingMore = false
            }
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

