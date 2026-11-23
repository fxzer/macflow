import RecorderCore
import SwiftUI

struct EditorAutomaticZoomControls: View {
    @ObservedObject var store: EditorStore
    let onAdd: () -> Void
    let onError: (String) -> Void
    @AppStorage(AppPreferences.automaticallyCreatesZoomsKey) private var automaticallyCreatesZooms = true

    private var hasAutomaticClips: Bool {
        store.project.zoomAnimations.contains { $0.origin == .automatic }
    }

    var body: some View {
        EditorInspectorSection("自动缩放") {
            Toggle(appLocalized("新录制自动添加缩放"), isOn: $automaticallyCreatesZooms)
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(RecorderStyle.switchTint)
                .font(.appUI(size: 12))
                .accessibilityIdentifier("editor.zoom.automatic-recording")
            Text(appLocalized("只影响之后的新录制；当前项目的动画可单独移除。"))
                .font(.appUI(size: 11)).foregroundStyle(.secondary)
            Button(appLocalized("移除当前自动缩放")) {
                var timeline = store.project.timeline
                timeline.zoomClips.removeAll { $0.origin == .automatic }
                do { try store.replaceTimeline(with: timeline, actionName: "移除自动缩放") }
                catch { onError(error.localizedDescription) }
            }
            .buttonStyle(.editorQuiet)
            .disabled(!hasAutomaticClips)
            .accessibilityIdentifier("editor.zoom.remove-automatic")
            Button(appLocalized("在播放头添加缩放"), action: onAdd)
                .buttonStyle(.editorQuiet)
                .accessibilityIdentifier("editor.zoom.add-at-playhead")
        }
    }
}

extension EditorInspectorView {
    func addZoomAtPlayhead() {
        guard let animation = EditorTimelineMath.fitZoomAnimation(
            start: playbackTime, end: min(playbackTime + 1.5, timelineDuration),
            among: editorStore.project.zoomAnimations, duration: timelineDuration,
            scale: editorStore.project.motion.defaultZoomScale ?? AppPreferences.rememberedZoomCreationScale,
            origin: .manual,
            easing: editorStore.project.motion.defaultZoomEasing,
            transitionDuration: editorStore.project.motion.defaultZoomTransitionDuration
        ) else {
            onError("播放头附近没有空间添加缩放，请移动播放头。")
            return
        }
        performEditorCommand {
            try editorStore.insertZoom(animation, actionName: "在播放头添加缩放")
            visibleTimelineTracks.insert(.zoom)
            editorStore.selection = .zoom(animation.id)
        }
    }

}
