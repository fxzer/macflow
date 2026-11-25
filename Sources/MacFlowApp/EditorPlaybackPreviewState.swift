import AppKit
import Combine

/// 帧像素和悬浮预览时钟只影响画布与检查器，不广播给时间线、工具栏和媒体准备任务。
@MainActor
final class EditorPlaybackPreviewState: ObservableObject {
    @Published var screenImage: NSImage?
    @Published var cameraImage: NSImage?
    @Published var hoverTime: TimeInterval?
}
