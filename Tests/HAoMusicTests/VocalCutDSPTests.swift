import AVFoundation
import XCTest

@testable import HAoMusic

/// Vocal-cut DSP: synthetic-buffer unit tests — centered vocal-band
/// content is reduced, side content and out-of-band content pass
/// through, mono is a forced bypass, off is a passthrough. No audio
/// hardware, no network.
final class VocalCutDSPTests: XCTestCase {
    private static let sampleRate = 44_100.0
    private static let framesPerBuffer = 512
    private static let bufferCount = 10

    override func tearDown() {
        EffectsParameterStore.reset()
        super.tearDown()
    }

    // MARK: - Buffer helpers

    /// Owns an AudioBufferList plus its sample storage.
    private final class TestBufferList {
        let pointer: UnsafeMutablePointer<AudioBufferList>
        private var data: [(storage: UnsafeMutablePointer<Float>, count: Int)] = []
        private let raw: UnsafeMutableRawPointer

        init(interleaved samples: [Float], channels: Int) {
            let size = MemoryLayout<AudioBufferList>.size
            raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<AudioBufferList>.alignment)
            pointer = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
            pointer.initialize(to: AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(mNumberChannels: 0, mDataByteSize: 0, mData: nil)))
            let storage = UnsafeMutablePointer<Float>.allocate(capacity: samples.count)
            storage.initialize(from: samples, count: samples.count)
            data.append((storage, samples.count))
            let abl = UnsafeMutableAudioBufferListPointer(pointer)
            abl[0] = AudioBuffer(
                mNumberChannels: UInt32(channels),
                mDataByteSize: UInt32(samples.count * MemoryLayout<Float>.size),
                mData: UnsafeMutableRawPointer(storage))
        }

        init(planar left: [Float], right: [Float]) {
            let size = MemoryLayout<AudioBufferList>.size + MemoryLayout<AudioBuffer>.size
            raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<AudioBufferList>.alignment)
            pointer = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
            pointer.initialize(to: AudioBufferList(
                mNumberBuffers: 2,
                mBuffers: AudioBuffer(mNumberChannels: 0, mDataByteSize: 0, mData: nil)))
            let leftStorage = UnsafeMutablePointer<Float>.allocate(capacity: left.count)
            leftStorage.initialize(from: left, count: left.count)
            let rightStorage = UnsafeMutablePointer<Float>.allocate(capacity: right.count)
            rightStorage.initialize(from: right, count: right.count)
            data.append(contentsOf: [(leftStorage, left.count), (rightStorage, right.count)])
            let abl = UnsafeMutableAudioBufferListPointer(pointer)
            abl[0] = AudioBuffer(
                mNumberChannels: 1,
                mDataByteSize: UInt32(left.count * MemoryLayout<Float>.size),
                mData: UnsafeMutableRawPointer(leftStorage))
            abl[1] = AudioBuffer(
                mNumberChannels: 1,
                mDataByteSize: UInt32(right.count * MemoryLayout<Float>.size),
                mData: UnsafeMutableRawPointer(rightStorage))
        }

        deinit {
            for entry in data {
                entry.storage.deinitialize(count: entry.count)
                entry.storage.deallocate()
            }
            pointer.deinitialize(count: 1)
            raw.deallocate()
        }
    }

    private func stereoFormat(interleaved: Bool, channels: UInt32 = 2) -> AudioStreamBasicDescription {
        var flags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked
        if !interleaved { flags |= kAudioFormatFlagIsNonInterleaved }
        let bytesPerFrame: UInt32 = interleaved ? channels * 4 : 4
        return AudioStreamBasicDescription(
            mSampleRate: Self.sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: flags,
            mBytesPerPacket: bytesPerFrame,
            mFramesPerPacket: 1,
            mBytesPerFrame: bytesPerFrame,
            mChannelsPerFrame: channels,
            mBitsPerChannel: 32,
            mReserved: 0)
    }

    private func sine(frequency: Double, frames: Int, amplitude: Float = 0.5, phase: Double = 0) -> [Float] {
        (0..<frames).map { frame in
            let t = (Double(frame) / Self.sampleRate) * frequency * 2 * Double.pi + phase
            return amplitude * Float(sin(t))
        }
    }

    private func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sum = samples.reduce(0) { $0 + $1 * $1 }
        return sqrt(sum / Float(samples.count))
    }

    private func publish(accompaniment: Bool) {
        EffectsParameterStore.publish(EffectsParameters(
            spatial: .off, reverb: .off,
            accompanimentEnabled: accompaniment, dynamics: .off))
    }

    /// Runs `bufferCount` buffers through the DSP and returns the RMS
    /// ratio of the last buffer against the input.
    private func lastBufferRatio(
        dsp: VocalCutDSP, samples: [Float], channels: Int
    ) -> Float {
        let inputRMS = rms(samples)
        var lastOutput: [Float] = []
        for _ in 0..<Self.bufferCount {
            let list = TestBufferList(interleaved: samples, channels: channels)
            dsp.process(list.pointer, frames: Self.framesPerBuffer)
            let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
            let data = abl[0].mData!.bindMemory(to: Float.self, capacity: samples.count)
            lastOutput = Array(UnsafeBufferPointer(start: data, count: samples.count))
        }
        return rms(lastOutput) / inputRMS
    }

    // MARK: - Tests

    func testCenteredVocalBandIsReduced() {
        publish(accompaniment: true)
        let dsp = VocalCutDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // L = R = 1 kHz sine: pure centered mid, inside the vocal band.
        let tone = sine(frequency: 1_000, frames: Self.framesPerBuffer)
        var samples: [Float] = []
        for value in tone { samples.append(contentsOf: [value, value]) }
        let ratio = lastBufferRatio(dsp: dsp, samples: samples, channels: 2)
        // 70% of the bandpassed mid is removed; ~0.31 remains.
        XCTAssertGreaterThan(ratio, 0.2)
        XCTAssertLessThan(ratio, 0.45)
    }

    func testPlanarCenteredVocalBandIsReduced() {
        publish(accompaniment: true)
        let dsp = VocalCutDSP()
        dsp.configure(format: stereoFormat(interleaved: false))
        let tone = sine(frequency: 1_000, frames: Self.framesPerBuffer)
        // Non-interleaved: the mixer hands the tap planar buffers.
        for _ in 0..<Self.bufferCount {
            let list = TestBufferList(planar: tone, right: tone)
            dsp.process(list.pointer, frames: Self.framesPerBuffer)
        }
        let list = TestBufferList(planar: tone, right: tone)
        dsp.process(list.pointer, frames: Self.framesPerBuffer)
        let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
        let left = abl[0].mData!.bindMemory(to: Float.self, capacity: tone.count)
        let ratio = rms(Array(UnsafeBufferPointer(start: left, count: tone.count))) / rms(tone)
        XCTAssertGreaterThan(ratio, 0.2)
        XCTAssertLessThan(ratio, 0.45)
    }

    func testSideSignalPreserved() {
        publish(accompaniment: true)
        let dsp = VocalCutDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // L = +sine, R = -sine: pure side, mid is zero.
        let tone = sine(frequency: 1_000, frames: Self.framesPerBuffer)
        var samples: [Float] = []
        for value in tone { samples.append(contentsOf: [value, -value]) }
        let ratio = lastBufferRatio(dsp: dsp, samples: samples, channels: 2)
        XCTAssertGreaterThan(ratio, 0.95)
        XCTAssertLessThan(ratio, 1.05)
    }

    func testOutOfBandPreserved() {
        publish(accompaniment: true)
        let dsp = VocalCutDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // 100 Hz centered: below the 300 Hz highpass edge, so the
        // vocal estimate is small and the mid survives.
        let tone = sine(frequency: 100, frames: Self.framesPerBuffer)
        var samples: [Float] = []
        for value in tone { samples.append(contentsOf: [value, value]) }
        let ratio = lastBufferRatio(dsp: dsp, samples: samples, channels: 2)
        XCTAssertGreaterThan(ratio, 0.8)
    }

    func testOffIsPassthrough() {
        publish(accompaniment: false)
        let dsp = VocalCutDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        let tone = sine(frequency: 1_000, frames: Self.framesPerBuffer)
        var samples: [Float] = []
        for value in tone { samples.append(contentsOf: [value, value]) }
        let ratio = lastBufferRatio(dsp: dsp, samples: samples, channels: 2)
        XCTAssertGreaterThan(ratio, 0.95)
        XCTAssertLessThan(ratio, 1.05)
    }

    func testMonoBypass() {
        publish(accompaniment: true)
        let dsp = VocalCutDSP()
        dsp.configure(format: stereoFormat(interleaved: true, channels: 1))
        let tone = sine(frequency: 1_000, frames: Self.framesPerBuffer)
        let ratio = lastBufferRatio(dsp: dsp, samples: tone, channels: 1)
        XCTAssertGreaterThan(ratio, 0.95)
        XCTAssertLessThan(ratio, 1.05)
    }
}
