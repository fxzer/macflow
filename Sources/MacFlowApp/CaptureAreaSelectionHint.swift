import AppKit
import CoreText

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
        setAccessibilityLabel(appLocalized(showsStartShortcut
            ? "按 Enter 开始录制，按 Esc 取消" : "在任意屏幕拖动选择录制区域，按 Esc 取消"))
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func lines(for scale: CGFloat) -> (title: CTLine, key: CTLine) {
        (makeLine(appLocalized(showsStartShortcut ? "按 Enter 开始录制" : "在任意屏幕拖动选择区域"),
                  font: .systemFont(ofSize: 13 * scale, weight: .semibold), color: captureSelectionInkNSColor),
         makeLine("esc", font: .systemFont(ofSize: 11 * scale, weight: .semibold),
                  color: captureSelectionInkNSColor.withAlphaComponent(0.56)))
    }

    func preferredWidth(for scale: CGFloat) -> CGFloat {
        let content = lines(for: scale)
        return ceil(lineMetrics(content.title).width + lineMetrics(content.key).width + 56 * scale)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let content = lines(for: interfaceScale)
        let titleWidth = lineMetrics(content.title).width
        let keyWidth = lineMetrics(content.key).width
        let gap = 12 * interfaceScale
        let startX = floor((bounds.width - titleWidth - keyWidth - gap) / 2)
        drawLine(content.title, centeredIn: CGRect(x: startX, y: 0, width: titleWidth, height: bounds.height), context: context)
        drawLine(content.key, centeredIn: CGRect(x: startX + titleWidth + gap, y: 0, width: keyWidth, height: bounds.height), context: context)
    }

    private func makeLine(_ string: String, font: NSFont, color: NSColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(
            string: string,
            attributes: [
                .font: font,
                .foregroundColor: color,
            ]
        ))
    }

    private func lineMetrics(_ line: CTLine) -> (width: CGFloat, ascent: CGFloat, descent: CGFloat) {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(
            line,
            &ascent,
            &descent,
            &leading
        ))
        return (width, ascent, descent)
    }

    private func drawLine(_ line: CTLine, centeredIn rect: CGRect, context: CGContext) {
        let metrics = lineMetrics(line)
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(
            x: floor(rect.midX - metrics.width / 2),
            y: floor(rect.midY - (metrics.ascent + metrics.descent) / 2 + metrics.descent)
        )
        CTLineDraw(line, context)
        context.restoreGState()
    }
}
