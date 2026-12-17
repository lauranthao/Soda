import Foundation

/// One hit of a merged result: the item as one platform returned it,
/// with the rank that platform gave it (1-based, so the platform's
/// first result is rank 1).
/// Composite version-dictionary key: a bare item id can collide
/// across platforms (two platforms' numeric ids overlap), which
/// silently overwrote one group's versions with another's.
struct SearchVersionKey: Hashable {
    let provider: MusicProvider
    let id: Int
}

struct AggregateHit<Item> {
    let provider: MusicProvider
    let rank: Int
    let item: Item
}

/// Failures the aggregate engine itself can raise. A single platform
/// failing never throws — it lands in `failedProviders` instead. Only
/// every platform failing at once throws, and it throws the last error
/// it saw.
enum AggregateSearchError: Error {
    /// One platform's search ran past the per-provider cap (5s, every
    /// platform except NetEase): the platform delivered nothing, so its
    /// batch is a failure, not a silent drop.
    case providerTimeout(MusicProvider)
}

/// Merges one kind of search result from several platforms into a
/// growing list. Results already handed out never move: later pages
/// and slow platforms only add to the end, or add their platform to a
/// result that is already listed.
///
/// The first snapshot waits for the grace window (2.5s by default):
/// a slow platform may hold back the first results only for so long,
/// then the page settles with what has arrived and later platforms
/// join in. The ordering inside that first snapshot is reciprocal-rank
/// fusion over each platform's own relevance order — a result several
/// platforms agree on moves up — with a constant of 2, so a #1 on one
/// platform (1/3) outranks a #10 on two (1/6).
///
/// One round only: search has no pagination in the UI, so each engine
/// instance runs a single fan-out and is then discarded. A fresh query
/// builds a fresh engine.
@MainActor
final class AggregateSearchEngine<Item: Identifiable> where Item.ID == Int {
    typealias Hit = AggregateHit<Item>
    /// One platform's page: the items in the platform's own rank order,
    /// plus the platform's total when it reports one. MainActor because
    /// callers fan out through the platform APIs, which are MainActor.
    typealias Fetch = @MainActor (MusicProvider, Int, Int) async throws -> (items: [Item], total: Int?)

    /// One merged result: every platform's copy of the same song, album
    /// or artist. The shown copy is fixed once the group is listed —
    /// later arrivals only add their platform to it, never replace it.
    struct Group {
        fileprivate var candidates: [Candidate]
        fileprivate var shownIndex: Int
        /// The engine's provider order, for version ordering below.
        fileprivate var providerOrder: [MusicProvider]

        /// The copy on screen: picked by platform order among the copies
        /// present when the group was first listed, with `prefers`
        /// breaking ties (a copy with a cover over one without).
        var representative: Item { candidates[shownIndex].hit.item }
        var hits: [Hit] { candidates.map(\.hit) }

        /// Every platform of this result, the shown one first, one hit
        /// per platform: what the long-press version menu offers.
        var versions: [Hit] {
            let shown = candidates[shownIndex].hit
            var seen: Set<MusicProvider> = [shown.provider]
            let others = candidates.map(\.hit).filter { seen.insert($0.provider).inserted }
            func rank(_ provider: MusicProvider) -> Int {
                providerOrder.firstIndex(of: provider) ?? providerOrder.count
            }
            return [shown] + others.sorted { rank($0.provider) < rank($1.provider) }
        }

        /// Reciprocal-rank fusion over each platform's best rank for
        /// this group. Rank is 1-based, constant 2.
        var score: Double {
            var best: [MusicProvider: Int] = [:]
            for candidate in candidates {
                best[candidate.hit.provider] = min(best[candidate.hit.provider] ?? .max, candidate.hit.rank)
            }
            return best.values.reduce(0) { $0 + 1 / Double(2 + $1) }
        }
    }

    /// One published state of the engine. `groups` is the merged list
    /// for the all-platforms scope; `perProvider` is each platform's raw
    /// list in its own rank order, for the per-platform scopes.
    struct Snapshot {
        let groups: [Group]
        let perProvider: [MusicProvider: [Item]]
        let failedProviders: Set<MusicProvider>
        /// True after the first snapshot while a platform is still
        /// answering: more results are on their way.
        let isSettling: Bool

        /// A copy without the excluded providers, for when the disabled
        /// set changes while a search page is open: their copies drop
        /// out of every group (a group with nothing left drops out),
        /// their raw lists drop out, and they leave the failure set.
        /// The shown copy stays when it survives; when it was the
        /// excluded one, the first surviving copy in platform order
        /// takes its place. No refetch — the data is already here.
        func excluding(_ providers: Set<MusicProvider>) -> Snapshot {
            guard !providers.isEmpty else { return self }
            let groups = groups.compactMap { group -> Group? in
                let shown = group.candidates[group.shownIndex]
                let kept = group.candidates.filter { !providers.contains($0.hit.provider) }
                guard !kept.isEmpty else { return nil }
                var group = group
                group.candidates = kept
                if let index = kept.firstIndex(where: { $0.hit.provider == shown.hit.provider && $0.hit.item.id == shown.hit.item.id }) {
                    group.shownIndex = index
                } else {
                    let rank: (MusicProvider) -> Int = { group.providerOrder.firstIndex(of: $0) ?? group.providerOrder.count }
                    group.shownIndex = kept.indices.min(by: { rank(kept[$0].hit.provider) < rank(kept[$1].hit.provider) }) ?? 0
                }
                return group
            }
            var perProvider = perProvider
            for provider in providers { perProvider.removeValue(forKey: provider) }
            return Snapshot(groups: groups, perProvider: perProvider,
                            failedProviders: failedProviders.subtracting(providers), isSettling: isSettling)
        }
    }

    /// One platform's copy of a result, with the identity it was filed
    /// under. The identity is the first hit's: later copies are
    /// compared against the first hit only, so small differences
    /// cannot chain one merge into the next.
    fileprivate struct Candidate {
        let hit: Hit
        let identity: SearchIdentity?
    }

    /// One fan-out event: a platform's page (or its failure), or the
    /// grace timer firing. Lives at class level, not inside run():
    /// run() is a generic function (the class is generic over Item)
    /// and Swift forbids nested type declarations in generic
    /// functions (HAoMusic2 primary #6, 2026-12-05).
    enum Event {
        case result(MusicProvider, Result<(items: [Item], total: Int?), Error>)
        case graceElapsed
    }

    /// Called on every snapshot (first flush, then each arrival). Fires
    /// only after the first flush, so a retry keeps the old results on
    /// screen until the new ones land instead of flashing empty.
    /// MainActor because it writes the view model's published state.
    var onSnapshot: (@MainActor (Snapshot) -> Void)?

    private(set) var failed: Set<MusicProvider> = []

    private let providers: [MusicProvider]
    private let pageSize: Int
    private let grace: Duration
    private let mergesWithinProvider: Bool
    private let identity: (Item) -> SearchIdentity?
    private let prefers: @MainActor (Item) -> Bool
    private let fetch: Fetch

    private var groups: [Group] = []
    private var buckets: [String: [Int]] = [:]
    private var arrived: [Candidate] = []
    private var received: [MusicProvider: [Item]] = [:]
    private var seenIDs: [MusicProvider: Set<Int>] = [:]
    private var inflight: Set<MusicProvider> = []
    private var hasResponse = false
    private var graceElapsed = false
    private var firstFlushed = false
    private var lastError: Error?
    private var offsets: [MusicProvider: Int] = [:]
    private var totals: [MusicProvider: Int] = [:]
    private var exhausted: Set<MusicProvider> = []

    /// True while any provider may have another page: unknown total
    /// with a full last page, or offset below the reported total.
    var hasMore: Bool {
        providers.contains { provider in
            guard !exhausted.contains(provider), !failed.contains(provider) else { return false }
            if let total = totals[provider] { return (offsets[provider] ?? 0) < total }
            return (offsets[provider] ?? 0) > 0
        }
    }

    init(providers: [MusicProvider], pageSize: Int, grace: Duration = .milliseconds(2_500),
         mergesWithinProvider: Bool = false,
         identity: @escaping (Item) -> SearchIdentity?,
         prefers: @escaping @MainActor (Item) -> Bool,
         fetch: @escaping Fetch) {
        self.providers = providers
        self.pageSize = pageSize
        self.grace = grace
        self.mergesWithinProvider = mergesWithinProvider
        self.identity = identity
        self.prefers = prefers
        self.fetch = fetch
    }

    /// Runs the single fan-out round and returns the final merged
    /// groups. Snapshots flow through `onSnapshot` as batches land.
    /// Throws the last error when every provider failed, and resets
    /// the failure set first so the next attempt asks again.
    func run() async throws -> [Group] {
        guard !providers.isEmpty else { return [] }
        inflight = Set(providers)

        // The child tasks are non-isolated, so they cannot read
        // `self.fetch` / `self.pageSize` — hoist both into locals first
        // (same rule as loadCatalog: a TaskGroup child only returns
        // values, it never touches @MainActor state).
        let fetch = self.fetch
        let pageSize = self.pageSize
        await withTaskGroup(of: Event?.self) { group in
            for provider in providers {
                group.addTask {
                    do {
                        let page = try await fetch(provider, pageSize, 0)
                        return .result(provider, .success(page))
                    } catch {
                        return .result(provider, .failure(error))
                    }
                }
            }
            group.addTask { [grace] in
                do { try await Task.sleep(for: grace) } catch { return nil }
                return .graceElapsed
            }
            for await event in group {
                guard let event else { continue }
                guard !Task.isCancelled else { group.cancelAll(); continue }
                switch event {
                case .graceElapsed:
                    graceElapsed = true
                    if hasResponse, !firstFlushed { flush() }
                case .result(let provider, let result):
                    inflight.remove(provider)
                    switch result {
                    case .success(let page):
                        offsets[provider] = (offsets[provider] ?? 0) + page.items.count
                        if let total = page.total { totals[provider] = total }
                        if page.items.count < pageSize { exhausted.insert(provider) }
                        receive(page.items, from: provider)
                        hasResponse = true
                    case .failure(let error):
                        // A cancelled fetch is not a failure: the page
                        // going away cancels its own searches.
                        if !(error is CancellationError) {
                            failed.insert(provider)
                            lastError = error
                        }
                    }
                    if !firstFlushed {
                        if inflight.isEmpty || (graceElapsed && hasResponse) { flush() }
                    } else {
                        flush()
                    }
                }
                // Everything answered: the grace timer has nothing left
                // to gate, so stop waiting on it.
                if inflight.isEmpty, firstFlushed { group.cancelAll() }
            }
        }
        if Task.isCancelled { throw CancellationError() }
        if groups.isEmpty, failed.count == providers.count, let lastError {
            // Nothing to show: let the next attempt ask again.
            failed = []
            throw lastError
        }
        return groups
    }

    /// Fetches the next page from every provider that may have one
    /// and appends new groups after the listed ones — existing order
    /// never changes. A provider failing here keeps its listed
    /// results and lands in `failed`; it is not retried this round.
    func loadMore() async {
        let targets = providers.filter { provider in
            guard !exhausted.contains(provider), !failed.contains(provider) else { return false }
            if let total = totals[provider] { return (offsets[provider] ?? 0) < total }
            return (offsets[provider] ?? 0) > 0
        }
        guard !targets.isEmpty else { return }
        let fetch = self.fetch
        let pageSize = self.pageSize
        let currentOffsets = offsets
        await withTaskGroup(of: Event?.self) { group in
            for provider in targets {
                group.addTask {
                    do {
                        let page = try await fetch(provider, pageSize, currentOffsets[provider] ?? 0)
                        return .result(provider, .success(page))
                    } catch {
                        return .result(provider, .failure(error))
                    }
                }
            }
            for await event in group {
                guard let event, !Task.isCancelled else { continue }
                if case .result(let provider, let result) = event {
                    switch result {
                    case .success(let page):
                        offsets[provider] = (offsets[provider] ?? 0) + page.items.count
                        if let total = page.total { totals[provider] = total }
                        if page.items.isEmpty || page.items.count < pageSize {
                            exhausted.insert(provider)
                        }
                        receive(page.items, from: provider)
                    case .failure(let error):
                        if !(error is CancellationError) {
                            failed.insert(provider)
                            lastError = error
                        }
                    }
                }
            }
        }
        flush()
    }

    private func order(_ provider: MusicProvider) -> Int {
        providers.firstIndex(of: provider) ?? providers.count
    }

    private func receive(_ items: [Item], from provider: MusicProvider) {
        var seen = seenIDs[provider] ?? []
        // Later pages append after the pages already listed and their
        // ranks continue from there: replacing the raw list (or
        // restarting ranks at 1) made page two overwrite page one in
        // the per-provider scope and outrank it in the merged scope.
        let rankBase = received[provider]?.count ?? 0
        var kept: [Item] = []
        for item in items where seen.insert(item.id).inserted {
            arrived.append(Candidate(hit: Hit(provider: provider, rank: rankBase + kept.count + 1, item: item),
                                     identity: identity(item)))
            kept.append(item)
        }
        seenIDs[provider] = seen
        received[provider, default: []].append(contentsOf: kept)
        hasResponse = true
    }

    /// Merges what has arrived, then lists the new results by their
    /// combined rank. New groups append after the groups already
    /// listed — nothing handed out ever moves.
    private func flush() {
        let batch = arrived.sorted { ($0.hit.rank, order($0.hit.provider)) < ($1.hit.rank, order($1.hit.provider)) }
        arrived = []
        var fresh: [Group] = []
        var freshBuckets: [String: [Int]] = [:]
        for candidate in batch {
            let keys = candidate.identity?.buckets ?? []
            if let index = firstMatch(for: candidate, keys: keys, in: groups, buckets) {
                groups[index].candidates.append(candidate)
                // The shown copy is fixed once the group is listed: a
                // late arrival only replaces it when the shown copy
                // lacks what `prefers` wants and the newcomer has it
                // (build #39: a coverless copy replaced by one with a
                // cover). A higher-priority platform arriving late must
                // NOT swap the shown version — that is the "representative
                // jumping" the listener reported, and the group's own
                // header promises the shown copy is fixed once listed.
                groups[index].shownIndex = bestShownIndex(for: groups[index], keeping: groups[index].shownIndex)
            } else if let index = firstMatch(for: candidate, keys: keys, in: fresh, freshBuckets) {
                fresh[index].candidates.append(candidate)
            } else {
                for key in keys { freshBuckets[key, default: []].append(fresh.count) }
                fresh.append(Group(candidates: [candidate], shownIndex: 0, providerOrder: providers))
            }
        }
        for var group in fresh.enumerated().sorted(by: {
            let (left, right) = ($0.element.score, $1.element.score)
            return left == right ? $0.offset < $1.offset : left > right
        }).map(\.element) {
            // The platform order picks the version, not each platform's
            // relevance rank. `prefers` only breaks ties (a copy with a
            // cover over one without); for songs it always holds, so the
            // order alone decides. A VIP-locked copy shows no VIP mark
            // (chen 2026-12-06: no VIP identifiers anywhere); the
            // playability logic still picks the playable version.
            group.shownIndex = bestShownIndex(for: group)
            for key in group.candidates[0].identity?.buckets ?? [] { buckets[key, default: []].append(groups.count) }
            groups.append(group)
        }
        firstFlushed = true
        publish()
    }

    /// The shown version of a group. At creation, platform order
    /// first, `prefers` breaks ties. For a late arrival (`keeping`
    /// set), the shown copy stays unless it fails `prefers` and a
    /// candidate passes it — so a coverless copy can still be replaced
    /// by one with a cover (build #39), but a higher-priority platform
    /// arriving late never swaps a shown version that already
    /// satisfies `prefers` (songs and playlists always do, so their
    /// shown copy never moves once listed).
    private func bestShownIndex(for group: Group, keeping current: Int? = nil) -> Int {
        let byPlatform = group.candidates.indices.sorted {
            (order(group.candidates[$0].hit.provider), group.candidates[$0].hit.rank)
                < (order(group.candidates[$1].hit.provider), group.candidates[$1].hit.rank)
        }
        if let current, group.candidates.indices.contains(current), prefers(group.candidates[current].hit.item) {
            return current
        }
        return byPlatform.first { prefers(group.candidates[$0].hit.item) } ?? byPlatform[0]
    }

    /// Compared with the first hit only, so small differences cannot
    /// chain. A platform's second namesake is someone else, whom no
    /// other platform can confirm — unless this kind merges within a
    /// provider (songs: the same song listed twice on one platform's
    /// album is still one song to play).
    private func firstMatch(for candidate: Candidate, keys: Set<String>,
                            in groups: [Group], _ buckets: [String: [Int]]) -> Int? {
        guard let identity = candidate.identity else { return nil }
        // Try every matching group in order: the first may already
        // hold this provider's copy while a later group is the one
        // this candidate belongs to.
        for index in Set(keys.flatMap { buckets[$0] ?? [] }).sorted() {
            guard groups[index].candidates[0].identity?.matches(identity) == true else { continue }
            if mergesWithinProvider
                || !groups[index].candidates.contains(where: { $0.hit.provider == candidate.hit.provider }) {
                return index
            }
        }
        return nil
    }

    private func publish() {
        guard firstFlushed else { return }
        onSnapshot?(Snapshot(groups: groups, perProvider: received,
                             failedProviders: failed, isSettling: !inflight.isEmpty))
    }
}
