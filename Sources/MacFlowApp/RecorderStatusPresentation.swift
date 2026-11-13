import AppKit
import Combine

/// 状态栏在控制条被遮挡时仍能明确表达待机、录制和暂停。
@MainActor
final class RecorderStatusPresentation {
    private weak var item: NSStatusItem?
    private weak var model: AppModel?
    private var subscriptions: Set<AnyCancellable> = []

    init(item: NSStatusItem, model: AppModel) {
        self.item = item
        self.model = model
        model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }.store(in: &subscriptions)
        Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
        refresh()
    }

    private func refresh() {
        guard let model, let item, let button = item.button else { return }
        let symbol: String
        let state: String
        var title = ""
        var color: NSColor?
        if model.phase == .recording {
            symbol = model.isRecordingPaused ? "pause.fill" : "record.circle.fill"
            state = appLocalized(model.isRecordingPaused ? "录制已暂停" : "正在录制")
            title = Self.timecode(model.elapsedRecordingTime(at: Date()))
            color = model.isRecordingPaused ? .systemOrange : .systemRed
        } else if let seconds = model.quickRecordingCountdown {
            symbol = "timer"
            state = appLocalized("录制倒计时")
            title = "\(seconds)"
        } else if model.phase == .preparing || model.phase == .finishing {
            symbol = "hourglass"
            state = appLocalized(model.phase == .preparing ? "正在准备录制" : "正在保存录制")
        } else {
            symbol = "viewfinder"
            state = appLocalized("待机")
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: state)
        button.image = color.flatMap { image?.withSymbolConfiguration(.init(paletteColors: [$0])) } ?? image
        button.image?.isTemplate = color == nil
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        button.title = title.isEmpty ? "" : " " + title
        item.length = title.isEmpty ? NSStatusItem.squareLength : NSStatusItem.variableLength
        button.toolTip = "\(AppIdentity.displayName) · \(state) \(title)"
        button.setAccessibilityLabel(button.toolTip)
        button.setAccessibilityIdentifier("recorder.status.\(model.phase == .recording ? (model.isRecordingPaused ? "paused" : "recording") : "idle")")
    }

    static func timecode(_ duration: TimeInterval) -> String {
        let seconds = max(Int(duration), 0)
        return seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
