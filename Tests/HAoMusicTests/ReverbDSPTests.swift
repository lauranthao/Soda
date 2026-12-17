import AVFoundation
import XCTest

@testable import HAoMusic

/// Reverb DSP: synthetic-buffer unit tests — the hall decays slower
/// than the bathroom, toggling off flushes the tail, off is a
/// passthrough, mono still gets a tail, planar works. No audio
/// hardware, no network.
final class ReverbDSPTests: XCTestCase {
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

    private func publish(reverb: ReverbScene) {
        EffectsParameterStore.publish(EffectsParameters(
            spatial: .off, reverb: reverb,
            accompanimentEnabled: false, dynamics: .off))
    }

    /// One impulse in both channels, then silence, for `buffers`
    /// buffers. Returns the left channel of every frame.
    private func impulseTail(dsp: ReverbDSP, buffers: Int) -> [Float] {
        var tail: [Float] = []
        for bufferIndex in 0..<buffers {
            var samples = [Float](repeating: 0, count: Self.framesPerBuffer * 2)
            if bufferIndex == 0 { samples[0] = 1.0; samples[1] = 1.0 }
            let list = TestBufferList(interleaved: samples, channels: 2)
            dsp.process(list.pointer, frames: Self.framesPerBuffer)
            let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
            let data = abl[0].mData!.bindMemory(to: Float.self, capacity: samples.count)
            let all = Array(UnsafeBufferPointer(start: data, count: samples.count))
            tail.append(contentsOf: stride(from: 0, to: all.count, by: 2).map { all[$0] })
        }
        return tail
    }

    /// Silence for `buffers` buffers. Returns the left channel of
    /// every frame.
    private func silenceTail(dsp: ReverbDSP, buffers: Int) -> [Float] {
        var tail: [Float] = []
        for _ in 0..<buffers {
            let samples = [Float](repeating: 0, count: Self.framesPerBuffer * 2)
            let list = TestBufferList(interleaved: samples, channels: 2)
            dsp.process(list.pointer, frames: Self.framesPerBuffer)
            let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
            let data = abl[0].mData!.bindMemory(to: Float.self, capacity: samples.count)
            let all = Array(UnsafeBufferPointer(start: data, count: samples.count))
            tail.append(contentsOf: stride(from: 0, to: all.count, by: 2).map { all[$0] })
        }
        return tail
    }

    private func windowRMS(_ tail: [Float], from startSeconds: Double, to endSeconds: Double) -> Float {
        let start = Int(startSeconds * Self.sampleRate)
        let end = min(Int(endSeconds * Self.sampleRate), tail.count)
        guard end > start else { return 0 }
        return rms(Array(tail[start..<end]))
    }

    // MARK: - Tests

    func testHallDecaysSlowerThanBathroom() {
        // The hall (RT60 ~1.8 s) still has a tail at 1 s; the
        // bathroom (RT60 ~0.5 s) is nearly gone by then.
        publish(reverb: .hall)
        let hall = ReverbDSP()
        hall.configure(format: stereoFormat(interleaved: true))
        let hallTail = impulseTail(dsp: hall, buffers: 100)
        let hallEarly = windowRMS(hallTail, from: 0.1, to: 0.3)
        let hallLate = windowRMS(hallTail, from: 0.9, to: 1.1)
        XCTAssertGreaterThan(hallEarly, 0.005)
        XCTAssertGreaterThan(hallLate / hallEarly, 0.005)

        publish(reverb: .bathroom)
        let bathroom = ReverbDSP()
        bathroom.configure(format: stereoFormat(interleaved: true))
        let bathroomTail = impulseTail(dsp: bathroom, buffers: 100)
        let bathroomEarly = windowRMS(bathroomTail, from: 0.1, to: 0.3)
        let bathroomLate = windowRMS(bathroomTail, from: 0.9, to: 1.1)
        XCTAssertGreaterThan(bathroomEarly, 0.005)
        XCTAssertLessThan(bathroomLate / bathroomEarly, 0.002)
    }

    func testFlushOnToggle() {
        publish(reverb: .hall)
        let dsp = ReverbDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        // Ring the tail.
        var tail = impulseTail(dsp: dsp, buffers: 10)
        XCTAssertGreaterThan(rms(Array(tail.suffix(512))), 0.001)
        // Turn off: the wet fades out over 80 ms, then the state is
        // flushed.
        publish(reverb: .off)
        tail = silenceTail(dsp: dsp, buffers: 10)
        XCTAssertLessThan(rms(Array(tail.suffix(512))), 0.001)
        // Turn the hall back on: no stale tail rings.
        publish(reverb: .hall)
        tail = silenceTail(dsp: dsp, buffers: 10)
        XCTAssertLessThan(rms(Array(tail.suffix(512))), 0.001)
    }

    func testOffIsPassthrough() {
        publish(reverb: .off)
        let dsp = ReverbDSP()
        dsp.configure(format: stereoFormat(interleaved: true))
        let tone = sine(frequency: 500, frames: Self.framesPerBuffer * 10)
        var samples: [Float] = []
        for value in tone { samples.append(contentsOf: [value, 0]) }
        var lastLeft: [Float] = []
        var lastRight: [Float] = []
        for bufferIndex in 0..<10 {
            let start = bufferIndex * Self.framesPerBuffer * 2
            let end = start + Self.framesPerBuffer * 2
            let slice = Array(samples[start..<end])
            let list = TestBufferList(interleaved: slice, channels: 2)
            dsp.process(list.pointer, frames: Self.framesPerBuffer)
            let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
            let data = abl[0].mData!.bindMemory(to: Float.self, capacity: slice.count)
            let all = Array(UnsafeBufferPointer(start: data, count: slice.count))
            lastLeft = stride(from: 0, to: all.count, by: 2).map { all[$0] }
            lastRight = stride(from: 1, to: all.count, by: 2).map { all[$0] }
        }
        XCTAssertGreaterThan(rms(lastLeft) / rms(tone), 0.95)
        XCTAssertLessThan(rms(lastLeft) / rms(tone), 1.05)
        XCTAssertLessThan(rms(lastRight), 0.001)
    }

    func testMonoGetsReverb() {
        publish(reverb: .hall)
        let dsp = ReverbDSP()
        dsp.configure(format: stereoFormat(interleaved: true, channels: 1))
        // Mono is not bypassed: the single channel still gets a tail.
        var tail: [Float] = []
        for bufferIndex in 0..<100 {
            var samples = [Float](repeating: 0, count: Self.framesPerBuffer)
            if bufferIndex == 0 { samples[0] = 1.0 }
            let list = TestBufferList(interleaved: samples, channels: 1)
            dsp.process(list.pointer, frames: Self.framesPerBuffer)
            let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
            let data = abl[0].mData!.bindMemory(to: Float.self, capacity: samples.count)
            tail.append(contentsOf: Array(UnsafeBufferPointer(start: data, count: samples.count)))
        }
        XCTAssertGreaterThan(windowRMS(tail, from: 0.1, to: 0.3), 0.005)
    }

    func testPlanarTail() {
        publish(reverb: .hall)
        let dsp = ReverbDSP()
        dsp.configure(format: stereoFormat(interleaved: false))
        // Non-interleaved: the mixer hands the tap planar buffers.
        var tail: [Float] = []
        for bufferIndex in 0..<100 {
            var left = [Float](repeating: 0, count: Self.framesPerBuffer)
            let right = [Float](repeating: 0, count: Self.framesPerBuffer)
            if bufferIndex == 0 { left[0] = 1.0 }
            let list = TestBufferList(planar: left, right: right)
            dsp.process(list.pointer, frames: Self.framesPerBuffer)
            let abl = UnsafeMutableAudioBufferListPointer(list.pointer)
            let data = abl[0].mData!.bindMemory(to: Float.self, capacity: left.count)
            tail.append(contentsOf: Array(UnsafeBufferPointer(start: data, count: left.count)))
        }
        XCTAssertGreaterThan(windowRMS(tail, from: 0.1, to: 0.3), 0.005)
    }
}
