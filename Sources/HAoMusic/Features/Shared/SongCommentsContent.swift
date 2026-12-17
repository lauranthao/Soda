import Foundation

/// Paging and like state for one comment thread: a song's, or a DJ
/// program's (2026-12-06 podcast leg). Hot comments from the first page,
/// then the latest ones a page at a time.
@MainActor
final class SongCommentsContent: ObservableObject {
    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    /// The thread's resource id: a song id, or a program id when
    /// `programID` is set. `threadID` is derived from it.
    let songID: Int
    /// Set for a DJ program thread; nil for a song thread.
    let programID: Int?
    let provider: MusicProvider
    let threadID: String
    let pageSize: Int

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var hot: [SongComment] = []
    @Published private(set) var latest: [SongComment] = []
    @Published private(set) var total = 0
    @Published private(set) var hasMore = false
    @Published private(set) var isLoadingMore = false
    /// Set when a later page failed; the comments already shown stay.
    @Published private(set) var loadMoreError: String?
    @Published private(set) var pendingLikes: Set<Int> = []

    private let client: MusicClient
    private var nextOffset = 0
    private var latestIDs: Set<Int> = []

    init(songID: Int, provider: MusicProvider, pageSize: Int = 20, client: MusicClient = .shared) {
        self.songID = songID
        self.programID = nil
        self.provider = provider
        self.threadID = MusicAPI.songCommentThread(songID: songID)
        self.pageSize = max(1, pageSize)
        self.client = client
    }

    /// A DJ program's thread (2026-12-06 podcast leg): the same page type
    /// and the same like flow as a song, only the thread differs
    /// (`A_DJ_1_<program id>`). Provider is always NetEase — podcasts are
    /// NetEase-only, and the program page is only reachable under NetEase.
    init(programID: Int, provider: MusicProvider = .netease, pageSize: Int = 20, client: MusicClient = .shared) {
        self.songID = programID
        self.programID = programID
        self.provider = provider
        self.threadID = MusicAPI.programCommentThread(programID: programID)
        self.pageSize = max(1, pageSize)
        self.client = client
    }

    var isEmpty: Bool { hot.isEmpty && latest.isEmpty }

    /// Loads the first page, replacing whatever is shown. A no-op while it runs.
    func loadFirstPage() async {
        guard phase != .loading else { return }
        phase = .loading
        loadMoreError = nil
        do {
            let page = try await commentsPage(offset: 0)
            var hotIDs: Set<Int> = []
            hot = page.hot.filter { hotIDs.insert($0.id).inserted }
            // A comment that is both hot and latest shows once, in
            // the hot section; the latest offset still advances by
            // the raw page size the service returned (a fixed 30 on
            // Bodian, 20 elsewhere), never by the requested size —
            // advancing by the request re-asked the same page or
            // skipped a page, depending on the platform.
            latestIDs = hotIDs
            latest = page.latest.filter { latestIDs.insert($0.id).inserted }
            total = page.total
            nextOffset = page.latest.count
            hasMore = page.more && !page.latest.isEmpty
            phase = .loaded
            // Every latest row was already hot: nothing on screen can
            // trigger the next page, so fetch it now instead of
            // stalling with hasMore true and no rows to scroll to.
            if latest.isEmpty, hasMore { await loadMore() }
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Appends the next page of latest comments, skipping ones already shown.
    func loadMore() async {
        guard phase == .loaded, hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        loadMoreError = nil
        defer { isLoadingMore = false }
        do {
            // A page that is all repeats (hot overlap, or a short
            // page that made the next offset land inside the same
            // service page) is not the end: advance by its raw size
            // and ask again, bounded so a service that never
            // advances cannot loop forever.
            for _ in 0..<20 {
                let page = try await commentsPage(offset: nextOffset)
                let fresh = page.latest.filter { latestIDs.insert($0.id).inserted }
                latest.append(contentsOf: fresh)
                if page.total > 0 { total = page.total }
                nextOffset += page.latest.count
                hasMore = page.more && !page.latest.isEmpty
                if !fresh.isEmpty || !hasMore { break }
            }
        } catch is CancellationError {
            return
        } catch {
            loadMoreError = error.localizedDescription
        }
    }

    /// NetEase comments come from MusicAPI; every other platform goes
    /// through its own endpoint via PlatformMusicAPI, which resolves the
    /// track from the catalog by its (hashed) id. A DJ program thread
    /// always goes through the NetEase DJ endpoint.
    private func commentsPage(offset: Int) async throws -> SongCommentsPage {
        if let programID {
            return try await MusicAPI.programComments(programID: programID, limit: pageSize, offset: offset, using: client)
        }
        if provider == .netease {
            return try await MusicAPI.songComments(songID: songID, limit: pageSize, offset: offset, using: client)
        }
        // Same route-by-owner scope as the player lyric load:
        // comments(id:) resolves the track from the catalog, whose guard
        // only opens for the track's own platform — without the scope a
        // foreign song's thread threw missingTrack whenever the base
        // platform was another one.
        return try await MusicProviderContext.scope(provider) {
            try await PlatformMusicAPI.shared.comments(id: songID, offset: offset, limit: pageSize)
        }
    }

    /// Posts a comment to this thread, then reloads the first page so the
    /// new comment shows at the top of the latest list. Throws
    /// `needLogin` when the listener is not signed in (the caller shows
    /// the login sheet); other failures rethrow for the caller to report.
    /// NetEase threads only — the other platforms have no known post
    /// endpoint, and the composer is only offered on NetEase threads.
    func post(content: String) async throws {
        try await MusicAPI.addComment(threadID: threadID, content: content, using: client)
        await loadFirstPage()
    }

    /// Retries whatever failed last: the first page, or the next one.
    func retry() async {
        if case .failed = phase {
            await loadFirstPage()
        } else if loadMoreError != nil {
            await loadMore()
        }
    }

    func comment(id: Int) -> SongComment? {
        hot.first(where: { $0.id == id }) ?? latest.first(where: { $0.id == id })
    }

    /// Likes or unlikes a comment at once, and puts it back if the service
    /// refuses. Rethrows that refusal for the caller to report.
    func toggleLike(commentID: Int) async throws {
        guard !pendingLikes.contains(commentID), let current = comment(id: commentID) else { return }
        let like = !current.liked
        pendingLikes.insert(commentID)
        defer { pendingLikes.remove(commentID) }
        apply(commentID: commentID, liked: like)
        do {
            try await MusicAPI.likeComment(threadID: threadID, commentID: commentID, like: like, using: client)
        } catch {
            apply(commentID: commentID, liked: !like)
            throw error
        }
    }

    /// The same comment can be both hot and latest; both rows follow.
    private func apply(commentID: Int, liked: Bool) {
        func update(_ list: inout [SongComment]) {
            for index in list.indices where list[index].id == commentID && list[index].liked != liked {
                list[index].liked = liked
                list[index].likedCount = max(0, list[index].likedCount + (liked ? 1 : -1))
            }
        }
        update(&hot)
        update(&latest)
    }
}
