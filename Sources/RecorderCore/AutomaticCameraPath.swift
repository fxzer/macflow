import Foundation

/// 只保存稀疏检查点和最近一次采样，长片段不会分配整段逐帧数组。
final class AutomaticCameraPath: @unchecked Sendable {
    private struct State {
        var index = 0
        var position: NormalizedPoint
        var target: NormalizedPoint
        var velocityX = 0.0
        var velocityY = 0.0
        var segmentIndex = 0
        var eventIndex = 0
    }

    private let lock = NSLock()
    private let clip: ZoomAnimationClip
    private let segments: [ProjectPointerTrackSegment]
    private let cropBounds: NormalizedCrop
    private let restHalfWidth: Double
    private let restHalfHeight: Double
    private let followStart: TimeInterval
    private let spring: CameraSpringStep
    private let endSpring: CameraSpringStep
    private var checkpoints: [Int: State]
    private var checkpointIndices = [0]
    private var latest: State
    private let interval = 1.0 / 120.0
    private let checkpointStride: Int
    private let checkpointLimit = 512
    private var evaluatedStepsStorage = 0
    var evaluatedSteps: Int {
        lock.lock()
        defer { lock.unlock() }
        return evaluatedStepsStorage
    }
    var checkpointCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return checkpoints.count
    }

    init(clip: ZoomAnimationClip, baseFocus: NormalizedPoint,
         segments: [ProjectPointerTrackSegment], motion: MotionStyle, crop: NormalizedCrop) {
        self.clip = clip
        self.segments = segments
        cropBounds = crop.clamped()
        let visible = ZoomViewportTransform.sourceVisibleSize(scale: clip.scale, crop: cropBounds)
        restHalfWidth = visible.width * 0.28
        restHalfHeight = visible.height * 0.28
        followStart = min(clip.startTime + min(max(clip.enterDuration, 0), clip.duration), clip.endTime)
        spring = CameraSpringStep(mass: motion.screenSpringMass,
            stiffness: motion.screenSpringStiffness, damping: motion.screenSpringDamping,
            interval: interval)
        let lastDuration = clip.duration - floor(clip.duration / interval) * interval
        endSpring = CameraSpringStep(mass: motion.screenSpringMass,
            stiffness: motion.screenSpringStiffness, damping: motion.screenSpringDamping,
            interval: lastDuration)
        checkpointStride = max(120, Int(ceil(clip.duration / 510)) * 120)
        var segmentIndex = 0
        while segmentIndex + 1 < segments.count,
              segments[segmentIndex + 1].outputRange.start <= clip.startTime { segmentIndex += 1 }
        let entryEvents = segments.isEmpty ? [] : segments[segmentIndex].track.events
        var lower = 0, upper = entryEvents.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if entryEvents[middle].time <= clip.startTime { lower = middle + 1 } else { upper = middle }
        }
        latest = State(position: baseFocus, target: baseFocus,
            segmentIndex: segmentIndex, eventIndex: max(lower - 1, 0))
        checkpoints = [0: latest]
    }

    func focus(at time: TimeInterval) -> NormalizedPoint? {
        guard !Task<Never, Never>.isCancelled else { return nil }
        let frame = max((min(max(time, clip.startTime), clip.endTime) - clip.startTime) / interval, 0)
        let lowerIndex = Int(floor(frame))
        let upperIndex = Int(ceil(frame))
        var state = lockedNearestState(atOrBefore: lowerIndex)
        var pendingCheckpoints: [State] = []
        var steps = 0
        while state.index < lowerIndex {
            if state.index % 120 == 0, Task<Never, Never>.isCancelled {
                commitProgress(checkpoints: pendingCheckpoints, latest: nil, steps: steps)
                return nil
            }
            advance(&state)
            steps += 1
            if state.index % checkpointStride == 0 { pendingCheckpoints.append(state) }
        }
        let lower = state.position
        if state.index < upperIndex {
            advance(&state)
            steps += 1
            if state.index % checkpointStride == 0 { pendingCheckpoints.append(state) }
        }
        commitProgress(checkpoints: pendingCheckpoints, latest: state, steps: steps)
        let lowerTime = Double(lowerIndex) * interval
        let upperTime = min(Double(upperIndex) * interval, clip.duration)
        let progress = upperTime > lowerTime
            ? (frame * interval - lowerTime) / (upperTime - lowerTime) : 0
        return NormalizedPoint(x: lower.x + (state.position.x - lower.x) * progress,
            y: lower.y + (state.position.y - lower.y) * progress)
    }

    private func lockedNearestState(atOrBefore index: Int) -> State {
        lock.lock()
        defer { lock.unlock() }
        return nearestState(atOrBefore: index)
    }

    private func commitProgress(checkpoints newCheckpoints: [State], latest state: State?, steps: Int) {
        guard !newCheckpoints.isEmpty || state != nil || steps > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        for checkpoint in newCheckpoints { saveCheckpoint(checkpoint) }
        if let state { latest = state }
        evaluatedStepsStorage += steps
    }

    private func nearestState(atOrBefore index: Int) -> State {
        if latest.index <= index {
            let lastCheckpoint = checkpointIndices.last ?? 0
            if latest.index >= min(lastCheckpoint, index) { return latest }
        }
        var lower = 0, upper = checkpointIndices.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if checkpointIndices[middle] <= index { lower = middle + 1 } else { upper = middle }
        }
        let saved = checkpoints[checkpointIndices[max(lower - 1, 0)]]!
        return latest.index <= index && latest.index > saved.index ? latest : saved
    }

    private func advance(_ state: inout State) {
        let gridTime = clip.startTime + Double(state.index + 1) * interval
        let nextTime = min(gridTime, clip.endTime)
        let step = gridTime > clip.endTime ? endSpring : spring
        if nextTime >= followStart,
           let cursor = cursorPosition(at: nextTime, state: &state) {
            if abs(cursor.x - state.target.x) > restHalfWidth { state.target.x = cursor.x }
            if abs(cursor.y - state.target.y) > restHalfHeight { state.target.y = cursor.y }
            state.target = NormalizedPoint(
                x: min(max(state.target.x, cropBounds.x), cropBounds.x + cropBounds.width),
                y: min(max(state.target.y, cropBounds.y), cropBounds.y + cropBounds.height)
            ).constrained(to: ZoomViewportTransform.focusEdgeInset)
        }
        (state.position.x, state.velocityX) = step.advance(
            position: state.position.x, velocity: state.velocityX, target: state.target.x)
        (state.position.y, state.velocityY) = step.advance(
            position: state.position.y, velocity: state.velocityY, target: state.target.y)
        state.index += 1
    }

    /// 检查点同时保存事件游标，顺序播放每步只推进索引，不重复二分整个鼠标数组。
    private func cursorPosition(at time: Double, state: inout State) -> NormalizedPoint? {
        guard !segments.isEmpty else { return nil }
        while state.segmentIndex + 1 < segments.count,
              segments[state.segmentIndex + 1].outputRange.start <= time {
            state.segmentIndex += 1
            state.eventIndex = 0
        }
        let events = segments[state.segmentIndex].track.events
        guard let first = events.first else { return nil }
        if time <= first.time { return first.location }
        while state.eventIndex + 1 < events.count, events[state.eventIndex + 1].time <= time {
            state.eventIndex += 1
        }
        let current = events[state.eventIndex]
        guard state.eventIndex + 1 < events.count else { return current.location }
        let next = events[state.eventIndex + 1]
        let progress = min(max((time - current.time) / max(next.time - current.time, .leastNonzeroMagnitude), 0), 1)
        return NormalizedPoint(x: current.location.x + (next.location.x - current.location.x) * progress,
            y: current.location.y + (next.location.y - current.location.y) * progress)
    }

    private func saveCheckpoint(_ state: State) {
        guard state.index % checkpointStride == 0, checkpoints[state.index] == nil else { return }
        checkpoints[state.index] = state
        if state.index > (checkpointIndices.last ?? -1) {
            checkpointIndices.append(state.index)
        } else {
            checkpointIndices.append(state.index)
            checkpointIndices.sort()
        }
        if checkpointIndices.count > checkpointLimit {
            // 保留起点；反向 seek 可从最近检查点重放，内存不随录制时长增长。
            let evicted = checkpointIndices.remove(at: 1)
            checkpoints.removeValue(forKey: evicted)
        }
    }
}

/// 固定步长的解析阻尼弹簧；系数预计算，覆盖欠阻尼、临界和过阻尼。
struct CameraSpringStep: Sendable {
    let a: Double
    let b: Double
    let c: Double
    let d: Double

    init(mass: Double, stiffness: Double, damping: Double, interval: Double) {
        let omegaSquared = max(stiffness, 0.01) / max(mass, 0.01)
        let alpha = max(damping, 0.01) / (2 * max(mass, 0.01))
        let discriminant = alpha * alpha - omegaSquared
        if abs(discriminant) <= omegaSquared * 0.000_001 {
            let decay = exp(-alpha * interval)
            a = decay * (1 + alpha * interval)
            b = decay * interval
            c = -decay * omegaSquared * interval
            d = decay * (1 - alpha * interval)
        } else if discriminant < 0 {
            let omega = sqrt(-discriminant)
            let decay = exp(-alpha * interval)
            let cosine = cos(omega * interval)
            let sine = sin(omega * interval) / omega
            a = decay * (cosine + alpha * sine)
            b = decay * sine
            c = -decay * omegaSquared * sine
            d = decay * (cosine - alpha * sine)
        } else {
            let root = sqrt(discriminant)
            let slow = -omegaSquared / (alpha + root)
            let fast = -alpha - root
            let slowDecay = exp(slow * interval)
            let fastDecay = exp(fast * interval)
            let denominator = slow - fast
            a = (-fast * slowDecay + slow * fastDecay) / denominator
            b = (slowDecay - fastDecay) / denominator
            c = slow * fast * (fastDecay - slowDecay) / denominator
            d = (slow * slowDecay - fast * fastDecay) / denominator
        }
    }

    func advance(position: Double, velocity: Double, target: Double) -> (Double, Double) {
        let displacement = position - target
        let next = target + a * displacement + b * velocity
        let speed = c * displacement + d * velocity
        guard next.isFinite, speed.isFinite else { return (target, 0) }
        let clamped = min(max(next, 0), 1)
        return (clamped, clamped == next ? speed : 0)
    }
}
