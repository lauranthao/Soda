import AVFoundation
import XCTest

@testable import HAoMusic

/// Stereo widener DSP: synthetic-buffer unit tests — the mid is
/// pulled back to 0.9x, the side above 150 Hz is lifted to 1.4x,
/// the bass side is removed (mono bass), mono is a forced bypass,
/// off is a passthrough. No audio hardware, no network.
final class StereoWidenerDSPTests: XCTestCase {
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

    private func sine(frequency: Double, frames: Int, amplitude: Float = 0.5) -> [Float] {
        (0..<frames).map { frame in
            let t = (Double(frame) / Self.sampleRate) * frequency * 2 * Double.pi
            return amplitude * Float(sin(t))
        }
    }

    private func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sum = samples.reduce(0) { $0 + $1 * $1 }
        return sqrt(sum / Float(samples.count))
    }

    private func publish(spatial: SpatialEffect) {
        EffectsParameterStore.publish(EffectsParameters(
            spatial: spatial, reverb: .off,
            accompanimentEnabled: false, dynamics: .off))
    }

    /// Runs `bufferCount` buffers through the DSP and returns the RMS
    /// ratio of the last buffer's left channel against the input.
    /// `stereoSamples` is one continuous signal, `bufferCount` buffers
    /// long — reusing the same short buffer would restart the sine
    /// every buffer, and the restart step passes the highpass and
    /// swamps the attenuated bass.
    private func lastBufferLeftRatio(
        dsp: StereoWidenerDSP, stereoSamples: [Float], channels: Int
    ) -> Float {
        let inputRMS = rms(stereoSamples)
        var lastLeft: [Float] = []
        for bufferIndex in 0..<Self.bufferCount {
            let start = bufferIndex * Self.framesPerBuffer * channels
            let end = start + Self.framesPerBuffer * channels
            let slice = Array(stereoSamples[start..<end])
            let list = TestBufferList(interleaved: slice, channels: channels)
            dsp.process(list.pointer, frames: Self.framesPerBuffer)
            let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
            let data = abl[0].mData!.bindMemory(to: Float.self, capacity: slice.count)
            let all = Array(UnsafeBufferPointer(start: data, count: slice.count))
            lastLeft = stride(from: 0, to: all.count, by: channels).map { all[$0] }
        }
        return rms(lastLeft) / inputRMS
    }

    /// A continuous stereo signal, `bufferCount` buffers long.
    private func stereoTone(frequency: Double, rightSign: Float) -> [Float] {
        let tone = sine(frequency: frequency, frames: Self.framesPerBuffer * Self.bufferCount)
        var samples: [Float] = []
        for value in tone { samples.append(contentsOf: [value, rightSign * value]) }
        return samples
    }

    // MARK: - Tests

    func testMidIsPulledBack() {
        publish(spatial: .widener)
        let dsp = StereoWidenerDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // L = R = 1 kHz sine: pure mid. Mid gain is 0.9.
        let samples = stereoTone(frequency: 1_000, rightSign: 1)
        let ratio = lastBufferLeftRatio(dsp: dsp, stereoSamples: samples, channels: 2)
        XCTAssertGreaterThan(ratio, 0.85)
        XCTAssertLessThan(ratio, 0.95)
    }

    func testSideIsLifted() {
        publish(spatial: .widener)
        let dsp = StereoWidenerDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // L = +sine, R = -sine: pure side at 1 kHz, above the bass
        // cutoff. Side gain is 1.4.
        let samples = stereoTone(frequency: 1_000, rightSign: -1)
        let ratio = lastBufferLeftRatio(dsp: dsp, stereoSamples: samples, channels: 2)
        XCTAssertGreaterThan(ratio, 1.35)
        XCTAssertLessThan(ratio, 1.45)
    }

    func testPlanarSideIsLifted() {
        publish(spatial: .widener)
        let dsp = StereoWidenerDSP()
        dsp.configure(format: stereoFormat(interleaved: false))
        // Non-interleaved: the mixer hands the tap planar buffers.
        // One continuous tone, sliced per buffer.
        let tone = sine(frequency: 1_000, frames: Self.framesPerBuffer * Self.bufferCount)
        var lastLeft: [Float] = []
        for bufferIndex in 0..<Self.bufferCount {
            let start = bufferIndex * Self.framesPerBuffer
            let end = start + Self.framesPerBuffer
            let left = Array(tone[start..<end])
            let right = left.map { -$0 }
            let list = TestBufferList(planar: left, right: right)
            dsp.process(list.pointer, frames: Self.framesPerBuffer)
            let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
            let data = abl[0].mData!.bindMemory(to: Float.self, capacity: left.count)
            lastLeft = Array(UnsafeBufferPointer(start: data, count: left.count))
        }
        let ratio = rms(lastLeft) / rms(tone)
        XCTAssertGreaterThan(ratio, 1.35)
        XCTAssertLessThan(ratio, 1.45)
    }

    func testBassSideIsRemoved() {
        publish(spatial: .widener)
        let dsp = StereoWidenerDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // L = +sine, R = -sine at 50 Hz: pure side well below the
        // 150 Hz cutoff, where the second-order highpass passes
        // about a tenth. The bass stays mono, so the side is removed.
        let samples = stereoTone(frequency: 50, rightSign: -1)
        let ratio = lastBufferLeftRatio(dsp: dsp, stereoSamples: samples, channels: 2)
        XCTAssertLessThan(ratio, 0.2)
    }

    func testOffIsPassthrough() {
        publish(spatial: .off)
        let dsp = StereoWidenerDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        let samples = stereoTone(frequency: 1_000, rightSign: -1)
        let ratio = lastBufferLeftRatio(dsp: dsp, stereoSamples: samples, channels: 2)
        XCTAssertGreaterThan(ratio, 0.95)
        XCTAssertLessThan(ratio, 1.05)
    }

    func testMonoBypass() {
        publish(spatial: .widener)
        let dsp = StereoWidenerDSP()
        dsp.configure(format: stereoFormat(interleaved: true, channels: 1))
        let tone = sine(frequency: 1_000, frames: Self.framesPerBuffer * Self.bufferCount)
        let ratio = lastBufferLeftRatio(dsp: dsp, stereoSamples: tone, channels: 1)
        XCTAssertGreaterThan(ratio, 0.95)
        XCTAssertLessThan(ratio, 1.05)
    }
}
