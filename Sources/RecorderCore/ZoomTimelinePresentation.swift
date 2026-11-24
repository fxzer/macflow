import Foundation

public struct TimelineZoomSegment: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let scale: Double
    public let origin: ZoomKeyframeOrigin
    public let representativeKeyframeID: UUID
    public let easing: ZoomEasingPreset
    public let enterDuration: TimeInterval
    public let exitDuration: TimeInterval

    public init(
        id: UUID,
        startTime: TimeInterval,
        endTime: TimeInterval,
        scale: Double,
        origin: ZoomKeyframeOrigin,
        representativeKeyframeID: UUID,
        easing: ZoomEasingPreset = .cubic,
        enterDuration: TimeInterval = 0.7,
        exitDuration: TimeInterval = 0.7
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.scale = scale
        self.origin = origin
        self.representativeKeyframeID = representativeKeyframeID
        self.easing = easing
        self.enterDuration = enterDuration
        self.exitDuration = exitDuration
    }
}

public enum ZoomTrackHitZone: Equatable, Sendable {
    case empty
    case move(UUID)
    case resize(UUID, leading: Bool)
}

extension EditorTimelineMath {
    public static func zoomSegments(
        from animations: [ZoomAnimationClip],
        duration: TimeInterval
    ) -> [TimelineZoomSegment] {
        guard duration.isFinite, duration > 0 else { return [] }
        return animations
            .filter { $0.startTime.isFinite && $0.endTime.isFinite && $0.endTime > $0.startTime }
            .map { clip in
                TimelineZoomSegment(
                    id: clip.id,
                    startTime: min(max(clip.startTime, 0), duration),
                    endTime: min(max(clip.endTime, 0), duration),
                    scale: clip.scale,
                    origin: clip.origin,
                    representativeKeyframeID: clip.id,
                    easing: clip.easing,
                    enterDuration: clip.enterDuration,
                    exitDuration: clip.exitDuration
                )
            }
            .filter { $0.endTime - $0.startTime > 0.001 }
            .sorted { $0.startTime < $1.startTime }
    }
    /// 缩放轨道的指针命中测试。与 `zoomTimeline` 的布局公式保持一致：片段条
    /// 垂直居中、最短渲染宽度 14pt、手柄仅对选中/悬停的片段出现。命中的唯一
    /// 消费者是轨道级单一拖动手势——不再把创建/移动/调整拆成三个相互竞争的
    /// 手势（兄弟手势竞争曾让空白创建手势抢走片段上的每一次按下）。
    public static func zoomHitZone(
        x: Double,
        y: Double,
        segments: [TimelineZoomSegment],
        width: Double,
        duration: TimeInterval,
        selectedID: UUID?,
        hoveredID: UUID?,
        trackHeight: Double = 56,
        barHeight: Double = 42,
        minimumSegmentWidth: Double = 14,
        segmentsAreOrdered: Bool = false
    ) -> ZoomTrackHitZone {
        guard width.isFinite, width > 0, duration.isFinite, duration > 0,
              x.isFinite, y.isFinite else { return .empty }
        let barMinY = (trackHeight - barHeight) / 2
        let barMaxY = barMinY + barHeight
        guard y >= barMinY, y <= barMaxY else { return .empty }
        func zone(for segment: TimelineZoomSegment) -> ZoomTrackHitZone? {
            let startX = segment.startTime / duration * width
            let segmentWidth = max(
                (segment.endTime - segment.startTime) / duration * width,
                minimumSegmentWidth
            )
            guard x >= startX, x <= startX + segmentWidth else { return nil }
            if segment.id == selectedID || segment.id == hoveredID {
                let handleHalfWidth = min(9, segmentWidth * 0.35)
                if x - startX <= handleHalfWidth {
                    return .resize(segment.id, leading: true)
                }
                if startX + segmentWidth - x <= handleHalfWidth {
                    return .resize(segment.id, leading: false)
                }
            }
            return .move(segment.id)
        }

        if segmentsAreOrdered {
            guard let index = lastItemStartingAtOrBefore(
                x,
                in: segments,
                startX: { $0.startTime / duration * width }
            ) else { return .empty }
            return zone(for: segments[index]) ?? .empty
        }

        // 后声明的片段渲染在更上层；命中测试也从最上层开始。
        for segment in segments.reversed() {
            if let hit = zone(for: segment) { return hit }
        }
        return .empty
    }
    public static func zoomSegments(
        from keyframes: [ZoomKeyframe],
        duration: TimeInterval,
        baseScale: Double = 1
    ) -> [TimelineZoomSegment] {
        guard duration.isFinite, duration > 0 else { return [] }
        let ordered = keyframes
            .filter { $0.time.isFinite && $0.time >= 0 && $0.time <= duration }
            .sorted { lhs, rhs in
                lhs.time == rhs.time ? lhs.id.uuidString < rhs.id.uuidString : lhs.time < rhs.time
            }
        guard !ordered.isEmpty else { return [] }

        let zoomThreshold = baseScale + 0.000_1
        var segments: [TimelineZoomSegment] = []
        var index = 0
        while index < ordered.count {
            guard ordered[index].scale > zoomThreshold else {
                index += 1
                continue
            }

            let firstZoomedIndex = index
            let startIndex = max(firstZoomedIndex - 1, 0)
            var endIndex = firstZoomedIndex
            while endIndex + 1 < ordered.count,
                  ordered[endIndex + 1].scale > zoomThreshold {
                endIndex += 1
            }

            let startTime = min(max(ordered[startIndex].time, 0), duration)
            let rawEndTime: TimeInterval
            if endIndex + 1 < ordered.count {
                rawEndTime = ordered[endIndex + 1].time
            } else {
                rawEndTime = duration
            }
            let endTime = min(max(rawEndTime, startTime), duration)
            let zoomedFrames = Array(ordered[firstZoomedIndex...endIndex])
            let representative = zoomedFrames.max { lhs, rhs in
                if lhs.scale == rhs.scale { return lhs.time < rhs.time }
                return lhs.scale < rhs.scale
            } ?? ordered[firstZoomedIndex]
            let origin: ZoomKeyframeOrigin = zoomedFrames.contains { $0.origin == .manual }
                ? .manual : .automatic

            if endTime - startTime > 0.001 {
                segments.append(
                    TimelineZoomSegment(
                        id: representative.id,
                        startTime: startTime,
                        endTime: endTime,
                        scale: representative.scale,
                        origin: origin,
                        representativeKeyframeID: representative.id,
                        easing: .cubic,
                        enterDuration: 0.55,
                        exitDuration: 0.55
                    )
                )
            }
            index = endIndex + 1
        }
        return segments
    }
}
