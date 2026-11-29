import AppKit
import AVFoundation
import Foundation
import OSLog
import RecorderCore

extension AppModel {
    func startRecording() {
        guard purpose == .recording, phase == .setup, !isApplicationTerminationPending else { return }
        cancelQuickRecordingCountdown()
        cancelPendingRecordingRestart()
        defer {
            if phase == .setup {
                captureSetup.recordingStartDidNotProceed()
            }
        }
        switch recorderStartAvailability {
        case .needsCaptureTarget:
            reportProblem(.info(appLocalized("请先选择显示器、窗口、区域或设备。")))
            return
        case .preparingCamera:
            reportProblem(.info(appLocalized("摄像头正在建立实时画面并确认分辨率与帧率，请稍候再开始录制。")))
            return
        case .ready:
            break
        }
        do { try ProjectStore.validateSavedProjectsFolder() }
        catch { reportProblem(AppProblem.from(error)); return }
        guard let selectedTarget = captureSetup.target else {
            reportProblem(.info(appLocalized("请先选择显示器、窗口、区域或设备。")))
            return
        }
        if selectedTarget.source == .device { refreshCaptureDevices() }
        refreshCaptureReadiness()
        let plan: RecordingPlan
        do {
            let candidate = try captureSetup.makeRecordingPlan(
                pointerCaptureFrame: try pointerCaptureFrame(
                    for: configuration,
                    availableWindows: availableWindows
                )
            )
            try candidate.validateAvailability(
                displayIDs: Set(availableDisplays.map(\.id)),
                windowIDs: currentCaptureWindowIDs(),
                deviceIDs: Set(availableScreenDevices.map(\.id))
            )
            plan = candidate
        } catch {
            if let planError = error as? RecordingPlanError,
               planError.requiresTargetReselection {
                clearProblem()
                captureSetup.recordingStartDidNotProceed()
                selectCaptureSource(selectedTarget.source)
                return
            }
            reportProblem(AppProblem.from(error))
            return
        }
        if let message = captureReadiness.insufficientDiskMessage {
            reportProblem(.blocking(message))
            return
        }
        guard hasRequiredRecordingPermissions else {
            // The permission gate owns authorization. Recording preparation
            // must never prompt after an area/window overlay is already live.
            captureSetup.stopPresentation()
            clearProblem()
            refreshRequiredRecordingPermissions()
            return
        }
        resumeLiveInputIndicatorsForRecording(plan: plan)
        var recordingMicrophoneOperation: CaptureDeviceOperationToken?
        if plan.configuration.recordsMicrophone {
            // Atomically hand the shared microphone sample stream from the
            // setup meter to the recording writer. Cancelling only the UI task
            // leaves its AVCaptureSession alive; stopping it here would also
            // stop the exact session that the writer is about to reuse.
            recordingMicrophoneOperation = captureDeviceLifecycle.begin(.microphone)
            microphoneMeterTask?.cancel()
            microphoneMeterTask = nil
            microphoneInputLevel.update(0)
        }
        captureSetup.beginRecordingPresentation(for: plan)
        recorderTransitionStage = .checkingPermissions
        phase = .preparing
        clearProblem()
        isRecordingPaused = false
        pauseStartedAt = nil
        accumulatedPausedDuration = 0
        let run = recordingRuns.begin(plan)
        // Capture the run before starting any track. Recorder callbacks copy
        // these handlers before dispatching to MainActor, so a queued failure
        // from an old run keeps its original identity after a restart.
        deviceRecorder.onUnexpectedStop = { [weak self, runID = run.id] error in
            self?.handleUnexpectedCaptureStop(runID: runID, error: error)
        }
        cameraRecorder.onUnexpectedStop = { [weak self, runID = run.id] error in
            self?.handleUnexpectedCaptureStop(runID: runID, error: error)
        }
        microphoneRecorder.onUnexpectedStop = { [weak self, runID = run.id] error in
            // 麦克风中途断连只丢失一条音轨：提示但不终止整段录制。
            guard let self,
                  self.recordingRuns.isCurrent(runID),
                  self.recordingRuns.active?.startedTracks.contains(.microphone) == true
            else { return }
            self.recordingInterruptionWarnings.append(
                String(format: appLocalized("麦克风连接已中断：%@"), appErrorDescription(error))
            )
        }
        if let operation = recordingMicrophoneOperation,
           let microphoneID = plan.configuration.microphoneDeviceID {
            startRecordingMicrophoneLevelObservation(
                runID: run.id,
                deviceUniqueID: microphoneID,
                operation: operation
            )
        }

        isCancellingPreparation = false
        installPreparationEscapeMonitors()
        preparationTask?.cancel()
        preparationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                preparationLogger.notice("prepare: begin")
                if plan.configuration.source == .device {
                    let permitted = await deviceRecorder.requestPermission()
                    guard recordingRuns.isCurrent(run.id) else { return }
                    try Task.checkCancellation()
                    guard permitted else {
                        throw CameraRecorderError.permissionDenied("iPhone/iPad 屏幕")
                    }
                } else if !hasRequiredRecordingPermissions {
                    throw ScreenRecorderError.permissionDenied
                }
                preparationLogger.notice("prepare: screen permission ok")
                if plan.configuration.recordsCamera {
                    let permitted = await cameraRecorder.requestPermission()
                    guard recordingRuns.isCurrent(run.id) else { return }
                    try Task.checkCancellation()
                    guard permitted else {
                        throw CameraRecorderError.permissionDenied("摄像头")
                    }
                    preparationLogger.notice("prepare: camera permission ok")
                }
                if plan.configuration.recordsMicrophone {
                    let permitted = await microphoneRecorder.requestPermission()
                    guard recordingRuns.isCurrent(run.id) else { return }
                    try Task.checkCancellation()
                    guard permitted else { throw MicrophoneRecorderError.permissionDenied }
                    preparationLogger.notice("prepare: microphone permission ok")
                }
                // REC-001 / REC-004: 正常录制不能先暗中启动一条完整的三秒
                // SCK + VideoToolbox 试录。那会连续创建两套高负载采集链路，
                // 让 WindowServer 和编码器刚释放资源就立刻再次抢占，用户按下
                // 录制后也会白等三秒。真实试录保留为显式诊断入口；正常入口
                // 只做上面的权限/设备预检，运行期错误由录制状态机即时上报。
                recorderTransitionStage = .creatingProject
                let recordingCreatedAt = Date()
                var preparedProject = project
                preparedProject.createdAt = recordingCreatedAt
                preparedProject.recordingMarkers = []
                preparedProject.capture = plan.configuration
                preparedProject.title = RecordingProjectNaming.title(
                    for: plan.configuration,
                    createdAt: recordingCreatedAt
                )
                preparedProject.camera.isMirrored = recordingCameraMirrored
                let session = try ProjectStore.createSession(
                    preferredTitle: preparedProject.title,
                    createdAt: recordingCreatedAt
                )
                workspace.activate(session: session, isSaved: false)
                recordingPerformanceMonitor = RecordingPerformanceMonitor(
                    volumeURL: session.packageURL
                )
                if plan.configuration.source == .device {
                    preparedProject.canvas.applyScreenFrameStyle(DeviceScreenFrameRecommendation.style(
                        deviceName: plan.configuration.deviceName
                    ))
                }
                preparedProject.media = plan.initialMediaManifest
                project = preparedProject
                _ = try await workspace.flush(project)
                preparationLogger.notice("prepare: session created and flushed")
                guard recordingRuns.isCurrent(run.id) else { return }
                try Task.checkCancellation()
                try await recordingRecoveryJournal.persist(
                    RecordingRecoverySnapshot(
                        state: "recording",
                        session: session,
                        frameRate: plan.configuration.captureFrameRate,
                        performanceMonitor: recordingPerformanceMonitor,
                        appendsPerformanceSample: true,
                        screenRelativePath: plan.primaryRecordingRelativePath
                    )
                )
                preparationLogger.notice("prepare: recovery manifest written")
                // CUR-001/PTR-001: begin the independent host-clock pointer
                // track before starting camera/microphone/screen writers. The
                // primary ScreenCaptureKit stream may need several hundred
                // milliseconds to publish its first frame; starting the event
                // tap afterwards created a real hole at the beginning of the
                // saved pointer track. PointerTimelineAlignment trims this
                // pre-roll against the exact first video PTS and converts its
                // last position into a non-clicking t=0 seed.
                let pointerStartedAt: PointerRecordingStart?
                if plan.configuration.source != .device {
                    let pointerSpoolURL = session.packageURL.appendingPathComponent(
                        ".pointer-spool-\(UUID().uuidString).jsonl.tmp"
                    )
                    pointerStartedAt = await pointerRecorder.start(
                        frameSource: captureSetup.pointerFrameSource(for: plan),
                        spoolURL: pointerSpoolURL
                    )
                    if pointerStartedAt != nil {
                        recordingRuns.markStarted(.pointer, for: run.id)
                    }
                } else {
                    pointerStartedAt = nil
                }
                guard recordingRuns.isCurrent(run.id) else { return }
                try Task.checkCancellation()
                do {
                    if plan.configuration.recordsCamera {
                        recorderTransitionStage = .startingCamera
                        recordingRuns.markStarted(.camera, for: run.id)
                        try await cameraRecorder.start(
                            to: session.cameraRecordingURL,
                            deviceUniqueID: plan.configuration.cameraDeviceID,
                            captureResolution: plan.configuration.cameraCaptureResolution
                        )
                        guard recordingRuns.isCurrent(run.id) else { return }
                        try Task.checkCancellation()
                        recordingRuns.markStarted(.camera, for: run.id)
                        cameraRecordingURL = session.cameraRecordingURL
                        preparationLogger.notice("prepare: camera track started")
                    }
                    if plan.configuration.recordsMicrophone {
                        recorderTransitionStage = .startingMicrophone
                        // A track is owned as soon as start is requested, not
                        // only after the first sample. Failed preparation must
                        // therefore stop/cancel a half-started writer too.
                        recordingRuns.markStarted(.microphone, for: run.id)
                        try await microphoneRecorder.start(
                            to: session.microphoneRecordingURL,
                            deviceUniqueID: plan.configuration.microphoneDeviceID
                        )
                        guard recordingRuns.isCurrent(run.id) else { return }
                        try Task.checkCancellation()
                        microphoneRecordingURL = session.microphoneRecordingURL
                        preparationLogger.notice("prepare: microphone track started")
                    }
                    recorderTransitionStage = .startingPrimaryCapture
                    if plan.configuration.source == .device {
                        recordingRuns.markStarted(.device, for: run.id)
                        try await deviceRecorder.start(
                            to: session.deviceRecordingURL,
                            deviceUniqueID: plan.configuration.deviceID,
                            capturesDeviceAudio: plan.configuration.recordsSystemAudio
                        )
                        guard recordingRuns.isCurrent(run.id) else { return }
                        try Task.checkCancellation()
                        recordingRuns.markStarted(.device, for: run.id)
                        let dimensions = deviceRecorder.configuredVideoDimensions
                        project.canvas.applyScreenFrameStyle(DeviceScreenFrameRecommendation.style(
                            deviceName: plan.configuration.deviceName,
                            width: dimensions?.width,
                            height: dimensions?.height
                        ))
                    } else {
                        recordingRuns.markStarted(.screen, for: run.id)
                        try await recorder.start(
                            runID: run.id, configuration: plan.configuration,
                            outputURL: session.recordingURL(relativePath: plan.primaryRecordingRelativePath)
                        )
                        guard recordingRuns.isCurrent(run.id) else { return }
                        try Task.checkCancellation()
                        recordingRuns.markStarted(.screen, for: run.id)
                        if let error = recorder.terminalError(for: run.id) { throw error }
                    }
                    preparationLogger.notice("prepare: screen track started")
                } catch {
                    guard recordingRuns.isCurrent(run.id) else { return }
                    let startError = error
                    surfaceVisibilityTask?.cancel()
                    surfaceVisibilityTask = nil
                    recoveryHeartbeatTask?.cancel()
                    recoveryHeartbeatTask = nil
                    captureSetup.stopPresentation()
                    let tracks = recordingRuns.active?.startedTracks ?? []
                    let stopResult = try await trackFinalizer.finalize(
                        RecordingTrackFinalizationRequest(
                            runID: run.id,
                            startedTracks: tracks,
                            intent: .rollbackFailedPreparation
                        ),
                        currentRunID: recordingRuns.active?.id
                    )
                    guard recordingRuns.isCurrent(run.id) else { return }
                    try Task.checkCancellation()
                    guard !stopResult.failures.isEmpty else { throw startError }
                    throw RecordingPreparationRollbackError(
                        startError: startError,
                        stopFailures: stopResult.failures
                    )
                }
                recorderTransitionStage = .aligningTimeline
                let mediaTimelineOrigin = plan.configuration.source == .device
                    ? (deviceRecorder.recordingStartedAt ?? Date())
                    : (recorder.firstFrameStartedAt ?? Date())
                if var media = project.media {
                    if var camera = media.camera {
                        if plan.configuration.source != .device,
                           let videoHostTime = recorder.firstFrameStartedAtHostTime,
                           let sourceTime = cameraRecorder.recordedSourceTime(
                            atHostTime: videoHostTime
                           ) {
                            camera.startOffset = 0
                            camera.sourceStartTime = sourceTime
                        } else {
                            let delta = cameraRecorder.recordingStartedAt?
                                .timeIntervalSince(mediaTimelineOrigin) ?? 0
                            camera.startOffset = max(delta, 0)
                            camera.sourceStartTime = max(-delta, 0)
                        }
                        media.camera = camera
                    }
                    if var microphone = media.microphone {
                        if plan.configuration.source != .device,
                           let videoHostTime = recorder.firstFrameStartedAtHostTime,
                           let sourceTime = microphoneRecorder.recordedSourceTime(
                            atHostTime: videoHostTime
                           ) {
                            microphone.startOffset = 0
                            microphone.sourceStartTime = sourceTime
                        } else {
                            let delta = microphoneRecorder.recordingStartedAt?
                                .timeIntervalSince(mediaTimelineOrigin) ?? 0
                            microphone.startOffset = max(delta, 0)
                            microphone.sourceStartTime = max(-delta, 0)
                        }
                        media.microphone = microphone
                    }
                    if var pointer = media.pointerEvents {
                        let pointerDelta: TimeInterval
                        if let pointerStartedAt,
                           let videoHostTime = recorder.firstFrameStartedAtHostTime {
                            pointerDelta = pointerStartedAt.hostTime - videoHostTime
                        } else {
                            pointerDelta = pointerStartedAt?.wallTime
                                .timeIntervalSince(mediaTimelineOrigin) ?? 0
                        }
                        pointer.startOffset = max(pointerDelta, 0)
                        pointer.sourceStartTime = max(-pointerDelta, 0)
                        media.pointerEvents = pointer
                    }
                    project.media = media
                }
                if let preparingInterruptedError {
                    // 流已在准备期间死亡：走 catch 的 rollback，而不是进入 .recording。
                    self.preparingInterruptedError = nil
                    throw preparingInterruptedError
                }
                try Task.checkCancellation()
                startedAt = mediaTimelineOrigin
                recorderTransitionStage = .idle
                RecordingTargetPreferences.remember(plan.target)
                phase = .recording
                preparationTask = nil
                removePreparationEscapeMonitors()
                RecordingFocusHandback.shared.yieldFocusForRecording(
                    target: plan.target,
                    configuration: plan.configuration
                )
                startRecoveryHeartbeat(session: session, runID: run.id, plan: plan)
            } catch {
                let cancelled = error is CancellationError || isCancellingPreparation
                // 用户已取消准备，清理必须在未取消的任务中执行，否则废纸篓和持久化会立即抛取消。
                await Task { @MainActor [self] in
                    guard self.recordingRuns.isCurrent(run.id) else { return }
                    // finalizer 独立拥有 stop 任务，不继承准备任务的取消状态。
                    let rollback = try? await trackFinalizer.finalize(
                        RecordingTrackFinalizationRequest(runID: run.id,
                            startedTracks: recordingRuns.active?.startedTracks ?? [],
                            intent: .rollbackFailedPreparation),
                        currentRunID: recordingRuns.active?.id
                    )
                    let cleanupFailures = rollback?.failures.compactMap(\.errorDescription) ?? []
                    let problem: AppProblem?
                    if cancelled && cleanupFailures.isEmpty {
                        problem = nil
                    } else {
                        let base = AppProblem.from(error)
                        if error is RecordingPreparationRollbackError || cleanupFailures.isEmpty {
                            problem = base
                        } else {
                            let combined = ([appErrorDescription(error)] + cleanupFailures).joined(separator: appLocalized("；"))
                            problem = AppProblem(
                                kind: base.kind,
                                severity: base.severity,
                                recovery: base.recovery,
                                title: base.title,
                                message: combined
                            )
                        }
                    }
                    captureSetup.stopPresentation()
                    recoveryHeartbeatTask?.cancel()
                    recoveryHeartbeatTask = nil
                    guard await discardFailedPreparationSessionIfNeeded(
                        runID: run.id,
                        plan: plan
                    ) else { return }
                    preparationTask = nil
                    isCancellingPreparation = false
                    removePreparationEscapeMonitors()
                    reportProblem(problem)
                    recorderTransitionStage = .idle
                    microphoneMeterTask?.cancel()
                    microphoneMeterTask = nil
                    microphoneInputLevel.update(0)
                    phase = .setup
                    resumeLiveInputIndicatorsForSetup()
                }.value
            }
        }
    }
}
