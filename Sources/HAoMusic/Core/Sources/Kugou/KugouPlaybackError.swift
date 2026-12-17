// Kugou playback refusal reasons. Licence attribution: see ThirdPartyNotices.
import Foundation

/// 酷狗不给播放地址时，说明是哪一种拒绝，好让播放侧决定是重试还是直接告诉用户。
enum KugouPlaybackError: LocalizedError, Sendable, Equatable {
    /// 歌曲没有可用的文件标识。
    case missingHash
    /// 没登录，歌要登录或会员才能播。
    case needsLogin
    /// 已登录，但这个账号没有这首歌的播放权限。
    case needsMembership
    /// 需要购买单曲或专辑。
    case needsPurchase
    /// 凭证已过期。
    case loginExpired
    /// 账号触发了平台安全验证。
    case verification
    /// 暂无版权。
    case noRights
    case refused(Int)

    /// 按响应 JSON 分类：error_code、fail_process、status。
    /// 首个通道的答案优先：调用方只在尚未记下拒绝原因时才用这个结果覆盖。
    static func from(_ json: [String: Any], signedIn: Bool) -> Self {
        let data = json["data"] as? [String: Any] ?? json
        func number(_ keys: [String]) -> Int {
            for source in [json, data] {
                for key in keys {
                    if let value = source[key] as? Int { return value }
                    if let value = source[key] as? String, let parsed = Int(value) { return parsed }
                }
            }
            return 0
        }
        switch number(["error_code", "errcode"]) {
        case 20018: return signedIn ? .loginExpired : .needsLogin
        case 20028: return .verification
        default: break
        }
        let processValue = data["fail_process"] ?? json["fail_process"]
        let gates: [String]
        if let list = processValue as? [Any] {
            gates = list.map { String(describing: $0).lowercased() }
        } else if let text = processValue as? String {
            gates = [text.lowercased()]
        } else {
            gates = []
        }
        if gates.contains(where: { $0.contains("vip") || $0.contains("pkg") }) {
            return signedIn ? .needsMembership : .needsLogin
        }
        if gates.contains(where: { $0.contains("buy") }) { return .needsPurchase }
        switch number(["status"]) {
        case 2: return signedIn ? .needsMembership : .needsLogin
        case 3: return .noRights
        default: return .refused(number(["error_code", "errcode", "code"]))
        }
    }

    var errorDescription: String? {
        switch self {
        case .missingHash: return String(localized: "歌曲缺少文件标识，请重新搜索后播放")
        case .needsLogin: return String(localized: "需要登录账号")
        case .needsMembership: return String(localized: "当前账号没有播放权限")
        case .needsPurchase: return String(localized: "需要购买单曲或专辑")
        case .loginExpired: return String(localized: "登录已失效，请重新登录")
        case .verification: return String(localized: "账号触发了平台安全验证，请稍后再试")
        case .noRights: return String(localized: "暂无版权")
        case .refused(0): return String(localized: "没有返回播放地址")
        case .refused(let code): return String(localized: "播放请求被拒绝（\(code)）")
        }
    }
}
