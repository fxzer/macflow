import Foundation

public enum ZoomKeyframeOrigin: String, Codable, Equatable, Sendable {
    case automatic
    case manual
}

public enum ZoomEasingPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case linear = "线性"
    case quadratic = "二次方缓动"
    case cubic = "三次方缓动"
    case quintic = "五次平滑"
    case spring = "弹簧"
    case custom = "自定义曲线"

    public var id: String { rawValue }

    public var shortName: String {
        switch self {
        case .linear: return "线性"
        case .quadratic: return "二次"
        case .cubic: return "三次"
        case .quintic: return "五次"
        case .spring: return "弹簧"
        case .custom: return "自定义"
        }
    }

    public var curve: ZoomBezierCurve {
        switch self {
        case .linear:
            return .linear
        case .quadratic:
            return .quadratic
        case .cubic:
            return .cubic
        case .quintic:
            return .quintic
        case .spring, .custom:
            return .cubic
        }
    }
}

public struct ZoomBezierCurve: Codable, Equatable, Sendable {
    public var x1: Double
    public var y1: Double
    public var x2: Double
    public var y2: Double

    public init(x1: Double, y1: Double, x2: Double, y2: Double) {
        self.x1 = min(max(x1, 0), 1)
        self.y1 = min(max(y1, 0), 1)
        self.x2 = min(max(x2, 0), 1)
        self.y2 = min(max(y2, 0), 1)
    }

    public static let linear = ZoomBezierCurve(x1: 0, y1: 0, x2: 1, y2: 1)
    public static let quadratic = ZoomBezierCurve(x1: 0.45, y1: 0, x2: 0.55, y2: 1)
    public static let cubic = ZoomBezierCurve(x1: 0.65, y1: 0, x2: 0.35, y2: 1)
    public static let quintic = ZoomBezierCurve(x1: 0.82, y1: 0, x2: 0.18, y2: 1)

    public func point(at parameter: Double) -> NormalizedPoint {
        let t = min(max(parameter, 0), 1)
        let inverse = 1 - t
        let x = 3 * inverse * inverse * t * x1
            + 3 * inverse * t * t * x2
            + t * t * t
        let y = 3 * inverse * inverse * t * y1
            + 3 * inverse * t * t * y2
            + t * t * t
        return NormalizedPoint(x: x, y: y)
    }

    /// Returns the curve's Y value for a normalized time (X). Newton-Raphson
    /// handles the common case; bisection guarantees a stable answer for very
    /// flat user-authored handles.
    public func value(at normalizedTime: Double) -> Double {
        let targetX = min(max(normalizedTime, 0), 1)
        guard targetX > 0, targetX < 1 else { return targetX }
        var parameter = targetX

        for _ in 0..<7 {
            let point = point(at: parameter)
            let error = point.x - targetX
            if abs(error) < 0.000_01 { return point.y }
            let derivative = xDerivative(at: parameter)
            if abs(derivative) < 0.000_01 { break }
            let next = parameter - error / derivative
            if next < 0 || next > 1 { break }
            parameter = next
        }

        var lower = 0.0
        var upper = 1.0
        parameter = targetX
        for _ in 0..<18 {
            let point = point(at: parameter)
            if abs(point.x - targetX) < 0.000_01 { return point.y }
            if point.x < targetX {
                lower = parameter
            } else {
                upper = parameter
            }
            parameter = (lower + upper) / 2
        }
        return point(at: parameter).y
    }

    private func xDerivative(at parameter: Double) -> Double {
        let t = min(max(parameter, 0), 1)
        let inverse = 1 - t
        return 3 * inverse * inverse * x1
            + 6 * inverse * t * (x2 - x1)
            + 3 * t * t * (1 - x2)
    }
}

