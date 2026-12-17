import AVFoundation
import Foundation
import XCTest

@testable import HAoMusic

/// Stage-2 stability regressions (build 51 audit): cancellation,
/// loading-state settling, cache-clear write-back, per-deck EQ state,
/// sleep-timer state changes. Each test names the audit item it pins.
@MainActor
final class Stage2StabilityTests: XCTestCase {

    private func makePlaylist(id: Int, name: String) throws -> PlaylistSummary {
        try JSONDecoder().decode(PlaylistSummary.self, from: Data(#"{"id":\#(id),"name":"\#(name)"}"#.utf8))
    }

    private var category: ExploreCategory {
        ExploreCategory(title: "推荐歌单", sources: [.init(provider: .netease, feed: .recommended)])
    }

    /// Audit A-B1: a second same-key refresh (shelf + page share the
    /// model; scrolling back re-triggers) must not cancel the load in
    /// flight and leave isLoading stuck true with no data.
    func testExploreSameKeyDoubleRefreshSettlesWithData() async throws {
        let playlist = try makePlaylist(id: 1, name: "one")
        let model = ExploreCategoryModel(fetch: { _, _ in
            try await Task.sleep(nanoseconds: 50_000_000)
            return ExplorePage(playlists: [playlist], next: nil)
        })
        async let first: Void = model.refresh(category)
        async let second: Void = model.refresh(category)
        _ = await (first, second)
        XCTAssertFalse(model.isLoading)
        XCTAssertEqual(model.items.count, 1)
        XCTAssertNil(model.errorMessage)
    }

    /// Audit A-B2: a cancelled loadMore settles isLoading instead of
    /// leaving the shelf loading forever.
    func testExploreCancelledLoadMoreSettlesLoading() async throws {
        let playlist = try makePlaylist(id: 2, name: "two")
        let gate = AsyncGate()
        let calls = CallCounter()
        let model = ExploreCategoryModel(fetch: { _, _ in
            if await calls.next() == 1 {
                return ExplorePage(playlists: [playlist], next: ExploreCursor(offset: 50))
            }
            await gate.wait()
            return ExplorePage(playlists: [], next: nil)
        })
        await model.refresh(category)
        XCTAssertEqual(model.items.count, 1)
        let more = Task { await model.loadMore() }
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertTrue(model.isLoading)
        more.cancel()
        await gate.open()
        await more.value
        XCTAssertFalse(model.isLoading)
        XCTAssertEqual(model.items.count, 1)
    }

    /// Audit A-B4: HomeDiscoveryModel.clear() settles isLoading even
    /// though the in-flight load's token no longer matches.
    func testDiscoveryClearSettlesLoading() async throws {
        let gate = AsyncGate()
        let model = HomeDiscoveryModel(
            fetchHome: { _ in
                await gate.wait()
                return [:]
            },
            fetchPlaylists: { _ in [] },
            fetchSongs: { _ in [] },
            availableSlots: { [.playlists] })
        let load = Task { await model.load(loggedIn: true) }
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertTrue(model.isLoading)
        model.clear()
        XCTAssertFalse(model.isLoading)
        XCTAssertTrue(model.loadingSlots.isEmpty)
        await gate.open()
        await load.value
        XCTAssertFalse(model.isLoading)
    }

    /// Audit C-B2: onStateChange fires on iOS too, so choosing
    /// "stop after this track" can drop an armed AutoMix hand-over.
    func testSleepTimerStateChangeFires() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "sleepTimer.endOfCurrentTrack")
        defer { defaults.removeObject(forKey: "sleepTimer.endOfCurrentTrack") }
        let timer = SleepTimer()
        var seen: [SleepTimer.State] = []
        timer.onStateChange = { seen.append($0) }
        timer.scheduleAtEndOfCurrentTrack()
        XCTAssertEqual(seen, [.endOfCurrentTrack])
        timer.cancel()
        XCTAssertEqual(seen, [.endOfCurrentTrack, .inactive])
    }

    /// Audit C-B1: two GraphicEqualizerDSP instances (the two decks)
    /// keep independent filter state — processing through one must
    /// not change what the other produces for the same input.
    func testEqualizerInstancesAreIndependent() {
        SoundEffectParameterStore.publish(
            SoundEffectParameters(preset: .deepBass,
                                  custom: .flat))
        defer { SoundEffectParameterStore.reset() }
        let format = AudioStreamBasicDescription(
            mSampleRate: 44_100, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
            mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        func sineBuffer() -> TestBuffer {
            var samples: [Float] = []
            for frame in 0..<512 {
                let value = Float(sin(2 * Double.pi * 100 * Double(frame) / 44_100)) * 0.5
                samples.append(value)
                samples.append(value)
            }
            return TestBuffer(interleaved: samples, channels: 2)
        }
        let deckA = GraphicEqualizerDSP()
        let deckB = GraphicEqualizerDSP()
        let fresh = GraphicEqualizerDSP()
        deckA.configure(format: format)
        deckB.configure(format: format)
        fresh.configure(format: format)
        // Run deck A hard so its filter state is fully wound up.
        for _ in 0..<20 {
            let buffer = sineBuffer()
            deckA.process(buffer.pointer, frames: 512)
        }
        let bufferB = sineBuffer()
        deckB.process(bufferB.pointer, frames: 512)
        let bufferFresh = sineBuffer()
        fresh.process(bufferFresh.pointer, frames: 512)
        XCTAssertEqual(bufferB.samples, bufferFresh.samples)
    }

    /// Acceptance: continuous same-key refreshes (shelf reappearing
    /// repeatedly) settle with data and loading cleared every time.
    func testExploreContinuousRefreshSettles() async throws {
        let playlist = try makePlaylist(id: 3, name: "three")
        let calls = CallCounter()
        let model = ExploreCategoryModel(fetch: { _, _ in
            _ = await calls.next()
            try await Task.sleep(nanoseconds: 30_000_000)
            return ExplorePage(playlists: [playlist], next: nil)
        })
        for _ in 0..<3 {
            async let a: Void = model.refresh(category)
            async let b: Void = model.refresh(category)
            async let c: Void = model.refresh(category)
            _ = await (a, b, c)
            XCTAssertFalse(model.isLoading)
            XCTAssertEqual(model.items.count, 1)
        }
    }

    /// Acceptance: after clear() (account switch / sign-out), the
    /// in-flight load returning late must not write the old account's
    /// data back or resurrect loading state.
    func testDiscoveryClearRejectsLateWriteBack() async throws {
        let gate = AsyncGate()
        let playlist = try makePlaylist(id: 4, name: "old-account")
        let model = HomeDiscoveryModel(
            fetchHome: { _ in
                await gate.wait()
                return [.playlists: .playlists([playlist])]
            },
            fetchPlaylists: { _ in [] },
            fetchSongs: { _ in [] },
            availableSlots: { [.playlists] })
        let load = Task { await model.load(loggedIn: true) }
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertTrue(model.isLoading)
        model.clear()
        await gate.open()
        await load.value
        XCTAssertFalse(model.isLoading)
        XCTAssertTrue(model.contents.isEmpty)
    }

    /// Acceptance: the gate mechanism behind account-switch isolation —
    /// a ticket issued before invalidate() is no longer current, so a
    /// late response from the old account is rejected at write-back.
    func testPanelGateInvalidateRejectsOldTicket() {
        let gate = PanelRefreshGate()
        let ticket = gate.begin(key: "qq:userA:epoch1", lifetime: 300, force: false)
        XCTAssertNotNil(ticket)
        XCTAssertTrue(gate.isCurrent(ticket!))
        gate.invalidate()
        XCTAssertFalse(gate.isCurrent(ticket!))
        // A fresh load for the new account can begin immediately.
        let next = gate.begin(key: "qq:userB:epoch2", lifetime: 300, force: false)
        XCTAssertNotNil(next)
        XCTAssertTrue(gate.isCurrent(next!))
    }
}

private actor CallCounter {
    private var value = 0
    func next() -> Int { value += 1; return value }
}

/// One-shot async gate for holding a fetch in flight.
private actor AsyncGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var opened = false

    func wait() async {
        if opened { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        opened = true
        continuation?.resume()
        continuation = nil
    }
}

/// Owns an interleaved AudioBufferList plus its sample storage.
private final class TestBuffer {
    let pointer: UnsafeMutablePointer<AudioBufferList>
    private let raw: UnsafeMutableRawPointer
    private let storage: UnsafeMutablePointer<Float>
    private let count: Int

    init(interleaved samples: [Float], channels: Int) {
        count = samples.count
        raw = UnsafeMutableRawPointer.allocate(
            byteCount: MemoryLayout<AudioBufferList>.size,
            alignment: MemoryLayout<AudioBufferList>.alignment)
        pointer = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        pointer.initialize(to: AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: 0, mDataByteSize: 0, mData: nil)))
        storage = UnsafeMutablePointer<Float>.allocate(capacity: samples.count)
        storage.initialize(from: samples, count: samples.count)
        let abl = UnsafeMutableAudioBufferListPointer(pointer)
        abl[0] = AudioBuffer(
            mNumberChannels: UInt32(channels),
            mDataByteSize: UInt32(samples.count * MemoryLayout<Float>.size),
            mData: UnsafeMutableRawPointer(storage))
    }

    var samples: [Float] { Array(UnsafeBufferPointer(start: storage, count: count)) }

    deinit {
        storage.deinitialize(count: count)
        storage.deallocate()
        pointer.deinitialize(count: 1)
        raw.deallocate()
    }
}
