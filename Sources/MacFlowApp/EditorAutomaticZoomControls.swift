import RecorderCore
import SwiftUI

struct EditorAutomaticZoomControls: View {
    @ObservedObject var store: EditorStore
    let hasPointerClicks: Bool
    let onAdd: () -> Void
    let onGenerateAutomatic: () -> Void
    let onError: (String) -> Void
    @AppStorage(AppPreferences.automaticallyCreatesZoomsKey) private var automaticallyCreatesZooms = true

    private var hasAutomaticClips: Bool {
        store.project.zoomAnimations.contains { $0.origin == .automatic }
    }

    private var isZoomEnabled: Bool {
        store.previewProject.motion.isZoomEnabled
    }

    private var zoomEnabledBinding: Binding<Bool> {
        Binding(
            get: { store.previewProject.motion.isZoomEnabled },
            set: { enabled in
                guard store.project.motion.isZoomEnabled != enabled else { return }
                var motion = store.project.motion
                motion.isZoomEnabled = enabled
                do {
                    try store.replaceMotion(
                        with: motion,
                        actionName: enabled ? "启用缩放动画" : "停用缩放动画"
                    )
                } catch {
                    onError(error.localizedDescription)
                }
            }
        )
    }

    var body: some View {
        EditorInspectorSection("缩放控制") {
            EditorToggle(isOn: zoomEnabledBinding, title: "启用当前视频缩放")
                .accessibilityIdentifier("editor.zoom.enabled")
            Text(appLocalized(
                isZoomEnabled
                    ? "关闭可无损停用全部缩放，随时对比开关效果。"
                    : "已停用预览与导出中的全部缩放，原有片段仍会保留。"
            ))
            .font(.appUI(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Button(appLocalized("在当前位置添加缩放"), action: onAdd)
                .buttonStyle(.editorQuiet)
                .accessibilityIdentifier("editor.zoom.add-at-playhead")

            if hasAutomaticClips {
                Button(appLocalized("移除当前自动缩放")) {
                    var timeline = store.project.timeline
                    timeline.zoomClips.removeAll { $0.origin == .automatic }
                    do { try store.replaceTimeline(with: timeline, actionName: "移除自动缩放") }
                    catch { onError(error.localizedDescription) }
                }
                .buttonStyle(.editorQuiet)
                .accessibilityIdentifier("editor.zoom.remove-automatic")
            } else if hasPointerClicks {
                Button(appLocalized("根据点击生成自动缩放"), action: onGenerateAutomatic)
                    .buttonStyle(.editorQuiet)
                    .accessibilityIdentifier("editor.zoom.generate-automatic")
            }

            EditorFadingHairline()
                .padding(.vertical, 2)

            Toggle(appLocalized("新录制自动添加缩放"), isOn: $automaticallyCreatesZooms)
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(RecorderStyle.switchTint)
                .font(.appUI(size: 12))
                .accessibilityIdentifier("editor.zoom.automatic-recording")
            Text(appLocalized("仅影响之后的新录制；录制时仍会记录鼠标轨迹。"))
                .font(.appUI(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension EditorInspectorView {
    var hasRecordedPointerClicks: Bool {
        let outputEvents = mediaSession.mediaPlan?.pointer.segments.flatMap(\.track.events) ?? pointerEvents
        return outputEvents.contains { $0.kind == .leftClick || $0.kind == .rightClick }
    }

    func addZoomAtPlayhead() {
        guard let animation = EditorTimelineMath.fitZoomAnimation(
            start: playbackTime, end: min(playbackTime + 1.5, timelineDuration),
            among: editorStore.project.zoomAnimations, duration: timelineDuration,
            scale: editorStore.project.motion.defaultZoomScale ?? AppPreferences.rememberedZoomCreationScale,
            origin: .manual,
            easing: editorStore.project.motion.defaultZoomEasing,
            transitionDuration: editorStore.project.motion.defaultZoomTransitionDuration
        ) else {
            onError("当前位置附近空间不足，请先移动时间指针。")
            return
        }
        performEditorCommand {
            if !editorStore.project.motion.isZoomEnabled {
                var project = editorStore.project
                project.motion.isZoomEnabled = true
                project.timeline.zoomClips.append(animation)
                EditorTimelineAuthoredOrder.normalize(&project.timeline.zoomClips)
                try editorStore.replaceProject(with: project, actionName: "添加缩放动画")
            } else {
                try editorStore.insertZoom(animation, actionName: "在当前位置添加缩放")
            }
            visibleTimelineTracks.insert(.zoom)
            editorStore.selection = .zoom(animation.id)
        }
    }

    func generateAutomaticZoomsFromPointerEvents() {
        let outputEvents = mediaSession.mediaPlan?.pointer.segments.flatMap(\.track.events) ?? pointerEvents
        let generated = AutoZoomPlanner.makeAnimations(
            for: outputEvents,
            zoomScale: editorStore.project.motion.defaultZoomScale ?? AppPreferences.rememberedZoomCreationScale,
            easing: editorStore.project.motion.defaultZoomEasing,
            transitionDuration: editorStore.project.motion.defaultZoomTransitionDuration
        )
        let maxDuration = max(timelineDuration, 0)
        let manualClips = editorStore.project.timeline.zoomClips.filter { $0.origin == .manual }
        let usable = generated.compactMap { clip -> ZoomAnimationClip? in
            let clampedStart = min(max(clip.startTime, 0), maxDuration)
            let clampedEnd = min(max(clip.endTime, clampedStart), maxDuration)
            guard clampedEnd - clampedStart > 0.1 else { return nil }
            let overlapsManual = manualClips.contains {
                clampedStart < $0.endTime && clampedEnd > $0.startTime
            }
            guard !overlapsManual else { return nil }
            var adjusted = clip
            adjusted.startTime = clampedStart
            adjusted.endTime = clampedEnd
            return adjusted
        }
        guard !usable.isEmpty else {
            onError(appLocalized("当前录制中没有可生成自动缩放的鼠标点击位置。"))
            return
        }
        performEditorCommand {
            var project = editorStore.project
            project.motion.isZoomEnabled = true
            project.timeline.zoomClips.removeAll { $0.origin == .automatic }
            project.timeline.zoomClips.append(contentsOf: usable)
            EditorTimelineAuthoredOrder.normalize(&project.timeline.zoomClips)
            try editorStore.replaceProject(with: project, actionName: "生成自动缩放")
            visibleTimelineTracks.insert(.zoom)
        }
    }
}
