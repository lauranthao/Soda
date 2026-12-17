import AVFoundation
import XCTest

@testable import HAoMusic

/// Crossfeed DSP: synthetic-buffer unit tests — the contralateral
/// feed arrives delayed 0.25 ms, lowpassed and at -8 dB; off is a
/// passthrough; mono is a forced bypass. No audio hardware, no
/// network.
final class CrossfeedDSPTests: XCTestCase {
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
        dsp: CrossfeedDSP, stereoSamples: [Float], channels: Int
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
        publish(spatial: .crossfeed)
        let dsp = CrossfeedDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // L = 500 Hz sine, R = silence. The right channel receives
        // the left, lowpassed at 800 Hz (~0.85 at 500 Hz) and fed
        // at -8 dB (~0.40): about 0.34 of the left level.
        let tone = sine(frequency: 500, frames: Self.framesPerBuffer * Self.bufferCount)
        var samples: [Float] = []
        for value in tone { samples.append(contentsOf: [value, 0]) }
        let (left, right) = lastBufferChannels(dsp: dsp, stereoSamples: samples, channels: 2)
        XCTAssertGreaterThan(rms(left) / rms(tone), 0.95)
        XCTAssertLessThan(rms(left) / rms(tone), 1.05)
        let feedRatio = rms(right) / rms(tone)
        XCTAssertGreaterThan(feedRatio, 0.25)
        XCTAssertLessThan(feedRatio, 0.45)
    }

    func testFeedIsDelayed() {
        publish(spatial: .crossfeed)
        let dsp = CrossfeedDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // One impulse in the left channel at frame 0. The feed is
        // delayed 0.25 ms (11 samples at 44.1 kHz) and lowpassed, so
        // the right channel is silent until frame 11, where the first
        // lowpassed sample lands at about 0.043.
        var samples = [Float](repeating: 0, count: Self.framesPerBuffer * 2)
        samples[0] = 1.0
        let list = TestBufferList(interleaved: samples, channels: 2)
        dsp.process(list.pointer, frames: Self.framesPerBuffer)
        let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
        let data = abl[0].mData!.bindMemory(to: Float.self, capacity: samples.count)
        let all = Array(UnsafeBufferPointer(start: data, count: samples.count))
        let right = stride(from: 1, to: all.count, by: 2).map { all[$0] }
        for frame in 0..<11 {
            XCTAssertLessThan(abs(right[frame]), 0.001)
        }
        XCTAssertGreaterThan(right[11], 0.03)
        XCTAssertLessThan(right[11], 0.06)
    }

    func testPlanarFeedAmount() {
        publish(spatial: .crossfeed)
        let dsp = CrossfeedDSP()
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
        XCTAssertGreaterThan(feedRatio, 0.25)
        XCTAssertLessThan(feedRatio, 0.45)
    }

    func testOffIsPassthrough() {
        publish(spatial: .off)
        let dsp = CrossfeedDSP()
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
        publish(spatial: .crossfeed)
        let dsp = CrossfeedDSP()
        dsp.configure(format: stereoFormat(interleaved: true, channels: 1))
        let tone = sine(frequency: 500, frames: Self.framesPerBuffer * Self.bufferCount)
        let (left, _) = lastBufferChannels(dsp: dsp, stereoSamples: tone, channels: 1)
        XCTAssertGreaterThan(rms(left) / rms(tone), 0.95)
        XCTAssertLessThan(rms(left) / rms(tone), 1.05)
    }
}
