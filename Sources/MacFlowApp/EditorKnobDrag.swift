import Foundation
import CoreGraphics

/// Supports natural linear (up/down or left/right) dragging from anywhere on
/// the dial while retaining circular orbiting around the outer ring.
struct EditorKnobDragState {
    static let sweepAngle = 270.0
    static let startAngle = -135.0
    static let linearDragSpan = 140.0

    private enum DragMode {
        case undecided
        case linear
        case circular
    }

    private let center: CGPoint
    private let startPoint: CGPoint
    private var previousPoint: CGPoint
    private var previousAngle: Double?
    private var mode: DragMode
    private(set) var fraction: Double

    init(fraction: Double, point: CGPoint, center: CGPoint) {
        self.fraction = Self.clamp(fraction)
        self.center = center
        startPoint = point
        previousPoint = point
        previousAngle = Self.angle(point, center: center)
        let radius = hypot(point.x - center.x, point.y - center.y)
        mode = radius < 12 ? .linear : .undecided
    }

    mutating func update(point: CGPoint, fine: Bool) -> Double {
        let dx = Double(point.x - previousPoint.x)
        let dy = Double(point.y - previousPoint.y)
        previousPoint = point
        guard dx.isFinite, dy.isFinite else { return fraction }

        if mode == .undecided {
            let totalDX = Double(point.x - startPoint.x)
            let totalDY = Double(point.y - startPoint.y)
            if hypot(totalDX, totalDY) >= 5 {
                let nearVerticalCenterline = abs(Double(startPoint.x - center.x)) < 10
                if abs(totalDY) >= abs(totalDX) * 1.15 || nearVerticalCenterline {
                    mode = .linear
                } else if previousAngle != nil {
                    mode = .circular
                } else {
                    mode = .linear
                }
            }
        }

        switch mode {
        case .linear, .undecided:
            let primary = abs(dy) >= abs(dx) ? -dy : dx
            let delta = primary / Self.linearDragSpan * (fine ? 0.2 : 1)
            fraction = Self.clamp(fraction + delta)
            if let angle = Self.angle(point, center: center) {
                previousAngle = angle
            }
            return fraction
        case .circular:
            guard let angle = Self.angle(point, center: center) else {
                // Crossing the center has no meaningful angular direction. Anchor
                // again after leaving it instead of jumping half a revolution.
                previousAngle = nil
                return fraction
            }
            defer { previousAngle = angle }
            guard let previousAngle else { return fraction }
            var delta = angle - previousAngle
            if delta > 180 { delta -= 360 }
            if delta < -180 { delta += 360 }
            fraction = Self.clamp(fraction + delta / Self.sweepAngle * (fine ? 0.2 : 1))
            return fraction
        }
    }

    static func wheelDelta(vertical: Double, horizontal: Double,
                           precise: Bool, inverted: Bool, fine: Bool) -> Double? {
        guard vertical.isFinite, horizontal.isFinite,
              abs(vertical) > 0.0001, abs(vertical) >= abs(horizontal) else { return nil }
        let physicalDelta = inverted ? -vertical : vertical
        let delta = min(max(physicalDelta / (precise ? 600 : 50), -0.08), 0.08)
        return delta * (fine ? 0.2 : 1)
    }

    static func clamp(_ fraction: Double) -> Double {
        fraction.isFinite ? min(max(fraction, 0), 1) : 0
    }

    private static func angle(_ point: CGPoint, center: CGPoint) -> Double? {
        let x = point.x - center.x
        let y = point.y - center.y
        guard x.isFinite, y.isFinite, hypot(x, y) >= 6 else { return nil }
        return atan2(Double(x), Double(-y)) * 180 / .pi
    }
}
