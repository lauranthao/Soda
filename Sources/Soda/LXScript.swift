import Foundation
import JavaScriptCore
import CryptoKit
import Combine
import CommonCrypto

/// User-imported playback scripts. The app ships none and
/// downloads none: a script only exists here because the
/// user brought the file or link themselves, and it runs in
/// its own JavaScriptCore context with a narrow host bridge
/// (no file system, no keychain, network through the host
/// with private addresses refused and bodies capped).
struct LXScriptEntry: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var version: String
    var author: String
    var digest: String
    var enabled: Bool
    /// Declared lines and their quality tokens, as the
    /// script reported them when it initialised.
    var sources: [String: [String]]
    var addedAt: Int
    var qualitySummary: String {
        let all = Set(sources.values.flatMap { $0 })
        let order = ["128k", "320k", "flac", "flac24bit"]
        let known = order.filter { all.contains($0) }
        return known.isEmpty ? "未声明音质" : known.joined(separator: " / ")
    }
}

enum LXScriptError: LocalizedError {
    case empty, tooLarge, badLink, downloadFailed, duplicate(String)
    case notCompatible, timedOut, noAddress, badAddress
    case scriptError(String)
    var errorDescription: String? {
        switch self {
        case .empty: return "这份脚本是空的，换一份再试。"
        case .tooLarge: return "脚本太大了，换一份小一点的。"
        case .badLink: return "链接不对，检查一下再粘贴。"
        case .downloadFailed: return "链接打不开，检查网络或换个链接。"
        case .duplicate(let name): return "已经有一份叫「\(name)」的脚本了。"
        case .notCompatible: return "脚本格式不兼容，换一份可用脚本试试。"
        case .timedOut: return "脚本没回应，稍后再试或换一份。"
        case .noAddress: return "脚本没给出可播地址。"
        case .badAddress: return "脚本给的地址不能用。"
        case .scriptError(let why): return "脚本运行出错：\(why)"
        }
    }
}

enum LXScriptFiles {
    static var directory: URL {
        let dir = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("lx-scripts", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        return dir
    }
    static func fileURL(_ id: String) -> URL {
        directory.appendingPathComponent(id + ".js")
    }
    private static let indexKey = "soda.lxScripts.v1"
    static func loadIndex() -> [LXScriptEntry] {
        guard let data = UserDefaults.standard.data(forKey: indexKey),
              let list = try? JSONDecoder().decode(
                [LXScriptEntry].self, from: data) else { return [] }
        return list.filter {
            FileManager.default.fileExists(atPath: fileURL($0.id).path)
        }
    }
    static func saveIndex(_ list: [LXScriptEntry]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: indexKey)
        }
    }
    static func scriptText(_ entry: LXScriptEntry) -> String? {
        try? String(contentsOf: fileURL(entry.id), encoding: .utf8)
    }
    /// Coordinated read so an iCloud placeholder is
    /// materialised by its file provider before reading.
    static func readCoordinatedData(_ url: URL) throws -> Data {
        var readError: Error?
        var coordinatorError: NSError?
        var data: Data?
        NSFileCoordinator().coordinate(
            readingItemAt: url, options: [],
            error: &coordinatorError) { coordinatedURL in
            do { data = try Data(contentsOf: coordinatedURL) }
            catch { readError = error }
        }
        if let coordinatorError { throw coordinatorError }
        if let readError { throw readError }
        return data ?? Data()
    }
    static func decodeText(_ data: Data) -> String? {
        for encoding in [String.Encoding.utf8, .utf16, .isoLatin1] {
            if let text = String(data: data, encoding: encoding),
               text.contains("lx") { return text }
        }
        let gb = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: gb))
            ?? String(data: data, encoding: .utf8)
    }
    static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
    /// Header metadata scripts carry in their leading comment.
    static func meta(_ text: String, key: String) -> String {
        for line in text.prefix(4000).split(separator: "\n") {
            let trimmed = line.trimmingCharacters(
                in: CharacterSet(charactersIn: " /*\t"))
            if trimmed.hasPrefix("@" + key) {
                return String(trimmed.dropFirst(key.count + 1))
                    .trimmingCharacters(in: .whitespaces)
            }
        }
        return ""
    }
    static func isPrivateHost(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" || h.hasSuffix(".local") { return true }
        let parts = h.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return h.contains(":") }
        switch (parts[0], parts[1]) {
        case (10, _), (127, _), (0, _): return true
        case (172, 16...31), (192, 168), (169, 254): return true
        default: return false
        }
    }
    static func publicHTTPS(_ raw: String) -> URL? {
        guard var parts = URLComponents(string: raw.trimmingCharacters(
            in: .whitespacesAndNewlines)),
              let host = parts.host, !host.isEmpty,
              !isPrivateHost(host) else { return nil }
        if parts.scheme?.lowercased() == "http" { parts.scheme = "https" }
        guard parts.scheme?.lowercased() == "https" else { return nil }
        return parts.url
    }
}

/// One script, one context, one queue. A script that loops
/// forever strands only its own queue; the caller times out
/// and the instance is dropped.
final class LXScriptRuntime: @unchecked Sendable {
    private let entry: LXScriptEntry
    private let queue = DispatchQueue(
        label: "soda.lx.runtime", qos: .userInitiated)
    private var context: JSContext?
    private var requestHandler: JSValue?
    private var declaredSources: [String: [String]] = [:]
    private var initDone = false
    private let lock = NSLock()
    private var timers: [Int: DispatchWorkItem] = [:]
    private var lastError = ""

    init(entry: LXScriptEntry) { self.entry = entry }

    private func scheduleTimer(_ id: Int, _ ms: Double,
                               _ repeatIt: Bool) {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.queue.async {
                self.context?.evaluateScript("__lxFire(\(id))")
                if repeatIt { self.scheduleTimer(id, ms, true) }
            }
        }
        lock.lock(); timers[id]?.cancel(); timers[id] = work
        lock.unlock()
        queue.asyncAfter(deadline: .now() + max(0, ms) / 1000,
                         execute: work)
    }

    private func makeContext(script: String) -> JSContext? {
        guard let ctx = JSContext() else { return nil }
        ctx.exceptionHandler = { _, _ in }
        let info: [String: Any] = [
            "name": entry.name, "version": entry.version,
            "author": entry.author, "rawScript": script,
        ]
        let on: @convention(block) (String, JSValue) -> Void = {
            [weak self] name, handler in
            guard name == "request" else { return }
            self?.lock.lock(); self?.requestHandler = handler
            self?.lock.unlock()
        }
        let send: @convention(block) (String, JSValue?) -> Void = {
            [weak self] name, value in
            guard let self, name == "inited" else { return }
            var sources: [String: [String]] = [:]
            if let raw = value?.objectForKeyedSubscript("sources"),
               !raw.isUndefined, !raw.isNull {
                for key in ["wy", "tx", "kg", "kw", "mg", "local"] {
                    guard let item = raw.objectForKeyedSubscript(key),
                          !item.isUndefined, !item.isNull else { continue }
                    if let qualitys = item
                        .objectForKeyedSubscript("qualitys")?
                        .toArray() as? [String] {
                        sources[key] = qualitys
                    } else if let list = item.toArray() as? [String] {
                        sources[key] = list
                    }
                }
            }
            self.lock.lock()
            self.declaredSources = sources
            self.initDone = true
            self.lock.unlock()
        }
        let request: @convention(block) (String, JSValue?, JSValue?) -> Void = {
            [weak self] url, options, callback in
            self?.hostRequest(url: url, options: options,
                              callback: callback)
        }
        let md5: @convention(block) (String) -> String = { text in
            Insecure.MD5.hash(data: Data(text.utf8))
                .map { String(format: "%02x", $0) }.joined()
        }
        let sha256: @convention(block) (String) -> String = { text in
            SHA256.hash(data: Data(text.utf8))
                .map { String(format: "%02x", $0) }.joined()
        }
        let sha1: @convention(block) (String) -> String = { text in
            Insecure.SHA1.hash(data: Data(text.utf8))
                .map { String(format: "%02x", $0) }.joined()
        }
        let schedule: @convention(block) (Int, Double, Bool) -> Void = {
            [weak self] id, ms, repeatIt in
            self?.scheduleTimer(id, ms, repeatIt)
        }
        let cancelTimer: @convention(block) (Int) -> Void = {
            [weak self] id in
            guard let self else { return }
            self.lock.lock(); self.timers[id]?.cancel()
            self.timers[id] = nil; self.lock.unlock()
        }
        let aesEncrypt: @convention(block)
            (String, String, String, String, String) -> String = {
            data, key, iv, mode, padding in
            LXScriptRuntime.aes(data: data, key: key, iv: iv,
                                mode: mode, padding: padding,
                                encrypt: true)
        }
        let aesDecrypt: @convention(block)
            (String, String, String, String, String) -> String = {
            data, key, iv, mode, padding in
            LXScriptRuntime.aes(data: data, key: key, iv: iv,
                                mode: mode, padding: padding,
                                encrypt: false)
        }
        let randomBytes: @convention(block) (Int) -> String = { count in
            var bytes = [UInt8](repeating: 0, count: max(0, min(count, 4096)))
            _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            return String(bytes.map { Character(UnicodeScalar($0)) })
        }
        let lx: [String: Any] = [
            "version": "2.0.0",
            "env": "mobile",
            "currentScriptInfo": info,
            "EVENT_NAMES": [
                "inited": "inited", "request": "request",
                "updateAlert": "updateAlert",
            ],
            "on": on, "send": send, "request": request,
            "utils": [
                "crypto": ["md5": md5, "sha1": sha1, "sha256": sha256,
                           "__aesEncrypt": aesEncrypt,
                           "__aesDecrypt": aesDecrypt,
                           "randomBytes": randomBytes],
                "buffer": [:], "zlib": [:],
            ],
        ]
        ctx.setObject(lx, forKeyedSubscript: "lx" as NSString)
        ctx.setObject(schedule, forKeyedSubscript: "__lxSchedule" as NSString)
        ctx.setObject(cancelTimer, forKeyedSubscript: "__lxCancel" as NSString)
        ctx.evaluateScript("""
        globalThis.console = { log: function(){}, info: function(){},
          warn: function(){}, error: function(){}, debug: function(){} };
        var __lxTimers = {}, __lxNextTimer = 1;
        globalThis.__lxFire = function(id) {
          var t = __lxTimers[id]; if (!t) return;
          if (!t.repeat) delete __lxTimers[id];
          try { t.fn.apply(null, t.args); } catch (e) {}
        };
        globalThis.setTimeout = function(fn, ms) {
          var id = __lxNextTimer++;
          __lxTimers[id] = { fn: fn, repeat: false,
            args: Array.prototype.slice.call(arguments, 2) };
          __lxSchedule(id, Number(ms) || 0, false); return id;
        };
        globalThis.setInterval = function(fn, ms) {
          var id = __lxNextTimer++;
          __lxTimers[id] = { fn: fn, repeat: true,
            args: Array.prototype.slice.call(arguments, 2) };
          __lxSchedule(id, Number(ms) || 0, true); return id;
        };
        globalThis.clearTimeout = globalThis.clearInterval = function(id) {
          delete __lxTimers[id]; __lxCancel(Number(id) || 0);
        };
        var __b64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
        globalThis.btoa = function(str) {
          var out = '', i = 0;
          while (i < str.length) {
            var a = str.charCodeAt(i++) & 255;
            var b = i < str.length ? str.charCodeAt(i++) & 255 : NaN;
            var c = i < str.length ? str.charCodeAt(i++) & 255 : NaN;
            out += __b64[a >> 2];
            out += __b64[((a & 3) << 4) | (isNaN(b) ? 0 : b >> 4)];
            out += isNaN(b) ? '=' : __b64[((b & 15) << 2) | (isNaN(c) ? 0 : c >> 6)];
            out += isNaN(c) ? '=' : __b64[c & 63];
          } return out;
        };
        globalThis.atob = function(str) {
          str = String(str).replace(/[^A-Za-z0-9+/=]/g, '');
          var out = '', i = 0;
          while (i < str.length) {
            var a = __b64.indexOf(str[i++]), b = __b64.indexOf(str[i++]);
            var c = __b64.indexOf(str[i++]), d = __b64.indexOf(str[i++]);
            out += String.fromCharCode((a << 2) | (b >> 4));
            if (c >= 0 && str[i-2] !== '=') out += String.fromCharCode(((b & 15) << 4) | (c >> 2));
            if (d >= 0 && str[i-1] !== '=') out += String.fromCharCode(((c & 3) << 6) | d);
          } return out;
        };
        globalThis.__lxAwait = function(value, onOK, onFail) {
          try {
            if (value && typeof value.then === 'function') {
              value.then(onOK, onFail); return true;
            }
          } catch (e) { onFail(e); return true; }
          return false;
        };
        globalThis.TextEncoder = function() {};
        TextEncoder.prototype.encode = function(str) {
          var utf8 = unescape(encodeURIComponent(String(str)));
          var arr = new Uint8Array(utf8.length);
          for (var i = 0; i < utf8.length; i++) arr[i] = utf8.charCodeAt(i);
          return arr;
        };
        globalThis.TextDecoder = function() {};
        TextDecoder.prototype.decode = function(buf) {
          var bytes = buf instanceof Uint8Array ? buf : new Uint8Array(buf || []);
          var s = '';
          for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
          try { return decodeURIComponent(escape(s)); } catch (e) { return s; }
        };
        function __toBinary(data) {
          if (typeof data === 'string') return data;
          if (data instanceof Uint8Array || Array.isArray(data)) {
            var s = ''; for (var i = 0; i < data.length; i++)
              s += String.fromCharCode(data[i] & 255); return s;
          }
          if (data && data.buffer) return __toBinary(new Uint8Array(data.buffer));
          return String(data == null ? '' : data);
        }
        globalThis.lx.utils.buffer = {
          from: function(data, enc) {
            if (typeof data !== 'string') return __toBinary(data);
            if (enc === 'base64') return atob(data);
            if (enc === 'hex') {
              var out = '';
              for (var i = 0; i + 1 < data.length; i += 2)
                out += String.fromCharCode(parseInt(data.substr(i, 2), 16));
              return out;
            }
            if (enc === 'utf8' || enc === 'utf-8')
              return unescape(encodeURIComponent(data));
            return data;
          },
          bufToString: function(buf, enc) {
            var text = __toBinary(buf);
            if (enc === 'base64') return btoa(text);
            if (enc === 'hex') {
              var out = '';
              for (var i = 0; i < text.length; i++)
                out += (text.charCodeAt(i) & 255).toString(16).padStart(2, '0');
              return out;
            }
            if (enc === 'utf8' || enc === 'utf-8') {
              try { return decodeURIComponent(escape(text)); }
              catch (e) { return text; }
            }
            return text;
          },
        };
        globalThis.lx.utils.zlib = {
          inflate: function(data, cb) { cb && cb(new Error('unsupported')); },
          deflate: function(data, cb) { cb && cb(new Error('unsupported')); },
        };
        function __isAESMode(value) {
          return typeof value === 'string' &&
            /(^|[-_/])(cbc|ecb)($|[-_/])/i.test(value);
        }
        function __aesArgs(args) {
          var data = args[0], key = '', iv = '', mode = '', padding = '';
          if (__isAESMode(args[1])) {
            // data, mode, key, iv[, padding]
            mode = args[1]; key = args[2]; iv = args[3];
            padding = args[4];
          } else {
            // data, key, iv[, mode[, padding]]
            key = args[1]; iv = args[2];
            mode = args[3]; padding = args[4];
          }
          if (!__isAESMode(mode)) mode = iv ? 'cbc' : 'ecb';
          if (!padding) padding = 'Pkcs7';
          return [__toBinary(data), __toBinary(key),
                  __toBinary(iv), String(mode), String(padding)];
        }
        globalThis.lx.utils.crypto.aesEncrypt = function() {
          var a = __aesArgs(arguments);
          return globalThis.lx.utils.crypto.__aesEncrypt(
            a[0], a[1], a[2], a[3], a[4]);
        };
        globalThis.lx.utils.crypto.aesDecrypt = function() {
          var a = __aesArgs(arguments);
          return globalThis.lx.utils.crypto.__aesDecrypt(
            a[0], a[1], a[2], a[3], a[4]);
        };
        """)
        ctx.exception = nil
        ctx.evaluateScript(script)
        if let exception = ctx.exception {
            lock.lock()
            lastError = exception.toString() ?? ""
            let usable = requestHandler != nil || initDone
            lock.unlock()
            if !usable { return nil }
        }
        return ctx
    }

    private func hostRequest(url raw: String, options: JSValue?,
                             callback: JSValue?) {
        guard let callback, !callback.isUndefined else { return }
        guard let url = LXScriptFiles.publicHTTPS(raw) else {
            queue.async {
                callback.call(withArguments: ["bad address", NSNull(), NSNull()])
            }
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3.5
        if let method = options?
            .objectForKeyedSubscript("method")?.toString(),
           !method.isEmpty, method != "undefined" {
            request.httpMethod = method.uppercased()
        }
        if let headers = options?
            .objectForKeyedSubscript("headers")?.toDictionary() {
            for (key, value) in headers {
                if let key = key as? String,
                   let text = value as? String {
                    request.setValue(text, forHTTPHeaderField: key)
                }
            }
        }
        if let bodyValue = options?.objectForKeyedSubscript("body"),
           bodyValue.isString, let body = bodyValue.toString() {
            request.httpBody = Data(body.utf8)
            if request.httpMethod == nil || request.httpMethod == "GET" {
                request.httpMethod = "POST"
            }
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3.5
        config.httpMaximumConnectionsPerHost = 2
        URLSession(configuration: config).dataTask(with: request) {
            [weak self] data, response, error in
            guard let self else { return }
            let capped = data.map { Data($0.prefix(2_000_000)) } ?? Data()
            let text = String(data: capped, encoding: .utf8) ?? ""
            var parsed: Any = text
            if let object = try? JSONSerialization.jsonObject(
                with: capped) { parsed = object }
            let http = response as? HTTPURLResponse
            let resp: [String: Any] = [
                "statusCode": http?.statusCode ?? 0,
                "headers": http?.allHeaderFields ?? [:],
                "body": parsed,
            ]
            self.queue.async {
                if let error {
                    callback.call(withArguments: [
                        error.localizedDescription, resp, parsed])
                } else {
                    callback.call(withArguments: [NSNull(), resp, parsed])
                }
            }
        }.resume()
    }

    static func aes(data: String, key: String, iv: String,
                    mode: String, padding: String,
                    encrypt: Bool) -> String {
        func bytes(_ text: String) -> [UInt8] {
            text.unicodeScalars.map { UInt8($0.value & 0xff) }
        }
        var input = bytes(data)
        var keyBytes = bytes(key)
        if keyBytes.count > 32 {
            keyBytes = Array(keyBytes.prefix(32))
        } else if ![16, 24, 32].contains(keyBytes.count) {
            let target = keyBytes.count <= 16 ? 16
                : (keyBytes.count <= 24 ? 24 : 32)
            while keyBytes.count < target { keyBytes.append(0) }
        }
        let modeText = mode.lowercased()
        let useECB = modeText.contains("ecb")
            || (!modeText.contains("cbc") && iv.isEmpty)
        var ivBytes = bytes(iv)
        if ivBytes.count > 16 {
            ivBytes = Array(ivBytes.prefix(16))
        }
        while ivBytes.count < 16 { ivBytes.append(0) }

        let paddingText = padding.lowercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")
        let zeroPadding = paddingText.contains("zero")
        let noPadding = paddingText == "no"
            || paddingText == "none"
            || paddingText == "nopadding"
        if encrypt && zeroPadding {
            let remainder = input.count % kCCBlockSizeAES128
            if remainder != 0 {
                input.append(contentsOf: [UInt8](
                    repeating: 0,
                    count: kCCBlockSizeAES128 - remainder))
            }
        }
        var options = CCOptions(0)
        if useECB { options |= CCOptions(kCCOptionECBMode) }
        if !zeroPadding && !noPadding {
            options |= CCOptions(kCCOptionPKCS7Padding)
        }
        var out = [UInt8](repeating: 0,
                          count: input.count + kCCBlockSizeAES128)
        let outCount = out.count
        let keyCount = keyBytes.count
        let inputCount = input.count
        var moved = 0
        let status = keyBytes.withUnsafeBufferPointer { keyBuffer in
            ivBytes.withUnsafeBufferPointer { ivBuffer in
                input.withUnsafeBufferPointer { inputBuffer in
                    out.withUnsafeMutableBufferPointer { outBuffer in
                        CCCrypt(
                            CCOperation(encrypt ? kCCEncrypt : kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES), options,
                            keyBuffer.baseAddress, keyCount,
                            useECB ? nil : ivBuffer.baseAddress,
                            inputBuffer.baseAddress, inputCount,
                            outBuffer.baseAddress, outCount, &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return "" }
        var result = Array(out.prefix(moved))
        if !encrypt && zeroPadding {
            while result.last == 0 { result.removeLast() }
        }
        return String(result.map { Character(UnicodeScalar($0)) })
    }

    /// Run the script once and collect what it declares.
    func probe(script: String) async throws -> [String: [String]] {
        try await withCheckedThrowingContinuation { cont in
            var resumed = false
            let finish: (Result<[String: [String]], Error>) -> Void = {
                result in
                if !resumed { resumed = true; cont.resume(with: result) }
            }
            queue.async { [weak self] in
                guard let self else {
                    finish(.failure(LXScriptError.notCompatible)); return
                }
                guard let ctx = self.makeContext(script: script)
                else {
                    let why = self.lastError
                    finish(.failure(why.isEmpty
                        ? LXScriptError.notCompatible
                        : LXScriptError.scriptError(why)))
                    return
                }
                self.context = ctx
                // Scripts may finish initialising after a host
                // request; give that a short window.
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
                    self.lock.lock()
                    let done = self.initDone
                    let sources = self.declaredSources
                    self.lock.unlock()
                    _ = done
                    finish(.success(sources))
                }
                // Fast path when inited fired synchronously.
                self.lock.lock()
                let done = self.initDone
                let sources = self.declaredSources
                self.lock.unlock()
                if done { finish(.success(sources)) }
            }
        }
    }

    struct Answer { let url: URL; let quality: String }

    /// LX quality ladder, low to high.
    static let qualityOrder = ["128k", "320k", "flac", "flac24bit"]
    static func lxQuality(token: String) -> String {
        switch token.lowercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: " ", with: "") {
        case "master", "jymaster", "hires", "flac24bit",
             "24bit", "hi24": return "flac24bit"
        case "lossless", "flac", "sq": return "flac"
        case "high", "hq", "320k", "320": return "320k"
        case "standard", "pq", "128k", "128": return "128k"
        default: return "128k"
        }
    }
    /// Declared tiers normalised to the LX ladder, so a
    /// script declaring "FLAC" or "320" still clamps right.
    static func normalizedDeclared(_ declared: [String]) -> [String] {
        var out: [String] = []
        for tier in declared {
            let canonical = lxQuality(token: tier)
            // Unknown spellings fall back to 128k in
            // lxQuality; only keep them when they really
            // name the standard tier.
            let key = tier.lowercased()
                .replacingOccurrences(of: "-", with: "")
                .replacingOccurrences(of: "_", with: "")
                .replacingOccurrences(of: " ", with: "")
            guard qualityOrder.contains(key)
                    || ["master", "jymaster", "hires", "lossless",
                        "high", "standard", "sq", "hq", "pq",
                        "320", "128", "24bit"].contains(key)
            else { continue }
            if !out.contains(canonical) { out.append(canonical) }
        }
        return out
    }
    /// Never ask a script for a tier it did not declare:
    /// scripts reject (or silently hang on) unknown tiers.
    /// Clamp down to the highest declared tier at or below
    /// the request; no declaration means ask as requested.
    static func clampedQuality(token: String,
                               declared: [String]) -> String {
        let wanted = lxQuality(token: token)
        let known = normalizedDeclared(declared)
        guard !known.isEmpty else { return wanted }
        let wantRank = qualityOrder.firstIndex(of: wanted) ?? 1
        let atOrBelow = known.filter {
            (qualityOrder.firstIndex(of: $0) ?? 0) <= wantRank
        }
        return atOrBelow.max {
            (qualityOrder.firstIndex(of: $0) ?? 0)
                < (qualityOrder.firstIndex(of: $1) ?? 0)
        } ?? known.min {
            (qualityOrder.firstIndex(of: $0) ?? 0)
                < (qualityOrder.firstIndex(of: $1) ?? 0)
        } ?? wanted
    }
    static func sourceKey(for platform: Platform) -> String? {
        switch platform {
        case .netease: return "wy"
        case .qq: return "tx"
        case .kugou: return "kg"
        case .kuwo: return "kw"
        case .migu: return "mg"
        default: return nil
        }
    }
    static func intervalText(durationMS: Int) -> String {
        let total = max(0, durationMS / 1000)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// Ask this script for a playable address. One hard
    /// deadline covers script start, async init and the
    /// request itself, so a hanging script costs seconds,
    /// not an endless spinner, and the caller falls through
    /// to the native line right after.
    func musicURL(song: Song, token: String,
                  timeout: TimeInterval = 4) async throws -> Answer {
        guard let script = LXScriptFiles.scriptText(entry) else {
            throw LXScriptError.noAddress
        }
        guard let sourceKey = Self.sourceKey(for: song.platform) else {
            throw LXScriptError.notCompatible
        }
        // Cancellation resumes at once: a race loser must
        // not sit in this continuation until its timeout.
        let cancelBox = LXCancelBox()
        return try await withTaskCancellationHandler {
          try await withCheckedThrowingContinuation { cont in
            var resumed = false
            let finishLock = NSLock()
            let finish: (Result<Answer, Error>) -> Void = { result in
                finishLock.lock()
                let first = !resumed
                resumed = true
                finishLock.unlock()
                if first { cont.resume(with: result) }
            }
            cancelBox.set { finish(.failure(CancellationError())) }
            DispatchQueue.global().asyncAfter(
                deadline: .now() + timeout) {
                finish(.failure(LXScriptError.timedOut))
            }
            queue.async { [weak self] in
                guard let self else {
                    finish(.failure(LXScriptError.notCompatible)); return
                }
                // Reuse the live context: re-running the whole
                // script (and its async init requests) for every
                // song was a fixed tax on every tap.
                let ctx: JSContext
                if let existing = self.context {
                    ctx = existing
                } else if let made = self.makeContext(script: script) {
                    self.context = made
                    ctx = made
                } else {
                    let why = self.lastError
                    finish(.failure(why.isEmpty
                        ? LXScriptError.notCompatible
                        : LXScriptError.scriptError(why)))
                    return
                }
                // Scripts may register the handler or declare
                // sources after an async init request; give
                // that a short slice of the same deadline.
                let initSlice = min(2, max(0.2, timeout - 1))
                self.waitForHandler(
                    initDeadline: Date().addingTimeInterval(initSlice)
                ) { handler in
                    guard let handler, !handler.isUndefined else {
                        finish(.failure(LXScriptError.notCompatible))
                        return
                    }
                    self.lock.lock()
                    var declared = self.declaredSources[sourceKey] ?? []
                    self.lock.unlock()
                    if declared.isEmpty {
                        declared = self.entry.sources[sourceKey] ?? []
                    }
                    // Declared sources without this line: the
                    // script cannot serve it, do not ask.
                    self.lock.lock()
                    let declaredAny = !self.declaredSources.isEmpty
                        || !self.entry.sources.isEmpty
                    self.lock.unlock()
                    if declaredAny, declared.isEmpty {
                        finish(.failure(LXScriptError.notCompatible))
                        return
                    }
                    let quality = Self.clampedQuality(
                        token: token, declared: declared)
                    let payload = Self.payload(
                        song: song, sourceKey: sourceKey,
                        quality: quality, declared: declared)
                    ctx.exception = nil
                    guard let result = handler.call(
                        withArguments: [payload]),
                          !result.isUndefined, !result.isNull else {
                        let why = ctx.exception?.toString() ?? ""
                        finish(.failure(why.isEmpty
                            ? LXScriptError.noAddress
                            : LXScriptError.scriptError(why)))
                        return
                    }
                    let accept: (JSValue?) -> Void = { value in
                        var text = ""
                        if let value, value.isString {
                            text = value.toString() ?? ""
                        } else if let url = value?
                            .objectForKeyedSubscript("url")?.toString(),
                                  url != "undefined" {
                            text = url
                        }
                        if let url = LXScriptFiles.publicHTTPS(text) {
                            finish(.success(Answer(
                                url: url, quality: quality)))
                        } else {
                            finish(.failure(LXScriptError.badAddress))
                        }
                    }
                    if result.isString
                        || result.objectForKeyedSubscript("url")?
                            .isString == true {
                        accept(result)
                        return
                    }
                    // Thenable path, taken over on the JS
                    // side: __lxAwait calls value.then(...)
                    // as a method, so `this` stays bound for
                    // native promises and hand-rolled
                    // thenables alike. Extracting `then` and
                    // calling it bare throws inside the
                    // engine and the promise never settles.
                    let onOK: @convention(block) (JSValue?) -> Void = {
                        accept($0)
                    }
                    let onFail: @convention(block) (JSValue?) -> Void = {
                        value in
                        let why = value?.objectForKeyedSubscript(
                            "message")?.toString()
                        finish(.failure(
                            why.flatMap { $0 == "undefined" ? nil : $0 }
                                .map { LXScriptError.scriptError($0) }
                                ?? LXScriptError.noAddress))
                    }
                    let awaited = ctx.objectForKeyedSubscript(
                        "__lxAwait")?.call(withArguments: [
                            result, onOK, onFail] as [Any])
                    if awaited?.toBool() != true {
                        finish(.failure(LXScriptError.noAddress))
                    }
                }
            }
          }
        } onCancel: {
            cancelBox.fire()
        }
    }

    /// Poll on the script queue until the request handler
    /// registers or the init slice of the deadline passes.
    private func waitForHandler(
        initDeadline: Date, then: @escaping (JSValue?) -> Void
    ) {
        lock.lock()
        let handler = requestHandler
        let done = initDone
        let declaredAny = !declaredSources.isEmpty
        lock.unlock()
        // Ready once the handler exists and the script has
        // said what it serves (now or at import time). A
        // handler alone may still be mid-init, with its
        // declared lines on the way; asking early would
        // skip the line check and clamp against nothing.
        let ready = handler != nil
            && (done || declaredAny || !entry.sources.isEmpty)
        if ready || done || Date() >= initDeadline {
            then(handler)
            return
        }
        queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { then(nil); return }
            self.waitForHandler(initDeadline: initDeadline, then: then)
        }
    }

    /// Speed-test target picked from the lines this
    /// script declared, so a script serving only one line
    /// is measured on that line instead of failing a
    /// fixed first-line song it never claimed to serve.
    /// Undeclared scripts fall back to the first line.
    static func speedTest(entry: LXScriptEntry)
        -> (song: Song, token: String, sourceKey: String) {
        let platforms: [String: Platform] = [
            "wy": .netease, "tx": .qq, "kg": .kugou,
            "kw": .kuwo, "mg": .migu,
        ]
        let order = ["wy", "tx", "kg", "kw", "mg"]
        let key = order.first { entry.sources[$0] != nil } ?? "wy"
        let probe = NativeSourceConfig.current.probe[key] ?? [:]
        var song = Song(
            name: probe["name"] ?? "城市傍晚",
            artist: probe["artist"] ?? "毛不易",
            durationMS: Int(probe["durationMS"] ?? "") ?? 251456,
            platform: platforms[key] ?? .netease,
            handle: probe["id"] ?? "5257138")
        song.numericID = probe["numericID"]
        song.contentID = probe["contentID"]
        let token = clampedQuality(
            token: "320k", declared: entry.sources[key] ?? [])
        return (song, token, key)
    }

    /// LX musicInfo shape: interval is mm:ss text, types and
    /// _types carry per-tier entries (hash for the third
    /// line), img/pic both name the cover.
    static func payload(song: Song, sourceKey: String,
                        quality: String,
                        declared: [String]) -> [String: Any] {
        var types: [String: Any] = [:]
        let tiers = normalizedDeclared(declared)
        for tier in tiers.isEmpty ? qualityOrder : tiers {
            var entry: [String: Any] = ["size": ""]
            if sourceKey == "kg" { entry["hash"] = song.handle }
            types[tier] = entry
        }
        let musicInfo: [String: Any] = [
            "name": song.name, "singer": song.artist,
            "albumName": song.album,
            "albumId": "", "albumMid": "",
            "interval": intervalText(durationMS: song.durationMS),
            "songmid": song.handle, "mid": song.handle,
            "id": song.numericID ?? song.handle,
            "songId": song.numericID ?? song.handle,
            "numericId": song.numericID ?? "",
            "numericID": song.numericID ?? "",
            "hash": song.handle, "copyrightId": song.contentID ?? song.handle,
            "contentId": song.contentID ?? song.handle,
            "contentID": song.contentID ?? song.handle,
            "strMediaMid": song.mediaMid ?? song.handle,
            "mediaMid": song.mediaMid ?? song.handle,
            "pic": song.cover ?? "", "img": song.cover ?? "",
            "source": sourceKey,
            "types": types, "_types": types,
        ]
        return [
            "action": "musicUrl", "source": sourceKey,
            "info": ["type": quality, "musicInfo": musicInfo],
        ]
    }
}

/// Holds the finish closure so task cancellation can
/// resume a script continuation immediately.
final class LXCancelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var action: (() -> Void)?
    private var fired = false
    func set(_ action: @escaping () -> Void) {
        lock.lock()
        self.action = action
        let fireNow = fired
        lock.unlock()
        if fireNow { action() }
    }
    func fire() {
        lock.lock()
        fired = true
        let action = self.action
        lock.unlock()
        action?()
    }
}

enum LXScriptResolver {
    // One live runtime per script, kept across songs so
    // initialisation (script evaluation plus its async
    // setup requests) is paid once, not per tap.
    private static let poolLock = NSLock()
    private static var pool: [String: LXScriptRuntime] = [:]
    static func runtime(for entry: LXScriptEntry) -> LXScriptRuntime {
        poolLock.lock(); defer { poolLock.unlock() }
        let key = entry.id + "|" + entry.digest
        if let hit = pool[key] { return hit }
        let made = LXScriptRuntime(entry: entry)
        pool[key] = made
        return made
    }

    /// A runtime that timed out may have a wedged JS
    /// queue; drop it so the next song rebuilds fresh
    /// instead of queueing behind the hang.
    static func evict(_ entry: LXScriptEntry) {
        poolLock.lock()
        pool[entry.id + "|" + entry.digest] = nil
        poolLock.unlock()
    }

    static var hasEnabled: Bool {
        LXScriptFiles.loadIndex().contains { $0.enabled }
    }

    // Answers already known are reused instead of asking the
    // script again: a found address for three minutes
    // (signed addresses die young), a failure for half a
    // minute, keyed by script, song and tier.
    private static let cacheLock = NSLock()
    private static var cache: [String: (stream: ResolvedStream?,
                                        until: Date)] = [:]

    private static func cacheKey(_ entry: LXScriptEntry,
                                 _ song: Song,
                                 _ token: String) -> String {
        "\(entry.id)|\(entry.digest)|\(song.platform)|"
            + "\(song.handle)|\(token)"
    }

    private static func cached(_ key: String)
        -> ResolvedStream?? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        guard let hit = cache[key], hit.until > Date()
        else { return nil }
        return hit.stream
    }

    private static func remember(_ key: String,
                                 _ stream: ResolvedStream?) {
        cacheLock.lock()
        cache[key] = (stream, Date().addingTimeInterval(
            stream == nil ? 30 : 180))
        if cache.count > 300 {
            cache = cache.filter { $0.value.until > Date() }
        }
        cacheLock.unlock()
    }

    /// Every enabled script is asked at once and the first
    /// address that resolves wins; the rest are cancelled.
    /// One hanging script no longer blocks the ones behind
    /// it, and the whole race is capped so the native line
    /// still gets its turn quickly.
    static func resolve(song: Song, token: String,
                        fresh: Bool = false) async throws
        -> ResolvedStream {
        let entries = LXScriptFiles.loadIndex()
            .filter { $0.enabled }
        guard !entries.isEmpty else {
            throw LXScriptError.noAddress
        }
        // Fresh (recovery after a drop) never reuses the
        // address that just died.
        if !fresh {
            for entry in entries {
                if let hit = cached(cacheKey(entry, song, token)),
                   let stream = hit {
                    return stream
                }
            }
        }
        let pending = fresh ? entries : entries.filter {
            cached(cacheKey($0, song, token)) == nil
        }
        guard !pending.isEmpty else {
            throw LXScriptError.noAddress
        }
        // Unstructured race: first address wins and is
        // handed over at once. A task group would wait
        // for every cancelled script to reach its own
        // timeout before returning the winner.
        let lock = NSLock()
        var cont: CheckedContinuation<ResolvedStream, Error>?
        var tasks: [Task<Void, Never>] = []
        var done = false
        var failures = 0
        var lastError: Error = LXScriptError.noAddress
        func finish(_ result: Result<ResolvedStream, Error>) {
            lock.lock()
            guard !done, let cont else { lock.unlock(); return }
            done = true
            let losers = tasks; tasks = []
            lock.unlock()
            losers.forEach { $0.cancel() }
            cont.resume(with: result)
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                lock.lock(); cont = c; lock.unlock()
                for entry in pending {
                    let task = Task {
                        do {
                            let answer = try await runtime(for: entry)
                                .musicURL(song: song, token: token,
                                          timeout: 4)
                            let stream = ResolvedStream(
                                url: answer.url, source: "script",
                                actualToken: answer.quality)
                            remember(cacheKey(entry, song, token),
                                     stream)
                            finish(.success(stream))
                        } catch {
                            // A cancelled loser says nothing
                            // about the script: no negative
                            // cache, no diagnostic, and a
                            // timed-out runtime is evicted
                            // only on a real timeout.
                            if error is CancellationError {
                                return
                            }
                            if case LXScriptError.timedOut = error {
                                evict(entry)
                            }
                            remember(cacheKey(entry, song, token),
                                     nil)
                            let reason = (error as? LocalizedError)?
                                .errorDescription
                                ?? error.localizedDescription
                            Task { @MainActor in
                                SodaDiagnostics.shared.record(
                                    category: "解析脚本",
                                    message: "「\(entry.name)」\(reason)")
                            }
                            lock.lock()
                            failures += 1
                            lastError = error
                            let allFailed = failures >= pending.count
                            let report = lastError
                            lock.unlock()
                            if allFailed {
                                finish(.failure(report))
                            }
                        }
                    }
                    lock.lock()
                    if done { lock.unlock(); task.cancel() }
                    else { tasks.append(task); lock.unlock() }
                }
            }
        } onCancel: {
            finish(.failure(CancellationError()))
        }
    }
}

@MainActor
final class LXScriptStore: ObservableObject {
    static let shared = LXScriptStore()
    @Published private(set) var entries: [LXScriptEntry] =
        LXScriptFiles.loadIndex()

    private func persist() { LXScriptFiles.saveIndex(entries) }

    func setEnabled(_ entry: LXScriptEntry, _ enabled: Bool) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id })
        else { return }
        entries[index].enabled = enabled
        persist()
    }
    func delete(_ entry: LXScriptEntry) {
        entries.removeAll { $0.id == entry.id }
        try? FileManager.default.removeItem(
            at: LXScriptFiles.fileURL(entry.id))
        persist()
    }
    /// Validate by actually initialising the script once;
    /// a script that never declares itself is refused with
    /// a plain-language reason instead of failing at play.
    func importScript(text: String, fallbackName: String,
                      replaceID: String? = nil,
                      forceName: Bool = false) async throws
        -> LXScriptEntry {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LXScriptError.empty }
        guard trimmed.utf8.count <= 2_000_000 else {
            throw LXScriptError.tooLarge
        }
        let digest = LXScriptFiles.digest(trimmed)
        if replaceID == nil, !forceName,
           let same = entries.first(where: { $0.digest == digest }) {
            throw LXScriptError.duplicate(same.name)
        }
        var name = forceName ? fallbackName
            : LXScriptFiles.meta(trimmed, key: "name")
        if name.isEmpty { name = fallbackName }
        if name.isEmpty { name = "未命名脚本" }
        if replaceID == nil,
           let same = entries.first(where: { $0.name == name }) {
            throw LXScriptError.duplicate(same.name)
        }
        var entry = LXScriptEntry(
            id: replaceID ?? UUID().uuidString,
            name: name,
            version: LXScriptFiles.meta(trimmed, key: "version"),
            author: LXScriptFiles.meta(trimmed, key: "author"),
            digest: digest, enabled: true, sources: [:],
            addedAt: Int(Date().timeIntervalSince1970))
        try trimmed.write(to: LXScriptFiles.fileURL(entry.id),
                          atomically: true, encoding: .utf8)
        // A script that parses is kept even when it has not
        // declared itself yet; playback retries it live.
        entry.sources = (try? await LXScriptRuntime(entry: entry)
            .probe(script: trimmed)) ?? [:]
        if let replaceID,
           let index = entries.firstIndex(where: { $0.id == replaceID }) {
            entry.enabled = entries[index].enabled
            entries[index] = entry
        } else {
            entries.append(entry)
        }
        persist()
        return entry
    }
    func importLink(_ raw: String) async throws -> LXScriptEntry {
        guard let url = LXScriptFiles.publicHTTPS(raw) else {
            throw LXScriptError.badLink
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared
            .data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              data.count <= 2_000_000,
              let text = String(data: data, encoding: .utf8) else {
            throw LXScriptError.downloadFailed
        }
        let fallback = url.deletingPathExtension().lastPathComponent
        return try await importScript(text: text, fallbackName: fallback)
    }
}
