import Foundation

/// 预览交互层与成片渲染层使用同一组自动焦点及接力起点。
public struct ZoomFocusEvaluation: Sendable {
    public let activeClip: ZoomAnimationClip?
    public let automaticClip: ZoomAnimationClip?
    public let automaticFocus: NormalizedPoint?
    public let inheritedFocus: NormalizedPoint?
    public let inheritedFocuses: [UUID: NormalizedPoint]
    public let reanchorsAtCut: Bool
}

public extension ZoomAnimationTrack {
    func focusEvaluation(at time: TimeInterval, pointer: ProjectPointerTrack?,
                         motion: MotionStyle, crop: NormalizedCrop) -> ZoomFocusEvaluation {
        let active = motion.isZoomEnabled ? activeClip(at: time) : nil
        let automatic = active.flatMap { $0.origin == .automatic ? $0 : nil }
        let focus = automatic.map { clip in
            pointer?.automaticCameraFocus(at: time, clip: automaticFocusClip(for: clip),
                motion: motion, crop: crop) ?? clip.focus
        }
        var inheritedByID: [UUID: NormalizedPoint] = [:]
        var cursorClip = active
        while let current = cursorClip, let previous = entryPreviousClip(to: current) {
            if previous.origin == .automatic, inheritedByID[previous.id] == nil {
                inheritedByID[previous.id] = pointer?.automaticCameraFocus(
                    at: previous.endTime,
                    clip: automaticFocusClip(for: previous),
                    motion: motion,
                    crop: crop
                ) ?? previous.focus
            }
            guard previous.enterProgressEnd < 1 else { break }
            cursorClip = previous
        }
        let inherited = active.flatMap { entryPreviousClip(to: $0) }.flatMap { inheritedByID[$0.id] }
        return ZoomFocusEvaluation(activeClip: active, automaticClip: automatic,
            automaticFocus: focus, inheritedFocus: inherited,
            inheritedFocuses: inheritedByID,
            reanchorsAtCut: automatic.map {
                pointer?.automaticEntryStartsAfterCut(automaticFocusClip(for: $0)) ?? false
            } ?? false)
    }
}
