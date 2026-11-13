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
    static var lastRecorderMode: CaptureSource {
        let raw = UserDefaults.standard.string(forKey: "recorder.capture-mode") ?? ""
        return CaptureSource(rawValue: raw) ?? .display
    }

    func handleQuickRecordingHotKey() {
        guard purpose == .recording else { return }
        if phase == .recording { stopRecording(); return }
        requestRecording(for: Self.lastRecorderMode)
    }

    /// 初始化只恢复目标，绝不自动开始录制。
    func prepareRecorderTarget() async {
        guard phase == .setup, !captureSetup.hasActiveSelection,
              quickRecordingTask == nil, !showsRequiredPermissionGate else { return }
        let source = Self.lastRecorderMode
        if captureSetup.target?.source == source { return }
        let generation = quickRecordingGeneration
        if let target = defaultRecordingTarget(for: source) {
            let restored = await captureSetup.restoreQuickRecordingTarget(target, isCurrent: {
                self.quickRecordingGeneration == generation && self.phase == .setup
            })
            guard generation == quickRecordingGeneration, phase == .setup else { return }
            recordingTargetNotice = restored ? nil : unavailableTargetMessage(for: source)
        }
    }

    func requestRecording(for source: CaptureSource) {
        guard purpose == .recording, phase == .setup else { return }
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
                recordingTargetNotice = nil
                startConfirmedRecordingCountdown()
            } else {
                selectCaptureSource(source)
                recordingTargetNotice = unavailableTargetMessage(for: source)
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

    private func unavailableTargetMessage(for source: CaptureSource) -> String {
        let message = switch source {
        case .display: "上次显示器不可用，请单击要录制的屏幕"
        case .window: "上次窗口不可用，请单击要录制的窗口"
        case .area: "上次区域不可用，请重新框选"
        case .device: "上次设备未连接，请重新选择"
        }
        return appLocalized(message)
    }

    func startConfirmedRecordingCountdown() {
        guard phase == .setup, quickRecordingTask == nil,
              let target = captureSetup.target else { return }
        RecordingTargetPreferences.remember(target)
        recordingTargetNotice = nil
        quickRecordingGeneration &+= 1
        let generation = quickRecordingGeneration
        let seconds = RecordingTargetPreferences.countdownSeconds()
        quickRecordingCountdown = seconds > 0 ? seconds : nil
        captureSetup.presentCountdown()
        WindowCoordinator.bringCurrentWindowFront(activatingRecorder: false)
        installQuickRecordingEscapeMonitors()
        quickRecordingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if seconds > 0 {
                for remaining in stride(from: seconds, through: 1, by: -1) {
                    guard !Task.isCancelled, generation == quickRecordingGeneration,
                          phase == .setup else { return }
                    quickRecordingCountdown = remaining
                    do { try await Task.sleep(for: .seconds(1)) }
                    catch { return }
                }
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
        quickRecordingGeneration &+= 1
        let hadCountdown = quickRecordingCountdown != nil || (quickRecordingTask != nil && !recordingTargetIsResolving)
        quickRecordingTask?.cancel()
        quickRecordingTask = nil
        quickRecordingCountdown = nil
        recordingTargetIsResolving = false
        removeQuickRecordingEscapeMonitors()
        if hadCountdown, phase == .setup { captureSetup.cancelCountdown() }
    }

    private func installQuickRecordingEscapeMonitors() {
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

    private func removeQuickRecordingEscapeMonitors() {
        if let monitor = quickRecordingEscapeMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = quickRecordingLocalEscapeMonitor { NSEvent.removeMonitor(monitor) }
        quickRecordingEscapeMonitor = nil
        quickRecordingLocalEscapeMonitor = nil
    }
}
