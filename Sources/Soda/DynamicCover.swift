import AVFoundation
import Foundation
import MediaPlayer
import UIKit

/// Lock-screen dynamic cover (iOS 26): a slow-push loop video
/// generated locally from the still cover, cached on disk.
/// Static artwork always stays as the fallback.
@available(iOS 26.0, *)
final class DynamicCover {
    static let shared = DynamicCover()
    private let queue = DispatchQueue(label: "soda.dynamic-cover", qos: .utility)
    private var inFlight: [String: [(URL?) -> Void]] = [:]
    private let lock = NSLock()
    private init() {}

    static var isSupported: Bool {
        let keys = MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
        return keys.contains(MPNowPlayingInfoProperty1x1AnimatedArtwork)
            || keys.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork)
    }

    /// Animated artwork entries for nowPlayingInfo (1:1 + 3:4).
    func entries(id: String, cover: UIImage) -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, suffix, w, h) in [
            (MPNowPlayingInfoProperty1x1AnimatedArtwork, "1x1", 720, 720),
            (MPNowPlayingInfoProperty3x4AnimatedArtwork, "3x4", 720, 960),
        ] where MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.contains(key) {
            let artworkID = "\(id)-hd-v2-\(suffix)"
            let preview = Self.cropped(cover, aspect: CGFloat(w) / CGFloat(h))
            out[key] = MPMediaItemAnimatedArtwork(
                artworkID: artworkID,
                previewImageRequestHandler: { _, completion in completion(preview) },
                videoAssetFileURLRequestHandler: { [weak self] _, completion in
                    self?.videoURL(artworkID: artworkID, cover: cover, width: w, height: h, completion: completion)
                })
        }
        return out
    }

    private static func cropped(_ image: UIImage, aspect: CGFloat) -> UIImage {
        guard let cg = image.cgImage, aspect > 0 else { return image }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let current = w / h
        guard abs(current - aspect) > 0.01 else { return image }
        let cw = current > aspect ? h * aspect : w
        let ch = current > aspect ? h : w / aspect
        let rect = CGRect(x: (w - cw) / 2, y: (h - ch) / 2, width: cw, height: ch)
        guard let cropped = cg.cropping(to: rect) else { return image }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
    }

    private static var cacheDir: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dynamic-cover", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Render both variants ahead of the system's request so its
    /// video handler answers with a finished file immediately.
    func prepare(id: String, cover: UIImage) {
        for (suffix, w, h) in [("1x1", 720, 720), ("3x4", 720, 960)] {
            videoURL(artworkID: "\(id)-hd-v2-\(suffix)", cover: cover, width: w, height: h) { _ in }
        }
    }

    private func videoURL(artworkID: String, cover: UIImage, width: Int, height: Int,
                          completion: @escaping (URL?) -> Void) {
        let url = Self.cacheDir.appendingPathComponent("\(artworkID).mp4")
        // A tiny leftover from an interrupted render would poison
        // the cache forever: only a plausibly complete file counts.
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
        if let size, size > 64 * 1024 { completion(url); return }
        if size != nil { try? FileManager.default.removeItem(at: url) }
        queue.async { [weak self] in
            guard let self else { completion(nil); return }
            self.lock.lock()
            if var waiters = self.inFlight[artworkID] {
                waiters.append(completion); self.inFlight[artworkID] = waiters; self.lock.unlock(); return
            }
            self.inFlight[artworkID] = [completion]; self.lock.unlock()
            let ok = Self.render(to: url, cover: cover, width: width, height: height)
            if ok { Self.prune() }
            self.lock.lock()
            let waiters = self.inFlight.removeValue(forKey: artworkID) ?? []
            self.lock.unlock()
            let delivered: URL? = ok ? url : nil
            DispatchQueue.main.async { waiters.forEach { $0(delivered) } }
        }
    }

    private static func render(to url: URL, cover: UIImage, width: Int, height: Int) -> Bool {
        guard cover.cgImage != nil else { return false }
        // A partial file from an earlier interrupted render makes
        // AVAssetWriter fail and the ready-wait below spin forever.
        try? FileManager.default.removeItem(at: url)
        // Draw from a right-sized copy, not the full-resolution
        // cover, 180 times over.
        let cover = downscaled(cover, maxSide: CGFloat(max(width, height)))
        let fps = 30, frames = fps * 6
        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width, AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 2_500_000,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                ],
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
            ])
            input.expectsMediaDataInRealTime = false
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: width,
                    kCVPixelBufferHeightKey as String: height,
                ])
            guard writer.canAdd(input) else { return false }
            writer.add(input)
            guard writer.startWriting() else { return false }
            writer.startSession(atSourceTime: .zero)
            for frame in 0..<frames {
                // Bounded wait: a failed writer never becomes ready,
                // and an unbounded spin in the background gets the
                // app killed mid-song.
                let deadline = Date().addingTimeInterval(10)
                while !input.isReadyForMoreMediaData {
                    if writer.status == .failed || writer.status == .cancelled || Date() > deadline {
                        writer.cancelWriting()
                        try? FileManager.default.removeItem(at: url)
                        return false
                    }
                    Thread.sleep(forTimeInterval: 0.002)
                }
                let progress = Double(frame) / Double(frames)
                let eased = 0.5 - 0.5 * cos(progress * 2 * .pi)
                let appended: Bool = autoreleasepool {
                    guard let buffer = pixelBuffer(pool: adaptor.pixelBufferPool,
                                                   width: width, height: height, cover: cover,
                                                   scale: CGFloat(1.0 + 0.08 * eased),
                                                   dy: CGFloat(-0.02 * eased) * CGFloat(height)) else {
                        return false
                    }
                    return adaptor.append(buffer, withPresentationTime:
                        CMTimeMultiply(CMTime(value: 1, timescale: CMTimeScale(fps)), multiplier: Int32(frame)))
                }
                if !appended {
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: url)
                    return false
                }
            }
            input.markAsFinished()
            let semaphore = DispatchSemaphore(value: 0)
            var ok = false
            writer.finishWriting { ok = writer.status == .completed; semaphore.signal() }
            semaphore.wait()
            if !ok { try? FileManager.default.removeItem(at: url) }
            return ok
        } catch {
            try? FileManager.default.removeItem(at: url)
            return false
        }
    }

    private static func downscaled(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let side = max(image.size.width, image.size.height)
        guard side > maxSide, side > 0 else { return image }
        let scale = maxSide / side
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private static func pixelBuffer(pool: CVPixelBufferPool?, width: Int, height: Int, cover: UIImage,
                                    scale: CGFloat, dy: CGFloat) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let pool {
            guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess,
                  let buffer else { return nil }
            return fill(buffer, width: width, height: height, cover: cover, scale: scale, dy: dy)
        }
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                  kCVPixelFormatType_32BGRA, attrs as CFDictionary,
                                  &buffer) == kCVReturnSuccess, let buffer else { return nil }
        return fill(buffer, width: width, height: height, cover: cover, scale: scale, dy: dy)
    }

    private static func fill(_ buffer: CVPixelBuffer, width: Int, height: Int, cover: UIImage,
                             scale: CGFloat, dy: CGFloat) -> CVPixelBuffer? {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let cg = cover.cgImage else { return nil }
        let context = CGContext(
            data: base, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let context else { return nil }
        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let coverAspect = CGFloat(cg.width) / CGFloat(cg.height)
        let frameAspect = CGFloat(width) / CGFloat(height)
        var dw: CGFloat, dh: CGFloat
        if coverAspect > frameAspect { dh = CGFloat(height); dw = dh * coverAspect }
        else { dw = CGFloat(width); dh = dw / coverAspect }
        dw *= scale; dh *= scale
        context.draw(cg, in: CGRect(x: (CGFloat(width) - dw) / 2,
                                    y: (CGFloat(height) - dh) / 2 + dy, width: dw, height: dh))
        return buffer
    }

    private static func prune() {
        let dir = cacheDir
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        let sized = files.compactMap { url -> (URL, Int, Date)? in
            guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = v.fileSize, let date = v.contentModificationDate else { return nil }
            return (url, size, date)
        }
        var total = sized.reduce(0) { $0 + $1.1 }
        for (url, size, _) in sized.sorted(by: { $0.2 < $1.2 }) where total > 100 * 1024 * 1024 {
            try? FileManager.default.removeItem(at: url); total -= size
        }
    }
}
