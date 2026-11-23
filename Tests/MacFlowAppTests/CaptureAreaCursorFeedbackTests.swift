import AppKit
import XCTest
@testable import MacFlowApp

@MainActor
final class CaptureAreaCursorFeedbackTests: XCTestCase {
    func testInteriorHoverUsesOpenHandAndMovingUsesClosedHand() throws {
        _ = NSApplication.shared
        let originalCursor = NSCursor.current
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 800, height: 600),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = CaptureAreaSelectionView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView = view
        defer { window.close(); originalCursor.set() }

        func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 100, y: 200)))
        view.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 500, y: 500)))
        view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 500, y: 500)))
        let tracking = try XCTUnwrap(view.trackingAreas.first(where: { $0.options.contains(.cursorUpdate) }))
        let owner = try XCTUnwrap(tracking.owner as? NSObject)
        func hover(_ point: CGPoint) throws {
            _ = owner.perform(#selector(NSResponder.cursorUpdate(with:)),
                with: try event(.mouseMoved, point))
        }

        let inside = CGPoint(x: 300, y: 350)
        try hover(inside)
        XCTAssertTrue(NSCursor.current === NSCursor.openHand)
        view.mouseDown(with: try event(.leftMouseDown, inside))
        try hover(inside)
        XCTAssertTrue(NSCursor.current === NSCursor.closedHand)
        view.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 320, y: 370)))
        view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 320, y: 370)))
        try hover(CGPoint(x: 320, y: 370))
        XCTAssertTrue(NSCursor.current === NSCursor.openHand)
        try hover(CGPoint(x: 50, y: 50))
        XCTAssertTrue(NSCursor.current === NSCursor.crosshair)
    }
}
