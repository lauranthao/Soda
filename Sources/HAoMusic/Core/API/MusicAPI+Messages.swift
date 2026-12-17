import Foundation

/// NetEase private messages + timeline sharing (list item 4).
///
/// Endpoints (paths and parameters only — the code below is HAo's own):
/// - conversations: `/api/msg/private/users`
/// - history: `/api/msg/private/history` (`time: -1` on first load also
///   reports read to the server)
/// - send: `/api/msg/private/send` (`type: text` or a resource type)
/// - contacts: `/api/user/getfollows/{userID}` (paged)
/// - timeline: `/api/share/friends/resource`
///
/// Transport: HAo has no weapi — the weapi path falls back to eapi
/// on empty responses, so eapi alone sends the same request the
/// fallback would have sent. The private `eapi` helper in MusicAPI.swift
/// is file-scoped, so this file goes through `MusicClient.shared.eapi`
/// directly instead; its access level is intentionally left alone.
extension MusicAPI {

    /// eapi POST + decode, the same shape as `MusicAPI.eapi` in
    /// MusicAPI.swift (which this file cannot see: it is private to
    /// that file).
    private static func messagesEapi<T: Decodable>(
        _ type: T.Type, _ path: String, _ payload: [String: Any] = [:]
    ) async throws -> T {
        let data = try await MusicClient.shared.eapi(path, payload)
        return try MusicClient.shared.decoded(T.self, from: data)
    }

    private static func requireSuccess(code: Int, message: String?) throws {
        guard code == 200 else {
            throw MusicAPIError.business(code: code, message: message)
        }
    }

    /// The logged-in NetEase user id. The cached profile is used when
    /// the current provider is NetEase; otherwise the account endpoint
    /// is asked (the NetEase client holds its own cookies, so its
    /// profile is the NetEase one even while another provider is
    /// current). Throws `.needLogin` when there is no NetEase login.
    static func currentNeteaseUserID() async throws -> Int {
        if MusicProviderContext.shared.current == .netease,
           let id = await AccountStore.shared.profile?.userId, id > 0 {
            return id
        }
        if let id = try await userAccount()?.userId, id > 0 { return id }
        throw MusicAPIError.needLogin
    }

    /// Private-message conversations, newest first (the server does not
    /// promise order — the list sorts by `lastMsgTime`).
    static func privateMessageConversations(
        offset: Int = 0, limit: Int = 50
    ) async throws -> [PrivateConversation] {
        let response = try await messagesEapi(
            PrivateConversationsResponse.self, "/msg/private/users",
            ["offset": offset, "limit": limit, "total": "true"])
        try requireSuccess(code: response.code, message: response.message)
        return PrivateConversation.sortedByRecency(response.messages)
    }

    /// One conversation's history, oldest first. The first load sends
    /// `time: -1`, which the server treats as "opened the conversation"
    /// and clears the unread state there; later pages pass the oldest
    /// loaded time as `before`.
    static func privateMessageHistory(
        userID: Int, before: Int64? = nil, limit: Int = 100
    ) async throws -> [PrivateMessage] {
        let response = try await messagesEapi(
            PrivateMessageHistoryResponse.self, "/msg/private/history",
            ["userId": userID, "limit": limit,
             "time": before ?? -1, "total": "true"])
        try requireSuccess(code: response.code, message: response.message)
        return response.messages.sorted { $0.time < $1.time }
    }

    /// Send plain text to one or more contacts.
    static func sendPrivateText(_ message: String, to userIDs: [Int]) async throws {
        let recipients = Array(Set(userIDs)).sorted()
        guard !recipients.isEmpty else {
            throw MusicAPIError.business(code: 400, message: String(localized: "请选择收件人"))
        }
        let response = try await messagesEapi(
            CodeOnly.self, "/msg/private/send",
            ["type": "text", "msg": message,
             "userIds": "[\(recipients.map(String.init).joined(separator: ","))]"])
        try requireSuccess(code: response.code, message: nil)
    }

    /// The logged-in user's follows, paged until the server says there
    /// are no more (or the cap is hit). Deduped by id: the same contact
    /// must never appear twice if a page boundary repeats one.
    static func messageContacts(
        userID: Int, pageSize: Int = 100, maximumCount: Int = 1_000
    ) async throws -> [MessageContact] {
        var contacts: [MessageContact] = []
        var loadedIDs: Set<Int> = []
        var offset = 0
        var hasMore = true

        while hasMore, contacts.count < maximumCount {
            let response = try await messagesEapi(
                FollowsResponse.self, "/user/getfollows/\(userID)",
                ["offset": offset,
                 "limit": min(pageSize, maximumCount - contacts.count),
                 "order": true])
            try requireSuccess(code: response.code, message: response.message)
            for contact in response.follow where loadedIDs.insert(contact.id).inserted {
                contacts.append(contact)
            }
            offset += response.follow.count
            hasMore = response.more == true && !response.follow.isEmpty
        }
        return contacts
    }

    /// Send a song / playlist / album card to one or more contacts,
    /// with an optional note.
    static func sendPrivateMessage(
        _ resource: MessageShareResource, to userIDs: [Int], message: String = ""
    ) async throws {
        let recipients = Array(Set(userIDs)).sorted()
        guard !recipients.isEmpty else {
            throw MusicAPIError.business(code: 400, message: String(localized: "请选择收件人"))
        }
        let response = try await messagesEapi(
            CodeOnly.self, "/msg/private/send",
            ["id": resource.resourceID, "msg": message,
             "type": resource.resourceType,
             "userIds": "[\(recipients.map(String.init).joined(separator: ","))]"])
        try requireSuccess(code: response.code, message: nil)
    }

    /// Forward a song or playlist to the NetEase timeline (动态). Only
    /// the entry point and endpoint are built here — there is no
    /// timeline browsing page (per the brief). Albums are refused by
    /// the server there, so they fail fast here instead of after a
    /// round trip.
    static func shareToTimeline(
        _ resource: MessageShareResource, message: String = ""
    ) async throws {
        guard resource.supportsTimelineSharing else {
            throw MusicAPIError.business(code: 400, message: String(localized: "专辑不支持转发到动态"))
        }
        let response = try await messagesEapi(
            CodeOnly.self, "/share/friends/resource",
            ["type": resource.resourceType, "msg": message,
             "id": resource.resourceID])
        try requireSuccess(code: response.code, message: nil)
    }
}
