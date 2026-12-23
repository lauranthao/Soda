import SwiftUI
import UIKit

/// Share deep links: artist / album / playlist / song shares
/// carry a cover image plus a link. The link lands on the
/// Soda site share page, which shows the card, an "open in
/// Soda" button (soda:// scheme) and download buttons for
/// people without the app. The payload travels base64url in
/// the path so every platform parses the same bytes.
struct SodaSharePayload: Identifiable {
    var kind: String          // song / artist / album / playlist / mine
    var title: String
    var subtitle: String
    var cover: String?
    var fields: [String: Any] = [:]
    var id: String { kind + ":" + title }

    // Not github.io: WeChat blocks that domain outright
    // ("已停止访问该网页", seen 2026-12-24). Not statically
    // or jsDelivr either: they serve .html as text/plain, so
    // the share page opened as raw source (seen 2026-12-24).
    // githack served text/html but would not open from the
    // mainland (seen 2026-12-24). The Worker page serves
    // text/html, but WeChat blocks workers.dev outright
    // too (seen 2026-12-24): every free shared domain
    // tried is either blocked by WeChat, unreachable
    // from the mainland, or served as raw source. So
    // WeChat sharing rides a copy code instead: the
    // recipient copies the whole share text, opens
    // Soda, and the app reads the code off the
    // clipboard. The link stays for outside WeChat.
    static let siteBase =
        "https://hao-music-source.hao030610.workers.dev/share"
    static let backupBase =
        "https://raw.githack.com/lauranthao/Soda/main/docs/share.html"

    var encoded: String {
        var dict: [String: Any] = [
            "t": kind, "title": title, "sub": subtitle,
        ]
        if let cover, !cover.isEmpty, !cover.hasPrefix("/") {
            dict["cover"] = cover
        }
        for (key, value) in fields { dict[key] = value }
        let data = (try? JSONSerialization.data(withJSONObject: dict))
            ?? Data()
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    var webURL: URL {
        URL(string: "\(Self.siteBase)?d=\(encoded)&v=171")!
    }
    var appURL: URL {
        URL(string: "soda://share/d/\(encoded)")!
    }
    var backupURL: URL {
        URL(string: "\(Self.backupBase)?d=\(encoded)&v=171")!
    }
    /// No web link in the shared text: every free shared
    /// domain tried (github.io, workers.dev, githack,
    /// statically, jsDelivr) is blocked by WeChat,
    /// unreachable from the mainland, or served as raw
    /// source, and the link in the text is exactly what
    /// the recipient taps into the blocked page. The
    /// copy code is the share; a tappable link that
    /// opens the app needs an owned domain with a
    /// Universal Link (or the WeChat Open Platform SDK
    /// with its own AppID and Universal Link), neither
    /// of which a free shared domain can provide.
    var text: String {
        let head = subtitle.isEmpty ? title : "\(title) · \(subtitle)"
        return "\(head)"
            + "\n复制整段文字，打开 Soda 就能听"
            + "\nSODA口令：\(encoded)"
    }

    static func lineCode(_ platform: Platform) -> Int {
        switch platform {
        case .netease: return 1
        case .qq: return 2
        case .kugou: return 3
        case .kuwo: return 4
        case .qishui: return 5
        case .bodian: return 6
        case .migu: return 7
        case .spotify: return 8
        case .youtube: return 9
        case .local: return 0
        }
    }
    static func platform(lineCode: Int) -> Platform {
        switch lineCode {
        case 1: return .netease
        case 2: return .qq
        case 3: return .kugou
        case 4: return .kuwo
        case 5: return .qishui
        case 6: return .bodian
        case 7: return .migu
        case 8: return .spotify
        case 9: return .youtube
        default: return .local
        }
    }
    static func songFields(_ song: Song) -> [String: Any] {
        var fields: [String: Any] = [
            "line": lineCode(song.platform),
            "handle": song.handle,
            "artist": song.artist,
            "album": song.album,
            "dur": song.durationMS,
        ]
        if let mediaMid = song.mediaMid { fields["media"] = mediaMid }
        if let numericID = song.numericID { fields["nid"] = numericID }
        if let contentID = song.contentID { fields["cid"] = contentID }
        return fields
    }
    static func song(_ song: Song) -> SodaSharePayload {
        SodaSharePayload(kind: "song", title: song.name,
                         subtitle: song.artist, cover: song.cover,
                         fields: songFields(song))
    }
    static func artist(_ artist: ArtistHit,
                       cover: String? = nil) -> SodaSharePayload {
        SodaSharePayload(kind: "artist", title: artist.name,
                         subtitle: "歌手",
                         cover: cover ?? artist.cover,
                         fields: ["id": artist.id])
    }
    static func album(_ album: AlbumHit) -> SodaSharePayload {
        SodaSharePayload(kind: "album", title: album.name,
                         subtitle: album.artist.isEmpty
                            ? "专辑" : album.artist,
                         cover: album.cover,
                         fields: ["id": album.id,
                                  "artist": album.artist])
    }
    static func playlist(_ hit: PlaylistHit) -> SodaSharePayload {
        SodaSharePayload(kind: "playlist", title: hit.name,
                         subtitle: "歌单", cover: hit.cover,
                         fields: ["id": hit.id])
    }
    /// A playlist owned on this phone has no server id, so
    /// the songs travel inside the link itself (capped so
    /// the link stays pasteable).
    static func ownPlaylist(_ playlist: Playlist) -> SodaSharePayload {
        let songs = playlist.songs.prefix(100).map { song -> [String: Any] in
            var dict = songFields(song)
            dict["title"] = song.name
            dict["sub"] = song.artist
            if let cover = song.cover, !cover.hasPrefix("/") {
                dict["cover"] = cover
            }
            return dict
        }
        return SodaSharePayload(
            kind: "mine", title: playlist.name,
            subtitle: "歌单 · \(playlist.songs.count) 首",
            cover: playlist.songs.first?.cover,
            fields: ["songs": songs])
    }
}

enum SodaDeepLink: Identifiable {
    case song(Song)
    case artist(ArtistHit)
    case album(AlbumHit)
    case playlist(PlaylistHit)
    case ownPlaylist(Playlist)
    var id: String {
        switch self {
        case .song(let song): return "song-" + song.id
        case .artist(let hit): return "artist-" + hit.id
        case .album(let hit): return "album-" + hit.id
        case .playlist(let hit): return "playlist-" + hit.id
        case .ownPlaylist(let list): return "mine-" + list.name
        }
    }

    /// Extracts the copy code from shared text pasted or
    /// copied out of WeChat, where the link itself is
    /// blocked. Also accepts a bare soda:// link or a
    /// share-page URL inside the text.
    static func parse(text: String) -> SodaDeepLink? {
        let pattern = "SODA口令[:：]\\s*([A-Za-z0-9\\-_]+)"
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(
               in: text,
               range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range(at: 1), in: text) {
            return parse(URL(string:
                "soda://share/d/\(text[range])")!)
        }
        for token in text.split(whereSeparator: {
            $0.isWhitespace || $0 == "\n"
        }) {
            if let url = URL(string: String(token)),
               url.scheme == "soda"
                || url.absoluteString.contains("?d="),
               let link = parse(url) {
                return link
            }
        }
        return nil
    }

    /// Accepts soda://share/d/<data> and the site share page
    /// URL with ?d=<data>.
    static func parse(_ url: URL) -> SodaDeepLink? {
        var encoded: String?
        if url.scheme == "soda" {
            encoded = url.pathComponents.last
        } else if let query = URLComponents(
            url: url, resolvingAgainstBaseURL: false)?.queryItems {
            encoded = query.first(where: { $0.name == "d" })?.value
        }
        guard let encoded, !encoded.isEmpty else { return nil }
        var base64 = encoded
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64),
              let dict = (try? JSONSerialization.jsonObject(with: data))
                as? [String: Any],
              let kind = dict["t"] as? String
        else { return nil }
        let title = dict["title"] as? String ?? ""
        let cover = dict["cover"] as? String
        func song(from fields: [String: Any]) -> Song {
            Song(name: fields["title"] as? String ?? title,
                 artist: fields["artist"] as? String
                    ?? fields["sub"] as? String ?? "",
                 album: fields["album"] as? String ?? "",
                 cover: fields["cover"] as? String ?? cover,
                 durationMS: fields["dur"] as? Int ?? 0,
                 platform: SodaSharePayload.platform(
                    lineCode: fields["line"] as? Int ?? 0),
                 handle: fields["handle"] as? String ?? "",
                 mediaMid: fields["media"] as? String,
                 numericID: fields["nid"] as? String,
                 contentID: fields["cid"] as? String)
        }
        switch kind {
        case "song":
            let parsed = song(from: dict)
            guard !parsed.handle.isEmpty,
                  parsed.platform != .local else { return nil }
            return .song(parsed)
        case "artist":
            guard let id = dict["id"] as? String, !id.isEmpty
            else { return nil }
            return .artist(ArtistHit(id: id, name: title,
                                     cover: cover, detail: ""))
        case "album":
            guard let id = dict["id"] as? String, !id.isEmpty
            else { return nil }
            return .album(AlbumHit(
                id: id, name: title,
                artist: dict["artist"] as? String ?? "",
                cover: cover, detail: ""))
        case "playlist":
            guard let id = dict["id"] as? String, !id.isEmpty
            else { return nil }
            return .playlist(PlaylistHit(id: id, name: title,
                                         cover: cover, detail: ""))
        case "mine":
            let rows = dict["songs"] as? [[String: Any]] ?? []
            let songs = rows.map { song(from: $0) }
                .filter { !$0.handle.isEmpty && $0.platform != .local }
            guard !songs.isEmpty else { return nil }
            return .ownPlaylist(Playlist(name: title, songs: songs))
        default:
            return nil
        }
    }
}

enum SodaShare {
    /// System share sheet with the cover image, the text and
    /// the link together, so WeChat and friends get a card
    /// with a picture instead of bare words.
    @MainActor
    static func present(_ payload: SodaSharePayload) {
        // Remember our own code so returning to Soda after
        // sharing does not open our own share back at us.
        UserDefaults.standard.set(
            payload.encoded, forKey: "soda.shareLastShared")
        Task { @MainActor in
            let image = await CoverCache.shared.image(
                for: payload.cover, large: true)
                ?? cardImage(payload)
            let items: [Any] = [payload.text, image]
            let controller = UIActivityViewController(
                activityItems: items, applicationActivities: nil)
            guard let presenter = topViewController() else { return }
            if let popover = controller.popoverPresentationController {
                popover.sourceView = presenter.view
                popover.sourceRect = CGRect(
                    x: presenter.view.bounds.midX,
                    y: presenter.view.bounds.midY,
                    width: 1, height: 1)
            }
            presenter.present(controller, animated: true)
        }
    }

    @MainActor
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }
            .first(where: { $0.isKeyWindow })
            ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }

    /// Fallback share picture when there is no cover: a
    /// simple card, never a blank share.
    private static func cardImage(_ payload: SodaSharePayload) -> UIImage {
        let size = CGSize(width: 600, height: 600)
        return UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor(red: 0.05, green: 0.35, blue: 0.42,
                                  alpha: 1).cgColor,
                          UIColor(red: 0.02, green: 0.10, blue: 0.16,
                                  alpha: 1).cgColor]
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors as CFArray, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(
                    gradient, start: .zero,
                    end: CGPoint(x: size.width, y: size.height),
                    options: [])
            }
            let titleStyle = NSMutableParagraphStyle()
            titleStyle.alignment = .center
            (payload.title as NSString).draw(
                in: CGRect(x: 40, y: 240, width: 520, height: 120),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 44, weight: .bold),
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: titleStyle,
                ])
            (payload.subtitle as NSString).draw(
                in: CGRect(x: 40, y: 370, width: 520, height: 50),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 28),
                    .foregroundColor: UIColor.white.withAlphaComponent(0.75),
                    .paragraphStyle: titleStyle,
                ])
            ("Soda" as NSString).draw(
                in: CGRect(x: 40, y: 510, width: 520, height: 40),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 26, weight: .semibold),
                    .foregroundColor: UIColor.white.withAlphaComponent(0.55),
                    .paragraphStyle: titleStyle,
                ])
        }
    }
}

/// A shared own-playlist opened from a link: play it here,
/// or collect it into the library.
struct SharedPlaylistView: View {
    @EnvironmentObject var library: Library
    let playlist: Playlist
    @State private var saved = false
    var body: some View {
        SongListView(
            title: playlist.name, songs: playlist.songs,
            cover: playlist.songs.first?.cover,
            subtitle: "分享的歌单 · \(playlist.songs.count) 首",
            favourite: .init(
                isOn: saved,
                label: saved ? "已收藏到我的歌单" : "收藏到我的歌单",
                toggle: {
                    guard !saved else { return }
                    library.addPlaylist(Playlist(
                        name: playlist.name, songs: playlist.songs))
                    saved = true
                }),
            sharePayload: .ownPlaylist(playlist))
    }
}
