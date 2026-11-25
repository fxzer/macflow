import AppKit
import RecorderCore
import SwiftUI

extension EditorTimelineView {
    func installDeleteKeyMonitor() {
        guard deleteKeyMonitor == nil else { return }
        deleteKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { event in
            guard event.window?.identifier?.rawValue
                    == "cn.laogou.macflow.editor-window", NSApp.modalWindow == nil else { return event }

            if event.type == .keyDown, event.targetsPresentedContent {
                return event
            }

            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                keyboardContext = EditorTimelineKeyboardContext.at(event.locationInWindow, in: event.window)
            }
            if event.type == .leftMouseDown {
                if keyboardContext.allowsEditing { event.window?.makeFirstResponder(nil) }
                return event
            }
            if event.type == .rightMouseDown {
                clipboardContextTime = clipboardTime(at: event.locationInWindow, in: event.window)
                    ?? playbackController.outputTime
                return event
            }

            if let textView = event.window?.firstResponder as? NSTextView,
               textView.isEditable {
                return event
            }

            if [12, 13, 2, 1, 51, 117].contains(event.keyCode),
               !EditorTimelineKeyboardContext.allowsEditing(
                    responder: event.window?.firstResponder, context: keyboardContext) {
                return event
            }

            let editingModifiers = event.modifierFlags.intersection([
                .command, .control, .option,
            ])
            let clipboardModifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if editorStore.cropPresentation.isActive {
                let isTimelineCommand: Bool
                switch event.keyCode {
                case 8:
                    isTimelineCommand = !event.isARepeat
                        && clipboardModifiers == [.command]
                case 9:
                    isTimelineCommand = !event.isARepeat
                        && (clipboardModifiers == [.command]
                            || clipboardModifiers == [.command, .shift])
                case 123, 124:
                    isTimelineCommand = editingModifiers.isEmpty
                case 12, 13, 2, 1:
                    isTimelineCommand = editingModifiers.isEmpty && !event.isARepeat
                case 51, 117:
                    isTimelineCommand = !event.isARepeat
                default:
                    isTimelineCommand = false
                }
                if isTimelineCommand { return nil }
            }
            if event.window?.firstResponder is EditorSliderKeyboardView,
               (123...126).contains(event.keyCode) {
                return event
            }
            if !event.isARepeat {
                if event.keyCode == 8, clipboardModifiers == [.command],
                   EditorClipClipboard.isClip(editorStore.selection) {
                    copyTimelineClip(editorStore.selection)
                    return nil
                }
                if event.keyCode == 9, clipboardModifiers == [.command], EditorClipClipboard.shared.hasClip {
                    pasteTimelineClip(at: clipboardInsertionTime)
                    return nil
                }
                if event.keyCode == 9, clipboardModifiers == [.command, .shift],
                   EditorClipClipboard.shared.supportsAttributes(editorStore.selection) {
                    pasteTimelineAttributes(editorStore.selection)
                    return nil
                }
            }
            let hasEditingModifier = !editingModifiers.isEmpty
            let stepCount = event.modifierFlags.contains(.shift) ? 5 : 1

            switch event.keyCode {
            case 123 where !hasEditingModifier: // Left arrow
                stepTimeline(byFrames: -stepCount)
                return nil
            case 124 where !hasEditingModifier: // Right arrow
                stepTimeline(byFrames: stepCount)
                return nil
            case 12 where !hasEditingModifier && !event.isARepeat: // Q
                rippleDeleteBeforePlayhead()
                return nil
            case 13 where !hasEditingModifier && !event.isARepeat: // W
                rippleDeleteAfterPlayhead()
                return nil
            case 2 where !hasEditingModifier && !event.isARepeat: // D
                return removeCurrentTimelineSelection() ? nil : event
            case 1 where !hasEditingModifier && !event.isARepeat: // S
                splitCurrentTimelineSelectionAtPlayhead()
                return nil
            case 51 where !event.isARepeat, // Delete
                 117 where !event.isARepeat: // Forward delete
                return removeCurrentTimelineSelection() ? nil : event
            default:
                return event
            }
        }
    }

    /// Both `D` and the physical delete keys remove the current precise
    /// timeline selection. Keeping one router prevents one shortcut from
    /// silently falling back to the primary video lane.
    var canRemoveCurrentTimelineSelection: Bool {
        guard !editorStore.cropPresentation.isActive else { return false }
        return selectedCameraSyncAnchorID != nil
            || EditorTimelineDeleteTarget(selection: editorStore.selection) != nil
    }

    var currentTimelineDeleteHelp: String {
        String(format: appLocalized("%@（D 或 Delete）"), appLocalized(currentTimelineDeleteAccessibilityLabel))
    }

    private var selectedRegionIsSpotlight: Bool {
        guard case let .mosaic(id) = editorStore.selection else { return false }
        return editorStore.previewProject.timeline.mosaicClips.first(where: { $0.id == id })?.style == .spotlight
    }

    var currentTimelineDeleteAccessibilityLabel: String {
        if selectedCameraSyncAnchorID != nil { return "删除选中的摄像头同步点" }
        switch EditorTimelineDeleteTarget(selection: editorStore.selection) {
        case .primarySegment: return "删除选中的主片段"
        case .zoom: return "删除选中的缩放动画"
        case .screenMotion: return "删除选中的屏幕 3D"
        case .cameraMotion: return "删除选中的摄像运动"
        case .mosaic: return selectedRegionIsSpotlight ? "删除选中的突出" : "删除选中的柔化"
        case .sticker: return "删除选中的贴图"
        case nil: return "删除当前时间线选中项"
        }
    }

    @discardableResult
    func removeCurrentTimelineSelection() -> Bool {
        guard !editorStore.cropPresentation.isActive else { return false }
        if let selectedCameraSyncAnchorID {
            Task { @MainActor in
                guard !editorStore.cropPresentation.isActive,
                      self.selectedCameraSyncAnchorID == selectedCameraSyncAnchorID else { return }
                performTimelineKeyboardEdit("删除摄像头同步点") {
                    removeCameraSyncAnchor(id: selectedCameraSyncAnchorID)
                }
            }
            return true
        }
        guard let target = EditorTimelineDeleteTarget(selection: editorStore.selection) else {
            return false
        }
        Task { @MainActor in
            guard !editorStore.cropPresentation.isActive,
                  EditorTimelineDeleteTarget(selection: editorStore.selection) == target else { return }
            removeTimelineTarget(target)
        }
        return true
    }

    /// Current playhead time for split (S) and ripple trim (Q/W).
    var effectiveTimelineEditTime: TimeInterval {
        snappedTimelineTime(playbackTime)
    }

    /// Split the selected authored effect when one is selected. Otherwise `S`
    /// retains its established behaviour on the primary recording lane.
    var canSplitCurrentTimelineSelectionAtPlayhead: Bool {
        guard !editorStore.cropPresentation.isActive else { return false }
        let time = effectiveTimelineEditTime
        switch EditorTimelineSplitTarget(selection: editorStore.selection) {
        case let .zoom(id):
            guard let animation = editorStore.project.zoomAnimations.first(where: {
                $0.id == id
            }) else { return false }
            return EditorTimelineMath.split(animation: animation, at: time) != nil
        case let .screenMotion(id):
            guard let clip = editorStore.project.timeline.screenMotionClips.first(where: {
                $0.id == id
            }) else { return false }
            return Self.splitMotionTiming(of: clip.timing, at: time) != nil
        case let .cameraMotion(id):
            guard let clip = editorStore.project.timeline.cameraMotionClips.first(where: {
                $0.id == id
            }) else { return false }
            return Self.splitMotionTiming(of: clip.timing, at: time) != nil
        case let .mosaic(id):
            guard let clip = editorStore.project.timeline.mosaicClips.first(
                where: { $0.id == id }
            ) else { return false }
            return time > clip.timing.startTime + 0.01
                && time < clip.timing.endTime - 0.01
        case let .sticker(id):
            guard let clip = editorStore.project.timeline.stickerClips.first(
                where: { $0.id == id }
            ) else { return false }
            return time > clip.timing.startTime + 0.01
                && time < clip.timing.endTime - 0.01
        case nil:
            return primarySplitCandidate != nil
        }
    }

    var currentTimelineSplitHelp: String {
        switch EditorTimelineSplitTarget(selection: editorStore.selection) {
        case .zoom:
            return "在播放头处分割选中的缩放动画（S）"
        case .screenMotion:
            return "在播放头处分割选中的屏幕 3D（S）"
        case .cameraMotion:
            return "在播放头处分割选中的摄像运动（S）"
        case .mosaic:
            return selectedRegionIsSpotlight ? "在播放头处分割选中的突出（S）" : "在播放头处分割选中的柔化（S）"
        case .sticker:
            return "在播放头处分割选中的贴图（S）"
        case nil:
            return "在播放头处分割主片段（S）；按住 ⌥ 点击片段可直接切开"
        }
    }

    var currentTimelineSplitAccessibilityLabel: String {
        switch EditorTimelineSplitTarget(selection: editorStore.selection) {
        case .zoom: return "分割选中的缩放动画"
        case .screenMotion: return "分割选中的屏幕 3D"
        case .cameraMotion: return "分割选中的摄像运动"
        case .mosaic: return selectedRegionIsSpotlight ? "分割选中的突出" : "分割选中的柔化"
        case .sticker: return "分割选中的贴图"
        case nil: return "在播放头处分割主片段"
        }
    }

    func splitCurrentTimelineSelectionAtPlayhead() {
        guard !editorStore.cropPresentation.isActive else { return }
        let revision = editorStore.revision
        defer { publishTimelineEditFeedback(since: revision, actionName: "分割片段") }
        let time = effectiveTimelineEditTime
        switch EditorTimelineSplitTarget(selection: editorStore.selection) {
        case let .zoom(id):
            splitZoomAnimation(id: id, at: time)
        case let .screenMotion(id):
            splitMotionClip(track: .screen, id: id, atTime: time)
        case let .cameraMotion(id):
            splitMotionClip(track: .camera, id: id, atTime: time)
        case let .mosaic(id):
            splitMosaicClip(id: id, atTime: time)
        case let .sticker(id):
            splitStickerClip(id: id, atTime: time)
        case nil:
            splitPrimarySegmentAtPlayhead()
        }
    }

    func trimZoomAnimation(
        id: UUID,
        edge: RecordingSegmentTrimEdge,
        at time: TimeInterval
    ) {
        guard !editorStore.cropPresentation.isActive,
              let clip = editorStore.project.zoomAnimations.first(where: { $0.id == id }) else { return }
        guard time > clip.startTime + 0.01, time < clip.endTime - 0.01 else { return }
        let duration = timelineDuration
        let resized: ZoomAnimationClip
        switch edge {
        case .left:
            resized = EditorTimelineMath.resizing(
                animation: clip,
                proposedStart: time,
                among: editorStore.project.zoomAnimations,
                duration: duration,
                defaultExit: editorStore.project.motion.defaultZoomTransitionDuration
            )
            guard resized.startTime != clip.startTime else { return }
        case .right:
            resized = EditorTimelineMath.resizing(
                animation: clip,
                proposedEnd: time,
                among: editorStore.project.zoomAnimations,
                duration: duration,
                defaultExit: editorStore.project.motion.defaultZoomTransitionDuration
            )
            guard resized.endTime != clip.endTime else { return }
        }
        do {
            try editorStore.replaceZoom(
                resized,
                actionName: edge == .left ? "Q 修剪缩放开始" : "W 修剪缩放结束"
            )
            seekTimeline(to: edge == .left ? resized.startTime : resized.endTime)
        } catch {
            onError(error.localizedDescription)
        }
    }

    /// Q: remove the current segment material before the edit point and ripple
    /// everything after it left. When a timed effect (zoom or motion) is selected,
    /// trim its leading edge to the edit point instead of affecting the primary clip.
    func rippleDeleteBeforePlayhead() {
        guard !editorStore.cropPresentation.isActive else { return }
        let revision = editorStore.revision
        defer { publishTimelineEditFeedback(since: revision, actionName: "修剪片段开始") }
        let editTime = effectiveTimelineEditTime
        switch EditorTimelineSplitTarget(selection: editorStore.selection) {
        case let .zoom(id):
            trimZoomAnimation(id: id, edge: .left, at: editTime)
        case let .screenMotion(id):
            trimMotionClip(track: .screen, id: id, edge: .left, at: editTime)
        case let .cameraMotion(id):
            trimMotionClip(track: .camera, id: id, edge: .left, at: editTime)
        case let .mosaic(id):
            trimMosaicClip(id: id, edge: .left, atTime: editTime)
        case let .sticker(id):
            trimStickerClip(id: id, edge: .left, atTime: editTime)
        case nil:
            guard let segment = timelineMap?.segment(atOutputTime: editTime),
                  editTime > segment.outputStart + timelineFrameDuration / 2,
                  segment.outputEnd - editTime >= minimumPrimarySegmentDuration else { return }
            do {
                try editorStore.trimPrimarySegment(
                    id: segment.id,
                    edge: .left,
                    toOutputTime: editTime,
                    fullSourceDuration: fullSourceDuration,
                    actionName: "Q 波纹删除"
                )
                primaryTrimDraft = nil
                primaryRetimeDraft = nil
                selectPrimarySegment(segment.id)
                seekTimeline(to: segment.outputStart)
            } catch {
                onError(error.localizedDescription)
            }
        }
    }

    /// W: remove material from the edit point to the current segment's next edit
    /// and ripple the following segment to the same frame boundary. When a timed
    /// effect is selected, trim its trailing edge to the edit point instead.
    func rippleDeleteAfterPlayhead() {
        guard !editorStore.cropPresentation.isActive else { return }
        let revision = editorStore.revision
        defer { publishTimelineEditFeedback(since: revision, actionName: "修剪片段结束") }
        let editTime = effectiveTimelineEditTime
        switch EditorTimelineSplitTarget(selection: editorStore.selection) {
        case let .zoom(id):
            trimZoomAnimation(id: id, edge: .right, at: editTime)
        case let .screenMotion(id):
            trimMotionClip(track: .screen, id: id, edge: .right, at: editTime)
        case let .cameraMotion(id):
            trimMotionClip(track: .camera, id: id, edge: .right, at: editTime)
        case let .mosaic(id):
            trimMosaicClip(id: id, edge: .right, atTime: editTime)
        case let .sticker(id):
            trimStickerClip(id: id, edge: .right, atTime: editTime)
        case nil:
            guard let segment = timelineMap?.segment(atOutputTime: editTime),
                  editTime - segment.outputStart >= minimumPrimarySegmentDuration,
                  segment.outputEnd - editTime > timelineFrameDuration / 2 else { return }
            do {
                try editorStore.trimPrimarySegment(
                    id: segment.id,
                    edge: .right,
                    toOutputTime: editTime,
                    fullSourceDuration: fullSourceDuration,
                    actionName: "W 波纹删除"
                )
                primaryTrimDraft = nil
                primaryRetimeDraft = nil
                selectPrimarySegment(segment.id)
                seekTimeline(to: editTime)
            } catch {
                onError(error.localizedDescription)
            }
        }
    }

    func removeTimelineTarget(_ target: EditorTimelineDeleteTarget) {
        guard !editorStore.cropPresentation.isActive else { return }
        let revision = editorStore.revision
        defer { publishTimelineEditFeedback(since: revision, actionName: "删除片段") }
        withTransaction(Transaction(animation: nil)) {
            switch target {
            case let .primarySegment(id):
                removePrimarySegment(id: id)
            case let .screenMotion(id):
                guard let clip = persistedMotionClip(track: .screen, id: id) else { return }
                removeMotionClip(clip)
            case let .cameraMotion(id):
                guard let clip = persistedMotionClip(track: .camera, id: id) else { return }
                removeMotionClip(clip)
            case let .zoom(id):
                removeZoomAnimation(id: id)
            case .mosaic, .sticker:
                do {
                    try editorStore.removeSelectedOverlay()
                } catch {
                    onError(error.localizedDescription)
                }
            }
        }
    }

    func removeDeleteKeyMonitor() {
        guard let deleteKeyMonitor else { return }
        NSEvent.removeMonitor(deleteKeyMonitor)
        self.deleteKeyMonitor = nil
    }

}
