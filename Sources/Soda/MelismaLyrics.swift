import Foundation
import SwiftUI
import UIKit
import MelismaBackground
import MelismaFormats
import MelismaKit

// MARK: - Lyric document building

/// Builds the renderable lyric document for a song. Raw bodies go
/// through the multi-format pipeline (line-timed, word-timed and
/// timed-text bodies are all detected from the text itself), with
/// translation and romanization merged as side tracks. When the
/// pipeline cannot read a body, the already-parsed line sheet is
/// converted directly so the stage still shows the same lyrics
/// the rest of the app sees.
enum SodaLyricDocumentBuilder {
    static func pipelineDocument(lrc: String, yrc: String,
                                 translation: String,
                                 romaji: String) -> LyricsDocument? {
        let primary = yrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? lrc : yrc
        guard !primary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        var sideTracks: [LyricsSideTrackInput] = []
        if !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           translation != primary {
            sideTracks.append(LyricsSideTrackInput(
                source: .text(translation),
                mergeOptions: LyricsTrackMergeOptions(role: .translation)))
        }
        if !romaji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           romaji != primary {
            sideTracks.append(LyricsSideTrackInput(
                source: .text(romaji),
                mergeOptions: LyricsTrackMergeOptions(role: .romanization)))
        }
        guard let result = try? LyricsPipeline(.playback)
            .process(primary, sideTracks: sideTracks)
        else { return nil }
        // The pinned release has no `content` switch value yet;
        // this is the same test it performs.
        if result.cleanReport.isInstrumentalPlaceholder { return nil }
        return result.document.isEmpty ? nil : result.document
    }

    /// Converts the app's own line sheet into a document. Only
    /// service word timing becomes word timing; estimated spread
    /// timing stays line-timed so the sweep never invents beats.
    static func document(from lines: [SodaLyricLine]) -> LyricsDocument? {
        guard !lines.isEmpty else { return nil }
        var groups: [LyricGroup] = []
        for line in lines {
            let converted = lyricLine(from: line)
            if line.isBackground, var last = groups.last,
               last.background == nil {
                last.background = converted
                groups[groups.count - 1] = last
            } else {
                groups.append(LyricGroup(main: converted))
            }
        }
        return groups.isEmpty ? nil : LyricsDocument(groups: groups)
    }

    private static func lyricLine(from line: SodaLyricLine) -> LyricLine {
        let range = LyricRange(start: max(0, line.time),
                               end: max(line.time, line.end))
        let words: [LyricWord]
        if line.hasWordTiming, let timed = line.words, !timed.isEmpty {
            words = timed.map {
                LyricWord(text: $0.text,
                          range: LyricRange(start: max(0, $0.start),
                                            end: max($0.start, $0.end)))
            }
        } else {
            words = [LyricWord(text: line.text, range: range)]
        }
        return LyricLine(
            range: range,
            words: words,
            translations: line.translation.map {
                [LyricTextLayer(text: $0)]
            } ?? [],
            romanizations: line.romaji.map {
                [LyricTextLayer(text: $0)]
            } ?? [],
            isWordTimed: line.hasWordTiming,
            isBackground: line.isBackground)
    }

    /// Derives the app's line sheet from a document, for bodies
    /// the line parser does not read itself. Lock-screen line,
    /// active-line tracking and sharing keep working on the same
    /// lines the stage renders.
    static func lines(from document: LyricsDocument) -> [SodaLyricLine] {
        var out: [SodaLyricLine] = []
        func append(_ line: LyricLine, background: Bool) {
            let text = line.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, line.range.start.isFinite else { return }
            let start = max(0, line.range.start)
            let end = max(start, line.range.end ?? start)
            let words = line.words.map {
                SodaLyricWord(text: $0.text, start: max(0, $0.range.start),
                              duration: max(0, ($0.range.end ?? $0.range.start)
                                            - $0.range.start))
            }
            out.append(SodaLyricLine(
                id: out.count, time: start, end: end, text: text,
                translation: line.translations.first?.text,
                romaji: line.romanizations.first?.text,
                words: words.isEmpty ? nil : words,
                hasWordTiming: line.isWordTimed,
                isBackground: background))
        }
        for group in document.groups {
            append(group.main, background: group.main.isBackground)
            if let background = group.background {
                append(background, background: true)
            }
        }
        out.sort { $0.time < $1.time }
        return out.enumerated().map { index, line in
            var line = line
            line.id = index
            return line
        }
    }
}

// MARK: - Stage lyrics

/// Word-by-word lyrics over the flowing cover backdrop, driven
/// by the existing playback state: position publishes anchor the
/// stage clock, pause and speed changes re-anchor it, tapping a
/// line seeks through the player, and the manual lyric offset
/// shifts both rendering and tap targets together.
struct SodaStageLyricsView: View {
    @EnvironmentObject var player: Player
    @ObservedObject var clock = Player.shared.clock
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("showTranslation") private var showTranslation = true
    @AppStorage("showRomaji") private var showRomaji = true
    @AppStorage("soda.lyricFontScale") private var lyricFontScale = 1.0
    @ScaledMetric(relativeTo: .largeTitle) private var dynamicBase: CGFloat = 36

    var presentation: LyricsPresentationStyle = .classic
    var bottomOverlayHeight: CGFloat = 0
    var tint: Color = .white
    var serif: Bool = false
    var onTapBlank: () -> Void = {}
    var onSeek: () -> Void = {}
    var onControlsVisibility: (Bool) -> Void = { _ in }

    @State private var controller = LyricsController()
    @State private var installedDocument: LyricsDocument?
    @State private var shareText: String?

    private var lyricTime: Double {
        max(0, clock.position + player.lyricOffset)
    }

    private func configuration(width: CGFloat) -> LyricsConfiguration {
        var config = LyricsConfiguration()
        let dynamic = min(1.8, max(0.85, dynamicBase / 36))
        let size = LyricsView.lyricFontSize(
            containerWidth: width, appScale: lyricFontScale,
            dynamicFactor: dynamic) * presentation.fontScale
        config.typography.fontSize = Double(min(96, max(18, size)))
        config.typography.fontWeight = .bold
        if serif || presentation == .poster || presentation == .vinyl
            || presentation == .turntable {
            config.typography.fontFamily = "Georgia"
            config.typography.cjkFontFamily = "Songti SC"
        }
        config.layout.focusPosition = Double(presentation.anchorY)
        config.layout.horizontalPadding = presentation.centered ? 24 : 20
        config.content.showsTranslation = showTranslation
        config.content.showsRomanization = showRomaji
        // The flowing cover sits behind the words in every
        // style, so the ink stays on the dark-surface palette.
        config.appearance.palette = .dark
        config.appearance.backdropColor = nil
        config.appearance.compositing.isOpaqueSurface = true
        config.effects.highlightMode = .smooth
        config.effects.forcesLineTiming = false
        config.behavior.interaction.browseResumeDelay = 3
        config.behavior.outro.autoHide = false
        return config
    }

    var body: some View {
        GeometryReader { viewport in
            // Transparent lyrics surface only: the flowing
            // cover backdrop is rendered full-screen by the
            // player page behind everything (see
            // SodaFlowingBackdropView), so it is never boxed
            // into this panel. bottomOverlayHeight is kept
            // for call-site compatibility; the panel already
            // ends above the floating controls.
            LyricsPlayer(
                controller: controller,
                configuration: configuration(width: viewport.size.width))
            .onLineTap { event in
                onSeek()
                let target = max(0, event.seekTime - player.lyricOffset)
                player.seek(target)
                controller.synchronize(
                    time: max(0, target + player.lyricOffset),
                    playing: player.isPlaying,
                    rate: max(player.playbackRate, 0.25),
                    seek: true, motion: .cascade)
            }
            .onLongPress { event in
                let text = event.group.main.text
                guard !text.isEmpty else { return }
                let song = player.current
                shareText = song.map {
                    "\(text)\n——《\($0.name)》\($0.artist)"
                } ?? text
            }
            .onUserScroll { event in
                if event.delta > 2 {
                    onControlsVisibility(false)
                } else if event.delta < -2 {
                    onControlsVisibility(true)
                }
            }
            .onRowVisibilityChange { visibility in
                showTranslation = visibility.showsTranslation
                showRomaji = visibility.showsRomanization
            }
            .rowVisibilityMenu(translationTitle: "翻译",
                               romanizationTitle: "罗马音")
            .frame(width: viewport.size.width,
                   height: viewport.size.height)
        }
        .onAppear {
            installIfNeeded()
            sync(seek: true)
        }
        .onChange(of: player.lyrics) { _, _ in installIfNeeded() }
        .onChange(of: player.current?.id) { _, _ in installIfNeeded() }
        .onChange(of: clock.position) { _, _ in sync() }
        .onChange(of: player.isPlaying) { _, _ in sync() }
        .onChange(of: player.playbackRate) { _, _ in sync(seek: true) }
        .onChange(of: player.lyricOffset) { _, _ in sync(seek: true) }
        .onChange(of: clock.duration) { _, duration in
            controller.setMediaDuration(duration > 0 ? duration : nil)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                controller.pruneTransientCaches()
            } else if phase == .active {
                sync(seek: true)
                controller.prepareWakeEntryAnimation()
            }
        }
        .sheet(item: Binding(
            get: { shareText.map { ShareItem(text: $0) } },
            set: { shareText = $0?.text })) { item in
            VStack(spacing: 20) {
                Text(item.text)
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
                ShareLink(item: item.text) {
                    Label("分享这句歌词", systemImage: "square.and.arrow.up")
                        .font(.headline)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.vertical, 32)
            .sodaBottomSheet(.compact)
        }
    }

    private struct ShareItem: Identifiable {
        var text: String
        var id: String { text }
    }

    private func installIfNeeded() {
        let document = player.lyrics.document
            ?? SodaLyricDocumentBuilder.document(from: player.lyrics.lines)
        guard document != installedDocument else { return }
        installedDocument = document
        if let document {
            controller.install(
                document: document,
                mediaDuration: player.duration > 0 ? player.duration : nil,
                time: lyricTime, playing: player.isPlaying)
            sync(seek: true)
        } else {
            controller.clear(time: lyricTime, playing: player.isPlaying)
        }
    }

    /// Pause is expressed with the playing flag only; the rate
    /// stays positive so the stage clock keeps the anchor.
    private func sync(seek: Bool = false) {
        controller.synchronize(
            time: lyricTime, playing: player.isPlaying,
            rate: max(player.playbackRate, 0.25),
            seek: seek, motion: .immediate)
    }

}

/// Full-screen flowing cover backdrop for the lyrics state.
/// Rendered by the player page at the root, edge to edge
/// including the safe areas, behind the header, lyrics and
/// controls. It used to live inside the lyrics panel, which
/// boxed it into a card between the header and the controls.
struct SodaFlowingBackdropView: View {
    @EnvironmentObject var player: Player
    @State private var artwork: CGImage?

    var body: some View {
        MelismaBackdropView(
            artwork: artwork,
            configuration: {
                var config = BackdropConfiguration.standard
                config.preferredFramesPerSecond = 30
                return config
            }(),
            isPlaying: player.isPlaying)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: player.current?.cover ?? "") {
            await loadArtwork(cover: player.current?.cover)
        }
    }

    private func loadArtwork(cover: String?) async {
        guard let cover, !cover.isEmpty else {
            artwork = nil
            return
        }
        let image = await CoverCache.shared.image(for: cover, large: true)
        guard !Task.isCancelled else { return }
        guard let image else {
            artwork = nil
            return
        }
        if let cgImage = image.cgImage {
            artwork = cgImage
        } else {
            let renderer = UIGraphicsImageRenderer(size: image.size)
            artwork = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: image.size))
            }.cgImage
        }
    }
}
