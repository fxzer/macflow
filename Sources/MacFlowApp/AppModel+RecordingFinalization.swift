import AppKit
import AVFoundation
import Foundation
import OSLog
import RecorderCore

extension AppModel {
    func stopRecording() {
        guard phase == .recording, let run = recordingRuns.active else { return }
        cancelQuickRecordingCountdown()
        guard !isPauseTransitioning else {
            stopRequestedDuringPauseTransition = true
            return
        }
        stopRequestedDuringPauseTransition = false
        // Freeze one common stop epoch before any writer receives its async
        // stop request. Camera/microphone may flush later, but their project
        // references end at this exact host-clock boundary.
        let sharedStopHostTime = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        if var media = project.media {
            if var camera = media.camera,
               let sourceEnd = cameraRecorder.recordedSourceTime(
                atHostTime: sharedStopHostTime
               ) {
                camera.sourceEndTime = sourceEnd
                media.camera = camera
            }
            if var microphone = media.microphone,
               let sourceEnd = microphoneRecorder.recordedSourceTime(
                atHostTime: sharedStopHostTime
               ) {
                microphone.sourceEndTime = sourceEnd
                media.microphone = microphone
            }
            project.media = media
        }
        suspendLiveInputIndicators()
        captureSetup.stopPresentation()
        surfaceVisibilityTask?.cancel()
        surfaceVisibilityTask = nil
        finishPauseAccounting()
        isRecordingPaused = false
        finishingProgressDelayTask?.cancel()
        showsFinishingProgressCapsule = false
        recorderTransitionStage = .finalizingTracks
        phase = .finishing
        recoveryHeartbeatTask?.cancel()
        recoveryHeartbeatTask = nil
        let finishingRunID = run.id
        finishingProgressDelayTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) }
            catch { return }
            guard !Task.isCancelled,
                  let self,
                  self.phase == .finishing,
                  self.recordingRuns.isCurrent(finishingRunID),
                  self.recorderTransitionStage != .discardingRecording else { return }
            self.showsFinishingProgressCapsule = true
        }

        finishingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let stopResult: RecordingTrackFinalizationResult
            do {
                stopResult = try await trackFinalizer.finalize(
                    RecordingTrackFinalizationRequest(
                        runID: run.id,
                        startedTracks: run.startedTracks,
                        intent: .commit
                    ),
                    currentRunID: recordingRuns.active?.id
                )
            } catch {
                guard recordingRuns.isCurrent(run.id) else { return }
                await recoverFromFinalizeFailure(
                    run: run,
                    error: error,
                    resetCapture: false,
                    restart: false
                )
                return
            }
            guard recordingRuns.isCurrent(run.id) else { return }
            var finalizationErrors = stopResult.failures.compactMap(\.errorDescription)
            if run.startedTracks.contains(.screen), let warning = recorder.lastStopWarning {
                finalizationErrors.append(warning)
            }
            if run.startedTracks.contains(.device) {
                if let candidate = currentSession?.deviceRecordingURL,
                   isNonemptyFile(candidate) {
                    recordingURL = candidate
                }
            } else if run.startedTracks.contains(.screen) {
                recordingURL = stopResult.outputURL(for: .screen)
                if recordingURL == nil {
                    if let candidate = currentSession?.recordingURL(relativePath: run.plan.primaryRecordingRelativePath),
                       isNonemptyFile(candidate) {
                        recordingURL = candidate
                    }
                }
            }
            let pointerReference = self.project.media?.pointerEvents
            let rawPointerEvents = stopResult.pointerEvents
            let pointerStartOffset = pointerReference?.startOffset ?? 0
            let pointerSourceStartTime = pointerReference?.sourceStartTime ?? 0
            let createsAutomaticZooms = run.plan.automaticallyCreatesZooms
            let zoomEasing = project.motion.defaultZoomEasing
            let zoomTransitionDuration = project.motion.defaultZoomTransitionDuration
            let pointerWorker = Task.detached(priority: .userInitiated) {
                try RecordingPointerFinalization.prepare(
                    events: rawPointerEvents,
                    startOffset: pointerStartOffset,
                    sourceStartTime: pointerSourceStartTime,
                    createsAutomaticZooms: createsAutomaticZooms,
                    easing: zoomEasing,
                    transitionDuration: zoomTransitionDuration
                )
            }
            let pointerFinalization: RecordingPointerFinalizationResult
            do {
                pointerFinalization = try await withTaskCancellationHandler {
                    try await pointerWorker.value
                } onCancel: {
                    pointerWorker.cancel()
                }
            } catch is CancellationError {
                return
            } catch {
                guard recordingRuns.isCurrent(run.id) else { return }
                await recoverFromFinalizeFailure(
                    run: run,
                    error: error,
                    resetCapture: false,
                    restart: false
                )
                return
            }
            guard recordingRuns.isCurrent(run.id) else { return }
            let pointerEvents = pointerFinalization.events
            self.pointerEvents = pointerEvents
            recorderTransitionStage = .validatingRecording
            project.capture = run.plan.configuration
            if var media = project.media, var pointer = media.pointerEvents {
                // Event timestamps now use the primary video clock. Keeping
                // the old placement metadata would apply the offset twice if
                // pointer references become first-class timeline media later.
                pointer.startOffset = 0
                pointer.sourceStartTime = 0
                media.pointerEvents = pointer
                project.media = media
            }
            let clippedZoom = await zoomAnimationsClippedToRecording(
                pointerFinalization.automaticZoomAnimations,
                recordingURL: recordingURL
            )
            guard recordingRuns.isCurrent(run.id) else { return }
            project.zoomAnimations = clippedZoom
            let recordingIsUsable: Bool
            if let recordingURL {
                recordingIsUsable = await isUsableVideoFile(recordingURL)
                guard recordingRuns.isCurrent(run.id) else { return }
            } else {
                recordingIsUsable = false
            }
            if !recordingIsUsable {
                recordingURL = nil
            }
            if recordingIsUsable,
               run.plan.configuration.source == .device,
               let recordingURL,
               let displayedSize = await displayedVideoSize(at: recordingURL) {
                guard recordingRuns.isCurrent(run.id) else { return }
                project.canvas.applyScreenFrameStyle(DeviceScreenFrameRecommendation.style(
                    deviceName: run.plan.configuration.deviceName,
                    width: Int(displayedSize.width.rounded()),
                    height: Int(displayedSize.height.rounded())
                ))
            }
            if var media = project.media {
                if cameraRecordingURL.map(isNonemptyFile) != true {
                    media.camera = nil
                }
                if microphoneRecordingURL.map(isNonemptyFile) != true {
                    media.microphone = nil
                }
                project.media = recordingIsUsable ? media : nil
            }
            if let currentSession {
                do {
                    recorderTransitionStage = .savingProject
                    let pointerSaveWorker = Task.detached(priority: .userInitiated) {
                        try RecordingPointerFinalization.persist(
                            pointerEvents,
                            session: currentSession
                        )
                    }
                    try await withTaskCancellationHandler {
                        try await pointerSaveWorker.value
                    } onCancel: {
                        pointerSaveWorker.cancel()
                    }
                    _ = try await workspace.flush(project)
                    guard recordingRuns.isCurrent(run.id) else { return }
                    if recordingIsUsable {
                        let systemAudioDiagnostics = run.plan.configuration.recordsSystemAudio
                            ? await recorder.systemAudioDiagnostics() : nil
                        let cameraDiagnostics = run.plan.configuration.recordsCamera
                            ? await cameraRecorder.captureDiagnosticsSnapshot() : nil
                        let microphoneDiagnostics = run.plan.configuration.recordsMicrophone
                            ? await microphoneRecorder.captureDiagnosticsSnapshot() : nil
                        try await recordingRecoveryJournal.persist(
                            RecordingRecoverySnapshot(
                                state: "complete",
                                session: currentSession,
                                frameRate: run.plan.configuration.captureFrameRate,
                                measurement: run.plan.configuration.source == .device
                                    ? nil : recorder.lastMeasurement,
                                cameraDiagnostics: cameraDiagnostics,
                                systemAudioDiagnostics: systemAudioDiagnostics,
                                microphoneDiagnostics: microphoneDiagnostics,
                                performanceMonitor: recordingPerformanceMonitor,
                                appendsPerformanceSample: true,
                                screenRelativePath: run.plan.primaryRecordingRelativePath
                            )
                        )
                    }

                    // A completed recording is a durable project before the
                    // editor appears. Keep the private working folder only as
                    // a crash-recovery staging area; normal recordings move to
                    // the configured project folder without another save
                    // panel. The first editor session can still explicitly
                    // delete an untouched take.
                    var completedProjectURL = currentSession.packageURL
                    if recordingIsUsable,
                       ProjectStore.isWorkingProject(currentSession.packageURL) {
                        let destination = try ProjectStore.automaticSaveDestination(
                            for: project,
                            session: currentSession
                        )
                        guard let moved = try await workspace.move(
                            project,
                            to: destination
                        ) else {
                            throw CocoaError(.fileWriteUnknown)
                        }
                        recordingURL = ProjectStore.resolve(
                            relativePath: project.media?.screen.relativePath,
                            session: moved.session
                        )
                        cameraRecordingURL = ProjectStore.resolve(
                            relativePath: project.media?.camera?.relativePath,
                            session: moved.session
                        )
                        microphoneRecordingURL = ProjectStore.resolve(
                            relativePath: project.media?.microphone?.relativePath,
                            session: moved.session
                        )
                        completedProjectURL = moved.session.packageURL
                    }
                    if recordingIsUsable {
                        ProjectStore.registerRecentProject(completedProjectURL)
                        refreshRecentProjects()
                    }
                } catch {
                    finalizationErrors.append(detailedErrorDescription(error))
                }
            }
            var missingTracks: [String] = []
            if run.startedTracks.contains(.camera),
               cameraRecordingURL.map(isNonemptyFile) != true {
                missingTracks.append(appLocalized("摄像头"))
            }
            if run.startedTracks.contains(.microphone),
               microphoneRecordingURL.map(isNonemptyFile) != true {
                missingTracks.append(appLocalized("麦克风"))
            }
            if !recordingInterruptionWarnings.isEmpty {
                finalizationErrors.append(contentsOf: recordingInterruptionWarnings)
                recordingInterruptionWarnings.removeAll()
            }
            if recordingIsUsable {
                if !missingTracks.isEmpty {
                    finalizationErrors.insert(
                        String(
                            format: appLocalized("屏幕录制已保存，但%@轨道未成功写入。"),
                            missingTracks.joined(separator: appLocalized("和"))
                        ),
                        at: 0
                    )
                }
                if finalizationErrors.isEmpty {
                    clearProblem()
                } else {
                    reportProblem(.blocking(
                        finalizationErrors.joined(separator: appLocalized("；")),
                        kind: .recordingFinalizationWarning
                    ))
                }
            } else if !finalizationErrors.isEmpty {
                reportProblem(.fatal(
                    finalizationErrors.joined(separator: appLocalized("；")),
                    kind: .recordingFinalizationWarning
                ))
            } else {
                reportProblem(.fatal(
                    appLocalized("录制文件没有可播放的视频轨道，已保留临时项目供恢复。"),
                    kind: .recordingFinalizationWarning
                ))
            }
            guard recordingRuns.end(run.id) != nil else { return }
            finishingProgressDelayTask?.cancel()
            finishingProgressDelayTask = nil
            showsFinishingProgressCapsule = false
            finishingTask = nil
            if recordingURL != nil {
                // REC-005: finalization normally stops the recording session;
                // run the idle-preview stop again at the phase boundary so no
                // fallback/stale preview can keep the privacy light active.
                suspendLiveInputIndicators()
                offersDiscardForUntouchedRecording = true
                exporter.resetResultForNewEditorSession()
                editorSessionID = UUID()
                recorderTransitionStage = .idle
                phase = .recordingComplete
            } else {
                refreshRecentProjects()
                recorderTransitionStage = .idle
                phase = .setup
                resumeLiveInputIndicatorsForSetup()
            }
        }
    }

    func toggleRecordingPause() {
        guard phase == .recording,
              !isPauseTransitioning,
              let run = recordingRuns.active else { return }

        isPauseTransitioning = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if recordingRuns.isCurrent(run.id) {
                    isPauseTransitioning = false
                    if stopRequestedDuringPauseTransition {
                        stopRequestedDuringPauseTransition = false
                        stopRecording()
                    }
                }
            }
            guard phase == .recording, recordingRuns.isCurrent(run.id) else { return }
            if isRecordingPaused {
                if run.startedTracks.contains(.device) {
                    deviceRecorder.resume()
                } else {
                    await recorder.resume(runID: run.id)
                    guard recordingRuns.isCurrent(run.id) else { return }
                    guard !recorder.isPaused else {
                        reportProblem(.blocking(recorder.lastStopWarning ?? appLocalized("继续录制失败，录制仍处于暂停状态，请重试或结束录制。")))
                        return
                    }
                }
                if run.startedTracks.contains(.camera) { cameraRecorder.resume() }
                if run.startedTracks.contains(.microphone) { microphoneRecorder.resume() }
                if run.startedTracks.contains(.pointer) { pointerRecorder.resume() }
                resumePauseAccounting()
                isRecordingPaused = false
            } else {
                if run.startedTracks.contains(.device) {
                    deviceRecorder.pause()
                } else {
                    await recorder.pause(runID: run.id)
                    guard recordingRuns.isCurrent(run.id) else { return }
                    guard recorder.isPaused else {
                        reportProblem(.blocking(recorder.lastStopWarning ?? appLocalized("暂停录制失败，录制仍在继续，请重试或结束录制。")))
                        return
                    }
                }
                if run.startedTracks.contains(.camera) { cameraRecorder.pause() }
                if run.startedTracks.contains(.microphone) { microphoneRecorder.pause() }
                if run.startedTracks.contains(.pointer) { pointerRecorder.pause() }
                beginPauseAccounting()
                isRecordingPaused = true
            }
        }
    }

}
