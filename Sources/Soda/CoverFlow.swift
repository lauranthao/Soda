import SwiftUI
import UIKit

// Landscape Cover Flow, following the reference layout: turning the
// phone lays the current queue out as a row of covers — the centered
// one faces the viewer, the rest turn towards it and overlap, each
// with a reflection on the floor. Geometry values match the
// reference (side angle 66°, first gap 0.62, step 0.25, side scale
// 0.9, reflection 0.42 of the side).
struct CoverFlowOverlay: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library

    private var songs: [Song] {
        if !player.queue.isEmpty { return player.queue }
        var seen = Set<String>()
        return (library.liked + library.recent + library.downloads)
            .filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        GeometryReader { proxy in
            if proxy.size.width > proxy.size.height, !songs.isEmpty {
                CoverFlowView(songs: songs)
                    .transition(.opacity)
            } else {
                Color.clear.allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
    }
}

private struct CoverFlowView: View {
    @EnvironmentObject var player: Player
    let songs: [Song]
    @State private var position: CGFloat = 0
    @State private var dragStart: CGFloat?
    @State private var tickIndex = 0
    private let feedback = UISelectionFeedbackGenerator()

    // Reference geometry, in multiples of the cover's side.
    private static let sideAngle: Double = 66
    private static let sideScale: CGFloat = 0.9
    private static let firstGap: CGFloat = 0.62
    private static let step: CGFloat = 0.25
    private static let reflectionRatio: CGFloat = 0.42

    private var centered: Int {
        min(songs.count - 1, max(0, Int(position.rounded())))
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let side = max(60, min(size.height * 0.66, size.width * 0.46))
            let centerY = max(side / 2 + 8, size.height * 0.46)
            let reach = max(2, Int(((size.width / 2 / side - Self.firstGap) / Self.step).rounded(.up)) + 2)
            let middle = centered
            let range = max(0, middle - reach)..<min(songs.count, middle + reach + 1)
            ZStack {
                background
                ForEach(Array(range), id: \.self) { index in
                    card(index: index, side: side)
                        .position(x: size.width / 2 + offset(CGFloat(index) - position, side: side),
                                  y: centerY)
                        .zIndex(100 - abs(CGFloat(index) - position))
                }
                caption
                    .position(x: size.width / 2,
                              y: min(size.height - 34, centerY + side / 2 + side * Self.reflectionRatio + 30))
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .gesture(drag(side: side))
            .onAppear { jumpToCurrent() }
            .onChange(of: player.current?.id) { _, _ in
                // Follow playback when the row is resting on the old song.
                if abs(position - CGFloat(centered)) < 0.01 { jumpToCurrent() }
            }
        }
        .statusBarHidden(true)
    }

    private var background: some View {
        ZStack {
            Color.black
            if songs.indices.contains(centered) {
                CoverImage(cover: songs[centered].cover, large: true)
                    .scaledToFill()
                    .blur(radius: 60)
                    .opacity(0.45)
                    .clipped()
            }
            LinearGradient(colors: [.black.opacity(0.35), .clear, .black.opacity(0.75)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.35), value: centered)
    }

    private func offset(_ distance: CGFloat, side: CGFloat) -> CGFloat {
        let near = min(1, max(-1, distance))
        return (near * Self.firstGap + (distance - near) * Self.step) * side
    }

    private func card(index: Int, side: CGFloat) -> some View {
        let distance = CGFloat(index) - position
        let near = min(1, max(-1, distance))
        let scale = 1 - abs(near) * (1 - Self.sideScale)
        let dim = min(0.6, min(1, abs(distance)) * 0.16 + max(0, abs(distance) - 1) * 0.05)
        let song = songs[index]
        return VStack(spacing: 0) {
            cover(song, side: side)
                .overlay(Color.black.opacity(dim))
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .shadow(color: .black.opacity(0.5), radius: 18, y: 10)
            // Reflection on the floor, fading out downwards.
            cover(song, side: side)
                .frame(height: side * Self.reflectionRatio, alignment: .top)
                .clipped()
                .scaleEffect(y: -1)
                .opacity(0.32)
                .mask(LinearGradient(colors: [.white, .clear],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(Color.black.opacity(dim))
        }
        .frame(width: side)
        .scaleEffect(scale)
        .rotation3DEffect(.degrees(-Double(near) * Self.sideAngle),
                          axis: (x: 0, y: 1, z: 0), perspective: 0.24)
        .onTapGesture {
            if index == centered {
                if player.current?.id == song.id {
                    player.toggle()
                } else {
                    player.play(song, in: songs)
                }
            } else {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                    position = CGFloat(index)
                }
            }
        }
    }

    private func cover(_ song: Song, side: CGFloat) -> some View {
        CoverImage(cover: song.cover, large: true)
            .frame(width: side, height: side)
            .clipped()
    }

    private var caption: some View {
        let song = songs.indices.contains(centered) ? songs[centered] : nil
        return VStack(spacing: 3) {
            HStack(spacing: 8) {
                if let song, player.current?.id == song.id, player.isPlaying {
                    Image(systemName: "waveform")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(sodaColor)
                }
                Text(song?.name ?? "")
                    .font(.headline).foregroundStyle(.white).lineLimit(1)
            }
            Text(song?.artist ?? "")
                .font(.subheadline).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
        }
        .padding(.horizontal, 40)
        .shadow(color: .black.opacity(0.6), radius: 8, y: 2)
    }

    private func jumpToCurrent() {
        if let id = player.current?.id,
           let index = songs.firstIndex(where: { $0.id == id }) {
            position = CGFloat(index)
            tickIndex = index
        }
    }

    private func drag(side: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if dragStart == nil {
                    dragStart = position
                    feedback.prepare()
                }
                let step = side * 0.42
                let raw = (dragStart ?? position) - value.translation.width / step
                position = min(CGFloat(songs.count - 1) + 0.35, max(-0.35, raw))
                let index = centered
                if index != tickIndex, abs(position - CGFloat(tickIndex)) > 0.55 {
                    tickIndex = index
                    if !UIAccessibility.isReduceMotionEnabled {
                        feedback.selectionChanged()
                    }
                    feedback.prepare()
                }
            }
            .onEnded { value in
                dragStart = nil
                // Coast a little with the flick, then settle on a cover.
                let step = side * 0.42
                let projected = position - value.predictedEndTranslation.width / step * 0.18
                let target = min(songs.count - 1, max(0, Int(projected.rounded())))
                tickIndex = target
                withAnimation(.spring(response: 0.45, dampingFraction: 0.88)) {
                    position = CGFloat(target)
                }
            }
    }
}
