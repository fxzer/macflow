import Foundation

/// 适应画布按完整素材卡片加四边等距留白求尺寸；固定比例画布继续等比容纳素材。
public struct AdaptiveCanvasLayout: Equatable, Sendable {
    public let canvas: CompositionSize
    public let content: CompositionRect
}

public extension CanvasStyle {
    func adaptiveLayout(sourceAspectRatio: Double) -> AdaptiveCanvasLayout {
        let ratio = min(max(sourceAspectRatio.isFinite ? sourceAspectRatio : 1, 0.01), 100)
        let margin = min(max(padding, 0), 1080 * 0.42)
        let border = min(max(borderWidth, 0), 60)
        var width = ratio >= 1 ? 1080 * ratio : 1080
        var height = ratio >= 1 ? 1080 : 1080 / ratio
        // 样机边框和顶部工具栏也算在卡片内，避免窗口外框挤占上边距。
        for _ in 0..<12 {
            let insets = ScreenFrameGeometry.decorationInsetsAtScaleOne(
                style: screenFrame, frameScale: screenFrameScale,
                toolbarScale: screenFrameToolbarScale,
                fittedWidth: width, fittedHeight: height, styleScale: 1
            )
            let outerWidth = width + insets.left + insets.right + border * 2
            let outerHeight = height + insets.top + insets.bottom + border * 2
            let factor = max(1080 - margin * 2, 2) / max(min(outerWidth, outerHeight), 1)
            width *= factor
            height *= factor
            if abs(factor - 1) < 0.000_000_001 { break }
        }
        let insets = ScreenFrameGeometry.decorationInsetsAtScaleOne(
            style: screenFrame, frameScale: screenFrameScale,
            toolbarScale: screenFrameToolbarScale,
            fittedWidth: width, fittedHeight: height, styleScale: 1
        )
        return AdaptiveCanvasLayout(
            canvas: CompositionSize(
                width: width + insets.left + insets.right + 2 * (border + margin),
                height: height + insets.top + insets.bottom + 2 * (border + margin)
            ),
            content: CompositionRect(x: margin + border + insets.left,
                                     y: margin + border + insets.top,
                                     width: width, height: height)
        )
    }
}
