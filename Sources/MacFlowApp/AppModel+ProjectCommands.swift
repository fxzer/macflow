import AppKit
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import OSLog
import RecorderCore
import ScreenCaptureKit
import UniformTypeIdentifiers

private let projectOpenLogger = Logger(
    subsystem: "cn.laogou.macflow",
    category: "project-open"
)

extension AppModel {
    func updateSurfaceVisibility(
        hidesDesktopFiles: Bool? = nil,
        hidesDock: Bool? = nil
    ) {
        // The preparation popover edits the next recording's configuration.
        // Persist it even when no stream exists; only the live filter update
        // below depends on an active display/area recording.
        let previous = configuration
        captureSetup.setSurfaceVisibility(
            hidesDesktopFiles: hidesDesktopFiles,
            hidesDock: hidesDock
        )
        guard phase == .recording,
              let run = recordingRuns.active,
              run.plan.configuration.source != .window,
              run.plan.configuration.source != .device else { return }
        var updated = run.plan.configuration
        updated.hidesDesktopFiles = configuration.hidesDesktopFiles
        updated.hidesDock = configuration.hidesDock
        surfaceVisibilityTask?.cancel()
        surfaceVisibilityTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.recorder.updateSurfaceVisibility(
                    runID: run.id, configuration: updated
                )
                guard self.recordingRuns.isCurrent(run.id) else { return }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.recordingRuns.isCurrent(run.id) else { return }
                self.captureSetup.replaceConfiguration(previous)
                self.reportProblem(AppProblem.from(error, prefixFormat: "无法更新录制画面：%@", defaultSeverity: .info))
            }
        }
    }

    func restartCurrentRecording() {
        abandonCurrentRecording(restart: true)
    }

    func discardCurrentRecording() {
        abandonCurrentRecording(restart: false)
    }

    func elapsedRecordingTime(at date: Date) -> TimeInterval {
        guard let startedAt else { return 0 }
        let effectiveEnd = pauseStartedAt ?? date
        return max(effectiveEnd.timeIntervalSince(startedAt) - accumulatedPausedDuration, 0)
    }

    /// Choosing Edit is the only completion-card action that creates the
    /// editor. Media and the project already crossed the stop/save boundary.
    func editCompletedRecording(openingExport: Bool = false) {
        guard phase == .recordingComplete,
              !isResolvingCompletedRecording,
              !isExportingCompletedRecording,
              !AppDialogPresenter.isPresenting,
              currentSession != nil, recordingURL != nil else { return }
        let exportIntentStore = EditorSessionExportIntentStore.shared
        let exportSessionID = EditorSessionID(rawValue: editorSessionID)
        if WindowCoordinator.hasRecordingProjectEditor {
            let sessionURL = currentSession?.packageURL
            isResolvingCompletedRecording = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { isResolvingCompletedRecording = false }
                guard await WindowCoordinator.closeRecordingProjectEditorForReplacement(),
                      phase == .recordingComplete,
                      currentSession?.packageURL == sessionURL else { return }
                if openingExport {
                    exportIntentStore.requestFullProjectExport(for: exportSessionID)
                }
                recorderTransitionStage = .openingEditor
                phase = .editor
            }
            return
        }
        if openingExport {
            exportIntentStore.requestFullProjectExport(for: exportSessionID)
        }
        recorderTransitionStage = .openingEditor
        phase = .editor
    }

    /// 在录制完成卡片中直接按当前项目与默认导出目录导出成片，不打开编辑器窗口。
    func exportCompletedRecording() {
        guard phase == .recordingComplete,
              !isResolvingCompletedRecording,
              !isExportingCompletedRecording,
              !AppDialogPresenter.isPresenting,
              currentSession != nil,
              recordingURL != nil else { return }

        let sessionID = editorSessionID
        let projectSnapshot = project
        let wallpaperResolver = makeEditorWallpaperResolver()
        let mediaRequest = EditorMediaRequest(
            editorSessionID: EditorSessionID(rawValue: sessionID),
            source: EditorMediaInput(recordingURL),
            camera: EditorMediaInput(cameraRecordingURL),
            microphone: EditorMediaInput(microphoneRecordingURL),
            sourceSequence: projectSnapshot.timeline.sourceSequence,
            mediaManifest: projectSnapshot.media,
            pointerEvents: pointerEvents
        )
        let preparation = completedRecordingMediaPreparation
        exporter.resetResultForNewEditorSession()
        completedRecordingExportError = nil
        completedRecordingExportGeneration &+= 1
        let exportGeneration = completedRecordingExportGeneration
        isPreparingCompletedRecordingExport = true

        completedRecordingExportTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.completedRecordingExportGeneration == exportGeneration {
                    self.isPreparingCompletedRecordingExport = false
                    self.completedRecordingExportTask = nil
                }
            }
            do {
                let payload = try await preparation(mediaRequest)
                try Task.checkCancellation()
                guard self.phase == .recordingComplete,
                      self.editorSessionID == sessionID,
                      self.completedRecordingExportGeneration == exportGeneration,
                      self.currentSession != nil else { return }

                let preparedMedia = EditorPreparedMedia(
                    generation: 1,
                    request: mediaRequest,
                    payload: payload
                )
                let currentProject = self.project
                let outputURL = try EditorExportRequestBuilder.makeDefaultOutputURL(
                    for: currentProject,
                    preferredProjectName: currentProject.title,
                    outputKind: .video,
                    directoryURL: self.completedRecordingExportDirectoryProvider(),
                    sourceDisplaySize: preparedMedia.sourceDisplaySize
                )
                let stickerURLs = Dictionary(
                    uniqueKeysWithValues: Set(
                        currentProject.timeline.stickerClips.map(\.relativePath)
                    ).compactMap { relativePath in
                        wallpaperResolver.resolve(relativePath: relativePath).map {
                            (relativePath, $0)
                        }
                    }
                )
                let request = try EditorExportRequestBuilder.make(
                    editorSessionID: EditorSessionID(rawValue: sessionID),
                    mediaGeneration: preparedMedia.generation,
                    project: currentProject,
                    preparedMedia: preparedMedia,
                    wallpaperURL: wallpaperResolver.resolve(currentProject.canvas.backgroundSource),
                    stickerURLs: stickerURLs,
                    outputURL: outputURL,
                    outputKind: .video,
                    outputRange: nil
                )
                self.exporter.export(request: request)
            } catch is CancellationError {
                return
            } catch {
                guard self.phase == .recordingComplete,
                      self.editorSessionID == sessionID,
                      self.completedRecordingExportGeneration == exportGeneration else { return }
                self.completedRecordingExportError = appErrorDescription(error)
            }
        }
    }

    func cancelCompletedRecordingExport() {
        completedRecordingExportGeneration &+= 1
        completedRecordingExportTask?.cancel()
        completedRecordingExportTask = nil
        isPreparingCompletedRecordingExport = false
        if phase == .recordingComplete {
            exporter.cancelExport()
        }
    }

    /// 退出前中止完成卡导出必须等待准备任务和异步导出收尾彻底结束，
    /// 否则随后的持久化屏障会因 `isExportingCompletedRecording` 仍为真而阻止退出。
    func cancelCompletedRecordingExportAndWait() async {
        let preparationTask = completedRecordingExportTask
        cancelCompletedRecordingExport()
        await preparationTask?.value
        await exporter.cancelExportAndWait()
    }

    @discardableResult
    func saveCompletedRecording() async -> Bool {
        await persistCompletedRecording(resumingLiveInputs: true)
    }

    @discardableResult
    func renameCompletedRecording(to newTitle: String) -> Bool {
        guard phase == .recordingComplete,
              !isResolvingCompletedRecording,
              !isExportingCompletedRecording,
              !AppDialogPresenter.isPresenting else { return false }
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = String(trimmed.prefix(120))
        guard !normalized.isEmpty, normalized != project.title else { return false }
        let previousTitle = project.title
        project.title = normalized
        if isCurrentProjectSaved, let currentURL = currentSession?.packageURL {
            do {
                let newURL = try ProjectStore.renamePackage(at: currentURL, toTitle: normalized)
                if newURL != currentURL {
                    updateSessionPackageURL(to: newURL)
                }
            } catch {
                project.title = previousTitle
                appendCompletedRecordingError("重命名项目包失败：\(error.localizedDescription)")
                return false
            }
        }
        let snapshot = project
        Task { [weak self] in
            guard let self else { return }
            _ = try? await self.workspace.flush(snapshot)
        }
        return true
    }

    /// X, Escape, and the window-close command silently dismiss the completion
    /// card while preserving the auto-archived project in recent projects.
    func requestCloseCompletedRecording(relativeTo owner: NSWindow? = nil) async {
        _ = await persistCompletedRecording(resumingLiveInputs: true)
    }

    /// Called by the application delegate's terminate-later path. Flushes and
    /// preserves the completed take without prompting before quitting.
    func confirmCompletedRecordingForTermination(relativeTo owner: NSWindow? = nil) async -> Bool {
        await persistCompletedRecording(resumingLiveInputs: false)
    }

    /// Discards the completed take to Trash and immediately starts a new take
    /// with the same capture source and remembered target.
    @discardableResult
    func rerecordCompletedRecording() async -> Bool {
        guard phase == .recordingComplete,
              !isResolvingCompletedRecording,
              !isExportingCompletedRecording,
              !AppDialogPresenter.isPresenting else { return false }
        let source = project.capture.source
        guard await discardCompletedRecording(resumingLiveInputs: true) else { return false }
        guard phase == .setup else { return false }
        let generation = pendingRecordingRestartGeneration
        let expectedConfiguration = configuration
        isWaitingForRerecordCamera = configuration.recordsCamera && !cameraReadiness.permitsRecording
        defer {
            if pendingRecordingRestartGeneration == generation {
                isWaitingForRerecordCamera = false
            }
        }
        if isWaitingForRerecordCamera {
            installPreparationEscapeMonitors()
            defer {
                if pendingRecordingRestartGeneration == generation {
                    removePreparationEscapeMonitors()
                }
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(6))
            while phase == .setup && configuration == expectedConfiguration &&
                  pendingRecordingRestartGeneration == generation && !cameraReadiness.permitsRecording {
                guard !Task.isCancelled, ContinuousClock.now < deadline else {
                    reportProblem(.info(appLocalized("摄像头尚未就绪，已暂停重新录制，请确认画面后再开始。")))
                    return false
                }
                do { try await Task.sleep(for: .milliseconds(80)) }
                catch { return false }
            }
        }
        guard phase == .setup, pendingRecordingRestartGeneration == generation,
              configuration == expectedConfiguration else { return false }
        requestRecording(for: source)
        return true
    }

    func requestCloseProject(then completion: (@MainActor () -> Void)? = nil) {
        if phase == .recordingComplete {
            pendingPostCloseAction = nil
            Task { @MainActor [weak self] in
                await self?.requestCloseCompletedRecording()
            }
            return
        }
        guard phase == .editor else {
            pendingPostCloseAction = nil
            return
        }
        if exporter.isExporting || isMediaExchangeRunning {
            pendingPostCloseAction = nil
            reportProblem(.info(appLocalized("请先完成当前项目的打开、保存或导出操作。")))
            return
        }
        pendingPostCloseAction = completion
        guard currentSession != nil else {
            closeProject()
            return
        }
        if isCurrentProjectSaved {
            flushCurrentProjectAndClose()
            return
        }

        // A normal edited recording should already have been archived before
        // the editor opened. If that move failed (for example an unavailable
        // external folder), retry the configured destination rather than
        // making the user choose a location during close.
        if offersDiscardForUntouchedRecording,
           let session = currentSession,
           let destination = try? ProjectStore.automaticSaveDestination(
                for: project,
                session: session
           ) {
            saveCurrentProject(to: destination, closeAfterSave: true)
            return
        }

        let sessionURL = currentSession?.packageURL
        AppDialogPresenter.present(AppDialog(
            title: "关闭项目前要保存吗？",
            message: "保存为项目，方便继续编辑；也可以将这次录制移到废纸篓。",
            symbol: "folder", itemTitle: project.title,
            layout: .projectDecision,
            actions: [
                .init(id: "cancel", title: "取消", role: .cancel),
                .init(id: "delete", title: "移到废纸篓", role: .destructive),
                .init(id: "save", title: "保存项目…", role: .primary)
            ]
        )) { [weak self] response in
            guard let self, self.phase == .editor,
                  self.currentSession?.packageURL == sessionURL else { return }
            switch response.actionID {
            case "save":
                guard let destination = self.chooseProjectSaveDestination() else {
                    self.pendingPostCloseAction = nil
                    return
                }
                self.saveCurrentProject(to: destination, closeAfterSave: true)
            case "delete": self.deleteCurrentProjectAndClose()
            default: self.pendingPostCloseAction = nil
            }
        }
    }

    func saveCurrentProject() {
        if phase == .recordingComplete {
            Task { @MainActor [weak self] in
                await self?.saveCompletedRecording()
            }
            return
        }
        guard let destination = chooseProjectSaveDestination() else { return }
        saveCurrentProject(to: destination, closeAfterSave: false)
    }

    /// Title submission is an explicit save gesture. Bypass the autosave
    /// debounce so pressing Return means the new project name is already on
    /// disk when the field leaves edit mode.
    func flushCurrentProjectInPlace() {
        guard phase == .editor, currentSession != nil else { return }
        let snapshot = project
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await workspace.flush(snapshot)
            } catch {
                reportProblem(AppProblem.from(error, prefixFormat: "保存项目失败：%@"))
            }
        }
    }

    func closeProject(resumingLiveInputs: Bool = true) {
        guard currentSession == nil else {
            reportProblem(.blocking(appLocalized("项目正在保存或关闭中，请稍候再试。")))
            return
        }
        cancelPendingRecordingRestart()
        completedRecordingExportGeneration &+= 1
        completedRecordingExportTask?.cancel()
        completedRecordingExportTask = nil
        isPreparingCompletedRecordingExport = false
        completedRecordingExportError = nil
        captureSetup.stopPresentation()
        EditorStylePresetStore.rememberLastUsedStyle(from: project)
        let previousAudio = project.audio
        let previousExportSettings = project.exportSettings
        recoveryHeartbeatTask?.cancel()
        recoveryHeartbeatTask = nil
        recordingURL = nil
        cameraRecordingURL = nil
        microphoneRecordingURL = nil
        pointerEvents = []
        startedAt = nil
        isRecordingPaused = false
        pauseStartedAt = nil
        accumulatedPausedDuration = 0
        recorderTransitionStage = .idle
        offersDiscardForUntouchedRecording = false
        let nextRecordingBaseline = RecorderProject(
            capture: configuration,
            audio: previousAudio,
            exportSettings: previousExportSettings
        )
        // An explicit scene default includes crop. Implicit last-used styling
        // remains source-safe, matching the cold-launch choice.
        project = EditorStylePresetStore.applyingLastUsedStyle(to: nextRecordingBaseline)
        captureSetup.reset()
        if resumingLiveInputs { resumeLiveInputIndicatorsForSetup() }
        phase = .setup
        refreshRecentProjects()
        if let postCloseAction = pendingPostCloseAction {
            pendingPostCloseAction = nil
            DispatchQueue.main.async {
                postCloseAction()
            }
        }
    }

    func isProjectCurrentlyInUse(at packageURL: URL) -> Bool {
        let target = packageURL.standardizedFileURL.resolvingSymlinksInPath()
        if let current = currentSession?.packageURL.standardizedFileURL.resolvingSymlinksInPath(),
           current == target {
            return true
        }
        if let editorURL = WindowCoordinator.activeEditorModel?.currentSession?
            .packageURL.standardizedFileURL.resolvingSymlinksInPath(),
           editorURL == target {
            return true
        }
        return false
    }

    @discardableResult
    func renameProjectFromHistory(at packageURL: URL, to newTitle: String) throws -> URL {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return packageURL }
        let target = packageURL.standardizedFileURL.resolvingSymlinksInPath()

        if let activeEditor = WindowCoordinator.activeEditorModel,
           activeEditor.currentSession?.packageURL.standardizedFileURL.resolvingSymlinksInPath() == target {
            var updated = activeEditor.project
            updated.title = trimmed
            activeEditor.project = updated
            let renamedURL = try ProjectStore.renamePackage(at: packageURL, toTitle: trimmed)
            activeEditor.updateSessionPackageURL(to: renamedURL)
            activeEditor.flushCurrentProjectInPlace()
            refreshRecentProjects()
            return renamedURL
        }

        if currentSession?.packageURL.standardizedFileURL.resolvingSymlinksInPath() == target,
           phase == .recordingComplete {
            _ = renameCompletedRecording(to: trimmed)
            return currentSession?.packageURL ?? packageURL
        }

        try ProjectStore.updateProjectTitleOnDisk(at: packageURL, to: trimmed)
        let renamedURL = try ProjectStore.renamePackage(at: packageURL, toTitle: trimmed)
        refreshRecentProjects()
        return renamedURL
    }

    struct HistoryBatchTrashResult: Equatable, Sendable {
        let trashedCount: Int
        let skippedInUseCount: Int
        let failedCount: Int
    }

    func trashProjectFromHistory(at packageURL: URL) async throws {
        guard !isProjectCurrentlyInUse(at: packageURL) else {
            throw NSError(
                domain: "cn.laogou.macflow.project-history",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: appLocalized("该项目当前正在使用中，请先关闭后再删除。")]
            )
        }
        try await ProjectPackageDisposal.moveToTrash(packageURL)
        ProjectStore.forgetRecentProject(packageURL)
        refreshRecentProjects()
    }

    func trashProjectsFromHistory(_ packageURLs: [URL]) async -> HistoryBatchTrashResult {
        var trashed = 0
        var skippedInUse = 0
        var failed = 0
        for url in packageURLs {
            if isProjectCurrentlyInUse(at: url) {
                skippedInUse += 1
                continue
            }
            do {
                try await ProjectPackageDisposal.moveToTrash(url)
                ProjectStore.forgetRecentProject(url)
                trashed += 1
            } catch {
                failed += 1
            }
        }
        await ProjectHistoryThumbnailCache.shared.invalidateAllMemory()
        refreshRecentProjects()
        return HistoryBatchTrashResult(
            trashedCount: trashed,
            skippedInUseCount: skippedInUse,
            failedCount: failed
        )
    }

    /// Recording suspends camera preview and microphone metering. Returning
    /// to setup must restart them, otherwise the level bar stays dead until
    /// the user manually re-selects the microphone.
    func resumeLiveInputIndicatorsForSetup() {
        guard purpose == .recording, !isApplicationTerminationPending else { return }
        // start() is idempotent and refreshes the catalog immediately after an
        // editor-only suspension. This avoids retaining device observers while
        // editing without showing stale choices on return to setup.
        captureDeviceLifecycle.start()
        applySavedSystemAudioPreference()
        applySavedMicrophonePreferenceForSetup(clearingError: false)
        if configuration.recordsCamera,
           let cameraID = configuration.cameraDeviceID,
           let device = availableCameras.first(where: { $0.id == cameraID }) {
            selectCamera(device, clearingError: false)
        }
        if configuration.recordsMicrophone,
           microphoneMeterTask == nil,
           let microphoneID = configuration.microphoneDeviceID,
           let device = availableMicrophones.first(where: { $0.id == microphoneID }) {
            startMicrophoneMeter(device)
        }
    }

    func chooseWallpaperAsset() -> BackgroundSource? {
        guard let currentSession else {
            reportProblem(.info(appLocalized("请先完成一次真实录制，再把壁纸保存进项目。")))
            return nil
        }
        let panel = NSOpenPanel()
        panel.title = appLocalized("选择画布背景")
        panel.prompt = appLocalized("使用这个背景")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [
            .png, .jpeg, .heic, .tiff, .movie, .mpeg4Movie, .quickTimeMovie,
        ]
        guard panel.runModal() == .OK, let sourceURL = panel.url else { return nil }

        do {
            return try importBackgroundAsset(from: sourceURL, session: currentSession)
        } catch {
            reportProblem(AppProblem.from(error, defaultSeverity: purpose == .editing ? .info : .blocking))
            return nil
        }
    }

    func importWallpaperAsset(from sourceURL: URL) -> BackgroundSource? {
        guard let currentSession else {
            reportProblem(.info(appLocalized("请先完成一次真实录制，再把壁纸保存进项目。")))
            return nil
        }
        guard let type = UTType(filenameExtension: sourceURL.pathExtension),
              Self.supportedWallpaperTypes.contains(where: { type.conforms(to: $0) }) else {
            reportProblem(.info(appLocalized("不支持该文件格式，请选择 PNG、JPG、HEIC、TIFF、MP4 或 MOV。")))
            return nil
        }
        do {
            return try importBackgroundAsset(from: sourceURL, session: currentSession)
        } catch {
            reportProblem(AppProblem.from(error, defaultSeverity: purpose == .editing ? .info : .blocking))
            return nil
        }
    }

    func listCustomWallpaperAssets() -> [ProjectCustomWallpaperAsset] {
        guard let currentSession else { return [] }
        return ProjectStore.listCustomWallpapers(in: currentSession)
    }

    func removeCustomWallpaperAsset(relativePath: String) throws {
        guard let currentSession else {
            throw ProjectAssetTransferError.unavailableProject
        }
        try ProjectStore.removeCustomWallpaper(
            relativePath: relativePath,
            session: currentSession
        )
    }

    private static let supportedWallpaperTypes: [UTType] = [
        .png, .jpeg, .heic, .tiff, .movie, .mpeg4Movie, .quickTimeMovie,
    ]

    func chooseOverlayImageAsset() -> (relativePath: String, url: URL)? {
        guard let currentSession else {
            reportProblem(.info(appLocalized("请先打开一个可编辑项目。")))
            return nil
        }
        let panel = NSOpenPanel()
        panel.title = appLocalized("选择贴图")
        panel.prompt = appLocalized("添加")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        guard panel.runModal() == .OK, let sourceURL = panel.url else { return nil }
        do {
            return try ProjectStore.importOverlayImage(
                from: sourceURL,
                session: currentSession
            )
        } catch {
            reportProblem(AppProblem.from(error, defaultSeverity: purpose == .editing ? .info : .blocking))
            return nil
        }
    }

    func importOverlayImageAsset(from sourceURL: URL) -> String? {
        guard let currentSession else {
            reportProblem(.info(appLocalized("请先打开一个可编辑项目。")))
            return nil
        }
        do {
            return try ProjectStore.importOverlayImage(
                from: sourceURL,
                session: currentSession
            ).relativePath
        } catch {
            reportProblem(AppProblem.from(error, defaultSeverity: purpose == .editing ? .info : .blocking))
            return nil
        }
    }

    func importOverlayImageFromPasteboard() -> (relativePath: String, url: URL)? {
        guard let currentSession else { return nil }
        let pasteboard = NSPasteboard.general
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL],
           let sourceURL = urls.first {
            do {
                return try ProjectStore.importOverlayImage(
                    from: sourceURL,
                    session: currentSession
                )
            } catch {
                reportProblem(AppProblem.from(error, defaultSeverity: purpose == .editing ? .info : .blocking))
                return nil
            }
        }
        guard let image = NSImage(pasteboard: pasteboard),
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            return nil
        }
        do {
            return try ProjectStore.importOverlayImage(
                data: png,
                fileExtension: "png",
                session: currentSession
            )
        } catch {
            reportProblem(AppProblem.from(error, defaultSeverity: purpose == .editing ? .info : .blocking))
            return nil
        }
    }

    /// 用户自己的桌面图片复制进项目以保证可移植；Apple 管理的系统
    /// 壁纸与屏保只保留本机引用，不把系统素材静默复制成项目资产。
    func importCurrentDesktopWallpaper() -> BackgroundSource? {
        guard let currentSession else {
            reportProblem(.info(appLocalized("请先完成一次真实录制，再把壁纸保存进项目。")))
            return nil
        }
        guard let screen = NSScreen.screens.first,
              let desktopURL = NSWorkspace.shared.desktopImageURL(for: screen),
              let sourceURL = SystemWallpaperLibrary.resolvedMediaURL(
                  forDesktopImageURL: desktopURL
              ) else {
            reportProblem(.info(appLocalized("无法读取当前桌面壁纸。")))
            return nil
        }
        guard FileManager.default.isReadableFile(atPath: sourceURL.path) else {
            reportProblem(.info(appLocalized("当前桌面资源不可读取。")))
            return nil
        }
        if SystemWallpaperLibrary.isAppleManagedMediaURL(sourceURL) {
            return SystemWallpaperLibrary.isVideoURL(sourceURL)
                ? .systemVideo(absolutePath: sourceURL.path)
                : .systemImage(absolutePath: sourceURL.path)
        }
        do {
            return try importBackgroundAsset(from: sourceURL, session: currentSession)
        } catch {
            reportProblem(AppProblem.from(error, defaultSeverity: purpose == .editing ? .info : .blocking))
            return nil
        }
    }

    private func importBackgroundAsset(
        from sourceURL: URL,
        session: RecordingSession
    ) throws -> BackgroundSource {
        if SystemWallpaperLibrary.isVideoURL(sourceURL) {
            let imported = try ProjectStore.importBackgroundVideo(
                from: sourceURL,
                session: session
            )
            return .projectVideo(relativePath: imported.relativePath)
        }
        let imported = try ProjectStore.importWallpaper(from: sourceURL, session: session)
        return .projectImage(relativePath: imported.relativePath)
    }

    /// SRC-001: copy the actual media files used by the current editor into a
    /// user-selected folder. This is intentionally not a rendered export: no
    /// timeline edits, scaling, color conversion or audio mixing are applied.
    func exportCurrentProjectSourceMedia() {
        guard phase == .editor,
              !EditorMenuBridge.shared.isCropModeActive,
              !isMediaExchangeRunning,
              let screen = recordingURL else { return }
        let panel = NSOpenPanel()
        panel.title = appLocalized("选择源文件导出文件夹")
        panel.prompt = appLocalized("导出到这里")
        panel.directoryURL = AppPreferences.exportDirectoryURL
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        let sources = ProjectSourceMediaFiles(
            screen: screen,
            camera: cameraRecordingURL,
            microphone: microphoneRecordingURL
        )
        let title = project.title
        isMediaExchangeRunning = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isMediaExchangeRunning = false }
            do {
                let folder = try await Task.detached(priority: .userInitiated) {
                    try ProjectMediaExchange.exportSources(
                        sources,
                        projectTitle: title,
                        into: destination
                    )
                }.value
                FinderReveal.select(folder)
            } catch {
                reportProblem(AppProblem.from(error, prefixFormat: "导出项目源文件失败：%@", defaultSeverity: .info))
            }
        }
    }

    /// SRC-003: replace only the camera source with a file conformed/aligned in
    /// an external editor. Screen, microphone, cuts and effects remain exactly
    /// where they are; the new camera declares its own time zero.
    func importCameraReplacement() {
        guard phase == .editor,
              !EditorMenuBridge.shared.isCropModeActive,
              !isMediaExchangeRunning,
              !exporter.isExporting,
              let session = currentSession,
              project.media?.camera != nil else { return }
        guard let camera = chooseAlignedMediaFile(
            title: "选择替换用摄像头文件",
            prompt: "替换摄像头",
            contentType: .movie,
            initialURL: cameraRecordingURL
        ) else { return }

        let sessionPath = session.packageURL.standardizedFileURL.path
        let sessionURL = editorSessionID
        isMediaExchangeRunning = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isMediaExchangeRunning = false }
            do {
                try await ProjectMediaExchange.inspectCameraReplacement(camera)
                let imported = try await Task.detached(priority: .userInitiated) {
                    try ProjectMediaExchange.importCameraReplacement(
                        camera: camera,
                        session: session
                    )
                }.value
                guard editorSessionID == sessionURL,
                      currentSession?.packageURL.standardizedFileURL.path == sessionPath,
                      var media = project.media else {
                    await ProjectPackageDisposal.removeIfPresent(imported.folderURL)
                    return
                }

                media.camera = ProjectMediaReference(
                    relativePath: imported.cameraRelativePath
                )
                var replacement = project
                replacement.media = media
                project = replacement
                cameraRecordingURL = imported.cameraURL
                editorContextRevision &+= 1
                _ = try await workspace.flush(replacement)
            } catch {
                reportProblem(AppProblem.from(error, prefixFormat: "替换摄像头文件失败：%@", defaultSeverity: .info))
            }
        }
    }

    func chooseAlignedMediaFile(
        title: String,
        prompt: String,
        contentType: UTType,
        initialURL: URL?
    ) -> URL? {
        let panel = NSOpenPanel()
        panel.title = appLocalized(title)
        panel.prompt = appLocalized(prompt)
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [contentType]
        panel.directoryURL = initialURL?.deletingLastPathComponent()
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Lets the user choose where saved projects land (另存为/保存后的项目包).
    func chooseProjectsFolder() {
        do {
            _ = try ProjectFolderSelection.choose()
        } catch {
            reportProblem(AppProblem.from(error, prefixFormat: "无法设置项目保存位置：%@"))
        }
    }

    func openProjectPicker() {
        let panel = NSOpenPanel()
        panel.title = String(format: appLocalized("打开 %@ 项目"), AppIdentity.displayName)
        panel.prompt = appLocalized("打开")
        panel.message = appLocalized("选择要继续编辑的项目")
        panel.directoryURL = ProjectStore.savedProjectsFolder
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedFileTypes = [ProjectPackageFormat.fileExtension]
        guard panel.runModal() == .OK, let selectedURL = panel.url else { return }
        let packageURL = selectedURL.standardizedFileURL
        requestOpenProject(at: packageURL)
    }

    func openMostRecentProject() {
        guard let url = recentProjects.first else { return }
        requestOpenProject(at: url)
    }

    func recoverMostRecentProject() {
        guard let url = recoverableProjects.first else { return }
        requestOpenProject(at: url)
    }

    func openScreenRecordingSettings() {
        openPrivacySettings(section: "Privacy_ScreenCapture")
    }

    func openCameraPrivacySettings() {
        openPrivacySettings(section: "Privacy_Camera")
    }

    func openMicrophonePrivacySettings() {
        openPrivacySettings(section: "Privacy_Microphone")
    }

    private func openPrivacySettings(section: String) {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?\(section)"
        ) else { return }
        NSWorkspace.shared.open(url)
    }

    func requestOpenProject(at packageURL: URL) {
        guard ProjectPackageFormat.recognizes(packageURL) else {
            reportProblem(.blocking(appLocalized("只能打开 MacFlow 项目。")))
            return
        }
        if WindowCoordinator.routeProjectOpen(at: packageURL, from: self) { return }
        if purpose == .editing, exporter.isExporting || isMediaExchangeRunning {
            reportProblem(.info(appLocalized("请先完成当前项目的打开、保存或导出操作。")))
            return
        }
        switch phase {
        case .setup:
            beginProjectOpen(at: packageURL, projectToFlush: nil)
        case .editor:
            let projectSnapshot = project
            beginProjectOpen(
                at: packageURL,
                projectToFlush: currentSession == nil ? nil : projectSnapshot
            )
        case .recordingComplete:
            // Finder, recent projects and menu commands must not replace a
            // take while its completion decision is still pending.
            WindowCoordinator.bringCurrentWindowFront()
        case .preparing, .recording, .finishing:
            reportProblem(.info(appLocalized("录制准备、录制或写入期间不能打开其他项目。请先结束当前操作。")))
        }
    }

    func openProject(at packageURL: URL) {
        requestOpenProject(at: packageURL)
    }

    func updateSessionPackageURL(to newURL: URL) {
        let updatedSession = RecordingSession(packageURL: newURL)
        workspace.activate(session: updatedSession, isSaved: workspace.isSaved)
        // Moving the package invalidates every absolute media URL captured by
        // the current editor generation. Resolve all project-owned tracks
        // against the new package before publishing the replacement context.
        // Otherwise a title edit rebuilds the preview with the old package
        // path and reports a missing screen recording even though it moved.
        relocateEditorMedia(for: project, to: updatedSession)
        refreshRecentProjects()
    }

    /// Rebinds immutable editor inputs after a project package move. Save As
    /// and in-place rename share this path so screen, camera, microphone and
    /// package-relative assets all switch generations together.
    func relocateEditorMedia(
        for project: RecorderProject,
        to session: RecordingSession
    ) {
        recordingURL = ProjectStore.resolve(
            relativePath: project.media?.screen.relativePath,
            session: session
        )
        cameraRecordingURL = ProjectStore.resolve(
            relativePath: project.media?.camera?.relativePath,
            session: session
        )
        microphoneRecordingURL = ProjectStore.resolve(
            relativePath: project.media?.microphone?.relativePath,
            session: session
        )
        editorContextRevision &+= 1
    }

    private func beginProjectOpen(
        at packageURL: URL,
        projectToFlush: RecorderProject?
    ) {
        guard projectOpenTask == nil else { return }
        recorderTransitionStage = .openingEditor
        phase = .finishing
        projectOpenTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { projectOpenTask = nil }

            if let projectToFlush {
                do {
                    guard try await workspace.flushAndInvalidate(projectToFlush) != nil else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    reportProblem(AppProblem.from(error, prefixFormat: "打开新项目前无法安全保存当前项目：%@"))
                    recorderTransitionStage = .idle
                    phase = .editor
                    return
                }
            }

            guard !Task.isCancelled else { return }
            suspendLiveInputIndicators()
            captureSetup.reset()
            let loader = Task.detached(priority: .userInitiated) {
                try ProjectOpenSnapshot.load(at: packageURL)
            }
            do {
                let loaded = try await withTaskCancellationHandler {
                    try await loader.value
                } onCancel: {
                    loader.cancel()
                }
                try Task.checkCancellation()
                try applyProjectOpenSnapshot(loaded)
                recorderTransitionStage = .idle
            } catch is CancellationError {
                return
            } catch {
                projectOpenLogger.error(
                    "project open failed url=\(packageURL.path, privacy: .private) error=\(String(reflecting: error), privacy: .public)"
                )
                reportProblem(AppProblem.from(error))
                resumeLiveInputIndicatorsForSetup()
                recorderTransitionStage = .idle
                phase = .setup
            }
        }
    }

    private func applyProjectOpenSnapshot(
        _ loaded: ProjectOpenSnapshot
    ) throws {
        ProjectStore.registerRecentProject(loaded.normalizedURL)
        workspace.activate(
            session: loaded.session,
            isSaved: loaded.isSaved
        )
        project = loaded.project
        offersDiscardForUntouchedRecording = false
        // REC-003: opening an old editing project must not silently switch the
        // next live recording back to its historical/missing codec.
        var nextCaptureConfiguration = loaded.project.capture
        nextCaptureConfiguration.captureCodec = captureSetup.configuration.captureCodec
        captureSetup.replaceConfiguration(nextCaptureConfiguration)
        recordingURL = loaded.recordingURL
        cameraRecordingURL = loaded.cameraRecordingURL
        microphoneRecordingURL = loaded.microphoneRecordingURL
        pointerEvents = loaded.pointerEvents
        if loaded.warnings.isEmpty {
            clearProblem()
        } else {
            reportProblem(.projectOpenedWithWarnings(loaded.warnings))
        }
        exporter.resetResultForNewEditorSession()
        editorSessionID = UUID()
        phase = .editor
        if loaded.wasInterrupted, recordingURL != nil {
            try ProjectStore.writeRecoveryManifest(
                state: "recovered",
                session: loaded.session,
                frameRate: loaded.project.capture.captureFrameRate,
                screenRelativePath: loaded.project.media?.screen.relativePath
                    ?? "media/screen-0001.mp4"
            )
        }
        refreshRecentProjects()
    }

    func refreshRecentProjects() {
        projectCatalogRefreshGeneration &+= 1
        let generation = projectCatalogRefreshGeneration
        projectCatalogRefreshTask?.cancel()
        let loader = Task.detached(priority: .utility) {
            ProjectCatalogSnapshot.load()
        }
        projectCatalogRefreshTask = Task { @MainActor [weak self] in
            guard let self else {
                loader.cancel()
                return
            }
            defer {
                if projectCatalogRefreshGeneration == generation {
                    projectCatalogRefreshTask = nil
                }
            }
            let snapshot = await withTaskCancellationHandler {
                await loader.value
            } onCancel: {
                loader.cancel()
            }
            guard !Task.isCancelled,
                  projectCatalogRefreshGeneration == generation else { return }
            recentProjects = snapshot.recent
            recentProjectSummaries = snapshot.recentSummaries
            latestRecentProjectSummary = snapshot.latestSummary
            recoverableProjects = snapshot.recoverable
        }
    }

    func selectCaptureSource(_ source: CaptureSource) {
        cancelPendingRecordingRestart()
        guard phase == .setup else { return }
        cancelQuickRecordingCountdown()
        RecorderPopoverPresenter.shared.dismiss()
        guard hasRequiredRecordingPermissions else {
            captureSetup.stopPresentation()
            beginRequiredPermissionOnboardingIfNeeded()
            return
        }
        captureSetup.selectSource(source)
    }

    func cancelCurrentCaptureSelection() {
        guard phase == .setup else { return }
        RecorderPopoverPresenter.shared.dismiss()
        captureSetup.cancelCurrentSelection()
    }

    func refreshCaptureReadiness() {
        refreshRequiredRecordingPermissions()
    }

    func refreshRequiredRecordingPermissions() {
        captureSetup.refreshReadiness()
        let accessibilityGranted = AXIsProcessTrusted()
        if hasAccessibilityPermission != accessibilityGranted {
            hasAccessibilityPermission = accessibilityGranted
        }

        if !captureReadiness.hasScreenRecordingPermission {
            hasVerifiedScreenRecordingPermission = false
            setRequiredPermissionOnboardingCompleted(false)
        }
        if !hasAccessibilityPermission {
            setRequiredPermissionOnboardingCompleted(false)
        }
        if showsRequiredPermissionGate {
            captureSetup.stopPresentation()
            WindowCoordinator.endCaptureSourceSelection(restoringRecorder: false)
        }
        if hasRequiredRecordingPermissions,
           lastProblem?.isPermissionRelated == true {
            clearProblem()
        }
    }

    func beginRequiredPermissionOnboardingIfNeeded() {
        refreshRequiredRecordingPermissions()
        guard showsRequiredPermissionGate else { return }
        captureSetup.stopPresentation()
        WindowCoordinator.endCaptureSourceSelection(restoringRecorder: false)
    }

    func resumeRequiredPermissionOnboardingAfterActivation() {
        refreshRequiredRecordingPermissions()
        guard showsRequiredPermissionGate else { return }
        Task { @MainActor [weak self] in
            await self?.verifyRequiredRecordingPermissions()
        }
    }

    /// Refreshes both required permissions without showing another prompt or
    /// modal. The first-run page owns cadence; returning from System Settings
    /// and its one-second idle loop both converge on this same verification.
    func verifyRequiredRecordingPermissions() async {
        guard phase == .setup, !isCheckingRequiredPermissions else { return }
        captureSetup.refreshReadiness()
        let accessibilityGranted = AXIsProcessTrusted()
        if hasAccessibilityPermission != accessibilityGranted {
            hasAccessibilityPermission = accessibilityGranted
        }

        guard captureReadiness.hasScreenRecordingPermission else {
            hasVerifiedScreenRecordingPermission = false
            setRequiredPermissionOnboardingCompleted(false)
            return
        }

        guard !hasVerifiedScreenRecordingPermission else { return }
        isCheckingRequiredPermissions = true
        defer { isCheckingRequiredPermissions = false }
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )
            hasVerifiedScreenRecordingPermission = true
        } catch {
            hasVerifiedScreenRecordingPermission = false
            setRequiredPermissionOnboardingCompleted(false)
        }
    }

    func openRequiredPermissionSettings(
        _ permission: RequiredRecordingPermissionKind
    ) {
        guard phase == .setup else { return }
        clearProblem()
        captureSetup.stopPresentation()
        WindowCoordinator.endCaptureSourceSelection(restoringRecorder: false)
        // This button has one job: open the exact settings page. Calling the
        // TCC request API here as well presents a second native alert over
        // System Settings and leaves two competing authorization paths.
        openPrivacySettings(section: permission.settingsSection)
        WindowCoordinator.showPermissionDragAssistant(for: permission)
    }

    func finishRequiredPermissionOnboarding() {
        guard phase == .setup, hasRequiredRecordingPermissions else { return }
        setRequiredPermissionOnboardingCompleted(true)
        WindowCoordinator.dismissPermissionDragAssistant()
    }

    private func setRequiredPermissionOnboardingCompleted(_ completed: Bool) {
        guard hasCompletedRequiredPermissionOnboarding != completed else { return }
        hasCompletedRequiredPermissionOnboarding = completed
        UserDefaults.standard.set(
            completed,
            forKey: "permissions.required-onboarding-completed"
        )
    }

    func refreshCaptureDevicesInBackground() {
        captureCatalogTask?.cancel()
        captureCatalogTask = Task { @MainActor [weak self] in
            let snapshot = await CaptureDeviceCatalog.snapshotForUI()
            guard !Task.isCancelled, let self else { return }
            self.applyCaptureDeviceCatalog(snapshot)
        }
    }

    // The recording-plan boundary keeps its synchronous identity validation.
    // Toolbar presentation and connection notifications use the async path.
    func refreshCaptureDevices() {
        captureCatalogTask?.cancel()
        applyCaptureDeviceCatalog(CaptureDeviceCatalog.Snapshot(
            screenDevices: CaptureDeviceCatalog.screenDevices(),
            cameras: CaptureDeviceCatalog.videoDevices(),
            microphones: CaptureDeviceCatalog.audioDevices()
        ))
    }

    private func applyCaptureDeviceCatalog(_ snapshot: CaptureDeviceCatalog.Snapshot) {
        let screenDevices = snapshot.screenDevices
        let cameras = snapshot.cameras
        let microphones = snapshot.microphones
        if availableCameras != cameras { availableCameras = cameras }
        if availableMicrophones != microphones { availableMicrophones = microphones }
        if captureSetup.updateScreenDevices(screenDevices) != nil {
            let operation = captureDeviceLifecycle.begin(.screenDevice)
            Task { @MainActor [weak self, recorder = deviceRecorder] in
                guard self?.captureDeviceLifecycle.isCurrent(operation) == true else { return }
                await recorder.releaseDisconnectedDevice()
            }
        }

        if configuration.recordsCamera,
           !availableCameras.contains(where: { $0.id == configuration.cameraDeviceID }) {
            let operation = captureDeviceLifecycle.begin(.camera)
            let disconnectedDeviceName = configuration.cameraDeviceName ?? "摄像头"
            let disconnectedDeviceID = configuration.cameraDeviceID
            cameraPreviewTask?.cancel()
            cameraPreviewTask = nil
            cameraRuntimeFormat = nil
            availableCameraResolutions = []
            _ = captureSetup.clearCamera(ifMatching: disconnectedDeviceID)
            if phase == .setup || phase == .preparing || phase == .recording {
                cameraPreviewController.showDisconnected(
                    deviceName: disconnectedDeviceName
                )
            }
            Task { @MainActor [weak self, recorder = cameraRecorder] in
                guard self?.captureDeviceLifecycle.isCurrent(operation) == true else { return }
                await recorder.releaseDisconnectedDevice()
            }
        }
        if configuration.recordsMicrophone,
           !availableMicrophones.contains(where: { $0.id == configuration.microphoneDeviceID }) {
            let operation = captureDeviceLifecycle.begin(.microphone)
            let disconnectedDeviceID = configuration.microphoneDeviceID
            microphoneMeterTask?.cancel()
            microphoneMeterTask = nil
            _ = captureSetup.clearMicrophone(ifMatching: disconnectedDeviceID)
            microphoneInputLevel.update(0)
            Task { @MainActor [weak self, recorder = microphoneRecorder] in
                guard self?.captureDeviceLifecycle.isCurrent(operation) == true else { return }
                await recorder.releaseDisconnectedDevice()
            }
        }

        restorePreferredCaptureDevicesIfAvailable()
        if phase == .setup,
           configuration.recordsCamera,
           let cameraID = configuration.cameraDeviceID,
           availableCameras.contains(where: { $0.id == cameraID }) {
            refreshAvailableCameraResolutions(deviceUniqueID: cameraID)
        } else if !configuration.recordsCamera, !availableCameraResolutions.isEmpty {
            availableCameraResolutions = []
        }
    }

    func selectCamera(_ device: CaptureDeviceInfo?) {
        selectCamera(device, clearingError: true)
    }

    private func selectCamera(_ device: CaptureDeviceInfo?, clearingError: Bool) {
        cancelPendingRecordingRestart()
        let operation = captureDeviceLifecycle.begin(.camera)
        cameraPreviewTask?.cancel()
        cameraPreviewTask = nil
        captureSetup.setCamera(device)
        cameraRuntimeFormat = nil
        refreshAvailableCameraResolutions(deviceUniqueID: device?.id)
        saveCameraPreference(device)
        if clearingError { clearProblem() }
        if let device {
            startCameraPreview(device, operation: operation)
        } else {
            cameraRecorder.onRuntimeFormatChange = nil
            cameraPreviewController.hide()
            Task { @MainActor [weak self, recorder = cameraRecorder] in
                guard self?.captureDeviceLifecycle.isCurrent(operation) == true else { return }
                await recorder.stopPreview()
            }
        }
    }

    func selectCameraCaptureResolution(_ resolution: CameraCaptureResolution?) {
        guard phase == .setup,
              let deviceID = configuration.cameraDeviceID,
              let device = availableCameras.first(where: { $0.id == deviceID }) else { return }
        cancelPendingRecordingRestart()
        let operation = captureDeviceLifecycle.begin(.camera)
        cameraPreviewTask?.cancel()
        cameraPreviewTask = nil
        captureSetup.setCameraCaptureResolution(resolution)
        cameraRuntimeFormat = nil
        clearProblem()
        startCameraPreview(device, operation: operation)
    }

    func selectMicrophone(_ device: CaptureDeviceInfo?) {
        selectMicrophone(device, clearingError: true)
    }

    private func selectMicrophone(_ device: CaptureDeviceInfo?, clearingError: Bool) {
        let operation = captureDeviceLifecycle.begin(.microphone)
        microphoneMeterTask?.cancel()
        microphoneMeterTask = nil
        microphoneInputLevel.update(0)
        captureSetup.setMicrophone(device)
        saveMicrophonePreference(device)
        if clearingError { clearProblem() }
        if let device {
            startMicrophoneMeter(device, operation: operation)
        } else {
            Task { @MainActor [weak self, recorder = microphoneRecorder] in
                guard self?.captureDeviceLifecycle.isCurrent(operation) == true else { return }
                await recorder.stopMonitoring()
            }
        }
    }

    /// One preference drives the recorder bar, Settings and the status menu.
    /// While editing, changing it only affects the next recording and never
    /// starts a microphone session behind the editor.
    func setDefaultMicrophoneRecordingEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(
            enabled,
            forKey: CaptureDevicePreferenceKey.microphoneEnabled
        )
        guard phase == .setup else { return }
        applySavedMicrophonePreferenceForSetup()
    }

    func setDefaultSystemAudioRecordingEnabled(
        _ enabled: Bool,
        scope: SystemAudioScope? = nil
    ) {
        let defaults = UserDefaults.standard
        defaults.set(
            enabled,
            forKey: CaptureDevicePreferenceKey.systemAudioEnabled
        )
        if let scope {
            AppPreferences.rememberDefaultSystemAudioScope(scope)
        }
        // System-audio selection owns no idle capture graph, so it is safe to
        // keep the setup snapshot current even while the editor is visible.
        guard phase == .setup || phase == .editor else { return }
        let activeScope: SystemAudioScope? = scope.map { requested in
            requested == .selectedApplication
                && (configuration.source != .window
                    || configuration.selectedApplicationBundleIdentifier == nil)
                ? .all : requested
        }
        captureSetup.setSystemAudio(enabled: enabled, scope: activeScope)
    }

    func applySavedSystemAudioPreference() {
        let preferredScope = AppPreferences.defaultSystemAudioScope
        let activeScope = preferredScope == .selectedApplication
            && (configuration.source != .window
                || configuration.selectedApplicationBundleIdentifier == nil)
            ? SystemAudioScope.all : preferredScope
        captureSetup.setSystemAudio(
            enabled: AppPreferences.isDefaultSystemAudioRecordingEnabled,
            scope: activeScope
        )
    }

    private func applySavedMicrophonePreferenceForSetup(clearingError: Bool = true) {
        let enabled = AppPreferences.isDefaultMicrophoneRecordingEnabled
        guard enabled else {
            if configuration.recordsMicrophone {
                selectMicrophone(nil, clearingError: clearingError)
            }
            return
        }
        if configuration.recordsMicrophone,
           let selectedID = configuration.microphoneDeviceID,
           availableMicrophones.contains(where: { $0.id == selectedID }) {
            return
        }
        let preferredID = UserDefaults.standard.string(
            forKey: CaptureDevicePreferenceKey.microphoneID
        )
        let device = preferredID.flatMap { preferredID in
            availableMicrophones.first(where: { $0.id == preferredID })
        } ?? availableMicrophones.first
        guard let device else { return }
        selectMicrophone(device, clearingError: clearingError)
    }

    func restorePreferredCaptureDevicesIfAvailable() {
        guard phase.allowsAutomaticLiveInputRestoration else { return }
        // Device restoration also runs after project-open failures. Keep that
        // pending notice until the user acknowledges it or chooses a device.
        let defaults = UserDefaults.standard
        if !configuration.recordsCamera,
           defaults.bool(forKey: CaptureDevicePreferenceKey.cameraEnabled),
           let preferredID = defaults.string(forKey: CaptureDevicePreferenceKey.cameraID),
           let device = availableCameras.first(where: { $0.id == preferredID }) {
            selectCamera(device, clearingError: false)
        }
        if !configuration.recordsMicrophone,
           defaults.bool(forKey: CaptureDevicePreferenceKey.microphoneEnabled) {
            let preferredID = defaults.string(
                forKey: CaptureDevicePreferenceKey.microphoneID
            )
            let device = preferredID.flatMap { preferredID in
                availableMicrophones.first(where: { $0.id == preferredID })
            } ?? availableMicrophones.first
            if let device { selectMicrophone(device, clearingError: false) }
        }
    }

    func saveCameraPreference(_ device: CaptureDeviceInfo?) {
        let defaults = UserDefaults.standard
        defaults.set(device != nil, forKey: CaptureDevicePreferenceKey.cameraEnabled)
        if let device {
            defaults.set(device.id, forKey: CaptureDevicePreferenceKey.cameraID)
            defaults.set(device.name, forKey: CaptureDevicePreferenceKey.cameraName)
        } else {
            defaults.removeObject(forKey: CaptureDevicePreferenceKey.cameraID)
            defaults.removeObject(forKey: CaptureDevicePreferenceKey.cameraName)
        }
    }

    func saveMicrophonePreference(_ device: CaptureDeviceInfo?) {
        let defaults = UserDefaults.standard
        defaults.set(device != nil, forKey: CaptureDevicePreferenceKey.microphoneEnabled)
        if let device {
            defaults.set(device.id, forKey: CaptureDevicePreferenceKey.microphoneID)
            defaults.set(device.name, forKey: CaptureDevicePreferenceKey.microphoneName)
        }
    }

    private func refreshAvailableCameraResolutions(deviceUniqueID: String?) {
        cameraResolutionTask?.cancel()
        cameraResolutionTask = nil
        if cameraResolutionDeviceID != deviceUniqueID {
            cameraResolutionDeviceID = deviceUniqueID
            availableCameraResolutions = []
        }
        guard let deviceUniqueID else { return }
        cameraResolutionTask = Task { @MainActor [weak self] in
            let resolutions = await CaptureDeviceCatalog.resolutionsForUI(deviceUniqueID: deviceUniqueID)
            guard !Task.isCancelled, let self,
                  self.configuration.recordsCamera,
                  self.configuration.cameraDeviceID == deviceUniqueID else { return }
            if self.availableCameraResolutions != resolutions {
                self.availableCameraResolutions = resolutions
            }
        }
    }
}
