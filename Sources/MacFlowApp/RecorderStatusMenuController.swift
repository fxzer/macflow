import AppKit
import Carbon
import RecorderCore

/// 状态栏菜单项在不同应用阶段下的可用性与显隐策略（纯逻辑，便于单测）。
struct RecorderStatusMenuPolicy: Equatable, Sendable {
    let phase: AppPhase
    let hasActiveEditor: Bool
    let isManualGuideActive: Bool
    let showsPermissionGate: Bool
    let hasRecentProject: Bool

    var canStartRecording: Bool {
        phase == .setup || phase == .editor
    }

    var canToggleAudioDefaults: Bool {
        phase == .setup || phase == .editor
    }

    var canOpenProjectHistory: Bool {
        phase == .setup || phase == .editor
    }

    var canOpenLastProject: Bool {
        hasRecentProject && (phase == .setup || phase == .editor)
    }

    var canOpenProjectPicker: Bool {
        phase == .setup || phase == .editor
    }

    var showsCurrentWindowFocusItem: Bool {
        isManualGuideActive
            || showsPermissionGate
            || phase == .recordingComplete
            || hasActiveEditor
    }
}

/// 负责状态栏 `NSStatusItem` 生命周期、菜单项构建与跨阶段录制/历史入口调度。
@MainActor
final class RecorderStatusMenuController: NSObject, NSMenuDelegate {
    private weak var model: AppModel?
    private let onOpenSettings: () -> Void
    private let onQuit: (NSMenuItem) -> Void
    private var statusItem: NSStatusItem?
    private var statusPresentation: RecorderStatusPresentation?
    private var cachedRecentSummaries: [RecentProjectSummary] = []
    private var summaryRefreshGeneration: UInt64 = 0
    private var summaryRefreshTask: Task<Void, Never>?

    init(
        model: AppModel,
        installsStatusItem: Bool = true,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping (NSMenuItem) -> Void
    ) {
        self.model = model
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
        super.init()
        if installsStatusItem {
            installStatusItem()
        } else {
            statusPresentation = RecorderStatusPresentation(item: nil, model: model)
        }
    }

    func refreshLocalization() {
        let applicationName = AppIdentity.displayName
        statusItem?.button?.setAccessibilityLabel(
            String(format: appLocalized("%@菜单"), applicationName)
        )
        if let menu = statusItem?.menu {
            rebuildMenu(menu)
        }
    }

    func invalidate() {
        summaryRefreshTask?.cancel()
        summaryRefreshTask = nil
        statusPresentation = nil
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem?.menu else { return }
        rebuildMenu(menu)
        refreshRecentSummariesInBackground()
    }

    private func installStatusItem() {
        guard statusItem == nil else { return }
        let applicationName = AppIdentity.displayName
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = RecorderStatusIcon.app.image
            button.imageScaling = .scaleProportionallyDown
            button.imagePosition = .imageOnly
            button.toolTip = applicationName
            button.setAccessibilityLabel(
                String(format: appLocalized("%@菜单"), applicationName)
            )
        }

        let menu = NSMenu(title: applicationName)
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        statusItem = item
        if let model {
            statusPresentation = RecorderStatusPresentation(item: item, model: model)
        }
        rebuildMenu(menu)
    }

    func rebuildMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let shortcut = Self.menuKeyEquivalent(for: AppPreferences.recordingHotKeyShortcut)
        let addedLiveControls = statusPresentation?.appendRecordingControls(
            to: menu,
            shortcut: shortcut
        ) ?? false

        let recentEntries = RecorderRecentMenuBuilder.resolvedEntries(
            model: model,
            cachedSummaries: cachedRecentSummaries
        )
        let phase = model?.phase ?? .setup
        let policy = RecorderStatusMenuPolicy(
            phase: phase,
            hasActiveEditor: WindowCoordinator.activeEditorModel != nil,
            isManualGuideActive: WindowCoordinator.isManualGuideActive,
            showsPermissionGate: model?.showsRequiredPermissionGate == true,
            hasRecentProject: !recentEntries.isEmpty
        )

        // 1. 录制主入口与分模式直达（录制/准备阶段顶部已由 statusPresentation 提供，避免重复）
        if !addedLiveControls {
            let newRecording = makeItem(
                title: appLocalized(phase == .recording ? "结束录制" : phase == .preparing ? "取消准备录制" : "新建录制…"),
                symbol: "record.circle",
                action: #selector(startNewRecording(_:)),
                enabled: policy.canStartRecording || phase == .recording || phase == .preparing
            )
            if let shortcut {
                newRecording.keyEquivalent = shortcut.key
                newRecording.keyEquivalentModifierMask = shortcut.modifiers
            }
            menu.addItem(newRecording)
            menu.addItem(.separator())
        }

        menu.addItem(makeSourceItem(.display, title: "录制显示器", symbol: "display", enabled: policy.canStartRecording))
        menu.addItem(makeSourceItem(.window, title: "录制窗口", symbol: "macwindow", enabled: policy.canStartRecording))
        menu.addItem(makeSourceItem(.area, title: "录制区域", symbol: "viewfinder", enabled: policy.canStartRecording))
        menu.addItem(makeSourceItem(.device, title: "录制 iOS 设备", symbol: "iphone", enabled: policy.canStartRecording))
        menu.addItem(.separator())

        // 2. 音频快捷开关（保留 MacFlow 录制前核对能力）
        let systemAudio = NSMenuItem(
            title: appLocalized("系统声音"),
            action: #selector(toggleDefaultSystemAudio(_:)),
            keyEquivalent: ""
        )
        systemAudio.target = self
        systemAudio.state = AppPreferences.isDefaultSystemAudioRecordingEnabled ? .on : .off
        systemAudio.isEnabled = policy.canToggleAudioDefaults
        menu.addItem(systemAudio)

        let microphoneName = UserDefaults.standard.string(
            forKey: CaptureDevicePreferenceKey.microphoneName
        )
        let microphone = NSMenuItem(
            title: appLocalized("麦克风"),
            action: #selector(toggleDefaultMicrophone(_:)),
            keyEquivalent: ""
        )
        microphone.target = self
        microphone.toolTip = microphoneName.map {
            String(format: appLocalized("当前麦克风：%@"), $0)
        }
        microphone.state = AppPreferences.isDefaultMicrophoneRecordingEnabled ? .on : .off
        microphone.isEnabled = policy.canToggleAudioDefaults
        menu.addItem(microphone)
        menu.addItem(.separator())

        // 3. 录制历史、最近项目与成品直达
        let showHistory = makeItem(
            title: appLocalized("显示录制历史…"),
            symbol: "rectangle.stack",
            action: #selector(toggleProjectHistory(_:)),
            enabled: policy.canOpenProjectHistory
        )
        menu.addItem(showHistory)

        RecorderRecentMenuBuilder.appendRecentSection(
            to: menu,
            entries: recentEntries,
            target: self,
            openProjectAction: #selector(openRecentProjectFromStatusMenu(_:)),
            enabled: policy.canOpenProjectHistory
        )

        let openProject = makeItem(
            title: appLocalized("打开项目…"),
            symbol: "folder",
            action: #selector(openProjectPicker(_:)),
            keyEquivalent: "o",
            modifiers: [.command],
            enabled: policy.canOpenProjectPicker
        )
        menu.addItem(openProject)

        let openExportFolder = makeItem(
            title: appLocalized("打开成品文件夹"),
            symbol: "folder.badge.gearshape",
            action: #selector(openExportFolderFromStatusMenu(_:)),
            enabled: true
        )
        menu.addItem(openExportFolder)

        if policy.showsCurrentWindowFocusItem {
            let focusWindow = makeItem(
                title: WindowCoordinator.currentWindowActionTitle(),
                symbol: "macwindow.on.rectangle",
                action: #selector(showCurrentWindow(_:)),
                enabled: true
            )
            menu.addItem(focusWindow)
        }
        menu.addItem(.separator())

        // 4. 应用管理
        let settings = makeItem(
            title: appLocalized("偏好设置…"),
            symbol: "gearshape",
            action: #selector(openSettings(_:)),
            keyEquivalent: ",",
            modifiers: [.command],
            enabled: true
        )
        menu.addItem(settings)
        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: String(format: appLocalized("退出 %@"), AppIdentity.displayName),
            action: #selector(quitApp(_:)),
            keyEquivalent: "q"
        )
        quit.keyEquivalentModifierMask = [.command]
        quit.target = self
        menu.addItem(quit)
    }

    private func makeSourceItem(
        _ source: CaptureSource,
        title: String,
        symbol: String,
        enabled: Bool
    ) -> NSMenuItem {
        let item = makeItem(
            title: appLocalized(title),
            symbol: symbol,
            action: #selector(startSourceRecording(_:)),
            enabled: enabled
        )
        item.representedObject = source.rawValue
        return item
    }

    private func makeItem(
        title: String,
        symbol: String,
        action: Selector,
        keyEquivalent: String = "",
        modifiers: NSEvent.ModifierFlags = [],
        enabled: Bool
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        if !keyEquivalent.isEmpty {
            item.keyEquivalentModifierMask = modifiers
        }
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        item.isEnabled = enabled
        return item
    }

    @objc private func startNewRecording(_ sender: NSMenuItem) {
        WindowCoordinator.startNewRecordingFromMenu(source: nil)
    }

    @objc private func startSourceRecording(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let source = CaptureSource(rawValue: rawValue) else { return }
        WindowCoordinator.startNewRecordingFromMenu(source: source)
    }

    @objc private func toggleDefaultSystemAudio(_ sender: NSMenuItem) {
        guard let phase = model?.phase, phase == .setup || phase == .editor else { return }
        let enabled = !AppPreferences.isDefaultSystemAudioRecordingEnabled
        model?.setDefaultSystemAudioRecordingEnabled(enabled)
        sender.state = enabled ? .on : .off
    }

    @objc private func toggleDefaultMicrophone(_ sender: NSMenuItem) {
        guard let phase = model?.phase, phase == .setup || phase == .editor else { return }
        let enabled = !AppPreferences.isDefaultMicrophoneRecordingEnabled
        model?.setDefaultMicrophoneRecordingEnabled(enabled)
        sender.state = enabled ? .on : .off
    }

    @objc private func toggleProjectHistory(_ sender: NSMenuItem) {
        WindowCoordinator.toggleProjectHistory()
    }

    @objc private func openRecentProjectFromStatusMenu(_ sender: NSMenuItem) {
        guard let targetURL = sender.representedObject as? URL else { return }
        RecorderRecentMenuBuilder.openRecentProject(at: targetURL, on: model)
    }

    @objc private func openExportFolderFromStatusMenu(_ sender: NSMenuItem) {
        WindowCoordinator.hideProjectHistory(animated: false)
        RecorderRecentMenuBuilder.openExportDirectoryInFinder()
    }

    private func refreshRecentSummariesInBackground() {
        summaryRefreshGeneration &+= 1
        let generation = summaryRefreshGeneration
        summaryRefreshTask?.cancel()
        let loader = Task.detached(priority: .utility) {
            ProjectStore.recentProjectSummaries(limit: RecorderRecentMenuBuilder.totalLimit)
        }
        summaryRefreshTask = Task { @MainActor [weak self] in
            guard let self else {
                loader.cancel()
                return
            }
            defer {
                if summaryRefreshGeneration == generation {
                    summaryRefreshTask = nil
                }
            }
            let summaries = await withTaskCancellationHandler {
                await loader.value
            } onCancel: {
                loader.cancel()
            }
            guard !Task.isCancelled,
                  summaryRefreshGeneration == generation else { return }
            let changed = summaries != cachedRecentSummaries
            cachedRecentSummaries = summaries
            model?.recentProjectSummaries = summaries
            model?.latestRecentProjectSummary = summaries.first
            if changed, let menu = statusItem?.menu {
                rebuildMenu(menu)
            }
        }
    }

    @objc private func openProjectPicker(_ sender: NSMenuItem) {
        WindowCoordinator.hideProjectHistory(animated: false)
        WindowCoordinator.openProjectFromMenu()
    }

    @objc private func showCurrentWindow(_ sender: NSMenuItem) {
        WindowCoordinator.hideProjectHistory(animated: true)
        WindowCoordinator.bringCurrentWindowFront()
    }

    @objc private func openSettings(_ sender: NSMenuItem) {
        WindowCoordinator.hideProjectHistory(animated: true)
        onOpenSettings()
    }

    @objc private func quitApp(_ sender: NSMenuItem) {
        onQuit(sender)
    }

    static func menuKeyEquivalent(
        for shortcut: RecordingHotKeyShortcut
    ) -> (key: String, modifiers: NSEvent.ModifierFlags)? {
        var modifiers: NSEvent.ModifierFlags = []
        if shortcut.modifiers & UInt32(controlKey) != 0 { modifiers.insert(.control) }
        if shortcut.modifiers & UInt32(optionKey) != 0 { modifiers.insert(.option) }
        if shortcut.modifiers & UInt32(shiftKey) != 0 { modifiers.insert(.shift) }
        if shortcut.modifiers & UInt32(cmdKey) != 0 { modifiers.insert(.command) }
        guard !modifiers.isEmpty else { return nil }

        let key: String
        switch Int(shortcut.keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter: key = "\r"
        case kVK_Tab: key = "\t"
        case kVK_Space: key = " "
        case kVK_Delete: key = "\u{8}"
        case kVK_ForwardDelete: key = "\u{7f}"
        default:
            let normalized = shortcut.keyLabel.lowercased()
            guard normalized.count == 1 else { return nil }
            key = normalized
        }
        return (key, modifiers)
    }
}
