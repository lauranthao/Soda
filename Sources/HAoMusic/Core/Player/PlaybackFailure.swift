// Why a track cannot play, in words the listener can act on.
// Licence attribution: see ThirdPartyNotices.
import Foundation

/// 播不了一首歌时，把每个试过的来源和它给出的原因攒成多行文本。
/// 官方原因来自曲目所属平台的拒绝（网易 code/fee、QQ 与酷狗的拒因）；
/// 来源失败行来自解锁链里每个试过又没给地址的来源。
struct PlaybackFailure: Sendable {
    let platform: String
    /// What the track's own platform answered.
    var official: String?
    var sources: [UnblockFailure] = []

    /// The song and each thing that was tried, one per line.
    func message(for track: Track) -> String {
        ([String(localized: "《\(track.name)》无法播放")] + lines).joined(separator: "\n")
    }

    var lines: [String] {
        var lines: [String] = []
        if let official { lines.append(Self.line(platform, official)) }
        // The built-in source gets its own line; other platforms
        // that failed the same way share one line, names joined with "、".
        if let native = sources.first(where: { $0.source == AudioSourceID.native.displayName }) {
            lines.append(Self.line(native.source, native.reason))
        }
        var grouped: [(reason: String, names: [String])] = []
        for failure in sources where failure.source != AudioSourceID.native.displayName {
            if let index = grouped.firstIndex(where: { $0.reason == failure.reason }) {
                grouped[index].names.append(failure.source)
            } else {
                grouped.append((failure.reason, [failure.source]))
            }
        }
        lines += grouped.map { Self.line($0.names.joined(separator: "、"), $0.reason) }
        return lines
    }

    private static func line(_ name: String, _ reason: String) -> String {
        // Platform errors often open with the platform's own name.
        reason.hasPrefix(name) ? reason : "\(name)：\(reason)"
    }

    /// Merges another round's failures: the official reason takes the
    /// newest value, and each source keeps its first reason.
    mutating func merge(official: String?, sources: [UnblockFailure]) {
        if let official { self.official = official }
        for item in sources where !self.sources.contains(where: { $0.source == item.source }) {
            self.sources.append(item)
        }
    }

    /// Records (or replaces) one source's failure, keyed by source name.
    mutating func note(source: String, reason: String) {
        sources.removeAll { $0.source == source }
        sources.append(UnblockFailure(source: source, reason: reason))
    }

    /// The platform a track belongs to: its own platform song, or NetEase
    /// when it carries none.
    static func platformName(for track: Track) -> String {
        (track.platformSong?.source ?? .netease).name
    }

    /// Translates a low-level error into words the listener can act on.
    /// A platform refusal (QQ / Kugou) is already words — it passes through
    /// its own description. Cancellation is reported as such, never as a
    /// playback failure.
    static func describe(_ error: Error) -> String {
        let error = ConnectivityFailure.unwrapped(error)
        if error is CancellationError { return String(localized: "请求被取消") }
        let value = error as NSError
        guard value.domain == NSURLErrorDomain else { return error.localizedDescription }
        switch value.code {
        case NSURLErrorTimedOut: return String(localized: "连接超时")
        case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff:
            return String(localized: "没有网络连接")
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return String(localized: "找不到服务器（域名解析失败）")
        case NSURLErrorCannotConnectToHost: return String(localized: "无法连接服务器")
        case NSURLErrorNetworkConnectionLost: return String(localized: "网络连接中断")
        case NSURLErrorCancelled: return String(localized: "请求被取消")
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate,
             NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
             NSURLErrorServerCertificateNotYetValid:
            return String(localized: "服务器证书无效")
        case NSURLErrorBadServerResponse: return String(localized: "服务器响应异常")
        default: return value.localizedDescription
        }
    }
}

/// NetEase answers a refused song with a code and the song's fee type.
enum NeteaseRefusal {
    static func describe(code: Int?, fee: Int) -> String {
        switch fee {
        case 1: return String(localized: "当前账号没有播放权限")
        case 4: return String(localized: "付费专辑，需要购买")
        default: break
        }
        switch code {
        case 404, -110, -105: return String(localized: "无版权或已下架")
        case 301: return String(localized: "需要登录")
        case let code? where code != 200: return String(localized: "播放请求被拒绝（\(code)）")
        default: return String(localized: "没有返回播放地址")
        }
    }
}
