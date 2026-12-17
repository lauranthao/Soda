import Foundation

// MARK: - Podcast models
//
// NetEase dj-radio JSON shapes. Field names come from the dj endpoints
// (see MusicAPI+Podcasts.swift); the structs are HAo's own decoding of
// those payloads, not copied from any reference client.
//
// A podcast episode's audio is the NetEase song in `mainSong`: its id is
// a normal song id, so an episode maps to a plain `Track` and plays
// through the existing queue and resolution chain (first playable source
// plays at once; the failure memory only records hard errors).

/// The host of a podcast (`dj` object).
struct PodcastHost: Codable, Hashable {
    let id: Int
    let nickname: String
    let avatarURLString: String?

    init(id: Int = 0, nickname: String = "", avatarURLString: String? = nil) {
        self.id = id
        self.nickname = nickname
        self.avatarURLString = avatarURLString
    }

    private enum CodingKeys: String, CodingKey {
        case id = "userId"
        case nickname
        case avatarURLString = "avatarUrl"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decodeIfPresent(Int.self, forKey: .id)) ?? 0
        nickname = (try? container.decodeIfPresent(String.self, forKey: .nickname)) ?? ""
        avatarURLString = try? container.decodeIfPresent(String.self, forKey: .avatarURLString)
    }
}

/// One podcast (a dj radio): the unit of the home lists, search results
/// and subscriptions.
struct Podcast: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    let picURLString: String?
    let podcastDescription: String?
    let recommendationText: String?
    let categoryID: Int?
    let category: String?
    let secondCategory: String?
    let programCount: Int
    let subscriberCount: Int
    let playCount: Int
    let host: PodcastHost?
    /// Local subscription state (the server's `subed` when the payload
    /// carries it); the store in PodcastSubscriptionStore is the truth.
    var isSubscribed: Bool

    var artworkURL: URL? { picURLString?.resizedImageURL(320) }

    var subtitle: String? {
        if let text = recommendationText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { return text }
        if let nickname = host?.nickname, !nickname.isEmpty { return nickname }
        if let category, !category.isEmpty { return category }
        return nil
    }

    init(id: Int, name: String, picURLString: String? = nil, podcastDescription: String? = nil,
         recommendationText: String? = nil, categoryID: Int? = nil, category: String? = nil,
         secondCategory: String? = nil, programCount: Int = 0, subscriberCount: Int = 0,
         playCount: Int = 0, host: PodcastHost? = nil, isSubscribed: Bool = false) {
        self.id = id
        self.name = name
        self.picURLString = picURLString
        self.podcastDescription = podcastDescription
        self.recommendationText = recommendationText
        self.categoryID = categoryID
        self.category = category
        self.secondCategory = secondCategory
        self.programCount = programCount
        self.subscriberCount = subscriberCount
        self.playCount = playCount
        self.host = host
        self.isSubscribed = isSubscribed
    }

    private enum CodingKeys: String, CodingKey {
        case id, name
        case picURLString = "picUrl"
        case podcastDescription = "desc"
        case recommendationText = "rcmdText"
        case legacyRecommendationText = "rcmdtext"
        case categoryID = "categoryId"
        case category, secondCategory, programCount
        case subscriberCount = "subCount"
        case playCount
        case host = "dj"
        case isSubscribed = "subed"
        case feeType = "radioFeeType"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decodeIfPresent(Int.self, forKey: .id)) ?? 0
        name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        picURLString = try? container.decodeIfPresent(String.self, forKey: .picURLString)
        podcastDescription = try? container.decodeIfPresent(String.self, forKey: .podcastDescription)
        recommendationText = (try? container.decodeIfPresent(String.self, forKey: .recommendationText))
            ?? (try? container.decodeIfPresent(String.self, forKey: .legacyRecommendationText))
        categoryID = try? container.decodeIfPresent(Int.self, forKey: .categoryID)
        category = try? container.decodeIfPresent(String.self, forKey: .category)
        secondCategory = try? container.decodeIfPresent(String.self, forKey: .secondCategory)
        programCount = (try? container.decodeIfPresent(Int.self, forKey: .programCount)) ?? 0
        subscriberCount = (try? container.decodeIfPresent(Int.self, forKey: .subscriberCount)) ?? 0
        playCount = (try? container.decodeIfPresent(Int.self, forKey: .playCount)) ?? 0
        host = try? container.decodeIfPresent(PodcastHost.self, forKey: .host)
        isSubscribed = (try? container.decodeIfPresent(Bool.self, forKey: .isSubscribed)) ?? false
        // radioFeeType is decoded for forward compatibility only; playback
        // goes through the episode's mainSong, so it is not stored.
        _ = try? container.decodeIfPresent(Int.self, forKey: .feeType)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(picURLString, forKey: .picURLString)
        try container.encodeIfPresent(podcastDescription, forKey: .podcastDescription)
        try container.encodeIfPresent(recommendationText, forKey: .recommendationText)
        try container.encodeIfPresent(categoryID, forKey: .categoryID)
        try container.encodeIfPresent(category, forKey: .category)
        try container.encodeIfPresent(secondCategory, forKey: .secondCategory)
        try container.encode(programCount, forKey: .programCount)
        try container.encode(subscriberCount, forKey: .subscriberCount)
        try container.encode(playCount, forKey: .playCount)
        try container.encodeIfPresent(host, forKey: .host)
        try container.encode(isSubscribed, forKey: .isSubscribed)
    }
}

/// One podcast category (`/api/djradio/category/get`).
struct PodcastCategory: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    let picURLString: String?

    var artworkURL: URL? { picURLString?.resizedImageURL(192) }

    init(id: Int, name: String, picURLString: String? = nil) {
        self.id = id
        self.name = name
        self.picURLString = picURLString
    }

    private enum CodingKeys: String, CodingKey {
        case id, name
        case picURLString = "pic96x96Url"
        case fallbackPicURLString = "pic56x56Url"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decodeIfPresent(Int.self, forKey: .id)) ?? 0
        name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        picURLString = (try? container.decodeIfPresent(String.self, forKey: .picURLString))
            ?? (try? container.decodeIfPresent(String.self, forKey: .fallbackPicURLString))
    }

    /// Hand-written: `fallbackPicURLString` is a decode-only fallback
    /// key with no stored property, so the synthesized `encode(to:)`
    /// cannot be built — only the real properties are encoded.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(picURLString, forKey: .picURLString)
    }
}

/// The radio a program belongs to (the `radio` object inside a program).
struct PodcastProgramRadio: Codable, Hashable {
    let id: Int
    let name: String
    let picURLString: String?

    init(id: Int, name: String, picURLString: String? = nil) {
        self.id = id
        self.name = name
        self.picURLString = picURLString
    }

    private enum CodingKeys: String, CodingKey {
        case id, name
        case picURLString = "picUrl"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decodeIfPresent(Int.self, forKey: .id)) ?? 0
        name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        picURLString = try? container.decodeIfPresent(String.self, forKey: .picURLString)
    }
}

/// The playable song inside a program (`mainSong`): only the fields the
/// queue mapping needs — the id is the audio, the fee steers the quality
/// fallback chain, the duration is a fallback for a missing program one.
struct PodcastMainSong: Codable, Hashable {
    let id: Int
    let fee: Int
    let durationMS: Int

    init(id: Int, fee: Int = 0, durationMS: Int = 0) {
        self.id = id
        self.fee = fee
        self.durationMS = durationMS
    }

    private enum CodingKeys: String, CodingKey {
        case id, fee
        case durationMS = "dt"
        case legacyDurationMS = "duration"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decodeIfPresent(Int.self, forKey: .id)) ?? 0
        fee = (try? container.decodeIfPresent(Int.self, forKey: .fee)) ?? 0
        durationMS = (try? container.decodeIfPresent(Int.self, forKey: .durationMS))
            ?? (try? container.decodeIfPresent(Int.self, forKey: .legacyDurationMS)) ?? 0
    }

    /// Hand-written: `legacyDurationMS` is a decode-only fallback key
    /// with no stored property, so the synthesized `encode(to:)` cannot
    /// be built — only the real properties are encoded.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(fee, forKey: .fee)
        try container.encode(durationMS, forKey: .durationMS)
    }
}

/// One episode of a podcast (`/api/dj/program/byradio` item).
struct PodcastProgram: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    let coverURLString: String?
    let programDescription: String?
    let createTime: Int64?
    let durationMS: Int
    let listenerCount: Int
    let likedCount: Int
    let commentCount: Int
    let serialNumber: Int?
    let radio: PodcastProgramRadio
    let host: PodcastHost?
    let mainSong: PodcastMainSong?

    var artworkURL: URL? { (coverURLString ?? radio.picURLString)?.resizedImageURL(320) }

    /// The episode as a queue track, or nil when the payload carries no
    /// playable song id (a program without `mainSong` has no audio).
    var playbackTrack: Track? { Track(podcastProgram: self) }

    /// A summary of the owning podcast, for the "from this podcast" link
    /// on the episode page.
    var podcastSummary: Podcast {
        Podcast(id: radio.id, name: radio.name, picURLString: radio.picURLString, host: host)
    }

    init(id: Int, name: String, coverURLString: String? = nil, programDescription: String? = nil,
         createTime: Int64? = nil, durationMS: Int = 0, listenerCount: Int = 0, likedCount: Int = 0,
         commentCount: Int = 0, serialNumber: Int? = nil, radio: PodcastProgramRadio,
         host: PodcastHost? = nil, mainSong: PodcastMainSong? = nil) {
        self.id = id
        self.name = name
        self.coverURLString = coverURLString
        self.programDescription = programDescription
        self.createTime = createTime
        self.durationMS = durationMS
        self.listenerCount = listenerCount
        self.likedCount = likedCount
        self.commentCount = commentCount
        self.serialNumber = serialNumber
        self.radio = radio
        self.host = host
        self.mainSong = mainSong
    }

    private enum CodingKeys: String, CodingKey {
        case id, name
        case coverURLString = "coverUrl"
        case programDescription = "description"
        case createTime, listenerCount, likedCount, commentCount
        case durationMS = "duration"
        case serialNumber = "serialNum"
        case radio
        case host = "dj"
        case mainSong
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decodeIfPresent(Int.self, forKey: .id)) ?? 0
        name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        coverURLString = try? container.decodeIfPresent(String.self, forKey: .coverURLString)
        programDescription = try? container.decodeIfPresent(String.self, forKey: .programDescription)
        createTime = PodcastDecoding.flexibleInt64(container, key: .createTime)
        durationMS = (try? container.decodeIfPresent(Int.self, forKey: .durationMS)) ?? 0
        listenerCount = (try? container.decodeIfPresent(Int.self, forKey: .listenerCount)) ?? 0
        likedCount = (try? container.decodeIfPresent(Int.self, forKey: .likedCount)) ?? 0
        commentCount = (try? container.decodeIfPresent(Int.self, forKey: .commentCount)) ?? 0
        serialNumber = try? container.decodeIfPresent(Int.self, forKey: .serialNumber)
        radio = (try? container.decodeIfPresent(PodcastProgramRadio.self, forKey: .radio))
            ?? PodcastProgramRadio(id: 0, name: "")
        host = try? container.decodeIfPresent(PodcastHost.self, forKey: .host)
        mainSong = try? container.decodeIfPresent(PodcastMainSong.self, forKey: .mainSong)
    }
}

private enum PodcastDecoding {
    /// `createTime` arrives as a number or, on some responses, a string.
    static func flexibleInt64<K: CodingKey>(_ container: KeyedDecodingContainer<K>, key: K) -> Int64? {
        if let value = try? container.decodeIfPresent(Int64.self, forKey: key) { return value }
        if let value = try? container.decodeIfPresent(Double.self, forKey: key) { return Int64(value) }
        if let value = try? container.decodeIfPresent(String.self, forKey: key) { return Int64(value) }
        return nil
    }
}

// MARK: - Pages

struct PodcastPage {
    let podcasts: [Podcast]
    let hasMore: Bool
    let totalCount: Int?
}

struct PodcastProgramPage {
    let programs: [PodcastProgram]
    let hasMore: Bool
    let totalCount: Int
}

enum PodcastProgramOrder: String, CaseIterable, Identifiable {
    case newest
    case oldest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newest: return String(localized: "最新")
        case .oldest: return String(localized: "最早")
        }
    }

    /// `/api/dj/program/byradio` takes `asc`; newest is the default.
    var ascending: Bool { self == .oldest }
}

// MARK: - Response envelopes

struct PodcastCategoriesResponse: Decodable {
    let code: Int
    let categories: [PodcastCategory]
    let message: String?

    private enum CodingKeys: String, CodingKey { case code, categories, message }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = (try? container.decodeIfPresent(Int.self, forKey: .code)) ?? 200
        categories = (try? container.decodeIfPresent([PodcastCategory].self, forKey: .categories)) ?? []
        message = try? container.decodeIfPresent(String.self, forKey: .message)
    }
}

struct PodcastCollectionResponse: Decodable {
    let code: Int
    let podcasts: [Podcast]
    let hasMore: Bool?
    let count: Int?
    let message: String?

    private enum CodingKeys: String, CodingKey {
        case code
        case podcasts = "djRadios"
        case hasMore, count, message
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = (try? container.decodeIfPresent(Int.self, forKey: .code)) ?? 200
        podcasts = (try? container.decodeIfPresent([Podcast].self, forKey: .podcasts)) ?? []
        hasMore = try? container.decodeIfPresent(Bool.self, forKey: .hasMore)
        count = try? container.decodeIfPresent(Int.self, forKey: .count)
        message = try? container.decodeIfPresent(String.self, forKey: .message)
    }
}

struct PodcastPersonalizedResponse: Decodable {
    let code: Int
    let podcasts: [Podcast]
    let message: String?

    private enum CodingKeys: String, CodingKey {
        case code
        case podcasts = "data"
        case message
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = (try? container.decodeIfPresent(Int.self, forKey: .code)) ?? 200
        podcasts = (try? container.decodeIfPresent([Podcast].self, forKey: .podcasts)) ?? []
        message = try? container.decodeIfPresent(String.self, forKey: .message)
    }
}

struct PodcastDetailResponse: Decodable {
    let code: Int
    let podcast: Podcast?
    let message: String?

    private enum CodingKeys: String, CodingKey {
        case code
        case podcast = "data"
        case message, msg
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = (try? container.decodeIfPresent(Int.self, forKey: .code)) ?? 200
        podcast = try? container.decodeIfPresent(Podcast.self, forKey: .podcast)
        message = (try? container.decodeIfPresent(String.self, forKey: .message))
            ?? (try? container.decodeIfPresent(String.self, forKey: .msg))
    }
}

struct PodcastProgramsResponse: Decodable {
    let code: Int
    let programs: [PodcastProgram]
    let count: Int
    let more: Bool?
    let message: String?

    private enum CodingKeys: String, CodingKey { case code, programs, count, more, message }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = (try? container.decodeIfPresent(Int.self, forKey: .code)) ?? 200
        programs = (try? container.decodeIfPresent([PodcastProgram].self, forKey: .programs)) ?? []
        count = (try? container.decodeIfPresent(Int.self, forKey: .count)) ?? programs.count
        more = try? container.decodeIfPresent(Bool.self, forKey: .more)
        message = try? container.decodeIfPresent(String.self, forKey: .message)
    }
}

struct PodcastSearchResponse: Decodable {
    let result: PodcastSearchResult?

    private enum CodingKeys: String, CodingKey { case result }
}

struct PodcastSearchResult: Decodable {
    let podcasts: [Podcast]?
    let podcastCount: Int?

    private enum CodingKeys: String, CodingKey {
        case podcasts = "djRadios"
        case podcastCount = "djRadioCount"
    }
}

// MARK: - Episode -> Track

extension Track {
    /// A podcast episode as a queue track. The episode's audio is the
    /// NetEase song `mainSong.id`, so the track carries no platform song
    /// and reads as NetEase-resolvable: the existing resolution chain
    /// serves it, the queue treats it like any other song, and the
    /// failure memory only records hard errors. Nil when the payload
    /// carries no playable song id.
    init?(podcastProgram program: PodcastProgram) {
        guard let songID = program.mainSong?.id, songID > 0 else { return nil }
        self.id = songID
        self.name = program.name
        let hostName = program.host?.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let artistName = (hostName?.isEmpty == false ? hostName : nil) ?? program.radio.name
        self.artists = artistName.isEmpty ? [] : [ArtistRef(id: 0, name: artistName)]
        self.album = AlbumRef(id: 0, name: program.radio.name,
                              picUrl: program.coverURLString ?? program.radio.picURLString)
        let duration = program.durationMS > 0 ? program.durationMS : (program.mainSong?.durationMS ?? 0)
        self.durationMS = duration
        self.alias = []
        self.transNames = []
        self.fee = program.mainSong?.fee ?? 0
        self.mvID = 0
        self.trackNo = program.serialNumber ?? 0
        self.disc = nil
        self.noCopyright = false
        self.isCloud = false
        self.embeddedPrivilege = nil
        self.platformSong = nil
        self.qqMid = nil
        self.qqMediaMid = nil
        self.kugouHash = nil
        self.kugouAlbumAudioId = nil
        self.qishuiTrackID = nil
        self.bodianMusicID = nil
        self.isExplicit = false
        self.lyricSnippet = nil
    }
}

extension Array where Element == PodcastProgram {
    /// The playable episodes of a list, in order, as queue tracks.
    var playbackTracks: [Track] { compactMap(\.playbackTrack) }
}

// MARK: - Pure helpers (covered by PodcastTests)

enum PodcastPagination {
    /// Append a page without duplicates, by id.
    static func appendingUnique<T: Identifiable>(_ newItems: [T], to existing: [T]) -> [T] where T.ID == Int {
        var seen = Set(existing.map(\.id))
        return existing + newItems.filter { seen.insert($0.id).inserted }
    }

    /// The server's `more` wins when present; otherwise the next offset
    /// is compared with the total.
    static func hasMore(loadedCount: Int, totalCount: Int?, serverMore: Bool?) -> Bool {
        if let serverMore { return serverMore }
        guard let totalCount else { return false }
        return loadedCount < totalCount
    }
}

enum PodcastFormatting {
    /// m:ss under an hour, h:mm:ss above — episodes run long, so the
    /// plain m:ss used for songs would read "96:12".
    static func durationText(milliseconds: Int) -> String {
        let total = max(milliseconds, 0) / 1_000
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}
