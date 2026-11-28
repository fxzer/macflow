import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import RecorderCore
import SwiftUI

/// Caches rasterized Gaussian-blurred shadow masks for 2D axis-aligned rounded
/// cards (screen and camera) so stationary frames reuse one IOSurface-backed
/// alpha mask instead of running a full-canvas blur pass every frame.
enum SharedShadowMaskCache {
    private static let cache = ShadowMaskCache()
    private static let rasterContext = CIContext(options: [.cacheIntermediates: false])

    nonisolated static func resetCache() {
        cache.removeAllObjects()
    }

    nonisolated static func mask(
        sourceRect: CGRect,
        cornerRadius: CGFloat,
        shadow: FrameShadow,
        canvasRect: CGRect,
        cornerStyle: RoundedCornerStyle = .continuous
    ) -> CIImage {
        let shiftedRect = sourceRect.offsetBy(dx: shadow.offset.x, dy: -shadow.offset.y)
        guard shadow.radius > 0, !canvasRect.isEmpty, !canvasRect.isInfinite else {
            return ContinuousCornerMask.mask(rect: shiftedRect, radius: cornerRadius, style: cornerStyle)
                .cropped(to: canvasRect)
        }

        let scale = SharedGaussianBlur.scale(for: canvasRect)
        let margin = ceil(shadow.radius * 3)
        let isContainedInCanvas = canvasRect.contains(shiftedRect)
        let styleSuffix = cornerStyle == .circular ? "|circular" : ""

        if isContainedInCanvas {
            let localRect = CGRect(x: 0, y: 0, width: shiftedRect.width, height: shiftedRect.height)
            let localBounds = localRect.insetBy(dx: -margin, dy: -margin)
            let workingSize = CGSize(
                width: max(ceil(localBounds.width * scale), 1),
                height: max(ceil(localBounds.height * scale), 1)
            )
            let key = "local|\(shiftedRect.width)x\(shiftedRect.height)@\(cornerRadius)\(styleSuffix)|\(shadow.radius)|\(scale)" as NSString
            let cachedBase: CIImage
            if let hit = cache.object(forKey: key) {
                cachedBase = hit
            } else if let raster = rasterizeBlurredMask(
                unblurredMask: ContinuousCornerMask.mask(rect: localRect, radius: cornerRadius, style: cornerStyle),
                workingOrigin: localBounds.origin,
                workingPixelSize: workingSize,
                scale: scale,
                blurRadius: shadow.radius,
                clampsToWorkingOrigin: false
            ) {
                cache.setObject(raster.image, forKey: key, cost: raster.cost)
                cachedBase = raster.image
            } else {
                let fallback = ContinuousCornerMask.mask(rect: shiftedRect, radius: cornerRadius, style: cornerStyle)
                return SharedGaussianBlur.apply(
                    fallback,
                    radius: shadow.radius,
                    bounds: canvasRect,
                    clampsEdges: false
                )
            }

            return cachedBase
                .transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
                .transformed(
                    by: CGAffineTransform(
                        translationX: localBounds.minX + shiftedRect.minX,
                        y: localBounds.minY + shiftedRect.minY
                    )
                )
                .cropped(to: canvasRect)
        } else {
            let workingBounds = canvasRect.insetBy(dx: -margin, dy: -margin)
            let workingSize = CGSize(
                width: max(ceil(workingBounds.width * scale), 1),
                height: max(ceil(workingBounds.height * scale), 1)
            )
            let key = "clipped|\(canvasRect.width)x\(canvasRect.height)|\(shiftedRect.minX),\(shiftedRect.minY),\(shiftedRect.width)x\(shiftedRect.height)|\(cornerRadius)\(styleSuffix)|\(shadow.radius)" as NSString
            let cachedBase: CIImage
            if let hit = cache.object(forKey: key) {
                cachedBase = hit
            } else if let raster = rasterizeBlurredMask(
                unblurredMask: ContinuousCornerMask.mask(rect: shiftedRect, radius: cornerRadius, style: cornerStyle)
                    .cropped(to: workingBounds),
                workingOrigin: workingBounds.origin,
                workingPixelSize: workingSize,
                scale: scale,
                blurRadius: shadow.radius,
                clampsToWorkingOrigin: true
            ) {
                cache.setObject(raster.image, forKey: key, cost: raster.cost)
                cachedBase = raster.image
            } else {
                let fallback = ContinuousCornerMask.mask(rect: shiftedRect, radius: cornerRadius, style: cornerStyle)
                return SharedGaussianBlur.apply(
                    fallback,
                    radius: shadow.radius,
                    bounds: canvasRect,
                    clampsEdges: false
                )
            }

            return cachedBase
                .transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
                .transformed(
                    by: CGAffineTransform(
                        translationX: workingBounds.minX,
                        y: workingBounds.minY
                    )
                )
                .cropped(to: canvasRect)
        }
    }

    private nonisolated static func rasterizeBlurredMask(
        unblurredMask: CIImage,
        workingOrigin: CGPoint,
        workingPixelSize: CGSize,
        scale: CGFloat,
        blurRadius: CGFloat,
        clampsToWorkingOrigin: Bool
    ) -> (image: CIImage, cost: Int)? {
        let width = Int(workingPixelSize.width)
        let height = Int(workingPixelSize.height)
        guard width > 0, height > 0, width <= 4_096, height <= 4_096 else { return nil }

        let working = unblurredMask
            .transformed(
                by: CGAffineTransform(
                    translationX: -workingOrigin.x,
                    y: -workingOrigin.y
                )
            )
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blurred = working.applyingFilter(
            "CIGaussianBlur",
            parameters: [kCIInputRadiusKey: blurRadius * scale]
        )
        let renderBounds = CGRect(x: 0, y: 0, width: width, height: height)
        let cropped = clampsToWorkingOrigin ? blurred.cropped(to: renderBounds) : blurred

        let attributes = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as CFDictionary,
        ] as CFDictionary
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_OneComponent8,
            attributes,
            &pixelBuffer
        ) == kCVReturnSuccess,
              let pixelBuffer else { return nil }

        guard CVPixelBufferLockBaseAddress(pixelBuffer, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }

        rasterContext.render(
            cropped,
            toBitmap: baseAddress,
            rowBytes: CVPixelBufferGetBytesPerRow(pixelBuffer),
            bounds: renderBounds,
            format: .A8,
            colorSpace: nil
        )
        let coverage = CIImage(cvPixelBuffer: pixelBuffer, options: [.colorSpace: NSNull()])
        return (
            coverage.applyingFilter("CIMaskToAlpha"),
            CVPixelBufferGetDataSize(pixelBuffer)
        )
    }
}

private final class ShadowMaskCache: @unchecked Sendable {
    private let storage: NSCache<NSString, CIImage> = {
        let cache = NSCache<NSString, CIImage>()
        cache.countLimit = 24
        cache.totalCostLimit = 32 * 1_024 * 1_024
        return cache
    }()

    func object(forKey key: NSString) -> CIImage? {
        storage.object(forKey: key)
    }

    func setObject(_ image: CIImage, forKey key: NSString, cost: Int) {
        storage.setObject(image, forKey: key, cost: max(cost, 1))
    }

    func removeAllObjects() {
        storage.removeAllObjects()
    }
}
