import CoreGraphics
import RecorderCore

struct CaptureAreaGeometry {
    let sourceRect: CGRect
    let pixelDimensions: CaptureDimensions

    init?(area: NormalizedRect, displaySize: CGSize, pointPixelScale: CGFloat) {
        guard [area.x, area.y, area.width, area.height].allSatisfy(\.isFinite) else {
            return nil
        }
        let selection = area.constrained()
        guard selection.width > 0.01, selection.height > 0.01 else { return nil }

        // 用物理像素对齐两条边，避免归一化往返的浮点误差让 integral 多采一行。
        let displayWidth = (displaySize.width * pointPixelScale).rounded()
        let displayHeight = (displaySize.height * pointPixelScale).rounded()
        guard displayWidth.isFinite, displayHeight.isFinite else { return nil }
        let left = (selection.x * displayWidth).rounded()
        let top = (selection.y * displayHeight).rounded()
        let right = ((selection.x + selection.width) * displayWidth).rounded()
        let bottom = ((selection.y + selection.height) * displayHeight).rounded()
        let width = Int(right - left)
        let height = Int(bottom - top)
        guard width >= 2, height >= 2 else { return nil }

        // 编码帧要求偶数尺寸。裁掉选区右边或下边的一列或一行，让采集区域
        // 与采集帧逐像素对应。只改帧尺寸会让 ScreenCaptureKit 重采样整个选区。
        pixelDimensions = CaptureDimensions.h264Compatible(
            sourceWidth: width, sourceHeight: height,
            maximumWidth: width, maximumHeight: height
        )
        sourceRect = CGRect(
            x: left / pointPixelScale,
            y: top / pointPixelScale,
            width: CGFloat(pixelDimensions.width) / pointPixelScale,
            height: CGFloat(pixelDimensions.height) / pointPixelScale
        )
    }

    func pointerFrame(in displayFrame: CGRect) -> CGRect {
        CGRect(
            x: displayFrame.minX + sourceRect.minX,
            y: displayFrame.maxY - sourceRect.maxY,
            width: sourceRect.width,
            height: sourceRect.height
        )
    }
}
