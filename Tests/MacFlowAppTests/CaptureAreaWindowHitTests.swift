import AppKit
import QuartzCore
import XCTest
@testable import MacFlowApp

@MainActor
final class CaptureAreaWindowHitTests: XCTestCase {
    func testWindowServerKeepsSelectionInteriorInteractiveThenAllowsRecordingPassThrough() async throws {
        try DesktopUITestGate.requireDesktopWindowServer()
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let frame = NSRect(x: screen.visibleFrame.midX - 400,
            y: screen.visibleFrame.midY - 300, width: 800, height: 600)
        let underlying = NSWindow(contentRect: frame, styleMask: .borderless,
            backing: .buffered, defer: false)
        underlying.isReleasedWhenClosed = false
        underlying.backgroundColor = .white
        underlying.level = CaptureWindowLevelPolicy.level(for: .selectionOverlay)
        underlying.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let overlay = CaptureAreaSelectionWindow(contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        overlay.isReleasedWhenClosed = false
        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.hasShadow = false
        overlay.level = NSWindow.Level(rawValue: underlying.level.rawValue + 1)
        overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = CaptureAreaSelectionView(frame: NSRect(origin: .zero, size: frame.size))
        overlay.contentView = view
        let previousCursor = NSCursor.current
        defer { overlay.close(); underlying.close(); previousCursor.set() }
        underlying.orderFrontRegardless()
        overlay.orderFrontRegardless()
        try selectRegion(in: view, window: overlay)
        overlay.display()
        CATransaction.flush()
        try await Task.sleep(for: .milliseconds(100))

        // 避开边框、尺寸标签和工具条，直接查询 WindowServer 会把按下交给谁。
        let point = overlay.convertPoint(toScreen: CGPoint(x: 150, y: 250))
        XCTAssertEqual(NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0),
            overlay.windowNumber, "选区内部不能把鼠标按下透传给下层窗口")

        overlay.ignoresMouseEvents = true
        XCTAssertTrue(view.beginRecordingHighlight())
        overlay.display()
        CATransaction.flush()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0),
            underlying.windowNumber, "进入录制后必须恢复对下层应用的正常操作")
    }

    func testInteractiveDrawingDoesNotEraseInteriorHitSurface() throws {
        _ = NSApplication.shared
        let window = CaptureAreaSelectionWindow(contentRect: NSRect(x: -10000, y: -10000,
            width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = CaptureAreaSelectionView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView = view
        let previousCursor = NSCursor.current
        defer { window.close(); previousCursor.set() }
        try selectRegion(in: view, window: window)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let x = Int(150 * CGFloat(bitmap.pixelsWide) / view.bounds.width)
        let y = Int(250 * CGFloat(bitmap.pixelsHigh) / view.bounds.height)
        let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y))
        XCTAssertGreaterThanOrEqual(color.alphaComponent, 1.0 / 255,
            "完全透明的选区会在进入 NSView.hitTest 前被 WindowServer 穿透")
    }

    private func selectRegion(in view: CaptureAreaSelectionView, window: NSWindow) throws {
        func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 100, y: 200)))
        view.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: 500, y: 500)))
        view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 500, y: 500)))
    }
}
