import SwiftUI

// MARK: - Button Styles

/// 次级动作与录制条同源：实心中性胶囊，悬停提亮，按压轻收。
struct EditorQuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> Body {
        Body(configuration: configuration)
    }

    struct Body: View {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.editorInsideTile) private var insideTile
        @State private var isHovered = false
        let configuration: Configuration

        var body: some View {
            configuration.label
                .font(.appUI(size: 13, weight: .medium))
                .foregroundStyle(
                    isEnabled
                        ? EditorTheme.primaryText
                        : Color.secondary
                )
                .padding(.horizontal, 10)
                .frame(minHeight: EditorInterfaceHeight.compact)
                .background(
                    Capsule(style: .continuous)
                        // Inside a tile the button is cut out of it in the
                        // panel tone; the state wash sits on top.
                        .fill(insideTile ? EditorTheme.panelSurface : .clear)
                        .overlay(Capsule(style: .continuous).fill(
                            EditorTheme.chrome(
                                !isEnabled ? 0.02
                                    : configuration.isPressed ? EditorStateWash.pressed
                                    : isHovered ? EditorStateWash.hover : (insideTile ? 0 : 0.06)
                            )
                        ))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(EditorTheme.chrome(isHovered && isEnabled ? 0.09 : 0.05), lineWidth: 0.5)
                        }
                )
                .contentShape(Capsule(style: .continuous))
                .appKeyboardFocus(in: Capsule(style: .continuous))
                .scaleEffect(EditorControlFeedback.scale(pressed: configuration.isPressed, enabled: isEnabled, reduceMotion: reduceMotion))
                .opacity(isEnabled ? 1 : EditorControlFeedback.disabledOpacity)
                .onHover { isHovered = $0 }
                .animation(reduceMotion ? nil : SpringMotion.hover, value: isHovered)
                .animation(reduceMotion ? nil : SpringMotion.quick, value: configuration.isPressed)
        }
    }
}

/// 主动作使用主题中的石墨色，与次级动作保持相同的边缘与按压节奏。
struct EditorPrimaryButtonStyle: ButtonStyle {
    var minHeight: CGFloat = EditorInterfaceHeight.selection

    func makeBody(configuration: Configuration) -> Body {
        Body(configuration: configuration, minHeight: minHeight)
    }

    /// 主按钮统一使用石墨黑（EditorTheme.platinumAccent），不变成整条亮色块。
    struct Body: View {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovered = false
        let configuration: Configuration
        let minHeight: CGFloat

        var body: some View {
            let fill = EditorTheme.platinumAccent
            let ink = EditorTheme.onAccent
            configuration.label
                .font(.appUI(size: 12, weight: .semibold))
                .foregroundStyle(ink)
                .padding(.horizontal, 13)
                .frame(minHeight: minHeight)
                .background(Capsule(style: .continuous).fill(fill))
                .overlay(
                    Capsule(style: .continuous)
                        .fill(EditorTheme.onAccent.opacity(
                            !isEnabled ? 0 : configuration.isPressed ? 0.18 : isHovered ? 0.12 : 0
                        ))
                        .allowsHitTesting(false)
                )
                .shadow(color: fill.opacity(isHovered && isEnabled ? 0.35 : 0), radius: 6, y: 2)
                .contentShape(Capsule(style: .continuous))
                .appKeyboardFocus(in: Capsule(style: .continuous), color: ink.opacity(0.65))
                .scaleEffect(EditorControlFeedback.scale(pressed: configuration.isPressed, enabled: isEnabled, reduceMotion: reduceMotion))
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { isHovered = $0 }
                .animation(reduceMotion ? nil : SpringMotion.hover, value: isHovered)
                .animation(reduceMotion ? nil : SpringMotion.quick, value: configuration.isPressed)
        }
    }
}

/// 低优先级按钮：默认透明，只在悬停或按压时出现表面。
struct EditorGhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> Body {
        Body(configuration: configuration)
    }

    struct Body: View {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovered = false
        let configuration: Configuration

        var body: some View {
            configuration.label
                .font(.appUI(size: 11, weight: .medium))
                .foregroundStyle(
                    isEnabled ? Color.primary.opacity(isHovered ? 1.0 : 0.82) : Color.secondary
                )
                .padding(.horizontal, 10)
                .frame(minHeight: EditorInterfaceHeight.compact)
                .background(
                    Capsule(style: .continuous)
                        .fill(
                            EditorTheme.chrome(
                                configuration.isPressed ? EditorStateWash.pressed
                                    : isHovered && isEnabled ? EditorStateWash.hover : 0
                            )
                        )
                )
                .contentShape(Capsule(style: .continuous))
                .appKeyboardFocus(in: Capsule(style: .continuous))
                .scaleEffect(EditorControlFeedback.scale(pressed: configuration.isPressed, enabled: isEnabled, reduceMotion: reduceMotion))
                .opacity(isEnabled ? 1 : EditorControlFeedback.disabledOpacity)
                .onHover { isHovered = $0 }
                .animation(reduceMotion ? nil : SpringMotion.hover, value: isHovered)
                .animation(reduceMotion ? nil : SpringMotion.quick, value: configuration.isPressed)
        }
    }
}

/// Shared hover and press feedback; the overlay never intercepts clicks.
/// The default radius clamps to a capsule: every free-standing button in the
/// editor is a capsule. Rows and cards pass their own radius explicitly.
struct EditorToolbarPressButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 999
    var cornerStyle: RoundedCornerStyle = .continuous
    var showsHover: Bool = true
    var isDestructive: Bool = false
    func makeBody(configuration: Configuration) -> Body {
        Body(configuration: configuration, cornerRadius: cornerRadius,
             cornerStyle: cornerStyle, showsHover: showsHover, isDestructive: isDestructive)
    }
    struct Body: View {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovered = false
        let configuration: Configuration
        let cornerRadius: CGFloat
        let cornerStyle: RoundedCornerStyle
        let showsHover: Bool
        let isDestructive: Bool
        var body: some View {
            let lit = isEnabled && hovered && showsHover
            let foregroundColor: Color = {
                guard isEnabled else { return EditorTheme.secondaryText.opacity(0.48) }
                if isDestructive && lit {
                    return Color(nsColor: .systemRed)
                }
                return EditorTheme.secondaryText
            }()
            let fillColor: Color = {
                guard isEnabled else { return .clear }
                if isDestructive {
                    if configuration.isPressed {
                        return Color(nsColor: .systemRed).opacity(0.20)
                    } else if lit {
                        return Color(nsColor: .systemRed).opacity(0.12)
                    }
                    return .clear
                }
                return EditorTheme.chrome(configuration.isPressed ? EditorStateWash.pressed : lit ? EditorStateWash.hover : 0)
            }()
            let strokeColor: Color = {
                guard isEnabled else { return .clear }
                if isDestructive {
                    return lit || configuration.isPressed ? Color(nsColor: .systemRed).opacity(0.24) : .clear
                }
                return EditorTheme.chrome(lit || configuration.isPressed ? 0.06 : 0)
            }()

            configuration.label
                .foregroundStyle(foregroundColor)
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: cornerStyle))
                .appKeyboardFocus(in: RoundedRectangle(cornerRadius: cornerRadius, style: cornerStyle))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: cornerStyle)
                        .fill(fillColor)
                        .overlay {
                            RoundedRectangle(cornerRadius: cornerRadius, style: cornerStyle)
                                .strokeBorder(strokeColor, lineWidth: 0.5)
                        }
                        .allowsHitTesting(false)
                }
                .scaleEffect(EditorControlFeedback.scale(pressed: configuration.isPressed, enabled: isEnabled, reduceMotion: reduceMotion))
                .opacity(isEnabled ? 1 : 0.48)
                .onHover { hovered = $0 }
                .animation(reduceMotion ? nil : SpringMotion.hover, value: hovered)
                .animation(reduceMotion ? nil : SpringMotion.quick, value: configuration.isPressed)
        }
    }
}

/// Icon-only dismiss controls use one neutral surface across sheets, banners
/// and lightweight reference panels. The style deliberately stays separate
/// from cancellation and destructive actions: it only removes the visible UI.
struct EditorDismissIconButtonStyle: ButtonStyle {
    var size: CGFloat = 30

    func makeBody(configuration: Configuration) -> Body {
        Body(configuration: configuration, size: size)
    }

    struct Body: View {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovered = false
        let configuration: Configuration
        let size: CGFloat

        var body: some View {
            configuration.label
                .foregroundStyle(
                    isEnabled
                        ? Color.primary.opacity(isHovered ? 0.96 : 0.68)
                        : Color.secondary.opacity(0.38)
                )
                .frame(width: size, height: size)
                .background(
                    Circle()
                        .fill(
                            EditorTheme.chrome(
                                !isEnabled ? 0.02
                                    : configuration.isPressed ? 0.14
                                    : isHovered ? 0.10 : 0.05
                            )
                        )
                )
                .contentShape(Circle())
                .appKeyboardFocus(in: Circle())
                .scaleEffect(EditorControlFeedback.scale(pressed: configuration.isPressed, enabled: isEnabled, reduceMotion: reduceMotion))
                .onHover { hovering in
                    withAnimation(SpringMotion.hover) {
                        isHovered = hovering
                    }
                }
                .animation(reduceMotion ? nil : SpringMotion.quick, value: configuration.isPressed)
        }
    }
}

/// Warning actions remain compact in editor chrome but must read as real
/// controls instead of coloured status text. This is intentionally not the
/// destructive style: activating it reveals recovery detail and changes no data.
struct EditorWarningButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> Body {
        Body(configuration: configuration)
    }

    struct Body: View {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovered = false
        let configuration: Configuration

        var body: some View {
            configuration.label
                .font(.appUI(size: 11, weight: .semibold))
                .foregroundStyle(
                    EditorTheme.amberAccent.opacity(
                        !isEnabled ? 0.38 : isHovered ? 1 : 0.88
                    )
                )
                .padding(.horizontal, 8)
                .frame(minHeight: 28)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            EditorTheme.amberAccent.opacity(
                                configuration.isPressed ? 0.18
                                    : isHovered && isEnabled ? 0.11 : 0.055
                            )
                        )
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(
                            EditorTheme.amberAccent.opacity(
                                isHovered && isEnabled ? 0.34 : 0.16
                            ),
                            lineWidth: 0.75
                        )
                }
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .appKeyboardFocus(in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .scaleEffect(EditorControlFeedback.scale(pressed: configuration.isPressed, enabled: isEnabled, reduceMotion: reduceMotion))
                .onHover { hovering in
                    withAnimation(SpringMotion.hover) {
                        isHovered = hovering
                    }
                }
                .animation(reduceMotion ? nil : SpringMotion.quick, value: configuration.isPressed)
        }
    }
}

/// Timeline junction controls already draw their own compact identity. This
/// style adds tactile hover/press feedback without adding another visible card
/// or changing the existing 28pt hit target.
