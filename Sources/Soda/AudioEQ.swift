import Foundation
import AVFoundation
import MediaToolbox

enum EQPreset: String, CaseIterable, Identifiable {
    case off, pop, rock, jazz, classical, bass, vocal, bright, electronic, acoustic
    var id: String { rawValue }
    var name: String {
        switch self {
        case .off: return "关闭"
        case .bass: return "低音增强"
        case .vocal: return "人声"
        case .bright: return "明亮"
        case .pop: return "流行"
        case .classical: return "古典"
        case .rock: return "摇滚"
        case .jazz: return "爵士"
        case .electronic: return "电子"
        case .acoustic: return "原声"
        }
    }
    // Gains in dB at 60 / 230 / 910 / 3600 / 14000 Hz.
    var gains: [Double] {
        switch self {
        case .off: return [0, 0, 0, 0, 0]
        case .bass: return [6, 4, 0, 0, 0]
        case .vocal: return [-2, 0, 4, 3, 0]
        case .bright: return [0, 0, 1, 4, 6]
        case .pop: return [4, 2, 0, 3, 4]
        case .classical: return [3, 1, 0, 2, 3]
        case .rock: return [5, 3, -1, 3, 5]
        case .jazz: return [3, 2, 2, 2, 3]
        case .electronic: return [6, 3, 0, 2, 5]
        case .acoustic: return [3, 2, 3, 3, 2]
        }
    }
}

/// Gains live in fixed storage written by the main thread and read
/// by the audio render thread: no lock, no allocation, no array
/// rebuild on the realtime path (a lock or allocation there can
/// stall or kill playback mid-song).
final class EQState: @unchecked Sendable {
    static let frequencies: [Double] = [60, 230, 910, 3600, 14000]
    private let gainsPtr = UnsafeMutablePointer<Double>.allocate(capacity: 5)
    private(set) var version = 0

    init() { gainsPtr.initialize(repeating: 0, count: 5) }
    deinit { gainsPtr.deinitialize(count: 5); gainsPtr.deallocate() }

    /// Headroom applied while any band boosts; 1.0 when off so
    /// bypass is truly unity. The render thread ramps toward it
    /// together with the band gains, so toggling never jumps.
    private(set) var makeup = 1.0

    func set(_ preset: EQPreset) {
        for (i, gain) in preset.gains.enumerated() where i < 5 { gainsPtr[i] = gain }
        makeup = preset == .off ? 1.0 : 0.9
        version += 1
    }
    func gain(_ band: Int) -> Double { (0..<5).contains(band) ? gainsPtr[band] : 0 }
}

private struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    mutating func setPeaking(frequency: Double, gainDB: Double, sampleRate: Double) {
        // Above ~45% of the sample rate the peaking section goes
        // unstable (poles leave the unit circle) and the state
        // blows up to NaN; bypass the band instead.
        // Never reset x/y history on a coefficient change:
        // zeroing the state mid-stream is an audible click.
        // Identity coefficients keep tracking the signal, so
        // ramping a band to/from 0 dB stays seamless.
        if abs(gainDB) < 0.01 || sampleRate <= 0 || frequency >= sampleRate * 0.45 {
            b0 = 1; b1 = 0; b2 = 0; a1 = 0; a2 = 0
            return
        }
        let a = pow(10.0, gainDB / 40.0)
        let w = 2.0 * Double.pi * frequency / sampleRate
        let alpha = sin(w) / 2.0 // Q = 1
        let cosw = cos(w)
        let a0 = 1.0 + alpha / a
        b0 = (1.0 + alpha * a) / a0
        b1 = (-2.0 * cosw) / a0
        b2 = (1.0 - alpha * a) / a0
        a1 = (-2.0 * cosw) / a0
        a2 = (1.0 - alpha / a) / a0
    }
    mutating func process(_ x: Double) -> Double {
        var y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        if !y.isFinite {
            x1 = 0; x2 = 0; y1 = 0; y2 = 0
            y = x.isFinite ? x : 0
        }
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }
}

private final class EQTapContext {
    static let maxChannels = 8
    let state: EQState
    var sampleRate = 44100.0
    var isFloat32 = false
    // Preallocated once: the render callback never grows this.
    var channels: [[Biquad]] = (0..<EQTapContext.maxChannels).map { _ in
        EQState.frequencies.map { _ in Biquad() }
    }
    var appliedVersion = -1
    var appliedChannels = 0
    // Smoothed values actually driving the filters. On a preset
    // switch these glide to the new targets over ~60 ms instead
    // of jumping in one buffer, which clicked and felt abrupt.
    var currentGains = [Double](repeating: 0, count: 5)
    var targetGains = [Double](repeating: 0, count: 5)
    var currentMakeup = 1.0
    var targetMakeup = 1.0
    var smoothing = false
    var framesSinceCoeffUpdate = 0
    init(state: EQState) { self.state = state }

    /// Pick up a preset change. First sight (song start) snaps
    /// so playback begins at the chosen preset; later changes
    /// only move the targets and let advanceFrame() glide.
    func refreshTargets(channelCount: Int) {
        let count = min(max(channelCount, 0), Self.maxChannels)
        if appliedChannels != count {
            appliedChannels = count
            writeCoefficients(channelCount: count)
        }
        guard appliedVersion != state.version else { return }
        let first = appliedVersion < 0
        appliedVersion = state.version
        for band in 0..<5 { targetGains[band] = state.gain(band) }
        targetMakeup = state.makeup
        if first {
            for band in 0..<5 { currentGains[band] = targetGains[band] }
            currentMakeup = targetMakeup
            smoothing = false
            writeCoefficients(channelCount: count)
        } else {
            smoothing = true
            framesSinceCoeffUpdate = 0
        }
    }

    func writeCoefficients(channelCount: Int) {
        for ch in 0..<channelCount {
            for band in channels[ch].indices {
                channels[ch][band].setPeaking(frequency: EQState.frequencies[band],
                                               gainDB: currentGains[band], sampleRate: sampleRate)
            }
        }
    }

    /// One frame of the glide. Coefficients are rewritten every
    /// 32 frames (~0.7 ms): per-sample trig would burn the
    /// render thread, and 32-frame steps are inaudible.
    func advanceFrame() {
        guard smoothing else { return }
        let alpha = 1.0 - exp(-1.0 / (0.06 * sampleRate))
        var settled = true
        for band in 0..<5 {
            currentGains[band] += (targetGains[band] - currentGains[band]) * alpha
            if abs(targetGains[band] - currentGains[band]) > 0.01 { settled = false }
        }
        currentMakeup += (targetMakeup - currentMakeup) * alpha
        if abs(targetMakeup - currentMakeup) > 0.001 { settled = false }
        framesSinceCoeffUpdate += 1
        if framesSinceCoeffUpdate >= 32 || settled {
            framesSinceCoeffUpdate = 0
            if settled {
                for band in 0..<5 { currentGains[band] = targetGains[band] }
                currentMakeup = targetMakeup
                smoothing = false
            }
            writeCoefficients(channelCount: appliedChannels)
        }
    }
}

enum AudioEQ {
    static func attach(to item: AVPlayerItem, state: EQState) async {
        guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }
        let context = EQTapContext(state: state)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(context).toOpaque(),
            init: { _, clientInfo, tapStorage in
                tapStorage.pointee = clientInfo
            },
            finalize: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap); if true {
                    Unmanaged<EQTapContext>.fromOpaque(storage).release()
                }
            },
            prepare: { tap, _, format in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let ctx = Unmanaged<EQTapContext>.fromOpaque(storage).takeUnretainedValue()
                ctx.sampleRate = format.pointee.mSampleRate > 0 ? format.pointee.mSampleRate : 44100
                ctx.isFloat32 = (format.pointee.mFormatFlags & AudioFormatFlags(kAudioFormatFlagIsFloat)) != 0
                    && format.pointee.mBitsPerChannel == 32
                ctx.appliedVersion = -1
                ctx.appliedChannels = 0
            },
            unprepare: { _ in },
            process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(
                    tap, numberFrames, bufferListInOut, flagsOut, nil, numberFramesOut)
                guard status == noErr else { return }
                let storage = MTAudioProcessingTapGetStorage(tap)
                let ctx = Unmanaged<EQTapContext>.fromOpaque(storage).takeUnretainedValue()
                guard ctx.isFloat32 else { return }
                let buffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)
                let channelCount = buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
                guard channelCount > 0 else { return }
                ctx.refreshTargets(channelCount: channelCount)
                let produced = max(Int(numberFramesOut.pointee), 0)
                // Frame-outer so the preset glide advances once
                // per frame across every buffer layout.
                var frameLimit = Int.max
                for buffer in buffers where buffer.mNumberChannels > 0 && buffer.mData != nil {
                    let capacity = Int(buffer.mDataByteSize)
                        / (MemoryLayout<Float>.size * Int(buffer.mNumberChannels))
                    frameLimit = min(frameLimit, capacity)
                }
                let frames = min(frameLimit == Int.max ? 0 : frameLimit,
                                 produced > 0 ? produced : frameLimit)
                guard frames > 0 else { return }
                for frame in 0..<frames {
                    ctx.advanceFrame()
                    var channel = 0
                    for bufferIndex in buffers.indices {
                        let buffer = buffers[bufferIndex]
                        let perChannel = Int(buffer.mNumberChannels)
                        defer { channel += perChannel }
                        guard perChannel > 0, let data = buffer.mData,
                              channel + perChannel <= EQTapContext.maxChannels else { continue }
                        let samples = data.assumingMemoryBound(to: Float.self)
                        for offset in 0..<perChannel {
                            let idx = frame * perChannel + offset
                            var value = Double(samples[idx]) * ctx.currentMakeup
                            for band in ctx.channels[channel + offset].indices {
                                value = ctx.channels[channel + offset][band].process(value)
                            }
                            samples[idx] = Float(min(max(value, -1), 1))
                        }
                    }
                }
            })
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault, &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        guard status == noErr, let tap else {
            Unmanaged<EQTapContext>.fromOpaque(callbacks.clientInfo!).release()
            return
        }
        let params = AVMutableAudioMixInputParameters(track: track)
        params.setVolume(1, at: .zero)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        await MainActor.run { item.audioMix = mix }
    }
}
