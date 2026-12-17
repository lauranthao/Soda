#if os(iOS)
import CoreHaptics
import Foundation

/// 音乐触感：跟着歌曲的真实节拍点（downbeat 分析）轻震。
///
/// 节拍来自 DownbeatStore 的真实分析（下载或缓存完整后
/// 自动分析并持久化）。没有分析的歌不震——不猜节拍，
/// 和播放页节拍光晕同一条规矩。开关与强度在
/// 设置 → 工具与个性化，默认关。
@MainActor
final class MusicHapticsEngine {
    static let shared = MusicHapticsEngine()

    private var engine: CHHapticEngine?
    private var timer: Timer?
    private var lastProgress: TimeInterval = 0
    private var lastTrackID: Int?

    private init() {}

    /// 播放状态入口：App 根视图在切歌 / 播放暂停 / 开关变化时转发。
    func update(track: Track?, isPlaying: Bool, enabled: Bool) {
        guard enabled, isPlaying, track != nil,
              CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            stop()
            return
        }
        if track?.id != lastTrackID {
            lastTrackID = track?.id
            lastProgress = PlayerService.shared.progress
            // 主动要一次节拍分析（播放页背景也会要，重复调用无副作用）。
            PlayerService.shared.refreshDownbeatsForCurrentTrack()
        }
        startEngineIfNeeded()
        startTimerIfNeeded()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        engine?.stop(completionHandler: nil)
        engine = nil
    }

    private func startEngineIfNeeded() {
        guard engine == nil else { return }
        do {
            let created = try CHHapticEngine()
            created.isAutoShutdownEnabled = true
            created.resetHandler = { [weak self] in
                Task { @MainActor in
                    try? self?.engine?.start()
                }
            }
            try created.start()
            engine = created
        } catch {
            engine = nil
        }
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        // 50ms 轮询播放进度，跨过节拍点就震一下。
        // 节拍间隔通常 ≥ 300ms，50ms 误差听感上贴得住。
        let created = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(created, forMode: .common)
        timer = created
    }

    private func tick() {
        let player = PlayerService.shared
        let settings = SettingsManager.shared
        guard settings.musicHapticsEnabled, player.isPlaying,
              let downbeats = player.currentDownbeats, !downbeats.isEmpty else {
            lastProgress = player.progress
            return
        }
        let progress = player.progress
        // 拖动进度或切歌造成的大跳变不补震，只认正常播放跨过的点。
        if progress > lastProgress, progress - lastProgress < 0.5 {
            for beat in downbeats where beat > lastProgress && beat <= progress {
                pulse(intensity: Float(settings.musicHapticsIntensity))
                break
            }
        }
        lastProgress = progress
    }

    private func pulse(intensity: Float) {
        guard let engine else { return }
        let event = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity,
                                       value: min(max(intensity, 0.2), 1.0)),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.55),
            ],
            relativeTime: 0)
        do {
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            // 震动失败不打扰听歌：停掉引擎，下次播放再试。
            stop()
        }
    }
}
#endif
