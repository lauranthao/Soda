// Home discovery model: loads the current platform's home shelves; a change
// of authenticationKey clears everything and reloads. Licence attribution:
// see ThirdPartyNotices. NetEase shelves come from HAo's MusicAPI; other
// platforms come from PlatformMusicAPI.
import Foundation
import Combine

@MainActor
final class HomeDiscoveryModel: ObservableObject {
    static let shared = HomeDiscoveryModel()
    typealias Content = HomeDiscoveryContent
    typealias Slot = HomeDiscoverySlot

    @Published private(set) var contents: [Slot: Content] = [:]
    @Published private(set) var failedSlots: Set<Slot> = []
    @Published private(set) var isLoading = false
    @Published private(set) var loadingSlots = Set(Slot.allCases)
    private var authentication: String?
    private var request: UUID?
    private var fetchedAt: Date?
    private let fetchHome: (Bool) async throws -> [Slot: Content]
    private let fetchPlaylists: (Bool) async throws -> [PlaylistSummary]
    private let availableSlots: () -> [Slot]
    private let fetchSongs: (Int) async throws -> [Track]

    init(fetchHome: @escaping (Bool) async throws -> [Slot: Content] = { _ in try await HomeDiscoveryModel.loadHome() },
         fetchPlaylists: @escaping (Bool) async throws -> [PlaylistSummary] = { loggedIn in
             if MusicProviderContext.shared.current != .netease { return try await PlatformMusicAPI.shared.recommendedPlaylists(limit: 30) }
             async let general = MusicAPI.personalizedPlaylists(limit: 30)
             let daily = loggedIn ? try? await MusicAPI.recommendResource() : nil
             let common = try? await general
             guard daily != nil || common != nil else { throw URLError(.cannotLoadFromNetwork) }
             var seen = Set<Int>()
             return ((daily ?? []) + (common ?? [])).filter { seen.insert($0.id).inserted }
         },
         fetchSongs: @escaping (Int) async throws -> [Track] = { areaID in
             guard MusicProviderContext.shared.current == .netease else { throw MusicProviderError.unsupported }
             return try await MusicAPI.homeTopSongs(areaID: areaID)
         },
         availableSlots: @escaping () -> [Slot] = { MusicProviderContext.shared.current.homeDiscoverySlots }) {
        self.fetchHome = fetchHome
        self.fetchPlaylists = fetchPlaylists
        self.fetchSongs = fetchSongs
        self.availableSlots = availableSlots
    }

    /// NetEase home shelves from MusicAPI; every other platform goes through
    /// the dispatch layer, which already splits by provider.
    private static func loadHome() async throws -> [Slot: Content] {
        guard MusicProviderContext.shared.current == .netease else {
            return try await PlatformMusicAPI.shared.homeDiscovery()
        }
        async let playlists = try? fetchNeteasePlaylists()
        async let trending = try? fetchNeteaseTrending()
        async let regional = try? fetchNeteaseRegional()
        let result = await (playlists, trending, regional)
        var content: [Slot: Content] = [:]
        if let playlists = result.0 { content[.playlists] = .playlists(playlists) }
        if let trending = result.1 { content[.trending] = .songs(trending) }
        if let regional = result.2 { content[.regional] = .songs(regional) }
        guard !content.isEmpty else { throw URLError(.cannotLoadFromNetwork) }
        return content
    }

    private static func fetchNeteasePlaylists() async throws -> [PlaylistSummary] {
        async let general = MusicAPI.personalizedPlaylists(limit: 30)
        let daily = try? await MusicAPI.recommendResource()
        let common = try? await general
        guard daily != nil || common != nil else { throw URLError(.cannotLoadFromNetwork) }
        var seen = Set<Int>()
        return ((daily ?? []) + (common ?? [])).filter { seen.insert($0.id).inserted }
    }

    private static func fetchNeteaseTrending() async throws -> [Track] {
        if let songs = try? await MusicAPI.homeDiscoveryTrending(), !songs.isEmpty { return songs }
        return try await MusicAPI.homeTopSongs(areaID: 0)
    }

    private static func fetchNeteaseRegional() async throws -> [Track] {
        let groups = await withTaskGroup(of: [Track]?.self) { group in
            for area in [7, 96, 8, 16] {
                group.addTask { try? await MusicAPI.homeTopSongs(areaID: area) }
            }
            var collected: [[Track]] = []
            for await songs in group { if let songs { collected.append(songs) } }
            return collected
        }
        guard !groups.isEmpty else { throw URLError(.cannotLoadFromNetwork) }
        return HomeViewModel.interleaveSongs(groups, limit: 100)
    }

    /// Drops all loaded discovery content, e.g. when the platform's
    /// login expires: the next load refetches under the new session.
    /// Called by AggregateProviderHome's cache clear.
    func clear() {
        contents = [:]
        failedSlots = []
        fetchedAt = nil
        request = nil
        authentication = nil
        // The in-flight load's defer only resets loading while its
        // token is still current; clearing the token here would leave
        // isLoading true forever, so settle it here.
        isLoading = false
        loadingSlots = []
    }

    func load(loggedIn: Bool, force: Bool = false, now: Date = Date()) async {
        let binding = MusicProviderContext.shared.authenticationKey
        if binding != authentication {
            authentication = binding
            contents = [:]; failedSlots = []; fetchedAt = nil; request = nil
        }
        if !force {
            guard request == nil else { return }
            if failedSlots.isEmpty, let fetchedAt, now.timeIntervalSince(fetchedAt) >= 0,
               now.timeIntervalSince(fetchedAt) < 900 { return }
        }
        let token = UUID()
        request = token
        isLoading = true
        loadingSlots = Set(availableSlots())
        failedSlots = []
        defer {
            if request == token { request = nil; isLoading = false; loadingSlots = [] }
        }
        let slots = availableSlots()
        let server = (try? await fetchHome(force)) ?? [:]
        guard !Task.isCancelled, request == token, binding == MusicProviderContext.shared.authenticationKey else { return }
        // Make server modules visible before any slower fallback completes.
        for slot in slots {
            if let fresh = server[slot] {
                contents[slot] = Self.filteringBlocked(fresh)
                loadingSlots.remove(slot)
            }
        }
        await withTaskGroup(of: (Slot, Content?).self) { group in
            for slot in slots where server[slot] == nil {
                group.addTask {
                    let content: Content?
                    switch slot {
                    case .playlists: content = await self.fallbackPlaylists(needed: true, loggedIn: loggedIn)
                    case .trending: content = await self.fallbackSongs(needed: true)
                    case .regional: content = await self.fallbackRegional(needed: true)
                    case .newSongs, .radios, .forYou, .hiddenGems: content = nil
                    // Bodian lists its modules per account; a module it left out is simply absent.
                    case .personalPlaylists, .treasurePlaylists, .themePlaylists: content = .playlists([])
                    case .encounterSongs, .similarSongs: content = .songs([])
                    }
                    return (slot, content)
                }
            }
            var failures = Set<Slot>()
            for await (slot, fresh) in group {
                guard !Task.isCancelled, request == token,
                      binding == MusicProviderContext.shared.authenticationKey else { continue }
                if let fresh { contents[slot] = Self.filteringBlocked(fresh) }
                else { failures.insert(slot); failedSlots.insert(slot) }
                loadingSlots.remove(slot)
            }
            guard !Task.isCancelled, request == token,
                  binding == MusicProviderContext.shared.authenticationKey else { return }
            failedSlots = failures
        }
        guard !Task.isCancelled, request == token, binding == MusicProviderContext.shared.authenticationKey else { return }
        fetchedAt = now
    }

    /// Home discovery shelves are recommendation surfaces: song and
    /// playlist shelves drop the local 不感兴趣 / 屏蔽歌手 list
    /// (a playlist by a blocked creator goes too, when the creator
    /// field is present).
    private static func filteringBlocked(_ content: Content) -> Content {
        switch content {
        case .songs(let tracks):
            return .songs(BlockedContentStore.shared.filtering(tracks))
        case .playlists(let playlists):
            return .playlists(BlockedContentStore.shared.filteringPlaylists(playlists))
        }
    }

    private func fallbackPlaylists(needed: Bool, loggedIn: Bool) async -> Content? {
        guard needed else { return nil }
        guard let playlists = try? await fetchPlaylists(loggedIn) else { return nil }
        return .playlists(playlists)
    }

    private func fallbackSongs(needed: Bool) async -> Content? {
        guard needed else { return nil }
        guard let songs = try? await fetchSongs(0) else { return nil }
        return .songs(Self.mergeSongs([songs], limit: 100))
    }

    private func fallbackRegional(needed: Bool) async -> Content? {
        guard needed else { return nil }
        let fetch = fetchSongs
        return await withTaskGroup(of: (Int, [Track]?).self) { group in
            for (index, area) in [7, 96, 8, 16].enumerated() {
                group.addTask { (index, try? await fetch(area)) }
            }
            var batches: [Int: [Track]?] = [:]
            for await (index, songs) in group { if let songs { batches[index] = songs } }
            guard !batches.isEmpty else { return nil }
            return .songs(Self.mergeSongs((0..<4).compactMap { batches[$0] ?? nil }, limit: 100))
        }
    }

    /// Interleave regions so a full first page represents every available region.
    static func mergeSongs(_ groups: [[Track]], limit: Int) -> [Track] {
        HomeViewModel.interleaveSongs(groups, limit: limit)
    }
}
