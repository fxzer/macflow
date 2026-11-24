import RecorderCore

extension EditorStore {
    /// 检查器和时间线共用草稿更新，邻接关系与退出窗口在同一次发布中修复。
    func previewZoomEdit(_ animation: ZoomAnimationClip) {
        updateInteraction { project in
            guard let index = project.zoomAnimations.firstIndex(where: { $0.id == animation.id }) else { return }
            var updated = animation
            let previous = project.zoomAnimations[index]
            if previous.scale != updated.scale || previous.focus != updated.focus
                || previous.origin != updated.origin || previous.easing != updated.easing
                || previous.customCurve != updated.customCurve {
                updated.detachEntryContinuation()
            }
            project.zoomAnimations[index] = updated
            for patch in EditorTimelineMath.exitNormalizations(afterEditing: updated.id,
                among: project.zoomAnimations, defaultExit: project.motion.defaultZoomTransitionDuration) {
                guard let index = project.zoomAnimations.firstIndex(where: { $0.id == patch.id }) else { continue }
                project.zoomAnimations[index] = patch
            }
            EditorTimelineAuthoredOrder.normalize(&project.timeline.zoomClips)
        }
    }
}
