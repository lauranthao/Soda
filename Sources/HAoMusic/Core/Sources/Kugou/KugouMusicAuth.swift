// Kugou music login. Licence attribution: see ThirdPartyNotices.
import Foundation
import Combine

/// 酷狗音乐登录态：扫码换到的 userid/token 与设备标识存钥匙串，
/// 播放、歌单与会员请求共用同一份凭证。
final class KugouMusicAuth: ObservableObject {
    static let shared = KugouMusicAuth()

    @Published private(set) var isLoggedIn = false
    @Published private(set) var userId = ""
    @Published private(set) var nickname = ""
    @Published private(set) var avatarURL: URL?

    private let defaults = ProviderCredentialDefaults.shared
    private let key = "beans.kugou.auth.v2"
    private var auth: [String: String] = [:]
    /// Guards `auth`: the jar is read from background fetch tasks (the
    /// aggregate explore load builds Kugou request parameters from
    /// `token`/`mid`/`dfid`/`cookieHeader` off the main thread) and
    /// written from device registration (`prepareDevice`,
    /// `saveDeviceDFID`), login restore and logout, which can run on a
    /// URLSession callback thread. A plain dictionary raced there corrupts
    /// a string's storage and crashes the app in String hash — the same
    /// signature as the QQ jar race. Every `auth` access goes through
    /// the helpers below; never touch the stored property directly.
    private let authLock = NSLock()

    /// A locked copy of the jar. Reads take a snapshot and then work on
    /// the copy, so a concurrent write can never tear the strings.
    private func authSnapshot() -> [String: String] {
        authLock.lock()
        defer { authLock.unlock() }
        return auth
    }

    /// One locked whole-jar replacement.
    private func replaceAuth(_ next: [String: String]) {
        authLock.lock()
        defer { authLock.unlock() }
        auth = next
    }

    private init() {
        if let saved = defaults.dictionary(forKey: key) as? [String: String] {
            auth = saved
            apply(saved)
        }
    }

    /// 当前保存的全部凭证（含设备标识），供 API 层拼请求参数。
    var exportedCredentials: [String: String] { authSnapshot() }

    /// 用另一处已拿到的凭证恢复登录态（例如扫码成功后）。
    func restore(_ value: [String: String]) {
        save(value)
    }

    var token: String { authSnapshot()["token"] ?? "" }
    var mid: String {
        let auth = authSnapshot()
        return auth["KUGOU_API_MID"] ?? auth["mid"] ?? Self.defaultMid
    }
    var dfid: String {
        let auth = authSnapshot()
        return auth["dfid"] ?? auth["DFID"] ?? "-"
    }
    var guid: String { authSnapshot()["KUGOU_API_GUID"] ?? "" }
    var vipType: Int {
        let auth = authSnapshot()
        return Int(auth["vipType"] ?? auth["vip_type"] ?? "0") ?? 0
    }

    /// 播放请求用的 Cookie：只带身份字段，不带多余内容。
    var cookieHeader: String {
        var items = [
            ("userid", userId),
            ("token", token),
            ("KUGOU_API_MID", mid),
            ("dfid", dfid),
        ]
        if vipType > 0 {
            items.append(("vipType", "\(vipType)"))
            items.append(("viptype", "\(vipType)"))
        }
        return items
            .filter { !$0.1.isEmpty }
            .map { "\($0.0)=\($0.1)" }
            .joined(separator: "; ")
    }

    /// 补齐设备标识（guid/mid/mac/dev），缺失时生成并保存。
    func prepareDevice() {
        var next = authSnapshot()
        _ = Self.ensureDevice(&next)
        guard next != authSnapshot() else { return }
        save(next)
    }

    /// 设备注册成功后记下服务端下发的 dfid。
    func saveDeviceDFID(_ dfid: String) {
        guard !dfid.isEmpty, authSnapshot()["dfid"] != dfid else { return }
        var next = authSnapshot()
        next["dfid"] = dfid
        save(next)
    }

    func logout() {
        replaceAuth([:])
        defaults.removeObject(forKey: key)
        updatePublishedState {
            self.isLoggedIn = false
            self.userId = ""
            self.nickname = ""
            self.avatarURL = nil
            NotificationCenter.default.post(name: .kugouLoginDidUpdate, object: nil)
        }
    }

    #if DEBUG
    private var persistenceDisabled = false
    /// 仅供联网测试：只在内存里用给定账号，之后不再写钥匙串。
    func useInMemoryForTesting(_ value: [String: String]) {
        persistenceDisabled = true
        replaceAuth(value)
        apply(value)
    }
    #endif

    private func save(_ value: [String: String]) {
        replaceAuth(value)
        #if DEBUG
        if !persistenceDisabled { defaults.set(value, forKey: key) }
        #else
        defaults.set(value, forKey: key)
        #endif
        apply(value)
        updatePublishedState {
            NotificationCenter.default.post(name: .kugouLoginDidUpdate, object: nil)
        }
    }

    private func apply(_ value: [String: String]) {
        let nextUserId = (value["userid"] ?? value["user_id"] ?? "").filter(\.isNumber)
        let token = value["token"] ?? ""
        let nextIsLoggedIn = !nextUserId.isEmpty && !token.isEmpty
        let nextNickname = value["nickname"]?.removingPercentEncoding ?? value["nickname"] ?? ""
        let nextAvatarURL = URL(string: value["avatar"] ?? "")

        // URLSession 回调可能不在主线程；@Published 状态必须在主线程一次改完。
        updatePublishedState {
            if self.userId != nextUserId { self.userId = nextUserId }
            if self.isLoggedIn != nextIsLoggedIn { self.isLoggedIn = nextIsLoggedIn }
            if self.nickname != nextNickname { self.nickname = nextNickname }
            if self.avatarURL != nextAvatarURL { self.avatarURL = nextAvatarURL }
        }
    }

    /// 状态发布统一走主线程；`sync` 是有意的——`pollQR` 这类调用方
    /// 必须在发下一个请求前就看到新的登录态。
    private func updatePublishedState(_ update: @escaping () -> Void) {
        if Thread.isMainThread {
            update()
        } else {
            DispatchQueue.main.sync(execute: update)
        }
    }

    /// 补齐一套设备标识：guid 不存在就新生成，mid 由 guid 派生。
    @discardableResult
    static func ensureDevice(_ obj: inout [String: String]) -> [String: String] {
        let guid = obj["KUGOU_API_GUID"] ?? UUID().uuidString
        obj["KUGOU_API_GUID"] = guid
        obj["KUGOU_API_MID"] = obj["KUGOU_API_MID"] ?? calculateMid(seed: guid)
        obj["KUGOU_API_MAC"] = obj["KUGOU_API_MAC"] ?? randomString(12)
        obj["KUGOU_API_DEV"] = obj["KUGOU_API_DEV"] ?? randomString(16)
        return obj
    }

    private static var defaultMid: String {
        calculateMid(seed: "coda-kugou")
    }

    /// mid 是种子 MD5 前 15 位十六进制当作无符号整数。
    /// 依赖协调人在 MusicProvider.swift 里提供的 `Data.md5Hex()`。
    private static func calculateMid(seed: String) -> String {
        let hex = Data(seed.utf8).md5Hex()
        let prefix = String(hex.prefix(15))
        if let value = UInt64(prefix, radix: 16) { return "\(value)" }
        return hex
    }

    private static func randomString(_ length: Int) -> String {
        let chars = Array("1234567890ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return String((0..<length).map { _ in chars[Int.random(in: 0..<chars.count)] })
    }
}
