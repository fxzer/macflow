import AppKit

/// 追踪圆形控制点及选框内部，不用互相覆盖的 cursor rect 猜测优先级。
@MainActor
final class CaptureAreaCursorFeedback: NSObject {
    private weak var view: NSView?
    private let cursor: (CGPoint) -> NSCursor
    private var trackingArea: NSTrackingArea?

    init(view: NSView, cursor: @escaping (CGPoint) -> NSCursor) {
        self.view = view
        self.cursor = cursor
    }

    func updateTracking() {
        guard let view else { return }
        if let trackingArea { view.removeTrackingArea(trackingArea) }
        trackingArea = nil
        guard view.window != nil else { return }
        let area = NSTrackingArea(rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: nil)
        view.addTrackingArea(area)
        trackingArea = area
        refresh()
    }

    func refresh(allowOutside: Bool = false) {
        guard let view, let window = view.window, window.isVisible else { return }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard allowOutside || view.bounds.contains(point) else { return }
        cursor(point).set()
    }

    private func apply(_ event: NSEvent) {
        guard let view else { return }
        cursor(view.convert(event.locationInWindow, from: nil)).set()
    }

    @objc(mouseMoved:) private func mouseMoved(_ event: NSEvent) { apply(event) }
    @objc(mouseEntered:) private func mouseEntered(_ event: NSEvent) { apply(event) }
    @objc(mouseExited:) private func mouseExited(_ event: NSEvent) { apply(event) }
    @objc(cursorUpdate:) private func cursorUpdate(_ event: NSEvent) { apply(event) }
}

extension CaptureAreaResizeHandle {
    @MainActor
    var cursor: NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition = switch self {
            case .bottomLeft: .bottomLeft
            case .bottom: .bottom
            case .bottomRight: .bottomRight
            case .left: .left
            case .right: .right
            case .topLeft: .topLeft
            case .top: .top
            case .topRight: .topRight
            }
            return .frameResize(position: position, directions: .all)
        }
        switch self {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        case .bottomLeft, .topRight: return Self.risingDiagonal
        case .topLeft, .bottomRight: return Self.fallingDiagonal
        }
    }

    @MainActor private static let risingDiagonal = diagonalCursor(falling: false)
    @MainActor private static let fallingDiagonal = diagonalCursor(falling: true)

    @MainActor
    private static func diagonalCursor(falling: Bool) -> NSCursor {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let path = NSBezierPath()
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: x, y: falling ? 18 - y : y)
            }
            path.move(to: point(4, 4)); path.line(to: point(14, 14))
            path.move(to: point(4, 9)); path.line(to: point(4, 4)); path.line(to: point(9, 4))
            path.move(to: point(9, 14)); path.line(to: point(14, 14)); path.line(to: point(14, 9))
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.white.setStroke(); path.lineWidth = 4; path.stroke()
            NSColor.black.setStroke(); path.lineWidth = 2; path.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 9, y: 9))
    }
}
