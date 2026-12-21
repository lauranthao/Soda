import CryptoKit
import Foundation

/// The seven built-in lines, by the platform each one resolves for.
/// KuWo and Migu have no platform of their own in the app: their lines
/// serve the settings-page check and the same-song fallback search.
enum NativeLine: String, CaseIterable, Identifiable, Sendable {
    case wy, tx, kg, kw, qs, bd, mg

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .wy: return "线路一"
        case .tx: return "线路二"
        case .kg: return "线路三"
        case .kw: return "线路四"
        case .qs: return "线路五"
        case .bd: return "线路六"
        case .mg: return "线路七"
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
    /// Short reason safe to show: raw errors can carry request
    /// addresses, so anything long or address-like is summarised.
    var displayReason: String {
        guard let errorMessage, !errorMessage.isEmpty else { return "没有给出播放地址" }
        if errorMessage.count > 40 || errorMessage.contains("://") {
            return "请求失败，稍后再检测"
        }
        return errorMessage
    }
}

/// What an update check learned: the lines the service reports and
/// when the check ran.
struct NativeSourceUpdate: Sendable {
    let lines: [String]
    let updatedAt: Date
    let config: NativeSourceConfig
}

/// Published line configuration is accepted only with a valid
/// Ed25519 signature over the exact payload bytes. The public key
/// is built in; the private key stays with the publisher and
/// never ships in the app or the repository. Mirrors are only a
/// transport for the same signed bytes: changing any payload
/// byte, or serving an unsigned configuration, is rejected and
/// the last verified configuration keeps working.
enum LineConfigSignature {
    /// Raw 32-byte Ed25519 public key, base64.
    static let publicKeyBase64 = "HaAQ7dHzJKUsgzlTBJqmHTg4XxCO46kIp1P+mNqO0z0="
    static let keyID = "7d275c27eef01428"

    static func verify(payload: Data, signatureBase64: String) -> Bool {
        guard let keyData = Data(base64Encoded: publicKeyBase64),
              let key = try? Curve25519.Signing.PublicKey(
                  rawRepresentation: keyData),
              let signature = Data(base64Encoded: signatureBase64),
              signature.count == 64,
              !payload.isEmpty, payload.count <= 512 * 1024
        else { return false }
        return key.isValidSignature(signature, for: payload)
    }

    /// The signed inner document, or nil when the envelope is
    /// unsigned, signed by another key, or tampered with. The
    /// legacy unsigned fields beside the payload are never
    /// trusted by current builds.
    static func verifiedDocument(
        from envelope: [String: Any]
    ) -> [String: Any]? {
        guard (envelope["alg"] as? String) == "Ed25519",
              (envelope["keyID"] as? String) == keyID,
              let payloadBase64 = envelope["payload"] as? String,
              let signature = envelope["signature"] as? String,
              let payload = Data(base64Encoded: payloadBase64),
              verify(payload: payload, signatureBase64: signature),
              let object = try? JSONSerialization.jsonObject(with: payload),
              let document = object as? [String: Any]
        else { return nil }
        return document
    }
}

/// Tuning the update service publishes, so lines can be repaired
/// from the published configuration without a new package:
/// endpoint addresses, extra query parameters, request headers,
/// quality tiers, attempt order, on/off switches, timeouts, host
/// lists, probe songs and artist aliases all live here. Every
/// field is validated on arrival; a missing or malformed field
/// keeps the stored value, and the built-in defaults below match
/// the published configuration, so a fresh install works before
/// the first update check.
struct NativeSourceConfig: Codable, Sendable {
    var version: Int = 10
    var matchTier1Seconds: Int = 5
    var matchTier2Seconds: Int = 8
    var artistMode: String = "exact"
    var hedgeFastMS: Int = 350
    var hedgeNormalMS: Int = 700
    var wyLosslessHedgeMS: Int = 600
    var wyMirrorHedgeMS: Int = 450
    var crossHedgeMS: Int = 400
    var tierHoldMS: Int = 800
    var preresolveLeadSeconds: Int = 90
    var cacheMinutes: Int = 30
    /// Endpoint base addresses by key. Values may carry {host},
    /// {id} or {mid} placeholders filled in at request time.
    var endpoints: [String: String] = [
        "mirror": "https://music-api.gdstudio.xyz/api.php",
        "parserWy": "https://{host}/music/wy.php",
        "parserKg": "https://{host}/music/kg_song_kw.php",
        "parserKw": "https://{host}/music/kw.php",
        "qqPublic": "https://api.vkeys.cn/music/tencent/song/link",
        "qqDetail": "https://c.y.qq.com/v8/fcg-bin/fcg_play_single_song.fcg",
        "musicu": "https://u.y.qq.com/cgi-bin/musicu.fcg",
        "qishui": "https://beta-luna.douyin.com/luna/h5/seo_track",
        "migu": "https://app.c.nf.migu.cn/MIGUM2.0/v2.0/content/listen-url",
        "wySearch": "https://music.163.com/api/cloudsearch/pc",
        "kwSearch": "https://search.kuwo.cn/r.s",
        "biliSearch": "https://api.bilibili.com/x/web-interface/search/type",
        "biliPage": "https://api.bilibili.com/x/player/pagelist",
        "biliPlay": "https://api.bilibili.com/x/player/playurl",
        "hot": "https://music.163.com/api/search/hot",
        "qqLegacy": "https://c.y.qq.com/soso/fcgi-bin/search_for_qq_cp",
        "kgSearch": "https://songsearch.kugou.com/song_search_v2",
        "wyPlaylist": "https://music.163.com/api/v6/playlist/detail",
        "wySongDetail": "https://music.163.com/api/song/detail",
        "kgPlaylist": "https://www.kugou.com/yy/special/single/{id}.html",
        "kwPlaylist": "https://wapi.kuwo.cn/api/www/playlist/playListInfo",
        "qsPlaylist": "https://www.douyin.com/qishui/playlist/{id}",
        "relay": "https://hao-music-source.hao030610.workers.dev/playlist",
        "spotifyEmbed": "https://open.spotify.com/embed/playlist/{id}",
        "youtubeFeed": "https://www.youtube.com/feeds/videos.xml",
        "wyLyricV1": "https://music.163.com/api/song/lyric/v1",
        "wyLyric": "https://music.163.com/api/song/lyric",
        "txLyric": "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg",
        "wyArtistSongs": "https://music.163.com/api/v1/artist/songs",
        "wyArtist": "https://music.163.com/api/artist/{id}",
        "wyAlbum": "https://music.163.com/api/album/{id}",
        "wyComments": "https://music.163.com/api/v1/resource/comments/R_SO_4_{id}",
        "wySimilar": "https://music.163.com/api/discovery/simiSong",
        "qqCover": "https://y.gtimg.cn/music/photo_new/T002R500x500M000{mid}.jpg",
    ]
    /// Extra query parameters per endpoint key, merged over the
    /// parameters the code builds (same name wins from here).
    var query: [String: [String: String]] = [:]
    /// Request headers per key, merged over the built-in headers.
    var headers: [String: [String: String]] = [
        "wy": ["Referer": "https://music.163.com/"],
        "tx": ["Referer": "https://y.qq.com/"],
        "txLegacy": ["Referer": "https://y.qq.com/portal/player.html"],
        "kw": ["Referer": "https://www.kuwo.cn/"],
        "mg": ["Referer": "https://music.migu.cn/", "channel": "0146921"],
        "bili": ["Referer": "https://www.bilibili.com/"],
    ]
    /// Quality tier names per line group, keyed by the app token.
    var tiers: [String: [String: String]] = [
        "parser": ["master": "jymaster", "default": "lossless"],
        "mirror": ["master": "999", "flac24bit": "999", "flac": "999", "320k": "320", "128k": "128", "default": "320"],
        "qqPublic": ["128k": "6", "320k": "8", "flac": "10", "flac24bit": "14", "master": "14"],
        "qqVkey": ["128k": "M500", "320k": "M800", "flac": "F000", "flac24bit": "RS01", "master": "RS01"],
        "kuwo": ["128k": "standard", "320k": "hq", "flac": "lossless", "flac24bit": "lossless", "master": "lossless"],
        "migu": ["128k": "PQ:2", "320k": "HQ:2,PQ:2", "flac": "SQ:E,HQ:2,PQ:2", "flac24bit": "SQ:E,HQ:2,PQ:2", "master": "SQ:E,HQ:2,PQ:2"],
        "qishui": ["128k": "low", "default": "high"],
    ]
    /// Ordered lists: host pools, attempt order, tier ladders.
    var lists: [String: [String]] = [
        "parserHosts": ["music.haitangw.cc", "musicapi.haitangw.net"],
        "qqCDN": ["https://isure.stream.qqmusic.qq.com/", "https://dl.stream.qqmusic.qq.com/", "https://ws.stream.qqmusic.qq.com/", "https://streamoc.music.tc.qq.com/"],
        "configMirrors": ["https://gh-proxy.com/https://raw.githubusercontent.com/lauranthao/Soda/main/docs/line-config.json", "https://cdn.jsdelivr.net/gh/lauranthao/Soda@main/docs/line-config.json", "https://fastly.jsdelivr.net/gh/lauranthao/Soda@main/docs/line-config.json", "https://ghfast.top/https://raw.githubusercontent.com/lauranthao/Soda/main/docs/line-config.json", "https://lauranthao.github.io/Soda/line-config.json", "https://raw.githubusercontent.com/lauranthao/Soda/main/docs/line-config.json"],
        "crossOrder": ["wy", "tx", "kg", "kw"],
        "importedOrder": ["wy", "tx", "kg", "kw"],
        "searchOrder": ["tx", "wy", "kg"],
        "qqOrder": ["public", "vkey"],
        "wyLosslessOrder": ["parser", "mirror"],
        "wyNormalOrder": ["mirror", "parser"],
        "qqPublicLadder": ["14", "10", "8", "6"],
        "qqVkeyLadder": ["F000", "M800", "M500", "C400"],
        "shortLinks": ["163cn.tv", "c6.y.qq.com", "t.cn", "url.cn", "spotify.link", "v.douyin.com"],
    ]
    /// On/off switches per line and per fallback route.
    var enabled: [String: Bool] = [
        "wy": true, "tx": true, "kg": true, "kw": true,
        "qs": true, "bd": true, "mg": true,
        "cross": true, "imported": true, "bili": true,
        "public": true, "vkey": true, "mirror": true, "parser": true,
        "searchWy": true, "searchTx": true, "searchKg": true,
        "legacySearch": true, "hot": true,
        "lyricsWy": true, "lyricsTx": true, "relay": true,
    ]
    /// Per-endpoint request timeouts, milliseconds.
    var timeouts: [String: Int] = [
        "mirror": 8000, "parser": 6000, "qqPublic": 5000,
        "qqDetail": 3000, "musicu": 3000, "qishui": 4500,
        "migu": 3000, "wySearch": 4000, "kwSearch": 4000,
        "bili": 6000, "hot": 5000, "search": 5000,
        "qqLite": 6000, "playlist": 8000, "lyric": 8000,
        "relay": 15000, "config": 6000,
    ]
    /// Numeric tuning that used to be compiled in.
    var numbers: [String: Int] = [
        "retryDelayMS": 300, "probeRetryDelayMS": 400,
        "parserMinBitrate": 96000, "masterMinBitrate": 400000,
        "previewKbps": 48, "searchPageSize": 30,
        "searchCacheSeconds": 300, "artistCacheSeconds": 1800,
        "crossCandidateLimit": 5, "importedCandidateLimit": 4,
        "biliMinScore": 85,
    ]
    /// Fixed test song per line for the settings-page check.
    var probe: [String: [String: String]] = [
        "wy": ["id": "5257138", "token": "flac"],
        "tx": ["id": "0039MnYb0qxYhV", "numericID": "97773", "token": "320k"],
        "kg": ["id": "347BDED53FF74C06DCB59BD2838E3E86", "token": "flac"],
        "kw": ["id": "51685512", "token": "320k"],
        "qs": ["id": "7094659018370746382", "token": "320k", "name": "城市傍晚", "artist": "毛不易", "durationMS": "251456"],
        "bd": ["id": "228908", "token": "flac"],
        "mg": ["id": "6005751NC91", "contentID": "600910000008283062", "token": "128k", "name": "城市傍晚", "artist": "毛不易", "durationMS": "251456"],
    ]
    /// Extra artist aliases merged over the built-in table.
    var aliases: [String: String] = [:]

    static let defaults = NativeSourceConfig()
    private static let key = "nativeSource.config.v1"

    static var current: NativeSourceConfig {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode(NativeSourceConfig.self, from: data)
        else { return .defaults }
        // A stored older configuration keeps its values, but the
        // built-in defaults fill any route it predates.
        return decoded.mergedOverDefaults.clamped
    }

    /// Stored values win; routes added since the stored version
    /// fall back to the built-in defaults instead of vanishing.
    var mergedOverDefaults: NativeSourceConfig {
        var copy = self
        let base = NativeSourceConfig.defaults
        for (key, value) in base.endpoints where copy.endpoints[key] == nil { copy.endpoints[key] = value }
        for (key, value) in base.headers where copy.headers[key] == nil { copy.headers[key] = value }
        for (key, value) in base.tiers where copy.tiers[key] == nil { copy.tiers[key] = value }
        for (key, value) in base.lists where copy.lists[key] == nil { copy.lists[key] = value }
        for (key, value) in base.enabled where copy.enabled[key] == nil { copy.enabled[key] = value }
        for (key, value) in base.timeouts where copy.timeouts[key] == nil { copy.timeouts[key] = value }
        for (key, value) in base.numbers where copy.numbers[key] == nil { copy.numbers[key] = value }
        for (key, value) in base.probe where copy.probe[key] == nil { copy.probe[key] = value }
        return copy
    }

    /// Hosts a published configuration may point requests at.
    /// Exact hosts for third-party routes, suffixes for the
    /// services whose subdomains rotate. Anything else falls
    /// back to the built-in address, so a replaced mirror or a
    /// tampered configuration cannot redirect search terms or
    /// track identifiers to an unlisted host. A genuinely new
    /// third-party host needs an app update to register here;
    /// signature verification decides who may publish, this
    /// list still bounds where requests may go.
    static let allowedHostSuffixes: [String] = [
        "music.163.com", "y.qq.com", "u.y.qq.com", "y.gtimg.cn",
        "qq.com", "kugou.com", "kuwo.cn", "douyin.com",
        "migu.cn", "bilibili.com", "spotify.com", "youtube.com",
        "music-api.gdstudio.xyz", "api.vkeys.cn",
        "haitangw.cc", "haitangw.net",
        "hao-music-source.hao030610.workers.dev",
    ]
    static let allowedMirrorHosts: Set<String> = [
        "gh-proxy.com", "cdn.jsdelivr.net", "fastly.jsdelivr.net",
        "ghfast.top", "lauranthao.github.io",
        "raw.githubusercontent.com",
    ]

    static func isAllowedHost(_ host: String) -> Bool {
        let lowered = host.lowercased()
        guard !lowered.isEmpty, lowered.count <= 253,
              !lowered.contains(".."),
              lowered.range(of: "^[a-z0-9.-]+$", options: .regularExpression) != nil,
              lowered.contains(".")
        else { return false }
        // Bare addresses and local names are never line hosts.
        if lowered == "localhost" || lowered.hasSuffix(".local") { return false }
        let parts = lowered.split(separator: ".")
        if parts.count == 4, parts.allSatisfy({ Int($0) != nil }) { return false }
        return allowedHostSuffixes.contains {
            lowered == $0 || lowered.hasSuffix("." + $0)
        }
    }

    /// An endpoint is followed only when it is https, carries no
    /// embedded credentials, uses the default port, and its host
    /// is on the allowlist. The {host} placeholder is filled from
    /// the parser host list, which is allowlist-checked itself.
    static func isAllowedEndpoint(_ value: String) -> Bool {
        guard value.hasPrefix("https://"), value.count <= 500 else { return false }
        let probe = value
            .replacingOccurrences(of: "{host}", with: "music.haitangw.cc")
            .replacingOccurrences(of: "{id}", with: "1")
            .replacingOccurrences(of: "{mid}", with: "1")
        guard let components = URLComponents(string: probe),
              components.scheme == "https",
              components.user == nil, components.password == nil,
              components.port == nil || components.port == 443,
              let host = components.host
        else { return false }
        return isAllowedHost(host)
    }

    var clamped: NativeSourceConfig {
        var copy = self
        copy.version = max(0, version)
        copy.matchTier1Seconds = min(30, max(0, matchTier1Seconds))
        copy.matchTier2Seconds = min(60, max(copy.matchTier1Seconds, matchTier2Seconds))
        if artistMode != "any", artistMode != "exact" { copy.artistMode = "exact" }
        copy.hedgeFastMS = min(5000, max(0, hedgeFastMS))
        copy.hedgeNormalMS = min(5000, max(0, hedgeNormalMS))
        copy.wyLosslessHedgeMS = min(8000, max(0, wyLosslessHedgeMS))
        copy.wyMirrorHedgeMS = min(5000, max(0, wyMirrorHedgeMS))
        copy.crossHedgeMS = min(5000, max(0, crossHedgeMS))
        copy.tierHoldMS = min(5000, max(0, tierHoldMS))
        copy.preresolveLeadSeconds = min(120, max(5, preresolveLeadSeconds))
        copy.cacheMinutes = min(60, max(1, cacheMinutes))
        // Only allowlisted https endpoints are ever followed;
        // anything else falls back to the built-in address.
        for (key, value) in copy.endpoints {
            if key.count > 40 || !Self.isAllowedEndpoint(value) {
                if let fallback = NativeSourceConfig.defaults.endpoints[key] {
                    copy.endpoints[key] = fallback
                } else {
                    copy.endpoints[key] = nil
                }
            }
        }
        // Credential-bearing fields never arrive by configuration.
        let bannedFields: Set<String> = ["authorization", "cookie", "proxy-authorization"]
        copy.query = query.filter { $0.key.count <= 40 }
            .mapValues { $0.filter {
                $0.key.count <= 60 && $0.value.count <= 300
                    && !bannedFields.contains($0.key.lowercased())
                    && !$0.value.contains("\r") && !$0.value.contains("\n")
            } }
        copy.headers = headers.filter { $0.key.count <= 40 }
            .mapValues { $0.filter {
                $0.key.count <= 60 && $0.value.count <= 500
                    && !bannedFields.contains($0.key.lowercased())
                    && !$0.value.contains("\r") && !$0.value.contains("\n")
            } }
        copy.tiers = tiers.mapValues {
            $0.filter { $0.value.count <= 60 }
        }
        copy.lists = lists.mapValues {
            Array($0.filter { !$0.isEmpty && $0.count <= 500 }.prefix(24))
        }
        // Host-bearing lists get the same allowlist treatment;
        // an emptied list falls back to the built-in one through
        // list(_:_:) at the call site.
        if let hosts = copy.lists["parserHosts"] {
            copy.lists["parserHosts"] = hosts.filter { Self.isAllowedHost($0) }
        }
        if let mirrors = copy.lists["configMirrors"] {
            copy.lists["configMirrors"] = mirrors.filter { value in
                guard value.hasPrefix("https://"),
                      let host = URLComponents(string: value)?.host
                else { return false }
                return Self.allowedMirrorHosts.contains(host.lowercased())
            }
        }
        if let cdn = copy.lists["qqCDN"] {
            copy.lists["qqCDN"] = cdn.filter { Self.isAllowedEndpoint($0) }
        }
        copy.probe = probe.filter { $0.key.count <= 40 }
            .mapValues { $0.filter { $0.key.count <= 40 && $0.value.count <= 200 } }
        copy.timeouts = timeouts.mapValues { min(60_000, max(500, $0)) }
        copy.numbers = numbers.mapValues { min(10_000_000, max(0, $0)) }
        copy.aliases = aliases.filter { $0.key.count <= 80 && $0.value.count <= 80 }
        return copy
    }

    func save() {
        // Version only moves forward: a stale mirror answering
        // late can never roll the stored configuration back.
        guard version >= NativeSourceConfig.current.version else { return }
        if let data = try? JSONEncoder().encode(clamped) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    /// Drop the stored configuration and return to the built-in
    /// defaults; the settings page offers this when an update
    /// left the lines worse than they were.
    @discardableResult
    static func resetToDefaults() -> NativeSourceConfig {
        UserDefaults.standard.removeObject(forKey: key)
        return .defaults
    }

    // MARK: - Accessors used by every line

    func endpoint(_ key: String, _ fallback: String) -> String {
        endpoints[key] ?? fallback
    }

    /// Extra published query parameters for an endpoint key.
    func extraQuery(_ key: String) -> [(String, String)] {
        (query[key] ?? [:]).sorted { $0.key < $1.key }
            .map { ($0.key, $0.value) }
    }

    /// Built-in headers with the published ones merged over them.
    func mergedHeaders(_ key: String, _ base: [String: String] = [:]) -> [String: String] {
        var out = base
        for (field, value) in headers[key] ?? [:] { out[field] = value }
        return out
    }

    func timeout(_ key: String, _ fallback: TimeInterval) -> TimeInterval {
        timeouts[key].map { TimeInterval($0) / 1000 } ?? fallback
    }

    func isEnabled(_ key: String) -> Bool {
        enabled[key] ?? true
    }

    func tier(_ group: String, _ token: String, _ fallback: String) -> String {
        tiers[group]?[token] ?? tiers[group]?["default"] ?? fallback
    }

    func list(_ key: String, _ fallback: [String]) -> [String] {
        let value = lists[key] ?? []
        return value.isEmpty ? fallback : value
    }

    func number(_ key: String, _ fallback: Int) -> Int {
        numbers[key] ?? fallback
    }

    private enum CodingKeys: String, CodingKey {
        case version, matchTier1Seconds, matchTier2Seconds, artistMode
        case hedgeFastMS, hedgeNormalMS, wyLosslessHedgeMS
        case wyMirrorHedgeMS, crossHedgeMS, tierHoldMS
        case preresolveLeadSeconds, cacheMinutes
        case endpoints, query, headers, tiers, lists, enabled
        case timeouts, numbers, probe, aliases
    }

    init() {}

    /// Every field optional on the wire: a partial published
    /// configuration, or one stored by an older build, decodes
    /// with defaults instead of failing whole.
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        let base = NativeSourceConfig()
        version = try box.decodeIfPresent(Int.self, forKey: .version) ?? base.version
        matchTier1Seconds = try box.decodeIfPresent(Int.self, forKey: .matchTier1Seconds) ?? base.matchTier1Seconds
        matchTier2Seconds = try box.decodeIfPresent(Int.self, forKey: .matchTier2Seconds) ?? base.matchTier2Seconds
        artistMode = try box.decodeIfPresent(String.self, forKey: .artistMode) ?? base.artistMode
        hedgeFastMS = try box.decodeIfPresent(Int.self, forKey: .hedgeFastMS) ?? base.hedgeFastMS
        hedgeNormalMS = try box.decodeIfPresent(Int.self, forKey: .hedgeNormalMS) ?? base.hedgeNormalMS
        wyLosslessHedgeMS = try box.decodeIfPresent(Int.self, forKey: .wyLosslessHedgeMS) ?? base.wyLosslessHedgeMS
        wyMirrorHedgeMS = try box.decodeIfPresent(Int.self, forKey: .wyMirrorHedgeMS) ?? base.wyMirrorHedgeMS
        crossHedgeMS = try box.decodeIfPresent(Int.self, forKey: .crossHedgeMS) ?? base.crossHedgeMS
        tierHoldMS = try box.decodeIfPresent(Int.self, forKey: .tierHoldMS) ?? base.tierHoldMS
        preresolveLeadSeconds = try box.decodeIfPresent(Int.self, forKey: .preresolveLeadSeconds) ?? base.preresolveLeadSeconds
        cacheMinutes = try box.decodeIfPresent(Int.self, forKey: .cacheMinutes) ?? base.cacheMinutes
        endpoints = try box.decodeIfPresent([String: String].self, forKey: .endpoints) ?? base.endpoints
        query = try box.decodeIfPresent([String: [String: String]].self, forKey: .query) ?? base.query
        headers = try box.decodeIfPresent([String: [String: String]].self, forKey: .headers) ?? base.headers
        tiers = try box.decodeIfPresent([String: [String: String]].self, forKey: .tiers) ?? base.tiers
        lists = try box.decodeIfPresent([String: [String]].self, forKey: .lists) ?? base.lists
        enabled = try box.decodeIfPresent([String: Bool].self, forKey: .enabled) ?? base.enabled
        timeouts = try box.decodeIfPresent([String: Int].self, forKey: .timeouts) ?? base.timeouts
        numbers = try box.decodeIfPresent([String: Int].self, forKey: .numbers) ?? base.numbers
        probe = try box.decodeIfPresent([String: [String: String]].self, forKey: .probe) ?? base.probe
        aliases = try box.decodeIfPresent([String: String].self, forKey: .aliases) ?? base.aliases
    }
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
struct NativeSourceProvider {

    private typealias Attempt = @Sendable () async throws -> URL

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func miss(_ message: String) -> Failure {
        Failure(message: message)
    }

    // MARK: - Provider entry

    func resolve(song: Song, token: String = "flac24bit", fresh: Bool = false) async throws -> URL {
        if song.hasLocalFile, let local = song.localFileURL {
            return local
        }
        let target = Self.target(for: song)
        let cacheKey = [target.line?.rawValue ?? "cross", target.id ?? "", token, song.name, song.artist, String(song.durationMS / 1000)].joined(separator: "|")
        // Recovery after a mid-song drop must not reuse the same
        // address that just died (expired token / dead CDN node):
        // fresh skips the cache read and overwrites the entry.
        if !fresh, let cached = await NativeSourceCache.shared.value(for: cacheKey) { return cached }
        // resolveURL already races / falls back to the same-song
        // search internally; repeating it here doubled the wait on
        // failure and kept searching after the listener skipped.
        let url = try await Self.resolveURL(line: target.line, id: target.id, token: token, mediaMid: target.mediaMid, numericID: target.numericID, contentID: nil, name: song.name, artist: song.artist, durationMS: song.durationMS, imported: song.platform == .spotify || song.platform == .youtube)
        await NativeSourceCache.shared.store(url, for: cacheKey)
        return url
    }

    /// Same-song search only, skipping the track's own line.
    func resolveCross(song: Song, token: String) async throws -> URL {
        try await Self.crossResolve(name: song.name, artist: song.artist,
                                    durationMS: song.durationMS, token: token,
                                    imported: song.platform == .spotify || song.platform == .youtube)
    }

    /// Which line serves this track, and the handle it is asked with.
    /// No line means the same-song search is the only route.
    private struct Target {
        let line: NativeLine?
        let id: String?
        let mediaMid: String?
        let numericID: String?
    }

    private static func target(for song: Song) -> Target {
        switch song.platform {
        case .qq: return Target(line: .tx, id: song.handle, mediaMid: song.mediaMid, numericID: song.numericID)
        case .kugou: return Target(line: .kg, id: song.handle.uppercased(), mediaMid: nil, numericID: nil)
        case .qishui: return Target(line: .qs, id: song.handle, mediaMid: nil, numericID: nil)
        case .bodian: return Target(line: .bd, id: song.handle, mediaMid: nil, numericID: nil)
        case .kuwo: return Target(line: .kw, id: song.handle, mediaMid: nil, numericID: nil)
        case .migu: return Target(line: .mg, id: song.handle, mediaMid: nil, numericID: nil)
        case .spotify, .youtube: return Target(line: nil, id: nil, mediaMid: nil, numericID: nil)
        case .netease: return Target(line: .wy, id: song.handle, mediaMid: nil, numericID: nil)
        case .local: return Target(line: nil, id: nil, mediaMid: nil, numericID: nil)
        }
    }

    // MARK: - Line dispatch

    private static func resolveURL(
        line: NativeLine?, id: String?, token: String,
        mediaMid: String?, numericID: String?, contentID: String?,
        name: String, artist: String, durationMS: Int, imported: Bool = false
    ) async throws -> URL {
        let config = NativeSourceConfig.current
        guard let line, let id, !id.isEmpty, config.isEnabled(line.rawValue) else {
            guard config.isEnabled("cross") else { throw miss("解析线路暂时停用") }
            return try await crossResolve(
                name: name, artist: artist, durationMS: durationMS, token: token,
                imported: imported)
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
        if !name.isEmpty, line != .wy, config.isEnabled("cross") {
            // True race: native line and same-song lines start
            // together, first playable address wins, rest cancel.
            return try await raceFirst([
                native,
                { try await crossResolve(
                    name: name, artist: artist, durationMS: durationMS, token: token) },
            ])
        }
        do {
            return try await native()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if !name.isEmpty, config.isEnabled("cross") {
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
            let config = NativeSourceConfig.current
            let lossless = token == "flac" || token == "flac24bit" || token == "master"
            let parserLevel = config.tier("parser", token, "lossless")
            let parserAttempt: Attempt = {
                try await parserResolve(platform: "wy", id: id, level: parserLevel)
            }
            let mirrorAttempt: Attempt = {
                try await mirrorWy(id: id, token: token, durationMS: durationMS)
            }
            func attempt(_ name: String) -> Attempt {
                name == "mirror" ? mirrorAttempt : parserAttempt
            }
            if token == "master" {
                // Master first; lossless parser and the mirror
                // ladder hedge behind it. The mirror is essential:
                // for many paid songs the parser only returns a
                // preview at every level, while the mirror still
                // gives the full stream.
                return try await hedged(
                    first: parserAttempt,
                    second: {
                        try await raceFirst([
                            { try await parserResolve(platform: "wy", id: id) },
                            mirrorAttempt,
                        ])
                    },
                    delayMS: config.wyLosslessHedgeMS)
            }
            let order = config.list(
                lossless ? "wyLosslessOrder" : "wyNormalOrder",
                lossless ? ["parser", "mirror"] : ["mirror", "parser"])
                .filter { config.isEnabled($0) }
            guard let first = order.first else { throw miss("解析线路暂时停用") }
            if order.count == 1 { return try await attempt(first)() }
            return try await hedged(
                first: attempt(first),
                second: attempt(order[1]),
                delayMS: lossless ? config.wyLosslessHedgeMS : config.wyMirrorHedgeMS)
        case .tx:
            return try await qqResolve(
                songmid: id, mediaMid: mediaMid, numericID: numericID, token: token)
        case .kg:
            let config = NativeSourceConfig.current
            guard config.isEnabled("parser") else { throw miss("解析线路暂时停用") }
            if token == "master" {
                return try await hedged(
                    first: { try await parserResolve(platform: "kg", id: id.uppercased(), level: config.tier("parser", token, "jymaster")) },
                    second: {
                        try await hedged(
                            first: { try await parserResolve(platform: "kg", id: id.uppercased()) },
                            second: { try await parserResolve(platform: "kg", id: id.uppercased(), level: "exhigh") },
                            delayMS: config.wyLosslessHedgeMS)
                    },
                    delayMS: config.wyLosslessHedgeMS)
            }
            // A lossless answer can be a preview stub; lower
            // tiers behind it are full streams and must get a
            // turn instead of failing the song. Some songs only
            // answer at standard tier.
            do {
                return try await hedged(
                    first: { try await parserResolve(platform: "kg", id: id.uppercased()) },
                    second: { try await parserResolve(platform: "kg", id: id.uppercased(), level: "exhigh") },
                    delayMS: config.wyLosslessHedgeMS)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return try await raceFirst([
                    { try await parserResolve(platform: "kg", id: id.uppercased(), level: "hq") },
                    { try await parserResolve(platform: "kg", id: id.uppercased(), level: "standard") },
                ])
            }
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
                    // A line that found the song but gave no
                    // address is the truthful error; a same-song
                    // miss must not overwrite it.
                    if !(error is Failure)
                        || (error as? Failure)?.message != "没有找到同一首歌"
                        || (lastError as? Failure)?.message == "没有找到同一首歌" {
                        lastError = error
                    }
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
            // Deadline sentinel: without it the loop blocks in
            // group.next() while a higher tier hangs, and the hold
            // deadline never releases the lower tier already in hand.
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(NativeSourceConfig.current.tierHoldMS, 0)) * 1_000_000)
                return (-1, .failure(CancellationError()))
            }
            var held: (Int, URL)?
            var pending = Set(attempts.indices)
            var lastError: Error = miss("解析失败")
            let deadline = Date().addingTimeInterval(Double(NativeSourceConfig.current.tierHoldMS) / 1000)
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
                if index < 0 {
                    if let held { group.cancelAll(); return held.1 }
                    continue
                }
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

    /// Mirror line by NetEase song id. Lossless tiers ask for the
    /// full-rate stream first, then step down 320k / 128k; every
    /// tier retries once because this host drops connections
    /// transiently under load. A preview-sized answer is refused
    /// when the song length is known.
    private static func mirrorWy(
        id: String, token: String = "320k", durationMS: Int = 0
    ) async throws -> URL {
        let config = NativeSourceConfig.current
        let wanted = config.tier("mirror", token, "320")
        var ladder: [String] = []
        for br in [wanted, "999", "320", "128"]
        where !ladder.contains(br) {
            // Never ask above the picked tier on the way down.
            if let value = Int(br), let cap = Int(wanted), value > cap {
                continue
            }
            ladder.append(br)
        }
        var lastError: Error = miss("解析线路没有给出播放地址")
        for br in ladder {
            for attempt in 0..<2 {
                do {
                    let url = try makeURL(
                        config.endpoint("mirror", "https://music-api.gdstudio.xyz/api.php"),
                        [("types", "url"), ("source", "netease"), ("id", id),
                         ("br", br)]
                            + config.extraQuery("mirror"))
                    let data = try await fetchJSON(
                        url, headers: config.mergedHeaders("mirror", ["User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"]),
                        timeout: config.timeout("mirror", 8))
                    guard let address = text(data["url"]),
                          let rate = number(data["br"]), rate >= 96,
                          let resolved = httpsURL(address)
                    else { throw miss("解析线路没有给出播放地址") }
                    if durationMS > 0, let size = number(data["size"]), size > 0 {
                        let impliedKbps = size * 8 / Double(durationMS)
                        if impliedKbps < 80 {
                            throw miss("解析线路只给了试听片段")
                        }
                    }
                    return resolved
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    lastError = error
                    if attempt == 0 {
                        try await Task.sleep(
                            nanoseconds: UInt64(config.number("retryDelayMS", 300)) * 1_000_000)
                    }
                }
            }
        }
        throw lastError
    }


    /// Parser line: a lossless address by NetEase id or KuGou hash.
    /// A stream whose size and length imply a preview-grade bitrate
    /// is refused, never passed off as the full song. Both hosts race;
    /// one short retry covers a transient miss on both.
    private static func parserResolve(platform: String, id: String, level: String = "lossless") async throws -> URL {
        let config = NativeSourceConfig.current
        let endpointKey = platform == "kg" ? "parserKg" : "parserWy"
        let template = config.endpoint(
            endpointKey, "https://{host}/music/wy.php")
        let attempts: [Attempt] = config.list(
            "parserHosts", ["music.haitangw.cc", "musicapi.haitangw.net"]
        ).map { host in
            {
                let url = try makeURL(
                    template.replacingOccurrences(of: "{host}", with: host),
                    [("type", "json"), ("id", id), ("level", level)]
                        + config.extraQuery(endpointKey))
                let data = try await fetchJSON(
                    url, headers: config.mergedHeaders("parser"),
                    timeout: config.timeout("parser", 4))
                guard number(data["code"]) == 200,
                      let payload = dict(data["data"]),
                      let address = text(payload["url"]),
                      let resolved = httpsURL(address)
                else { throw miss("解析线路没有给出播放地址") }
                let durationMS = parseDurationMS(text(payload["duration"]))
                let bytes = parseByteCount(text(payload["size"]))
                if level == "jymaster" {
                    // A master answer is only trusted when it says so
                    // and its size proves a full high-rate stream:
                    // some songs answer master with a tiny preview.
                    let quality = text(payload["quality"]) ?? ""
                    guard quality.contains("母带"),
                          let durationMS, let bytes, durationMS > 0,
                          bytes * 8 / (Double(durationMS) / 1000) >= Double(config.number("masterMinBitrate", 400_000))
                    else { throw miss("这首歌没有母带档") }
                } else if let durationMS, let bytes, durationMS > 0 {
                    let bitrate = bytes * 8 / (Double(durationMS) / 1000)
                    if bitrate < Double(config.number("parserMinBitrate", 96_000)) {
                        throw miss("解析线路只给了试听片段")
                    }
                }
                return resolved
            }
        }
        do {
            return try await raceFirst(attempts)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Both parser hosts miss transiently; one short retry
            // keeps KuGou/NetEase lines from flapping 不通.
            try await Task.sleep(nanoseconds: UInt64(config.number("retryDelayMS", 300)) * 1_000_000)
            return try await raceFirst(attempts)
        }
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

    private static var musicu: String {
        NativeSourceConfig.current.endpoint(
            "musicu", "https://u.y.qq.com/cgi-bin/musicu.fcg")
    }

    /// QQ: the public line first (it answers for paid songs too), the
    /// official vkey flow hedged behind it as the fallback.
    private static func qqResolve(
        songmid: String, mediaMid: String?, numericID: String?, token: String
    ) async throws -> URL {
        let publicLine: Attempt = {
            if let numericID, !numericID.isEmpty {
                return try await qqPublicResolve(songID: numericID, token: token)
            }
            if songmid.allSatisfy(\.isNumber) {
                return try await qqPublicResolve(songID: songmid, token: token)
            }
            guard let detail = try await qqSongDetail(songmid: songmid),
                  !detail.id.isEmpty
            else { throw miss("歌曲信息查询失败") }
            return try await qqPublicResolve(songID: detail.id, token: token)
        }
        let vkeyLine: Attempt = {
            let guid = String(Int.random(in: 100_000_000...999_999_999))
            let config = NativeSourceConfig.current
            let preferred = config.tier("qqVkey", token, "M800")
            var brs: [String] = []
            for br in [preferred] + config.list(
                "qqVkeyLadder", ["F000", "M800", "M500", "C400"])
            where !brs.contains(br) {
                brs.append(br)
            }
            let media = mediaMid ?? songmid
            let attempts: [Attempt] = brs.map { br in
                {
                    guard let url = try await qqVkey(
                        songmid: songmid, mediaMid: media, br: br, guid: guid)
                    else { throw miss("解析线路没有给出播放地址") }
                    return url
                }
            }
            return try await raceTiered(attempts)
        }
        // Anonymous vkey answers empty for paid songs, so holding
        // the public line behind it only added the hedge delay to
        // every track. Both start together; first full address
        // wins. Order and switches come from the configuration.
        let config = NativeSourceConfig.current
        let routes: [String: Attempt] = ["public": publicLine, "vkey": vkeyLine]
        let attempts = config.list("qqOrder", ["public", "vkey"])
            .filter { config.isEnabled($0) }
            .compactMap { routes[$0] }
        guard !attempts.isEmpty else { throw miss("解析线路暂时停用") }
        return try await raceFirst(attempts)
    }

    private static func qqPublicResolve(songID: String, token: String) async throws -> URL {
        // Ask for the tier the listener picked, then step down.
        // Tiers race with a hold for the higher tier: serial
        // stepping cost seconds per downgrade, and the upstream
        // risk control is intermittent per tier.
        let config = NativeSourceConfig.current
        let wanted = Int(config.tier("qqPublic", token, "14")) ?? 14
        let ladder = config.list("qqPublicLadder", ["14", "10", "8", "6"])
            .compactMap(Int.init)
        var qualities: [Int] = []
        for quality in [wanted] + ladder
        where quality <= wanted && !qualities.contains(quality) {
            qualities.append(quality)
        }
        let attempts: [Attempt] = qualities.map { quality in
            {
                let url = try makeURL(
                    config.endpoint("qqPublic", "https://api.vkeys.cn/music/tencent/song/link"),
                    [("id", songID), ("quality", String(quality))]
                        + config.extraQuery("qqPublic"))
                let data = try await fetchJSON(
                    url,
                    headers: config.mergedHeaders(
                        "qqPublic", ["User-Agent": "Mozilla/5.0"]),
                    timeout: config.timeout("qqPublic", 5))
                guard number(data["code"]) == 0,
                      let payload = dict(data["data"]),
                      let address = text(payload["url"]),
                      let resolved = httpsURL(address)
                else { throw miss("解析线路没有给出播放地址") }
                if let kbps = text(payload["kbps"]),
                   let value = Int(kbps.filter(\.isNumber)), value > 0, value < config.number("previewKbps", 48) {
                    throw miss("解析线路没有给出播放地址")
                }
                return resolved
            }
        }
        return try await raceTiered(attempts)
    }

    private static func qqSongDetail(
        songmid: String
    ) async throws -> (id: String, mediaMid: String)? {
        // Two detail routes race: the lightweight single-song GET and
        // the musicu POST. Either answering first unblocks the public
        // line instead of serialising behind the slower one.
        let light: Attempt = {
            let config = NativeSourceConfig.current
            let url = try makeURL(
                config.endpoint("qqDetail", "https://c.y.qq.com/v8/fcg-bin/fcg_play_single_song.fcg"),
                [("songmid", songmid), ("format", "json")]
                    + config.extraQuery("qqDetail"))
            let data = try await fetchJSON(
                url,
                headers: config.mergedHeaders(
                    "qqDetail", ["User-Agent": "Mozilla/5.0"]),
                timeout: config.timeout("qqDetail", 3))
            guard let first = array(data["data"]).compactMap({ dict($0) }).first,
                  let songID = text(first["id"]), !songID.isEmpty
            else { throw miss("歌曲信息查询失败") }
            let media = text(dict(first["file"])?["media_mid"]) ?? ""
            // Pack id and media mid into the URL slot the race returns.
            return URL(string: "https://qq-detail.local/\(songID)/\(media)")!
        }
        let heavy: Attempt = {
            guard let detail = try await qqSongDetailMusicu(songmid: songmid),
                  !detail.id.isEmpty
            else { throw miss("歌曲信息查询失败") }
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
        let config = NativeSourceConfig.current
        let data = try await fetchJSON(
            url, method: "POST",
            headers: config.mergedHeaders("musicuDetail", [
                "Content-Type": "application/json",
                "User-Agent": "Mozilla/5.0 (compatible; MSIE 9.0; Windows NT 6.1; WOW64; Trident/5.0)",
                "Referer": "https://y.qq.com/",
            ]),
            body: body, timeout: config.timeout("musicu", 3))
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
            throw miss("解析线路请求组装失败")
        }
        let config = NativeSourceConfig.current
        let url = try makeURL(
            musicu, [("format", "json"), ("data", payloadText)]
                + config.extraQuery("musicu"))
        let data = try await fetchJSON(
            url,
            headers: config.mergedHeaders("musicuVkey", [
                "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:80.0) Gecko/20100101 Firefox/80.0",
                "Referer": "https://y.qq.com/",
                "Origin": "https://y.qq.com",
                "Cookie": "uin=0; qqmusic_fromtag=66",
            ]), timeout: config.timeout("musicu", 3))
        guard let reqData = dict(dict(data["req_0"])?["data"]) else { return nil }
        let infos = array(reqData["midurlinfo"]).compactMap { dict($0) }
        guard let purl = infos.compactMap({ text($0["purl"]) }).first else { return nil }
        if purl.hasPrefix("http://") || purl.hasPrefix("https://") {
            return httpsURL(purl)
        }
        var bases: [String] = []
        let sips = array(reqData["sip"]).compactMap { text($0) }
        for base in sips + config.list("qqCDN", []) {
            var normalized = base.hasSuffix("/") ? base : base + "/"
            if normalized.lowercased().hasPrefix("http://") {
                normalized = "https://" + normalized.dropFirst("http://".count)
            }
            if !bases.contains(normalized) { bases.append(normalized) }
        }
        let suffix = purl.hasPrefix("/") ? String(purl.dropFirst()) : purl
        guard let first = bases.first else { return nil }
        return URL(string: first + suffix)
    }

    // MARK: - KuWo / Bodian line

    private static func kuwoResolve(rid: String, token: String) async throws -> URL {
        let config = NativeSourceConfig.current
        guard config.isEnabled("parser") else { throw miss("解析线路暂时停用") }
        let level = config.tier("kuwo", token, "hq")
        var cleanID = rid
        if cleanID.lowercased().hasPrefix("music_") {
            cleanID = String(cleanID.dropFirst("music_".count))
        }
        let template = config.endpoint(
            "parserKw", "https://{host}/music/kw.php")
        func attempt(level: String) -> Attempt {
            {
                let attempts: [Attempt] = config.list(
                    "parserHosts", ["music.haitangw.cc", "musicapi.haitangw.net"]
                ).map { host in
                    {
                        let url = try makeURL(
                            template.replacingOccurrences(of: "{host}", with: host),
                            [("type", "json"), ("id", cleanID), ("level", level)]
                                + config.extraQuery("parserKw"))
                        let data = try await fetchJSON(
                            url, headers: config.mergedHeaders("parser"),
                            timeout: config.timeout("parser", 6))
                        guard number(data["code"]) == 200,
                              let payload = dict(data["data"]),
                              let address = text(payload["url"]),
                              let resolved = httpsURL(address)
                        else { throw miss("解析线路没有给出播放地址") }
                        return resolved
                    }
                }
                return try await raceFirst(attempts)
            }
        }
        // Step down instead of failing: a tier this song does not
        // carry must not strand it when a lower tier plays.
        var levels: [String] = []
        for one in [level, "hq", "standard"] where !levels.contains(one) {
            levels.append(one)
        }
        var lastError: Error = miss("解析线路没有给出播放地址")
        for one in levels {
            do { return try await attempt(level: one)() }
            catch is CancellationError { throw CancellationError() }
            catch { lastError = error }
        }
        throw lastError
    }

    // MARK: - Qishui line

    /// The anonymous endpoint serves a preview range for paid songs.
    /// Only a full-length range is accepted; a preview goes to the
    /// same-song search with the official metadata, never to playback.
    private static func qishuiResolve(
        trackID: String, token: String,
        name: String, artist: String, durationMS: Int
    ) async throws -> URL {
        let config = NativeSourceConfig.current
        let url = try makeURL(
            config.endpoint("qishui", "https://beta-luna.douyin.com/luna/h5/seo_track"),
            [("track_id", trackID), ("device_platform", "web")]
                + config.extraQuery("qishui"))
        let data = try await fetchJSON(
            url,
            headers: config.mergedHeaders("qs", ["User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"]),
            timeout: config.timeout("qishui", 4.5))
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
        let wantHigh = config.tier("qishui", token, "high") != "low"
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
        throw miss("解析线路没有给出播放地址")
    }

    // MARK: - Migu line

    /// Official listen-url, asked from the wanted tier down: a high
    /// tier that refuses steps down instead of failing the song.
    private static func miguResolve(
        copyrightID: String, token: String, contentID: String?
    ) async throws -> URL {
        let config = NativeSourceConfig.current
        let ladder: [(String, String)] = config.tier(
            "migu", token, "HQ:2,PQ:2"
        ).split(separator: ",").compactMap { entry in
            let parts = entry.split(separator: ":")
            guard parts.count == 2 else { return nil }
            return (String(parts[0]), String(parts[1]))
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
                    config.endpoint("migu", "https://app.c.nf.migu.cn/MIGUM2.0/v2.0/content/listen-url"),
                    query + config.extraQuery("migu"))
                let data = try await fetchJSON(
                    url,
                    headers: config.mergedHeaders("mg", [
                        "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 9_1 like Mac OS X) AppleWebKit/601.1.46",
                    ]),
                    timeout: config.timeout("migu", 3),
                    allowErrorStatus: true)
                let payload = dict(data["data"]) ?? [:]
                let address = text(payload["url"]) ?? text(payload["playUrl"])
                    ?? text(payload["listenUrl"]) ?? text(data["url"])
                if let address, let resolved = httpsURL(address) {
                    return resolved
                }
                let reason = text(dict(payload["dialogInfo"])?["text"])
                    ?? text(data["info"]) ?? "解析线路没有给出播放地址"
                throw miss(reason)
            }
        }
        if attempts.count == 1 { return try await attempts[0]() }
        return try await hedged(
            first: attempts[0],
            second: { try await raceFirst(Array(attempts.dropFirst())) },
            delayMS: NativeSourceConfig.current.crossHedgeMS)
    }

    // MARK: - Same-song search

    /// The same recording on another catalog: NetEase and KuWo are
    /// searched in parallel, the title must match exactly after
    /// normalising, the artist must agree, and the length must be
    /// within five seconds. No match is an honest miss — a different
    /// song is never substituted.
    private static func crossResolve(
        name: String, artist: String, durationMS: Int, token: String,
        imported: Bool = false
    ) async throws -> URL {
        guard !name.isEmpty else { throw miss("没有找到同一首歌") }
        if imported {
            return try await importedResolve(
                name: name, artist: artist, durationMS: durationMS, token: token)
        }
        let keyword = artist.isEmpty ? name : "\(name) \(artist)"
        let wantTitle = normalizedTitle(name)
        let wantArtist = normalizedTitle(artist)
        // Credited names arrive joined ("A / B"); exact matching
        // must compare name by name or every duet misses.
        let wantArtists = splitArtists(artist)
            .map(normalizedTitle).filter { !$0.isEmpty }
        let config = NativeSourceConfig.current
        let tier1MS = config.matchTier1Seconds * 1000
        let tier2MS = config.matchTier2Seconds * 1000
        // Any one credited name agreeing counts; exact mode asks
        // for a full-name equality instead.
        func artistAgrees(_ names: [String]) -> Bool {
            if wantArtist.isEmpty { return true }
            let clean = names.flatMap(splitArtists)
                .map(normalizedTitle).filter { !$0.isEmpty }
            if config.artistMode == "exact" {
                return clean.contains(wantArtist)
                    || clean.contains { wantArtists.contains($0) }
            }
            return clean.contains { $0.contains(wantArtist) || wantArtist.contains($0) }
        }
        func artistExact(_ names: [String]) -> Bool {
            guard !wantArtist.isEmpty else { return false }
            let clean = names.flatMap(splitArtists).map(normalizedTitle)
            return clean.contains(wantArtist)
                || clean.contains { wantArtists.contains($0) }
        }
        // Version words must agree: a live / cover / backing /
        // remix take is a different recording, never a substitute
        // for the studio version (or the other way round).
        func versionMarkers(_ title: String) -> Set<String> {
            versionMarkerSet(title)
        }
        let wantMarkers = versionMarkers(name)

        let neteaseSearch: Attempt = {
            let url = try makeURL(
                config.endpoint("wySearch", "https://music.163.com/api/cloudsearch/pc"),
                [("s", keyword), ("type", "1"), ("offset", "0"), ("limit", "30")]
                    + config.extraQuery("wySearch"))
            let data = try await fetchJSON(
                url,
                headers: config.mergedHeaders("wy", [
                    "User-Agent": "Mozilla/5.0",
                ]),
                timeout: config.timeout("wySearch", 4))
            let songs = array(dict(data["result"])?["songs"]).compactMap { dict($0) }
            var candidates: [(id: Int, score: Int)] = []
            var tier2: [(id: Int, score: Int)] = []
            for song in songs {
                guard sameRecordingTitle(
                        candidate: text(song["name"]) ?? "",
                        want: name, artist: artist),
                      versionMarkers(text(song["name"]) ?? "") == wantMarkers else { continue }
                let artistList = array(song["ar"]).isEmpty
                    ? array(song["artists"]) : array(song["ar"])
                let names = artistList
                    .compactMap { dict($0) }
                    .map { text($0["name"]) ?? "" }
                guard artistAgrees(names) else { continue }
                let length = Int(min(max(number(song["dt"]) ?? number(song["duration"]) ?? 0, 0), 3_600_000))
                guard let songID = number(song["id"]) else { continue }
                let score = durationMS > 0 && length > 0
                    ? abs(length - durationMS) : 999_999
                guard songID > 0, songID < 9_000_000_000_000_000 else { continue }
                if durationMS > 0, length > 0, score > tier1MS {
                    if score <= tier2MS, artistExact(names) {
                        tier2.append((Int(songID), score))
                    }
                    continue
                }
                candidates.append((Int(songID), score))
            }
            if candidates.isEmpty { candidates = tier2 }
            guard !candidates.isEmpty else { throw miss("没有找到同一首歌") }
            candidates.sort { $0.score < $1.score }
            let lossless = token == "flac" || token == "flac24bit" || token == "master"
            let attempts: [Attempt] = candidates.prefix(config.number("crossCandidateLimit", 5)).map { candidate in
                {
                    let id = String(candidate.id)
                    if token == "master" {
                        return try await hedged(
                            first: { try await parserResolve(platform: "wy", id: id, level: config.tier("parser", "master", "jymaster")) },
                            second: {
                                try await raceFirst([
                                    { try await parserResolve(platform: "wy", id: id) },
                                    { try await mirrorWy(id: id, token: token, durationMS: durationMS) },
                                ])
                            },
                            delayMS: NativeSourceConfig.current.crossHedgeMS)
                    }
                    if lossless {
                        return try await hedged(
                            first: { try await parserResolve(platform: "wy", id: id) },
                            second: { try await mirrorWy(id: id, token: token, durationMS: durationMS) },
                            delayMS: NativeSourceConfig.current.crossHedgeMS)
                    }
                    return try await hedged(
                        first: { try await mirrorWy(id: id, token: token, durationMS: durationMS) },
                        second: { try await parserResolve(platform: "wy", id: id) },
                        delayMS: NativeSourceConfig.current.crossHedgeMS)
                }
            }
            return try await raceFirst(attempts)
        }

        let kuwoSearch: Attempt = {
            let url = try makeURL(
                config.endpoint("kwSearch", "https://search.kuwo.cn/r.s"),
                [("all", keyword), ("ft", "music"), ("itemset", "web_2013"),
                 ("client", "kt"), ("pn", "0"), ("rn", "30"),
                 ("rformat", "json"), ("encoding", "utf8")]
                    + config.extraQuery("kwSearch"))
            let body = try await fetchText(
                url,
                headers: config.mergedHeaders("kw", ["User-Agent": "Mozilla/5.0"]),
                timeout: config.timeout("kwSearch", 4))
            let pattern = "'SONGNAME':'([^']*)'[\\s\\S]*?'ARTIST':'([^']*)'"
                + "[\\s\\S]*?'DURATION':'([^']*)'[\\s\\S]*?'MUSICRID':'MUSIC_(\\d+)'"
            guard let regex = try? NSRegularExpression(pattern: pattern) else {
                throw miss("没有找到同一首歌")
            }
            var candidates: [(rid: String, score: Int)] = []
            var tier2: [(rid: String, score: Int)] = []
            let range = NSRange(body.startIndex..., in: body)
            for match in regex.matches(in: body, range: range) {
                func group(_ index: Int) -> String {
                    guard let groupRange = Range(match.range(at: index), in: body)
                    else { return "" }
                    return String(body[groupRange])
                }
                let title = group(1).replacingOccurrences(of: "&nbsp;", with: " ")
                guard sameRecordingTitle(candidate: title, want: name, artist: artist),
                      versionMarkers(title) == wantMarkers else { continue }
                let names = splitArtists(group(2))
                guard artistAgrees(names) else { continue }
                let length = (Int(group(3)) ?? 0) * 1000
                let score = durationMS > 0 && length > 0
                    ? abs(length - durationMS) : 999_999
                if durationMS > 0, length > 0, score > tier1MS {
                    if score <= tier2MS, artistExact(names) {
                        tier2.append((group(4), score))
                    }
                    continue
                }
                candidates.append((group(4), score))
            }
            if candidates.isEmpty { candidates = tier2 }
            guard !candidates.isEmpty else { throw miss("没有找到同一首歌") }
            candidates.sort { $0.score < $1.score }
            let attempts: [Attempt] = candidates
                .prefix(config.number("crossCandidateLimit", 5))
                .map { candidate in
                    { try await kuwoResolve(rid: candidate.rid, token: token) }
                }
            return try await raceFirst(attempts)
        }

        let routes: [String: Attempt] = ["wy": neteaseSearch, "kw": kuwoSearch]
        let attempts = config.list("crossOrder", ["wy", "kw"])
            .filter { config.isEnabled($0) }
            .compactMap { routes[$0] }
        do {
            guard !attempts.isEmpty else { throw miss("没有找到同一首歌") }
            return try await raceFirst(attempts)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Wider net, same identity rules: the other catalogs
            // and finally Bilibili uploads. A song that exists on
            // any line must not die because the first two
            // catalogs missed it.
            return try await strictCatalogResolve(
                name: name, artist: artist,
                durationMS: durationMS, token: token)
        }
    }


    /// Credited names split on every separator catalogs use,
    /// including featuring credits.
    static func splitArtists(_ artist: String) -> [String] {
        var value = artist
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "\\u0026", with: "&")
        for marker in [" feat. ", " feat ", " ft. ", " ft ", " featuring "] {
            value = value.replacingOccurrences(
                of: marker, with: ",", options: .caseInsensitive)
        }
        return value
            .components(separatedBy: CharacterSet(charactersIn: "/&、,，;；"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Version words that make a different recording.
    static func versionMarkerSet(_ title: String) -> Set<String> {
        let lowered = title.lowercased()
        var markers: Set<String> = []
        if lowered.contains("live") || lowered.contains("现场")
            || lowered.contains("演唱会") { markers.insert("live") }
        if lowered.contains("翻唱") || lowered.contains("cover") { markers.insert("cover") }
        if lowered.contains("伴奏") || lowered.contains("instrumental")
            || lowered.contains("纯音乐") { markers.insert("backing") }
        if lowered.contains("remix") || lowered.contains("混音")
            || lowered.contains("dj版") { markers.insert("remix") }
        if lowered.contains("acoustic") || lowered.contains("不插电") { markers.insert("acoustic") }
        if lowered.contains("demo") { markers.insert("demo") }
        if lowered.contains("加速") || lowered.contains("减速") { markers.insert("speed") }
        return markers
    }

    /// Same title after stripping known decorations (featuring
    /// tails, remaster / official / lyric-video suffixes) from
    /// both sides. Version words are compared separately on the
    /// raw titles, so stripping can never hide a live take.
    static func sameRecordingTitle(
        candidate: String, want: String, artist: String
    ) -> Bool {
        let got = normalizedTitle(cleanedImportTitle(candidate, artist: artist))
        let expected = normalizedTitle(cleanedImportTitle(want, artist: artist))
        return !got.isEmpty && got == expected
    }

    /// Wider same-song net with the strict identity rules kept:
    /// four catalogs, several keywords, cleaned-title equality,
    /// one credited artist exact, length within tier2, version
    /// words equal. Candidates race; Bilibili is the last line.
    private static func strictCatalogResolve(
        name: String, artist: String, durationMS: Int, token: String
    ) async throws -> URL {
        let config = NativeSourceConfig.current
        let cleanName = cleanedImportTitle(name, artist: artist)
        let simpleName = simplified(cleanName)
        var keywords: [String] = []
        for one in splitArtists(artist) {
            keywords.append("\(simpleName) \(one)")
        }
        keywords.append(simpleName)
        if cleanName != simpleName { keywords.append(cleanName) }
        var seenKeywords = Set<String>()
        keywords = keywords.filter {
            !$0.isEmpty && seenKeywords.insert($0).inserted
        }
        let wantArtists = splitArtists(artist)
            .map(normalizedTitle).filter { !$0.isEmpty }
        let wantMarkers = versionMarkerSet(name)
        let tier2MS = config.matchTier2Seconds * 1000
        var lastError: Error = miss("没有找到同一首歌")
        var tried = Set<String>()
        for keyword in keywords {
            let found = await importedCandidates(keyword: keyword)
            var scored: [(song: Song, diff: Int)] = []
            for candidate in found {
                guard sameRecordingTitle(
                        candidate: candidate.name, want: name, artist: artist),
                      versionMarkerSet(candidate.name) == wantMarkers
                else { continue }
                let gotArtists = splitArtists(candidate.artist)
                    .map(normalizedTitle).filter { !$0.isEmpty }
                if !wantArtists.isEmpty,
                   !gotArtists.contains(where: { wantArtists.contains($0) }) {
                    continue
                }
                var diff = 999_999
                if durationMS > 0, candidate.durationMS > 0 {
                    diff = abs(candidate.durationMS - durationMS)
                    if diff > tier2MS { continue }
                }
                let key = "\(candidate.platform.rawValue)|\(candidate.handle)"
                guard tried.insert(key).inserted else { continue }
                scored.append((candidate, diff))
            }
            guard !scored.isEmpty else { continue }
            // Closest length first; within a second of each
            // other, the line that has been healthier lately
            // gets the earlier slot in the race.
            scored.sort { lhs, rhs in
                if abs(lhs.diff - rhs.diff) > 1000 {
                    return lhs.diff < rhs.diff
                }
                return LineHealthStore.shared.score(
                    line: lhs.song.platform.rawValue)
                    > LineHealthStore.shared.score(
                        line: rhs.song.platform.rawValue)
            }
            let attempts: [Attempt] = scored.prefix(8).map { entry in
                {
                    let target = target(for: entry.song)
                    guard let line = target.line, let id = target.id,
                          !id.isEmpty
                    else { throw miss("没有找到同一首歌") }
                    return try await nativeURL(
                        line: line, id: id, token: token,
                        mediaMid: target.mediaMid,
                        numericID: target.numericID, contentID: nil,
                        name: entry.song.name, artist: entry.song.artist,
                        durationMS: entry.song.durationMS)
                }
            }
            do { return try await raceFirst(attempts) }
            catch is CancellationError { throw CancellationError() }
            catch { lastError = error }
        }
        if config.isEnabled("bili"),
           let url = try? await bilibiliResolve(
            cleanName: cleanName,
            artists: splitArtists(artist),
            durationMS: durationMS) {
            return url
        }
        throw lastError
    }

    // MARK: - Imported playlist songs (Spotify / YouTube Music)

    /// Imported tracks carry no playable handle of their own, and
    /// their titles arrive decorated: featuring credits, remaster
    /// suffixes, official-video tags, channel names in place of the
    /// artist. The strict match above rejects most of them, so an
    /// imported song is cleaned first, then searched on four lines
    /// (NetEase, QQ, KuGou, KuWo) in parallel and scored: cleaned
    /// title first, any credited artist agreeing, length close.
    /// The best few candidates race to a playable address.
    private static func importedResolve(
        name: String, artist: String, durationMS: Int, token: String
    ) async throws -> URL {
        let cleanName = cleanedImportTitle(name, artist: artist)
        let artists = importArtists(artist)
        // Spotify / YouTube titles arrive in traditional characters
        // and English stage names; mainland catalogs index the
        // simplified title and the Chinese name, so both spellings
        // get searched.
        let simpleName = simplified(cleanName)
        var keywordArtists = artists
        for one in artists {
            if let alias = mergedAliases[one.lowercased()] {
                keywordArtists.append(alias)
            }
        }
        var keywords: [String] = []
        for one in keywordArtists where !one.isEmpty {
            keywords.append("\(simpleName) \(one)")
        }
        keywords.append(simpleName)
        if cleanName != simpleName { keywords.append(cleanName) }
        if cleanName != name { keywords.append("\(name) \(artist)") }
        var seen = Set<String>()
        keywords = keywords.filter { !$0.isEmpty && seen.insert($0).inserted }

        guard NativeSourceConfig.current.isEnabled("imported") else {
            throw miss("没有找到同一首歌")
        }
        var lastError: Error = miss("没有找到同一首歌")
        for keyword in keywords {
            let found = await importedCandidates(keyword: keyword)
            let scored = found
                .compactMap { song -> (song: Song, score: Int)? in
                    guard let score = importScore(
                        candidate: song, cleanName: cleanName,
                        artists: artists, durationMS: durationMS)
                    else { return nil }
                    return (song, score)
                }
                .sorted { $0.score > $1.score }
            guard !scored.isEmpty else { continue }
            // One candidate per line keeps the race honest: the
            // same recording found on four lines, first playable
            // address wins, a dead line never blocks the song.
            var perLine: [Song] = []
            var linesSeen = Set<String>()
            let lineOrder = NativeSourceConfig.current.list(
                "importedOrder", ["wy", "tx", "kg", "kw"])
            func lineRank(_ song: Song) -> Int {
                let key: String
                switch song.platform {
                case .netease: key = "wy"
                case .qq: key = "tx"
                case .kugou: key = "kg"
                default: key = "kw"
                }
                return lineOrder.firstIndex(of: key) ?? lineOrder.count
            }
            for entry in scored.sorted(by: { lineRank($0.song) < lineRank($1.song) })
            where linesSeen.insert(entry.song.platform.rawValue).inserted {
                perLine.append(entry.song)
            }
            let attempts: [Attempt] = perLine.prefix(NativeSourceConfig.current.number("importedCandidateLimit", 4)).map { song in
                {
                    let target = target(for: song)
                    guard let line = target.line, let id = target.id, !id.isEmpty
                    else { throw miss("没有找到同一首歌") }
                    return try await nativeURL(
                        line: line, id: id, token: token,
                        mediaMid: target.mediaMid, numericID: target.numericID,
                        contentID: nil, name: song.name, artist: song.artist,
                        durationMS: song.durationMS)
                }
            }
            do { return try await raceFirst(attempts) }
            catch is CancellationError { throw CancellationError() }
            catch { lastError = error }
        }
        // Songs the mainland catalogs do not carry at all (the
        // imported playlist is often exactly those) still sit on
        // Bilibili as uploads; its audio stream is the last line.
        if NativeSourceConfig.current.isEnabled("bili"),
           let url = try? await bilibiliResolve(
            cleanName: cleanName, artists: keywordArtists,
            durationMS: durationMS) {
            return url
        }
        throw lastError
    }

    /// Last line for imported songs no catalog carries: search
    /// Bilibili uploads, keep the one whose title carries the song
    /// name and whose length is close, then take its audio stream.
    /// Backing / cover uploads never substitute.
    private static func bilibiliResolve(
        cleanName: String, artists: [String], durationMS: Int
    ) async throws -> URL {
        let simpleName = simplified(cleanName)
        let wantTitle = normalizedTitle(cleanName)
        let config = NativeSourceConfig.current
        let headers = config.mergedHeaders("bili", [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
        ])
        var keywords = artists.prefix(2).map { "\(simpleName) \($0)" }
        keywords.append(simpleName)
        var best: (bvid: String, score: Int)?
        for keyword in keywords where best == nil {
            let url = try makeURL(
                config.endpoint("biliSearch", "https://api.bilibili.com/x/web-interface/search/type"),
                [("search_type", "video"), ("keyword", keyword), ("page", "1")]
                    + config.extraQuery("biliSearch"))
            // The search endpoint rate-limits in bursts and answers
            // an error page; one retry usually lands.
            var results: [[String: Any]] = []
            for _ in 0..<2 where results.isEmpty {
                if let json = try? await fetchJSON(url, headers: headers, timeout: config.timeout("bili", 6)),
                   let data = dict(json["data"]) {
                    results = array(data["result"]).compactMap { dict($0) }
                }
            }
            for item in results {
                guard let bvid = text(item["bvid"]) else { continue }
                let rawTitle = (text(item["title"]) ?? "")
                    .replacingOccurrences(
                        of: "<[^>]+>", with: "",
                        options: .regularExpression)
                let title = normalizedTitle(rawTitle)
                guard title.contains(wantTitle) else { continue }
                let lowered = rawTitle.lowercased()
                if lowered.contains("伴奏") || lowered.contains("翻唱")
                    || lowered.contains("instrumental") { continue }
                var score = title == wantTitle ? 100 : 70
                if artists.contains(where: {
                    title.contains(normalizedTitle($0))
                }) { score += 40 }
                if durationMS > 0,
                   let length = bilibiliDuration(text(item["duration"]) ?? "") {
                    let diff = abs(length - durationMS)
                    if diff <= 10_000 { score += 30 }
                    else if diff <= 25_000 { score += 15 }
                    else if diff > 60_000 { continue }
                }
                if best == nil || score > (best?.score ?? 0) {
                    best = (bvid, score)
                }
            }
        }
        guard let best, best.score >= config.number("biliMinScore", 85) else {
            throw miss("没有找到同一首歌")
        }
        let pageURL = try makeURL(
            config.endpoint("biliPage", "https://api.bilibili.com/x/player/pagelist"),
            [("bvid", best.bvid)] + config.extraQuery("biliPage"))
        let page = try await fetchJSON(
            pageURL, headers: headers, timeout: config.timeout("bili", 6))
        guard let first = array(page["data"]).first.flatMap({ dict($0) }),
              let cid = number(first["cid"]) else {
            throw miss("没有找到同一首歌")
        }
        let playURL = try makeURL(
            config.endpoint("biliPlay", "https://api.bilibili.com/x/player/playurl"),
            [("bvid", best.bvid), ("cid", String(Int(cid))),
             ("fnval", "16"), ("fourk", "1")] + config.extraQuery("biliPlay"))
        let play = try await fetchJSON(
            playURL, headers: headers, timeout: config.timeout("bili", 6))
        guard let data = dict(play["data"]),
              let dash = dict(data["dash"]) else {
            throw miss("没有找到同一首歌")
        }
        let audio = array(dash["audio"]).compactMap { dict($0) }
            .sorted { (number($0["bandwidth"]) ?? 0) > (number($1["bandwidth"]) ?? 0) }
        for stream in audio {
            for key in ["baseUrl", "base_url"] {
                if let address = text(stream[key]),
                   let url = httpsURL(address) { return url }
            }
            for backup in array(stream["backupUrl"] ?? stream["backup_url"]) {
                if let address = backup as? String,
                   let url = httpsURL(address) { return url }
            }
        }
        throw miss("没有找到同一首歌")
    }

    private static func bilibiliDuration(_ value: String) -> Int? {
        let parts = value.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 || parts.count == 3 else { return nil }
        let seconds = parts.reduce(0) { $0 * 60 + $1 }
        return seconds > 0 ? seconds * 1000 : nil
    }

    /// English stage names mainland catalogs file under the
    /// Chinese name.
    private static let artistAliases: [String: String] = [
        "deserts chang": "张悬",
        "eason chan": "陈奕迅",
        "namewee": "黄明志",
        "jay chou": "周杰伦",
        "jj lin": "林俊杰",
        "g.e.m.": "邓紫棋",
        "gem": "邓紫棋",
        "jolin tsai": "蔡依林",
        "a-mei": "张惠妹",
        "amei": "张惠妹",
        "leehom wang": "王力宏",
        "khalil fong": "方大同",
        "david tao": "陶喆",
        "stefanie sun": "孙燕姿",
        "fish leong": "梁静茹",
        "angela chang": "张韶涵",
        "cyndi wang": "王心凌",
        "rainie yang": "杨丞琳",
        "ella chen": "陈嘉桦",
        "hebe tien": "田馥甄",
        "selina jen": "任家萱",
        "lo ta-yu": "罗大佑",
        "jonathan lee": "李宗盛",
        "wakin chau": "周华健",
        "emil chau": "周华健",
        "sammi cheng": "郑秀文",
        "kelly chen": "陈慧琳",
        "miriam yeung": "杨千嬅",
        "hacken lee": "李克勤",
        "alan tam": "谭咏麟",
        "leslie cheung": "张国荣",
        "anita mui": "梅艳芳",
        "teresa teng": "邓丽君",
        "faye wong": "王菲",
        "sandy lam": "林忆莲",
        "coco lee": "李玟",
        "elva hsiao": "萧亚轩",
        "show lo": "罗志祥",
        "andy lau": "刘德华",
        "jacky cheung": "张学友",
        "aaron kwok": "郭富城",
        "leon lai": "黎明",
        "nicholas tse": "谢霆锋",
        "edison chen": "陈冠希",
        "mc hotdog": "热狗",
        "crowd lu": "卢广仲",
        "eric chou": "周兴哲",
        "lala hsu": "徐佳莹",
        "eve ai": "艾怡良",
        "waa wei": "魏如萱",
        "sodagreen": "苏打绿",
        "mayday": "五月天",
        "jayfung": "冯允谦",
    ]

    /// Built-in aliases with the published additions merged over.
    private static var mergedAliases: [String: String] {
        var out = artistAliases
        for (key, value) in NativeSourceConfig.current.aliases {
            out[key.lowercased()] = value
        }
        return out
    }

    /// Four catalogs searched in parallel for one keyword. A line
    /// that fails simply contributes nothing.
    private static func importedCandidates(keyword: String) async -> [Song] {
        let config = NativeSourceConfig.current
        return await withTaskGroup(of: [Song].self) { group in
            for line in config.list("importedOrder", ["wy", "tx", "kg", "kw"])
            where config.isEnabled(line) {
                switch line {
                case "wy":
                    group.addTask { (try? await SearchService.netease(keyword)) ?? [] }
                case "tx":
                    group.addTask { (try? await SearchService.qq(keyword)) ?? [] }
                case "kg":
                    group.addTask { (try? await SearchService.kugou(keyword)) ?? [] }
                case "kw":
                    group.addTask { await kuwoSearch(keyword) }
                default:
                    break
                }
            }
            var out: [Song] = []
            for await songs in group { out.append(contentsOf: songs) }
            return out
        }
    }

    private static func kuwoSearch(_ keyword: String) async -> [Song] {
        let config = NativeSourceConfig.current
        guard let url = try? makeURL(
            config.endpoint("kwSearch", "https://search.kuwo.cn/r.s"),
            [("all", keyword), ("ft", "music"), ("itemset", "web_2013"),
             ("client", "kt"), ("pn", "0"), ("rn", "30"),
             ("rformat", "json"), ("encoding", "utf8")]
                + config.extraQuery("kwSearch")),
              let body = try? await fetchText(
                url,
                headers: config.mergedHeaders("kw", ["User-Agent": "Mozilla/5.0"]),
                timeout: config.timeout("kwSearch", 4))
        else { return [] }
        let pattern = "'SONGNAME':'([^']*)'[\\s\\S]*?'ARTIST':'([^']*)'"
            + "[\\s\\S]*?'DURATION':'([^']*)'[\\s\\S]*?'MUSICRID':'MUSIC_(\\d+)'"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var songs: [Song] = []
        let range = NSRange(body.startIndex..., in: body)
        for match in regex.matches(in: body, range: range) {
            func group(_ index: Int) -> String {
                guard let groupRange = Range(match.range(at: index), in: body)
                else { return "" }
                return String(body[groupRange])
                    .replacingOccurrences(of: "&nbsp;", with: " ")
            }
            let title = group(1)
            guard !title.isEmpty else { continue }
            songs.append(Song(
                name: title,
                artist: group(2).replacingOccurrences(of: "&", with: " / "),
                durationMS: (Int(group(3)) ?? 0) * 1000,
                platform: .kuwo, handle: group(4)))
        }
        return songs
    }

    /// Score one candidate against the imported track. Nil means
    /// not the same recording: title must agree after cleaning,
    /// a backing / cover take never substitutes, and a known
    /// length far off rejects. Artist agreement raises the score
    /// but a channel name in place of the artist (YouTube) does
    /// not reject an exact title with a close length.
    private static func importScore(
        candidate: Song, cleanName: String,
        artists: [String], durationMS: Int
    ) -> Int? {
        let wantTitle = normalizedTitle(cleanName)
        let gotTitle = normalizedTitle(cleanedImportTitle(candidate.name, artist: candidate.artist))
        guard !wantTitle.isEmpty, !gotTitle.isEmpty else { return nil }
        var score: Int
        if gotTitle == wantTitle {
            score = 100
        } else if gotTitle.contains(wantTitle) || wantTitle.contains(gotTitle) {
            score = 70
        } else {
            return nil
        }
        func markers(_ title: String) -> Set<String> {
            let lowered = title.lowercased()
            var found: Set<String> = []
            if lowered.contains("live") || lowered.contains("现场") { found.insert("live") }
            if lowered.contains("翻唱") || lowered.contains("cover") { found.insert("cover") }
            if lowered.contains("伴奏") || lowered.contains("instrumental") { found.insert("backing") }
            if lowered.contains("remix") || lowered.contains("混音") { found.insert("remix") }
            return found
        }
        let wantMarkers = markers(cleanName)
        let gotMarkers = markers(candidate.name)
        if wantMarkers != gotMarkers { return nil }
        var expanded = artists
        for one in artists {
            if let alias = mergedAliases[one.lowercased()] {
                expanded.append(alias)
            }
        }
        let wantArtists = expanded.map(normalizedTitle).filter { !$0.isEmpty }
        let gotArtists = importArtists(candidate.artist)
            .map(normalizedTitle).filter { !$0.isEmpty }
        let artistAgrees = wantArtists.contains { want in
            gotArtists.contains { $0 == want || $0.contains(want) || want.contains($0) }
        }
        if artistAgrees {
            score += 40
        } else if !wantArtists.isEmpty, score < 100 {
            return nil
        }
        if durationMS > 0, candidate.durationMS > 0 {
            let diff = abs(candidate.durationMS - durationMS)
            if diff <= 5_000 { score += 30 }
            else if diff <= 10_000 { score += 20 }
            else if diff <= 20_000 { score += 5 }
            else { return nil }
        }
        if gotTitle != wantTitle {
            let diff = durationMS > 0 && candidate.durationMS > 0
                ? abs(candidate.durationMS - durationMS) : Int.max
            if !artistAgrees || diff > 8_000 { return nil }
        }
        return score >= 80 ? score : nil
    }

    /// Strip the decorations imported titles carry: bracketed
    /// segments, featuring tails, remaster / official-video /
    /// lyric-video suffixes, and a leading "artist - " prefix.
    private static func cleanedImportTitle(_ name: String, artist: String) -> String {
        var title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        for one in importArtists(artist) where !one.isEmpty {
            if title.lowercased().hasPrefix(one.lowercased()) {
                let rest = String(title.dropFirst(one.count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: " -–—:：|"))
                if !rest.isEmpty { title = rest }
                break
            }
        }
        func strip(_ pattern: String) {
            title = title.replacingOccurrences(
                of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        strip("\\([^)]*\\)")
        strip("\\[[^\\]]*\\]")
        strip("【[^】]*】")
        strip("\\s*[-–—]\\s*(remaster.*|official.*|music video.*|lyric.*|audio.*|mv|hd|4k|live at.*)$")
        strip("\\s+(feat\\.?|ft\\.?|featuring)\\s+.*$")
        strip("\\s+(official\\s+)?(music\\s+)?(video|audio|mv|lyrics?|visualizer)\\s*$")
        strip("\\s+(歌词版|官方版|高清版|完整版)\\s*$")
        let cleaned = title.trimmingCharacters(in: CharacterSet(charactersIn: " -–—:：|"))
        return cleaned.isEmpty ? name : cleaned
    }

    /// Credited names split apart: "A, B & C", "A / B", a channel
    /// suffix dropped. Any one agreeing counts.
    private static func importArtists(_ artist: String) -> [String] {
        var value = artist
            .replacingOccurrences(of: " - Topic", with: "")
            .replacingOccurrences(of: "VEVO", with: "")
        for marker in [" feat. ", " feat ", " ft. ", " ft ", " featuring "] {
            value = value.replacingOccurrences(
                of: marker, with: ",", options: .caseInsensitive)
        }
        return value
            .components(separatedBy: CharacterSet(charactersIn: ",、/&;；"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Title normalising for the strict match: traditional characters
    /// fold to simplified, case folds, and spacing/punctuation drops.
    /// Traditional characters fold to simplified through the
    /// system transform, with the table below as a backstop for
    /// anything it leaves behind.
    static func simplified(_ value: String) -> String {
        let transformed = value.applyingTransform(
            StringTransform(rawValue: "Hant-Hans"), reverse: false) ?? value
        return String(transformed.map { traditionalToSimplified[$0] ?? $0 })
    }

    private static func normalizedTitle(_ value: String) -> String {
        let folded = Array(simplified(value))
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
        "牆": "墙", "歲": "岁", "無": "无", "聲": "声", "東": "东",
        "長": "长", "飛": "飞", "麼": "么", "這": "这", "裡": "里",
        "們": "们", "個": "个", "來": "来", "時": "时", "會": "会",
        "還": "还", "說": "说", "對": "对", "開": "开", "關": "关",
        "聽": "听", "見": "见", "過": "过", "進": "进", "遠": "远",
        "邊": "边", "達": "达", "選": "选", "連": "连", "運": "运",
        "遲": "迟", "遺": "遗", "鄰": "邻", "釋": "释", "錄": "录",
        "錦": "锦", "錯": "错", "門": "门", "閃": "闪",
        "閉": "闭", "問": "问", "閒": "闲", "間": "间", "闊": "阔",
        "閱": "阅", "隊": "队", "階": "阶", "際": "际", "隨": "随",
        "隱": "隐", "雙": "双", "雜": "杂", "離": "离", "難": "难",
        "電": "电", "霧": "雾", "靜": "静", "頂": "顶", "順": "顺",
        "須": "须", "預": "预", "領": "领", "頭": "头", "頻": "频",
        "題": "题", "額": "额", "顏": "颜", "願": "愿", "類": "类",
        "飯": "饭", "飲": "饮",
        "飾": "饰", "養": "养", "館": "馆", "首": "首",
        "香": "香", "馬": "马", "駐": "驻", "駛": "驶", "騎": "骑",
        "騙": "骗", "騰": "腾", "驚": "惊", "體": "体", "髮": "发",
        "鬥": "斗", "鬧": "闹", "魚": "鱼", "鳥": "鸟", "鳳": "凤",
        "鳴": "鸣", "鴨": "鸭", "點": "点", "黨": "党",
        "齊": "齐", "齒": "齿", "龜": "龟",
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
        let entry = NativeSourceConfig.current.probe[line.rawValue] ?? [:]
        return ProbeSong(
            id: entry["id"] ?? "",
            numericID: entry["numericID"],
            token: entry["token"] ?? "320k",
            contentID: entry["contentID"],
            name: entry["name"] ?? "",
            artist: entry["artist"] ?? "",
            durationMS: Int(entry["durationMS"] ?? "") ?? 0)
    }

    static func probe(line: NativeLine) async -> NativeLineProbeResult {
        guard NativeSourceConfig.current.isEnabled(line.rawValue) else {
            return NativeLineProbeResult(
                line: line, isReachable: false, milliseconds: 0,
                errorMessage: "线路已停用")
        }
        let song = probeSong(for: line)
        let start = ContinuousClock.now
        func elapsedMS() -> Int {
            let duration = ContinuousClock.now - start
            return Int(duration.components.seconds * 1000
                + duration.components.attoseconds / 1_000_000_000_000_000)
        }
        do {
            do {
                _ = try await resolveURL(
                    line: line, id: song.id, token: song.token,
                    mediaMid: nil, numericID: song.numericID, contentID: song.contentID,
                    name: song.name, artist: song.artist,
                    durationMS: song.durationMS)
            } catch {
                // QQ/KuGou upstreams flap; a single retry separates
                // a transient miss from a dead line.
                guard line == .tx || line == .kg else { throw error }
                try await Task.sleep(nanoseconds: UInt64(NativeSourceConfig.current.number("probeRetryDelayMS", 400)) * 1_000_000)
                _ = try await resolveURL(
                    line: line, id: song.id, token: song.token,
                    mediaMid: nil, numericID: song.numericID, contentID: song.contentID,
                    name: song.name, artist: song.artist,
                    durationMS: song.durationMS)
            }
            return NativeLineProbeResult(
                line: line, isReachable: true, milliseconds: elapsedMS())
        } catch {
            return NativeLineProbeResult(
                line: line, isReachable: false, milliseconds: elapsedMS(),
                errorMessage: error.localizedDescription)
        }
    }

    /// Line configuration lives in the repository as
    /// docs/line-config.json. Domestic accelerator mirrors are tried
    /// first, then the project site, then the raw address; the first
    /// answer that is not older than the stored configuration wins,
    /// so a stale mirror can never roll the tuning back.
    /// Bootstrap mirrors, used until a published configuration
    /// carries its own list; the published list is tried first,
    /// so a dead mirror can be replaced by configuration alone.
    private static let bootstrapEndpoints = [
        "https://gh-proxy.com/https://raw.githubusercontent.com/lauranthao/Soda/main/docs/line-config.json",
        "https://cdn.jsdelivr.net/gh/lauranthao/Soda@main/docs/line-config.json",
        "https://fastly.jsdelivr.net/gh/lauranthao/Soda@main/docs/line-config.json",
        "https://ghfast.top/https://raw.githubusercontent.com/lauranthao/Soda/main/docs/line-config.json",
        "https://lauranthao.github.io/Soda/line-config.json",
        "https://raw.githubusercontent.com/lauranthao/Soda/main/docs/line-config.json",
    ]
    private static var updateEndpoints: [String] {
        var seen = Set<String>()
        return (NativeSourceConfig.current.list("configMirrors", [])
            + bootstrapEndpoints)
            .filter { $0.hasPrefix("https://") && seen.insert($0).inserted }
    }
    private static let lastUpdateKey = "nativeSource.lastUpdatedAt"
    private static let lastLinesKey = "nativeSource.lines"
    private static let lastValidatedKey = "nativeSource.lastValidatedAt"

    static var lastConfigurationUpdate: Date? {
        let stamp = UserDefaults.standard.double(forKey: lastUpdateKey)
        return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    /// When a fetched configuration last passed validation
    /// (signature, version, size and host allowlist) and was
    /// stored.
    static var lastConfigurationValidation: Date? {
        let stamp = UserDefaults.standard.double(forKey: lastValidatedKey)
        return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    /// Fetches the line configuration the update service publishes and
    /// records when it was checked. A failure throws with the reason;
    /// nothing is recorded as updated unless the service answered.
    /// Launch, settings and retry can all ask at once; one
    /// in-flight refresh serves every caller.
    private actor ConfigRefreshGate {
        static let shared = ConfigRefreshGate()
        private var inFlight: Task<NativeSourceUpdate, Error>?
        func run() async throws -> NativeSourceUpdate {
            if let inFlight { return try await inFlight.value }
            let task = Task { try await NativeSourceProvider.refreshConfigurationOnce() }
            inFlight = task
            defer { inFlight = nil }
            return try await task.value
        }
    }

    static func refreshConfiguration() async throws -> NativeSourceUpdate {
        try await ConfigRefreshGate.shared.run()
    }

    /// Newest published configuration version, or nil when the
    /// stored one is already current or no mirror answered with a
    /// verified document. Checking never applies anything; the
    /// caller reminds the user and updates on their say-so.
    static func availableConfigurationVersion() async -> Int? {
        var best: Int?
        for endpoint in updateEndpoints {
            do {
                let stamp = String(Int(Date().timeIntervalSince1970))
                let url = try makeURL(endpoint, [("t", stamp)])
                let envelope = try await fetchJSON(
                    url, timeout: NativeSourceConfig.current.timeout("config", 6))
                guard let candidate = LineConfigSignature
                        .verifiedDocument(from: envelope),
                      number(candidate["code"]) == 200,
                      (candidate["ok"] as? Bool) == true,
                      let raw = dict(candidate["config"]),
                      let rawVersion = number(raw["version"]),
                      rawVersion >= 0, rawVersion <= 100_000,
                      rawVersion == rawVersion.rounded()
                else { continue }
                let version = Int(rawVersion)
                if version > NativeSourceConfig.current.version {
                    best = max(best ?? 0, version)
                    break
                }
            } catch { continue }
        }
        return best
    }

    private static func refreshConfigurationOnce() async throws -> NativeSourceUpdate {
        var data: [String: Any]?
        var bestVersion = NativeSourceConfig.current.version
        var lastError: Error?
        for endpoint in updateEndpoints {
            do {
                let stamp = String(Int(Date().timeIntervalSince1970))
                let url = try makeURL(endpoint, [("t", stamp)])
                let envelope = try await fetchJSON(url, timeout: NativeSourceConfig.current.timeout("config", 6))
                // Only the signed payload is trusted; an unsigned
                // or tampered answer from any mirror is skipped
                // and the stored configuration stays in force.
                guard let candidate = LineConfigSignature
                    .verifiedDocument(from: envelope)
                else { continue }
                guard number(candidate["code"]) == 200,
                      (candidate["ok"] as? Bool) == true,
                      !array(candidate["sources"]).isEmpty
                else { continue }
                // A configuration is small; anything oversized is
                // not one, whatever the mirror claims.
                if let size = try? JSONSerialization.data(withJSONObject: candidate).count,
                   size > 512 * 1024 { continue }
                // An unversioned or implausibly versioned config
                // object never overwrites the stored one.
                guard let raw = dict(candidate["config"]),
                      let rawVersion = number(raw["version"]),
                      rawVersion >= 0, rawVersion <= 100_000,
                      rawVersion == rawVersion.rounded()
                else { continue }
                let version = Int(rawVersion)
                if version < NativeSourceConfig.current.version {
                    continue
                }
                // A stale mirror answering with the stored version
                // must not stop the search: a later mirror may
                // already carry a newer configuration. Keep the
                // best answer so far and stop only on a newer one.
                if data == nil || version > bestVersion {
                    data = candidate
                    bestVersion = version
                }
                if version > NativeSourceConfig.current.version {
                    break
                }
            } catch {
                lastError = error
            }
        }
        guard let data else {
            if let lastError { throw lastError }
            throw miss("更新服务没有返回可用配置")
        }
        let lines = array(data["sources"]).compactMap { text($0) }
        guard !lines.isEmpty else { throw miss("更新服务没有返回线路配置") }
        var config = NativeSourceConfig.current
        if let raw = dict(data["config"]) {
            // Merge the published object over the stored one, so a
            // partial update (one endpoint, one switch) repairs a
            // line without republishing every field.
            func merged(_ base: Any, _ over: Any) -> Any {
                guard let baseDict = base as? [String: Any],
                      let overDict = over as? [String: Any] else { return over }
                var out = baseDict
                for (key, value) in overDict {
                    out[key] = out[key].map { merged($0, value) } ?? value
                }
                return out
            }
            if let stored = try? JSONEncoder().encode(config),
               let storedObject = try? JSONSerialization.jsonObject(with: stored),
               let mergedData = try? JSONSerialization.data(
                   withJSONObject: merged(storedObject, raw)),
               let decoded = try? JSONDecoder().decode(
                   NativeSourceConfig.self, from: mergedData) {
                config = decoded.clamped
                config.save()
                UserDefaults.standard.set(
                    Date().timeIntervalSince1970, forKey: lastValidatedKey)
            }
        }
        let now = Date()
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: lastUpdateKey)
        UserDefaults.standard.set(lines, forKey: lastLinesKey)
        return NativeSourceUpdate(lines: lines, updatedAt: now, config: config)
    }

    // MARK: - HTTP and JSON helpers

    private static func makeURL(
        _ base: String, _ query: [(String, String)] = []
    ) throws -> URL {
        var components = URLComponents(string: base)
        if !query.isEmpty {
            var order: [String] = []
            var values: [String: String] = [:]
            for (name, value) in query {
                if values[name] == nil { order.append(name) }
                values[name] = value
            }
            components?.queryItems = order.map {
                URLQueryItem(name: $0, value: values[$0])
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
        var request = URLRequest(url: url.httpsUpgraded, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard data.count <= 4 * 1024 * 1024 else { throw miss("上游返回数据过大") }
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
    private static var lifetime: TimeInterval { Double(NativeSourceConfig.current.cacheMinutes) * 60 }
    private static let defaultsKey = "nativeSourceCache.v1"

    private struct Stored: Codable {
        let url: String
        let quality: String?
        let expiry: Date
    }

    private var entries: [String: (url: URL, expiry: Date)] = [:]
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
entries[key] = (url, value.expiry)
        }
    }

    private func persist() {
        let stored = entries.mapValues {
            Stored(url: $0.url.absoluteString, quality: nil, expiry: $0.expiry)
        }
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    func value(for key: String) -> URL? {
        loadIfNeeded()
        guard let entry = entries[key] else { return nil }
        if entry.expiry > Date() { return entry.url }
        entries[key] = nil
        persist()
        return nil
    }

    func store(_ url: URL, for key: String) {
        loadIfNeeded()
        let now = Date()
        if entries.count > 200 {
            entries = entries.filter { $0.value.expiry > now }
        }
        entries[key] = (url, now.addingTimeInterval(Self.lifetime))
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
