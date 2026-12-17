// QQ 音乐附加登录通道。Licence attribution: see ThirdPartyNotices.
// QQ 扫码主通道不在这里（见 QQMusicAuth），这里只有微信扫码与 QQ 音乐
// App 扫码（MQTT over WebSocket）。
import Foundation

/// QQ 音乐登录通道：QQ、微信扫码、QQ 音乐 App 扫码。
enum QQMusicLoginChannel: String, CaseIterable, Identifiable {
    case qq
    case wechat
    case qqmusic

    var id: String { rawValue }

    var name: String {
        switch self {
        case .qq: return "QQ"
        case .wechat: return "微信"
        case .qqmusic: return "QQ 音乐 App"
        }
    }
}

/// 微信扫码 + QQ 音乐 App 扫码登录。
/// 成功返回的 credentials 可直接交给 `QQMusicAuth.importCookies(_:nickname:)`。
@MainActor
enum QQMusicAdditionalLogin {
    // MARK: - 微信扫码

    /// 微信扫码登录：取微信 qrconnect 二维码，轮询扫码状态，拿到 code 后换 QQ 音乐凭证。
    static func wechat(onImage: (Data) -> Void, onScanned: () -> Void) async throws
        -> (credentials: [String: String], nickname: String) {
        // QQ 音乐在微信开放平台的 AppID（公开标识）。
        let wechatAppID = "wx48db31d50e334801"
        let connectPage = "https://open.weixin.qq.com/connect/qrconnect"
        var pageURL = URLComponents(string: connectPage)!
        pageURL.queryItems = [
            URLQueryItem(name: "appid", value: wechatAppID),
            URLQueryItem(name: "redirect_uri", value: "https://y.qq.com/portal/wx_redirect.html?login_type=2&surl=https://y.qq.com/"),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "snsapi_login"),
            URLQueryItem(name: "state", value: "STATE"),
            URLQueryItem(name: "href", value: "https://y.qq.com/mediastyle/music_v17/src/css/popup_wechat.css#wechat_redirect"),
        ]
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let pageData = try await fetch(session, pageURL.url!)
        let pageText = String(decoding: pageData, as: UTF8.self)
        guard let uuid = matchedGroups(pattern: #"uuid=([A-Za-z0-9_-]+)""#, in: pageText).first else {
            throw ProviderRequestError.decoding("WeChat QR identifier")
        }
        let qrImageURL = URL(string: "https://open.weixin.qq.com/connect/qrcode/\(uuid)")!
        let qrImage = try await fetch(session, qrImageURL, referer: connectPage)
        try Task.checkCancellation()
        onImage(qrImage)
        let deadline = Date().addingTimeInterval(180)
        var scanned = false
        while Date() < deadline {
            var pollURL = URLComponents(string: "https://lp.open.weixin.qq.com/connect/l/qrconnect")!
            var pollItems = [
                URLQueryItem(name: "uuid", value: uuid),
                URLQueryItem(name: "_", value: String(Int(Date().timeIntervalSince1970 * 1000))),
            ]
            if scanned { pollItems.append(URLQueryItem(name: "last", value: "404")) }
            pollURL.queryItems = pollItems
            let pollData: Data
            do {
                pollData = try await fetch(session, pollURL.url!, referer: "https://open.weixin.qq.com/")
            } catch let error as URLError where error.code == .timedOut {
                continue
            }
            try Task.checkCancellation()
            let fields = matchedGroups(pattern: #"window\.wx_errcode\s*=\s*(\d+);\s*window\.wx_code\s*=\s*'([^']*)'"#,
                                       in: String(decoding: pollData, as: UTF8.self))
            guard fields.count == 2 else { throw ProviderRequestError.decoding("WeChat QR status") }
            switch fields[0] {
            case "408": continue
            case "404":
                scanned = true
                onScanned()
            case "405":
                guard !fields[1].isEmpty else { throw ProviderRequestError.decoding("WeChat OAuth code") }
                let response = try await QQMusicAPI.shared.loginCall("Login",
                    params: ["code": fields[1], "strAppid": wechatAppID],
                    comm: ["tmeLoginType": 1])
                return try credentials(response, defaultLoginType: 1)
            case "402": throw expired
            case "403": throw ProviderRequestError.unknown("微信已取消登录")
            default: throw ProviderRequestError.unknown("微信扫码失败（\(fields[0])）")
            }
        }
        throw expired
    }

    // MARK: - QQ 音乐 App 扫码

    /// QQ 音乐 App 扫码用的二维码。连接断开后可拿同一个码重新 `waitMusicApp`。
    struct MusicAppQR: Equatable {
        let id: String
        let image: Data
        let expiresAt: Date
        /// 给登录 sheet 用：出码前先判断码是否已过期。
        var isExpired: Bool { Date() >= expiresAt }
    }

    /// 向 QQ 音乐申请一个 App 扫码二维码。
    static func createMusicAppQR() async throws -> MusicAppQR {
        let data = try await QQMusicAPI.shared.loginCall("CreateQRCode",
            params: ["tmeAppID": "qqmusic", "ct": 11, "cv": 14090008],
            comm: ["ct": 23, "cv": 0])
        guard let id = data["qrcodeID"] as? String, !id.isEmpty,
              let encoded = (data["qrcode"] as? String)?.split(separator: ",").last,
              let image = Data(base64Encoded: String(encoded)),
              image.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else {
            throw ProviderRequestError.decoding("QQ Music App QR")
        }
        let ttl = max(10, min(data["expiresIn"] as? Int ?? 180, 180))
        return MusicAppQR(id: id, image: image, expiresAt: Date().addingTimeInterval(TimeInterval(ttl)))
    }

    /// 连上二维码的 MQTT 主题，等扫码结果。`onSubscribed` 在主题就绪时只触发一次，
    /// 收到它之前出的码扫了也收不到，所以调用方应在 `onSubscribed` 触发后再出码。
    static func waitMusicApp(_ qr: MusicAppQR, onSubscribed: () -> Void, onScanned: () -> Void) async throws
        -> (credentials: [String: String], nickname: String) {
        let id = qr.id
        let ttl = qr.expiresAt.timeIntervalSinceNow
        guard ttl > 0 else { throw expired }
        let session = URLSession(configuration: .ephemeral, delegate: ProviderNoRedirectDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var path = "/ws/handshake"
        for redirect in 0...3 {
            let socket = session.webSocketTask(with: URL(string: "wss://mu.y.qq.com" + path)!, protocols: ["mqtt"])
            socket.resume()
            let stream = QQMusicMQTTSocket(socket: socket)
            let timeout = Task {
                try await Task.sleep(for: .seconds(ttl))
                socket.cancel(with: .goingAway, reason: nil)
            }
            defer {
                timeout.cancel()
                socket.cancel(with: .normalClosure, reason: nil)
            }
            let handshake = try await withTaskCancellationHandler {
                try await socket.send(.data(QQMusicMQTTSocket.connectPacket(id)))
                return try await stream.next()
            } onCancel: {
                socket.cancel(with: .goingAway, reason: nil)
            }
            guard handshake.header >> 4 == 2, handshake.body.count >= 3 else {
                throw ProviderRequestError.decoding("QQ Music MQTT handshake")
            }
            let reason = handshake.body[1]
            if reason != 0 {
                let properties = try QQMusicMQTTSocket.properties(handshake.body, offset: 2)
                guard [0x9c, 0x9d].contains(reason), redirect < 3,
                      let ref = properties.fields["serverReference"],
                      ref.range(of: #"^[A-Za-z0-9._:-]+$"#, options: .regularExpression) != nil else {
                    throw ProviderRequestError.unknown("QQ 音乐 App 扫码连接被拒绝（\(reason)）")
                }
                path = "/ws/handshake/" + ref
                continue
            }

            return try await withTaskCancellationHandler {
                try await socket.send(.data(QQMusicMQTTSocket.subscribePacket(id)))
                let ping = Task {
                    while !Task.isCancelled {
                        try await Task.sleep(for: .seconds(30))
                        try await socket.send(.data(Data([0xc0, 0])))
                    }
                }
                defer { ping.cancel() }
                while true {
                    let packet = try await stream.next()
                    try Task.checkCancellation()
                    switch packet.header >> 4 {
                    case 9: // SUBACK
                        guard let code = packet.body.last, code < 0x80 else {
                            throw ProviderRequestError.decoding("QQ Music MQTT subscription")
                        }
                        onSubscribed()
                    case 3: // PUBLISH
                        let event = try QQMusicMQTTSocket.event(packet)
                        switch event.type {
                        case "scanned": onScanned()
                        case "cookies":
                            guard let jar = event.payload["cookies"] as? [String: [String: Any]],
                                  let musicID = textValue(jar["qqmusic_uin"]?["value"]),
                                  let number = UInt64(musicID),
                                  let token = textValue(jar["qqmusic_key"]?["value"]) else {
                                throw ProviderRequestError.decoding("QQ Music App credentials")
                            }
                            let fallback = textValue(jar["tmeLoginType"]?["value"]) == "1" ? 1 : 6
                            let response = try await QQMusicAPI.shared.loginCall("Login",
                                params: ["musicid": NSNumber(value: number), "qrCodeID": id, "token": token],
                                comm: ["tmeLoginType": 6])
                            return try credentials(response, defaultLoginType: fallback)
                        case "timeout": throw expired
                        case "canceled": throw ProviderRequestError.unknown("已在 QQ 音乐 App 取消登录")
                        case "loginFailed": throw ProviderRequestError.unknown("QQ 音乐 App 登录失败，请刷新二维码")
                        default: break
                        }
                    default: break
                    }
                }
            } onCancel: {
                socket.cancel(with: .goingAway, reason: nil)
            }
        }
        throw ProviderRequestError.network
    }

    // MARK: - 凭证

    /// 把 Login 接口返回拼成 `QQMusicAuth.importCookies` 能直接用的凭证。
    /// 与 `QQMusicAuth.renewedCredentials` 同一份解析逻辑（那份是续期专用的私有方法）。
    static func credentials(_ data: [String: Any], defaultLoginType: Int) throws
        -> (credentials: [String: String], nickname: String) {
        let id = [data["str_musicid"], data["musicid"]].compactMap(textValue).first { $0 != "0" }
        guard let id, let key = textValue(data["musickey"]) else {
            throw ProviderRequestError.decoding("QQ Music credentials")
        }
        let loginType = (data["loginType"] as? Int) ?? defaultLoginType
        var result = ["uin": id, "str_musicid": id, "qqmusic_key": key, "qm_keyst": key, "musickey": key,
                      "music_login_type": String(loginType)]
        if loginType == 1 { result["wxuin"] = "o" + id }
        for key in ["encryptUin", "openid", "unionid", "refresh_token", "refresh_key",
                    "musickeyCreateTime", "keyExpiresIn", "logo", "nick"] {
            result[key] = textValue(data[key])
        }
        if loginType == 1 { result["wxopenid"] = result["openid"] }
        return (result, result["nick"] ?? "QQ 音乐用户")
    }

    /// 二维码过期统一抛这个错。
    static var expired: ProviderRequestError { .unknown("二维码已过期，请刷新") }

    // MARK: - 小工具

    private static func fetch(_ session: URLSession, _ url: URL, referer: String? = nil) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 16)
        request.setValue(referer, forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ProviderRequestError.network }
        return data
    }

    /// 返回正则第一个匹配的全部捕获组（不含第 0 组）。
    private static func matchedGroups(pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return [] }
        return (1..<match.numberOfRanges).compactMap { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }
    }

    private static func textValue(_ value: Any?) -> String? {
        let text = (value as? String) ?? (value as? NSNumber)?.stringValue ?? ""
        return text.isEmpty ? nil : text
    }
}

// MARK: - MQTT over WebSocket

/// QQ 音乐扫码登录的 MQTT 编解码：URLSessionWebSocketTask 上自己拼 MQTT 5 包。
/// HAo 没有现成的 WebSocket helper，这里的收发、组包、属性解析都按上游逻辑重写。
@MainActor
private final class QQMusicMQTTSocket {
    typealias Packet = (header: UInt8, body: [UInt8])
    private let socket: URLSessionWebSocketTask
    private var buffered: [UInt8] = []

    init(socket: URLSessionWebSocketTask) { self.socket = socket }

    /// 读一个完整 MQTT 包。WebSocket 帧可能半包或粘包，用缓冲拼出整包再返回。
    func next() async throws -> Packet {
        while true {
            if !buffered.isEmpty,
               let frame = Self.variableLength(buffered, at: 1),
               buffered.count >= frame.next + frame.value {
                let end = frame.next + frame.value
                let packet = (buffered[0], Array(buffered[frame.next..<end]))
                buffered.removeFirst(end)
                return packet
            }
            guard buffered.count < 1_048_576 else { throw Self.malformed }
            guard case .data(let data) = try await socket.receive() else { throw Self.malformed }
            buffered.append(contentsOf: data)
        }
    }

    /// CONNECT 包：MQTT 5，keep-alive 45 秒，带 tmeAppID / business / hashTag / clientTag / userID。
    static func connectPacket(_ id: String) -> Data {
        let fields = [("tmeAppID", "qqmusic"), ("business", "management"), ("hashTag", id),
                      ("clientTag", "management.user"), ("userID", id)]
        let props = [UInt8(0x15)] + lengthPrefixed("pass") + userPropertyBlock(fields)
        let clientID = "\(Int(Date().timeIntervalSince1970 * 1000))\(Int.random(in: 1000...9999))"
        return framed(0x10, lengthPrefixed("MQTT") + [5, 2, 0, 45] + encodedLength(props.count) + props + lengthPrefixed(clientID))
    }

    /// SUBSCRIBE 包：订阅 `management.qrcode_login/<id>`，只收单播。
    static func subscribePacket(_ id: String) -> Data {
        let props = userPropertyBlock([("authorization", "tmelogin"), ("pubsub", "unicast")])
        return framed(0x82, [0, 1] + encodedLength(props.count) + props + lengthPrefixed("management.qrcode_login/" + id) + [0])
    }

    /// PUBLISH 包拆成事件类型 + JSON 载荷。QoS > 0 的包在主题后还有 2 字节包序号。
    static func event(_ packet: Packet) throws -> (type: String, payload: [String: Any]) {
        let topic = try readLengthPrefixed(packet.body, at: 0)
        let offset = topic.next + ((packet.header & 6) == 0 ? 0 : 2)
        let props = try properties(packet.body, offset: offset)
        let json = Data(packet.body[props.next...])
        let payload = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] ?? [:]
        return (props.fields["type"] ?? "", payload)
    }

    /// MQTT 5 属性块：先读变长长度，再按属性 ID 逐个跳过 / 取值。
    /// 0x26 是用户属性（键值对），0x1c 是服务端重定向引用（serverReference）。
    static func properties(_ bytes: [UInt8], offset: Int) throws -> (fields: [String: String], next: Int) {
        guard let size = variableLength(bytes, at: offset), size.next + size.value <= bytes.count else { throw malformed }
        let end = size.next + size.value
        var cursor = size.next
        var fields: [String: String] = [:]
        while cursor < end {
            let id = bytes[cursor]
            cursor += 1
            switch id {
            case 0x26:
                let key = try readLengthPrefixed(bytes, at: cursor)
                let value = try readLengthPrefixed(bytes, at: key.next)
                fields[key.value] = value.value
                cursor = value.next
            case 0x03, 0x08, 0x09, 0x12, 0x15, 0x16, 0x1a, 0x1c, 0x1f:
                let value = try readLengthPrefixed(bytes, at: cursor)
                if id == 0x1c { fields["serverReference"] = value.value }
                cursor = value.next
            case 0x13, 0x21, 0x22, 0x23:
                cursor += 2
            case 0x02, 0x11, 0x18, 0x27:
                cursor += 4
            case 0x01, 0x17, 0x19, 0x24, 0x25, 0x28, 0x29, 0x2a:
                cursor += 1
            case 0x0b:
                guard let value = variableLength(bytes, at: cursor) else { throw malformed }
                cursor = value.next
            default:
                throw malformed
            }
            guard cursor <= end else { throw malformed }
        }
        return (fields, end)
    }

    private static var malformed: ProviderRequestError { .decoding("QQ Music MQTT packet") }

    /// 读一个 2 字节大端长度前缀的字符串，返回（值，下一个位置）。
    private static func readLengthPrefixed(_ bytes: [UInt8], at offset: Int) throws -> (value: String, next: Int) {
        guard offset + 2 <= bytes.count else { throw malformed }
        let start = offset + 2
        let end = start + Int(bytes[offset]) * 256 + Int(bytes[offset + 1])
        guard end <= bytes.count else { throw malformed }
        return (String(decoding: bytes[start..<end], as: UTF8.self), end)
    }

    /// MQTT 变长整数：每字节 7 位有效位，最高位是续接标志，最多 4 字节。
    private static func variableLength(_ bytes: [UInt8], at offset: Int) -> (value: Int, next: Int)? {
        var result = 0
        for i in 0..<4 where offset + i < bytes.count {
            let byte = bytes[offset + i]
            result |= Int(byte & 127) << (7 * i)
            if byte & 128 == 0 { return (result, offset + i + 1) }
        }
        return nil
    }

    /// 整数编成 MQTT 变长字节。
    private static func encodedLength(_ count: Int) -> [UInt8] {
        var remaining = count
        var result: [UInt8] = []
        repeat {
            let byte = UInt8(remaining & 127)
            remaining >>= 7
            result.append(remaining > 0 ? byte | 128 : byte)
        } while remaining > 0
        return result
    }

    /// 字符串编成 2 字节大端长度 + UTF-8 字节。
    private static func lengthPrefixed(_ string: String) -> [UInt8] {
        let bytes = Array(string.utf8)
        return [UInt8((bytes.count >> 8) & 255), UInt8(bytes.count & 255)] + bytes
    }

    /// 用户属性块：每对都是 0x26 + 键 + 值。
    private static func userPropertyBlock(_ values: [(String, String)]) -> [UInt8] {
        values.flatMap { [0x26] + lengthPrefixed($0.0) + lengthPrefixed($0.1) }
    }

    /// 固定头 + 变长长度 + 体，拼成一个 MQTT 包。
    private static func framed(_ header: UInt8, _ body: [UInt8]) -> Data {
        Data([header] + encodedLength(body.count) + body)
    }
}
