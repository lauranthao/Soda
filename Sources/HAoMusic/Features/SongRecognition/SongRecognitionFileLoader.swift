#if os(iOS)
@preconcurrency import AVFoundation
import Foundation

/// Upload-a-file recognition failures. Only the messages reach
/// the UI — every case maps to a human Chinese string, never a
/// raw system error.
enum SongRecognitionFileError: LocalizedError {
    case unreadable
    case tooShort
    case silent
    case decodeFailed

    var errorDescription: String? {
        switch self {
        case .unreadable:
            String(localized: "无法读取这个音频文件，请换一个文件再试")
        case .tooShort:
            String(localized: "音频太短，至少需要 3 秒")
        case .silent:
            String(localized: "这段音频太安静，识别不到歌曲")
        case .decodeFailed:
            String(localized: "这个音频格式暂时无法识别，请换一个文件再试")
        }
    }
}

/// Which 3-second windows of an uploaded file get fingerprinted.
///
/// A short clip is tried from the start, window by window, like
/// the microphone capture. A full song is sampled across its
/// length instead: the intro is often silence or a fade, and
/// trying only the first fifteen seconds would miss the song
/// entirely. At most five windows either way — the same attempt
/// budget the microphone path spends.
nonisolated enum SongRecognitionFilePlan {
    static let maximumWindows = 5

    static func windowStarts(duration: TimeInterval) -> [TimeInterval] {
        let window = TimeInterval(SongRecognitionAudioProcessing.windowSeconds)
        guard duration.isFinite, duration >= window else { return [] }
        if duration <= window * Double(maximumWindows) {
            var starts: [TimeInterval] = []
            var start: TimeInterval = 0
            while start + window <= duration, starts.count < maximumWindows {
                starts.append(start)
                start += window
            }
            return starts
        }
        let fractions = [0.08, 0.25, 0.42, 0.59, 0.76]
        return fractions.map { min($0 * duration, duration - window) }
    }
}

/// Decodes an uploaded audio file into the same normalised
/// 8 kHz mono 3-second windows the microphone path produces, so
/// both engines see exactly the shape they already handle.
///
/// Only the planned windows are decoded — a long file is seeked,
/// never read whole. Decoding runs wherever the caller puts it
/// (the store uses a detached task); nothing here touches the
/// audio session, so recognition from a file never interrupts
/// playback.
nonisolated enum SongRecognitionFileLoader {
    static let fingerprintSampleRate = 8_000.0
    /// Below this RMS a window is silence for fingerprint
    /// purposes; querying it would only spend an attempt.
    static let silenceRMS: Float = 0.0001

    static func windows(from url: URL) throws -> [[Float]] {
        // The picker hands over a security-scoped URL read in
        // place, so a large file never lands in the sandbox
        // just to fingerprint fifteen seconds.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw SongRecognitionFileError.unreadable
        }
        let sampleRate = file.processingFormat.sampleRate
        guard sampleRate > 0, file.length > 0 else {
            throw SongRecognitionFileError.unreadable
        }
        let duration = Double(file.length) / sampleRate
        let starts = SongRecognitionFilePlan.windowStarts(duration: duration)
        guard !starts.isEmpty else {
            throw SongRecognitionFileError.tooShort
        }

        var windows: [[Float]] = []
        for start in starts {
            let samples = try decodeWindow(file: file, start: start)
            guard rms(of: samples) >= silenceRMS else { continue }
            windows.append(SongRecognitionAudioProcessing.normalized(samples))
        }
        guard !windows.isEmpty else {
            throw SongRecognitionFileError.silent
        }
        return windows
    }

    private static func rms(of samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sumSquares: Float = 0
        for sample in samples { sumSquares += sample * sample }
        return (sumSquares / Float(samples.count)).squareRoot()
    }

    /// One window: seek, read three seconds in the file's own
    /// format, convert to 8 kHz mono float.
    private static func decodeWindow(file: AVAudioFile, start: TimeInterval) throws -> [Float] {
        let sourceFormat = file.processingFormat
        let windowSeconds = TimeInterval(SongRecognitionAudioProcessing.windowSeconds)
        let frameCount = AVAudioFrameCount((windowSeconds * sourceFormat.sampleRate).rounded())
        guard frameCount > 0,
              let inputBuffer = AVAudioPCMBuffer(
                pcmFormat: sourceFormat, frameCapacity: frameCount)
        else {
            throw SongRecognitionFileError.decodeFailed
        }

        file.framePosition = AVAudioFramePosition(
            (start * sourceFormat.sampleRate).rounded())
        do {
            // read(into:frameCount:) may return short at the end
            // of the file; keep reading until the window is full
            // or the file runs out.
            while inputBuffer.frameLength < frameCount {
                let before = inputBuffer.frameLength
                try file.read(
                    into: inputBuffer,
                    frameCount: frameCount - inputBuffer.frameLength)
                if inputBuffer.frameLength == before { break }
            }
        } catch {
            throw SongRecognitionFileError.decodeFailed
        }
        guard inputBuffer.frameLength > 0 else {
            throw SongRecognitionFileError.decodeFailed
        }

        guard let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: fingerprintSampleRate,
                channels: 1,
                interleaved: false),
              let converter = AVAudioConverter(from: sourceFormat, to: targetFormat)
        else {
            throw SongRecognitionFileError.decodeFailed
        }
        let targetFrameCount = Int(windowSeconds * fingerprintSampleRate)
        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: AVAudioFrameCount(targetFrameCount + 32))
        else {
            throw SongRecognitionFileError.decodeFailed
        }
        converter.primeMethod = .none
        var suppliedInput = false
        var conversionError: NSError?
        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, inputStatus in
            if suppliedInput {
                inputStatus.pointee = .endOfStream
                return nil
            }
            suppliedInput = true
            inputStatus.pointee = .haveData
            return inputBuffer
        }
        guard status != .error, conversionError == nil,
              let channel = outputBuffer.floatChannelData?[0]
        else {
            throw SongRecognitionFileError.decodeFailed
        }
        let decoded = Array(UnsafeBufferPointer(
            start: channel, count: Int(outputBuffer.frameLength)))
        // Exactly one window, padded with silence when the file
        // ended inside it — the engines take a fixed 3 seconds.
        if decoded.count >= targetFrameCount {
            return Array(decoded.prefix(targetFrameCount))
        }
        return decoded + [Float](
            repeating: 0, count: targetFrameCount - decoded.count)
    }
}
#endif
