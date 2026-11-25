import CoreImage
import Foundation

/// CIContext 可跨线程使用；在后台光栅化不可变 CIImage，仅把 CGImage 交回 UI。
enum PreviewImageRasterizer {
    nonisolated static func image(
        _ source: CIImage,
        context: CIContext,
        maximumSize: CGSize,
        colorSpace: CGColorSpace? = nil
    ) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            guard !source.extent.isEmpty, !source.extent.isInfinite else { return nil }
            let scale = min(1, maximumSize.width / source.extent.width,
                            maximumSize.height / source.extent.height)
            var image = source.transformed(by: CGAffineTransform(
                translationX: -source.extent.minX, y: -source.extent.minY))
            if scale < 0.9999 {
                image = image.applyingFilter("CILanczosScaleTransform", parameters: [
                    kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1,
                ])
            }
            if let colorSpace {
                return context.createCGImage(image, from: image.extent.integral,
                    format: .BGRA8, colorSpace: colorSpace)
            }
            return context.createCGImage(image, from: image.extent.integral)
        }.value
    }
}
