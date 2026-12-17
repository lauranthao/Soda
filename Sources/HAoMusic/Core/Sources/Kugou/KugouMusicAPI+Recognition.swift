// Kugou music API. Licence attribution: see ThirdPartyNotices.
import Foundation

/// 酷狗听歌识曲：8 kHz 单声道 16-bit PCM 直发指纹网关，免登录。
/// 与网易指纹并行，谁先命中用谁；结果映射成酷狗曲目可直接播。
///
/// 网关实测（2026-12-13，服务器直连）：签名覆盖原始 PCM 字节
/// （盐 + 排序参数 + PCM + 盐的 MD5），只签参数回 error_code
/// 20006；真歌 3 秒 PCM 回 status 1 与候选列表，未匹配回
/// status 1 + data 为空对象。候选带声纹命中计数（hit / FpHit /
/// PeakHit），低计数与 related 凑数项是假阳性，按门槛过滤。
extension KugouMusicAPI {
    /// Recognizes one PCM window. Returns nil on a clean no-match;
    /// throws only on transport or gateway errors, so the caller
    /// can tell "not found" from "service down".
    func recognizeAudio(pcm: Data) async throws -> Track? {
        guard pcm.count >= 16_000 else { return nil }
        let auth = KugouMusicAuth.shared
        var params: [String: String] = [
            "dfid": auth.dfid,
            "mid": auth.mid,
            "uuid": "-",
            "appid": appid,
            "clientver": clientver,
            "clienttime": "\(Int(Date().timeIntervalSince1970))",
            "fpid": "\(Int(Date().timeIntervalSince1970 * 1000))",
            "area_code": "1",
            "include_unpublish": "1",
            "useid": auth.isLoggedIn ? auth.userId : "0",
            "multi_result": "1",
        ]
        params["signature"] = Self.recognitionSignature(
            params: params, pcm: pcm, signKey: androidSignKey)
        let headers = [
            "User-Agent": "KuGou/11490 (Android)",
            "Content-Type": "application/octet-stream",
            "kg-rc": "1",
            "kg-thash": "5d816a0",
            "kg-rec": "1",
            "dfid": auth.dfid,
            "mid": auth.mid,
            "clienttime": params["clienttime"] ?? "",
        ]
        let response = try await request(
            "/fingerprint.service/v1/music_trackid_mulit",
            baseURL: gateway, method: "POST",
            params: params, body: pcm, headers: headers)
        return try Self.recognitionTrack(from: response.json)
    }

    /// The gateway signature covers the raw PCM bytes, not just
    /// the query parameters.
    static func recognitionSignature(
        params: [String: String], pcm: Data, signKey: String
    ) -> String {
        let body = params.keys.sorted()
            .map { "\($0)=\(params[$0] ?? "")" }.joined()
        var data = Data("\(signKey)\(body)".utf8)
        data.append(pcm)
        data.append(Data(signKey.utf8))
        return data.md5Hex()
    }

    /// Picks the strongest credible candidate and maps it to a
    /// playable Kugou track. A no-match payload (`data` as an empty
    /// object) returns nil; a gateway error throws.
    static func recognitionTrack(from json: [String: Any]) throws -> Track? {
        let status = intValue(json["status"])
        let errorCode = intValue(json["error_code"] ?? json["errcode"])
        if status != 1, errorCode != 0 {
            throw ProviderRequestError.network
        }
        guard let items = json["data"] as? [[String: Any]] else {
            return nil
        }
        let credible = items
            .filter { passesAcousticGate($0) }
            .sorted { hitScore($0) > hitScore($1) }
        for item in credible {
            if let song = mapTrack(normalizedRecognitionItem(item)) {
                return Track(kugouSong: song)
            }
        }
        return nil
    }

    /// Low hit counts are periodic-noise false positives and
    /// `related` rows with no acoustic hit are filler; neither may
    /// surface as a recognition result.
    static func passesAcousticGate(_ item: [String: Any]) -> Bool {
        let fpHit = intValue(item["FpHit"] ?? item["fp_hit"])
        let peakHit = intValue(item["PeakHit"] ?? item["peak_hit"])
        let totalHit = item["hit"] != nil
            ? intValue(item["hit"]) : fpHit + peakHit
        let dist = doubleValue(item["dist"] ?? item["score"] ?? item["similary"])
        if dist > 0 { return true }
        let hasCounters = item["hit"] != nil || item["FpHit"] != nil
            || item["fp_hit"] != nil || item["PeakHit"] != nil
            || item["peak_hit"] != nil
        if hasCounters {
            return totalHit >= 32 && (fpHit >= 12 || peakHit >= 22)
        }
        let source = (item["source"] as? String ?? "").lowercased()
        return source != "related"
            && item["dist"] == nil && item["score"] == nil
            && item["similary"] == nil
    }

    static func hitScore(_ item: [String: Any]) -> Int {
        let fpHit = intValue(item["FpHit"] ?? item["fp_hit"])
        let peakHit = intValue(item["PeakHit"] ?? item["peak_hit"])
        return item["hit"] != nil ? intValue(item["hit"]) : fpHit + peakHit
    }

    /// Recognition rows name their fields differently from search
    /// rows (hash_128 / timelength_128 / album array); fold them
    /// into the shape `mapTrack` already understands.
    static func normalizedRecognitionItem(
        _ item: [String: Any]
    ) -> [String: Any] {
        var normalized = item
        if normalized["hash"] == nil {
            normalized["hash"] = item["hash_128"] ?? item["hash_hit"]
        }
        if normalized["320hash"] == nil {
            normalized["320hash"] = item["hash_320"]
        }
        if normalized["sqhash"] == nil {
            normalized["sqhash"] = item["hash_flac"]
        }
        if normalized["hrhash"] == nil {
            normalized["hrhash"] = item["hash_high"]
        }
        if normalized["timelength"] == nil {
            normalized["timelength"] = item["timelength_128"]
                ?? item["timelength_320"] ?? item["timelength_flac"]
        }
        if normalized["album_audio_id"] == nil {
            normalized["album_audio_id"] = item["mixsongid"]
        }
        if let album = (item["album"] as? [[String: Any]])?.first {
            if normalized["album_name"] == nil {
                normalized["album_name"] = album["albumname"]
                    ?? album["album_name"] ?? album["name"]
            }
            if normalized["album_id"] == nil {
                normalized["album_id"] = album["albumid"]
                    ?? album["album_id"] ?? album["id"]
            }
        }
        return normalized
    }

    private static func intValue(_ value: Any?) -> Int {
        switch value {
        case let number as NSNumber: number.intValue
        case let text as String: Int(text) ?? 0
        default: 0
        }
    }

    private static func doubleValue(_ value: Any?) -> Double {
        switch value {
        case let number as NSNumber: number.doubleValue
        case let text as String: Double(text) ?? 0
        default: 0
        }
    }
}
