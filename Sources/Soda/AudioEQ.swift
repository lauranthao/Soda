import Foundation
import AVFoundation
import MediaToolbox

enum EQPreset: String, CaseIterable, Identifiable {
    case off, bass, vocal, bright, pop, classical
    var id: String { rawValue }
    var name: String {
        switch self {
        case .off: return "关闭"
        case .bass: return "低音增强"
        case .vocal: return "人声"
        case .bright: return "明亮"
        case .pop: return "流行"
        case .classical: return "古典"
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
        }
    }
}

final class EQState: @unchecked Sendable {
    static let frequencies: [Double] = [60, 230, 910, 3600, 14000]
    private let lock = NSLock()
    private var gains: [Double] = EQPreset.off.gains
    private(set) var version = 0

    func set(_ preset: EQPreset) {
        lock.lock(); gains = preset.gains; version += 1; lock.unlock()
    }
    func snapshot() -> (gains: [Double], version: Int) {
        lock.lock(); defer { lock.unlock() }
        return (gains, version)
    }
}

private struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    mutating func setPeaking(frequency: Double, gainDB: Double, sampleRate: Double) {
        if abs(gainDB) < 0.01 { b0 = 1; b1 = 0; b2 = 0; a1 = 0; a2 = 0; return }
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
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }
}

private final class EQTapContext {
    let state: EQState
    var sampleRate = 44100.0
    var isFloat = false
    var channels: [[Biquad]] = []
    var appliedVersion = -1
    init(state: EQState) { self.state = state }

    func refreshCoefficients(channelCount: Int) {
        let snap = state.snapshot()
        if channels.count != channelCount {
            channels = (0..<channelCount).map { _ in EQState.frequencies.map { _ in Biquad() } }
            appliedVersion = -1
        }
        guard appliedVersion != snap.version else { return }
        appliedVersion = snap.version
        for ch in channels.indices {
            for band in channels[ch].indices {
                channels[ch][band].setPeaking(frequency: EQState.frequencies[band],
                                               gainDB: snap.gains[band], sampleRate: sampleRate)
            }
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
                if let storage = MTAudioProcessingTapGetStorage(tap) {
                    Unmanaged<EQTapContext>.fromOpaque(storage).release()
                }
            },
            prepare: { tap, _, format in
                guard let storage = MTAudioProcessingTapGetStorage(tap) else { return }
                let ctx = Unmanaged<EQTapContext>.fromOpaque(storage).takeUnretainedValue()
                ctx.sampleRate = format.pointee.mSampleRate > 0 ? format.pointee.mSampleRate : 44100
                ctx.isFloat = (format.pointee.mFormatFlags & AudioFormatFlags(kAudioFormatFlagIsFloat)) != 0
                ctx.appliedVersion = -1
            },
            unprepare: { _ in },
            process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(
                    tap, numberFrames, bufferListInOut, flagsOut, nil, numberFramesOut)
                guard status == noErr,
                      let storage = MTAudioProcessingTapGetStorage(tap) else { return }
                let ctx = Unmanaged<EQTapContext>.fromOpaque(storage).takeUnretainedValue()
                guard ctx.isFloat else { return }
                let buffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)
                let channelCount = buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
                guard channelCount > 0 else { return }
                ctx.refreshCoefficients(channelCount: channelCount)
                var channel = 0
                for bufferIndex in buffers.indices {
                    let buffer = buffers[bufferIndex]
                    guard let data = buffer.mData else { channel += Int(buffer.mNumberChannels); continue }
                    let samples = data.assumingMemoryBound(to: Float.self)
                    let perChannel = Int(buffer.mNumberChannels)
                    let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * max(perChannel, 1))
                    for frame in 0..<frames {
                        for offset in 0..<perChannel {
                            let idx = frame * perChannel + offset
                            var value = Double(samples[idx]) * 0.9
                            for band in ctx.channels[channel + offset].indices {
                                value = ctx.channels[channel + offset][band].process(value)
                            }
                            samples[idx] = Float(min(max(value, -1), 1))
                        }
                    }
                    channel += perChannel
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
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        await MainActor.run { item.audioMix = mix }
    }
}
