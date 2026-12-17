import Foundation

/// NetEase 一起听 (listen-together) endpoints, batch leg B.
///
/// Endpoint paths and payload shapes for the NetEase listen-together
/// API, implemented on HAo's own transport (`MusicClient.eapi`). All
/// routes are NetEase-only: the feature is gated on a NetEase login and
/// never runs under another provider (see `ListenTogetherStore`).
///
/// Notes on the routes:
/// - Status (`/api/listen/together/status/get`) is eapi here. The
///   weapi variant falls back to eapi on an empty body; HAo has no
///   weapi client, so eapi alone is the honest choice — not a
///   downgrade to work around.
/// - `playlistParam` / `commandInfo` are JSON strings inside the form
///   payload, exactly as the server expects them.
extension MusicAPI {
    // MARK: - Wire models

    /// A NetEase id that arrives as either a JSON string or a number.
    /// The room endpoints flip between the two per field, so decoding
    /// must accept both instead of assuming one shape.
    struct ListenTogetherFlexibleID: Decodable, Hashable {
        let rawValue: String

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(String.self) {
                rawValue = value
            } else if let value = try? container.decode(Int64.self) {
                rawValue = String(value)
            } else if let value = try? container.decode(Double.self) {
                rawValue = String(format: "%.0f", value)
            } else {
                throw DecodingError.typeMismatch(
                    String.self,
                    DecodingError.Context(
                        codingPath: decoder.codingPath,
                        debugDescription: "Expected a string or numeric id"
                    )
                )
            }
        }
    }

    /// A NetEase integer that arrives as either a JSON number or a string.
    struct ListenTogetherFlexibleInt: Decodable {
        let value: Int64

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let integer = try? container.decode(Int64.self) {
                value = integer
            } else if let string = try? container.decode(String.self),
                      let integer = Int64(string) {
                value = integer
            } else if let number = try? container.decode(Double.self) {
                value = Int64(number)
            } else {
                throw DecodingError.typeMismatch(
                    Int64.self,
                    DecodingError.Context(
                        codingPath: decoder.codingPath,
                        debugDescription: "Expected an integer or numeric string"
                    )
                )
            }
        }
    }

    struct ListenTogetherUser: Decodable, Hashable, Identifiable {
        let id: String
        let nickname: String
        let avatarURLString: String?

        var avatarURL: URL? {
            guard let avatarURLString, !avatarURLString.isEmpty else { return nil }
            return avatarURLString.resizedImageURL(80)
        }

        private enum CodingKeys: String, CodingKey {
            case id = "userId"
            case nickname
            case avatarURLString = "avatarUrl"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = (try? container.decode(
                ListenTogetherFlexibleID.self,
                forKey: .id
            ))?.rawValue ?? ""
            nickname = try container.decodeIfPresent(
                String.self,
                forKey: .nickname
            ) ?? String(localized: "网易云用户")
            avatarURLString = try container.decodeIfPresent(
                String.self,
                forKey: .avatarURLString
            )
        }
    }

    struct ListenTogetherRoom: Decodable, Hashable, Identifiable {
        let id: String
        let creatorID: String
        let users: [ListenTogetherUser]
        let roomCreateTime: Int64?
        let effectiveDurationMilliseconds: Int64?

        private enum CodingKeys: String, CodingKey {
            case id = "roomId"
            case creatorID = "creatorId"
            case users = "roomUsers"
            case roomCreateTime
            case effectiveDurationMilliseconds = "effectiveDurationMs"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = (try? container.decode(
                ListenTogetherFlexibleID.self,
                forKey: .id
            ))?.rawValue ?? ""
            creatorID = (try? container.decode(
                ListenTogetherFlexibleID.self,
                forKey: .creatorID
            ))?.rawValue ?? ""
            users = try container.decodeIfPresent(
                [ListenTogetherUser].self,
                forKey: .users
            ) ?? []
            roomCreateTime = (try? container.decode(
                ListenTogetherFlexibleInt.self,
                forKey: .roomCreateTime
            ))?.value
            effectiveDurationMilliseconds = (try? container.decode(
                ListenTogetherFlexibleInt.self,
                forKey: .effectiveDurationMilliseconds
            ))?.value
        }
    }

    struct ListenTogetherRoomPayload: Decodable {
        let type: String?
        let roomInfo: ListenTogetherRoom?
        let hintText: String?
    }

    struct ListenTogetherRoomResponse: Decodable {
        let code: Int
        let data: ListenTogetherRoomPayload?
        let message: String?
    }

    struct ListenTogetherRoomStatus: Decodable {
        let isInRoom: Bool
        let roomInfo: ListenTogetherRoom?
        let status: String?

        private enum CodingKeys: String, CodingKey {
            case isInRoom = "inRoom"
            case roomInfo
            case status
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            isInRoom = try container.decodeIfPresent(
                Bool.self,
                forKey: .isInRoom
            ) ?? false
            roomInfo = try container.decodeIfPresent(
                ListenTogetherRoom.self,
                forKey: .roomInfo
            )
            status = try container.decodeIfPresent(
                String.self,
                forKey: .status
            )
        }
    }

    struct ListenTogetherRoomStatusResponse: Decodable {
        let code: Int
        let data: ListenTogetherRoomStatus?
        let message: String?
    }

    struct ListenTogetherRoomCheck: Decodable {
        let isJoinable: Bool
        let type: String?
        let status: String?

        private enum CodingKeys: String, CodingKey {
            case isJoinable = "joinable"
            case type
            case status
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            isJoinable = try container.decodeIfPresent(
                Bool.self,
                forKey: .isJoinable
            ) ?? false
            type = try container.decodeIfPresent(String.self, forKey: .type)
            status = try container.decodeIfPresent(
                String.self,
                forKey: .status
            )
        }
    }

    struct ListenTogetherRoomCheckResponse: Decodable {
        let code: Int
        let data: ListenTogetherRoomCheck?
        let message: String?
    }

    struct ListenTogetherActionResult: Decodable {
        let result: Bool?
        let timeSpan: Int?
        let success: Bool?
    }

    struct ListenTogetherActionResponse: Decodable {
        let code: Int
        let data: ListenTogetherActionResult?
        let message: String?
    }

    struct ListenTogetherPlaybackPayload: Decodable {
        let playlist: ListenTogetherPlaylistSnapshot?
        let playCommand: ListenTogetherPlayCommand?
    }

    struct ListenTogetherPlaybackResponse: Decodable {
        let code: Int
        let data: ListenTogetherPlaybackPayload?
        let message: String?
    }

    struct ListenTogetherPlaylistSnapshot: Decodable, Hashable {
        let displayList: ListenTogetherSongList?
        let randomList: ListenTogetherSongList?
        let playMode: String?
        let replace: Bool?
        let versions: [ListenTogetherPlaylistVersion]

        private enum CodingKeys: String, CodingKey {
            case displayList
            case randomList
            case playMode
            case replace
            case versions = "version"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            displayList = try container.decodeIfPresent(
                ListenTogetherSongList.self,
                forKey: .displayList
            )
            randomList = try container.decodeIfPresent(
                ListenTogetherSongList.self,
                forKey: .randomList
            )
            playMode = try container.decodeIfPresent(
                String.self,
                forKey: .playMode
            )
            replace = try container.decodeIfPresent(
                Bool.self,
                forKey: .replace
            )
            versions = try container.decodeIfPresent(
                [ListenTogetherPlaylistVersion].self,
                forKey: .versions
            ) ?? []
        }

        /// The song ids in playback order. The random list wins only in
        /// a random/shuffle play mode, mirroring the server's meaning.
        var playbackSongIDs: [Int] {
            let identifiers: [ListenTogetherFlexibleID]
            if isRandomMode,
               let randomResult = randomList?.result,
               !randomResult.isEmpty {
                identifiers = randomResult
            } else {
                identifiers = displayList?.result ?? []
            }
            var seen: Set<Int> = []
            return identifiers.compactMap { identifier in
                guard let id = Int(identifier.rawValue),
                      id > 0,
                      seen.insert(id).inserted else {
                    return nil
                }
                return id
            }
        }

        private var isRandomMode: Bool {
            guard let mode = playMode?.uppercased() else { return false }
            return mode.contains("RANDOM") || mode.contains("SHUFFLE")
        }
    }

    struct ListenTogetherSongList: Decodable, Hashable {
        let changed: Bool?
        let result: [ListenTogetherFlexibleID]
        let recommendedSongIDs: [ListenTogetherFlexibleID]

        private enum CodingKeys: String, CodingKey {
            case changed
            case result
            case recommendedSongIDs = "rcmdSongIds"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            changed = try container.decodeIfPresent(
                Bool.self,
                forKey: .changed
            )
            result = try container.decodeIfPresent(
                [ListenTogetherFlexibleID].self,
                forKey: .result
            ) ?? []
            recommendedSongIDs = try container.decodeIfPresent(
                [ListenTogetherFlexibleID].self,
                forKey: .recommendedSongIDs
            ) ?? []
        }
    }

    struct ListenTogetherPlaylistVersion: Decodable, Hashable {
        let userID: String
        let version: Int

        private enum CodingKeys: String, CodingKey {
            case userID = "userId"
            case version
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            userID = (try? container.decode(
                ListenTogetherFlexibleID.self,
                forKey: .userID
            ))?.rawValue ?? ""
            version = Int(
                (try? container.decode(
                    ListenTogetherFlexibleInt.self,
                    forKey: .version
                ))?.value ?? 0
            )
        }
    }

    struct ListenTogetherPlayCommand: Decodable, Hashable {
        let userID: String?
        let commandType: String?
        let formerSongID: String?
        let targetSongID: String?
        let progressMilliseconds: Int64
        let playStatus: String?
        let clientSequence: Int64
        let serverSequence: Int64

        private enum CodingKeys: String, CodingKey {
            case userID = "userId"
            case commandType
            case formerSongID = "formerSongId"
            case targetSongID = "targetSongId"
            case progressMilliseconds = "progress"
            case playStatus
            case clientSequence = "clientSeq"
            case serverSequence = "serverSeq"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            userID = (try? container.decode(
                ListenTogetherFlexibleID.self,
                forKey: .userID
            ))?.rawValue
            commandType = try container.decodeIfPresent(
                String.self,
                forKey: .commandType
            )
            formerSongID = (try? container.decode(
                ListenTogetherFlexibleID.self,
                forKey: .formerSongID
            ))?.rawValue
            targetSongID = (try? container.decode(
                ListenTogetherFlexibleID.self,
                forKey: .targetSongID
            ))?.rawValue
            progressMilliseconds = (try? container.decode(
                ListenTogetherFlexibleInt.self,
                forKey: .progressMilliseconds
            ))?.value ?? 0
            playStatus = try container.decodeIfPresent(
                String.self,
                forKey: .playStatus
            )
            clientSequence = (try? container.decode(
                ListenTogetherFlexibleInt.self,
                forKey: .clientSequence
            ))?.value ?? 0
            serverSequence = (try? container.decode(
                ListenTogetherFlexibleInt.self,
                forKey: .serverSequence
            ))?.value ?? 0
        }

        var targetSongNumericID: Int? {
            targetSongID.flatMap(Int.init)
        }

        var shouldPlay: Bool? {
            switch playStatus?.uppercased() {
            case "PLAY", "PLAYING":
                true
            case "PAUSE", "PAUSED":
                false
            default:
                switch commandType?.uppercased() {
                case "PLAY", "GOTO", "NEXT", "PREV":
                    true
                case "PAUSE":
                    false
                default:
                    nil
                }
            }
        }
    }

    // MARK: - Endpoints

    /// Creates a room for the song playing now. The server seeds the
    /// room from the caller's current playback; the store reports the
    /// playlist and the first playback command right after.
    static func createListenTogetherRoom() async throws -> ListenTogetherRoomPayload {
        let data = try await MusicClient.shared.eapi(
            "/listen/together/room/create",
            ["refer": "songplay_more"]
        )
        let response = try MusicClient.shared.decoded(ListenTogetherRoomResponse.self, from: data)
        guard let payload = response.data,
              let room = payload.roomInfo,
              !room.id.isEmpty else {
            throw MusicAPIError.decoding(String(localized: "创建房间失败：服务器没有返回房间"))
        }
        return payload
    }

    /// Whether this account is currently in a room (used for restore
    /// after launch / login, and to notice a room that ended elsewhere).
    static func listenTogetherRoomStatus() async throws -> ListenTogetherRoomStatus {
        let data = try await MusicClient.shared.eapi("/listen/together/status/get")
        let response = try MusicClient.shared.decoded(ListenTogetherRoomStatusResponse.self, from: data)
        guard let status = response.data else {
            throw MusicAPIError.decoding(String(localized: "读取房间状态失败"))
        }
        return status
    }

    /// Whether a room id can still be joined, before accepting it.
    static func checkListenTogetherRoom(roomID: String) async throws -> ListenTogetherRoomCheck {
        let data = try await MusicClient.shared.eapi(
            "/listen/together/room/check",
            ["roomId": roomID]
        )
        let response = try MusicClient.shared.decoded(ListenTogetherRoomCheckResponse.self, from: data)
        guard let check = response.data else {
            throw MusicAPIError.decoding(String(localized: "读取房间信息失败"))
        }
        return check
    }

    /// Accepts an invitation link (room id + inviter id).
    static func acceptListenTogetherInvitation(
        roomID: String,
        inviterID: String
    ) async throws -> ListenTogetherRoomPayload {
        let data = try await MusicClient.shared.eapi(
            "/listen/together/play/invitation/accept",
            [
                "refer": "inbox_invite",
                "roomId": roomID,
                "inviterId": inviterID,
            ]
        )
        let response = try MusicClient.shared.decoded(ListenTogetherRoomResponse.self, from: data)
        guard let payload = response.data else {
            throw MusicAPIError.decoding(String(localized: "加入房间失败：服务器没有返回房间"))
        }
        return payload
    }

    /// The room's current playlist snapshot + latest playback command.
    /// Polled once a second while in a room; the store only acts when
    /// the playlist or the command changed since the last poll.
    static func listenTogetherPlayback(roomID: String) async throws -> ListenTogetherPlaybackPayload {
        let data = try await MusicClient.shared.eapi(
            "/listen/together/sync/playlist/get",
            ["roomId": roomID]
        )
        let response = try MusicClient.shared.decoded(ListenTogetherPlaybackResponse.self, from: data)
        guard let payload = response.data else {
            throw MusicAPIError.decoding(String(localized: "读取房间播放状态失败"))
        }
        return payload
    }

    /// Reports the room playlist (host only: the host drives the list).
    /// `displaySongIDs` is the listed order; `randomSongIDs` the
    /// shuffled order when shuffle is on, else the same list.
    static func reportListenTogetherPlaylist(
        roomID: String,
        userID: Int,
        version: Int,
        displaySongIDs: [Int],
        randomSongIDs: [Int],
        commandType: String = "REPLACE"
    ) async throws {
        let playlist = try listenTogetherJSONString([
            "commandType": commandType,
            "version": [
                [
                    "userId": userID,
                    "version": version,
                ],
            ],
            "anchorSongId": "",
            "anchorPosition": -1,
            "randomList": randomSongIDs.map(String.init),
            "displayList": displaySongIDs.map(String.init),
        ])
        let data = try await MusicClient.shared.eapi(
            "/listen/together/sync/list/command/report",
            [
                "roomId": roomID,
                "playlistParam": playlist,
            ]
        )
        let response = try MusicClient.shared.decoded(ListenTogetherActionResponse.self, from: data)
        try validateListenTogetherAction(response)
    }

    /// Reports one playback command (play / pause / next / prev /
    /// go-to / progress). Every member reports their own transport
    /// changes; the server broadcasts the latest, and members follow
    /// it (except their own echo — see `ListenTogetherSync.isEcho`).
    static func reportListenTogetherCommand(
        roomID: String,
        commandType: ListenTogetherCommandType,
        progressMilliseconds: Int64,
        isPlaying: Bool,
        formerSongID: Int?,
        targetSongID: Int,
        clientSequence: Int
    ) async throws {
        let command = try listenTogetherJSONString([
            "commandType": commandType.rawValue,
            "progress": max(progressMilliseconds, 0),
            "playStatus": isPlaying ? "PLAY" : "PAUSE",
            "formerSongId": String(formerSongID ?? -1),
            "targetSongId": String(targetSongID),
            "clientSeq": clientSequence,
        ])
        let data = try await MusicClient.shared.eapi(
            "/listen/together/play/command/report",
            [
                "roomId": roomID,
                "commandInfo": command,
            ]
        )
        let response = try MusicClient.shared.decoded(ListenTogetherActionResponse.self, from: data)
        try validateListenTogetherAction(response)
    }

    /// Keeps the room alive. Sent with the room-status poll (first tick
    /// and every fifth tick). Returns the server's time span, if any.
    @discardableResult
    static func sendListenTogetherHeartbeat(
        roomID: String,
        songID: Int,
        isPlaying: Bool,
        progressMilliseconds: Int64
    ) async throws -> Int? {
        let data = try await MusicClient.shared.eapi(
            "/listen/together/heartbeat",
            [
                "roomId": roomID,
                "songId": songID,
                "playStatus": isPlaying ? "PLAY" : "PAUSE",
                "progress": max(progressMilliseconds, 0),
            ]
        )
        let response = try MusicClient.shared.decoded(ListenTogetherActionResponse.self, from: data)
        try validateListenTogetherAction(response)
        return response.data?.timeSpan
    }

    /// Ends (host) or leaves (member) the room. A failed end still
    /// clears the local session — the local room is over either way.
    static func endListenTogetherRoom(roomID: String) async throws {
        let data = try await MusicClient.shared.eapi(
            "/listen/together/end/v2",
            ["roomId": roomID]
        )
        let response = try MusicClient.shared.decoded(ListenTogetherActionResponse.self, from: data)
        if response.data?.success == false || response.data?.result == false {
            throw MusicAPIError.business(
                code: response.code,
                message: response.message ?? String(localized: "结束房间失败")
            )
        }
    }

    private static func validateListenTogetherAction(
        _ response: ListenTogetherActionResponse
    ) throws {
        if response.data?.result == false || response.data?.success == false {
            throw MusicAPIError.business(
                code: response.code,
                message: response.message ?? String(localized: "同步失败，请稍后重试")
            )
        }
    }

    /// The server takes these two payloads as JSON strings, not objects.
    /// Top-level value is a dictionary, so `data(withJSONObject:)` is
    /// safe here (it only crashes on a non-dictionary/array top level).
    private static func listenTogetherJSONString(
        _ object: [String: Any]
    ) throws -> String {
        guard JSONSerialization.isValidJSONObject(object) else {
            throw MusicAPIError.decoding(String(localized: "同步数据编码失败"))
        }
        let data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.sortedKeys]
        )
        guard let string = String(data: data, encoding: .utf8) else {
            throw MusicAPIError.decoding(String(localized: "同步数据编码失败"))
        }
        return string
    }
}

// MARK: - Command types

enum ListenTogetherCommandType: String {
    case play = "PLAY"
    case pause = "PAUSE"
    case next = "NEXT"
    case previous = "PREV"
    case goTo = "GOTO"
    case progress = "PROGRESS"
}

// MARK: - Invitation links

/// An invitation pasted from a share link:
/// `https://st.music.163.com/listen-together/share/?songId=…&roomId=…&inviterId=…`.
/// Accepts the bare link, the bare query string, or text with the link
/// embedded in it (e.g. pasted from a chat message).
struct ListenTogetherInvitation: Hashable {
    let roomID: String
    let inviterID: String
    let songID: Int?

    init(text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ListenTogetherInvitationError.empty }

        let normalized = trimmed.replacingOccurrences(of: "&amp;", with: "&")
        let tokens = normalized.components(separatedBy: .whitespacesAndNewlines)
        let link = tokens.first(where: { $0.localizedCaseInsensitiveContains("roomId=") }) ?? normalized
        let items = Self.components(from: link)?.queryItems ?? []

        guard let roomID = Self.queryValue(named: "roomId", in: items), !roomID.isEmpty else {
            throw ListenTogetherInvitationError.missingRoomID
        }
        guard let inviterID = Self.queryValue(named: "inviterId", in: items)
                ?? Self.queryValue(named: "inviterUid", in: items),
              !inviterID.isEmpty else {
            throw ListenTogetherInvitationError.missingInviterID
        }

        self.roomID = roomID
        self.inviterID = inviterID
        songID = Self.queryValue(named: "songId", in: items).flatMap(Int.init)
    }

    private static func components(from source: String) -> URLComponents? {
        if let components = URLComponents(string: source),
           components.queryItems != nil {
            return components
        }
        let query: String
        if let questionMark = source.firstIndex(of: "?") {
            query = String(source[source.index(after: questionMark)...])
        } else {
            query = source
        }
        return URLComponents(string: "https://st.music.163.com/listen-together/share/?\(query)")
    }

    private static func queryValue(
        named name: String,
        in items: [URLQueryItem]
    ) -> String? {
        items.first(where: {
            $0.name.caseInsensitiveCompare(name) == .orderedSame
        })?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum ListenTogetherInvitationError: LocalizedError {
    case empty
    case missingRoomID
    case missingInviterID

    var errorDescription: String? {
        switch self {
        case .empty:
            String(localized: "请先粘贴邀请链接")
        case .missingRoomID:
            String(localized: "邀请链接里没有房间号，请确认复制的是完整链接")
        case .missingInviterID:
            String(localized: "邀请链接里没有邀请人，请确认复制的是完整链接")
        }
    }
}
