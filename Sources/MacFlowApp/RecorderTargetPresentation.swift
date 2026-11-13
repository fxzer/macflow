import AppKit
import RecorderCore

extension AppModel {
    func hasRecorderTarget(for source: CaptureSource) -> Bool {
        captureSetup.target?.source == source
    }

    func recorderStartTitle(for source: CaptureSource) -> String {
        guard !hasRecorderTarget(for: source) else { return "开始录制" }
        switch source {
        case .display: return "选择屏幕并录制"
        case .window: return "选择窗口并录制"
        case .area: return "框选区域并录制"
        case .device: return "选择设备并录制"
        }
    }

    func recorderTargetDescription(for source: CaptureSource) -> String {
        if let recordingTargetNotice { return recordingTargetNotice }
        guard let target = captureSetup.target, target.source == source else {
            return appLocalized(recorderStartTitle(for: source))
        }
        switch target {
        case let .display(_, name): return name
        case let .window(_, name, _, _): return name
        case let .device(_, name): return name
        case let .area(id, name, rect):
            let display = availableDisplays.first { $0.id == id }
            let size = display.map { "\(Int(Double($0.width) * rect.width)) × \(Int(Double($0.height) * rect.height))" } ?? ""
            return [name ?? appLocalized("区域"), size].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }
}
