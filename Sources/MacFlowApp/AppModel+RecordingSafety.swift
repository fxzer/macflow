import AppKit

extension AppModel {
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
            guard phase != .preparing, errorMessage == nil else { return false }
        }
        if phase == .recording {
            let response = await AppDialogPresenter.response(to: AppDialog(
                title: "停止并保存录制后退出？",
                message: "将先结束录制并保存完整项目，保存完成后再退出 MacFlow。",
                symbol: "record.circle", layout: .recordingDecision,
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
        if phase == .recordingComplete, let warning = errorMessage, !warning.isEmpty {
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

    static func completedRecordingDiscardDialog(restart: Bool, title: String) -> AppDialog {
        AppDialog(
            title: restart ? "丢弃这次录制并重新录制？" : "丢弃这次录制？",
            message: "当前项目及录制素材将移到废纸篓，需要时可从废纸篓恢复。",
            symbol: "trash", itemTitle: title, layout: .recordingDecision,
            actions: [
                .init(id: "cancel", title: "保留录制", role: .cancel),
                .init(id: "discard", title: restart ? "丢弃并重新录制" : "移到废纸篓", role: .destructive)
            ]
        )
    }

    func requestDiscardCompletedRecording(restart: Bool, relativeTo owner: NSWindow? = nil) {
        guard phase == .recordingComplete, !isResolvingCompletedRecording,
              !AppDialogPresenter.isPresenting, let url = currentSession?.packageURL else { return }
        AppDialogPresenter.present(Self.completedRecordingDiscardDialog(restart: restart, title: project.title), relativeTo: owner) {
            [weak self] response in
            guard let self, response.actionID == "discard", self.phase == .recordingComplete,
                  self.currentSession?.packageURL == url else { return }
            Task { @MainActor in
                if restart { _ = await self.rerecordCompletedRecording() }
                else { _ = await self.discardCompletedRecording(resumingLiveInputs: true) }
            }
        }
    }
}
