import Foundation
import SwiftUI
import UIKit
import MelismaBackground
import MelismaFormats
import MelismaKit
import MelismaStage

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

// MARK: - Stage session

/// Shared state for the full-screen lyrics stage. The stage
/// itself lives at the player page root (one canvas: flowing
/// cover backdrop and lyrics together, edge to edge), while
/// the lyrics panel only holds a transparent placeholder that
/// reports where the words may live. Splitting the backdrop
/// and the words into two stacked surfaces made the sweep
/// wash out over the bright cover and left taps landing on
/// layers above the words; one canvas fixes both.
@MainActor
final class SodaStageSession: ObservableObject {
    let controller = LyricsController()
    @Published var lyricsFrame: CGRect?
    @Published var configuration = LyricsConfiguration()
    @Published var artwork: CGImage?
    @Published var shareText: String?
    var onSeek: () -> Void = {}
    var onControlsVisibility: (Bool) -> Void = { _ in }
    /// While the page follows the dismiss finger, the whole
    /// stage moves with it; republishing the placeholder's
    /// shifted global frame would move the words twice.
    var freezeFrame = false
    private var installedDocument: LyricsDocument?

    private var player: Player { Player.shared }
    private var lyricTime: Double {
        max(0, player.clock.position + player.lyricOffset)
    }

    func installIfNeeded() {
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
    func sync(seek: Bool = false) {
        controller.synchronize(
            time: lyricTime, playing: player.isPlaying,
            rate: max(player.playbackRate, 0.25),
            seek: seek, motion: .immediate)
    }

    func handleTap(_ event: LyricsLineTapEvent) {
        onSeek()
        let target = max(0, event.seekTime - player.lyricOffset)
        player.seek(target)
        controller.synchronize(
            time: max(0, target + player.lyricOffset),
            playing: player.isPlaying,
            rate: max(player.playbackRate, 0.25),
            seek: true, motion: .cascade)
    }

    func handleLongPress(_ event: LyricsLongPressEvent) {
        let text = event.group.main.text
        guard !text.isEmpty else { return }
        shareText = player.current.map {
            "\(text)\n——《\($0.name)》\($0.artist)"
        } ?? text
    }

    func handleScroll(_ event: LyricsScrollEvent) {
        if event.delta > 2 {
            onControlsVisibility(false)
        } else if event.delta < -2 {
            onControlsVisibility(true)
        }
    }

    func loadArtwork(cover: String?) async {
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

/// The full-screen stage: flowing cover backdrop and lyrics
/// in one canvas, behind the header and controls. The words
/// are confined to the placeholder's frame; the backdrop
/// always covers the whole screen.
struct SodaFullStageView: View {
    @EnvironmentObject var player: Player
    @ObservedObject var session: SodaStageSession
    @AppStorage("showTranslation") private var showTranslation = true
    @AppStorage("showRomaji") private var showRomaji = true

    var body: some View {
        MelismaStage(
            controller: session.controller,
            configuration: session.configuration,
            stageConfiguration: MelismaStageConfiguration(
                backdropFrameStride: 2,
                isPlaying: player.isPlaying,
                lyricsFrame: session.lyricsFrame),
            artwork: session.artwork)
        .onLineTap { session.handleTap($0) }
        .onLongPress { session.handleLongPress($0) }
        .onUserScroll { session.handleScroll($0) }
        .onRowVisibilityChange { visibility in
            showTranslation = visibility.showsTranslation
            showRomaji = visibility.showsRomanization
        }
        .rowVisibilityMenu(translationTitle: "翻译",
                           romanizationTitle: "罗马音")
        .task(id: player.current?.cover ?? "") {
            await session.loadArtwork(cover: player.current?.cover)
        }
    }
}

// MARK: - Stage lyrics placeholder

/// Transparent placeholder inside the lyrics panel. It draws
/// nothing and takes no touches (the stage underneath owns
/// tap and scroll); it only reports its frame, keeps the
/// stage configuration in step with the chosen style, and
/// drives install / clock sync from playback state.
struct SodaStageLyricsView: View {
    @EnvironmentObject var player: Player
    @ObservedObject var clock = Player.shared.clock
    @ObservedObject var session: SodaStageSession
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

    @State private var panelFrame: CGRect = .zero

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
        // One canvas with the flowing cover: bright ink,
        // additive blend inside the stage, row opacity kept
        // so unsung words stay dim and the sweep reads word
        // by word instead of the whole line lighting at once.
        config.appearance.palette = .dark
        config.appearance.backdropColor = nil
        config.appearance.compositing.isOpaqueSurface = false
        config.appearance.compositing.surfaceBlendMode = .plusLighter
        config.effects.highlightMode = .smooth
        config.effects.forcesLineTiming = false
        config.effects.wordFadeWidth = 0.35
        config.behavior.interaction.browseResumeDelay = 3
        config.behavior.outro.autoHide = false
        return config
    }

    private func publish() {
        guard panelFrame.width > 0, panelFrame.height > 0 else { return }
        // The floating controls overlay the panel's bottom in
        // the classic layout; words (and their tap targets)
        // stop above them instead of hiding underneath.
        var frame = panelFrame
        frame.size.height = max(0, frame.height - bottomOverlayHeight)
        if !session.freezeFrame, session.lyricsFrame != frame {
            session.lyricsFrame = frame
        }
        let config = configuration(width: frame.width)
        if session.configuration != config {
            session.configuration = config
        }
        session.onSeek = onSeek
        session.onControlsVisibility = onControlsVisibility
    }

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                panelFrame = frame
                publish()
            }
            .onAppear {
                publish()
                session.installIfNeeded()
                session.sync(seek: true)
            }
            .onChange(of: bottomOverlayHeight) { _, _ in publish() }
            .onChange(of: presentation) { _, _ in publish() }
            .onChange(of: serif) { _, _ in publish() }
            .onChange(of: showTranslation) { _, _ in publish() }
            .onChange(of: showRomaji) { _, _ in publish() }
            .onChange(of: lyricFontScale) { _, _ in publish() }
            .onChange(of: player.lyrics) { _, _ in session.installIfNeeded() }
            .onChange(of: player.current?.id) { _, _ in session.installIfNeeded() }
            .onChange(of: clock.position) { _, _ in session.sync() }
            .onChange(of: player.isPlaying) { _, _ in session.sync() }
            .onChange(of: player.playbackRate) { _, _ in session.sync(seek: true) }
            .onChange(of: player.lyricOffset) { _, _ in session.sync(seek: true) }
            .onChange(of: clock.duration) { _, duration in
                session.controller.setMediaDuration(duration > 0 ? duration : nil)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    session.controller.pruneTransientCaches()
                } else if phase == .active {
                    session.sync(seek: true)
                    session.controller.prepareWakeEntryAnimation()
                }
            }
            .sheet(item: Binding(
                get: { session.shareText.map { ShareItem(text: $0) } },
                set: { session.shareText = $0?.text })) { item in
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
}
