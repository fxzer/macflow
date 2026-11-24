import AppKit
import SwiftUI

// MARK: - Settings palette
// Settings is built from the recorder's own parts: one solid island, quiet
// glyphs, a recessed track with a raised thumb, and the same springs.

enum SettingsTheme {
    static let canvasBackground = Color(nsColor: RecorderStyle.canvasNSColor)
    /// The single raised surface for settings groups on the window canvas.
    static let cardBackground = Color(nsColor: RecorderStyle.adaptive(
        .white,
        NSColor(calibratedRed: 0.105, green: 0.108, blue: 0.118, alpha: 1)))
    static let cardBorder = Color(nsColor: RecorderStyle.adaptive(
        .black.withAlphaComponent(0.065),
        .white.withAlphaComponent(0.085)))
    static let cardShadow = Color(nsColor: RecorderStyle.adaptive(
        .black.withAlphaComponent(0.045),
        .black.withAlphaComponent(0.24)))
    static let divider = Color(nsColor: RecorderStyle.adaptive(
        .black.withAlphaComponent(0.06),
        .white.withAlphaComponent(0.08)))
    static let textPrimary = RecorderStyle.ink
    static let textSecondary = RecorderStyle.muted
    static let textFaint = RecorderStyle.faint
    /// A recessed channel for navigation tabs, choices, and menus.
    static let navTrack = Color(nsColor: RecorderStyle.adaptive(
        .black.withAlphaComponent(0.055),
        .white.withAlphaComponent(0.075)))
    static let track = RecorderStyle.chrome.opacity(0.065)
    /// The raised thumb inside a track: paper on Aqua, a lit slab on Dark Aqua.
    static let thumb = Color(nsColor: RecorderStyle.adaptive(.white, .white.withAlphaComponent(0.15)))
    static let thumbShadow = Color(nsColor: RecorderStyle.adaptive(
        .black.withAlphaComponent(0.10), .black.withAlphaComponent(0.32)))
    static let hover = RecorderStyle.chrome.opacity(0.04)
    static let mint = RecorderStyle.switchTint
    static let recording = RecorderStyle.destructiveInk
    static let amber = RecorderStyle.amberInk
}

enum SettingsMotion {
    static var reduces: Bool { RecorderMotion.reduces }
    static var springMorph: Animation? { RecorderMotion.settle }
    static var springSnappy: Animation? { RecorderMotion.quick }
    static var quick: Animation { .easeOut(duration: 0.16) }
}

enum SettingsLayout {
    static let windowWidth: CGFloat = 560
    static let pageHorizontalPadding: CGFloat = 20
    static let pageWidth: CGFloat = windowWidth - pageHorizontalPadding * 2
    static let cardRadius: CGFloat = 14
    static let rowPaddingHorizontal: CGFloat = 14
}

// MARK: - Page parts

/// A small caption above a settings group.
struct SettingsCaption: View {
    let key: String
    var isFirst = false
    init(_ key: String, isFirst: Bool = false) {
        self.key = key
        self.isFirst = isFirst
    }
    var body: some View {
        Text(appLocalized(key))
            .font(.appUI(size: 11.5, weight: .medium))
            .foregroundStyle(SettingsTheme.textFaint)
            .padding(.leading, 6)
            .padding(.top, isFirst ? 2 : 14)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .consoleReveal()
    }
}

/// The single grouped surface sitting directly on the settings window canvas.
struct SettingsGroup<Content: View>: View {
    var tint: Color? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SettingsLayout.cardRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipShape(shape)
        .background {
            shape
                .fill(tint.map { $0.opacity(0.08) } ?? SettingsTheme.cardBackground)
                .shadow(color: tint == nil ? SettingsTheme.cardShadow : .clear, radius: 2.5, y: 1)
        }
        .overlay {
            shape
                .strokeBorder(tint.map { $0.opacity(0.24) } ?? SettingsTheme.cardBorder, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .consoleReveal()
    }
}

/// Subtle 1 pt separator between rows inside the same `SettingsGroup` so lines
/// stay visually consistent across every vertical coordinate without subpixel drop-out.
struct SettingsDivider: View {
    var inset: CGFloat = SettingsLayout.rowPaddingHorizontal

    var body: some View {
        Rectangle()
            .fill(SettingsTheme.divider)
            .frame(height: 1)
            .padding(.horizontal, inset)
    }
}

// MARK: - Page container

/// Hosts each settings page directly on the window canvas without a nested
/// glass island shell, reports exact content height to the window spring, and
/// keeps scroll indicators hidden so legacy macOS scrollbars never appear.
struct SettingsPageContainer<Content: View>: View {
    let pageID: AppSettingsSection
    let maxHeight: CGFloat
    var onHeightChange: (CGFloat) -> Void = { _ in }
    @ViewBuilder let content: () -> Content
    @State private var contentHeight: CGFloat = 0
    private static var topAnchor: String { "settings.page.top" }

    var body: some View {
        let height = min(contentHeight, maxHeight)
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 0).id(Self.topAnchor)
                    ZStack(alignment: .top) {
                        content()
                            .padding(.horizontal, SettingsLayout.pageHorizontalPadding)
                            .padding(.top, 2)
                            .padding(.bottom, 18)
                            .frame(maxWidth: .infinity, alignment: .top)
                            .fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { measured in
                                guard measured > 0 else { return }
                                if contentHeight == 0 {
                                    var initial = Transaction(animation: nil)
                                    initial.disablesAnimations = true
                                    withTransaction(initial) { contentHeight = measured }
                                } else {
                                    contentHeight = measured
                                }
                            }
                            .coordinateSpace(name: EditorConsole.scrollSpace)
                            .environment(\.consoleReveal, true)
                            .consolePageArrival()
                            .id(pageID)
                            .transition(.consolePage)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .frame(height: max(height, 1))
            .opacity(contentHeight == 0 ? 0 : 1)
            .onChange(of: pageID) { _, _ in proxy.scrollTo(Self.topAnchor, anchor: .top) }
            .onChange(of: height, initial: true) { _, value in
                if value > 0 { onHeightChange(value) }
            }
        }
    }
}

/// The navigation label arrives with the selection and steps aside quickly.
private struct SettingsLabelPhase: ViewModifier {
    let hidden: Bool
    func body(content: Content) -> some View {
        content
            .opacity(hidden ? 0 : 1)
            .scaleEffect(hidden ? 0.86 : 1, anchor: .leading)
            .blur(radius: hidden ? 4 : 0)
    }
}

extension AnyTransition {
    static var settingsLabel: AnyTransition {
        guard !RecorderMotion.reduces else { return .opacity }
        return .asymmetric(
            insertion: .modifier(active: SettingsLabelPhase(hidden: true), identity: SettingsLabelPhase(hidden: false))
                .animation(.easeOut(duration: 0.24).delay(0.06)),
            removal: .opacity.animation(.easeIn(duration: 0.08))
        )
    }
}

// MARK: - Ringing bell

/// The notification bell swings when the sample plays and dims when the
/// sound is off, matching the input glyphs' on/off language.
struct SettingsRingingBell: View {
    let ringing: Bool
    let enabled: Bool
    var size: CGFloat = 18

    var body: some View {
        AppLineIcon(kind: .bell, size: size)
            .foregroundStyle(enabled ? SettingsTheme.textSecondary : SettingsTheme.textFaint)
            .keyframeAnimator(initialValue: 0.0, trigger: ringing) { view, angle in
                view.rotationEffect(.degrees(RecorderMotion.reduces ? 0 : angle), anchor: .top)
            } keyframes: { _ in
                if ringing {
                    CubicKeyframe(16, duration: 0.08)
                    CubicKeyframe(-13, duration: 0.12)
                    CubicKeyframe(9, duration: 0.12)
                    CubicKeyframe(-5, duration: 0.12)
                    SpringKeyframe(0, duration: 0.3, spring: Spring(duration: 0.3, bounce: 0.2))
                } else {
                    CubicKeyframe(0, duration: 0.01)
                }
            }
            .animation(RecorderMotion.fade, value: enabled)
            .accessibilityHidden(true)
    }
}

// MARK: - Sound preview

/// A round play action. While the sample sounds, a ring opens outward the
/// way the microphone ring opens with live input.
struct SettingsSoundPreviewButton: View {
    let isPlaying: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            AppLineIcon(kind: .speaker, size: 14)
                .foregroundStyle(isPlaying ? SettingsTheme.mint : SettingsTheme.textPrimary)
                .modifier(SettingsActivationFeedback(trigger: isPlaying ? 1 : 0))
        }
        .buttonStyle(SettingsCircleButtonStyle())
        .overlay {
            SettingsRipple(active: isPlaying)
                .allowsHitTesting(false)
        }
        .help(appLocalized("试听"))
        .accessibilityLabel(appLocalized("试听导出完成提示音"))
    }
}

private struct SettingsRipple: View {
    let active: Bool
    var body: some View {
        Circle()
            .strokeBorder(SettingsTheme.mint, lineWidth: 1.5)
            .frame(width: 30, height: 30)
            .keyframeAnimator(initialValue: RippleFrame(), trigger: active) { view, frame in
                view.scaleEffect(frame.scale).opacity(frame.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    CubicKeyframe(1, duration: 0.01)
                    CubicKeyframe(active && !RecorderMotion.reduces ? 1.6 : 1, duration: 0.7)
                }
                KeyframeTrack(\.opacity) {
                    CubicKeyframe(active ? 0.8 : 0, duration: 0.01)
                    CubicKeyframe(0, duration: 0.7)
                }
            }
            .accessibilityHidden(true)
    }

    struct RippleFrame {
        var scale: CGFloat = 1
        var opacity: Double = 0
    }
}

// MARK: - Toggle

/// A green-when-live switch. While held, the knob stretches toward the side
/// it is about to travel to, then settles on the recorder spring.
struct SettingsToggle: View {
    @Binding var isOn: Bool
    var accessibilityLabel: String = ""
    var accessibilityHint: String = ""

    var body: some View {
        Toggle(appLocalized(accessibilityLabel), isOn: $isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(RecorderStyle.switchTint)
            .accessibilityLabel(appLocalized(accessibilityLabel))
            .accessibilityHint(appLocalized(accessibilityHint))
    }
}

// MARK: - Pill Button Style

struct SettingsPillButtonStyle: ButtonStyle {
    var prominent = false
    var compact = false

    func makeBody(configuration: Configuration) -> Pill {
        Pill(configuration: configuration, prominent: prominent, compact: compact)
    }

    struct Pill: View {
        let configuration: Configuration
        let prominent: Bool
        let compact: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovered = false

        var body: some View {
            let pressed = configuration.isPressed && isEnabled
            configuration.label
                .font(.appUI(size: 12, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(prominent ? RecorderStyle.onPrimary : SettingsTheme.textPrimary)
                .padding(.horizontal, compact ? 11 : 14)
                .frame(height: compact ? 26 : 30)
                .background(background(pressed: pressed), in: Capsule(style: .continuous))
                .contentShape(Capsule(style: .continuous))
                .appKeyboardFocus(in: Capsule(style: .continuous))
                .scaleEffect(pressed && !SettingsMotion.reduces ? 0.95 : 1)
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { hovered = $0 }
                .animation(SettingsMotion.springSnappy, value: pressed)
                .animation(SettingsMotion.quick, value: hovered)
        }

        private func background(pressed: Bool) -> Color {
            if prominent {
                return RecorderStyle.primaryFill.opacity(pressed ? 0.8 : hovered ? 0.92 : 0.98)
            }
            return RecorderStyle.chrome.opacity(pressed ? 0.15 : hovered && isEnabled ? 0.11 : 0.07)
        }
    }
}

/// A round glyph action that sits beside pill buttons, e.g. reveal in Finder.
struct SettingsCircleButtonStyle: ButtonStyle {
    var size: CGFloat = 30

    func makeBody(configuration: Configuration) -> Body {
        Body(configuration: configuration, size: size)
    }

    struct Body: View {
        let configuration: Configuration
        let size: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovered = false

        var body: some View {
            let pressed = configuration.isPressed && isEnabled
            configuration.label
                .foregroundStyle(hovered ? SettingsTheme.textPrimary : SettingsTheme.textSecondary)
                .frame(width: size, height: size)
                .background(RecorderStyle.chrome.opacity(pressed ? 0.15 : hovered ? 0.11 : 0.07), in: Circle())
                .contentShape(Circle())
                .appKeyboardFocus(in: Circle())
                .scaleEffect(pressed && !SettingsMotion.reduces ? 0.9 : 1)
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { hovered = $0 }
                .animation(SettingsMotion.springSnappy, value: pressed)
                .animation(SettingsMotion.quick, value: hovered)
        }
    }
}

struct SettingsPressStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> Body {
        Body(configuration: configuration, scale: scale)
    }

    struct Body: View {
        let configuration: Configuration
        let scale: CGFloat
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed && isEnabled && !SettingsMotion.reduces ? scale : 1)
                .opacity(isEnabled ? 1 : 0.45)
                .animation(SettingsMotion.springSnappy, value: configuration.isPressed)
        }
    }
}

// MARK: - Selection and press motion

/// Playback-state feedback for the sound preview action. Choice controls use
/// the native press tracking below instead of this activation-only response.
struct SettingsActivationFeedback: ViewModifier {
    let trigger: Int
    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat(1), trigger: trigger) { view, scale in
            view.scaleEffect(RecorderMotion.reduces ? 1 : scale)
        } keyframes: { _ in
            CubicKeyframe(0.90, duration: 0.08)
            SpringKeyframe(1, duration: 0.32, spring: Spring(duration: 0.32, bounce: 0.18))
        }
    }
}

/// One persistent thumb moves between stable hit targets. AppStorage
/// updates get an explicit animation rather than depending on the transaction
/// that happened to deliver the preference notification.
private struct SettingsSelectionTrack: View {
    let index: Int
    let count: Int
    var spacing: CGFloat = 2
    var radius: CGFloat = 20

    var body: some View {
        GeometryReader { geometry in
            let width = max(0, (geometry.size.width - CGFloat(count - 1) * spacing) / CGFloat(max(1, count)))
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(SettingsTheme.thumb)
                .shadow(color: SettingsTheme.thumbShadow, radius: 3, y: 1)
                .frame(width: width)
                .offset(x: CGFloat(index) * (width + spacing))
                .animation(RecorderMotion.settle, value: index)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct SettingsSegmented<Value: Hashable & Identifiable>: View {
    let options: [Value]
    @Binding var selection: Value
    let label: (Value) -> String
    var help: (Value) -> String = { _ in "" }
    var icon: (Value) -> AppLineIcon.Kind? = { _ in nil }
    var controlHeight: CGFloat = 30
    @State private var hovered: Value?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = option == selection
                AppChoiceButton(isSelected: isSelected) {
                    selection = option
                } label: {
                    HStack(spacing: 5) {
                        if let glyph = icon(option) {
                            AppLineIcon(kind: glyph, size: 14)
                                .modifier(AppChoiceIconFeedback())
                        }
                        Text(label(option))
                            .font(.appUI(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .modifier(AppChoiceContentFeedback())
                    .foregroundStyle(isSelected ? SettingsTheme.textPrimary
                                     : hovered == option ? SettingsTheme.textPrimary.opacity(0.8) : SettingsTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: controlHeight)
                    .contentShape(Capsule())
                }
                .onHover { inside in
                    if inside { hovered = option }
                    else if hovered == option { hovered = nil }
                }
                .accessibilityLabel(label(option))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help(help(option))
            }
        }
        .background {
            SettingsSelectionTrack(
                index: options.firstIndex(of: selection) ?? 0,
                count: options.count,
                radius: controlHeight / 2
            )
        }
        .padding(3)
        .background(SettingsTheme.track, in: Capsule())
        .animation(RecorderMotion.fade, value: hovered)
        .animation(RecorderMotion.fade, value: selection)
    }
}
