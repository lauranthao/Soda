#if os(iOS)
import Foundation

// PlayerServiceIOS+ListenTogether.swift — the only place the
// listen-together store touches the player. New file; no existing
// PlayerServiceIOS file is modified.
//
// Every entry goes through the normal resolution chain — a remote
// track change is a `startPlaying(..., manual: false)`, i.e. an
// automatic advance: failure memory is kept (a dead song is still
// skipped fast), the first playable source still plays immediately,
// and quality tiers still only order the attempts. Nothing here
// invents a second playback path.

@MainActor
extension PlayerService {
    /// Called when a room session is established (create / join /
    /// restore). The room takes over the queue, so a liked-roam loop
    /// or a 心动模式 session underneath would fight it at the next
    /// natural tail — both stand down on entry. They do not resume on
    /// leave; the user re-enters them explicitly. This is also what
    /// keeps similar-autoplay from extending the room queue: with the
    /// heartbeat context cleared, a room member's natural tail drains
    /// (or follows the room), and the monitor's queue repair re-adopts
    /// the server list if anything else extends it.
    func listenTogetherBeginSession() {
        // A room takes over the queue: snapshot what is playing first
        // so leaving the room restores it. FM does not run inside a
        // room — its advance would eat the room queue, and a host in FM
        // could never send a playlist from an empty FM queue.
        saveDisplacedQueue()
        isFMMode = false
        fmProvider = nil
        qishuiFeedState = nil
        fmUpcoming = []
        isLikedRoam = false
        currentContext = nil
    }

    /// Adopts the room's playlist without touching what is playing.
    /// The server order wins over shuffle while in a room, so the
    /// shuffled list is set to the same order — `activeQueue` is the
    /// room list either way. If the song playing now is not in the new
    /// list it is appended, so `currentIndex` stays valid and playback
    /// is never interrupted by a queue adoption.
    func listenTogetherAdoptQueue(_ tracks: [Track], keepingCurrentID: Int?) {
        guard !tracks.isEmpty else { return }
        var adopted = tracks
        if let keepingCurrentID,
           let current = currentTrack,
           current.id == keepingCurrentID,
           !adopted.contains(where: { $0.id == keepingCurrentID }) {
            adopted.append(current)
        }
        queue = adopted
        shuffledQueue = adopted
        if let keepingCurrentID,
           let index = adopted.firstIndex(where: { $0.id == keepingCurrentID }) {
            currentIndex = index
        }
    }

    /// Applies a server playback command: room playlist + target song
    /// + playhead + play state.
    ///
    /// - A new target song resolves through `startPlaying` with
    ///   `manual: false` (automatic, like an auto-advance) at the
    ///   remote progress, so the song starts at the room's position.
    /// - The same song only seeks when the drift is past the
    ///   threshold, so a poll never stutters playback.
    /// - The play state is aligned last. A pause issued before the
    ///   new asset installs is safe: the install only starts the
    ///   engine while `isPlaying` is true.
    func listenTogetherApplyPlayback(
        tracks: [Track],
        targetSongID: Int,
        progress: TimeInterval,
        isPlaying: Bool
    ) {
        guard !tracks.isEmpty,
              let targetIndex = tracks.firstIndex(where: { $0.id == targetSongID }) else {
            return
        }
        let target = tracks[targetIndex]
        if currentTrack?.id != targetSongID {
            queue = tracks
            shuffledQueue = tracks
            currentIndex = targetIndex
            startPlaying(target, resumeAt: max(progress, 0), manual: false)
        } else {
            queue = tracks
            shuffledQueue = tracks
            currentIndex = targetIndex
            if let target = ListenTogetherSync.seekTarget(
                localProgress: self.progress,
                remoteProgress: progress
            ) {
                seek(to: max(target, 0))
            }
        }
        // The play state is set directly to the target, never toggled:
        // a toggle reads the current state, so a tap that landed
        // between the check and the call would flip a remote "play"
        // into a local pause (or the reverse).
        if isPlaying, !self.isPlaying {
            resumePlayback()
        } else if !isPlaying, self.isPlaying {
            pause()
        }
    }
}
#endif
