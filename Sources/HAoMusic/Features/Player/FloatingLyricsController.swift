#if os(iOS)
import AVFoundation
import AVKit
import CoreMedia
import SwiftUI
import UIKit

/// Floating lyrics over other apps (iOS only).
///
/// The mechanism is Apple's picture-in-picture for a synthetic video
/// source: the current
/// lyric line is rendered into a `CMSampleBuffer` by
/// `FloatingLyricsFrameRenderer`, fed to an
/// `AVSampleBufferDisplayLayer`, and shown by an
/// `AVPictureInPictureController` built on that layer. The source view
/// (`FloatingLyricsPictureInPictureSource`, 96×32, mounted at the app
/// root) only hosts the layer — the window keeps working after the
/// listener navigates away.
///
/// The controller is a singleton; its monitor loop starts on first
/// use and runs for the app's lifetime (1/30s while the window is up
/// and playing, 0.8s otherwise).
@MainActor
final class FloatingLyricsController: NSObject, ObservableObject {
    private static var createdShared: FloatingLyricsController?
    static var shared: FloatingLyricsController {
        if let createdShared { return createdShared }
        let controller = FloatingLyricsController()
        createdShared = controller
        return controller
    }
    /// The controller only if something already created it. Seek
    /// and script-change notifications go through here so ordinary
    /// playback never spins up the PiP machinery for a window the
    /// listener never opened.
    static var sharedIfCreated: FloatingLyricsController? { createdShared }

    @Published private(set) var isSupported = false
    @Published private(set) var isPossible = false
    @Published private(set) var isActive = false
    @Published private(set) var errorMessage: String?

    private let player = PlayerService.shared
    private let displayLayer = AVSampleBufferDisplayLayer()
    private let frameRenderer = FloatingLyricsFrameRenderer()
    private var pictureInPictureController: AVPictureInPictureController?
    private var playbackTimebase: CMTimebase?
    private var monitorTask: Task<Void, Never>?
    private var lastPresentation: FloatingLyricsPresentation?
    /// Presentation time of the last buffer actually enqueued.
    /// A replacement frame at or before this time (paused timebase,
    /// a seek, a forced resync) must flush the renderer first —
    /// enqueueing a duplicate or earlier timestamp on top of the
    /// queued frame is what took the app down from the opacity
    /// slider, whose forced refresh bypasses the presentation
    /// dedup while the paused timebase stands still.
    private var lastEnqueuedTime: CMTime?
    private var lastPlaybackKey: (songID: Int?, isPlaying: Bool)?
    private var artworkImage: CGImage?
    private var artworkSongID: Int?
    private var startTask: Task<Void, Never>?

    private override init() {
        super.init()
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
        configurePlaybackTimebase()
        isSupported = AVPictureInPictureController.isPictureInPictureSupported()
        guard isSupported else { return }
        let contentSource = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self)
        let controller = AVPictureInPictureController(contentSource: contentSource)
        controller.delegate = self
        controller.requiresLinearPlayback = false
        pictureInPictureController = controller
        monitorTask = Task { [weak self] in
            await self?.monitor()
        }
    }

    /// Opens the floating window (or closes it when it is already up).
    /// A no-op with an error message when there is no song or PiP is
    /// not possible right now — the toggle button disables itself in
    /// those states too, so this is the second lock.
    func toggle() {
        guard let pip = pictureInPictureController else {
            errorMessage = String(localized: "此设备不支持悬浮窗歌词")
            return
        }
        if pip.isPictureInPictureActive {
            startTask?.cancel()
            startTask = nil
            pip.stopPictureInPicture()
            return
        }
        guard player.currentTrack != nil else {
            errorMessage = String(localized: "先播放一首歌，再打开悬浮窗歌词")
            return
        }
        refreshArtworkIfNeeded()
        synchronizePlaybackState(force: true)
        refreshFrame(force: true)
        isPossible = pip.isPictureInPicturePossible
        guard isPossible else {
            errorMessage = String(localized: "悬浮窗暂时不可用，稍后再试")
            return
        }
        startTask?.cancel()
        startTask = Task { [weak self] in
            guard let self else { return }
            for _ in 0..<16 {
                guard !Task.isCancelled else { return }
                self.refreshFrame(force: true)
                if self.displayLayerReady,
                   pip.isPictureInPicturePossible {
                    self.startTask = nil
                    self.errorMessage = nil
                    pip.startPictureInPicture()
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            self.startTask = nil
            self.errorMessage = String(localized: "悬浮窗还没准备好，稍后再试")
        }
    }

    func dismissError() { errorMessage = nil }

    /// A seek moved the timeline without changing the song or the
    /// play state — the two things the monitor's sync key watches —
    /// so the timebase kept the pre-seek position and the PiP
    /// timeline never followed. Force the timeline (flush, rebase
    /// on the seek target) and the frame, at once.
    func synchronizeAfterSeek() {
        synchronizePlaybackState(force: true, timelineJump: true)
        refreshFrame(force: true)
    }

    /// The lyric script changed: re-render the showing line in the
    /// new script instead of waiting for the next line.
    func refreshFrameForScriptChange() {
        guard isActive || startTask != nil else {
            lastPresentation = nil
            return
        }
        refreshFrame(force: true)
    }

    /// The opacity slider moved: re-render the current frame at
    /// once (the monitor would also catch it on its next pass,
    /// but paused that pass is a quarter second out and the
    /// slider should answer under the finger). With no window up
    /// and none starting there is nothing on screen to answer:
    /// drop the dedup record so the next primed frame (monitor
    /// pass or window start) renders at the stored opacity,
    /// instead of forcing a frame into a stopped renderer on
    /// every slider step.
    func refreshFrameForOpacityChange() {
        guard isActive || startTask != nil else {
            lastPresentation = nil
            return
        }
        refreshFrame(force: true)
    }

    /// Whether a frame stamped `presentationSeconds` may only be
    /// enqueued after flushing what the renderer already holds:
    /// timestamps must strictly increase, so a frame at or before
    /// the last enqueued one replaces it instead of stacking on
    /// it. Pure, so the rule is testable without a PiP window.
    nonisolated static func needsFlushBeforeEnqueue(
        presentationSeconds: Double,
        lastEnqueuedSeconds: Double?
    ) -> Bool {
        guard let lastEnqueuedSeconds else { return false }
        return presentationSeconds <= lastEnqueuedSeconds
    }

    // MARK: - Source view hosting

    func attachDisplayLayer(to hostLayer: CALayer, bounds: CGRect) {
        if displayLayer.superlayer !== hostLayer {
            displayLayer.removeFromSuperlayer()
            hostLayer.addSublayer(displayLayer)
        }
        displayLayer.contentsScale = hostLayer.contentsScale
        updateDisplayLayerFrame(bounds)
        refreshArtworkIfNeeded()
        synchronizePlaybackState(force: true)
        refreshFrame(force: true)
    }

    func updateDisplayLayerFrame(_ bounds: CGRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
    }

    func detachDisplayLayer(from hostLayer: CALayer) {
        guard displayLayer.superlayer === hostLayer else { return }
        startTask?.cancel()
        startTask = nil
        flushRenderer()
        displayLayer.removeFromSuperlayer()
        isPossible = false
    }

    // MARK: - Monitor loop

    private func monitor() async {
        refreshArtworkIfNeeded()
        synchronizePlaybackState(force: true)
        refreshFrame(force: true)
        while !Task.isCancelled {
            isPossible = pictureInPictureController?.isPictureInPicturePossible ?? false
            refreshArtworkIfNeeded()
            synchronizePlaybackState()
            refreshFrame()
            let interval: TimeInterval
            if isActive, player.isPlaying { interval = 1.0 / 30.0 }
            else if isActive { interval = 0.25 }
            else { interval = 0.8 }
            try? await Task.sleep(for: .seconds(interval))
        }
    }

    // MARK: - Playback state + frames

    /// `isReadyForDisplay` is iOS 17.4+; below that the frame was just
    /// refreshed, so the layer is treated as ready and the PiP
    /// possibility check is the real gate.
    private var displayLayerReady: Bool {
        if #available(iOS 17.4, *) { displayLayer.isReadyForDisplay } else { true }
    }

    private func configurePlaybackTimebase() {
        var timebase: CMTimebase?
        guard CMTimebaseCreateWithSourceClock(
            allocator: kCFAllocatorDefault,
            sourceClock: CMClockGetHostTimeClock(),
            timebaseOut: &timebase) == noErr, let timebase else { return }
        playbackTimebase = timebase
        displayLayer.controlTimebase = timebase
        CMTimebaseSetTime(timebase, time: .zero)
        CMTimebaseSetRate(timebase, rate: 0)
    }

    private func synchronizePlaybackState(force: Bool = false, timelineJump: Bool = false) {
        // Tuples do not conform to Equatable, and the local key is
        // unlabeled while `lastPlaybackKey` is labeled — label the
        // key and compare field by field (build #28).
        let key: (songID: Int?, isPlaying: Bool) = (player.currentTrack?.id, player.isPlaying)
        guard force
            || key.songID != lastPlaybackKey?.songID
            || key.isPlaying != lastPlaybackKey?.isPlaying else { return }
        let timelineChanged = timelineJump || (lastPlaybackKey.map {
            $0.songID != key.songID || $0.isPlaying != key.isPlaying
        } ?? true)
        if timelineChanged {
            flushRenderer()
        }
        if let timebase = playbackTimebase {
            CMTimebaseSetRate(timebase, rate: 0)
            CMTimebaseSetTime(timebase, time: CMTime(seconds: player.progress, preferredTimescale: 600))
            CMTimebaseSetRate(timebase, rate: player.isPlaying ? 1 : 0)
        }
        lastPlaybackKey = key
        pictureInPictureController?.invalidatePlaybackState()
    }

    /// The one flush: clears the renderer's queue and every record
    /// of what was enqueued, so the next frame may reuse a
    /// timestamp. `sampleBufferRenderer` is iOS 17+; on iOS 16 the
    /// display layer itself exposes the same flush.
    private func flushRenderer() {
        if #available(iOS 17.0, *) {
            displayLayer.sampleBufferRenderer.flush()
        } else {
            displayLayer.flush()
        }
        lastPresentation = nil
        lastEnqueuedTime = nil
    }

    /// Whether the renderer can take a buffer right now. A failed
    /// renderer is flushed back to a clean state first; a merely
    /// full queue reports false and the caller drops the frame
    /// without recording it, so the monitor retries it.
    private var rendererReadyForEnqueue: Bool {
        if #available(iOS 17.0, *) {
            let renderer = displayLayer.sampleBufferRenderer
            if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
                flushRenderer()
            }
            return renderer.isReadyForMoreMediaData
        }
        if displayLayer.status == .failed || displayLayer.requiresFlushToResumeDecoding {
            flushRenderer()
        }
        return displayLayer.isReadyForMoreMediaData
    }

    private func refreshFrame(force: Bool = false) {
        let presentation = makePresentation()
        guard force || presentation != lastPresentation else { return }
        guard rendererReadyForEnqueue else { return }
        enqueuePresentation(presentation)
    }

    /// Builds the frame's sample buffer and enqueues it on the iOS 17+
    /// renderer, or directly on the display layer below 17. Every
    /// refresh entry (monitor, opacity slider, artwork arrival,
    /// PiP delegate callbacks, forced resyncs) lands here, so the
    /// timestamp and readiness rules live in this one place.
    private func enqueuePresentation(_ presentation: FloatingLyricsPresentation) {
        let currentTime = playbackTimebase.map { CMTimebaseGetTime($0) }
            ?? CMClockGetTime(CMClockGetHostTimeClock())
        let presentationTime = player.isPlaying
            ? CMTimeAdd(currentTime, FloatingLyricsFrameRenderer.presentationLeadTime)
            : currentTime
        guard presentationTime.isValid, presentationTime.seconds.isFinite else { return }
        guard let sampleBuffer = frameRenderer.makeSampleBuffer(
            presentation: presentation,
            artworkImage: artworkImage,
            presentationTime: presentationTime) else { return }
        // Rendering above is synchronous but the renderer consumes
        // asynchronously: its state can have moved since the check
        // in refreshFrame, and a paused or rewound timebase stamps
        // this frame at or before the queued one. Flush in both
        // cases so the frame replaces the queue instead of
        // stacking a duplicate or earlier timestamp on it, then
        // re-check readiness before enqueueing.
        if Self.needsFlushBeforeEnqueue(
            presentationSeconds: presentationTime.seconds,
            lastEnqueuedSeconds: lastEnqueuedTime?.seconds) {
            flushRenderer()
        }
        guard rendererReadyForEnqueue else { return }
        if #available(iOS 17.0, *) {
            displayLayer.sampleBufferRenderer.enqueue(sampleBuffer)
        } else {
            displayLayer.enqueue(sampleBuffer)
        }
        lastPresentation = presentation
        lastEnqueuedTime = presentationTime
    }

    private func makePresentation() -> FloatingLyricsPresentation {
        guard let track = player.currentTrack else {
            return FloatingLyricsPresentation(
                songID: nil, title: "HAo Music", artist: "",
                currentLine: nil, nextLine: nil, isPlaying: false,
                opacity: SettingsManager.shared.floatingLyricsOpacity)
        }
        let lines = player.lyrics?.lines ?? []
        let activeIndex = player.lyricsCursor.activeIndex
        let currentLine = activeIndex.flatMap { lines.indices.contains($0) ? lines[$0].displayText : nil }
        let nextLine = activeIndex.flatMap { index in
            let next = index + 1
            return lines.indices.contains(next) ? lines[next].displayText : nil
        }
        return FloatingLyricsPresentation(
            songID: track.id, title: track.name, artist: track.artistNames,
            currentLine: currentLine, nextLine: nextLine, isPlaying: player.isPlaying,
            opacity: SettingsManager.shared.floatingLyricsOpacity)
    }

    private func refreshArtworkIfNeeded() {
        guard let track = player.currentTrack else { return }
        guard artworkSongID != track.id else { return }
        artworkSongID = track.id
        artworkImage = nil
        // `Track` has no `picUrl` of its own — the cover lives on
        // `track.album.picUrl` (the `picUrl` at Track.swift:22 belongs
        // to `AlbumRef`, not `Track`).
        guard let urlString = track.album.picUrl, let url = URL(string: urlString) else { return }
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  !Task.isCancelled,
                  self.artworkSongID == track.id,
                  // The frame draws the cover at 272pt; bound the
                  // decode instead of holding the signed original.
                  let image = ImageCache.decodeCapped(data, maxPixelSize: 768) else { return }
            self.artworkImage = image.cgImage
            self.refreshFrame(force: true)
        }
    }
}

// MARK: - AVPictureInPictureControllerDelegate

extension FloatingLyricsController: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController) {
        synchronizePlaybackState(force: true)
        refreshFrame(force: true)
    }

    func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController) {
        startTask = nil
        isActive = true
        isPossible = true
        // Keep the Settings switch truthful: it mirrors the real PiP state,
        // so a start/stop from the NowPlaying menu or the system UI is
        // reflected there too (and vice versa).
        SettingsManager.shared.floatingLyrics = true
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error) {
        startTask = nil
        isActive = false
        errorMessage = error.localizedDescription
        SettingsManager.shared.floatingLyrics = false
    }

    func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController) {
        startTask = nil
        isActive = false
        // The next start primes a fresh frame; nothing queued for
        // the stopped window may sit under it.
        flushRenderer()
        isPossible = pictureInPictureController.isPictureInPicturePossible
        SettingsManager.shared.floatingLyrics = false
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        // The source lives at the app root, which is always on screen —
        // there is nothing to restore.
        completionHandler(true)
    }
}

// MARK: - AVPictureInPictureSampleBufferPlaybackDelegate

extension FloatingLyricsController: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        setPlaying playing: Bool) {
        if player.isPlaying != playing { player.togglePlayPause() }
        synchronizePlaybackState(force: true)
        refreshFrame(force: true)
    }

    func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        let duration = max(player.duration, 1) + 1
        return CMTimeRange(start: .zero,
                           duration: CMTime(seconds: duration, preferredTimescale: 600))
    }

    func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController) -> Bool {
        !player.isPlaying
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        refreshFrame(force: true)
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void) {
        player.seek(to: player.progress + skipInterval.seconds)
        synchronizePlaybackState(force: true)
        refreshFrame(force: true)
        completionHandler()
    }

    func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(
        _ pictureInPictureController: AVPictureInPictureController) -> Bool {
        false
    }
}

// MARK: - PiP source view (hosts the display layer at the app root)

/// The 96×32 black view the display layer lives in. Mount it once at
/// the app root (`.background(alignment: .topLeading)`) — behind the
/// content, hit-testing off — so the window survives navigation.
struct FloatingLyricsPictureInPictureSource: UIViewRepresentable {
    static let sourceSize = CGSize(width: 96, height: 32)

    let controller: FloatingLyricsController

    func makeUIView(context: Context) -> SourceView {
        let view = SourceView()
        view.controller = controller
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        view.layer.masksToBounds = true
        controller.attachDisplayLayer(to: view.layer, bounds: view.bounds)
        return view
    }

    func updateUIView(_ view: SourceView, context: Context) {
        view.controller = controller
        controller.updateDisplayLayerFrame(view.bounds)
    }

    static func dismantleUIView(_ view: SourceView, coordinator: ()) {
        MainActor.assumeIsolated {
            view.controller?.detachDisplayLayer(from: view.layer)
            view.controller = nil
        }
    }

    final class SourceView: UIView {
        weak var controller: FloatingLyricsController?

        override func layoutSubviews() {
            super.layoutSubviews()
            controller?.updateDisplayLayerFrame(bounds)
        }
    }
}
#endif
