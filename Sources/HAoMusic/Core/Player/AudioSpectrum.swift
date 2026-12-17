import Accelerate
import AVFoundation
import Combine
import Foundation
#if os(iOS)
import MediaToolbox
#endif

/// Real-time band levels pulled out of the playing audio.
///
#if os(macOS)
/// `PlaybackEngine` hands us every buffer of its final mixed output (see
/// `setOutputSampleSink`) and we run a small FFT over it. That callback is a
/// real-time audio thread: everything it touches below is preallocated,
/// lock-free and allocation-free.
///
/// The mixer's tap hears whatever the listener hears — both decks and a
/// pre-rendered segment during a hand-over — so there is nothing to re-wire per
/// track. See `tapState`, which callers use to decide between real levels,
/// holding still, and the decorative fallback.
#else
/// `AVPlayer` exposes no metering, so we splice an `MTAudioProcessingTap` into
/// the player item's audio mix and run a small FFT on the PCM it hands us. The
/// tap runs on a real-time audio thread: everything it touches below is
/// preallocated, lock-free and allocation-free.
///
/// Not every track can be tapped — an audio mix needs a resolved `AVAssetTrack`,
/// and a source server that refuses byte-range requests never produces one. See
/// `tapState`, which callers use to decide between real levels, holding still,
/// and the decorative fallback.
#endif
@MainActor
final class AudioSpectrum: ObservableObject {
    static let shared = AudioSpectrum()

    /// Number of frequency bands published to the UI. Read from the audio thread
    /// too, so it stays outside the actor's isolation.
    nonisolated static let bandCount = 4

    #if os(macOS)
    /// One store for the life of the process: the engine's tap is installed
    /// once on a mixer that never goes away, so — unlike a per-item player tap —
    /// there is no outgoing analyzer to leave writing over the new track. It is
    /// cleared at the points where silence is correct instead of replaced.
    ///
    /// `nonisolated` because the audio thread writes into it directly; every
    /// field it exposes is a plain slot, so a torn read costs one stale bar.
    private nonisolated let store = SpectrumStore()
    #else
    /// Replaced for each new item rather than cleared.
    ///
    /// The outgoing track's tap keeps running until its player item is actually
    /// swapped out, so clearing the store in place doesn't work: the old tap
    /// simply writes the old track's levels straight back, and the bars show the
    /// previous song for a moment as the new one starts. Handing the new item a
    /// fresh store leaves the old tap writing to one nobody reads, which it
    /// keeps alive on its own until it is finalized.
    private var store = SpectrumStore()
    #endif

    #if os(iOS)
    /// The three-band AutoMix trim of the deck now playing (the main
    /// deck), and of the spare deck while one is prepared. Each tap owns
    /// its own trim, so the two decks of a hand-over carry different
    /// numbers; promotion moves the spare's trim into the main slot.
    /// Set from the coordinator on the main actor; read on the audio
    /// thread through the DSP's own slots.
    private var mainAutoMixEQ: AutoMixEqualizerDSP?
    private var deckAutoMixEQ: AutoMixEqualizerDSP?
    /// Each tap's analysis scratch, tracked so a reset reaches the
    /// taps actually running. The scratch itself is per-tap (see
    /// `SpectrumAnalysisScratch`); these are only handles.
    private var mainScratch: SpectrumAnalysisScratch?
    private var deckScratch: SpectrumAnalysisScratch?
    #endif
    private init() {}

    /// True while the tap is actually delivering samples for the current track.
    var isLive: Bool { store.isLive }

    /// What is known about the current track's tap.
    ///
    /// Three states rather than a flag, because there is a stretch after the
    /// user hits play where the answer isn't known yet: the track's URL is still
    /// being resolved. Treating that as "untappable" flashes the decorative
    /// animation for a moment right as a song starts, and treating it as
    /// "tapped" would freeze the previous track's last frame under it.
    enum TapState {
        /// Nothing playing.
        case idle
        /// Resolving the source; it isn't known yet whether it can be tapped.
        case preparing
        /// A tap is attached. `isLive` says whether samples have arrived yet.
        case tapped
        /// This source can't be tapped — the decorative fallback belongs here.
        case untappable
    }

    @Published private(set) var tapState: TapState = .idle

    /// Latest level for one band, already smoothed and normalized to `0...1`.
    /// A single pointer read — cheap enough to call per bar, per frame.
    func level(at index: Int) -> Float {
        store.level(at: index)
    }

    /// Latest raw mono samples for the waveform view, oldest first, each in
    /// `-1...1`. Main thread only — the returned array is a fresh copy, so
    /// the audio thread never allocates; it writes into a preallocated ring
    /// (see `SpectrumStore`). Until the tap has delivered `sampleCount`
    /// samples the front is silence, so the wave grows in from flat instead
    /// of showing the previous track's tail.
    func waveformSnapshot(sampleCount: Int) -> [Float] {
        store.waveformSnapshot(sampleCount: sampleCount)
    }

    /// R1: per-bucket min/max of the latest raw mono samples, oldest
    /// first, each in `-1...1` — the same values `waveformBuckets` would
    /// compute from `waveformSnapshot`, without the 24k intermediate
    /// array. Main thread only.
    func waveformBucketRanges(sampleCount: Int, bucketCount: Int) -> [(min: Float, max: Float)] {
        store.waveformBucketRanges(sampleCount: sampleCount, bucketCount: bucketCount)
    }

    /// R1 (Phase 9): the bucket-boundary math shared by
    /// `VisualizerStyle.waveformBuckets` and the ring reader below.
    /// Pure integer math, no allocation — the ring reader calls it once
    /// per bucket per frame, and the array bucketer once per bucket too,
    /// so the two stay in lockstep by construction instead of by
    /// copy-paste. `nonisolated` so unit tests can call it without
    /// touching `shared` (the store itself is private and instance-bound).
    /// Bucket `b` covers samples `[lo, hi)`; out-of-range inputs yield
    /// the empty range `(0, 0)`.
    nonisolated static func bucketBounds(sampleCount: Int, bucketCount: Int, bucket: Int) -> (lo: Int, hi: Int) {
        let count = max(sampleCount, 0)
        guard count > 0, bucketCount > 0 else { return (0, 0) }
        let buckets = min(bucketCount, count)
        guard bucket >= 0, bucket < buckets else { return (0, 0) }
        let perBucket = Double(count) / Double(buckets)
        let lo = Int(Double(bucket) * perBucket)
        let hi = min(Int(Double(bucket + 1) * perBucket), count)
        return (lo, hi)
    }


    #if os(macOS)
    /// One buffer of the engine's final output. Called on a real-time audio
    /// thread — allocates nothing, locks nothing, hops no actor.
    nonisolated func ingest(_ buffer: AVAudioPCMBuffer) {
        store.ingest(buffer)
    }

    /// Call once a deck is actually carrying the track: the mixer's tap is
    /// permanent, so every source the engine can play is a tapped one.
    func markTapped() {
        tapState = .tapped
    }
    #else
    /// Builds the audio mix that feeds this analyzer.
    ///
    /// - Returns: `nil` when the track can't be tapped, in which case the caller
    ///   should play the item as-is and let the UI fall back.
    func makeAudioMix(for track: AVAssetTrack) -> AVAudioMix? {
        guard let (tap, context) = store.makeTap() else { return nil }
        mainAutoMixEQ = context.autoMixEQ
        mainScratch = context.scratch
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        tapState = .tapped
        return mix
    }

    /// Builds the audio mix for the spare deck of a hand-over: a second
    /// tap on the same store, so the spectrum keeps flowing, with its
    /// own three-band trim. The tap state is untouched — this is not the
    /// track the analyzer is following.
    func makeDeckAudioMix(for track: AVAssetTrack) -> AVAudioMix? {
        guard let (tap, context) = store.makeTap() else { return nil }
        deckAutoMixEQ = context.autoMixEQ
        deckScratch = context.scratch
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        return mix
    }

    /// Set the main deck's AutoMix trim, in dB per band. No-op when the
    /// main deck has no tap.
    func setMainAutoMixGains(low: Float, mid: Float, high: Float) {
        mainAutoMixEQ?.setGains(low: low, mid: mid, high: high)
    }

    /// Set the spare deck's AutoMix trim, in dB per band. No-op when no
    /// spare deck is prepared.
    func setDeckAutoMixGains(low: Float, mid: Float, high: Float) {
        deckAutoMixEQ?.setGains(low: low, mid: mid, high: high)
    }

    /// Set the main deck's flat AutoMix gain, in dB. The stage that
    /// carries the transition gain ride: unlike the fader it may rise
    /// above unity. No-op when the main deck has no tap.
    func setMainAutoMixGainDB(_ db: Float) {
        mainAutoMixEQ?.setGainDB(db)
    }

    /// Set the spare deck's flat AutoMix gain, in dB. No-op when no
    /// spare deck is prepared.
    func setDeckAutoMixGainDB(_ db: Float) {
        deckAutoMixEQ?.setGainDB(db)
    }

    /// The spare deck becomes the main deck: its trim is now the main
    /// deck's. The deck slot clears, ready for the next spare.
    func promoteDeckTapState() {
        mainAutoMixEQ = deckAutoMixEQ
        deckAutoMixEQ = nil
        mainScratch = deckScratch
        deckScratch = nil
    }

    /// Drop the spare deck's trim without touching the main deck's.
    func clearDeckAutoMixEQ() {
        deckAutoMixEQ?.resetGains()
        deckAutoMixEQ = nil
        deckScratch = nil
    }
    #endif

    /// Call as soon as a track is chosen — before its URL is resolved — so the
    /// bars hold still instead of falling back while the answer is unknown.
    func beginPreparing() {
        tapState = .preparing
        #if os(macOS)
        store.reset()
        #else
        store = SpectrumStore()
        #endif
    }

    /// Call once it's settled that this source can't be tapped.
    func markUntappable() {
        tapState = .untappable
        store.reset()
    }

    /// Call when playback stops entirely.
    func markIdle() {
        tapState = .idle
        store.reset()
    }

    /// Silences the bands without forgetting that the current item is tapped —
    /// pausing shouldn't make a tapped track look untappable when it resumes.
    func reset() {
        store.reset()
        #if os(iOS)
        mainScratch?.resetWindows()
        deckScratch?.resetWindows()
        #endif
    }
}

// MARK: - Lock-free store shared with the audio thread

/// One tap's analysis scratch: the FFT work buffers, the source
/// format, the resolved band bins and the tracking windows.
/// Per-tap, never shared — during a hand-over both decks' taps run
/// on their own real-time threads, and a shared scratch meant each
/// deck's FFT overwrote the other's block mid-analysis (and a spare
/// tap's prepare re-seeded the windows under the main deck). Only
/// the published levels and waveform stay shared in the store,
/// where a torn read costs one stale bar. Preallocated because the
/// audio thread must not malloc.
fileprivate final class SpectrumAnalysisScratch: @unchecked Sendable {
    static let fftSize = 512
    static let binCount = fftSize / 2

    /// Frequency bands, each with its own dB window. Music falls off
    /// steeply with frequency, so one shared window would peg the
    /// low bars and leave the high ones flat on the floor.
    static let bandEdges: [(low: Float, high: Float, floorDB: Float, ceilingDB: Float)] = [
        (60, 250, -44, -20),
        (250, 800, -46, -26),
        (800, 2_500, -62, -36),
        (2_500, 8_000, -72, -50),
    ]

    let mono: UnsafeMutablePointer<Float>
    let ring: UnsafeMutablePointer<Float>
    let realp: UnsafeMutablePointer<Float>
    let imagp: UnsafeMutablePointer<Float>
    let magnitudes: UnsafeMutablePointer<Float>

    /// Source format, learned in the tap's prepare callback (or
    /// from the buffers themselves on macOS).
    var sampleRate: Double = 44_100
    var channelCount = 2
    var isInterleaved = true

    /// Band definitions resolved to bin indices for the sample rate.
    let binLo: UnsafeMutablePointer<Int32>
    let binHi: UnsafeMutablePointer<Int32>
    /// Current window edges in dB, tracking the level this band is
    /// producing.
    let windowHiDB: UnsafeMutablePointer<Float>
    let windowLoDB: UnsafeMutablePointer<Float>

    init() {
        let n = Self.fftSize
        mono = .allocate(capacity: n)
        ring = .allocate(capacity: n)
        ring.initialize(repeating: 0, count: n)
        realp = .allocate(capacity: Self.binCount)
        imagp = .allocate(capacity: Self.binCount)
        magnitudes = .allocate(capacity: Self.binCount)
        binLo = .allocate(capacity: AudioSpectrum.bandCount)
        binHi = .allocate(capacity: AudioSpectrum.bandCount)
        windowHiDB = .allocate(capacity: AudioSpectrum.bandCount)
        windowLoDB = .allocate(capacity: AudioSpectrum.bandCount)
        // Seeded for the common rate; `adopt(format:)` corrects it
        // if the source turns out to be 48kHz or Hi-Res.
        resolveBins(sampleRate: 44_100)
        resetWindows()
    }

    deinit {
        mono.deallocate()
        ring.deallocate()
        realp.deallocate()
        imagp.deallocate()
        magnitudes.deallocate()
        binLo.deallocate()
        binHi.deallocate()
        windowHiDB.deallocate()
        windowLoDB.deallocate()
    }

    /// Start from the calibrated windows rather than inheriting
    /// the last track's loudness.
    func resetWindows() {
        for i in 0..<AudioSpectrum.bandCount {
            let band = Self.bandEdges[i]
            windowHiDB[i] = band.ceilingDB
            windowLoDB[i] = band.floorDB
        }
    }

    func adopt(format: AudioStreamBasicDescription) {
        sampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44_100
        channelCount = max(1, Int(format.mChannelsPerFrame))
        isInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
        resolveBins(sampleRate: sampleRate)
        resetWindows()
    }

    private func resolveBins(sampleRate: Double) {
        // Resolve each band to bin indices once, here, so the
        // process callback touches nothing but plain buffers.
        let binWidth = Float(sampleRate) / Float(Self.fftSize)
        for i in 0..<AudioSpectrum.bandCount {
            let band = Self.bandEdges[i]
            binLo[i] = Int32(max(1, Int(band.low / binWidth)))
            binHi[i] = Int32(min(Self.binCount - 1, Int(band.high / binWidth)))
        }
    }
}

#if os(macOS)
/// Backing storage for the tap. Read by `AudioSpectrum` on the main actor and
/// written from the engine's audio thread; every field it exposes is a plain
/// `Float` slot, so a torn read costs at most one slightly stale bar.
#else
/// Backing storage for the tap. Held by `AudioSpectrum` on the main actor and by
/// the tap's `clientInfo` on the audio thread; every field it exposes is a plain
/// `Float` slot, so a torn read costs at most one slightly stale bar.
#endif

private final class SpectrumStore: @unchecked Sendable {
    /// FFT window. 512 samples ≈ 12ms at 44.1kHz — fast enough to feel reactive,
    /// long enough to resolve bass.
    private static let fftSize = SpectrumAnalysisScratch.fftSize
    private static let log2n = vDSP_Length(9)   // 2^9 == 512
    private static let binCount = SpectrumAnalysisScratch.binCount

    /// Published band levels, written by the audio thread, read by the UI.
    private let levels: UnsafeMutablePointer<Float>
    /// Whether the tap has produced audio recently.
    private let liveFlag: UnsafeMutablePointer<Int32>

    /// The Hann window and FFT setup are read-only once built, so
    /// both decks share them; everything written per block lives in
    /// the per-tap scratch.
    private let window: UnsafeMutablePointer<Float>
    /// The macOS engine tap's scratch (one mixer, one tap). iOS taps
    /// each carry their own in their context.
    let defaultScratch = SpectrumAnalysisScratch()
    /// Raw mono samples for the waveform view: the last ~1s of audio.
    /// Preallocated; written by the audio thread, read by the UI. Same
    /// torn-read tolerance as `levels`: a stale sample costs one frame.
    private let waveformRing: UnsafeMutablePointer<Float>
    private let waveformHead: UnsafeMutablePointer<Int32>
    private static let waveformCapacity = 48_000
    private let fftSetup: FFTSetup?

    init() {
        let n = Self.fftSize
        levels = .allocate(capacity: AudioSpectrum.bandCount)
        levels.initialize(repeating: 0, count: AudioSpectrum.bandCount)
        liveFlag = .allocate(capacity: 1)
        liveFlag.initialize(to: 0)
        window = .allocate(capacity: n)
        waveformRing = .allocate(capacity: Self.waveformCapacity)
        waveformRing.initialize(repeating: 0, count: Self.waveformCapacity)
        waveformHead = .allocate(capacity: 1)
        waveformHead.initialize(to: 0)
        fftSetup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2))
        vDSP_hann_window(window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
    }

    deinit {
        levels.deallocate()
        liveFlag.deallocate()
        window.deallocate()
        waveformRing.deallocate()
        waveformHead.deallocate()
        if let fftSetup { vDSP_destroy_fftsetup(fftSetup) }
    }

    var isLive: Bool { liveFlag.pointee != 0 }

    func level(at index: Int) -> Float {
        guard index >= 0, index < AudioSpectrum.bandCount else { return 0 }
        return levels[index]
    }

    func reset() {
        for i in 0..<AudioSpectrum.bandCount {
            levels[i] = 0
        }
        defaultScratch.resetWindows()
        liveFlag.pointee = 0
        // Silence the waveform too: a new track grows its wave in from flat
        // instead of flashing the previous track's tail.
        waveformRing.update(repeating: 0, count: Self.waveformCapacity)
        waveformHead.pointee = 0
    }

    /// Copy the latest `sampleCount` raw mono samples into a fresh array,
    /// oldest first. Main thread only; the copy is plain memcpy out of the
    /// preallocated ring. Short of data (right after a reset) the front is
    /// silence, because the ring is zeroed on reset and only real samples
    /// ever overwrite it.
    func waveformSnapshot(sampleCount: Int) -> [Float] {
        let count = min(max(sampleCount, 0), Self.waveformCapacity)
        var out = [Float](repeating: 0, count: count)
        guard count > 0 else { return out }
        let capacity = Self.waveformCapacity
        let head = Int(waveformHead.pointee)
        // `count <= capacity` and `head >= 0`, so one `+ capacity` is enough
        // to bring a negative start back into range.
        let start = (head - count + capacity) % capacity
        out.withUnsafeMutableBufferPointer { dst in
            guard let base = dst.baseAddress else { return }
            if start + count <= capacity {
                memcpy(base, waveformRing.advanced(by: start),
                       count * MemoryLayout<Float>.size)
            } else {
                let first = capacity - start
                memcpy(base, waveformRing.advanced(by: start),
                       first * MemoryLayout<Float>.size)
                memcpy(base.advanced(by: first), waveformRing,
                       (count - first) * MemoryLayout<Float>.size)
            }
        }
        return out
    }

    /// R1: bucket the latest `sampleCount` raw mono samples straight out
    /// of the ring — min/max per bucket, oldest first — without copying
    /// them into a 24k snapshot array first. Boundaries come from
    /// `AudioSpectrum.bucketBounds`, the same function
    /// `VisualizerStyle.waveformBuckets` uses, so the view's output is
    /// unchanged; only the intermediate allocation is gone. Short of
    /// data the front is silence, as with the snapshot.
    func waveformBucketRanges(sampleCount: Int, bucketCount: Int) -> [(min: Float, max: Float)] {
        guard bucketCount > 0 else { return [] }
        let count = min(max(sampleCount, 0), Self.waveformCapacity)
        guard count > 0 else { return [] }
        let buckets = min(bucketCount, count)
        let capacity = Self.waveformCapacity
        let head = Int(waveformHead.pointee)
        // Same start as `waveformSnapshot`: `count <= capacity` and
        // `head >= 0`, so one `+ capacity` is enough to bring a negative
        // start back into range.
        let start = (head - count + capacity) % capacity
        var out: [(min: Float, max: Float)] = []
        out.reserveCapacity(buckets)
        for b in 0..<buckets {
            let (lo, hi) = AudioSpectrum.bucketBounds(sampleCount: count, bucketCount: buckets, bucket: b)
            guard hi > lo else {
                out.append((min: 0, max: 0))
                continue
            }
            var minV: Float = 1
            var maxV: Float = -1
            for i in lo..<hi {
                let v = min(max(waveformRing[(start + i) % capacity], -1), 1)
                if v < minV { minV = v }
                if v > maxV { maxV = v }
            }
            out.append((min: minV, max: maxV))
        }
        return out
    }

    // MARK: Tap plumbing

    #if os(macOS)
    /// Analyze one buffer from the engine's mixer tap.
    ///
    /// The mixer hands us non-interleaved float in practice; `process` reads the
    /// first buffer of the list either way, which is the left channel there and
    /// the interleaved frames if the format ever changes under us.
    func ingest(_ buffer: AVAudioPCMBuffer) {
        adoptIfNeeded(buffer.format.streamDescription.pointee)
        analyzeBuffer(buffer.mutableAudioBufferList, frames: Int(buffer.frameLength),
                      scratch: defaultScratch)
    }

    /// Re-resolve the band bins when the source format actually changes.
    /// Called per buffer, so the common case must be the early return: `adopt`
    /// also re-seeds the tracking windows, and doing that every buffer would
    /// freeze them at their calibrated defaults.
    private func adoptIfNeeded(_ format: AudioStreamBasicDescription) {
        let interleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
        guard format.mSampleRate != defaultScratch.sampleRate
            || Int(format.mChannelsPerFrame) != defaultScratch.channelCount
            || interleaved != defaultScratch.isInterleaved else { return }
        defaultScratch.adopt(format: format)
    }
    #else
    /// Build a tap and its per-tap context. The tap holds an unmanaged +1
    /// reference to the context; `finalize` gives it back. The context
    /// carries the shared store (FFT + user EQ) and this tap's own
    /// effects chain — AutoMix trim, vocal cut, spatial, reverb and
    /// dynamics — so two taps on one store, the two decks of a
    /// hand-over, shape their own audio while analyzing into the same
    /// levels. No effect state is shared between the decks.
    func makeTap() -> (tap: MTAudioProcessingTap, context: SpectrumTapContext)? {
        let context = SpectrumTapContext(store: self)
        let retained = Unmanaged.passRetained(context)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(retained.toOpaque()),
            init: { _, clientInfo, storageOut in storageOut.pointee = clientInfo },
            finalize: { tap in
                Unmanaged<SpectrumTapContext>
                    .fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, format in
                let context = Unmanaged<SpectrumTapContext>
                    .fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                context.scratch.adopt(format: format.pointee)
                context.equalizer.configure(format: format.pointee)
                context.autoMixEQ.configure(format: format.pointee)
                context.vocalCut.configure(format: format.pointee)
                context.widener.configure(format: format.pointee)
                context.crossfeed.configure(format: format.pointee)
                context.surround3d.configure(format: format.pointee)
                context.orbit8d.configure(format: format.pointee)
                context.reverb.configure(format: format.pointee)
                context.dynamics.configure(format: format.pointee)
            },
            // Deliberately no unprepare: on a track change the outgoing tap tears
            // down after the incoming one is already feeding us, so clearing here
            // would blank the new track's first frames. `PlayerService` resets
            // explicitly at the points where silence is actually correct.
            unprepare: nil,
            process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(
                    tap, numberFrames, bufferListInOut, flagsOut, nil, numberFramesOut)
                guard status == noErr else { return }
                let context = Unmanaged<SpectrumTapContext>
                    .fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                context.process(bufferListInOut, frames: Int(numberFramesOut.pointee))
            }
        )

        var tap: MTAudioProcessingTap?
        let err = MTAudioProcessingTapCreate(
            kCFAllocatorDefault, &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        guard err == noErr, let tap else {
            // `finalize:` will never run, so hand the retain back by hand.
            retained.release()
            return nil
        }
        return (tap, context)
    }
    #endif

    /// One tap's own state: the shared store it analyzes into, and
    /// this tap's own effects chain (AutoMix trim, vocal cut, spatial,
    /// reverb, dynamics). The main deck and the spare deck each get
    /// one, on the same store, so the spectrum keeps flowing through
    /// a hand-over while each deck carries its own effect state.
    #if os(iOS)
    final class SpectrumTapContext: @unchecked Sendable {
        let store: SpectrumStore
        /// This tap's own user EQ. It used to live on the shared store,
        /// so during an AutoMix hand-over both decks' realtime threads
        /// wrote the same filter state — and a spare tap's prepare
        /// reallocated its state arrays under the main deck's process.
        /// The target gains arrive through the published C parameter
        /// store, so each tap adopts them independently.
        /// This tap's own analysis scratch. It used to live on the
        /// shared store, so during a hand-over both decks' realtime
        /// threads wrote the same FFT buffers, format and tracking
        /// windows — each deck's analysis overwrote the other's.
        let scratch = SpectrumAnalysisScratch()
        let equalizer = GraphicEqualizerDSP()
        let autoMixEQ = AutoMixEqualizerDSP()
        let vocalCut = VocalCutDSP()
        let widener = StereoWidenerDSP()
        let crossfeed = CrossfeedDSP()
        let surround3d = Surround3DDSP()
        let orbit8d = Orbit8DDSP()
        let reverb = ReverbDSP()
        let dynamics = DynamicsDSP()

        init(store: SpectrumStore) {
            self.store = store
        }

        /// User EQ first, then this tap's AutoMix trim, then the
        /// accompaniment cut, then the spatial stage (widener,
        /// crossfeed, 3D or 8D — a single choice, so only one of
        /// them ever does anything), then the reverb send, then the
        /// dynamics stage (leveling or night — a single choice),
        /// then the shared analysis — so the levels describe what
        /// the listener hears.
        func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
            equalizer.process(bufferList, frames: frames)
            autoMixEQ.process(bufferList, frames: frames)
            vocalCut.process(bufferList, frames: frames)
            widener.process(bufferList, frames: frames)
            crossfeed.process(bufferList, frames: frames)
            surround3d.process(bufferList, frames: frames)
            orbit8d.process(bufferList, frames: frames)
            reverb.process(bufferList, frames: frames)
            dynamics.process(bufferList, frames: frames)
            store.analyzeBuffer(bufferList, frames: frames, scratch: scratch)
        }
    }
    #endif

    /// Envelope time constants in seconds: rise fast so transients register,
    /// fall slowly so the bars read as motion rather than flicker. A slow release
    /// smears beats together and the bars stop reading as movement at all.
    private static let attackSeconds: Float = 0.03
    private static let releaseSeconds: Float = 0.16

    /// Each band's window tracks both edges of the level it actually sees.
    ///
    /// A fixed window can't serve both a sparse acoustic mix and a dense,
    /// heavily-limited one. The loud mix doesn't merely sit higher — it barely
    /// moves, riding a few dB under its limiter, so any window wide enough for
    /// the acoustic track renders it as four motionless bars. Tracking both
    /// edges lets the window slide *and* close in, so a small dynamic range is
    /// spread across the full height instead of vanishing.
    ///
    /// How fast the window closes back in once the extremes stop arriving. Slow
    /// enough that the window describes the passage, not the current beat.
    private static let windowRelaxDBPerSecond: Float = 1.0

    /// How fast each edge reaches out to a new extreme. Snapping to the exact
    /// min/max instead lets one freak-quiet frame set the floor tens of dB below
    /// anything the music does, and the window then describes that outlier for
    /// the rest of the song. The lower edge is the more exposed of the two, so
    /// it moves more cautiously.
    private static let windowRiseSeconds: Float = 0.15
    private static let windowFallSeconds: Float = 0.5

    /// Never let the window close below this, or a quiet passage gets stretched
    /// until its noise floor looks like music.
    private static let minWindowDB: Float = 6

    /// Nor let it open wider than this. Without a cap, one outlier sets an edge
    /// that takes minutes to relax back, and everything in between reads flat.
    private static let maxWindowDB: Float = 42

    /// Frames below this carry no signal at all — digital silence lands near
    /// -180dB. They must not touch the window, or leading silence drags its
    /// floor to the numeric bottom and the whole track plays out against it.
    private static let noSignalDB: Float = -95

    /// A band whose upper edge sits below this reads as silence.
    private static let silenceDB: Float = -70


    /// The FFT + waveform analysis step, run on the buffer after shaping.
    fileprivate func analyzeBuffer(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames: Int,
                                   scratch: SpectrumAnalysisScratch) {
        guard frames > 0 else { return }
        let abl = UnsafeMutableAudioBufferListPointer(bufferList)
        guard let first = abl.first, let raw = first.mData else { return }

        let n = Self.fftSize
        let src = raw.bindMemory(to: Float.self,
                                 capacity: Int(first.mDataByteSize) / MemoryLayout<Float>.size)
        let floatCount = Int(first.mDataByteSize) / MemoryLayout<Float>.size
        let available = scratch.isInterleaved && scratch.channelCount > 1
            ? min(frames, floatCount / scratch.channelCount)
            : min(frames, floatCount)
        guard available > 0 else { return }

        // Walk the whole buffer in FFT-sized blocks. The tap can hand us far more
        // than one window at a time; analyzing only the first block would drop
        // most of the audio and — because the envelope advances once per call —
        // stretch every time constant by however many blocks went unread.
        var offset = 0
        while offset + n <= available {
            if scratch.isInterleaved, scratch.channelCount > 1 {
                let base = src.advanced(by: offset * scratch.channelCount)
                vDSP_vadd(base, vDSP_Stride(scratch.channelCount),
                          base.advanced(by: 1), vDSP_Stride(scratch.channelCount),
                          scratch.ring, 1, vDSP_Length(n))
                var half: Float = 0.5
                vDSP_vsmul(scratch.ring, 1, &half, scratch.ring, 1, vDSP_Length(n))
            } else {
                memcpy(scratch.ring, src.advanced(by: offset), n * MemoryLayout<Float>.size)
            }
            // The mono block is in the scratch ring now: stash it for
            // the waveform view before `analyze` reads it. One memcpy,
            // no allocation.
            stashWaveform(scratch.ring, count: n)
            analyze(blockFrames: n, scratch: scratch)
            offset += n
        }
    }

    /// Copy one mono block into the waveform ring. Audio thread only;
    /// allocation-free, lock-free. The head advances in a single store
    /// after the copy, so a reader sees either the old head or the new
    /// one, never a half-advanced block.
    private func stashWaveform(_ samples: UnsafeMutablePointer<Float>, count: Int) {
        let capacity = Self.waveformCapacity
        let head = Int(waveformHead.pointee)
        if head + count <= capacity {
            memcpy(waveformRing.advanced(by: head), samples,
                   count * MemoryLayout<Float>.size)
        } else {
            let first = capacity - head
            memcpy(waveformRing.advanced(by: head), samples,
                   first * MemoryLayout<Float>.size)
            memcpy(waveformRing, samples.advanced(by: first),
                   (count - first) * MemoryLayout<Float>.size)
        }
        waveformHead.pointee = Int32((head + count) % capacity)
    }

    /// One FFT over the scratch ring, folded into the published levels.
    private func analyze(blockFrames: Int, scratch: SpectrumAnalysisScratch) {
        guard let fftSetup else { return }
        let n = Self.fftSize
        let take = blockFrames

        vDSP_vmul(scratch.ring, 1, window, 1, scratch.mono, 1, vDSP_Length(n))

        var split = DSPSplitComplex(realp: scratch.realp, imagp: scratch.imagp)
        scratch.mono.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) { ptr in
            vDSP_ctoz(ptr, 2, &split, 1, vDSP_Length(n / 2))
        }
        vDSP_fft_zrip(fftSetup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))
        vDSP_zvabs(&split, 1, scratch.magnitudes, 1, vDSP_Length(Self.binCount))

        // vDSP's real FFT returns doubled magnitudes; scale back before dB.
        var scale: Float = 1.0 / Float(2 * n)
        vDSP_vsmul(scratch.magnitudes, 1, &scale, scratch.magnitudes, 1, vDSP_Length(Self.binCount))

        var sawSignal = false

        // Smoothing coefficients derived from elapsed time, so the envelope
        // behaves the same whatever buffer size the tap hands us.
        let dt = Float(take) / Float(scratch.sampleRate)
        let attackCoefficient = 1 - expf(-dt / Self.attackSeconds)
        let releaseCoefficient = 1 - expf(-dt / Self.releaseSeconds)
        let relax = Self.windowRelaxDBPerSecond * dt
        let riseCoefficient = 1 - expf(-dt / Self.windowRiseSeconds)
        let fallCoefficient = 1 - expf(-dt / Self.windowFallSeconds)

        for i in 0..<AudioSpectrum.bandCount {
            let lo = Int(scratch.binLo[i])
            let hi = Int(scratch.binHi[i])
            guard hi >= lo else { continue }

            var sum: Float = 0
            vDSP_sve(scratch.magnitudes.advanced(by: lo), 1, &sum, vDSP_Length(hi - lo + 1))
            let mean = sum / Float(hi - lo + 1)
            if mean > 1e-7 { sawSignal = true }

            let db = 20 * log10f(max(mean, 1e-9))

            // Move the window's edges toward what this band is actually doing:
            // snap out to a new extreme, creep back in otherwise.
            var hiDB = scratch.windowHiDB[i]
            var loDB = scratch.windowLoDB[i]
            // Reach out toward a new extreme, relax back when none arrives.
            // Silent frames are skipped entirely.
            if db > Self.noSignalDB {
                if db > hiDB { hiDB += (db - hiDB) * riseCoefficient } else { hiDB -= relax }
                if db < loDB { loDB += (db - loDB) * fallCoefficient } else { loDB += relax }
                if hiDB - loDB > Self.maxWindowDB {
                    loDB = hiDB - Self.maxWindowDB
                }
                if hiDB - loDB < Self.minWindowDB {
                    let mid = (hiDB + loDB) * 0.5
                    hiDB = mid + Self.minWindowDB * 0.5
                    loDB = mid - Self.minWindowDB * 0.5
                }
            }
            scratch.windowHiDB[i] = hiDB
            scratch.windowLoDB[i] = loDB

            var target: Float = 0
            if hiDB > Self.silenceDB {
                target = (db - loDB) / (hiDB - loDB)
                target = min(max(target, 0), 1)
            }

            let previous = levels[i]
            let coefficient = target > previous ? attackCoefficient : releaseCoefficient
            levels[i] = previous + (target - previous) * coefficient
        }

        if sawSignal { liveFlag.pointee = 1 }
    }
}
