import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// 单窗口录制兜底器：当 SCK 偶尔交付 `contentRect` 小于 IOSurface 尺寸的帧
/// （右下出现纯黑填充带）且宽高比与目标画面一致时，用硬件 VideoToolbox 将有效
/// 区域裁切铺满输出缓冲；正常满幅帧完全走零拷贝原路径。
final class ScreenCaptureWindowFrameNormalizer {
    private var transferSession: VTPixelTransferSession?
    private var bufferPool: CVPixelBufferPool?
    private var poolWidth = 0
    private var poolHeight = 0
    private var poolPixelFormat: OSType = 0

    deinit {
        reset()
    }

    func reset() {
        if let transferSession {
            VTPixelTransferSessionInvalidate(transferSession)
        }
        transferSession = nil
        bufferPool = nil
        poolWidth = 0
        poolHeight = 0
        poolPixelFormat = 0
    }

    /// 若 `pixelContentRect` 表明有效画面被缩进缓冲区子区域且宽高比相符，
    /// 返回严格落在有效像素内的偶数对齐裁切矩形；正常满幅帧返回 `nil`。
    static func cropRectIfNeeded(
        pixelContentRect: CGRect,
        bufferWidth: Int,
        bufferHeight: Int
    ) -> CGRect? {
        guard bufferWidth >= 4, bufferHeight >= 4 else { return nil }
        let fullWidth = Double(bufferWidth)
        let fullHeight = Double(bufferHeight)
        let clampedMinX = max(0, min(ceil(pixelContentRect.minX), fullWidth))
        let clampedMinY = max(0, min(ceil(pixelContentRect.minY), fullHeight))
        let clampedMaxX = max(clampedMinX, min(floor(pixelContentRect.maxX), fullWidth))
        let clampedMaxY = max(clampedMinY, min(floor(pixelContentRect.maxY), fullHeight))
        let rawWidth = clampedMaxX - clampedMinX
        let rawHeight = clampedMaxY - clampedMinY
        // 至少保留 20% 有效内容，排除瞬态空帧或异常元数据。
        guard rawWidth >= fullWidth * 0.2, rawHeight >= fullHeight * 0.2 else { return nil }
        let horizontalGap = fullWidth - rawWidth
        let verticalGap = fullHeight - rawHeight
        // 2 px 以内视为正常舍入，不触发重采样。
        guard horizontalGap > 2 || verticalGap > 2 else { return nil }
        // 仅在宽高比基本一致（<= 10%）时铺满，避免用户中途剧烈改变窗口比例时画面被压扁。
        let contentAspect = rawWidth / rawHeight
        let bufferAspect = fullWidth / fullHeight
        guard abs(contentAspect - bufferAspect) / bufferAspect <= 0.10 else { return nil }

        // NV12 4:2:0 色度平面按 2×2 采样，偶数对齐可防止从黑边渗入色度。
        let alignedX = Double((Int(clampedMinX) + 1) & ~1)
        let alignedY = Double((Int(clampedMinY) + 1) & ~1)
        let alignedWidth = Double(max(Int(clampedMaxX - alignedX) & ~1, 2))
        let alignedHeight = Double(max(Int(clampedMaxY - alignedY) & ~1, 2))
        guard alignedX + alignedWidth <= fullWidth,
              alignedY + alignedHeight <= fullHeight else { return nil }
        return CGRect(x: alignedX, y: alignedY, width: alignedWidth, height: alignedHeight)
    }

    func normalizedSampleBuffer(
        from sampleBuffer: CMSampleBuffer,
        pixelContentRect: CGRect?
    ) -> CMSampleBuffer {
        guard let pixelContentRect,
              let sourceBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return sampleBuffer
        }
        let width = CVPixelBufferGetWidth(sourceBuffer)
        let height = CVPixelBufferGetHeight(sourceBuffer)
        guard let cropRect = Self.cropRectIfNeeded(
            pixelContentRect: pixelContentRect,
            bufferWidth: width,
            bufferHeight: height
        ) else {
            return sampleBuffer
        }
        guard let destinationBuffer = croppedPixelBuffer(from: sourceBuffer, cropRect: cropRect) else {
            return sampleBuffer
        }
        var timingInfo = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(
            sampleBuffer, at: 0, timingInfoOut: &timingInfo
        ) == noErr else {
            return sampleBuffer
        }
        var formatDescription: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: destinationBuffer,
            formatDescriptionOut: &formatDescription
        ) == noErr, let formatDescription else {
            return sampleBuffer
        }
        var outputSampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: destinationBuffer,
            formatDescription: formatDescription,
            sampleTiming: &timingInfo,
            sampleBufferOut: &outputSampleBuffer
        ) == noErr, let outputSampleBuffer else {
            return sampleBuffer
        }
        return outputSampleBuffer
    }

    func croppedPixelBuffer(
        from sourceBuffer: CVPixelBuffer,
        cropRect: CGRect
    ) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(sourceBuffer)
        let height = CVPixelBufferGetHeight(sourceBuffer)
        let pixelFormat = CVPixelBufferGetPixelFormatType(sourceBuffer)
        guard let session = ensureTransferSession(),
              let pool = ensureBufferPool(width: width, height: height, pixelFormat: pixelFormat) else {
            return nil
        }
        var destination: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(
            kCFAllocatorDefault, pool, &destination
        ) == kCVReturnSuccess, let destination else {
            return nil
        }

        let previousCleanAperture = CVBufferCopyAttachment(
            sourceBuffer, kCVImageBufferCleanApertureKey, nil
        )
        let horizontalOffset = cropRect.midX - Double(width) * 0.5
        let verticalOffset = cropRect.midY - Double(height) * 0.5
        let cleanAperture: [CFString: Any] = [
            kCVImageBufferCleanApertureWidthKey: cropRect.width,
            kCVImageBufferCleanApertureHeightKey: cropRect.height,
            kCVImageBufferCleanApertureHorizontalOffsetKey: horizontalOffset,
            kCVImageBufferCleanApertureVerticalOffsetKey: verticalOffset,
        ]
        CVBufferSetAttachment(
            sourceBuffer,
            kCVImageBufferCleanApertureKey,
            cleanAperture as CFDictionary,
            .shouldPropagate
        )
        defer {
            if let previousCleanAperture {
                CVBufferSetAttachment(
                    sourceBuffer,
                    kCVImageBufferCleanApertureKey,
                    previousCleanAperture,
                    .shouldPropagate
                )
            } else {
                CVBufferRemoveAttachment(sourceBuffer, kCVImageBufferCleanApertureKey)
            }
        }

        let status = VTPixelTransferSessionTransferImage(session, from: sourceBuffer, to: destination)
        guard status == noErr else { return nil }
        CVBufferRemoveAttachment(destination, kCVImageBufferCleanApertureKey)
        return destination
    }

    private func ensureTransferSession() -> VTPixelTransferSession? {
        if let transferSession { return transferSession }
        var created: VTPixelTransferSession?
        guard VTPixelTransferSessionCreate(
            allocator: kCFAllocatorDefault,
            pixelTransferSessionOut: &created
        ) == noErr, let created else {
            return nil
        }
        let scalingStatus = VTSessionSetProperty(
            created,
            key: kVTPixelTransferPropertyKey_ScalingMode,
            value: kVTScalingMode_CropSourceToCleanAperture
        )
        let realtimeStatus = VTSessionSetProperty(
            created,
            key: kVTPixelTransferPropertyKey_RealTime,
            value: kCFBooleanTrue
        )
        guard scalingStatus == noErr, realtimeStatus == noErr else {
            VTPixelTransferSessionInvalidate(created)
            return nil
        }
        transferSession = created
        return created
    }

    private func ensureBufferPool(
        width: Int,
        height: Int,
        pixelFormat: OSType
    ) -> CVPixelBufferPool? {
        if let bufferPool,
           poolWidth == width,
           poolHeight == height,
           poolPixelFormat == pixelFormat {
            return bufferPool
        }
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: pixelFormat,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ]
        var createdPool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(
            kCFAllocatorDefault,
            nil,
            attributes as CFDictionary,
            &createdPool
        ) == kCVReturnSuccess, let createdPool else {
            return nil
        }
        bufferPool = createdPool
        poolWidth = width
        poolHeight = height
        poolPixelFormat = pixelFormat
        return createdPool
    }
}
