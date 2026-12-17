import AVFoundation
import XCTest

@testable import HAoMusic

/// Dynamics DSP: synthetic-buffer unit tests — leveling rides
/// quiet and loud passages toward the same level, the night
/// compressor tames a sudden loud step without pumping on a steady
/// tone, off is a passthrough, mono and planar work. No audio
/// hardware, no network.
final class DynamicsDSPTests: XCTestCase {
    private static let sampleRate = 44_100.0
    private static let framesPerBuffer = 512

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

    private func publish(dynamics: DynamicsMode) {
        EffectsParameterStore.publish(EffectsParameters(
            spatial: .off, reverb: .off,
            accompanimentEnabled: false, dynamics: dynamics))
    }

    /// Runs `buffers` buffers of one continuous stereo tone through
    /// the DSP and returns every left-channel frame.
    private func runTone(
        dsp: DynamicsDSP, amplitude: Float, buffers: Int
    ) -> [Float] {
        let tone = sine(frequency: 1_000, frames: Self.framesPerBuffer * buffers, amplitude: amplitude)
        var output: [Float] = []
        for bufferIndex in 0..<buffers {
            let start = bufferIndex * Self.framesPerBuffer
            let end = start + Self.framesPerBuffer
            let slice = Array(tone[start..<end])
            var samples: [Float] = []
            for value in slice { samples.append(contentsOf: [value, value]) }
            let list = TestBufferList(interleaved: samples, channels: 2)
            dsp.process(list.pointer, frames: Self.framesPerBuffer)
            let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
            let data = abl[0].mData!.bindMemory(to: Float.self, capacity: samples.count)
            let all = Array(UnsafeBufferPointer(start: data, count: samples.count))
            output.append(contentsOf: stride(from: 0, to: all.count, by: 2).map { all[$0] })
        }
        return output
    }

    private func windowRMS(_ output: [Float], from startSeconds: Double, to endSeconds: Double) -> Float {
        let start = Int(startSeconds * Self.sampleRate)
        let end = min(Int(endSeconds * Self.sampleRate), output.count)
        guard end > start else { return 0 }
        return rms(Array(output[start..<end]))
    }

    // MARK: - Tests

    func testLevelingConverges() {
        publish(dynamics: .leveling)
        let dsp = DynamicsDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // A quiet tone (RMS 0.071) is lifted toward the -18 dBFS
        // reference (RMS 0.126); a louder tone (RMS 0.141) is
        // brought down to the same level.
        let seconds = 3.0
        let buffers = Int(seconds * Self.sampleRate) / Self.framesPerBuffer
        var output = runTone(dsp: dsp, amplitude: 0.1, buffers: buffers)
        let quietRMS = windowRMS(output, from: seconds - 0.5, to: seconds)
        XCTAssertGreaterThan(quietRMS, 0.10)
        XCTAssertLessThan(quietRMS, 0.16)

        output = runTone(dsp: dsp, amplitude: 0.2, buffers: buffers)
        let loudRMS = windowRMS(output, from: seconds - 0.5, to: seconds)
        XCTAssertGreaterThan(loudRMS, 0.10)
        XCTAssertLessThan(loudRMS, 0.16)
    }

    func testNightCompressorReducesStep() {
        publish(dynamics: .night)
        let dsp = DynamicsDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // One second of a quiet tone, then a sudden loud tone. In
        // the 20-50 ms after the step the fast gain reduction is in
        // but the slow makeup has not caught up, so the output is
        // far below the uncompressed level (RMS 0.636).
        let quietBuffers = Int(1.0 * Self.sampleRate) / Self.framesPerBuffer
        _ = runTone(dsp: dsp, amplitude: 0.1, buffers: quietBuffers)
        let loudBuffers = Int(0.5 * Self.sampleRate) / Self.framesPerBuffer
        let output = runTone(dsp: dsp, amplitude: 0.9, buffers: loudBuffers)
        let stepRMS = windowRMS(output, from: 0.02, to: 0.05)
        XCTAssertLessThan(stepRMS, 0.2)
    }

    func testNightCompressorNoPumping() {
        publish(dynamics: .night)
        let dsp = DynamicsDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // A steady tone: once settled, the output level is stable —
        // the gain does not hunt or pump.
        let seconds = 3.0
        let buffers = Int(seconds * Self.sampleRate) / Self.framesPerBuffer
        let output = runTone(dsp: dsp, amplitude: 0.5, buffers: buffers)
        let first = windowRMS(output, from: 2.0, to: 2.5)
        let second = windowRMS(output, from: 2.5, to: 3.0)
        XCTAssertGreaterThan(first, 0.05)
        XCTAssertLessThan(abs(second - first) / first, 0.1)
    }

    func testOffIsPassthrough() {
        publish(dynamics: .off)
        let dsp = DynamicsDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        let buffers = 10
        let output = runTone(dsp: dsp, amplitude: 0.5, buffers: buffers)
        let tone = sine(frequency: 1_000, frames: Self.framesPerBuffer * buffers, amplitude: 0.5)
        XCTAssertGreaterThan(rms(output) / rms(tone), 0.95)
        XCTAssertLessThan(rms(output) / rms(tone), 1.05)
    }

    func testPlanarLeveling() {
        publish(dynamics: .leveling)
        let dsp = DynamicsDSP()
        dsp.configure(format: stereoFormat(interleaved: false))
        // Non-interleaved: the mixer hands the tap planar buffers.
        let seconds = 3.0
        let buffers = Int(seconds * Self.sampleRate) / Self.framesPerBuffer
        let tone = sine(frequency: 1_000, frames: Self.framesPerBuffer * buffers, amplitude: 0.1)
        var output: [Float] = []
        for bufferIndex in 0..<buffers {
            let start = bufferIndex * Self.framesPerBuffer
            let end = start + Self.framesPerBuffer
            let left = Array(tone[start..<end])
            let right = Array(tone[start..<end])
            let list = TestBufferList(planar: left, right: right)
            dsp.process(list.pointer, frames: Self.framesPerBuffer)
            let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
            let data = abl[0].mData!.bindMemory(to: Float.self, capacity: left.count)
            output.append(contentsOf: Array(UnsafeBufferPointer(start: data, count: left.count)))
        }
        let settled = windowRMS(output, from: seconds - 0.5, to: seconds)
        XCTAssertGreaterThan(settled, 0.10)
        XCTAssertLessThan(settled, 0.16)
    }

    func testMonoLeveling() {
        publish(dynamics: .leveling)
        let dsp = DynamicsDSP()
        dsp.configure(format: stereoFormat(interleaved: true, channels: 1))
        // Mono is not bypassed: the single channel still gets leveled.
        let seconds = 3.0
        let buffers = Int(seconds * Self.sampleRate) / Self.framesPerBuffer
        let tone = sine(frequency: 1_000, frames: Self.framesPerBuffer * buffers, amplitude: 0.1)
        var output: [Float] = []
        for bufferIndex in 0..<buffers {
            let start = bufferIndex * Self.framesPerBuffer
            let end = start + Self.framesPerBuffer
            let slice = Array(tone[start..<end])
            let list = TestBufferList(interleaved: slice, channels: 1)
            dsp.process(list.pointer, frames: Self.framesPerBuffer)
            let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
            let data = abl[0].mData!.bindMemory(to: Float.self, capacity: slice.count)
            output.append(contentsOf: Array(UnsafeBufferPointer(start: data, count: slice.count)))
        }
        let settled = windowRMS(output, from: seconds - 0.5, to: seconds)
        XCTAssertGreaterThan(settled, 0.10)
        XCTAssertLessThan(settled, 0.16)
    }
}
