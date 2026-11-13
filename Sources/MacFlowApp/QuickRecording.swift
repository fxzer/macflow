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
        if phase == .recording {
            cancelQuickRecordingCountdown()
            stopRecording()
            return
        }
        guard phase == .setup else { return }
        if quickRecordingTask != nil {
            cancelQuickRecordingCountdown()
            return
        }
        guard !captureSetup.hasActiveSelection else { return }
        guard !showsRequiredPermissionGate else {
            WindowCoordinator.bringCurrentWindowFront()
            return
        }

        let selectedMode = Self.lastRecorderMode
        let retryTarget = canRetryRecordingTarget
            && captureSetup.target?.source == selectedMode
            ? captureSetup.target : nil
        let target = retryTarget ?? AppPreferences.quickRecordingTarget
        guard let target else {
            selectCaptureSource(selectedMode)
            return
        }

        quickRecordingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let restored = await captureSetup.restoreQuickRecordingTarget(target)
            guard !Task.isCancelled else {
                quickRecordingTask = nil
                return
            }
            guard restored else {
                quickRecordingTask = nil
                canRetryRecordingTarget = false
                selectCaptureSource(target.source)
                return
            }
            await runQuickRecordingCountdown()
        }
    }

    func cancelQuickRecordingCountdown() {
        quickRecordingTask?.cancel()
        quickRecordingTask = nil
        quickRecordingCountdown = nil
        removeQuickRecordingEscapeMonitors()
    }

    private func runQuickRecordingCountdown() async {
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

        var shouldStart = true
        for remaining in stride(from: 3, through: 1, by: -1) {
            guard !Task.isCancelled, phase == .setup else {
                shouldStart = false
                break
            }
            quickRecordingCountdown = remaining
            do {
                try await Task.sleep(for: .seconds(1))
            } catch {
                shouldStart = false
                break
            }
        }
        shouldStart = shouldStart && !Task.isCancelled && phase == .setup
        quickRecordingCountdown = nil
        removeQuickRecordingEscapeMonitors()
        quickRecordingTask = nil
        if shouldStart { startRecording() }
    }

    private func removeQuickRecordingEscapeMonitors() {
        if let quickRecordingEscapeMonitor {
            NSEvent.removeMonitor(quickRecordingEscapeMonitor)
            self.quickRecordingEscapeMonitor = nil
        }
        if let quickRecordingLocalEscapeMonitor {
            NSEvent.removeMonitor(quickRecordingLocalEscapeMonitor)
            self.quickRecordingLocalEscapeMonitor = nil
        }
    }

    private static var lastRecorderMode: CaptureSource {
        let rawValue = UserDefaults.standard.string(forKey: "recorder.capture-mode") ?? ""
        return CaptureSource(rawValue: rawValue) ?? .display
    }

    func startOrRetryRecording(fromRecorderMode source: CaptureSource) {
        guard phase == .setup else { return }
        if quickRecordingTask != nil { cancelQuickRecordingCountdown() }
        if canRetryRecordingTarget, captureSetup.target?.source == source {
            startRecording()
        } else {
            canRetryRecordingTarget = false
            selectCaptureSource(source)
        }
    }
}
