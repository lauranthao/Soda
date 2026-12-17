#if os(iOS)
@preconcurrency import AVFoundation
import Foundation

/// Recording failures for the mic path. Only the messages reach the
/// UI — every case maps to a human Chinese string, never a raw
/// system error.
enum SongRecognitionRecordingError: LocalizedError {
    case microphoneUnavailable
    case recordingFailed
    case recordingTimedOut
    case conversionFailed

    var errorDescription: String? {
        switch self {
        case .microphoneUnavailable:
            String(localized: "麦克风不可用")
        case .recordingFailed:
            String(localized: "录音失败，请再试一次")
        case .recordingTimedOut:
            String(localized: "录音超时，请再试一次")
        case .conversionFailed:
            String(localized: "识别失败，请再试一次")
        }
    }
}

/// Mic capture for song recognition (microphone path only).
///
/// The store owns the permission flow (its 267dfa3 flow, iOS 16
/// fallback included); this recorder only runs the capture: session,
/// fresh engine, tap into the ring buffer. System/app-audio
/// capture is not included — it needs iOS 27 ScreenCaptureKit and a
/// WebKit runtime, and HAo only recognizes from the mic.
///
/// Session config: a one-shot records only (.record,
/// Bluetooth HFP); only continuous capture uses .playAndRecord with
/// the speaker default. The old config (.playAndRecord always,
/// 57e62c4) fought the player's session on the capture path — the
/// playback side is protected by the store's restore on stop
/// (438949a), not by the capture category. The format is still read
/// after the session is active (57e62c4): reading it first returns
/// a 0 Hz format and fails every start.
@MainActor
final class SongRecognitionAudioRecorder {
    static let fingerprintSampleRate = 8_000.0

    private var engine: AVAudioEngine?
    private var sampleBuffer: SongRecognitionSampleBuffer?
    private var sourceSampleRate = 0.0
    private var isTapInstalled = false
    private var isSessionActive = false

    func start(maximumDuration: Int?) throws {
        stop()
        resetCapture()

        if let maximumDuration,
           maximumDuration <= 0 {
            throw SongRecognitionRecordingError.conversionFailed
        }

        let session = AVAudioSession.sharedInstance()
        do {
            // The category, picked by duration: a one-shot
            // (maximumDuration set) records only — .record with
            // Bluetooth HFP. Only continuous capture (no limit) uses
            // .playAndRecord with the speaker default. HAo always used
            // .playAndRecord here, which fights the player's session
            // and output routing on the capture path; the playback
            // side is protected by the store's restore on stop
            // (438949a), not by the capture category.
            let category: AVAudioSession.Category =
                maximumDuration == nil ? .playAndRecord : .record
            let options: AVAudioSession.CategoryOptions =
                maximumDuration == nil
                ? [.allowBluetoothHFP, .defaultToSpeaker]
                : [.allowBluetoothHFP]
            try session.setCategory(
                category,
                mode: .measurement,
                options: options
            )
            try session.setActive(true)
            isSessionActive = true
        } catch {
            throw SongRecognitionRecordingError.recordingFailed
        }

        let recordingEngine = AVAudioEngine()
        let inputNode = recordingEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0,
              inputFormat.channelCount > 0,
              inputFormat.commonFormat == .pcmFormatFloat32 else {
            stopAudioSession()
            throw SongRecognitionRecordingError.microphoneUnavailable
        }

        let recordingBuffer = makeSampleBuffer(
            sampleRate: inputFormat.sampleRate,
            maximumDuration: maximumDuration
        )

        engine = recordingEngine

        inputNode.installTap(
            onBus: 0,
            bufferSize: 2_048,
            format: inputFormat
        ) { [weak self] buffer, _ in
            guard recordingBuffer.append(buffer) else { return }
            Task { @MainActor [weak self] in
                guard let self,
                      sampleBuffer === recordingBuffer else {
                    return
                }
                stopEngine()
                stopAudioSession()
            }
        }
        isTapInstalled = true

        do {
            recordingEngine.prepare()
            try recordingEngine.start()
        } catch {
            stop()
            resetCapture()
            throw SongRecognitionRecordingError.recordingFailed
        }
    }

    func snapshot() throws -> SongRecognitionAudioSnapshot? {
        guard let sampleBuffer,
              sourceSampleRate > 0 else {
            return nil
        }

        let rawSnapshot = sampleBuffer.snapshot()
        let availableDuration = Int(
            Double(rawSnapshot.samples.count)
                / sourceSampleRate
        )
        let totalDuration = Int(
            Double(rawSnapshot.totalFrameCount)
                / sourceSampleRate
        )
        guard availableDuration > 0 else { return nil }

        let sourceFrameCount = min(
            rawSnapshot.samples.count,
            Int(
                (Double(availableDuration) * sourceSampleRate)
                    .rounded(.down)
            )
        )
        let sourceSamples = Array(
            rawSnapshot.samples.suffix(sourceFrameCount)
        )
        let targetFrameCount =
            availableDuration * Int(Self.fingerprintSampleRate)

        return SongRecognitionAudioSnapshot(
            samples: try resample(
                sourceSamples,
                sourceSampleRate: sourceSampleRate,
                targetFrameCount: targetFrameCount
            ),
            duration: availableDuration,
            totalDuration: totalDuration,
            reachedLimit: rawSnapshot.reachedLimit
        )
    }

    func cancel() {
        stop()
    }

    func stop() {
        stopEngine()
        stopAudioSession()
    }

    private func stopEngine() {
        guard let engine else { return }
        if isTapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }
        engine.stop()
        self.engine = nil
    }

    private func stopAudioSession() {
        guard isSessionActive else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(
            false,
            options: .notifyOthersOnDeactivation
        )
        isSessionActive = false
    }

    private func resetCapture() {
        sampleBuffer = nil
        sourceSampleRate = 0
    }

    private func makeSampleBuffer(sampleRate: Double, maximumDuration: Int?) -> SongRecognitionSampleBuffer {
        let duration = maximumDuration ?? 9
        let buffer = SongRecognitionSampleBuffer(
            retainedFrameCount: Int((Double(duration) * sampleRate).rounded(.up)),
            stoppingFrameCount: maximumDuration.map { Int((Double($0) * sampleRate).rounded(.up)) }
        )
        sourceSampleRate = sampleRate
        sampleBuffer = buffer
        return buffer
    }

    private func resample(
        _ samples: [Float],
        sourceSampleRate: Double,
        targetFrameCount: Int
    ) throws -> [Float] {
        guard !samples.isEmpty,
              targetFrameCount > 0 else {
            throw SongRecognitionRecordingError.conversionFailed
        }

        if sourceSampleRate == Self.fingerprintSampleRate {
            return normalizedFrameCount(
                samples,
                targetFrameCount: targetFrameCount
            )
        }

        guard let sourceFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sourceSampleRate,
            channels: 1,
            interleaved: false
        ),
        let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.fingerprintSampleRate,
            channels: 1,
            interleaved: false
        ),
        let inputBuffer = AVAudioPCMBuffer(
            pcmFormat: sourceFormat,
            frameCapacity: AVAudioFrameCount(samples.count)
        ),
        let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: AVAudioFrameCount(targetFrameCount + 32)
        ),
        let inputChannel = inputBuffer.floatChannelData?[0],
        let converter = AVAudioConverter(
            from: sourceFormat,
            to: targetFormat
        ) else {
            throw SongRecognitionRecordingError.conversionFailed
        }

        samples.withUnsafeBufferPointer { source in
            guard let baseAddress = source.baseAddress else { return }
            inputChannel.update(
                from: baseAddress,
                count: samples.count
            )
        }
        inputBuffer.frameLength = AVAudioFrameCount(samples.count)
        converter.primeMethod = .none

        var suppliedInput = false
        var conversionError: NSError?
        let status = converter.convert(
            to: outputBuffer,
            error: &conversionError
        ) { _, inputStatus in
            if suppliedInput {
                inputStatus.pointee = .endOfStream
                return nil
            }
            suppliedInput = true
            inputStatus.pointee = .haveData
            return inputBuffer
        }

        guard status != .error,
              conversionError == nil,
              let outputChannel = outputBuffer.floatChannelData?[0] else {
            throw SongRecognitionRecordingError.conversionFailed
        }

        let output = Array(
            UnsafeBufferPointer(
                start: outputChannel,
                count: Int(outputBuffer.frameLength)
            )
        )
        return normalizedFrameCount(
            output,
            targetFrameCount: targetFrameCount
        )
    }

    private func normalizedFrameCount(
        _ samples: [Float],
        targetFrameCount: Int
    ) -> [Float] {
        if samples.count >= targetFrameCount {
            return Array(samples.prefix(targetFrameCount))
        }
        return samples + Array(
            repeating: 0,
            count: targetFrameCount - samples.count
        )
    }
}
#endif
