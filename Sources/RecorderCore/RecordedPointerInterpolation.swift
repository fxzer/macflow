import Foundation

enum RecordedPointerInterpolation {
    /// Raw linear interpolation over the recorded event stream. Click and
    /// move samples both carry real pointer positions; between samples the
    /// position is a straight ramp, never a replayed stale event.
    static func position(
        at time: TimeInterval,
        in events: [PointerEventRecord]
    ) -> NormalizedPoint? {
        guard let first = events.first else { return nil }
        if time <= first.time { return first.location }
        guard let last = events.last, time < last.time else {
            return events.last?.location
        }
        var lower = events.startIndex
        var upper = events.endIndex
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if events[middle].time <= time {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        let upperIndex = min(lower, events.index(before: events.endIndex))
        let lowerIndex = max(upperIndex - 1, events.startIndex)
        let a = events[lowerIndex]
        let b = events[upperIndex]
        let duration = max(b.time - a.time, .leastNonzeroMagnitude)
        let progress = min(max((time - a.time) / duration, 0), 1)
        return NormalizedPoint(
            x: a.location.x + (b.location.x - a.location.x) * progress,
            y: a.location.y + (b.location.y - a.location.y) * progress
        )
    }

}
