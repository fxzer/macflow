import AppKit
import RecorderCore
import XCTest
@testable import MacFlowApp

@MainActor
final class Batch2AAreaSelectionTests: XCTestCase {
    func testOutsideClickAndSub24PixelDragPreservePreviousSelection() throws {
        let (window, view) = makeArea()
        defer { window.close() }
        let original = try XCTUnwrap(view.selectionRect)
        var invalidations = 0
        view.onSelectionChanged = { if $0 == nil { invalidations += 1 } }
        for movement: CGFloat in [0, 4, 23] {
            view.mouseDown(with: try event(.leftMouseDown, .init(x: 40, y: 700), in: window))
            XCTAssertEqual(view.selectionRect, original)
            view.mouseDragged(with: try event(.leftMouseDragged,
                .init(x: 40 + movement, y: 700 + movement), in: window))
            view.mouseUp(with: try event(.leftMouseUp,
                .init(x: 40 + movement, y: 700 + movement), in: window))
            XCTAssertEqual(view.selectionRect, original)
        }
        XCTAssertEqual(invalidations, 0)
    }

    func testValidReplacementCommitsAndReturningToTinyDragRestoresOriginal() throws {
        let (window, view) = makeArea()
        defer { window.close() }
        let original = try XCTUnwrap(view.selectionRect)
        view.mouseDown(with: try event(.leftMouseDown, .init(x: 40, y: 700), in: window))
        view.mouseDragged(with: try event(.leftMouseDragged, .init(x: 180, y: 600), in: window))
        XCTAssertNotEqual(view.selectionRect, original)
        view.mouseDragged(with: try event(.leftMouseDragged, .init(x: 41, y: 701), in: window))
        view.mouseUp(with: try event(.leftMouseUp, .init(x: 41, y: 701), in: window))
        XCTAssertEqual(view.selectionRect, original)
        view.mouseDown(with: try event(.leftMouseDown, .init(x: 40, y: 700), in: window))
        view.mouseDragged(with: try event(.leftMouseDragged, .init(x: 180, y: 600), in: window))
        view.mouseUp(with: try event(.leftMouseUp, .init(x: 180, y: 600), in: window))
        XCTAssertEqual(view.selectionRect, CGRect(x: 40, y: 600, width: 140, height: 100))
    }

    func testFreeRatioLockDrivesCornerAndWidthAndHeightEdits() throws {
        let (window, view) = makeArea()
        defer { window.close() }
        let original = try XCTUnwrap(view.selectionRect)
        let ratio = original.width / original.height
        XCTAssertEqual(view.selectedPreset, .free)
        view.toggleDimensionLink(nil)
        XCTAssertEqual(view.selectedAspectRatio, ratio)
        let resized = view.resizedRect(original, handle: .topRight,
            to: .init(x: original.maxX + 100, y: original.maxY + 100))
        XCTAssertEqual(resized.width / resized.height, ratio, accuracy: 0.01)
        let scale = max(window.backingScaleFactor, 1)
        edit(view.widthField, value: String(Int(320 * scale)), in: view, end: true)
        var rect = try XCTUnwrap(view.selectionRect)
        XCTAssertEqual(rect.width, 320, accuracy: 1)
        XCTAssertEqual(rect.width / rect.height, ratio, accuracy: 0.01)
        edit(view.heightField, value: String(Int(180 * scale)), in: view, end: true)
        rect = try XCTUnwrap(view.selectionRect)
        XCTAssertEqual(rect.height, 180, accuracy: 1)
        XCTAssertEqual(rect.width / rect.height, ratio, accuracy: 0.01)
        view.toggleDimensionLink(nil)
        XCTAssertNil(view.selectedAspectRatio)
        XCTAssertNil(view.lockedAspectRatio)
    }

    func testPresetChangeClearsFreeRatioLock() throws {
        let (window, view) = makeArea()
        defer { window.close() }
        view.toggleDimensionLink(nil)
        let button = AreaPresetButton(title: "1:1", symbolName: "square")
        button.tag = CaptureAreaSelectionView.AspectPreset.square.rawValue
        view.changeAspectPreset(button)
        XCTAssertEqual(view.selectedAspectRatio, 1)
        button.tag = CaptureAreaSelectionView.AspectPreset.free.rawValue
        view.changeAspectPreset(button)
        XCTAssertNil(view.selectedAspectRatio)
        XCTAssertFalse(view.dimensionLinkEnabled)
    }

    func testWidthAndHeightCommitWhenEditingEndsWithoutReturn() throws {
        let (window, view) = makeArea()
        defer { window.close() }
        XCTAssertTrue(view.widthField.delegate === view)
        XCTAssertTrue(view.heightField.delegate === view)
        let scale = max(window.backingScaleFactor, 1)
        edit(view.widthField, value: String(Int(360 * scale)), in: view, end: true)
        XCTAssertEqual(try XCTUnwrap(view.selectionRect).width, 360, accuracy: 1)
        edit(view.heightField, value: String(Int(280 * scale)), in: view, end: true)
        XCTAssertEqual(try XCTUnwrap(view.selectionRect).height, 280, accuracy: 1)
    }

    func testConfirmCommitsPendingDimensionsBeforeReportingCrop() throws {
        let (window, view) = makeArea()
        defer { window.close() }
        let scale = max(window.backingScaleFactor, 1)
        var completed: NormalizedRect?
        view.onComplete = { completed = $0 }
        edit(view.widthField, value: String(Int(480 * scale)), in: view, end: false)
        view.confirmCurrentSelection()
        XCTAssertEqual(try XCTUnwrap(completed).width, 0.48, accuracy: 0.001)
        edit(view.heightField, value: String(Int(240 * scale)), in: view, end: false)
        view.confirmCurrentSelection()
        XCTAssertEqual(try XCTUnwrap(completed).height, 0.3, accuracy: 0.001)
    }

    func testProgrammaticOrBlurredHeightEditCommitsInsteadOfRevertingOnOutsideClick() throws {
        let (window, view) = makeArea()
        defer { window.close() }
        let scale = max(window.backingScaleFactor, 1)
        let targetHeight = Int(400 * scale)

        // 1. 模拟 AX setValue（未触发 controlTextDidChange）后点击空白画布。
        view.heightField.stringValue = String(targetHeight)
        view.mouseDown(with: try event(.leftMouseDown, .init(x: 40, y: 700), in: window))
        view.mouseUp(with: try event(.leftMouseUp, .init(x: 40, y: 700), in: window))
        XCTAssertEqual(try XCTUnwrap(view.selectionRect).height, 400, accuracy: 1)
        XCTAssertEqual(view.heightField.stringValue, String(targetHeight))

        // 2. 模拟仅触发 BeginEditing（无 DidChange）后点击空白画布。
        let nextHeight = Int(320 * scale)
        view.heightField.stringValue = String(nextHeight)
        view.controlTextDidBeginEditing(Notification(name: NSControl.textDidBeginEditingNotification, object: view.heightField))
        view.mouseDown(with: try event(.leftMouseDown, .init(x: 40, y: 700), in: window))
        view.mouseUp(with: try event(.leftMouseUp, .init(x: 40, y: 700), in: window))
        XCTAssertEqual(try XCTUnwrap(view.selectionRect).height, 320, accuracy: 1)
        XCTAssertEqual(view.heightField.stringValue, String(nextHeight))
    }

    func testInvalidSizeInputShowsInlineFeedbackAndClearsWhenValid() throws {
        let (window, view) = makeArea()
        defer { window.close() }
        edit(view.widthField, value: "32", in: view, end: true)
        XCTAssertNotNil(view.sizeFeedbackMessage)
        XCTAssertFalse(view.sizeFeedbackCard.isHidden)
        XCTAssertTrue(view.sizeFeedbackMessage?.contains("64") == true)

        edit(view.widthField, value: "99999", in: view, end: false)
        view.applyManualSize(view.widthField)
        XCTAssertNotNil(view.sizeFeedbackMessage)
        XCTAssertTrue(view.sizeFeedbackMessage?.contains("×") == true)

        let scale = max(window.backingScaleFactor, 1)
        edit(view.widthField, value: String(Int(320 * scale)), in: view, end: true)
        XCTAssertNil(view.sizeFeedbackMessage)
        XCTAssertTrue(view.sizeFeedbackCard.isHidden)
    }

    func testActiveFieldEditorBlurCommitsOnBlankCanvasAndToolbarClick() throws {
        _ = NSApplication.shared
        let window = CaptureAreaSelectionWindow(
            contentRect: .init(x: -10_000, y: -10_000, width: 1000, height: 800),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = CaptureAreaSelectionView(frame: .init(x: 0, y: 0, width: 1000, height: 800))
        window.contentView = view
        _ = view.setInitialSelection(normalizedRect: .init(x: 0.2, y: 0.3, width: 0.4, height: 0.25))
        view.layoutSubtreeIfNeeded()
        let scale = max(window.backingScaleFactor, 1)
        let targetHeight = Int(400 * scale)

        XCTAssertTrue(window.makeFirstResponder(view.heightField))
        let editor = try XCTUnwrap(view.heightField.currentEditor() as? NSTextView)
        editor.string = String(targetHeight)
        view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: view.heightField))

        view.mouseDown(with: try event(.leftMouseDown, .init(x: 40, y: 700), in: window))
        view.mouseUp(with: try event(.leftMouseUp, .init(x: 40, y: 700), in: window))
        XCTAssertEqual(try XCTUnwrap(view.selectionRect).height, 400, accuracy: 1)
        XCTAssertEqual(view.heightField.stringValue, String(targetHeight))
        XCTAssertNil(view.heightField.currentEditor())

        // 2. 再次打开实时 field editor 改为 360 后，点击控制条内非输入/非按钮留白区（y=2）也应立即提交。
        let nextHeight = Int(360 * scale)
        XCTAssertTrue(window.makeFirstResponder(view.heightField))
        let nextEditor = try XCTUnwrap(view.heightField.currentEditor() as? NSTextView)
        nextEditor.string = String(nextHeight)
        view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: view.heightField))
        let controlCard = try XCTUnwrap(view.heightField.superview)
        let paddingPoint = controlCard.convert(CGPoint(x: controlCard.bounds.midX, y: 2), to: view)
        view.mouseDown(with: try event(.leftMouseDown, paddingPoint, in: window))
        view.mouseUp(with: try event(.leftMouseUp, paddingPoint, in: window))
        XCTAssertEqual(try XCTUnwrap(view.selectionRect).height, 360, accuracy: 1)
        XCTAssertEqual(view.heightField.stringValue, String(nextHeight))
        XCTAssertNil(view.heightField.currentEditor())
    }

    private func makeArea() -> (NSWindow, CaptureAreaSelectionView) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .init(x: -10_000, y: -10_000, width: 1000, height: 800),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = CaptureAreaSelectionView(frame: .init(x: 0, y: 0, width: 1000, height: 800))
        window.contentView = view
        _ = view.setInitialSelection(normalizedRect: .init(x: 0.2, y: 0.3, width: 0.4, height: 0.25))
        return (window, view)
    }

    private func edit(_ field: NSTextField, value: String, in view: CaptureAreaSelectionView, end: Bool) {
        field.stringValue = value
        view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        if end { view.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field)) }
    }

    private func event(_ type: NSEvent.EventType, _ point: CGPoint, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
}
