import AppKit
import RecorderCore

final class CaptureAreaSelectionWindow: NSPanel {
    var retiring = false
    override var canBecomeKey: Bool { !retiring }
    override var canBecomeMain: Bool { !retiring }
}

final class CaptureAreaRecordingOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class CaptureAreaRecordingOverlayView: NSView {
    private let selection: NormalizedRect

    init(frame frameRect: NSRect, selection: NormalizedRect) {
        self.selection = selection
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let selectedRect = CGRect(
            x: bounds.width * selection.x,
            y: bounds.height * (1 - selection.y - selection.height),
            width: bounds.width * selection.width,
            height: bounds.height * selection.height
        ).integral

        context.setFillColor(NSColor.black.withAlphaComponent(CaptureSelectionStyle.recordingDimmingAlpha).cgColor)
        context.fill(bounds)
        context.clear(selectedRect)

        let lineWidth = CaptureSelectionStyle.recordingBorderWidth
        let borderRect = selectedRect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        context.saveGState()
        context.setShadow(
            offset: .zero,
            blur: CaptureSelectionStyle.borderShadowRadius,
            color: CaptureSelectionStyle.borderShadowNSColor.cgColor
        )
        context.setStrokeColor(CaptureSelectionStyle.recordingBorderNSColor.cgColor)
        context.setLineWidth(lineWidth)
        context.stroke(borderRect)
        context.restoreGState()
    }
}
