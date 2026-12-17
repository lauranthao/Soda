// QQ music playback refusal reasons. Licence attribution: see ThirdPartyNotices.
import Foundation

/// QQ 不给播放地址时，说明是哪一种拒绝，好让播放侧决定是重试、续期还是直接告诉用户。
enum QQPlaybackError: LocalizedError, Sendable, Equatable {
    /// 凭证已过期，QQ 把这次请求当未登录处理。
    case loginExpired
    /// 带了登录凭证，但 QQ 没有按这个账号处理请求。
    case loginUnrecognized
    /// 没登录，歌要登录或会员才能播。
    case needsLogin
    /// 已登录，但这个账号没有这首歌的播放权限。
    case needsMembership
    /// vkey 给了地址，但音频节点上实际没有文件。
    case fileMissing
    case refused(Int)
    case http(Int)
    case invalidResponse

    /// `midurlinfo.result`：104003 表示没有播放权限（会员、付费专辑或版权原因）。
    static func from(code: Int, loggedIn: Bool, loginIgnored: Bool) -> Self {
        if loginIgnored { return .loginUnrecognized }
        switch code {
        case 0, 104003: return loggedIn ? .needsMembership : .needsLogin
        default: return .refused(code)
        }
    }

    /// QQ 明确作答的原因；其余原因可能只是一次网络波动，下次再试还有机会。
    var isDefinite: Bool {
        switch self {
        case .needsLogin, .needsMembership, .fileMissing, .refused: return true
        case .loginExpired, .loginUnrecognized, .http, .invalidResponse: return false
        }
    }

    private var weight: Int {
        switch self {
        case .loginExpired, .loginUnrecognized: return 5
        case .needsMembership, .needsLogin: return 4
        case .refused: return 3
        case .fileMissing: return 2
        case .http, .invalidResponse: return 1
        }
    }

    /// 各档位给出的原因不一样时，留最能说明问题的一个。
    static func moreTelling(_ first: Self?, _ second: Self?) -> Self? {
        guard let first else { return second }
        guard let second else { return first }
        return second.weight > first.weight ? second : first
    }

    var errorDescription: String? {
        switch self {
        case .loginExpired: return String(localized: "登录已失效，请重新登录")
        case .loginUnrecognized: return String(localized: "登录未被识别，请重新登录后再试")
        case .needsLogin: return String(localized: "需要登录会员账号")
        case .needsMembership: return String(localized: "当前账号没有播放权限（需会员、购买专辑或无版权）")
        case .fileMissing: return String(localized: "音频节点上没有这首歌的文件")
        case .refused(let code): return String(localized: "播放请求被拒绝（\(code)）")
        case .http(let code): return String(localized: "播放接口响应异常（HTTP \(code)）")
        case .invalidResponse: return String(localized: "播放接口返回了无法识别的数据")
        }
    }
}
