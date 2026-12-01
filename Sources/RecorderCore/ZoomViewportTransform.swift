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
    public var isAutomaticFocus: Bool
    public var viewportTransition: ZoomViewportTransition?

    public init(
        scale: Double,
        focus: NormalizedPoint,
        framingProgress: Double? = nil,
        targetScale: Double? = nil,
        isAutomaticFocus: Bool = false,
        viewportTransition: ZoomViewportTransition? = nil
    ) {
        self.scale = scale
        self.focus = focus
        self.framingProgress = min(
            max(framingProgress ?? (scale > 1.0001 ? 1 : 0), 0),
            1
        )
        self.targetScale = max(targetScale ?? scale, 1)
        self.isAutomaticFocus = isAutomaticFocus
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
    /// 适用于完整包含画布或完整位于画布内的基础录屏矩形。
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
        let progress = min(max(sample.framingProgress, 0), 1)
        if let visibleRect {
            // 只在终点求边界，再与大小共用同一进度。逐帧夹取会在刚好铺满
            // 画布时把可用位移压到零，使同一次推镜出现两次方向反转。
            let targetScale = min(max(sample.targetScale, 1), 6)
            func travel(focus: Double, origin: Double, extent: Double) -> Double {
                let near = origin - 0.5 + targetScale / 2
                let far = origin + extent - 0.5 - targetScale / 2
                func endpoint(_ anchor: Double) -> Double {
                    let framed = min(max(anchor, framingTargetInset), 1 - framingTargetInset)
                    let desired = framed - (0.5 + targetScale * (anchor - 0.5))
                    return min(max(desired, min(near, far)), max(near, far))
                }
                guard sample.isAutomaticFocus else { return endpoint(focus) * progress }
                // 鼠标连续穿越构图安全区时，向可达边缘平滑减速。两侧在中心
                // 共用斜率，偏心画布也不会在穿越中心时突然改变速度。
                let center = endpoint(0.5)
                let left = endpoint(0) - center
                let right = center - endpoint(1)
                let u = abs(2 * focus - 1)
                let span = focus < 0.5 ? left : right
                let centerSlope = 1.5 * min(left, right)
                let distance = span * u * u * (3 - 2 * u) + centerSlope * u * (1 - u) * (1 - u)
                return (center + (focus < 0.5 ? distance : -distance)) * progress
            }
            return ZoomViewportTransform(scale: scale, translation: NormalizedPoint(
                x: travel(focus: localFocus.x, origin: visibleRect.x, extent: visibleRect.width),
                y: travel(focus: localFocus.y, origin: visibleRect.y, extent: visibleRect.height)))
        }
        let destination = localFocus.constrained(to: framingTargetInset)
        return ZoomViewportTransform(scale: scale, translation: NormalizedPoint(
            x: (0.5 - localFocus.x) * (scale - 1) + (destination.x - localFocus.x) * progress,
            y: (0.5 - localFocus.y) * (scale - 1) + (destination.y - localFocus.y) * progress))
    }
}
