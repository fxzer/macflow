import Foundation

/// “适应”沿用裁切后素材的比例。边距只缩放卡片，不改变画布和导出比例。
public struct AdaptiveCanvasLayout: Equatable, Sendable {
    public let canvas: CompositionSize
    public let contentSize: CompositionSize
}

public extension CanvasStyle {
    func adaptiveLayout(sourceAspectRatio: Double) -> AdaptiveCanvasLayout {
        let ratio = min(max(sourceAspectRatio.isFinite ? sourceAspectRatio : 1, 0.01), 100)
        let canvas = CompositionSize(
            width: ratio >= 1 ? 1080 * ratio : 1080,
            height: ratio >= 1 ? 1080 : 1080 / ratio
        )
        // 无背景直出模式：画面铺满画布，不保留边距、外框与样机留白。
        if usesNoBackground {
            return AdaptiveCanvasLayout(canvas: canvas, contentSize: canvas)
        }
        let margin = min(max(padding, 0), 1080 * 0.42)
        let border = min(max(borderWidth, 0), 60)
        let availableWidth = max(canvas.width - 2 * (margin + border), 2)
        let availableHeight = max(canvas.height - 2 * (margin + border), 2)
        var width = canvas.width
        var height = canvas.height
        // 整张卡片等比放入留白后的矩形，顶栏、边框也包含在安全区内。
        // 同时约束两轴，避免宽屏/竖屏样机只检查短边而溢出另一轴。
        for _ in 0..<12 {
            let insets = ScreenFrameGeometry.decorationInsetsAtScaleOne(
                style: screenFrame, frameScale: screenFrameScale,
                toolbarScale: screenFrameToolbarScale,
                fittedWidth: width, fittedHeight: height, styleScale: 1
            )
            let factor = min(
                availableWidth / max(width + insets.left + insets.right, 1),
                availableHeight / max(height + insets.top + insets.bottom, 1)
            )
            width *= factor
            height *= factor
            if abs(factor - 1) < 0.000_000_001 { break }
        }
        return AdaptiveCanvasLayout(
            canvas: canvas,
            contentSize: CompositionSize(width: width, height: height)
        )
    }
}
