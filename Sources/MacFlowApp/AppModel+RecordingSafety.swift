import AppKit

extension AppModel {
    @discardableResult
    func stopRecordingIfDiskSpaceIsLow(_ availableBytes: Int64?, runID: RecordingRunID) -> Bool {
        guard phase == .recording,
              recordingRuns.isCurrent(runID),
              let availableBytes,
              availableBytes >= 0,
              availableBytes < RecordingPerformanceMonitor.minimumFinalizationDiskBytes else { return false }
        recordingInterruptionWarnings.append(appLocalized("磁盘空间不足，录制已提前结束以保存素材。"))
        stopRecording()
        return true
    }

    func cancelRecordingPreparation() {
        guard phase == .preparing, !isCancellingPreparation else { return }
        isCancellingPreparation = true
        preparationTask?.cancel()
    }

    func installPreparationEscapeMonitors() { installQuickRecordingEscapeMonitors() }
    func removePreparationEscapeMonitors() { removeQuickRecordingEscapeMonitors() }

    /// AppKit 的 terminateLater 必须跨过采集停止和项目持久化两个边界。
    func prepareForApplicationTermination(relativeTo owner: NSWindow?) async -> Bool {
        let mustPreserveRecording = phase == .recording ||
            (phase == .finishing && recordingRuns.active != nil && recorderTransitionStage != .discardingRecording)
        isApplicationTerminationPending = true
        var permitted = false
        defer {
            if !permitted {
                isApplicationTerminationPending = false
            }
        }
        cancelPendingRecordingRestart()
        cancelQuickRecordingCountdown()
        if phase == .preparing {
            cancelRecordingPreparation()
            await preparationTask?.value
            guard phase != .preparing, lastProblem == nil else { return false }
        }
        if phase == .recording {
            let response = await AppDialogPresenter.response(to: AppDialog(
                title: "停止并保存录制后退出？",
                message: "将先结束录制并保存完整项目，保存完成后再退出 MacFlow。",
                symbol: "record.circle", layout: .standard,
                actions: [
                    .init(id: "cancel", title: "取消退出", role: .cancel),
                    .init(id: "save-and-quit", title: "停止并保存并退出", role: .primary)
                ]
            ), relativeTo: owner)
            guard response.actionID == "save-and-quit" else { return false }
            stopRecording()
        }
        // 暂停正在切换时 stopRecording 会排队；不能在 finishingTask 创建前退出。
        while phase == .recording || phase == .finishing {
            if let task = finishingTask {
                await task.value
            } else {
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
        if mustPreserveRecording && phase != .recordingComplete {
            // 没有产出可播放素材或归档失败，保留应用以便查看错误和恢复项目。
            return false
        }
        if phase == .recordingComplete, isExportingCompletedRecording {
            let response = await AppDialogPresenter.response(to: AppDialog(
                title: "正在导出成片",
                message: "等待完成或取消导出后再退出。",
                symbol: "square.and.arrow.up",
                actions: [
                    .init(id: "cancel", title: "继续导出", role: .cancel),
                    .init(id: "abort-export", title: "取消导出并退出", role: .destructive)
                ]
            ), relativeTo: owner?.isVisible == true ? owner : nil)
            guard response.actionID == "abort-export" else { return false }
            await cancelCompletedRecordingExportAndWait()
            guard !isExportingCompletedRecording else { return false }
        }
        if phase == .recordingComplete, let warning = lastProblem?.message, !warning.isEmpty {
            let response = await AppDialogPresenter.response(to: AppDialog(
                title: "录制保存提示", message: warning, symbol: "exclamationmark.triangle",
                actions: [
                    .init(id: "cancel", title: "暂不退出", role: .cancel),
                    .init(id: "quit", title: "保留录制并退出", role: .primary)
                ]
            ), relativeTo: owner?.isVisible == true ? owner : nil)
            guard response.actionID == "quit" else { return false }
        }
        permitted = recordingRuns.active == nil
        return permitted
    }

}
