import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum WindowCoordinator {
    static func showFirstLaunchGuide() {
        guard FirstLaunchGuideAccess.shared.isAvailable,
              let permissionWindowController else { return }
        // Settings is floating; otherwise it would cover the normal-level
        // permission window as soon as the full-screen introduction disappears.
        AppSettingsWindowController.shared.hideForFirstLaunchGuide()
        projectHistoryPanelController.hide(animated: false)
        RecorderPopoverPresenter.shared.dismiss()
        RecorderMemoController.shared.hide()
        recorderPanelController?.hide()
        permissionWindowController.presentManually()
    }

    static func resumeWorkspaceAfterPermissionGuide(replay: Bool) {
        guard let model else { return }
        if replay {
            FirstUseTourController.controller(for: .recorder).prepareReplay()
            FirstUseTourController.controller(for: .editor).prepareReplay()
        }
        apply(phase: model.phase, model: model)
        bringCurrentWindowFront()
        let kind: FirstUseTourKind = model.phase == .editor ? .editor : .recorder
        FirstUseTourController.controller(for: kind).resume()
    }

    private struct PresentationSignature: Equatable {
        let phase: AppPhase
        let showsRequiredPermissionGate: Bool
        let hasPresentedEditor: Bool
        let isManualGuideActive: Bool
        let hasPendingExternalProjectFrame: Bool
        let showsFinishingProgressCapsule: Bool
    }

    private static let editorWindowController = EditorWindowController()
    private static let recordingProjectEditor = RecordingProjectEditor()
    private static let completionWindowController = RecordingCompletionWindowController()
    private static let projectHistoryPanelController = ProjectHistoryPanelController()
    private static var recorderPanelController: RecorderPanelController?
    private static var permissionWindowController: RequiredPermissionWindowController?
    private static var presentationObservation: AnyCancellable?
    private static var noticeObservation: AnyCancellable?
    private static var lastAppliedSignature: PresentationSignature?
    private static weak var model: AppModel?
    /// A project opened by Finder or the Dock recent-items menu should appear
    /// on the system main display. AppKit's global frame autosave otherwise
    /// restores the last editor display for every project, which makes a cold
    /// right-click open look permanently pinned to a secondary monitor.
    private static var pendingExternalProjectVisibleFrame: NSRect?

    static func install(model: AppModel) {
        self.model = model
        lastAppliedSignature = nil
        recordingProjectEditor.onPresentationChange = { [weak model] in
            guard let model else { return }
            apply(phase: model.phase, model: model)
        }
        recordingProjectEditor.onFailure = { [weak model] problem in
            model?.reportProblem(problem)
        }
        recorderPanelController = RecorderPanelController(model: model)
        permissionWindowController = RequiredPermissionWindowController(model: model)
        let presentationTriggers: [AnyPublisher<Void, Never>] = [
            model.$phase.map { _ in () }.eraseToAnyPublisher(),
            model.$hasVerifiedScreenRecordingPermission
                .map { _ in () }.eraseToAnyPublisher(),
            model.$hasAccessibilityPermission
                .map { _ in () }.eraseToAnyPublisher(),
            model.$hasCompletedRequiredPermissionOnboarding
                .map { _ in () }.eraseToAnyPublisher(),
            model.captureSetup.$readiness
                .map { _ in () }.eraseToAnyPublisher(),
            model.$showsFinishingProgressCapsule
                .map { _ in () }.eraseToAnyPublisher(),
        ]
        noticeObservation = model.$pendingTransientRecorderNotice
            .receive(on: DispatchQueue.main)
            .sink { [weak model] notice in
                guard let notice,
                      let model,
                      model.phase == .setup || (notice.allowsRecordingPhase && model.phase == .recording),
                      !model.showsRequiredPermissionGate,
                      let pending = model.consumePendingTransientRecorderNotice() else { return }
                recorderPanelController?.presentTransientNotice(pending)
            }
        presentationObservation = Publishers.MergeMany(presentationTriggers)
            // `@Published` emits from willSet. Reading the model directly in
            // that synchronous callback leaves every window one state behind:
            // the permission button waits for the next poll and a cold-opened
            // project remains on the finishing surface. Deliver on the next
            // main-queue turn so all related properties hold their new values.
            .receive(on: DispatchQueue.main)
            .sink { [weak model] in
                guard let model else { return }
                let signature = PresentationSignature(
                    phase: model.phase,
                    showsRequiredPermissionGate: model.showsRequiredPermissionGate,
                    hasPresentedEditor: recordingProjectEditor.presentedModel != nil,
                    isManualGuideActive: permissionWindowController?.isManualGuideActive == true,
                    hasPendingExternalProjectFrame: pendingExternalProjectVisibleFrame != nil,
                    showsFinishingProgressCapsule: model.showsFinishingProgressCapsule
                )
                guard signature != lastAppliedSignature || model.showsRequiredPermissionGate else { return }
                apply(phase: model.phase, model: model)
            }
    }

    private static func apply(phase: AppPhase, model: AppModel) {
        lastAppliedSignature = PresentationSignature(
            phase: phase,
            showsRequiredPermissionGate: model.showsRequiredPermissionGate,
            hasPresentedEditor: recordingProjectEditor.presentedModel != nil,
            isManualGuideActive: permissionWindowController?.isManualGuideActive == true,
            hasPendingExternalProjectFrame: pendingExternalProjectVisibleFrame != nil,
            showsFinishingProgressCapsule: model.showsFinishingProgressCapsule
        )
        if model.showsRequiredPermissionGate || (phase != .setup && phase != .editor) {
            projectHistoryPanelController.hide(animated: false)
        }
        if model.showsRequiredPermissionGate || (phase != .setup && phase != .preparing && phase != .recording) {
            RecorderMemoController.shared.hide()
        }
        let guideAvailable = phase == .setup || phase == .editor
        if FirstLaunchGuideAccess.shared.isAvailable != guideAvailable {
            FirstLaunchGuideAccess.shared.isAvailable = guideAvailable
        }
        guard let recorderPanelController,
              let permissionWindowController else { return }
        permissionWindowController.refreshDragAssistantState()
        // Readiness changes during a manual review must not bring the existing
        // floating recorder/editor back above the unfinished permission page.
        if permissionWindowController.isManualGuideActive,
           phase == .setup || phase == .editor { return }
        if phase != .setup {
            recorderPanelController.setCaptureSelectionActive(false, restoringSetup: false)
        }
        if phase != .recordingComplete {
            completionWindowController.dismiss(animated: true)
        }
        if model.showsRequiredPermissionGate {
            completionWindowController.dismiss(animated: true)
            editorWindowController.closeForPhaseChange()
            recorderPanelController.hide()
            permissionWindowController.present()
            return
        }

        permissionWindowController.hide()
        if let editor = recordingProjectEditor.presentedModel {
            // Recorder notifications must not steal focus from a recording
            // or force a still-valid editor to recreate its playback graph.
            if !editorWindowController.isShowing(model: editor) {
                showEditor(model: editor)
            }
        } else if phase == .editor {
            // Permission/readiness refreshes also arrive after app activation.
            // Updating an already-present editor must not reorder it above an
            // explicitly requested Settings window. Dock/Finder requests keep
            // their separate bringToFront / preferred-display paths.
            if !editorWindowController.isShowing(model: model) || pendingExternalProjectVisibleFrame != nil {
                showEditor(model: model)
            }
        } else {
            editorWindowController.closeForPhaseChange()
        }
        switch phase {
        case .recordingComplete:
            let capturedScreen = NSScreen.screens.first { screen in
                (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                    as? NSNumber)?.uint32Value == model.project.capture.displayID
            }
            let preferredScreen = capturedScreen ?? recorderPanelController.window.screen
            recorderPanelController.present(phase: phase)
            completionWindowController.show(model: model, preferredScreen: preferredScreen)
        case .editor:
            recorderPanelController.present(phase: phase)
        case .setup:
            recorderPanelController.present(phase: phase)
            if let notice = model.consumePendingTransientRecorderNotice() {
                recorderPanelController.presentTransientNotice(notice)
            }
        case .preparing, .recording, .finishing:
            recorderPanelController.present(phase: phase)
        }
    }

    private static func showEditor(model: AppModel) {
        let preferredVisibleFrame = pendingExternalProjectVisibleFrame
        pendingExternalProjectVisibleFrame = nil
        editorWindowController.show(model: model, preferredVisibleFrame: preferredVisibleFrame)
    }

    static var isManualGuideActive: Bool {
        permissionWindowController?.isManualGuideActive == true
    }

    static var activeEditorModel: AppModel? {
        recordingProjectEditor.presentedModel ?? (model?.phase == .editor ? model : nil)
    }

    static func toggleProjectHistory(preferredScreen: NSScreen? = nil) {
        guard let model else { return }
        guard model.phase == .setup || model.phase == .editor else { return }
        guard !model.showsRequiredPermissionGate, !isManualGuideActive else { return }
        projectHistoryPanelController.toggle(
            model: model,
            preferredScreen: preferredScreen,
            recorderWindow: recorderPanelController?.window
        )
    }

    static func hideProjectHistory(animated: Bool = true) {
        projectHistoryPanelController.hide(animated: animated)
    }

    enum NewRecordingMenuAction: Equatable {
        case bringCurrentWindowFront
        case selectSource(CaptureSource)
        case presentCenteredConsole
        case closeEditorFirst
        case stopRecording
        case cancelPreparation
    }

    static func newRecordingMenuAction(
        phase: AppPhase,
        source: CaptureSource?,
        isBlockedByOnboardingOrPermission: Bool
    ) -> NewRecordingMenuAction {
        guard !isBlockedByOnboardingOrPermission else { return .bringCurrentWindowFront }
        switch phase {
        case .setup:
            if let source { return .selectSource(source) }
            return .presentCenteredConsole
        case .editor:
            return .closeEditorFirst
        case .recording:
            return source == nil ? .stopRecording : .bringCurrentWindowFront
        case .preparing:
            return source == nil ? .cancelPreparation : .bringCurrentWindowFront
        case .recordingComplete, .finishing:
            return .bringCurrentWindowFront
        }
    }

    /// 菜单栏「新建录制…」或直达采集源（显示器/窗口/区域/iOS 设备）的统一跨阶段调度入口。
    /// 不指定具体采集源时（如点「新建录制…」），只居中唤出控制台并轻晃提示，不盲录上次目标；
    /// 一键重录上次目标由全局快捷键单独负责。
    static func startNewRecordingFromMenu(source: CaptureSource?) {
        guard let model else { return }
        projectHistoryPanelController.hide(animated: false)
        RecorderPopoverPresenter.shared.dismiss()

        let action = newRecordingMenuAction(
            phase: model.phase,
            source: source,
            isBlockedByOnboardingOrPermission: isManualGuideActive || model.showsRequiredPermissionGate
        )
        switch action {
        case .bringCurrentWindowFront:
            bringCurrentWindowFront()
        case let .selectSource(chosen):
            model.cancelQuickRecordingCountdown()
            model.selectCaptureSource(chosen)
        case .presentCenteredConsole:
            model.cancelQuickRecordingCountdown()
            model.captureSetup.cancelCurrentSelection()
            endCaptureSourceSelection()
            recorderPanelController?.presentCenteredAttention(activating: true)
        case .closeEditorFirst:
            if model.exporter.isExporting || model.isMediaExchangeRunning {
                bringCurrentWindowFront()
                model.reportProblem(.info("请先完成当前项目的打开、保存或导出操作。"))
                return
            }
            model.requestCloseProject {
                WindowCoordinator.startNewRecordingFromMenu(source: source)
            }
        case .stopRecording:
            model.stopRecording()
        case .cancelPreparation:
            model.cancelRecordingPreparation()
        }
    }

    static var hasRecordingProjectEditor: Bool { recordingProjectEditor.model != nil }

    /// All URL entrances share this routing, including Dock, Finder and the
    /// editor's own picker. A live take is never replaced by an editing file.
    static func routeProjectOpen(at url: URL, from requester: AppModel) -> Bool {
        guard let recorder = model else { return false }
        let packageURL = url.lastPathComponent == "project.json" ? url.deletingLastPathComponent() : url
        let recorderOwnsPendingTake = recorder.phase == .preparing || recorder.phase == .recording
            || recorder.phase == .recordingComplete
            || (recorder.phase == .finishing && recorder.recordingRuns.active != nil)
        // This guard also covers the independent editor's own picker. A
        // shared URL must never activate a second persistence epoch for a take
        // whose writer or completion decision is still owned by the recorder.
        if recorderOwnsPendingTake, let currentURL = recorder.currentSession?.packageURL,
           currentURL.standardizedFileURL.resolvingSymlinksInPath()
            == packageURL.standardizedFileURL.resolvingSymlinksInPath() {
            requester.reportProblem(.info("这次录制尚未进入编辑器，请先完成录制后的处理。"))
            return true
        }
        guard requester === recorder else { return false }
        let separateEditorIsRequired = hasRecordingProjectEditor
            || recorderOwnsPendingTake
        guard separateEditorIsRequired else { return false }
        recordingProjectEditor.openProject(at: packageURL)
        return true
    }

    static func closeRecordingProjectEditorForReplacement() async -> Bool {
        await recordingProjectEditor.closeForReplacement()
    }

    static func flushRecordingProjectEditorForTermination() async -> Bool {
        await recordingProjectEditor.flushForTermination()
    }

    static func beginCaptureSourceSelection(source: CaptureSource) {
        projectHistoryPanelController.hide(animated: false)
        RecorderMemoController.shared.suspendForSelection()
        recorderPanelController?.setCaptureSelectionActive(true, source: source)
    }

    static func endCaptureSourceSelection(restoringRecorder: Bool = true) {
        // Selection cleanup also runs during permission onboarding. Never
        // restore the recorder or memo before the permission page hands off.
        let shouldRestoreRecorder = restoringRecorder
            && model?.phase == .setup
            && model?.showsRequiredPermissionGate == false
            && permissionWindowController?.isManualGuideActive != true
        recorderPanelController?.setCaptureSelectionActive(
            false,
            restoringSetup: shouldRestoreRecorder
        )
        guard shouldRestoreRecorder else { return }
        if let owner = recorderPanelController?.window {
            RecorderMemoController.shared.resumeAfterSelection(relativeTo: owner)
        }
    }

    static func restoreCaptureSourceSelectionFocus() {
        guard let model, model.phase == .setup,
              !model.showsRequiredPermissionGate,
              permissionWindowController?.isManualGuideActive != true else { return }
        endCaptureSourceSelection()
        NSApplication.shared.activate(ignoringOtherApps: true)
        guard let window = recorderPanelController?.window, window.isVisible else { return }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
    }

    static func toggleRecorderMemo() {
        guard let model, model.phase == .setup || model.phase == .recording,
              let owner = recorderPanelController?.window else { return }
        RecorderMemoController.shared.toggle(relativeTo: owner)
    }

    static func hideRecorderPanel() {
        guard let model, model.phase == .setup else { return }
        projectHistoryPanelController.hide(animated: false)
        model.cancelQuickRecordingCountdown()
        model.captureSetup.cancelCurrentSelection()
        RecorderPopoverPresenter.shared.dismiss()
        recorderPanelController?.hide()
    }

    static func recorderDisplayID() -> UInt32? {
        guard let window = recorderPanelController?.window else { return nil }
        let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(center) })
            ?? window.screen
        return (screen?.deviceDescription[
            NSDeviceDescriptionKey("NSScreenNumber")
        ] as? NSNumber)?.uint32Value
    }

    static func bringCurrentWindowFront(
        activatingRecorder: Bool = true,
        withAttention: Bool = false
    ) {
        // 倒计时只显示录制条；独立编辑器打开时也不切走目标窗口。
        if !activatingRecorder {
            recorderPanelController?.bringToFront(activating: false)
            return
        }
        if permissionWindowController?.isManualGuideActive == true {
            permissionWindowController?.bringToFront()
        } else if model?.phase == .recordingComplete {
            completionWindowController.bringToFront()
        } else if activeEditorModel != nil {
            editorWindowController.bringToFront()
        } else if model?.showsRequiredPermissionGate == true {
            permissionWindowController?.bringToFront()
        } else {
            let isSetupPhase = model?.phase == .setup
            if isSetupPhase {
                model?.captureSetup.cancelCurrentSelection()
                // 带注意力动效的唤回（如点击 Dock）必须保留唤回前的真实可见态，
                // 避免在隐藏态下提前 restore 导致误触晃动动画。
                endCaptureSourceSelection(restoringRecorder: !withAttention)
            }
            if withAttention, isSetupPhase {
                recorderPanelController?.presentCenteredAttention(activating: activatingRecorder)
                if let owner = recorderPanelController?.window {
                    RecorderMemoController.shared.resumeAfterSelection(relativeTo: owner)
                }
            } else {
                recorderPanelController?.bringToFront(activating: activatingRecorder)
            }
        }
    }

    static func currentWindowActionTitle() -> String {
        if permissionWindowController?.isManualGuideActive == true {
            return appLocalized("打开授权")
        }
        if model?.phase == .recordingComplete {
            return appLocalized("查看结果")
        }
        if activeEditorModel != nil {
            return appLocalized("显示编辑器")
        }
        if model?.showsRequiredPermissionGate == true {
            return appLocalized("打开授权")
        }
        return appLocalized("显示控制条")
    }

    static func prepareExternalProjectPresentation() {
        guard let visibleFrame = systemMainScreen()?.visibleFrame else { return }
        if editorWindowController.moveVisibleWindow(to: visibleFrame) {
            pendingExternalProjectVisibleFrame = nil
        } else {
            pendingExternalProjectVisibleFrame = visibleFrame
        }
    }

    private static func systemMainScreen() -> NSScreen? {
        let displayID = UInt32(CGMainDisplayID())
        return NSScreen.screens.first { screen in
            (screen.deviceDescription[
                NSDeviceDescriptionKey("NSScreenNumber")
            ] as? NSNumber)?.uint32Value == displayID
        } ?? NSScreen.screens.first
    }

    static func showPermissionDragAssistant(
        for permission: RequiredRecordingPermissionKind
    ) {
        permissionWindowController?.showDragAssistant(for: permission)
    }

    static func dismissPermissionDragAssistant() {
        permissionWindowController?.refreshDragAssistantState()
    }

    /// Menu-bar "打开项目…" entry. A recorder/editor has one authoritative
    /// current project; replacing it first crosses AppModel's save barrier.
    static func openProjectFromMenu() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        model?.openProjectPicker()
    }

    static func setDefaultSystemAudioRecordingEnabled(_ enabled: Bool) {
        if let model {
            model.setDefaultSystemAudioRecordingEnabled(enabled)
        } else {
            UserDefaults.standard.set(
                enabled,
                forKey: CaptureDevicePreferenceKey.systemAudioEnabled
            )
        }
    }

    static func setDefaultMicrophoneRecordingEnabled(_ enabled: Bool) {
        if let model {
            model.setDefaultMicrophoneRecordingEnabled(enabled)
        } else {
            UserDefaults.standard.set(
                enabled,
                forKey: CaptureDevicePreferenceKey.microphoneEnabled
            )
        }
    }

    static func shutdown() {
        RecorderMemoController.shared.shutdown()
        projectHistoryPanelController.shutdown()
        presentationObservation = nil
        lastAppliedSignature = nil
        completionWindowController.close()
        editorWindowController.closeForPhaseChange()
        recordingProjectEditor.shutdown()
        permissionWindowController?.shutdown()
        permissionWindowController = nil
        recorderPanelController?.shutdown()
        recorderPanelController = nil
        model = nil
    }
}
