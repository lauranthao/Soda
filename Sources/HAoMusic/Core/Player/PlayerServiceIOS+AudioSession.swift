#if os(iOS)
import CarPlay
import Combine
import AVFoundation
import Foundation
import OSLog
import UIKit

// PlayerServiceIOS+AudioSession.swift — split from PlayerServiceIOS.swift (0.3.0 Phase 10 B-leg).
// Audio session (interruptions, route changes, media-services reset) of the @MainActor PlayerService.
// Method bodies are verbatim from the original file; only access levels
// were widened from `private` to internal, so these extensions can be
// reached from the other PlayerServiceIOS+*.swift files. No behaviour changed.

/// KVO bridge for `secondaryAudioShouldBeSilencedHint`. The hint
/// property has no Swift key-path observation guarantee, so this
/// observes it by name; if the system never posts the change, the
/// silence-hint notification beside it still drives the restore.
/// Held by PlayerService for the life of the app, so the observer
/// is never removed.
final class SecondaryAudioHintObserver: NSObject {
    var onChange: ((Bool) -> Void)?

    override func observeValue(
        forKeyPath keyPath: String?, of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        guard keyPath == "secondaryAudioShouldBeSilencedHint" else {
            super.observeValue(forKeyPath: keyPath, of: object,
                               change: change, context: context)
            return
        }
        onChange?(AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint)
    }
}

@MainActor
extension PlayerService {
    // MARK: - Audio session (interruptions, route changes, media-services reset)

    /// The one place the audio session category is set. Mixing needs the
    /// default policy: `.longFormAudio` and `.mixWithOthers` cannot coexist,
    /// so switching to mixing drops the policy back to `.default`; switching
    /// off restores the long-form session this app started with.
    /// Activates the session at the moment playback actually starts.
    /// Init only sets the category, so opening the app never silences
    /// another app's music; the first play press takes the session.
    func activateAudioSession() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    func setSessionCategory(mixing: Bool) throws {
        try AVAudioSession.sharedInstance().setCategory(
            .playback, mode: .default,
            policy: mixing ? .default : .longFormAudio,
            options: mixing ? .mixWithOthers : [])
    }

    /// Applies a change of the mix switch to the live session. Changing the
    /// policy can re-route the output, so a playing engine is stopped first
    /// and restarted afterwards; a failed switch writes the toggle back to
    /// the value the session still has, so the UI snaps back by itself.
    /// The pause goes through pause() (not a raw engine.pause): leaving
    /// isPlaying true while the engine is stopped is a transient state
    /// the stall watchdog and the lyric outputs would read as a stalled
    /// song and act on.
    func applyMixSetting() {
        let mixing = SettingsManager.shared.mixWithOtherApps
        guard mixing != sessionMixesWithOthers else { return }
        let wasPlaying = isPlaying
        if wasPlaying { pause() }
        do {
            try setSessionCategory(mixing: mixing)
            sessionMixesWithOthers = mixing
        } catch {
            SettingsManager.shared.mixWithOtherApps = sessionMixesWithOthers
            ToastCenter.shared.show("无法切换播放方式，请稍后重试")
            if wasPlaying {
                engine.play()
                isPlaying = true
                NowPlayingManager.shared.updateElapsed(progress, rate: 1)
                syncLyricOutputs()
            }
            return
        }
        if wasPlaying {
            engine.play()
            isPlaying = true
            NowPlayingManager.shared.updateElapsed(progress, rate: 1)
            syncLyricOutputs()
        }
    }

    func handleAudioInterruption(_ note: Notification) {
        guard let typeValue = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        switch type {
        case .began:
            wasPlayingBeforeInterruption = isPlaying
            interruptionBeganAt = Date()
            isInterrupted = true
            if isPlaying {
                // An interruption mid-transition abandons the blend: the
                // spare deck would not resume with the main deck.
                if autoMixState == .transitioning {
                    cancelAutoMix()
                }
                // A rate glide still running after a promotion must not
                // set a non-zero rate while the system has silenced us.
                cancelRateGlide()
                // The system already silenced us; sync our state and UI.
                isPlaying = false
                NowPlayingManager.shared.updateElapsed(progress, rate: 0)
                persistState()
                // The island and the notification lyrics must show the
                // paused state too, or they keep animating a song that
                // is no longer sounding.
                syncLyricOutputs()
            }
        case .ended:
            isInterrupted = false
            let optionsValue = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
            // A short interruption is a notification sound: it often
            // ends without .shouldResume, and returning here left the
            // session ducked, so the music stayed quiet for good.
            let shortInterruption = interruptionBeganAt.map {
                Date().timeIntervalSince($0) < 15
            } ?? false
            interruptionBeganAt = nil
            guard wasPlayingBeforeInterruption,
                  options.contains(.shouldResume) || shortInterruption else {
                // Not resuming: clear the flag here, or a later interruption
                // that *does* carry .shouldResume would revive a song the
                // listener already paused by hand (05-F09).
                wasPlayingBeforeInterruption = false
                restoreSessionAfterDucking()
                return
            }
            wasPlayingBeforeInterruption = false
            restoreSessionAfterDucking()
            engine.play()
            isPlaying = true
            NowPlayingManager.shared.updateElapsed(progress, rate: 1)
            // Resume the island and notification lyrics with the song,
            // or they stay stuck on the paused state.
            syncLyricOutputs()
        @unknown default:
            break
        }
    }

    /// Puts the session category, activation and engine level back
    /// after the system ducked us for a notification sound, then
    /// retries twice more on a delay. The immediate re-assert alone
    /// left the level down on device: it can land while the alert
    /// sound is still tailing off, and the system keeps the duck it
    /// applied. The delayed retries run after the sound has ended,
    /// and they drop and retake the session, which forces the
    /// system to recompute our gain instead of keeping the duck.
    func restoreSessionAfterDucking() {
        applyDuckRestore(cycleSession: false)
        duckRestoreGeneration += 1
        let generation = duckRestoreGeneration
        duckRestoreTask?.cancel()
        duckRestoreTask = Task { [weak self] in
            // 0.6 s, then 1.8 s after the restore was requested.
            // The session is dropped and retaken at most once across
            // the two attempts: cycling can leave a brief audible
            // gap, so the second attempt is a plain re-assert unless
            // the first was skipped by a guard below.
            var didCycle = false
            for delay in [0.6, 1.2] {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled,
                      generation == duckRestoreGeneration else { return }
                // A pause, a fresh interruption, or another app's
                // primary audio starting in the meantime means this
                // attempt must not touch the session; the next
                // attempt (or the hint clearing) still gets its turn.
                guard isPlaying, !isInterrupted,
                      !AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
                else { continue }
                if applyDuckRestore(cycleSession: !didCycle) {
                    didCycle = true
                }
            }
        }
    }

    /// One duck-restore attempt. With `cycleSession` the session is
    /// deactivated (notifying others) and retaken in the same
    /// synchronous pass, so no other state change can interleave;
    /// `isPlaying` is never written here, and a deck that was
    /// playing is restarted before returning. The cycle is skipped
    /// while mixing with other apps (notifying others could resume
    /// their audio over ours), during an AutoMix blend or rate
    /// glide (both decks and the rate are mid-move), and during a
    /// sleep fade (it ends in a pause anyway) — those cases get
    /// the plain re-assert. Returns whether the session was cycled.
    @discardableResult
    private func applyDuckRestore(cycleSession: Bool) -> Bool {
        guard !isInterrupted else { return false }
        let session = AVAudioSession.sharedInstance()
        let wasPlaying = isPlaying
        let canCycle = cycleSession && wasPlaying
            && !sessionMixesWithOthers
            && autoMixState != .transitioning
            && autoMixRateGlideTask == nil
            && sleepFadeTask == nil
            && !session.secondaryAudioShouldBeSilencedHint
        if canCycle {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
        try? setSessionCategory(mixing: sessionMixesWithOthers)
        try? session.setActive(true)
        // The iOS engine is an AVPlayer whose own level stays at
        // full (the system volume is the single control); a sleep
        // fade, an AutoMix blend, or its gain-ride release owns the
        // level while it runs.
        if sleepFadeTask == nil, autoMixState != .transitioning,
           autoMixRideReleaseTask == nil {
            engine.volume = 1
        }
        // Deactivating can stop the deck even though the song is
        // meant to keep playing; restart it without touching the
        // published play state.
        if canCycle, wasPlaying, isPlaying {
            engine.play()
        }
        return canCycle
    }

    /// Rebuilds the audio session after the media server died (05-F12).
    /// Best effort only: while the server is still lost the calls fail,
    /// and the reset notice below retries them once it is back.
    func rebuildAudioSession() {
        try? setSessionCategory(mixing: sessionMixesWithOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// Media services reset: the old player item is dead, so resume from
    /// the breakpoint the same way an interruption resumes — re-resolve
    /// and play from `progress`. Paused with a dead item, drop the item
    /// so the next play press re-resolves instead of no-op playing it.
    func handleMediaServicesReset() {
        rebuildAudioSession()
        guard let track = currentTrack else { return }
        if isPlaying {
            startPlaying(track, resumeAt: progress, manual: false)
        } else if engine.currentItem != nil {
            engine.replaceCurrentItem(with: nil)
            releaseCurrentPlaybackResources()
        }
    }
}
#endif
