import Combine
import SwiftUI

/// Search history: the user's own submitted queries, most-recent-first,
/// kept on device (UserDefaults, cap 10). Nothing leaves the device.
@MainActor
final class SearchHistory: ObservableObject {
    static let shared = SearchHistory()
    private static let storageKey = "search.history"
    private static nonisolated let limit = 10

    @Published private(set) var records: [String] = []

    private init() {
        records = UserDefaults.standard.stringArray(forKey: Self.storageKey) ?? []
    }

    func record(_ query: String) {
        let next = Self.inserting(query, into: records)
        guard next != records else { return }
        records = next
        UserDefaults.standard.set(records, forKey: Self.storageKey)
    }

    /// Pure insert step behind record(_:): trim, drop empties, move a
    /// duplicate to the front instead of doubling it, cap at `limit`.
    /// Kept pure (no UserDefaults) so the history rules are unit-testable.
    /// nonisolated because it touches no actor state — a test must be
    /// able to call it without hopping to the main actor.
    static nonisolated func inserting(_ query: String, into records: [String]) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return records }
        var next = records.filter { $0 != trimmed }
        next.insert(trimmed, at: 0)
        if next.count > Self.limit { next = Array(next.prefix(Self.limit)) }
        return next
    }

    func clear() {
        records = []
        UserDefaults.standard.removeObject(forKey: Self.storageKey)
    }

    /// Delete one record (the × on its chip). "清除" still removes all.
    func remove(_ record: String) {
        guard records.contains(record) else { return }
        records.removeAll { $0 == record }
        UserDefaults.standard.set(records, forKey: Self.storageKey)
    }
}

/// One search-suggestion row: a NetEase entity (song / artist / album)
/// or a QQ keyword. Tapping one runs a search for its title — suggestions
/// never navigate or play directly, so there is no dead end.
struct SearchSuggestion: Identifiable, Hashable {
    enum Kind { case song, artist, album, keyword }

    let id: String
    let title: String
    let subtitle: String?
    let kind: Kind
    let coverURL: URL?
}

@MainActor
final class SearchViewModel: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable {
        case all = "综合"
        case songs = "单曲"
        case artists = "歌手"
        case albums = "专辑"
        case playlists = "歌单"
        case lyrics = "歌词"

        var id: String { rawValue }
    }

    var query: String
    @Published var tab: Tab = .all {
        didSet {
            // Lyric search only has NetEase behind it (see
            // MusicAPI.searchLyricsNetease): a scope naming another
            // platform has no lyric results to show, so entering the
            // tab drops it back to all-platforms instead of painting
            // an empty list under a platform that never answered.
            if tab == .lyrics, case .provider(let provider) = scope, provider != .netease {
                scope = .all
            }
        }
    }
    /// Which platforms the shown results come from: all five merged, or
    /// one platform's raw list. The picker lives under the kind tabs.
    /// The scope survives query changes (it is a view choice, not query
    /// state) and resets only when the page is rebuilt.
    enum Scope: Hashable {
        case all
        case provider(MusicProvider)
    }
    @Published var scope: Scope = .all {
        didSet { applyScope() }
    }
    @Published var songs: [Track] = []
    /// Lyric-search results, kept apart from `songs`: the two tabs
    /// load independently, and sharing one list would paint lyric
    /// matches under 单曲 (and the other way round) on a tab switch.
    @Published var lyricSongs: [Track] = []
    @Published var lyricVersions: [SearchVersionKey: [AggregateHit<Track>]] = [:]
    @Published var artists: [ArtistSummary] = []
    @Published var albums: [AlbumSummary] = []
    @Published var playlists: [PlaylistSummary] = []
    /// Versions of each shown song, keyed by every copy's id (not just
    /// the shown copy's): the long-press menu offers the other
    /// platforms' copies of the same recording.
    @Published var songVersions: [SearchVersionKey: [AggregateHit<Track>]] = [:]
    @Published var artistVersions: [SearchVersionKey: [AggregateHit<ArtistSummary>]] = [:]
    @Published var albumVersions: [SearchVersionKey: [AggregateHit<AlbumSummary>]] = [:]
    /// Which platform each shown playlist came from (playlists never
    /// merge): the merged scope shows it as the card subtitle.
    @Published var playlistProviders: [SearchVersionKey: MusicProvider] = [:]
    /// Platforms whose results are missing from what is shown (union
    /// across the kind engines of the current tab).
    @Published var failedProviders: Set<MusicProvider> = []
    @Published var hasMoreSongs = false
    @Published var loadingMoreSongs = false
    private var songEngine: AggregateSearchEngine<Track>?
    @Published var hasMoreLyricSongs = false
    @Published var loadingMoreLyricSongs = false
    private var lyricEngine: AggregateSearchEngine<Track>?
    @Published var hasMoreArtists = false
    @Published var hasMoreAlbums = false
    @Published var hasMorePlaylists = false
    @Published var loadingMoreKind: Tab?
    private var artistEngine: AggregateSearchEngine<ArtistSummary>?
    private var albumEngine: AggregateSearchEngine<AlbumSummary>?
    private var playlistEngine: AggregateSearchEngine<PlaylistSummary>?
    /// True after the first results while a platform is still answering.
    @Published var isSettling: Bool = false
    @Published var loadedTabs: Set<Tab> = []
    @Published private var loadingTabs: Set<Tab> = []
    /// Tabs whose last load failed (network / 5s cap): the page shows a
    /// visible error row with retry instead of painting the failure as
    /// "no results". Cleared by setQuery and by a successful load.
    @Published var failedTabs: Set<Tab> = []
    /// Suggestion rows for the current query (NetEase entities / QQ
    /// keywords). Only shown while the tab has no results to show.
    @Published var suggestions: [SearchSuggestion] = []
    /// QQ hot search words (GetHotkeyForQQMusicMobile). Empty on every
    /// other platform: no callable hot-search endpoint exists there.
    @Published var hotWords: [String] = []
    /// QQ suggestion chips (batch leg A item 4): QQ keywords from
    /// `QQMusicAPI.searchSuggestions`, shown when QQ's own song batch
    /// failed or came back empty while other platforms returned songs.
    /// They are suggestions, never results — tapping one re-searches.
    @Published var qqSuggestionChips: [String] = []
    /// The query the chips above were last fetched for.
    private var qqSuggestionsQuery = ""
    /// The in-flight chips fetch, if any (detached like suggestionsTask).
    private var qqSuggestionsTask: Task<Void, Never>?
    /// The query suggestions were last fetched for; tab switches reuse them.
    private var suggestionsQuery = ""
    /// Bumped on every query change so responses to an older query are dropped.
    private var generation = 0
    /// The auth key the current results were loaded for. reloadForProviderChange
    /// is called by a .task(id:) that re-runs on every appear, so this is
    /// what tells a real provider/login change apart from a pop-back.
    private var authKeyForResults: String?
    /// The in-flight suggestions fetch, if any. It is a detached Task
    /// (created inside load), so the enclosing .task cannot cancel it —
    /// setQuery cancels it explicitly, and cancelPendingWork cancels it
    /// when the page goes away.
    private var suggestionsTask: Task<Void, Never>?
    /// Whether a suggestions fetch is actually running. The stored task
    /// alone cannot tell that (a completed task still sits in the var
    /// until it is replaced), and cancelPendingWork must only reset
    /// suggestionsQuery when a fetch was really in flight — otherwise
    /// every detail-page visit would cause a spurious refetch.
    private var suggestionsFetchInFlight = false
    /// The in-flight one-shot load started from onSubmit / runSearch.
    /// Structured .task loads are not stored here (SwiftUI cancels those
    /// itself); this one exists so leaving the page can cancel a submit
    /// that is still running.
    private var loadTask: Task<Void, Never>?
    /// The pending debounced re-query from typing. Stored so a new
    /// keystroke cancels the previous sleep instead of leaving it to
    /// fire on a stale value — and so leaving the page cancels it outright.
    private var debounceTask: Task<Void, Never>?

    /// Last snapshot per kind, so a scope switch re-derives the shown
    /// lists without refetching. Set by applySnapshot; cleared by setQuery.
    private var songSnapshot: AggregateSearchEngine<Track>.Snapshot?
    private var lyricSnapshot: AggregateSearchEngine<Track>.Snapshot?
    private var artistSnapshot: AggregateSearchEngine<ArtistSummary>.Snapshot?
    private var albumSnapshot: AggregateSearchEngine<AlbumSummary>.Snapshot?
    private var playlistSnapshot: AggregateSearchEngine<PlaylistSummary>.Snapshot?
    /// Kinds whose engine still has a platform in flight.
    private var settlingKinds: Set<LoadKind> = []
    /// Settling snapshots waiting for the next run-loop turn.
    /// Platforms answer in bursts — on the 综合 tab four engines
    /// can each publish several times inside one turn — and every
    /// apply re-derives a list and re-renders the page. Keeping
    /// only the newest snapshot per kind and applying them
    /// together on the next turn merges a burst into one render;
    /// the final (non-settling) snapshot of a kind always applies
    /// immediately, so a finished load never waits on the merge.
    private enum PendingSnapshot {
        case songs(AggregateSearchEngine<Track>.Snapshot, Int, UUID)
        case lyrics(AggregateSearchEngine<Track>.Snapshot, Int, UUID)
        case artists(AggregateSearchEngine<ArtistSummary>.Snapshot, Int, UUID)
        case albums(AggregateSearchEngine<AlbumSummary>.Snapshot, Int, UUID)
        case playlists(AggregateSearchEngine<PlaylistSummary>.Snapshot, Int, UUID)
    }
    private var pendingSnapshots: [LoadKind: PendingSnapshot] = [:]
    private var snapshotFlushScheduled = false

    /// Assigns a published value only when it actually changed:
    /// re-assigning an equal list still fires objectWillChange and
    /// re-renders the whole page for nothing.
    private func publish<T: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<SearchViewModel, T>, _ value: T
    ) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    /// Version dictionaries compare by their hits' identity
    /// (provider + id + rank per key): AggregateHit carries no
    /// Equatable, and the items themselves are already compared
    /// through the shown lists.
    private func versionsEqual<Item: Identifiable>(
        _ lhs: [SearchVersionKey: [AggregateHit<Item>]],
        _ rhs: [SearchVersionKey: [AggregateHit<Item>]]
    ) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (key, hits) in lhs {
            guard let other = rhs[key], other.count == hits.count else { return false }
            for (a, b) in zip(hits, other)
            where a.provider != b.provider || a.item.id != b.item.id || a.rank != b.rank {
                return false
            }
        }
        return true
    }

    private func queueSnapshot(_ pending: PendingSnapshot, kind: LoadKind, settling: Bool) {
        guard settling else {
            pendingSnapshots[kind] = nil
            applyPending(pending)
            return
        }
        pendingSnapshots[kind] = pending
        guard !snapshotFlushScheduled else { return }
        snapshotFlushScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            snapshotFlushScheduled = false
            flushPendingSnapshots()
        }
    }

    private func flushPendingSnapshots() {
        guard !pendingSnapshots.isEmpty else { return }
        let pending = pendingSnapshots
        pendingSnapshots.removeAll()
        // Fixed kind order, so a merged burst paints once, whole.
        for kind in [LoadKind.songs, .lyrics, .artists, .albums, .playlists] {
            if let snapshot = pending[kind] { applyPending(snapshot) }
        }
    }

    private func applyPending(_ pending: PendingSnapshot) {
        switch pending {
        case .songs(let snapshot, let requestGeneration, let token):
            guard generation == requestGeneration, kindLoadTokens[.songs] == token else { return }
            applySongsSnapshot(snapshot)
        case .lyrics(let snapshot, let requestGeneration, let token):
            guard generation == requestGeneration, kindLoadTokens[.lyrics] == token else { return }
            applyLyricSnapshot(snapshot)
        case .artists(let snapshot, let requestGeneration, let token):
            guard generation == requestGeneration, kindLoadTokens[.artists] == token else { return }
            applyArtistsSnapshot(snapshot)
        case .albums(let snapshot, let requestGeneration, let token):
            guard generation == requestGeneration, kindLoadTokens[.albums] == token else { return }
            applyAlbumsSnapshot(snapshot)
        case .playlists(let snapshot, let requestGeneration, let token):
            guard generation == requestGeneration, kindLoadTokens[.playlists] == token else { return }
            applyPlaylistsSnapshot(snapshot)
        }
    }
    /// Latest load started per kind. The 综合 tab (12/platform) and a
    /// kind tab (30-50/platform) write the same snapshot slot; only
    /// the newest load for a kind may publish, so a late 综合 snapshot
    /// cannot truncate the kind tab's fuller list.
    private var kindLoadTokens: [LoadKind: UUID] = [:]
    private var suggestionsToken: UUID?
    /// Per-kind failures; failedProviders is their union.
    private var failedByKind: [LoadKind: Set<MusicProvider>] = [:]

    private enum LoadKind: Hashable { case songs, artists, albums, playlists, lyrics }

    /// Whether the 综合 tab has nothing to show: all four lanes empty.
    /// (Was songs + artists only — an albums-only or playlists-only
    /// result showed the "没有找到相关结果" empty state under its own
    /// shelf, and kept the suggestion rows visible over real results.)
    /// nonisolated because it touches no actor state — a test must be
    /// able to call it without hopping to the main actor.
    static nonisolated func allTabIsEmpty(songs: [Track], artists: [ArtistSummary], albums: [AlbumSummary], playlists: [PlaylistSummary]) -> Bool {
        songs.isEmpty && artists.isEmpty && albums.isEmpty && playlists.isEmpty
    }

    var isLoading: Bool { !loadingTabs.isEmpty }

    private var blockedCancellable: AnyCancellable?

    init(query: String) {
        self.query = query
        // A query this page was opened with (macOS toolbar submit) is a
        // submitted search too.
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            SearchHistory.shared.record(query)
        }
        // Blocking a song/artist from a result row removes it from
        // the shown results at once (the stored snapshots re-derive
        // through the same filter); unblocking brings it back.
        blockedCancellable = BlockedContentStore.shared.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.applyScope() }
            }
    }

    /// A submitted search: record it, then run it like setQuery + load.
    func submit(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        SearchHistory.shared.record(trimmed)
        setQuery(trimmed)
    }

    func setQuery(_ newQuery: String, force: Bool = false) {
        guard force || newQuery != query else { return }
        query = newQuery
        generation &+= 1
        // The old query's detached work is useless now: cancel the
        // suggestions fetch and any one-shot submit load still running.
        // The debounce task is deliberately NOT cancelled here — the
        // debounce itself calls setQuery, and cancelling it mid-flight
        // would fail-mark the tab its own load is about to fill.
        suggestionsTask?.cancel()
        suggestionsTask = nil
        suggestionsFetchInFlight = false
        qqSuggestionsTask?.cancel()
        qqSuggestionsTask = nil
        qqSuggestionsQuery = ""
        publish(\.qqSuggestionChips, [])
        loadTask?.cancel()
        loadTask = nil
        pendingSnapshots.removeAll()
        publish(\.loadedTabs, [])
        publish(\.loadingTabs, [])
        publish(\.failedTabs, [])
        publish(\.suggestions, [])
        suggestionsQuery = ""
        publish(\.songs, [])
        publish(\.lyricSongs, [])
        if !lyricVersions.isEmpty { lyricVersions = [:] }
        publish(\.artists, [])
        publish(\.albums, [])
        publish(\.playlists, [])
        if !songVersions.isEmpty { songVersions = [:] }
        if !artistVersions.isEmpty { artistVersions = [:] }
        if !albumVersions.isEmpty { albumVersions = [:] }
        publish(\.playlistProviders, [:])
        publish(\.failedProviders, [])
        failedByKind.removeAll()
        publish(\.isSettling, false)
        settlingKinds.removeAll()
        songSnapshot = nil
        lyricSnapshot = nil
        artistSnapshot = nil
        albumSnapshot = nil
        playlistSnapshot = nil
    }

    /// Cancel the detached work the view's .task lifecycle cannot reach
    /// (suggestions fetch, one-shot submit load, debounce sleep). Called
    /// from the view's onDisappear, so leaving the page never leaves a
    /// request running for a page that is gone. A cancelled in-flight
    /// suggestions fetch resets suggestionsQuery, so the next load
    /// refetches them (load checks suggestions before its loadedTabs
    /// early-return); a completed fetch is untouched, so pushing a detail
    /// page and coming back does not cause a spurious refetch.
    func cancelPendingWork() {
        // Land any merged-but-unapplied results now: leaving the
        // page must not drop the newest snapshot of a burst.
        flushPendingSnapshots()
        if suggestionsFetchInFlight { suggestionsQuery = "" }
        suggestionsTask?.cancel()
        suggestionsTask = nil
        suggestionsFetchInFlight = false
        qqSuggestionsTask?.cancel()
        qqSuggestionsTask = nil
        loadTask?.cancel()
        loadTask = nil
        debounceTask?.cancel()
        debounceTask = nil
    }

    /// Typing debounce: wait 400ms of quiet, then run the query. Each
    /// keystroke cancels the previous sleep, so at most one sleep is ever
    /// pending. The sleep's CancellationError is swallowed by try?, so
    /// the isCancelled check after it is what actually stops a cancelled
    /// task from firing.
    func scheduleDebouncedSearch(_ query: String) {
        debounceTask?.cancel()
        // Weak self: the task is stored on the model, so a strong capture
        // would be a retain cycle (model -> task -> model) that outlives
        // the page. If the model is gone, the search is gone with it.
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, !Task.isCancelled else { return }
            setQuery(query)
            await load(tab: tab)
        }
    }

    /// One-shot load from onSubmit / a chip tap. Stored so a later
    /// submit supersedes it (cancel + replace) and leaving the page can
    /// cancel it; the .task(id:) loads are not routed through here
    /// (SwiftUI cancels those itself).
    func startLoad(tab: Tab) {
        loadTask?.cancel()
        // Weak self: the task is stored on the model, so a strong capture
        // would be a retain cycle (model -> task -> model).
        loadTask = Task { [weak self] in
            guard let self else { return }
            await load(tab: tab)
        }
    }

    /// One-shot retry from the error row. Same stored-task treatment as
    /// startLoad, so leaving the page cancels a retry in flight.
    func startRetry(tab: Tab) {
        loadTask?.cancel()
        // Weak self: same retain-cycle reason as startLoad.
        loadTask = Task { [weak self] in
            guard let self else { return }
            await retry(tab: tab)
        }
    }

    /// Provider switched while the page is open. Merged results span
    /// all five platforms, so they stay on screen: clearing them would
    /// re-fetch every lane for a change that does not affect them.
    /// Only the suggestions are current-platform, so they refetch for
    /// the new platform on the next load (the suggestions check in
    /// load runs before the loadedTabs early-return).
    ///
    /// The .task(id: authenticationKey) that calls this re-runs on every
    /// appear, not only when the provider changes — so a same-key call
    /// must be a no-op. It used to clear every result and re-fetch them
    /// on every return to the page, which made the whole page jump.
    func reloadForProviderChange() {
        let key = MusicProviderContext.shared.authenticationKey
        guard key != authKeyForResults else { return }
        authKeyForResults = key
        if !Self.supports(tab, provider: MusicProviderContext.shared.current) {
            tab = .all
        }
        // Suggestions are current-platform: an in-flight fetch for the
        // old platform must not land on the new one.
        suggestionsToken = nil
        suggestionsTask?.cancel()
        suggestionsTask = nil
        suggestionsFetchInFlight = false
        suggestionsQuery = ""
        suggestions = []
    }

    /// The disabled set changed while the page is open. A disabled
    /// platform's results must not stay on screen, and its requests
    /// must not run (new searches already filter it via
    /// providerPriority) — so the shown lists are re-derived from the
    /// last snapshots with that platform's copies dropped out. No
    /// refetch: the data is already here. If the scoped platform
    /// itself was disabled, the scope falls back to all-platforms.
    func reloadForDisabledChange() {
        flushPendingSnapshots()
        let disabled = AggregateMode.disabledProvidersSnapshot()
        // Display-only filtering: the stored snapshots keep every
        // platform's copies, so re-enabling a platform restores its
        // results instead of leaving the filtered lists behind.
        if let snapshot = songSnapshot { applySongsSnapshot(snapshot, storing: false) }
        if let snapshot = lyricSnapshot { applyLyricSnapshot(snapshot, storing: false) }
        if let snapshot = artistSnapshot { applyArtistsSnapshot(snapshot, storing: false) }
        if let snapshot = albumSnapshot { applyAlbumsSnapshot(snapshot, storing: false) }
        if let snapshot = playlistSnapshot { applyPlaylistsSnapshot(snapshot, storing: false) }
        if case .provider(let provider) = scope, disabled.contains(provider) {
            scope = .all
        }
        if disabled.contains(.qq) {
            qqSuggestionsTask?.cancel()
            qqSuggestionsTask = nil
            qqSuggestionChips = []
            qqSuggestionsQuery = ""
        }
    }

    /// 当前平台支不支持这个 tab（SearchViewModel.supports）。
    /// nonisolated because it touches no actor state — a test must be
    /// able to call it without hopping to the main actor.
    static nonisolated func supports(_ tab: Tab, provider: MusicProvider) -> Bool {
        switch tab {
        case .all: return true
        case .songs: return provider.supports(.searchSongs)
        case .artists: return provider.supports(.searchArtists)
        case .albums: return provider.supports(.searchAlbums)
        case .playlists: return provider.supports(.searchPlaylists)
        // Only NetEase has a verified lyric-search endpoint; the
        // other platforms get no lyric entry (see
        // MusicAPI.searchLyricsNetease for what was checked).
        case .lyrics: return provider == .netease
        }
    }

    /// Platforms the lyric tab may ask, in display order. One entry
    /// today; the scope picker and the engine both read this, so a
    /// platform without lyric search never appears in either.
    static nonisolated var lyricSearchProviders: [MusicProvider] { [.netease] }

    /// One platform's song batch for a merged search: its own real
    /// search API, nothing else's. NetEase goes through searchNetease
    /// (the dispatching search would follow the current platform);
    /// QQ / Kugou / Qishui / Bodian go through their own song search
    /// and the shared register step, exactly as the single-platform
    /// search does — so each returned Track carries its own platform
    /// handles and plays through its own platform. Qishui has no own
    /// platform object: its search IS the name search, anonymous
    /// (signedPCRequest, no login cookie needed). Bodian's search is
    /// anonymous too (uid -1, no token).
    private func providerSongs(provider: MusicProvider, keyword: String, limit: Int, offset: Int = 0) async throws -> [Track] {
        switch provider {
        case .netease:
            // A plain song search also returns the `lyrics` array
            // when the keyword happens to match lyric text; the
            // matched line belongs on lyric-search rows only, so it
            // is cleared here instead of trailing every song row.
            let found = try await MusicAPI.searchNetease(keyword, type: .songs, limit: limit, offset: offset).songs ?? []
            return found.map { track in
                var track = track
                track.lyricSnippet = nil
                return track
            }
        case .qq:
            return try await PlatformMusicAPI.shared.tracks(QQMusicAPI.shared.searchSongs(keyword: keyword, limit: limit, offset: offset))
        case .kugou:
            return try await PlatformMusicAPI.shared.tracks(KugouMusicAPI.shared.searchSongs(keyword: keyword, limit: limit, offset: offset))
        case .qishui:
            return try await PlatformMusicAPI.shared.tracks(QishuiMusicAPI.shared.search(keyword: keyword, type: .songs, limit: limit, offset: offset).songs)
        case .bodian:
            return try await PlatformMusicAPI.shared.tracks(BodianMusicAPI.shared.searchSongs(keyword: keyword, limit: limit, offset: offset).songs)
        }
    }

    /// One platform's fetch with a 5s cap for every platform except
    /// NetEase (the old single-platform search capped non-NetEase
    /// searches the same way): a slow platform fails its own batch
    /// instead of holding the page. NetEase keeps its existing
    /// uncapped behavior. A timeout throws, so the platform lands in
    /// failedProviders instead of silently dropping its batch.
    private func cappedFetch<T>(_ provider: MusicProvider, _ work: @Sendable @escaping () async throws -> T) async throws -> T {
        // NetEase gets a longer cap (8s) instead of none: an uncapped
        // NetEase held the skeleton for the full transport timeout
        // while every other platform had already answered.
        let capNanoseconds: UInt64 = provider == .netease ? 8_000_000_000 : 5_000_000_000
        let outcome = await withTaskGroup(of: Result<T, Error>?.self) { group in
            group.addTask {
                do { return .success(try await work()) } catch { return .failure(error) }
            }
            group.addTask {
                do { try await Task.sleep(nanoseconds: capNanoseconds) } catch { return nil }
                return .failure(AggregateSearchError.providerTimeout(provider))
            }
            guard let first = await group.next() ?? nil else {
                return Result<T, Error>.failure(CancellationError())
            }
            group.cancelAll()
            return first
        }
        return try outcome.get()
    }

    /// One platform's search, routed by provider instead of the current
    /// platform: NetEase through searchNetease, the rest through the
    /// parameterized platform search.
    private func providerSearch(provider: MusicProvider, keyword: String, type: MusicAPI.SearchType,
                                limit: Int, offset: Int = 0) async throws -> MusicAPI.SearchResult {
        if provider == .netease {
            return try await MusicAPI.searchNetease(keyword, type: type, limit: limit, offset: offset)
        }
        return try await PlatformMusicAPI.shared.search(provider: provider, keyword: keyword,
                                                        type: type, limit: limit, offset: offset)
    }

    /// Merged song search: all five platforms in parallel through the
    /// aggregate engine (strict identity + RRF order + 2.5s grace), each
    /// flush published into `songs` the moment it lands, so the first
    /// result does not wait for the slowest platform. Throws when all
    /// five platforms failed: a single timed-out platform is not a page
    /// failure, but all five failing is. Returns the merged list
    /// (empty when every platform returned no matches — that is an
    /// empty result, not a failure).
    private func loadMergedSongs(keyword: String, limitPerPlatform: Int, requestGeneration: Int) async throws -> [Track] {
        let token = UUID()
        kindLoadTokens[.songs] = token
        let engine = AggregateSearchEngine<Track>(
            providers: MergedSearch.providerPriority.filter { Self.supports(.songs, provider: $0) },
            pageSize: limitPerPlatform,
            mergesWithinProvider: true,
            identity: SearchIdentity.song,
            prefers: { _ in true },
            fetch: { [weak self] provider, limit, offset in
                guard let self else { throw CancellationError() }
                let songs = try await self.cappedFetch(provider) {
                    try await self.providerSongs(provider: provider, keyword: keyword, limit: limit, offset: offset)
                }
                return (songs, nil)
            })
        engine.onSnapshot = { [weak self] snapshot in
            guard let self, generation == requestGeneration, kindLoadTokens[.songs] == token else { return }
            self.queueSnapshot(.songs(snapshot, requestGeneration, token),
                               kind: .songs, settling: snapshot.isSettling)
        }
        songEngine = engine
        let groups = try await engine.run()
        guard generation == requestGeneration else { return [] }
        hasMoreSongs = engine.hasMore
        return groups.map(\.representative)
    }

    /// Next page of merged songs, appended after the listed results.
    func loadMoreSongs() async {
        guard let engine = songEngine, engine.hasMore, !loadingMoreSongs else { return }
        loadingMoreSongs = true
        defer { loadingMoreSongs = false }
        await engine.loadMore()
        hasMoreSongs = engine.hasMore
    }

    /// Lyric search: NetEase only (the one verified lyric-search
    /// endpoint), through the same engine so scope, failure and
    /// pagination behave like the song tab. Rows carry the matched
    /// lyric line in `Track.lyricSnippet`. A disabled NetEase means
    /// no providers at all — an empty result with the tab's note,
    /// never another platform's song search dressed as lyric search.
    private func loadMergedLyrics(keyword: String, limitPerPlatform: Int, requestGeneration: Int) async throws -> [Track] {
        let token = UUID()
        kindLoadTokens[.lyrics] = token
        let engine = AggregateSearchEngine<Track>(
            providers: Self.lyricSearchProviders.filter {
                !AggregateMode.disabledProvidersSnapshot().contains($0)
            },
            pageSize: limitPerPlatform,
            mergesWithinProvider: true,
            identity: SearchIdentity.song,
            prefers: { _ in true },
            fetch: { [weak self] provider, limit, offset in
                guard let self else { throw CancellationError() }
                let result = try await self.cappedFetch(provider) {
                    try await MusicAPI.searchLyricsNetease(keyword, limit: limit, offset: offset)
                }
                return (result.songs ?? [], result.songCount)
            })
        engine.onSnapshot = { [weak self] snapshot in
            guard let self, generation == requestGeneration, kindLoadTokens[.lyrics] == token else { return }
            self.queueSnapshot(.lyrics(snapshot, requestGeneration, token),
                               kind: .lyrics, settling: snapshot.isSettling)
        }
        lyricEngine = engine
        let groups = try await engine.run()
        guard generation == requestGeneration else { return [] }
        hasMoreLyricSongs = engine.hasMore
        return groups.map(\.representative)
    }

    /// Next page of lyric-search results, appended in place.
    func loadMoreLyricSongs() async {
        guard let engine = lyricEngine, engine.hasMore, !loadingMoreLyricSongs else { return }
        loadingMoreLyricSongs = true
        defer { loadingMoreLyricSongs = false }
        await engine.loadMore()
        hasMoreLyricSongs = engine.hasMore
    }

    /// Merged artist search: same engine shape as songs, but a
    /// platform's second namesake never merges into an existing group,
    /// and a copy with a cover is preferred as the shown one.
    private func loadMergedArtists(keyword: String, limitPerPlatform: Int, requestGeneration: Int) async throws -> [ArtistSummary] {
        let token = UUID()
        kindLoadTokens[.artists] = token
        let engine = AggregateSearchEngine<ArtistSummary>(
            providers: MergedSearch.providerPriority.filter { Self.supports(.artists, provider: $0) },
            pageSize: limitPerPlatform,
            identity: SearchIdentity.artist,
            prefers: { !($0.picUrl?.isEmpty ?? true) },
            fetch: { [weak self] provider, limit, offset in
                guard let self else { throw CancellationError() }
                let result = try await self.cappedFetch(provider) {
                    try await self.providerSearch(provider: provider, keyword: keyword, type: .artists, limit: limit, offset: offset)
                }
                return (result.artists ?? [], result.artistCount)
            })
        engine.onSnapshot = { [weak self] snapshot in
            guard let self, generation == requestGeneration, kindLoadTokens[.artists] == token else { return }
            self.queueSnapshot(.artists(snapshot, requestGeneration, token),
                               kind: .artists, settling: snapshot.isSettling)
        }
        artistEngine = engine
        let groups = try await engine.run()
        guard generation == requestGeneration else { return [] }
        hasMoreArtists = engine.hasMore
        return groups.map(\.representative)
    }

    /// Merged album search: same engine shape as artists.
    private func loadMergedAlbums(keyword: String, limitPerPlatform: Int, requestGeneration: Int) async throws -> [AlbumSummary] {
        let token = UUID()
        kindLoadTokens[.albums] = token
        let engine = AggregateSearchEngine<AlbumSummary>(
            providers: MergedSearch.providerPriority.filter { Self.supports(.albums, provider: $0) },
            pageSize: limitPerPlatform,
            identity: SearchIdentity.album,
            prefers: { !($0.picUrl?.isEmpty ?? true) },
            fetch: { [weak self] provider, limit, offset in
                guard let self else { throw CancellationError() }
                let result = try await self.cappedFetch(provider) {
                    try await self.providerSearch(provider: provider, keyword: keyword, type: .albums, limit: limit, offset: offset)
                }
                return (result.albums ?? [], result.albumCount)
            })
        engine.onSnapshot = { [weak self] snapshot in
            guard let self, generation == requestGeneration, kindLoadTokens[.albums] == token else { return }
            self.queueSnapshot(.albums(snapshot, requestGeneration, token),
                               kind: .albums, settling: snapshot.isSettling)
        }
        albumEngine = engine
        let groups = try await engine.run()
        guard generation == requestGeneration else { return [] }
        hasMoreAlbums = engine.hasMore
        return groups.map(\.representative)
    }

    /// Playlist search across all five platforms: playlists belong to
    /// the users of one platform, so equal names mean nothing — the
    /// engine runs with no identity, every playlist its own group,
    /// ordered by reciprocal-rank fusion across the platforms.
    private func loadMergedPlaylists(keyword: String, limitPerPlatform: Int, requestGeneration: Int) async throws -> [PlaylistSummary] {
        let token = UUID()
        kindLoadTokens[.playlists] = token
        let engine = AggregateSearchEngine<PlaylistSummary>(
            providers: MergedSearch.providerPriority.filter { Self.supports(.playlists, provider: $0) },
            pageSize: limitPerPlatform,
            identity: { _ in nil },
            prefers: { _ in true },
            fetch: { [weak self] provider, limit, offset in
                guard let self else { throw CancellationError() }
                let result = try await self.cappedFetch(provider) {
                    try await self.providerSearch(provider: provider, keyword: keyword, type: .playlists, limit: limit, offset: offset)
                }
                return (result.playlists ?? [], result.playlistCount)
            })
        engine.onSnapshot = { [weak self] snapshot in
            guard let self, generation == requestGeneration, kindLoadTokens[.playlists] == token else { return }
            self.queueSnapshot(.playlists(snapshot, requestGeneration, token),
                               kind: .playlists, settling: snapshot.isSettling)
        }
        playlistEngine = engine
        let groups = try await engine.run()
        guard generation == requestGeneration else { return [] }
        hasMorePlaylists = engine.hasMore
        return groups.map(\.representative)
    }

    /// Next page for artists/albums/playlists, appended in place.
    func loadMoreKind(_ tab: Tab) async {
        guard loadingMoreKind == nil else { return }
        loadingMoreKind = tab
        defer { loadingMoreKind = nil }
        switch tab {
        case .artists:
            guard let engine = artistEngine, engine.hasMore else { return }
            await engine.loadMore(); hasMoreArtists = engine.hasMore
        case .albums:
            guard let engine = albumEngine, engine.hasMore else { return }
            await engine.loadMore(); hasMoreAlbums = engine.hasMore
        case .playlists:
            guard let engine = playlistEngine, engine.hasMore else { return }
            await engine.loadMore(); hasMorePlaylists = engine.hasMore
        case .all, .songs, .lyrics:
            return
        }
    }

    /// The shown list for a kind under the current scope: the merged
    /// representatives for the all-platforms scope, one platform's raw
    /// list in its own rank order for a platform scope.
    private func scopedList<Item>(groups: [AggregateSearchEngine<Item>.Group],
                                  perProvider: [MusicProvider: [Item]]) -> [Item] {
        switch scope {
        case .all: return groups.map(\.representative)
        case .provider(let provider): return perProvider[provider] ?? []
        }
    }

    /// Re-derive every shown list from the last snapshots when the
    /// scope changes: no refetch, the engines keep running and their
    /// next snapshots re-derive with the new scope.
    private func applyScope() {
        flushPendingSnapshots()
        if let snapshot = songSnapshot { applySongsSnapshot(snapshot) }
        if let snapshot = lyricSnapshot { applyLyricSnapshot(snapshot) }
        if let snapshot = artistSnapshot { applyArtistsSnapshot(snapshot) }
        if let snapshot = albumSnapshot { applyAlbumsSnapshot(snapshot) }
        if let snapshot = playlistSnapshot { applyPlaylistsSnapshot(snapshot) }
    }

    /// One kind's failure + settling bookkeeping, shared by the four
    /// apply*Snapshot methods: the published failedProviders is the
    /// union across kinds, isSettling is true while any kind settles.
    private func applyKindState(kind: LoadKind, failed: Set<MusicProvider>, settling: Bool) {
        failedByKind[kind] = failed
        publish(\.failedProviders, Set(failedByKind.values.flatMap { $0 }))
        if settling { settlingKinds.insert(kind) } else { settlingKinds.remove(kind) }
        publish(\.isSettling, !settlingKinds.isEmpty)
    }

    private func applySongsSnapshot(_ snapshot: AggregateSearchEngine<Track>.Snapshot, storing: Bool = true) {
        if storing { songSnapshot = snapshot }
        // A platform disabled mid-flight must not publish: the stored
        // snapshot keeps its copies (re-enabling restores them), the
        // shown list drops them.
        let snapshot = snapshot.excluding(AggregateMode.disabledProvidersSnapshot())
        // Search results are a recommendation surface for the local
        // 不感兴趣 / 屏蔽歌手 list: blocked songs never show, in the
        // merged scope or a single platform's.
        publish(\.songs, BlockedContentStore.shared.filtering(
            scopedList(groups: snapshot.groups, perProvider: snapshot.perProvider)))
        let versions = Dictionary(
            snapshot.groups.flatMap { group in group.hits.map { (SearchVersionKey(provider: $0.provider, id: $0.item.id), group.versions) } },
            uniquingKeysWith: { first, _ in first })
        if !versionsEqual(songVersions, versions) { songVersions = versions }
        applyKindState(kind: .songs, failed: snapshot.failedProviders, settling: snapshot.isSettling)
        maybeFetchQQSuggestionChips(snapshot)
    }

    private func applyLyricSnapshot(_ snapshot: AggregateSearchEngine<Track>.Snapshot, storing: Bool = true) {
        if storing { lyricSnapshot = snapshot }
        let snapshot = snapshot.excluding(AggregateMode.disabledProvidersSnapshot())
        publish(\.lyricSongs, BlockedContentStore.shared.filtering(
            scopedList(groups: snapshot.groups, perProvider: snapshot.perProvider)))
        let versions = Dictionary(
            snapshot.groups.flatMap { group in group.hits.map { (SearchVersionKey(provider: $0.provider, id: $0.item.id), group.versions) } },
            uniquingKeysWith: { first, _ in first })
        if !versionsEqual(lyricVersions, versions) { lyricVersions = versions }
        applyKindState(kind: .lyrics, failed: snapshot.failedProviders, settling: snapshot.isSettling)
    }

    /// Whether the QQ suggestion chips are needed for one songs
    /// snapshot: QQ's own batch is missing — failed, or settled-empty —
    /// while other platforms returned songs. Pure so the rule is
    /// unit-testable; the fetch itself lives in
    /// maybeFetchQQSuggestionChips.
    /// nonisolated because it touches no actor state — a test must be
    /// able to call it without hopping to the main actor.
    static nonisolated func qqChipsNeeded(qqFailed: Bool, qqEmpty: Bool, isSettling: Bool,
                                          songsEmpty: Bool) -> Bool {
        guard !songsEmpty else { return false }
        if qqFailed { return true }
        return qqEmpty && !isSettling
    }

    /// QQ 搜索建议兜底（batch 腿 A item 4）：QQ 主搜索返回空或不可用
    /// （失败进 failedProviders）时，用 `searchSuggestions` 的关键词
    /// 顶上——显示为可点按的 chips，点后用该词重新搜索。建议本身不是
    /// 结果：只在已有别平台结果时显示（空页走已有的建议行，不重复）；
    /// 无网 / 无建议时静默不显示，不弹错；QQ 恢复（重试 / 迟到结果）
    /// 后 chips 随即清除，不留 stale 内容。
    private func maybeFetchQQSuggestionChips(_ snapshot: AggregateSearchEngine<Track>.Snapshot) {
        // A disabled QQ gets no requests at all, chips included.
        guard !AggregateMode.disabledProvidersSnapshot().contains(.qq) else { return }
        let qqFailed = snapshot.failedProviders.contains(.qq)
        let qqEmpty = (snapshot.perProvider[.qq] ?? []).isEmpty
        guard Self.qqChipsNeeded(qqFailed: qqFailed, qqEmpty: qqEmpty,
                                 isSettling: snapshot.isSettling, songsEmpty: songs.isEmpty) else {
            // QQ's batch is back (retry / late arrival): the chips are
            // stale. A snapshot while QQ is still in flight also lands
            // here — it cancels a fetch that has nothing to answer yet,
            // and the failing snapshot refetches it.
            qqSuggestionsTask?.cancel()
            qqSuggestionsTask = nil
            qqSuggestionChips = []
            qqSuggestionsQuery = ""
            return
        }
        guard qqSuggestionsQuery != query else { return }
        qqSuggestionsQuery = query
        let keyword = query
        let requestGeneration = generation
        qqSuggestionsTask?.cancel()
        // Weak self: same retain-cycle reason as the suggestions task.
        qqSuggestionsTask = Task { [weak self] in
            let chips = (try? await QQMusicAPI.shared.searchSuggestions(keyword: keyword)) ?? []
            guard let self, !Task.isCancelled, generation == requestGeneration else { return }
            qqSuggestionChips = Array(chips.prefix(8))
            qqSuggestionsTask = nil
        }
    }

    private func applyArtistsSnapshot(_ snapshot: AggregateSearchEngine<ArtistSummary>.Snapshot, storing: Bool = true) {
        if storing { artistSnapshot = snapshot }
        let snapshot = snapshot.excluding(AggregateMode.disabledProvidersSnapshot())
        publish(\.artists, BlockedContentStore.shared.filteringArtists(
            scopedList(groups: snapshot.groups, perProvider: snapshot.perProvider)))
        let versions = Dictionary(
            snapshot.groups.flatMap { group in group.hits.map { (SearchVersionKey(provider: $0.provider, id: $0.item.id), group.versions) } },
            uniquingKeysWith: { first, _ in first })
        if !versionsEqual(artistVersions, versions) { artistVersions = versions }
        applyKindState(kind: .artists, failed: snapshot.failedProviders, settling: snapshot.isSettling)
    }

    private func applyAlbumsSnapshot(_ snapshot: AggregateSearchEngine<AlbumSummary>.Snapshot, storing: Bool = true) {
        if storing { albumSnapshot = snapshot }
        let snapshot = snapshot.excluding(AggregateMode.disabledProvidersSnapshot())
        publish(\.albums, BlockedContentStore.shared.filteringAlbums(
            scopedList(groups: snapshot.groups, perProvider: snapshot.perProvider)))
        let versions = Dictionary(
            snapshot.groups.flatMap { group in group.hits.map { (SearchVersionKey(provider: $0.provider, id: $0.item.id), group.versions) } },
            uniquingKeysWith: { first, _ in first })
        if !versionsEqual(albumVersions, versions) { albumVersions = versions }
        applyKindState(kind: .albums, failed: snapshot.failedProviders, settling: snapshot.isSettling)
    }

    private func applyPlaylistsSnapshot(_ snapshot: AggregateSearchEngine<PlaylistSummary>.Snapshot, storing: Bool = true) {
        if storing { playlistSnapshot = snapshot }
        let snapshot = snapshot.excluding(AggregateMode.disabledProvidersSnapshot())
        publish(\.playlists, BlockedContentStore.shared.filteringPlaylists(
            scopedList(groups: snapshot.groups, perProvider: snapshot.perProvider)))
        publish(\.playlistProviders, Dictionary(
            snapshot.perProvider.flatMap { provider, items in items.map { (SearchVersionKey(provider: provider, id: $0.id), provider) } },
            uniquingKeysWith: { first, _ in first }))
        applyKindState(kind: .playlists, failed: snapshot.failedProviders, settling: snapshot.isSettling)
    }

    /// Suggestion rows for a query, from the current platform's real
    /// suggestion endpoint. Qishui / Bodian have no verified callable
    /// suggestion endpoint in Core (their catalog names are unimplemented,
    /// and live probes return parameter errors), so they return no rows
    /// instead of invented ones.
    private static func fetchSuggestions(for keyword: String) async -> [SearchSuggestion] {
        switch MusicProviderContext.shared.current {
        case .netease:
            guard let body = try? await MusicAPI.searchSuggest(keyword) else { return [] }
            var rows: [SearchSuggestion] = []
            for track in (body.songs ?? []).prefix(4) {
                rows.append(SearchSuggestion(id: "song:\(track.id)", title: track.name,
                                             subtitle: track.artistNames.isEmpty ? nil : track.artistNames,
                                             kind: .song, coverURL: track.album.picUrl?.resizedImageURL(96)))
            }
            for artist in (body.artists ?? []).prefix(2) {
                rows.append(SearchSuggestion(id: "artist:\(artist.id)", title: artist.name,
                                             subtitle: String(localized: "歌手"), kind: .artist,
                                             coverURL: artist.picUrl?.resizedImageURL(96)))
            }
            for album in (body.albums ?? []).prefix(2) {
                rows.append(SearchSuggestion(id: "album:\(album.id)", title: album.name,
                                             subtitle: album.artistName, kind: .album,
                                             coverURL: album.picUrl?.resizedImageURL(96)))
            }
            return rows
        case .qq:
            guard let keywords = try? await QQMusicAPI.shared.searchSuggestions(keyword: keyword) else { return [] }
            return Array(keywords.prefix(8)).map {
                SearchSuggestion(id: "keyword:\($0)", title: $0, subtitle: nil, kind: .keyword, coverURL: nil)
            }
        case .kugou:
            guard let keywords = try? await KugouMusicAPI.shared.searchSuggestions(keyword: keyword) else { return [] }
            return Array(keywords.prefix(8)).map {
                SearchSuggestion(id: "keyword:\($0)", title: $0, subtitle: nil, kind: .keyword, coverURL: nil)
            }
        case .qishui, .bodian:
            return []
        }
    }

    /// QQ hot search (GetHotkeyForQQMusicMobile, top 10). Other platforms
    /// have no callable hot-search endpoint in Core, so the section stays
    /// hidden there instead of showing invented words. A failed fetch
    /// leaves the list empty — the section hides, no error row for an
    /// auxiliary block.
    func loadHotWordsIfNeeded() async {
        guard MusicProviderContext.shared.current == .qq else {
            hotWords = []
            return
        }
        guard hotWords.isEmpty else { return }
        hotWords = (try? await QQMusicAPI.shared.hotKeys(limit: 10)) ?? []
    }

    /// Retry a failed tab: clear the failure flag first so the spinner
    /// shows during the retry, then walk the normal load path. Also
    /// drops the tab from loadedTabs so a partial failure (some
    /// platforms failed, results on screen) retries too — the engines
    /// are rebuilt fresh and their first snapshots replace the lists.
    /// Old results stay visible until the new snapshots land.
    func retry(tab: Tab) async {
        failedTabs.remove(tab)
        loadedTabs.remove(tab)
        failedByKind.removeAll()
        failedProviders = []
        settlingKinds.removeAll()
        isSettling = false
        await load(tab: tab)
    }

    func load(tab: Tab) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let requestGeneration = generation

        // Suggestions are query-scoped, not tab-scoped: fetch once per
        // query (tab switches reuse them) and show them while this tab
        // has no results yet — during load, on failure, or settled-empty.
        // This check runs before the loadedTabs early-return, so coming
        // back to the page refetches suggestions that cancelPendingWork
        // cancelled while away, without reloading the lanes.
        if suggestionsQuery != trimmed {
            suggestionsQuery = trimmed
            suggestionsFetchInFlight = true
            let token = UUID()
            suggestionsToken = token
            // Weak self: the task is stored on the model, so a strong
            // capture would be a retain cycle (model -> task -> model).
            // If the model is gone, the suggestions are gone with it.
            suggestionsTask = Task { [weak self] in
                let fetched = await Self.fetchSuggestions(for: trimmed)
                // A cancelled task still runs its post-await code (try?
                // swallows the CancellationError), so the isCancelled
                // check is what keeps a cancelled fetch from wiping the
                // bookkeeping of the fetch that replaced it.
                guard let self, !Task.isCancelled, generation == requestGeneration,
                      suggestionsToken == token else { return }
                suggestions = fetched
                suggestionsFetchInFlight = false
                suggestionsTask = nil
            }
        }

        guard !loadedTabs.contains(tab) else { return }
        loadedTabs.insert(tab)
        loadingTabs.insert(tab)
        defer {
            if generation == requestGeneration { loadingTabs.remove(tab) }
        }

        // A failed request leaves the tab unloaded so submitting again retries
        // instead of keeping an empty result for this query.
        switch tab {
        case .all:
            // Each lane publishes the moment it lands: a fast songs
            // result must not wait for the 5s-capped playlists lane.
            var anyLaneFailed = false
            await withTaskGroup(of: Bool.self) { group in
                // Merged lanes: all five platforms in parallel through
                // the aggregate engine; each flush publishes into the
                // lane's list on arrival. A lane only reports success
                // or failure here — its list is already published, so
                // a failed lane must not clear the other lanes'
                // results. Cancellation is not a failure.
                group.addTask {
                    do {
                        _ = try await self.loadMergedSongs(keyword: trimmed, limitPerPlatform: 12, requestGeneration: requestGeneration)
                        return true
                    } catch is CancellationError { return true } catch { return false }
                }
                group.addTask {
                    do {
                        _ = try await self.loadMergedArtists(keyword: trimmed, limitPerPlatform: 10, requestGeneration: requestGeneration)
                        return true
                    } catch is CancellationError { return true } catch { return false }
                }
                group.addTask {
                    do {
                        _ = try await self.loadMergedAlbums(keyword: trimmed, limitPerPlatform: 10, requestGeneration: requestGeneration)
                        return true
                    } catch is CancellationError { return true } catch { return false }
                }
                group.addTask {
                    do {
                        _ = try await self.loadMergedPlaylists(keyword: trimmed, limitPerPlatform: 10, requestGeneration: requestGeneration)
                        return true
                    } catch is CancellationError { return true } catch { return false }
                }
                for await ok in group {
                    guard generation == requestGeneration else {
                        group.cancelAll()
                        return
                    }
                    if !ok { anyLaneFailed = true }
                }
            }
            guard generation == requestGeneration else { return }
            // A cancelled load is not a loaded tab: coming back must
            // refetch instead of showing partial results as final.
            if Task.isCancelled {
                loadedTabs.remove(tab)
                return
            }
            if anyLaneFailed {
                loadedTabs.remove(tab)
                failedTabs.insert(tab)
            } else {
                failedTabs.remove(tab)
            }
        case .songs:
            // Merged across all five platforms (30 each). A single
            // platform failing is not a page failure; all five
            // failing is (retryable via the error row). Empty is an
            // empty result, not a failure.
            do {
                _ = try await loadMergedSongs(keyword: trimmed, limitPerPlatform: 30, requestGeneration: requestGeneration)
                guard generation == requestGeneration else { return }
                failedTabs.remove(tab)
            } catch is CancellationError {
                if generation == requestGeneration { loadedTabs.remove(tab) }
                return
            } catch {
                guard generation == requestGeneration else { return }
                loadedTabs.remove(tab)
                failedTabs.insert(tab)
            }
        case .lyrics:
            do {
                _ = try await loadMergedLyrics(keyword: trimmed, limitPerPlatform: 30, requestGeneration: requestGeneration)
                guard generation == requestGeneration else { return }
                failedTabs.remove(tab)
            } catch is CancellationError {
                if generation == requestGeneration { loadedTabs.remove(tab) }
                return
            } catch {
                guard generation == requestGeneration else { return }
                loadedTabs.remove(tab)
                failedTabs.insert(tab)
            }
        case .artists:
            do {
                _ = try await loadMergedArtists(keyword: trimmed, limitPerPlatform: 50, requestGeneration: requestGeneration)
                guard generation == requestGeneration else { return }
                failedTabs.remove(tab)
            } catch is CancellationError {
                if generation == requestGeneration { loadedTabs.remove(tab) }
                return
            } catch {
                guard generation == requestGeneration else { return }
                loadedTabs.remove(tab)
                failedTabs.insert(tab)
            }
        case .albums:
            do {
                _ = try await loadMergedAlbums(keyword: trimmed, limitPerPlatform: 50, requestGeneration: requestGeneration)
                guard generation == requestGeneration else { return }
                failedTabs.remove(tab)
            } catch is CancellationError {
                if generation == requestGeneration { loadedTabs.remove(tab) }
                return
            } catch {
                guard generation == requestGeneration else { return }
                loadedTabs.remove(tab)
                failedTabs.insert(tab)
            }
        case .playlists:
            do {
                _ = try await loadMergedPlaylists(keyword: trimmed, limitPerPlatform: 50, requestGeneration: requestGeneration)
                guard generation == requestGeneration else { return }
                failedTabs.remove(tab)
            } catch is CancellationError {
                if generation == requestGeneration { loadedTabs.remove(tab) }
                return
            } catch {
                guard generation == requestGeneration else { return }
                loadedTabs.remove(tab)
                failedTabs.insert(tab)
            }
        }
    }
}

/// Search-only section metrics (W4 visual leg): section gaps come from
/// the shared `Theme.Layout.sectionSpacing` (32pt iOS / 36pt macOS).
/// Cover-shelf row for 17pt card titles: 222pt (`searchCoverShelfHeight`),
/// the same height the home shelves use; the 224pt value was sized for
/// the old 20pt titles. macOS mirrors home (230).
#if os(iOS)
private let searchCoverShelfHeight: CGFloat = 222
#else
private let searchCoverShelfHeight: CGFloat = 230
#endif

struct SearchView: View {
    @StateObject private var model: SearchViewModel
    @StateObject private var history = SearchHistory.shared
    /// The aggregate disabled set: a platform disabled while this page
    /// is open must drop out of the shown results (see
    /// reloadForDisabledChange), not linger until the next query.
    @ObservedObject private var mode = AggregateMode.shared
    @State private var searchText: String = ""
    /// 听歌识曲 sheet (batch 腿 A item 1 入口，网易 afp 指纹):
    /// 导航栏 waveform 按钮打开，SongRecognitionView 自带关闭。
    @State private var showsRecognition = false
    /// 多选下载（batch 腿 A item 17）：与 PlaylistDetailView /
    /// AlbumDetailView / LikedSongsView 完全相同的接线——工具栏「多选」
    /// 按钮 + selection: 透传 + 底部栏。只在单曲 tab 接：综合 tab 的
    /// 单曲栏只露前 6 首，全选会选中看不见的行，与“所见即所选”相悖。
    @State private var isSelecting = false
    @State private var selectedIDs: Set<Int> = []
    /// Scroll position for the outer ScrollView (pop-back jump):
    /// returning from an artist / album / playlist detail, the page
    /// first landed ~118pt too far down and ~0.3s later snapped back.
    /// The `.scrollPosition` anchor (build 6) did not hold on device,
    /// so the page keeps its offset at the UIKit level instead — see
    /// ScrollOffsetKeeper. Only the mixed-results ScrollView carries
    /// it; the songs lane is a TrackListScrollView (its own keeper) and
    /// songs never push a detail anyway. Tapping a song plays it.
    @StateObject private var offsetKeeper = ScrollOffsetKeeper()
    /// Suggestion-row artwork and height, the same 52pt / 68pt as a
    /// TrackRow (TrackList.swift): suggestion rows used to stand 80pt
    /// (56pt artwork + 12pt padding each side) against the 68pt rows
    /// that replace them, so the list visibly shrank on load.
    @ScaledMetric(relativeTo: .body) private var suggestionArtworkSize: CGFloat = 52
    @ScaledMetric(relativeTo: .body) private var suggestionRowHeight: CGFloat = 68
    @Environment(\.openDestination) private var openDestination

    init(query: String) {
        _model = StateObject(wrappedValue: SearchViewModel(query: query))
        _searchText = State(initialValue: query)
    }

    /// Run a search from a chip (history or hot word): show it in the field,
    /// record it, and load.
    private func runSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        searchText = trimmed
        model.submit(trimmed)
        model.startLoad(tab: model.tab)
    }

    var body: some View {
        searchContent
        #if os(iOS)
        // iPad enters SearchView from the sidebar, where the desktop window
        // toolbar search field is unavailable. On macOS, MainWindow owns the
        // only search field and navigates here with its submitted query.
        // Keep the field pinned under the title. The default drawer collapses
        // until the page scrolls, and the empty search page has nothing to
        // scroll, so the field stayed hidden on the iPhone Search tab.
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "搜索歌曲、歌词、歌手、专辑、歌单"
        )
        .onSubmit(of: .search) {
            model.submit(searchText)
            model.startLoad(tab: model.tab)
        }
        .onChange(of: searchText) { newValue in
            // Debounce-then-clear: the old results stay visible while the
            // user is still typing, and are cleared only when the debounced
            // load actually starts (setQuery clears them). The debounce
            // lives on the model so a new keystroke — or leaving the page
            // — cancels the pending sleep instead of leaving a detached
            // Task to fire on a stale value.
            model.scheduleDebouncedSearch(newValue)
        }
        #endif
        // No system title on iOS: the 34pt in-content title above is the
        // page title (same as home — the small nav title plus the big
        // in-content title showed the name twice at rest). macOS keeps
        // the title: the desktop band reads it from the window title.
        #if os(macOS)
        .navigationTitle("搜索")
        #endif
        .task(id: model.tab) {
            await model.load(tab: model.tab)
        }
        .task(id: MusicProviderContext.shared.authenticationKey) {
            // Provider switched: re-run the same query on the new
            // platform instead of leaving the old platform's results
            // on screen. (The hot-words task below only lives in the
            // empty-search tree, so it cannot do this.)
            model.reloadForProviderChange()
            await model.load(tab: model.tab)
        }
        .onChange(of: mode.disabledProviders) { _ in
            // A platform disabled while the page is open: drop its
            // results from the shown lists (no refetch — the snapshots
            // are re-derived), and stop any request to it.
            model.reloadForDisabledChange()
        }
        // The .task loads above are cancelled by SwiftUI when the page
        // goes away; the detached work (suggestions fetch, one-shot
        // submit load, debounce sleep) is not — cancel it explicitly
        // so leaving the page leaves no request running for it.
        .onDisappear {
            model.cancelPendingWork()
        }
        #if os(iOS)
        // 听歌识曲入口（batch 腿 A item 1，网易 afp 指纹）：
        // 导航栏 waveform 按钮，样式照本 app 其他工具栏按钮（纯图标
        // Label，不写死颜色）。macOS 没有这个工具栏位：搜索框在主窗口
        // 工具栏里，入口只在 iOS 导航栏出现。
        .toolbar {
            // 多选下载（item 17）：只在单曲 tab 有歌时出现——综合 tab
            // 的单曲栏只露前 6 首，那里没有可勾选的完整列表。
            if model.tab == .songs, !model.songs.isEmpty {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(isSelecting ? "完成" : "多选") { toggleSelectionMode() }
                        .accessibilityIdentifier("searchMultiSelectButton")
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { showsRecognition = true } label: {
                    Label("听歌识曲", systemImage: "waveform")
                }
                .accessibilityLabel("听歌识曲")
            }
        }
        #endif
        .sheet(isPresented: $showsRecognition) {
            SongRecognitionView()
        }
        // 查询变了 / 离开单曲 tab，旧的勾选就失效了（被选中的歌已经
        // 不在列表里 / 当前 tab 没有可勾选的行）：直接退出多选，不留
        // stale 的勾选集。
        .onChange(of: model.query) { _ in exitSelectionMode() }
        .onChange(of: model.tab) { newTab in
            if newTab != .songs { exitSelectionMode() }
        }
        .trackMultiSelectBar(isSelecting: isSelecting, tracks: model.songs,
                             selectedIDs: $selectedIDs, owner: "search:\(model.query)",
                             name: String(localized: "搜索结果")) {
            exitSelectionMode()
        }
    }

    /// 进入 / 退出多选下载（item 17，与 LikedSongsView 同款）：进出都
    /// 先清勾选集， stale 的勾选绝不带进下一次。
    private func toggleSelectionMode() {
        withAnimation(AppAnimation.spring) {
            isSelecting.toggle()
            selectedIDs.removeAll()
        }
    }

    private func exitSelectionMode() {
        guard isSelecting || !selectedIDs.isEmpty else { return }
        withAnimation(AppAnimation.spring) {
            isSelecting = false
            selectedIDs.removeAll()
        }
    }

    @ViewBuilder
    private var searchContent: some View {
        #if os(macOS)
        if model.tab == .songs, !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            // Header→rows and rows→footer gaps are section gaps
            // (34pt macOS), not the 20pt default.
            TrackListScrollView(trackIDs: model.songs.map(\.id), spacing: Theme.Layout.sectionSpacing) {
                VStack(spacing: Theme.Layout.sectionSpacing) {
                    tabPicker
                    scopePicker
                    suggestionSection
                    qqSuggestionChipsSection
                    if model.isLoading && currentEmpty {
                        SongRowsSkeleton(rows: 4)
                    } else if model.failedTabs.contains(model.tab) && currentEmpty {
                        ErrorStateView(message: String(localized: "网络连接失败")) {
                            model.startRetry(tab: model.tab)
                        }
                        .frame(minHeight: 300)
                    } else if model.songs.isEmpty, model.loadedTabs.contains(.songs) {
                        // Only once this query's load has landed: before
                        // the first load starts the page would otherwise
                        // flash "没有找到相关结果" for a query that has
                        // not run yet.
                        EmptyStateView(icon: "magnifyingglass", title: "没有找到相关结果")
                            .frame(minHeight: 300)
                    }
                }
            } rows: { layout in
                TrackListView(tracks: model.songs, selection: isSelecting ? $selectedIDs : nil,
                              layout: layout, versions: model.songVersions)
                    .padding(.horizontal, Theme.Layout.contentInset - 10)
            } footer: {
                resultsFootnote
                if isSelecting {
                    // Room for the multi-select bar, so the last rows
                    // scroll clear of it (the clearance spacer below
                    // only covers the mini player / tab bar).
                    Color.clear.frame(height: TrackMultiSelectBar.reservedHeight)
                }
                // 16pt below the spacer, the bottom breathing every
                // browsing page uses (rows→spacer gap is `spacing` above).
                PlayerClearanceSpacer()
                    .padding(.bottom, Theme.Layout.pageBottomPadding)
            }
        } else {
            mixedResults.clipped()
        }
        #else
        mixedResults
        #endif
    }

    private var mixedResults: some View {
        ScrollView {
            // Lazy: the 综合 shelves and the kind grids below the
            // fold are built as they scroll in, not all up front —
            // a plain VStack measured every section (and every
            // card in it) on the first frame of every result burst.
            LazyVStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                #if os(iOS)
                // Big title + avatar on the 24pt content edge (see
                // PageTitleHeader), under the pinned search field.
                PageTitleHeader(title: "搜索")
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.top, Theme.Layout.pageTopPadding)
                #endif
                if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                    tabPicker
                    scopePicker

                    suggestionSection
                    qqSuggestionChipsSection

                    if model.isLoading && currentEmpty {
                        loadingSkeleton
                    } else if model.failedTabs.contains(model.tab) && currentEmpty {
                        ErrorStateView(message: String(localized: "网络连接失败")) {
                            model.startRetry(tab: model.tab)
                        }
                        .frame(minHeight: 300)
                    } else {
                        tabContent
                        resultsFootnote
                    }
                } else {
                    emptySearchPrompt
                }
                if isSelecting {
                    // Room for the multi-select bar, so the last rows
                    // scroll clear of it (the clearance spacer below
                    // only covers the mini player / tab bar).
                    Color.clear.frame(height: TrackMultiSelectBar.reservedHeight)
                }
                PlayerClearanceSpacer()
            }
            // Same bottom breathing as the home page (contentInset − 8
            // below the clearance spacer).
            .padding(.bottom, Theme.Layout.pageBottomPadding)
            .scrollOffsetKeeping(keeper: offsetKeeper)
        }
    }

    private var tabPicker: some View {
        Picker("", selection: $model.tab) {
            ForEach(SearchViewModel.Tab.allCases.filter { SearchViewModel.supports($0, provider: MusicProviderContext.shared.current) }) { tab in
                Text(LocalizedStringKey(tab.rawValue)).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
        .labelsHidden()
        // Glass tray, like the aggregate mode switch, so the two
        // stacked pickers read as surfaces instead of bare controls.
        .padding(4)
        .background(Theme.Surface.wash,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
        .padding(.horizontal, Theme.Layout.contentInset)
        #if os(macOS)
        // iOS drops this: the in-content "搜索" title header above
        // carries the page-top padding there.
        .padding(.top, Theme.Layout.pageTopPadding)
        #endif
    }

    /// Platform scope: all five merged, or one platform's raw list.
    /// The kind picker above is the primary dimension (large); this
    /// one is secondary (regular size), so the two stacked segmented
    /// controls do not compete. Shown only with a query: an empty
    /// search has no results to scope.
    private var scopePicker: some View {
        Picker("", selection: $model.scope) {
            Text("全部").tag(SearchViewModel.Scope.all)
            // On the lyric tab only platforms with lyric search get
            // a scope entry; the rest have no lyric results to scope.
            ForEach(model.tab == .lyrics
                        ? SearchViewModel.lyricSearchProviders
                        : MergedSearch.providerPriority, id: \.self) { provider in
                Text(provider.shortName).tag(SearchViewModel.Scope.provider(provider))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(4)
        .background(Theme.Surface.wash,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
        .padding(.horizontal, Theme.Layout.contentInset)
    }

    /// Failed providers in platform order, for the footnote below.
    private var failedProviderNames: String {
        MergedSearch.providerPriority.filter { model.failedProviders.contains($0) }
            .map(\.shortName).joined(separator: "、")
    }

    /// Footnote under the results: more results still arriving, or a
    /// partial failure with the platforms that missed and a retry.
    /// Hidden while the tab has nothing yet (the skeleton and the
    /// error row cover those states).
    @ViewBuilder
    private var resultsFootnote: some View {
        if currentEmpty, !model.failedProviders.isEmpty, !model.isSettling,
           model.loadedTabs.contains(model.tab) {
            // Partial failure with nothing to show is not "no results":
            // name the platforms that missed and offer retry.
            VStack(spacing: Theme.Spacing.control) {
                Text("部分平台结果未能加载（\(failedProviderNames)）")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("重试") { model.startRetry(tab: model.tab) }
                    .buttonStyle(.smallCapsule())
            }
            .padding(Theme.Spacing.component)
            .background(Theme.Surface.wash,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                    .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
            )
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, Theme.Layout.contentInset)
        } else if !currentEmpty {
            if model.isSettling {
                HStack(spacing: Theme.Spacing.small) {
                    ProgressView().controlSize(.small)
                    Text("更多结果加载中…")
                        .font(Theme.Typography.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, Theme.Spacing.component)
                .padding(.vertical, Theme.Spacing.small)
                .background(Theme.Surface.wash, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, Theme.Layout.contentInset)
            } else if !model.failedProviders.isEmpty {
                HStack(spacing: Theme.Spacing.control) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.tertiary)
                    Text("部分平台结果未能加载（\(failedProviderNames)）")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                    Button("重试") { model.startRetry(tab: model.tab) }
                        .buttonStyle(.smallCapsule())
                }
                .padding(.horizontal, Theme.Spacing.component)
                .padding(.vertical, Theme.Spacing.small)
                .background(Theme.Surface.wash,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                        .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                )
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, Theme.Layout.contentInset)
            }
        }
    }

    private var emptySearchPrompt: some View {
        // History block / hot search / bare empty state are sections of
        // this page, so they sit 28pt apart like every other section
        // (was Theme.Spacing.group, 24pt).
        VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
            if !history.records.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                    HStack {
                        SectionHeader(title: "搜索记录", auxiliary: true)
                        Button("清除") { history.clear() }
                            .buttonStyle(.smallCapsule())
                    }
                    .padding(.horizontal, Theme.Layout.contentInset)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Theme.Spacing.control) {
                            // The spacer compensates the 12pt HStack spacing
                            // so the first chip lands on the 24pt line, like
                            // the Explore chips (12 + 12) and the home
                            // region chips (16 + 8).
                            Spacer().frame(width: Theme.Layout.contentInset - Theme.Spacing.control)
                            ForEach(history.records, id: \.self) { record in
                                HistoryChip(record: record,
                                            onSearch: { runSearch(record) },
                                            onDelete: {
                                                withAnimation(AppAnimation.quick) { history.remove(record) }
                                            })
                            }
                            Spacer().frame(width: Theme.Layout.contentInset - Theme.Spacing.control)
                        }
                        .padding(.vertical, Theme.Spacing.small)
                    }
                    .shelfEdgeClip()
                }
            }
            if MusicProviderContext.shared.current == .qq, !model.hotWords.isEmpty {
                hotSearchSection
            }
            if history.records.isEmpty
                && (MusicProviderContext.shared.current != .qq || model.hotWords.isEmpty) {
                // Bare empty state: no slogan, no hint. The search field
                // above is the affordance; recents appear here once they exist.
                EmptyStateView(icon: "magnifyingglass", title: "搜索")
                    .frame(minHeight: 300)
            }
        }
        #if os(macOS)
        // iOS drops this: the in-content "搜索" title header above
        // carries the page-top padding there.
        .padding(.top, Theme.Layout.pageTopPadding)
        #endif
        .task(id: MusicProviderContext.shared.authenticationKey) {
            await model.loadHotWordsIfNeeded()
        }
    }

    /// QQ hot search: a numbered list (Apple Music trending style), one
    /// row per word. Only rendered for QQ with a loaded list — every other
    /// platform has no real hot-search endpoint, so no block at all.
    private var hotSearchSection: some View {
        VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
            SectionHeader(title: "热门搜索", auxiliary: true)
                .padding(.horizontal, Theme.Layout.contentInset)
            VStack(spacing: 0) {
                ForEach(Array(model.hotWords.enumerated()), id: \.offset) { index, word in
                    Button { runSearch(word) } label: {
                        HStack(spacing: Theme.Spacing.control) {
                            Text("\(index + 1)")
                                .font(index < 3
                                      ? .system(.title3, design: .rounded).weight(.bold).monospacedDigit()
                                      : .system(.body, design: .rounded).weight(.semibold).monospacedDigit())
                                .foregroundStyle(index < 3 ? Theme.accentText : Color.secondary)
                                .frame(width: 28, alignment: .leading)
                            Text(word)
                                .font(Theme.Typography.body.weight(.semibold))
                                .tracking(-0.2)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "arrow.up.left")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, Theme.Spacing.component)
                        .padding(.vertical, Theme.Spacing.control)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.interactiveRow)
                    if index < model.hotWords.count - 1 {
                        Divider()
                            .padding(.leading, Theme.Spacing.component + 28 + Theme.Spacing.control)
                    }
                }
            }
            .padding(.vertical, Theme.Spacing.tight)
            .background(Theme.Surface.cardFill,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                    .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
            )
            .themeShadow(Theme.Shadow.card)
            .padding(.horizontal, Theme.Layout.contentInset)
        }
    }

    /// Suggestion rows for the current query, shown only while this tab
    /// has no results (loading, failed, or settled-empty). Tapping a row
    /// searches for its title. NetEase rows carry the entity's cover;
    /// QQ rows are plain keywords.
    private var suggestionSection: some View {
        Group {
            if !model.suggestions.isEmpty, currentEmpty {
                VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                    SectionHeader(title: "搜索建议", auxiliary: true)
                        .padding(.horizontal, Theme.Layout.contentInset)
                    VStack(spacing: 0) {
                        ForEach(Array(model.suggestions.enumerated()), id: \.element.id) { index, suggestion in
                            Button { runSearch(suggestion.title) } label: {
                                HStack(spacing: Theme.Spacing.control) {
                                    suggestionIcon(for: suggestion)
                                    VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                                        Text(suggestion.title)
                                            .font(Theme.Typography.body.weight(.semibold))
                                            .tracking(-0.2)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if let subtitle = suggestion.subtitle, !subtitle.isEmpty {
                                            Text(subtitle)
                                                .font(Theme.Typography.secondary)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.left")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, Theme.Spacing.component)
                                .frame(height: suggestionRowHeight)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.interactiveRow)
                            if index < model.suggestions.count - 1 {
                                Divider()
                                    .padding(.leading, Theme.Spacing.component + suggestionArtworkSize + Theme.Spacing.control)
                            }
                        }
                    }
                    .padding(.vertical, Theme.Spacing.tight)
                    .background(Theme.Surface.cardFill,
                                in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                            .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                    )
                    .themeShadow(Theme.Shadow.card)
                    .padding(.horizontal, Theme.Layout.contentInset)
                }
            }
        }
    }

    /// QQ 搜索建议 chips（batch 腿 A item 4）：QQ 主搜索失败 / 返回空、
    /// 但别平台有歌时才出现——空页走上面的建议行，这里不重复。chips
    /// 是建议不是结果：点后用该词重新搜索。样式照 HistoryChip（15pt
    /// 半粗字、16pt 横 / 10pt 纵内边距、.primary 0.06 胶囊底），前面
    /// 加一个放大镜表示“换词搜”，不冒充成歌曲行。
    private var qqSuggestionChipsSection: some View {
        Group {
            if !model.qqSuggestionChips.isEmpty, !model.songs.isEmpty,
               model.tab == .all || model.tab == .songs {
                VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                    SectionHeader(title: "QQ 搜索建议", auxiliary: true)
                        .padding(.horizontal, Theme.Layout.contentInset)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Theme.Spacing.control) {
                            // The spacer compensates the 12pt HStack spacing
                            // so the first chip lands on the 24pt line, like
                            // the history chips above.
                            Spacer().frame(width: Theme.Layout.contentInset - Theme.Spacing.control)
                            ForEach(model.qqSuggestionChips, id: \.self) { chip in
                                Button { runSearch(chip) } label: {
                                    HStack(spacing: Theme.Spacing.tight) {
                                        Image(systemName: "magnifyingglass")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                        Text(chip)
                                            .font(.system(size: 15, weight: .semibold))
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, Theme.Spacing.component)
                                    .padding(.vertical, 10)
                                    .background(Capsule().fill(Theme.Surface.wash))
                                    .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                                    .themeShadow(Theme.Shadow.cover)
                                    .foregroundStyle(.primary)
                                }
                                .buttonStyle(.pressable)
                                .accessibilityLabel("用“\(chip)”重新搜索")
                            }
                        }
                        .padding(.vertical, Theme.Spacing.small)
                    }
                    .shelfEdgeClip()
                }
            }
        }
    }

    /// Loading skeleton mirroring the tab's content shape: song rows plus
    /// one cover shelf for 综合, song rows for 单曲, a card grid for
    /// 歌手 / 专辑 / 歌单. Shown only while the tab has nothing yet — the
    /// moment the first lane lands, currentEmpty turns false and real rows
    /// replace it. Reuses the Phase 1 / Phase 4 skeleton components
    /// (rows: 4 for a 300pt zone).
    @ViewBuilder
    private var loadingSkeleton: some View {
        switch model.tab {
        case .all:
            VStack(alignment: .leading, spacing: Theme.Layout.sectionSpacing) {
                SongRowsSkeleton(rows: 4)
                SkeletonShelf(cardSize: 160, rowHeight: Theme.Layout.coverShelfHeight, titleHeight: 28)
                    .padding(.horizontal, Theme.Layout.contentInset)
            }
        case .songs, .lyrics:
            SongRowsSkeleton(rows: 4)
        case .artists, .albums, .playlists:
            CardGrid {
                ForEach(0..<6, id: \.self) { _ in SkeletonCardView() }
            }
            .padding(.horizontal, Theme.Layout.contentInset)
        }
    }

    @ViewBuilder
    private func suggestionIcon(for suggestion: SearchSuggestion) -> some View {
        switch suggestion.kind {
        case .keyword:
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Theme.accentText)
                .frame(width: suggestionArtworkSize, height: suggestionArtworkSize)
                .background(Theme.accent.opacity(0.10), in: Circle())
                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        case .artist:
            CachedAsyncImage(url: suggestion.coverURL)
                .frame(width: suggestionArtworkSize, height: suggestionArtworkSize)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(Theme.Shadow.cover)
        case .song, .album:
            CachedAsyncImage(url: suggestion.coverURL)
                .frame(width: suggestionArtworkSize, height: suggestionArtworkSize)
                .haoCoverTreatment()
        }
    }

    private var currentEmpty: Bool {
        switch model.tab {
        case .all: return SearchViewModel.allTabIsEmpty(songs: model.songs, artists: model.artists, albums: model.albums, playlists: model.playlists)
        case .songs: return model.songs.isEmpty
        case .lyrics: return model.lyricSongs.isEmpty
        case .artists: return model.artists.isEmpty
        case .albums: return model.albums.isEmpty
        case .playlists: return model.playlists.isEmpty
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch model.tab {
        case .all:
            if !model.songs.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
                    // No trailing closure with largeTitle: the action must
                    // be explicit (see the W1 memberwise-init lesson).
                    SectionHeader(title: "单曲", action: { model.tab = .songs }, largeTitle: true)
                    .padding(.horizontal, Theme.Layout.contentInset)
                    TrackListView(tracks: Array(model.songs.prefix(6)), versions: model.songVersions)
                        .padding(.horizontal, Theme.Layout.contentInset - 10)
                }
            }
            if !model.artists.isEmpty {
                Shelf(title: "歌手", seeAll: { model.tab = .artists }, largeTitle: true, rowHeight: Theme.Layout.artistShelfHeight) {
                    artistCards(model.artists.prefix(8))
                }
            }
            if !model.albums.isEmpty {
                Shelf(title: "专辑", seeAll: { model.tab = .albums }, largeTitle: true, rowHeight: searchCoverShelfHeight) {
                    albumCards(model.albums.prefix(8))
                }
            }
            if !model.playlists.isEmpty {
                Shelf(title: "歌单", seeAll: { model.tab = .playlists }, largeTitle: true, rowHeight: searchCoverShelfHeight) {
                    playlistCards(model.playlists.prefix(8))
                }
            }
            if currentEmpty, model.loadedTabs.contains(model.tab) {
                // Only once this query/tab's load has landed: during
                // the 400ms typing debounce the query has not run yet,
                // and showing "没有找到相关结果" then is a false empty
                // state (the skeleton takes over once loading starts).
                EmptyStateView(icon: "magnifyingglass", title: "没有找到相关结果")
                    .frame(minHeight: 300)
            }
        case .songs:
            if model.songs.isEmpty, model.loadedTabs.contains(.songs) {
                EmptyStateView(icon: "magnifyingglass", title: "没有找到相关结果")
                    .frame(minHeight: 300)
            } else {
                TrackListView(tracks: model.songs, selection: isSelecting ? $selectedIDs : nil,
                              versions: model.songVersions)
                    .padding(.horizontal, Theme.Layout.contentInset - 10)
                if model.hasMoreSongs {
                    HStack {
                        Spacer()
                        if model.loadingMoreSongs {
                            ProgressView()
                        } else {
                            Button(String(localized: "加载更多")) {
                                Task { await model.loadMoreSongs() }
                            }
                            .buttonStyle(.smallCapsule())
                        }
                        Spacer()
                    }
                    .padding(.vertical, Theme.Spacing.control)
                    .onAppear { Task { await model.loadMoreSongs() } }
                }
            }
        case .lyrics:
            if model.lyricSongs.isEmpty, model.loadedTabs.contains(.lyrics) {
                EmptyStateView(icon: "text.quote", title: "没有找到含这句歌词的歌曲")
                    .frame(minHeight: 300)
            } else {
                TrackListView(tracks: model.lyricSongs, versions: model.lyricVersions)
                    .padding(.horizontal, Theme.Layout.contentInset - 10)
                if model.hasMoreLyricSongs {
                    HStack {
                        Spacer()
                        if model.loadingMoreLyricSongs {
                            ProgressView()
                        } else {
                            Button(String(localized: "加载更多")) {
                                Task { await model.loadMoreLyricSongs() }
                            }
                            .buttonStyle(.smallCapsule())
                        }
                        Spacer()
                    }
                    .padding(.vertical, Theme.Spacing.control)
                    .onAppear { Task { await model.loadMoreLyricSongs() } }
                }
            }
            // Honest scope note: lyric search asks NetEase only —
            // the other platforms expose no verified lyric-search
            // endpoint, so they contribute no entry and no results
            // here instead of song-title matches dressed as lyrics.
            Text("歌词搜索目前仅网易云支持，其他平台暂无歌词搜索接口")
                .font(Theme.Typography.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Theme.Spacing.component)
                .padding(.vertical, Theme.Spacing.small)
                .background(Theme.Surface.wash, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, Theme.Layout.contentInset)
        case .artists:
            if model.artists.isEmpty, model.loadedTabs.contains(.artists) {
                EmptyStateView(icon: "magnifyingglass", title: "没有找到相关结果")
                    .frame(minHeight: 300)
            } else {
                CardGrid {
                    artistCards(model.artists)
                }
                .padding(.horizontal, Theme.Layout.contentInset)
                loadMoreRow(tab: .artists, hasMore: model.hasMoreArtists)
            }
        case .albums:
            if model.albums.isEmpty, model.loadedTabs.contains(.albums) {
                EmptyStateView(icon: "magnifyingglass", title: "没有找到相关结果")
                    .frame(minHeight: 300)
            } else {
                CardGrid {
                    albumCards(model.albums)
                }
                .padding(.horizontal, Theme.Layout.contentInset)
                loadMoreRow(tab: .albums, hasMore: model.hasMoreAlbums)
            }
        case .playlists:
            if model.playlists.isEmpty, model.loadedTabs.contains(.playlists) {
                EmptyStateView(icon: "magnifyingglass", title: "没有找到相关结果")
                    .frame(minHeight: 300)
            } else {
                CardGrid {
                    playlistCards(model.playlists)
                }
                .padding(.horizontal, Theme.Layout.contentInset)
                loadMoreRow(tab: .playlists, hasMore: model.hasMorePlaylists)
            }
        }
    }

    @ViewBuilder
    private func loadMoreRow(tab: SearchViewModel.Tab, hasMore: Bool) -> some View {
        if hasMore {
            HStack {
                Spacer()
                if model.loadingMoreKind == tab {
                    ProgressView()
                } else {
                    Button(String(localized: "加载更多")) {
                        Task { await model.loadMoreKind(tab) }
                    }
                    .buttonStyle(.smallCapsule())
                }
                Spacer()
            }
            .padding(.vertical, Theme.Spacing.control)
            .onAppear { Task { await model.loadMoreKind(tab) } }
        }
    }

    private func artistCards(_ items: some Collection<ArtistSummary>) -> some View {
        // One lookup table for the section: each card used to scan
        // every version group to find its own, so building the
        // grid cost cards × groups.
        let versionsByID = Dictionary(
            model.artistVersions.values.flatMap { hits in hits.map { ($0.item.id, hits) } },
            uniquingKeysWith: { first, _ in first })
        return ForEach(Array(items)) { artist in
            SearchArtistCard(
                artist: artist,
                others: (versionsByID[artist.id] ?? [])
                    .filter { $0.item.id != artist.id })
        }
    }

    private func albumCards(_ items: some Collection<AlbumSummary>) -> some View {
        let versionsByID = Dictionary(
            model.albumVersions.values.flatMap { hits in hits.map { ($0.item.id, hits) } },
            uniquingKeysWith: { first, _ in first })
        return ForEach(Array(items)) { album in
            albumCard(album, others: (versionsByID[album.id] ?? [])
                .filter { $0.item.id != album.id })
        }
    }

    /// One album card, with the same version menu as artist cards:
    /// long-press offers the same album on the other platforms.
    @ViewBuilder
    private func albumCard(_ album: AlbumSummary, others: [AggregateHit<AlbumSummary>]) -> some View {
        let link = NavigationLink(value: Destination.album(album.id, nil)) {
            CoverCardBody(
                coverURL: album.picUrl?.resizedImageURL(384),
                coverFlight: true,
                title: album.name,
                subtitle: album.artistName,
                titleLineLimit: Theme.Layout.shelfTitleLineLimit,
                titleFont: Theme.Typography.homeCardTitle
            )
        }
        .buttonStyle(.plain)
        if others.isEmpty {
            link
        } else {
            link.contextMenu {
                ForEach(others, id: \.item.id) { hit in
                    Button("在\(hit.provider.name)中查看") {
                        openDestination(.album(hit.item.id, hit.provider))
                    }
                }
            }
        }
    }

    private func playlistCards(_ items: some Collection<PlaylistSummary>) -> some View {
        let providerByID = Dictionary(
            model.playlistProviders.map { ($0.key.id, $0.value) },
            uniquingKeysWith: { first, _ in first })
        return ForEach(Array(items)) { playlist in
            // In the merged scope the card carries its platform as
            // the corner mark on the cover — the one badge shape,
            // same as the aggregate shelves (playlists never merge,
            // so the provenance must stay visible). In a platform
            // scope every card is the same platform, so no mark.
            let provider = providerByID[playlist.id]
            NavigationLink(value: Destination.playlist(playlist.id, provider)) {
                CoverCardBody(
                    coverURL: playlist.coverURL?.resizedImageURL(384),
                    coverFlight: true,
                    title: playlist.name,
                    playCount: playlist.playCount,
                    titleLineLimit: Theme.Layout.shelfTitleLineLimit,
                    titleFont: Theme.Typography.homeCardTitle
                )
                .overlay(alignment: .topLeading) {
                    if model.scope == .all, let provider {
                        PlatformMark.OnCover(providers: [provider], side: Theme.Layout.cardSize)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }
}

/// Search artist card. In the artists grid (flexible columns on
/// compact iOS) the circle fills its column like the album /
/// playlist covers do; in the 综合 shelf it keeps the fixed 128pt
/// cell the shelf height is sized for.
private struct SearchArtistCard: View {
    let artist: ArtistSummary
    let others: [AggregateHit<ArtistSummary>]

    @Environment(\.flexibleCardWidth) private var flexibleCardWidth
    @Environment(\.openDestination) private var openDestination

    var body: some View {
        // Value-based link on the shared route: pushed pages get
        // the back row and navigation-path lifecycle handling.
        let link = NavigationLink(value: Destination.artist(artist.id, nil)) {
            VStack(spacing: 10) {
                Group {
                    if flexibleCardWidth {
                        CachedAsyncImage(url: artist.picUrl?.resizedImageURL(384))
                            .aspectRatio(1, contentMode: .fit)
                            .frame(maxWidth: .infinity)
                    } else {
                        CachedAsyncImage(url: artist.picUrl?.resizedImageURL(256))
                            .frame(width: 128, height: 128)
                    }
                }
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(Theme.Shadow.cover)
                Text(artist.name)
                    .font(Theme.Typography.artistName)
                    .tracking(-0.2)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(width: flexibleCardWidth ? nil : 140)
            .frame(maxWidth: flexibleCardWidth ? .infinity : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if others.isEmpty {
            link
        } else {
            link.contextMenu {
                ForEach(others, id: \.item.id) { hit in
                    Button("在\(hit.provider.name)中查看") {
                        openDestination(.artist(hit.item.id, hit.provider))
                    }
                }
            }
        }
    }
}

/// One history chip: tap the word to search again, tap × to delete
/// just that record. Two sibling buttons inside one capsule — never a
/// button inside a button — so each hit area is unambiguous.
///
/// The capsule metrics are HistoryChip's own (15pt semibold label,
/// 16pt horizontal / 10pt vertical padding, .primary 0.06 fill) —
/// unlike ChipButtonStyle, which is smaller (12pt label, 12pt
/// horizontal / 6pt vertical padding): the chip is one capsule holding
/// two buttons, so the style itself cannot be applied to either button
/// alone. Known deviation: no 0.95 press scale (that feedback belongs
/// to a single Button).
private struct HistoryChip: View {
    let record: String
    let onSearch: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.tight) {
            Button(action: onSearch) { Text(record) }
                .buttonStyle(.plain)
            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .expandedHitArea(current: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除搜索记录 \(record)")
        }
        .font(.system(size: 15, weight: .semibold))
        .tracking(-0.2)
        .padding(.horizontal, Theme.Spacing.component)
        .padding(.vertical, 10)
        .background(Capsule().fill(Theme.Surface.wash))
        .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        .themeShadow(Theme.Shadow.cover)
        .foregroundStyle(.primary)
    }
}
