import Foundation

public struct ZoomAnimationClip: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var startTime: TimeInterval
    public var endTime: TimeInterval
    public var scale: Double
    public var focus: NormalizedPoint
    public var origin: ZoomKeyframeOrigin
    public var easing: ZoomEasingPreset
    public var customCurve: ZoomBezierCurve
    public var enterDuration: TimeInterval
    public var exitDuration: TimeInterval
    /// Ripple-cut continuation phase. Zero is an ordinary authored clip.
    public var enterProgressOffset: Double
    public var exitProgressOffset: Double
    /// 拆分保留原进入曲线的终点；右段沿同一源片段继续采样。
    public var enterProgressEnd: Double
    public var entryContinuationID: UUID?
    public var focusEffect: FocusEffect?
    /// User intent survives ripple edits and temporary neighbour constraints.
    /// The ordinary durations remain the resolved windows for existing callers.
    public var preferredEnterDuration: TimeInterval?
    public var preferredExitDuration: TimeInterval?

    public init(
        id: UUID = UUID(),
        startTime: TimeInterval,
        endTime: TimeInterval,
        scale: Double = 1.6,
        focus: NormalizedPoint = NormalizedPoint(x: 0.5, y: 0.5),
        origin: ZoomKeyframeOrigin = .manual,
        easing: ZoomEasingPreset = .cubic,
        customCurve: ZoomBezierCurve = .cubic,
        enterDuration: TimeInterval = 0.7,
        exitDuration: TimeInterval = 0.7,
        enterProgressOffset: Double = 0,
        exitProgressOffset: Double = 0,
        focusEffect: FocusEffect? = nil,
        preferredEnterDuration: TimeInterval? = nil,
        preferredExitDuration: TimeInterval? = nil,
        enterProgressEnd: Double = 1,
        entryContinuationID: UUID? = nil
    ) {
        self.id = id
        self.startTime = max(startTime, 0)
        self.endTime = max(endTime, self.startTime)
        self.scale = max(scale, 1)
        self.focus = focus.constrained(to: ZoomViewportTransform.focusEdgeInset)
        self.origin = origin
        self.easing = easing
        self.customCurve = customCurve
        self.enterDuration = min(max(enterDuration, 0), 5)
        self.exitDuration = min(max(exitDuration, 0), 5)
        self.enterProgressOffset = min(max(enterProgressOffset, 0), 1)
        self.exitProgressOffset = min(max(exitProgressOffset, 0), 1)
        self.enterProgressEnd = min(max(enterProgressEnd, self.enterProgressOffset), 1)
        self.entryContinuationID = entryContinuationID
        self.focusEffect = focusEffect
        self.preferredEnterDuration = preferredEnterDuration
        self.preferredExitDuration = preferredExitDuration
    }

    public var duration: TimeInterval {
        max(endTime - startTime, 0)
    }

    public var effectEndTime: TimeInterval {
        endTime + exitDuration
    }

    private enum CodingKeys: String, CodingKey {
        case id, startTime, endTime, scale, focus, origin, easing
        case customCurve, enterDuration, exitDuration
        case enterProgressOffset, exitProgressOffset
        case focusEffect
        case preferredEnterDuration, preferredExitDuration
        case enterProgressEnd, entryContinuationID
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            startTime: try container.decode(TimeInterval.self, forKey: .startTime),
            endTime: try container.decode(TimeInterval.self, forKey: .endTime),
            scale: try container.decodeIfPresent(Double.self, forKey: .scale) ?? 1.6,
            focus: try container.decodeIfPresent(NormalizedPoint.self, forKey: .focus)
                ?? NormalizedPoint(x: 0.5, y: 0.5),
            origin: try container.decodeIfPresent(ZoomKeyframeOrigin.self, forKey: .origin) ?? .manual,
            easing: try container.decodeIfPresent(ZoomEasingPreset.self, forKey: .easing) ?? .cubic,
            customCurve: try container.decodeIfPresent(ZoomBezierCurve.self, forKey: .customCurve) ?? .cubic,
            enterDuration: try container.decodeIfPresent(TimeInterval.self, forKey: .enterDuration) ?? 0.55,
            exitDuration: try container.decodeIfPresent(TimeInterval.self, forKey: .exitDuration) ?? 0.55,
            enterProgressOffset: try container.decodeIfPresent(Double.self, forKey: .enterProgressOffset) ?? 0,
            exitProgressOffset: try container.decodeIfPresent(Double.self, forKey: .exitProgressOffset) ?? 0,
            focusEffect: try container.decodeIfPresent(FocusEffect.self, forKey: .focusEffect),
            preferredEnterDuration: try container.decodeIfPresent(TimeInterval.self, forKey: .preferredEnterDuration),
            preferredExitDuration: try container.decodeIfPresent(TimeInterval.self, forKey: .preferredExitDuration),
            enterProgressEnd: try container.decodeIfPresent(Double.self, forKey: .enterProgressEnd) ?? 1,
            entryContinuationID: try container.decodeIfPresent(UUID.self, forKey: .entryContinuationID)
        )
    }

    public static func migrating(
        keyframes: [ZoomKeyframe],
        defaultEasing: ZoomEasingPreset = .cubic,
        baseScale: Double = 1
    ) -> [ZoomAnimationClip] {
        let ordered = keyframes
            .filter { $0.time.isFinite && $0.time >= 0 }
            .sorted { lhs, rhs in
                lhs.time == rhs.time ? lhs.id.uuidString < rhs.id.uuidString : lhs.time < rhs.time
            }
        guard !ordered.isEmpty else { return [] }

        let threshold = baseScale + 0.000_1
        var result: [ZoomAnimationClip] = []
        var index = 0
        while index < ordered.count {
            guard ordered[index].scale > threshold else {
                index += 1
                continue
            }
            let firstZoomedIndex = index
            var lastZoomedIndex = index
            while lastZoomedIndex + 1 < ordered.count,
                  ordered[lastZoomedIndex + 1].scale > threshold {
                lastZoomedIndex += 1
            }
            let startIndex = max(firstZoomedIndex - 1, 0)
            let start = ordered[startIndex].time
            let end = lastZoomedIndex + 1 < ordered.count
                ? ordered[lastZoomedIndex + 1].time
                : max(ordered[lastZoomedIndex].time + 0.6, start + 0.6)
            let frames = Array(ordered[firstZoomedIndex...lastZoomedIndex])
            let representative = frames.max { lhs, rhs in
                lhs.scale == rhs.scale ? lhs.time < rhs.time : lhs.scale < rhs.scale
            } ?? ordered[firstZoomedIndex]
            let origin: ZoomKeyframeOrigin = frames.contains { $0.origin == .manual }
                ? .manual : .automatic
            if end - start > 0.01 {
                result.append(
                    ZoomAnimationClip(
                        startTime: start,
                        endTime: end,
                        scale: representative.scale,
                        focus: representative.focus,
                        origin: origin,
                        easing: defaultEasing
                    )
                )
            }
            index = lastZoomedIndex + 1
        }
        return result
    }
}

public struct ZoomKeyframe: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var time: TimeInterval
    public var scale: Double
    public var focus: NormalizedPoint
    public var origin: ZoomKeyframeOrigin

    public init(
        id: UUID = UUID(),
        time: TimeInterval,
        scale: Double,
        focus: NormalizedPoint,
        origin: ZoomKeyframeOrigin = .automatic
    ) {
        self.id = id
        self.time = time
        self.scale = scale
        self.focus = focus
        self.origin = origin
    }

    private enum CodingKeys: String, CodingKey {
        case id, time, scale, focus, origin
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        time = try container.decode(TimeInterval.self, forKey: .time)
        scale = try container.decode(Double.self, forKey: .scale)
        focus = try container.decode(NormalizedPoint.self, forKey: .focus)
        origin = try container.decodeIfPresent(ZoomKeyframeOrigin.self, forKey: .origin)
            ?? .automatic
    }
}
