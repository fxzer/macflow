import AppKit
import Carbon
import RecorderCore

extension RecordingPlanError {
    var requiresTargetReselection: Bool {
        switch self {
        case .targetDoesNotMatchConfiguration,
             .invalidDisplay, .invalidWindow, .invalidArea, .invalidDevice,
             .displayUnavailable, .windowUnavailable, .deviceUnavailable:
            true
        case .missingCamera, .missingMicrophone:
            false
        }
    }
}

extension AppModel {
    func handleQuickRecordingHotKey() {
        guard purpose == .recording else { return }
        if phase == .recording { stopRecording(); return }
        switch phase {
        case .setup: requestRecording(for: RecordingTargetPreferences.lastRecordedSource())
        case .editor: WindowCoordinator.startNewRecordingFromMenu(source: nil)
        case .preparing: cancelRecordingPreparation()
        case .recordingComplete, .finishing: WindowCoordinator.bringCurrentWindowFront()
        case .recording: break
        }
    }

    func requestRecording(for source: CaptureSource) {
        guard purpose == .recording, phase == .setup, !isApplicationTerminationPending else { return }
        if quickRecordingTask != nil { cancelQuickRecordingCountdown(); return }
        guard !showsRequiredPermissionGate else {
            WindowCoordinator.bringCurrentWindowFront()
            return
        }
        if captureSetup.hasActiveSelection {
            captureSetup.startCurrentSelection()
            return
        }
        guard let target = defaultRecordingTarget(for: source) else {
            selectCaptureSource(source)
            return
        }
        quickRecordingGeneration &+= 1
        let generation = quickRecordingGeneration
        recordingTargetIsResolving = true
        quickRecordingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let restored = await captureSetup.restoreQuickRecordingTarget(target, isCurrent: {
                self.quickRecordingGeneration == generation && self.phase == .setup
            })
            guard !Task.isCancelled, generation == quickRecordingGeneration,
                  phase == .setup else { return }
            recordingTargetIsResolving = false
            quickRecordingTask = nil
            if restored {
                startConfirmedRecordingCountdown()
            } else {
                selectCaptureSource(source)
            }
        }
    }

    private func defaultRecordingTarget(for source: CaptureSource) -> CaptureSelectionTarget? {
        if let target = captureSetup.target, target.source == source { return target }
        if let target = RecordingTargetPreferences.target(for: source) { return target }
        guard source == .display,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }),
              let display = AppKitCaptureDisplayResolver.identity(for: screen) else { return nil }
        return .display(id: display.id, name: display.name)
    }

    func startConfirmedRecordingCountdown() {
        guard phase == .setup, quickRecordingTask == nil,
              let target = captureSetup.target else { return }
        RecordingTargetPreferences.remember(target)
        quickRecordingGeneration &+= 1
        let generation = quickRecordingGeneration
        let seconds = RecordingTargetPreferences.countdownSeconds()
        guard seconds > 0 else {
            // 关闭倒计时时只结束选择态标记，由 startRecording() 统一一次性建立录制蒙版，避免重复重建。
            quickRecordingCountdown = nil
            captureSetup.completeSelectionForImmediateStart()
            startRecording()
            return
        }
        quickRecordingCountdown = seconds
        captureSetup.presentCountdown()
        WindowCoordinator.bringCurrentWindowFront(activatingRecorder: false)
        RecordingFocusHandback.shared.yieldFocusForRecording(target: target, configuration: configuration)
        installQuickRecordingEscapeMonitors()
        quickRecordingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for remaining in stride(from: seconds, through: 1, by: -1) {
                guard !Task.isCancelled, generation == quickRecordingGeneration,
                      phase == .setup else { return }
                quickRecordingCountdown = remaining
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
            }
            guard !Task.isCancelled, generation == quickRecordingGeneration,
                  phase == .setup else { return }
            quickRecordingTask = nil
            quickRecordingCountdown = nil
            removeQuickRecordingEscapeMonitors()
            startRecording()
        }
    }

    func cancelQuickRecordingCountdown() {
        if isWaitingForRerecordCamera { cancelPendingRecordingRestart(); isWaitingForRerecordCamera = false }
        if phase == .preparing { cancelRecordingPreparation() }
        quickRecordingGeneration &+= 1
        let hadCountdown = quickRecordingCountdown != nil || (quickRecordingTask != nil && !recordingTargetIsResolving)
        quickRecordingTask?.cancel()
        quickRecordingTask = nil
        quickRecordingCountdown = nil
        recordingTargetIsResolving = false
        removeQuickRecordingEscapeMonitors()
        if hadCountdown, phase == .setup { captureSetup.cancelCountdown() }
    }

    func installQuickRecordingEscapeMonitors() {
        removeQuickRecordingEscapeMonitors()
        quickRecordingEscapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            guard event.keyCode == UInt16(kVK_Escape) else { return }
            Task { @MainActor in self?.cancelQuickRecordingCountdown() }
        }
        quickRecordingLocalEscapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            guard event.keyCode == UInt16(kVK_Escape) else { return event }
            self?.cancelQuickRecordingCountdown()
            return nil
        }
    }

    func removeQuickRecordingEscapeMonitors() {
        if let monitor = quickRecordingEscapeMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = quickRecordingLocalEscapeMonitor { NSEvent.removeMonitor(monitor) }
        quickRecordingEscapeMonitor = nil
        quickRecordingLocalEscapeMonitor = nil
    }
}
