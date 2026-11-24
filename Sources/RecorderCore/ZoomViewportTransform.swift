import Foundation

/// 接力和退出都在最终 viewport 之间插值，保留裁切及边缘构图后的真实起点。
public indirect enum ZoomViewportTransition: Equatable, Sendable {
    case blend(from: ZoomSample, to: ZoomSample, progress: Double)
}

public struct ZoomSample: Equatable, Sendable {
    public var scale: Double
    public var focus: NormalizedPoint
    public var framingProgress: Double
    public var targetScale: Double
    public var viewportTransition: ZoomViewportTransition?

    public init(
        scale: Double,
        focus: NormalizedPoint,
        framingProgress: Double? = nil,
        targetScale: Double? = nil,
        viewportTransition: ZoomViewportTransition? = nil
    ) {
        self.scale = scale
        self.focus = focus
        self.framingProgress = min(
            max(framingProgress ?? (scale > 1.0001 ? 1 : 0), 0),
            1
        )
        self.targetScale = max(targetScale ?? scale, 1)
        self.viewportTransition = viewportTransition
    }
}

public struct ZoomViewportTransform: Equatable, Sendable {
    /// Manual anchors describe the source image, so they may reach every true
    /// edge and corner. The picker keeps its handle visible with visual padding
    /// instead of mutating the stored coordinate.
    public static let focusEdgeInset = 0.0

    /// Advisory guide used by the focus picker. It is deliberately separate
    /// from `focusEdgeInset`: users can drag beyond this guide to any corner.
    public static let compositionGuideInset = 0.12

    /// At full zoom, edge targets are composed inside this destination area.
    /// The source point remains the zoom anchor, but no longer hugs the canvas
    /// edge where it becomes difficult to read.
    public static let framingTargetInset = 0.30

    public var scale: Double
    public var translation: NormalizedPoint

    public init(scale: Double, translation: NormalizedPoint) {
        self.scale = scale
        self.translation = translation
    }

    /// 将裁切后的可见跨度还原到源图坐标，供自动跟随和交互共用。
    public static func sourceVisibleSize(scale: Double, crop: NormalizedCrop) -> CompositionSize {
        let safe = crop.clamped()
        let zoom = min(max(scale, 1), 6)
        return CompositionSize(width: safe.width / zoom, height: safe.height / zoom)
    }

    /// Applies the same normalized, top-left-origin viewport transform used by
    /// preview and export. Keeping point mapping here prevents cursor and other
    /// overlays from drifting when the render backends use different axes.
    public func applying(to point: NormalizedPoint) -> NormalizedPoint {
        NormalizedPoint(
            x: 0.5 + scale * (point.x - 0.5) + translation.x,
            y: 0.5 + scale * (point.y - 0.5) + translation.y
        )
    }

    /// `visibleRect` is the canvas in unzoomed, crop-local screen coordinates.
    /// Supply it only when the base screen already covers the entire canvas.
    public static func make(
        from sample: ZoomSample,
        crop: NormalizedCrop = .full,
        covering visibleRect: CompositionRect? = nil
    ) -> ZoomViewportTransform {
        if case let .blend(source, destination, progress)? = sample.viewportTransition {
            let from = make(from: source, crop: crop, covering: visibleRect)
            let to = make(from: destination, crop: crop, covering: visibleRect)
            let t = min(max(progress, 0), 1)
            return ZoomViewportTransform(scale: from.scale + (to.scale - from.scale) * t,
                translation: NormalizedPoint(
                    x: from.translation.x + (to.translation.x - from.translation.x) * t,
                    y: from.translation.y + (to.translation.y - from.translation.y) * t))
        }
        let scale = min(max(sample.scale, 1), 6)
        let safeCrop = crop.clamped()
        // focus 是源图归一化坐标，crop 编辑（正式功能）可能把裁切区移到焦点之外：
        // 不夹取会让 localFocus 越出 [0,1]²，缩放画面被推出画布数倍宽度。
        // 夹取后源空间锚点自动吸附到 crop 边缘，行为安全。
        let localFocus = NormalizedPoint(
            x: min(max((sample.focus.x - safeCrop.x) / safeCrop.width, 0), 1),
            y: min(max((sample.focus.y - safeCrop.y) / safeCrop.height, 0), 1)
        ).constrained(to: focusEdgeInset)
        let destination = localFocus.constrained(to: framingTargetInset)
        let progress = min(max(sample.framingProgress, 0), 1)
        let desiredPoint = NormalizedPoint(
            x: localFocus.x + (destination.x - localFocus.x) * progress,
            y: localFocus.y + (destination.y - localFocus.y) * progress
        )
        let scaledPoint = NormalizedPoint(
            x: 0.5 + scale * (localFocus.x - 0.5),
            y: 0.5 + scale * (localFocus.y - 0.5)
        )

        // Scale and camera travel share one progress value. This starts from
        // the manually selected anchor, finishes on a readable safe framing,
        // and remains continuous when two clips touch.
        var translation = NormalizedPoint(
            x: desiredPoint.x - scaledPoint.x,
            y: desiredPoint.y - scaledPoint.y
        )
        if let visibleRect {
            // The transformed source spans [0.5 - scale/2 + translation,
            // 0.5 + scale/2 + translation]. When the zoomed card is wider than
            // the canvas (scale >= visibleRect.width), keep both canvas edges
            // covered so no asymmetric background void appears; while it still
            // fits inside the canvas (scale < visibleRect.width), keep it within
            // the canvas bounds instead of clipping one side off-screen.
            let minXBound = visibleRect.x + visibleRect.width - 0.5 - scale / 2
            let maxXBound = visibleRect.x - 0.5 + scale / 2
            let minYBound = visibleRect.y + visibleRect.height - 0.5 - scale / 2
            let maxYBound = visibleRect.y - 0.5 + scale / 2
            translation = NormalizedPoint(
                x: min(max(translation.x, min(minXBound, maxXBound)), max(minXBound, maxXBound)),
                y: min(max(translation.y, min(minYBound, maxYBound)), max(minYBound, maxYBound))
            )
        }
        return ZoomViewportTransform(scale: scale, translation: translation)
    }
}

