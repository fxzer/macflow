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

        context.setFillColor(NSColor.black.withAlphaComponent(0.42).cgColor)
        context.fill(bounds)
        context.clear(selectedRect)

        let borderRect = selectedRect.insetBy(dx: 1.5, dy: 1.5)
        context.setStrokeColor(captureSelectionAccentNSColor.withAlphaComponent(0.96).cgColor)
        context.setLineWidth(3)
        context.stroke(borderRect)
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.82).cgColor)
        context.setLineWidth(1)
        context.setLineDash(phase: 0, lengths: [7, 7])
        context.stroke(borderRect)
    }
}
