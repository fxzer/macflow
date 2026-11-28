import Foundation

/// “适应”保持外画布锁定录屏（含裁切与样机）固有比例，拖边距时外框稳固不动，仅等比缩放中间卡片。
public struct AdaptiveCanvasLayout: Equatable, Sendable {
    public let canvas: CompositionSize
    public let contentSize: CompositionSize
}

public extension CanvasStyle {
    func adaptiveLayout(sourceAspectRatio: Double) -> AdaptiveCanvasLayout {
        let ratio = min(max(sourceAspectRatio.isFinite ? sourceAspectRatio : 1, 0.01), 100)
        // 无背景直出模式：画面铺满画布，不保留边距、外框与样机留白。
        if usesNoBackground {
            let canvas = CompositionSize(
                width: ratio >= 1 ? 1080 * ratio : 1080,
                height: ratio >= 1 ? 1080 : 1080 / ratio
            )
            return AdaptiveCanvasLayout(canvas: canvas, contentSize: canvas)
        }
        // 外画布比例锚定在零边距下的“录屏 + 样机外框”自然包络比例，不随 padding/border 变化而抖动。
        let baseW = ratio >= 1 ? 1080 * ratio : 1080
        let baseH = ratio >= 1 ? 1080 : 1080 / ratio
        let baseInsets = ScreenFrameGeometry.decorationInsetsAtScaleOne(
            style: screenFrame, frameScale: screenFrameScale,
            toolbarScale: screenFrameToolbarScale,
            fittedWidth: baseW, fittedHeight: baseH, styleScale: 1
        )
        let envelopeW = max(baseW + baseInsets.left + baseInsets.right, 1)
        let envelopeH = max(baseH + baseInsets.top + baseInsets.bottom, 1)
        let normalizeScale = 1080 / min(envelopeW, envelopeH)
        let canvas = CompositionSize(
            width: envelopeW * normalizeScale,
            height: envelopeH * normalizeScale
        )

        let margin = min(max(padding, 0), 1080 * 0.42)
        let border = min(max(borderWidth, 0), 60)
        let availableW = max(canvas.width - 2 * margin, 2)
        let availableH = max(canvas.height - 2 * margin, 2)
        var width = ratio >= 1 ? availableH * ratio : availableW
        var height = ratio >= 1 ? availableH : availableW / ratio
        // 等比缩放录制内容（严格保持 ratio 不拉伸），使“卡片 + 描边 + 样机外框”恰好内切于留白区域。
        for _ in 0..<12 {
            let insets = ScreenFrameGeometry.decorationInsetsAtScaleOne(
                style: screenFrame, frameScale: screenFrameScale,
                toolbarScale: screenFrameToolbarScale,
                fittedWidth: width, fittedHeight: height, styleScale: 1
            )
            let totalWidth = max(width + insets.left + insets.right + 2 * border, 1)
            let totalHeight = max(height + insets.top + insets.bottom + 2 * border, 1)
            let factor = min(availableW / totalWidth, availableH / totalHeight)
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
