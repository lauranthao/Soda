import SwiftUI
#if os(iOS)
import Photos
#endif

/// The picture a shared lyric line becomes: the line as a quote over the
/// song's artwork colours, and the song it was sung in. (Batch leg A
/// item 11; modelled on CommentShareCard — same card shape, same render
/// scale, same share + save path — so the two share cards cannot drift
/// apart.)
struct LyricShareCard: View {
    static let width: CGFloat = 360

    let track: Track
    let line: LyricLine
    let artwork: PlatformImage?
    let colors: ArtworkColors

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "\u{201C}")
                .font(.system(size: 64, weight: .bold, design: .serif))
                .foregroundStyle(Theme.OnDark.faint)
                .frame(height: 40, alignment: .top)
                .accessibilityHidden(true)

            Text(line.displayText)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white)
                .lineSpacing(7)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)

            if let translation = line.displayTranslation, !translation.isEmpty {
                Text(translation)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.OnDark.tertiary)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }

            songPanel
                .padding(.top, 30)

            footer
                .padding(.top, 18)
        }
        .padding(.horizontal, 28)
        .padding(.top, 30)
        .padding(.bottom, 22)
        .frame(width: Self.width, alignment: .leading)
        // The text makes the height fractional; the picture's last pixel row then
        // sat outside the background and came out as a white line. A whole number of
        // points leaves no partly covered row at any render scale.
        .lyricWholePointHeight()
        .background(backdrop)
        .environment(\.colorScheme, .dark)
    }

    private var backdrop: some View {
        ZStack {
            LinearGradient(
                colors: [colors.primary, colors.secondary],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            if let artwork {
                // A wash of the cover itself, far too soft to compete with the text.
                Image(platformImage: artwork)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .blur(radius: 60)
                    .opacity(0.45)
            }
            LinearGradient(
                colors: [.black.opacity(0.12), .black.opacity(0.56)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .clipped()
    }

    private var songPanel: some View {
        HStack(spacing: Theme.Spacing.control) {
            Group {
                if let artwork {
                    Image(platformImage: artwork)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Rectangle().fill(.white.opacity(0.12))
                        Image(systemName: "music.note")
                            .font(.system(size: 20, weight: .light))
                            .foregroundStyle(Theme.OnDark.quaternary)
                    }
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous))
            .themeShadow(Theme.Shadow.card)

            VStack(alignment: .leading, spacing: 4) {
                Text(track.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                if !track.artistNames.isEmpty {
                    Text(track.artistNames)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.OnDark.tertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
        )
    }

    private var footer: some View {
        HStack {
            Text(Formatters.duration(line.time))
                .monospacedDigit()
            Spacer()
            Label {
                Text(verbatim: "HAo Music")
            } icon: {
                Image(systemName: "music.note")
            }
            .labelStyle(.titleAndIcon)
        }
        .font(Theme.Typography.badge)
        .foregroundStyle(Theme.OnDark.quaternary)
    }
}

/// Previews the lyric line as a picture, and shares or saves it.
/// Pre-rendered lyric share card pictures, warmed when the lyrics page
/// appears and synchronously on the share tap / line long-press. The
/// sheet's share/save buttons only show once the picture exists, so a
/// first tap that has to render it first leaves the user staring at a
/// card with no way to share it. Warming on page entry — and on the tap
/// itself, for the line then being sung — means the picture is already
/// in hand when the sheet opens. (No per-line warming: the options row
/// must not observe the lyric cursor, or it re-renders and jumps on
/// every line change — the build 18 bug, reintroduced by build 25's
/// per-line warm and removed again 2026-12-10.) Bounded to the newest
/// few lines so a long session cannot grow the cache without limit. The
/// dictionary is lock-guarded (the sheet reads it from its init);
/// `warm` renders a SwiftUI view and must be called on the main thread.
final class LyricShareCardCache {
    static let shared = LyricShareCardCache()

    private var images: [String: PlatformImage] = [:]
    private var order: [String] = []
    private let cacheLock = NSLock()
    private let capacity = 4

    private static func key(track: Track, line: LyricLine) -> String {
        "\(track.id)-\(line.id)-\(line.time)"
    }

    /// Render and cache the card picture for this track and line, unless
    /// it is already cached. One render per line; the guard keeps a
    /// line change from re-rendering a picture that is already here.
    func warm(track: Track, line: LyricLine, artwork: PlatformImage?) {
        let key = Self.key(track: track, line: line)
        cacheLock.lock()
        let alreadyCached = images[key] != nil
        cacheLock.unlock()
        guard !alreadyCached else { return }
        guard let image = LyricShareSheet.renderImage(track: track, line: line, artwork: artwork) else { return }
        cacheLock.lock()
        defer { cacheLock.unlock() }
        images[key] = image
        order.append(key)
        while order.count > capacity, let oldest = order.first {
            order.removeFirst()
            images.removeValue(forKey: oldest)
        }
    }

    func image(track: Track, line: LyricLine) -> PlatformImage? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return images[Self.key(track: track, line: line)]
    }
}

struct LyricShareSheet: View {
    let track: Track
    let line: LyricLine

    @Environment(\.dismiss) private var dismiss
    /// The cover shown by the live card. Starts from the cached cover
    /// (may be nil) and upgrades when the network cover lands.
    @State private var artwork: PlatformImage?
    /// The rendered picture, only for the share/save buttons. The card
    /// itself is a live view and never waits for this.
    @State private var image: PlatformImage?
    @State private var saveState = SaveState.idle
    /// Palette for the live card, sampled off the main thread in
    /// `render()`; body only reads it. Seeded from the palette
    /// cache when this cover was already sampled.
    @State private var colors: ArtworkColors

    init(track: Track, line: LyricLine, initialArtwork: PlatformImage? = nil) {
        self.track = track
        self.line = line
        _artwork = State(initialValue: initialArtwork)
        // The picture may already be warmed from when the lyrics page
        // appeared, so the share/save buttons are there the moment the
        // sheet opens instead of waiting for the background render.
        _image = State(initialValue: LyricShareCardCache.shared.image(track: track, line: line))
        _colors = State(initialValue: ArtworkPalette.cachedColors(
            forKey: track.album.picUrl ?? "") ?? .fallback)
    }

    /// The artwork already on disk for this track, if any — no network.
    static func cachedArtwork(for track: Track) -> PlatformImage? {
        track.album.picUrl?.resizedImageURL(300).flatMap { ImageCache.shared.cachedImage(for: $0) }
    }

    /// Renders the card to an image. Pure CPU work on the calling thread;
    /// the share button calls it before opening the sheet, so the sheet
    /// opens with the card already in hand instead of a blank first tap.
    static func renderImage(track: Track, line: LyricLine, artwork: PlatformImage?) -> PlatformImage? {
        let colors = artwork.map {
            ArtworkPalette.extract(from: $0, cacheKey: track.album.picUrl ?? "")
        } ?? .fallback
        let card = LyricShareCard(track: track, line: line, artwork: artwork, colors: colors)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        renderer.proposedSize = ProposedViewSize(width: LyricShareCard.width, height: nil)
        #if os(iOS)
        return renderer.uiImage
        #else
        return renderer.nsImage
        #endif
    }

    private enum SaveState: Equatable {
        case idle, saving, saved
        case failed(String)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            // The card is a live view, not a rendered picture: it draws
            // the moment the sheet opens, with fallback colours and the
            // placeholder cover when the artwork is not here yet, and
            // re-draws itself when the network cover lands. Rendering
            // the picture first (ImageRenderer) left the first tap
            // blank whenever that render came back empty.
            ScrollView {
                LyricShareCard(track: track, line: line, artwork: artwork, colors: colors)
                    .frame(maxWidth: LyricShareCard.width)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .themeShadow(Theme.Shadow.card)
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(Text("歌词卡片：\(line.displayText)"))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            actions
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 460, minHeight: 620, idealHeight: 720)
        #else
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        #endif
        // The player forces dark mode, but the sheet background can be a
        // light wallpaper: white header text on a light background is
        // invisible, and the first tap showed a blank white sheet. The
        // share sheet is always a dark surface, so its text is readable
        // no matter what wallpaper is set.
        .background(Color.black)
        .environment(\.colorScheme, .dark)
        // Sheets had no wallpaper at all (2026-12-06 sheet-wallpaper
        // leg). The rendered card has its own background; the layer
        // shows around it.
        .sheetWallpaperBackground()
        .tint(Theme.accentText)
        .accessibilityIdentifier("lyricShareSheet")
        .task { await render() }
    }

    private var header: some View {
        HStack {
            Text("分享歌词")
                .font(.headline)
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Theme.Surface.controlFill, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.pressable)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("关闭")
        }
        .padding(16)
    }

    @ViewBuilder
    private var actions: some View {
        if let image {
            let shared = Image(platformImage: image)
            VStack(spacing: Theme.Spacing.small) {
                HStack(spacing: Theme.Spacing.control) {
                    ShareLink(
                        item: shared,
                        preview: SharePreview(Text("\(track.name) 的歌词"), image: shared)
                    ) {
                        Label("分享", systemImage: "square.and.arrow.up")
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    saveButton(image)
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                }
                if case .failed(let message) = saveState {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
    }

    @ViewBuilder
    private func saveButton(_ image: PlatformImage) -> some View {
        #if os(iOS)
        Button {
            Task { await save(image) }
        } label: {
            Group {
                switch saveState {
                case .saved:
                    Label("已保存", systemImage: "checkmark")
                case .saving:
                    ProgressView().controlSize(.small)
                default:
                    Label("保存", systemImage: "square.and.arrow.down")
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
        }
        .disabled(saveState == .saving || saveState == .saved)
        #else
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([image])
            saveState = .saved
        } label: {
            Label(saveState == .saved ? "已拷贝" : "拷贝图片",
                  systemImage: saveState == .saved ? "checkmark" : "doc.on.doc")
                .frame(maxWidth: .infinity)
        }
        #endif
    }

    #if os(iOS)
    private func save(_ image: PlatformImage) async {
        saveState = .saving
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
            saveState = .saved
        } catch {
            let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            saveState = .failed(status == .denied || status == .restricted
                ? String(localized: "没有相册权限，请在系统设置中允许 HAo Music 添加照片")
                : error.localizedDescription)
        }
    }
    #endif

    /// The picture for the share/save buttons renders in the background;
    /// the live card above never waits for it. The artwork also feeds
    /// the live card: the cached cover first, then the network cover
    /// when it lands, so the card upgrades from its fallback colours.
    private func render() async {
        let artworkURL = track.album.picUrl?.resizedImageURL(300)
        let cached = artworkURL.flatMap { ImageCache.shared.cachedImage(for: $0) }
        if let cached {
            artwork = cached
            colors = await ArtworkPalette.extractAsync(
                from: cached, cacheKey: track.album.picUrl ?? "")
        }
        renderCard(artwork: cached ?? artwork)
        guard let artworkURL, cached == nil else { return }
        let artwork = await ImageCache.shared.image(for: artworkURL)
        guard !Task.isCancelled else { return }
        self.artwork = artwork
        if let artwork {
            colors = await ArtworkPalette.extractAsync(
                from: artwork, cacheKey: track.album.picUrl ?? "")
            guard !Task.isCancelled else { return }
        }
        renderCard(artwork: artwork)
    }

    private func renderCard(artwork: PlatformImage?) {
        image = Self.renderImage(track: track, line: line, artwork: artwork)
    }
}

/// Rounds its content's height up to a whole number of points, top-aligned.
/// (Same shape as CommentShareCard's whole-point layout; kept separate
/// because that one is file-private.)
private struct LyricWholePointHeight: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let size = content.sizeThatFits(proposal)
        return CGSize(width: size.width, height: size.height.rounded(.up))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

private extension View {
    func lyricWholePointHeight() -> some View {
        LyricWholePointHeight { self }
    }
}
