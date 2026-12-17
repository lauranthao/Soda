import AVFoundation
import XCTest

@testable import HAoMusic

/// 8D orbit DSP: synthetic-buffer unit tests — the balance swings
/// with the 0.08 Hz oscillator, the delay lands where the oscillator
/// puts it, the phase resets on configure, off is a passthrough,
/// mono is a forced bypass. No audio hardware, no network.
final class Orbit8DDSPTests: XCTestCase {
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

    /// Runs `buffers` buffers of one continuous stereo signal
    /// through the DSP and returns the last buffer's channels.
    private func lastBufferChannels(
        dsp: Orbit8DDSP, stereoSamples: [Float], channels: Int, buffers: Int
    ) -> (left: [Float], right: [Float]) {
        var lastLeft: [Float] = []
        var lastRight: [Float] = []
        for bufferIndex in 0..<buffers {
            let start = bufferIndex * Self.framesPerBuffer * channels
            let end = start + Self.framesPerBuffer * channels
            let slice = Array(stereoSamples[start..<end])
            let list = TestBufferList(interleaved: slice, channels: channels)
            dsp.process(list.pointer, frames: Self.framesPerBuffer)
            let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
            let data = abl[0].mData!.bindMemory(to: Float.self, capacity: slice.count)
            let all = Array(UnsafeBufferPointer(start: data, count: slice.count))
            lastLeft = stride(from: 0, to: all.count, by: channels).map { all[$0] }
            lastRight = stride(from: 1, to: all.count, by: channels).map { all[$0] }
        }
        return (lastLeft, lastRight)
    }

    /// A continuous stereo tone, `buffers` buffers long.
    private func stereoTone(frequency: Double, buffers: Int) -> [Float] {
        let tone = sine(frequency: frequency, frames: Self.framesPerBuffer * buffers)
        var samples: [Float] = []
        for value in tone { samples.append(contentsOf: [value, value]) }
        return samples
    }

    // MARK: - Tests

    func testBalanceSwingsWithOscillator() {
        publish(spatial: .orbit8d)
        let dsp = Orbit8DDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // L = R = 1 kHz sine. After a quarter revolution (~3.1 s)
        // the image is hard right: left gain 0.7, right gain 1.3,
        // so the left/right RMS ratio is about 0.54.
        let buffers = 270
        let samples = stereoTone(frequency: 1_000, buffers: buffers)
        let (left, right) = lastBufferChannels(dsp: dsp, stereoSamples: samples, channels: 2, buffers: buffers)
        let ratio = rms(left) / rms(right)
        XCTAssertGreaterThan(ratio, 0.45)
        XCTAssertLessThan(ratio, 0.65)
    }

    func testPlanarBalanceSwings() {
        publish(spatial: .orbit8d)
        let dsp = Orbit8DDSP()
        dsp.configure(format: stereoFormat(interleaved: false))
        // Non-interleaved: the mixer hands the tap planar buffers.
        let buffers = 270
        let tone = sine(frequency: 1_000, frames: Self.framesPerBuffer * buffers)
        var lastLeft: [Float] = []
        var lastRight: [Float] = []
        for bufferIndex in 0..<buffers {
            let start = bufferIndex * Self.framesPerBuffer
            let end = start + Self.framesPerBuffer
            let left = Array(tone[start..<end])
            let right = Array(tone[start..<end])
            let list = TestBufferList(planar: left, right: right)
            dsp.process(list.pointer, frames: Self.framesPerBuffer)
            let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
            let leftData = abl[0].mData!.bindMemory(to: Float.self, capacity: left.count)
            let rightData = abl[1].mData!.bindMemory(to: Float.self, capacity: right.count)
            lastLeft = Array(UnsafeBufferPointer(start: leftData, count: left.count))
            lastRight = Array(UnsafeBufferPointer(start: rightData, count: right.count))
        }
        let ratio = rms(lastLeft) / rms(lastRight)
        XCTAssertGreaterThan(ratio, 0.45)
        XCTAssertLessThan(ratio, 0.65)
    }

    func testDelayAtStart() {
        publish(spatial: .orbit8d)
        let dsp = Orbit8DDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // One impulse in the left channel at frame 0. At phase 0
        // the delay is 0.3 ms (13.23 samples), so the left output is
        // silent until frame 13, where the interpolated impulse lands.
        var samples = [Float](repeating: 0, count: Self.framesPerBuffer * 2)
        samples[0] = 1.0
        let list = TestBufferList(interleaved: samples, channels: 2)
        dsp.process(list.pointer, frames: Self.framesPerBuffer)
        let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
        let data = abl[0].mData!.bindMemory(to: Float.self, capacity: samples.count)
        let all = Array(UnsafeBufferPointer(start: data, count: samples.count))
        let left = stride(from: 0, to: all.count, by: 2).map { all[$0] }
        for frame in 0..<13 {
            XCTAssertLessThan(abs(left[frame]), 0.001)
        }
        XCTAssertGreaterThan(max(left[13], left[14]), 0.5)
    }

    func testPhaseResetsOnConfigure() {
        publish(spatial: .orbit8d)
        let buffers = 100
        let samples = stereoTone(frequency: 1_000, buffers: buffers)
        let first = Orbit8DDSP()
        first.configure(format: stereoFormat(interleaved: true))
        let firstOut = lastBufferChannels(dsp: first, stereoSamples: samples, channels: 2, buffers: buffers)
        // Re-configure: the orbit restarts from phase 0, so the same
        // input produces the same output again.
        first.configure(format: stereoFormat(interleaved: true))
        let secondOut = lastBufferChannels(dsp: first, stereoSamples: samples, channels: 2, buffers: buffers)
        for (a, b) in zip(firstOut.left, secondOut.left) {
            XCTAssertLessThan(abs(a - b), 0.000_001)
        }
        for (a, b) in zip(firstOut.right, secondOut.right) {
            XCTAssertLessThan(abs(a - b), 0.000_001)
        }
    }

    func testOffIsPassthrough() {
        publish(spatial: .off)
        let dsp = Orbit8DDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        let samples = stereoTone(frequency: 1_000, buffers: Self.bufferCount)
        let (left, right) = lastBufferChannels(dsp: dsp, stereoSamples: samples, channels: 2, buffers: Self.bufferCount)
        let tone = sine(frequency: 1_000, frames: Self.framesPerBuffer * Self.bufferCount)
        XCTAssertGreaterThan(rms(left) / rms(tone), 0.95)
        XCTAssertLessThan(rms(left) / rms(tone), 1.05)
        XCTAssertGreaterThan(rms(right) / rms(tone), 0.95)
        XCTAssertLessThan(rms(right) / rms(tone), 1.05)
    }

    func testMonoBypass() {
        publish(spatial: .orbit8d)
        let dsp = Orbit8DDSP()
        dsp.configure(format: stereoFormat(interleaved: true, channels: 1))
        let tone = sine(frequency: 1_000, frames: Self.framesPerBuffer * Self.bufferCount)
        let (left, _) = lastBufferChannels(dsp: dsp, stereoSamples: tone, channels: 1, buffers: Self.bufferCount)
        XCTAssertGreaterThan(rms(left) / rms(tone), 0.95)
        XCTAssertLessThan(rms(left) / rms(tone), 1.05)
    }
}
