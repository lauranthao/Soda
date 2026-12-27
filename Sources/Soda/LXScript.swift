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
    /// Whether a request handler had registered when the
    /// script last declared itself. Nil for entries saved
    /// before this was tracked.
    var handlerReady: Bool?
    var addedAt: Int
    var isDeclared: Bool { !sources.isEmpty }
    var qualitySummary: String {
        let all = Set(sources.values.flatMap { $0 })
        let order = ["128k", "320k", "flac", "flac24bit"]
        let known = order.filter { all.contains($0) }
        return known.isEmpty ? "未声明音质" : known.joined(separator: " / ")
    }
}

enum LXScriptError: LocalizedError {
    case empty, tooLarge, badLink, downloadFailed, duplicate(String)
    case notCompatible, timedOut, noAddress, badAddress, busy, gone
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
        case .busy: return "脚本正忙，稍后再试。"
        case .gone: return "原脚本已不存在，重新导入。"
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
    /// Literal private / reserved host check. Hostnames
    /// that merely resolve to a private address cannot be
    /// pinned through URLSession, so this covers literal
    /// forms (including inet_aton spellings such as
    /// 2130706433, 0x7f000001 and 127.1) and local names;
    /// every IPv6 literal is refused, as before.
    static func isPrivateHost(_ host: String) -> Bool {
        var h = host.lowercased()
        if h.hasSuffix(".") { h.removeLast() }
        if h == "localhost" || h.hasSuffix(".localhost")
            || h.hasSuffix(".local") { return true }
        if h.contains(":") { return true }
        if let value = ipv4Literal(h) {
            let a = Int(value >> 24), b = Int((value >> 16) & 0xff)
            let c = Int((value >> 8) & 0xff)
            switch (a, b, c) {
            case (0, _, _), (10, _, _), (127, _, _): return true
            case (100, 64...127, _), (169, 254, _): return true
            case (172, 16...31, _), (192, 168, _): return true
            case (192, 0, 0), (192, 0, 2), (192, 88, 99): return true
            case (198, 18...19, _), (198, 51, 100): return true
            case (203, 0, 113): return true
            case (224...255, _, _): return true
            default: return false
            }
        }
        // Numeric-looking but unparseable (for example a
        // part past its range): refuse rather than guess.
        let numeric = CharacterSet(
            charactersIn: "0123456789abcdefx.")
        if h.contains(where: { $0.isNumber }),
           h.unicodeScalars.allSatisfy({ numeric.contains($0) }) {
            return true
        }
        return false
    }
    /// inet_aton-style IPv4 literal: 1-4 parts, each
    /// decimal, octal (leading 0) or hex (0x).
    private static func ipv4Literal(_ host: String) -> UInt32? {
        let parts = host.split(separator: ".",
                               omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return nil }
        var values: [UInt64] = []
        for part in parts {
            guard !part.isEmpty else { return nil }
            let text = String(part)
            let radix: Int
            let digits: Substring
            if text.hasPrefix("0x") {
                radix = 16; digits = text.dropFirst(2)
            } else if text.count > 1, text.hasPrefix("0") {
                radix = 8; digits = text.dropFirst()
            } else {
                radix = 10; digits = Substring(text)
            }
            guard !digits.isEmpty,
                  digits.allSatisfy({ $0.isHexDigit }),
                  let value = UInt64(digits, radix: radix)
            else { return nil }
            if radix != 16,
               !digits.allSatisfy({ $0.isNumber }) { return nil }
            if radix == 8,
               digits.contains(where: { $0 == "8" || $0 == "9" }) {
                return nil
            }
            values.append(value)
        }
        for value in values.dropLast() where value > 255 {
            return nil
        }
        let lastLimit = UInt64(1) << (8 * (5 - values.count))
        guard let last = values.last, last < lastLimit else {
            return nil
        }
        var result: UInt64 = last
        for (index, value) in values.dropLast().enumerated() {
            result |= value << (24 - 8 * index)
        }
        return UInt32(result)
    }
    static func isPublicHTTPS(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil,
              !isPrivateHost(host) else { return false }
        return true
    }
    static func publicHTTPS(_ raw: String) -> URL? {
        guard var parts = URLComponents(string: raw.trimmingCharacters(
            in: .whitespacesAndNewlines)),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil,
              !isPrivateHost(host) else { return nil }
        if parts.scheme?.lowercased() == "http" { parts.scheme = "https" }
        guard parts.scheme?.lowercased() == "https" else { return nil }
        return parts.url
    }
}

/// Streaming download with a hard byte cap and redirect
/// validation, for online script import. The body is
/// counted as it arrives and the task is cancelled the
/// moment it passes the cap, instead of downloading the
/// whole thing first and checking afterwards. Redirects
/// are followed only to public https addresses: a public
/// link must not bounce the import onto a private host
/// or down to plain http.
final class LXStreamDownload: NSObject, URLSessionDataDelegate,
    @unchecked Sendable {
    private let cap: Int
    private let lock = NSLock()
    private var data = Data()
    private var response: HTTPURLResponse?
    private var continuation:
        CheckedContinuation<(Data, HTTPURLResponse), Error>?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var finished = false
    private var cancelRequested = false

    init(cap: Int) { self.cap = cap }

    func start(_ request: URLRequest) async throws
        -> (Data, HTTPURLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                let config = URLSessionConfiguration.ephemeral
                config.timeoutIntervalForRequest = 15
                config.timeoutIntervalForResource = 30
                config.httpMaximumConnectionsPerHost = 1
                let session = URLSession(
                    configuration: config, delegate: self,
                    delegateQueue: nil)
                let task = session.dataTask(with: request)
                lock.lock()
                continuation = cont
                self.session = session
                self.task = task
                let cancelNow = cancelRequested
                lock.unlock()
                task.resume()
                if cancelNow { task.cancel() }
            }
        } onCancel: {
            lock.lock()
            cancelRequested = true
            let task = self.task
            lock.unlock()
            task?.cancel()
        }
    }

    private func finish(
        _ result: Result<(Data, HTTPURLResponse), Error>) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        let cont = continuation; continuation = nil
        let session = self.session; self.session = nil
        task = nil
        lock.unlock()
        session?.finishTasksAndInvalidate()
        cont?.resume(with: result)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void) {
        if let url = request.url,
           LXScriptFiles.isPublicHTTPS(url) {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping
            (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(.failure(LXScriptError.downloadFailed))
            return
        }
        lock.lock(); self.response = http; lock.unlock()
        if http.statusCode != 200 {
            completionHandler(.cancel)
            finish(.failure(LXScriptError.downloadFailed))
            return
        }
        if response.expectedContentLength > Int64(cap) {
            completionHandler(.cancel)
            finish(.failure(LXScriptError.tooLarge))
            return
        }
        completionHandler(.allow)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask,
        didReceive chunk: Data) {
        lock.lock()
        data.append(chunk)
        let over = data.count > cap
        lock.unlock()
        if over {
            dataTask.cancel()
            finish(.failure(LXScriptError.tooLarge))
        }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        didCompleteWithError error: Error?) {
        if let error {
            if (error as? URLError)?.code == .cancelled {
                finish(.failure(CancellationError()))
            } else {
                finish(.failure(LXScriptError.downloadFailed))
            }
            return
        }
        lock.lock()
        let body = data
        let http = response
        lock.unlock()
        guard let http, http.statusCode == 200 else {
            finish(.failure(LXScriptError.downloadFailed))
            return
        }
        finish(.success((body, http)))
    }
}

/// One script, one context, one queue. A script that loops
/// forever strands only its own queue; the caller times out
/// and the instance is dropped.
final class LXScriptRuntime: NSObject, URLSessionDataDelegate,
    @unchecked Sendable {
    private let entry: LXScriptEntry
    private let queue = DispatchQueue(
        label: "soda.lx.runtime", qos: .userInitiated)
    private var context: JSContext?
    private var requestHandler: JSValue?
    private var declaredSources: [String: [String]] = [:]
    private var initDone = false
    private let lock = NSLock()
    private var timers: [Int: DispatchWorkItem] = [:]
    private var firingTimers: Set<Int> = []
    private var cancelledTimers: Set<Int> = []
    private var timerCallIDs: [Int: UUID] = [:]
    private var lastError = ""
    /// Set once by shutdown(): timers stop, network tasks
    /// are cancelled, queued calls fail, and nothing new
    /// starts. The context itself is left for the queue
    /// to drop, since it may be mid-evaluation.
    private var stopped = false
    private var hostSession: URLSession?
    private struct HostTask {
        var task: URLSessionDataTask
        var callback: JSValue
        var callID: UUID?
        var requestID: Int
        var data = Data()
        var response: HTTPURLResponse?
        var truncated = false
    }
    private var hostTasks: [Int: HostTask] = [:]
    private var requestTaskIDs: [Int: Int] = [:]
    private var nextRequestID = 1
    private var pendingCallbackIDs: Set<Int> = []
    private var pendingCallbackCallIDs: [Int: UUID] = [:]
    private var cancelledRequestIDs: Set<Int> = []
    /// Call whose JS is executing right now (handler call,
    /// host callback or timer fire, all on the script
    /// queue). Network requests and timers started then
    /// are tagged with it, so cancelling that call really
    /// cancels its requests instead of only resuming the
    /// waiting continuation.
    private var activeCallID: UUID?
    private var cancelledCallIDs: Set<UUID> = []
    private var cancelledCallOrder: [UUID] = []
    /// One musicURL call at a time per script: handler
    /// calls must not interleave with a speed test or a
    /// second song on the same context.
    private var gateActive: UUID?
    private var gateWaiters:
        [(UUID, CheckedContinuation<Void, Error>)] = []
    private var gateCancelled: Set<UUID> = []
    private var activeFinish: ((Result<Answer, Error>) -> Void)?
    /// Declaration write-back: what the script declares
    /// while running is stored on its entry, so the list,
    /// quality clamp and speed test stop working from a
    /// stale empty declaration.
    private var onDeclared: (([String: [String]], Bool) -> Void)?

    init(entry: LXScriptEntry) {
        self.entry = entry
        super.init()
        onDeclared = { [entry] sources, handlerReady in
            Task { @MainActor in
                LXScriptStore.shared.recordDeclaration(
                    id: entry.id, digest: entry.digest,
                    sources: sources, handlerReady: handlerReady)
            }
        }
    }

    private func reportDeclaration() {
        lock.lock()
        let ready = initDone && !declaredSources.isEmpty
        let sources = declaredSources
        let handlerReady = requestHandler != nil
        let callback = onDeclared
        lock.unlock()
        if ready { callback?(sources, handlerReady) }
    }

    /// Recycle this runtime: stop timers, cancel network
    /// tasks for real, fail queued and active calls.
    /// Called on delete, disable, replace, timeout and
    /// after an import probe.
    func shutdown() {
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        stopped = true
        let works = Array(timers.values)
        timers.removeAll(); timerCallIDs.removeAll()
        let tasks = hostTasks
        let session = hostSession; hostSession = nil
        let waiters = gateWaiters; gateWaiters.removeAll()
        gateActive = nil
        let finish = activeFinish
        lock.unlock()
        works.forEach { $0.cancel() }
        // Mark every in-flight request cancelled so a
        // callback already queued is suppressed too.
        lock.lock()
        for task in tasks.values {
            cancelledRequestIDs.insert(task.requestID)
        }
        lock.unlock()
        session?.invalidateAndCancel()
        waiters.forEach {
            $0.1.resume(throwing: LXScriptError.notCompatible)
        }
        finish?(.failure(LXScriptError.notCompatible))
    }

    private func markCallCancelledLocked(_ callID: UUID) {
        if cancelledCallIDs.insert(callID).inserted {
            cancelledCallOrder.append(callID)
            if cancelledCallOrder.count > 512 {
                let excess = cancelledCallOrder.count - 512
                let drop = Array(cancelledCallOrder.prefix(excess))
                cancelledCallOrder.removeFirst(excess)
                cancelledCallIDs.subtract(drop)
            }
        }
    }

    /// Cancel the network requests one call started, and
    /// suppress callbacks already queued for it.
    private func cancelNetwork(callID: UUID) {
        lock.lock()
        markCallCancelledLocked(callID)
        var tasks: [URLSessionDataTask] = []
        for task in hostTasks.values where task.callID == callID {
            tasks.append(task.task)
            cancelledRequestIDs.insert(task.requestID)
        }
        for (requestID, owner) in pendingCallbackCallIDs
        where owner == callID {
            cancelledRequestIDs.insert(requestID)
        }
        lock.unlock()
        tasks.forEach { $0.cancel() }
    }

    /// lx.request's cancel handle: cancel that one
    /// request and suppress its callback.
    private func cancelRequest(_ requestID: Int) {
        lock.lock()
        let known = requestTaskIDs[requestID] != nil
            || pendingCallbackIDs.contains(requestID)
        guard known else { lock.unlock(); return }
        cancelledRequestIDs.insert(requestID)
        let task = requestTaskIDs[requestID].flatMap {
            hostTasks[$0]?.task
        }
        lock.unlock()
        task?.cancel()
    }

    private func acquireGate(callID: UUID,
                             tryOnly: Bool) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (cont: CheckedContinuation<Void, Error>) in
                lock.lock()
                if stopped {
                    lock.unlock()
                    cont.resume(
                        throwing: LXScriptError.notCompatible)
                    return
                }
                if gateCancelled.remove(callID) != nil {
                    lock.unlock()
                    cont.resume(throwing: CancellationError())
                    return
                }
                if gateActive == nil {
                    gateActive = callID
                    lock.unlock()
                    cont.resume()
                    return
                }
                if tryOnly {
                    lock.unlock()
                    cont.resume(throwing: LXScriptError.busy)
                    return
                }
                gateWaiters.append((callID, cont))
                lock.unlock()
            }
        } onCancel: {
            lock.lock()
            gateCancelled.insert(callID)
            var waiter: CheckedContinuation<Void, Error>?
            if let index = gateWaiters.firstIndex(
                where: { $0.0 == callID }) {
                waiter = gateWaiters.remove(at: index).1
            }
            lock.unlock()
            waiter?.resume(throwing: CancellationError())
        }
    }

    private func releaseGate(callID: UUID) {
        lock.lock()
        gateCancelled.remove(callID)
        guard gateActive == callID else { lock.unlock(); return }
        gateActive = nil
        if stopped {
            let waiters = gateWaiters; gateWaiters.removeAll()
            lock.unlock()
            waiters.forEach {
                $0.1.resume(
                    throwing: LXScriptError.notCompatible)
            }
            return
        }
        if !gateWaiters.isEmpty {
            let next = gateWaiters.removeFirst()
            gateActive = next.0
            lock.unlock()
            next.1.resume()
            return
        }
        lock.unlock()
    }

    private func scheduleTimer(_ id: Int, _ ms: Double,
                               _ repeatIt: Bool,
                               callID: UUID?) {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.queue.async {
                self.lock.lock()
                if self.stopped
                    || self.cancelledTimers.contains(id) {
                    self.cancelledTimers.remove(id)
                    self.timers[id] = nil
                    self.timerCallIDs[id] = nil
                    self.lock.unlock()
                    return
                }
                self.firingTimers.insert(id)
                let previous = self.activeCallID
                self.activeCallID = callID
                self.lock.unlock()
                self.context?.evaluateScript("__lxFire(\(id))")
                self.lock.lock()
                self.activeCallID = previous
                self.firingTimers.remove(id)
                // clearInterval from inside the callback
                // must stop the repeat, not resurrect it.
                let cancelled =
                    self.cancelledTimers.remove(id) != nil
                let stoppedNow = self.stopped
                if !repeatIt {
                    self.timers[id] = nil
                    self.timerCallIDs[id] = nil
                }
                self.lock.unlock()
                if repeatIt, !cancelled, !stoppedNow {
                    self.scheduleTimer(id, ms, true,
                                       callID: callID)
                }
            }
        }
        lock.lock()
        guard !stopped, timers[id] != nil || timers.count < 512
        else { lock.unlock(); return }
        timers[id]?.cancel()
        timers[id] = work
        if let callID { timerCallIDs[id] = callID }
        else { timerCallIDs[id] = nil }
        cancelledTimers.remove(id)
        lock.unlock()
        let delay = min(max(ms, repeatIt ? 10 : 0), 3_600_000)
        queue.asyncAfter(deadline: .now() + delay / 1000,
                         execute: work)
    }

    private func cancelTimer(_ id: Int) {
        lock.lock()
        // Record the cancellation even when the work item
        // already fired and its callback is queued, or is
        // running right now and would reschedule itself.
        cancelledTimers.insert(id)
        if cancelledTimers.count > 1024 {
            cancelledTimers = cancelledTimers.filter {
                $0 > id - 1024
            }
        }
        if !firingTimers.contains(id) {
            timers[id]?.cancel()
            timers[id] = nil
            timerCallIDs[id] = nil
        }
        lock.unlock()
    }

    private func makeContext(script: String) -> JSContext? {
        lock.lock(); let stoppedNow = stopped; lock.unlock()
        guard !stoppedNow, let ctx = JSContext() else { return nil }
        lock.lock(); context = ctx; lock.unlock()
        ctx.exceptionHandler = { _, _ in }
        let info: [String: Any] = [
            "name": entry.name, "version": entry.version,
            "author": entry.author, "rawScript": script,
        ]
        let on: @convention(block) (String, JSValue) -> Void = {
            [weak self] name, handler in
            guard name == "request", let self else { return }
            self.lock.lock(); self.requestHandler = handler
            self.lock.unlock()
            // Handler registered after inited: the entry
            // can now be marked ready.
            self.reportDeclaration()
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
            if !sources.isEmpty || self.declaredSources.isEmpty {
                self.declaredSources = sources
            }
            self.initDone = true
            self.lock.unlock()
            self.reportDeclaration()
        }
        let request: @convention(block)
            (String, JSValue?, JSValue?) -> Int = {
            [weak self] url, options, callback in
            self?.hostRequest(url: url, options: options,
                              callback: callback) ?? 0
        }
        let cancelRequest: @convention(block) (Int) -> Void = {
            [weak self] id in self?.cancelRequest(id)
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
            guard let self else { return }
            self.lock.lock()
            let callID = self.activeCallID
            self.lock.unlock()
            self.scheduleTimer(id, ms, repeatIt, callID: callID)
        }
        let cancelTimer: @convention(block) (Int) -> Void = {
            [weak self] id in self?.cancelTimer(id)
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
        ctx.setObject(request, forKeyedSubscript: "__lxRequest" as NSString)
        ctx.setObject(cancelRequest,
                      forKeyedSubscript: "__lxCancelRequest" as NSString)
        ctx.evaluateScript("""
        globalThis.lx.request = function(url, options, callback) {
          var id = __lxRequest(String(url), options || {}, callback);
          return function() { if (id) __lxCancelRequest(id); };
        };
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
            if !usable, context === ctx { context = nil }
            lock.unlock()
            if !usable { return nil }
        }
        return ctx
    }

    /// Host network for scripts. Returns a request id
    /// behind lx.request's cancel handle. Redirects are
    /// validated hop by hop, bodies are capped while
    /// streaming, and cancellation (the handle, the
    /// owning call ending, or shutdown) cancels the real
    /// URLSession task and suppresses its callback.
    private func hostRequest(url raw: String, options: JSValue?,
                             callback: JSValue?) -> Int {
        guard let callback, !callback.isUndefined else { return 0 }
        lock.lock()
        let callID = activeCallID
        let dead = stopped
            || callID.map { cancelledCallIDs.contains($0) } == true
        guard !dead else { lock.unlock(); return 0 }
        let requestID = nextRequestID; nextRequestID += 1
        lock.unlock()
        guard let url = LXScriptFiles.publicHTTPS(raw) else {
            deliverHostCallback(requestID: requestID, callID: callID,
                                callback: callback,
                                arguments: ["bad address",
                                            NSNull(), NSNull()])
            return requestID
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3.5
        if let method = options?
            .objectForKeyedSubscript("method")?.toString(),
           ["GET", "POST", "PUT", "DELETE", "PATCH", "HEAD",
            "OPTIONS"].contains(method.uppercased()) {
            request.httpMethod = method.uppercased()
        }
        if let headers = options?
            .objectForKeyedSubscript("headers")?.toDictionary() {
            for (key, value) in headers {
                if let key = key as? String,
                   let text = value as? String,
                   key.lowercased() != "host" {
                    request.setValue(text, forHTTPHeaderField: key)
                }
            }
        }
        if let bodyValue = options?.objectForKeyedSubscript("body"),
           !bodyValue.isUndefined, !bodyValue.isNull {
            if bodyValue.isString, let body = bodyValue.toString() {
                request.httpBody = Data(body.utf8)
            } else if let object = bodyValue.toObject(),
                      JSONSerialization.isValidJSONObject(object),
                      let body = try? JSONSerialization.data(
                        withJSONObject: object) {
                request.httpBody = body
                if request.value(forHTTPHeaderField: "Content-Type")
                    == nil {
                    request.setValue("application/json",
                                     forHTTPHeaderField: "Content-Type")
                }
            }
            if request.httpBody != nil,
               request.httpMethod == nil
                || request.httpMethod == "GET" {
                request.httpMethod = "POST"
            }
        }
        lock.lock()
        if hostSession == nil, !stopped {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 3.5
            config.timeoutIntervalForResource = 7
            config.httpMaximumConnectionsPerHost = 2
            hostSession = URLSession(
                configuration: config, delegate: self,
                delegateQueue: nil)
        }
        let session = hostSession
        let cancelled = stopped
            || cancelledRequestIDs.contains(requestID)
            || callID.map { cancelledCallIDs.contains($0) } == true
        lock.unlock()
        guard let session, !cancelled else { return requestID }
        let task = session.dataTask(with: request)
        lock.lock()
        hostTasks[task.taskIdentifier] = HostTask(
            task: task, callback: callback, callID: callID,
            requestID: requestID)
        requestTaskIDs[requestID] = task.taskIdentifier
        let cancelNow = stopped
            || cancelledRequestIDs.contains(requestID)
            || callID.map { cancelledCallIDs.contains($0) } == true
        lock.unlock()
        task.resume()
        if cancelNow { task.cancel() }
        return requestID
    }

    private func deliverHostCallback(
        requestID: Int, callID: UUID?, callback: JSValue,
        arguments: [Any]) {
        lock.lock()
        pendingCallbackIDs.insert(requestID)
        if let callID { pendingCallbackCallIDs[requestID] = callID }
        lock.unlock()
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.pendingCallbackIDs.remove(requestID)
            self.pendingCallbackCallIDs[requestID] = nil
            let suppressed = self.stopped
                || self.cancelledRequestIDs.remove(requestID) != nil
                || callID.map {
                    self.cancelledCallIDs.contains($0) } == true
            let previous = self.activeCallID
            if !suppressed { self.activeCallID = callID }
            self.lock.unlock()
            guard !suppressed else { return }
            callback.call(withArguments: arguments)
            self.lock.lock()
            self.activeCallID = previous
            self.lock.unlock()
        }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void) {
        if let url = request.url,
           LXScriptFiles.isPublicHTTPS(url) {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping
            (URLSession.ResponseDisposition) -> Void) {
        lock.lock()
        hostTasks[dataTask.taskIdentifier]?.response =
            response as? HTTPURLResponse
        lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask,
        didReceive chunk: Data) {
        lock.lock()
        guard var host = hostTasks[dataTask.taskIdentifier]
        else { lock.unlock(); return }
        let room = 2_000_000 - host.data.count
        if chunk.count > room {
            if room > 0 { host.data.append(chunk.prefix(room)) }
            host.truncated = true
            hostTasks[dataTask.taskIdentifier] = host
            lock.unlock()
            dataTask.cancel()
            return
        }
        host.data.append(chunk)
        hostTasks[dataTask.taskIdentifier] = host
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        didCompleteWithError error: Error?) {
        lock.lock()
        let host = hostTasks.removeValue(
            forKey: task.taskIdentifier)
        if let host {
            requestTaskIDs[host.requestID] = nil
        }
        let suppressed = stopped || host.map {
            cancelledRequestIDs.contains($0.requestID)
                || $0.callID.map {
                    cancelledCallIDs.contains($0) } == true
        } == true
        if let host, suppressed {
            cancelledRequestIDs.remove(host.requestID)
        }
        lock.unlock()
        guard let host, !suppressed else { return }
        let text = String(data: host.data, encoding: .utf8) ?? ""
        var parsed: Any = text
        if let object = try? JSONSerialization.jsonObject(
            with: host.data) { parsed = object }
        let resp: [String: Any] = [
            "statusCode": host.response?.statusCode ?? 0,
            "headers": host.response?.allHeaderFields ?? [:],
            "body": parsed,
        ]
        if let error, !host.truncated {
            deliverHostCallback(
                requestID: host.requestID, callID: host.callID,
                callback: host.callback,
                arguments: [error.localizedDescription,
                            resp, parsed])
        } else {
            deliverHostCallback(
                requestID: host.requestID, callID: host.callID,
                callback: host.callback,
                arguments: [NSNull(), resp, parsed])
        }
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

    struct ProbeResult {
        var sources: [String: [String]]
        var handlerReady: Bool
        var initDone: Bool
    }

    /// Run the script once, before anything is written to
    /// disk, and collect what it declares. A script that
    /// throws on start, or never finishes starting within
    /// the deadline (a dead loop strands only this probe
    /// runtime's queue), fails the import and leaves any
    /// script it would have replaced untouched. A script
    /// that starts but never declares, or declares with
    /// no handler, is reported as such so the caller can
    /// keep it unenabled instead of pretending it works.
    /// Either order counts: handler-then-inited and
    /// inited-then-handler both finish as soon as both
    /// have happened.
    func probe(script: String) async throws -> ProbeResult {
        let cancelBox = LXCancelBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                let finishLock = NSLock()
                var resumed = false
                var contextReady = false
                let finish: (Result<ProbeResult, Error>) -> Void = {
                    result in
                    finishLock.lock()
                    let first = !resumed
                    resumed = true
                    finishLock.unlock()
                    guard first else { return }
                    self.shutdown()
                    cont.resume(with: result)
                }
                cancelBox.set {
                    finish(.failure(CancellationError()))
                }
                let deadline = Date().addingTimeInterval(4)
                func poll() {
                    finishLock.lock()
                    let done = resumed
                    let ready = contextReady
                    finishLock.unlock()
                    guard !done else { return }
                    self.lock.lock()
                    let result = ProbeResult(
                        sources: self.declaredSources,
                        handlerReady: self.requestHandler != nil,
                        initDone: self.initDone)
                    self.lock.unlock()
                    if result.initDone, result.handlerReady {
                        finish(.success(result))
                        return
                    }
                    if Date() >= deadline {
                        if ready {
                            finish(.success(result))
                        } else {
                            finish(.failure(
                                LXScriptError.timedOut))
                        }
                        return
                    }
                    DispatchQueue.global().asyncAfter(
                        deadline: .now() + 0.05) { poll() }
                }
                queue.async { [weak self] in
                    guard let self else {
                        finish(.failure(
                            LXScriptError.notCompatible))
                        return
                    }
                    guard self.makeContext(script: script) != nil
                    else {
                        self.lock.lock()
                        let why = self.lastError
                        self.lock.unlock()
                        finish(.failure(why.isEmpty
                            ? LXScriptError.notCompatible
                            : LXScriptError.scriptError(why)))
                        return
                    }
                    finishLock.lock()
                    contextReady = true
                    finishLock.unlock()
                }
                poll()
            }
        } onCancel: {
            cancelBox.fire()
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
                  timeout: TimeInterval = 4,
                  tryOnly: Bool = false) async throws -> Answer {
        guard let script = LXScriptFiles.scriptText(entry) else {
            throw LXScriptError.noAddress
        }
        guard let sourceKey = Self.sourceKey(for: song.platform) else {
            throw LXScriptError.notCompatible
        }
        lock.lock(); let stoppedNow = stopped; lock.unlock()
        guard !stoppedNow else {
            throw LXScriptError.notCompatible
        }
        // One call at a time on this context. Playback
        // calls queue; a speed test (tryOnly) reports busy
        // instead of interleaving with playback or
        // measuring the queue wait as latency. The wait
        // itself is inside the same deadline.
        let callID = UUID()
        let started = Date()
        let flagLock = NSLock()
        var gateExpired = false
        let acquireTask = Task {
            try await self.acquireGate(callID: callID,
                                       tryOnly: tryOnly)
        }
        let timerTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(
                max(0.1, timeout) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            flagLock.lock(); gateExpired = true; flagLock.unlock()
            acquireTask.cancel()
        }
        do {
            try await withTaskCancellationHandler {
                try await acquireTask.value
            } onCancel: {
                acquireTask.cancel()
            }
        } catch {
            timerTask.cancel()
            flagLock.lock(); let expired = gateExpired
            flagLock.unlock()
            if expired, !(error is LXScriptError) {
                throw LXScriptError.timedOut
            }
            throw error
        }
        timerTask.cancel()
        flagLock.lock(); let expired = gateExpired; flagLock.unlock()
        if expired || Task.isCancelled {
            releaseGate(callID: callID)
            throw expired ? LXScriptError.timedOut
                : CancellationError()
        }
        let remaining = timeout - Date().timeIntervalSince(started)
        guard remaining > 0.2 else {
            releaseGate(callID: callID)
            throw LXScriptError.timedOut
        }
        return try await performMusicURL(
            song: song, script: script, sourceKey: sourceKey,
            token: token, timeout: remaining, callID: callID)
    }

    private func performMusicURL(
        song: Song, script: String, sourceKey: String,
        token: String, timeout: TimeInterval,
        callID: UUID) async throws -> Answer {
        // Cancellation resumes at once and cancels the
        // network requests this call started: a race loser
        // must not sit in this continuation, or keep its
        // requests running, until its timeout.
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
                guard first else { return }
                self.lock.lock()
                self.activeFinish = nil
                self.lock.unlock()
                self.cancelNetwork(callID: callID)
                self.releaseGate(callID: callID)
                if case .failure(let error) = result,
                   case LXScriptError.timedOut = error {
                    // A timed-out runtime may have a wedged
                    // queue; recycle it so the next song
                    // rebuilds instead of queueing behind
                    // the hang. This also covers speed
                    // tests, which bypass the resolver.
                    LXScriptResolver.evict(self.entry)
                }
                cont.resume(with: result)
            }
            cancelBox.set { finish(.failure(CancellationError())) }
            lock.lock()
            activeFinish = finish
            let stoppedNow = stopped
            lock.unlock()
            if stoppedNow {
                finish(.failure(LXScriptError.notCompatible))
                return
            }
            DispatchQueue.global().asyncAfter(
                deadline: .now() + timeout) {
                finish(.failure(LXScriptError.timedOut))
            }
            queue.async { [weak self] in
                guard let self else {
                    finish(.failure(LXScriptError.notCompatible)); return
                }
                self.lock.lock()
                let stoppedNow = self.stopped
                let existing = self.context
                self.lock.unlock()
                guard !stoppedNow else {
                    finish(.failure(LXScriptError.notCompatible))
                    return
                }
                // Reuse the live context: re-running the whole
                // script (and its async init requests) for every
                // song was a fixed tax on every tap.
                let ctx: JSContext
                if let existing {
                    ctx = existing
                } else if let made = self.makeContext(script: script) {
                    ctx = made
                } else {
                    self.lock.lock()
                    let why = self.lastError
                    self.lock.unlock()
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
                    self.lock.lock()
                    let dead = self.stopped
                        || self.cancelledCallIDs.contains(callID)
                    var declared =
                        self.declaredSources[sourceKey] ?? []
                    let declaredAny = !self.declaredSources.isEmpty
                        || !self.entry.sources.isEmpty
                    // A line declared with no quality list
                    // is still declared; only a missing
                    // line means the script cannot serve it.
                    let lineDeclared =
                        self.declaredSources[sourceKey] != nil
                        || self.entry.sources[sourceKey] != nil
                    self.lock.unlock()
                    guard !dead else { return }
                    guard let handler, !handler.isUndefined else {
                        finish(.failure(LXScriptError.notCompatible))
                        return
                    }
                    if declared.isEmpty {
                        declared = self.entry.sources[sourceKey] ?? []
                    }
                    // Declared sources without this line: the
                    // script cannot serve it, do not ask.
                    if declaredAny, !lineDeclared {
                        finish(.failure(LXScriptError.notCompatible))
                        return
                    }
                    let quality = Self.clampedQuality(
                        token: token, declared: declared)
                    let payload = Self.payload(
                        song: song, sourceKey: sourceKey,
                        quality: quality, declared: declared)
                    ctx.exception = nil
                    self.lock.lock()
                    let previous = self.activeCallID
                    self.activeCallID = callID
                    self.lock.unlock()
                    let result = handler.call(
                        withArguments: [payload])
                    self.lock.lock()
                    self.activeCallID = previous
                    self.lock.unlock()
                    guard let result, !result.isUndefined,
                          !result.isNull else {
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
                    self.lock.lock()
                    let beforeAwait = self.activeCallID
                    self.activeCallID = callID
                    self.lock.unlock()
                    let awaited = ctx.objectForKeyedSubscript(
                        "__lxAwait")?.call(withArguments: [
                            result, onOK, onFail] as [Any])
                    self.lock.lock()
                    self.activeCallID = beforeAwait
                    self.lock.unlock()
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
    /// inited alone is not ready: a script may declare
    /// first and register its handler afterwards, so a
    /// missing handler keeps polling until the deadline
    /// instead of failing the call on the spot.
    private func waitForHandler(
        initDeadline: Date, then: @escaping (JSValue?) -> Void
    ) {
        lock.lock()
        let handler = requestHandler
        let done = initDone
        let declaredAny = !declaredSources.isEmpty
        let stoppedNow = stopped
        lock.unlock()
        if stoppedNow { then(nil); return }
        // Ready once the handler exists and the script has
        // said what it serves (now or at import time). A
        // handler alone may still be mid-init, with its
        // declared lines on the way; asking early would
        // skip the line check and clamp against nothing.
        let ready = handler != nil
            && (done || declaredAny || !entry.sources.isEmpty)
        if ready || Date() >= initDeadline {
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

    /// Recycle a runtime: drop it from the pool, stop
    /// its timers, cancel its network tasks and forget
    /// its cached answers. Used on timeout (the JS queue
    /// may be wedged), delete, disable and replace, so a
    /// removed or stopped script does not keep running
    /// in the background.
    static func evict(_ entry: LXScriptEntry) {
        poolLock.lock()
        let runtime = pool.removeValue(
            forKey: entry.id + "|" + entry.digest)
        poolLock.unlock()
        runtime?.shutdown()
        cacheLock.lock()
        let prefix = entry.id + "|"
        cache = cache.filter { !$0.key.hasPrefix(prefix) }
        cacheLock.unlock()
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
                            // A call that timed out inside
                            // the runtime already recycled
                            // it; a call that only timed out
                            // queueing behind another call
                            // must not kill that call.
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
        if !enabled {
            // Stopping a script stops its runtime too:
            // timers, network tasks and cached answers.
            LXScriptResolver.evict(entries[index])
        }
    }
    func delete(_ entry: LXScriptEntry) {
        if let current = entries.first(
            where: { $0.id == entry.id }) {
            LXScriptResolver.evict(current)
        }
        entries.removeAll { $0.id == entry.id }
        try? FileManager.default.removeItem(
            at: LXScriptFiles.fileURL(entry.id))
        persist()
    }
    /// Declaration write-back from a running script.
    /// Matched by id and digest so a stale runtime cannot
    /// overwrite a replaced script's declaration. Never
    /// auto-enables: a script kept unenabled for not
    /// declaring stays unenabled until the user turns it
    /// on, even once it declares.
    func recordDeclaration(id: String, digest: String,
                           sources: [String: [String]],
                           handlerReady: Bool) {
        guard !sources.isEmpty,
              let index = entries.firstIndex(where: {
                  $0.id == id && $0.digest == digest })
        else { return }
        guard entries[index].sources != sources
            || entries[index].handlerReady != handlerReady
        else { return }
        entries[index].sources = sources
        entries[index].handlerReady = handlerReady
        persist()
    }
    /// Probe first, write second. The script is run in a
    /// throwaway runtime before anything touches disk, so
    /// a script that throws or dead-loops on start fails
    /// the import and cannot destroy the script it would
    /// have replaced. A script that starts but never
    /// declares its lines, or declares with no handler,
    /// is kept but left unenabled and marked as such in
    /// the list, instead of being enabled and failing
    /// silently at play time.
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
        if let replaceID,
           !entries.contains(where: { $0.id == replaceID }) {
            throw LXScriptError.gone
        }
        var entry = LXScriptEntry(
            id: replaceID ?? UUID().uuidString,
            name: name,
            version: LXScriptFiles.meta(trimmed, key: "version"),
            author: LXScriptFiles.meta(trimmed, key: "author"),
            digest: digest, enabled: false, sources: [:],
            handlerReady: nil,
            addedAt: Int(Date().timeIntervalSince1970))
        let probe = try await LXScriptRuntime(entry: entry)
            .probe(script: trimmed)
        entry.sources = probe.sources
        entry.handlerReady = probe.handlerReady
        // The store may have changed while probing (the
        // import is suspended at the probe): re-check
        // duplicates and the replace target before writing.
        if replaceID == nil, !forceName,
           let same = entries.first(where: { $0.digest == digest }) {
            throw LXScriptError.duplicate(same.name)
        }
        if replaceID == nil,
           let same = entries.first(where: { $0.name == name }) {
            throw LXScriptError.duplicate(same.name)
        }
        var replaced: LXScriptEntry?
        if let replaceID {
            guard let index = entries.firstIndex(
                where: { $0.id == replaceID }) else {
                throw LXScriptError.gone
            }
            replaced = entries[index]
            entry.enabled = entries[index].enabled
            entry.addedAt = entries[index].addedAt
        } else {
            entry.enabled = true
        }
        if entry.sources.isEmpty || !probe.handlerReady {
            entry.enabled = false
        }
        try trimmed.write(to: LXScriptFiles.fileURL(entry.id),
                          atomically: true, encoding: .utf8)
        if let replaced {
            LXScriptResolver.evict(replaced)
        }
        if let replaceID,
           let index = entries.firstIndex(where: { $0.id == replaceID }) {
            entries[index] = entry
        } else if replaceID != nil {
            // Deleted between the check and the write:
            // do not resurrect it.
            try? FileManager.default.removeItem(
                at: LXScriptFiles.fileURL(entry.id))
            throw LXScriptError.gone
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
        // Streamed with a hard 2 MB cap and redirect
        // validation; an oversized or private-redirect
        // download is cut off as it arrives.
        let (data, _) = try await LXStreamDownload(cap: 2_000_000)
            .start(request)
        guard let text = LXScriptFiles.decodeText(data) else {
            throw LXScriptError.downloadFailed
        }
        let fallback = url.deletingPathExtension().lastPathComponent
        return try await importScript(text: text, fallbackName: fallback)
    }
}
