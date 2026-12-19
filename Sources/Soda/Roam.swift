import SwiftUI

// Roam: recommendations grown from what is actually played on this
// device. Seeds are the most-played / most-recent / liked songs held
// in Library; candidates come from similar-song lookup for those
// seeds and from other songs by the artists played most. Songs
// already played, liked, downloaded or in recent plays are excluded,
// so the page surfaces other songs, not the same list again. No
// account, no server profile: the taste data never leaves the phone,
// only the same public search / similar-song requests search uses.

struct RoamItem: Identifiable, Equatable {
    var song: Song
    var reason: String
    var id: String { song.id }
}

enum RoamService {
    private struct Seed {
        var song: Song
        var weight: Double
    }

    private static func normalize(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    private static func primaryArtist(_ artist: String) -> String {
        let first = artist.components(separatedBy: "/").first ?? artist
        return first.trimmingCharacters(in: .whitespaces)
    }

    private static func key(_ song: Song) -> String {
        normalize(song.name) + "|" + normalize(primaryArtist(song.artist))
    }

    /// Weighted seeds from play counts, recency and likes. `batch`
    /// rotates through the seed pool so 换一批 really changes the mix
    /// instead of reshuffling the same top songs.
    private static func seeds(stats: [PlayStat], liked: [Song],
                              recent: [Song], batch: Int) -> [Seed] {
        var byKey: [String: Seed] = [:]
        let now = Date().timeIntervalSince1970 * 1000
        for stat in stats where stat.song.platform != .local {
            let ageDays = max((now - Double(stat.lastMS)) / 86_400_000, 0)
            let recency = ageDays < 1 ? 3.0 : ageDays < 7 ? 2.0 : ageDays < 30 ? 1.0 : 0.0
            let weight = Double(stat.count) * 2 + recency
            let k = key(stat.song)
            if let old = byKey[k] {
                byKey[k] = Seed(song: old.song, weight: old.weight + weight)
            } else {
                byKey[k] = Seed(song: stat.song, weight: weight)
            }
        }
        for song in liked where song.platform != .local {
            let k = key(song)
            if let old = byKey[k] {
                byKey[k] = Seed(song: old.song, weight: old.weight + 3)
            } else {
                byKey[k] = Seed(song: song, weight: 3)
            }
        }
        for (index, song) in recent.prefix(10).enumerated() where song.platform != .local {
            let k = key(song)
            let bonus = Double(10 - index) * 0.3
            if let old = byKey[k] {
                byKey[k] = Seed(song: old.song, weight: old.weight + bonus)
            } else {
                byKey[k] = Seed(song: song, weight: bonus)
            }
        }
        let pool = byKey.values.sorted { $0.weight > $1.weight }
        guard pool.count > 12 else { return pool }
        let start = (batch * 6) % pool.count
        return (0..<12).map { pool[(start + $0) % pool.count] }
    }

    static func recommend(stats: [PlayStat], liked: [Song], recent: [Song],
                          downloads: [Song], batch: Int) async -> (items: [RoamItem], artists: [String]) {
        let seedList = seeds(stats: stats, liked: liked, recent: recent, batch: batch)
        guard !seedList.isEmpty else { return ([], []) }

        var known = Set<String>()
        // Only seeds, liked, recent and downloads are excluded:
        // excluding every song ever played starved the page down
        // to a handful of songs.
        for song in seedList.map(\.song) + liked + Array(recent.prefix(10)) + downloads {
            known.insert(key(song))
            known.insert(song.id)
        }

        // Artists played most, for the header and artist candidates.
        var artistWeight: [String: Double] = [:]
        for seed in seedList {
            let artist = primaryArtist(seed.song.artist)
            if !artist.isEmpty { artistWeight[artist, default: 0] += seed.weight }
        }
        let topArtists = artistWeight.sorted { $0.value > $1.value }.map(\.key)
        let artistSeeds = Array(topArtists.prefix(8))

        // Candidate lanes run together: similar songs per seed, and
        // other songs by the most-played artists (page rotates with
        // the batch so 换一批 digs deeper instead of repeating).
        var lanes: [[(Song, String, Double)]] = []
        await withTaskGroup(of: [(Song, String, Double)].self) { group in
            for seed in seedList where seed.song.platform == .netease {
                group.addTask {
                    let songs = await similarSongs(seed.song.handle, offset: (batch % 3) * 20)
                    return songs.enumerated().map { index, song in
                        (song, "因为你常听《\(seed.song.name)》",
                         seed.weight / Double(index + 2))
                    }
                }
            }
            // One page per artist: three pages each across eight
            // artists, every search fanning out to several lines,
            // was a request storm that also kept running after
            // leaving the page.
            for artist in artistSeeds {
                let weight = artistWeight[artist] ?? 1
                for pageIndex in 0..<1 {
                group.addTask {
                    let page = await SearchService.searchPage(artist, page: (batch + pageIndex) % 4)
                    return page.songs.enumerated().compactMap { index, song in
                        guard normalize(song.artist).contains(normalize(artist)) else { return nil }
                        return (song, "你常听 \(artist)", weight / Double(index + 3 + pageIndex * 10))
                    }
                }
                }
            }
            for await lane in group { lanes.append(lane) }
        }

        // Aggregate by song across lanes: a song several seeds point
        // to ranks higher. Prefer the QQ copy when platforms repeat
        // the same song, matching search order.
        var scored: [String: (song: Song, reason: String, score: Double)] = [:]
        func platformRank(_ song: Song) -> Int {
            switch song.platform {
            case .qq: return 0
            case .netease: return 1
            case .kugou: return 2
            default: return 3
            }
        }
        for lane in lanes {
            for (song, reason, score) in lane {
                let k = key(song)
                guard !known.contains(k), !known.contains(song.id),
                      !song.name.isEmpty, !song.handle.isEmpty,
                      song.platform != .local else { continue }
                if var old = scored[k] {
                    old.score += score
                    if platformRank(song) < platformRank(old.song) {
                        old.song = song
                        old.reason = reason
                    }
                    scored[k] = old
                } else {
                    scored[k] = (song, reason, score)
                }
            }
        }

        // Rank, then cap per artist so one favourite cannot flood
        // the whole page.
        let ranked = scored.values.sorted { $0.score > $1.score }
        var perArtist: [String: Int] = [:]
        var items: [RoamItem] = []
        for entry in ranked {
            let artist = normalize(primaryArtist(entry.song.artist))
            let count = perArtist[artist, default: 0]
            if count >= 10 { continue }
            perArtist[artist] = count + 1
            items.append(RoamItem(song: entry.song, reason: entry.reason))
            if items.count >= 100 { break }
        }
        return (items, Array(topArtists.prefix(3)))
    }

    private static func similarSongs(_ id: String, offset: Int) async -> [Song] {
        let url = Net.url(NativeSourceConfig.current.endpoint("wySimilar", "https://music.163.com/api/discovery/simiSong"),
                          [("songid", id), ("offset", "\(offset)"), ("limit", "50")])
        guard let json = try? await Net.json(url, headers: NativeSourceConfig.current.mergedHeaders("wy"),
                                             timeout: 5) else { return [] }
        return Net.list(json["songs"]).map(SearchService.neteaseSong)
            .filter { !$0.handle.isEmpty && !$0.name.isEmpty }
    }
}

struct RoamView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var items: [RoamItem] = []
    @State private var artists: [String] = []
    @State private var loading = false
    @State private var loaded = false
    @State private var failed = false
    @State private var batch = 0

    private var hasHistory: Bool {
        !library.stats.isEmpty || !library.liked.isEmpty || !library.recent.isEmpty
    }
    private var songs: [Song] { items.map(\.song) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                PageTitleHeader(title: "漫游")
                    .padding(.horizontal, SodaLayout.inset)
                    .padding(.top, 4).padding(.bottom, 8)
                content
            }
            .ambientBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        batch += 1
                        load()
                    } label: {
                        Label("换一批", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(loading || !hasHistory)
                }
            }
        }
        .onAppear {
            // First entry loads; coming back after playing something
            // for the first time loads too. Playing a roam song must
            // not reload the list under the listener, so a loaded
            // page only changes on 换一批 / pull to refresh.
            if !loaded || (items.isEmpty && hasHistory && !loading) { load() }
        }
    }

    @ViewBuilder private var content: some View {
        if loading && items.isEmpty {
            ProgressView("按你常听的歌找歌").frame(maxHeight: .infinity)
        } else if !hasHistory {
            EmptyState(title: "先播几首歌", icon: "dot.radiowaves.left.and.right",
                       detail: "漫游会按你平时播放的歌推荐其他的歌曲")
        } else if items.isEmpty {
            VStack(spacing: 14) {
                EmptyState(title: failed ? "没找着推荐" : "暂时没有新推荐",
                           icon: "dot.radiowaves.left.and.right",
                           detail: "点换一批再试一次")
                Button("换一批") { batch += 1; load() }
                    .font(.body.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 22).padding(.vertical, 12)
                    .background(sodaGradient, in: Capsule())
            }
            .frame(maxHeight: .infinity)
        } else {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(artists.isEmpty ? "根据你平时播放的歌推荐"
                             : "根据你常听的 \(artists.joined(separator: "、")) 推荐")
                            .font(.subheadline).foregroundStyle(.secondary)
                        PlayShuffleActions(songs: songs)
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: SodaLayout.inset,
                                              bottom: 8, trailing: SodaLayout.inset))
                }
                .listRowBackground(Color.clear)
                Section {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 0) {
                            SongRow(song: item.song, list: songs)
                            Text(item.reason)
                                .font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                                .padding(.leading, SodaLayout.trackArtwork + 22).padding(.bottom, 4)
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
                    }
                    Color.clear.frame(height: 90).listRowSeparator(.hidden)
                } header: {
                    SodaSectionHeader(title: "为你推荐", subtitle: "共 \(items.count) 首，按你常听的歌推荐")
                        .padding(.horizontal, SodaLayout.inset)
                        .textCase(nil)
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .refreshable {
                batch += 1
                await loadAndWait()
            }
        }
    }

    private func load() {
        Task { await loadAndWait() }
    }

    private func loadAndWait() async {
        guard hasHistory, !loading else { return }
        loading = true
        let result = await RoamService.recommend(
            stats: library.stats, liked: library.liked,
            recent: library.recent, downloads: library.downloads, batch: batch)
        // Keep the current list if a refresh came back empty (network
        // hiccup) instead of blanking a working page.
        if !result.items.isEmpty {
            items = result.items
            artists = result.artists
            failed = false
        } else if items.isEmpty {
            failed = true
        }
        loaded = true
        loading = false
    }
}
