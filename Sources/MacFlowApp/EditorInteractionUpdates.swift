import Combine
import Foundation
import RecorderCore

/// 高频草稿与文档提交分开广播；仅画布、检查器订阅完整预览，时间线订阅其相关域。
@MainActor
final class EditorInteractionUpdates: ObservableObject {
    @Published private(set) var revision: UInt64 = 0
    func notify() { revision &+= 1 }
}

struct EditorAudioPreview: Equatable {
    let audio: AudioStyle
    let overrides: [UUID: PrimarySegmentAudioOverrides]
    init(audio: AudioStyle, overrides: [UUID: PrimarySegmentAudioOverrides]) {
        self.audio = audio
        self.overrides = overrides
    }

    init(_ project: RecorderProject) {
        audio = project.audio
        overrides = project.timeline.primarySegmentAudioOverrides
    }
}
