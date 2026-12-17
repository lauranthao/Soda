#if os(iOS)
import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import SwiftUI
import UIKit

/// The floating-lyrics frame (floating lyrics over other apps).
///
/// What the picture-in-picture window shows: the song title, the
/// current lyric line big, and the next line dimmed, on black, with
/// the cover at the left. Rendered with SwiftUI's `ImageRenderer`
/// and handed to the controller as a
/// `CMSampleBuffer` at 30fps.
struct FloatingLyricsPresentation: Equatable {
    var songID: Int?
    var title: String
    var artist: String
    var currentLine: String?
    var nextLine: String?
    var isPlaying: Bool
    /// Frame-content opacity from Settings (0.3...1.0). Part of
    /// the presentation so a slider move changes the value the
    /// monitor compares, and the next frame re-renders dimmer or
    /// brighter without waiting for a lyric change.
    var opacity: Double = 1
}

/// Renders one floating-lyrics frame into a sample buffer.
@MainActor
final class FloatingLyricsFrameRenderer {
    static let renderSize = CGSize(width: 960, height: 320)
    static let frameDuration = CMTime(value: 1, timescale: 30)
    static let presentationLeadTime = CMTime(value: 2, timescale: 30)

    func makeSampleBuffer(
        presentation: FloatingLyricsPresentation,
        artworkImage: CGImage?,
        presentationTime: CMTime
    ) -> CMSampleBuffer? {
        let content = FloatingLyricsFrameView(
            presentation: presentation,
            artworkImage: artworkImage
        )
        .frame(width: Self.renderSize.width, height: Self.renderSize.height)
        let imageRenderer = ImageRenderer(content: content)
        imageRenderer.scale = 1
        imageRenderer.proposedSize = ProposedViewSize(Self.renderSize)
        guard let image = imageRenderer.cgImage,
              let pixelBuffer = Self.makePixelBuffer(from: image),
              let formatDescription = Self.makeFormatDescription(for: pixelBuffer) else {
            return nil
        }
        var timing = CMSampleTimingInfo(
            duration: Self.frameDuration,
            presentationTimeStamp: presentationTime,
            decodeTimeStamp: .invalid)
        var sampleBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: formatDescription,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer)
        guard status == noErr, let sampleBuffer else { return nil }
        return sampleBuffer
    }

    private static func makePixelBuffer(from image: CGImage) -> CVPixelBuffer? {
        let width = Int(Self.renderSize.width)
        let height = Int(Self.renderSize.height)
        let attributes: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:],
        ]
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_32BGRA, attributes as CFDictionary, &pixelBuffer)
        guard status == kCVReturnSuccess, let pixelBuffer else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
        guard let context = CGContext(
            data: baseAddress, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            space: colorSpace, bitmapInfo: bitmapInfo.rawValue) else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixelBuffer
    }

    private static func makeFormatDescription(for pixelBuffer: CVPixelBuffer) -> CMVideoFormatDescription? {
        var formatDescription: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDescription)
        return status == noErr ? formatDescription : nil
    }
}

/// The frame content. Pure black, white type — the PiP window is a
/// lyrics overlay, not a themed card, so no Theme tokens here.
private struct FloatingLyricsFrameView: View {
    var presentation: FloatingLyricsPresentation
    var artworkImage: CGImage?

    /// Lyrics font size multiplier; read live so a slider move takes
    /// effect on the next rendered frame.
    private var fontScale: Double { SettingsManager.shared.lyricsFontScale }

    var body: some View {
        HStack(spacing: 24) {
            if let artworkImage {
                Image(artworkImage, scale: 1, label: Text(presentation.title))
                    .resizable()
                    .scaledToFill()
                    .frame(width: 272, height: 272)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                Text(presentation.title)
                    .font(.system(size: 30 * fontScale, weight: .semibold))
                    .foregroundStyle(Theme.OnDark.secondary)
                    .lineLimit(1)
                Text(presentation.artist)
                    .font(.system(size: 24 * fontScale))
                    .foregroundStyle(Theme.OnDark.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(presentation.currentLine ?? "♪")
                    .font(.system(size: 52 * fontScale, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                if let nextLine = presentation.nextLine {
                    Text(nextLine)
                        .font(.system(size: 30 * fontScale))
                        .foregroundStyle(Theme.OnDark.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        // The PiP window is an opaque video surface: transparency
        // here dims the frame content against its black ground,
        // which is the form the window actually shows.
        .opacity(presentation.opacity)
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }
}
#endif
