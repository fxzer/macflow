import Foundation

extension EditorTimelineMath {    /// 把一次拖动/点选的范围拟合进两段之间的空隙：落在回落窗口"洞口"里时
    /// 吸到相接，间隙再小也尽量放下（贴合两侧、缩短回落窗口、最短 0.08s），
    /// 只有完全没有空隙时才拒绝创建。
    public static func fitZoomAnimation(
        start: TimeInterval,
        end: TimeInterval,
        among animations: [ZoomAnimationClip],
        duration: TimeInterval,
        scale: Double = 1.6,
        focus: NormalizedPoint = NormalizedPoint(x: 0.5, y: 0.5),
        origin: ZoomKeyframeOrigin = .automatic,
        easing: ZoomEasingPreset = .cubic,
        transitionDuration: TimeInterval = 0.7
    ) -> ZoomAnimationClip? {
        guard duration.isFinite, duration > 0 else { return nil }
        let rawStart = min(max(min(start, end), 0), duration)
        let (previous, next) = creationNeighbours(
            at: rawStart,
            in: animations,
            startTime: { $0.startTime },
            itemsAreOrdered: false
        )
        let lowerTouch = previous?.endTime ?? 0
        let lowerClear = previous.map {
            $0.endTime + effectiveExitDuration(of: $0, defaultExit: transitionDuration)
        } ?? 0
        let upper = next?.startTime ?? duration
        guard upper - lowerTouch > 0.001 else { return nil }

        let minimumDuration = 0.08
        var s = min(max(min(start, end), lowerTouch), upper)
        // 起点落入洞口：吸到与前一段相接。
        if s < lowerClear { s = lowerTouch }
        let isClick = abs(end - start) < 0.08
        let requestedLength: TimeInterval
        if isClick {
            requestedLength = min(1.5, max(duration * 0.2, 0.6))
        } else {
            requestedLength = max(abs(end - start), minimumDuration)
        }
        var e = s + requestedLength
        if e > upper {
            e = upper
            // 保持长度优先：整段左移进空隙；空隙连最短时长都放不下时，
            // 缩成刚好填满空隙（两端相接）。
            let shifted = max(e - requestedLength, lowerTouch)
            if upper - shifted >= minimumDuration {
                s = shifted
            } else {
                s = lowerTouch
            }
        }
        guard e - s >= minimumDuration - 0.000_1, e - s > 0.001 else { return nil }
        // 回落窗口适配剩余间隙（可短，不留就相接下一段）。
        let fittedExit = min(transitionDuration, max(upper - e, 0))
        return ZoomAnimationClip(
            startTime: s,
            endTime: e,
            scale: scale,
            focus: focus,
            origin: origin,
            easing: easing,
            enterDuration: transitionDuration,
            exitDuration: fittedExit,
            preferredEnterDuration: transitionDuration,
            preferredExitDuration: transitionDuration
        )
    }
    public static func manualZoomAnimation(
        start: TimeInterval,
        end: TimeInterval,
        duration: TimeInterval,
        scale: Double = 1.6,
        focus: NormalizedPoint = NormalizedPoint(x: 0.5, y: 0.5),
        easing: ZoomEasingPreset = .cubic,
        transitionDuration: TimeInterval = 0.7
    ) -> ZoomAnimationClip? {
        guard duration.isFinite, duration > 0 else { return nil }
        let rawStart = min(max(min(start, end), 0), duration)
        let draggedDuration = abs(end - start)
        let requestedEnd = draggedDuration < 0.08
            ? min(rawStart + min(1.5, max(duration * 0.2, 0.6)), duration)
            : min(max(max(start, end), 0), duration)
        let minimumDuration = min(0.24, max(duration - rawStart, 0))
        let rangeEnd = min(max(requestedEnd, rawStart + minimumDuration), duration)
        guard rangeEnd - rawStart > 0.01 else { return nil }
        return ZoomAnimationClip(
            startTime: rawStart,
            endTime: rangeEnd,
            scale: scale,
            focus: focus,
            origin: .manual,
            easing: easing,
            enterDuration: transitionDuration,
            exitDuration: transitionDuration
        )
    }
    public static func manualZoomRangeKeyframes(
        start: TimeInterval,
        end: TimeInterval,
        duration: TimeInterval,
        scale: Double = 1.6,
        focus: NormalizedPoint = NormalizedPoint(x: 0.5, y: 0.5)
    ) -> [ZoomKeyframe] {
        guard duration.isFinite, duration > 0 else { return [] }
        let rawStart = min(max(min(start, end), 0), duration)
        let draggedDuration = abs(end - start)
        let requestedEnd = draggedDuration < 0.08
            ? min(rawStart + min(1.5, max(duration * 0.2, 0.6)), duration)
            : min(max(max(start, end), 0), duration)
        let minimumDuration = min(0.6, max(duration - rawStart, 0))
        let rangeEnd = min(max(requestedEnd, rawStart + minimumDuration), duration)
        guard rangeEnd - rawStart > 0.01 else { return [] }

        let transition = min(0.28, (rangeEnd - rawStart) * 0.3)
        let zoomInTime = rawStart + transition
        let zoomOutTime = max(rangeEnd - transition, zoomInTime + 0.001)
        return [
            ZoomKeyframe(time: rawStart, scale: 1, focus: focus, origin: .manual),
            ZoomKeyframe(time: zoomInTime, scale: max(scale, 1), focus: focus, origin: .manual),
            ZoomKeyframe(time: zoomOutTime, scale: max(scale, 1), focus: focus, origin: .manual),
            ZoomKeyframe(time: rangeEnd, scale: 1, focus: focus, origin: .manual),
        ]
    }
    public static func split(
        animation: ZoomAnimationClip,
        at time: TimeInterval,
        minimumDuration: TimeInterval = 0.16
    ) -> (ZoomAnimationClip, ZoomAnimationClip)? {
        let splitTime = min(max(time, animation.startTime), animation.endTime)
        guard splitTime - animation.startTime >= minimumDuration,
              animation.endTime - splitTime >= minimumDuration else { return nil }
        var left = animation
        left.preserveTransitionIntent()
        left.endTime = splitTime
        left.exitDuration = 0
        var right = animation
        right.preserveTransitionIntent()
        right.id = UUID()
        right.startTime = splitTime
        let entryDuration = min(animation.enterDuration, animation.duration)
        let elapsed = splitTime - animation.startTime
        if entryDuration > 0.001, elapsed < entryDuration {
            let progress = animation.enterProgressOffset
                + (animation.enterProgressEnd - animation.enterProgressOffset) * elapsed / entryDuration
            left.enterDuration = elapsed
            left.enterProgressEnd = progress
            right.enterDuration = entryDuration - elapsed
            right.enterProgressOffset = progress
            right.entryContinuationID = animation.entryContinuationID ?? animation.id
        } else {
            right.enterDuration = 0
            right.enterProgressOffset = animation.enterProgressEnd
            right.entryContinuationID = animation.entryContinuationID ?? animation.id
        }
        return (left, right)
    }
    /// 相邻两段缩放的合法关系：片段区间不重叠，且要么"相接"（间隙在容差内，
    /// 前一段的退出过渡休眠、后一段从前一段状态过渡），要么给前一段留足整个
    /// 退出回落窗口。落在窗口中段（没接上又没让开）会在视觉上把回落拦腰切断。
    public static func zoomSequenceIsValid(
        previous: ZoomAnimationClip,
        next: ZoomAnimationClip,
        previousExit: TimeInterval? = nil
    ) -> Bool {
        guard next.startTime >= previous.endTime - 0.000_1 else { return false }
        guard next.startTime - previous.endTime > ZoomInterpolator.adjacencyTolerance else {
            return true
        }
        let exit = previousExit ?? previous.exitDuration
        return next.startTime >= previous.endTime + exit - 0.000_1
    }
    /// 没有显式退出时长的片段在成为结尾时按默认过渡计（回落总是平滑的）。
    public static func effectiveExitDuration(
        of clip: ZoomAnimationClip,
        defaultExit: TimeInterval
    ) -> TimeInterval {
        clip.requestedExitDuration(defaultTransition: defaultExit)
    }
    /// 拖动/调整一段缩放后修复退出时长：被编辑片段及其前驱一旦不再与后一段
    /// 相接就成为"结尾"——退出时长为 0 时补上默认过渡，避免结尾瞬跳回 1×。
    /// 补上的时长按剩余间隙封顶：超出间隙会让 effectEndTime 越过邻居起点，
    /// 提交校验失败、整个拖动被回滚（用户看到的是"松手又缩回去了"）。
    /// 仍相接的片段保持不变（退出时长继续休眠）。
    public static func exitNormalizations(
        afterEditing id: UUID,
        among animations: [ZoomAnimationClip],
        defaultExit: TimeInterval
    ) -> [ZoomAnimationClip] {
        guard let edited = animations.first(where: { $0.id == id }) else { return [] }
        var predecessor: ZoomAnimationClip?
        var successor: ZoomAnimationClip?
        for candidate in animations where candidate.id != id {
            if zoomAnimationPrecedes(candidate, edited) {
                if predecessor == nil || zoomAnimationPrecedes(predecessor!, candidate) {
                    predecessor = candidate
                }
            } else if successor == nil || zoomAnimationPrecedes(candidate, successor!) {
                successor = candidate
            }
        }

        var patches: [ZoomAnimationClip] = []
        func appendPatch(
            for clip: ZoomAnimationClip,
            followedBy next: ZoomAnimationClip?
        ) {
            let touchesSuccessor = next.map {
                abs($0.startTime - clip.endTime) <= ZoomInterpolator.adjacencyTolerance
            } ?? false
            guard !touchesSuccessor else { return }
            let requested = clip.requestedExitDuration(defaultTransition: defaultExit)
            let available = next.map { $0.startTime - clip.endTime }
                ?? requested
            var patched = clip
            patched.preserveTransitionIntent(defaultTransition: defaultExit)
            patched.exitDuration = min(requested, max(available, 0))
            if patched.exitDuration > clip.exitDuration + 0.000_001 {
                patched.exitProgressOffset = 0
            }
            if patched != clip { patches.append(patched) }
        }
        if let predecessor { appendPatch(for: predecessor, followedBy: edited) }
        appendPatch(for: edited, followedBy: successor)
        return patches
    }
    public static func moving(
        animation: ZoomAnimationClip,
        to proposedStart: TimeInterval,
        among animations: [ZoomAnimationClip],
        duration: TimeInterval,
        defaultExit: TimeInterval = 0.7
    ) -> ZoomAnimationClip {
        let (previous, next) = zoomAnimationNeighbours(
            of: animation,
            among: animations
        )
        let previousEnd = previous?.endTime ?? 0
        let previousClear = previousEnd + (previous.map {
            effectiveExitDuration(of: $0, defaultExit: defaultExit)
        } ?? 0)
        let nextStart = next?.startTime ?? duration
        let ownExit = effectiveExitDuration(of: animation, defaultExit: defaultExit)
        let touchStart = nextStart - animation.duration
        // 间隙连片段区间本身都放不下（贴住两侧也不够长）：拒绝移动。
        guard touchStart >= previousEnd - 0.000_1 else { return animation }

        func isValid(_ start: TimeInterval) -> Bool {
            let touchesPrevious = start <= previousEnd + ZoomInterpolator.adjacencyTolerance
            let clearsPrevious = start >= previousClear - 0.000_1
            let end = start + animation.duration
            let touchesNext = nextStart - end <= ZoomInterpolator.adjacencyTolerance
            let clearsNext = end + ownExit <= nextStart + 0.000_1
            return (touchesPrevious || clearsPrevious) && (touchesNext || clearsNext)
        }

        // 自由夹取到绝对边界；落入"洞口"时吸附到最近的合法位置（磁吸相接）。
        var start = min(max(proposedStart, previousEnd), touchStart)
        if !isValid(start) {
            let candidates = [
                previousEnd, previousClear,
                touchStart, touchStart - ownExit,
            ].filter { isValid($0) && $0 >= previousEnd - 0.000_1 && $0 <= touchStart + 0.000_1 }
            guard let snapped = candidates.min(by: {
                abs($0 - proposedStart) < abs($1 - proposedStart)
            }) else { return animation }
            start = snapped
        }
        var moved = animation
        moved.startTime = start
        moved.endTime = start + animation.duration
        if abs(start - animation.startTime) > 0.000_001 {
            moved.preserveTransitionIntent(defaultTransition: defaultExit)
            moved.detachEntryContinuation()
            moved.exitProgressOffset = 0
        }
        return moved
    }
    public static func resizing(
        animation: ZoomAnimationClip,
        proposedStart: TimeInterval? = nil,
        proposedEnd: TimeInterval? = nil,
        among animations: [ZoomAnimationClip],
        duration: TimeInterval,
        minimumDuration: TimeInterval = 0.16,
        defaultExit: TimeInterval = 0.7
    ) -> ZoomAnimationClip {
        let (previous, next) = zoomAnimationNeighbours(
            of: animation,
            among: animations
        )
        let previousEnd = previous?.endTime ?? 0
        let previousClear = previousEnd + (previous.map {
            effectiveExitDuration(of: $0, defaultExit: defaultExit)
        } ?? 0)
        let nextStart = next?.startTime ?? duration
        let ownExit = effectiveExitDuration(of: animation, defaultExit: defaultExit)
        var resized = animation
        if let proposedStart {
            let lowerBound = previousEnd
            let upperBound = animation.endTime - minimumDuration
            func isValid(_ start: TimeInterval) -> Bool {
                guard start <= upperBound + 0.000_1 else { return false }
                return start <= previousEnd + ZoomInterpolator.adjacencyTolerance
                    || start >= previousClear - 0.000_1
            }
            var start = min(max(proposedStart, lowerBound), max(upperBound, lowerBound))
            if !isValid(start) {
                let candidates = [previousEnd, previousClear, upperBound]
                    .filter { isValid($0) && $0 >= lowerBound - 0.000_1 }
                guard let snapped = candidates.min(by: {
                    abs($0 - proposedStart) < abs($1 - proposedStart)
                }) else { return animation }
                start = snapped
            }
            resized.startTime = start
            if abs(start - animation.startTime) > 0.000_001 {
                resized.preserveTransitionIntent(defaultTransition: defaultExit)
                resized.detachEntryContinuation()
            }
        }
        if let proposedEnd {
            let lowerBound = animation.startTime + minimumDuration
            let upperBound = nextStart
            func isValid(_ end: TimeInterval) -> Bool {
                guard end >= lowerBound - 0.000_1 else { return false }
                return nextStart - end <= ZoomInterpolator.adjacencyTolerance
                    || end + ownExit <= nextStart + 0.000_1
            }
            var end = min(max(proposedEnd, lowerBound), max(upperBound, lowerBound))
            if !isValid(end) {
                let candidates = [nextStart, nextStart - ownExit, lowerBound]
                    .filter { isValid($0) && $0 <= upperBound + 0.000_1 }
                guard let snapped = candidates.min(by: {
                    abs($0 - proposedEnd) < abs($1 - proposedEnd)
                }) else { return animation }
                end = snapped
            }
            resized.endTime = end
            if abs(end - animation.endTime) > 0.000_001 {
                resized.preserveTransitionIntent(defaultTransition: defaultExit)
                if resized.enterProgressEnd < 1 {
                    resized.detachEntryContinuation()
                }
                resized.exitProgressOffset = 0
            }
        }
        return resized
    }
    private static func zoomAnimationNeighbours(
        of animation: ZoomAnimationClip,
        among animations: [ZoomAnimationClip]
    ) -> (previous: ZoomAnimationClip?, next: ZoomAnimationClip?) {
        var previous: ZoomAnimationClip?
        var next: ZoomAnimationClip?
        for candidate in animations where candidate.id != animation.id {
            if candidate.startTime < animation.startTime - 0.000_1 {
                if previous == nil || zoomAnimationPrecedes(previous!, candidate) {
                    previous = candidate
                }
            } else if candidate.startTime >= animation.endTime - 0.000_1,
                      next == nil || zoomAnimationPrecedes(candidate, next!) {
                next = candidate
            }
        }
        return (previous, next)
    }
    private static func zoomAnimationPrecedes(
        _ lhs: ZoomAnimationClip,
        _ rhs: ZoomAnimationClip
    ) -> Bool {
        lhs.startTime == rhs.startTime
            ? lhs.id.uuidString < rhs.id.uuidString
            : lhs.startTime < rhs.startTime
    }
}
