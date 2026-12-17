import Foundation

enum SodaError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
}

enum Net {
    static func json(_ url: URL, method: String = "GET", body: Data? = nil,
                     headers: [String: String] = [:]) async throws -> [String: Any] {
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.httpMethod = method; req.httpBody = body
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: Any] else { throw SodaError.message("数据无法识别") }
        return dict
    }
    static func dict(_ v: Any?) -> [String: Any] { v as? [String: Any] ?? [:] }
    static func list(_ v: Any?) -> [[String: Any]] { v as? [[String: Any]] ?? [] }
    static func str(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }
    static func int(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? Int(str(v)) ?? 0 }
    static func url(_ base: String, _ query: [(String, String)]) -> URL {
        var c = URLComponents(string: base)!
        c.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        return c.url!
    }
}

enum SearchService {
    static func searchAll(_ keyword: String) async -> [Song] {
        async let a = try? netease(keyword)
        async let b = try? qq(keyword)
        async let c = try? kugou(keyword)
        let all = (await a ?? []) + (await b ?? []) + (await c ?? [])
        var seen = Set<String>(); var out: [Song] = []
        // Interleave by relevance: keep platform order groups merged by title dedupe only exact same platform handle.
        for s in all where seen.insert(s.id).inserted { out.append(s) }
        return out
    }

    static func netease(_ keyword: String) async throws -> [Song] {
        let url = URL(string: "https://music.163.com/api/search/get/web?csrf_token=")!
        let body = "s=\(keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword)&type=1&offset=0&total=true&limit=30"
        let json = try await Net.json(url, method: "POST", body: Data(body.utf8),
            headers: ["Content-Type": "application/x-www-form-urlencoded", "Referer": "https://music.163.com/"])
        let songs = Net.list(Net.dict(json["result"])["songs"])
        return songs.map { item in
            let artists = Net.list(item["artists"]).map { Net.str($0["name"]) }.joined(separator: " / ")
            let album = Net.dict(item["album"])
            return Song(name: Net.str(item["name"]), artist: artists, album: Net.str(album["name"]),
                        cover: Net.str(album["picUrl"]).isEmpty ? nil : Net.str(album["picUrl"]),
                        durationMS: Net.int(item["duration"]), platform: .netease, handle: Net.str(item["id"]))
        }.filter { !$0.handle.isEmpty && !$0.name.isEmpty }
    }

    static func qq(_ keyword: String) async throws -> [Song] {
        let url = Net.url("https://c.y.qq.com/soso/fcgi-bin/search_for_qq_cp",
                          [("format", "json"), ("w", keyword), ("n", "30"), ("p", "1"), ("t", "0")])
        let json = try await Net.json(url, headers: ["Referer": "https://y.qq.com/portal/player.html"])
        let list = Net.list(Net.dict(Net.dict(json["data"])["song"])["list"])
        return list.map { item in
            let artists = Net.list(item["singer"]).map { Net.str($0["name"]) }.joined(separator: " / ")
            let albumMid = Net.str(item["albummid"])
            let file = Net.dict(item["file"])
            return Song(name: Net.str(item["songname"]), artist: artists, album: Net.str(item["albumname"]),
                        cover: albumMid.isEmpty ? nil : "https://y.gtimg.cn/music/photo_new/T002R300x300M000\(albumMid).jpg",
                        durationMS: Net.int(item["interval"]) * 1000, platform: .qq,
                        handle: Net.str(item["songmid"]),
                        mediaMid: Net.str(file["media_mid"]).isEmpty ? nil : Net.str(file["media_mid"]),
                        numericID: Net.str(item["songid"]))
        }.filter { !$0.handle.isEmpty && !$0.name.isEmpty }
    }

    static func kugou(_ keyword: String) async throws -> [Song] {
        let url = Net.url("https://songsearch.kugou.com/song_search_v2",
                          [("keyword", keyword), ("page", "1"), ("pagesize", "30")])
        let json = try await Net.json(url)
        let list = Net.list(Net.dict(json["data"])["lists"])
        return list.map { item in
            var cover = Net.str(item["Image"])
            cover = cover.replacingOccurrences(of: "{size}", with: "300")
            return Song(name: Net.str(item["SongName"]), artist: Net.str(item["SingerName"]),
                        album: Net.str(item["AlbumName"]), cover: cover.isEmpty ? nil : cover,
                        durationMS: Net.int(item["Duration"]) * 1000, platform: .kugou,
                        handle: Net.str(item["FileHash"]))
        }.filter { !$0.handle.isEmpty && !$0.name.isEmpty }
    }

    // MARK: Playlist import (link or text)
    static func importPlaylist(_ text: String) async throws -> Playlist {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("music.163.com") || trimmed.contains("163cn.tv") {
            guard let id = firstMatch(trimmed, pattern: #"id=(\d+)"#) ?? firstMatch(trimmed, pattern: #"playlist/(\d+)"#)
            else { throw SodaError.message("没找到歌单 ID") }
            return try await neteasePlaylist(id)
        }
        if trimmed.contains("y.qq.com") || trimmed.contains("qq.com") {
            guard let id = firstMatch(trimmed, pattern: #"id=(\d+)"#) ?? firstMatch(trimmed, pattern: #"playlist/(\d+)"#)
                    ?? firstMatch(trimmed, pattern: #"disstid=(\d+)"#)
            else { throw SodaError.message("没找到歌单 ID") }
            return try await qqPlaylist(id)
        }
        if trimmed.contains("kugou.com") {
            throw SodaError.message("酷狗链接请复制歌单歌曲文本导入，或用网易/QQ链接")
        }
        // Text lines: "歌名 - 歌手" per line, unified search match.
        let lines = trimmed.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { throw SodaError.message("先粘贴链接或歌曲文本") }
        var songs: [Song] = []
        for line in lines.prefix(100) {
            let results = await searchAll(line)
            if let first = results.first { songs.append(first) }
        }
        guard !songs.isEmpty else { throw SodaError.message("没有匹配到歌曲") }
        return Playlist(name: "导入歌单", songs: songs)
    }

    static func neteasePlaylist(_ id: String) async throws -> Playlist {
        let url = Net.url("https://music.163.com/api/playlist/detail", [("id", id)])
        let json = try await Net.json(url, headers: ["Referer": "https://music.163.com/"])
        let result = Net.dict(json["result"])
        let tracks = Net.list(result["tracks"])
        let songs = tracks.map { item in
            let artists = Net.list(item["artists"]).map { Net.str($0["name"]) }.joined(separator: " / ")
            let album = Net.dict(item["album"])
            return Song(name: Net.str(item["name"]), artist: artists, album: Net.str(album["name"]),
                        cover: Net.str(album["picUrl"]).isEmpty ? nil : Net.str(album["picUrl"]),
                        durationMS: Net.int(item["duration"]), platform: .netease, handle: Net.str(item["id"]))
        }.filter { !$0.handle.isEmpty }
        guard !songs.isEmpty else { throw SodaError.message("歌单为空或无法读取") }
        return Playlist(name: Net.str(result["name"]).isEmpty ? "导入歌单" : Net.str(result["name"]), songs: songs)
    }

    static func qqPlaylist(_ id: String) async throws -> Playlist {
        let url = Net.url("https://c.y.qq.com/qzone/fcgi-bin/fcg_ucc_getcdinfo_byids_cp.fcg",
            [("type", "1"), ("json", "1"), ("utf8", "1"), ("onlysong", "0"), ("new_format", "1"),
             ("disstid", id), ("loginUin", "0"), ("hostUin", "0"), ("format", "json"),
             ("inCharset", "utf8"), ("outCharset", "utf-8"), ("notice", "0"),
             ("platform", "yqq.json"), ("needNewCode", "0")])
        let json = try await Net.json(url, headers: ["Referer": "https://y.qq.com/"])
        let cd = Net.list(json["cdlist"]).first ?? [:]
        let list = Net.list(cd["songlist"])
        let songs = list.map { item in
            let artists = Net.list(item["singer"]).map { Net.str($0["name"]) }.joined(separator: " / ")
            let album = Net.dict(item["album"])
            let albumMid = Net.str(album["mid"])
            let file = Net.dict(item["file"])
            return Song(name: Net.str(item["title"]).isEmpty ? Net.str(item["name"]) : Net.str(item["title"]),
                        artist: artists, album: Net.str(album["name"]),
                        cover: albumMid.isEmpty ? nil : "https://y.gtimg.cn/music/photo_new/T002R300x300M000\(albumMid).jpg",
                        durationMS: Net.int(item["interval"]) * 1000, platform: .qq,
                        handle: Net.str(item["mid"]),
                        mediaMid: Net.str(file["media_mid"]).isEmpty ? nil : Net.str(file["media_mid"]),
                        numericID: Net.str(item["id"]))
        }.filter { !$0.handle.isEmpty && !$0.name.isEmpty }
        guard !songs.isEmpty else { throw SodaError.message("歌单为空或无法读取") }
        return Playlist(name: Net.str(cd["dissname"]).isEmpty ? "导入歌单" : Net.str(cd["dissname"]), songs: songs)
    }

    static func firstMatch(_ text: String, pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    static func lyrics(for song: Song) async -> [(TimeInterval, String)] {
        var text = ""
        if song.platform == .netease {
            let url = Net.url("https://music.163.com/api/song/lyric",
                              [("id", song.handle), ("lv", "-1"), ("kv", "-1"), ("tv", "-1")])
            if let json = try? await Net.json(url, headers: ["Referer": "https://music.163.com/"]) {
                text = Net.str(Net.dict(json["lrc"])["lyric"])
            }
        } else if song.platform == .qq {
            let url = Net.url("https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg",
                              [("songmid", song.handle), ("format", "json"), ("nobase64", "1"), ("g_tk", "5381")])
            if let json = try? await Net.json(url, headers: ["Referer": "https://y.qq.com/"]) {
                text = Net.str(json["lyric"])
            }
        }
        if text.isEmpty {
            // Same-song lyric fallback via NetEase search.
            if let match = (try? await netease(song.name + " " + song.artist))?.first {
                let url = Net.url("https://music.163.com/api/song/lyric",
                                  [("id", match.handle), ("lv", "-1"), ("kv", "-1"), ("tv", "-1")])
                if let json = try? await Net.json(url, headers: ["Referer": "https://music.163.com/"]) {
                    text = Net.str(Net.dict(json["lrc"])["lyric"])
                }
            }
        }
        return parseLRC(text)
    }

    static func parseLRC(_ text: String) -> [(TimeInterval, String)] {
        var out: [(TimeInterval, String)] = []
        for line in text.split(separator: "\n") {
            let s = String(line)
            guard let close = s.firstIndex(of: "]"), s.hasPrefix("[") else { continue }
            let stamp = String(s[s.index(after: s.startIndex)..<close])
            let parts = stamp.split(separator: ":")
            guard parts.count == 2, let m = Double(parts[0]), let sec = Double(parts[1]) else { continue }
            let lyric = String(s[s.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            if !lyric.isEmpty { out.append((m * 60 + sec, lyric)) }
        }
        return out.sorted { $0.0 < $1.0 }
    }
}
