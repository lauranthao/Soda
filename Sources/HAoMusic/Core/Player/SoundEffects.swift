import AudioToolbox
import AVFoundation
import Foundation
import HAoAudioDSP

enum SoundEffectPreset: String, CaseIterable, Identifiable, Sendable {
    case original
    case pop
    case rock
    case electronic
    case classical
    case jazz
    case deepBass
    case clearVocal
    case hiphop
    case dance
    case folk
    case rnb
    case lightMusic
    case lateNight
    case podcast
    case bright
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .original: return String(localized: "原声")
        case .pop: return String(localized: "流行")
        case .rock: return String(localized: "摇滚")
        case .electronic: return String(localized: "电子")
        case .classical: return String(localized: "古典")
        case .jazz: return String(localized: "爵士")
        case .deepBass: return String(localized: "超重低音")
        case .clearVocal: return String(localized: "清澈人声")
        case .hiphop: return String(localized: "嘻哈")
        case .dance: return String(localized: "舞曲")
        case .folk: return String(localized: "民谣")
        case .rnb: return String(localized: "R&B")
        case .lightMusic: return String(localized: "轻音乐")
        case .lateNight: return String(localized: "深夜")
        case .podcast: return String(localized: "播客")
        case .bright: return String(localized: "明亮")
        case .custom: return String(localized: "自定义")
        }
    }

    var systemImage: String {
        switch self {
        case .original: return "waveform"
        case .pop: return "sparkles"
        case .rock: return "guitars.fill"
        case .electronic: return "bolt.fill"
        case .classical: return "music.quarternote.3"
        case .jazz: return "pianokeys"
        case .deepBass: return "speaker.wave.3.fill"
        case .clearVocal: return "mic.fill"
        case .hiphop: return "music.mic"
        case .dance: return "opticaldisc.fill"
        case .folk: return "music.note"
        case .rnb: return "moon.stars.fill"
        case .lightMusic: return "wind"
        case .lateNight: return "moon.fill"
        case .podcast: return "mic.circle.fill"
        case .bright: return "sun.max.fill"
        case .custom: return "slider.vertical.3"
        }
    }

    var effectDescription: String {
        switch self {
        case .original:
            return String(localized: "保留音乐原本的频率与动态")
        case .pop:
            return String(localized: "提亮节奏与旋律，让整体听感更鲜明")
        case .rock:
            return String(localized: "增强低频冲击与高频亮度，突出吉他和鼓点")
        case .electronic:
            return String(localized: "强化低频下潜与空气感，营造更强电子氛围")
        case .classical:
            return String(localized: "保持中频自然，提升乐器层次与空间细节")
        case .jazz:
            return String(localized: "温暖低频并柔和提升高频，突出器乐质感")
        case .deepBass:
            return String(localized: "显著增强低频下潜与弹性，适合强节奏音乐")
        case .clearVocal:
            return String(localized: "收紧低频并抬升中高频，让歌声更靠前")
        case .hiphop:
            return String(localized: "加重低频与节奏冲击，突出人声律动")
        case .dance:
            return String(localized: "强化低频与高频能量，舞曲节奏更澎湃")
        case .folk:
            return String(localized: "温和提升中低频，保留吉他与人声的自然感")
        case .rnb:
            return String(localized: "低频饱满、中频顺滑，突出律动与人声")
        case .lightMusic:
            return String(localized: "轻微提亮高频，听感清透舒缓")
        case .lateNight:
            return String(localized: "固定均衡：低频与高频微提，小音量下细节不丢失")
        case .podcast:
            return String(localized: "压低低频、抬升中频，人声清晰易听")
        case .bright:
            return String(localized: "抬升高频，整体更通透明亮")
        case .custom:
            return String(localized: "按照均衡器设置调整各个频段")
        }
    }

    func configuration(custom: EqualizerConfiguration) -> EqualizerConfiguration {
        switch self {
        case .original:
            return .flat
        case .pop:
            return EqualizerConfiguration(gains: [0, 1, 2, 1, -1, -1, 1, 2, 2, 1])
        case .rock:
            return EqualizerConfiguration(gains: [3, 2, 1, -1, -2, -1, 1, 3, 3, 2])
        case .electronic:
            return EqualizerConfiguration(gains: [4, 3, 1, 0, -1, 0, 1, 3, 4, 3])
        case .classical:
            return EqualizerConfiguration(gains: [-1, 0, 0, -1, -1, 0, 1, 2, 3, 3])
        case .jazz:
            return EqualizerConfiguration(gains: [2, 1, 0, 1, -1, -1, 0, 1, 2, 2])
        case .deepBass:
            return EqualizerConfiguration(gains: [6, 5, 4, 2, 0, -1, -2, -2, -1, 0])
        case .clearVocal:
            return EqualizerConfiguration(gains: [-2, -2, -1, 0, 1, 3, 4, 3, 1, 0])
        case .hiphop:
            return EqualizerConfiguration(gains: [5, 4, 3, 0, -1, 0, 1, 2, 3, 1])
        case .dance:
            return EqualizerConfiguration(gains: [3, 4, 2, 0, -2, -1, 1, 3, 4, 3])
        case .folk:
            return EqualizerConfiguration(gains: [1, 1, 2, 1, 0, 0, 1, 2, 1, 0])
        case .rnb:
            return EqualizerConfiguration(gains: [3, 3, 2, 1, 0, 1, 2, 1, 0, -1])
        case .lightMusic:
            return EqualizerConfiguration(gains: [0, 0, 1, 0, 0, 0, 1, 2, 3, 2])
        case .lateNight:
            return EqualizerConfiguration(gains: [4, 3, 2, 0, -1, -1, 0, 2, 3, 3])
        case .podcast:
            return EqualizerConfiguration(gains: [-4, -3, -2, -1, 0, 2, 3, 3, 1, -1])
        case .bright:
            return EqualizerConfiguration(gains: [0, 0, 0, -1, -1, 0, 2, 3, 4, 3])
        case .custom:
            return custom
        }
    }
}

struct EqualizerConfiguration: Equatable, Sendable {
    static let frequencies: [Float] = [31, 62, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
    static let gainRange: ClosedRange<Float> = -12...12
    static let bandCount = 10
    static let flat = EqualizerConfiguration(gains: [Float](repeating: 0, count: bandCount))

    let gains: [Float]

    init(gains: [Float]) {
        guard gains.count == Self.bandCount, gains.allSatisfy(\.isFinite) else {
            self.gains = [Float](repeating: 0, count: Self.bandCount)
            return
        }
        self.gains = gains.map { min(max($0, Self.gainRange.lowerBound), Self.gainRange.upperBound) }
    }

    init(storedValues: [Any]?) {
        let values = storedValues?.compactMap { value -> Float? in
            if let number = value as? NSNumber { return number.floatValue }
            return nil
        } ?? []
        self.init(gains: values)
    }

    var storedValues: [Double] { gains.map(Double.init) }

    static func frequencyLabel(at index: Int) -> String {
        guard frequencies.indices.contains(index) else { return "" }
        let frequency = frequencies[index]
        if frequency >= 1_000 {
            let value = frequency / 1_000
            return value.rounded() == value
                ? "\(Int(value))k"
                : String(format: "%.1fk", value)
        }
        return "\(Int(frequency))"
    }
}

struct SoundEffectParameters: Equatable, Sendable {
    let gains: [Float]
    let preampDB: Float
    let isBypassed: Bool

    init(preset: SoundEffectPreset, custom: EqualizerConfiguration,
         replayGainDB: Double = 0) {
        let configuration = preset.configuration(custom: custom)
        gains = configuration.gains
        // The loudness trim rides the same preamp stage as the EQ's
        // headroom compensation: one gain, smoothed by the tap. A
        // flat EQ with a trim is not bypassed — the trim is the
        // whole point of the stage then.
        let trim = replayGainDB.isFinite
            ? Float(min(max(replayGainDB, PerTrackTuning.gainRangeDB.lowerBound),
                        PerTrackTuning.gainRangeDB.upperBound))
            : 0
        let flat = configuration.gains.allSatisfy { abs($0) < 0.0001 }
        preampDB = (flat
            ? 0
            : EqualizerMath.automaticPreampDB(gains: configuration.gains, sampleRate: 48_000))
            + trim
        isBypassed = flat && abs(preampDB) < 0.0001
    }
}

enum SoundEffectPreferences {
    static func preset(from defaults: UserDefaults, key: String) -> SoundEffectPreset {
        defaults.string(forKey: key).flatMap(SoundEffectPreset.init(rawValue:)) ?? .original
    }

    static func customConfiguration(from defaults: UserDefaults, key: String) -> EqualizerConfiguration {
        EqualizerConfiguration(storedValues: defaults.array(forKey: key))
    }

    static func save(preset: SoundEffectPreset, custom: EqualizerConfiguration,
                     to defaults: UserDefaults, presetKey: String, customKey: String) {
        defaults.set(preset.rawValue, forKey: presetKey)
        defaults.set(custom.storedValues, forKey: customKey)
    }
}

enum SoundEffectParameterStore {
    @discardableResult
    static func publish(_ parameters: SoundEffectParameters) -> UInt32 {
        parameters.gains.withUnsafeBufferPointer { gains in
            HAoEqualizerPublish(gains.baseAddress, parameters.preampDB, parameters.isBypassed)
        }
    }

    static func reset() {
        HAoEqualizerReset()
    }
}

// MARK: - Sound effects (spatial / reverb / accompaniment / dynamics)

/// Spatial effect: single choice — the wideners and the crossfeed pull
/// the stereo image in opposite directions, so only one may be active.
enum SpatialEffect: String, CaseIterable, Identifiable, Sendable {
    case off
    case widener
    case surround3d
    case orbit8d
    case crossfeed

    var id: String { rawValue }

    /// C integer for the HAoEffects store (0 = off).
    var cValue: Int32 {
        switch self {
        case .off: return 0
        case .widener: return 1
        case .surround3d: return 2
        case .orbit8d: return 3
        case .crossfeed: return 4
        }
    }

    init(cValue: Int32) {
        switch cValue {
        case 1: self = .widener
        case 2: self = .surround3d
        case 3: self = .orbit8d
        case 4: self = .crossfeed
        default: self = .off
        }
    }

    var displayName: String {
        switch self {
        case .off: return String(localized: "关闭")
        case .widener: return String(localized: "声场扩展")
        case .surround3d: return String(localized: "3D环绕")
        case .orbit8d: return String(localized: "8D环绕")
        case .crossfeed: return String(localized: "耳机串音")
        }
    }

    var systemImage: String {
        switch self {
        case .off: return "xmark.circle"
        case .widener: return "arrow.left.and.right"
        case .surround3d: return "rotate.3d"
        case .orbit8d: return "arrow.triangle.2.circlepath"
        case .crossfeed: return "headphones"
        }
    }

    var effectDescription: String {
        switch self {
        case .off:
            return String(localized: "不改变声场")
        case .widener:
            return String(localized: "加宽立体声声场，乐器分布更开")
        case .surround3d:
            return String(localized: "加入头部相关的延时与声像，营造环绕感")
        case .orbit8d:
            return String(localized: "声像缓慢环绕转动")
        case .crossfeed:
            return String(localized: "左右声道轻微串音，耳机听感更自然")
        }
    }
}

/// Reverb scene: single choice, send-style, stacks with spatial,
/// accompaniment and dynamics.
enum ReverbScene: String, CaseIterable, Identifiable, Sendable {
    case off
    case hall
    case theater
    case ktv
    case bathroom

    var id: String { rawValue }

    /// C integer for the HAoEffects store (0 = off).
    var cValue: Int32 {
        switch self {
        case .off: return 0
        case .hall: return 1
        case .theater: return 2
        case .ktv: return 3
        case .bathroom: return 4
        }
    }

    init(cValue: Int32) {
        switch cValue {
        case 1: self = .hall
        case 2: self = .theater
        case 3: self = .ktv
        case 4: self = .bathroom
        default: self = .off
        }
    }

    var displayName: String {
        switch self {
        case .off: return String(localized: "关闭")
        case .hall: return String(localized: "音乐厅")
        case .theater: return String(localized: "剧场")
        case .ktv: return String(localized: "KTV")
        case .bathroom: return String(localized: "浴室")
        }
    }

    var systemImage: String {
        switch self {
        case .off: return "xmark.circle"
        case .hall: return "music.note.house"
        case .theater: return "theatermasks"
        case .ktv: return "mic.fill"
        case .bathroom: return "shower.fill"
        }
    }

    var effectDescription: String {
        switch self {
        case .off:
            return String(localized: "不加混响")
        case .hall:
            return String(localized: "长混响，适合古典与现场感")
        case .theater:
            return String(localized: "中等混响，舞台感")
        case .ktv:
            return String(localized: "短混响加早期反射，唱歌氛围")
        case .bathroom:
            return String(localized: "明亮短混响")
        }
    }
}

/// Dynamics: single slot — leveling and night compression both ride
/// the gain, so only one may be active.
enum DynamicsMode: String, CaseIterable, Identifiable, Sendable {
    case off
    case leveling
    case night

    var id: String { rawValue }

    /// C integer for the HAoEffects store (0 = off).
    var cValue: Int32 {
        switch self {
        case .off: return 0
        case .leveling: return 1
        case .night: return 2
        }
    }

    init(cValue: Int32) {
        switch cValue {
        case 1: self = .leveling
        case 2: self = .night
        default: self = .off
        }
    }

    var displayName: String {
        switch self {
        case .off: return String(localized: "关闭")
        case .leveling: return String(localized: "音量均衡")
        case .night: return String(localized: "夜间压缩")
        }
    }

    var systemImage: String {
        switch self {
        case .off: return "xmark.circle"
        case .leveling: return "waveform.path"
        case .night: return "moon.fill"
        }
    }

    var effectDescription: String {
        switch self {
        case .off:
            return String(localized: "不调整动态")
        case .leveling:
            return String(localized: "缓慢自动增益，大小声更均匀")
        case .night:
            return String(localized: "动态压缩：压住突然的大声，深夜小音量不吵人")
        }
    }
}

/// The four effects selections as one publishable block. The EQ preset
/// is a separate stage and a separate store.
struct EffectsParameters: Equatable, Sendable {
    let spatial: SpatialEffect
    let reverb: ReverbScene
    /// Lead-vocal level, 1 = original vocal, 0 = accompaniment only.
    /// The cut amount is derived in `VocalCutDSP`.
    let vocalLevel: Float
    let dynamics: DynamicsMode

    init(spatial: SpatialEffect, reverb: ReverbScene,
         vocalLevel: Float, dynamics: DynamicsMode) {
        self.spatial = spatial
        self.reverb = reverb
        self.vocalLevel = vocalLevel.isFinite
            ? min(max(vocalLevel, 0), 1) : 1
        self.dynamics = dynamics
    }

    /// The old accompaniment switch, as a level: on was a fixed 70%
    /// cut, which is level 0.3 under the derived amount.
    init(spatial: SpatialEffect, reverb: ReverbScene,
         accompanimentEnabled: Bool, dynamics: DynamicsMode) {
        self.init(spatial: spatial, reverb: reverb,
                  vocalLevel: accompanimentEnabled ? 0.3 : 1,
                  dynamics: dynamics)
    }

    var accompanimentEnabled: Bool { vocalLevel < 0.999 }

    static let allOff = EffectsParameters(
        spatial: .off, reverb: .off, vocalLevel: 1, dynamics: .off)
}

enum EffectsPreferences {
    static func spatial(from defaults: UserDefaults, key: String) -> SpatialEffect {
        defaults.string(forKey: key).flatMap(SpatialEffect.init(rawValue:)) ?? .off
    }

    static func reverb(from defaults: UserDefaults, key: String) -> ReverbScene {
        defaults.string(forKey: key).flatMap(ReverbScene.init(rawValue:)) ?? .off
    }

    static func dynamics(from defaults: UserDefaults, key: String) -> DynamicsMode {
        defaults.string(forKey: key).flatMap(DynamicsMode.init(rawValue:)) ?? .off
    }

    static func accompaniment(from defaults: UserDefaults, key: String) -> Bool {
        defaults.bool(forKey: key)
    }

    /// The stored vocal level, migrating the old accompaniment
    /// switch: a listener who had it on keeps the same 70% cut
    /// (level 0.3) until they move the slider themselves.
    static func vocalLevel(from defaults: UserDefaults, key: String,
                           legacyKey: String) -> Float {
        if let stored = defaults.object(forKey: key) as? Double, stored.isFinite {
            return Float(min(max(stored, 0), 1))
        }
        return defaults.bool(forKey: legacyKey) ? 0.3 : 1
    }
}

enum EffectsParameterStore {
    @discardableResult
    static func publish(_ parameters: EffectsParameters) -> UInt32 {
        HAoEffectsPublish(parameters.spatial.cValue, parameters.reverb.cValue,
                          parameters.vocalLevel, parameters.dynamics.cValue)
    }

    /// Reads the currently published block back from the C store.
    /// Unknown C integers fall back to off.
    static func load() -> EffectsParameters {
        var spatial: Int32 = 0
        var reverb: Int32 = 0
        var vocalLevel: Float = 1
        var dynamics: Int32 = 0
        HAoEffectsLoad(&spatial, &reverb, &vocalLevel, &dynamics)
        return EffectsParameters(
            spatial: SpatialEffect(cValue: spatial),
            reverb: ReverbScene(cValue: reverb),
            vocalLevel: vocalLevel,
            dynamics: DynamicsMode(cValue: dynamics))
    }

    static func reset() {
        HAoEffectsReset()
    }
}

// MARK: - Real-time equalizer

/// Fixed-storage 10-band equalizer used by the iOS MTAudioProcessingTap.
/// Configuration and allocation happen in `configure`; `process` only reads
/// atomics and mutates preallocated arrays.
final class GraphicEqualizerDSP: @unchecked Sendable {
    private static let smoothingSeconds = 0.08
    private static let epsilon: Float = 0.0001

    private var sampleRate: Double = 44_100
    private var channelCount = 2
    private var isInterleaved = true
    private var currentGains = [Float](repeating: 0, count: EqualizerConfiguration.bandCount)
    private var targetGains = [Float](repeating: 0, count: EqualizerConfiguration.bandCount)
    private var coefficients = [BiquadCoefficients](
        repeating: .identity, count: EqualizerConfiguration.bandCount)
    private var states = [BiquadState](
        repeating: .zero, count: EqualizerConfiguration.bandCount * 2)
    private var currentPreampDB: Float = 0
    private var targetPreampDB: Float = 0
    private var smoothingFramesRemaining = 0
    private var lastRevision = UInt32.max
    private var hasFilterHistory = false

    func configure(format: AudioStreamBasicDescription) {
        let nextSampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44_100
        let nextChannelCount = max(1, Int(format.mChannelsPerFrame))
        sampleRate = nextSampleRate
        channelCount = nextChannelCount
        isInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
        states = [BiquadState](
            repeating: .zero, count: EqualizerConfiguration.bandCount * nextChannelCount)
        hasFilterHistory = false
        lastRevision = UInt32.max
        adoptPublishedTarget(force: true)
        for index in currentGains.indices {
            currentGains[index] = targetGains[index]
        }
        currentPreampDB = targetPreampDB
        smoothingFramesRemaining = 0
        rebuildCoefficients()
    }

    func reset() {
        for index in states.indices { states[index] = .zero }
        hasFilterHistory = false
    }

    func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames requestedFrames: Int) {
        guard requestedFrames > 0 else { return }
        adoptPublishedTarget(force: false)
        advanceSmoothing(frames: requestedFrames)

        let transparent = currentGains.allSatisfy { abs($0) < Self.epsilon }
            && abs(currentPreampDB) < Self.epsilon
            && smoothingFramesRemaining == 0
        if transparent {
            if hasFilterHistory { reset() }
            return
        }

        rebuildCoefficients()
        let preamp = powf(10, currentPreampDB / 20)
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        if isInterleaved {
            guard let first = buffers.first, let raw = first.mData else { return }
            let availableFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let channels = min(channelCount, max(1, Int(first.mNumberChannels)))
            let frames = min(requestedFrames, availableFloats / channels)
            let samples = raw.bindMemory(to: Float.self, capacity: availableFloats)
            for channel in 0..<channels {
                processChannel(samples.advanced(by: channel), frames: frames,
                               stride: channels, channel: channel, preamp: preamp)
            }
        } else {
            let channels = min(channelCount, buffers.count)
            for channel in 0..<channels {
                let buffer = buffers[channel]
                guard let raw = buffer.mData else { continue }
                let available = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                let frames = min(requestedFrames, available)
                let samples = raw.bindMemory(to: Float.self, capacity: available)
                processChannel(samples, frames: frames, stride: 1,
                               channel: channel, preamp: preamp)
            }
        }
        hasFilterHistory = true
    }

    private func adoptPublishedTarget(force: Bool) {
        var preamp: Float = 0
        var bypassed = true
        let revision = targetGains.withUnsafeMutableBufferPointer { gains in
            HAoEqualizerLoad(gains.baseAddress, &preamp, &bypassed)
        }
        guard force || revision != lastRevision else { return }
        lastRevision = revision
        if bypassed {
            for index in targetGains.indices { targetGains[index] = 0 }
            targetPreampDB = 0
        } else {
            targetPreampDB = preamp.isFinite ? min(max(preamp, -24), 12) : 0
        }
        smoothingFramesRemaining = max(1, Int(sampleRate * Self.smoothingSeconds))
    }

    private func advanceSmoothing(frames: Int) {
        guard smoothingFramesRemaining > 0 else { return }
        let step = min(frames, smoothingFramesRemaining)
        let fraction = Float(step) / Float(smoothingFramesRemaining)
        for index in currentGains.indices {
            currentGains[index] += (targetGains[index] - currentGains[index]) * fraction
        }
        currentPreampDB += (targetPreampDB - currentPreampDB) * fraction
        smoothingFramesRemaining -= step
        if smoothingFramesRemaining == 0 {
            for index in currentGains.indices {
                currentGains[index] = targetGains[index]
            }
            currentPreampDB = targetPreampDB
        }
    }

    private func rebuildCoefficients() {
        for index in coefficients.indices {
            let frequency = Double(EqualizerConfiguration.frequencies[index])
            coefficients[index] = frequency < sampleRate * 0.45
                ? EqualizerMath.peakingCoefficients(
                    frequency: frequency, gainDB: Double(currentGains[index]),
                    sampleRate: sampleRate)
                : .identity
        }
    }

    private func processChannel(_ samples: UnsafeMutablePointer<Float>, frames: Int,
                                stride: Int, channel: Int, preamp: Float) {
        guard frames > 0 else { return }
        let stateOffset = channel * EqualizerConfiguration.bandCount
        // Take the arrays' storage once per buffer: indexing the class's array
        // properties inside the per-sample loop would run an exclusivity check
        // and a uniqueness check for every band of every sample.
        coefficients.withUnsafeBufferPointer { coefficients in
            states.withUnsafeMutableBufferPointer { states in
                for frame in 0..<frames {
                    let sampleIndex = frame * stride
                    var value = samples[sampleIndex] * preamp
                    for band in 0..<EqualizerConfiguration.bandCount {
                        let coefficient = coefficients[band]
                        let stateIndex = stateOffset + band
                        var state = states[stateIndex]
                        let output = coefficient.b0 * value + state.z1
                        state.z1 = coefficient.b1 * value - coefficient.a1 * output + state.z2
                        state.z2 = coefficient.b2 * value - coefficient.a2 * output
                        states[stateIndex] = state
                        value = output
                    }
                    samples[sampleIndex] = value
                }
            }
        }
    }
}

/// The three-band trim a hand-over runs on one deck: low, mid, high.
///
/// One instance per tap, so the two decks of a transition carry different
/// trims — the outgoing deck gives up its low end while the incoming deck
/// is still holding its own back, and neither hears the other's numbers.
/// The bands are 120 / 1500 / 7000 Hz peaking filters, the same shape the
/// graphic equalizer uses; the gains arrive from the envelope every 50 ms
/// and are smoothed over 80 ms so a step never clicks.
///
/// Threading: the target gains are three plain `Float` slots, written by
/// the coordinator on the main actor (`setGains`) and read on the audio
/// thread (`process`). A single aligned `Float` load/store is atomic, so
/// a frame at most reads the previous value. Everything else — the
/// running gains, the coefficients, the filter history — lives only on
/// the audio thread.
final class AutoMixEqualizerDSP: @unchecked Sendable {
    /// The three bands, low to high.
    static let frequencies: [Double] = [120, 1_500, 7_000]
    static let bandCount = 3
    private static let smoothingSeconds = 0.08
    private static let epsilon: Float = 0.0001

    private var sampleRate: Double = 44_100
    private var channelCount = 2
    private var isInterleaved = true

    private var targetLow: Float = 0
    private var targetMid: Float = 0
    private var targetHigh: Float = 0
    /// A flat gain in dB, applied on top of the three bands. The bands
    /// are peaking filters (Q 1.4): lifting all three by the same dB
    /// would ripple between them instead of lifting the level, so a
    /// level move — the transition gain ride, which may rise above
    /// unity — rides here as a plain scalar, not through the bands.
    private var targetGainDB: Float = 0
    private var currentGains = [Float](repeating: 0, count: bandCount)
    private var currentGainDB: Float = 0
    private var coefficients = [BiquadCoefficients](
        repeating: .identity, count: bandCount)
    private var states = [BiquadState](
        repeating: .zero, count: bandCount * 2)
    private var smoothingFramesRemaining = 0
    private var hasFilterHistory = false

    /// Set the trim the envelope wants, in dB per band. Main actor.
    func setGains(low: Float, mid: Float, high: Float) {
        targetLow = low
        targetMid = mid
        targetHigh = high
    }

    /// Set the flat gain, in dB. Main actor. Above unity is allowed —
    /// this is the stage that carries a positive transition ride.
    func setGainDB(_ db: Float) {
        targetGainDB = db
    }

    /// Clear the trim back to flat. Main actor.
    func resetGains() {
        targetLow = 0
        targetMid = 0
        targetHigh = 0
        targetGainDB = 0
    }

    func configure(format: AudioStreamBasicDescription) {
        let nextSampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44_100
        let nextChannelCount = max(1, Int(format.mChannelsPerFrame))
        sampleRate = nextSampleRate
        channelCount = nextChannelCount
        isInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
        states = [BiquadState](
            repeating: .zero, count: Self.bandCount * nextChannelCount)
        hasFilterHistory = false
        currentGains = [targetLow, targetMid, targetHigh]
        currentGainDB = targetGainDB
        smoothingFramesRemaining = 0
        rebuildCoefficients()
    }

    func reset() {
        for index in states.indices { states[index] = .zero }
        hasFilterHistory = false
    }

    func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames requestedFrames: Int) {
        guard requestedFrames > 0 else { return }
        let targets = [targetLow, targetMid, targetHigh]
        if smoothingFramesRemaining == 0 {
            var changed = false
            for index in targets.indices where abs(targets[index] - currentGains[index]) > Self.epsilon {
                changed = true
                break
            }
            if abs(targetGainDB - currentGainDB) > Self.epsilon {
                changed = true
            }
            if changed {
                smoothingFramesRemaining = max(1, Int(sampleRate * Self.smoothingSeconds))
            }
        }
        advanceSmoothing(frames: requestedFrames, targets: targets)

        let transparent = currentGains.allSatisfy { abs($0) < Self.epsilon }
            && abs(currentGainDB) < Self.epsilon
            && smoothingFramesRemaining == 0
        if transparent {
            if hasFilterHistory { reset() }
            return
        }

        rebuildCoefficients()
        // The flat gain as a linear scalar, applied before the bands
        // (a scalar commutes with the filters, so the order is free).
        let gain = Float(pow(10, Double(currentGainDB) / 20))
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        if isInterleaved {
            guard let first = buffers.first, let raw = first.mData else { return }
            let availableFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let channels = min(channelCount, max(1, Int(first.mNumberChannels)))
            let frames = min(requestedFrames, availableFloats / channels)
            let samples = raw.bindMemory(to: Float.self, capacity: availableFloats)
            for channel in 0..<channels {
                processChannel(samples.advanced(by: channel), frames: frames,
                               stride: channels, channel: channel, gain: gain)
            }
        } else {
            let channels = min(channelCount, buffers.count)
            for channel in 0..<channels {
                let buffer = buffers[channel]
                guard let raw = buffer.mData else { continue }
                let available = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                let frames = min(requestedFrames, available)
                let samples = raw.bindMemory(to: Float.self, capacity: available)
                processChannel(samples, frames: frames, stride: 1, channel: channel, gain: gain)
            }
        }
        hasFilterHistory = true
    }

    private func advanceSmoothing(frames: Int, targets: [Float]) {
        guard smoothingFramesRemaining > 0 else { return }
        let step = min(frames, smoothingFramesRemaining)
        let fraction = Float(step) / Float(smoothingFramesRemaining)
        for index in currentGains.indices {
            currentGains[index] += (targets[index] - currentGains[index]) * fraction
        }
        currentGainDB += (targetGainDB - currentGainDB) * fraction
        smoothingFramesRemaining -= step
        if smoothingFramesRemaining == 0 {
            for index in currentGains.indices {
                currentGains[index] = targets[index]
            }
            currentGainDB = targetGainDB
        }
    }

    private func rebuildCoefficients() {
        for index in coefficients.indices {
            let frequency = Self.frequencies[index]
            coefficients[index] = frequency < sampleRate * 0.45
                ? EqualizerMath.peakingCoefficients(
                    frequency: frequency, gainDB: Double(currentGains[index]),
                    sampleRate: sampleRate)
                : .identity
        }
    }

    private func processChannel(_ samples: UnsafeMutablePointer<Float>, frames: Int,
                                stride: Int, channel: Int, gain: Float) {
        guard frames > 0 else { return }
        let stateOffset = channel * Self.bandCount
        coefficients.withUnsafeBufferPointer { coefficients in
            states.withUnsafeMutableBufferPointer { states in
                for frame in 0..<frames {
                    let sampleIndex = frame * stride
                    var value = samples[sampleIndex] * gain
                    for band in 0..<Self.bandCount {
                        let coefficient = coefficients[band]
                        let stateIndex = stateOffset + band
                        var state = states[stateIndex]
                        let output = coefficient.b0 * value + state.z1
                        state.z1 = coefficient.b1 * value - coefficient.a1 * output + state.z2
                        state.z2 = coefficient.b2 * value - coefficient.a2 * output
                        states[stateIndex] = state
                        value = output
                    }
                    samples[sampleIndex] = value
                }
            }
        }
    }
}

/// Accompaniment (vocal cut): mid/side vocal reduction, one instance
/// per tap. Vocals sit centered in the 300 Hz–3.4 kHz band, so the mid
/// signal is bandpassed there and 70% of it is subtracted from the
/// mid; the side is untouched, so the stereo image survives. Mono is
/// a forced bypass (no stereo to separate). The amount ramps over
/// 80 ms so toggling never clicks.
///
/// Threading mirrors GraphicEqualizerDSP: the target comes from the C
/// effects store (revision-cached), everything else lives only on the
/// audio thread. No allocation or locking in `process`.
final class VocalCutDSP: @unchecked Sendable {
    private static let smoothingSeconds = 0.08
    /// The deepest cut, at vocal level 0. Past this the bandpassed
    /// mid subtraction starts eating the accompaniment itself.
    private static let maximumCutAmount: Float = 0.85

    /// How much of the bandpassed mid to subtract for a vocal level:
    /// level 1 leaves the vocal alone, level 0.3 subtracts 0.7 —
    /// exactly the old fixed accompaniment switch — and the deepest
    /// levels cap at `maximumCutAmount`.
    static func cutAmount(vocalLevel: Float) -> Float {
        guard vocalLevel.isFinite else { return 0 }
        return min(1 - min(max(vocalLevel, 0), 1), maximumCutAmount)
    }
    private static let lowCutoff = 300.0
    private static let highCutoff = 3_400.0
    private static let epsilon: Float = 0.0001

    private var sampleRate: Double = 44_100
    private var channelCount = 2
    private var isInterleaved = true
    private var currentAmount: Float = 0
    private var targetAmount: Float = 0
    private var smoothingFramesRemaining = 0
    private var lastRevision = UInt32.max
    private var highpass = BiquadCoefficients.identity
    private var lowpass = BiquadCoefficients.identity
    private var highpassState = BiquadState.zero
    private var lowpassState = BiquadState.zero
    private var hasFilterHistory = false

    func configure(format: AudioStreamBasicDescription) {
        let nextSampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44_100
        let nextChannelCount = max(1, Int(format.mChannelsPerFrame))
        sampleRate = nextSampleRate
        channelCount = nextChannelCount
        isInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
        highpassState = .zero
        lowpassState = .zero
        hasFilterHistory = false
        adoptPublishedTarget(force: true)
        currentAmount = targetAmount
        smoothingFramesRemaining = 0
        rebuildCoefficients()
    }

    func reset() {
        highpassState = .zero
        lowpassState = .zero
        hasFilterHistory = false
    }

    func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames requestedFrames: Int) {
        guard requestedFrames > 0 else { return }
        adoptPublishedTarget(force: false)
        if smoothingFramesRemaining == 0,
           abs(targetAmount - currentAmount) > Self.epsilon {
            smoothingFramesRemaining = max(1, Int(sampleRate * Self.smoothingSeconds))
        }
        advanceSmoothing(frames: requestedFrames)

        // Mono has no stereo to separate: forced bypass.
        let transparent = channelCount < 2
            || (abs(currentAmount) < Self.epsilon && smoothingFramesRemaining == 0)
        if transparent {
            if hasFilterHistory { reset() }
            return
        }

        rebuildCoefficients()
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        if isInterleaved {
            guard let first = buffers.first, let raw = first.mData else { return }
            let availableFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let channels = min(channelCount, max(1, Int(first.mNumberChannels)))
            guard channels >= 2 else { return }
            let frames = min(requestedFrames, availableFloats / channels)
            let samples = raw.bindMemory(to: Float.self, capacity: availableFloats)
            processInterleaved(samples, frames: frames, channels: channels)
        } else {
            guard buffers.count >= 2 else { return }
            let left = buffers[0]
            let right = buffers[1]
            guard let leftRaw = left.mData, let rightRaw = right.mData else { return }
            let leftCount = Int(left.mDataByteSize) / MemoryLayout<Float>.size
            let rightCount = Int(right.mDataByteSize) / MemoryLayout<Float>.size
            let frames = min(requestedFrames, leftCount, rightCount)
            let leftSamples = leftRaw.bindMemory(to: Float.self, capacity: leftCount)
            let rightSamples = rightRaw.bindMemory(to: Float.self, capacity: rightCount)
            processPlanar(left: leftSamples, right: rightSamples, frames: frames)
        }
        hasFilterHistory = true
    }

    private func adoptPublishedTarget(force: Bool) {
        var spatial: Int32 = 0
        var reverb: Int32 = 0
        var vocalLevel: Float = 1
        var dynamics: Int32 = 0
        let revision = HAoEffectsLoad(&spatial, &reverb, &vocalLevel, &dynamics)
        guard force || revision != lastRevision else { return }
        lastRevision = revision
        targetAmount = Self.cutAmount(vocalLevel: vocalLevel)
    }

    private func advanceSmoothing(frames: Int) {
        guard smoothingFramesRemaining > 0 else { return }
        let step = min(frames, smoothingFramesRemaining)
        let fraction = Float(step) / Float(smoothingFramesRemaining)
        currentAmount += (targetAmount - currentAmount) * fraction
        smoothingFramesRemaining -= step
        if smoothingFramesRemaining == 0 { currentAmount = targetAmount }
    }

    private func rebuildCoefficients() {
        highpass = Self.lowCutoff < sampleRate * 0.45
            ? EqualizerMath.highpassCoefficients(frequency: Self.lowCutoff, sampleRate: sampleRate)
            : .identity
        lowpass = Self.highCutoff < sampleRate * 0.45
            ? EqualizerMath.lowpassCoefficients(frequency: Self.highCutoff, sampleRate: sampleRate)
            : .identity
    }

    /// One biquad step (Direct Form II transposed, the same shape as
    /// the equalizer's per-band step). Static so the frame loop can
    /// hold the states in locals without exclusivity fights.
    private static func step(_ coefficients: BiquadCoefficients, state: inout BiquadState, value: Float) -> Float {
        let output = coefficients.b0 * value + state.z1
        state.z1 = coefficients.b1 * value - coefficients.a1 * output + state.z2
        state.z2 = coefficients.b2 * value - coefficients.a2 * output
        return output
    }

    private func processInterleaved(_ samples: UnsafeMutablePointer<Float>, frames: Int, channels: Int) {
        let amount = currentAmount
        let hp = highpass
        let lp = lowpass
        var hpState = highpassState
        var lpState = lowpassState
        for frame in 0..<frames {
            let base = frame * channels
            let mid = (samples[base] + samples[base + 1]) * 0.5
            let side = (samples[base] - samples[base + 1]) * 0.5
            var vocal = Self.step(hp, state: &hpState, value: mid)
            vocal = Self.step(lp, state: &lpState, value: vocal) * amount
            let newMid = mid - vocal
            samples[base] = newMid + side
            samples[base + 1] = newMid - side
        }
        highpassState = hpState
        lowpassState = lpState
    }

    private func processPlanar(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        let amount = currentAmount
        let hp = highpass
        let lp = lowpass
        var hpState = highpassState
        var lpState = lowpassState
        for frame in 0..<frames {
            let mid = (left[frame] + right[frame]) * 0.5
            let side = (left[frame] - right[frame]) * 0.5
            var vocal = Self.step(hp, state: &hpState, value: mid)
            vocal = Self.step(lp, state: &lpState, value: vocal) * amount
            let newMid = mid - vocal
            left[frame] = newMid + side
            right[frame] = newMid - side
        }
        highpassState = hpState
        lowpassState = lpState
    }
}

/// Stereo widener: one instance per tap. The side is lifted 1.4x
/// and the mid is pulled back to 0.9x, so instruments spread wider;
/// the side below 150 Hz is removed by a highpass, so the bass stays
/// mono and the low end does not go out of phase. (A lowpass-subtract
/// was tried first and is wrong: the lowpass lags the side by ~60
/// near its cutoff, so subtracting it leaves most of the side
/// standing — the side must be filtered directly, not subtracted.)
/// The amount crossfades over 80 ms so toggling never clicks.
///
/// Threading mirrors VocalCutDSP: the target comes from the C
/// effects store (revision-cached), everything else lives only on
/// the audio thread. No allocation or locking in `process`.
final class StereoWidenerDSP: @unchecked Sendable {
    private static let smoothingSeconds = 0.08
    private static let sideGain: Float = 1.4
    private static let midGain: Float = 0.9
    private static let bassCutoff = 150.0
    private static let epsilon: Float = 0.0001

    private var sampleRate: Double = 44_100
    private var channelCount = 2
    private var isInterleaved = true
    private var currentAmount: Float = 0
    private var targetAmount: Float = 0
    private var smoothingFramesRemaining = 0
    private var lastRevision = UInt32.max
    private var highpass = BiquadCoefficients.identity
    private var highpassState = BiquadState.zero
    private var hasFilterHistory = false

    func configure(format: AudioStreamBasicDescription) {
        let nextSampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44_100
        let nextChannelCount = max(1, Int(format.mChannelsPerFrame))
        sampleRate = nextSampleRate
        channelCount = nextChannelCount
        isInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
        highpassState = .zero
        hasFilterHistory = false
        adoptPublishedTarget(force: true)
        currentAmount = targetAmount
        smoothingFramesRemaining = 0
        rebuildCoefficients()
    }

    func reset() {
        highpassState = .zero
        hasFilterHistory = false
    }

    func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames requestedFrames: Int) {
        guard requestedFrames > 0 else { return }
        adoptPublishedTarget(force: false)
        if smoothingFramesRemaining == 0,
           abs(targetAmount - currentAmount) > Self.epsilon {
            smoothingFramesRemaining = max(1, Int(sampleRate * Self.smoothingSeconds))
        }
        advanceSmoothing(frames: requestedFrames)

        // Mono has no stereo to widen: forced bypass.
        let transparent = channelCount < 2
            || (abs(currentAmount) < Self.epsilon && smoothingFramesRemaining == 0)
        if transparent {
            if hasFilterHistory { reset() }
            return
        }

        rebuildCoefficients()
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        if isInterleaved {
            guard let first = buffers.first, let raw = first.mData else { return }
            let availableFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let channels = min(channelCount, max(1, Int(first.mNumberChannels)))
            guard channels >= 2 else { return }
            let frames = min(requestedFrames, availableFloats / channels)
            let samples = raw.bindMemory(to: Float.self, capacity: availableFloats)
            processInterleaved(samples, frames: frames, channels: channels)
        } else {
            guard buffers.count >= 2 else { return }
            let left = buffers[0]
            let right = buffers[1]
            guard let leftRaw = left.mData, let rightRaw = right.mData else { return }
            let leftCount = Int(left.mDataByteSize) / MemoryLayout<Float>.size
            let rightCount = Int(right.mDataByteSize) / MemoryLayout<Float>.size
            let frames = min(requestedFrames, leftCount, rightCount)
            let leftSamples = leftRaw.bindMemory(to: Float.self, capacity: leftCount)
            let rightSamples = rightRaw.bindMemory(to: Float.self, capacity: rightCount)
            processPlanar(left: leftSamples, right: rightSamples, frames: frames)
        }
        hasFilterHistory = true
    }

    private func adoptPublishedTarget(force: Bool) {
        var spatial: Int32 = 0
        var reverb: Int32 = 0
        var vocalLevel: Float = 1
        var dynamics: Int32 = 0
        let revision = HAoEffectsLoad(&spatial, &reverb, &vocalLevel, &dynamics)
        guard force || revision != lastRevision else { return }
        lastRevision = revision
        // Spatial is a single choice; only the widener drives this stage.
        targetAmount = SpatialEffect(cValue: spatial) == .widener ? 1 : 0
    }

    private func advanceSmoothing(frames: Int) {
        guard smoothingFramesRemaining > 0 else { return }
        let step = min(frames, smoothingFramesRemaining)
        let fraction = Float(step) / Float(smoothingFramesRemaining)
        currentAmount += (targetAmount - currentAmount) * fraction
        smoothingFramesRemaining -= step
        if smoothingFramesRemaining == 0 { currentAmount = targetAmount }
    }

    private func rebuildCoefficients() {
        highpass = Self.bassCutoff < sampleRate * 0.45
            ? EqualizerMath.highpassCoefficients(frequency: Self.bassCutoff, sampleRate: sampleRate)
            : .identity
    }

    /// One biquad step (Direct Form II transposed, the same shape as
    /// the equalizer's per-band step). Static so the frame loop can
    /// hold the state in a local without exclusivity fights.
    private static func step(_ coefficients: BiquadCoefficients, state: inout BiquadState, value: Float) -> Float {
        let output = coefficients.b0 * value + state.z1
        state.z1 = coefficients.b1 * value - coefficients.a1 * output + state.z2
        state.z2 = coefficients.b2 * value - coefficients.a2 * output
        return output
    }

    private func processInterleaved(_ samples: UnsafeMutablePointer<Float>, frames: Int, channels: Int) {
        let amount = currentAmount
        let sideGain = 1 + (Self.sideGain - 1) * amount
        let midGain = 1 + (Self.midGain - 1) * amount
        let hp = highpass
        var hpState = highpassState
        for frame in 0..<frames {
            let base = frame * channels
            let mid = (samples[base] + samples[base + 1]) * 0.5
            let side = (samples[base] - samples[base + 1]) * 0.5
            // The side is highpassed directly: the bass side is gone,
            // and the rest crossfades in with the amount.
            let sideHigh = Self.step(hp, state: &hpState, value: side)
            let newSide = side * (1 - amount) + sideHigh * sideGain * amount
            let newMid = mid * midGain
            samples[base] = newMid + newSide
            samples[base + 1] = newMid - newSide
        }
        highpassState = hpState
    }

    private func processPlanar(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        let amount = currentAmount
        let sideGain = 1 + (Self.sideGain - 1) * amount
        let midGain = 1 + (Self.midGain - 1) * amount
        let hp = highpass
        var hpState = highpassState
        for frame in 0..<frames {
            let mid = (left[frame] + right[frame]) * 0.5
            let side = (left[frame] - right[frame]) * 0.5
            let sideHigh = Self.step(hp, state: &hpState, value: side)
            let newSide = side * (1 - amount) + sideHigh * sideGain * amount
            let newMid = mid * midGain
            left[frame] = newMid + newSide
            right[frame] = newMid - newSide
        }
        highpassState = hpState
    }
}

/// Headphone crossfeed (Bauer/Linkwitz style): one instance per
/// tap. A little of each channel — delayed 0.25 ms, lowpassed at
/// 800 Hz, fed at -8 dB — is mixed into the other channel, so
/// headphones sound less like two separate speakers. The feed
/// crossfades over 80 ms so toggling never clicks.
///
/// Threading mirrors StereoWidenerDSP: the target comes from the C
/// effects store (revision-cached), everything else lives only on
/// the audio thread. No allocation or locking in `process`.
final class CrossfeedDSP: @unchecked Sendable {
    private static let smoothingSeconds = 0.08
    private static let delayMilliseconds = 0.25
    private static let lowpassHertz = 800.0
    private static let feedGain: Float = 0.3981  // -8 dB
    private static let epsilon: Float = 0.0001

    private var sampleRate: Double = 44_100
    private var channelCount = 2
    private var isInterleaved = true
    private var currentAmount: Float = 0
    private var targetAmount: Float = 0
    private var smoothingFramesRemaining = 0
    private var lastRevision = UInt32.max
    private var lowpassAlpha: Float = 0.1
    private var delaySamples = 11
    private var delayLeft: [Float] = []
    private var delayRight: [Float] = []
    private var delayIndex = 0
    private var lowpassLeft: Float = 0
    private var lowpassRight: Float = 0
    private var hasFilterHistory = false

    func configure(format: AudioStreamBasicDescription) {
        let nextSampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44_100
        let nextChannelCount = max(1, Int(format.mChannelsPerFrame))
        sampleRate = nextSampleRate
        channelCount = nextChannelCount
        isInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
        lowpassAlpha = Float(1 - exp(-2 * Double.pi * Self.lowpassHertz / sampleRate))
        delaySamples = max(1, Int((Self.delayMilliseconds / 1_000 * sampleRate).rounded()))
        delayLeft = [Float](repeating: 0, count: delaySamples)
        delayRight = [Float](repeating: 0, count: delaySamples)
        delayIndex = 0
        lowpassLeft = 0
        lowpassRight = 0
        hasFilterHistory = false
        adoptPublishedTarget(force: true)
        currentAmount = targetAmount
        smoothingFramesRemaining = 0
    }

    func reset() {
        for index in delayLeft.indices { delayLeft[index] = 0 }
        for index in delayRight.indices { delayRight[index] = 0 }
        delayIndex = 0
        lowpassLeft = 0
        lowpassRight = 0
        hasFilterHistory = false
    }

    func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames requestedFrames: Int) {
        guard requestedFrames > 0 else { return }
        adoptPublishedTarget(force: false)
        if smoothingFramesRemaining == 0,
           abs(targetAmount - currentAmount) > Self.epsilon {
            smoothingFramesRemaining = max(1, Int(sampleRate * Self.smoothingSeconds))
        }
        advanceSmoothing(frames: requestedFrames)

        // Mono has no other channel to feed from: forced bypass.
        let transparent = channelCount < 2
            || (abs(currentAmount) < Self.epsilon && smoothingFramesRemaining == 0)
        if transparent {
            if hasFilterHistory { reset() }
            return
        }

        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        if isInterleaved {
            guard let first = buffers.first, let raw = first.mData else { return }
            let availableFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let channels = min(channelCount, max(1, Int(first.mNumberChannels)))
            guard channels >= 2 else { return }
            let frames = min(requestedFrames, availableFloats / channels)
            let samples = raw.bindMemory(to: Float.self, capacity: availableFloats)
            processInterleaved(samples, frames: frames, channels: channels)
        } else {
            guard buffers.count >= 2 else { return }
            let left = buffers[0]
            let right = buffers[1]
            guard let leftRaw = left.mData, let rightRaw = right.mData else { return }
            let leftCount = Int(left.mDataByteSize) / MemoryLayout<Float>.size
            let rightCount = Int(right.mDataByteSize) / MemoryLayout<Float>.size
            let frames = min(requestedFrames, leftCount, rightCount)
            let leftSamples = leftRaw.bindMemory(to: Float.self, capacity: leftCount)
            let rightSamples = rightRaw.bindMemory(to: Float.self, capacity: rightCount)
            processPlanar(left: leftSamples, right: rightSamples, frames: frames)
        }
        hasFilterHistory = true
    }

    private func adoptPublishedTarget(force: Bool) {
        var spatial: Int32 = 0
        var reverb: Int32 = 0
        var vocalLevel: Float = 1
        var dynamics: Int32 = 0
        let revision = HAoEffectsLoad(&spatial, &reverb, &vocalLevel, &dynamics)
        guard force || revision != lastRevision else { return }
        lastRevision = revision
        // Spatial is a single choice; only crossfeed drives this stage.
        targetAmount = SpatialEffect(cValue: spatial) == .crossfeed ? 1 : 0
    }

    private func advanceSmoothing(frames: Int) {
        guard smoothingFramesRemaining > 0 else { return }
        let step = min(frames, smoothingFramesRemaining)
        let fraction = Float(step) / Float(smoothingFramesRemaining)
        currentAmount += (targetAmount - currentAmount) * fraction
        smoothingFramesRemaining -= step
        if smoothingFramesRemaining == 0 { currentAmount = targetAmount }
    }

    /// One frame of the feed: the delayed contralateral sample,
    /// lowpassed, is mixed into this channel. The delay lines hold
    /// the originals; the slot being read is the one about to be
    /// overwritten, so it holds the sample from `delaySamples` ago.
    private func feed(left: Float, right: Float) -> (Float, Float) {
        let delayedRight = delayRight[delayIndex]
        let delayedLeft = delayLeft[delayIndex]
        lowpassRight += lowpassAlpha * (delayedRight - lowpassRight)
        lowpassLeft += lowpassAlpha * (delayedLeft - lowpassLeft)
        delayLeft[delayIndex] = left
        delayRight[delayIndex] = right
        delayIndex += 1
        if delayIndex >= delaySamples { delayIndex = 0 }
        let amount = currentAmount * Self.feedGain
        return (left + lowpassRight * amount, right + lowpassLeft * amount)
    }

    private func processInterleaved(_ samples: UnsafeMutablePointer<Float>, frames: Int, channels: Int) {
        for frame in 0..<frames {
            let base = frame * channels
            let (left, right) = feed(left: samples[base], right: samples[base + 1])
            samples[base] = left
            samples[base + 1] = right
        }
    }

    private func processPlanar(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        for frame in 0..<frames {
            let (newLeft, newRight) = feed(left: left[frame], right: right[frame])
            left[frame] = newLeft
            right[frame] = newRight
        }
    }
}

/// 3D surround (ITD + ILD): one instance per tap. A little of each
/// channel — delayed 0.4 ms, lowpassed at 2 kHz, fed at -6 dB — is
/// mixed into the other channel. The delay is the interaural time
/// difference; the lowpass is the head shadowing the far ear, so
/// highs arrive quieter. The feed crossfades over 80 ms so toggling
/// never clicks.
///
/// Threading mirrors CrossfeedDSP: the target comes from the C
/// effects store (revision-cached), everything else lives only on
/// the audio thread. No allocation or locking in `process`.
final class Surround3DDSP: @unchecked Sendable {
    private static let smoothingSeconds = 0.08
    private static let delayMilliseconds = 0.4
    private static let lowpassHertz = 2_000.0
    private static let feedGain: Float = 0.5012  // -6 dB
    private static let epsilon: Float = 0.0001

    private var sampleRate: Double = 44_100
    private var channelCount = 2
    private var isInterleaved = true
    private var currentAmount: Float = 0
    private var targetAmount: Float = 0
    private var smoothingFramesRemaining = 0
    private var lastRevision = UInt32.max
    private var lowpassAlpha: Float = 0.25
    private var delaySamples = 18
    private var delayLeft: [Float] = []
    private var delayRight: [Float] = []
    private var delayIndex = 0
    private var lowpassLeft: Float = 0
    private var lowpassRight: Float = 0
    private var hasFilterHistory = false

    func configure(format: AudioStreamBasicDescription) {
        let nextSampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44_100
        let nextChannelCount = max(1, Int(format.mChannelsPerFrame))
        sampleRate = nextSampleRate
        channelCount = nextChannelCount
        isInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
        lowpassAlpha = Float(1 - exp(-2 * Double.pi * Self.lowpassHertz / sampleRate))
        delaySamples = max(1, Int((Self.delayMilliseconds / 1_000 * sampleRate).rounded()))
        delayLeft = [Float](repeating: 0, count: delaySamples)
        delayRight = [Float](repeating: 0, count: delaySamples)
        delayIndex = 0
        lowpassLeft = 0
        lowpassRight = 0
        hasFilterHistory = false
        adoptPublishedTarget(force: true)
        currentAmount = targetAmount
        smoothingFramesRemaining = 0
    }

    func reset() {
        for index in delayLeft.indices { delayLeft[index] = 0 }
        for index in delayRight.indices { delayRight[index] = 0 }
        delayIndex = 0
        lowpassLeft = 0
        lowpassRight = 0
        hasFilterHistory = false
    }

    func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames requestedFrames: Int) {
        guard requestedFrames > 0 else { return }
        adoptPublishedTarget(force: false)
        if smoothingFramesRemaining == 0,
           abs(targetAmount - currentAmount) > Self.epsilon {
            smoothingFramesRemaining = max(1, Int(sampleRate * Self.smoothingSeconds))
        }
        advanceSmoothing(frames: requestedFrames)

        // Mono has no other channel to feed from: forced bypass.
        let transparent = channelCount < 2
            || (abs(currentAmount) < Self.epsilon && smoothingFramesRemaining == 0)
        if transparent {
            if hasFilterHistory { reset() }
            return
        }

        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        if isInterleaved {
            guard let first = buffers.first, let raw = first.mData else { return }
            let availableFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let channels = min(channelCount, max(1, Int(first.mNumberChannels)))
            guard channels >= 2 else { return }
            let frames = min(requestedFrames, availableFloats / channels)
            let samples = raw.bindMemory(to: Float.self, capacity: availableFloats)
            processInterleaved(samples, frames: frames, channels: channels)
        } else {
            guard buffers.count >= 2 else { return }
            let left = buffers[0]
            let right = buffers[1]
            guard let leftRaw = left.mData, let rightRaw = right.mData else { return }
            let leftCount = Int(left.mDataByteSize) / MemoryLayout<Float>.size
            let rightCount = Int(right.mDataByteSize) / MemoryLayout<Float>.size
            let frames = min(requestedFrames, leftCount, rightCount)
            let leftSamples = leftRaw.bindMemory(to: Float.self, capacity: leftCount)
            let rightSamples = rightRaw.bindMemory(to: Float.self, capacity: rightCount)
            processPlanar(left: leftSamples, right: rightSamples, frames: frames)
        }
        hasFilterHistory = true
    }

    private func adoptPublishedTarget(force: Bool) {
        var spatial: Int32 = 0
        var reverb: Int32 = 0
        var vocalLevel: Float = 1
        var dynamics: Int32 = 0
        let revision = HAoEffectsLoad(&spatial, &reverb, &vocalLevel, &dynamics)
        guard force || revision != lastRevision else { return }
        lastRevision = revision
        // Spatial is a single choice; only 3D surround drives this stage.
        targetAmount = SpatialEffect(cValue: spatial) == .surround3d ? 1 : 0
    }

    private func advanceSmoothing(frames: Int) {
        guard smoothingFramesRemaining > 0 else { return }
        let step = min(frames, smoothingFramesRemaining)
        let fraction = Float(step) / Float(smoothingFramesRemaining)
        currentAmount += (targetAmount - currentAmount) * fraction
        smoothingFramesRemaining -= step
        if smoothingFramesRemaining == 0 { currentAmount = targetAmount }
    }

    /// One frame of the feed: the delayed contralateral sample,
    /// lowpassed, is mixed into this channel. The delay lines hold
    /// the originals; the slot being read is the one about to be
    /// overwritten, so it holds the sample from `delaySamples` ago.
    private func feed(left: Float, right: Float) -> (Float, Float) {
        let delayedRight = delayRight[delayIndex]
        let delayedLeft = delayLeft[delayIndex]
        lowpassRight += lowpassAlpha * (delayedRight - lowpassRight)
        lowpassLeft += lowpassAlpha * (delayedLeft - lowpassLeft)
        delayLeft[delayIndex] = left
        delayRight[delayIndex] = right
        delayIndex += 1
        if delayIndex >= delaySamples { delayIndex = 0 }
        let amount = currentAmount * Self.feedGain
        return (left + lowpassRight * amount, right + lowpassLeft * amount)
    }

    private func processInterleaved(_ samples: UnsafeMutablePointer<Float>, frames: Int, channels: Int) {
        for frame in 0..<frames {
            let base = frame * channels
            let (left, right) = feed(left: samples[base], right: samples[base + 1])
            samples[base] = left
            samples[base + 1] = right
        }
    }

    private func processPlanar(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        for frame in 0..<frames {
            let (newLeft, newRight) = feed(left: left[frame], right: right[frame])
            left[frame] = newLeft
            right[frame] = newRight
        }
    }
}

/// 8D orbit: one instance per tap. A 0.08 Hz oscillator (~12 s per
/// revolution) slowly swings the image around the head: each channel
/// is delayed 0.3 ms plus or minus 0.3 ms of swing (the interaural
/// time difference) and balanced plus or minus 0.3 (the interaural
/// level difference). The delay is fractional, read with linear
/// interpolation. The phase resets in `configure`, so every song
/// starts the orbit from the same place. The amount crossfades over
/// 80 ms so toggling never clicks.
///
/// Threading mirrors Surround3DDSP: the target comes from the C
/// effects store (revision-cached), everything else lives only on
/// the audio thread. No allocation or locking in `process`.
final class Orbit8DDSP: @unchecked Sendable {
    private static let smoothingSeconds = 0.08
    private static let lfoHertz = 0.08
    private static let centerDelayMilliseconds = 0.3
    private static let swingDelayMilliseconds = 0.3
    private static let balanceSwing: Float = 0.3
    private static let epsilon: Float = 0.0001

    private var sampleRate: Double = 44_100
    private var channelCount = 2
    private var isInterleaved = true
    private var currentAmount: Float = 0
    private var targetAmount: Float = 0
    private var smoothingFramesRemaining = 0
    private var lastRevision = UInt32.max
    private var phase: Double = 0
    private var delayLeft: [Float] = []
    private var delayRight: [Float] = []
    private var delayCapacity = 0
    private var delayIndex = 0
    private var hasFilterHistory = false

    func configure(format: AudioStreamBasicDescription) {
        let nextSampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44_100
        let nextChannelCount = max(1, Int(format.mChannelsPerFrame))
        sampleRate = nextSampleRate
        channelCount = nextChannelCount
        isInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
        delayCapacity = Int(ceil(0.001 * sampleRate)) + 8
        delayLeft = [Float](repeating: 0, count: delayCapacity)
        delayRight = [Float](repeating: 0, count: delayCapacity)
        delayIndex = 0
        phase = 0
        hasFilterHistory = false
        adoptPublishedTarget(force: true)
        currentAmount = targetAmount
        smoothingFramesRemaining = 0
    }

    func reset() {
        for index in delayLeft.indices { delayLeft[index] = 0 }
        for index in delayRight.indices { delayRight[index] = 0 }
        delayIndex = 0
        phase = 0
        hasFilterHistory = false
    }

    func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames requestedFrames: Int) {
        guard requestedFrames > 0 else { return }
        adoptPublishedTarget(force: false)
        if smoothingFramesRemaining == 0,
           abs(targetAmount - currentAmount) > Self.epsilon {
            smoothingFramesRemaining = max(1, Int(sampleRate * Self.smoothingSeconds))
        }
        advanceSmoothing(frames: requestedFrames)

        // Mono has no image to orbit: forced bypass.
        let transparent = channelCount < 2
            || (abs(currentAmount) < Self.epsilon && smoothingFramesRemaining == 0)
        if transparent {
            if hasFilterHistory { reset() }
            return
        }

        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        if isInterleaved {
            guard let first = buffers.first, let raw = first.mData else { return }
            let availableFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let channels = min(channelCount, max(1, Int(first.mNumberChannels)))
            guard channels >= 2 else { return }
            let frames = min(requestedFrames, availableFloats / channels)
            let samples = raw.bindMemory(to: Float.self, capacity: availableFloats)
            processInterleaved(samples, frames: frames, channels: channels)
        } else {
            guard buffers.count >= 2 else { return }
            let left = buffers[0]
            let right = buffers[1]
            guard let leftRaw = left.mData, let rightRaw = right.mData else { return }
            let leftCount = Int(left.mDataByteSize) / MemoryLayout<Float>.size
            let rightCount = Int(right.mDataByteSize) / MemoryLayout<Float>.size
            let frames = min(requestedFrames, leftCount, rightCount)
            let leftSamples = leftRaw.bindMemory(to: Float.self, capacity: leftCount)
            let rightSamples = rightRaw.bindMemory(to: Float.self, capacity: rightCount)
            processPlanar(left: leftSamples, right: rightSamples, frames: frames)
        }
        hasFilterHistory = true
    }

    private func adoptPublishedTarget(force: Bool) {
        var spatial: Int32 = 0
        var reverb: Int32 = 0
        var vocalLevel: Float = 1
        var dynamics: Int32 = 0
        let revision = HAoEffectsLoad(&spatial, &reverb, &vocalLevel, &dynamics)
        guard force || revision != lastRevision else { return }
        lastRevision = revision
        // Spatial is a single choice; only the 8D orbit drives this stage.
        targetAmount = SpatialEffect(cValue: spatial) == .orbit8d ? 1 : 0
    }

    private func advanceSmoothing(frames: Int) {
        guard smoothingFramesRemaining > 0 else { return }
        let step = min(frames, smoothingFramesRemaining)
        let fraction = Float(step) / Float(smoothingFramesRemaining)
        currentAmount += (targetAmount - currentAmount) * fraction
        smoothingFramesRemaining -= step
        if smoothingFramesRemaining == 0 { currentAmount = targetAmount }
    }

    /// One frame of the orbit: advance the LFO, read each channel at
    /// its own varying delay (linear interpolation), balance them,
    /// and crossfade with the dry signal.
    private func orbit(left: Float, right: Float) -> (Float, Float) {
        let pan = Float(sin(phase))
        phase += 2 * Double.pi * Self.lfoHertz / sampleRate
        let center = Float(Self.centerDelayMilliseconds / 1_000 * sampleRate)
        let swing = Float(Self.swingDelayMilliseconds / 1_000 * sampleRate)
        let delayedLeft = read(line: delayLeft, delay: center + swing * pan)
        let delayedRight = read(line: delayRight, delay: center - swing * pan)
        delayLeft[delayIndex] = left
        delayRight[delayIndex] = right
        delayIndex += 1
        if delayIndex >= delayCapacity { delayIndex = 0 }
        let gainLeft = 1 - Self.balanceSwing * pan
        let gainRight = 1 + Self.balanceSwing * pan
        let wetLeft = delayedLeft * gainLeft
        let wetRight = delayedRight * gainRight
        let amount = currentAmount
        return (left * (1 - amount) + wetLeft * amount,
                right * (1 - amount) + wetRight * amount)
    }

    /// Read the delay line `delay` samples back, fractional, with
    /// linear interpolation. `delayIndex` points at the next slot to
    /// write, so the sample from `delay` frames ago sits at
    /// `delayIndex - delay`.
    private func read(line: [Float], delay: Float) -> Float {
        var position = Float(delayIndex) - delay
        while position < 0 { position += Float(delayCapacity) }
        let index0 = Int(position) % delayCapacity
        let index1 = (index0 + 1) % delayCapacity
        let fraction = position - Float(index0)
        return line[index0] * (1 - fraction) + line[index1] * fraction
    }

    private func processInterleaved(_ samples: UnsafeMutablePointer<Float>, frames: Int, channels: Int) {
        for frame in 0..<frames {
            let base = frame * channels
            let (left, right) = orbit(left: samples[base], right: samples[base + 1])
            samples[base] = left
            samples[base + 1] = right
        }
    }

    private func processPlanar(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        for frame in 0..<frames {
            let (newLeft, newRight) = orbit(left: left[frame], right: right[frame])
            left[frame] = newLeft
            right[frame] = newRight
        }
    }
}

/// Reverb: one instance per tap. A Freeverb-style network — eight
/// parallel comb filters into four series allpass filters per
/// channel, send-style (the dry signal passes through unchanged and
/// the wet is added). The scene sets the comb feedback (which sets
/// the decay time), the damping and the wet level; KTV adds two
/// short early-reflection taps of the dry signal. Switching scenes
/// only retunes the combs, so the tail morphs instead of cutting;
/// turning off fades the wet out over 80 ms and then flushes the
/// state, so no stale tail rings when it comes back.
///
/// Threading mirrors the other stages: the target comes from the C
/// effects store (revision-cached), everything else lives only on
/// the audio thread. No allocation or locking in `process`.
final class ReverbDSP: @unchecked Sendable {
    private static let smoothingSeconds = 0.08
    private static let epsilon: Float = 0.0001
    private static let combDelaySamples: [Int] = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617]
    private static let allpassDelaySamples: [Int] = [556, 441, 341, 225]
    private static let allpassFeedback: Float = 0.5
    private static let combInputScale: Float = 1.0

    private struct Parameters {
        var feedback: Float
        var damp: Float
        var wet: Float
        var earlyTap1DelayMs: Double
        var earlyTap1Gain: Float
        var earlyTap2DelayMs: Double
        var earlyTap2Gain: Float
    }

    private struct CombFilter {
        var buffer: [Float]
        var index = 0
        var filterStore: Float = 0
        var feedback: Float
        var damp: Float

        mutating func process(_ input: Float) -> Float {
            let output = buffer[index]
            filterStore = output * (1 - damp) + filterStore * damp
            buffer[index] = input + feedback * filterStore
            index += 1
            if index >= buffer.count { index = 0 }
            return output
        }

        mutating func reset() {
            for i in buffer.indices { buffer[i] = 0 }
            index = 0
            filterStore = 0
        }
    }

    private struct AllpassFilter {
        var buffer: [Float]
        var index = 0
        var feedback: Float

        mutating func process(_ input: Float) -> Float {
            let delayed = buffer[index]
            let output = -feedback * input + delayed
            buffer[index] = input + feedback * output
            index += 1
            if index >= buffer.count { index = 0 }
            return output
        }

        mutating func reset() {
            for i in buffer.indices { buffer[i] = 0 }
            index = 0
        }
    }

    private struct ReverbChannel {
        var combs: [CombFilter]
        var allpasses: [AllpassFilter]
        var earlyLine: [Float]
        var earlyIndex = 0

        /// One frame: combs in parallel, allpasses in series, then
        /// the early-reflection taps of the dry signal. Returns the
        /// wet sample (the dry is added by the caller).
        mutating func process(_ input: Float, parameters: Parameters, earlyTap1Samples: Int, earlyTap2Samples: Int) -> Float {
            var sum: Float = 0
            for i in combs.indices { sum += combs[i].process(input * ReverbDSP.combInputScale) }
            var wet = sum
            for i in allpasses.indices { wet = allpasses[i].process(wet) }
            if parameters.earlyTap1Gain != 0 {
                wet += readEarly(delay: earlyTap1Samples) * parameters.earlyTap1Gain
            }
            if parameters.earlyTap2Gain != 0 {
                wet += readEarly(delay: earlyTap2Samples) * parameters.earlyTap2Gain
            }
            earlyLine[earlyIndex] = input
            earlyIndex += 1
            if earlyIndex >= earlyLine.count { earlyIndex = 0 }
            return wet
        }

        private func readEarly(delay: Int) -> Float {
            var position = earlyIndex - delay
            while position < 0 { position += earlyLine.count }
            return earlyLine[position]
        }

        mutating func reset() {
            for i in combs.indices { combs[i].reset() }
            for i in allpasses.indices { allpasses[i].reset() }
            for i in earlyLine.indices { earlyLine[i] = 0 }
            earlyIndex = 0
        }

        mutating func retune(feedback: Float, damp: Float) {
            for i in combs.indices {
                combs[i].feedback = feedback
                combs[i].damp = damp
            }
        }
    }

    private var sampleRate: Double = 44_100
    private var channelCount = 2
    private var isInterleaved = true
    private var currentAmount: Float = 0
    private var targetAmount: Float = 0
    private var smoothingFramesRemaining = 0
    private var lastRevision = UInt32.max
    private var currentScene = ReverbScene.off
    private var parameters = ReverbDSP.parameters(for: .off)
    private var channels: [ReverbChannel] = []
    private var earlyTap1Samples = 0
    private var earlyTap2Samples = 0
    private var hasFilterHistory = false

    private static func parameters(for scene: ReverbScene) -> Parameters {
        switch scene {
        case .off:
            return Parameters(feedback: 0, damp: 0, wet: 0, earlyTap1DelayMs: 0, earlyTap1Gain: 0, earlyTap2DelayMs: 0, earlyTap2Gain: 0)
        case .hall:
            // RT60 ~1.8 s, wet 0.25.
            return Parameters(feedback: 0.887, damp: 0.2, wet: 0.25, earlyTap1DelayMs: 0, earlyTap1Gain: 0, earlyTap2DelayMs: 0, earlyTap2Gain: 0)
        case .theater:
            // RT60 ~1.2 s, wet 0.20.
            return Parameters(feedback: 0.836, damp: 0.2, wet: 0.20, earlyTap1DelayMs: 0, earlyTap1Gain: 0, earlyTap2DelayMs: 0, earlyTap2Gain: 0)
        case .ktv:
            // RT60 ~0.9 s, wet 0.30, two short early reflections.
            return Parameters(feedback: 0.787, damp: 0.3, wet: 0.30, earlyTap1DelayMs: 25, earlyTap1Gain: 0.15, earlyTap2DelayMs: 45, earlyTap2Gain: 0.10)
        case .bathroom:
            // RT60 ~0.5 s, bright, wet 0.35.
            return Parameters(feedback: 0.649, damp: 0.1, wet: 0.35, earlyTap1DelayMs: 0, earlyTap1Gain: 0, earlyTap2DelayMs: 0, earlyTap2Gain: 0)
        }
    }

    func configure(format: AudioStreamBasicDescription) {
        let nextSampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44_100
        let nextChannelCount = min(max(1, Int(format.mChannelsPerFrame)), 2)
        sampleRate = nextSampleRate
        channelCount = nextChannelCount
        isInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
        let scale = sampleRate / 44_100
        let earlyLineLength = Int(ceil(0.05 * sampleRate)) + 2
        channels = (0..<channelCount).map { _ in
            ReverbChannel(
                combs: Self.combDelaySamples.map { delay in
                    CombFilter(
                        buffer: [Float](repeating: 0, count: max(1, Int((Double(delay) * scale).rounded()))),
                        feedback: parameters.feedback, damp: parameters.damp)
                },
                allpasses: Self.allpassDelaySamples.map { delay in
                    AllpassFilter(
                        buffer: [Float](repeating: 0, count: max(1, Int((Double(delay) * scale).rounded()))),
                        feedback: Self.allpassFeedback)
                },
                earlyLine: [Float](repeating: 0, count: earlyLineLength))
        }
        earlyTap1Samples = Int((parameters.earlyTap1DelayMs / 1_000 * sampleRate).rounded())
        earlyTap2Samples = Int((parameters.earlyTap2DelayMs / 1_000 * sampleRate).rounded())
        hasFilterHistory = false
        adoptPublishedTarget(force: true)
        currentAmount = targetAmount
        smoothingFramesRemaining = 0
    }

    func reset() {
        for i in channels.indices { channels[i].reset() }
        hasFilterHistory = false
    }

    func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames requestedFrames: Int) {
        guard requestedFrames > 0 else { return }
        adoptPublishedTarget(force: false)
        if smoothingFramesRemaining == 0,
           abs(targetAmount - currentAmount) > Self.epsilon {
            smoothingFramesRemaining = max(1, Int(sampleRate * Self.smoothingSeconds))
        }
        advanceSmoothing(frames: requestedFrames)

        // Off and fully faded out: passthrough, and flush the state
        // so no stale tail rings when the reverb comes back.
        let transparent = abs(currentAmount) < Self.epsilon && smoothingFramesRemaining == 0
        if transparent {
            if hasFilterHistory { reset() }
            return
        }

        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        if isInterleaved {
            guard let first = buffers.first, let raw = first.mData else { return }
            let availableFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let channels = min(channelCount, max(1, Int(first.mNumberChannels)))
            guard channels >= 1 else { return }
            let frames = min(requestedFrames, availableFloats / channels)
            let samples = raw.bindMemory(to: Float.self, capacity: availableFloats)
            processInterleaved(samples, frames: frames, channels: channels)
        } else {
            guard buffers.count >= 1 else { return }
            let count = min(channelCount, buffers.count)
            for channel in 0..<count {
                let buffer = buffers[channel]
                guard let raw = buffer.mData else { continue }
                let availableFloats = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                let frames = min(requestedFrames, availableFloats)
                let samples = raw.bindMemory(to: Float.self, capacity: availableFloats)
                processPlanar(samples, frames: frames, channel: channel)
            }
        }
        hasFilterHistory = true
    }

    private func adoptPublishedTarget(force: Bool) {
        var spatial: Int32 = 0
        var reverb: Int32 = 0
        var vocalLevel: Float = 1
        var dynamics: Int32 = 0
        let revision = HAoEffectsLoad(&spatial, &reverb, &vocalLevel, &dynamics)
        guard force || revision != lastRevision else { return }
        lastRevision = revision
        let scene = ReverbScene(cValue: reverb)
        if scene != currentScene {
            currentScene = scene
            parameters = Self.parameters(for: scene)
            // Retune the combs in place; the tail morphs instead of
            // cutting, and no state is thrown away.
            for i in channels.indices {
                channels[i].retune(feedback: parameters.feedback, damp: parameters.damp)
            }
            earlyTap1Samples = Int((parameters.earlyTap1DelayMs / 1_000 * sampleRate).rounded())
            earlyTap2Samples = Int((parameters.earlyTap2DelayMs / 1_000 * sampleRate).rounded())
        }
        targetAmount = scene == .off ? 0 : 1
    }

    private func advanceSmoothing(frames: Int) {
        guard smoothingFramesRemaining > 0 else { return }
        let step = min(frames, smoothingFramesRemaining)
        let fraction = Float(step) / Float(smoothingFramesRemaining)
        currentAmount += (targetAmount - currentAmount) * fraction
        smoothingFramesRemaining -= step
        if smoothingFramesRemaining == 0 { currentAmount = targetAmount }
    }

    private func processInterleaved(_ samples: UnsafeMutablePointer<Float>, frames: Int, channels channelCount: Int) {
        let params = parameters
        let tap1 = earlyTap1Samples
        let tap2 = earlyTap2Samples
        let wetGain = params.wet * currentAmount
        for frame in 0..<frames {
            let base = frame * channelCount
            for channel in 0..<channelCount {
                let input = samples[base + channel]
                let wet = self.channels[channel].process(input, parameters: params, earlyTap1Samples: tap1, earlyTap2Samples: tap2)
                samples[base + channel] = input + wet * wetGain
            }
        }
    }

    private func processPlanar(_ samples: UnsafeMutablePointer<Float>, frames: Int, channel: Int) {
        let params = parameters
        let tap1 = earlyTap1Samples
        let tap2 = earlyTap2Samples
        let wetGain = params.wet * currentAmount
        for frame in 0..<frames {
            let input = samples[frame]
            let wet = channels[channel].process(input, parameters: params, earlyTap1Samples: tap1, earlyTap2Samples: tap2)
            samples[frame] = input + wet * wetGain
        }
    }
}

/// Dynamics: one instance per tap. A single slot holding one of
/// two modes — level (a slow automatic gain control) or night (a
/// downward compressor with automatic makeup). Level rides the RMS
/// toward -18 dBFS with a 1 s attack and 3 s release, clamped to
/// +/-6 dB, so quiet passages come up and loud ones come down.
/// Night reduces peaks above -24 dBFS at 4:1 with a 10 ms attack
/// and 200 ms release, and the makeup follows the average reduction
/// on a 1 s time constant, so the average level stays put while the
/// peaks are tamed. The amount crossfades over 80 ms so toggling
/// never clicks.
///
/// Threading mirrors the other stages: the target comes from the C
/// effects store (revision-cached), everything else lives only on
/// the audio thread. No allocation or locking in `process`.
final class DynamicsDSP: @unchecked Sendable {
    private static let smoothingSeconds = 0.08
    private static let epsilon: Float = 0.0001
    private static let levelReferenceRMS: Float = 0.126  // -18 dBFS
    private static let levelMaxGain: Float = 2.0  // +6 dB
    private static let levelMinGain: Float = 0.5  // -6 dB
    private static let nightThresholdDB: Float = -24
    private static let nightRatio: Float = 4
    private static let nightMakeupSeconds = 1.0

    private var sampleRate: Double = 44_100
    private var channelCount = 2
    private var isInterleaved = true
    private var currentAmount: Float = 0
    private var targetAmount: Float = 0
    private var smoothingFramesRemaining = 0
    private var lastRevision = UInt32.max
    private var currentMode = DynamicsMode.off
    private var levelEnvelope: Float = 0
    private var peakEnvelope: Float = 0
    private var makeupEnvelopeDB: Float = 0
    private var hasFilterHistory = false

    func configure(format: AudioStreamBasicDescription) {
        let nextSampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44_100
        let nextChannelCount = max(1, Int(format.mChannelsPerFrame))
        sampleRate = nextSampleRate
        channelCount = nextChannelCount
        isInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
        levelEnvelope = 0
        peakEnvelope = 0
        makeupEnvelopeDB = 0
        hasFilterHistory = false
        adoptPublishedTarget(force: true)
        currentAmount = targetAmount
        smoothingFramesRemaining = 0
    }

    func reset() {
        levelEnvelope = 0
        peakEnvelope = 0
        makeupEnvelopeDB = 0
        hasFilterHistory = false
    }

    func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames requestedFrames: Int) {
        guard requestedFrames > 0 else { return }
        adoptPublishedTarget(force: false)
        if smoothingFramesRemaining == 0,
           abs(targetAmount - currentAmount) > Self.epsilon {
            smoothingFramesRemaining = max(1, Int(sampleRate * Self.smoothingSeconds))
        }
        advanceSmoothing(frames: requestedFrames)

        // Off and fully faded out: passthrough, and clear the
        // envelopes so no stale level rides into the next mode.
        let transparent = abs(currentAmount) < Self.epsilon && smoothingFramesRemaining == 0
        if transparent {
            if hasFilterHistory { reset() }
            return
        }

        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        if isInterleaved {
            guard let first = buffers.first, let raw = first.mData else { return }
            let availableFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let channels = min(channelCount, max(1, Int(first.mNumberChannels)))
            guard channels >= 1 else { return }
            let frames = min(requestedFrames, availableFloats / channels)
            let samples = raw.bindMemory(to: Float.self, capacity: availableFloats)
            processInterleaved(samples, frames: frames, channels: channels)
        } else {
            guard buffers.count >= 1 else { return }
            let count = min(channelCount, buffers.count)
            if count >= 2 {
                let leftBuffer = buffers[0]
                let rightBuffer = buffers[1]
                guard let leftRaw = leftBuffer.mData, let rightRaw = rightBuffer.mData else { return }
                let leftCount = Int(leftBuffer.mDataByteSize) / MemoryLayout<Float>.size
                let rightCount = Int(rightBuffer.mDataByteSize) / MemoryLayout<Float>.size
                let frames = min(requestedFrames, leftCount, rightCount)
                let leftSamples = leftRaw.bindMemory(to: Float.self, capacity: leftCount)
                let rightSamples = rightRaw.bindMemory(to: Float.self, capacity: rightCount)
                processPlanarPair(left: leftSamples, right: rightSamples, frames: frames)
            } else {
                let buffer = buffers[0]
                guard let raw = buffer.mData else { return }
                let availableFloats = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                let frames = min(requestedFrames, availableFloats)
                let samples = raw.bindMemory(to: Float.self, capacity: availableFloats)
                processPlanarMono(samples, frames: frames)
            }
        }
        hasFilterHistory = true
    }

    private func adoptPublishedTarget(force: Bool) {
        var spatial: Int32 = 0
        var reverb: Int32 = 0
        var vocalLevel: Float = 1
        var dynamics: Int32 = 0
        let revision = HAoEffectsLoad(&spatial, &reverb, &vocalLevel, &dynamics)
        guard force || revision != lastRevision else { return }
        lastRevision = revision
        let mode = DynamicsMode(cValue: dynamics)
        if mode != currentMode {
            currentMode = mode
            // A new mode starts from a clean level: the old
            // envelope would ride the wrong gain into the new mode.
            levelEnvelope = 0
            peakEnvelope = 0
            makeupEnvelopeDB = 0
        }
        targetAmount = mode == .off ? 0 : 1
    }

    private func advanceSmoothing(frames: Int) {
        guard smoothingFramesRemaining > 0 else { return }
        let step = min(frames, smoothingFramesRemaining)
        let fraction = Float(step) / Float(smoothingFramesRemaining)
        currentAmount += (targetAmount - currentAmount) * fraction
        smoothingFramesRemaining -= step
        if smoothingFramesRemaining == 0 { currentAmount = targetAmount }
    }

    /// One-pole smoothing coefficient for a time constant in seconds.
    private func coefficient(seconds: Double) -> Float {
        Float(1 - exp(-1 / (seconds * sampleRate)))
    }

    /// The gain for one frame, from the running envelopes. Leveling
    /// rides the RMS toward the reference; night reduces peaks and
    /// makes up the average.
    private func gain(left: Float, right: Float) -> Float {
        switch currentMode {
        case .off:
            return 1
        case .leveling:
            let power = (left * left + right * right) * 0.5
            let attack = coefficient(seconds: 1.0)
            let release = coefficient(seconds: 3.0)
            if power > levelEnvelope {
                levelEnvelope += (power - levelEnvelope) * attack
            } else {
                levelEnvelope += (power - levelEnvelope) * release
            }
            guard levelEnvelope > 0 else { return 1 }
            let target = Self.levelReferenceRMS / sqrt(levelEnvelope)
            return min(Self.levelMaxGain, max(Self.levelMinGain, target))
        case .night:
            let peak = max(abs(left), abs(right))
            let attack = coefficient(seconds: 0.01)
            let release = coefficient(seconds: 0.2)
            if peak > peakEnvelope {
                peakEnvelope += (peak - peakEnvelope) * attack
            } else {
                peakEnvelope += (peak - peakEnvelope) * release
            }
            guard peakEnvelope > 0 else { return 1 }
            let peakDB = 20 * log10(peakEnvelope)
            let reductionDB = max(0, (peakDB - Self.nightThresholdDB) * (1 - 1 / Self.nightRatio))
            let slow = coefficient(seconds: Self.nightMakeupSeconds)
            makeupEnvelopeDB += (reductionDB - makeupEnvelopeDB) * slow
            let gain = pow(10, -reductionDB / 20)
            let makeup = pow(10, makeupEnvelopeDB / 20)
            return gain * makeup
        }
    }

    private func processInterleaved(_ samples: UnsafeMutablePointer<Float>, frames: Int, channels: Int) {
        let amount = currentAmount
        for frame in 0..<frames {
            let base = frame * channels
            let left = samples[base]
            let right = channels >= 2 ? samples[base + 1] : left
            let g = gain(left: left, right: right)
            samples[base] = left * (1 - amount) + left * g * amount
            if channels >= 2 {
                samples[base + 1] = right * (1 - amount) + right * g * amount
            }
        }
    }

    /// Planar stereo is processed as a pair, so the shared envelope
    /// advances once per frame, the same as the interleaved path.
    private func processPlanarPair(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        let amount = currentAmount
        for frame in 0..<frames {
            let l = left[frame]
            let r = right[frame]
            let g = gain(left: l, right: r)
            left[frame] = l * (1 - amount) + l * g * amount
            right[frame] = r * (1 - amount) + r * g * amount
        }
    }

    private func processPlanarMono(_ samples: UnsafeMutablePointer<Float>, frames: Int) {
        let amount = currentAmount
        for frame in 0..<frames {
            let value = samples[frame]
            let g = gain(left: value, right: value)
            samples[frame] = value * (1 - amount) + value * g * amount
        }
    }
}

struct BiquadCoefficients: Equatable, Sendable {
    let b0: Float
    let b1: Float
    let b2: Float
    let a1: Float
    let a2: Float

    static let identity = BiquadCoefficients(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)
}

private struct BiquadState {
    var z1: Float
    var z2: Float

    static let zero = BiquadState(z1: 0, z2: 0)
}

enum EqualizerMath {
    static let q = 1.4

    static func peakingCoefficients(frequency: Double, gainDB: Double,
                                    sampleRate: Double) -> BiquadCoefficients {
        guard gainDB.isFinite, abs(gainDB) > 0.000_001,
              frequency > 0, frequency < sampleRate * 0.5 else { return .identity }
        let amplitude = pow(10, gainDB / 40)
        let omega = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(omega) / (2 * q)
        let a0 = 1 + alpha / amplitude
        return BiquadCoefficients(
            b0: Float((1 + alpha * amplitude) / a0),
            b1: Float((-2 * cos(omega)) / a0),
            b2: Float((1 - alpha * amplitude) / a0),
            a1: Float((-2 * cos(omega)) / a0),
            a2: Float((1 - alpha / amplitude) / a0)
        )
    }

    /// RBJ highpass (Q 0.707, Butterworth) — the vocal cut's 300 Hz
    /// low edge. Returns identity outside the usable range.
    static func highpassCoefficients(frequency: Double, sampleRate: Double) -> BiquadCoefficients {
        guard frequency > 0, frequency < sampleRate * 0.5 else { return .identity }
        let omega = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(omega) / (2 * 0.7071)
        let cosOmega = cos(omega)
        let a0 = 1 + alpha
        return BiquadCoefficients(
            b0: Float((1 + cosOmega) / 2 / a0),
            b1: Float(-(1 + cosOmega) / a0),
            b2: Float((1 + cosOmega) / 2 / a0),
            a1: Float(-2 * cosOmega / a0),
            a2: Float((1 - alpha) / a0)
        )
    }

    /// RBJ lowpass (Q 0.707, Butterworth) — the vocal cut's 3.4 kHz
    /// high edge. Returns identity outside the usable range.
    static func lowpassCoefficients(frequency: Double, sampleRate: Double) -> BiquadCoefficients {
        guard frequency > 0, frequency < sampleRate * 0.5 else { return .identity }
        let omega = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(omega) / (2 * 0.7071)
        let cosOmega = cos(omega)
        let a0 = 1 + alpha
        return BiquadCoefficients(
            b0: Float((1 - cosOmega) / 2 / a0),
            b1: Float((1 - cosOmega) / a0),
            b2: Float((1 - cosOmega) / 2 / a0),
            a1: Float(-2 * cosOmega / a0),
            a2: Float((1 - alpha) / a0)
        )
    }

    static func automaticPreampDB(gains: [Float], sampleRate: Double) -> Float {
        guard gains.count == EqualizerConfiguration.bandCount,
              gains.contains(where: { $0 > 0 }) else { return 0 }
        let minimumFrequency = 20.0
        let maximumFrequency = min(20_000, sampleRate * 0.45)
        let ratio = maximumFrequency / minimumFrequency
        var peakDB = 0.0
        for point in 0..<256 {
            let fraction = Double(point) / 255
            let frequency = minimumFrequency * pow(ratio, fraction)
            peakDB = max(
                peakDB,
                responseDB(gains: gains, frequency: frequency, sampleRate: sampleRate)
            )
        }
        return peakDB > 0 ? Float(-(peakDB + 0.5)) : 0
    }

    static func responseDB(gains: [Float], frequency: Double, sampleRate: Double) -> Double {
        guard gains.count == EqualizerConfiguration.bandCount,
              frequency > 0, frequency < sampleRate * 0.5 else { return 0 }
        let omega = 2 * Double.pi * frequency / sampleRate
        var response = 0.0
        for index in gains.indices {
            let center = Double(EqualizerConfiguration.frequencies[index])
            guard center < sampleRate * 0.45 else { continue }
            let coefficients = peakingCoefficients(
                frequency: center, gainDB: Double(gains[index]), sampleRate: sampleRate)
            response += magnitudeDB(coefficients, omega: omega)
        }
        return response
    }

    private static func magnitudeDB(_ coefficients: BiquadCoefficients, omega: Double) -> Double {
        let cos1 = cos(omega)
        let sin1 = sin(omega)
        let cos2 = cos(2 * omega)
        let sin2 = sin(2 * omega)
        let numeratorReal = Double(coefficients.b0)
            + Double(coefficients.b1) * cos1 + Double(coefficients.b2) * cos2
        let numeratorImaginary = -Double(coefficients.b1) * sin1
            - Double(coefficients.b2) * sin2
        let denominatorReal = 1 + Double(coefficients.a1) * cos1
            + Double(coefficients.a2) * cos2
        let denominatorImaginary = -Double(coefficients.a1) * sin1
            - Double(coefficients.a2) * sin2
        let numerator = hypot(numeratorReal, numeratorImaginary)
        let denominator = max(hypot(denominatorReal, denominatorImaginary), 1e-12)
        return 20 * log10(max(numerator / denominator, 1e-12))
    }
}
