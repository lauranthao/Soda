import AVFoundation
import XCTest

@testable import HAoMusic

/// 3D surround DSP: synthetic-buffer unit tests — the contralateral
/// feed arrives delayed 0.4 ms, lowpassed at 2 kHz and at -6 dB;
/// off is a passthrough; mono is a forced bypass; one second of
/// audio processes far inside real time. No audio hardware, no
/// network.
final class Surround3DDSPTests: XCTestCase {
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

    /// Runs `bufferCount` buffers of one continuous stereo signal
    /// through the DSP and returns the last buffer's channels.
    private func lastBufferChannels(
        dsp: Surround3DDSP, stereoSamples: [Float], channels: Int
    ) -> (left: [Float], right: [Float]) {
        var lastLeft: [Float] = []
        var lastRight: [Float] = []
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
            lastRight = stride(from: 1, to: all.count, by: channels).map { all[$0] }
        }
        return (lastLeft, lastRight)
    }

    // MARK: - Tests

    func testFeedAmount() {
        publish(spatial: .surround3d)
        let dsp = Surround3DDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // L = 500 Hz sine, R = silence. The right channel receives
        // the left, lowpassed at 2 kHz (~0.97 at 500 Hz) and fed at
        // -6 dB (~0.50): about 0.49 of the left level.
        let tone = sine(frequency: 500, frames: Self.framesPerBuffer * Self.bufferCount)
        var samples: [Float] = []
        for value in tone { samples.append(contentsOf: [value, 0]) }
        let (left, right) = lastBufferChannels(dsp: dsp, stereoSamples: samples, channels: 2)
        XCTAssertGreaterThan(rms(left) / rms(tone), 0.95)
        XCTAssertLessThan(rms(left) / rms(tone), 1.05)
        let feedRatio = rms(right) / rms(tone)
        XCTAssertGreaterThan(feedRatio, 0.4)
        XCTAssertLessThan(feedRatio, 0.6)
    }

    func testFeedIsDelayed() {
        publish(spatial: .surround3d)
        let dsp = Surround3DDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // One impulse in the left channel at frame 0. The feed is
        // delayed 0.4 ms (18 samples at 44.1 kHz) and lowpassed, so
        // the right channel is silent until frame 18, where the first
        // lowpassed sample lands at about 0.12.
        var samples = [Float](repeating: 0, count: Self.framesPerBuffer * 2)
        samples[0] = 1.0
        let list = TestBufferList(interleaved: samples, channels: 2)
        dsp.process(list.pointer, frames: Self.framesPerBuffer)
        let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
        let data = abl[0].mData!.bindMemory(to: Float.self, capacity: samples.count)
        let all = Array(UnsafeBufferPointer(start: data, count: samples.count))
        let right = stride(from: 1, to: all.count, by: 2).map { all[$0] }
        for frame in 0..<18 {
            XCTAssertLessThan(abs(right[frame]), 0.001)
        }
        XCTAssertGreaterThan(right[18], 0.09)
        XCTAssertLessThan(right[18], 0.16)
    }

    func testPlanarFeedAmount() {
        publish(spatial: .surround3d)
        let dsp = Surround3DDSP()
        dsp.configure(format: stereoFormat(interleaved: false))
        // Non-interleaved: the mixer hands the tap planar buffers.
        let tone = sine(frequency: 500, frames: Self.framesPerBuffer * Self.bufferCount)
        let silence = [Float](repeating: 0, count: tone.count)
        var lastRight: [Float] = []
        for bufferIndex in 0..<Self.bufferCount {
            let start = bufferIndex * Self.framesPerBuffer
            let end = start + Self.framesPerBuffer
            let left = Array(tone[start..<end])
            let right = Array(silence[start..<end])
            let list = TestBufferList(planar: left, right: right)
            dsp.process(list.pointer, frames: Self.framesPerBuffer)
            let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
            let data = abl[1].mData!.bindMemory(to: Float.self, capacity: left.count)
            lastRight = Array(UnsafeBufferPointer(start: data, count: left.count))
        }
        let feedRatio = rms(lastRight) / rms(tone)
        XCTAssertGreaterThan(feedRatio, 0.4)
        XCTAssertLessThan(feedRatio, 0.6)
    }

    func testOffIsPassthrough() {
        publish(spatial: .off)
        let dsp = Surround3DDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        let tone = sine(frequency: 500, frames: Self.framesPerBuffer * Self.bufferCount)
        var samples: [Float] = []
        for value in tone { samples.append(contentsOf: [value, 0]) }
        let (left, right) = lastBufferChannels(dsp: dsp, stereoSamples: samples, channels: 2)
        XCTAssertGreaterThan(rms(left) / rms(tone), 0.95)
        XCTAssertLessThan(rms(left) / rms(tone), 1.05)
        XCTAssertLessThan(rms(right), 0.001)
    }

    func testMonoBypass() {
        publish(spatial: .surround3d)
        let dsp = Surround3DDSP()
        dsp.configure(format: stereoFormat(interleaved: true, channels: 1))
        let tone = sine(frequency: 500, frames: Self.framesPerBuffer * Self.bufferCount)
        let (left, _) = lastBufferChannels(dsp: dsp, stereoSamples: tone, channels: 1)
        XCTAssertGreaterThan(rms(left) / rms(tone), 0.95)
        XCTAssertLessThan(rms(left) / rms(tone), 1.05)
    }

    func testOneSecondProcessesInsideRealTime() {
        publish(spatial: .surround3d)
        let dsp = Surround3DDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // One second of stereo audio through the stage must take far
        // less than one second of wall time (loose bound: 100 ms).
        let tone = sine(frequency: 500, frames: 44_100)
        var samples: [Float] = []
        for value in tone { samples.append(contentsOf: [value, value]) }
        let start = CFAbsoluteTimeGetCurrent()
        let list = TestBufferList(interleaved: samples, channels: 2)
        dsp.process(list.pointer, frames: 44_100)
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertLessThan(elapsed, 0.1)
    }
}
