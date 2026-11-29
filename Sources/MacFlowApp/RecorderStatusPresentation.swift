import AppKit
import Combine

/// 状态栏在控制条被遮挡时仍能明确表达待机、录制和暂停。
@MainActor
final class RecorderStatusPresentation: NSObject, NSMenuItemValidation {
    private weak var item: NSStatusItem?
    private weak var model: AppModel?
    private var subscriptions: Set<AnyCancellable> = []

    init(item: NSStatusItem?, model: AppModel) {
        self.item = item
        self.model = model
        super.init()
        guard let item else { return }
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        Publishers.MergeMany([
            model.$phase.map { _ in () }.eraseToAnyPublisher(),
            model.$isRecordingPaused.map { _ in () }.eraseToAnyPublisher(),
            model.$recorderTransitionStage.map { _ in () }.eraseToAnyPublisher(),
            model.$quickRecordingCountdown.map { _ in () }.eraseToAnyPublisher(),
            model.$isCancellingPreparation.map { _ in () }.eraseToAnyPublisher(),
            model.$isPauseTransitioning.map { _ in () }.eraseToAnyPublisher(),
        ])
        .dropFirst(6)
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.refresh() }
        .store(in: &subscriptions)
        Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
        refresh()
    }

    @discardableResult
    func appendRecordingControls(
        to menu: NSMenu,
        shortcut: (key: String, modifiers: NSEvent.ModifierFlags)? = nil
    ) -> Bool {
        guard let model else { return false }
        if model.phase == .preparing {
            let cancel = NSMenuItem(
                title: appLocalized("取消准备录制"),
                action: #selector(cancelPreparation(_:)),
                keyEquivalent: shortcut?.key ?? ""
            )
            if let shortcut {
                cancel.keyEquivalentModifierMask = shortcut.modifiers
            }
            cancel.target = self
            cancel.identifier = NSUserInterfaceItemIdentifier("recorder.status.cancel-preparation")
            cancel.isEnabled = validateMenuItem(cancel)
            menu.addItem(cancel)
            menu.addItem(.separator())
            return true
        }
        guard model.phase == .recording else { return false }
        let stop = NSMenuItem(
            title: appLocalized("结束录制"),
            action: #selector(stopRecording(_:)),
            keyEquivalent: shortcut?.key ?? ""
        )
        if let shortcut {
            stop.keyEquivalentModifierMask = shortcut.modifiers
        }
        stop.target = self
        stop.image = NSImage(systemSymbolName: "stop.fill", accessibilityDescription: nil)
        stop.identifier = NSUserInterfaceItemIdentifier("recorder.status.stop")
        stop.isEnabled = true
        menu.addItem(stop)

        let pause = NSMenuItem(
            title: appLocalized(model.isRecordingPaused ? "继续录制" : "暂停录制"),
            action: #selector(toggleRecordingPause(_:)),
            keyEquivalent: ""
        )
        pause.target = self
        pause.identifier = NSUserInterfaceItemIdentifier("recorder.status.pause-resume")
        pause.isEnabled = validateMenuItem(pause)
        menu.addItem(pause)
        menu.addItem(.separator())
        return true
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let model else { return false }
        if menuItem.action == #selector(cancelPreparation(_:)) {
            return model.phase == .preparing && !model.isCancellingPreparation
        }
        guard model.phase == .recording else { return false }
        if menuItem.action == #selector(toggleRecordingPause(_:)) {
            menuItem.title = appLocalized(model.isRecordingPaused ? "继续录制" : "暂停录制")
            menuItem.image = NSImage(
                systemSymbolName: model.isRecordingPaused ? "play.fill" : "pause.fill",
                accessibilityDescription: nil
            )
            return !model.isPauseTransitioning
        }
        return menuItem.action == #selector(stopRecording(_:))
    }

    @objc private func cancelPreparation(_ sender: NSMenuItem) { model?.cancelRecordingPreparation() }

    @objc private func stopRecording(_ sender: NSMenuItem) {
        model?.stopRecording()
    }

    @objc private func toggleRecordingPause(_ sender: NSMenuItem) {
        model?.toggleRecordingPause()
    }

    private func refresh() {
        guard let model, let item, let button = item.button else { return }
        let icon: RecorderStatusIcon
        let state: String
        var title = ""
        if model.phase == .recording {
            icon = model.isRecordingPaused ? .paused : .recording
            state = appLocalized(model.isRecordingPaused ? "录制已暂停" : "正在录制")
            title = Self.timecode(model.elapsedRecordingTime(at: Date()))
        } else if let seconds = model.quickRecordingCountdown {
            icon = .app
            state = appLocalized("录制倒计时")
            title = "\(seconds)"
        } else if model.phase == .preparing || model.phase == .finishing {
            icon = .app
            if model.phase == .preparing {
                state = appLocalized("正在准备录制")
            } else if model.recorderTransitionStage == .discardingRecording {
                state = appLocalized("正在处理…")
            } else {
                state = appLocalized("正在保存录制")
            }
        } else {
            icon = .app
            state = appLocalized("待机")
        }
        let nextImage = icon.image
        let nextImagePosition: NSControl.ImagePosition = title.isEmpty ? .imageOnly : .imageLeading
        let nextTitle = title.isEmpty ? "" : " " + title
        let nextLength: CGFloat = title.isEmpty ? NSStatusItem.squareLength : NSStatusItem.variableLength
        let nextTooltip = "\(AppIdentity.displayName) · \(state) \(title)"
        let nextIdentifier = "recorder.status.\(model.phase == .recording ? (model.isRecordingPaused ? "paused" : "recording") : "idle")"

        if button.image !== nextImage { button.image = nextImage }
        if button.imagePosition != nextImagePosition { button.imagePosition = nextImagePosition }
        if button.title != nextTitle { button.title = nextTitle }
        if item.length != nextLength { item.length = nextLength }
        if button.toolTip != nextTooltip {
            button.toolTip = nextTooltip
            button.setAccessibilityLabel(nextTooltip)
        }
        if button.accessibilityIdentifier() != nextIdentifier {
            button.setAccessibilityIdentifier(nextIdentifier)
        }
        for menuItem in item.menu?.items ?? [] where menuItem.target === self {
            let enabled = validateMenuItem(menuItem)
            if menuItem.isEnabled != enabled { menuItem.isEnabled = enabled }
        }
    }

    static func timecode(_ duration: TimeInterval) -> String {
        let seconds = max(Int(duration), 0)
        return seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
