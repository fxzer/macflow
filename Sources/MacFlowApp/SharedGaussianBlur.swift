import CoreImage
import Foundation

/// 对照片延伸边缘，对透明蒙版保留透明边缘；所有路径显式恢复原坐标并裁剪。
enum SharedGaussianBlur {
    static let maximumWorkingEdge: CGFloat = 1_600

    nonisolated static func scale(for bounds: CGRect) -> CGFloat {
        min(1, maximumWorkingEdge / max(bounds.width, bounds.height, 1))
    }

    nonisolated static func apply(
        _ image: CIImage,
        radius: CGFloat,
        bounds: CGRect,
        clampsEdges: Bool = true
    ) -> CIImage {
        guard radius > 0, !bounds.isEmpty, !bounds.isInfinite else { return image.cropped(to: bounds) }
        let scale = scale(for: bounds)
        // 局部坐标避免带偏移的蒙版在缩放、还原时产生半像素位移。
        var working = image.cropped(to: bounds)
            .transformed(by: CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        if clampsEdges { working = working.clampedToExtent() }
        return working.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius * scale])
            .transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
            .transformed(by: CGAffineTransform(translationX: bounds.minX, y: bounds.minY))
            .cropped(to: bounds)
    }
}
