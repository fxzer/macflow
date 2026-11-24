import Foundation

public enum EditorTimelineMath {




    public static func clampedTime(
        atX x: Double,
        width: Double,
        duration: TimeInterval
    ) -> TimeInterval {
        guard width.isFinite, width > 0, duration.isFinite, duration > 0 else { return 0 }
        return min(max(x / width, 0), 1) * duration
    }

    public static func xPosition(
        for time: TimeInterval,
        width: Double,
        duration: TimeInterval
    ) -> Double {
        guard width.isFinite, width > 0, duration.isFinite, duration > 0 else { return 0 }
        return min(max(time / duration, 0), 1) * width
    }









    /// 运动轨道的指针命中测试：与缩放轨同一交互模型（片段条垂直居中、手柄
    /// 仅对选中/悬停片段出现），供轨道级单一拖动手势分发。
    public static func motionHitZone(
        x: Double,
        y: Double,
        timings: [(id: UUID, timing: TransitionTiming)],
        width: Double,
        duration: TimeInterval,
        selectedID: UUID?,
        hoveredID: UUID?,
        trackHeight: Double = 46,
        barHeight: Double = 36,
        minimumClipWidth: Double = 7,
        itemsAreOrdered: Bool = false
    ) -> ZoomTrackHitZone {
        motionHitZone(
            x: x,
            y: y,
            items: timings,
            id: { $0.id },
            timing: { $0.timing },
            width: width,
            duration: duration,
            selectedID: selectedID,
            hoveredID: hoveredID,
            trackHeight: trackHeight,
            barHeight: barHeight,
            minimumClipWidth: minimumClipWidth,
            itemsAreOrdered: itemsAreOrdered
        )
    }

    /// Generic fast path used by the editor's already ordered presentation
    /// clips. It avoids mapping the complete track to temporary tuples on every
    /// hover event. Legacy unordered inputs still receive deterministic z-order.
    public static func motionHitZone<Element>(
        x: Double,
        y: Double,
        items: [Element],
        id: (Element) -> UUID,
        timing: (Element) -> TransitionTiming,
        width: Double,
        duration: TimeInterval,
        selectedID: UUID?,
        hoveredID: UUID?,
        trackHeight: Double = 46,
        barHeight: Double = 36,
        minimumClipWidth: Double = 7,
        itemsAreOrdered: Bool = false
    ) -> ZoomTrackHitZone {
        guard width.isFinite, width > 0, duration.isFinite, duration > 0,
              x.isFinite, y.isFinite else { return .empty }
        let barMinY = (trackHeight - barHeight) / 2
        let barMaxY = barMinY + barHeight
        guard y >= barMinY, y <= barMaxY else { return .empty }

        func zone(for item: Element) -> ZoomTrackHitZone? {
            let clipID = id(item)
            let clipTiming = timing(item)
            let startX = clipTiming.startTime / duration * width
            let clipWidth = max(
                (clipTiming.endTime - clipTiming.startTime) / duration * width,
                minimumClipWidth
            )
            guard x >= startX, x <= startX + clipWidth else { return nil }
            if clipID == selectedID || clipID == hoveredID {
                let handleHalfWidth = min(8, clipWidth * 0.35)
                if x - startX <= handleHalfWidth {
                    return .resize(clipID, leading: true)
                }
                if startX + clipWidth - x <= handleHalfWidth {
                    return .resize(clipID, leading: false)
                }
            }
            return .move(clipID)
        }

        if itemsAreOrdered {
            guard let index = lastItemStartingAtOrBefore(
                x,
                in: items,
                startX: { timing($0).startTime / duration * width }
            ) else { return .empty }
            return zone(for: items[index]) ?? .empty
        }

        let isOrdered = items.indices.dropFirst().allSatisfy { index in
            !motionItemPrecedes(
                items[index],
                items[index - 1],
                id: id,
                timing: timing
            )
        }
        if isOrdered {
            for item in items.reversed() {
                if let hit = zone(for: item) { return hit }
            }
            return .empty
        }

        let orderedIndices = items.indices.sorted { lhs, rhs in
            motionItemPrecedes(items[lhs], items[rhs], id: id, timing: timing)
        }
        for index in orderedIndices.reversed() {
            if let hit = zone(for: items[index]) { return hit }
        }
        return .empty
    }

    /// 运动片段的创建拟合：与缩放创建同思路——起点落入前一段回落窗口"洞口"
    /// 时吸到相接，小间隙贴合两侧并适配回落窗口，完全没有空隙才返回 nil。
    public static func fitMotionTiming(
        start: TimeInterval,
        end: TimeInterval,
        among timings: [TransitionTiming],
        duration: TimeInterval,
        easing: ZoomEasingPreset = .cubic,
        returnDuration: TimeInterval,
        leadInDuration: TimeInterval? = nil,
        itemsAreOrdered: Bool = false
    ) -> TransitionTiming? {
        fitMotionTiming(
            start: start,
            end: end,
            among: timings,
            timing: { $0 },
            duration: duration,
            easing: easing,
            returnDuration: returnDuration,
            leadInDuration: leadInDuration,
            itemsAreOrdered: itemsAreOrdered
        )
    }

    /// Direct-item overload for editor presentation clips. The common hover
    /// path no longer builds a second full timing array before fitting a gap.
    public static func fitMotionTiming<Element>(
        start: TimeInterval,
        end: TimeInterval,
        among items: [Element],
        timing: (Element) -> TransitionTiming,
        duration: TimeInterval,
        easing: ZoomEasingPreset = .cubic,
        returnDuration: TimeInterval,
        leadInDuration: TimeInterval? = nil,
        itemsAreOrdered: Bool = false
    ) -> TransitionTiming? {
        guard duration.isFinite, duration > 0 else { return nil }
        let rawStart = min(max(min(start, end), 0), duration)
        let (previousItem, nextItem) = creationNeighbours(
            at: rawStart,
            in: items,
            startTime: { timing($0).startTime },
            itemsAreOrdered: itemsAreOrdered
        )
        let previous = previousItem.map(timing)
        let next = nextItem.map(timing)
        let lowerTouch = previous?.endTime ?? 0
        let lowerClear = previous.map {
            $0.endTime + ($0.returnDuration > 0.000_1 ? $0.returnDuration : returnDuration)
        } ?? 0
        let upper = next?.startTime ?? duration
        guard upper - lowerTouch > 0.001 else { return nil }

        let minimumDuration = 0.16
        var s = min(max(min(start, end), lowerTouch), upper)
        if s < lowerClear { s = lowerTouch }
        let isClick = abs(end - start) < 0.08
        let requestedLength: TimeInterval
        if isClick {
            requestedLength = min(1.2, max(duration * 0.15, 0.5))
        } else {
            requestedLength = max(abs(end - start), minimumDuration)
        }
        var e = s + requestedLength
        if e > upper {
            e = upper
            let shifted = max(e - requestedLength, lowerTouch)
            if upper - shifted >= minimumDuration {
                s = shifted
            } else {
                s = lowerTouch
            }
        }
        guard e - s >= minimumDuration - 0.000_1, e - s > 0.001 else { return nil }
        let fittedReturn = min(returnDuration, max(upper - e, 0))
        // 进入过渡按传入速度（默认整段），不超过整段时长，其余为保持
        let fittedLeadIn = min(max(leadInDuration ?? (e - s), 0), e - s)
        return TransitionTiming(
            startTime: s,
            duration: e - s,
            leadInDuration: fittedLeadIn,
            easing: easing,
            returnDuration: fittedReturn,
            preferredLeadInDuration: min(max(leadInDuration ?? (e - s), 0), 5),
            preferredReturnDuration: min(max(returnDuration, 0), 5)
        )
    }

    /// Finds the item immediately before/at the requested start and its direct
    /// successor without sorting or materializing another array. Canonical
    /// ordered tracks use binary search; two bounded scans preserve support for
    /// legacy unordered project inputs.
    static func creationNeighbours<Element>(
        at rawStart: TimeInterval,
        in items: [Element],
        startTime: (Element) -> TimeInterval,
        itemsAreOrdered: Bool
    ) -> (previous: Element?, next: Element?) {
        if itemsAreOrdered {
            var lower = 0
            var upper = items.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if startTime(items[middle]) <= rawStart + 0.000_1 {
                    lower = middle + 1
                } else {
                    upper = middle
                }
            }
            return (
                lower > 0 ? items[lower - 1] : nil,
                lower < items.count ? items[lower] : nil
            )
        }

        var previous: Element?
        var previousStart = -TimeInterval.infinity
        for item in items {
            let candidateStart = startTime(item)
            guard candidateStart <= rawStart + 0.000_1,
                  candidateStart >= previousStart else { continue }
            previous = item
            previousStart = candidateStart
        }

        let threshold = previous.map(startTime) ?? -1
        var next: Element?
        var nextStart = TimeInterval.infinity
        for item in items {
            let candidateStart = startTime(item)
            guard candidateStart > threshold + 0.000_1,
                  candidateStart < nextStart else { continue }
            next = item
            nextStart = candidateStart
        }
        return (previous, next)
    }

    static func lastItemStartingAtOrBefore<Element>(
        _ x: Double,
        in items: [Element],
        startX: (Element) -> Double
    ) -> Int? {
        var lower = 0
        var upper = items.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if startX(items[middle]) <= x {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower > 0 ? lower - 1 : nil
    }

    private static func motionItemPrecedes<Element>(
        _ lhs: Element,
        _ rhs: Element,
        id: (Element) -> UUID,
        timing: (Element) -> TransitionTiming
    ) -> Bool {
        let lhsTiming = timing(lhs)
        let rhsTiming = timing(rhs)
        return lhsTiming.startTime == rhsTiming.startTime
            ? id(lhs).uuidString < id(rhs).uuidString
            : lhsTiming.startTime < rhsTiming.startTime
    }

    /// 运动片段的回落归一：被编辑片段及其前驱一旦不再与后一段相接就成为
    /// "结尾"——回落时长为 0 时补上默认回落（避免结尾永久保持目标状态）。
    /// 与缩放同一规则：补上的时长按剩余间隙封顶，否则提交校验失败、拖动被
    /// 整体回滚（用户看到的是"缩回去了"）。
    public static func motionReturnNormalizations(
        afterEditing id: UUID,
        among timings: [(id: UUID, timing: TransitionTiming)],
        defaultReturn: TimeInterval
    ) -> [(id: UUID, timing: TransitionTiming)] {
        motionReturnNormalizations(
            afterEditing: id,
            among: timings,
            id: { $0.id },
            timing: { $0.timing },
            defaultReturn: defaultReturn
        )
    }

    /// Direct-item overload for drag previews. Updating a motion clip occurs on
    /// every pointer event, so callers should not have to map the complete track
    /// to temporary timing tuples merely to repair one return transition.
    public static func motionReturnNormalizations<Element>(
        afterEditing editedID: UUID,
        among items: [Element],
        id: (Element) -> UUID,
        timing: (Element) -> TransitionTiming,
        defaultReturn: TimeInterval
    ) -> [(id: UUID, timing: TransitionTiming)] {
        guard let editedItem = items.first(where: { id($0) == editedID }) else { return [] }
        let edited = (id: id(editedItem), timing: timing(editedItem))
        var predecessor: (id: UUID, timing: TransitionTiming)?
        var successor: (id: UUID, timing: TransitionTiming)?
        for item in items where id(item) != editedID {
            let candidate = (id: id(item), timing: timing(item))
            if motionTimingPrecedes(candidate, edited) {
                if predecessor == nil || motionTimingPrecedes(predecessor!, candidate) {
                    predecessor = candidate
                }
            } else if successor == nil || motionTimingPrecedes(candidate, successor!) {
                successor = candidate
            }
        }

        var patches: [(id: UUID, timing: TransitionTiming)] = []
        func appendPatch(
            for clip: (id: UUID, timing: TransitionTiming),
            followedBy next: (id: UUID, timing: TransitionTiming)?
        ) {
            let touchesSuccessor = next.map {
                abs($0.timing.startTime - clip.timing.endTime)
                    <= ZoomInterpolator.adjacencyTolerance
            } ?? false
            guard !touchesSuccessor else { return }
            var patched = clip.timing
            patched.preserveTransitionIntent(defaultTransition: defaultReturn)
            let requested = patched.requestedReturnDuration(defaultTransition: defaultReturn)
            let available = next.map { $0.timing.startTime - clip.timing.endTime } ?? requested
            patched.returnDuration = min(requested, max(available, 0))
            if patched.returnDuration > clip.timing.returnDuration + 0.000_001 {
                patched.returnProgressOffset = 0
            }
            if patched != clip.timing { patches.append((clip.id, patched)) }
        }
        if let predecessor { appendPatch(for: predecessor, followedBy: edited) }
        appendPatch(for: edited, followedBy: successor)
        return patches
    }



    private static func motionTimingPrecedes(
        _ lhs: (id: UUID, timing: TransitionTiming),
        _ rhs: (id: UUID, timing: TransitionTiming)
    ) -> Bool {
        lhs.timing.startTime == rhs.timing.startTime
            ? lhs.id.uuidString < rhs.id.uuidString
            : lhs.timing.startTime < rhs.timing.startTime
    }

}
