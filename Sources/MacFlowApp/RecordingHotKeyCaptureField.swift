import AppKit
import Carbon
import SwiftUI

struct RecordingHotKeyCaptureField: NSViewRepresentable {
    let shortcut: RecordingHotKeyShortcut
    let onCapture: (RecordingHotKeyShortcut) -> Bool

    func makeNSView(context: Context) -> RecordingHotKeyCaptureNativeView {
        let view = RecordingHotKeyCaptureNativeView(frame: .zero)
        view.update(shortcut: shortcut, onCapture: onCapture)
        return view
    }

    func updateNSView(_ view: RecordingHotKeyCaptureNativeView, context: Context) {
        view.update(shortcut: shortcut, onCapture: onCapture)
    }
}

final class RecordingHotKeyCaptureNativeView: NSView {
    private var shortcut = RecordingHotKeyShortcut.standard
    private var onCapture: ((RecordingHotKeyShortcut) -> Bool)?
    private(set) var validationError: String?
    private var isCapturing = false {
        didSet { needsDisplay = true }
    }

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 17
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = RecorderStyle.chromeNSColor.withAlphaComponent(0.07).cgColor
        setAccessibilityRole(.button)
        setAccessibilityLabel(appLocalized("全局录制快捷键"))
        setAccessibilityHelp(appLocalized("点击后按下带修饰键的组合；按 Esc 取消录入。"))
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    func update(
        shortcut: RecordingHotKeyShortcut,
        onCapture: @escaping (RecordingHotKeyShortcut) -> Bool
    ) {
        self.shortcut = shortcut
        self.onCapture = onCapture
        setAccessibilityValue(shortcut.displayName)
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = RecorderStyle.chromeNSColor.withAlphaComponent(0.07).cgColor
            layer?.borderColor = RecorderStyle.inkNSColor.withAlphaComponent(0.28).cgColor
        }
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }

    override func becomeFirstResponder() -> Bool {
        clearValidationError()
        isCapturing = true
        RecordingHotKeyStatus.shared.beginShortcutCapture()
        return true
    }

    override func resignFirstResponder() -> Bool {
        isCapturing = false
        clearValidationError()
        RecordingHotKeyStatus.shared.endShortcutCapture()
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

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        layer?.borderWidth = isCapturing ? 1 : 0
        layer?.borderColor = RecorderStyle.inkNSColor.withAlphaComponent(0.28).cgColor
        let title = isCapturing ? appLocalized("按下快捷键…") : shortcut.displayName
        let color = RecorderStyle.inkNSColor.withAlphaComponent(isCapturing ? 0.48 : 1)
        let text = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: color,
            ]
        )
        let size = text.size()
        text.draw(at: CGPoint(x: (bounds.width - size.width) / 2,
                              y: (bounds.height - size.height) / 2 + (validationError == nil ? 0 : 6)))
        if let validationError {
            let error = NSAttributedString(string: validationError, attributes: [
                .font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.systemRed
            ])
            error.draw(at: CGPoint(x: max(2, (bounds.width - error.size().width) / 2), y: 1))
        }
    }

    private func clearValidationError() {
        validationError = nil
        setAccessibilityHelp(appLocalized("点击后按下带修饰键的组合；按 Esc 取消录入。"))
        needsDisplay = true
    }

    private func showValidationError(_ message: String) {
        validationError = appLocalized(message)
        setAccessibilityHelp(validationError)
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
