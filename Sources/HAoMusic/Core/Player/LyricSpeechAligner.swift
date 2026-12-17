#if os(iOS)
import AVFoundation
import Foundation
import OSLog
import Speech

/// On-device speech recognition of a complete local audio file,
/// feeding the forced lyric alignment (`LyricsForcedAlignment`).
///
/// Boundaries, all deliberate:
/// - On-device only. `requiresOnDeviceRecognition` is set and a
///   recognizer without on-device support is an error, never a
///   silent fall back to the server recognizer: server recognition
///   sends the audio off the device, stops tasks at about a
///   minute, and is rate-limited per device per day. The on-device
///   model is the system's own — nothing is downloaded by the app —
///   but it may not be installed for a language yet, in which case
///   recognition fails and the caller keeps the original lyrics.
/// - Complete files only. The caller hands over a downloaded or
///   fully cached file; a still-streaming track is never analyzed
///   from its sparse partial cache.
/// - Windowed. A whole song in one request is unreliable even
///   on-device, so the file is exported in overlapping windows
///   (`LyricsForcedAlignment.chunks`) and recognized window by
///   window, sequentially, at utility priority. Playback never
///   waits on any of this.
/// - Authorization is asked once, when the first song actually
///   needs the pass. A refusal is respected: later songs check the
///   status and skip without prompting again.
enum LyricSpeechError: Error, CustomStringConvertible {
    case notAuthorized(SFSpeechRecognizerAuthorizationStatus)
    case recognizerUnavailable(locale: String)
    case onDeviceUnsupported(locale: String)
    case exportFailed(String)
    case recognitionFailed(String)
    case timedOut(chunkStart: TimeInterval)

    var description: String {
        switch self {
        case .notAuthorized(let status):
            return "speech recognition not authorized (status \(status.rawValue))"
        case .recognizerUnavailable(let locale):
            return "no speech recognizer for \(locale), or it is not available"
        case .onDeviceUnsupported(let locale):
            return "on-device speech recognition not supported for \(locale)"
        case .exportFailed(let detail):
            return "audio window export failed: \(detail)"
        case .recognitionFailed(let detail):
            return "speech recognition failed: \(detail)"
        case .timedOut(let chunkStart):
            return "speech recognition timed out at \(Int(chunkStart))s"
        }
    }
}

enum LyricSpeechAligner {
    private static let log = Logger(subsystem: "sb.moe.kumone", category: "lyric-alignment")
    /// One window's recognition budget. On-device recognition of a
    /// 50 s window normally takes seconds; past this the task is
    /// stuck and the pass gives up rather than holding the song.
    private static let chunkTimeout: TimeInterval = 120

    /// Recognize the whole file, returning timed segments in
    /// whole-song time. `contextualStrings` are the known lyric
    /// lines: they bias the recognizer toward the words that are
    /// actually sung, which is most of what makes aligning singing
    /// feasible at all.
    static func transcribe(fileURL: URL, duration: TimeInterval,
                           localeIdentifier: String,
                           contextualStrings: [String]) async throws -> [RecognizedSegment] {
        try await authorize()
        guard let recognizer = SFSpeechRecognizer(
            locale: Locale(identifier: localeIdentifier)),
            recognizer.isAvailable else {
            throw LyricSpeechError.recognizerUnavailable(locale: localeIdentifier)
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw LyricSpeechError.onDeviceUnsupported(locale: localeIdentifier)
        }
        let chunks = LyricsForcedAlignment.chunks(duration: duration)
        guard !chunks.isEmpty else {
            throw LyricSpeechError.recognitionFailed("no audio duration")
        }
        var segments: [RecognizedSegment] = []
        for chunk in chunks {
            try Task.checkCancellation()
            let windowSegments: [RecognizedSegment]
            if chunks.count == 1 {
                windowSegments = try await recognize(
                    url: fileURL, recognizer: recognizer,
                    contextualStrings: contextualStrings, chunk: chunk)
            } else {
                let windowURL = try await exportWindow(
                    of: fileURL, chunk: chunk)
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: windowURL)
                    throw CancellationError()
                }
                do {
                    windowSegments = try await recognize(
                        url: windowURL, recognizer: recognizer,
                        contextualStrings: contextualStrings, chunk: chunk)
                } catch {
                    try? FileManager.default.removeItem(at: windowURL)
                    throw error
                }
                try? FileManager.default.removeItem(at: windowURL)
            }
            // Each window contributes only the middle of its
            // overlap, so a syllable heard by two windows is
            // counted once, from the window that heard it with
            // more context around it.
            segments.append(contentsOf: windowSegments.filter {
                $0.start >= chunk.acceptStart && $0.start < chunk.acceptEnd
            })
        }
        log.notice(
            "Speech pass: \(chunks.count, privacy: .public) window(s), \(segments.count, privacy: .public) segment(s), locale \(localeIdentifier, privacy: .public)")
        return segments.sorted { $0.start < $1.start }
    }

    /// Ask once. `notDetermined` prompts (the system dialog carries
    /// the Info.plist usage text); any settled status is read as-is
    /// and a refusal is never re-prompted.
    private static func authorize() async throws {
        let status = SFSpeechRecognizer.authorizationStatus()
        switch status {
        case .authorized:
            return
        case .notDetermined:
            let decided = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { decided in
                    continuation.resume(returning: decided)
                }
            }
            guard decided == .authorized else {
                throw LyricSpeechError.notAuthorized(decided)
            }
        default:
            throw LyricSpeechError.notAuthorized(status)
        }
    }

    /// Export one window to a temporary m4a the recognizer can
    /// read. The source file is a download or a committed cache
    /// entry in whatever container the source served; the export
    /// normalizes it.
    private static func exportWindow(of fileURL: URL,
                                     chunk: SpeechChunk) async throws -> URL {
        let asset = AVURLAsset(url: fileURL)
        guard let session = AVAssetExportSession(
            asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw LyricSpeechError.exportFailed("no export session")
        }
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lyric-speech-\(UUID().uuidString).m4a")
        session.outputURL = outputURL
        session.outputFileType = .m4a
        session.timeRange = CMTimeRange(
            start: CMTime(seconds: chunk.start, preferredTimescale: 600),
            end: CMTime(seconds: chunk.end, preferredTimescale: 600))
        await withCheckedContinuation { continuation in
            session.exportAsynchronously {
                continuation.resume()
            }
        }
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: outputURL)
            throw LyricSpeechError.exportFailed(
                session.error.map { String(describing: $0) }
                    ?? "status \(session.status.rawValue)")
        }
        return outputURL
    }

    /// One window's recognition. Segment timestamps are relative
    /// to the window; they are shifted to whole-song time here.
    private static func recognize(url: URL, recognizer: SFSpeechRecognizer,
                                  contextualStrings: [String],
                                  chunk: SpeechChunk) async throws -> [RecognizedSegment] {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        request.addsPunctuation = false
        request.contextualStrings = Array(contextualStrings.prefix(100))
        let box = RecognitionBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                box.begin(continuation: continuation)
                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let error {
                        box.finish(.failure(
                            LyricSpeechError.recognitionFailed(
                                String(describing: error))))
                        return
                    }
                    guard let result, result.isFinal else { return }
                    let segments = result.bestTranscription.segments.map {
                        RecognizedSegment(
                            text: $0.substring,
                            start: chunk.start + $0.timestamp,
                            duration: $0.duration)
                    }
                    box.finish(.success(segments))
                }
                box.attach(task: task)
                let timeout = DispatchWorkItem {
                    box.finish(.failure(
                        LyricSpeechError.timedOut(chunkStart: chunk.start)))
                    task.cancel()
                }
                box.attach(timeout: timeout)
                DispatchQueue.global(qos: .utility).asyncAfter(
                    deadline: .now() + chunkTimeout, execute: timeout)
            }
        } onCancel: {
            box.cancel()
        }
    }
}

/// Resume-once plumbing for one recognition task: the result
/// handler, the timeout and task cancellation race, and exactly
/// one of them resumes the continuation.
private final class RecognitionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<[RecognizedSegment], Error>?
    private var task: SFSpeechRecognitionTask?
    private var timeout: DispatchWorkItem?
    private var finished = false
    private var pendingResult: Result<[RecognizedSegment], Error>?

    func begin(continuation: CheckedContinuation<[RecognizedSegment], Error>) {
        lock.lock()
        if finished {
            // Cancellation landed before the continuation existed;
            // resume it now instead of leaving it hanging.
            let pending = pendingResult
            lock.unlock()
            continuation.resume(with: pending ?? .failure(CancellationError()))
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func attach(task: SFSpeechRecognitionTask) {
        lock.lock()
        self.task = task
        let alreadyFinished = finished
        lock.unlock()
        if alreadyFinished { task.cancel() }
    }

    func attach(timeout: DispatchWorkItem) {
        lock.lock()
        self.timeout = timeout
        lock.unlock()
    }

    func finish(_ result: Result<[RecognizedSegment], Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        if continuation == nil { pendingResult = result }
        let continuation = self.continuation
        self.continuation = nil
        let timeout = self.timeout
        self.timeout = nil
        lock.unlock()
        timeout?.cancel()
        continuation?.resume(with: result)
    }

    func cancel() {
        lock.lock()
        let task = self.task
        lock.unlock()
        task?.cancel()
        finish(.failure(CancellationError()))
    }
}
#endif
