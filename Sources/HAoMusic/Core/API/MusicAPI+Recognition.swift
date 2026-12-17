import Foundation

/// NetEase audio fingerprint matching, backed by the
/// `audio_match` endpoint.
///
/// The matcher is NetEase's original public endpoint — a plain
/// anonymous form POST, no login, no cookies: the request carries no Cookie
/// header at all, and the session is configured not to handle
/// cookies. Mirrors @neteaseapireborn/api/module/audio_match.js.
struct AudioMatchResponse: Decodable {
    let code: Int
    let data: AudioMatchData?
}

struct AudioMatchData: Decodable {
    let result: [AudioMatchCandidate]?
}

struct AudioMatchCandidate: Decodable {
    /// Decodes straight into an HAo Track: the response carries the
    /// NetEase v3 song shape (`ar`/`al`/`dt`), which Track already
    /// decodes. No extra song-details round trip is needed — the
    /// candidate is the playable track.
    let song: Track
    let startTime: Int?
}

extension MusicAPI {
    /// Matches a base64 afp fingerprint against NetEase's catalog.
    /// `duration` is the captured seconds (1...15). Returns the
    /// candidates in the server's order; an empty array is a
    /// no-match, not an error.
    static func audioMatches(
        fingerprint: String,
        duration: Int
    ) async throws -> [AudioMatchCandidate] {
        guard !fingerprint.isEmpty,
              (1...15).contains(duration),
              let encodedFingerprint = fingerprint.addingPercentEncoding(
                withAllowedCharacters: Self.audioMatchQueryValueAllowed
              ) else {
            throw MusicAPIError.business(code: -1, message: String(localized: "识别失败，请再试一次"))
        }

        // Form POST, verified against the live endpoint
        // (2026-12-13): GET also answers, but the fingerprint is
        // long base64 and belongs in a body, not a URL.
        guard let url = URL(
            string: "https://interface.music.163.com/api/music/audio/match"
        ) else {
            throw MusicAPIError.business(code: -1, message: String(localized: "识别失败，请再试一次"))
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = [
            "sessionId=0123456789abcdef",
            "algorithmCode=shazam_v2",
            "duration=\(duration)",
            "rawdata=\(encodedFingerprint)",
            "times=1",
            "decrypt=1",
        ].joined(separator: "&").data(using: .utf8)
        request.setValue(
            "application/x-www-form-urlencoded",
            forHTTPHeaderField: "Content-Type")
        request.httpShouldHandleCookies = false
        request.timeoutInterval = 20
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148",
            forHTTPHeaderField: "User-Agent"
        )

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            throw MusicAPIError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        let decoded: AudioMatchResponse
        do {
            decoded = try JSONDecoder().decode(AudioMatchResponse.self, from: data)
        } catch {
            throw MusicAPIError.decoding(String(localized: "数据加载失败，请稍后重试"))
        }
        guard (200..<300).contains(decoded.code) else {
            throw MusicAPIError.business(code: decoded.code, message: String(localized: "识别失败，请再试一次"))
        }
        return decoded.data?.result ?? []
    }

    private static let audioMatchQueryValueAllowed: CharacterSet = {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.!~*'()")
        return allowed
    }()
}
