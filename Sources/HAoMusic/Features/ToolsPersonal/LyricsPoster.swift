import SwiftUI
#if os(iOS)
import Photos
#endif

/// 歌词海报：把正在唱的歌词做成 3:4 海报图分享或存相册。
/// 三种样式与播放器皮肤同名：声光（封面光晕）、黑胶（唱片）、
/// 信笺（纸面）。可取当前一句或前后共三句 / 五句，
/// 当前句放大加粗，前后句退后。渲染走 ImageRenderer，
/// 与歌词卡同一条分享 / 保存路径。
enum LyricsPosterStyle: String, CaseIterable, Identifiable {
    case soundLight
    case vinyl
    case letter

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .soundLight: return String(localized: "声光")
        case .vinyl: return String(localized: "黑胶")
        case .letter: return String(localized: "信笺")
        }
    }
}

struct LyricsPosterCard: View {
    static let width: CGFloat = 360
    static let height: CGFloat = 480

    let track: Track
    /// 海报上的歌词行（已按句数裁好），highlightIndex 是当前句。
    let lines: [LyricLine]
    let highlightIndex: Int
    let style: LyricsPosterStyle
    let artwork: PlatformImage?
    let colors: ArtworkColors

    var body: some View {
        ZStack {
            backdrop
            content
        }
        .frame(width: Self.width, height: Self.height)
        .clipped()
        .environment(\.colorScheme, style == .letter ? .light : .dark)
    }

    // MARK: - 背景

    @ViewBuilder
    private var backdrop: some View {
        switch style {
        case .soundLight:
            ZStack {
                LinearGradient(colors: [colors.primary, colors.secondary],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if let artwork {
                    Image(platformImage: artwork)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .blur(radius: 70)
                        .opacity(0.5)
                }
                // 声光：以封面为心的同心光环。
                ForEach(0..<4, id: \.self) { ring in
                    Circle()
                        .strokeBorder(.white.opacity(0.16 - Double(ring) * 0.03), lineWidth: 1.2)
                        .frame(width: 240 + CGFloat(ring) * 90,
                               height: 240 + CGFloat(ring) * 90)
                        .offset(y: -110)
                }
                LinearGradient(colors: [.black.opacity(0.08), .black.opacity(0.55)],
                               startPoint: .top, endPoint: .bottom)
            }
        case .vinyl:
            ZStack {
                Color(red: 0.07, green: 0.07, blue: 0.09)
                if let artwork {
                    Image(platformImage: artwork)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .blur(radius: 90)
                        .opacity(0.35)
                }
                LinearGradient(colors: [.black.opacity(0.25), .black.opacity(0.72)],
                               startPoint: .top, endPoint: .bottom)
            }
        case .letter:
            ZStack {
                Color(red: 0.97, green: 0.94, blue: 0.88)
                // 信笺横线。
                VStack(spacing: 0) {
                    ForEach(0..<16, id: \.self) { _ in
                        Rectangle()
                            .fill(Color(red: 0.72, green: 0.62, blue: 0.48).opacity(0.28))
                            .frame(height: 0.7)
                            .padding(.top, 29.3)
                    }
                }
                .padding(.horizontal, 26)
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    // MARK: - 内容

    private var content: some View {
        VStack(spacing: 0) {
            switch style {
            case .soundLight:
                cover(size: 168, cornerRadius: 18)
                    .padding(.top, 44)
                    .themeShadow(Theme.Shadow.card)
            case .vinyl:
                vinylDisc
                    .padding(.top, 40)
            case .letter:
                HStack(alignment: .top) {
                    cover(size: 64, cornerRadius: 8)
                    Spacer()
                    stamp
                }
                .padding(.horizontal, 30)
                .padding(.top, 30)
            }

            if style != .letter {
                Image(systemName: "quote.opening")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.top, 22)
            }
            lyricsBlock
                .padding(.horizontal, 34)
                .padding(.top, style == .letter ? 26 : 12)

            Spacer(minLength: 12)

            footer
                .padding(.horizontal, 30)
                .padding(.bottom, 26)
        }
    }

    private var lyricsBlock: some View {
        VStack(spacing: 12) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                let isHighlight = index == highlightIndex
                Text(line.displayText)
                    .font(style == .letter
                          ? .system(size: isHighlight ? 24 : 16, weight: isHighlight ? .semibold : .regular, design: .serif)
                          : .system(size: isHighlight ? 25 : 16, weight: isHighlight ? .bold : .medium))
                    .foregroundStyle(lyricColor(highlight: isHighlight))
                    .multilineTextAlignment(.center)
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)
                if isHighlight, let translation = line.displayTranslation, !translation.isEmpty {
                    Text(translation)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(lyricColor(highlight: false))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func lyricColor(highlight: Bool) -> Color {
        switch style {
        case .letter:
            return highlight
                ? Color(red: 0.16, green: 0.13, blue: 0.10)
                : Color(red: 0.16, green: 0.13, blue: 0.10).opacity(0.52)
        case .soundLight, .vinyl:
            return highlight ? .white : .white.opacity(0.58)
        }
    }

    private var footer: some View {
        VStack(spacing: 14) {
            Rectangle()
                .fill(lyricColor(highlight: false).opacity(0.35))
                .frame(height: 0.7)
            HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(track.name)
                    .font(.system(size: 16, weight: .semibold, design: style == .letter ? .serif : .default))
                    .foregroundStyle(lyricColor(highlight: true))
                    .lineLimit(1)
                if !track.artistNames.isEmpty {
                    Text(track.album.name.isEmpty
                         ? track.artistNames
                         : "\(track.artistNames) · \(track.album.name)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(lyricColor(highlight: false))
                        .lineLimit(1)
                }
            }
            Spacer()
            Label {
                Text(verbatim: "HAo Music")
            } icon: {
                Image(systemName: "music.note")
            }
            .labelStyle(.titleAndIcon)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(lyricColor(highlight: false))
            }
        }
    }

    @ViewBuilder
    private func cover(size: CGFloat, cornerRadius: CGFloat) -> some View {
        Group {
            if let artwork {
                Image(platformImage: artwork)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Rectangle().fill(.white.opacity(0.14))
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.32, weight: .light))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var vinylDisc: some View {
        ZStack {
            Circle()
                .fill(Color(red: 0.05, green: 0.05, blue: 0.06))
            ForEach(0..<5, id: \.self) { groove in
                Circle()
                    .strokeBorder(.white.opacity(0.07), lineWidth: 1)
                    .frame(width: 196 - CGFloat(groove) * 22,
                           height: 196 - CGFloat(groove) * 22)
            }
            cover(size: 96, cornerRadius: 48)
                .clipShape(Circle())
            Circle()
                .fill(Color(red: 0.07, green: 0.07, blue: 0.09))
                .frame(width: 14, height: 14)
                .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.7))
        }
        .frame(width: 216, height: 216)
        .themeShadow(Theme.Shadow.card)
    }

    private var stamp: some View {
        VStack(spacing: 2) {
            Image(systemName: "music.note")
                .font(.system(size: 17, weight: .semibold))
            Text(verbatim: "HAo")
                .font(.system(size: 10, weight: .bold, design: .serif))
        }
        .foregroundStyle(Color(red: 0.72, green: 0.20, blue: 0.16))
        .frame(width: 52, height: 64)
        .background(Color(red: 0.99, green: 0.97, blue: 0.92),
                    in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(Color(red: 0.72, green: 0.20, blue: 0.16).opacity(0.55),
                              style: StrokeStyle(lineWidth: 1.4, dash: [3, 2.4])))
        .rotationEffect(.degrees(4))
    }
}

/// 海报行选取：以当前句为中心取 count 句，贴边时向另一侧补。
enum LyricsPosterSelection {
    static func window(lines: [LyricLine], center: Int, count: Int) -> (lines: [LyricLine], highlight: Int) {
        guard !lines.isEmpty else { return ([], 0) }
        let clampedCenter = min(max(center, 0), lines.count - 1)
        let wanted = min(count, lines.count)
        var start = clampedCenter - wanted / 2
        start = min(max(start, 0), lines.count - wanted)
        let slice = Array(lines[start..<(start + wanted)])
        return (slice, clampedCenter - start)
    }
}

struct LyricsPosterSheet: View {
    let track: Track
    let allLines: [LyricLine]
    let centerIndex: Int

    @Environment(\.dismiss) private var dismiss
    @State private var style: LyricsPosterStyle = .soundLight
    @State private var lineCount = 3
    @State private var artwork: PlatformImage?
    @State private var image: PlatformImage?
    @State private var saveState = SaveState.idle

    private enum SaveState: Equatable {
        case idle, saving, saved
        case failed(String)
    }

    private var selection: (lines: [LyricLine], highlight: Int) {
        LyricsPosterSelection.window(lines: allLines, center: centerIndex, count: lineCount)
    }

    @State private var colors: ArtworkColors = .fallback

    private var card: LyricsPosterCard {
        LyricsPosterCard(track: track, lines: selection.lines,
                         highlightIndex: selection.highlight,
                         style: style, artwork: artwork, colors: colors)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { geo in
                let scale = min(1, (geo.size.width - Theme.Layout.contentInset * 2)
                                / LyricsPosterCard.width)
                ScrollView {
                    card
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .themeShadow(Theme.Shadow.card)
                        .scaleEffect(scale)
                        .frame(width: LyricsPosterCard.width * scale,
                               height: LyricsPosterCard.height * scale)
                        .padding(.vertical, 16)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            controls
            actions
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 480, minHeight: 720, idealHeight: 780)
        #else
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        #endif
        .background(Color.black)
        .environment(\.colorScheme, .dark)
        .sheetWallpaperBackground()
        .tint(Theme.accentText)
        .accessibilityIdentifier("lyricsPosterSheet")
        .task { await loadArtwork() }
        .onChange(of: style) { _ in renderCard() }
        .onChange(of: lineCount) { _ in renderCard() }
    }

    private var header: some View {
        HStack {
            Text("歌词海报")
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

    private var controls: some View {
        VStack(spacing: Theme.Spacing.small) {
            Picker("样式", selection: $style) {
                ForEach(LyricsPosterStyle.allCases) { item in
                    Text(item.displayName).tag(item)
                }
            }
            .pickerStyle(.segmented)
            Picker("句数", selection: $lineCount) {
                Text("一句").tag(1)
                Text("三句").tag(3)
                Text("五句").tag(5)
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var actions: some View {
        if let image {
            let shared = Image(platformImage: image)
            VStack(spacing: Theme.Spacing.small) {
                HStack(spacing: Theme.Spacing.control) {
                    ShareLink(
                        item: shared,
                        preview: SharePreview(Text("\(track.name) 的歌词海报"), image: shared)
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

    private func loadArtwork() async {
        let artworkURL = track.album.picUrl?.resizedImageURL(1024)
        if let cached = artworkURL.flatMap({ ImageCache.shared.cachedImage(for: $0) }) {
            artwork = cached
            colors = await ArtworkPalette.extractAsync(
                from: cached, cacheKey: track.album.picUrl ?? "")
        }
        renderCard()
        guard let artworkURL, artwork == nil else { return }
        let loaded = await ImageCache.shared.image(for: artworkURL)
        guard !Task.isCancelled else { return }
        artwork = loaded
        if let loaded {
            colors = await ArtworkPalette.extractAsync(
                from: loaded, cacheKey: track.album.picUrl ?? "")
            guard !Task.isCancelled else { return }
        }
        renderCard()
    }

    private func renderCard() {
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        renderer.proposedSize = ProposedViewSize(width: LyricsPosterCard.width,
                                                 height: LyricsPosterCard.height)
        #if os(iOS)
        image = renderer.uiImage
        #else
        image = renderer.nsImage
        #endif
        saveState = .idle
    }
}
