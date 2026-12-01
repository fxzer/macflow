import Foundation

public struct ZoomAnimationTrack: Equatable, Sendable {
    public let animations: [ZoomAnimationClip]
    public let outputDuration: TimeInterval?
    private let authoredAnimations: [ZoomAnimationClip]
    private let animationIndicesByID: [UUID: Int]
    private let entryRootIndices: [Int]
    private let automaticFocusClips: [UUID: ZoomAnimationClip]
    /// Prefix maxima retain the former last-active-wins behaviour even if a
    /// caller constructs an unvalidated overlapping track. Valid project
    /// timelines normally inspect only the one binary-searched candidate.
    private let prefixMaximumEffectEnd: [TimeInterval]

    public init(_ authoredAnimations: [ZoomAnimationClip], outputDuration: TimeInterval? = nil) {
        self.authoredAnimations = authoredAnimations
        self.outputDuration = outputDuration
        let animations = outputDuration.map {
            ZoomTransitionResolution.resolve(authoredAnimations, outputDuration: $0)
        } ?? authoredAnimations
        var ordered: [ZoomAnimationClip]
        if TimelineTrackOrdering.zoomAnimationsNeedRepair(animations) {
            ordered = animations
                .filter { $0.duration > 0.001 }
                .sorted { lhs, rhs in
                    lhs.startTime == rhs.startTime
                        ? lhs.id.uuidString < rhs.id.uuidString
                        : lhs.startTime < rhs.startTime
                }
        } else {
            ordered = animations
        }
        var indicesByID: [UUID: Int] = [:]
        var roots = Array(ordered.indices)
        for index in ordered.indices {
            guard ordered[index].entryContinuationID != nil else { continue }
            if index > 0 {
                let clip = ordered[index]
                let root = roots[index - 1]
                let source = ordered[root]
                let previous = ordered[index - 1]
                if clip.continuesEntry(of: source, after: previous) {
                    roots[index] = root
                    continue
                }
            }
            // 来源被删除、移动或改写后，这一段恢复为普通可编辑的进入动画。
            ordered[index].detachEntryContinuation()
        }
        self.animations = ordered
        for (index, animation) in ordered.enumerated() where indicesByID[animation.id] == nil {
            indicesByID[animation.id] = index
        }
        animationIndicesByID = indicesByID
        entryRootIndices = roots
        var focusClips: [UUID: ZoomAnimationClip] = [:]
        for index in self.animations.indices {
            let root = roots[index]
            var source = self.animations[root]
            if root != index || source.enterProgressEnd < 1 {
                let phaseSpan = source.enterProgressEnd - source.enterProgressOffset
                if phaseSpan > 0.000_001 {
                    source.enterDuration /= phaseSpan
                    source.enterDuration *= 1 - source.enterProgressOffset
                }
                source.enterProgressEnd = 1
            }
            source.endTime = self.animations[index].endTime
            focusClips[self.animations[root].id] = source
        }
        automaticFocusClips = focusClips
        var maximumEffectEnd = -TimeInterval.infinity
        let indexedAnimations = self.animations
        prefixMaximumEffectEnd = indexedAnimations.indices.map { index in
            let clip = indexedAnimations[index]
            let next = index + 1 < indexedAnimations.count ? indexedAnimations[index + 1] : nil
            let bridgeEnd = next.flatMap {
                abs($0.startTime - clip.endTime) <= ZoomInterpolator.adjacencyTolerance ? $0.startTime : nil
            } ?? clip.effectEndTime
            maximumEffectEnd = max(maximumEffectEnd, clip.effectEndTime, bridgeEnd)
            return maximumEffectEnd
        }
    }

    public func bounded(to duration: TimeInterval?) -> ZoomAnimationTrack {
        guard let duration, duration != outputDuration else { return self }
        return ZoomAnimationTrack(authoredAnimations, outputDuration: duration)
    }

    public func sample(
        at time: TimeInterval,
        motion: MotionStyle = MotionStyle(),
        automaticFocus: NormalizedPoint? = nil,
        inheritedAutomaticFocus: NormalizedPoint? = nil,
        inheritedAutomaticFocuses: [UUID: NormalizedPoint] = [:],
        reanchorAutomaticEntry: Bool = false
    ) -> ZoomSample {
        guard let index = activeClipIndex(at: time) else {
            return ZoomSample(scale: 1, focus: NormalizedPoint(x: 0.5, y: 0.5), framingProgress: 0)
        }
        return sampleClip(index, at: time, motion: motion, automaticFocus: automaticFocus,
                          inheritedAutomaticFocus: inheritedAutomaticFocus,
                          inheritedAutomaticFocuses: inheritedAutomaticFocuses,
                          reanchorAutomaticEntry: reanchorAutomaticEntry)
    }

    private func sampleClip(
        _ index: Int, at time: TimeInterval, motion: MotionStyle,
        automaticFocus: NormalizedPoint?, inheritedAutomaticFocus: NormalizedPoint?,
        inheritedAutomaticFocuses: [UUID: NormalizedPoint],
        reanchorAutomaticEntry: Bool
    ) -> ZoomSample {
        let clip = animations[index]
        let root = entryRootIndices[index]
        let source = animations[root]
        var inherited: ZoomSample?
        if root > 0 {
            let previous = animations[root - 1]
            if abs(previous.endTime - source.startTime) <= ZoomInterpolator.adjacencyTolerance {
                let previousFocus = inheritedAutomaticFocuses[previous.id] ?? inheritedAutomaticFocus
                if previous.enterProgressEnd < 1 {
                    inherited = sampleClip(
                        root - 1, at: previous.endTime, motion: motion,
                        automaticFocus: previousFocus,
                        inheritedAutomaticFocus: nil,
                        inheritedAutomaticFocuses: inheritedAutomaticFocuses,
                        reanchorAutomaticEntry: false
                    )
                } else {
                    inherited = ZoomSample(scale: previous.scale,
                        focus: ZoomInterpolator.automaticTargetFocus(for: previous,
                            automaticFocus: previousFocus), framingProgress: 1,
                        isAutomaticFocus: previous.origin == .automatic)
                }
            }
        }
        let bridgesNext = index + 1 < animations.count
            && abs(animations[index + 1].startTime - clip.endTime) <= ZoomInterpolator.adjacencyTolerance
        return ZoomInterpolator.sample(orderedAnimations: animations, activeClipIndex: index,
            at: bridgesNext ? min(time, clip.endTime) : time, motion: motion,
            automaticFocus: automaticFocus, inheritedStart: inherited,
            reanchorAutomaticEntry: reanchorAutomaticEntry)
    }

    /// 拆分片段共用原始跟随时钟，避免重置死区与弹簧速度。
    public func automaticFocusClip(for clip: ZoomAnimationClip) -> ZoomAnimationClip {
        guard let index = animationIndicesByID[clip.id] else { return clip }
        return automaticFocusClips[animations[entryRootIndices[index]].id] ?? clip
    }

    public func entryPreviousClip(to clip: ZoomAnimationClip) -> ZoomAnimationClip? {
        guard let index = animationIndicesByID[clip.id] else { return nil }
        return adjacentPreviousClip(to: animations[entryRootIndices[index]])
    }

    /// The clip whose focus policy is active at this output time. This shares
    /// the exact last-active-wins rule used by `sample`.
    public func activeClip(at time: TimeInterval) -> ZoomAnimationClip? {
        activeClipIndex(at: time).map { animations[$0] }
    }

    public func clip(id: UUID) -> ZoomAnimationClip? {
        animationIndicesByID[id].map { animations[$0] }
    }

    public func activeAutomaticClip(at time: TimeInterval) -> ZoomAnimationClip? {
        guard let clip = activeClip(at: time), clip.origin == .automatic else {
            return nil
        }
        return clip
    }

    /// Returns the clip whose held camera state must be inherited by `clip`.
    /// Keeping this lookup on the sorted track lets preview and export resolve
    /// the same boundary state without rebuilding or re-sorting animations.
    public func adjacentPreviousClip(to clip: ZoomAnimationClip) -> ZoomAnimationClip? {
        guard let index = animationIndicesByID[clip.id],
              index > animations.startIndex else { return nil }
        let previous = animations[index - 1]
        guard abs(previous.endTime - clip.startTime)
                <= ZoomInterpolator.adjacencyTolerance else { return nil }
        return previous
    }

    private func activeClipIndex(at time: TimeInterval) -> Int? {
        guard time.isFinite, !animations.isEmpty else { return nil }
        var lower = animations.startIndex
        var upper = animations.endIndex
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if animations[middle].startTime <= time {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        guard lower > animations.startIndex else { return nil }
        var index = lower - 1
        while true {
            let clip = animations[index]
            let bridgesNext = index + 1 < animations.count
                && abs(animations[index + 1].startTime - clip.endTime) <= ZoomInterpolator.adjacencyTolerance
                && time < animations[index + 1].startTime
            if time >= clip.startTime, time <= clip.effectEndTime || bridgesNext {
                return index
            }
            guard index > animations.startIndex,
                  prefixMaximumEffectEnd[index - 1] >= time else { return nil }
            index -= 1
        }
    }
}

