import CryptoKit
import Foundation

/// The seven built-in lines, by the platform each one resolves for.
/// line four and line seven have no platform of their own in the app: their lines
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
    var version: Int = 12
    var matchTier1Seconds: Int = 1
    var matchTier2Seconds: Int = 2
    /// Third match tier: exact title + exact artist + same
    /// version words may differ in length by this much.
    /// Tightened from 18 s: that window let different cuts
    /// and edits through as the same recording.
    var matchTier3Seconds: Int = 2
    /// Hard ceiling for one whole resolve, all lines and
    /// hedges included, so a dead route can never leave the
    /// listener waiting through serial timeouts.
    var resolveBudgetMS: Int = 8000
    var hedgeFastMS: Int = 350
    var hedgeNormalMS: Int = 700
    var wyLosslessHedgeMS: Int = 600
    var wyMirrorHedgeMS: Int = 450
    var crossHedgeMS: Int = 400
    var tierHoldMS: Int = 0
    var preresolveLeadSeconds: Int = 90
    /// Signed stream addresses die young; eight minutes
    /// keeps a repeat play instant without handing back a
    /// corpse. Failures also evict their entry at once.
    var cacheMinutes: Int = 8
    /// Endpoint base addresses by key. Values may carry {host},
    /// {id} or {mid} placeholders filled in at request time.
    var endpoints: [String: String] = [
        "mirror": "https://music-api.gdstudio.xyz/api.php",
        "meting": "https://api.qijieya.cn/meting/",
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
        "txComments": "https://c.y.qq.com/base/fcgi-bin/fcg_global_comment_h5.fcg",
        "kwComments": "https://comment.kuwo.cn/com.s",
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
        "qs": ["Referer": "https://www.douyin.com/"],
        "parser": ["Referer": "https://music.haitangw.cc/"],
        "meting": ["Referer": "https://api.qijieya.cn/"],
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
        "wyLosslessOrder": ["parser", "meting", "mirror"],
        "wyNormalOrder": ["parser", "meting", "mirror"],
        "qqPublicLadder": ["14", "10", "8", "6"],
        "qqVkeyLadder": ["F000", "M800", "M500", "C400"],
        "shortLinks": ["163cn.tv", "c6.y.qq.com", "t.cn", "url.cn", "spotify.link", "v.douyin.com"],
    ]
    /// On/off switches per line and per fallback route.
    var enabled: [String: Bool] = [
        "wy": true, "tx": true, "kg": true, "kw": true,
        "qs": true, "bd": true, "mg": true,
        "cross": true, "imported": true, "bili": true,
        "public": true, "vkey": true, "mirror": true, "parser": true, "meting": true,
        "searchWy": true, "searchTx": true, "searchKg": true,
        "legacySearch": true, "hot": true,
        "lyricsWy": true, "lyricsTx": true, "relay": true,
    ]
    /// Per-endpoint request timeouts, milliseconds.
    var timeouts: [String: Int] = [
        "mirror": 3000, "parser": 6000, "qqPublic": 5000,
        "meting": 6000,
        "qqDetail": 6000, "musicu": 4000, "qishui": 4500,
        "migu": 5000, "wySearch": 5000, "kwSearch": 5000,
        "bili": 6000, "hot": 5000, "search": 5000,
        "qqLite": 6000, "playlist": 8000, "lyric": 8000,
        "relay": 15000, "config": 6000,
    ]
    /// Numeric tuning that used to be compiled in.
    var numbers: [String: Int] = [
        "retryDelayMS": 300, "probeRetryDelayMS": 400,
        "masterMinBitrate": 400000,
        "previewKbps": 40, "searchPageSize": 30,
        "hostConcurrency": 8, "strictHedgeMS": 0,
        "probeTimeoutMS": 3000,
        "searchCacheSeconds": 300, "artistCacheSeconds": 1800,
        "crossCandidateLimit": 5, "importedCandidateLimit": 4,
        "biliMinScore": 130,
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
    // `current` is read on nearly every request; decoding and
    // merging the stored JSON each time was pure repeat work.
    // The resolved value is cached under a lock and dropped
    // whenever save() / resetToDefaults() changes the store,
    // so call sites keep reading `current` exactly as before.
    private static let cacheLock = NSLock()
    private static var cachedCurrent: NativeSourceConfig?
    private static var cacheGeneration = 0

    static var current: NativeSourceConfig {
        cacheLock.lock()
        if let cachedCurrent {
            cacheLock.unlock()
            return cachedCurrent
        }
        let generation = cacheGeneration
        cacheLock.unlock()
        let resolved: NativeSourceConfig
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode(NativeSourceConfig.self, from: data) {
            // An app update ships a newer built-in configuration
            // than the stored one: the built-in wins whole, or the
            // repaired routes would wait for a config update the
            // listener may never tap.
            if decoded.version < NativeSourceConfig.defaults.version {
                resolved = .defaults
            } else {
                // A stored older configuration keeps its values, but the
                // built-in defaults fill any route it predates.
                resolved = decoded.mergedOverDefaults.clamped
            }
        } else {
            resolved = .defaults
        }
        cacheLock.lock()
        // A save that landed while resolving wins: only cache
        // this read if nothing invalidated it in between, and
        // hand back the fresher value when one is already there.
        if cachedCurrent == nil, generation == cacheGeneration {
            cachedCurrent = resolved
        }
        let result = cachedCurrent ?? resolved
        cacheLock.unlock()
        return result
    }

    private static func invalidateCurrentCache() {
        cacheLock.lock()
        cachedCurrent = nil
        cacheGeneration += 1
        cacheLock.unlock()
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
        "music-api.gdstudio.xyz", "api.vkeys.cn", "api.qijieya.cn",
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
        // Published configuration may only tighten the
        // match windows, never loosen them past the
        // built-in ceilings.
        copy.matchTier1Seconds = min(1, max(0, matchTier1Seconds))
        copy.matchTier2Seconds = min(2, max(copy.matchTier1Seconds, matchTier2Seconds))
        copy.matchTier3Seconds = min(2, max(copy.matchTier2Seconds, matchTier3Seconds))
        copy.resolveBudgetMS = min(12_000, max(3_000, resolveBudgetMS))
        // Artist agreement has no configuration switch:
        // it is never loosened by a published value.
        copy.hedgeFastMS = 350
        copy.hedgeNormalMS = 700
        copy.wyLosslessHedgeMS = 600
        copy.wyMirrorHedgeMS = 450
        copy.crossHedgeMS = 400
        copy.tierHoldMS = 0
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
        // Quality and preview thresholds may only tighten:
        // configuration cannot lower the master bar, let a
        // preview pass as a full song, or widen the candidate
        // races past their built-in bounds.
        if let value = copy.numbers["masterMinBitrate"] {
            copy.numbers["masterMinBitrate"] = max(400_000, value)
        }
        if let value = copy.numbers["previewKbps"] {
            copy.numbers["previewKbps"] = max(40, value)
        }
        if let value = copy.numbers["biliMinScore"] {
            copy.numbers["biliMinScore"] = max(130, value)
        }
        if let value = copy.numbers["hostConcurrency"] {
            copy.numbers["hostConcurrency"] = 8
        }
        for key in ["crossCandidateLimit", "importedCandidateLimit"] {
            if let value = copy.numbers[key] {
                copy.numbers[key] = min(8, max(1, value))
            }
        }
        copy.aliases = aliases.filter { $0.key.count <= 80 && $0.value.count <= 80 }
        return copy
    }

    func save() {
        // Version only moves forward: a stale mirror answering
        // late can never roll the stored configuration back.
        guard version >= NativeSourceConfig.current.version else { return }
        if let data = try? JSONEncoder().encode(clamped) {
            UserDefaults.standard.set(data, forKey: Self.key)
            Self.invalidateCurrentCache()
        }
    }

    /// Drop the stored configuration and return to the built-in
    /// defaults; the settings page offers this when an update
    /// left the lines worse than they were.
    @discardableResult
    static func resetToDefaults() -> NativeSourceConfig {
        UserDefaults.standard.removeObject(forKey: key)
        invalidateCurrentCache()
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
        case version, matchTier1Seconds, matchTier2Seconds, matchTier3Seconds
        case resolveBudgetMS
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
        matchTier3Seconds = try box.decodeIfPresent(Int.self, forKey: .matchTier3Seconds) ?? base.matchTier3Seconds
        resolveBudgetMS = try box.decodeIfPresent(Int.self, forKey: .resolveBudgetMS) ?? base.resolveBudgetMS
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
/// line one by song id, line two by songmid, line three by hash, line five by track
/// id, line six by music id. A track with no platform handle of its own
/// (line four / line seven shaped, or a handle that went missing) is found by
/// name instead: the same recording is searched on line one and line four
/// with a strict title + artist + length match, never a near miss.
///
/// Every line races its upstreams in parallel and hedges the slower
/// choice behind a short delay, so the first playable address wins
/// without giving up the better tier to a slow server. A native miss
/// (or a native line that is merely slow) falls back to the same-song
/// search. Resolved addresses are kept in memory for 15 minutes.
/// A resolved stream with what it actually is: which route
/// produced it, the tier it really carries, and its bitrate
/// when the route reports one. The badge and the cache key
/// on the actual tier, never the requested one, so a 320k
/// backup is never dressed up as lossless.
struct ResolvedStream: Sendable {
    let url: URL
    let source: String
    let actualToken: String
    var kbps: Int? = nil
    /// Same-song match tier (1 exact … 3 weakest) when this
    /// stream came from a cross-catalog match; nil for the
    /// track's own line. Lets catalog races compare match
    /// quality instead of catalog order.
    var matchTier: Int? = nil
}

struct NativeSourceProvider {

    private typealias Attempt = @Sendable () async throws -> ResolvedStream

    /// A same-song candidate with its match tier and
    /// length gap, pooled across catalogs for
    /// cross-verification before it may play.
    struct CrossCandidate: Sendable {
        let song: Song
        let tier: Int
        let diff: Int
    }

    /// Why a route failed, classified so policy can differ:
    /// deterministic song problems (not carried, preview
    /// only) are negative-cached and never retried or counted
    /// against the line; upstream faults and rate limits feed
    /// the per-host circuit breaker instead.
    enum FailureKind: Sendable {
        case timeout, rateLimited, upstream, notFound, preview, busy, unknown
        /// 403: the address, headers or risk control refused,
        /// not the song. Transient for negative-cache
        /// purposes (a fresh address may play at once), but
        /// not an upstream fault either, so it never counts
        /// against the host in the circuit breaker.
        case forbidden
        var isDeterministic: Bool { self == .notFound || self == .preview }
        var countsAgainstLine: Bool {
            self == .upstream || self == .rateLimited || self == .timeout
        }
    }

    struct Failure: LocalizedError {
        let message: String
        var kind: FailureKind = .unknown
        var deterministic: Bool { kind.isDeterministic }
        var errorDescription: String? { message }
    }

    private static func miss(
        _ message: String, kind: FailureKind = .unknown
    ) -> Failure {
        Failure(message: message, kind: kind)
    }

    static func isDeterministic(_ error: Error) -> Bool {
        (error as? Failure)?.deterministic ?? false
    }

    static func failureKind(_ error: Error) -> FailureKind {
        (error as? Failure)?.kind ?? .unknown
    }

    /// The one error a multi-route race reports. A
    /// deterministic refusal (not carried, preview only) is
    /// only reported when every route refused that way:
    /// if any route failed transiently (timeout, upstream,
    /// rate limit), that transient error wins, so the song
    /// is never negative-cached or identity-evicted on the
    /// strength of one route's refusal while another route
    /// might answer on retry. Cancellation outranks both.
    private static func combinedFailure(_ errors: [Error]) -> Error {
        if errors.contains(where: { $0 is CancellationError }) {
            return CancellationError()
        }
        if let transient = errors.last(where: {
            !isDeterministic($0)
        }) {
            return transient
        }
        return errors.last
            ?? miss("这首歌暂时放不了，稍后再试")
    }

    /// One resolve, one deadline: whichever line is still
    /// hanging when the budget runs out is cancelled and the
    /// failure surfaces, instead of serial timeouts stacking
    /// into half a minute of silence.
    private static func withBudget(
        _ attempt: @escaping Attempt
    ) async throws -> ResolvedStream {
        let budgetMS = NativeSourceConfig.current.resolveBudgetMS
        // Unstructured race, not a task group: a group
        // waits for every child on exit, so a loser that
        // ignores cancellation (a script continuation)
        // held the winner hostage until its own timeout.
        // Here the first answer resumes at once and the
        // losers are cancelled without being awaited.
        let box = RaceBox<ResolvedStream>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                box.begin(cont)
                box.add(Task {
                    guard !Task.isCancelled else { return }
                    do { box.finish(.success(try await attempt())) }
                    catch { box.finish(.failure(error)) }
                })
                box.add(Task {
                    try? await Task.sleep(
                        nanoseconds: UInt64(max(budgetMS, 1)) * 1_000_000)
                    if !Task.isCancelled {
                        box.finish(.failure(miss(
                            "等太久了，换个网络或稍后再试",
                            kind: .timeout)))
                    }
                })
            }
        } onCancel: {
            box.finish(.failure(CancellationError()))
        }
    }

    /// First-answer race state: resumes exactly once,
    /// cancels the losers, never waits for them. A finish
    /// that lands before the continuation is installed
    /// (cancellation of an already-cancelled task fires
    /// first) is remembered and delivered on install
    /// instead of being dropped, which used to hang the
    /// continuation until some loser timed out.
    private final class RaceBox<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var cont: CheckedContinuation<T, Error>?
        private var pending: Result<T, Error>?
        private var tasks: [Task<Void, Never>] = []
        private var done = false
        func begin(_ cont: CheckedContinuation<T, Error>) {
            lock.lock()
            if let pending {
                self.pending = nil
                lock.unlock()
                cont.resume(with: pending)
                return
            }
            self.cont = cont
            lock.unlock()
        }
        func add(_ task: Task<Void, Never>) {
            lock.lock()
            if done { lock.unlock(); task.cancel(); return }
            tasks.append(task); lock.unlock()
        }
        func finish(_ result: Result<T, Error>) {
            lock.lock()
            guard !done else { lock.unlock(); return }
            done = true
            let losers = tasks; tasks = []
            let waiting = cont; cont = nil
            if waiting == nil { pending = result }
            lock.unlock()
            losers.forEach { $0.cancel() }
            waiting?.resume(with: result)
        }
        var isDone: Bool {
            lock.lock(); defer { lock.unlock() }; return done
        }
    }

    // MARK: - Provider entry

    func resolve(song: Song, token: String = "flac24bit", fresh: Bool = false) async throws -> URL {
        try await resolveDetailed(song: song, token: token, fresh: fresh).url
    }

    /// Concurrent resolves of the same song at the same tier
    /// share one in-flight task: prefetch, recovery and a
    /// manual tap landing together must not triple the
    /// requests against the same upstreams.
    private actor ResolveGate {
        static let shared = ResolveGate()
        private struct Entry {
            let id: UUID
            let task: Task<ResolvedStream, Error>
            var waiters: Set<UUID>
        }
        private var inFlight: [String: Entry] = [:]
        private var generations: [String: Int] = [:]
        /// A fresh resolve bumps the generation for its base
        /// key: an older task that finishes afterwards may
        /// still return to its own caller, but it must not
        /// write the shared cache over the newer answer.
        func beginGeneration(baseKey: String) -> Int {
            let next = (generations[baseKey] ?? 0) + 1
            generations[baseKey] = next
            return next
        }
        func isCurrent(baseKey: String, generation: Int) -> Bool {
            generations[baseKey] == generation
        }
        /// Waiters share one task, and cancellation is
        /// reference-counted: one waiter leaving (a
        /// prefetch superseded) never kills the resolve a
        /// manual tap is still waiting on, but the last
        /// waiter leaving cancels the shared work instead
        /// of letting it run on against the upstreams.
        /// A cancelled waiter also returns at once rather
        /// than when the shared task happens to finish:
        /// awaiting `task.value` alone is not
        /// cancellation-responsive.
        func run(
            key: String,
            work: @escaping @Sendable () async throws -> ResolvedStream
        ) async throws -> ResolvedStream {
            let waiter = UUID()
            let entryID: UUID
            let task: Task<ResolvedStream, Error>
            if var existing = inFlight[key] {
                existing.waiters.insert(waiter)
                inFlight[key] = existing
                entryID = existing.id
                task = existing.task
            } else {
                task = Task { try await work() }
                entryID = UUID()
                inFlight[key] = Entry(
                    id: entryID, task: task, waiters: [waiter])
            }
            let box = RaceBox<ResolvedStream>()
            box.add(Task {
                do { box.finish(.success(try await task.value)) }
                catch { box.finish(.failure(error)) }
            })
            do {
                let value = try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation {
                        (cont: CheckedContinuation<
                            ResolvedStream, Error>) in
                        box.begin(cont)
                    }
                } onCancel: {
                    box.finish(.failure(CancellationError()))
                    Task {
                        await self.leave(
                            key: key, entryID: entryID,
                            waiter: waiter, cancelIfLast: true)
                    }
                }
                leave(key: key, entryID: entryID,
                      waiter: waiter, cancelIfLast: false)
                return value
            } catch {
                leave(key: key, entryID: entryID,
                      waiter: waiter, cancelIfLast: false)
                throw error
            }
        }

        private func leave(
            key: String, entryID: UUID, waiter: UUID,
            cancelIfLast: Bool
        ) {
            guard var entry = inFlight[key],
                  entry.id == entryID,
                  entry.waiters.remove(waiter) != nil
            else { return }
            if entry.waiters.isEmpty {
                inFlight[key] = nil
                if cancelIfLast { entry.task.cancel() }
            } else {
                inFlight[key] = entry
            }
        }
    }

    private static func cacheKey(
        target: Target, token: String, song: Song
    ) -> String {
        [target.line?.rawValue ?? "cross", target.id ?? "", token,
         song.name, song.artist, song.album,
         versionMarkerSet(song.name)
            .union(albumVersionMarkerSet(song.album))
            .sorted().joined(separator: "+"),
         String(song.durationMS)]
            .map { "\($0.count):\($0)" }
            .joined(separator: "|")
    }

    func resolveDetailed(
        song: Song, token: String = "flac24bit", fresh: Bool = false
    ) async throws -> ResolvedStream {
        if song.hasLocalFile, let local = song.localFileURL {
            return ResolvedStream(
                url: local, source: "local", actualToken: token)
        }
        let target = Self.target(for: song)
        let cacheKey = Self.cacheKey(target: target, token: token, song: song)
        // Recovery after a mid-song drop must not reuse the same
        // address that just died (expired token / dead CDN node):
        // fresh skips the cache read and overwrites the entry.
        if !fresh, let cached = await NativeSourceCache.shared.value(for: cacheKey) {
            // Entries cached before the honesty cap (or by
            // a route that over-claimed) are re-capped on
            // the way out, never replayed as labelled.
            return Self.honestStream(cached, selected: token)
        }
        // A deterministic refusal (no line carries it, preview
        // only at this tier) is remembered briefly so repeat
        // taps and prefetch do not re-ask every upstream.
        if !fresh,
           let negative = await NativeSourceCache.shared.negative(for: cacheKey) {
            throw Self.miss(negative, kind: .notFound)
        }
        return try await ResolveGate.shared.run(
            key: cacheKey + (fresh ? "|fresh" : "")
        ) {
            try Task.checkCancellation()
            let generation = await ResolveGate.shared
                .beginGeneration(baseKey: cacheKey)
            let configVersion = NativeSourceConfig.current.version
            do {
                var stream = try await Self.withBudget {
                    try await Self.resolveURL(line: target.line, id: target.id, token: token, mediaMid: target.mediaMid, numericID: target.numericID, contentID: target.contentID, name: song.name, artist: song.artist, durationMS: song.durationMS, imported: song.platform == .spotify || song.platform == .youtube, album: song.album, cover: song.cover, fresh: fresh)
                }
                // Final honesty cap: no route reports above
                // the picked tier or above its measured rate.
                // A proven master keeps its tier only when
                // master was the tier picked; a script (or
                // any other route) merely claiming master
                // or Hi-Res without a measurement is capped
                // down here, on every path.
                stream = Self.honestStream(stream, selected: token)
                // A downgrade is cached only under the tier it
                // really is. Caching it under the requested
                // tier too meant a master request kept hitting
                // the 320k answer for eight minutes and never
                // retried the master line.
                // Only the newest resolve for this song may
                // write the shared cache, and only under the
                // configuration it started with: an older task
                // finishing late must not resurrect its
                // address over a fresher one.
                if !Task.isCancelled,
                   await ResolveGate.shared.isCurrent(
                    baseKey: cacheKey, generation: generation),
                   NativeSourceConfig.current.version == configVersion {
                    if stream.actualToken == token {
                        await NativeSourceCache.shared.store(stream, for: cacheKey)
                    } else {
                        let actualKey = Self.cacheKey(
                            target: target, token: stream.actualToken, song: song)
                        await NativeSourceCache.shared.store(stream, for: actualKey)
                    }
                }
                return stream
            } catch {
                // A cancelled resolve owns no cache state:
                // it must not evict a good entry or
                // negative-cache a song nobody refused.
                if !(error is CancellationError),
                   !Task.isCancelled,
                   await ResolveGate.shared.isCurrent(
                    baseKey: cacheKey, generation: generation) {
                    // A failed fresh resolve must not leave
                    // the old dead address cached.
                    await NativeSourceCache.shared.remove(for: cacheKey)
                    if Self.isDeterministic(error) {
                        await NativeSourceCache.shared.storeNegative(
                            error.localizedDescription, for: cacheKey)
                    }
                }
                throw error
            }
        }
    }

    /// Same-song search only, skipping the track's own line
    /// and its own handle, so a source switch or a recovery
    /// really lands on a different stream.
    func resolveCross(song: Song, token: String) async throws -> URL {
        try await resolveCrossDetailed(song: song, token: token).url
    }

    func resolveCrossDetailed(
        song: Song, token: String
    ) async throws -> ResolvedStream {
        let target = Self.target(for: song)
        let key = "cross|" + Self.cacheKey(
            target: target, token: token, song: song)
        return try await ResolveGate.shared.run(key: key) {
            try Task.checkCancellation()
            let stream = try await Self.withBudget {
                try await Self.crossResolve(
                    name: song.name, artist: song.artist,
                    durationMS: song.durationMS, token: token,
                    album: song.album,
                    imported: song.platform == .spotify || song.platform == .youtube,
                    excludeLine: target.line, excludeHandle: target.id)
            }
            return Self.honestStream(stream, selected: token)
        }
    }

    /// The playing item died (403 / expired address): every
    /// cached address for this song is suspect, drop them so
    /// the recovery resolve cannot hand the corpse back.
    func invalidateCache(song: Song) {
        let target = Self.target(for: song)
        // Captured now, not when the actor gets to it: a
        // recovery resolve that stores a fresh address in
        // the meantime must not have it deleted by this
        // invalidation landing late.
        let before = Date()
        Task {
            await NativeSourceCache.shared.removeMatching(
                line: target.line?.rawValue, id: target.id,
                name: song.name, artist: song.artist,
                durationSeconds: song.durationMS / 1000,
                before: before)
        }
    }

    /// A manual tap is the listener saying "try again now":
    /// failure memory (negative entries, host cooldowns)
    /// clears so a line that recovered gets its turn at once
    /// instead of serving out a cooldown from an old outage.
    /// Awaited by the manual start before it resolves:
    /// fire-and-forget clearing raced the resolve, which
    /// could read the negative entry or cooldown before
    /// the clear landed and refuse the tap it was meant
    /// to free.
    func clearFailureMemory() async {
        await NativeSourceCache.shared.clearNegative()
        await HostGate.shared.clearCooldowns()
    }

    /// Which line serves this track, and the handle it is asked with.
    /// No line means the same-song search is the only route.
    private struct Target {
        let line: NativeLine?
        let id: String?
        let mediaMid: String?
        let numericID: String?
        var contentID: String? = nil
    }

    private static func target(for song: Song) -> Target {
        switch song.platform {
        case .qq: return Target(line: .tx, id: song.handle, mediaMid: song.mediaMid, numericID: song.numericID)
        case .kugou: return Target(line: .kg, id: song.handle.uppercased(), mediaMid: nil, numericID: nil)
        case .qishui: return Target(line: .qs, id: song.handle, mediaMid: nil, numericID: nil)
        case .bodian: return Target(line: .bd, id: song.handle, mediaMid: nil, numericID: nil)
        case .kuwo: return Target(line: .kw, id: song.handle, mediaMid: nil, numericID: nil)
        case .migu: return Target(line: .mg, id: song.handle, mediaMid: nil, numericID: nil, contentID: song.contentID)
        case .spotify, .youtube: return Target(line: nil, id: nil, mediaMid: nil, numericID: nil)
        case .netease: return Target(line: .wy, id: song.handle, mediaMid: nil, numericID: nil)
        case .local, .appleMusic: return Target(line: nil, id: nil, mediaMid: nil, numericID: nil)
        }
    }

    // MARK: - Line dispatch

    private static func resolveURL(
        line: NativeLine?, id: String?, token: String,
        mediaMid: String?, numericID: String?, contentID: String?,
        name: String, artist: String, durationMS: Int, imported: Bool = false,
        album: String = "", nativeOnly: Bool = false,
        cover: String? = nil, fresh: Bool = false
    ) async throws -> ResolvedStream {
        let config = NativeSourceConfig.current
        guard let line, let id, !id.isEmpty, config.isEnabled(line.rawValue) else {
            // No native handle/line: same-song catalog
            // search is the only route, as in build 191.
            var attempts: [Attempt] = []
            if config.isEnabled("cross"), !name.isEmpty {
                attempts.append {
                    try await crossResolve(
                        name: name, artist: artist, durationMS: durationMS,
                        token: token, album: album, imported: imported)
                }
            }
            guard !attempts.isEmpty else {
                throw miss("这首歌暂时放不了，稍后再试")
            }
            return try await raceTiered(attempts, wantedToken: token)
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
        // The native line leads. The same-song search joins
        // after a delay learned from this line's past latency,
        // or at once when the native line fails.
        // The track's own handle is excluded from the search
        // so the race never duplicates the native request.
        if !nativeOnly, !name.isEmpty, config.isEnabled("cross") {
            if token == "master" {
                // Same exact-handle rule as every tier:
                // the backup warms up behind the native
                // line but never beats it on speed.
                return try await preferred(
                    native,
                    backup: { try await crossResolve(
                        name: name, artist: artist,
                        durationMS: durationMS, token: token,
                        album: album, imported: imported,
                        excludeLine: line, excludeHandle: id) },
                    delayMS: NativeLineStats.hedgeDelay(
                        line: line, base: config.crossHedgeMS),
                    wantedToken: token)
            }
            return try await preferred(
                native,
                backup: { try await crossResolve(
                    name: name, artist: artist, durationMS: durationMS,
                    token: token, album: album, imported: imported,
                    excludeLine: line, excludeHandle: id) },
                delayMS: NativeLineStats.hedgeDelay(
                    line: line, base: min(config.crossHedgeMS, config.hedgeNormalMS)),
                wantedToken: token)
        }
        return try await native()
    }

    /// What a route can actually serve. A route that cannot
    /// reach the picked tier never leads the race as if it
    /// could; it hedges behind as an explicit downgrade
    /// backup, and its result reports its real tier.
    private static func routeMaxToken(_ route: String) -> String {
        switch route {
        case "meting": return "320k"
        default: return "master"
        }
    }

    private static func tokenRank(_ token: String) -> Int {
        ["128k": 0, "320k": 1, "flac": 2, "flac24bit": 3, "master": 4][token] ?? 1
    }

    /// The tier a race may hold a low answer for: never
    /// above what its routes can actually serve, or every
    /// answer waits out the window for a tier that cannot
    /// arrive.
    private static func cappedWanted(
        _ token: String, ceiling: String
    ) -> String {
        tokenRank(token) > tokenRank(ceiling) ? ceiling : token
    }

    static func routeCanServe(_ route: String, token: String) -> Bool {
        tokenRank(routeMaxToken(route)) >= tokenRank(token)
    }

    /// line one routes in configured order, capability-sorted:
    /// routes that can serve the picked tier lead, the rest
    /// hedge behind as downgrade backups.
    private static func wyAttempts(
        id: String, token: String, durationMS: Int
    ) -> [(route: String, attempt: Attempt)] {
        let config = NativeSourceConfig.current
        let lossless = tokenRank(token) >= tokenRank("flac")
        let order = config.list(
            lossless ? "wyLosslessOrder" : "wyNormalOrder",
            ["parser", "meting", "mirror"])
            .filter { config.isEnabled($0) }
        let routes: [String: Attempt] = [
            "parser": {
                try await parserResolve(
                    platform: "wy", id: id,
                    level: config.tier("parser", token, "lossless"),
                    expectedDurationMS: durationMS)
            },
            "meting": {
                try await metingWy(id: id, durationMS: durationMS)
            },
            "mirror": {
                try await mirrorWy(id: id, token: token, durationMS: durationMS)
            },
        ]
        let capable = order.filter { routeCanServe($0, token: token) }
        let backup = order.filter { !routeCanServe($0, token: token) }
        return (capable + backup).compactMap { route in
            routes[route].map { (route, $0) }
        }
    }

    private static func wyResolve(
        id: String, token: String, durationMS: Int
    ) async throws -> ResolvedStream {
        let config = NativeSourceConfig.current
        let attempts = wyAttempts(id: id, token: token, durationMS: durationMS)
        guard !attempts.isEmpty else { throw miss("这首歌暂时放不了，稍后再试") }
        if token == "master" {
            // Master first; lossless routes hedge behind it.
            // For many paid songs the parser only returns a
            // preview at every level, while a backup route
            // still gives the full stream.
            let masterLevel = config.tier("parser", "master", "jymaster")
            let master: Attempt = {
                guard config.isEnabled("parser") else {
                    throw miss("这首歌暂时放不了，稍后再试")
                }
                return try await parserResolve(
                    platform: "wy", id: id, level: masterLevel,
                    expectedDurationMS: durationMS)
            }
            let rest = attempts.filter { $0.route != "parser" }
                .map { $0.attempt }
            let losslessParser: Attempt = {
                guard config.isEnabled("parser") else {
                    throw miss("这首歌暂时放不了，稍后再试")
                }
                return try await parserResolve(
                    platform: "wy", id: id,
                    level: config.tier("parser", "flac", "lossless"),
                    expectedDurationMS: durationMS)
            }
            // Tiered, not first-wins: the lossless backup
            // is held for the master answer instead of
            // beating it on speed alone.
            return try await raceTiered([
                master,
                {
                    try await Task.sleep(nanoseconds:
                        UInt64(max(config.wyLosslessHedgeMS, 0)) * 1_000_000)
                    return try await raceTiered(
                        [losslessParser] + rest,
                        wantedToken: "flac")
                },
            ], wantedToken: token)
        }
        let lossless = tokenRank(token) >= tokenRank("flac")
        return try await hedgedChain(
            attempts.map { $0.attempt },
            // The fast hedge setting can only bring the
            // backup earlier, never delay it further.
            delayMS: lossless
                ? config.wyLosslessHedgeMS
                : min(config.wyMirrorHedgeMS, config.hedgeFastMS),
            wantedToken: cappedWanted(token, ceiling: "flac"))
    }

    private static func nativeURL(
        line: NativeLine, id: String, token: String,
        mediaMid: String?, numericID: String?, contentID: String?,
        name: String, artist: String, durationMS: Int
    ) async throws -> ResolvedStream {
        // A switched-off line stays off on every path,
        // including remembered and searched candidates that
        // reach this dispatch without the entry check.
        guard NativeSourceConfig.current.isEnabled(line.rawValue) else {
            throw miss("这首歌暂时放不了，稍后再试")
        }
        switch line {
        case .wy:
            return try await wyResolve(id: id, token: token, durationMS: durationMS)
        case .tx:
            return try await qqResolve(
                songmid: id, mediaMid: mediaMid, numericID: numericID,
                token: token, durationMS: durationMS)
        case .kg:
            let config = NativeSourceConfig.current
            guard config.isEnabled("parser") else { throw miss("这首歌暂时放不了，稍后再试") }
            if token == "master" {
                return try await raceTiered([
                    { try await parserResolve(platform: "kg", id: id.uppercased(), level: config.tier("parser", token, "jymaster"), expectedDurationMS: durationMS) },
                    {
                        try await Task.sleep(nanoseconds:
                            UInt64(max(config.wyLosslessHedgeMS, 0)) * 1_000_000)
                        return try await hedgedChain([
                            { try await parserResolve(platform: "kg", id: id.uppercased(), level: config.tier("parser", "flac", "lossless"), expectedDurationMS: durationMS) },
                            { try await parserResolve(platform: "kg", id: id.uppercased(), level: "exhigh", expectedDurationMS: durationMS) },
                            { try await parserResolve(platform: "kg", id: id.uppercased(), level: "standard", expectedDurationMS: durationMS) },
                        ], delayMS: config.wyLosslessHedgeMS,
                            wantedToken: "flac")
                    },
                ], wantedToken: token)
            }
            // A lossless answer can be a preview stub; lower
            // tiers behind it are full streams and must get a
            // turn instead of failing the song. Some songs only
            // answer at standard tier. All tiers hedge in
            // parallel instead of serially stepping down.
            let levels = token == "128k"
                ? ["standard"]
                : token == "320k"
                    ? ["exhigh", "hq", "standard"]
                    : ["lossless", "exhigh", "hq", "standard"]
            return try await hedgedChain(
                levels.map { level in
                    { try await parserResolve(
                        platform: "kg", id: id.uppercased(),
                        level: level, expectedDurationMS: durationMS) }
                },
                delayMS: config.wyLosslessHedgeMS,
                wantedToken: tokenRank(token) >= tokenRank("flac")
                    ? "flac" : token)
        case .kw, .bd:
            // line six shares the line four catalog and its ids, so both
            // lines ask the same resolver.
            return try await kuwoResolve(
                rid: id, token: token, durationMS: durationMS)
        case .qs:
            return try await qishuiResolve(
                trackID: id, token: token,
                name: name, artist: artist, durationMS: durationMS)
        case .mg:
            return try await miguResolve(
                copyrightID: id, token: token, contentID: contentID,
                durationMS: durationMS)
        }
    }

    // MARK: - Racing

    /// Parallel race: the first success wins, the rest are cancelled.
    private static func raceFirst(_ attempts: [Attempt]) async throws -> ResolvedStream {
        try await raceFirstValue(attempts)
    }

    private static func raceFirstValue<T: Sendable>(
        _ attempts: [@Sendable () async throws -> T]
    ) async throws -> T {
        guard !attempts.isEmpty else { throw miss("这首歌暂时放不了，稍后再试") }
        // Unstructured: first success resumes at once.
        // A task group waits for cancelled losers on exit,
        // so a slow route held the winner hostage.
        // Cancellation finishes the race itself instead of
        // only cancelling the attempts: a loser that
        // ignores cancellation (a script continuation)
        // used to leave this continuation suspended until
        // its own timeout, long after the listener had
        // moved on. A finish before the continuation is
        // installed is remembered, not dropped.
        let lock = NSLock()
        var done = false
        var cont: CheckedContinuation<T, Error>?
        var pending: Result<T, Error>?
        var errors: [Error] = []
        var tasks: [Task<Void, Never>] = []
        func finish(_ result: Result<T, Error>) {
            lock.lock()
            guard !done else { lock.unlock(); return }
            done = true
            let losers = tasks; tasks = []
            let waiting = cont; cont = nil
            if waiting == nil { pending = result }
            lock.unlock()
            losers.forEach { $0.cancel() }
            waiting?.resume(with: result)
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<T, Error>) in
                lock.lock()
                if let pending {
                    lock.unlock()
                    continuation.resume(with: pending)
                    return
                }
                cont = continuation
                lock.unlock()
                for attempt in attempts {
                    let task = Task {
                        guard !Task.isCancelled else { return }
                        do { finish(.success(try await attempt())) }
                        catch {
                            lock.lock()
                            errors.append(error)
                            let all = errors.count >= attempts.count
                            let collected = errors
                            lock.unlock()
                            if all {
                                finish(.failure(
                                    combinedFailure(collected)))
                            }
                        }
                    }
                    lock.lock()
                    if done { lock.unlock(); task.cancel() }
                    else { tasks.append(task); lock.unlock() }
                }
            }
        } onCancel: {
            finish(.failure(CancellationError()))
        }
    }

    /// Catalog race: candidates already passed strict
    /// matching, so match tier does not hold a playable
    /// address; only a below-tier address waits the short
    /// tier window (see raceTiered) for a full-tier one
    /// from another catalog.
    private static func raceByMatchTier(
        _ attempts: [Attempt], wantedToken: String
    ) async throws -> ResolvedStream {
        try await raceTiered(attempts, wantedToken: wantedToken)
    }

    /// The native line gets a head start so a faster but
    /// lower-tier same-song match cannot beat it. The backup
    /// starts when the delay expires, the native line
    /// fails, or the native line answers below the picked
    /// tier (then it is held for the short tier window
    /// while the backup gets its chance at full tier, and
    /// vice versa). When both fail, the combined error
    /// follows the negative-cache rule: deterministic only
    /// if both refused deterministically.
    private static func preferred(
        _ native: @escaping Attempt, backup: @escaping Attempt,
        delayMS: Int, wantedToken: String
    ) async throws -> ResolvedStream {
        let box = RaceBox<ResolvedStream>()
        let wantedRank = tokenRank(wantedToken)
        let stateLock = NSLock()
        var backupStarted = false
        var nativeError: Error?
        var backupError: Error?
        var held: ResolvedStream?
        var holdTimerStarted = false
        let startedAt = Date()
        func startHoldTimer() {
            stateLock.lock()
            guard !holdTimerStarted, held != nil else {
                stateLock.unlock(); return
            }
            holdTimerStarted = true
            stateLock.unlock()
            box.add(Task {
                // Native silence deadline: long enough for
                // a slow exact answer, short enough that a
                // hung line does not eat the whole budget.
                let remaining = 5.0
                    - Date().timeIntervalSince(startedAt)
                try? await Task.sleep(nanoseconds: UInt64(
                    max(remaining, 0) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                stateLock.lock()
                let release = held
                stateLock.unlock()
                if let release { box.finish(.success(release)) }
            })
        }
        func offer(_ stream: ResolvedStream, isNative: Bool) {
            _ = wantedRank
            if isNative {
                // The tapped entry's own handle is the
                // recording by definition; it wins the
                // moment it answers, at whatever tier.
                box.finish(.success(stream))
                return
            }
            // A same-song backup is an inference, however
            // strict: it used to win on speed while the
            // exact handle was still answering, and a
            // same-metadata different take played instead
            // of the tapped song. It is held until the
            // native line fails, or stays silent past the
            // deadline below and is presumed hung.
            stateLock.lock()
            if nativeError != nil {
                stateLock.unlock()
                box.finish(.success(stream))
                return
            }
            held = stream
            stateLock.unlock()
            startHoldTimer()
        }
        func fail(_ error: Error, isNative: Bool) {
            stateLock.lock()
            if isNative { nativeError = error }
            else { backupError = error }
            let other = isNative ? backupError : nativeError
            let release = held
            stateLock.unlock()
            if let release {
                // A playable address is already in hand;
                // the other side failing releases it now.
                box.finish(.success(release))
            } else if let other {
                box.finish(.failure(
                    combinedFailure([error, other])))
            } else if isNative {
                startBackup()
            }
        }
        func startBackup() {
            stateLock.lock()
            guard !backupStarted, !box.isDone else {
                stateLock.unlock(); return
            }
            backupStarted = true
            stateLock.unlock()
            box.add(Task {
                guard !Task.isCancelled else { return }
                do { offer(try await backup(), isNative: false) }
                catch { fail(error, isNative: false) }
            })
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                box.begin(cont)
                box.add(Task {
                    guard !Task.isCancelled else { return }
                    do { offer(try await native(), isNative: true) }
                    catch { fail(error, isNative: true) }
                })
                box.add(Task {
                    try? await Task.sleep(
                        nanoseconds: UInt64(max(delayMS, 0)) * 1_000_000)
                    if !Task.isCancelled { startBackup() }
                })
            }
        } onCancel: {
            box.finish(.failure(CancellationError()))
        }
    }

    /// Tiered race over routes that can all serve the
    /// picked tier: a full-tier address wins at once; a
    /// below-tier address that lands first is held for a
    /// short 300 ms window so a full-tier answer already
    /// in flight can still beat it, then released. The
    /// hold ends early when every other route has failed,
    /// and a better below-tier address replaces the held
    /// one without extending the window. Cancellation
    /// finishes the race at once, as in raceFirstValue.
    private static func raceTiered(
        _ attempts: [Attempt], wantedToken: String? = nil
    ) async throws -> ResolvedStream {
        guard let wantedToken, attempts.count > 1,
              tokenRank(wantedToken) > 0 else {
            return try await raceFirst(attempts)
        }
        let wantedRank = tokenRank(wantedToken)
        let lock = NSLock()
        var done = false
        var cont: CheckedContinuation<ResolvedStream, Error>?
        var pending: Result<ResolvedStream, Error>?
        var tasks: [Task<Void, Never>] = []
        var errors: [Error] = []
        var held: ResolvedStream?
        var holdTimerStarted = false
        func finish(_ result: Result<ResolvedStream, Error>) {
            lock.lock()
            guard !done else { lock.unlock(); return }
            done = true
            let losers = tasks; tasks = []
            let waiting = cont; cont = nil
            if waiting == nil { pending = result }
            lock.unlock()
            losers.forEach { $0.cancel() }
            waiting?.resume(with: result)
        }
        func offer(_ stream: ResolvedStream) {
            _ = wantedRank
            finish(.success(stream))
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<
                    ResolvedStream, Error>) in
                lock.lock()
                if let pending {
                    lock.unlock()
                    continuation.resume(with: pending)
                    return
                }
                cont = continuation
                lock.unlock()
                for attempt in attempts {
                    let task = Task {
                        guard !Task.isCancelled else { return }
                        do { offer(try await attempt()) }
                        catch {
                            lock.lock()
                            errors.append(error)
                            let allFailed =
                                errors.count >= attempts.count
                            let release = held
                            let collected = errors
                            lock.unlock()
                            if allFailed {
                                finish(.failure(
                                    combinedFailure(collected)))
                            } else if let release,
                                      collected.count
                                        >= attempts.count - 1 {
                                // Every other route failed;
                                // the held address is the
                                // answer, no window left.
                                finish(.success(release))
                            }
                        }
                    }
                    lock.lock()
                    if done { lock.unlock(); task.cancel() }
                    else { tasks.append(task); lock.unlock() }
                }
            }
        } onCancel: {
            finish(.failure(CancellationError()))
        }
    }

    /// Ordered attempts, all started at once: staggering
    /// backups behind the lead only helped when the lead
    /// was fast; when it hung, the stagger was dead time
    /// before the backup even asked. A below-tier answer
    /// still waits the short tier window when the caller
    /// names the tier these routes were asked for.
    private static func hedgedChain(
        _ attempts: [Attempt], delayMS: Int,
        wantedToken: String? = nil
    ) async throws -> ResolvedStream {
        try await raceTiered(attempts, wantedToken: wantedToken)
    }

    // MARK: - Preview judgement

    /// One preview rule for every line, by playable-length
    /// ratio first: a stream whose own length, or whose size
    /// at its declared bitrate, covers only part of the song
    /// is a preview. A low-bitrate full song passes — its
    /// ratio is whole even though its bitrate is small.
    static func isPreview(
        bytes: Double?, streamDurationMS: Int?,
        expectedDurationMS: Int, declaredKbps: Double?
    ) -> Bool {
        guard expectedDurationMS > 0 else { return false }
        if let streamDurationMS, streamDurationMS > 0,
           Double(streamDurationMS) < Double(expectedDurationMS) * 0.8 {
            return true
        }
        guard let bytes, bytes > 0 else { return false }
        let impliedKbps = bytes * 8 / Double(expectedDurationMS)
        if let declaredKbps, declaredKbps > 0, declaredKbps <= 320 {
            // Playable seconds at the declared rate, as a
            // share of the song. Declared rates above 320 are
            // tier caps, not actual rates, and are not used.
            return impliedKbps / declaredKbps < 0.75
        }
        return impliedKbps < 40
    }

    /// Size-based floor per requested level. Some routes
    /// carry no duration field, so the playable-ratio check
    /// cannot see a preview stub; its size against the song
    /// length still can. A lossless answer implying under
    /// 256 kbps, or a high-tier answer under 96 kbps, is a
    /// preview or a mislabelled low-rate stream, whatever
    /// the route claims.
    static func belowLevelFloor(
        bytes: Double?, streamDurationMS: Int?,
        expectedDurationMS: Int, level: String
    ) -> Bool {
        let floor: Double
        switch level {
        case "lossless", "jymaster": floor = 256
        case "exhigh", "hq": floor = 96
        default: return false
        }
        guard let bytes, bytes > 0 else { return false }
        let referenceMS = expectedDurationMS > 0
            ? expectedDurationMS : (streamDurationMS ?? 0)
        guard referenceMS > 0 else { return false }
        return bytes * 8 / Double(referenceMS) < floor
    }

    /// One measured-rate ladder for every line: a stream
    /// measuring under the lossless band is never labelled
    /// lossless, whatever tier was asked for or claimed.
    /// Rate alone never proves the top two tiers, so this
    /// ladder stops at lossless.
    static func token(forKbps kbps: Double) -> String {
        if kbps >= 400 { return "flac" }
        if kbps >= 256 { return "320k" }
        return "128k"
    }

    /// The highest tier a measured rate can support. The
    /// 24-bit tier needs a rate an ordinary lossless stream
    /// does not reach; master is never granted by rate.
    static func measuredCeiling(kbps: Int) -> String {
        if kbps >= 1000 { return "flac24bit" }
        return token(forKbps: Double(kbps))
    }

    /// Actual tier, capped three ways and only ever down:
    /// by what the line claimed, by the measured rate when
    /// one was probed, and by the tier the listener picked.
    /// An unmeasured claim stands except master, which rate
    /// alone cannot prove and which therefore falls back to
    /// lossless without its own proof.
    static func cappedActualToken(
        claimed: String, kbps: Int?, selected: String? = nil
    ) -> String {
        var rank = tokenRank(claimed)
        if claimed == "master" {
            rank = tokenRank("flac")
        }
        // Hi-Res is a measurement, not a label: a 24-bit
        // claim with no probed rate behind it (a script
        // saying "hires", a probe that timed out) reports
        // as plain lossless until a rate proves more.
        if claimed == "flac24bit", (kbps ?? 0) <= 0 {
            rank = min(rank, tokenRank("flac"))
        }
        if let kbps, kbps > 0 {
            rank = min(rank, tokenRank(measuredCeiling(kbps: kbps)))
        }
        if let selected {
            rank = min(rank, tokenRank(selected))
        }
        return ["128k", "320k", "flac", "flac24bit", "master"][rank]
    }

    /// The stream as it may be labelled. Master survives
    /// only from the parser route, the one route that
    /// proves it (master wording plus a measured rate);
    /// every other master claim — an imported script
    /// above all — is capped by measurement like any
    /// other tier, as is an unmeasured Hi-Res claim.
    private static func honestStream(
        _ stream: ResolvedStream, selected: String
    ) -> ResolvedStream {
        if stream.actualToken == "master", selected == "master",
           stream.source.hasPrefix("parser-") {
            return stream
        }
        let capped = cappedActualToken(
            claimed: stream.actualToken, kbps: stream.kbps,
            selected: selected)
        guard capped != stream.actualToken else { return stream }
        return ResolvedStream(
            url: stream.url, source: stream.source,
            actualToken: capped, kbps: stream.kbps,
            matchTier: stream.matchTier)
    }

    /// Rank a stream may compete at in a tiered race: the
    /// honest tier, so an unproven master/Hi-Res claim
    /// cannot beat a real lossless address on label alone.
    private static func honestRank(_ stream: ResolvedStream) -> Int {
        if stream.actualToken == "master",
           stream.source.hasPrefix("parser-") {
            return tokenRank("master")
        }
        return tokenRank(cappedActualToken(
            claimed: stream.actualToken, kbps: stream.kbps))
    }

    /// Measured rate from a probed total size over the known
    /// song length. A declared size or a declared duration
    /// is a claim, not a measurement, and never feeds this.
    static func measuredKbps(
        totalBytes: Double?, durationMS: Int
    ) -> Int? {
        guard let totalBytes, totalBytes > 0, durationMS > 0
        else { return nil }
        return Int(totalBytes * 8 / Double(durationMS))
    }

    /// Whether a quality label really says master, on word
    /// boundaries: a remaster label contains the letters
    /// but is a different claim and never counts.
    static func qualitySaysMaster(_ quality: String) -> Bool {
        let lowered = quality.lowercased()
        if lowered.contains("母带") { return true }
        return lowered.range(
            of: "(?<![a-z])(jy)?master(?![a-z])",
            options: .regularExpression) != nil
    }

    // MARK: - line one lines

    /// Backup line by line one song id: answers with a redirect
    /// straight to the official CDN (verified 2026-12-21:
    /// 302 to a full 320k stream). It cannot serve lossless,
    /// so capability ordering only ever hedges it behind the
    /// parser as a playable downgrade, never as the lead.
    private static func metingWy(
        id: String, durationMS: Int = 0
    ) async throws -> ResolvedStream {
        let config = NativeSourceConfig.current
        let url = try makeURL(
            config.endpoint("meting", "https://api.qijieya.cn/meting/"),
            [("server", "netease"), ("type", "url"), ("id", id)]
                + config.extraQuery("meting"))
        let location = try await fetchRedirect(
            url,
            headers: config.mergedHeaders("meting", [
                "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
            ]),
            timeout: config.timeout("meting", 6))
        guard let resolved = httpsURL(location) else {
            throw miss("这首歌暂时放不了，稍后再试", kind: .notFound)
        }
        let total = try await verified(
            resolved, expectedDurationMS: durationMS)
        // No probed size means no measured rate; the route
        // ceiling is the claim and no rate is invented.
        let kbps = measuredKbps(
            totalBytes: total, durationMS: durationMS)
        return ResolvedStream(
            url: resolved, source: "meting",
            actualToken: cappedActualToken(
                claimed: "320k", kbps: kbps),
            kbps: kbps)
    }

    /// Mirror line by line one song id. The tier ladder races
    /// in parallel with a hold for the higher tier instead of
    /// serially retrying each rung; a deterministic refusal
    /// (preview, no address, dead host) is never retried.
    /// This host is unreachable from the mainland and sits
    /// last in the order; it only wins when the mainland
    /// routes have already missed.
    private static func mirrorWy(
        id: String, token: String = "320k", durationMS: Int = 0
    ) async throws -> ResolvedStream {
        let config = NativeSourceConfig.current
        let wanted = config.tier("mirror", token, "320")
        var ladder: [String] = []
        for br in [wanted, "999", "320", "128"]
        where !ladder.contains(br) {
            if let value = Int(br), let cap = Int(wanted), value > cap {
                continue
            }
            ladder.append(br)
        }
        let attempts: [Attempt] = ladder.map { br in
            {
                let url = try makeURL(
                    config.endpoint("mirror", "https://music-api.gdstudio.xyz/api.php"),
                    [("types", "url"), ("source", "netease"), ("id", id),
                     ("br", br)]
                        + config.extraQuery("mirror"))
                let data = try await fetchJSON(
                    url, headers: config.mergedHeaders("mirror", ["User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"]),
                    timeout: config.timeout("mirror", 3))
                guard let address = text(data["url"]),
                      let rate = number(data["br"]), rate >= 96,
                      let resolved = httpsURL(address)
                else {
                    throw miss("这首歌暂时放不了，稍后再试", kind: .notFound)
                }
                if isPreview(
                    bytes: number(data["size"]), streamDurationMS: nil,
                    expectedDurationMS: durationMS, declaredKbps: rate) {
                    throw miss("这首歌只有试听片段，暂时放不了完整版", kind: .preview)
                }
                let total = try await verified(
                    resolved, expectedDurationMS: durationMS,
                    declaredKbps: rate)
                // The declared rate is the tier asked for,
                // not a measurement; the probed total caps
                // what this stream may call itself.
                let kbps = Self.measuredKbps(
                    totalBytes: total, durationMS: durationMS)
                let claimed = br == "999" ? "flac"
                    : br == "320" ? "320k" : "128k"
                return ResolvedStream(
                    url: resolved, source: "mirror",
                    actualToken: Self.cappedActualToken(
                        claimed: claimed, kbps: kbps, selected: token),
                    kbps: kbps)
            }
        }
        return try await raceTiered(
            attempts,
            wantedToken: cappedWanted(token, ceiling: "flac"))
    }

    /// Parser line: a lossless address by line one id or line three
    /// hash, from the mainland hosts, both racing. A preview
    /// answer is refused by playable-length ratio, never
    /// passed off as the full song. One short retry covers a
    /// transient miss on both hosts; a deterministic refusal
    /// is not retried.
    private static func parserResolve(
        platform: String, id: String, level: String = "lossless",
        expectedDurationMS: Int = 0
    ) async throws -> ResolvedStream {
        let config = NativeSourceConfig.current
        let endpointKey = platform == "kg" ? "parserKg" : "parserWy"
        let template = config.endpoint(
            endpointKey,
            platform == "kg"
                ? "https://{host}/music/kg_song_kw.php"
                : "https://{host}/music/wy.php")
        let attempts: [Attempt] = config.list(
            "parserHosts", ["music.haitangw.cc", "musicapi.haitangw.net"]
        ).map { host in
            {
                let url = try makeURL(
                    template.replacingOccurrences(of: "{host}", with: host),
                    [("type", "json"), ("id", id), ("level", level)]
                        + config.extraQuery(endpointKey))
                let data = try await fetchJSON(
                    url, headers: config.mergedHeaders("parser", [
                        "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                    ]),
                    timeout: config.timeout("parser", 6))
                guard number(data["code"]) == 200,
                      let payload = dict(data["data"]),
                      let address = text(payload["url"]),
                      let resolved = httpsURL(address)
                else {
                    throw miss("这首歌暂时放不了，稍后再试", kind: .notFound)
                }
                let streamMS = parseDurationMS(text(payload["duration"]))
                let bytes = parseByteCount(text(payload["size"]))
                let quality = (text(payload["quality"]) ?? "")
                    .lowercased()
                if isPreview(
                    bytes: bytes, streamDurationMS: streamMS,
                    expectedDurationMS: expectedDurationMS,
                    declaredKbps: nil)
                    || Self.belowLevelFloor(
                        bytes: bytes,
                        streamDurationMS: streamMS,
                        expectedDurationMS: expectedDurationMS,
                        level: level) {
                    throw miss("这首歌只有试听片段，暂时放不了完整版", kind: .preview)
                }
                let total = try await verified(
                    resolved, expectedDurationMS: expectedDurationMS)
                // Declared size is a claim, the probed total is
                // the file: a total far below the declaration
                // is a preview wearing full-song metadata.
                if let total, let bytes, bytes > 0,
                   total < bytes * 0.5 {
                    throw miss("这首歌只有试听片段，暂时放不了完整版", kind: .preview)
                }
                // Only the probed total over the known song
                // length measures the rate. A declared size
                // or declared duration is a claim and can
                // prove neither the tier nor master.
                let kbps = Self.measuredKbps(
                    totalBytes: total,
                    durationMS: expectedDurationMS)
                // Master is a label that must be earned twice:
                // the line must say master, and the real file
                // must measure at a master rate over a known
                // full length. An ordinary FLAC measures
                // 700-1000 kbps, so rate alone proved nothing
                // and plain lossless was labelled master. A
                // playable stream that cannot prove master is
                // kept and labelled what it measures as.
                let masterProven = level == "jymaster"
                    && Self.qualitySaysMaster(quality)
                    && expectedDurationMS > 0
                    && (kbps ?? 0) * 1000 >= max(
                        config.number("masterMinBitrate", 400_000),
                        400_000)
                let claimed: String
                switch level {
                case "jymaster", "lossless": claimed = "flac"
                case "exhigh", "hq": claimed = "320k"
                default: claimed = "128k"
                }
                let actualToken = masterProven
                    ? "master"
                    : Self.cappedActualToken(
                        claimed: claimed, kbps: kbps)
                return ResolvedStream(
                    url: resolved, source: "parser-\(platform)",
                    actualToken: actualToken, kbps: kbps)
            }
        }
        // Same level from both hosts, but one host can
        // still prove master where the other only gives
        // lossless: a below-level answer waits the short
        // tier window for the other host.
        let wanted = level == "jymaster" ? "master"
            : level == "lossless" ? "flac"
            : (level == "exhigh" || level == "hq") ? "320k"
            : "128k"
        do {
            return try await raceTiered(
                attempts, wantedToken: wanted)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if isDeterministic(error) { throw error }
            try await Task.sleep(nanoseconds: UInt64(config.number("retryDelayMS", 300)) * 1_000_000)
            return try await raceTiered(
                attempts, wantedToken: wanted)
        }
    }

    /// Durations arrive as "5分19秒", "05:19" or plain seconds
    /// depending on the route; all three parse.
    static func parseDurationMS(_ text: String?) -> Int? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.contains(":") {
            let parts = trimmed.split(separator: ":")
                .compactMap { Double($0) }
            guard parts.count == 2 || parts.count == 3 else { return nil }
            let seconds = parts.reduce(0) { $0 * 60 + $1 }
            return seconds > 0 ? Int(seconds * 1000) : nil
        }
        var seconds = 0
        var found = false
        let pattern = "(\\d+)\\s*(时|分|秒)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        for match in regex.matches(in: trimmed, range: range) {
            guard let valueRange = Range(match.range(at: 1), in: trimmed),
                  let unitRange = Range(match.range(at: 2), in: trimmed),
                  let value = Int(trimmed[valueRange]) else { continue }
            switch trimmed[unitRange] {
            case "时": seconds += value * 3600
            case "分": seconds += value * 60
            default: seconds += value
            }
            found = true
        }
        if found { return seconds > 0 ? seconds * 1000 : nil }
        if let plain = Double(trimmed), plain > 0 {
            // Plain numbers above an hour in milliseconds are
            // already milliseconds; smaller ones are seconds.
            return plain > 3600 ? Int(plain) : Int(plain * 1000)
        }
        return nil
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

    // MARK: - line two lines

    private static var musicu: String {
        NativeSourceConfig.current.endpoint(
            "musicu", "https://u.y.qq.com/cgi-bin/musicu.fcg")
    }

    /// line two: the public line first (it answers for paid songs too), the
    /// official vkey flow hedged behind it as the fallback.
    private static func qqResolve(
        songmid: String, mediaMid: String?, numericID: String?,
        token: String, durationMS: Int = 0
    ) async throws -> ResolvedStream {
        let publicLine: Attempt = {
            if let numericID, !numericID.isEmpty {
                return try await qqPublicResolve(songID: numericID, token: token, durationMS: durationMS)
            }
            if songmid.allSatisfy(\.isNumber) {
                return try await qqPublicResolve(songID: songmid, token: token, durationMS: durationMS)
            }
            guard let detail = try await qqSongDetail(songmid: songmid),
                  !detail.id.isEmpty
            else { throw miss("没查到这首歌的信息，稍后再试") }
            return try await qqPublicResolve(songID: detail.id, token: token, durationMS: durationMS)
        }
        let vkeyLine: Attempt = {
            let guid = String(Int.random(in: 100_000_000...999_999_999))
            let config = NativeSourceConfig.current
            let preferred = config.tier("qqVkey", token, "M800")
            // The ladder never asks above the picked tier:
            // a standard pick must not quietly fetch (and
            // then report) a lossless stream.
            func brRank(_ br: String) -> Int {
                switch br {
                case "RS01": return tokenRank("flac24bit")
                case "F000": return tokenRank("flac")
                case "M800": return tokenRank("320k")
                default: return tokenRank("128k")
                }
            }
            var brs: [String] = []
            for br in [preferred] + config.list(
                "qqVkeyLadder", ["F000", "M800", "M500", "C400"])
            where !brs.contains(br)
                && brRank(br) <= tokenRank(token) {
                brs.append(br)
            }
            if brs.isEmpty { brs = ["M500"] }
            let media = mediaMid ?? songmid
            let attempts: [Attempt] = brs.map { br in
                {
                    guard let url = try await qqVkey(
                        songmid: songmid, mediaMid: media, br: br, guid: guid)
                    else {
                        throw miss("这首歌暂时放不了，稍后再试", kind: .notFound)
                    }
                    let total = try await verified(
                        url, expectedDurationMS: durationMS)
                    let claimed: String
                    switch br {
                    case "RS01": claimed = "flac24bit"
                    case "F000": claimed = "flac"
                    case "M800": claimed = "320k"
                    default: claimed = "128k"
                    }
                    // The file name tier is a claim; the
                    // probed size over the song length caps
                    // it, so the race compares real tiers.
                    let kbps = measuredKbps(
                        totalBytes: total, durationMS: durationMS)
                    return ResolvedStream(
                        url: url, source: "qq-vkey",
                        actualToken: cappedActualToken(
                            claimed: claimed, kbps: kbps,
                            selected: token),
                        kbps: kbps)
                }
            }
            return try await raceTiered(
                attempts,
                wantedToken: cappedWanted(
                    token, ceiling: "flac24bit"))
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
        guard !attempts.isEmpty else { throw miss("这首歌暂时放不了，稍后再试") }
        return try await raceTiered(
            attempts,
            wantedToken: cappedWanted(token, ceiling: "flac24bit"))
    }

    private static func qqPublicResolve(songID: String, token: String, durationMS: Int = 0) async throws -> ResolvedStream {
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
                // Risk control here is intermittent per song
                // and per tier: the same request refused now
                // succeeds seconds later. Spaced retries are
                // part of the route, not an afterthought; a
                // preview answer is the one refusal that is
                // never retried.
                var errors: [Error] = []
                for retry in 0..<3 {
                    if retry > 0 {
                        try await Task.sleep(
                            nanoseconds: UInt64(retry) * 900_000_000)
                    }
                    do {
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
                        else {
                            throw miss(
                                "这首歌暂时放不了，稍后再试",
                                kind: .notFound)
                        }
                        let kbps = text(payload["kbps"])
                            .flatMap { Int($0.filter(\.isNumber)) }
                        if let kbps, kbps > 0,
                           kbps < config.number("previewKbps", 40) {
                            throw miss(
                                "这首歌只有试听片段，暂时放不了完整版", kind: .preview)
                        }
                        let total = try await verified(
                            resolved, expectedDurationMS: durationMS,
                            declaredKbps: kbps.map(Double.init))
                        let claimed: String
                        switch quality {
                        case 14: claimed = "flac24bit"
                        case 10: claimed = "flac"
                        case 8: claimed = "320k"
                        default: claimed = "128k"
                        }
                        // A declared rate can only cap, never
                        // prove: the measured rate wins when
                        // probed, the declaration caps when it
                        // admits less than the tier claims.
                        let measured = measuredKbps(
                            totalBytes: total,
                            durationMS: durationMS)
                        let effective = [measured, kbps]
                            .compactMap { $0 }.min()
                        return ResolvedStream(
                            url: resolved, source: "qq-public",
                            actualToken: cappedActualToken(
                                claimed: claimed, kbps: effective,
                                selected: token),
                            kbps: measured ?? kbps)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        if failureKind(error) == .preview {
                            throw error
                        }
                        errors.append(error)
                    }
                }
                throw combinedFailure(errors)
            }
        }
        return try await raceTiered(
            attempts,
            wantedToken: cappedWanted(token, ceiling: "flac24bit"))
    }

    private static func qqSongDetail(
        songmid: String
    ) async throws -> (id: String, mediaMid: String)? {
        // Two detail routes race: the lightweight single-song GET and
        // the musicu POST. Either answering first unblocks the public
        // line instead of serialising behind the slower one.
        let light: @Sendable () async throws -> URL = {
            let config = NativeSourceConfig.current
            let url = try makeURL(
                config.endpoint("qqDetail", "https://c.y.qq.com/v8/fcg-bin/fcg_play_single_song.fcg"),
                [("songmid", songmid), ("format", "json")]
                    + config.extraQuery("qqDetail"))
            let data = try await fetchJSON(
                url,
                headers: config.mergedHeaders(
                    "qqDetail", ["User-Agent": "Mozilla/5.0"]),
                timeout: config.timeout("qqDetail", 6))
            guard let first = array(data["data"]).compactMap({ dict($0) }).first,
                  let songID = text(first["id"]), !songID.isEmpty
            else { throw miss("没查到这首歌的信息，稍后再试") }
            let media = text(dict(first["file"])?["media_mid"]) ?? ""
            // Pack id and media mid into the URL slot the race returns.
            return URL(string: "https://qq-detail.local/\(songID)/\(media)")!
        }
        let heavy: @Sendable () async throws -> URL = {
            guard let detail = try await qqSongDetailMusicu(songmid: songmid),
                  !detail.id.isEmpty
            else { throw miss("没查到这首歌的信息，稍后再试") }
            return URL(string: "https://qq-detail.local/\(detail.id)/\(detail.mediaMid)")!
        }
        let packed = try await raceFirstValue([light, heavy])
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
            body: body, timeout: config.timeout("musicu", 4))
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
            throw miss("这首歌暂时放不了，稍后再试")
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
            ]), timeout: config.timeout("musicu", 4))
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

    // MARK: - line four / line six line

    private static func kuwoResolve(
        rid: String, token: String, durationMS: Int = 0
    ) async throws -> ResolvedStream {
        let config = NativeSourceConfig.current
        guard config.isEnabled("parser") else { throw miss("这首歌暂时放不了，稍后再试") }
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
                            url, headers: config.mergedHeaders("parser", [
                                "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                            ]),
                            timeout: config.timeout("parser", 6))
                        guard number(data["code"]) == 200,
                              let payload = dict(data["data"]),
                              let address = text(payload["url"]),
                              let resolved = httpsURL(address)
                        else {
                            throw miss("这首歌暂时放不了，稍后再试", kind: .notFound)
                        }
                        // Preview check by playable-length
                        // ratio, same rule as every other line.
                        if isPreview(
                            bytes: parseByteCount(text(payload["size"])),
                            streamDurationMS: parseDurationMS(
                                text(payload["duration"])),
                            expectedDurationMS: durationMS,
                            declaredKbps: nil)
                            || Self.belowLevelFloor(
                                bytes: parseByteCount(text(payload["size"])),
                                streamDurationMS: parseDurationMS(
                                    text(payload["duration"])),
                                expectedDurationMS: durationMS,
                                level: level) {
                            throw miss("这首歌只有试听片段，暂时放不了完整版", kind: .preview)
                        }
                        let total = try await verified(
                            resolved, expectedDurationMS: durationMS)
                        let claimed: String
                        switch level {
                        case "lossless": claimed = "flac"
                        case "hq": claimed = "320k"
                        default: claimed = "128k"
                        }
                        let kbps = measuredKbps(
                            totalBytes: total,
                            durationMS: durationMS)
                        return ResolvedStream(
                            url: resolved, source: "parser-kw",
                            actualToken: cappedActualToken(
                                claimed: claimed, kbps: kbps,
                                selected: token),
                            kbps: kbps)
                    }
                }
                return try await raceTiered(
                    attempts,
                    wantedToken: level == "lossless" ? "flac"
                        : level == "hq" ? "320k" : "128k")
            }
        }
        // Tiers hedge in parallel: a tier this song does not
        // carry must not strand it while a lower tier plays.
        func levelRank(_ level: String) -> Int {
            switch level {
            case "lossless": return tokenRank("flac")
            case "hq": return tokenRank("320k")
            default: return tokenRank("128k")
            }
        }
        var levels: [String] = []
        for one in [level, "hq", "standard"]
        where !levels.contains(one)
            && levelRank(one) <= tokenRank(token) {
            levels.append(one)
        }
        if levels.isEmpty { levels = ["standard"] }
        return try await hedgedChain(
            levels.map { attempt(level: $0) },
            delayMS: config.wyLosslessHedgeMS,
            wantedToken: tokenRank(token) >= tokenRank("flac")
                ? "flac" : token)
    }

    // MARK: - line five line

    /// The anonymous endpoint serves a preview range for paid songs.
    /// Only a full-length range is accepted; a preview goes to the
    /// same-song search with the official metadata, never to playback.
    private static func qishuiResolve(
        trackID: String, token: String,
        name: String, artist: String, durationMS: Int
    ) async throws -> ResolvedStream {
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
        // Playable-length ratio is the preview rule here too:
        // a range covering under 80% of the song is a preview.
        if fullMS <= 0 || rangeStart != 0
            || (playableMS > 0 && playableMS < fullMS * 0.8) {
            let metaName = name.isEmpty ? (text(track["name"]) ?? "") : name
            var metaArtist = artist
            if metaArtist.isEmpty,
               let first = array(track["artists"]).compactMap({ dict($0) }).first {
                metaArtist = text(first["name"]) ?? ""
            }
            return try await crossResolve(
                name: metaName, artist: metaArtist,
                durationMS: durationMS > 0 ? durationMS : Int(fullMS),
                token: token, excludeLine: .qs, excludeHandle: trackID)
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
        // Probe advertised stream addresses concurrently so a
        // dead primary CDN does not delay usable backup URLs.
        let candidates: [(url: URL, bitrate: Double)] = sorted.compactMap { entry in
            guard let address = text(entry["main_url"]) ?? text(entry["backup_url"]),
                  address.hasPrefix("https://"),
                  let resolved = URL(string: address) else { return nil }
            let bitrate = number(dict(entry["video_meta"])?["bitrate"]) ?? 0
            return (resolved, bitrate)
        }
        let attempts: [Attempt] = candidates.map { candidate in
            {
                let total = try await verified(
                    candidate.url,
                    expectedDurationMS: durationMS > 0
                        ? durationMS : Int(fullMS),
                    declaredKbps: candidate.bitrate > 0
                        ? candidate.bitrate / 1000 : nil)
                let declared = candidate.bitrate > 0
                    ? Int(candidate.bitrate / 1000) : nil
                let measured = Self.measuredKbps(
                    totalBytes: total,
                    durationMS: durationMS > 0
                        ? durationMS : Int(fullMS))
                let effective = [measured, declared].compactMap { $0 }.min()
                return ResolvedStream(
                    url: candidate.url, source: "qishui",
                    actualToken: Self.cappedActualToken(
                        claimed: "flac", kbps: effective,
                        selected: token),
                    kbps: measured ?? declared)
            }
        }
        guard !attempts.isEmpty else {
            throw miss("这首歌暂时放不了，稍后再试", kind: .notFound)
        }
        return try await raceTiered(
            attempts,
            wantedToken: cappedWanted(token, ceiling: "flac"))
    }

    // MARK: - line seven line

    /// Official listen-url, asked from the wanted tier down: a high
    /// tier that refuses steps down instead of failing the song.
    /// Both ids travel together; the content id used to be
    /// dropped on the floor before this call.
    private static func miguResolve(
        copyrightID: String, token: String, contentID: String?,
        durationMS: Int = 0
    ) async throws -> ResolvedStream {
        let config = NativeSourceConfig.current
        let ladder: [(String, String)] = config.tier(
            "migu", token, "HQ:2,PQ:2"
        ).split(separator: ",").compactMap { entry in
            let parts = entry.split(separator: ":")
            guard parts.count == 2 else { return nil }
            return (String(parts[0]), String(parts[1]))
        }
        func toneRank(_ tone: String) -> Int {
            switch tone {
            case "SQ": return tokenRank("flac")
            case "HQ": return tokenRank("320k")
            default: return tokenRank("128k")
            }
        }
        let cappedLadder = ladder.filter {
            toneRank($0.0) <= tokenRank(token)
        }
        let attempts: [Attempt] = (cappedLadder.isEmpty
            ? [("PQ", "2")] : cappedLadder).map { toneFlag, defaultType in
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
                    timeout: config.timeout("migu", 5),
                    allowErrorStatus: true)
                let payload = dict(data["data"]) ?? [:]
                let address = text(payload["url"]) ?? text(payload["playUrl"])
                    ?? text(payload["listenUrl"]) ?? text(data["url"])
                if let address, let resolved = httpsURL(address) {
                    let total = try await verified(
                        resolved, expectedDurationMS: durationMS)
                    let claimed: String
                    switch toneFlag {
                    case "SQ": claimed = "flac"
                    case "HQ": claimed = "320k"
                    default: claimed = "128k"
                    }
                    let kbps = measuredKbps(
                        totalBytes: total,
                        durationMS: durationMS)
                    return ResolvedStream(
                        url: resolved, source: "migu",
                        actualToken: cappedActualToken(
                            claimed: claimed, kbps: kbps,
                            selected: token),
                        kbps: kbps)
                }
                // The upstream reason is not shown raw: it
                // can carry internal wording or addresses.
                throw miss(
                    "这首歌暂时放不了，稍后再试", kind: .notFound)
            }
        }
        return try await hedgedChain(
            attempts, delayMS: config.crossHedgeMS,
            wantedToken: tokenRank(token) >= tokenRank("flac")
                ? "flac" : token)
    }

    // MARK: - Same-song search

    /// Which match tier a candidate earns, or nil for a
    /// different recording. Tier 1: title + artist agree,
    /// length within tier1. Tier 2: artist exact, length
    /// within tier2. Tier 3: title exact + artist exact +
    /// version words equal, length within tier3 (catalogs
    /// pad and round differently; the old 8 s ceiling
    /// rejected genuine same recordings). Version words must
    /// always agree; identity is never loosened beyond that.
    static func matchTier(
        titleMatches: Bool, artistAgrees: Bool, artistExact: Bool,
        versionMatches: Bool, diffMS: Int?,
        tier1MS: Int, tier2MS: Int, tier3MS: Int
    ) -> Int? {
        guard titleMatches, versionMatches else { return nil }
        guard let diffMS else {
            // Unknown length earns no tier at all: title
            // and artist alone cannot tell a full cut
            // from an edit, so it never substitutes.
            return nil
        }
        // The full credited set must be equal at every
        // tier: a lead-only agreement let a duet stand in
        // for the solo take (and the other way round).
        _ = artistAgrees
        guard artistExact else { return nil }
        if diffMS <= tier1MS { return 1 }
        if diffMS <= tier2MS { return 2 }
        if diffMS <= tier3MS { return 3 }
        return nil
    }

    /// Route keys the same-song search actually runs, in
    /// configured order. All four catalogs are wired; a key
    /// with no route behind it is dropped loudly here rather
    /// than silently never searching that catalog.
    static func crossRouteKeys(
        order: [String], isEnabled: (String) -> Bool
    ) -> [String] {
        let known: Set<String> = ["wy", "tx", "kg", "kw"]
        var seen = Set<String>()
        return order.filter {
            known.contains($0) && isEnabled($0) && seen.insert($0).inserted
        }
    }

    /// Artist names with aliases expanded both ways, so an
    /// English stage name matches the Chinese filing and
    /// the other way round, inside the same-song search too
    /// (it used to apply only to imported playlists).
    static func expandedArtistNames(_ artist: String) -> [String] {
        var names = splitArtists(artist)
        for one in names {
            if let alias = mergedAliases[one.lowercased()] {
                names.append(alias)
            }
            for (english, chinese) in mergedAliases
            where chinese == one {
                names.append(english)
            }
        }
        var seen = Set<String>()
        return names.filter { seen.insert(normalizedTitle($0)).inserted }
    }

    /// The same recording on another catalog: four catalogs
    /// searched in parallel, strict identity rules, three
    /// length tiers. Known identity mappings (song -> each
    /// catalog's handle, remembered for days) race ahead of
    /// the search, and the wider strict net hedges in early
    /// instead of waiting for the first wave to fully die.
    private static func crossResolve(
        name: String, artist: String, durationMS: Int, token: String,
        album: String = "",
        imported: Bool = false,
        excludeLine: NativeLine? = nil, excludeHandle: String? = nil
    ) async throws -> ResolvedStream {
        guard !name.isEmpty else {
            throw miss("没有找到同一首歌", kind: .notFound)
        }
        if imported {
            return try await importedResolve(
                name: name, artist: artist, durationMS: durationMS,
                token: token, album: album)
        }
        let config = NativeSourceConfig.current
        let keyword = artist.isEmpty ? name : "\(name) \(artist)"
        let wantMarkers = versionMarkerSet(name)
            .union(albumVersionMarkerSet(album))
        let tier1MS = config.matchTier1Seconds * 1000
        let tier2MS = config.matchTier2Seconds * 1000
        let tier3MS = config.matchTier3Seconds * 1000
        let wantNames = expandedArtistNames(artist)
            .map(normalizedTitle).filter { !$0.isEmpty }
        let wantPrimary = primaryArtistNames(artist)
        func artistAgrees(_ names: [String]) -> Bool {
            // No artist on the wanted side is no evidence,
            // and any-credited-name agreement let a
            // featured singer stand in for the lead: the
            // primary artist must match on both sides.
            primaryArtistMatches(
                wantPrimary: wantPrimary, wantAll: wantNames,
                candidateNames: names)
        }
        func artistExact(_ names: [String]) -> Bool {
            // Tier 2/3 need the credited sets equal; the
            // primary-artist rule alone earns only tier 1.
            artistSetMatches(wantArtist: artist, candidateNames: names)
        }
        let wantAlbum = album
        func tier(
            title: String, album: String = "", names: [String],
            lengthMS: Int
        ) -> (tier: Int, diff: Int)? {
            let diff: Int? = durationMS > 0 && lengthMS > 0
                ? abs(lengthMS - durationMS) : nil
            guard albumAgrees(
                    candidateAlbum: album, wantAlbum: wantAlbum,
                    title: name),
                  let earned = matchTier(
                titleMatches: sameRecordingTitle(
                    candidate: title, want: name, artist: artist),
                artistAgrees: artistAgrees(names),
                artistExact: artistExact(names),
                versionMatches: candidateMarkerSet(
                    title: title, album: album) == wantMarkers,
                diffMS: diff,
                tier1MS: tier1MS, tier2MS: tier2MS, tier3MS: tier3MS)
            else { return nil }
            return (earned, diff ?? 999_999)
        }
        func excluded(_ line: NativeLine, _ handle: String) -> Bool {
            line == excludeLine
                && handle.lowercased() == (excludeHandle ?? "").lowercased()
        }
        // Candidates from one catalog, best tier first, raced
        // to a verified stream. Discoveries feed the identity
        // cache so the next play skips the search entirely.
        func raceCandidates(
            _ candidates: [CrossCandidate]
        ) async throws -> ResolvedStream {
            guard !candidates.isEmpty else {
                throw miss("没有找到同一首歌", kind: .notFound)
            }
            let sorted = candidates.sorted {
                ($0.tier, $0.diff) < ($1.tier, $1.diff)
            }
            let attempts: [Attempt] = sorted
                .prefix(config.number("crossCandidateLimit", 5))
                .map { candidate in
                    {
                        let target = target(for: candidate.song)
                        guard let line = target.line, let id = target.id,
                              !id.isEmpty
                        else {
                            throw miss("没有找到同一首歌", kind: .notFound)
                        }
                        do {
                            var stream = try await nativeURL(
                                line: line, id: id, token: token,
                                mediaMid: target.mediaMid,
                                numericID: target.numericID,
                                contentID: target.contentID,
                                name: candidate.song.name,
                                artist: candidate.song.artist,
                                durationMS: candidate.song.durationMS)
                            stream.matchTier = candidate.tier
                            // Identity is learned only from a
                            // stream that verified playable,
                            // never from a search listing: an
                            // unverified handle taught the
                            // cache wrong versions that then
                            // resolved directly. A verified
                            // tier-3 match may replace an older
                            // entry; the cache keeps the
                            // stronger tier per line.
                            if !wantNames.isEmpty,
                               !Task.isCancelled {
                                await IdentityCache.shared.remember(
                                    name: name, artist: artist,
                                    durationMS: durationMS,
                                    songs: [candidate.song],
                                    tier: candidate.tier)
                            }
                            return stream
                        } catch {
                            // A remembered handle that now
                            // deterministically refuses is
                            // evicted, so it cannot keep
                            // failing every later play. A
                            // transient fault keeps it.
                            if isDeterministic(error) {
                                await IdentityCache.shared.evict(
                                    name: name, artist: artist,
                                    durationMS: durationMS,
                                    songs: [candidate.song])
                            }
                            throw error
                        }
                    }
                }
            // Best match first, held: a fast tier-3
            // near-miss must not beat a slower exact
            // recording on speed alone.
            return try await raceTiered(attempts, wantedToken: token)
        }

        // Every catalog is asked, and the strict candidates
        // are pooled before any of them may play: a
        // candidate needs another catalog's metadata to
        // confirm the same recording (or exact-album
        // evidence) under crossVerified. Racing catalogs
        // against each other let the fastest catalog's
        // same-metadata different take play unverified.
        func catalogCandidates(
            _ songs: [Song], line: NativeLine
        ) -> [CrossCandidate] {
            songs.compactMap { song in
                guard !excluded(line, song.handle),
                      let earned = tier(
                        title: song.name, album: song.album,
                        names: splitArtists(song.artist),
                        lengthMS: song.durationMS)
                else { return nil }
                return CrossCandidate(song: song, tier: earned.tier, diff: earned.diff)
            }
        }
        let searches: [String: @Sendable () async -> [CrossCandidate]] = [
            "wy": { catalogCandidates(
                (try? await SearchService.netease(keyword)) ?? [],
                line: .wy) },
            "tx": { catalogCandidates(
                (try? await SearchService.qq(keyword)) ?? [],
                line: .tx) },
            "kg": { catalogCandidates(
                (try? await SearchService.kugou(keyword)) ?? [],
                line: .kg) },
            "kw": { catalogCandidates(
                await kuwoSearch(keyword), line: .kw) },
        ]
        let routes = crossRouteKeys(
            order: config.list("crossOrder", ["wy", "tx", "kg", "kw"]),
            isEnabled: { config.isEnabled($0) }
        ).compactMap { searches[$0] }
        // Remembered handles join the same pool and face
        // the same verification; a stale entry that no
        // longer passes the strict rules is evicted.
        let known = await IdentityCache.shared.lookup(
            name: name, artist: artist, durationMS: durationMS)
            .filter { song in
                let target = target(for: song)
                guard let line = target.line, let id = target.id
                else { return false }
                return !excluded(line, id)
            }
        var knownChecked: [CrossCandidate] = []
        var stale: [Song] = []
        for song in known {
            if let earned = tier(
                title: song.name, album: song.album,
                names: splitArtists(song.artist),
                lengthMS: song.durationMS) {
                knownChecked.append(CrossCandidate(song: song, tier: earned.tier, diff: earned.diff))
            } else {
                stale.append(song)
            }
        }
        if !stale.isEmpty {
            await IdentityCache.shared.evict(
                name: name, artist: artist,
                durationMS: durationMS, songs: stale)
        }
        let firstWave: Attempt = {
            guard !routes.isEmpty else {
                throw miss("没有找到同一首歌", kind: .notFound)
            }
            // Gather every catalog's candidates, bounded:
            // a hung catalog must not hold verification
            // hostage past the deadline; what arrived by
            // then is what gets cross-checked.
            enum Gather {
                case candidates([CrossCandidate])
                case deadline
            }
            var pool = knownChecked
            await withTaskGroup(of: Gather.self) { group in
                for search in routes {
                    group.addTask { .candidates(await search()) }
                }
                group.addTask {
                    try? await Task.sleep(
                        nanoseconds: 3_000_000_000)
                    return .deadline
                }
                var remaining = routes.count
                while remaining > 0, let next = await group.next() {
                    switch next {
                    case .candidates(let found):
                        pool.append(contentsOf: found)
                        remaining -= 1
                    case .deadline:
                        group.cancelAll()
                        remaining = 0
                    }
                }
                group.cancelAll()
            }
            try Task.checkCancellation()
            // One entry per catalog handle, best tier kept.
            var best: [String: CrossCandidate] = [:]
            for candidate in pool {
                let key = candidate.song.platform.rawValue
                    + "|" + candidate.song.handle.lowercased()
                if let old = best[key],
                   (old.tier, old.diff) <= (candidate.tier, candidate.diff) {
                    continue
                }
                best[key] = candidate
            }
            let verified = crossVerified(
                Array(best.values), wantName: name,
                wantArtist: artist, wantAlbum: album)
            return try await raceCandidates(verified)
        }
        var waves: [Attempt] = [firstWave]
        // The wider strict net starts behind a short hedge,
        // not after the first wave has fully died: a song the
        // first keywords miss should not pay the whole first
        // wave's timeout before the wider search begins.
        waves.append {
            try await Task.sleep(
                nanoseconds: UInt64(
                    0) * 1_000_000)
            return try await strictCatalogResolve(
                name: name, artist: artist,
                durationMS: durationMS, token: token, album: album,
                excludeLine: excludeLine, excludeHandle: excludeHandle)
        }
        return try await raceByMatchTier(waves, wantedToken: token)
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

    /// Primary-artist agreement: the lead singer must be
    /// on both sides. A duet filed in swapped order still
    /// passes, but a candidate carrying only the featured
    /// singer never substitutes for the lead. All inputs
    /// are normalized names; wantPrimary carries the lead
    /// name plus its aliases.
    static func primaryArtistMatches(
        wantPrimary: [String], wantAll: [String],
        candidateNames: [String]
    ) -> Bool {
        let clean = candidateNames.flatMap(splitArtists)
            .map(normalizedTitle).filter { !$0.isEmpty }
        guard let candidatePrimary = clean.first,
              !wantPrimary.isEmpty else { return false }
        return wantAll.contains(candidatePrimary)
            && clean.contains { wantPrimary.contains($0) }
    }

    /// Canonical credited-name set: aliases fold to one
    /// spelling, so the same singers filed in English on
    /// one catalog and Chinese on another compare equal.
    static func canonicalArtistSet(_ names: [String]) -> Set<String> {
        var out = Set<String>()
        for name in names.flatMap(splitArtists) {
            let normalized = normalizedTitle(name)
            guard !normalized.isEmpty else { continue }
            if let alias = mergedAliases[name.lowercased()] {
                out.insert(normalizedTitle(alias))
            } else {
                out.insert(normalized)
            }
        }
        return out
    }

    /// Tier 2/3 artist rule: the credited sets are equal.
    /// One singer more or fewer is a different credit and
    /// earns no tier beyond the primary-artist tier.
    static func artistSetMatches(
        wantArtist: String, candidateNames: [String]
    ) -> Bool {
        let want = canonicalArtistSet(splitArtists(wantArtist))
        guard !want.isEmpty else { return false }
        return want == canonicalArtistSet(candidateNames)
    }

    /// Lead name plus aliases, normalized.
    static func primaryArtistNames(_ artist: String) -> [String] {
        guard let lead = splitArtists(artist).first else { return [] }
        return expandedArtistNames(lead)
            .map(normalizedTitle).filter { !$0.isEmpty }
    }

    /// Version words that make a different recording.
    static func versionMarkerSet(_ title: String) -> Set<String> {
        let lowered = title.lowercased()
        // English version words match on word boundaries:
        // "Alive" is not a live take, "Discovery" is not a
        // cover. A following Chinese character still counts
        // as a boundary ("Live版").
        func word(_ value: String) -> Bool {
            lowered.range(
                of: "(?<![a-z])" + value + "(?![a-z])",
                options: .regularExpression) != nil
        }
        var markers: Set<String> = []
        if word("live") || lowered.contains("现场")
            || lowered.contains("演唱会") { markers.insert("live") }
        if lowered.contains("翻唱") || word("cover") { markers.insert("cover") }
        // Each version word is its own marker: grouping
        // them let a piano version match a guitar version
        // and a backing track match a muted vocal.
        if lowered.contains("伴奏") { markers.insert("backing-track") }
        if word("instrumental") { markers.insert("instrumental") }
        if lowered.contains("纯音乐") { markers.insert("pure-music") }
        if word("remix") || lowered.contains("混音")
            || lowered.contains("dj版") { markers.insert("remix") }
        if word("acoustic") || lowered.contains("不插电") { markers.insert("acoustic") }
        if word("demo") { markers.insert("demo") }
        if lowered.contains("加速") || lowered.contains("减速") { markers.insert("speed") }
        if word("ktv") || word("karaoke") { markers.insert("ktv") }
        if lowered.contains("伴唱") { markers.insert("backing-vocal") }
        if lowered.contains("消音") || word("off vocal")
            || lowered.contains("去人声") { markers.insert("muted") }
        if lowered.contains("铃声") { markers.insert("ringtone") }
        if lowered.contains("片段") { markers.insert("clip") }
        if lowered.contains("试听") || word("preview") {
            markers.insert("preview")
        }
        if lowered.contains("剪辑") || word("edit") {
            markers.insert("edit")
        }
        if lowered.contains("改编") { markers.insert("rearranged") }
        if lowered.contains("重录") { markers.insert("rerecorded") }
        if lowered.contains("新版") { markers.insert("new-version") }
        if word("remaster") || word("remastered")
            || lowered.contains("重制") || lowered.contains("复刻") {
            markers.insert("remaster")
        }
        if lowered.contains("'s version")
            || lowered.contains("’s version") {
            markers.insert("rerecorded")
        }
        if word("deluxe") || lowered.contains("豪华版") {
            markers.insert("deluxe")
        }
        if word("anniversary") || lowered.contains("周年版") {
            markers.insert("anniversary")
        }
        if lowered.contains("加曲") || word("bonus track") {
            markers.insert("bonus-track")
        }
        for wordText in ["钢琴版", "吉他版", "弦乐版", "合唱版",
                         "独唱版", "男女版", "女声版", "男声版",
                         "童声版", "抖音版", "变调", "升调", "降调"] {
            if lowered.contains(wordText) { markers.insert(wordText) }
        }
        if word("piano") { markers.insert("钢琴版") }
        if word("guitar") { markers.insert("吉他版") }
        if word("sped") || lowered.contains("加速版") {
            markers.insert("sped-up")
        }
        if word("slowed") || word("nightcore") {
            markers.insert("slowed")
        }
        if word("extended") { markers.insert("extended") }
        if word("radio") || lowered.contains("电台版") {
            markers.insert("radio")
        }
        if lowered.contains("完整版") || word("full version") {
            markers.insert("full-version")
        }
        if lowered.contains("专辑版") || word("album version") {
            markers.insert("album-version")
        }
        if lowered.contains("单曲版") || word("single version") {
            markers.insert("single-version")
        }
        if lowered.contains("原版") || word("original version") {
            markers.insert("original-version")
        }
        if lowered.contains("对唱") { markers.insert("duet") }
        for wordText in ["主题曲", "插曲", "片尾曲", "片头曲",
                         "推广曲", "宣传曲"] {
            if lowered.contains(wordText) { markers.insert(wordText) }
        }
        if word("unplugged") { markers.insert("acoustic") }
        if word("stripped") { markers.insert("stripped") }
        if word("explicit") { markers.insert("explicit") }
        if word("clean version") || lowered.contains("洁净版") {
            markers.insert("clean-version")
        }
        if word("lofi") || word("lo-fi") { markers.insert("lofi") }
        if word("8d") { markers.insert("8d") }
        if word("reverb") { markers.insert("reverb") }
        if lowered.contains("剪辑版") { markers.insert("edit") }
        if lowered.contains("节选") { markers.insert("clip") }
        // Language versions are different recordings, each
        // its own marker so a Cantonese take never matches
        // the Mandarin one on title and length alone.
        for wordText in ["粤语版", "国语版", "普通话版", "中文版",
                         "英文版", "英语版", "日语版", "日文版",
                         "韩语版", "韩文版", "闽南语版", "台语版",
                         "客家话版", "藏语版", "维语版", "蒙语版"] {
            if lowered.contains(wordText) { markers.insert(wordText) }
        }
        // Genre and arrangement versions, likewise distinct.
        for wordText in ["摇滚版", "爵士版", "民谣版", "电子版",
                         "说唱版", "古风版", "戏腔版", "京剧版",
                         "国风版", "舞曲版", "慢摇版", "伤感版",
                         "治愈版", "氛围版", "交响版", "管弦版",
                         "二胡版", "古筝版", "萨克斯版", "小提琴版",
                         "大提琴版", "口琴版", "尤克里里版"] {
            if lowered.contains(wordText) { markers.insert(wordText) }
        }
        if word("rap version") { markers.insert("说唱版") }
        if word("jazz version") { markers.insert("爵士版") }
        if word("rock version") { markers.insert("摇滚版") }
        // Speed versions: a stated rate is its own marker,
        // so 0.8x never matches 1.25x or the plain take.
        if lowered.contains("变速版") { markers.insert("speed") }
        if let regex = try? NSRegularExpression(
            pattern: "(\\d+(?:\\.\\d+)?)\\s*倍速") {
            let range = NSRange(lowered.startIndex..., in: lowered)
            for match in regex.matches(in: lowered, range: range) {
                if let valueRange = Range(match.range(at: 1), in: lowered) {
                    markers.insert("speed-" + String(lowered[valueRange]))
                }
            }
        }
        if word("sped up") { markers.insert("sped-up") }
        // Who sings, and how much of the song is voice:
        // chorus, solo, a cappella and voice-only takes
        // differ from the plain recording and each other.
        if lowered.contains("合唱") { markers.insert("chorus") }
        if lowered.contains("独唱") { markers.insert("solo-vocal") }
        if lowered.contains("独奏") { markers.insert("solo-instrument") }
        if lowered.contains("纯享") { markers.insert("pure-enjoy") }
        if lowered.contains("清唱") { markers.insert("a-cappella") }
        if lowered.contains("哼唱") { markers.insert("humming") }
        if lowered.contains("二重唱") { markers.insert("duet") }
        if lowered.contains("齐唱") { markers.insert("chorus") }
        if word("chorus version") { markers.insert("chorus") }
        if word("solo version") { markers.insert("solo-vocal") }
        if word("a cappella") || word("acapella") {
            markers.insert("a-cappella")
        }
        if word("vocal only") || lowered.contains("纯人声") {
            markers.insert("vocal-only")
        }
        for wordText in ["女生版", "男生版", "女版", "男版"] {
            if lowered.contains(wordText) { markers.insert(wordText) }
        }
        return markers
    }

    /// Version words an album name contributes. A live
    /// album files its tracks without a live tag on each
    /// title; without the album side, that take matched
    /// the studio recording. Theme-song and similar filing
    /// tags are not recording types and stay out.
    static func albumVersionMarkerSet(_ album: String) -> Set<String> {
        let filingTags: Set<String> = [
            "主题曲", "插曲", "片尾曲", "片头曲", "推广曲",
            "宣传曲", "explicit", "clean-version",
            // Album filing tags, not recording types: one
            // catalog tags the reissue, another does not.
            "remaster", "deluxe", "anniversary", "bonus-track",
        ]
        return versionMarkerSet(album).subtracting(filingTags)
    }

    /// Album identity for a same-song candidate. When both
    /// sides name an album, the albums must be the same
    /// release: same title, same singers and a length two
    /// seconds apart still described a different album's
    /// take (a re-recording, a compilation edit) often
    /// enough that it played as the wrong version. Filing
    /// tags (single / deluxe / remaster / anniversary /
    /// explicit) are not the release name and strip off;
    /// an album filed under the song's own title is a
    /// single filing and carries no release evidence, and
    /// an unknown album on either side is no evidence
    /// either way.
    static func albumRelease(_ album: String) -> String {
        var value = normalizedTitle(album)
        for tag in ["deluxeedition", "deluxe", "remastered",
                    "remaster", "anniversaryedition",
                    "anniversary", "explicit", "cleanversion",
                    "single", "ep", "豪华版", "重制版", "重制",
                    "周年版", "单曲"] {
            if value.hasSuffix(tag) {
                value = String(value.dropLast(tag.count))
            }
        }
        return value
    }

    static func albumAgrees(
        candidateAlbum: String, wantAlbum: String, title: String
    ) -> Bool {
        let want = albumRelease(wantAlbum)
        let got = albumRelease(candidateAlbum)
        let titleKey = normalizedTitle(
            cleanedImportTitle(title, artist: ""))
        if want.isEmpty || got.isEmpty
            || want == titleKey || got == titleKey {
            return true
        }
        return want == got
    }

    /// Markers a candidate carries from title and album
    /// together, compared against the wanted title markers.
    static func candidateMarkerSet(
        title: String, album: String
    ) -> Set<String> {
        versionMarkerSet(title).union(albumVersionMarkerSet(album))
    }

    /// Cross-catalog verification: a same-song candidate
    /// may play only when another catalog's own metadata
    /// independently describes the same recording — same
    /// cleaned title, same credited set, same version
    /// markers, lengths within two seconds, albums not
    /// disagreeing — or when the candidate carries strong
    /// single-catalog evidence: tier 1, length within one
    /// second, and a named album equal to the wanted
    /// release (not a single filing). One catalog's say-so
    /// alone played same-metadata different takes; two
    /// catalogs agreeing, or an exact album match, is the
    /// confirmation. Candidates are (song, tier, diffMS).
    static func crossVerified(
        _ candidates: [CrossCandidate],
        wantName: String, wantArtist: String, wantAlbum: String
    ) -> [CrossCandidate] {
        func agrees(_ a: Song, _ b: Song) -> Bool {
            guard a.platform != b.platform,
                  a.durationMS > 0, b.durationMS > 0,
                  abs(a.durationMS - b.durationMS) <= 2_000,
                  sameRecordingTitle(
                    candidate: a.name, want: b.name,
                    artist: wantArtist),
                  candidateMarkerSet(title: a.name, album: a.album)
                    == candidateMarkerSet(
                        title: b.name, album: b.album),
                  albumAgrees(
                    candidateAlbum: a.album, wantAlbum: b.album,
                    title: wantName)
            else { return false }
            let setA = canonicalArtistSet(splitArtists(a.artist))
            return !setA.isEmpty
                && setA == canonicalArtistSet(splitArtists(b.artist))
        }
        let wantRelease = albumRelease(wantAlbum)
        let titleKey = normalizedTitle(
            cleanedImportTitle(wantName, artist: ""))
        func strongSingle(
            _ candidate: CrossCandidate
        ) -> Bool {
            candidate.tier == 1 && candidate.diff <= 1_000
                && !wantRelease.isEmpty && wantRelease != titleKey
                && albumRelease(candidate.song.album) == wantRelease
        }
        return candidates.filter { candidate in
            strongSingle(candidate) || candidates.contains {
                agrees(candidate.song, $0.song)
            }
        }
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
    /// one credited artist exact (aliases included), length
    /// within tier3, version words equal. Candidates race;
    /// the video line is the last line.
    private static func strictCatalogResolve(
        name: String, artist: String, durationMS: Int, token: String,
        album: String = "",
        excludeLine: NativeLine? = nil, excludeHandle: String? = nil
    ) async throws -> ResolvedStream {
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
        let wantArtists = expandedArtistNames(artist)
            .map(normalizedTitle).filter { !$0.isEmpty }
        let wantMarkers = versionMarkerSet(name)
            .union(albumVersionMarkerSet(album))
        let tier3MS = config.matchTier3Seconds * 1000
        var errors: [Error] = []
        var tried = Set<String>()
        for keyword in keywords {
            let found = await importedCandidates(keyword: keyword)
            var scored: [(song: Song, diff: Int)] = []
            for candidate in found {
                guard sameRecordingTitle(
                        candidate: candidate.name, want: name, artist: artist),
                      albumAgrees(
                        candidateAlbum: candidate.album,
                        wantAlbum: album, title: name),
                      candidateMarkerSet(
                        title: candidate.name,
                        album: candidate.album) == wantMarkers
                else { continue }
                if wantArtists.isEmpty ||
                   !primaryArtistMatches(
                    wantPrimary: primaryArtistNames(artist),
                    wantAll: wantArtists,
                    candidateNames: [candidate.artist]) {
                    continue
                }
                // Unknown length earns no place in the net.
                guard durationMS > 0, candidate.durationMS > 0
                else { continue }
                let diff = abs(candidate.durationMS - durationMS)
                if diff > tier3MS { continue }
                // The credited sets must be equal at any
                // length gap, same rule as the first wave.
                if !artistSetMatches(
                    wantArtist: artist,
                    candidateNames: [candidate.artist]) {
                    continue
                }
                let candidateTarget = target(for: candidate)
                if let excludeLine, candidateTarget.line == excludeLine,
                   candidateTarget.id?.lowercased()
                    == (excludeHandle ?? "").lowercased() {
                    continue
                }
                let key = "\(candidate.platform.rawValue)|\(candidate.handle)"
                guard tried.insert(key).inserted else { continue }
                scored.append((candidate, diff))
            }
            // Same cross-catalog confirmation as the first
            // wave: an unconfirmed candidate never plays.
            let verifiedKeys = Set(crossVerified(
                scored.map {
                    CrossCandidate(song: $0.song, tier: $0.diff <= 1_000 ? 1 : 2, diff: $0.diff)
                },
                wantName: name, wantArtist: artist,
                wantAlbum: album
            ).map { "\($0.song.platform.rawValue)|\($0.song.handle)" })
            scored = scored.filter {
                verifiedKeys.contains(
                    "\($0.song.platform.rawValue)|\($0.song.handle)")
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
                    else {
                        throw miss("没有找到同一首歌", kind: .notFound)
                    }
                    var stream = try await nativeURL(
                        line: line, id: id, token: token,
                        mediaMid: target.mediaMid,
                        numericID: target.numericID,
                        contentID: target.contentID,
                        name: entry.song.name, artist: entry.song.artist,
                        durationMS: entry.song.durationMS)
                    stream.matchTier = entry.diff <= 2_000 ? 1 : 2
                    // Learned only after the stream verified.
                    if !Task.isCancelled {
                        await IdentityCache.shared.remember(
                            name: name, artist: artist,
                            durationMS: durationMS,
                            songs: [entry.song],
                            tier: stream.matchTier ?? 3)
                    }
                    return stream
                }
            }
            do {
                return try await raceTiered(
                    attempts, wantedToken: token)
            }
            catch is CancellationError { throw CancellationError() }
            catch { errors.append(error) }
        }
        if config.isEnabled("bili"),
           let stream = try? await bilibiliResolve(
            cleanName: cleanName,
            artists: splitArtists(artist),
            durationMS: durationMS, wantName: name) {
            return stream
        }
        throw errors.isEmpty
            ? miss("没有找到同一首歌", kind: .notFound)
            : combinedFailure(errors)
    }

    // MARK: - Imported playlist songs (imported playlists)

    /// Imported tracks carry no playable handle of their own, and
    /// their titles arrive decorated: featuring credits, remaster
    /// suffixes, official-video tags, channel names in place of the
    /// artist. The strict match above rejects most of them, so an
    /// imported song is cleaned first, then searched on four lines
    /// (line one, line two, line three, line four) in parallel and scored: cleaned
    /// title first, any credited artist agreeing, length close.
    /// The best few candidates race to a playable address.
    private static func importedResolve(
        name: String, artist: String, durationMS: Int, token: String,
        album: String = ""
    ) async throws -> ResolvedStream {
        let cleanName = cleanedImportTitle(name, artist: artist)
        let artists = importArtists(artist)
        // imported titles arrive in traditional characters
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
            throw miss("没有找到同一首歌", kind: .notFound)
        }
        // Remembered identities are read back here too:
        // learning a handle on import and never consulting
        // it on the next import was a dead write. Entries
        // are re-scored before use and stale ones evicted.
        let known = await IdentityCache.shared.lookup(
            name: name, artist: artist, durationMS: durationMS)
        if !known.isEmpty {
            var checked: [(song: Song, score: Int)] = []
            var stale: [Song] = []
            for song in known {
                if let score = importScore(
                    candidate: song, cleanName: cleanName,
                    wantName: name,
                    artists: artists, durationMS: durationMS,
                    wantAlbum: album) {
                    checked.append((song, score))
                } else {
                    stale.append(song)
                }
            }
            if !stale.isEmpty {
                await IdentityCache.shared.evict(
                    name: name, artist: artist,
                    durationMS: durationMS, songs: stale)
            }
            // Remembered import matches face the same
            // cross-catalog confirmation; unconfirmed ones
            // fall through to the live search below.
            let verifiedKnown = Set(crossVerified(
                checked.map {
                    CrossCandidate(song: $0.song, tier: $0.score >= 170 ? 1 : 2, diff: abs($0.song.durationMS - durationMS))
                },
                wantName: name, wantArtist: artist,
                wantAlbum: album
            ).map { "\($0.song.platform.rawValue)|\($0.song.handle)" })
            checked = checked.filter {
                verifiedKnown.contains(
                    "\($0.song.platform.rawValue)|\($0.song.handle)")
            }
            if !checked.isEmpty {
                let attempts: [Attempt] = checked
                    .sorted { $0.score > $1.score }
                    .prefix(4).map { entry in
                        {
                            let target = target(for: entry.song)
                            guard let line = target.line,
                                  let id = target.id, !id.isEmpty
                            else {
                                throw miss(
                                    "没有找到同一首歌",
                                    kind: .notFound)
                            }
                            var stream = try await nativeURL(
                                line: line, id: id, token: token,
                                mediaMid: target.mediaMid,
                                numericID: target.numericID,
                                contentID: target.contentID,
                                name: entry.song.name,
                                artist: entry.song.artist,
                                durationMS: entry.song.durationMS)
                            stream.matchTier = entry.score >= 170 ? 1
                                : entry.score >= 160 ? 2 : 3
                            return stream
                        }
                    }
                if let stream = try? await raceTiered(
                    attempts, wantedToken: token) {
                    return stream
                }
            }
        }
        var errors: [Error] = []
        for keyword in keywords {
            let found = await importedCandidates(keyword: keyword)
            var scored = found
                .compactMap { song -> (song: Song, score: Int)? in
                    guard let score = importScore(
                        candidate: song, cleanName: cleanName,
                        wantName: name,
                        artists: artists, durationMS: durationMS,
                    wantAlbum: album)
                    else { return nil }
                    return (song, score)
                }
                .sorted { $0.score > $1.score }
            // Cross-catalog confirmation before any import
            // candidate may play, same rule as every path.
            let verifiedKeys = Set(crossVerified(
                scored.map {
                    CrossCandidate(song: $0.song, tier: $0.score >= 170 ? 1 : 2, diff: abs($0.song.durationMS - durationMS))
                },
                wantName: name, wantArtist: artist,
                wantAlbum: album
            ).map { "\($0.song.platform.rawValue)|\($0.song.handle)" })
            scored = scored.filter {
                verifiedKeys.contains(
                    "\($0.song.platform.rawValue)|\($0.song.handle)")
            }
            guard !scored.isEmpty else { continue }
            // One candidate per line keeps the race honest: the
            // same recording found on four lines, first playable
            // address wins, a dead line never blocks the song.
            var perLine: [(song: Song, score: Int)] = []
            var linesSeen = Set<String>()
            // Best score first: the first entry seen per
            // line is that line's best match, and the
            // tiered race holds a fast weak match for a
            // slower exact one.
            for entry in scored
            where linesSeen.insert(entry.song.platform.rawValue).inserted {
                perLine.append(entry)
            }
            // Identity is learned inside each attempt,
            // after its stream verifies playable.
            let attempts: [Attempt] = perLine.prefix(NativeSourceConfig.current.number("importedCandidateLimit", 4)).map { entry in
                let song = entry.song
                return {
                    let target = target(for: song)
                    guard let line = target.line, let id = target.id, !id.isEmpty
                    else {
                        throw miss("没有找到同一首歌", kind: .notFound)
                    }
                    var stream = try await nativeURL(
                        line: line, id: id, token: token,
                        mediaMid: target.mediaMid, numericID: target.numericID,
                        contentID: target.contentID,
                        name: song.name, artist: song.artist,
                        durationMS: song.durationMS)
                    stream.matchTier = entry.score >= 170 ? 1
                        : entry.score >= 160 ? 2 : 3
                    if entry.score >= 160, !Task.isCancelled {
                        await IdentityCache.shared.remember(
                            name: name, artist: artist,
                            durationMS: durationMS,
                            songs: [song],
                            tier: stream.matchTier ?? 3)
                    }
                    return stream
                }
            }
            do {
                return try await raceTiered(
                    attempts, wantedToken: token)
            }
            catch is CancellationError { throw CancellationError() }
            catch { errors.append(error) }
        }
        // Songs the mainland catalogs do not carry at all (the
        // imported playlist is often exactly those) still sit on
        // the video line as uploads; its audio stream is the last line.
        if NativeSourceConfig.current.isEnabled("bili"),
           let stream = try? await bilibiliResolve(
            cleanName: cleanName, artists: keywordArtists,
            durationMS: durationMS, wantName: name) {
            return stream
        }
        throw errors.isEmpty
            ? miss("没有找到同一首歌", kind: .notFound)
            : combinedFailure(errors)
    }

    /// Last line for imported songs no catalog carries: search
    /// the video line uploads, keep the one whose title carries the song
    /// name and whose length is close, then take its audio stream.
    /// Backing / cover uploads never substitute.
    private static func bilibiliResolve(
        cleanName: String, artists: [String], durationMS: Int,
        wantName: String? = nil
    ) async throws -> ResolvedStream {
        // No known singer, no upload match: a same-titled
        // upload by anyone else must never substitute.
        guard artists.contains(where: {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }) else {
            throw miss("没有找到同一首歌", kind: .notFound)
        }
        let simpleName = simplified(cleanName)
        let wantTitle = normalizedTitle(cleanName)
        let config = NativeSourceConfig.current
        let headers = config.mergedHeaders("bili", [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
        ])
        var keywords = artists.prefix(2).map { "\(simpleName) \($0)" }
        keywords.append(simpleName)
        var best: (bvid: String, score: Int)?
        for keyword in keywords {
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
                // Multi-part uploads are a different cut:
                // a part marker rejects outright.
                let loweredRaw = rawTitle.lowercased()
                if loweredRaw.range(
                    of: "part\\s*\\d|分\\s*p|上集|下集|中集|第\\s*\\d+\\s*[集期话]",
                    options: .regularExpression) != nil {
                    continue
                }
                // Cleaned titles must be equal, not merely
                // contain the wanted name: containment let
                // sequels and medleys through.
                let cleanedCandidate = normalizedTitle(
                    cleanedImportTitle(
                        rawTitle, artist: artists.first ?? ""))
                guard cleanedCandidate == wantTitle else { continue }
                // Version words must match the wanted
                // recording exactly; any backing / cover /
                // live upload never substitutes.
                guard versionMarkerSet(rawTitle)
                    == versionMarkerSet(wantName ?? cleanName)
                else { continue }
                // The lead artist must be named in the
                // upload title when we know it.
                if let lead = artists.first,
                   !title.contains(normalizedTitle(lead)) {
                    continue
                }
                var score = 100
                if artists.contains(where: {
                    title.contains(normalizedTitle($0))
                }) { score += 40 }
                // Known length within the tier-3 window
                // only, same ceiling as every other match.
                guard durationMS > 0,
                      let length = bilibiliDuration(
                        text(item["duration"]) ?? "")
                else { continue }
                let diff = abs(length - durationMS)
                if diff <= 1_000 { score += 30 }
                else if diff <= 2_000 { score += 20 }
                else { continue }
                if best == nil || score > (best?.score ?? 0) {
                    best = (bvid, score)
                }
            }
        }
        guard let best, best.score >= max(config.number("biliMinScore", 150), 150) else {
            throw miss("没有找到同一首歌", kind: .notFound)
        }
        let pageURL = try makeURL(
            config.endpoint("biliPage", "https://api.bilibili.com/x/player/pagelist"),
            [("bvid", best.bvid)] + config.extraQuery("biliPage"))
        let page = try await fetchJSON(
            pageURL, headers: headers, timeout: config.timeout("bili", 6))
        guard let first = array(page["data"]).first.flatMap({ dict($0) }),
              let cid = number(first["cid"]) else {
            throw miss("没有找到同一首歌", kind: .notFound)
        }
        let playURL = try makeURL(
            config.endpoint("biliPlay", "https://api.bilibili.com/x/player/playurl"),
            [("bvid", best.bvid), ("cid", String(Int(cid))),
             ("fnval", "16"), ("fourk", "1")] + config.extraQuery("biliPlay"))
        let play = try await fetchJSON(
            playURL, headers: headers, timeout: config.timeout("bili", 6))
        guard let data = dict(play["data"]),
              let dash = dict(data["dash"]) else {
            throw miss("没有找到同一首歌", kind: .notFound)
        }
        let audio = array(dash["audio"]).compactMap { dict($0) }
            .sorted { (number($0["bandwidth"]) ?? 0) > (number($1["bandwidth"]) ?? 0) }
        var errors: [Error] = []
        for stream in audio {
            let bandwidth = number(stream["bandwidth"]) ?? 0
            var addresses: [String] = []
            for key in ["baseUrl", "base_url"] {
                if let address = text(stream[key]) {
                    addresses.append(address)
                }
            }
            for backup in array(stream["backupUrl"] ?? stream["backup_url"]) {
                if let address = backup as? String {
                    addresses.append(address)
                }
            }
            for address in addresses {
                guard let url = httpsURL(address) else { continue }
                do {
                    let total = try await verified(
                        url, expectedDurationMS: durationMS,
                        declaredKbps: bandwidth > 0
                            ? bandwidth / 1000 : nil)
                    let declared = bandwidth > 0
                        ? Int(bandwidth / 1000) : nil
                    let measured = measuredKbps(
                        totalBytes: total,
                        durationMS: durationMS)
                    let effective = [measured, declared]
                        .compactMap { $0 }.min()
                    return ResolvedStream(
                        url: url, source: "bili",
                        actualToken: cappedActualToken(
                            claimed: "320k", kbps: effective),
                        kbps: measured ?? declared)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    errors.append(error)
                }
            }
        }
        throw errors.isEmpty
            ? miss("没有找到同一首歌", kind: .notFound)
            : combinedFailure(errors)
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
    /// but a channel name in place of the artist (imported) does
    /// not reject an exact title with a close length.
    private static func importScore(
        candidate: Song, cleanName: String,
        wantName: String? = nil,
        artists: [String], durationMS: Int,
        wantAlbum: String = ""
    ) -> Int? {
        let wantTitle = normalizedTitle(cleanName)
        let gotTitle = normalizedTitle(cleanedImportTitle(candidate.name, artist: candidate.artist))
        guard !wantTitle.isEmpty, !gotTitle.isEmpty else { return nil }
        // Exact cleaned title only: a contained title is
        // a different song often enough (sequels, parts).
        guard gotTitle == wantTitle else { return nil }
        var score = 100
        // Wanted markers come from the original title:
        // cleaning strips version suffixes, and scoring
        // against the cleaned name rejected the very
        // version that was asked for. Candidate markers
        // include its album, so a live album take never
        // substitutes for the studio recording.
        let wantMarkers = versionMarkerSet(wantName ?? cleanName)
            .union(albumVersionMarkerSet(wantAlbum))
        let gotMarkers = candidateMarkerSet(
            title: candidate.name, album: candidate.album)
        if wantMarkers != gotMarkers { return nil }
        if !albumAgrees(
            candidateAlbum: candidate.album, wantAlbum: wantAlbum,
            title: wantName ?? cleanName) { return nil }
        var expanded = artists
        for one in artists {
            if let alias = mergedAliases[one.lowercased()] {
                expanded.append(alias)
            }
        }
        let wantArtists = expanded.map(normalizedTitle).filter { !$0.isEmpty }
        let wantPrimary = artists.first.map { lead in
            ([lead] + (mergedAliases[lead.lowercased()].map { [$0] } ?? []))
                .map(normalizedTitle).filter { !$0.isEmpty }
        } ?? []
        let artistAgrees = primaryArtistMatches(
            wantPrimary: wantPrimary, wantAll: wantArtists,
            candidateNames: [candidate.artist])
        if artistAgrees, !artists.isEmpty,
           artistSetMatches(
            wantArtist: artists.joined(separator: " / "),
            candidateNames: [candidate.artist]) {
            score += 40
        } else {
            // Exact title alone is not the same recording:
            // a different artist with the same title and a
            // close length used to pass on title+duration.
            return nil
        }
        // Known length within three seconds is required;
        // unknown or farther is a different cut.
        guard durationMS > 0, candidate.durationMS > 0 else {
            return nil
        }
        let diff = abs(candidate.durationMS - durationMS)
        if diff <= 1_000 { score += 30 }
        else if diff <= 2_000 { score += 20 }
        else { return nil }
        return score >= 150 ? score : nil
    }

    /// Remove bracketed segments that only decorate
    /// (featuring credits, remaster / official / lyric
    /// tags); keep brackets that distinguish one
    /// recording from another.
    private static func strippingDecorationBrackets(
        _ title: String
    ) -> String {
        // Words a bracket may consist of and still be pure
        // decoration or a pure version tag. Version tags
        // are compared separately on the raw title, so a
        // bracket holding nothing else may leave the title;
        // a bracket holding anything more (a part number,
        // a year, a name) distinguishes the recording and
        // stays, even beside a version word.
        let removable = [
            "feat", "ft", "featuring", "remaster", "remastered",
            "official", "lyric", "lyrics", "audio", "video",
            "mv", "hd", "4k", "live", "cover", "remix",
            "acoustic", "demo", "instrumental", "karaoke",
            "ktv", "preview", "edit", "radio", "extended",
            "unplugged", "stripped", "explicit", "version",
            "歌词版", "官方版", "高清版", "现场版", "现场",
            "演唱会", "翻唱", "伴奏", "伴唱", "纯音乐",
            "混音", "不插电", "加速", "减速", "变速版",
            "消音", "去人声", "铃声", "片段", "试听",
            "剪辑版", "剪辑", "改编", "重录", "新版",
            "钢琴版", "吉他版", "弦乐版", "合唱版", "独唱版",
            "合唱", "独唱", "独奏", "纯享版", "纯享",
            "清唱", "哼唱", "男女版", "女声版", "男声版",
            "女生版", "男生版", "童声版", "抖音版",
            "变调", "升调", "降调", "电台版", "完整版",
            "专辑版", "单曲版", "原版", "对唱", "二重唱",
            "粤语版", "国语版", "普通话版", "中文版",
            "英文版", "英语版", "日语版", "日文版",
            "韩语版", "韩文版", "闽南语版", "台语版",
            "摇滚版", "爵士版", "民谣版", "电子版",
            "说唱版", "古风版", "戏腔版", "版",
        ]
        guard let regex = try? NSRegularExpression(
            pattern: "\\([^)]*\\)|\\[[^\\]]*\\]|【[^】]*】|（[^）]*）")
        else { return title }
        var out = ""
        var cursor = title.startIndex
        for match in regex.matches(
            in: title, range: NSRange(title.startIndex..., in: title)) {
            guard let range = Range(match.range, in: title) else { continue }
            out += title[cursor..<range.lowerBound]
            var residual = String(title[range]).lowercased()
            // A featuring credit names singers, not a
            // version: the whole bracket is decoration.
            let isFeaturing = residual.contains("feat")
                || residual.contains("featuring")
            if !isFeaturing {
                for wordText in removable.sorted(
                    by: { $0.count > $1.count }) {
                    residual = residual.replacingOccurrences(
                        of: wordText, with: "")
                }
                residual = residual.unicodeScalars.filter {
                    CharacterSet.alphanumerics.contains($0)
                }.map { String($0) }.joined()
            }
            if isFeaturing || residual.isEmpty {
                // Pure decoration: drops out of the title.
            } else {
                out += title[range]
            }
            cursor = range.upperBound
        }
        out += title[cursor...]
        return out
    }

    /// Strip the decorations imported titles carry: decoration
    /// brackets, featuring tails, remaster / official-video /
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
        // Only decoration brackets go; a bracket carrying
        // distinguishing information (Part 2, a year, a
        // theme-song tag) stays in the compared title.
        title = strippingDecorationBrackets(title)
        strip("\\s*[-–—]\\s*(remaster.*|official.*|music video.*|lyric.*|audio.*|mv|hd|4k|live at.*)$")
        strip("\\s+(feat\\.?|ft\\.?|featuring)\\s+.*$")
        strip("\\s+(official\\s+)?(music\\s+)?(video|audio|mv|lyrics?|visualizer)\\s*$")
        strip("\\s+(歌词版|官方版|高清版)\\s*$")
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

    static func normalizedIdentityTitle(_ value: String) -> String {
        normalizedTitle(value)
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

    /// The settings-page check walks this line only: a
    /// same-song rescue must never mask a dead line as
    /// healthy.
    static func probe(line: NativeLine) async -> NativeLineProbeResult {
        guard NativeSourceConfig.current.isEnabled(line.rawValue) else {
            return NativeLineProbeResult(
                line: line, isReachable: false, milliseconds: 0,
                errorMessage: "已停用")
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
                    durationMS: song.durationMS, nativeOnly: true)
            } catch {
                // line two/line three upstreams flap; a single retry separates
                // a transient miss from a dead line.
                guard line == .tx || line == .kg else { throw error }
                try await Task.sleep(nanoseconds: UInt64(NativeSourceConfig.current.number("probeRetryDelayMS", 400)) * 1_000_000)
                _ = try await resolveURL(
                    line: line, id: song.id, token: song.token,
                    mediaMid: nil, numericID: song.numericID, contentID: song.contentID,
                    name: song.name, artist: song.artist,
                    durationMS: song.durationMS, nativeOnly: true)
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
    private struct ConfigCandidate: @unchecked Sendable {
        let version: Int
        let document: [String: Any]
    }

    /// All mirrors race in parallel; the newest verified
    /// document wins. Serial mirror walking paid a full
    /// timeout per dead mirror before reaching a live one.
    private static func fetchConfigCandidates() async -> [ConfigCandidate] {
        let endpoints = updateEndpoints
        return await withTaskGroup(of: ConfigCandidate?.self) { group in
            for endpoint in endpoints {
                group.addTask {
                    do {
                        let stamp = String(Int(Date().timeIntervalSince1970))
                        let url = try makeURL(endpoint, [("t", stamp)])
                        let envelope = try await fetchJSON(
                            url, timeout: NativeSourceConfig.current.timeout("config", 6))
                        // Only the signed payload is trusted; an
                        // unsigned or tampered answer from any
                        // mirror is skipped.
                        guard let candidate = LineConfigSignature
                                .verifiedDocument(from: envelope),
                              number(candidate["code"]) == 200,
                              (candidate["ok"] as? Bool) == true,
                              !array(candidate["sources"]).isEmpty,
                              let raw = dict(candidate["config"]),
                              let rawVersion = number(raw["version"]),
                              rawVersion >= 0, rawVersion <= 100_000,
                              rawVersion == rawVersion.rounded()
                        else { return nil }
                        if let size = try? JSONSerialization
                            .data(withJSONObject: candidate).count,
                           size > 512 * 1024 { return nil }
                        return ConfigCandidate(
                            version: Int(rawVersion), document: candidate)
                    } catch {
                        return nil
                    }
                }
            }
            var out: [ConfigCandidate] = []
            for await candidate in group {
                if let candidate { out.append(candidate) }
            }
            return out
        }
    }

    static func availableConfigurationVersion() async -> Int? {
        let current = NativeSourceConfig.current.version
        return await fetchConfigCandidates()
            .map(\.version)
            .filter { $0 > current }
            .max()
    }

    private static func refreshConfigurationOnce() async throws -> NativeSourceUpdate {
        let candidates = await fetchConfigCandidates()
            .filter { $0.version >= NativeSourceConfig.current.version }
            .sorted { $0.version > $1.version }
        let data = candidates.first?.document
        guard let data else {
            throw miss("暂时没拿到更新，稍后再试", kind: .upstream)
        }
        let lines = array(data["sources"]).compactMap { text($0) }
        guard !lines.isEmpty else { throw miss("暂时没拿到更新，稍后再试") }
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
        guard let url = components?.url else { throw miss("这首歌暂时放不了，稍后再试") }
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

    /// Every upstream request passes the per-host gate:
    /// bounded concurrency so parallel races cannot trip
    /// risk control, and a circuit breaker that cools a
    /// host down after repeated upstream faults or a 429.
    /// Song problems (403/404/preview) never count against
    /// the host — the line is fine, the song is not there.
    private static func gated<T>(
        host: String?,
        work: () async throws -> T
    ) async throws -> T {
        guard let host, !host.isEmpty else { return try await work() }
        let limit = max(
            NativeSourceConfig.current.number("hostConcurrency", 8), 1)
        let deadline = Date().addingTimeInterval(3)
        while true {
            switch await HostGate.shared.tryAcquire(host: host, limit: limit) {
            case .acquired:
                do {
                    let value = try await work()
                    await HostGate.shared.release(host: host, outcome: .success)
                    return value
                } catch {
                    await HostGate.shared.release(
                        host: host,
                        outcome: HostGate.Outcome(error: error))
                    throw error
                }
            case .cooling:
                throw miss("现在有点忙，稍后再试", kind: .busy)
            case .full:
                if Date() >= deadline {
                    throw miss("现在有点忙，稍后再试", kind: .busy)
                }
                try await Task.sleep(nanoseconds: 60_000_000)
            }
        }
    }

    private static func classify(_ error: Error) -> Error {
        if error is Failure || error is CancellationError { return error }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return miss("网络太慢了，检查后重试", kind: .timeout)
            case .cancelled:
                return CancellationError()
            default:
                return miss("网络不给力，检查后重试", kind: .upstream)
            }
        }
        return error
    }

    private static func fetchData(
        _ url: URL, method: String = "GET",
        headers: [String: String] = [:], body: Data? = nil,
        timeout: TimeInterval = 4.5, allowErrorStatus: Bool = false
    ) async throws -> Data {
        try await gated(host: url.host) {
            var request = URLRequest(url: url.httpsUpgraded, timeoutInterval: timeout)
            request.httpMethod = method
            request.httpBody = body
            for (field, value) in headers {
                request.setValue(value, forHTTPHeaderField: field)
            }
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await URLSession.shared.data(for: request)
            } catch {
                throw classify(error)
            }
            guard data.count <= 4 * 1024 * 1024 else {
                throw miss("返回的数据不对，稍后再试", kind: .upstream)
            }
            if let http = response as? HTTPURLResponse,
               !(200...299).contains(http.statusCode) {
                switch http.statusCode {
                case 429:
                    let retryAfter = http.value(
                        forHTTPHeaderField: "Retry-After")
                        .flatMap(Double.init) ?? 20
                    await HostGate.shared.recordRateLimited(
                        host: url.host ?? "", retryAfter: retryAfter)
                    throw miss("现在有点忙，稍后再试", kind: .rateLimited)
                case 403:
                    // Forbidden is the address, the headers or
                    // risk control talking, not the song: it
                    // must never be negative-cached as a
                    // deterministic refusal, or one expired
                    // signature blocks the song for minutes
                    // after a fresh address would play.
                    if !allowErrorStatus {
                        throw miss(
                            "这首歌暂时放不了，稍后再试",
                            kind: .forbidden)
                    }
                case 404, 410:
                    if !allowErrorStatus {
                        throw miss(
                            "这首歌暂时放不了，稍后再试",
                            kind: .notFound)
                    }
                default:
                    if !allowErrorStatus {
                        throw miss(
                            "返回的数据不对，稍后再试",
                            kind: .upstream)
                    }
                }
            }
            return data
        }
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
        else { throw miss("返回的数据不对，稍后再试", kind: .upstream) }
        return dict
    }

    private static func fetchText(
        _ url: URL, headers: [String: String] = [:],
        timeout: TimeInterval = 4.5
    ) async throws -> String {
        let data = try await fetchData(url, headers: headers, timeout: timeout)
        guard let text = String(data: data, encoding: .utf8) else {
            throw miss("返回的数据不对，稍后再试", kind: .upstream)
        }
        return text
    }

    /// Header-only request delegate: captures the response
    /// (or the redirect target) and cancels before the body
    /// downloads, so probing a stream costs one round trip,
    /// not the song.
    private final class HeaderProbe: NSObject, URLSessionDataDelegate,
        @unchecked Sendable {
        private var continuation: CheckedContinuation<HTTPURLResponse, Error>?
        private var pending: Result<HTTPURLResponse, Error>?
        private var task: URLSessionDataTask?
        private var redirect: String?
        private var finished = false
        private let lock = NSLock()

        var redirectLocation: String? {
            lock.lock(); defer { lock.unlock() }
            return redirect
        }
        var isFinished: Bool {
            lock.lock(); defer { lock.unlock() }
            return finished
        }

        func install(
            _ continuation: CheckedContinuation<HTTPURLResponse, Error>
        ) {
            lock.lock()
            if let pending {
                self.pending = nil
                lock.unlock()
                continuation.resume(with: pending)
                return
            }
            self.continuation = continuation
            lock.unlock()
        }

        func attach(_ task: URLSessionDataTask) {
            lock.lock()
            if finished {
                lock.unlock()
                task.cancel()
                return
            }
            self.task = task
            lock.unlock()
        }

        /// Task cancellation reaches the probe: the data
        /// task is cancelled and the continuation resumes
        /// at once, instead of the probe running to its
        /// own timeout behind a race that already moved on.
        func cancel() {
            lock.lock()
            let running = task
            lock.unlock()
            running?.cancel()
            finish(.failure(CancellationError()))
        }

        func finish(_ result: Result<HTTPURLResponse, Error>) {
            lock.lock()
            guard !finished else { lock.unlock(); return }
            finished = true
            let waiting = continuation
            continuation = nil
            if waiting == nil { pending = result }
            lock.unlock()
            waiting?.resume(with: result)
        }

        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            lock.lock()
            redirect = request.url?.absoluteString
                ?? response.value(forHTTPHeaderField: "Location")
            lock.unlock()
            completionHandler(nil)
        }

        func urlSession(
            _ session: URLSession, dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            if let http = response as? HTTPURLResponse {
                finish(.success(http))
            } else {
                finish(.failure(miss("返回的数据不对，稍后再试", kind: .upstream)))
            }
            completionHandler(.cancel)
        }

        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            didCompleteWithError error: Error?
        ) {
            if let error {
                let code = (error as? URLError)?.code
                if code == .cancelled {
                    finish(.failure(CancellationError()))
                } else {
                    finish(.failure(classify(error)))
                }
            } else if !isFinished {
                // Completed with neither a response nor an
                // error (a redirect answered with no
                // request): never leave the probe suspended.
                finish(.failure(miss(
                    "返回的数据不对，稍后再试", kind: .upstream)))
            }
        }
    }

    private static func headerProbe(
        _ url: URL, headers: [String: String],
        method: String = "GET", timeout: TimeInterval
    ) async throws -> (response: HTTPURLResponse, location: String?) {
        try await gated(host: url.host) {
            let probe = HeaderProbe()
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = timeout
            let session = URLSession(
                configuration: config, delegate: probe, delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            var request = URLRequest(
                url: url.httpsUpgraded, timeoutInterval: timeout)
            request.httpMethod = method
            for (field, value) in headers {
                request.setValue(value, forHTTPHeaderField: field)
            }
            let task = session.dataTask(with: request)
            probe.attach(task)
            let response = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation {
                    (continuation: CheckedContinuation<
                        HTTPURLResponse, Error>) in
                    probe.install(continuation)
                    if !probe.isFinished { task.resume() }
                }
            } onCancel: {
                probe.cancel()
            }
            return (response, probe.redirectLocation)
        }
    }

    /// The redirect target of an address that answers 302 to
    /// the real stream, without downloading the stream.
    private static func fetchRedirect(
        _ url: URL, headers: [String: String] = [:],
        timeout: TimeInterval = 6
    ) async throws -> String {
        let (response, location) = try await headerProbe(
            url, headers: headers, timeout: timeout)
        if let location, !location.isEmpty { return location }
        if let header = response.value(forHTTPHeaderField: "Location"),
           !header.isEmpty {
            return header
        }
        switch response.statusCode {
        case 429:
            throw miss("现在有点忙，稍后再试", kind: .rateLimited)
        case 403:
            throw miss("这首歌暂时放不了，稍后再试", kind: .forbidden)
        case 404, 410:
            throw miss("这首歌暂时放不了，稍后再试", kind: .notFound)
        default:
            throw miss(
                "返回的数据不对，稍后再试", kind: .upstream)
        }
    }

    /// Winner verification: before any address is declared
    /// the winner, a two-byte range probe proves the CDN
    /// actually serves it, and the total size proves it is
    /// the full song by playable-length ratio. A dead winner
    /// fails here, while the other candidates are still
    /// racing, instead of failing in the player. On 403 the
    /// probe retries with header variants (full Referer,
    /// different UA, no Range) before giving up.
    @discardableResult
    private static func verified(
        _ url: URL, expectedDurationMS: Int = 0,
        declaredKbps: Double? = nil
    ) async throws -> Double? {
        if url.isFileURL { return nil }
        let config = NativeSourceConfig.current
        // The configured probe budget, capped at three
        // seconds. The old quarter-second cap made the
        // setting dead code and, paired with passing on
        // timeout below, let a hanging dead address win
        // the race and cancel every live candidate.
        let timeout = min(max(
            Double(config.number("probeTimeoutMS", 3000)) / 1000,
            0.25), 3.0)
        var headers = StreamCache.headers(for: url)
        headers["Range"] = "bytes=0-1"
        var lastError: Error = miss("这首歌暂时放不了，稍后再试", kind: .upstream)
        for variant in 0..<3 {
            do {
                let (response, _) = try await headerProbe(
                    url, headers: headers,
                    method: variant == 2 ? "HEAD" : "GET",
                    timeout: timeout)
                switch response.statusCode {
                case 200, 206:
                    // A page or playlist behind a 200 proves
                    // nothing about the song; it is not a
                    // playable address however fast it came.
                    guard StreamCache.isPlayableMIME(
                        response.mimeType) else {
                        throw miss(
                            "这首歌暂时放不了，稍后再试",
                            kind: .upstream)
                    }
                    var total: Double?
                    if let range = response.value(
                        forHTTPHeaderField: "Content-Range"),
                       let slash = range.lastIndex(of: "/"),
                       let parsed = Double(
                        range[range.index(after: slash)...]) {
                        total = parsed
                    } else if response.expectedContentLength > 0,
                              response.statusCode == 200 {
                        total = Double(response.expectedContentLength)
                    }
                    if isPreview(
                        bytes: total, streamDurationMS: nil,
                        expectedDurationMS: expectedDurationMS,
                        declaredKbps: declaredKbps) {
                        throw miss("这首歌只有试听片段，暂时放不了完整版", kind: .preview)
                    }
                    return total
                case 403:
                    lastError = miss("这首歌暂时放不了，稍后再试", kind: .forbidden)
                    // Header variants: another UA, then a
                    // plain HEAD with no Range at all.
                    if variant == 0 {
                        headers["User-Agent"] =
                            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"
                        if let host = url.host {
                            headers["Referer"] = "https://\(host)/"
                        }
                    } else if variant == 1 {
                        headers.removeValue(forKey: "Range")
                    }
                    continue
                case 404, 410, 416:
                    throw miss("这首歌暂时放不了，稍后再试", kind: .notFound)
                case 429:
                    throw miss("现在有点忙，稍后再试", kind: .rateLimited)
                default:
                    throw miss(
                        "这首歌暂时放不了，稍后再试",
                        kind: .upstream)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Probe timed out: this address did not prove
                // it serves the song, so it does not win.
                // Passing it let a hanging dead address beat
                // every live candidate still racing (the
                // first success cancels the rest) and the
                // failure only surfaced in the player, long
                // after the alternatives were gone. A timeout
                // is transient, never negative-cached, and
                // the other candidates are still in flight.
                if failureKind(error) == .timeout {
                    throw error
                }
                if isDeterministic(error)
                    && failureKind(error) != .notFound {
                    throw error
                }
                lastError = error
                if failureKind(error) == .notFound, variant < 2 {
                    if variant == 0 {
                        headers["User-Agent"] =
                            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"
                    } else {
                        headers.removeValue(forKey: "Range")
                    }
                    continue
                }
                throw error
            }
        }
        throw lastError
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

/// Per-host concurrency limit and circuit breaker, at
/// line x upstream granularity. Repeated upstream faults
/// (5xx, timeouts, network) or a 429 cool the host down so
/// races route around it instead of hammering it; a success
/// resets the count, and a manual tap clears all cooldowns.
/// Song problems never count: a missing song says nothing
/// about the host's health.
actor HostGate {
    static let shared = HostGate()

    enum Acquire { case acquired, full, cooling }
    enum Outcome {
        case success, upstreamFault, neutral
        init(error: Error) {
            if let failure = error as? NativeSourceProvider.Failure {
                self = failure.kind.countsAgainstLine
                    ? .upstreamFault : .neutral
            } else if error is CancellationError {
                self = .neutral
            } else {
                self = .upstreamFault
            }
        }
    }

    private var inFlight: [String: Int] = [:]
    private var failures: [String: Int] = [:]
    private var cooldownUntil: [String: Date] = [:]

    func tryAcquire(host: String, limit: Int) -> Acquire {
        if let until = cooldownUntil[host], until > Date() {
            return .cooling
        }
        let current = inFlight[host] ?? 0
        guard current < limit else { return .full }
        inFlight[host] = current + 1
        return .acquired
    }

    func release(host: String, outcome: Outcome) {
        inFlight[host] = max((inFlight[host] ?? 1) - 1, 0)
        switch outcome {
        case .success:
            failures[host] = 0
        case .upstreamFault:
            let count = (failures[host] ?? 0) + 1
            failures[host] = count
            if count >= 4 {
                // Escalating cooldown, capped: a dead host
                // stops eating race slots, a recovered one
                // returns on its own.
                let seconds = min(Double(count) * 4, 60)
                cooldownUntil[host] = Date().addingTimeInterval(seconds)
                failures[host] = 0
            }
        case .neutral:
            break
        }
    }

    func coolDown(host: String, seconds: Double) {
        guard !host.isEmpty else { return }
        let capped = min(max(seconds, 5), 120)
        cooldownUntil[host] = Date().addingTimeInterval(capped)
    }

    private var rateLimitedAt: [String: Date] = [:]

    /// Intermittent risk control answers 429 for one song /
    /// tier and succeeds seconds later, so the first 429
    /// does not cool the host — the caller's spaced retry
    /// must be allowed through. A second 429 inside half a
    /// minute is real limiting and cools the host down.
    func recordRateLimited(host: String, retryAfter: Double) {
        guard !host.isEmpty else { return }
        let now = Date()
        if let last = rateLimitedAt[host],
           now.timeIntervalSince(last) < 30 {
            coolDown(host: host, seconds: retryAfter)
            rateLimitedAt[host] = nil
        } else {
            rateLimitedAt[host] = now
        }
    }

    func clearCooldowns() {
        cooldownUntil = [:]
        failures = [:]
        rateLimitedAt = [:]
    }
}

/// Song identity memory: which handle each catalog files
/// this recording under, learned from strict matches and
/// kept for days. A repeat play resolves the known handles
/// directly instead of re-searching every catalog.
actor IdentityCache {
    static let shared = IdentityCache()
    private static let defaultsKey = "nativeIdentityCache.v6"
    private static let lifetime: TimeInterval = 3 * 24 * 3600
    private static let capacity = 500

    private struct Stored: Codable {
        var songs: [Song]
        var expiry: Date
        var lastAccess: Date
        /// Match tier each handle was learned at, keyed by
        /// platform and handle. Optional so entries stored
        /// by older builds still decode; a missing tier is
        /// treated as the weakest, so any verified match
        /// may replace a legacy unverified handle.
        var tiers: [String: Int]? = nil
    }

    private var entries: [String: Stored] = [:]
    private var loaded = false

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = UserDefaults.standard.data(
            forKey: Self.defaultsKey),
              let stored = try? JSONDecoder().decode(
                [String: Stored].self, from: data)
        else { return }
        let now = Date()
        entries = stored.filter { $0.value.expiry > now }
    }

    private func tierKey(_ song: Song) -> String {
        song.platform.rawValue + "|" + song.handle.lowercased()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    private func identityKey(name: String, artist: String, durationMS: Int) -> String {
        // Fine-grained key: cleaned title, every credited
        // artist in order, version markers, and a 5 s
        // duration bucket, so a duet, a live take, or a
        // different cut never shares an entry.
        let bucket = durationMS > 0 ? (durationMS + 500) / 1_000 : 0
        let artists = NativeSourceProvider.canonicalArtistSet(
            NativeSourceProvider.splitArtists(artist))
            .sorted().joined(separator: "+")
        let markers = NativeSourceProvider.versionMarkerSet(name)
            .sorted().joined(separator: "+")
        return [
            NativeSourceProvider.normalizedIdentityTitle(name),
            artists,
            markers,
            String(bucket),
        ].joined(separator: "|")
    }

    func lookup(name: String, artist: String, durationMS: Int) -> [Song] {
        // No artist or no length is no identity: such an
        // entry could belong to any same-titled song.
        guard !NativeSourceProvider.splitArtists(artist).isEmpty,
              durationMS > 0 else { return [] }
        loadIfNeeded()
        let key = identityKey(name: name, artist: artist, durationMS: durationMS)
        guard var entry = entries[key], entry.expiry > Date() else {
            if entries[key] != nil {
                entries[key] = nil
                persist()
            }
            return []
        }
        entry.lastAccess = Date()
        entries[key] = entry
        return entry.songs
    }

    func remember(
        name: String, artist: String, durationMS: Int, songs: [Song],
        tier: Int = 3
    ) {
        // An empty artist or unknown length is never
        // remembered: the entry would match same-titled
        // songs by other singers.
        guard !songs.isEmpty,
              !NativeSourceProvider.splitArtists(artist).isEmpty,
              durationMS > 0 else { return }
        loadIfNeeded()
        let key = identityKey(name: name, artist: artist, durationMS: durationMS)
        // Correctable, tier-aware: a verified match
        // replaces the remembered handle for its line when
        // it is at least as strong as what is stored, so a
        // tier-3 correction can evict a wrong legacy entry
        // while a weak match never overwrites a strong one.
        var merged = entries[key]?.songs ?? []
        var tiers = entries[key]?.tiers ?? [:]
        for song in songs {
            if let existing = merged.first(
                where: { $0.platform == song.platform }),
               existing.handle.lowercased()
                   != song.handle.lowercased() {
                let storedTier = tiers[tierKey(existing)] ?? 99
                guard tier <= storedTier else { continue }
                tiers[tierKey(existing)] = nil
            }
            merged.removeAll { $0.platform == song.platform }
            merged.append(song)
            tiers[tierKey(song)] = tier
        }
        entries[key] = Stored(
            songs: Array(merged.prefix(8)),
            expiry: Date().addingTimeInterval(Self.lifetime),
            lastAccess: Date(), tiers: tiers)
        if entries.count > Self.capacity {
            let sorted = entries.sorted {
                $0.value.lastAccess < $1.value.lastAccess
            }
            for (oldKey, _) in sorted.prefix(
                entries.count - Self.capacity) {
                entries[oldKey] = nil
            }
        }
        persist()
    }

    /// Drop remembered handles that failed re-checking or
    /// deterministically refused, so a wrong entry stops
    /// taxing every later play.
    func evict(
        name: String, artist: String, durationMS: Int, songs: [Song]
    ) {
        guard !songs.isEmpty else { return }
        loadIfNeeded()
        let key = identityKey(name: name, artist: artist, durationMS: durationMS)
        guard var entry = entries[key] else { return }
        let doomed = Set(songs.map { tierKey($0) })
        entry.songs.removeAll { doomed.contains(tierKey($0)) }
        for doomedKey in doomed { entry.tiers?[doomedKey] = nil }
        if entry.songs.isEmpty {
            entries[key] = nil
        } else {
            entries[key] = entry
        }
        persist()
    }
}

/// Resolved addresses, persisted across launches, keyed by
/// requested and actual tier, LRU-bounded, and invalidated
/// wholesale when the line configuration version moves —
/// addresses issued under old routes must not outlive them.
/// Deterministic failures are negative-cached briefly.
private actor NativeSourceCache {
    static let shared = NativeSourceCache()
    private static var lifetime: TimeInterval {
        Double(NativeSourceConfig.current.cacheMinutes) * 60
    }
    private static let negativeLifetime: TimeInterval = 10 * 60
    private static let capacity = 200
    private static let defaultsKey = "nativeSourceCache.v4"

    private struct Stored: Codable {
        let url: String
        let source: String
        let actualToken: String
        let kbps: Int?
        let configVersion: Int
        let expiry: Date
        var lastAccess: Date
        var storedAt: Date? = nil
    }

    private var entries: [String: Stored] = [:]
    private var negative: [String: (message: String, expiry: Date)] = [:]
    private var loaded = false

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
              let stored = try? JSONDecoder().decode(
                [String: Stored].self, from: data)
        else { return }
        let now = Date()
        let version = NativeSourceConfig.current.version
        entries = stored.filter {
            $0.value.expiry > now && $0.value.configVersion == version
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    func value(for key: String) -> ResolvedStream? {
        loadIfNeeded()
        guard var entry = entries[key] else { return nil }
        guard entry.expiry > Date(),
              entry.configVersion == NativeSourceConfig.current.version,
              let url = URL(string: entry.url)
        else {
            entries[key] = nil
            persist()
            return nil
        }
        entry.lastAccess = Date()
        entries[key] = entry
        return ResolvedStream(
            url: url, source: entry.source,
            actualToken: entry.actualToken, kbps: entry.kbps)
    }

    func store(_ stream: ResolvedStream, for key: String) {
        loadIfNeeded()
        let now = Date()
        entries[key] = Stored(
            url: stream.url.absoluteString,
            source: stream.source,
            actualToken: stream.actualToken,
            kbps: stream.kbps,
            configVersion: NativeSourceConfig.current.version,
            expiry: now.addingTimeInterval(Self.lifetime),
            lastAccess: now, storedAt: now)
        negative[key] = nil
        if entries.count > Self.capacity {
            entries = entries.filter { $0.value.expiry > now }
        }
        if entries.count > Self.capacity {
            let sorted = entries.sorted {
                $0.value.lastAccess < $1.value.lastAccess
            }
            for (oldKey, _) in sorted.prefix(
                entries.count - Self.capacity) {
                entries[oldKey] = nil
            }
        }
        persist()
    }

    func remove(for key: String) {
        loadIfNeeded()
        if entries.removeValue(forKey: key) != nil { persist() }
    }

    /// Drop every cached address for one song, all tiers.
    /// Only entries stored at or before `before` go: an
    /// invalidation that lands after a recovery already
    /// stored a fresh address must not delete the fresh
    /// one. Legacy entries without a store time are old
    /// by definition and always go.
    func removeMatching(
        line: String?, id: String?, name: String, artist: String,
        durationSeconds: Int, before: Date = Date()
    ) {
        loadIfNeeded()
        // Keys are length-prefixed components
        // ("2:wy|5:12345|4:flac|…"), so they must be
        // parsed as such: comparing raw components never
        // matched the prefixed text, and invalidation
        // silently removed nothing — a dead address
        // survived every recovery. Length-prefix parsing
        // also keeps names containing "|" intact.
        func components(_ key: String) -> [String]? {
            var rest = Substring(key)
            if rest.hasPrefix("cross|") {
                rest = rest.dropFirst("cross|".count)
            }
            var parts: [String] = []
            while !rest.isEmpty {
                guard let colon = rest.firstIndex(of: ":"),
                      let count = Int(rest[..<colon]), count >= 0
                else { return nil }
                let start = rest.index(after: colon)
                guard let end = rest.index(
                    start, offsetBy: count,
                    limitedBy: rest.endIndex)
                else { return nil }
                parts.append(String(rest[start..<end]))
                if end == rest.endIndex {
                    rest = ""
                } else {
                    guard rest[end] == "|" else { return nil }
                    rest = rest[rest.index(after: end)...]
                    if rest.isEmpty { return nil }
                }
            }
            return parts
        }
        func belongs(_ key: String) -> Bool {
            guard let parts = components(key) else { return false }
            // Current keys carry album and markers too
            // (8 parts, exact length last); the old check
            // demanded 6 parts and a seconds value, so it
            // matched nothing and a wrong or dead address
            // survived every invalidation.
            if parts.count == 8 {
                return parts[0] == (line ?? "cross")
                    && parts[1] == (id ?? "")
                    && parts[3] == name
                    && parts[4] == artist
                    && (Int(parts[7]) ?? -1) / 1000
                        == durationSeconds
            }
            guard parts.count == 6 else { return false }
            return parts[0] == (line ?? "cross")
                && parts[1] == (id ?? "")
                && parts[3] == name
                && parts[4] == artist
                && parts[5] == String(durationSeconds)
        }
        let beforeCount = entries.count
        entries = entries.filter { key, entry in
            !(belongs(key)
              && (entry.storedAt == nil
                  || entry.storedAt! <= before))
        }
        negative = negative.filter { key, entry in
            !(belongs(key)
              && entry.expiry.addingTimeInterval(
                    -Self.negativeLifetime) <= before)
        }
        if entries.count != beforeCount { persist() }
    }

    func negative(for key: String) -> String? {
        guard let entry = negative[key] else { return nil }
        if entry.expiry > Date() { return entry.message }
        negative[key] = nil
        return nil
    }

    func storeNegative(_ message: String, for key: String) {
        negative[key] = (
            message, Date().addingTimeInterval(Self.negativeLifetime))
    }

    func clearNegative() {
        negative = [:]
    }
}

/// Per-line latency memory: hedge delays adapt to how slow each
/// line has actually been, persisted across launches.
enum NativeLineStats {
    private static let key = "nativeLineStats.v1"

    private static let lock = NSLock()

    static func record(line: NativeLine, milliseconds: Double) {
        lock.lock()
        defer { lock.unlock() }
        var stats = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        let old = stats[line.rawValue]
        stats[line.rawValue] = old.map { $0 * 0.7 + milliseconds * 0.3 } ?? milliseconds
        UserDefaults.standard.set(stats, forKey: key)
    }

    static func hedgeDelay(line: NativeLine, base: Int) -> Int {
        // The configured base is the ceiling: a learned
        // latency must never delay the backup past it.
        // With base 0 the backup joins at once; the old
        // formula ignored base and held cross-line help
        // back 300-1500 ms on every tap.
        return max(base, 0)
    }
}
