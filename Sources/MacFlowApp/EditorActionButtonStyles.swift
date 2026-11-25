import SwiftUI

struct EditorInlineActionButtonStyle: ButtonStyle {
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
                .brightness(isHovered && isEnabled ? 0.08 : 0)
                .shadow(
                    color: EditorTheme.softShadow.opacity(isHovered && isEnabled ? 1 : 0),
                    radius: 4,
                    y: 2
                )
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

/// Destructive inspector actions stay visually quiet until the pointer is
/// nearby, but keep a full-height target instead of falling back to tiny
/// borderless macOS text.
struct EditorDestructiveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> Body {
        Body(configuration: configuration)
    }

    struct Body: View {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovered = false
        let configuration: Configuration

        var body: some View {
            // Same capsule as every other secondary action, tinted red. It is
            // a full-width target at the foot of a page, never bare red text.
            configuration.label
                .font(.appUI(size: 13, weight: .medium))
                .foregroundStyle(
                    RecorderStyle.destructiveInk.opacity(!isEnabled ? 0.4 : 1)
                )
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: EditorInterfaceHeight.compact)
                .background(
                    Capsule(style: .continuous)
                        .fill(
                            RecorderStyle.recording.opacity(
                                !isEnabled ? 0.03
                                    : configuration.isPressed ? 0.18
                                    : isHovered ? 0.12 : 0.07
                            )
                        )
                )
                .contentShape(Capsule(style: .continuous))
                .appKeyboardFocus(in: Capsule(style: .continuous))
                .scaleEffect(EditorControlFeedback.scale(pressed: configuration.isPressed, enabled: isEnabled, reduceMotion: reduceMotion))
                .onHover { isHovered = $0 }
                .animation(reduceMotion ? nil : SpringMotion.hover, value: isHovered)
                .animation(reduceMotion ? nil : SpringMotion.quick, value: configuration.isPressed)
        }
    }
}

/// Compact destructive icons used inside inspector rows. The glyph remains
/// small, while the pointer target and hover surface match nearby controls.
struct EditorDestructiveIconButtonStyle: ButtonStyle {
    var size: CGFloat = 28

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
                .font(.appUI(size: 11, weight: .semibold))
                .foregroundStyle(
                    Color.red.opacity(
                        !isEnabled ? 0.32
                            : isHovered ? 0.98 : 0.76
                    )
                )
                .frame(width: size, height: size)
                .background(
                    Circle()
                        .fill(
                            Color.red.opacity(
                                configuration.isPressed ? 0.16
                                    : isHovered && isEnabled ? 0.10 : 0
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

/// Visual preset cards lift on hover and settle under the pointer on press.
/// The card itself continues to own its selected border and preview artwork.
struct EditorThumbnailButtonStyle: ButtonStyle {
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
                .scaleEffect(EditorControlFeedback.scale(pressed: configuration.isPressed, enabled: isEnabled, reduceMotion: reduceMotion))
                .brightness(isHovered && isEnabled ? 0.025 : 0)
                .shadow(
                    color: EditorTheme.softShadow.opacity(isHovered && isEnabled ? 0.5 : 0),
                    radius: isHovered && isEnabled ? 8 : 2,
                    y: isHovered && isEnabled ? 4 : 1
                )
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .appKeyboardFocus(in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .opacity(isEnabled ? 1 : EditorControlFeedback.disabledOpacity)
                .onHover { hovering in
                    withAnimation(SpringMotion.hover) {
                        isHovered = hovering
                    }
                }
                .animation(reduceMotion ? nil : SpringMotion.quick, value: configuration.isPressed)
        }
    }
}

/// Small colour and material swatches get a crisp hover lift without gaining
/// another card surface around their own shape.
struct EditorSwatchButtonStyle: ButtonStyle {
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
                .scaleEffect(EditorControlFeedback.scale(pressed: configuration.isPressed, enabled: isEnabled, reduceMotion: reduceMotion))
                .shadow(
                    color: Color.black.opacity(isHovered && isEnabled ? 0.09 : 0),
                    radius: 4,
                    y: 2
                )
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : EditorControlFeedback.disabledOpacity)
                .onHover { hovering in
                    withAnimation(SpringMotion.hover) {
                        isHovered = hovering
                    }
                }
                .animation(reduceMotion ? nil : SpringMotion.quick, value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == EditorQuietButtonStyle {
    static var editorQuiet: EditorQuietButtonStyle { EditorQuietButtonStyle() }
}

extension ButtonStyle where Self == EditorPrimaryButtonStyle {
    static var editorPrimary: EditorPrimaryButtonStyle { EditorPrimaryButtonStyle() }
    static func editorPrimary(minHeight: CGFloat) -> EditorPrimaryButtonStyle {
        EditorPrimaryButtonStyle(minHeight: minHeight)
    }
}

extension ButtonStyle where Self == EditorGhostButtonStyle {
    static var editorGhost: EditorGhostButtonStyle { EditorGhostButtonStyle() }
}

extension ButtonStyle where Self == EditorToolbarPressButtonStyle {
    static var editorToolbarPress: EditorToolbarPressButtonStyle {
        EditorToolbarPressButtonStyle()
    }
}

extension ButtonStyle where Self == EditorDismissIconButtonStyle {
    static var editorDismissIcon: EditorDismissIconButtonStyle {
        EditorDismissIconButtonStyle()
    }

    static func editorDismissIcon(size: CGFloat) -> EditorDismissIconButtonStyle {
        EditorDismissIconButtonStyle(size: size)
    }
}

extension ButtonStyle where Self == EditorWarningButtonStyle {
    static var editorWarning: EditorWarningButtonStyle {
        EditorWarningButtonStyle()
    }
}

extension ButtonStyle where Self == EditorInlineActionButtonStyle {
    static var editorInlineAction: EditorInlineActionButtonStyle {
        EditorInlineActionButtonStyle()
    }
}

extension ButtonStyle where Self == EditorDestructiveButtonStyle {
    static var editorDestructive: EditorDestructiveButtonStyle {
        EditorDestructiveButtonStyle()
    }
}

extension ButtonStyle where Self == EditorDestructiveIconButtonStyle {
    static var editorDestructiveIcon: EditorDestructiveIconButtonStyle {
        EditorDestructiveIconButtonStyle()
    }
}

extension ButtonStyle where Self == EditorThumbnailButtonStyle {
    static var editorThumbnail: EditorThumbnailButtonStyle { EditorThumbnailButtonStyle() }
}

extension ButtonStyle where Self == EditorSwatchButtonStyle {
    static var editorSwatch: EditorSwatchButtonStyle { EditorSwatchButtonStyle() }
}
