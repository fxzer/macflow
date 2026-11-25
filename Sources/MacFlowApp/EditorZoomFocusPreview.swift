import Combine
import Foundation
import QuartzCore
import RecorderCore
import SwiftUI

/// 使用现有播放器时钟，暂停拖动即时更新，播放期间只刷新本区域且上限 8fps。
struct EditorZoomFocusPreview<Content: View>: View {
    @ObservedObject var playbackController: EditorPlaybackController
    let animation: ZoomAnimationClip
    @ViewBuilder let content: (TimeInterval) -> Content
    @StateObject private var clock = EditorZoomFocusClock()

    static func outputTime(for animation: ZoomAnimationClip, currentTime: TimeInterval) -> TimeInterval {
        min(max(currentTime.isFinite ? currentTime : animation.startTime, animation.startTime), animation.endTime)
    }

    var body: some View {
        content(Self.outputTime(for: animation,
            currentTime: clock.outputTime ?? playbackController.outputTime))
            .onAppear { playbackController.addNativeTimelineObserver(clock) }
            .onDisappear { playbackController.removeNativeTimelineObserver(clock) }
    }
}

@MainActor
final class EditorZoomFocusClock: ObservableObject, EditorPlaybackTimelineObserver {
    @Published private(set) var outputTime: TimeInterval?
    private var lastRefresh: TimeInterval = -.infinity

    func editorPlaybackTimelineDidUpdate(_ snapshot: EditorPlaybackTimelineSnapshot) {
        let now = CACurrentMediaTime()
        guard !snapshot.isPlaying || now - lastRefresh >= 1.0 / 8 else { return }
        guard outputTime != snapshot.outputTime else { return }
        lastRefresh = now
        outputTime = snapshot.outputTime
    }
}
