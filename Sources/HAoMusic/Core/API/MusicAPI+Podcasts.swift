import Foundation

// MARK: - Podcasts (NetEase dj radio)
//
// Endpoints, paths and parameters follow the service's dj modules
// (`/api/djradio/*`, `/api/dj/program/byradio`, cloudsearch type 1009
// for podcast search). Transport is eapi like every other MusicAPI call:
// MusicClient has no weapi, and the private `eapi` helper in
// MusicAPI.swift is file-scoped, so this file goes through
// MusicClient.shared directly. Do not widen that helper's access level
// for this file.
//
// Podcasts are a NetEase-only vertical (the QQ data source has no dj
// radio): every call here requires the NetEase provider, and the
// subscription writes require a signed-in NetEase account.

extension MusicAPI {
    /// Shared request path for the dj endpoints.
    private static func podcastRequest<T: Decodable>(_ type: T.Type, _ path: String,
                                                     _ payload: [String: Any] = [:]) async throws -> T {
        try MusicProviderContext.shared.requireNetease()
        let data = try await MusicClient.shared.eapi(path, payload)
        return try MusicClient.shared.decoded(T.self, from: data)
    }

    private static func requireCode(_ code: Int, message: String?) throws {
        guard code == 200 else { throw MusicAPIError.business(code: code, message: message) }
    }

    /// All podcast categories (`/api/djradio/category/get`).
    static func podcastCategories() async throws -> [PodcastCategory] {
        let response = try await podcastRequest(PodcastCategoriesResponse.self, "/djradio/category/get")
        try requireCode(response.code, message: response.message)
        return response.categories.filter { $0.id > 0 }
    }

    /// Editor-featured podcasts (`/api/djradio/recommend/v1`).
    static func featuredPodcasts() async throws -> [Podcast] {
        let response = try await podcastRequest(PodcastCollectionResponse.self, "/djradio/recommend/v1")
        try requireCode(response.code, message: response.message)
        return response.podcasts
    }

    /// Personalized podcast picks (`/api/djradio/personalize/rcmd`).
    static func personalizedPodcasts(limit: Int = 12) async throws -> [Podcast] {
        let response = try await podcastRequest(
            PodcastPersonalizedResponse.self, "/djradio/personalize/rcmd",
            ["limit": max(limit, 1)])
        try requireCode(response.code, message: response.message)
        return response.podcasts
    }

    /// Hot podcasts in one category (`/api/djradio/hot`), paged.
    static func podcasts(categoryID: Int, offset: Int = 0, limit: Int = 30) async throws -> PodcastPage {
        let response = try await podcastRequest(
            PodcastCollectionResponse.self, "/djradio/hot",
            ["cateId": categoryID, "limit": min(max(limit, 1), 50), "offset": max(offset, 0)])
        try requireCode(response.code, message: response.message)
        let loaded = max(offset, 0) + response.podcasts.count
        return PodcastPage(podcasts: response.podcasts,
                           hasMore: PodcastPagination.hasMore(loadedCount: loaded, totalCount: response.count,
                                                              serverMore: response.hasMore),
                           totalCount: response.count)
    }

    /// One podcast's detail (`/api/djradio/v2/get`).
    static func podcast(id: Int) async throws -> Podcast {
        let response = try await podcastRequest(PodcastDetailResponse.self, "/djradio/v2/get", ["id": id])
        try requireCode(response.code, message: response.message)
        guard let podcast = response.podcast else { throw MusicAPIError.decoding("播客详情为空") }
        return podcast
    }

    /// One podcast's episodes (`/api/dj/program/byradio`), paged;
    /// `ascending` lists the oldest first.
    static func podcastPrograms(radioID: Int, offset: Int = 0, limit: Int = 30,
                                ascending: Bool = false) async throws -> PodcastProgramPage {
        let response = try await podcastRequest(
            PodcastProgramsResponse.self, "/dj/program/byradio",
            ["radioId": radioID, "limit": min(max(limit, 1), 50),
             "offset": max(offset, 0), "asc": ascending])
        try requireCode(response.code, message: response.message)
        let loaded = max(offset, 0) + response.programs.count
        return PodcastProgramPage(
            programs: response.programs,
            hasMore: PodcastPagination.hasMore(loadedCount: loaded, totalCount: response.count,
                                               serverMore: response.more),
            totalCount: response.count)
    }

    /// The signed-in account's subscribed podcasts
    /// (`/api/djradio/get/subed`), paged. Needs login.
    static func subscribedPodcasts(offset: Int = 0, limit: Int = 50) async throws -> PodcastPage {
        guard MusicClient.shared.isLoggedIn else { throw MusicAPIError.needLogin }
        let response = try await podcastRequest(
            PodcastCollectionResponse.self, "/djradio/get/subed",
            ["limit": min(max(limit, 1), 100), "offset": max(offset, 0), "total": true])
        try requireCode(response.code, message: response.message)
        let loaded = max(offset, 0) + response.podcasts.count
        return PodcastPage(podcasts: response.podcasts,
                           hasMore: PodcastPagination.hasMore(loadedCount: loaded, totalCount: response.count,
                                                              serverMore: response.hasMore),
                           totalCount: response.count)
    }

    /// Subscribe / unsubscribe (`/api/djradio/sub` / `/api/djradio/unsub`).
    /// Needs login; the local store keeps working logged out.
    static func setPodcastSubscribed(id: Int, isSubscribed: Bool) async throws {
        guard MusicClient.shared.isLoggedIn else { throw MusicAPIError.needLogin }
        let path = isSubscribed ? "/djradio/sub" : "/djradio/unsub"
        let response = try await podcastRequest(CodeOnly.self, path, ["id": id])
        try requireCode(response.code, message: nil)
    }

    /// Podcast search: cloudsearch type 1009 (djRadio), `djRadios` field.
    /// NetEase only, like the other podcast calls.
    static func searchPodcasts(keywords: String, limit: Int = 30, offset: Int = 0) async throws -> PodcastPage {
        try MusicProviderContext.shared.requireNetease()
        let response = try await podcastRequest(
            PodcastSearchResponse.self, "/cloudsearch/pc",
            ["s": keywords, "type": 1009, "limit": limit, "offset": offset, "total": true])
        let result = response.result
        let podcasts = result?.podcasts ?? []
        let loaded = max(offset, 0) + podcasts.count
        return PodcastPage(podcasts: podcasts,
                           hasMore: PodcastPagination.hasMore(loadedCount: loaded,
                                                              totalCount: result?.podcastCount,
                                                              serverMore: nil),
                           totalCount: result?.podcastCount)
    }
}
