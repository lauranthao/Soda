import Foundation

/// NetEase private messages, on HAo's own MusicAPI/eapi transport.
///
/// Endpoint paths (`/msg/private/*`, `/user/getfollows/*`,
/// `/share/friends/resource`) and the wire shapes (`msgs` / `lastMsg`
/// as a JSON string).
///
/// NetEase-login only: the QQ data source has no equivalent (private
/// messages are unavailable under QQ), so every entry point gates on
/// a NetEase login and routes logged-out taps to the unified login
/// sheet instead of showing a dead button.

// MARK: - Contact

/// One follow of the logged-in NetEase account: a private-message
/// recipient. `userId` on the wire; the remark name wins over the
/// nickname for display, exactly as the contact list shows it.
struct MessageContact: Decodable, Hashable, Identifiable {
    let id: Int
    let nickname: String
    let avatarURLString: String?
    let signature: String?
    let remarkName: String?
    let mutual: Bool?

    var displayName: String {
        let remark = remarkName?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let remark, !remark.isEmpty else { return nickname }
        return remark
    }

    var avatarURL: URL? {
        guard let avatarURLString else { return nil }
        return URL(string: avatarURLString)
    }

    init(
        id: Int,
        nickname: String,
        avatarURLString: String? = nil,
        signature: String? = nil,
        remarkName: String? = nil,
        mutual: Bool? = nil
    ) {
        self.id = id
        self.nickname = nickname
        self.avatarURLString = avatarURLString
        self.signature = signature
        self.remarkName = remarkName
        self.mutual = mutual
    }

    enum CodingKeys: String, CodingKey {
        case id = "userId"
        case nickname
        case avatarURLString = "avatarUrl"
        case signature
        case remarkName
        case mutual
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id) ?? 0
        nickname = try container.decodeIfPresent(String.self, forKey: .nickname) ?? ""
        avatarURLString = try container.decodeIfPresent(String.self, forKey: .avatarURLString)
        signature = try container.decodeIfPresent(String.self, forKey: .signature)
        remarkName = try container.decodeIfPresent(String.self, forKey: .remarkName)
        mutual = try container.decodeIfPresent(Bool.self, forKey: .mutual)
    }
}

// MARK: - Shareable resource (sending)

/// A song, playlist or album that can be sent as a private message.
/// Carries only what the card shows and the endpoint needs: the wire
/// `type` string (`song` / `playlist` / `album`) and the id. Albums can
/// be received and sent as messages, but not forwarded to the timeline
/// (the server refuses them there).
enum MessageShareResource: Hashable, Identifiable {
    case song(Track)
    case playlist(id: Int, name: String, coverURL: String?, creatorName: String?)
    case album(id: Int, name: String, artistName: String?, coverURL: String?)

    var id: String { "\(resourceType)-\(resourceID)" }

    var resourceID: Int {
        switch self {
        case .song(let track): return track.id
        case .playlist(let id, _, _, _): return id
        case .album(let id, _, _, _): return id
        }
    }

    var resourceType: String {
        switch self {
        case .song: return "song"
        case .playlist: return "playlist"
        case .album: return "album"
        }
    }

    var kindTitle: String {
        switch self {
        case .song: return String(localized: "歌曲")
        case .playlist: return String(localized: "歌单")
        case .album: return String(localized: "专辑")
        }
    }

    var title: String {
        switch self {
        case .song(let track): return track.name
        case .playlist(_, let name, _, _): return name
        case .album(_, let name, _, _): return name
        }
    }

    var subtitle: String? {
        switch self {
        case .song(let track): return track.artistNames
        case .playlist(_, _, _, let creatorName): return creatorName
        case .album(_, _, let artistName, _): return artistName
        }
    }

    var artworkURL: URL? {
        switch self {
        case .song(let track):
            guard let picUrl = track.album.picUrl else { return nil }
            return URL(string: picUrl)
        case .playlist(_, _, let coverURL, _):
            guard let coverURL else { return nil }
            return URL(string: coverURL)
        case .album(_, _, _, let coverURL):
            guard let coverURL else { return nil }
            return URL(string: coverURL)
        }
    }

    var supportsTimelineSharing: Bool {
        switch self {
        case .song, .playlist: return true
        case .album: return false
        }
    }
}

// MARK: - Received resource card

/// What a received message's attached resource shows: kind, title,
/// subtitle and cover. Display-only on purpose — the wire object is a
/// partial song/playlist (no duration, no privilege), so it never
/// becomes a `Track`. Tapping a card resolves the real object:
/// songs through `MusicAPI.songDetails`, playlists/albums through
/// their detail pages.
struct MessageResourceCard: Hashable {
    enum Kind: String, Hashable {
        case song, playlist, album

        var title: String {
            switch self {
            case .song: return String(localized: "歌曲")
            case .playlist: return String(localized: "歌单")
            case .album: return String(localized: "专辑")
            }
        }
    }

    let kind: Kind
    let id: Int
    let title: String
    let subtitle: String?
    let coverURL: URL?
}

// MARK: - Message payload

/// One message's content: plain text, an attached resource, or both.
/// The wire `msg` field is itself a JSON string
/// (`{"msg":"...","song":{...}}`); anything unparseable falls back to
/// showing the raw string as text, so a new server shape never blanks
/// a message.
struct MessagePayload: Hashable {
    let text: String
    let resource: MessageResourceCard?

    var summary: String {
        if !text.isEmpty { return text }
        if let resource {
            return String(localized: "分享了\(resource.kind.title)：\(resource.title)")
        }
        return String(localized: "私信")
    }

    static func decode(_ serialized: String) -> MessagePayload {
        guard let data = serialized.data(using: .utf8),
              let wire = try? JSONDecoder().decode(MessagePayloadWire.self, from: data)
        else { return MessagePayload(text: serialized, resource: nil) }

        let resource: MessageResourceCard?
        if let song = wire.song {
            resource = MessageResourceCard(
                kind: .song, id: song.id, title: song.name ?? "",
                subtitle: song.artists?.map(\.name).joined(separator: " / "),
                coverURL: song.album.flatMap { $0.picUrl }.flatMap(URL.init(string:)))
        } else if let playlist = wire.playlist {
            resource = MessageResourceCard(
                kind: .playlist, id: playlist.id, title: playlist.name ?? "",
                subtitle: playlist.creatorNickname,
                coverURL: playlist.coverURL.flatMap(URL.init(string:)))
        } else if let album = wire.album {
            resource = MessageResourceCard(
                kind: .album, id: album.id, title: album.name ?? "",
                subtitle: album.artistName,
                coverURL: album.coverURL.flatMap(URL.init(string:)))
        } else {
            resource = nil
        }
        return MessagePayload(
            text: wire.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            resource: resource)
    }
}

/// The JSON-string wire shape of one message's `msg` field. Only the
/// display fields are read — playback resolves a song through
/// `MusicAPI.songDetails`, never from this partial object.
private struct MessagePayloadWire: Decodable {
    let message: String?
    let song: MessageWireSong?
    let playlist: MessageWirePlaylist?
    let album: MessageWireAlbum?

    enum CodingKeys: String, CodingKey {
        case message = "msg"
        case song, playlist, album
    }
}

private struct MessageWireSong: Decodable {
    let id: Int
    let name: String?
    let artists: [ArtistRef]?
    let album: AlbumRef?

    enum CodingKeys: String, CodingKey {
        case id, name
        case artists = "ar"
        case album = "al"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id) ?? 0
        name = try container.decodeIfPresent(String.self, forKey: .name)
        artists = try container.decodeIfPresent([ArtistRef].self, forKey: .artists)
        album = try container.decodeIfPresent(AlbumRef.self, forKey: .album)
    }
}

private struct MessageWirePlaylist: Decodable {
    let id: Int
    let name: String?
    let coverURL: String?
    let creatorNickname: String?

    enum CodingKeys: String, CodingKey {
        case id, name
        case coverURL = "coverImgUrl"
        case picUrl
        case creator
    }

    enum CreatorKeys: String, CodingKey {
        case nickname
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id) ?? 0
        name = try container.decodeIfPresent(String.self, forKey: .name)
        coverURL = try container.decodeIfPresent(String.self, forKey: .coverURL)
            ?? container.decodeIfPresent(String.self, forKey: .picUrl)
        if let creator = try? container.nestedContainer(keyedBy: CreatorKeys.self, forKey: .creator) {
            creatorNickname = try creator.decodeIfPresent(String.self, forKey: .nickname)
        } else {
            creatorNickname = nil
        }
    }
}

private struct MessageWireAlbum: Decodable {
    let id: Int
    let name: String?
    let coverURL: String?
    let artistName: String?

    enum CodingKeys: String, CodingKey {
        case id, name
        case coverURL = "picUrl"
        case artist
    }

    enum ArtistKeys: String, CodingKey {
        case name
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id) ?? 0
        name = try container.decodeIfPresent(String.self, forKey: .name)
        coverURL = try container.decodeIfPresent(String.self, forKey: .coverURL)
        if let artist = try? container.nestedContainer(keyedBy: ArtistKeys.self, forKey: .artist) {
            artistName = try artist.decodeIfPresent(String.self, forKey: .name)
        } else {
            artistName = nil
        }
    }
}

// MARK: - Conversation + message

/// One private-message conversation: the other party, the last message,
/// and the unread count. `lastMsg` arrives as a JSON string, decoded
/// into a payload by `MessagePayload.decode`.
struct PrivateConversation: Decodable, Hashable, Identifiable {
    let fromUser: MessageContact?
    let toUser: MessageContact?
    let lastMessageTime: Int64
    let lastMessage: MessagePayload
    var unreadCount: Int

    var id: String {
        [fromUser?.id ?? 0, toUser?.id ?? 0].sorted().map(String.init).joined(separator: "-")
    }

    /// The other party: whoever is not the logged-in user. Falls back
    /// to whichever side exists, so a malformed conversation still
    /// opens instead of vanishing.
    func participant(currentUserID: Int) -> MessageContact {
        if let fromUser, fromUser.id != currentUserID { return fromUser }
        if let toUser, toUser.id != currentUserID { return toUser }
        return fromUser ?? toUser ?? MessageContact(id: 0, nickname: String(localized: "网易云用户"))
    }

    /// Newest first. Pure: unit-tested in MessagesTests.
    static func sortedByRecency(_ conversations: [PrivateConversation]) -> [PrivateConversation] {
        conversations.sorted { $0.lastMessageTime > $1.lastMessageTime }
    }

    /// Total unread across conversations. Pure: unit-tested.
    static func totalUnreadCount(_ conversations: [PrivateConversation]) -> Int {
        conversations.reduce(0) { $0 + max(0, $1.unreadCount) }
    }

    enum CodingKeys: String, CodingKey {
        case fromUser, toUser
        case lastMessageTime = "lastMsgTime"
        case lastMessage = "lastMsg"
        case unreadCount = "newMsgCount"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fromUser = try container.decodeIfPresent(MessageContact.self, forKey: .fromUser)
        toUser = try container.decodeIfPresent(MessageContact.self, forKey: .toUser)
        lastMessageTime = try container.decodeIfPresent(Int64.self, forKey: .lastMessageTime) ?? 0
        let serialized = try container.decodeIfPresent(String.self, forKey: .lastMessage) ?? ""
        lastMessage = .decode(serialized)
        unreadCount = try container.decodeIfPresent(Int.self, forKey: .unreadCount) ?? 0
    }
}

/// One message inside a conversation.
struct PrivateMessage: Decodable, Hashable, Identifiable {
    let id: Int64
    let fromUser: MessageContact?
    let toUser: MessageContact?
    let time: Int64
    let payload: MessagePayload

    func isOutgoing(currentUserID: Int) -> Bool {
        fromUser?.id == currentUserID
    }

    enum CodingKeys: String, CodingKey {
        case id, fromUser, toUser, time
        case payload = "msg"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fromUser = try container.decodeIfPresent(MessageContact.self, forKey: .fromUser)
        toUser = try container.decodeIfPresent(MessageContact.self, forKey: .toUser)
        time = try container.decodeIfPresent(Int64.self, forKey: .time) ?? 0
        id = try container.decodeIfPresent(Int64.self, forKey: .id) ?? time
        let serialized = try container.decodeIfPresent(String.self, forKey: .payload) ?? ""
        payload = .decode(serialized)
    }
}

// MARK: - Responses

struct PrivateConversationsResponse: Decodable {
    let code: Int
    let messages: [PrivateConversation]
    let more: Bool?
    let message: String?

    enum CodingKeys: String, CodingKey {
        case code, more, message
        case messages = "msgs"
    }
}

struct PrivateMessageHistoryResponse: Decodable {
    let code: Int
    let messages: [PrivateMessage]
    let more: Bool?
    let message: String?

    enum CodingKeys: String, CodingKey {
        case code, more, message
        case messages = "msgs"
    }
}

struct FollowsResponse: Decodable {
    let code: Int
    let follow: [MessageContact]
    let more: Bool?
    let message: String?

    enum CodingKeys: String, CodingKey {
        case code, follow, more, message
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = try container.decodeIfPresent(Int.self, forKey: .code) ?? 200
        follow = try container.decodeIfPresent([MessageContact].self, forKey: .follow) ?? []
        more = try container.decodeIfPresent(Bool.self, forKey: .more)
        message = try container.decodeIfPresent(String.self, forKey: .message)
    }
}
