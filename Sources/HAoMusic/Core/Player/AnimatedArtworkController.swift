#if os(iOS)
import AVFoundation
import Foundation
import MediaPlayer
import UIKit

/// 美化 7 — 锁屏全屏封面（iOS 26+，`MPMediaItemAnimatedArtwork`）。
///
/// 匹配到真动态封面时注入视频文件本身（方形裁成 3:4 后缓存）；
/// 没有匹配时用静态封面在本地生成一段 6 秒缓推循环视频兜底。
/// 静态 `MPMediaItemPropertyArtwork` 始终保留。
///
/// API 依据（2026-12-06 核实，见汇报）：
/// - 构造器 `init(artworkID:previewImageRequestHandler:videoAssetFileURLRequestHandler:)`
///   （build #28 实锤：首参 label 是 `artworkID:`，不是 `identifier:`；
///   两个 handler 均为 `(CGSize, @escaping (T?) -> Void) -> Void`，
///   preview 回 `UIImage?`，video 回本地文件 `URL?`）。
/// - nowPlayingInfo 键：`MPNowPlayingInfoProperty1x1AnimatedArtwork`（1:1）、
///   `MPNowPlayingInfoProperty3x4AnimatedArtwork`（3:4）；
///   能力门 `MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys`。
/// - 视频必须是本地文件 URL；identifier 按专辑稳定（同专辑不重复生成）。
/// - 以上三点中 `supportedAnimatedArtworkKeys` 的 Swift 形态以
///   Xcode 26 SDK 为准，Codemagic 构建是最终裁决；构造器首参 label
///   已由 build #28 定为 `artworkID:`。
///
/// 缓存：`caches/animated-artwork/<artworkID>-1x1.mp4` / `-3x4.mp4`；
/// 单个文件约 2MB，目录总量上限 100MB、单个上限 50MB，超了按最旧先删。
/// 生成失败时 video handler 回 `nil`，系统自动用静态封面兜底。
@available(iOS 26.0, *)
final class AnimatedArtworkController {
    static let shared = AnimatedArtworkController()

    private static let maxTotalBytes = 100 * 1024 * 1024
    private static let maxSingleBytes = 50 * 1024 * 1024
    private static let duration: TimeInterval = 6
    private static let frameRate = 30

    private let ioQueue = DispatchQueue(label: "com.haostudio.music.animated-artwork", qos: .utility)
    /// 正在生成的视频：同专辑同比例只生成一次，等待者共享结果。
    private var inFlight: [String: [(URL?) -> Void]] = [:]
    private let inFlightLock = NSLock()

    private init() {}

    // MARK: - Public

    /// One animated-artwork variant. The system wants a separate
    /// instance per variant, an artworkID unique to that variant,
    /// and preview/video assets whose aspect matches the key —
    /// a square preview under the 3:4 key may be rejected, which
    /// is why each variant gets its own cropped preview here.
    enum Variant {
        case square
        case tall

        var suffix: String { self == .square ? "1x1" : "3x4" }
        var aspect: CGFloat { self == .square ? 1 : 0.75 }
        var spec: VideoSpec { self == .square ? .square : .tall }
        var infoKey: String {
            self == .square
                ? MPNowPlayingInfoProperty1x1AnimatedArtwork
                : MPNowPlayingInfoProperty3x4AnimatedArtwork
        }
    }

    /// Local slow-push artwork from the still cover (the fallback
    /// when no real motion cover matched). Nil when the system
    /// does not support this variant.
    func localArtwork(for track: Track, cover: UIImage,
                      variant: Variant) -> MPMediaItemAnimatedArtwork? {
        guard #available(iOS 26.0, *),
              MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
                .contains(variant.infoKey) else { return nil }
        let artworkID = "\(Self.artworkID(for: track))-\(variant.suffix)"
        let preview = Self.cropped(cover, aspect: variant.aspect)
        return MPMediaItemAnimatedArtwork(
            artworkID: artworkID,
            previewImageRequestHandler: { _, completion in completion(preview) },
            videoAssetFileURLRequestHandler: { [weak self] _, completion in
                self?.videoURL(for: artworkID, cover: cover,
                               spec: variant.spec, completion: completion)
            }
        )
    }

    /// Real motion-cover artwork: the matched video file itself,
    /// already prepared to the variant aspect. The preview is the
    /// video first frame when extraction succeeded, else the
    /// cropped still cover.
    func motionArtwork(for track: Track, preview: UIImage,
                       videoURL: URL,
                       variant: Variant) -> MPMediaItemAnimatedArtwork? {
        guard #available(iOS 26.0, *),
              MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
                .contains(variant.infoKey),
              FileManager.default.fileExists(atPath: videoURL.path)
        else { return nil }
        let artworkID = "\(Self.artworkID(for: track))-motion-\(variant.suffix)"
        return MPMediaItemAnimatedArtwork(
            artworkID: artworkID,
            previewImageRequestHandler: { _, completion in completion(preview) },
            videoAssetFileURLRequestHandler: { _, completion in
                completion(FileManager.default
                    .fileExists(atPath: videoURL.path) ? videoURL : nil)
            }
        )
    }

    /// Prepares a matched motion video for injection: a tall 3:4
    /// file is used as-is, anything else is center-cropped to
    /// 3:4 and cached. A square file whose crop fails falls back
    /// to the 1:1 variant; other failures return nil and the
    /// local slow-push stays.
    func prepareMotionVideo(_ url: URL) async -> (variant: Variant, url: URL)? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform)
        else { return nil }
        let size = natural.applying(transform)
        let width = abs(size.width)
        let height = abs(size.height)
        guard width > 0, height > 0 else { return nil }
        if MotionCoverAspect.route(width: width, height: height) == .tall {
            return (.tall, url)
        }
        let cropped = Self.cacheDirectory.appendingPathComponent(
            url.deletingPathExtension().lastPathComponent + "-3x4crop.mp4")
        if FileManager.default.fileExists(atPath: cropped.path) {
            return (.tall, cropped)
        }
        guard let duration = try? await asset.load(.duration),
              duration > .zero else {
            return MotionCoverAspect.isSquare(width: width, height: height)
                ? (.square, url) : nil
        }
        if await Self.exportCropped(asset: asset, track: track,
                                    duration: duration,
                                    transform: transform,
                                    sourceSize: CGSize(width: width, height: height),
                                    to: cropped) {
            Self.pruneCache()
            return (.tall, cropped)
        }
        if MotionCoverAspect.isSquare(width: width, height: height) {
            return (.square, url)
        }
        return nil
    }

    /// First frame of a motion video, for the preview the system
    /// shows while the video loads. Nil when extraction fails.
    func previewImage(forVideo url: URL) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 960)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5,
                                                        preferredTimescale: 600)
        return await withCheckedContinuation { continuation in
            generator.generateCGImagesAsynchronously(
                forTimes: [NSValue(time: .zero)]) { _, image, _, _, _ in
                continuation.resume(returning: image.map(UIImage.init(cgImage:)))
            }
        }
    }

    /// Center-crops an image to an aspect ratio (width / height).
    static func cropped(_ image: UIImage, aspect: CGFloat) -> UIImage {
        guard let cg = image.cgImage, aspect > 0 else { return image }
        let width = CGFloat(cg.width)
        let height = CGFloat(cg.height)
        let current = width / height
        guard abs(current - aspect) > 0.01 else { return image }
        let cropWidth = current > aspect ? height * aspect : width
        let cropHeight = current > aspect ? height : width / aspect
        let rect = CGRect(x: (width - cropWidth) / 2,
                          y: (height - cropHeight) / 2,
                          width: cropWidth, height: cropHeight)
        guard let cropped = cg.cropping(to: rect) else { return image }
        return UIImage(cgImage: cropped, scale: image.scale,
                       orientation: image.imageOrientation)
    }

    /// Center-crop export to 720x960 H.264. Runs off the main
    /// actor; the export session completion resumes exactly once.
    private static func exportCropped(asset: AVAsset, track: AVAssetTrack,
                                      duration: CMTime,
                                      transform: CGAffineTransform,
                                      sourceSize: CGSize,
                                      to destination: URL) async -> Bool {
        let renderSize = CGSize(width: 720, height: 960)
        let scale = max(renderSize.width / sourceSize.width,
                        renderSize.height / sourceSize.height)
        let translate = CGAffineTransform(
            translationX: (renderSize.width - sourceSize.width * scale) / 2,
            y: (renderSize.height - sourceSize.height * scale) / 2)
        let layerTransform = transform
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(translate)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(layerTransform, at: .zero)
        instruction.layerInstructions = [layer]
        let composition = AVMutableVideoComposition()
        composition.instructions = [instruction]
        composition.renderSize = renderSize
        composition.frameDuration = CMTime(value: 1, timescale: 30)
        guard let session = AVAssetExportSession(
            asset: asset, presetName: AVAssetExportPresetHighestQuality)
        else { return false }
        session.videoComposition = composition
        session.outputURL = destination
        session.outputFileType = .mp4
        try? FileManager.default.removeItem(at: destination)
        return await withCheckedContinuation { continuation in
            session.exportAsynchronously {
                let ok = session.status == .completed
                    && FileManager.default.fileExists(atPath: destination.path)
                if ok == false {
                    try? FileManager.default.removeItem(at: destination)
                }
                continuation.resume(returning: ok)
            }
        }
    }

    /// 当前曲目是否应挂 animated artwork（NowPlayingManager 调用前判断，
    /// 避免在不支持的系统上无谓构造）。
    static var isSupported: Bool {
        guard #available(iOS 26.0, *) else { return false }
        let supported = MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
        return supported.contains(MPNowPlayingInfoProperty1x1AnimatedArtwork)
            || supported.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork)
    }

    static func artworkID(for track: Track) -> String {
        track.album.id > 0 ? "album-\(track.album.id)" : "song-\(track.id)"
    }

    // MARK: - Video cache

    private static var cacheDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let dir = caches.appendingPathComponent("animated-artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func videoURL(for artworkID: String, cover: UIImage,
                          spec: VideoSpec,
                          completion: @escaping (URL?) -> Void) {
        let fileName = "\(artworkID).mp4"
        let url = Self.cacheDirectory.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: url.path) {
            completion(url)
            return
        }
        ioQueue.async { [weak self] in
            guard let self else { completion(nil); return }
            self.generateIfNeeded(url: url, cover: cover, spec: spec, completion: completion)
        }
    }

    private func generateIfNeeded(url: URL, cover: UIImage, spec: VideoSpec,
                                  completion: @escaping (URL?) -> Void) {
        let key = url.lastPathComponent
        inFlightLock.lock()
        if var waiters = inFlight[key] {
            waiters.append(completion)
            inFlight[key] = waiters
            inFlightLock.unlock()
            return
        }
        inFlight[key] = [completion]
        inFlightLock.unlock()

        let result = Self.renderKenBurnsVideo(to: url, cover: cover, spec: spec)
        if result { Self.pruneCache() }
        inFlightLock.lock()
        let waiters = inFlight.removeValue(forKey: key) ?? []
        inFlightLock.unlock()
        let delivered: URL? = result ? url : nil
        DispatchQueue.main.async { waiters.forEach { $0(delivered) } }
    }

    // MARK: - Render

    struct VideoSpec {
        let width: Int
        let height: Int
        let suffix: String
        static let square = VideoSpec(width: 720, height: 720, suffix: "1x1")
        static let tall = VideoSpec(width: 720, height: 960, suffix: "3x4")
    }

    /// 逐帧把封面画进像素缓冲：scale 1.00 → 1.08 正弦缓入缓出 + 轻微上移，
    /// 首帧即原图（与 preview 图一致），循环 6 秒。
    private static func renderKenBurnsVideo(to url: URL, cover: UIImage, spec: VideoSpec) -> Bool {
        // The cover must have a CGImage: `pixelBuffer` below draws
        // `cover.cgImage!`, so an imageless cover bails here, not there.
        guard cover.cgImage != nil else { return false }
        let totalFrames = frameRate * Int(duration)
        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: spec.width,
                AVVideoHeightKey: spec.height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 2_500_000,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                ],
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = false
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: spec.width,
                    kCVPixelBufferHeightKey as String: spec.height,
                ])
            guard writer.canAdd(input) else { return false }
            writer.add(input)
            guard writer.startWriting() else { return false }
            writer.startSession(atSourceTime: .zero)

            let frameDuration = CMTime(value: 1, timescale: CMTimeScale(frameRate))
            var frameIndex = 0
            while frameIndex < totalFrames {
                if !input.isReadyForMoreMediaData {
                    Thread.sleep(forTimeInterval: 0.002)
                    continue
                }
                let progress = Double(frameIndex) / Double(totalFrames)
                // 正弦缓入缓出：0 → 1 → 0 的平滑往返，首尾帧一致可无缝循环。
                let eased = 0.5 - 0.5 * cos(progress * 2 * .pi)
                let scale = 1.0 + 0.08 * eased
                let dy = -0.02 * eased * CGFloat(spec.height)
                guard let buffer = Self.pixelBuffer(
                    width: spec.width, height: spec.height,
                    cover: cover, scale: CGFloat(scale), dy: dy) else {
                    writer.cancelWriting()
                    return false
                }
                let time = CMTimeMultiply(frameDuration, multiplier: Int32(frameIndex))
                adaptor.append(buffer, withPresentationTime: time)
                frameIndex += 1
            }
            input.markAsFinished()
            let semaphore = DispatchSemaphore(value: 0)
            var succeeded = false
            writer.finishWriting {
                succeeded = writer.status == .completed
                semaphore.signal()
            }
            semaphore.wait()
            if !succeeded {
                try? FileManager.default.removeItem(at: url)
                return false
            }
            if let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int),
               size > maxSingleBytes {
                try? FileManager.default.removeItem(at: url)
                return false
            }
            return true
        } catch {
            try? FileManager.default.removeItem(at: url)
            return false
        }
    }

    private static func pixelBuffer(width: Int, height: Int, cover: UIImage,
                                    scale: CGFloat, dy: CGFloat) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                  kCVPixelFormatType_32BGRA, attrs as CFDictionary,
                                  &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        guard let context = CGContext(
            data: base, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        // 黑底先填满（封面非满幅时不露白边），再按 cover-fit 居中缩放绘制。
        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let coverAspect = CGFloat(cover.cgImage!.width) / CGFloat(cover.cgImage!.height)
        let frameAspect = CGFloat(width) / CGFloat(height)
        var drawWidth: CGFloat
        var drawHeight: CGFloat
        if coverAspect > frameAspect {
            drawHeight = CGFloat(height)
            drawWidth = drawHeight * coverAspect
        } else {
            drawWidth = CGFloat(width)
            drawHeight = drawWidth / coverAspect
        }
        drawWidth *= scale
        drawHeight *= scale
        let rect = CGRect(
            x: (CGFloat(width) - drawWidth) / 2,
            y: (CGFloat(height) - drawHeight) / 2 + dy,
            width: drawWidth, height: drawHeight)
        context.draw(cover.cgImage!, in: rect)
        return buffer
    }

    // MARK: - Prune

    private static func pruneCache() {
        let dir = cacheDirectory
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]),
              !files.isEmpty else { return }
        let sized = files.compactMap { url -> (URL, Int, Date)? in
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize, let date = values.contentModificationDate else { return nil }
            return (url, size, date)
        }
        var total = sized.reduce(0) { $0 + $1.1 }
        guard total > maxTotalBytes else { return }
        for (url, size, _) in sized.sorted(by: { $0.2 < $1.2 }) {
            try? FileManager.default.removeItem(at: url)
            total -= size
            if total <= maxTotalBytes { break }
        }
    }
}
#endif
