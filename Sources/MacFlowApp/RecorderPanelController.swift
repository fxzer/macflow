import AppKit
import OSLog
import QuartzCore
import RecorderCore
import SwiftUI

@MainActor
final class MacFlowApplicationDelegate: NSObject,
    NSApplicationDelegate,
    NSMenuItemValidation {
    private var model: AppModel?
    /// Finder may deliver an `open urls` event before
    /// `applicationDidFinishLaunching`. Dropping it leaves the recorder bar
    /// open even though the user explicitly double-clicked a project.
    private var pendingProjectURL: URL?
    private var didFinishLaunching = false
    private let settingsWindowController = AppSettingsWindowController.shared
    private var settingsShortcutMonitor: Any?
    private var recordingMarkerHotKey: RecordingMarkerHotKey?
    private var quickRecordingHotKey: QuickRecordingHotKey?
    private var keyWindowObservation: NSObjectProtocol?
    private var languageBinding: AppLanguageBinding?
    private(set) var isWaitingForRecordingCompletionDecision = false
    var isWaitingForTerminationReply: Bool { isWaitingForRecordingCompletionDecision }

    static func shouldTriggerSystemTerminate(isWaiting: Bool, terminationPending: Bool,
                                             dialogPresenting: Bool, phase: AppPhase) -> Bool {
        !isWaiting && !terminationPending && !dialogPresenting
    }

    static func terminationDialogOwner(keyWindow: NSWindow?, mainWindow: NSWindow?) -> NSWindow? {
        [keyWindow, mainWindow].compactMap { $0 }.first {
            !($0 is RecorderConfigurationPanel) && $0.isVisible
        }
    }

    static func requestApplicationTermination(sender: Any? = nil) {
        guard let delegate = NSApp.delegate as? MacFlowApplicationDelegate else {
            NSApp.terminate(sender)
            return
        }
        delegate.requestApplicationTermination(sender: sender)
    }

    func requestApplicationTermination(sender: Any? = nil) {
        guard Self.shouldTriggerSystemTerminate(isWaiting: isWaitingForTerminationReply,
            terminationPending: model?.isApplicationTerminationPending == true,
            dialogPresenting: AppDialogPresenter.isPresenting, phase: model?.phase ?? .setup) else {
            if !AppDialogPresenter.bringActiveModalFrontIfNeeded() { WindowCoordinator.bringCurrentWindowFront() }
            return
        }
        NSApp.terminate(sender)
    }

    /// Pure launch-order policy kept separate from AppKit callbacks so a cold
    /// open always consumes the pending project exactly once.
    static func projectURLToOpen(
        modelIsReady: Bool,
        pendingURL: URL?,
        incomingURL: URL?
    ) -> (pending: URL?, immediate: URL?) {
        guard modelIsReady else {
            return (incomingURL ?? pendingURL, nil)
        }
        // Readiness consumes the queued request exactly once. A newly delivered
        // URL wins; otherwise the launch-time pending URL is drained.
        return (nil, incomingURL ?? pendingURL)
    }
    private var statusMenuController: RecorderStatusMenuController?
    private let projectMediaMenuIdentifier = NSUserInterfaceItemIdentifier(
        "cn.laogou.macflow.project-media-menu"
    )
    private let projectMediaSeparatorIdentifier = NSUserInterfaceItemIdentifier(
        "cn.laogou.macflow.file-menu.project-media-separator"
    )
    private let exportProjectMediaItemIdentifier = NSUserInterfaceItemIdentifier(
        "cn.laogou.macflow.file-menu.export-project-media"
    )
    private let replaceCameraMediaItemIdentifier = NSUserInterfaceItemIdentifier(
        "cn.laogou.macflow.file-menu.replace-camera-media"
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppPreferences.applyAppearancePreferenceToOpenWindows()
        NSApplication.shared.setActivationPolicy(.regular)
        RecordingFocusHandback.shared.startObserving()
        // APP-001 / UX-024 / APP-004: 应用图标为单一品牌资产（Info.plist
        // CFBundleIconFile -> AppIcon.icns），Dock、切换器与编辑器工具栏
        // 统一使用打包图标，不再在运行时更换。
        let model = AppModel()
        self.model = model
        recordingMarkerHotKey = RecordingMarkerHotKey(model: model)
        quickRecordingHotKey = QuickRecordingHotKey(model: model)
        WindowCoordinator.install(model: model)
        ProjectStore.synchronizeSystemRecentProjects()
        didFinishLaunching = true
        let launchOpen = Self.projectURLToOpen(
            modelIsReady: true,
            pendingURL: pendingProjectURL,
            incomingURL: nil
        )
        pendingProjectURL = launchOpen.pending
        if let url = launchOpen.immediate {
            model.requestOpenProject(at: url)
        }
        statusMenuController = RecorderStatusMenuController(
            model: model,
            onOpenSettings: { [weak self] in self?.settingsWindowController.show() },
            onQuit: { [weak self] sender in self?.quitFromStatusItem(sender) }
        )
        installSettingsShortcutMonitor()
        installKeyWindowMenuRefresh()
        languageBinding = AppLanguageBinding { [weak self] in
            guard let self else { return }
            self.refreshMainMenuBindings()
            self.statusMenuController?.refreshLocalization()
        }
        AppUpdateController.shared.startIfEligible()
        DispatchQueue.main.async { [weak self] in
            self?.refreshMainMenuBindings()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        WindowCoordinator.prepareExternalProjectPresentation()
        let resolution = Self.projectURLToOpen(
            modelIsReady: didFinishLaunching && model != nil,
            pendingURL: pendingProjectURL,
            incomingURL: url
        )
        pendingProjectURL = resolution.pending
        if let immediate = resolution.immediate, let model {
            model.requestOpenProject(at: immediate)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        AppLanguageSettings.shared.refreshFromPreferences()
        model?.resumeRequiredPermissionOnboardingAfterActivation()
        refreshMainMenuBindings()
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        // WindowCoordinator creates the recorder or permission surface. There
        // is no untitled document; the remaining SwiftUI scene is settings.
        false
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        WindowCoordinator.bringCurrentWindowFront(withAttention: true)
        // Reopening has already been handled by the current app phase. Do not
        // let the framework additionally open its default settings scene.
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication
    ) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        guard model.phase != .setup || WindowCoordinator.hasRecordingProjectEditor
        else { return .terminateNow }
        guard Self.shouldTriggerSystemTerminate(isWaiting: isWaitingForTerminationReply,
              terminationPending: model.isApplicationTerminationPending,
              dialogPresenting: AppDialogPresenter.isPresenting, phase: model.phase),
              !model.isResolvingCompletedRecording else {
            if !AppDialogPresenter.bringActiveModalFrontIfNeeded() { WindowCoordinator.bringCurrentWindowFront() }
            return .terminateCancel
        }
        isWaitingForRecordingCompletionDecision = true
        let owner = Self.terminationDialogOwner(keyWindow: sender.keyWindow, mainWindow: sender.mainWindow)
        Task { @MainActor [weak self] in
            var shouldTerminate = await model.prepareForApplicationTermination(relativeTo: owner)
            if shouldTerminate {
                shouldTerminate = await WindowCoordinator.flushRecordingProjectEditorForTermination()
            }
            if shouldTerminate, model.phase == .recordingComplete {
                let decisionOwner = owner?.isVisible == true ? owner : sender.keyWindow
                shouldTerminate = await model.confirmCompletedRecordingForTermination(relativeTo: decisionOwner)
            }
            if !shouldTerminate {
                model.isApplicationTerminationPending = false
                if model.phase == .setup { model.resumeLiveInputIndicatorsForSetup() }
            }
            self?.isWaitingForRecordingCompletionDecision = false
            sender.reply(toApplicationShouldTerminate: shouldTerminate)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        recordingMarkerHotKey?.invalidate()
        recordingMarkerHotKey = nil
        quickRecordingHotKey?.invalidate()
        quickRecordingHotKey = nil
        model?.cancelQuickRecordingCountdown()
        if let settingsShortcutMonitor {
            NSEvent.removeMonitor(settingsShortcutMonitor)
            self.settingsShortcutMonitor = nil
        }
        if let keyWindowObservation {
            NotificationCenter.default.removeObserver(keyWindowObservation)
            self.keyWindowObservation = nil
        }
        // Tear down UI first so editor display links/players receive
        // onDisappear, then synchronously release idle capture device graphs.
        WindowCoordinator.shutdown()
        RecordingFocusHandback.shared.stopObserving()
        model?.shutdownForApplicationTermination()
        model = nil
        statusMenuController?.invalidate()
        statusMenuController = nil
    }

    /// Dock 右键菜单只保留高频入口：新建/结束录制、打开录制历史、最近 3 个工程
    /// （超过 3 个收进「更多项目」子菜单，去掉 `.macflowproject` 后缀）、打开成品文件夹与偏好设置；
    /// 左键点击 Dock 图标本身会唤起窗口，不再放冗余的「显示 MacFlow」。
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu(title: AppIdentity.displayName)
        menu.autoenablesItems = false
        let phase = model?.phase ?? .setup
        let canBrowseProjects = phase == .setup || phase == .editor

        let recordingTitle = appLocalized(
            phase == .recording
                ? "结束录制"
                : phase == .preparing
                    ? "取消准备录制"
                    : "新建录制…"
        )
        let recordingItem = dockActionItem(
            title: recordingTitle,
            symbol: phase == .recording ? "stop.circle" : "record.circle",
            action: #selector(startOrStopRecordingFromDock(_:))
        )
        recordingItem.isEnabled = phase == .setup || phase == .editor || phase == .recording || phase == .preparing
        menu.addItem(recordingItem)

        let historyItem = dockActionItem(
            title: appLocalized("打开录制历史…"),
            symbol: "rectangle.stack",
            action: #selector(openProjectHistoryFromDock(_:))
        )
        historyItem.isEnabled = canBrowseProjects
        menu.addItem(historyItem)

        let entries = RecorderRecentMenuBuilder.resolvedEntries(model: model)
        if !entries.isEmpty {
            menu.addItem(.separator())
            RecorderRecentMenuBuilder.appendRecentSection(
                to: menu,
                entries: entries,
                target: self,
                openProjectAction: #selector(openRecentProjectFromDock(_:)),
                enabled: canBrowseProjects
            )
        }

        menu.addItem(.separator())
        menu.addItem(dockActionItem(
            title: appLocalized("打开成品文件夹"),
            symbol: "folder",
            action: #selector(openExportFolderFromDock(_:))
        ))
        menu.addItem(dockActionItem(
            title: appLocalized("偏好设置…"),
            symbol: "gearshape",
            action: #selector(openSettingsFromStatusItem(_:))
        ))
        return menu
    }

    private func dockActionItem(
        title: String,
        symbol: String,
        action: Selector
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(
            systemSymbolName: symbol,
            accessibilityDescription: title
        )
        return item
    }

    @objc private func startOrStopRecordingFromDock(_ sender: NSMenuItem) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        WindowCoordinator.startNewRecordingFromMenu(source: nil)
    }

    @objc private func openProjectHistoryFromDock(_ sender: NSMenuItem) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        WindowCoordinator.toggleProjectHistory()
    }

    @objc private func openRecentProjectFromDock(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        RecorderRecentMenuBuilder.openRecentProject(at: url, on: model)
    }

    @objc private func openExportFolderFromDock(_ sender: NSMenuItem) {
        RecorderRecentMenuBuilder.openExportDirectoryInFinder()
    }

    @objc private func showCurrentWindowFromStatusItem(_ sender: NSMenuItem) {
        WindowCoordinator.bringCurrentWindowFront()
    }

    @objc private func openSettingsFromStatusItem(_ sender: NSMenuItem) {
        settingsWindowController.show()
    }

    @objc private func openFirstLaunchGuide(_ sender: NSMenuItem) {
        WindowCoordinator.showFirstLaunchGuide()
    }

    private func installSettingsShortcutMonitor() {
        guard settingsShortcutMonitor == nil else { return }
        settingsShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            guard NSApp.modalWindow == nil else { return event }
            let modifiers = event.modifierFlags.intersection([
                .command, .shift, .option, .control,
            ])
            guard modifiers == [.command],
                  event.charactersIgnoringModifiers == "," else { return event }
            self?.settingsWindowController.show()
            return nil
        }
    }

    @objc private func openAboutFromApplicationMenu(_ sender: NSMenuItem) {
        settingsWindowController.show(section: .about)
    }

    /// SwiftUI contributes the standard application submenu, but this app's
    /// key windows are AppKit-owned. Retarget the two app-level actions so they
    /// remain available from the recorder, editor, and menu-bar extra alike.
    private func installApplicationMenuActions() {
        guard let applicationMenu = NSApplication.shared.mainMenu?.items.first?.submenu
        else { return }

        if let about = applicationMenu.items.first(where: {
            $0.action == #selector(NSApplication.orderFrontStandardAboutPanel(_:))
                || $0.action == #selector(openAboutFromApplicationMenu(_:))
                || $0.title.hasPrefix("关于")
        }) {
            about.target = self
            about.title = String(format: appLocalized("关于%@"), AppIdentity.displayName)
            about.action = #selector(openAboutFromApplicationMenu(_:))
            about.isEnabled = true
        }

        if let settings = applicationMenu.items.first(where: {
            $0.keyEquivalent == "," || $0.title.hasPrefix("设置") || $0.title.hasPrefix("偏好设置")
        }) {
            settings.target = self
            settings.title = appLocalized("偏好设置…")
            settings.action = #selector(openSettingsFromStatusItem(_:))
            settings.keyEquivalent = ","
            settings.keyEquivalentModifierMask = [.command]
            settings.isEnabled = true
        }

        if let quit = applicationMenu.items.first(where: {
            $0.action == #selector(NSApplication.terminate(_:))
                || $0.action == #selector(quitFromStatusItem(_:))
                || $0.title.hasPrefix("退出")
        }) {
            quit.target = self
            quit.title = String(format: appLocalized("退出 %@"), AppIdentity.displayName)
            quit.action = #selector(quitFromStatusItem(_:))
            quit.keyEquivalent = "q"
            quit.keyEquivalentModifierMask = [.command]
            quit.isEnabled = true
        }
        applicationMenu.items.first(where: {
            $0.action == #selector(openFirstLaunchGuide(_:))
        })?.title = appLocalized("使用引导…")
    }

    /// SwiftUI can replace scene-contributed menu items when a sheet becomes
    /// key or hands focus back to its parent window. Reapply the small AppKit
    /// menu contract after that transition settles so File does not disappear
    /// and the unavailable generated Help menu cannot return.
    private func installKeyWindowMenuRefresh() {
        guard keyWindowObservation == nil else { return }
        keyWindowObservation = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async {
                self?.refreshMainMenuBindings()
            }
        }
    }

    func refreshMainMenuBindings() {
        installApplicationMenuActions()
        EditorMenuBridge.shared.installMainMenuItems()
        installProjectMediaMenu()
        setMainMenuEditorMode(WindowCoordinator.activeEditorModel != nil)
    }

    func setMainMenuEditorMode(_ isEditor: Bool) {
        EditorMenuBridge.shared.setEditorMenuItemsVisible(isEditor)
    }

    @objc private func quitFromStatusItem(_ sender: NSMenuItem) {
        if isWaitingForTerminationReply || model?.isApplicationTerminationPending == true {
            requestApplicationTermination(sender: sender)
            return
        }
        if EditorMenuBridge.shared.isEditorActive {
            EditorMenuBridge.shared.quitRequest.send()
        } else {
            requestApplicationTermination(sender: sender)
        }
    }

    private func installProjectMediaMenu() {
        guard let mainMenu = NSApplication.shared.mainMenu else { return }

        // Remove the former two-item top-level menu if this method is invoked
        // again in a process that installed the legacy layout.
        if let legacyRoot = mainMenu.items.first(where: {
            $0.identifier == projectMediaMenuIdentifier
        }) {
            mainMenu.removeItem(legacyRoot)
        }

        let fileMenuIdentifier = NSUserInterfaceItemIdentifier(
            "cn.laogou.macflow.file-menu"
        )
        guard let fileMenu = mainMenu.items.first(where: {
            $0.identifier == fileMenuIdentifier
        })?.submenu else { return }
        fileMenu.items.first(where: {
            $0.action == #selector(exportProjectSourceMedia(_:))
        })?.title = appLocalized("导出项目源文件…")
        fileMenu.items.first(where: {
            $0.action == #selector(importCameraReplacement(_:))
        })?.title = appLocalized("替换当前项目摄像头…")
        guard !fileMenu.items.contains(where: {
            $0.action == #selector(exportProjectSourceMedia(_:))
                || $0.action == #selector(importCameraReplacement(_:))
        }) else { return }

        if !fileMenu.items.isEmpty {
            let separator = NSMenuItem.separator()
            separator.identifier = projectMediaSeparatorIdentifier
            fileMenu.addItem(separator)
        }

        let exportSources = NSMenuItem(
            title: appLocalized("导出项目源文件…"),
            action: #selector(exportProjectSourceMedia(_:)),
            keyEquivalent: ""
        )
        exportSources.target = self
        exportSources.identifier = exportProjectMediaItemIdentifier
        fileMenu.addItem(exportSources)

        let importAligned = NSMenuItem(
            title: appLocalized("替换当前项目摄像头…"),
            action: #selector(importCameraReplacement(_:)),
            keyEquivalent: ""
        )
        importAligned.target = self
        importAligned.identifier = replaceCameraMediaItemIdentifier
        fileMenu.addItem(importAligned)
    }

    @objc private func exportProjectSourceMedia(_ sender: NSMenuItem) {
        guard !EditorMenuBridge.shared.isCropModeActive else { return }
        WindowCoordinator.activeEditorModel?.exportCurrentProjectSourceMedia()
    }

    @objc private func importCameraReplacement(_ sender: NSMenuItem) {
        guard !EditorMenuBridge.shared.isCropModeActive else { return }
        WindowCoordinator.activeEditorModel?.importCameraReplacement()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(openFirstLaunchGuide(_:)) {
            return FirstLaunchGuideAccess.shared.isAvailable
        }
        guard menuItem.action == #selector(exportProjectSourceMedia(_:))
                || menuItem.action == #selector(importCameraReplacement(_:))
        else { return true }
        guard !EditorMenuBridge.shared.isCropModeActive,
              let model = WindowCoordinator.activeEditorModel,
              !model.isMediaExchangeRunning else { return false }
        if menuItem.action == #selector(importCameraReplacement(_:)) {
            return model.project.media?.camera != nil
                && !model.exporter.isExporting
        }
        return model.recordingURL != nil
    }
}

/// Pure geometry/style policy for the native recorder panel. Keeping the
/// canonical sizes outside AppKit keeps phase transitions deterministic and
/// prevents title-bar chrome from appearing between phases.
enum RecorderPanelPolicy {
    static let styleMask: NSWindow.StyleMask = [.borderless]
    /// Bootstrap sizes only. The localized content reports its intrinsic size;
    /// shadow drawing is owned by AppKit and needs no transparent canvas.
    static let setupSize = NSSize(width: 561, height: 62)
    static let progressSize = NSSize(width: 240, height: 48)
    static let savedFrameKey = "recorder.panel.last-frame"

    static func keepsRecordingBar(
        phase: AppPhase,
        transitionStage: RecorderTransitionStage,
        hasActiveRecordingRun: Bool,
        showsFinishingProgressCapsule: Bool
    ) -> Bool {
        switch phase {
        case .preparing, .recording:
            return true
        case .finishing:
            guard hasActiveRecordingRun else { return false }
            if transitionStage == .discardingRecording { return true }
            return !showsFinishingProgressCapsule
        case .setup, .editor, .recordingComplete:
            return false
        }
    }

    static func contentSize(
        for phase: AppPhase,
        recordsMicrophone: Bool,
        isCountdownPending: Bool = false,
        transitionStage: RecorderTransitionStage = .idle,
        hasActiveRecordingRun: Bool = false,
        showsFinishingProgressCapsule: Bool = true
    ) -> NSSize? {
        switch phase {
        case .setup:
            return isCountdownPending ? progressSize : setupSize
        case .finishing:
            if keepsRecordingBar(
                phase: phase,
                transitionStage: transitionStage,
                hasActiveRecordingRun: hasActiveRecordingRun,
                showsFinishingProgressCapsule: showsFinishingProgressCapsule
            ) {
                return NSSize(width: recordingWindowWidth(recordsMicrophone: recordsMicrophone), height: 48)
            }
            if transitionStage == .discardingRecording {
                return nil
            }
            return progressSize
        case .preparing, .recording:
            return NSSize(width: recordingWindowWidth(recordsMicrophone: recordsMicrophone), height: 48)
        case .editor, .recordingComplete:
            return nil
        }
    }

    static func measuredContentSize(_ size: NSSize) -> NSSize? {
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        return NSSize(width: ceil(size.width), height: ceil(size.height))
    }

    static func measuredWindowLayout(_ layout: RecorderIslandLayout) -> RecorderIslandLayout? {
        guard let canvas = measuredContentSize(layout.canvasSize),
              let placement = measuredContentSize(layout.placementSize),
              canvas.width >= placement.width, canvas.height >= placement.height else { return nil }
        return RecorderIslandLayout(canvasSize: canvas, placementSize: placement)
    }

    static func frame(
        centeredOn currentFrame: NSRect,
        layout: RecorderIslandLayout,
        visibleFrame: NSRect?
    ) -> NSRect {
        // Constrain the visible capsule, not its temporary drawing margin.
        let placement = frame(centeredOn: currentFrame,
            contentSize: layout.placementSize, visibleFrame: visibleFrame)
        return frame(centeredOn: placement,
            contentSize: layout.canvasSize, visibleFrame: nil)
    }

    /// Resize around the current visual center and clamp the result into the
    /// selected screen. This avoids the old left-edge anchored collapse and
    /// preserves the destination screen after a cross-display drag.
    static func frame(
        centeredOn currentFrame: NSRect,
        contentSize: NSSize,
        visibleFrame: NSRect?
    ) -> NSRect {
        var frame = NSRect(
            x: currentFrame.midX - contentSize.width / 2,
            y: currentFrame.midY - contentSize.height / 2,
            width: contentSize.width,
            height: contentSize.height
        )
        frame.origin.x = frame.origin.x.rounded()
        frame.origin.y = frame.origin.y.rounded()
        guard let visibleFrame else { return frame }

        frame.origin.x = min(
            max(frame.origin.x, visibleFrame.minX),
            max(visibleFrame.maxX - frame.width, visibleFrame.minX)
        )
        frame.origin.y = min(
            max(frame.origin.y, visibleFrame.minY),
            max(visibleFrame.maxY - frame.height, visibleFrame.minY)
        )
        return frame
    }

    static func initialFrame(
        contentSize: NSSize,
        visibleFrame: NSRect
    ) -> NSRect {
        frame(centeredOn: visibleFrame, contentSize: contentSize,
              visibleFrame: visibleFrame)
    }

    /// 区域/窗口/显示器都有全屏选择覆盖层和确认工具，期间隐藏主控制条，避免与选区底部「取消/录制」重叠；
    /// 仅 iOS 设备选择通过主控制条自身浮层展示，保持可见。
    static func hidesSetupBarForSelection(
        phase: AppPhase,
        selectionIsActive: Bool,
        source: CaptureSource?
    ) -> Bool {
        phase == .setup && selectionIsActive && source != .device
    }

    static func shouldNudgeOnAttentionReveal(
        wasVisible: Bool,
        reducesMotion: Bool
    ) -> Bool {
        wasVisible && !reducesMotion
    }
}

@MainActor
final class RecorderPanelController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let panel: RecorderPanel
    private let hostingView: RecorderHostingView<RecorderMainWindowRoot>
    private var hasPositionedPanel = false
    private var currentPhase: AppPhase
    private var currentKeepsRecordingBar: Bool
    private var measuredWindowLayout: RecorderIslandLayout?
    private var contentPresentationRevision: UInt64 = 0
    private var selectionIsActive = false
    private var selectionSource: CaptureSource?
    private var isApplyingProgrammaticFrame = false
    private var userManuallyMovedDuringRecording = false
    private var setupFrameBeforeAreaRecording: NSRect?
    private let presentationState: RecorderPanelPresentationState
    private let transition = RecorderPanelTransition()
    private let discardNoticeController = RecorderNoticeWindowController()
    private let logger = Logger(
        subsystem: "cn.laogou.macflow",
        category: "recorder-panel"
    )

    init(model: AppModel) {
        self.model = model
        currentPhase = model.phase
        currentKeepsRecordingBar = RecorderPanelPolicy.keepsRecordingBar(
            phase: model.phase,
            transitionStage: model.recorderTransitionStage,
            hasActiveRecordingRun: model.recordingRuns.active != nil,
            showsFinishingProgressCapsule: model.showsFinishingProgressCapsule
        )
        let initialSize = RecorderPanelPolicy.contentSize(
            for: model.phase,
            recordsMicrophone: model.configuration.recordsMicrophone,
            transitionStage: model.recorderTransitionStage,
            hasActiveRecordingRun: model.recordingRuns.active != nil,
            showsFinishingProgressCapsule: model.showsFinishingProgressCapsule
        )
            ?? RecorderPanelPolicy.setupSize
        let initialState = RecorderPanelPresentationState(
            phase: model.phase,
            showsFinishingProgressCapsule: model.showsFinishingProgressCapsule,
            bootstrapSize: initialSize,
            presentationRevision: 1,
            appearanceEpoch: 1
        )
        presentationState = initialState
        contentPresentationRevision = initialState.presentationRevision
        hostingView = RecorderHostingView(
            rootView: RecorderMainWindowRoot(
                model: model,
                presentation: initialState
            )
        )
        panel = RecorderPanel(
            contentRect: NSRect(origin: .zero, size: RecorderIslandLayout.compact(initialSize).canvasSize),
            styleMask: [RecorderPanelPolicy.styleMask, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()
        initialState.onWindowLayoutChange = { [weak self] layout in
            self?.resizeContent(to: layout)
        }
        initialState.acceptsMeasurement = { [weak self] revision in
            guard let self else { return false }
            return self.hasPositionedPanel && revision == self.contentPresentationRevision
        }
        configurePanel(initialSize: RecorderIslandLayout.compact(initialSize).canvasSize)
    }

    var window: NSPanel { panel }

    private var hidesSetupForSelection: Bool {
        RecorderPanelPolicy.hidesSetupBarForSelection(
            phase: currentPhase,
            selectionIsActive: selectionIsActive,
            source: selectionSource
        )
    }

    func presentTransientNotice(_ notice: RecorderTransientNotice) {
        discardNoticeController.show(notice, relativeTo: panel, model: model)
    }

    func dismissTransientNotice(animated: Bool = true) {
        discardNoticeController.dismiss(animated: animated)
    }

    private func applyFrame(_ frame: NSRect, display: Bool, animate: Bool = false) {
        isApplyingProgrammaticFrame = true
        panel.setFrame(frame, display: display, animate: animate)
        isApplyingProgrammaticFrame = false
    }

    private func activeAreaAnchorFrame(
        for phase: AppPhase,
        layout: RecorderIslandLayout
    ) -> NSRect? {
        let isRecordingFlow = (phase == .setup && model.isQuickRecordingPending)
            || phase == .preparing || phase == .recording || phase == .finishing
        guard isRecordingFlow else { return nil }
        let target = model.recordingRuns.active?.plan.target ?? model.captureSetup.target
        let displayID: UInt32?
        let selection: NormalizedRect?
        if case let .area(id, _, rect) = target {
            displayID = id
            selection = rect
        } else if model.project.capture.source == .area, let rect = model.project.capture.area {
            displayID = model.project.capture.displayID
            selection = rect
        } else {
            return nil
        }
        guard let selection,
              let screen = AppKitCaptureDisplayResolver.resolveScreen(requestedID: displayID) else {
            return nil
        }
        let areaRect = RecorderPanelPolicy.areaScreenRect(
            selection: selection,
            screenFrame: screen.frame
        )
        return RecorderPanelPolicy.frame(
            aroundArea: areaRect,
            layout: layout,
            visibleFrame: screen.visibleFrame
        )
    }

    private func resizeContent(to requested: RecorderIslandLayout) {
        let phase = currentPhase
        guard hasPositionedPanel,
              RecorderPanelPolicy.contentSize(
                  for: phase,
                  recordsMicrophone: model.configuration.recordsMicrophone,
                  transitionStage: model.recorderTransitionStage,
                  hasActiveRecordingRun: model.recordingRuns.active != nil,
                  showsFinishingProgressCapsule: model.showsFinishingProgressCapsule
              ) != nil,
              let layout = RecorderPanelPolicy.measuredWindowLayout(requested) else { return }
        measuredWindowLayout = layout
        let destination = (userManuallyMovedDuringRecording
            ? nil
            : activeAreaAnchorFrame(for: phase, layout: layout))
            ?? RecorderPanelPolicy.frame(
                centeredOn: panel.frame, layout: layout,
                visibleFrame: panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
            )
        guard panel.frame != destination else { return }
        panel.contentMinSize = layout.canvasSize
        panel.contentMaxSize = layout.canvasSize
        // Preserve the host, focus, press state and current screen. This runs
        // only for real content size changes, never for pointer drag updates.
        applyFrame(destination, display: true, animate: false)
        panel.invalidateShadow()
        panel.refreshPointerInteraction()
    }

    func present(phase: AppPhase) {
        let previousPhase = currentPhase
        let previousKeepsRecordingBar = currentKeepsRecordingBar
        let keepsRecordingBarNow = RecorderPanelPolicy.keepsRecordingBar(
            phase: phase,
            transitionStage: model.recorderTransitionStage,
            hasActiveRecordingRun: model.recordingRuns.active != nil,
            showsFinishingProgressCapsule: model.showsFinishingProgressCapsule
        )
        let positionedFrame = hasPositionedPanel ? panel.frame : nil
        let phaseChanged = currentPhase != phase || previousKeepsRecordingBar != keepsRecordingBarNow
        let wasVisiblyPresented = hasPositionedPanel && transition.isVisiblyPresented(panel)
        let sharesIsland = previousKeepsRecordingBar && keepsRecordingBarNow

        if phase != .setup {
            discardNoticeController.dismiss(animated: false)
        }
        if phaseChanged {
            RecorderPopoverPresenter.shared.dismiss()
            // SwiftUI may rebuild its scene-contributed menu when the editor
            // window closes. Reinstall our AppKit-owned File/Edit commands after
            // the phase transition settles, otherwise returning to the recorder
            // can lose the entire File menu and ⌘O stops working.
            DispatchQueue.main.async {
                (NSApplication.shared.delegate as? MacFlowApplicationDelegate)?
                    .refreshMainMenuBindings()
            }
        }

        currentPhase = phase
        currentKeepsRecordingBar = keepsRecordingBarNow
        panel.presentedPhase = phase

        guard let fallbackSize = RecorderPanelPolicy.contentSize(
            for: phase,
            recordsMicrophone: model.configuration.recordsMicrophone,
            isCountdownPending: model.isQuickRecordingPending,
            transitionStage: model.recorderTransitionStage,
            hasActiveRecordingRun: model.recordingRuns.active != nil,
            showsFinishingProgressCapsule: model.showsFinishingProgressCapsule
        ) else {
            measuredWindowLayout = nil
            presentationState.showsFinishingProgressCapsule = model.showsFinishingProgressCapsule
            presentationState.phase = phase
            transition.hide(panel, animated: false)
            return
        }

        guard !hidesSetupForSelection else {
            presentationState.showsFinishingProgressCapsule = model.showsFinishingProgressCapsule
            presentationState.phase = phase
            transition.hide(panel, animated: true)
            return
        }

        // .preparing、.recording 与原地 .finishing（丢弃或 300ms 内的保存转圈）共享同一只 RecordingBar，面板已可见时只更新状态。
        if phaseChanged && sharesIsland && wasVisiblyPresented {
            presentationState.showsFinishingProgressCapsule = model.showsFinishingProgressCapsule
            presentationState.phase = phase
            return
        }

        if !phaseChanged && wasVisiblyPresented && panel.alphaValue >= 1 {
            return
        }

        if !wasVisiblyPresented {
            measuredWindowLayout = nil
            contentPresentationRevision &+= 1
            presentationState.bootstrapSize = fallbackSize
            presentationState.appearanceEpoch &+= 1
            presentationState.presentationRevision = contentPresentationRevision
            presentationState.showsFinishingProgressCapsule = model.showsFinishingProgressCapsule
            presentationState.phase = phase
            // 隐藏后再出现时同步重建根视图，彻底清掉上一次 SetupView 的 @State 尺寸残留，避免首帧闪烁放大再回弹。
            hostingView.rootView = RecorderMainWindowRoot(
                model: model,
                presentation: presentationState
            )
        } else if phaseChanged && !sharesIsland {
            measuredWindowLayout = nil
            contentPresentationRevision &+= 1
            presentationState.presentationRevision = contentPresentationRevision
            presentationState.showsFinishingProgressCapsule = model.showsFinishingProgressCapsule
            presentationState.phase = phase
        } else {
            presentationState.showsFinishingProgressCapsule = model.showsFinishingProgressCapsule
            presentationState.phase = phase
        }

        // Saving a corner result should return the recorder quietly while
        // the user's other application keeps its typing focus.
        let returnsFromCompletion = previousPhase == .recordingComplete && phase == .setup
        let shouldActivateSetup = (phaseChanged || !panel.isVisible) && !returnsFromCompletion
        let layout = measuredWindowLayout ?? .compact(fallbackSize)
        let contentSize = layout.canvasSize

        if phase == .setup && !model.isQuickRecordingPending {
            userManuallyMovedDuringRecording = false
        } else if previousPhase == .setup && (phase == .preparing || phase == .recording) {
            userManuallyMovedDuringRecording = false
        }

        let areaDestination = userManuallyMovedDuringRecording
            ? nil
            : activeAreaAnchorFrame(for: phase, layout: layout)
        if areaDestination != nil, setupFrameBeforeAreaRecording == nil, previousPhase == .setup {
            setupFrameBeforeAreaRecording = positionedFrame ?? panel.frame
        }
        let restoringFromArea = phase == .setup && !model.isQuickRecordingPending && setupFrameBeforeAreaRecording != nil
        let previousWasAreaFlow = (previousPhase == .setup && model.isQuickRecordingPending)
            || previousPhase == .preparing || previousPhase == .recording || previousPhase == .finishing
        let keepsAnimationCanvas = phaseChanged && hasPositionedPanel && wasVisiblyPresented
            && !restoringFromArea
            && (areaDestination == nil || previousWasAreaFlow)

        panel.level = CaptureWindowLevelPolicy.level(for: .recorderPanel(
            phase: phase,
            selectionActive: selectionIsActive
        ))
        // CaptureSurfaceFilter excludes this process's helper windows. Keep
        // the panel readable by other recorders throughout every phase.
        panel.sharingType = .readOnly
        if !keepsAnimationCanvas && (phaseChanged || !wasVisiblyPresented || phase != .recording) {
            panel.contentMinSize = contentSize
            panel.contentMaxSize = contentSize
        }

        if !hasPositionedPanel {
            panel.setContentSize(contentSize)
            let savedFrame = UserDefaults.standard.string(
                forKey: RecorderPanelPolicy.savedFrameKey
            ).map(NSRectFromString)
            let pointer = NSEvent.mouseLocation
            let pointerScreen = NSScreen.screens.first { $0.frame.contains(pointer) }
                ?? NSScreen.main ?? NSScreen.screens.first
            if let destinationScreen = pointerScreen {
                applyFrame(
                    RecorderPanelPolicy.frameForRequestedScreen(
                        savedFrame: savedFrame,
                        layout: layout,
                        visibleFrame: destinationScreen.visibleFrame
                    ),
                    display: false
                )
            } else {
                panel.center()
            }
            hasPositionedPanel = true
        }

        let destination: NSRect
        if let areaDestination {
            destination = areaDestination
        } else if phase == .setup, !model.isQuickRecordingPending, let restoredFrame = setupFrameBeforeAreaRecording {
            setupFrameBeforeAreaRecording = nil
            let restoredScreen = NSScreen.screens.first { !$0.frame.intersection(restoredFrame).isEmpty }
                ?? panel.screen ?? NSScreen.main
            destination = RecorderPanelPolicy.frame(
                centeredOn: restoredFrame,
                layout: layout,
                visibleFrame: restoredScreen?.visibleFrame
            )
        } else {
            destination = RecorderPanelPolicy.frame(
                centeredOn: positionedFrame ?? panel.frame,
                layout: layout,
                visibleFrame: panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
            )
        }

        if phaseChanged || !wasVisiblyPresented || areaDestination != nil || (phase != .recording && panel.frame.size != destination.size) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                context.allowsImplicitAnimation = false
                if !keepsAnimationCanvas {
                    applyFrame(destination, display: false, animate: false)
                }
                if !wasVisiblyPresented {
                    panel.contentView?.layoutSubtreeIfNeeded()
                }
                panel.invalidateShadow()
            }
            CATransaction.commit()
        }

        logger.info(
            "phase=\(String(describing: phase), privacy: .public) frame=\(self.panel.frame.width, privacy: .public)x\(self.panel.frame.height, privacy: .public)"
        )
        if phaseChanged || !panel.isVisible || panel.alphaValue < 1 || !wasVisiblyPresented {
            transition.show(panel, animated: true)
        }
        if phase == .setup, shouldActivateSetup {
            NSApplication.shared.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func setCaptureSelectionActive(
        _ active: Bool,
        source: CaptureSource? = nil,
        restoringSetup: Bool = true
    ) {
        if selectionIsActive != active {
            if active { FirstUseTourController.controller(for: .recorder).suspend() }
            else { FirstUseTourController.controller(for: .recorder).resume() }
        }
        selectionIsActive = active
        selectionSource = active ? source : nil
        panel.level = CaptureWindowLevelPolicy.level(for: .recorderPanel(
            phase: currentPhase,
            selectionActive: active
        ))
        if hidesSetupForSelection {
            discardNoticeController.dismiss(animated: false)
            RecorderPopoverPresenter.shared.dismiss()
            panel.makeFirstResponder(nil)
            transition.hide(panel, animated: true)
        } else if !active, restoringSetup, currentPhase == .setup {
            present(phase: .setup)
        } else if active, currentPhase == .setup {
            discardNoticeController.dismiss(animated: false)
            present(phase: .setup)
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        discardNoticeController.dismiss(animated: false)
        FirstUseTourController.controller(for: .recorder).suspend()
        transition.hide(panel, animated: false)
    }

    func bringToFront(activating: Bool = true) {
        guard currentPhase != .editor, !hidesSetupForSelection else { return }
        if !activating, currentPhase == .setup, model.isQuickRecordingPending {
            let compactSize = RecorderPanelPolicy.contentSize(
                for: .setup,
                recordsMicrophone: model.configuration.recordsMicrophone,
                isCountdownPending: true
            ) ?? RecorderPanelPolicy.progressSize
            let compactLayout = RecorderIslandLayout.compact(compactSize)
            let areaDestination = activeAreaAnchorFrame(for: .setup, layout: compactLayout)
            if !transition.isVisiblyPresented(panel) || areaDestination != nil {
                if areaDestination != nil, setupFrameBeforeAreaRecording == nil {
                    setupFrameBeforeAreaRecording = panel.frame
                }
                userManuallyMovedDuringRecording = false
                // 从隐藏态或区域模式直接进入倒计时：重建紧凑尺寸画布并贴靠目标区域。
                let wasVisible = transition.isVisiblyPresented(panel)
                measuredWindowLayout = nil
                contentPresentationRevision &+= 1
                if !wasVisible {
                    presentationState.bootstrapSize = compactSize
                    presentationState.appearanceEpoch &+= 1
                }
                presentationState.presentationRevision = contentPresentationRevision
                presentationState.phase = .setup
                if !wasVisible {
                    hostingView.rootView = RecorderMainWindowRoot(
                        model: model,
                        presentation: presentationState
                    )
                }
                let destination = areaDestination ?? RecorderPanelPolicy.frame(
                    centeredOn: panel.frame,
                    layout: compactLayout,
                    visibleFrame: panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
                )
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                panel.contentMinSize = compactLayout.canvasSize
                panel.contentMaxSize = compactLayout.canvasSize
                applyFrame(destination, display: false, animate: false)
                panel.contentView?.layoutSubtreeIfNeeded()
                panel.invalidateShadow()
                CATransaction.commit()
                transition.show(panel, animated: !panel.isVisible)
                panel.orderFrontRegardless()
                return
            }
        }
        if activating,
           let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? NSScreen.main ?? NSScreen.screens.first {
            let layout = measuredWindowLayout ?? .compact(
                RecorderPanelPolicy.contentSize(for: currentPhase,
                    recordsMicrophone: model.configuration.recordsMicrophone,
                    isCountdownPending: model.isQuickRecordingPending,
                    transitionStage: model.recorderTransitionStage,
                    hasActiveRecordingRun: model.recordingRuns.active != nil,
                    showsFinishingProgressCapsule: model.showsFinishingProgressCapsule)
                    ?? RecorderPanelPolicy.setupSize
            )
            // 菜单栏、Dock 的显式找回跟随触发屏幕，不再只置前另一块屏幕上的窗口。
            applyFrame(RecorderPanelPolicy.frameForRequestedScreen(
                savedFrame: nil, layout: layout, visibleFrame: screen.visibleFrame
            ), display: true, animate: false)
            panel.refreshPointerInteraction()
        }
        transition.show(panel, animated: !activating && !panel.isVisible)
        guard activating else { panel.orderFrontRegardless(); return }
        NSApplication.shared.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    /// 点「新建录制…」时在当前鼠标所在屏幕居中唤出控制台，并做一次轻量横向弹性晃动提示位置。
    func presentCenteredAttention(activating: Bool = true) {
        guard currentPhase == .setup else {
            bringToFront(activating: activating)
            return
        }
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main ?? NSScreen.screens.first {
            let layout = measuredWindowLayout ?? .compact(
                RecorderPanelPolicy.contentSize(
                    for: .setup,
                    recordsMicrophone: model.configuration.recordsMicrophone,
                    isCountdownPending: model.isQuickRecordingPending
                ) ?? RecorderPanelPolicy.setupSize
            )
            applyFrame(
                RecorderPanelPolicy.frameForRequestedScreen(
                    savedFrame: nil,
                    layout: layout,
                    visibleFrame: screen.visibleFrame
                ),
                display: true,
                animate: false
            )
            panel.refreshPointerInteraction()
        }
        let wasVisible = panel.isVisible && panel.alphaValue > 0.01
        transition.show(panel, animated: !wasVisible)
        if activating {
            NSApplication.shared.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFrontRegardless()
        }
        if RecorderPanelPolicy.shouldNudgeOnAttentionReveal(
            wasVisible: wasVisible,
            reducesMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        ) {
            performAttentionNudgeAnimation()
        }
    }

    private func performAttentionNudgeAnimation() {
        guard let layer = hostingView.layer else { return }
        layer.removeAnimation(forKey: "attentionNudge")
        let nudge = CAKeyframeAnimation(keyPath: "transform.translation.x")
        nudge.values = [0, -10, 9, -6, 3.5, -1.5, 0]
        nudge.keyTimes = [0, 0.16, 0.34, 0.52, 0.70, 0.86, 1.0]
        nudge.duration = 0.42
        nudge.timingFunctions = (0..<6).map { _ in
            CAMediaTimingFunction(controlPoints: 0.25, 0.8, 0.25, 1)
        }
        layer.add(nudge, forKey: "attentionNudge")
    }

    func shutdown() {
        discardNoticeController.dismiss(animated: false)
        RecorderPopoverPresenter.shared.dismiss()
        transition.hide(panel, animated: false)
        panel.setIslandInteractionView(nil)
        panel.contentView = nil
        panel.close()
    }

    private func configurePanel(initialSize: NSSize) {
        panel.identifier = recorderMainWindowIdentifier
        panel.presentedPhase = currentPhase
        hostingView.sizingOptions = []
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView
        panel.appearance = nil
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.refreshSurfaceShadow()
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // Keep the context current after a real move changes ColorSync profile.
        // No display-link, frame correction or drag-session patch participates.
        panel.displaysWhenScreenProfileChanges = true
        // macOS 15+ uses exactly one official SwiftUI WindowDragGesture. Older
        // systems retain AppKit's background movement as the compatibility
        // path; the two owners are never active together.
        if #available(macOS 15.0, *) {
            panel.isMovableByWindowBackground = false
        } else {
            panel.isMovableByWindowBackground = true
        }
        panel.acceptsMouseMovedEvents = true
        panel.tabbingMode = .disallowed
        panel.level = CaptureWindowLevelPolicy.level(for: .recorderPanel(
            phase: currentPhase,
            selectionActive: selectionIsActive
        ))
        // A recorder HUD must keep one stable overlay identity while moving
        // between displays with separate Spaces. This mirrors the camera HUD:
        // the behavior is fixed at construction and never toggled while held.
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle,
        ]
        panel.contentMinSize = initialSize
        panel.contentMaxSize = initialSize
        panel.delegate = self
    }

    func windowDidMove(_ notification: Notification) {
        guard hasPositionedPanel, !isApplyingProgrammaticFrame,
              notification.object as? NSWindow === panel else { return }
        discardNoticeController.dismiss(animated: true)
        panel.refreshPointerInteraction()
        if currentPhase != .setup || model.isQuickRecordingPending {
            userManuallyMovedDuringRecording = true
            return
        }
        let savedFrame = measuredWindowLayout.map {
            RecorderPanelPolicy.frame(centeredOn: panel.frame,
                contentSize: $0.placementSize, visibleFrame: nil)
        } ?? panel.frame
        UserDefaults.standard.set(
            NSStringFromRect(savedFrame),
            forKey: RecorderPanelPolicy.savedFrameKey
        )
    }
}

final class RecorderPanel: NSPanel {
    var presentedPhase: AppPhase = .setup
    private lazy var pointerRegion = RecorderPanelPointerRegion(window: self)

    func refreshSurfaceShadow() {
        // 关闭系统窗口默认阴影，避免 macOS 在浅色毛玻璃透明窗口外强行绘制深灰硬边；
        // 柔和双层悬浮投影由 RecorderSurfaceShape 在预留透明画布内绘制。
        if hasShadow { hasShadow = false }
    }

    func setPointerInteractionEnabled(_ enabled: Bool) {
        pointerRegion.setEnabled(enabled)
    }

    func setIslandInteractionView(_ view: NSView?) {
        pointerRegion.setIslandView(view)
    }

    func refreshPointerInteraction() {
        pointerRegion.refresh()
    }

    var islandScreenFrame: NSRect? {
        pointerRegion.islandScreenFrame
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
