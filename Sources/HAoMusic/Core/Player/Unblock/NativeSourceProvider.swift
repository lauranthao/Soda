import Foundation

/// The seven built-in lines, by the platform each one resolves for.
/// KuWo and Migu have no platform of their own in the app: their lines
/// serve the settings-page check and the same-song fallback search.
enum NativeLine: String, CaseIterable, Identifiable, Sendable {
    case wy, tx, kg, kw, qs, bd, mg

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .wy: return "网易云音乐"
        case .tx: return "QQ 音乐"
        case .kg: return "酷狗音乐"
        case .kw: return "酷我音乐"
        case .qs: return "汽水音乐"
        case .bd: return "波点音乐"
        case .mg: return "咪咕音乐"
        }
    }
}

/// One line's settings-page verdict: reachable or not, how long the
/// fixed test song took to resolve, and the reason when it failed.
struct NativeLineProbeResult: Sendable {
    let line: NativeLine
    let isReachable: Bool
    let milliseconds: Int
    var errorMessage: String? = nil
}

/// What an update check learned: the lines the service reports and
/// when the check ran.
struct NativeSourceUpdate: Sendable {
    let lines: [String]
    let updatedAt: Date
}

/// The built-in source: stream addresses are resolved inside the app,
/// over the phone's own connection, for the track's own platform —
/// NetEase by song id, QQ by songmid, KuGou by hash, Qishui by track
/// id, Bodian by music id. A track with no platform handle of its own
/// (KuWo / Migu shaped, or a handle that went missing) is found by
/// name instead: the same recording is searched on NetEase and KuWo
/// with a strict title + artist + length match, never a near miss.
///
/// Every line races its upstreams in parallel and hedges the slower
/// choice behind a short delay, so the first playable address wins
/// without giving up the better tier to a slow server. A native miss
/// (or a native line that is merely slow) falls back to the same-song
/// search. Resolved addresses are kept in memory for 15 minutes.
struct NativeSourceProvider: AudioSourceProvider {
    var id: AudioSourceID { .native }
    var displayName: String { AudioSourceID.native.displayName }

    private typealias Attempt = @Sendable () async throws -> URL

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func miss(_ message: String) -> Failure {
        Failure(message: message)
    }

    // MARK: - Provider entry

    func resolve(track: Track) async throws -> ResolvedAudioSource? {
        // Highest tier first on every line; a line that cannot serve
        // it downgrades honestly (servedQuality is probe-measured).
        return try await resolve(track: track, token: "flac24bit")
    }

    /// Warm DNS/TLS to the line hosts so the first resolve does not
    /// pay connection setup. Fire-and-forget, throttled by caller.
    static func warmUp() {
        for host in ["music.haitangw.cc", "u.y.qq.com", "music-api.gdstudio.xyz"] {
            guard let url = URL(string: "https://\(host)/") else { continue }
            var request = URLRequest(url: url, timeoutInterval: 3)
            request.httpMethod = "HEAD"
            URLSession.shared.dataTask(with: request).resume()
        }
    }

    func resolve(track: Track, quality: AudioQuality) async throws -> ResolvedAudioSource? {
        try await resolve(track: track, token: Self.token(for: quality))
    }

    /// The quality token one tier asks the lines for.
    static func token(for quality: AudioQuality) -> String {
        switch quality {
        case .standard: return "128k"
        case .higher, .exhigh: return "320k"
        case .lossless: return "flac"
        case .hires: return "flac24bit"
        }
    }

    private func resolve(track: Track, token: String) async throws -> ResolvedAudioSource? {
        let target = Self.target(for: track)
        let name = track.name
        let artist = track.artists.first?.name ?? ""
        let cacheKey = [target.line?.rawValue ?? "cross", target.id ?? "",
                        token, name, artist].joined(separator: "|")
        if let cached = await NativeSourceCache.shared.value(for: cacheKey) {
            return cached
        }
        var url = try await Self.resolveURL(
            line: target.line, id: target.id, token: token,
            mediaMid: target.mediaMid, numericID: target.numericID,
            contentID: nil, name: name, artist: artist,
            durationMS: track.durationMS)
        // The shared probe judges the address before the player sees
        // it: refused, not audio, or only a preview never reaches
        // playback. A probe that cannot connect stays lenient (nil
        // tier), exactly as the unlock path has always read it.
        let served: AudioQuality?
        do {
            served = try await CustomAudioSourceProvider.validate(url, track: track)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // A dead or preview-only address from the native line gets
            // one same-song try before the round fails.
            guard let line = target.line, line != .wy, !name.isEmpty else { throw error }
            url = try await Self.crossResolve(
                name: name, artist: artist,
                durationMS: track.durationMS, token: token)
            served = try await CustomAudioSourceProvider.validate(url, track: track)
        }
        let resolved = ResolvedAudioSource(
            id: .native, displayName: displayName, url: url, servedQuality: served)
        await NativeSourceCache.shared.store(resolved, for: cacheKey)
        return resolved
    }

    /// Which line serves this track, and the handle it is asked with.
    /// No line means the same-song search is the only route.
    private struct Target {
        let line: NativeLine?
        let id: String?
        let mediaMid: String?
        let numericID: String?
    }

    private static func target(for track: Track) -> Target {
        if let qqMid = track.qqMid, !qqMid.isEmpty {
            let numeric = track.platformSong.flatMap { $0.id > 0 ? String($0.id) : nil }
            return Target(line: .tx, id: qqMid, mediaMid: track.qqMediaMid, numericID: numeric)
        }
        if let hash = track.kugouHash, !hash.isEmpty {
            return Target(line: .kg, id: hash.uppercased(), mediaMid: nil, numericID: nil)
        }
        if let trackID = track.qishuiTrackID, !trackID.isEmpty {
            return Target(line: .qs, id: trackID, mediaMid: nil, numericID: nil)
        }
        if let musicID = track.bodianMusicID, !musicID.isEmpty {
            return Target(line: .bd, id: musicID, mediaMid: nil, numericID: nil)
        }
        if track.id > 0, track.isNetEaseResolvable {
            return Target(line: .wy, id: String(track.id), mediaMid: nil, numericID: nil)
        }
        return Target(line: nil, id: nil, mediaMid: nil, numericID: nil)
    }

    // MARK: - Line dispatch

    private static func resolveURL(
        line: NativeLine?, id: String?, token: String,
        mediaMid: String?, numericID: String?, contentID: String?,
        name: String, artist: String, durationMS: Int
    ) async throws -> URL {
        guard let line, let id, !id.isEmpty else {
            return try await crossResolve(
                name: name, artist: artist, durationMS: durationMS, token: token)
        }
        let started = Date()
        let native: Attempt = {
            let url = try await nativeURL(
                line: line, id: id, token: token, mediaMid: mediaMid,
                numericID: numericID, contentID: contentID,
                name: name, artist: artist, durationMS: durationMS)
            NativeLineStats.record(line: line, milliseconds: Date().timeIntervalSince(started) * 1000)
            return url
        }
        // A slow or missing native answer must not leave the listener
        // waiting on a timeout: the same-song search starts behind a
        // hedge and whichever full stream lands first wins. NetEase
        // is the search's own home, so it never hedges against itself.
        if !name.isEmpty, line != .wy {
            let base = (line == .mg || line == .qs) ? 600 : 1200
            let delay = NativeLineStats.hedgeDelay(line: line, base: base)
            return try await hedged(
                first: native,
                second: {
                    try await crossResolve(
                        name: name, artist: artist, durationMS: durationMS, token: token)
                },
                delayMS: delay)
        }
        do {
            return try await native()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if !name.isEmpty {
                return try await crossResolve(
                    name: name, artist: artist, durationMS: durationMS, token: token)
            }
            throw error
        }
    }

    private static func nativeURL(
        line: NativeLine, id: String, token: String,
        mediaMid: String?, numericID: String?, contentID: String?,
        name: String, artist: String, durationMS: Int
    ) async throws -> URL {
        switch line {
        case .wy:
            let lossless = token == "flac" || token == "flac24bit"
            if lossless {
                return try await hedged(
                    first: { try await parserResolve(platform: "wy", id: id) },
                    second: { try await mirrorWy(id: id) },
                    delayMS: 2500)
            }
            return try await hedged(
                first: { try await mirrorWy(id: id) },
                second: { try await parserResolve(platform: "wy", id: id) },
                delayMS: 800)
        case .tx:
            return try await qqResolve(
                songmid: id, mediaMid: mediaMid, numericID: numericID, token: token)
        case .kg:
            return try await parserResolve(platform: "kg", id: id.uppercased())
        case .kw, .bd:
            // Bodian shares the KuWo catalog and its ids, so both
            // lines ask the same resolver.
            return try await kuwoResolve(rid: id, token: token)
        case .qs:
            return try await qishuiResolve(
                trackID: id, token: token,
                name: name, artist: artist, durationMS: durationMS)
        case .mg:
            return try await miguResolve(
                copyrightID: id, token: token, contentID: contentID)
        }
    }

    // MARK: - Racing

    /// Parallel race: the first success wins, the rest are cancelled.
    private static func raceFirst(_ attempts: [Attempt]) async throws -> URL {
        guard !attempts.isEmpty else { throw miss("没有可用的解析线路") }
        return try await withThrowingTaskGroup(of: Result<URL, Error>.self) { group in
            for attempt in attempts {
                group.addTask {
                    do { return .success(try await attempt()) }
                    catch { return .failure(error) }
                }
            }
            var lastError: Error = miss("解析失败")
            for try await result in group {
                switch result {
                case .success(let url):
                    group.cancelAll()
                    return url
                case .failure(let error):
                    if error is CancellationError, Task.isCancelled {
                        group.cancelAll()
                        throw CancellationError()
                    }
                    lastError = error
                }
            }
            throw lastError
        }
    }

    /// Tiered race: attempts are ordered highest tier first. A
    /// lower tier that lands first is held up to 1.5 s for a higher
    /// tier; a higher tier that fails outright releases the held
    /// address at once. Highest quality wins without waiting out
    /// a dead tier.
    private static func raceTiered(_ attempts: [Attempt]) async throws -> URL {
        guard !attempts.isEmpty else { throw miss("没有可用的解析线路") }
        return try await withThrowingTaskGroup(
            of: (Int, Result<URL, Error>).self
        ) { group in
            for (index, attempt) in attempts.enumerated() {
                group.addTask {
                    do { return (index, .success(try await attempt())) }
                    catch { return (index, .failure(error)) }
                }
            }
            var held: (Int, URL)?
            var pending = Set(attempts.indices)
            var lastError: Error = miss("解析失败")
            let deadline = Date().addingTimeInterval(1.5)
            while !pending.isEmpty {
                if let held, pending.allSatisfy({ $0 > held.0 }) {
                    group.cancelAll()
                    return held.1
                }
                if held != nil, Date() >= deadline {
                    group.cancelAll()
                    return held!.1
                }
                guard let (index, result) = try await group.next() else { break }
                pending.remove(index)
                switch result {
                case .success(let url):
                    if index == 0 || held == nil || index < held!.0 {
                        held = (index, url)
                    }
                    if index == 0 {
                        group.cancelAll()
                        return url
                    }
                case .failure(let error):
                    if error is CancellationError, Task.isCancelled {
                        group.cancelAll()
                        throw CancellationError()
                    }
                    lastError = error
                }
            }
            if let held { return held.1 }
            throw lastError
        }
    }

    /// The preferred attempt runs first; the second starts after the
    /// hedge delay unless the first already answered. Tier preference
    /// is kept without waiting out a slow server.
    private static func hedged(
        first: @escaping Attempt, second: @escaping Attempt, delayMS: Int
    ) async throws -> URL {
        try await raceFirst([
            first,
            {
                try await Task.sleep(nanoseconds: UInt64(delayMS) * 1_000_000)
                return try await second()
            },
        ])
    }

    // MARK: - NetEase lines

    /// Mirror line: a 320k address by NetEase song id.
    private static func mirrorWy(id: String) async throws -> URL {
        let url = try makeURL(
            "https://music-api.gdstudio.xyz/api.php",
            [("types", "url"), ("source", "netease"), ("id", id), ("br", "320")])
        let data = try await fetchJSON(url)
        guard let address = text(data["url"]),
              let br = number(data["br"]), br > 0,
              let resolved = httpsURL(address)
        else { throw miss("网易云镜像没有给出播放地址") }
        return resolved
    }

    private static let parserHosts = ["music.haitangw.cc", "musicapi.haitangw.net"]
    private static let parserMinimumBitrate = 96_000.0

    /// Parser line: a lossless address by NetEase id or KuGou hash.
    /// A stream whose size and length imply a preview-grade bitrate
    /// is refused, never passed off as the full song. Both hosts race;
    /// one short retry covers a transient miss on both.
    private static func parserResolve(platform: String, id: String) async throws -> URL {
        let path = platform == "kg" ? "kg_song_kw.php" : "wy_song_kw.php"
        let attempts: [Attempt] = parserHosts.map { host in
            {
                let url = try makeURL(
                    "https://\(host)/music/\(path)",
                    [("type", "json"), ("id", id), ("level", "lossless")])
                let data = try await fetchJSON(url, timeout: 4)
                guard number(data["code"]) == 200,
                      let payload = dict(data["data"]),
                      let address = text(payload["url"]),
                      let resolved = httpsURL(address)
                else { throw miss("解析线路没有给出播放地址") }
                if let durationMS = parseDurationMS(text(payload["duration"])),
                   let bytes = parseByteCount(text(payload["size"])),
                   durationMS > 0 {
                    let bitrate = bytes * 8 / (Double(durationMS) / 1000)
                    if bitrate < parserMinimumBitrate {
                        throw miss("解析线路只给了试听片段")
                    }
                }
                return resolved
            }
        }
        return try await raceFirst(attempts)
    }

    private static func parseDurationMS(_ text: String?) -> Int? {
        guard let text else { return nil }
        var seconds = 0
        var found = false
        let pattern = "(\\d+)\\s*(时|分|秒)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) {
            guard let valueRange = Range(match.range(at: 1), in: text),
                  let unitRange = Range(match.range(at: 2), in: text),
                  let value = Int(text[valueRange]) else { continue }
            switch text[unitRange] {
            case "时": seconds += value * 3600
            case "分": seconds += value * 60
            default: seconds += value
            }
            found = true
        }
        return found && seconds > 0 ? seconds * 1000 : nil
    }

    private static func parseByteCount(_ text: String?) -> Double? {
        guard let text else { return nil }
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: " ")
        guard let first = parts.first, let value = Double(first), value > 0 else { return nil }
        let unit = parts.count > 1 ? parts[1].uppercased() : "B"
        switch unit {
        case "KB": return value * 1024
        case "MB": return value * 1024 * 1024
        case "GB": return value * 1024 * 1024 * 1024
        default: return value
        }
    }

    // MARK: - QQ lines

    private static let musicu = "https://u.y.qq.com/cgi-bin/musicu.fcg"
    private static let qqCDNFallbacks = [
        "https://isure.stream.qqmusic.qq.com/",
        "https://dl.stream.qqmusic.qq.com/",
        "https://ws.stream.qqmusic.qq.com/",
        "https://streamoc.music.tc.qq.com/",
    ]

    /// QQ: the public line first (it answers for paid songs too), the
    /// official vkey flow hedged behind it as the fallback.
    private static func qqResolve(
        songmid: String, mediaMid: String?, numericID: String?, token: String
    ) async throws -> URL {
        let publicLine: Attempt = {
            if let numericID, !numericID.isEmpty {
                return try await qqPublicResolve(songID: numericID)
            }
            if songmid.allSatisfy(\.isNumber) {
                return try await qqPublicResolve(songID: songmid)
            }
            guard let detail = try await qqSongDetail(songmid: songmid),
                  !detail.id.isEmpty
            else { throw miss("QQ 歌曲信息查询失败") }
            return try await qqPublicResolve(songID: detail.id)
        }
        let vkeyLine: Attempt = {
            let guid = String(Int.random(in: 100_000_000...999_999_999))
            let preferred: String
            switch token {
            case "128k": preferred = "M500"
            case "flac": preferred = "F000"
            case "flac24bit": preferred = "RS01"
            default: preferred = "M800"
            }
            var brs: [String] = []
            for br in [preferred, "F000", "M800", "M500", "C400"] where !brs.contains(br) {
                brs.append(br)
            }
            let media = mediaMid ?? songmid
            let attempts: [Attempt] = brs.map { br in
                {
                    guard let url = try await qqVkey(
                        songmid: songmid, mediaMid: media, br: br, guid: guid)
                    else { throw miss("QQ 官方线路没有给出播放地址") }
                    return url
                }
            }
            return try await raceTiered(attempts)
        }
        return try await hedged(first: vkeyLine, second: publicLine, delayMS: 700)
    }

    private static func qqPublicResolve(songID: String) async throws -> URL {
        let url = try makeURL(
            "https://api.vkeys.cn/music/tencent/song/link", [("id", songID)])
        let data = try await fetchJSON(url, headers: ["User-Agent": "Mozilla/5.0"], timeout: 7)
        guard number(data["code"]) == 0,
              let payload = dict(data["data"]),
              let address = text(payload["url"]),
              let resolved = httpsURL(address)
        else { throw miss("QQ 解析线路没有给出播放地址") }
        return resolved
    }

    private static func qqSongDetail(
        songmid: String
    ) async throws -> (id: String, mediaMid: String)? {
        // Two detail routes race: the lightweight single-song GET and
        // the musicu POST. Either answering first unblocks the public
        // line instead of serialising behind the slower one.
        let light: Attempt = {
            let url = try makeURL(
                "https://c.y.qq.com/v8/fcg-bin/fcg_play_single_song.fcg",
                [("songmid", songmid), ("format", "json")])
            let data = try await fetchJSON(
                url, headers: ["User-Agent": "Mozilla/5.0"], timeout: 3)
            guard let first = array(data["data"]).compactMap({ dict($0) }).first,
                  let songID = text(first["id"]), !songID.isEmpty
            else { throw miss("QQ 歌曲信息查询失败") }
            let media = text(dict(first["file"])?["media_mid"]) ?? ""
            // Pack id and media mid into the URL slot the race returns.
            return URL(string: "https://qq-detail.local/\(songID)/\(media)")!
        }
        let heavy: Attempt = {
            guard let detail = try await qqSongDetailMusicu(songmid: songmid),
                  !detail.id.isEmpty
            else { throw miss("QQ 歌曲信息查询失败") }
            return URL(string: "https://qq-detail.local/\(detail.id)/\(detail.mediaMid)")!
        }
        let packed = try await raceFirst([light, heavy])
        let parts = packed.pathComponents.filter { $0 != "/" }
        guard let songID = parts.first else { return nil }
        return (songID, parts.count > 1 ? parts[1] : "")
    }

    private static func qqSongDetailMusicu(
        songmid: String
    ) async throws -> (id: String, mediaMid: String)? {
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0, "uin": "0"],
            "songinfo": [
                "module": "music.pf_song_detail_svr",
                "method": "get_song_detail_yqq",
                "param": ["song_mid": songmid],
            ],
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let url = try makeURL(musicu)
        let data = try await fetchJSON(
            url, method: "POST",
            headers: [
                "Content-Type": "application/json",
                "User-Agent": "Mozilla/5.0 (compatible; MSIE 9.0; Windows NT 6.1; WOW64; Trident/5.0)",
                "Referer": "https://y.qq.com/",
            ],
            body: body, timeout: 3)
        guard let track = dict(dict(dict(data["songinfo"])?["data"])?["track_info"])
        else { return nil }
        return (text(track["id"]) ?? "", text(track["media_mid"]) ?? "")
    }

    private static func qqVkey(
        songmid: String, mediaMid: String, br: String, guid: String
    ) async throws -> URL? {
        let ext: String
        if br.hasPrefix("F") || br == "RS01" {
            ext = "flac"
        } else if br.hasPrefix("C") {
            ext = "m4a"
        } else {
            ext = "mp3"
        }
        var filenames: [String] = []
        for name in [
            "\(br)\(songmid)\(mediaMid).\(ext)",
            "\(br)\(mediaMid).\(ext)",
            "\(br)\(songmid)\(songmid).\(ext)",
            "\(br)\(songmid).\(ext)",
        ] where !filenames.contains(name) {
            filenames.append(name)
        }
        let payload: [String: Any] = [
            "comm": ["uin": 0, "format": "json", "ct": 24, "cv": 0, "g_tk": 0],
            "req": [
                "module": "CDN.SrfCdnDispatchServer",
                "method": "GetCdnDispatch",
                "param": ["guid": guid, "calltype": 0, "userip": ""],
            ],
            "req_0": [
                "module": "vkey.GetVkeyServer",
                "method": "CgiGetVkey",
                "param": [
                    "filename": filenames,
                    "guid": guid,
                    "songmid": filenames.map { _ in songmid },
                    "songtype": filenames.map { _ in 0 },
                    "uin": "0",
                    "loginflag": 0,
                    "platform": "20",
                ],
            ],
        ]
        let payloadData = try JSONSerialization.data(withJSONObject: payload)
        guard let payloadText = String(data: payloadData, encoding: .utf8) else {
            throw miss("QQ 官方线路请求组装失败")
        }
        let url = try makeURL(musicu, [("format", "json"), ("data", payloadText)])
        let data = try await fetchJSON(
            url,
            headers: [
                "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:80.0) Gecko/20100101 Firefox/80.0",
                "Referer": "https://y.qq.com/",
                "Origin": "https://y.qq.com",
                "Cookie": "uin=0; qqmusic_fromtag=66",
            ], timeout: 3)
        guard let reqData = dict(dict(data["req_0"])?["data"]) else { return nil }
        let infos = array(reqData["midurlinfo"]).compactMap { dict($0) }
        guard let purl = infos.compactMap({ text($0["purl"]) }).first else { return nil }
        if purl.hasPrefix("http://") || purl.hasPrefix("https://") {
            return httpsURL(purl)
        }
        var bases: [String] = []
        let sips = array(reqData["sip"]).compactMap { text($0) }
        for base in sips + qqCDNFallbacks {
            let normalized = base.hasSuffix("/") ? base : base + "/"
            if !bases.contains(normalized) { bases.append(normalized) }
        }
        let suffix = purl.hasPrefix("/") ? String(purl.dropFirst()) : purl
        guard let first = bases.first else { return nil }
        return URL(string: first + suffix)
    }

    // MARK: - KuWo / Bodian line

    private static func kuwoResolve(rid: String, token: String) async throws -> URL {
        let level: String
        switch token {
        case "flac", "flac24bit": level = "lossless"
        case "128k": level = "standard"
        default: level = "hq"
        }
        var cleanID = rid
        if cleanID.lowercased().hasPrefix("music_") {
            cleanID = String(cleanID.dropFirst("music_".count))
        }
        let attempts: [Attempt] = parserHosts.map { host in
            {
                let url = try makeURL(
                    "https://\(host)/music/kw.php",
                    [("type", "json"), ("id", cleanID), ("level", level)])
                let data = try await fetchJSON(url)
                guard number(data["code"]) == 200,
                      let payload = dict(data["data"]),
                      let address = text(payload["url"]),
                      let resolved = httpsURL(address)
                else { throw miss("酷我解析线路没有给出播放地址") }
                return resolved
            }
        }
        return try await raceFirst(attempts)
    }

    // MARK: - Qishui line

    /// The anonymous endpoint serves a preview range for paid songs.
    /// Only a full-length range is accepted; a preview goes to the
    /// same-song search with the official metadata, never to playback.
    private static func qishuiResolve(
        trackID: String, token: String,
        name: String, artist: String, durationMS: Int
    ) async throws -> URL {
        let url = try makeURL(
            "https://beta-luna.douyin.com/luna/h5/seo_track",
            [("track_id", trackID), ("device_platform", "web")])
        let data = try await fetchJSON(
            url,
            headers: ["User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"])
        let seo = dict(data["seo_track"]) ?? [:]
        let track = dict(seo["track"]) ?? [:]
        let fullMS = number(track["duration"]) ?? 0
        let range = dict(track["playable_range"]) ?? [:]
        let playableMS = number(range["duration"]) ?? 0
        let rangeStart = number(range["start"]) ?? -1
        if fullMS <= 0 || rangeStart != 0
            || (playableMS > 0 && playableMS < fullMS - 1000) {
            let metaName = name.isEmpty ? (text(track["name"]) ?? "") : name
            var metaArtist = artist
            if metaArtist.isEmpty,
               let first = array(track["artists"]).compactMap({ dict($0) }).first {
                metaArtist = text(first["name"]) ?? ""
            }
            return try await crossResolve(
                name: metaName, artist: metaArtist,
                durationMS: durationMS > 0 ? durationMS : Int(fullMS),
                token: token)
        }
        var model: Any? = dict(data["track_player"])?["video_model"]
        for _ in 0..<3 {
            guard let modelText = model as? String,
                  let modelData = modelText.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: modelData)
            else { break }
            model = parsed
        }
        let list = array(dict(model)?["video_list"]).compactMap { dict($0) }
        let wantHigh = token != "128k"
        let sorted = list.sorted { lhs, rhs in
            let leftRate = number(dict(lhs["video_meta"])?["bitrate"]) ?? 0
            let rightRate = number(dict(rhs["video_meta"])?["bitrate"]) ?? 0
            return wantHigh ? rightRate < leftRate : leftRate < rightRate
        }
        for entry in sorted {
            if let address = text(entry["main_url"]) ?? text(entry["backup_url"]),
               address.hasPrefix("https://"),
               let resolved = URL(string: address) {
                return resolved
            }
        }
        throw miss("汽水解析线路没有给出播放地址")
    }

    // MARK: - Migu line

    /// Official listen-url, asked from the wanted tier down: a high
    /// tier that refuses steps down instead of failing the song.
    private static func miguResolve(
        copyrightID: String, token: String, contentID: String?
    ) async throws -> URL {
        let ladder: [(String, String)]
        switch token {
        case "flac", "flac24bit": ladder = [("SQ", "E"), ("HQ", "2"), ("PQ", "2")]
        case "128k": ladder = [("PQ", "2")]
        default: ladder = [("HQ", "2"), ("PQ", "2")]
        }
        let attempts: [Attempt] = ladder.map { toneFlag, defaultType in
            {
                var query: [(String, String)] = [
                    ("copyrightId", copyrightID),
                    ("resourceType", defaultType),
                    ("netType", "01"),
                    ("toneFlag", toneFlag),
                ]
                if let contentID, !contentID.isEmpty {
                    query.append(("contentId", contentID))
                }
                let url = try makeURL(
                    "https://app.c.nf.migu.cn/MIGUM2.0/v2.0/content/listen-url", query)
                let data = try await fetchJSON(
                    url,
                    headers: [
                        "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 9_1 like Mac OS X) AppleWebKit/601.1.46",
                        "Referer": "http://music.migu.cn/",
                        "channel": "0146921",
                    ],
                    timeout: 3,
                    allowErrorStatus: true)
                let payload = dict(data["data"]) ?? [:]
                let address = text(payload["url"]) ?? text(payload["playUrl"])
                    ?? text(payload["listenUrl"]) ?? text(data["url"])
                if let address, let resolved = httpsURL(address) {
                    return resolved
                }
                let reason = text(dict(payload["dialogInfo"])?["text"])
                    ?? text(data["info"]) ?? "咪咕解析线路没有给出播放地址"
                throw miss(reason)
            }
        }
        if attempts.count == 1 { return try await attempts[0]() }
        return try await hedged(
            first: attempts[0],
            second: { try await raceFirst(Array(attempts.dropFirst())) },
            delayMS: 700)
    }

    // MARK: - Same-song search

    /// The same recording on another catalog: NetEase and KuWo are
    /// searched in parallel, the title must match exactly after
    /// normalising, the artist must agree, and the length must be
    /// within five seconds. No match is an honest miss — a different
    /// song is never substituted.
    private static func crossResolve(
        name: String, artist: String, durationMS: Int, token: String
    ) async throws -> URL {
        guard !name.isEmpty else { throw miss("没有找到同一首歌") }
        let keyword = artist.isEmpty ? name : "\(name) \(artist)"
        let wantTitle = normalizedTitle(name)
        let wantArtist = normalizedTitle(artist)

        let neteaseSearch: Attempt = {
            let url = try makeURL(
                "https://music.163.com/api/cloudsearch/pc",
                [("s", keyword), ("type", "1"), ("offset", "0"), ("limit", "10")])
            let data = try await fetchJSON(
                url,
                headers: [
                    "User-Agent": "Mozilla/5.0",
                    "Referer": "https://music.163.com/",
                ],
                timeout: 4)
            let songs = array(dict(data["result"])?["songs"]).compactMap { dict($0) }
            var candidates: [(id: Int, score: Int)] = []
            for song in songs {
                guard normalizedTitle(text(song["name"]) ?? "") == wantTitle else { continue }
                let artistList = array(song["ar"]).isEmpty
                    ? array(song["artists"]) : array(song["ar"])
                let artists = artistList
                    .compactMap { dict($0) }
                    .map { normalizedTitle(text($0["name"]) ?? "") }
                    .joined(separator: "/")
                if !wantArtist.isEmpty,
                   !artists.contains(wantArtist),
                   !wantArtist.contains(artists.split(separator: "/").first.map(String.init) ?? "") {
                    continue
                }
                let length = Int(number(song["dt"]) ?? number(song["duration"]) ?? 0)
                if durationMS > 0, length > 0, abs(length - durationMS) > 5000 { continue }
                guard let songID = number(song["id"]) else { continue }
                let score = durationMS > 0 && length > 0
                    ? abs(length - durationMS) : 999_999
                candidates.append((Int(songID), score))
            }
            guard !candidates.isEmpty else { throw miss("没有找到同一首歌") }
            candidates.sort { $0.score < $1.score }
            let lossless = token == "flac" || token == "flac24bit"
            let attempts: [Attempt] = candidates.prefix(5).map { candidate in
                {
                    let id = String(candidate.id)
                    if lossless {
                        return try await hedged(
                            first: { try await parserResolve(platform: "wy", id: id) },
                            second: { try await mirrorWy(id: id) },
                            delayMS: 700)
                    }
                    return try await hedged(
                        first: { try await mirrorWy(id: id) },
                        second: { try await parserResolve(platform: "wy", id: id) },
                        delayMS: 700)
                }
            }
            return try await raceFirst(attempts)
        }

        let kuwoSearch: Attempt = {
            let url = try makeURL(
                "https://search.kuwo.cn/r.s",
                [("all", keyword), ("ft", "music"), ("itemset", "web_2013"),
                 ("client", "kt"), ("pn", "0"), ("rn", "20"),
                 ("rformat", "json"), ("encoding", "utf8")])
            let body = try await fetchText(
                url, headers: ["User-Agent": "Mozilla/5.0"], timeout: 4)
            let pattern = "'SONGNAME':'([^']*)'[\\s\\S]*?'ARTIST':'([^']*)'"
                + "[\\s\\S]*?'DURATION':'([^']*)'[\\s\\S]*?'MUSICRID':'MUSIC_(\\d+)'"
            guard let regex = try? NSRegularExpression(pattern: pattern) else {
                throw miss("没有找到同一首歌")
            }
            var best: (rid: String, score: Int)?
            let range = NSRange(body.startIndex..., in: body)
            for match in regex.matches(in: body, range: range) {
                func group(_ index: Int) -> String {
                    guard let groupRange = Range(match.range(at: index), in: body)
                    else { return "" }
                    return String(body[groupRange])
                }
                let title = group(1).replacingOccurrences(of: "&nbsp;", with: " ")
                guard normalizedTitle(title) == wantTitle else { continue }
                if !wantArtist.isEmpty,
                   !normalizedTitle(group(2)).contains(wantArtist) { continue }
                let length = (Int(group(3)) ?? 0) * 1000
                if durationMS > 0, length > 0, abs(length - durationMS) > 5000 { continue }
                let score = durationMS > 0 && length > 0
                    ? abs(length - durationMS) : 999_999
                if best == nil || score < (best?.score ?? .max) {
                    best = (group(4), score)
                }
            }
            guard let best else { throw miss("没有找到同一首歌") }
            return try await kuwoResolve(rid: best.rid, token: token)
        }

        return try await raceFirst([neteaseSearch, kuwoSearch])
    }

    /// Title normalising for the strict match: traditional characters
    /// fold to simplified, case folds, and spacing/punctuation drops.
    private static func normalizedTitle(_ value: String) -> String {
        let folded = value.map { traditionalToSimplified[$0] ?? $0 }
        let lowered = String(folded).lowercased()
        let dropped = CharacterSet(charactersIn: " \t\n-—_·・,，。!！?？:：;；'\"“”‘’()（）[]【】")
        return lowered.unicodeScalars
            .filter { !dropped.contains($0) }
            .map { String($0) }
            .joined()
    }

    private static let traditionalToSimplified: [Character: Character] = [
        "倫": "伦", "傑": "杰", "華": "华", "國": "国", "愛": "爱", "夢": "梦",
        "風": "风", "雲": "云", "樂": "乐", "劉": "刘", "張": "张", "陳": "陈",
        "楊": "杨", "黃": "黄", "吳": "吴", "鄭": "郑", "謝": "谢", "韓": "韩",
        "馮": "冯", "於": "于", "蕭": "萧", "葉": "叶", "蘇": "苏", "盧": "卢",
        "蔣": "蒋", "賈": "贾", "魏": "魏", "薛": "薛", "閻": "阎", "餘": "余",
        "潘": "潘", "杜": "杜", "戴": "戴", "夏": "夏", "鍾": "钟", "汪": "汪",
        "田": "田", "任": "任", "姜": "姜", "範": "范", "方": "方", "石": "石",
        "姚": "姚", "譚": "谭", "廖": "廖", "鄒": "邹", "熊": "熊", "金": "金",
        "陸": "陆", "郝": "郝", "孔": "孔", "白": "白", "崔": "崔", "康": "康",
        "毛": "毛", "邱": "邱", "秦": "秦", "江": "江", "史": "史", "顧": "顾",
        "侯": "侯", "邵": "邵", "孟": "孟", "龍": "龙", "萬": "万", "段": "段",
        "雷": "雷", "錢": "钱", "湯": "汤", "尹": "尹", "黎": "黎", "易": "易",
        "常": "常", "武": "武", "莫": "莫", "賀": "贺", "賴": "赖", "龔": "龚",
        "文": "文", "周": "周", "歌": "歌",
    ]

    // MARK: - Settings page: line check and update

    /// The fixed test song each line resolves for the settings-page
    /// check. The check runs on this device, over its own connection,
    /// and reports only reachability and elapsed time.
    private struct ProbeSong {
        let id: String
        var numericID: String? = nil
        let token: String
        let contentID: String?
        let name: String
        let artist: String
        let durationMS: Int
    }

    private static func probeSong(for line: NativeLine) -> ProbeSong {
        switch line {
        case .wy:
            return ProbeSong(id: "186016", token: "flac", contentID: nil,
                             name: "", artist: "", durationMS: 0)
        case .tx:
            return ProbeSong(id: "0039MnYb0qxYhV", numericID: "97773", token: "320k", contentID: nil,
                             name: "", artist: "", durationMS: 0)
        case .kg:
            return ProbeSong(id: "347BDED53FF74C06DCB59BD2838E3E86", token: "flac",
                             contentID: nil, name: "", artist: "", durationMS: 0)
        case .kw:
            return ProbeSong(id: "51685512", token: "320k", contentID: nil,
                             name: "", artist: "", durationMS: 0)
        case .qs:
            return ProbeSong(id: "7094659018370746382", token: "320k", contentID: nil,
                             name: "城市傍晚", artist: "毛不易", durationMS: 251_456)
        case .bd:
            return ProbeSong(id: "228908", token: "flac", contentID: nil,
                             name: "", artist: "", durationMS: 0)
        case .mg:
            return ProbeSong(id: "6005751NC91", token: "128k",
                             contentID: "600910000008283062",
                             name: "城市傍晚", artist: "毛不易", durationMS: 251_456)
        }
    }

    static func probe(line: NativeLine) async -> NativeLineProbeResult {
        let song = probeSong(for: line)
        let start = ContinuousClock.now
        func elapsedMS() -> Int {
            let duration = ContinuousClock.now - start
            return Int(duration.components.seconds * 1000
                + duration.components.attoseconds / 1_000_000_000_000_000)
        }
        do {
            _ = try await resolveURL(
                line: line, id: song.id, token: song.token,
                mediaMid: nil, numericID: song.numericID, contentID: song.contentID,
                name: song.name, artist: song.artist,
                durationMS: song.durationMS)
            return NativeLineProbeResult(
                line: line, isReachable: true, milliseconds: elapsedMS())
        } catch {
            return NativeLineProbeResult(
                line: line, isReachable: false, milliseconds: elapsedMS(),
                errorMessage: error.localizedDescription)
        }
    }

    private static let updateEndpoint = "https://hao-music-source.hao030610.workers.dev/health"
    private static let lastUpdateKey = "nativeSource.lastUpdatedAt"
    private static let lastLinesKey = "nativeSource.lines"

    static var lastConfigurationUpdate: Date? {
        let stamp = UserDefaults.standard.double(forKey: lastUpdateKey)
        return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    /// Fetches the line configuration the update service publishes and
    /// records when it was checked. A failure throws with the reason;
    /// nothing is recorded as updated unless the service answered.
    static func refreshConfiguration() async throws -> NativeSourceUpdate {
        let url = try makeURL(updateEndpoint)
        let data = try await fetchJSON(url, timeout: 8)
        guard number(data["code"]) == 200,
              (data["ok"] as? Bool) == true
        else { throw miss("更新服务没有返回可用配置") }
        let lines = array(data["sources"]).compactMap { text($0) }
        guard !lines.isEmpty else { throw miss("更新服务没有返回线路配置") }
        let now = Date()
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: lastUpdateKey)
        UserDefaults.standard.set(lines, forKey: lastLinesKey)
        return NativeSourceUpdate(lines: lines, updatedAt: now)
    }

    // MARK: - HTTP and JSON helpers

    private static func makeURL(
        _ base: String, _ query: [(String, String)] = []
    ) throws -> URL {
        var components = URLComponents(string: base)
        if !query.isEmpty {
            components?.queryItems = query.map {
                URLQueryItem(name: $0.0, value: $0.1)
            }
        }
        guard let url = components?.url else { throw miss("解析地址组装失败") }
        return url
    }

    private static func httpsURL(_ address: String) -> URL? {
        var value = address
        if value.lowercased().hasPrefix("http://") {
            value = "https://" + value.dropFirst("http://".count)
        }
        guard value.lowercased().hasPrefix("https://") else { return nil }
        return URL(string: value)
    }

    private static func fetchData(
        _ url: URL, method: String = "GET",
        headers: [String: String] = [:], body: Data? = nil,
        timeout: TimeInterval = 4.5, allowErrorStatus: Bool = false
    ) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if !allowErrorStatus,
           let http = response as? HTTPURLResponse,
           !(200...299).contains(http.statusCode) {
            throw miss("上游返回 HTTP \(http.statusCode)")
        }
        return data
    }

    private static func fetchJSON(
        _ url: URL, method: String = "GET",
        headers: [String: String] = [:], body: Data? = nil,
        timeout: TimeInterval = 4.5, allowErrorStatus: Bool = false
    ) async throws -> [String: Any] {
        let data = try await fetchData(
            url, method: method, headers: headers, body: body,
            timeout: timeout, allowErrorStatus: allowErrorStatus)
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any]
        else { throw miss("上游返回了无法识别的数据") }
        return dict
    }

    private static func fetchText(
        _ url: URL, headers: [String: String] = [:],
        timeout: TimeInterval = 4.5
    ) async throws -> String {
        let data = try await fetchData(url, headers: headers, timeout: timeout)
        guard let text = String(data: data, encoding: .utf8) else {
            throw miss("上游返回了无法识别的数据")
        }
        return text
    }

    private static func dict(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    private static func array(_ value: Any?) -> [Any] {
        value as? [Any] ?? []
    }

    private static func text(_ value: Any?) -> String? {
        if let string = value as? String {
            return string.isEmpty ? nil : string
        }
        if let number = value as? NSNumber {
            return number.stringValue
        }
        return nil
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }
}

/// Fifteen minutes of resolved addresses, persisted across
/// launches: a repeat play skips the lines entirely, and an
/// address never outlives the window it was issued for.
private actor NativeSourceCache {
    static let shared = NativeSourceCache()
    private static let lifetime: TimeInterval = 15 * 60
    private static let defaultsKey = "nativeSourceCache.v1"

    private struct Stored: Codable {
        let url: String
        let quality: String?
        let expiry: Date
    }

    private var entries: [String: (source: ResolvedAudioSource, expiry: Date)] = [:]
    private var loaded = false

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
              let stored = try? JSONDecoder().decode([String: Stored].self, from: data)
        else { return }
        let now = Date()
        for (key, value) in stored where value.expiry > now {
            guard let url = URL(string: value.url) else { continue }
            entries[key] = (ResolvedAudioSource(
                id: .native, displayName: AudioSourceID.native.displayName,
                url: url,
                servedQuality: value.quality.flatMap(AudioQuality.init(rawValue:))),
                value.expiry)
        }
    }

    private func persist() {
        let stored = entries.mapValues {
            Stored(url: $0.source.url.absoluteString,
                   quality: $0.source.servedQuality?.rawValue, expiry: $0.expiry)
        }
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    func value(for key: String) -> ResolvedAudioSource? {
        loadIfNeeded()
        guard let entry = entries[key] else { return nil }
        if entry.expiry > Date() { return entry.source }
        entries[key] = nil
        persist()
        return nil
    }

    func store(_ source: ResolvedAudioSource, for key: String) {
        loadIfNeeded()
        let now = Date()
        if entries.count > 200 {
            entries = entries.filter { $0.value.expiry > now }
        }
        entries[key] = (source, now.addingTimeInterval(Self.lifetime))
        persist()
    }
}

/// Per-line latency memory: hedge delays adapt to how slow each
/// line has actually been, persisted across launches.
enum NativeLineStats {
    private static let key = "nativeLineStats.v1"

    static func record(line: NativeLine, milliseconds: Double) {
        var stats = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        let old = stats[line.rawValue]
        stats[line.rawValue] = old.map { $0 * 0.7 + milliseconds * 0.3 } ?? milliseconds
        UserDefaults.standard.set(stats, forKey: key)
    }

    static func hedgeDelay(line: NativeLine, base: Int) -> Int {
        let stats = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        guard let ewma = stats[line.rawValue] else { return base }
        return min(1500, max(300, Int(ewma * 0.6)))
    }
}
