import Foundation

public enum ZoomInterpolator {
    /// 两段缩放动画视为"相接"的最大间隙：相接时后一段从前一段的状态过渡，
    /// 前一段的退出过渡被休眠（不回落）。
    public static let adjacencyTolerance: TimeInterval = 1.0 / 120.0

    /// The no-track fallback path rebuilds and re-sorts the animation array
    /// for every sample; motion blur asks for many samples per output frame.
    /// Exact-match cache, same policy as CompositionSceneEvaluator.
    private static let trackCache = ZoomTrackCacheStore()

    public static func sample(
        animations: [ZoomAnimationClip],
        at time: TimeInterval,
        motion: MotionStyle = MotionStyle(),
        automaticFocus: NormalizedPoint? = nil,
        inheritedAutomaticFocus: NormalizedPoint? = nil,
        reanchorAutomaticEntry: Bool = false
    ) -> ZoomSample {
        trackCache.track(for: animations).sample(
            at: time,
            motion: motion,
            automaticFocus: automaticFocus,
            inheritedAutomaticFocus: inheritedAutomaticFocus,
            reanchorAutomaticEntry: reanchorAutomaticEntry
        )
    }

    static func sample(
        orderedAnimations: [ZoomAnimationClip],
        activeClipIndex: Int?,
        at time: TimeInterval,
        motion: MotionStyle,
        automaticFocus: NormalizedPoint?,
        inheritedStart: ZoomSample?,
        reanchorAutomaticEntry: Bool
    ) -> ZoomSample {
        let center = NormalizedPoint(x: 0.5, y: 0.5)
        let ordered = orderedAnimations
        guard let clipIndex = activeClipIndex,
              ordered.indices.contains(clipIndex) else {
            return ZoomSample(scale: 1, focus: center, framingProgress: 0, targetScale: 1)
        }
        let clip = ordered[clipIndex]
        let targetFocus = automaticTargetFocus(for: clip, automaticFocus: automaticFocus)

        let heldProgress = easedProgress(clip.enterProgressEnd, preset: clip.easing,
            customCurve: clip.customCurve, motion: motion)
        var exitProgress = 0.0
        let zoomProgress: Double
        let effectiveEnterDuration = min(clip.enterDuration, clip.duration)
        if effectiveEnterDuration > 0.001, time < clip.startTime + effectiveEnterDuration {
            let local = (time - clip.startTime) / effectiveEnterDuration
            let offset = reanchorAutomaticEntry ? 0 : clip.enterProgressOffset
            let linear = offset + (clip.enterProgressEnd - offset) * local
            zoomProgress = easedProgress(
                linear,
                preset: clip.easing,
                customCurve: clip.customCurve,
                motion: motion
            )
        } else if time <= clip.endTime {
            // The purple timeline clip represents the focus/hold interval.
            // Returning begins only after its trailing edge.
            zoomProgress = heldProgress
        } else if clip.exitDuration > 0.001 {
            let local = (time - clip.endTime) / clip.exitDuration
            let linear = clip.exitProgressOffset
                + (1 - clip.exitProgressOffset) * local
            exitProgress = easedProgress(
                linear,
                preset: clip.easing,
                customCurve: clip.customCurve,
                motion: motion
            )
            zoomProgress = heldProgress * (1 - exitProgress)
        } else {
            exitProgress = 1
            zoomProgress = 0
        }
        if let inheritedStart {
            func entrySample(_ progress: Double) -> ZoomSample {
                ZoomSample(scale: interpolate(inheritedStart.scale, clip.scale, progress),
                    focus: NormalizedPoint(
                        x: interpolate(inheritedStart.focus.x, targetFocus.x, progress),
                        y: interpolate(inheritedStart.focus.y, targetFocus.y, progress)),
                    framingProgress: 1,
                    targetScale: interpolate(inheritedStart.scale, clip.scale, progress),
                    viewportTransition: .blend(from: inheritedStart,
                        to: ZoomSample(scale: clip.scale, focus: targetFocus, framingProgress: 1,
                            isAutomaticFocus: clip.origin == .automatic),
                        progress: progress))
            }
            if time <= clip.endTime { return entrySample(zoomProgress) }
            let held = entrySample(heldProgress)
            return ZoomSample(scale: interpolate(held.scale, 1, exitProgress), focus: held.focus,
                framingProgress: zoomProgress, targetScale: clip.scale,
                viewportTransition: .blend(from: held,
                    to: ZoomSample(scale: 1, focus: targetFocus, framingProgress: 0), progress: exitProgress))
        }
        return ZoomSample(
            scale: interpolate(1, clip.scale, zoomProgress),
            // Keep the same anchor throughout enter, hold and exit. Moving the
            // focus from the centre created the old centre-first zoom-and-slide.
            focus: targetFocus,
            framingProgress: zoomProgress,
            targetScale: clip.scale,
            isAutomaticFocus: clip.origin == .automatic
        )
    }

    /// The caller supplies the stable focus authored by the click-group
    /// planner. Pointer reconstruction is deliberately independent: moving the
    /// cursor inside an interaction region must not re-lock or shake the camera.
    public static func automaticTargetFocus(
        for clip: ZoomAnimationClip,
        automaticFocus: NormalizedPoint?
    ) -> NormalizedPoint {
        let base = clip.focus.constrained(to: ZoomViewportTransform.focusEdgeInset)
        guard clip.origin == .automatic, let automaticFocus else { return base }
        return automaticFocus.constrained(to: ZoomViewportTransform.focusEdgeInset)
    }

    public static func easedProgress(
        _ value: Double,
        preset: ZoomEasingPreset,
        customCurve: ZoomBezierCurve = .cubic,
        motion: MotionStyle = MotionStyle()
    ) -> Double {
        let t = min(max(value, 0), 1)
        switch preset {
        case .linear:
            return ZoomBezierCurve.linear.value(at: t)
        case .quadratic:
            return ZoomBezierCurve.quadratic.value(at: t)
        case .cubic:
            return ZoomBezierCurve.cubic.value(at: t)
        case .quintic:
            return ZoomBezierCurve.quintic.value(at: t)
        case .spring:
            return springProgress(
                t,
                mass: motion.screenSpringMass,
                stiffness: motion.screenSpringStiffness,
                damping: motion.screenSpringDamping
            )
        case .custom:
            return customCurve.value(at: t)
        }
    }

    public static func sample(
        keyframes: [ZoomKeyframe],
        at time: TimeInterval,
        motion: MotionStyle = MotionStyle()
    ) -> ZoomSample {
        let ordered = keyframes.sorted { $0.time < $1.time }
        guard let first = ordered.first else {
            return ZoomSample(
                scale: 1,
                focus: NormalizedPoint(x: 0.5, y: 0.5),
                framingProgress: 0,
                targetScale: 1
            )
        }
        guard time > first.time else {
            return ZoomSample(
                scale: first.scale,
                focus: first.focus,
                framingProgress: first.scale > 1.0001 ? 1 : 0,
                targetScale: first.scale
            )
        }
        guard let last = ordered.last, time < last.time else {
            let finalScale = ordered.last?.scale ?? 1
            return ZoomSample(
                scale: finalScale,
                focus: ordered.last?.focus ?? first.focus,
                framingProgress: finalScale > 1.0001 ? 1 : 0,
                targetScale: finalScale
            )
        }

        guard let upperIndex = ordered.firstIndex(where: { $0.time >= time }), upperIndex > 0 else {
            return ZoomSample(
                scale: first.scale,
                focus: first.focus,
                framingProgress: first.scale > 1.0001 ? 1 : 0,
                targetScale: first.scale
            )
        }

        let lower = ordered[upperIndex - 1]
        let upper = ordered[upperIndex]
        let duration = max(upper.time - lower.time, .leastNonzeroMagnitude)
        let linearProgress = min(max((time - lower.time) / duration, 0), 1)
        let progress: Double
        switch motion.screen {
        case .focused:
            progress = springProgress(
                linearProgress,
                mass: motion.screenSpringMass,
                stiffness: motion.screenSpringStiffness,
                damping: motion.screenSpringDamping
            )
        case .smooth:
            let t = linearProgress
            progress = t * t * t * (t * (t * 6 - 15) + 10)
        }

        let sampledScale = interpolate(lower.scale, upper.scale, progress)
        let segmentTargetScale = max(lower.scale, upper.scale)
        let framingProgress = segmentTargetScale > 1.0001
            ? min(max((sampledScale - 1) / (segmentTargetScale - 1), 0), 1)
            : 0
        return ZoomSample(
            scale: sampledScale,
            focus: NormalizedPoint(
                x: interpolate(lower.focus.x, upper.focus.x, progress),
                y: interpolate(lower.focus.y, upper.focus.y, progress)
            ),
            framingProgress: framingProgress,
            targetScale: segmentTargetScale
        )
    }

    private static func interpolate(_ from: Double, _ to: Double, _ progress: Double) -> Double {
        from + (to - from) * progress
    }

    /// A normalized under-damped spring tuned for this editor. Normalizing the
    /// response keeps every keyframe segment on its exact endpoint.
    static func springProgress(
        _ value: Double,
        mass: Double,
        stiffness: Double,
        damping: Double
    ) -> Double {
        let t = min(max(value, 0), 1)
        guard t > 0, t < 1 else { return t }
        let safeMass = max(mass, 0.01)
        let safeStiffness = max(stiffness, 0.01)
        let safeDamping = max(damping, 0.01)
        let omega0 = sqrt(safeStiffness / safeMass)
        let zeta = min(safeDamping / (2 * sqrt(safeStiffness * safeMass)), 0.9999)
        let omegaD = omega0 * sqrt(max(1 - zeta * zeta, .leastNonzeroMagnitude))
        let duration = 0.72

        func response(at seconds: Double) -> Double {
            let envelope = exp(-zeta * omega0 * seconds)
            let oscillation = cos(omegaD * seconds)
                + (zeta * omega0 / omegaD) * sin(omegaD * seconds)
            return 1 - envelope * oscillation
        }

        return min(max(response(at: t * duration) / response(at: duration), 0), 1)
    }
}

private final class ZoomTrackCacheStore: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(key: [ZoomAnimationClip], track: ZoomAnimationTrack)] = []

    func track(for animations: [ZoomAnimationClip]) -> ZoomAnimationTrack {
        lock.lock()
        defer { lock.unlock() }
        if let entry = entries.first(where: { $0.key == animations }) {
            return entry.track
        }
        let track = ZoomAnimationTrack(animations)
        entries.insert((animations, track), at: 0)
        if entries.count > 4 { entries.removeLast() }
        return track
    }
}
