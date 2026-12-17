import SwiftUI

/// Cards that scale up on hover, scale down on press, with a soft shadow.
struct InteractiveCardStyle: ButtonStyle {
    var showShadow = true
    var hoverScale: CGFloat = 1.02
    var pressScale: CGFloat = 0.97

    #if os(macOS)
    @State private var isHovering = false
    #endif

    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        configuration.label
            .scaleEffect(configuration.isPressed ? pressScale : (isHovering ? hoverScale : 1.0))
            .shadow(
                color: showShadow && isHovering ? Theme.Shadow.card.color : .clear,
                radius: isHovering ? Theme.Shadow.card.radius : 0,
                x: Theme.Shadow.card.x,
                y: isHovering ? Theme.Shadow.card.y : 0
            )
            .animation(AppAnimation.press, value: configuration.isPressed)
            .animation(AppAnimation.spring, value: isHovering)
            .onHover { isHovering = $0 }
        #else
        // iOS: press scale plus a whisper of dim, so a card feels
        // pressed rather than just fading. Round 2: 0.97 scale and
        // 0.92 opacity (0.8 read as disabled), on the press spring.
        configuration.label
            .scaleEffect(configuration.isPressed ? pressScale : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(AppAnimation.press, value: configuration.isPressed)
        #endif
    }
}

/// List rows with a hover background highlight.
struct InteractiveRowStyle: ButtonStyle {
    var cornerRadius: CGFloat = Theme.Radius.medium
    var hoverColor: Color = Theme.Surface.wash

    #if os(macOS)
    @State private var isHovering = false
    #endif

    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(isHovering || configuration.isPressed ? hoverColor : .clear)
            )
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(AppAnimation.quick, value: configuration.isPressed)
            .animation(AppAnimation.quick, value: isHovering)
            .onHover { isHovering = $0 }
        #else
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(configuration.isPressed ? hoverColor : .clear)
            )
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(AppAnimation.quick, value: configuration.isPressed)
        #endif
    }
}

/// Subtle press feedback for icon buttons.
struct PressableButtonStyle: ButtonStyle {
    var pressScale: CGFloat = 0.92

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressScale : 1.0)
            .opacity(configuration.isPressed ? 0.8 : 1.0)
            .animation(AppAnimation.press, value: configuration.isPressed)
    }
}

/// Filter chips (category pickers).
struct ChipButtonStyle: ButtonStyle {
    var isSelected: Bool

    #if os(macOS)
    @State private var isHovering = false
    #endif

    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        configuration.label
            // 12pt label + 6pt vertical padding keeps the chip ~28pt tall
            // (Apple Music convention). 6 is a deliberate
            // 2pt nudge inside a small control, not a scale step — do not
            // force it to Spacing.small (8) or the chip grows past ~30pt.
            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
            .padding(.horizontal, Theme.Spacing.control)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(
                    isSelected
                        ? AnyShapeStyle(Theme.accent)
                        : AnyShapeStyle(isHovering ? Theme.Surface.hairlineStrong : Theme.Surface.wash)
                )
            )
            .foregroundStyle(isSelected ? Theme.onAccent : .primary)
            .overlay(Capsule().strokeBorder(
                isSelected ? Color.white.opacity(0.25) : Theme.Surface.hairline,
                lineWidth: 0.5))
            .shadow(color: isSelected ? Theme.accent.opacity(0.28) : .clear,
                    radius: 8, x: 0, y: 3)
            .scaleEffect(configuration.isPressed ? 0.95 : (isHovering ? 1.03 : 1.0))
            .animation(AppAnimation.spring, value: configuration.isPressed)
            .animation(AppAnimation.spring, value: isHovering)
            .onHover { isHovering = $0 }
        #else
        configuration.label
            // Same ~28pt chip height as the macOS branch (see note above).
            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
            .padding(.horizontal, Theme.Spacing.control)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(
                    isSelected
                        ? AnyShapeStyle(Theme.accent)
                        : AnyShapeStyle(Theme.Surface.wash)
                )
            )
            .foregroundStyle(isSelected ? Theme.onAccent : .primary)
            .overlay(Capsule().strokeBorder(
                isSelected ? Color.white.opacity(0.25) : Theme.Surface.hairline,
                lineWidth: 0.5))
            .shadow(color: isSelected ? Theme.accent.opacity(0.28) : .clear,
                    radius: 8, x: 0, y: 3)
            .minTouchTarget()
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
            .animation(AppAnimation.spring, value: configuration.isPressed)
        #endif
    }
}

/// Filter chips, enlarged opt-in variant (round 3): 15pt label +
/// 8pt vertical padding keeps the chip ~36pt tall. Home region chips
/// and Explore category chips use this; the shared ChipButtonStyle
/// default (12pt) stays untouched everywhere else.
struct LargeChipButtonStyle: ButtonStyle {
    var isSelected: Bool

    #if os(macOS)
    @State private var isHovering = false
    #endif

    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        configuration.label
            .font(.system(size: 15, weight: isSelected ? .semibold : .medium))
            .padding(.horizontal, Theme.Spacing.control)
            .padding(.vertical, 8)
            .background(
                Capsule().fill(
                    isSelected
                        ? AnyShapeStyle(Theme.accent)
                        : AnyShapeStyle(isHovering ? Theme.Surface.hairlineStrong : Theme.Surface.wash)
                )
            )
            .foregroundStyle(isSelected ? Theme.onAccent : .primary)
            .overlay(Capsule().strokeBorder(
                isSelected ? Color.white.opacity(0.25) : Theme.Surface.hairline,
                lineWidth: 0.5))
            .shadow(color: isSelected ? Theme.accent.opacity(0.28) : .clear,
                    radius: 8, x: 0, y: 3)
            .scaleEffect(configuration.isPressed ? 0.95 : (isHovering ? 1.03 : 1.0))
            .animation(AppAnimation.spring, value: configuration.isPressed)
            .animation(AppAnimation.spring, value: isHovering)
            .onHover { isHovering = $0 }
        #else
        configuration.label
            // Same ~36pt chip height as the macOS branch (see note above).
            .font(.system(size: 15, weight: isSelected ? .semibold : .medium))
            .padding(.horizontal, Theme.Spacing.control)
            .padding(.vertical, 8)
            .background(
                Capsule().fill(
                    isSelected
                        ? AnyShapeStyle(Theme.accent)
                        : AnyShapeStyle(Theme.Surface.wash)
                )
            )
            .foregroundStyle(isSelected ? Theme.onAccent : .primary)
            .overlay(Capsule().strokeBorder(
                isSelected ? Color.white.opacity(0.25) : Theme.Surface.hairline,
                lineWidth: 0.5))
            .shadow(color: isSelected ? Theme.accent.opacity(0.28) : .clear,
                    radius: 8, x: 0, y: 3)
            .minTouchTarget()
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
            .animation(AppAnimation.spring, value: configuration.isPressed)
        #endif
    }
}

/// The one primary button: white 15pt semibold label on the accent
/// gradient in a capsule, with the elevated shadow. FM's start /
/// login buttons and the home login prompt used to spell this out
/// (or fall back to the system's rounded-rectangle prominent style)
/// in three different shapes.
struct PrimaryCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, Theme.Spacing.group)
            .padding(.vertical, Theme.Spacing.control)
            .background(Theme.accentGradient, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5))
            .themeShadow(Theme.Shadow.accent)
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.9 : 1.0)
            .animation(AppAnimation.press, value: configuration.isPressed)
    }
}

/// The small capsule buttons in list headers (导入 / 最近播放 /
/// 下载任务 / 播放全部 / 随机播放 …): caption label, one stated
/// height (`Layout.capsuleButtonHeight`) and one horizontal
/// padding, in three fills — quiet wash, accent gradient, and
/// white-on-accent for the summary card. Call sites used to spell
/// padding 6 or 8 vertically, so capsules in one row stepped.
struct SmallCapsuleButtonStyle: ButtonStyle {
    enum Fill {
        case quiet
        case accent
        case onAccent
        case onAccentQuiet
    }
    var fill: Fill = .quiet

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typography.caption.weight(fill == .quiet ? .medium : .semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(foreground)
            .padding(.horizontal, Theme.Spacing.control)
            .frame(height: Theme.Layout.capsuleButtonHeight)
            .background(background, in: Capsule())
            .overlay(Capsule().strokeBorder(stroke, lineWidth: 0.5))
            .themeShadow(shadow)
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.9 : 1.0)
            .animation(AppAnimation.press, value: configuration.isPressed)
    }

    private var foreground: Color {
        switch fill {
        case .quiet: return .primary
        case .accent: return Theme.onAccent
        case .onAccentQuiet: return .white
        case .onAccent: return Theme.accentText
        }
    }

    private var background: AnyShapeStyle {
        switch fill {
        case .quiet: return AnyShapeStyle(Theme.Surface.wash)
        case .accent: return AnyShapeStyle(Theme.accentGradient)
        case .onAccent: return AnyShapeStyle(Color.white)
        case .onAccentQuiet: return AnyShapeStyle(Theme.OnDarkSelection.restingFill)
        }
    }

    private var stroke: AnyShapeStyle {
        switch fill {
        case .quiet: return AnyShapeStyle(Theme.Surface.glassRim)
        case .accent, .onAccent: return AnyShapeStyle(Color.white.opacity(0.28))
        case .onAccentQuiet: return AnyShapeStyle(Theme.OnDarkSelection.stroke)
        }
    }

    /// Quiet capsules lift on the cover shadow, accent ones glow;
    /// the on-accent pair already sits on a coloured card.
    private var shadow: Theme.Shadow.Level {
        switch fill {
        case .quiet: return Theme.Shadow.cover
        case .accent: return Theme.Shadow.accent
        case .onAccent, .onAccentQuiet:
            return Theme.Shadow.Level(color: .clear, radius: 0, x: 0, y: 0)
        }
    }
}

extension ButtonStyle where Self == SmallCapsuleButtonStyle {
    static func smallCapsule(_ fill: SmallCapsuleButtonStyle.Fill = .quiet) -> SmallCapsuleButtonStyle {
        SmallCapsuleButtonStyle(fill: fill)
    }
}

extension ButtonStyle where Self == PrimaryCapsuleButtonStyle {
    static var primaryCapsule: PrimaryCapsuleButtonStyle { PrimaryCapsuleButtonStyle() }
}

extension ButtonStyle where Self == InteractiveCardStyle {
    static var interactiveCard: InteractiveCardStyle { InteractiveCardStyle() }
}

extension ButtonStyle where Self == InteractiveRowStyle {
    static var interactiveRow: InteractiveRowStyle { InteractiveRowStyle() }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
}

extension ButtonStyle where Self == ChipButtonStyle {
    static func chip(isSelected: Bool) -> ChipButtonStyle { ChipButtonStyle(isSelected: isSelected) }
}

extension ButtonStyle where Self == LargeChipButtonStyle {
    static func largeChip(isSelected: Bool) -> LargeChipButtonStyle { LargeChipButtonStyle(isSelected: isSelected) }
}
