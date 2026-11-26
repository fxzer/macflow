import AppKit
import Combine

/// 暂停态静态抽帧图片状态：仅在切换暂停帧时变化，供检查器局部静态预览订阅，
/// 隔离 `hoverTime` / `scrubTime` / `discontinuityID` 的 60Hz 高频刷新。
@MainActor
final class EditorPlaybackPausedImagesState: ObservableObject {
    @Published var screenImage: NSImage?
    @Published var cameraImage: NSImage?
}

/// 拖动刷帧、悬浮预览时钟与跳转代次状态：只影响画布实时渲染，不广播给检查器与时间线。
@MainActor
final class EditorPlaybackPreviewState: ObservableObject {
    @Published var hoverTime: TimeInterval?
    @Published var scrubTime: TimeInterval?
    @Published var discontinuityID: UInt64 = 0
}
