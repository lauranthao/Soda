import Foundation

/// Experimental motion artwork: the moving cover Apple Music shows for a
/// release, matched by song, artist and album name on Apple's public web
/// pages and played over the still cover on the portrait player page.
/// Off by default (Settings, General); every failure path leaves the
/// still cover in place and never touches playback or lyrics.
///
/// The web pages embed their rendering data in a serialized-server-data
/// script block. That shape is undocumented, so parsing is fully
/// optional: a page that no longer parses simply means no motion cover.
enum MotionCoverPage {
    struct AlbumHit: Equatable, Sendable {
        let id: String
        let title: String
        let artists: [String]
    }

    struct SongHit: Equatable, Sendable {
        let albumID: String
        let title: String
        let artists: [String]
    }

    struct AlbumTrack: Equatable, Sendable {
        let title: String
        let artist: String
        /// Seconds; 0 when the page carries no duration.
        let duration: TimeInterval
    }

    struct Album: Equatable, Sendable {
        let id: String
        let title: String
        let artists: [String]
        let tracks: [AlbumTrack]
        /// HLS master playlists: tall (3:4) phone cut and square cut.
        let tallVideo: URL?
        let squareVideo: URL?
    }

    private typealias Object = [String: Any]

    private static func sections(in html: String) -> [Object]? {
        guard let marker = html.range(of: "id=\"serialized-server-data\""),
            let open = html.range(of: ">", range: marker.upperBound..<html.endIndex),
            let close = html.range(of: "</script>", range: open.upperBound..<html.endIndex),
            let root = try? JSONSerialization.jsonObject(
                with: Data(html[open.upperBound..<close.lowerBound].utf8))
        else { return nil }
        let pages = (root as? [Object]) ?? ((root as? Object)?["data"] as? [Object])
        return (pages?.first?["data"] as? Object)?["sections"] as? [Object]
    }

    private static func items(_ section: Object) -> [Object] {
        section["items"] as? [Object] ?? []
    }

    private static func titles(_ links: Any?) -> [String] {
        (links as? [Object] ?? [])
            .compactMap { $0["title"] as? String }
            .filter { $0.isEmpty == false }
    }

    private static func descriptor(
        _ item: Object
    ) -> (kind: String, id: String, url: String)? {
        guard let value = item["contentDescriptor"] as? Object,
            let kind = value["kind"] as? String,
            let id = (value["identifiers"] as? Object)?["storeAdamID"] as? String
        else { return nil }
        return (kind, id, value["url"] as? String ?? "")
    }

    /// Search hits from a search page; nil when the page carries no
    /// data at all (as opposed to no results).
    static func search(_ html: String) -> (albums: [AlbumHit], songs: [SongHit])? {
        guard let sections = sections(in: html) else { return nil }
        var albums: [AlbumHit] = []
        var songs: [SongHit] = []
        var seenAlbums = Set<String>()
        var seenSongs = Set<String>()
        for item in sections.flatMap(items) {
            guard let found = descriptor(item) else { continue }
            let title =
                item["title"] as? String
                ?? titles(item["titleLinks"]).first ?? ""
            // The mixed top section labels rows instead of linking the
            // artist; typed sections repeat the hits with artist
            // links, so rows without artists are skipped.
            let artists = titles(item["subtitleLinks"])
            guard title.isEmpty == false, artists.isEmpty == false else { continue }
            switch found.kind {
            case "album":
                if seenAlbums.insert(found.id).inserted {
                    albums.append(AlbumHit(id: found.id, title: title, artists: artists))
                }
            case "song":
                // Song links point at the album page with a song query.
                guard let parts = URLComponents(string: found.url),
                    parts.path.contains("/album/"),
                    let album = parts.path.split(separator: "/").last.map(String.init),
                    Int(album) != nil,
                    seenSongs.insert(found.id).inserted
                else { continue }
                songs.append(SongHit(albumID: album, title: title, artists: artists))
            default:
                continue
            }
        }
        return (albums, songs)
    }

    static func album(_ html: String) -> Album? {
        guard let sections = sections(in: html),
            let header = sections.first(where: {
                ($0["id"] as? String)?.hasPrefix("album-detail-header") == true
            }).flatMap({ items($0).first }),
            let id = descriptor(header)?.id,
            let title = header["title"] as? String
        else { return nil }
        let artists = titles(header["subtitleLinks"])
        let tracks =
            sections
            .filter { ($0["id"] as? String)?.hasPrefix("track-list - ") == true }
            .flatMap(items)
            .compactMap { item -> AlbumTrack? in
                guard let title = item["title"] as? String else { return nil }
                return AlbumTrack(
                    title: title,
                    artist: item["artistName"] as? String ?? artists.first ?? "",
                    duration: (item["duration"] as? Double ?? 0) / 1000)
            }
        return Album(
            id: id, title: title, artists: artists, tracks: tracks,
            tallVideo: video(header["tallVideoArtwork"], key: "motionDetailTall"),
            squareVideo: video(header["videoArtwork"], key: "motionDetailSquare"))
    }

    private static func video(_ artwork: Any?, key: String) -> URL? {
        let crops = (artwork as? Object)?["dictionary"] as? Object
        guard let address = (crops?[key] as? Object)?["video"] as? String,
            let url = URL(string: address), url.scheme == "https"
        else { return nil }
        return url
    }
}

/// Text matching for motion covers. The moving artwork belongs to one
/// release, so the release must match: a wrong moving cover is worse
/// than the right still one.
enum MotionCoverMatch {
    /// Lowercased, width and diacritic folded, punctuation dropped.
    static func normalized(_ text: String) -> String {
        let folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: nil)
        return String(
            folded.unicodeScalars.filter {
                CharacterSet.alphanumerics.contains($0)
            })
    }

    /// Apple files singles with a Single suffix; other catalogs use
    /// the bare title.
    static func plainAlbum(_ title: String) -> String {
        title.replacingOccurrences(
            of: #"\s+-\s+(single|ep)$"#,
            with: "",
            options: [.regularExpression, .caseInsensitive])
    }

    static func sameAlbum(_ lhs: String, _ rhs: String) -> Bool {
        let left = normalized(plainAlbum(lhs))
        return left.isEmpty == false && left == normalized(plainAlbum(rhs))
    }

    /// Title equality after dropping a bracketed suffix such as a
    /// live or accompaniment tag from both sides.
    static func sameTitle(_ lhs: String, _ rhs: String) -> Bool {
        let left = normalized(strippingBrackets(lhs))
        return left.isEmpty == false && left == normalized(strippingBrackets(rhs))
    }

    private static func strippingBrackets(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard let last = trimmed.last, ")]}）】".contains(last),
              let open = trimmed.lastIndex(where: { "([（【".contains($0) })
        else { return title }
        return String(trimmed[..<open])
            .trimmingCharacters(in: .whitespaces)
    }

    /// Any credited artist on one side matches any on the other, by
    /// normalized equality or containment (featured-artist strings).
    static func artistsOverlap(_ lhs: [String], _ rhs: [String]) -> Bool {
        let left = lhs.map(normalized).filter { $0.isEmpty == false }
        let right = rhs.map(normalized).filter { $0.isEmpty == false }
        return left.contains { a in
            right.contains { b in a == b || a.contains(b) || b.contains(a) }
        }
    }

    /// The album page is the same release and carries this song at
    /// about the same length (durations may be missing either side).
    static func accepts(
        album: MotionCoverPage.Album,
        songTitle: String,
        artists: [String],
        albumTitle: String,
        duration: TimeInterval,
        requireAlbumTitle: Bool = true
    ) -> Bool {
        // 按歌名找到的专辑页可能是单曲版或合辑，专辑名对不上
        // 不代表封面不对：歌名、歌手、时长对上即可。
        if requireAlbumTitle {
            guard sameAlbum(album.title, albumTitle) else { return false }
        }
        return album.tracks.contains { track in
            guard sameTitle(track.title, songTitle) else { return false }
            guard artistsOverlap([track.artist] + album.artists, artists)
            else { return false }
            if duration > 0, track.duration > 0 {
                return abs(track.duration - duration) <= 3
            }
            return true
        }
    }
}

/// The HLS playlists behind a motion cover. Each rendition is one
/// fragmented MP4 addressed by byte ranges, so the whole file can be
/// saved and looped locally with no seam.
enum MotionCoverPlaylist {
    static let maximumWidth = 1100
    static let maximumBandwidth = 5_000_000

    /// The sharpest SDR rendition up to a phone width, HEVC preferred.
    static func variant(in master: String, at base: URL) -> URL? {
        struct Variant {
            let url: URL
            let width: Int
            let bandwidth: Int
            let hevc: Bool
        }
        let lines = master.split(whereSeparator: \.isNewline).map(String.init)
        let variants = zip(lines, lines.dropFirst()).compactMap { line, address -> Variant? in
            guard line.hasPrefix("#EXT-X-STREAM-INF:"),
                address.hasPrefix("#") == false,
                attribute("VIDEO-RANGE", in: line) ?? "SDR" == "SDR",
                let codecs = attribute("CODECS", in: line),
                codecs.hasPrefix("hvc1") || codecs.hasPrefix("avc1"),
                let width = attribute("RESOLUTION", in: line)?
                    .split(separator: "x").first.flatMap({ Int($0) }),
                let bandwidth =
                    (attribute("AVERAGE-BANDWIDTH", in: line)
                    ?? attribute("BANDWIDTH", in: line)).flatMap(Int.init),
                width <= maximumWidth, bandwidth <= maximumBandwidth,
                let url = URL(string: address, relativeTo: base)?.absoluteURL
            else { return nil }
            return Variant(
                url: url, width: width, bandwidth: bandwidth,
                hevc: codecs.hasPrefix("hvc1"))
        }
        // Near-identical widths are the same picture; codec and
        // bitrate decide between them.
        return variants.max {
            ($0.width / 50, $0.hevc ? 1 : 0, $0.bandwidth)
                < ($1.width / 50, $1.hevc ? 1 : 0, $1.bandwidth)
        }?.url
    }

    /// The single media file behind a rendition and its exact length;
    /// nil when the playlist uses several files or skips part of it.
    static func mediaFile(in playlist: String, at base: URL) -> (url: URL, length: Int64)? {
        var name: String?
        var end: Int64 = 0
        func take(_ range: String) -> Bool {
            let parts = range.split(separator: "@").compactMap { Int64($0) }
            guard let length = parts.first, length > 0,
                parts.count == 1 || parts[1] == end
            else { return false }
            end += length
            return true
        }
        var pending: String?
        for line in playlist.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("#EXT-X-MAP:") {
                guard name == nil,
                    let uri = attribute("URI", in: line),
                    let range = attribute("BYTERANGE", in: line),
                    take(range)
                else { return nil }
                name = uri
            } else if line.hasPrefix("#EXT-X-BYTERANGE:") {
                pending = String(line.dropFirst("#EXT-X-BYTERANGE:".count))
            } else if line.hasPrefix("#") == false,
                line.trimmingCharacters(in: .whitespaces).isEmpty == false
            {
                guard line == name, let range = pending, take(range)
                else { return nil }
                pending = nil
            }
        }
        guard let name,
            let url = URL(string: name, relativeTo: base)?.absoluteURL
        else { return nil }
        return (url, end)
    }

    static func attribute(_ name: String, in line: String) -> String? {
        guard
            let match = line.range(
                of: "(?<=[:,])\(name)=(\"[^\"]*\"|[^,]*)",
                options: .regularExpression)
        else { return nil }
        return line[match]
            .dropFirst(name.count + 1)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
}

/// Finds and caches motion covers. Lookups run in the background;
/// until one succeeds the still cover shows. Network failures are
/// held only briefly and never saved as no such album.
@MainActor
final class MotionCoverStore {
    static let shared = MotionCoverStore()

    struct Entry: Codable, Equatable {
        /// Video file name; nil when the release has no motion
        /// artwork (matched) or was not found at all.
        var file: String?
        var matched: Bool
        var checkedAt: Date
    }

    enum Outcome: Equatable, Sendable {
        case video(albumID: String, playlist: URL)
        case noVideo
        case unmatched
    }

    enum Failure: Error {
        case badResponse
        case unusablePlaylist
        case tooLarge
    }

    nonisolated static let maximumBytes: Int64 = 300 * 1024 * 1024
    nonisolated static let maximumFileBytes: Int64 = 30 * 1024 * 1024
    private static let noVideoLifetime: TimeInterval = 86_400
    private static let unmatchedLifetime: TimeInterval = 3_600
    private static let failureLifetime: TimeInterval = 5 * 60
    /// Album pages opened per song at most.
    private static let pageLimit = 4

    private let directory: URL
    private let session: URLSession
    private let now: () -> Date
    private var entries: [String: Entry]
    private var failures: [String: Date] = [:]
    private var inflight: [String: Task<URL?, Error>] = [:]
    /// Learned from the redirect when the storefront differs.
    private var storefront = "cn"

    init(
        directory: URL = HAoPaths.motionCovers,
        session: URLSession = MotionCoverStore.defaultSession,
        now: @escaping () -> Date = Date.init
    ) {
        self.directory = directory
        self.session = session
        self.now = now
        entries =
            (try? JSONDecoder().decode(
                [String: Entry].self,
                from: Data(contentsOf: directory.appendingPathComponent("index.json"))))
            ?? [:]
    }

    nonisolated private static let defaultSession: URLSession = {
        // Public pages, parsed once and kept: no cookies, no cache.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 120
        configuration.allowsConstrainedNetworkAccess = false
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                + "AppleWebKit/605.1.15 (KHTML, like Gecko) "
                + "Version/18.0 Safari/605.1.15"
        ]
        return URLSession(configuration: configuration)
    }()

    /// One key for every song of an album; nil when unknown.
    nonisolated static func albumKey(artist: String, albumTitle: String) -> String? {
        let album = MotionCoverMatch.normalized(albumTitle)
        let artistKey = MotionCoverMatch.normalized(artist)
        guard album.isEmpty == false, artistKey.isEmpty == false
        else { return nil }
        return "v2|\(artistKey)|\(album)"
    }

    private static func songKey(albumKey: String, songTitle: String) -> String {
        "\(albumKey)|\(MotionCoverMatch.normalized(songTitle))"
    }

    /// The saved video, without waiting.
    func cached(for track: Track) -> URL? {
        guard
            let key = Self.albumKey(
                artist: track.artists.first?.name ?? "",
                albumTitle: track.album.name),
            let file = entries[key]?.file
        else { return nil }
        let url = directory.appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The video for the song album, matched and downloaded as needed.
    func video(for track: Track) async -> URL? {
        guard
            let album = Self.albumKey(
                artist: track.artists.first?.name ?? "",
                albumTitle: track.album.name)
        else { return nil }
        if let url = cached(for: track) {
            try? FileManager.default.setAttributes(
                [.modificationDate: now()], ofItemAtPath: url.path)
            return url
        }
        let song = Self.songKey(albumKey: album, songTitle: track.name)
        if isCurrent(entries[album]) || isCurrent(entries[song]) {
            return nil
        }
        if let failed = failures[song],
            now().timeIntervalSince(failed) < Self.failureLifetime
        {
            return nil
        }
        // Not tied to the caller: skipping quickly must not throw
        // away a lookup the next song of the album would restart.
        let task =
            inflight[song]
            ?? Task {
                try await self.load(track, album: album, song: song)
            }
        inflight[song] = task
        defer { if inflight[song] == task { inflight[song] = nil } }
        do {
            return try await task.value
        } catch {
            failures[song] = now()
            RuntimeLog.shared.log(
                RuntimeLog.Category.playback,
                "动态封面查找失败：\(error.localizedDescription)")
            return nil
        }
    }

    private func load(_ track: Track, album: String, song: String) async throws -> URL? {
        switch try await find(track) {
        case .video(let albumID, let playlist):
            let name = "\(albumID).mp4"
            let url = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) == false {
                try await download(playlist, to: url)
            }
            entries[album] = Entry(file: name, matched: true, checkedAt: now())
            trim(keeping: name)
            save()
            RuntimeLog.shared.log(
                RuntimeLog.Category.playback,
                "已匹配动态封面（专辑 \(albumID)）")
            return url
        case .noVideo:
            entries[album] = Entry(file: nil, matched: true, checkedAt: now())
        case .unmatched:
            entries[song] = Entry(file: nil, matched: false, checkedAt: now())
        }
        save()
        return nil
    }

    private func isCurrent(_ entry: Entry?) -> Bool {
        guard let entry, entry.file == nil else { return false }
        let lifetime =
            entry.matched
            ? Self.noVideoLifetime : Self.unmatchedLifetime
        return now().timeIntervalSince(entry.checkedAt) < lifetime
    }

    private func save() {
        entries = entries.filter {
            $0.value.file != nil || isCurrent($0.value)
        }
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(
            to: directory.appendingPathComponent("index.json"),
            options: .atomic)
    }

    /// Drops longest-unused videos once the folder outgrows its cap.
    private func trim(keeping current: String) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        let files =
            ((try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Array(keys))) ?? [])
            .filter { $0.pathExtension == "mp4" }
            .compactMap { url in
                (try? url.resourceValues(forKeys: keys)).map {
                    (
                        url: url, size: Int64($0.fileSize ?? 0),
                        used: $0.contentModificationDate ?? .distantPast
                    )
                }
            }
        var total = files.reduce(0) { $0 + $1.size }
        for file in files.sorted(by: { $0.used < $1.used })
        where total > Self.maximumBytes
            && file.url.lastPathComponent != current
        {
            try? FileManager.default.removeItem(at: file.url)
            entries = entries.filter {
                $0.value.file != file.url.lastPathComponent
            }
            total -= file.size
        }
    }

    // MARK: - Matching

    private func find(_ track: Track) async throws -> Outcome {
        let artist = track.artists.first?.name ?? ""
        guard track.album.name.isEmpty == false, artist.isEmpty == false
        else { return .unmatched }
        var opened = Set<String>()
        var matched = false

        func open(_ ids: [String],
                  requireAlbumTitle: Bool = true) async throws -> Outcome? {
            for id in ids
            where opened.count < Self.pageLimit
                && opened.insert(id).inserted
            {
                try Task.checkCancellation()
                guard
                    let album = MotionCoverPage.album(
                        try await page("album/\(id)")),
                    MotionCoverMatch.accepts(
                        album: album,
                        songTitle: track.name,
                        artists: track.artists.map(\.name),
                        albumTitle: track.album.name,
                        duration: track.duration,
                        requireAlbumTitle: requireAlbumTitle)
                else { continue }
                matched = true
                if let playlist = album.tallVideo ?? album.squareVideo {
                    return .video(albumID: album.id, playlist: playlist)
                }
            }
            return nil
        }

        // By album first: its page settles both questions at once.
        if let hits = MotionCoverPage.search(
            try await page(
                "search",
                query: [
                    URLQueryItem(
                        name: "term",
                        value: "\(track.album.name) \(artist)")
                ]))
        {
            let albums = hits.albums.filter {
                MotionCoverMatch.sameAlbum($0.title, track.album.name)
                    && MotionCoverMatch.artistsOverlap(
                        $0.artists, track.artists.map(\.name))
            }
            // Exact title before an edition whose cover differs.
            let exact = albums.filter {
                MotionCoverMatch.normalized(
                    MotionCoverMatch.plainAlbum($0.title))
                    == MotionCoverMatch.normalized(
                        MotionCoverMatch.plainAlbum(track.album.name))
            }
            if let found = try await open(
                (exact.isEmpty ? albums : exact).map(\.id))
            {
                return found
            }
        }
        if matched { return .noVideo }
        // Compilations, albums under another artist: by the song.
        if let hits = MotionCoverPage.search(
            try await page(
                "search",
                query: [
                    URLQueryItem(
                        name: "term",
                        value: "\(track.name) \(artist)")
                ]))
        {
            let songs = hits.songs.filter {
                MotionCoverMatch.sameTitle($0.title, track.name)
                    && MotionCoverMatch.artistsOverlap(
                        $0.artists, track.artists.map(\.name))
            }
            if let found = try await open(songs.map(\.albumID),
                                          requireAlbumTitle: false) {
                return found
            }
        }
        return matched ? .noVideo : .unmatched
    }

    // MARK: - Network

    /// Apple redirects other regions to the visitor storefront,
    /// dropping the search; the redirect tells which storefront to
    /// ask instead, so retry once with the learned code.
    private func page(
        _ path: String, query: [URLQueryItem] = []
    ) async throws -> String {
        for _ in 0..<2 {
            var address = URLComponents(
                string: "https://music.apple.com/\(storefront)/\(path)")
            if query.isEmpty == false { address?.queryItems = query }
            guard let url = address?.url else { throw Failure.badResponse }
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse
            else { throw Failure.badResponse }
            if http.statusCode == 404 { return "" }
            guard (200..<300).contains(http.statusCode)
            else { throw Failure.badResponse }
            if let landed = Self.storefrontCode(in: http.url),
                landed != storefront
            {
                storefront = landed
                continue
            }
            return String(decoding: data, as: UTF8.self)
        }
        throw Failure.badResponse
    }

    nonisolated static func storefrontCode(in url: URL?) -> String? {
        guard let code = url?.pathComponents.dropFirst().first,
            code.count == 2,
            code.allSatisfy({ $0.isASCII && $0.isLowercase })
        else { return nil }
        return code
    }

    private func download(_ master: URL, to destination: URL) async throws {
        guard
            let variant = MotionCoverPlaylist.variant(
                in: try await text(master), at: master),
            let media = MotionCoverPlaylist.mediaFile(
                in: try await text(variant), at: variant)
        else { throw Failure.unusablePlaylist }
        guard media.length <= Self.maximumFileBytes
        else { throw Failure.tooLarge }
        let (file, response) = try await session.download(from: media.url)
        defer { try? FileManager.default.removeItem(at: file) }
        let size =
            (try? FileManager.default.attributesOfItem(
                atPath: file.path)[.size] as? NSNumber)?.int64Value
        guard (response as? HTTPURLResponse)?.statusCode == 200,
            size == media.length
        else { throw Failure.badResponse }
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: file, to: destination)
    }

    private func text(_ url: URL) async throws -> String {
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200
        else { throw Failure.badResponse }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Which lock-screen animated-artwork variant a motion video can
/// fill as-is. The tall 3:4 variant is the one the lock screen
/// expands full-screen, so anything that is not already tall is
/// center-cropped to 3:4 before injection; a square video whose
/// crop fails can still fill the 1:1 variant.
enum MotionCoverAspect {
    enum Route: Equatable {
        case tall
        case cropToTall
    }

    static func route(width: CGFloat, height: CGFloat) -> Route {
        guard width > 0, height > 0 else { return .cropToTall }
        let aspect = width / height
        return (0.70...0.80).contains(aspect) ? .tall : .cropToTall
    }

    static func isSquare(width: CGFloat, height: CGFloat) -> Bool {
        guard width > 0, height > 0 else { return false }
        return (0.95...1.05).contains(width / height)
    }
}
