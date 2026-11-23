import Foundation

/// 光标与鼠标按下共用同一套命中规则，避免提示与实际动作不一致。
enum CaptureAreaHitRegion: Equatable {
    case create, move, controls
    case resize(CaptureAreaResizeHandle)

    static func resolve(point: CGPoint, selection: CGRect?, controls: CGRect?, radius: CGFloat) -> Self {
        if controls?.contains(point) == true { return .controls }
        guard let selection else { return .create }
        if let handle = CaptureAreaResizeHandle.allCases.first(where: {
            let anchor = $0.point(in: selection)
            return hypot(point.x - anchor.x, point.y - anchor.y) <= radius
        }) { return .resize(handle) }
        return selection.contains(point) ? .move : .create
    }
}

enum CaptureAreaResizeHandle: CaseIterable, Equatable, Sendable {
    case bottomLeft
    case bottom
    case bottomRight
    case left
    case right
    case topLeft
    case top
    case topRight

    func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .bottomLeft: CGPoint(x: rect.minX, y: rect.minY)
        case .bottom: CGPoint(x: rect.midX, y: rect.minY)
        case .bottomRight: CGPoint(x: rect.maxX, y: rect.minY)
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        case .topLeft: CGPoint(x: rect.minX, y: rect.maxY)
        case .top: CGPoint(x: rect.midX, y: rect.maxY)
        case .topRight: CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    var isCorner: Bool {
        switch self {
        case .bottomLeft, .bottomRight, .topLeft, .topRight: true
        case .bottom, .left, .right, .top: false
        }
    }
}

