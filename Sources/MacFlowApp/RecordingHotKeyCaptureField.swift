import AppKit
import Carbon
import SwiftUI

struct RecordingHotKeyCaptureField: NSViewRepresentable {
    let shortcut: RecordingHotKeyShortcut
    let onCapture: (RecordingHotKeyShortcut) -> Bool
    var onCaptureStateChanged: ((Bool) -> Void)? = nil
    var onValidationErrorChanged: ((String?) -> Void)? = nil

    static func preferredWidth(for shortcut: RecordingHotKeyShortcut, isCapturing: Bool) -> CGFloat {
        let title = isCapturing ? appLocalized("按下快捷键…") : shortcut.displayName
        let measured = (title as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
        ]).width
        let padded = ceil(measured) + 32
        return isCapturing ? min(max(padded, 118), 168) : min(max(padded, 72), 140)
    }

    func makeNSView(context: Context) -> RecordingHotKeyCaptureNativeView {
        let view = RecordingHotKeyCaptureNativeView(frame: .zero)
        view.update(
            shortcut: shortcut,
            onCapture: onCapture,
            onCaptureStateChanged: onCaptureStateChanged,
            onValidationErrorChanged: onValidationErrorChanged
        )
        return view
    }

    func updateNSView(_ view: RecordingHotKeyCaptureNativeView, context: Context) {
        view.update(
            shortcut: shortcut,
            onCapture: onCapture,
            onCaptureStateChanged: onCaptureStateChanged,
            onValidationErrorChanged: onValidationErrorChanged
        )
    }
}

final class RecordingHotKeyCaptureNativeView: NSView {
    private var shortcut = RecordingHotKeyShortcut.standard
    private var onCapture: ((RecordingHotKeyShortcut) -> Bool)?
    private var onCaptureStateChanged: ((Bool) -> Void)?
    private var onValidationErrorChanged: ((String?) -> Void)?
    private var hoverTrackingArea: NSTrackingArea?
    private(set) var validationError: String?
    private var isHovered = false {
        didSet {
            guard oldValue != isHovered else { return }
            updateLayerAppearance()
        }
    }
    private var isCapturing = false {
        didSet {
            guard oldValue != isCapturing else { return }
            updateLayerAppearance()
            needsDisplay = true
        }
    }

    override var acceptsFirstResponder: Bool { true }

    override func isAccessibilityElement() -> Bool { true }

    override func accessibilityPerformPress() -> Bool {
        window?.makeFirstResponder(self)
        return true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 15
        layer?.cornerCurve = .continuous
        updateLayerAppearance()
        setAccessibilityRole(.button)
        setAccessibilityIdentifier("settings.recording.hotkey")
        setAccessibilityLabel(appLocalized("全局录制快捷键"))
        setAccessibilityHelp(appLocalized("点击后按下带修饰键的组合；按 Esc 取消录入。"))
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    func update(
        shortcut: RecordingHotKeyShortcut,
        onCapture: @escaping (RecordingHotKeyShortcut) -> Bool,
        onCaptureStateChanged: ((Bool) -> Void)? = nil,
        onValidationErrorChanged: ((String?) -> Void)? = nil
    ) {
        self.shortcut = shortcut
        self.onCapture = onCapture
        self.onCaptureStateChanged = onCaptureStateChanged
        self.onValidationErrorChanged = onValidationErrorChanged
        setAccessibilityValue(shortcut.displayName)
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLayerAppearance()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }

    override func becomeFirstResponder() -> Bool {
        clearValidationError()
        isCapturing = true
        RecordingHotKeyStatus.shared.beginShortcutCapture()
        onCaptureStateChanged?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        isCapturing = false
        clearValidationError()
        RecordingHotKeyStatus.shared.endShortcutCapture()
        onCaptureStateChanged?(false)
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isCapturing else { return false }
        capture(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard isCapturing else {
            super.keyDown(with: event)
            return
        }
        capture(event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard shortcut != .standard else { return nil }
        let menu = NSMenu()
        let resetItem = NSMenuItem(
            title: appLocalized("恢复 ⌥R 默认快捷键"),
            action: #selector(resetToStandardShortcut),
            keyEquivalent: ""
        )
        resetItem.target = self
        menu.addItem(resetItem)
        return menu
    }

    @objc private func resetToStandardShortcut() {
        guard onCapture?(.standard) == true else {
            showValidationError("快捷键冲突或注册失败，请重选")
            return
        }
        shortcut = .standard
        clearValidationError()
        window?.makeFirstResponder(nil)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let title = isCapturing ? appLocalized("按下快捷键…") : shortcut.displayName
        let color = RecorderStyle.inkNSColor.withAlphaComponent(isCapturing ? 0.56 : 1)
        let text = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: color,
            ]
        )
        let size = text.size()
        text.draw(at: CGPoint(
            x: (bounds.width - size.width) / 2,
            y: (bounds.height - size.height) / 2
        ))
    }

    private func updateLayerAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let fillAlpha: CGFloat = isCapturing ? 0.11 : (isHovered ? 0.11 : 0.07)
            layer?.backgroundColor = RecorderStyle.chromeNSColor.withAlphaComponent(fillAlpha).cgColor
            if isCapturing {
                layer?.borderWidth = 1.2
                layer?.borderColor = RecorderStyle.switchTintNSColor.withAlphaComponent(0.8).cgColor
            } else if isHovered {
                layer?.borderWidth = 0.5
                layer?.borderColor = RecorderStyle.inkNSColor.withAlphaComponent(0.16).cgColor
            } else {
                layer?.borderWidth = 0
                layer?.borderColor = nil
            }
        }
    }

    private func clearValidationError() {
        validationError = nil
        setAccessibilityHelp(appLocalized("点击后按下带修饰键的组合；按 Esc 取消录入。"))
        onValidationErrorChanged?(nil)
        needsDisplay = true
    }

    private func showValidationError(_ message: String) {
        let localized = appLocalized(message)
        validationError = localized
        setAccessibilityHelp(localized)
        onValidationErrorChanged?(localized)
        needsDisplay = true
    }

    private func capture(_ event: NSEvent) {
        guard event.keyCode != UInt16(kVK_Escape) else {
            window?.makeFirstResponder(nil)
            return
        }
        guard let candidate = RecordingHotKeyShortcut.captured(from: event) else {
            showValidationError("请使用带修饰键的组合")
            return
        }
        guard onCapture?(candidate) == true else {
            showValidationError("快捷键冲突或注册失败，请重选")
            return
        }
        shortcut = candidate
        clearValidationError()
        window?.makeFirstResponder(nil)
    }
}
