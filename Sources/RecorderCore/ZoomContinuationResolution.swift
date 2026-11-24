import Foundation

extension ZoomAnimationClip {
    func continuesEntry(of source: ZoomAnimationClip, after previous: ZoomAnimationClip) -> Bool {
        entryContinuationID == source.id
            && abs(previous.endTime - startTime) <= ZoomInterpolator.adjacencyTolerance
            && abs(previous.enterProgressEnd - enterProgressOffset) < 0.000_001
            && scale == source.scale && focus == source.focus && origin == source.origin
            && easing == source.easing && customCurve == source.customCurve
    }
}

extension ZoomTransitionResolution {
    /// 先对完整动画适配片尾，再切分窗口；拆分不能改变原动画的时间分配。
    static func resolveContinuations(_ animations: [ZoomAnimationClip], outputDuration: Double) -> [ZoomAnimationClip] {
        let ordered = animations.filter { $0.duration > 0.001 }.sorted {
            $0.startTime == $1.startTime ? $0.id.uuidString < $1.id.uuidString : $0.startTime < $1.startTime
        }
        var groups: [[ZoomAnimationClip]] = []
        for clip in ordered {
            if let group = groups.last, let source = group.first, let previous = group.last,
               clip.continuesEntry(of: source, after: previous) {
                groups[groups.count - 1].append(clip)
            } else {
                var source = clip
                if source.entryContinuationID != nil {
                    source.detachEntryContinuation()
                }
                groups.append([source])
            }
        }
        let logical = groups.map { group -> ZoomAnimationClip in
            var source = group[0]
            guard group.count > 1, let last = group.last else { return source }
            let span = source.enterProgressEnd - source.enterProgressOffset
            if span > 0.000_001 {
                source.enterDuration *= (last.enterProgressEnd - source.enterProgressOffset) / span
            }
            source.enterProgressEnd = last.enterProgressEnd
            source.endTime = last.endTime
            source.exitDuration = last.exitDuration
            source.preferredExitDuration = last.preferredExitDuration
            source.exitProgressOffset = last.exitProgressOffset
            return source
        }
        let resolved = resolveWindows(logical, outputDuration: outputDuration)
        var byID: [UUID: ZoomAnimationClip] = [:]
        for clip in resolved where byID[clip.id] == nil { byID[clip.id] = clip }
        return groups.flatMap { group -> [ZoomAnimationClip] in
            guard let source = group.first, let window = byID[source.id] else { return [] }
            guard group.count > 1 else { return [window] }
            let entryEnd = window.startTime + window.enterDuration
            func phase(at time: Double) -> Double {
                guard window.enterDuration > 0.001 else { return window.enterProgressEnd }
                let local = min(max((time - window.startTime) / window.enterDuration, 0), 1)
                return window.enterProgressOffset + (window.enterProgressEnd - window.enterProgressOffset) * local
            }
            var slices: [ZoomAnimationClip] = []
            for authored in group {
                var clip = authored
                clip.endTime = min(clip.endTime, window.endTime)
                guard clip.duration > 0.001 else { continue }
                clip.enterDuration = max(min(clip.endTime, entryEnd) - clip.startTime, 0)
                clip.enterProgressOffset = phase(at: clip.startTime)
                clip.enterProgressEnd = phase(at: clip.endTime)
                clip.entryContinuationID = clip.id == source.id ? nil : source.id
                clip.exitDuration = 0
                clip.exitProgressOffset = window.exitProgressOffset
                slices.append(clip)
            }
            if !slices.isEmpty {
                let lastIndex = slices.index(before: slices.endIndex)
                slices[lastIndex].endTime = window.endTime
                slices[lastIndex].enterDuration = max(
                    min(window.endTime, entryEnd) - slices[lastIndex].startTime, 0
                )
                slices[lastIndex].enterProgressEnd = phase(at: window.endTime)
                slices[lastIndex].exitDuration = window.exitDuration
            }
            return slices
        }
    }
}
