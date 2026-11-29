import AppKit
import Combine
import CoreText
import QuartzCore
import RecorderCore
import ScreenCaptureKit
import SwiftUI

/// 三场景（显示器 / 窗口 / 区域）共享的唯一视觉 Token 来源，确保遮罩、
/// 细腻实线边框、外影和底部提示胶囊位置像素级统一。
enum CaptureSelectionStyle {
    static let dimmingAlpha: CGFloat = 0.36
    static let recordingDimmingAlpha: CGFloat = 0.42
    static let selectionBorderWidth: CGFloat = 2
    static let selectionBorderNSColor = NSColor(calibratedWhite: 1, alpha: 0.92)
    static let recordingBorderNSColor = RecorderStyle.switchTintNSColor
    static let recordingCornerLength: CGFloat = 18
    static let recordingCornerLineWidth: CGFloat = 2
    static let borderShadowNSColor = NSColor(calibratedWhite: 0, alpha: 0.28)
    static let borderShadowRadius: CGFloat = 3
    static let hintBottomPadding: CGFloat = 72
    static let hintCapsuleHeight: CGFloat = 42
    static let hintCapsuleCornerRadius: CGFloat = 21
    static let hintActionHeight: CGFloat = 26
    static let hintActionCornerRadius: CGFloat = 13
    static let hintCapsuleInset: CGFloat = 8
    static let hintActionSpacing: CGFloat = 5

    /// 录制角标画在选区外侧，既不吃掉 1px 画面边缘，也能在贴近屏幕边缘时夹紧保留可见 L 角。
    static func recordingOuterFrame(
        for targetRect: CGRect,
        in bounds: CGRect,
        strokeWidth: CGFloat
    ) -> CGRect {
        let outset = strokeWidth / 2 + 1.5
        let ideal = targetRect.insetBy(dx: -outset, dy: -outset)
        let safeMargin = max(strokeWidth / 2 + 1, 2)
        let safeBounds = bounds.insetBy(dx: safeMargin, dy: safeMargin)
        guard !safeBounds.isEmpty, !safeBounds.isNull else { return targetRect }
        let minX = max(ideal.minX, safeBounds.minX)
        let minY = max(ideal.minY, safeBounds.minY)
        let maxX = min(ideal.maxX, safeBounds.maxX)
        let maxY = min(ideal.maxY, safeBounds.maxY)
        guard maxX - minX >= 4, maxY - minY >= 4 else { return targetRect }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func cornerBracketPath(
        around rect: CGRect,
        preferredLength: CGFloat = recordingCornerLength
    ) -> CGPath {
        let arm = min(preferredLength, max(6, min(rect.width, rect.height) * 0.25))
        let path = CGMutablePath()
        // 左下
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + arm))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + arm, y: rect.minY))
        // 右下
        path.move(to: CGPoint(x: rect.maxX - arm, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + arm))
        // 左上
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY - arm))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + arm, y: rect.maxY))
        // 右上
        path.move(to: CGPoint(x: rect.maxX - arm, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - arm))
        return path
    }

    /// 区域录制共享蒙版：选区内部完全透明，外侧压暗 + 单层洁白四角 L 型标识（其余边缘不画线框）。
    static func drawRecordingOverlay(
        in bounds: CGRect,
        targetRect: CGRect?,
        context: CGContext
    ) {
        context.setFillColor(NSColor.black.withAlphaComponent(recordingDimmingAlpha).cgColor)
        context.fill(bounds)
        guard let targetRect, targetRect.width >= 2, targetRect.height >= 2 else { return }
        context.clear(targetRect)

        let frameRect = recordingOuterFrame(
            for: targetRect,
            in: bounds,
            strokeWidth: recordingCornerLineWidth
        )
        strokeCornerBrackets(around: frameRect, in: context)
    }

    static func displayRecordingCornerFrame(in bounds: CGRect) -> CGRect {
        let inset: CGFloat = 5
        guard bounds.width > inset * 2 + 12, bounds.height > inset * 2 + 12 else { return bounds }
        return bounds.insetBy(dx: inset, dy: inset)
    }

    /// 整屏录制提示：不遮罩任何屏幕，仅在被录制显示器四角贴边展示细绿 L 型标识。
    static func drawDisplayRecordingOverlay(in bounds: CGRect, context: CGContext) {
        context.clear(bounds)
        strokeCornerBrackets(
            around: displayRecordingCornerFrame(in: bounds),
            in: context,
            preferredLength: 22,
            shadowColor: NSColor(calibratedWhite: 0, alpha: 0.35),
            shadowBlur: 3
        )
    }

    private static func strokeCornerBrackets(
        around rect: CGRect,
        in context: CGContext,
        preferredLength: CGFloat = recordingCornerLength,
        shadowColor: NSColor = borderShadowNSColor,
        shadowBlur: CGFloat = borderShadowRadius
    ) {
        let brackets = cornerBracketPath(around: rect, preferredLength: preferredLength)
        context.saveGState()
        context.setShadow(offset: .zero, blur: shadowBlur, color: shadowColor.cgColor)
        context.setLineCap(.square)
        context.setLineJoin(.miter)
        context.setStrokeColor(recordingBorderNSColor.cgColor)
        context.setLineWidth(recordingCornerLineWidth)
        context.addPath(brackets)
        context.strokePath()
        context.restoreGState()
    }
}

enum CaptureSpotlightHintIcon {
    case mode(CaptureSource)
    case appIcon(NSImage)
}

/// 显示器/窗口提示胶囊右侧“ESC 取消”区域的透明原生点击宿主，复用 SelectionNativeButton 的悬停与按下反馈。
final class CaptureSpotlightCancelButton: CaptureSelectionNativeButton {
    var onCancel: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        title = ""
        isBordered = false
        focusRingType = .none
        target = self
        action = #selector(triggerCancel)
        setAccessibilityIdentifier("capture.spotlight.cancel")
        refreshLanguage()
    }

    func refreshLanguage() {
        setAccessibilityLabel(appLocalized("取消"))
        setAccessibilityHelp(appLocalized("按 Esc 取消"))
    }

    override func layout() {
        layer?.cornerRadius = bounds.height / 2
        layer?.cornerCurve = .continuous
        super.layout()
    }

    override func resetCursorRects() {
        discardCursorRects()
        addCursorRect(bounds, cursor: .arrow)
    }

    @objc private func triggerCancel() {
        onCancel?()
    }
}

private struct CaptureSpotlightCancelTarget: NSViewRepresentable {
    let onCancel: () -> Void

    func makeNSView(context: Context) -> CaptureSpotlightCancelButton {
        let button = CaptureSpotlightCancelButton()
        button.onCancel = onCancel
        return button
    }

    func updateNSView(_ nsView: CaptureSpotlightCancelButton, context: Context) {
        nsView.onCancel = onCancel
        nsView.refreshLanguage()
    }
}

/// 显示器与窗口选择态共用的底部极简毛玻璃提示胶囊。
struct CaptureSpotlightHintCapsule: View {
    let icon: CaptureSpotlightHintIcon
    let title: String
    var detail: String? = nil
    var actionText: String? = "单击录制"
    var onCancel: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    switch icon {
                    case let .mode(source):
                        RecorderModeGlyph(mode: source, size: 15)
                            .foregroundStyle(RecorderStyle.ink)
                    case let .appIcon(image):
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 17, height: 17)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    Text(title)
                        .font(.appUI(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 260, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                    if let detail, !detail.isEmpty {
                        Text(verbatim: detail)
                            .font(.system(size: 11.5, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(RecorderStyle.muted)
                    }
                }
                if let actionText, !actionText.isEmpty {
                    Rectangle()
                        .fill(RecorderStyle.line)
                        .frame(width: 1, height: 14)
                    Text(appLocalized(actionText))
                        .font(.appUI(size: 12.5, weight: .semibold))
                        .foregroundStyle(RecorderStyle.muted)
                }
            }
            if let onCancel {
                HStack(spacing: 4) {
                    Text(appLocalized("取消"))
                        .font(.appUI(size: 12, weight: .medium))
                        .foregroundStyle(RecorderStyle.ink)
                    Text("ESC")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(RecorderStyle.ink.opacity(0.55))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 10)
                .frame(height: CaptureSelectionStyle.hintActionHeight)
                .background(
                    RecorderStyle.chrome.opacity(0.065),
                    in: Capsule()
                )
                .overlay {
                    CaptureSpotlightCancelTarget(onCancel: onCancel)
                }
            } else {
                HStack(spacing: 4) {
                    Text(appLocalized("取消"))
                        .font(.appUI(size: 12, weight: .medium))
                        .foregroundStyle(RecorderStyle.muted)
                    RecorderKeyHint(key: "ESC")
                }
            }
        }
        .padding(.leading, 15)
        .padding(.trailing, onCancel == nil ? 15 : CaptureSelectionStyle.hintCapsuleInset)
        .frame(height: CaptureSelectionStyle.hintCapsuleHeight)
        .foregroundStyle(RecorderStyle.ink)
        .fixedSize()
        .recorderSurface(radius: CaptureSelectionStyle.hintCapsuleCornerRadius, castsShadow: true)
    }
}

// Whatever is being framed for capture is outlined in plain white: it reads on
// any content and leaves colour to the take itself.
let captureSelectionAccent = RecorderStyle.ink
let captureSelectionAccentNSColor = CaptureSelectionStyle.selectionBorderNSColor

// AppKit-drawn capture controls match the recorder's night glass. Their cards
// are nearly opaque so arbitrary desktop content cannot reduce label contrast;
// desktop dimming is a separate overlay.
let captureSelectionInkNSColor = RecorderStyle.inkNSColor
let captureSelectionSurfaceNSColor = RecorderStyle.baseNSColor
let captureSelectionRaisedNSColor = RecorderStyle.chromeNSColor.withAlphaComponent(0.1)
/// The fill of the action that starts a take.
let captureSelectionPlatinumNSColor = NSColor(calibratedRed: 1.0, green: 0.27, blue: 0.23, alpha: 1)

/// AppKit-backed capture selectors cannot use SwiftUI ButtonStyle, but they
/// should still share the same short hover lift and pressed settle as the
/// display/device selectors. Subclasses keep ownership of their materials;
/// this base class adds a transient shade within the existing button bounds.
class CaptureSelectionNativeButton: NSButton {
    private var interactionTrackingArea: NSTrackingArea?
    private let interactionShadeLayer = CAShapeLayer()
    private let keyboardFocusLayer = CAShapeLayer()
    private var keyboardFocusObservation: AnyCancellable?
    private var tracksKeyboardFocus = false
    private var hasNativeFocus = false
    private(set) var isPointerInside = false

    var captureKeyboardFocusColor = RecorderStyle.chromeNSColor.withAlphaComponent(0.62) {
        didSet { updateCaptureKeyboardFocusAppearance() }
    }
    var captureKeyboardFocusLineWidth: CGFloat = 1.5 {
        didSet { updateCaptureInteractionShape() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureCaptureInteraction()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureCaptureInteraction()
    }

    private func configureCaptureInteraction() {
        wantsLayer = true
        interactionShadeLayer.fillColor = NSColor.clear.cgColor
        interactionShadeLayer.zPosition = 1
        layer?.addSublayer(interactionShadeLayer)
        keyboardFocusLayer.fillColor = NSColor.clear.cgColor
        keyboardFocusLayer.zPosition = 2
        keyboardFocusLayer.opacity = 0
        layer?.addSublayer(keyboardFocusLayer)
        // @Published emits before its stored value changes; use the emitted
        // value so a pointer click clears the cue even if focus stays here.
        keyboardFocusObservation = AppKeyboardFocusVisibility.shared.$isVisible.sink { [weak self] visible in
            self?.updateCaptureKeyboardFocusAppearance(navigationIsVisible: visible)
        }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(captureKeyboardWindowStateDidChange(_:)),
                name: name, object: nil
            )
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(captureAccessibilityDisplayOptionsDidChange(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
    }

    override var isEnabled: Bool {
        didSet {
            updateCaptureInteractionAppearance()
            updateCaptureKeyboardFocusTracking()
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateCaptureKeyboardFocusTracking()
        refreshCapturePointerState()
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            hasNativeFocus = true
            updateCaptureKeyboardFocusAppearance()
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted {
            hasNativeFocus = false
            updateCaptureKeyboardFocusAppearance()
        }
        return accepted
    }

    // Native selectors share the existing discrete input observer. Disabled
    // retirement controls release it before their window fades out.
    private func updateCaptureKeyboardFocusTracking() {
        let shouldTrack = window != nil && isEnabled
        if tracksKeyboardFocus != shouldTrack {
            tracksKeyboardFocus = shouldTrack
            if shouldTrack { AppKeyboardFocusVisibility.shared.acquire() }
            else { AppKeyboardFocusVisibility.shared.release() }
        }
        updateCaptureKeyboardFocusAppearance()
    }

    @objc private func captureKeyboardWindowStateDidChange(_ notification: Notification) {
        guard let changedWindow = notification.object as? NSWindow, changedWindow === window else { return }
        updateCaptureKeyboardFocusAppearance()
    }

    private func updateCaptureKeyboardFocusAppearance(navigationIsVisible: Bool? = nil) {
        let visible = isEnabled && hasNativeFocus && window?.isKeyWindow == true
            && (navigationIsVisible ?? AppKeyboardFocusVisibility.shared.isVisible)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        keyboardFocusLayer.strokeColor = captureKeyboardFocusColor.cgColor
        keyboardFocusLayer.opacity = visible ? 1 : 0
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            updateCaptureKeyboardFocusAppearance()
            updateCaptureInteractionAppearance()
        }
    }

    override func layout() {
        super.layout()
        updateCaptureInteractionShape()
    }

    private func updateCaptureInteractionShape() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        interactionShadeLayer.frame = bounds
        interactionShadeLayer.path = CGPath(roundedRect: bounds,
            cornerWidth: layer?.cornerRadius ?? 0, cornerHeight: layer?.cornerRadius ?? 0,
            transform: nil)
        let inset = captureKeyboardFocusLineWidth / 2
        let radius = max(0, (layer?.cornerRadius ?? 0) - inset)
        keyboardFocusLayer.frame = bounds
        keyboardFocusLayer.lineWidth = captureKeyboardFocusLineWidth
        keyboardFocusLayer.path = bounds.width > inset * 2 && bounds.height > inset * 2
            ? CGPath(roundedRect: bounds.insetBy(dx: inset, dy: inset),
                     cornerWidth: radius, cornerHeight: radius, transform: nil)
            : nil
        CATransaction.commit()
    }

    @objc private func captureAccessibilityDisplayOptionsDidChange(_ notification: Notification) {
        updateCaptureInteractionAppearance()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let interactionTrackingArea {
            removeTrackingArea(interactionTrackingArea)
        }
        let trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(trackingArea)
        interactionTrackingArea = trackingArea
        refreshCapturePointerState()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        refreshSiblingPointerStates()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        refreshSiblingPointerStates()
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        refreshSiblingPointerStates()
        updateCaptureInteractionAppearance()
    }

    /// Moving a toolbar can move a tracking area away from a stationary
    /// pointer without delivering mouseExited. Read geometry after placement,
    /// and reconcile siblings on native input instead of retaining old events.
    func refreshCapturePointerState() {
        let hovering: Bool
        if isEnabled, !isHiddenOrHasHiddenAncestor, let window,
           window.isVisible, !window.ignoresMouseEvents {
            let point = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            let radius = layer?.cornerRadius ?? 0
            hovering = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).contains(point)
        } else {
            hovering = false
        }
        guard isPointerInside != hovering else { return }
        isPointerInside = hovering
        updateCaptureInteractionAppearance()
    }

    private func refreshSiblingPointerStates() {
        guard let superview else {
            refreshCapturePointerState()
            return
        }
        for case let button as CaptureSelectionNativeButton in superview.subviews {
            button.refreshCapturePointerState()
        }
    }

    func captureInteractionDidChange(hovering: Bool, pressed: Bool) {}

    private func updateCaptureInteractionAppearance() {
        let isInteractive = isEnabled
        let pressed = isInteractive && isHighlighted
        let hovering = isInteractive && isPointerInside
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let scale: CGFloat = !isInteractive || reduceMotion
            ? 1
            : pressed ? 0.985
            : hovering ? 1.008 : 1
        let targetTransform = CATransform3DMakeScale(scale, scale, 1)
        let targetShade = RecorderStyle.chromeNSColor.withAlphaComponent(pressed ? 0.1 : hovering ? 0.05 : 0).cgColor
        let currentTransform = layer?.presentation()?.transform ?? layer?.transform ?? CATransform3DIdentity
        let currentShade = interactionShadeLayer.presentation()?.fillColor ?? interactionShadeLayer.fillColor
        let duration = pressed ? 0.09 : 0.15

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.transform = targetTransform
        interactionShadeLayer.fillColor = targetShade
        CATransaction.commit()
        updateCaptureInteractionShape()

        if reduceMotion {
            layer?.removeAnimation(forKey: "capture-button-press")
            interactionShadeLayer.removeAnimation(forKey: "capture-button-shade")
        } else {
            let motion = CABasicAnimation(keyPath: "transform")
            motion.fromValue = NSValue(caTransform3D: currentTransform)
            motion.toValue = NSValue(caTransform3D: targetTransform)
            motion.duration = duration
            motion.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer?.add(motion, forKey: "capture-button-press")
            let shade = CABasicAnimation(keyPath: "fillColor")
            shade.fromValue = currentShade
            shade.toValue = targetShade
            shade.duration = duration
            shade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            interactionShadeLayer.add(shade, forKey: "capture-button-shade")
        }
        captureInteractionDidChange(hovering: hovering, pressed: pressed)
    }
}

struct CaptureSelectionCardSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.recorderSurface(radius: 24, castsShadow: true)
    }
}

/// Starting a take is the one red action in every source picker.
struct CaptureSelectionPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        return configuration.label.foregroundStyle(.white)
            .background(RecorderStyle.recording.opacity(pressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 12))
            .appKeyboardFocus(in: RoundedRectangle(cornerRadius: 12), color: RecorderStyle.chrome.opacity(0.65))
            .modifier(RecorderPressFeedback(isPressed: pressed, cornerRadius: 12))
            .opacity(isEnabled ? 1 : 0.4)
    }
}

struct CaptureSelectionSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        return configuration.label.foregroundStyle(RecorderStyle.ink)
            .background(RecorderStyle.well, in: RoundedRectangle(cornerRadius: 12))
            .appKeyboardFocus(in: RoundedRectangle(cornerRadius: 12), color: RecorderStyle.chrome.opacity(0.65))
            .modifier(RecorderPressFeedback(isPressed: pressed, cornerRadius: 12))
    }
}

extension View {
    func captureSelectionCardSurface() -> some View {
        modifier(CaptureSelectionCardSurface())
    }
}
