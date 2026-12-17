// AggregateFeaturedCard.swift — one card in the aggregate home's
// featured row, plus HAo's own flowing artwork.
//
// (Phase 6, N3: the card is HAo's own design — a tall 250x334 card sized
// for HAo's 420pt phone width (content 372pt, so the next card peeks
// ~106pt). The mix artwork is HAo's own flowing artwork: four
// blurred ellipses drifting over the mood's deep stop. The moods live in
// ListeningModeMood.swift with every purple stop remapped. The cover
// melt (cover on top, its blurred mirror below) is implemented here
// from scratch on CachedAsyncImage.)
import SwiftUI

struct AggregateFeaturedCard: View {
    /// Sized for the 420pt phone: 250 wide leaves the next card peeking.
    static let width: CGFloat = 250
    static let height: CGFloat = 334

    let feature: AggregateFeature
    let onOpen: () -> Void
    let onPlay: () -> Void

    var body: some View {
        Button(action: onOpen) {
            cardBody
        }
        .buttonStyle(.interactiveCard)
        .frame(width: Self.width, height: Self.height)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
        .themeShadow(Theme.Shadow.card)
        .contentShape(Rectangle())
        // The play button sits in an overlay OUTSIDE the open button's
        // label, so its taps never fall through to open the card (on iOS
        // a button inside another button's label loses its taps).
        .overlay(alignment: .topTrailing) {
            if !feature.isPlaceholder {
                Button(action: onPlay) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(width: 44, height: 44)
                        .background(.white, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        .themeShadow(Theme.Shadow.elevated)
                }
                .buttonStyle(.pressable)
                .padding(Theme.Spacing.control)
            }
        }
    }

    @ViewBuilder
    private var cardBody: some View {
        if feature.isPlaceholder {
            SkeletonView(cornerRadius: Theme.Radius.panel)
        } else if feature.isMix {
            ZStack(alignment: .bottomLeading) {
                HAoFlowingArtwork(mood: feature.mood)
                LinearGradient(colors: [.clear, .black.opacity(0.45)],
                               startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                    Image(systemName: feature.mood.icon)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(feature.title)
                        .font(.system(size: 20, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    if let subtitle = feature.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(Theme.OnDark.secondary)
                            .lineLimit(1)
                    }
                    if let detail = feature.detail, !detail.isEmpty {
                        Text(detail)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Theme.OnDark.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(Theme.Spacing.section)
                .themeShadow(Theme.Shadow.text)
            }
        } else {
            ZStack(alignment: .bottomLeading) {
                HAoCoverMelt(coverURL: feature.coverURL)
                LinearGradient(colors: [.clear, .black.opacity(0.55)],
                               startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                    Text(feature.title)
                        .font(.system(size: 20, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    if let subtitle = feature.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(Theme.OnDark.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(Theme.Spacing.section)
                .themeShadow(Theme.Shadow.text)
            }
        }
    }
}

/// HAo's own flowing artwork: four blurred ellipses in the mood's colors
/// drifting slowly over its deep stop. The drift pauses under Reduce
/// Motion, Low Power Mode, when the app leaves the foreground, or
/// when the card is scrolled out of sight — the card keeps its
/// colors, it just stops moving. Four blur-55 ellipses animating
/// forever on cards nobody can see (the lazy stacks keep nearby
/// cards alive) was pure GPU work during every home scroll.
private struct HAoFlowingArtwork: View {
    let mood: ListeningModeMood

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var drift = false
    @State private var isVisible = false

    /// Base positions (fractions of the card), one per ellipse.
    private static let positions: [(x: CGFloat, y: CGFloat)] = [
        (-0.28, -0.32), (0.30, -0.18), (-0.30, 0.28), (0.28, 0.34),
    ]

    private var shouldDrift: Bool {
        isVisible && !reduceMotion
            && !ProcessInfo.processInfo.isLowPowerModeEnabled
            && scenePhase == .active
    }

    var body: some View {
        ZStack {
            mood.colors[2]
            ForEach(Array(mood.colors.enumerated()), id: \.offset) { index, color in
                let base = Self.positions[index % Self.positions.count]
                Ellipse()
                    .fill(color)
                    .frame(width: 230, height: 170)
                    .blur(radius: 55)
                    .offset(x: base.x * 250 + (drift ? 22 : -22),
                            y: base.y * 334 + (drift ? -18 : 18))
                    .opacity(0.9)
            }
        }
        .clipped()
        .modifier(FlowingArtworkVisibility(isVisible: $isVisible))
        .onChange(of: scenePhase) { _ in drift = shouldDrift }
        .onChange(of: reduceMotion) { _ in drift = shouldDrift }
        .onChange(of: isVisible) { _ in drift = shouldDrift }
        .animation(drift ? .easeInOut(duration: 16).repeatForever(autoreverses: true) : .default,
                   value: drift)
    }
}

/// Reports whether the flowing card is actually on screen.
/// `onScrollVisibilityChange` (iOS 18 / macOS 15) knows about both
/// scroll axes; older systems fall back to appear/disappear, which
/// the lazy stacks already fire when a card leaves their range.
private struct FlowingArtworkVisibility: ViewModifier {
    @Binding var isVisible: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.onScrollVisibilityChange(threshold: 0.01) { visible in
                isVisible = visible
            }
        } else {
            content
                .onAppear { isVisible = true }
                .onDisappear { isVisible = false }
        }
    }
}

/// Cover melt: the cover sharp on top, its blurred mirror below, so the
/// card reads as one flowing image instead of a square on a flat fill.
/// The mirror is blurred anyway, so it loads a 200px thumbnail instead of
/// the full cover, and the blur is 16 rather than 24 — the same soft
/// read for a fraction of the decode and blur cost. The sharp cover is
/// bounded to 640px (the card is 250pt wide).
private struct HAoCoverMelt: View {
    let coverURL: URL?

    /// The sharp cover, bounded to 640px so the decode stays small.
    private var sharpURL: URL? {
        coverURL?.absoluteString.resizedImageURL(640) ?? coverURL
    }

    /// The blurred mirror, a 200px thumbnail — it is blurred anyway.
    private var mirrorURL: URL? {
        coverURL?.absoluteString.resizedImageURL(200) ?? coverURL
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            ZStack(alignment: .top) {
                // Mirrored copy: flipped, blurred, filling the bottom.
                CachedAsyncImage(url: mirrorURL)
                    .frame(width: width, height: height * 0.55)
                    .scaleEffect(y: -1)
                    .blur(radius: 16)
                    .offset(y: height * 0.45)
                    .clipped()
                // Sharp cover on top.
                CachedAsyncImage(url: sharpURL)
                    .frame(width: width, height: height * 0.62)
                    .clipped()
            }
        }
    }
}
