#if os(iOS)
@preconcurrency import AVFoundation
import Foundation

/// The captured audio handed to the fingerprint step: 8 kHz mono
/// samples, how many seconds they cover, and whether the recording
/// limit was reached.
nonisolated struct SongRecognitionAudioSnapshot: Sendable {
    let samples: [Float]
    let duration: Int
    let totalDuration: Int
    let reachedLimit: Bool
}

nonisolated struct SongRecognitionRawAudioSnapshot: Sendable {
    let samples: [Float]
    let totalFrameCount: Int64
    let reachedLimit: Bool
}

/// Ring buffer for the mic tap.
/// The tap appends on a realtime thread, so every write is locked.
/// Multi-channel input is mixed down to mono; the buffer keeps only
/// the newest `retainedFrameCount` frames, and `append` returns true
/// exactly once when `stoppingFrameCount` is reached, so the recorder
/// can stop the engine from the tap.
nonisolated final class SongRecognitionSampleBuffer: @unchecked Sendable {
    private let retainedFrameCount: Int
    private let stoppingFrameCount: Int64?
    private let lock = NSLock()
    private var storage: [Float]
    private var writeIndex = 0
    private var storedFrameCount = 0
    private var totalFrameCount: Int64 = 0
    private var didSignalLimit = false

    init(
        retainedFrameCount: Int,
        stoppingFrameCount: Int?
    ) {
        self.retainedFrameCount = retainedFrameCount
        self.stoppingFrameCount = stoppingFrameCount.map(Int64.init)
        storage = Array(
            repeating: 0,
            count: retainedFrameCount
        )
    }

    /// Returns `true` once, when the configured recording limit is reached.
    func append(_ buffer: AVAudioPCMBuffer) -> Bool {
        lock.withLock {
            guard retainedFrameCount > 0,
                  let channelData = buffer.floatChannelData else {
                return false
            }

            let availableFrameCount = Int(buffer.frameLength)
            let framesToCopy: Int
            if let stoppingFrameCount {
                let remainingFrameCount = max(
                    stoppingFrameCount - totalFrameCount,
                    0
                )
                framesToCopy = min(
                    availableFrameCount,
                    Int(remainingFrameCount)
                )
            } else {
                framesToCopy = availableFrameCount
            }
            guard framesToCopy > 0 else { return false }

            let channelCount = Int(buffer.format.channelCount)
            guard channelCount > 0 else { return false }

            for frame in 0..<framesToCopy {
                let sample: Float
                if channelCount == 1 {
                    sample = channelData[0][frame]
                } else {
                    var mixedSample: Float = 0
                    for channel in 0..<channelCount {
                        mixedSample += buffer.format.isInterleaved
                            ? channelData[0][frame * channelCount + channel]
                            : channelData[channel][frame]
                    }
                    sample = mixedSample / Float(channelCount)
                }

                storage[writeIndex] = sample
                writeIndex += 1
                if writeIndex == retainedFrameCount {
                    writeIndex = 0
                }
                storedFrameCount = min(
                    storedFrameCount + 1,
                    retainedFrameCount
                )
            }
            totalFrameCount += Int64(framesToCopy)

            guard let stoppingFrameCount,
                  totalFrameCount == stoppingFrameCount,
                  !didSignalLimit else {
                return false
            }
            didSignalLimit = true
            return true
        }
    }

    func snapshot() -> SongRecognitionRawAudioSnapshot {
        lock.withLock {
            let samples: [Float]
            if storedFrameCount < retainedFrameCount {
                samples = Array(storage.prefix(storedFrameCount))
            } else {
                samples =
                    Array(storage[writeIndex...])
                    + Array(storage[..<writeIndex])
            }
            return SongRecognitionRawAudioSnapshot(
                samples: samples,
                totalFrameCount: totalFrameCount,
                reachedLimit:
                    stoppingFrameCount == totalFrameCount
            )
        }
    }
}

/// Pure audio shaping for the two recognition engines.
///
/// The mic session runs in measurement mode, which disables the
/// system automatic gain: a song playing across the room arrives
/// far below the level either fingerprint expects, and both
/// engines answer no-match. Every query window is therefore RMS
/// normalised to a standard loudness before it is fingerprinted
/// or sent, with the gain capped so near-silence is not blown up
/// into noise and a peak ceiling so loud passages do not clip.
///
/// Queries use fixed 3-second windows instead of one fingerprint
/// over the whole capture: a long single fingerprint drifts with
/// any offset, while each fresh 3s window is an independent
/// chance to hit, and the engines run in parallel per window.
nonisolated enum SongRecognitionAudioProcessing {
    static let windowSeconds = 3
    static let targetRMS: Float = 0.18
    static let maximumGain: Float = 12
    static let peakCeiling: Float = 0.98

    /// RMS-normalises one window. Silence (or near-silence below
    /// the gain cap's reach) keeps its shape; nothing is invented.
    static func normalized(_ samples: [Float]) -> [Float] {
        guard !samples.isEmpty else { return samples }
        var sumSquares: Float = 0
        var peak: Float = 0
        for sample in samples {
            sumSquares += sample * sample
            peak = max(peak, abs(sample))
        }
        let rms = (sumSquares / Float(samples.count)).squareRoot()
        guard rms > 0.0001, peak > 0 else { return samples }
        var gain = min(targetRMS / rms, maximumGain)
        if peak * gain > peakCeiling {
            gain = peakCeiling / peak
        }
        guard gain != 1 else { return samples }
        return samples.map { $0 * gain }
    }

    /// Splits 8 kHz capture into whole 3-second windows, each
    /// normalised. A trailing partial window is dropped: the next
    /// round re-snapshots with more audio and forms it then.
    static func windows(
        from samples: [Float],
        sampleRate: Int = 8_000
    ) -> [[Float]] {
        let windowCount = sampleRate * windowSeconds
        guard windowCount > 0, samples.count >= windowCount else {
            return []
        }
        return stride(from: 0, to: samples.count - windowCount + 1, by: windowCount)
            .map { normalized(Array(samples[$0..<$0 + windowCount])) }
    }

    /// 16-bit little-endian PCM, the wire format the Kugou
    /// fingerprint gateway takes.
    static func pcm16Data(from samples: [Float]) -> Data {
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            let clamped = max(-1, min(1, sample))
            let value = Int16((clamped * 32_767).rounded())
            data.append(UInt8(truncatingIfNeeded: value))
            data.append(UInt8(truncatingIfNeeded: value >> 8))
        }
        return data
    }
}
#endif
