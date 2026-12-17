import SwiftUI

/// 播放器皮肤背景层（声光 / 信笺）。只叠装饰，不碰布局、
/// 不碰歌词逐帧渲染、不吞触摸（调用处 allowsHitTesting(false)）。
/// 黑胶皮肤就是已有的黑胶模式，不在这里重复。

/// 声光：封面色同心光环 + 顶部光晕。播放时光环缓慢呼吸，
/// 暂停时静止；尊重「减弱动态效果」。
struct SoundLightSkinLayer: View {
    let colors: ArtworkColors
    let isPlaying: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // 顶部光晕：封面主色从上方洒下来。
                RadialGradient(
                    colors: [colors.primary.opacity(0.55), .clear],
                    center: .top,
                    startRadius: 0,
                    endRadius: geo.size.width * 1.1)
                // 同心光环以封面位置为心（竖屏封面约在上三分之一）。
                ForEach(0..<5, id: \.self) { ring in
                    Circle()
                        .strokeBorder(
                            colors.primary.opacity(0.34 - Double(ring) * 0.055),
                            lineWidth: 1.4)
                        .frame(width: geo.size.width * (0.62 + CGFloat(ring) * 0.30),
                               height: geo.size.width * (0.62 + CGFloat(ring) * 0.30))
                        .position(x: geo.size.width / 2, y: geo.size.height * 0.34)
                        .scaleEffect(breathing && isPlaying ? 1.035 : 1.0)
                        .opacity(breathing && isPlaying ? 0.75 : 1.0)
                }
                // 底部收光，让控制区沉下去。
                LinearGradient(colors: [.clear, .black.opacity(0.38)],
                               startPoint: .center, endPoint: .bottom)
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) {
                breathing = true
            }
        }
        .accessibilityHidden(true)
    }
}

/// 信笺：暖纸底纹 + 横线 + 右上邮票。播放页文字是白色，
/// 所以纸面压成深色信笺（深棕纸 + 浅线），保证可读性；
/// 歌词海报的信笺样式才是浅色纸面。
struct LetterSkinLayer: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(red: 0.13, green: 0.10, blue: 0.075).opacity(0.55)
                // 横线：每 34pt 一条，避开顶部状态栏区。
                VStack(spacing: 0) {
                    ForEach(0..<40, id: \.self) { _ in
                        Rectangle()
                            .fill(Color(red: 0.85, green: 0.74, blue: 0.55).opacity(0.13))
                            .frame(height: 0.7)
                            .padding(.top, 33.3)
                    }
                }
                .padding(.horizontal, 22)
                .frame(maxHeight: .infinity, alignment: .top)
                // 左侧装订红线。
                Rectangle()
                    .fill(Color(red: 0.72, green: 0.24, blue: 0.20).opacity(0.35))
                    .frame(width: 1)
                    .position(x: 34, y: geo.size.height / 2)
                // 右上邮票。
                stamp
                    .position(x: geo.size.width - 52, y: 96)
                    .rotationEffect(.degrees(5))
            }
        }
        .accessibilityHidden(true)
    }

    private var stamp: some View {
        VStack(spacing: 2) {
            Image(systemName: "music.note")
                .font(.system(size: 16, weight: .semibold))
            Text(verbatim: "HAo")
                .font(.system(size: 9, weight: .bold, design: .serif))
        }
        .foregroundStyle(Color(red: 0.92, green: 0.78, blue: 0.60))
        .frame(width: 48, height: 58)
        .background(Color(red: 0.20, green: 0.15, blue: 0.11).opacity(0.85),
                    in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(Color(red: 0.85, green: 0.74, blue: 0.55).opacity(0.6),
                              style: StrokeStyle(lineWidth: 1.3, dash: [3, 2.4])))
    }
}
