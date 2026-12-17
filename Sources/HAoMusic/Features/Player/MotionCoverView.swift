import SwiftUI
#if os(iOS)
import AVFoundation
import UIKit

/// Motion artwork over the still cover in every player mode. The view
/// gates itself: setting off, Reduce Motion or no
/// match all leave the still cover untouched underneath. It never
/// takes touches, so cover taps and swipes keep working, and it holds
/// no playback state, so track changes and lyrics are unaffected.
struct MotionCoverOverlay: View {
    let track: Track?
    let isPlaying: Bool
    /// 静态封面：没有匹配动态封面时做本地缓推，保证开关
    /// 打开就有可见动效，不假装是平台动态封面。
    var coverImage: UIImage? = nil

    @AppStorage(SettingsManager.Keys.motionCoverEnabled)
    private var motionCoverEnabled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var videoURL: URL?
    @State private var videoTrackID: Int?

    private var isEligible: Bool {
        // Every player mode and orientation gets the same motion
        // cover; the overlay only gates on the switch, Reduce
        // Motion and having a track.
        motionCoverEnabled
            && !reduceMotion
            && track != nil
    }

    var body: some View {
        Group {
            if isEligible, let videoURL, videoTrackID == track?.id {
                MotionCoverVideoView(url: videoURL, isPlaying: isPlaying)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            } else if isEligible, let coverImage {
                KenBurnsCoverView(image: coverImage, isPlaying: isPlaying)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: videoURL)
        .task(id: lookupKey) { await lookup() }
    }

    /// Re-runs the lookup when the song or the switch changes; rotating
    /// to landscape only hides the layer, the found video stays ready.
    private var lookupKey: String {
        "\(motionCoverEnabled)|\(track?.id ?? 0)"
    }

    private func lookup() async {
        guard motionCoverEnabled, let track else {
            videoURL = nil
            videoTrackID = nil
            return
        }
        if let cached = MotionCoverStore.shared.cached(for: track) {
            videoURL = cached
            videoTrackID = track.id
            return
        }
        // The still cover shows while this runs; a skip cancels the wait
        // here, not the store's shared lookup.
        let found = await MotionCoverStore.shared.video(for: track)
        guard !Task.isCancelled else { return }
        videoURL = found
        videoTrackID = found == nil ? nil : track.id
    }
}

/// A silent looping video that stays out of the app's own playback:
/// muted, no audio session of its own, paused with the song.
private struct MotionCoverVideoView: UIViewRepresentable {
    let url: URL
    let isPlaying: Bool

    func makeUIView(context: Context) -> MotionCoverPlayerView {
        let view = MotionCoverPlayerView()
        view.configure(url: url, isPlaying: isPlaying)
        return view
    }

    func updateUIView(_ view: MotionCoverPlayerView, context: Context) {
        view.configure(url: url, isPlaying: isPlaying)
    }

    static func dismantleUIView(_ view: MotionCoverPlayerView, coordinator: ()) {
        view.stop()
    }
}

private final class MotionCoverPlayerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }

    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var currentURL: URL?

    // Never take touches: cover taps (lyrics) and swipes belong
    // to the artwork card underneath.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }

    func configure(url: URL, isPlaying: Bool) {
        if currentURL != url {
            stop()
            currentURL = url
            let queue = AVQueuePlayer()
            queue.isMuted = true
            queue.preventsDisplaySleepDuringVideoPlayback = false
            looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
            player = queue
            let layer = layer as? AVPlayerLayer
            layer?.player = queue
            layer?.videoGravity = .resizeAspectFill
        }
        if isPlaying {
            player?.play()
        } else {
            player?.pause()
        }
    }

    func stop() {
        looper?.disableLooping()
        looper = nil
        player?.pause()
        player = nil
        (layer as? AVPlayerLayer)?.player = nil
        currentURL = nil
    }
}

/// 本地缓推封面：12 秒缓慢放大再回落，暂停时停住。
private struct KenBurnsCoverView: View {
    let image: UIImage
    let isPlaying: Bool
    @State private var zoomed = false

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .scaleEffect(zoomed ? 1.14 : 1.02)
            .offset(x: zoomed ? -8 : 8, y: zoomed ? 6 : -6)
            .clipped()
            .onAppear { update() }
            .onChange(of: isPlaying) { _ in update() }
    }

    private func update() {
        if isPlaying {
            withAnimation(.easeInOut(duration: 12).repeatForever(autoreverses: true)) {
                zoomed = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.4)) { zoomed = false }
        }
    }
}
#endif
