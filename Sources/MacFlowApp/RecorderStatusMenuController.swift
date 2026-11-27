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
    let isFirstLaunchGuideAvailable: Bool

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
    private let onOpenFirstLaunchGuide: () -> Void
    private let onQuit: (NSMenuItem) -> Void
    private var statusItem: NSStatusItem?
    private var statusPresentation: RecorderStatusPresentation?
    private var cachedRecentSummary: RecentProjectSummary?
    private weak var openLastMenuItem: NSMenuItem?
    private var summaryRefreshGeneration: UInt64 = 0
    private var summaryRefreshTask: Task<Void, Never>?

    init(
        model: AppModel,
        onOpenSettings: @escaping () -> Void,
        onOpenFirstLaunchGuide: @escaping () -> Void,
        onQuit: @escaping (NSMenuItem) -> Void
    ) {
        self.model = model
        self.onOpenSettings = onOpenSettings
        self.onOpenFirstLaunchGuide = onOpenFirstLaunchGuide
        self.onQuit = onQuit
        super.init()
        installStatusItem()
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
        refreshRecentSummaryInBackground()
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

    private func rebuildMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        openLastMenuItem = nil
        statusPresentation?.appendRecordingControls(to: menu)

        let recentSummary = resolvedInMemoryRecentSummary()
        let phase = model?.phase ?? .setup
        let policy = RecorderStatusMenuPolicy(
            phase: phase,
            hasActiveEditor: WindowCoordinator.activeEditorModel != nil,
            isManualGuideActive: WindowCoordinator.isManualGuideActive,
            showsPermissionGate: model?.showsRequiredPermissionGate == true,
            hasRecentProject: recentSummary != nil || !(model?.recentProjects.isEmpty ?? true),
            isFirstLaunchGuideAvailable: FirstLaunchGuideAccess.shared.isAvailable
        )

        // 1. 录制主入口与分模式直达
        let newRecording = makeItem(
            title: appLocalized(phase == .recording ? "结束录制" : phase == .preparing ? "取消准备录制" : "新建录制…"),
            symbol: "record.circle",
            action: #selector(startNewRecording(_:)),
            enabled: policy.canStartRecording || phase == .recording || phase == .preparing
        )
        let shortcut = AppPreferences.recordingHotKeyShortcut
        if let equiv = Self.menuKeyEquivalent(for: shortcut) {
            newRecording.keyEquivalent = equiv.key
            newRecording.keyEquivalentModifierMask = equiv.modifiers
        }
        menu.addItem(newRecording)
        menu.addItem(.separator())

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

        // 3. 录制历史与项目直达
        let showHistory = makeItem(
            title: appLocalized("显示录制历史…"),
            symbol: "rectangle.stack",
            action: #selector(toggleProjectHistory(_:)),
            enabled: policy.canOpenProjectHistory
        )
        menu.addItem(showHistory)

        let openLast = makeItem(
            title: appLocalized("打开上次录制"),
            symbol: "clock.arrow.circlepath",
            action: #selector(openLastProject(_:)),
            enabled: policy.canOpenLastProject
        )
        if let recentSummary {
            openLast.toolTip = recentSummary.displayTitle
        }
        openLastMenuItem = openLast
        menu.addItem(openLast)

        let openProject = makeItem(
            title: appLocalized("打开项目…"),
            symbol: "folder",
            action: #selector(openProjectPicker(_:)),
            keyEquivalent: "o",
            modifiers: [.command],
            enabled: policy.canOpenProjectPicker
        )
        menu.addItem(openProject)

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

        let guide = makeItem(
            title: appLocalized("使用引导…"),
            symbol: "sparkles",
            action: #selector(openGuide(_:)),
            enabled: policy.isFirstLaunchGuideAvailable
        )
        menu.addItem(guide)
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

    @objc private func openLastProject(_ sender: NSMenuItem) {
        guard let model else { return }
        if let targetURL = resolvedInMemoryRecentSummary()?.url ?? model.recentProjects.first {
            openRecentProjectURL(targetURL, on: model)
            return
        }
        Task { @MainActor [weak self, weak model] in
            guard let model else { return }
            let fetched = await Task.detached(priority: .userInitiated) {
                ProjectStore.recentProjectURLs(limit: 1).first
            }.value
            guard let targetURL = fetched ?? model.recentProjects.first else { return }
            self?.openRecentProjectURL(targetURL, on: model)
        }
    }

    private func openRecentProjectURL(_ targetURL: URL, on model: AppModel) {
        WindowCoordinator.hideProjectHistory(animated: false)
        WindowCoordinator.prepareExternalProjectPresentation()
        model.requestOpenProject(at: targetURL)
    }

    private func resolvedInMemoryRecentSummary() -> RecentProjectSummary? {
        if let modelSummary = model?.latestRecentProjectSummary {
            cachedRecentSummary = modelSummary
            return modelSummary
        }
        return cachedRecentSummary
    }

    private func refreshRecentSummaryInBackground() {
        summaryRefreshGeneration &+= 1
        let generation = summaryRefreshGeneration
        summaryRefreshTask?.cancel()
        let loader = Task.detached(priority: .utility) {
            ProjectStore.recentProjectSummaries(limit: 1).first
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
            let summary = await withTaskCancellationHandler {
                await loader.value
            } onCancel: {
                loader.cancel()
            }
            guard !Task.isCancelled,
                  summaryRefreshGeneration == generation else { return }
            cachedRecentSummary = summary
            model?.latestRecentProjectSummary = summary
            guard let openLastMenuItem else { return }
            let phase = model?.phase ?? .setup
            let policy = RecorderStatusMenuPolicy(
                phase: phase,
                hasActiveEditor: WindowCoordinator.activeEditorModel != nil,
                isManualGuideActive: WindowCoordinator.isManualGuideActive,
                showsPermissionGate: model?.showsRequiredPermissionGate == true,
                hasRecentProject: summary != nil || !(model?.recentProjects.isEmpty ?? true),
                isFirstLaunchGuideAvailable: FirstLaunchGuideAccess.shared.isAvailable
            )
            openLastMenuItem.isEnabled = policy.canOpenLastProject
            openLastMenuItem.toolTip = summary?.displayTitle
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

    @objc private func openGuide(_ sender: NSMenuItem) {
        WindowCoordinator.hideProjectHistory(animated: false)
        onOpenFirstLaunchGuide()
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
