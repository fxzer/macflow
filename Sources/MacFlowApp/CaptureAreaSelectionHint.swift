import AppKit
import CoreText

private enum AreaHintTextRenderer {
    static func makeLine(_ string: String, font: NSFont, color: NSColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(
            string: string,
            attributes: [
                .font: font,
                .foregroundColor: color,
            ]
        ))
    }

    static func metrics(_ line: CTLine) -> (width: CGFloat, ascent: CGFloat, descent: CGFloat) {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        return (width, ascent, descent)
    }

    static func draw(_ line: CTLine, centeredIn rect: CGRect, context: CGContext) {
        let info = metrics(line)
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(
            x: floor(rect.midX - info.width / 2),
            y: floor(rect.midY - (info.ascent + info.descent) / 2 + info.descent)
        )
        CTLineDraw(line, context)
        context.restoreGState()
    }
}

final class EscapeHintContentView: NSView {
    var showsStartShortcut = false {
        didSet { if showsStartShortcut != oldValue { refreshLanguage() } }
    }
    var interfaceScale: CGFloat = 1 {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        refreshLanguage()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func refreshLanguage() {
        setAccessibilityLabel(appLocalized(showsStartShortcut ? "回车录制" : "拖动选择"))
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func lines(for scale: CGFloat) -> (title: CTLine, dot: CTLine) {
        (
            AreaHintTextRenderer.makeLine(
                appLocalized(showsStartShortcut ? "回车录制" : "拖动选择"),
                font: .systemFont(ofSize: 12.5 * scale, weight: .semibold),
                color: captureSelectionInkNSColor
            ),
            AreaHintTextRenderer.makeLine(
                "·",
                font: .systemFont(ofSize: 12.5 * scale, weight: .medium),
                color: captureSelectionInkNSColor.withAlphaComponent(0.32)
            )
        )
    }

    func preferredWidth(for scale: CGFloat) -> CGFloat {
        let content = lines(for: scale)
        let titleWidth = AreaHintTextRenderer.metrics(content.title).width
        let dotWidth = AreaHintTextRenderer.metrics(content.dot).width
        return ceil(16 * scale + titleWidth + 6 * scale + dotWidth + 2 * scale)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let content = lines(for: interfaceScale)
        let titleWidth = AreaHintTextRenderer.metrics(content.title).width
        let dotWidth = AreaHintTextRenderer.metrics(content.dot).width
        let leadingPad = 16 * interfaceScale
        let gap = 6 * interfaceScale
        AreaHintTextRenderer.draw(
            content.title,
            centeredIn: CGRect(x: leadingPad, y: 0, width: titleWidth, height: bounds.height),
            context: context
        )
        AreaHintTextRenderer.draw(
            content.dot,
            centeredIn: CGRect(x: leadingPad + titleWidth + gap, y: 0, width: dotWidth, height: bounds.height),
            context: context
        )
    }
}

final class AreaEscapeCancelButton: CaptureSelectionNativeButton {
    private let keyLabel = MousePassthroughLabel("ESC")
    private let titleLabel = MousePassthroughLabel("")
    var interfaceScale: CGFloat = 1 {
        didSet {
            captureKeyboardFocusLineWidth = 1.5 * interfaceScale
            applyFonts(scale: interfaceScale)
            needsLayout = true
        }
    }

    init(target: AnyObject?, action: Selector?) {
        super.init(frame: .zero)
        self.title = ""
        self.target = target
        self.action = action
        isBordered = false
        focusRingType = .none
        captureKeyboardFocusColor = RecorderStyle.chromeNSColor.withAlphaComponent(0.65)
        setAccessibilityIdentifier("capture.area.escape-cancel")
        addSubview(keyLabel)
        addSubview(titleLabel)
        applyFonts(scale: 1)
        updateLabelColors()
        refreshLanguage()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func refreshLanguage() {
        let cancelText = appLocalized("取消")
        titleLabel.stringValue = cancelText
        setAccessibilityLabel(cancelText)
        setAccessibilityHelp(appLocalized("按 Esc 取消"))
        needsLayout = true
    }

    private func applyFonts(scale: CGFloat) {
        let baseFont = NSFont.systemFont(ofSize: 10.5 * scale, weight: .semibold)
        let roundedDescriptor = baseFont.fontDescriptor.withDesign(.rounded) ?? baseFont.fontDescriptor
        keyLabel.font = NSFont(descriptor: roundedDescriptor, size: 10.5 * scale) ?? baseFont
        titleLabel.font = .systemFont(ofSize: 12 * scale, weight: .medium)
    }

    private func updateLabelColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let ink = NSColor(cgColor: captureSelectionInkNSColor.cgColor) ?? .white
            keyLabel.textColor = ink.withAlphaComponent(0.62)
            titleLabel.textColor = ink.withAlphaComponent(0.65)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLabelColors()
    }

    func preferredWidth(for scale: CGFloat) -> CGFloat {
        if interfaceScale != scale {
            applyFonts(scale: scale)
        }
        let keyWidth = ceil((keyLabel.cell?.cellSize ?? keyLabel.intrinsicContentSize).width)
        let titleWidth = ceil((titleLabel.cell?.cellSize ?? titleLabel.intrinsicContentSize).width)
        return keyWidth + ceil(4 * scale) + titleWidth + ceil(14 * scale)
    }

    override func layout() {
        layer?.cornerRadius = bounds.height / 2
        layer?.cornerCurve = .continuous
        super.layout()
        guard bounds.width > 0, bounds.height > 0 else {
            keyLabel.frame = .zero
            titleLabel.frame = .zero
            return
        }
        let keySize = keyLabel.cell?.cellSize ?? keyLabel.intrinsicContentSize
        let titleSize = titleLabel.cell?.cellSize ?? titleLabel.intrinsicContentSize
        let keyWidth = ceil(keySize.width)
        let titleWidth = ceil(titleSize.width)
        let keyHeight = min(bounds.height, ceil(keySize.height))
        let titleHeight = min(bounds.height, ceil(titleSize.height))
        let gap = 4 * interfaceScale
        let startX = floor((bounds.width - keyWidth - gap - titleWidth) / 2)
        keyLabel.frame = CGRect(
            x: startX,
            y: floor(bounds.midY - keyHeight / 2),
            width: keyWidth,
            height: keyHeight
        )
        titleLabel.frame = CGRect(
            x: startX + keyWidth + gap,
            y: floor(bounds.midY - titleHeight / 2),
            width: titleWidth,
            height: titleHeight
        )
    }

    override func resetCursorRects() {
        discardCursorRects()
        addCursorRect(bounds, cursor: .arrow)
    }
}
