import RecorderCore
import SwiftUI

extension EditorInspectorView {
    var selectedZoomAnimationIndex: Int? {
        guard let selectedZoomID else { return nil }
        return editorStore.previewProject.zoomAnimations.firstIndex(where: { $0.id == selectedZoomID })
    }

    func zoomAnimationDoubleBinding(
        _ index: Int,
        keyPath: WritableKeyPath<ZoomAnimationClip, Double>
    ) -> Binding<Double> {
        let id = editorStore.previewProject.zoomAnimations.indices.contains(index)
            ? editorStore.previewProject.zoomAnimations[index].id
            : selectedZoomID
        return Binding<Double>(
            get: {
                guard let id,
                      let currentIndex = editorStore.previewProject.zoomAnimations.firstIndex(where: { $0.id == id })
                else { return keyPath == \ZoomAnimationClip.scale ? 1.0 : 0.0 }
                return editorStore.previewProject.zoomAnimations[currentIndex][keyPath: keyPath]
            },
            set: { (value: Double) in
                guard let id,
                      let current = editorStore.previewProject.zoomAnimations.first(where: { $0.id == id })
                else { return }
                var updated = current
                updated[keyPath: keyPath] = value
                updateZoomAnimation(updated)
            }
        )
    }

    func zoomAnimationFocusBinding(_ index: Int) -> Binding<NormalizedPoint> {
        let id = editorStore.previewProject.zoomAnimations.indices.contains(index)
            ? editorStore.previewProject.zoomAnimations[index].id
            : selectedZoomID
        return Binding<NormalizedPoint>(
            get: {
                guard let id,
                      let currentIndex = editorStore.previewProject.zoomAnimations.firstIndex(where: { $0.id == id })
                else { return NormalizedPoint(x: 0.5, y: 0.5) }
                return editorStore.previewProject.zoomAnimations[currentIndex].focus
            },
            set: { value in
                guard let id,
                      let current = editorStore.previewProject.zoomAnimations.first(where: { $0.id == id })
                else { return }
                var updated = current
                updated.focus = value.constrained(
                    to: ZoomViewportTransform.focusEdgeInset
                )
                updated.origin = .manual
                updateZoomAnimation(updated)
            }
        )
    }

    /// The automatic map previews the recorded pointer at the playhead. Its
    /// first edit goes through the same binding as manual focus and changes
    /// the clip's origin within that single continuous undo transaction.
    func displayedZoomFocusBinding(_ index: Int) -> Binding<NormalizedPoint> {
        let authoredFocus = zoomAnimationFocusBinding(index)
        let id = editorStore.previewProject.zoomAnimations.indices.contains(index)
            ? editorStore.previewProject.zoomAnimations[index].id
            : selectedZoomID
        return Binding(
            get: {
                guard let id,
                      let clip = editorStore.previewProject.zoomAnimations.first(where: { $0.id == id }),
                      clip.origin == .automatic,
                      let pointer = mediaSession.mediaPlan?.pointer
                else { return authoredFocus.wrappedValue }
                let time = playbackController.outputTime
                let sampleTime = time >= clip.startTime && time < clip.endTime
                    ? time : clip.startTime
                return pointer.evaluation(
                    at: sampleTime,
                    motion: editorStore.previewProject.motion,
                    style: editorStore.previewProject.cursorStyle,
                    automaticEntry: clip
                ).position ?? authoredFocus.wrappedValue
            },
            set: { authoredFocus.wrappedValue = $0 }
        )
    }

    func zoomAnimationOriginBinding(_ index: Int) -> Binding<ZoomKeyframeOrigin> {
        let id = editorStore.previewProject.zoomAnimations.indices.contains(index)
            ? editorStore.previewProject.zoomAnimations[index].id
            : selectedZoomID
        return Binding<ZoomKeyframeOrigin>(
            get: {
                guard let id,
                      let currentIndex = editorStore.previewProject.zoomAnimations.firstIndex(where: { $0.id == id })
                else { return ZoomKeyframeOrigin.manual }
                return editorStore.previewProject.zoomAnimations[currentIndex].origin
            },
            set: { (value: ZoomKeyframeOrigin) in
                guard let id,
                      let current = editorStore.previewProject.zoomAnimations.first(where: { $0.id == id })
                else { return }
                var updated = current
                updated.origin = value
                updateZoomAnimation(updated)
            }
        )
    }

    func zoomAnimationEasingBinding(_ index: Int) -> Binding<ZoomEasingPreset> {
        let id = editorStore.previewProject.zoomAnimations.indices.contains(index)
            ? editorStore.previewProject.zoomAnimations[index].id
            : selectedZoomID
        return Binding<ZoomEasingPreset>(
            get: {
                guard let id,
                      let current = editorStore.previewProject.zoomAnimations.first(where: { $0.id == id })
                else { return .spring }
                return current.easing
            },
            set: { value in
                guard let id,
                      let current = editorStore.previewProject.zoomAnimations.first(where: { $0.id == id }),
                      current.easing != value
                else { return }
                var updated = current
                if value == .custom, current.easing != .custom, current.easing != .spring {
                    updated.customCurve = current.easing.curve
                }
                updated.easing = value
                updateZoomAnimation(updated)
            }
        )
    }

    func zoomAnimationCustomCurveBinding(
        _ index: Int,
        keyPath: WritableKeyPath<ZoomBezierCurve, Double>
    ) -> Binding<Double> {
        let id = editorStore.previewProject.zoomAnimations.indices.contains(index)
            ? editorStore.previewProject.zoomAnimations[index].id
            : selectedZoomID
        return Binding<Double>(
            get: {
                guard let id,
                      let current = editorStore.previewProject.zoomAnimations.first(where: { $0.id == id })
                else { return 0.5 }
                return current.customCurve[keyPath: keyPath]
            },
            set: { value in
                guard let id,
                      let current = editorStore.previewProject.zoomAnimations.first(where: { $0.id == id })
                else { return }
                var updated = current
                updated.easing = .custom
                updated.customCurve[keyPath: keyPath] = min(max(value, 0), 1)
                updateZoomAnimation(updated)
            }
        )
    }

    func zoomAnimationTransitionDurationBinding(_ index: Int, entering: Bool) -> Binding<Double> {
        let id = editorStore.previewProject.zoomAnimations.indices.contains(index)
            ? editorStore.previewProject.zoomAnimations[index].id
            : selectedZoomID
        return Binding(
            get: {
                guard let id,
                      let animation = editorStore.previewProject.zoomAnimations.first(where: {
                          $0.id == id
                      }) else { return 0.7 }
                return entering ? animation.requestedEnterDuration : animation.requestedExitDuration()
            },
            set: { value in
                guard let id,
                      let current = editorStore.previewProject.zoomAnimations.first(where: { $0.id == id })
                else { return }
                var updated = current
                updated.preserveTransitionIntent()
                let duration = min(max(value, 0), 3)
                if entering {
                    updated.preferredEnterDuration = duration
                    updated.enterDuration = min(duration, updated.duration)
                    updated.resetEntryPhase()
                } else {
                    updated.preferredExitDuration = duration
                    let next = editorStore.previewProject.zoomAnimations
                        .filter { $0.id != updated.id && $0.startTime >= updated.endTime }
                        .map(\.startTime).min()
                    let gap = next.map { max($0 - updated.endTime, 0) }
                    updated.exitDuration = gap.map { $0 <= ZoomInterpolator.adjacencyTolerance ? 0 : min(duration, $0) } ?? duration
                    updated.exitProgressOffset = 0
                }
                updateZoomAnimation(updated)
            }
        )
    }

    func zoomAnimationStartBinding(_ index: Int) -> Binding<Double> {
        let id = editorStore.previewProject.zoomAnimations.indices.contains(index)
            ? editorStore.previewProject.zoomAnimations[index].id
            : selectedZoomID
        return Binding(
            get: {
                guard let id,
                      let current = editorStore.previewProject.zoomAnimations.first(where: { $0.id == id })
                else { return 0 }
                return current.startTime
            },
            set: { value in
                guard let id,
                      let current = editorStore.previewProject.zoomAnimations.first(where: { $0.id == id })
                else { return }
                updateZoomTimeAnimation(
                    EditorTimelineMath.moving(
                        animation: current,
                        to: value,
                        among: editorStore.previewProject.zoomAnimations,
                        duration: timelineDuration,
                        defaultExit: editorStore.previewProject.motion.defaultZoomTransitionDuration
                    )
                )
            }
        )
    }

    func zoomAnimationDurationBinding(_ index: Int) -> Binding<Double> {
        let id = editorStore.previewProject.zoomAnimations.indices.contains(index)
            ? editorStore.previewProject.zoomAnimations[index].id
            : selectedZoomID
        return Binding(
            get: {
                guard let id,
                      let current = editorStore.previewProject.zoomAnimations.first(where: { $0.id == id })
                else { return 0.16 }
                return current.duration
            },
            set: { value in
                guard let id,
                      let current = editorStore.previewProject.zoomAnimations.first(where: { $0.id == id })
                else { return }
                updateZoomTimeAnimation(
                    EditorTimelineMath.resizing(
                        animation: current,
                        proposedEnd: current.startTime + value,
                        among: editorStore.previewProject.zoomAnimations,
                        duration: timelineDuration,
                        defaultExit: editorStore.previewProject.motion.defaultZoomTransitionDuration
                    )
                )
            }
        )
    }

    func zoomTimeStepper(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        resolvedValue: @escaping (Double) -> Double
    ) -> some View {
        let step = 0.1
        let current = value.wrappedValue
        let proposedDecrease = max(current - step, range.lowerBound)
        let proposedIncrease = min(current + step, range.upperBound)
        let decreasedValue = resolvedValue(proposedDecrease)
        let increasedValue = resolvedValue(proposedIncrease)
        let format = EditorSliderValueFormat.seconds
        return EditorNumericStepControl(
            title,
            valueText: format.text(for: current),
            canDecrease: decreasedValue < current - 0.000_1,
            canIncrease: increasedValue > current + 0.000_1,
            onDecrease: {
                let proposed = max(value.wrappedValue - step, range.lowerBound)
                value.wrappedValue = resolvedValue(proposed)
            },
            onIncrease: {
                let proposed = min(value.wrappedValue + step, range.upperBound)
                value.wrappedValue = resolvedValue(proposed)
            },
            editConfiguration: EditorNumericStepEditConfiguration(
                draftText: format.editingText(for: current),
                onBegin: beginZoomTimeEditing,
                onPreview: { text in
                    guard let parsed = format.value(from: text) else {
                        updateZoomTimeTextValidity(false)
                        return false
                    }
                    updateZoomTimeTextValidity(true)
                    value.wrappedValue = resolvedValue(
                        min(max(parsed, range.lowerBound), range.upperBound)
                    )
                    return true
                },
                onCommit: commitZoomTimeEditing,
                onCancel: { _ in cancelZoomTimeEditing() }
            ),
            // Exact entry is the fast path for large changes. Keeping these two
            // buttons discrete prevents press-and-hold from producing a long
            // chain of separate document undo commands.
            repeatsSteps: false
        )
    }

    func resolvedZoomStartValue(_ index: Int, proposed: Double) -> Double {
        guard editorStore.previewProject.zoomAnimations.indices.contains(index) else {
            return proposed
        }
        let current = editorStore.previewProject.zoomAnimations[index]
        return EditorTimelineMath.moving(
            animation: current,
            to: proposed,
            among: editorStore.previewProject.zoomAnimations,
            duration: timelineDuration,
            defaultExit: editorStore.previewProject.motion.defaultZoomTransitionDuration
        ).startTime
    }

    func resolvedZoomDurationValue(_ index: Int, proposed: Double) -> Double {
        guard editorStore.previewProject.zoomAnimations.indices.contains(index) else {
            return proposed
        }
        let current = editorStore.previewProject.zoomAnimations[index]
        let resized = EditorTimelineMath.resizing(
            animation: current,
            proposedEnd: current.startTime + proposed,
            among: editorStore.previewProject.zoomAnimations,
            duration: timelineDuration,
            defaultExit: editorStore.previewProject.motion.defaultZoomTransitionDuration
        )
        return resized.duration
    }

    func beginZoomTimeEditing() {
        guard let selectedZoomID else { return }
        _ = editorStore.beginContinuousInteraction(
            commandScope: .selection,
            selection: .zoom(selectedZoomID)
        )
    }

    func updateZoomTimeTextValidity(_ isValid: Bool) {
        guard let selectedZoomID else { return }
        updateEditorTextPreviewValidity(
            store: editorStore, isValid: isValid,
            commandScope: .selection, selection: .zoom(selectedZoomID),
            actionName: "调整缩放时间"
        )
    }

    func commitZoomTimeEditing() {
        updateEditorContinuousInteraction(
            store: editorStore,
            isEditing: false,
            commandScope: .selection,
            actionName: "调整缩放时间",
            onError: onError
        )
    }

    func cancelZoomTimeEditing() {
        guard editorStore.interaction?.commandScope == .selection else { return }
        editorStore.cancelInteraction()
    }

    /// Inspector timing edits use the same draft repair as timeline dragging.
    /// In particular, breaking or creating adjacency may change the effective
    /// return window of the edited clip and its predecessor; publishing only
    /// the selected clip would make the two editing surfaces disagree.
    func updateZoomTimeAnimation(_ animation: ZoomAnimationClip) {
        let ownsInteraction = editorStore.interaction?.commandScope == .selection
            && editorStore.interaction?.selection == .zoom(animation.id)
        if !ownsInteraction {
            _ = editorStore.beginContinuousInteraction(
                commandScope: .selection,
                selection: .zoom(animation.id)
            )
        }
        editorStore.previewZoomEdit(animation)
        if !ownsInteraction {
            commitZoomTimeEditing()
        }
    }

    func updateZoomAnimation(_ animation: ZoomAnimationClip) {
        var animation = animation
        if let previous = editorStore.previewProject.zoomAnimations.first(where: { $0.id == animation.id }),
           previous.scale != animation.scale || previous.focus != animation.focus
               || previous.origin != animation.origin || previous.easing != animation.easing
               || previous.customCurve != animation.customCurve {
            animation.detachEntryContinuation()
        }
        if editorStore.interaction?.commandScope == .selection,
           editorStore.interaction?.selection == .zoom(animation.id) {
            editorStore.previewZoomEdit(animation)
            return
        }
        do {
            try editorStore.replaceZoom(animation, actionName: "调整缩放")
        } catch {
            onError(error.localizedDescription)
        }
    }

    /// Reuse the selected clip's authored magnification without flattening
    /// every clip's timing or focal point. Applying those spatial/timing
    /// values globally would move automatic cursor-follow zooms to one spot
    /// and could create overlapping return transitions.
    func applySelectedZoomScaleToAll(_ scale: Double) {
        let resolvedScale = min(max(scale.isFinite ? scale : 1.6, 1), 6)
        var timeline = editorStore.project.timeline
        for index in timeline.zoomClips.indices {
            let clip = timeline.zoomClips[index]
            timeline.zoomClips[index].scale = resolvedScale
            if clip.enterProgressEnd < 1 {
                let continuationRoot = clip.entryContinuationID ?? clip.id
                let hasContinuation = timeline.zoomClips.contains { candidate in
                    candidate.id != clip.id
                        && candidate.entryContinuationID == continuationRoot
                        && abs(candidate.startTime - clip.endTime) <= ZoomInterpolator.adjacencyTolerance
                }
                if !hasContinuation {
                    timeline.zoomClips[index].detachEntryContinuation()
                }
            }
        }
        do {
            var motion = editorStore.project.motion
            motion.defaultZoomScale = resolvedScale
            try editorStore.performBatch([
                ProjectCommand.replacingTimeline(in: editorStore.project, with: timeline),
                ProjectCommand.replacingMotion(in: editorStore.project, with: motion),
            ], actionName: "统一全部缩放级别")
            AppPreferences.rememberZoomCreationScale(resolvedScale)
        } catch {
            onError(error.localizedDescription)
        }
    }
}
