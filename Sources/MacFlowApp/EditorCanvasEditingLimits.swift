import Foundation
import RecorderCore

enum EditorCanvasEditingLimits {
    static let screenScale: ClosedRange<Double> = 0.25...4
    static let mosaicMinimumSize = 0.01
    static let stickerMinimumWidth = 0.02

    /// 位置参数使用画布减内容的有符号行程；满幅轴无平移自由度。
    static func positionDelta(pixels: CGFloat, travel: CGFloat) -> Double {
        guard pixels.isFinite, travel.isFinite, abs(travel) >= 1 else { return 0 }
        return Double(pixels / travel)
    }
}

extension EditorCanvasEditScope {
    func cameraLayout(in project: RecorderProject) -> CameraLayoutMode? {
        switch self {
        case .camera(.base): return .shape(project.camera.shape)
        case let .camera(.motion(id)):
            return project.timeline.cameraMotionClips.first { $0.id == id }?.target.layout
        default: return nil
        }
    }
}
