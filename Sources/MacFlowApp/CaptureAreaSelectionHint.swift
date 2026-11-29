import AppKit
import CoreText

/// 区域选择底部胶囊左侧的信息提示视图（与显示器/窗口胶囊共享图形比例与字体规范）。
final class EscapeHintContentView: NSView {
    private let glyphSize: CGFloat = 15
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

    private func makeTitleLine(for scale: CGFloat) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(
            string: appLocalized(showsStartShortcut ? "回车录制" : "拖动选择"),
            attributes: [
                .font: NSFont.systemFont(ofSize: 13 * scale, weight: .semibold),
                .foregroundColor: captureSelectionInkNSColor,
            ]
        ))
    }

    private func metrics(for line: CTLine) -> (width: CGFloat, ascent: CGFloat, descent: CGFloat) {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        return (width, ascent, descent)
    }

    func preferredWidth(for scale: CGFloat) -> CGFloat {
        let line = makeTitleLine(for: scale)
        let titleWidth = metrics(for: line).width
        return ceil(16 * scale + glyphSize * scale + 7 * scale + titleWidth + 12 * scale)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let scale = interfaceScale
        let iconDimension = glyphSize * scale
        let leadingPad = 16 * scale
        let glyphRect = CGRect(
            x: leadingPad,
            y: floor((bounds.height - iconDimension) / 2),
            width: iconDimension,
            height: iconDimension
        )
        drawAreaGlyph(in: glyphRect, context: context, scale: scale)

        let line = makeTitleLine(for: scale)
        let info = metrics(for: line)
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(
            x: leadingPad + iconDimension + 7 * scale,
            y: floor(bounds.midY - (info.ascent + info.descent) / 2 + info.descent)
        )
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private func drawAreaGlyph(in rect: CGRect, context: CGContext, scale: CGFloat) {
        let u = rect.width / 18
        let insetRect = rect.insetBy(dx: 2 * u, dy: 2 * u)
        let arm = 4.4 * u
        let cornerRadius = 2.4 * u
        let path = CGMutablePath()
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: insetRect.minX, y: insetRect.minY), 1, 1),
            (CGPoint(x: insetRect.maxX, y: insetRect.minY), -1, 1),
            (CGPoint(x: insetRect.maxX, y: insetRect.maxY), -1, -1),
            (CGPoint(x: insetRect.minX, y: insetRect.maxY), 1, -1),
        ]
        for (corner, dx, dy) in corners {
            let start = CGPoint(x: corner.x, y: corner.y + arm * dy)
            let end = CGPoint(x: corner.x + arm * dx, y: corner.y)
            path.move(to: start)
            path.addArc(tangent1End: corner, tangent2End: end, radius: cornerRadius)
            path.addLine(to: end)
        }
        context.saveGState()
        context.setStrokeColor(captureSelectionInkNSColor.cgColor)
        context.setLineWidth(rect.width / 11)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
    }
}

/// 底部提示胶囊共用的等高实体浅灰药丸按钮（如 `[ 恢复上次 R ]`、`[ 取消 ESC ]`）。
final class AreaHintPillButton: CaptureSelectionNativeButton {
    private let localizationKey: String
    private let keyLegend: String
    private let titleLabel = MousePassthroughLabel("")
    private let keyLabel = MousePassthroughLabel("")
    private var layoutScale: CGFloat = 1

    init(
        titleKey: String,
        keyLegend: String,
        accessibilityID: String,
        helpKey: String,
        target: AnyObject?,
        action: Selector?
    ) {
        localizationKey = titleKey
        self.keyLegend = keyLegend
        super.init(frame: .zero)
        self.title = ""
        self.target = target
        self.action = action
        isBordered = false
        focusRingType = .none
        wantsLayer = true
        layer?.cornerCurve = .continuous
        captureKeyboardFocusColor = RecorderStyle.chromeNSColor.withAlphaComponent(0.65)
        setAccessibilityIdentifier(accessibilityID)
        setAccessibilityHelp(appLocalized(helpKey))

        keyLabel.stringValue = keyLegend
        addSubview(titleLabel)
        addSubview(keyLabel)
        applyFonts(scale: 1)
        refreshLanguage()
        updateAppearance(hovering: false, pressed: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func refreshLanguage() {
        let localizedTitle = appLocalized(localizationKey)
        titleLabel.stringValue = localizedTitle
        setAccessibilityLabel(localizedTitle)
        updateAppearance(hovering: isPointerInside, pressed: isHighlighted)
        needsLayout = true
    }

    func updateScale(_ scale: CGFloat) {
        layoutScale = scale
        captureKeyboardFocusLineWidth = 1.5 * scale
        applyFonts(scale: scale)
        needsLayout = true
    }

    func preferredWidth(for scale: CGFloat) -> CGFloat {
        if layoutScale != scale {
            applyFonts(scale: scale)
        }
        let titleWidth = ceil((titleLabel.cell?.cellSize ?? titleLabel.intrinsicContentSize).width)
        let keyWidth = ceil((keyLabel.cell?.cellSize ?? keyLabel.intrinsicContentSize).width)
        return ceil(12 * scale) + titleWidth + ceil(5 * scale) + keyWidth + ceil(12 * scale)
    }

    private func applyFonts(scale: CGFloat) {
        titleLabel.font = .systemFont(ofSize: 12.5 * scale, weight: .semibold)
        let baseFont = NSFont.systemFont(ofSize: 10.5 * scale, weight: .semibold)
        let roundedDescriptor = baseFont.fontDescriptor.withDesign(.rounded) ?? baseFont.fontDescriptor
        keyLabel.font = NSFont(descriptor: roundedDescriptor, size: 10.5 * scale) ?? baseFont
    }

    override func captureInteractionDidChange(hovering: Bool, pressed: Bool) {
        updateAppearance(hovering: hovering, pressed: pressed)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance(hovering: isPointerInside, pressed: isHighlighted)
    }

    private func updateAppearance(hovering: Bool, pressed: Bool) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let ink = NSColor(cgColor: captureSelectionInkNSColor.cgColor) ?? .white
            titleLabel.textColor = ink
            keyLabel.textColor = ink.withAlphaComponent(0.58)
            layer?.backgroundColor = (pressed
                ? RecorderStyle.chromeNSColor.withAlphaComponent(0.18)
                : hovering ? RecorderStyle.chromeNSColor.withAlphaComponent(0.12)
                : RecorderStyle.selectionNSColor).cgColor
        }
    }

    override func layout() {
        layer?.cornerRadius = bounds.height / 2
        layer?.cornerCurve = .continuous
        super.layout()
        guard bounds.width > 0, bounds.height > 0 else {
            titleLabel.frame = .zero
            keyLabel.frame = .zero
            return
        }
        let titleSize = titleLabel.cell?.cellSize ?? titleLabel.intrinsicContentSize
        let keySize = keyLabel.cell?.cellSize ?? keyLabel.intrinsicContentSize
        let titleWidth = ceil(titleSize.width)
        let keyWidth = ceil(keySize.width)
        let titleHeight = min(bounds.height, ceil(titleSize.height))
        let keyHeight = min(bounds.height, ceil(keySize.height))
        let gap = 5 * layoutScale
        let startX = floor((bounds.width - titleWidth - gap - keyWidth) / 2)
        titleLabel.frame = CGRect(
            x: startX,
            y: floor(bounds.midY - titleHeight / 2),
            width: titleWidth,
            height: titleHeight
        )
        keyLabel.frame = CGRect(
            x: startX + titleWidth + gap,
            y: floor(bounds.midY - keyHeight / 2),
            width: keyWidth,
            height: keyHeight
        )
    }

    override func resetCursorRects() {
        discardCursorRects()
        addCursorRect(bounds, cursor: .arrow)
    }
}
