import AppKit
import RecorderCore
import SwiftUI

extension ExportWorkbench {
    func startExport() {
        guard commitOutputNameEditing() else { return }
        requestErrorMessage = nil
        _ = editorStore.prepareForExternalAction(.export)
        guard let preparedMedia = mediaSession.prepared else {
            requestErrorMessage = mediaSession.errorMessage ?? appLocalized("导出素材尚未准备完成。")
            return
        }
        do {
            let project = editorStore.project
            guard let outputURL = selectedOutputURL else {
                requestErrorMessage = appLocalized("请先选择导出保存位置。")
                return
            }
            let request = try EditorExportRequestBuilder.make(
                editorSessionID: editorStore.sessionID,
                mediaGeneration: preparedMedia.generation,
                project: project,
                preparedMedia: preparedMedia,
                wallpaperURL: wallpaperURLResolver(project.canvas.backgroundSource),
                stickerURLs: Dictionary(
                    uniqueKeysWithValues: Set(
                        project.timeline.stickerClips.map(\.relativePath)
                    ).compactMap { relativePath in
                        projectAssetURLResolver(relativePath).map {
                            (relativePath, $0)
                        }
                    }
                ),
                outputURL: outputURL,
                outputKind: selectedOutputKind,
                outputRange: exportScope.outputRange
            )
            exporter.export(request: request)
        } catch {
            requestErrorMessage = error.localizedDescription
        }
    }

    func prepareSuggestedOutputURLIfNeeded() {
        guard selectedOutputURL == nil else { return }
        refreshSuggestedOutputURL()
    }

    func refreshAutomaticOutputNameIfNeeded() {
        guard customOutputBaseName == nil,
              !isEditingOutputName,
              !exporter.isExporting else { return }
        refreshSuggestedOutputURL()
    }

    func refreshSuggestedOutputURL() {
        do {
            let directory = outputDirectoryURL ?? AppPreferences.exportDirectoryURL
            if let customOutputBaseName {
                selectedOutputURL = try EditorExportRequestBuilder.makeOutputURL(
                    in: directory,
                    baseName: customOutputBaseName,
                    outputKind: selectedOutputKind
                )
            } else {
                selectedOutputURL = try EditorExportRequestBuilder.makeDefaultOutputURL(
                    for: editorStore.project,
                    preferredProjectName: suggestedProjectName,
                    outputKind: selectedOutputKind,
                    directoryURL: directory,
                    sourceDisplaySize: mediaSession.sourceDisplaySize
                )
            }
            requestErrorMessage = nil
        } catch {
            selectedOutputURL = nil
            requestErrorMessage = error.localizedDescription
        }
    }

    func beginOutputNameEditing() {
        outputNameDraft = selectedOutputURL?.deletingPathExtension().lastPathComponent
            ?? projectDisplayName
        outputNameAtEditingStart = outputNameDraft
        outputNameError = nil
        isEditingOutputName = true
        outputNameFocused = true
        DispatchQueue.main.async {
            if isEditingOutputName, !outputNameFocused {
                outputNameFocused = true
            }
        }
    }

    @discardableResult
    func commitOutputNameEditing() -> Bool {
        guard isEditingOutputName else { return true }
        if let error = outputFileNameValidationError(outputNameDraft) {
            outputNameError = error
            outputNameFocused = true
            return false
        }
        let baseName = normalizedOutputFileName(outputNameDraft)
        if baseName != outputNameAtEditingStart {
            customOutputBaseName = baseName
            refreshSuggestedOutputURL()
        }
        guard selectedOutputURL != nil else { return false }
        isEditingOutputName = false
        outputNameFocused = false
        outputNameError = nil
        return true
    }

    func commitOutputNameEditingFromBlur() {
        guard isEditingOutputName else { return }
        if outputFileNameValidationError(outputNameDraft) == nil {
            _ = commitOutputNameEditing()
        } else {
            cancelOutputNameEditing()
        }
    }

    func cancelOutputNameEditing() {
        isEditingOutputName = false
        outputNameFocused = false
        outputNameError = nil
    }

    func installOutputNameMouseMonitor() {
        guard outputNameMouseMonitor == nil else { return }
        outputNameMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { event in
            guard isEditingOutputName else { return event }
            if let eventWindow = event.window,
               eventWindow.level.rawValue >= NSWindow.Level.popUpMenu.rawValue {
                return event
            }
            if outputNameInputRegion.contains(event) {
                return event
            }
            if let window = event.window,
               EditorTextInputHitTesting.targetsTextInput(at: event.locationInWindow, in: window) {
                return event
            }
            if let textView = event.window?.firstResponder as? NSTextView,
               textView.isEditable {
                event.window?.makeFirstResponder(nil)
            }
            DispatchQueue.main.async {
                commitOutputNameEditingFromBlur()
            }
            return event
        }
    }

    func removeOutputNameMouseMonitor() {
        if let monitor = outputNameMouseMonitor {
            NSEvent.removeMonitor(monitor)
            outputNameMouseMonitor = nil
        }
    }

    func normalizedOutputFileName(_ text: String) -> String {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // The extension is displayed separately and follows the output kind.
        for ext in [ExportOutputKind.video.fileExtension, ExportOutputKind.audio.fileExtension] {
            if name.lowercased().hasSuffix("." + ext.lowercased()) {
                name.removeLast(ext.count + 1)
                break
            }
        }
        return name.trimmingCharacters(in: .whitespaces)
    }

    func outputFileNameValidationError(_ text: String) -> String? {
        let name = normalizedOutputFileName(text)
        if name.isEmpty { return "请输入文件名。" }
        if name == "." || name == ".." { return "文件名不能是 . 或 ..。" }
        let forbidden = CharacterSet(charactersIn: "/:")
            .union(.newlines)
            .union(.controlCharacters)
        if name.rangeOfCharacter(from: forbidden) != nil {
            return "文件名不能包含 /、: 或换行。"
        }
        return nil
    }

    func chooseOutputLocation() {
        guard commitOutputNameEditing() else { return }
        let panel = NSOpenPanel()
        panel.title = appLocalized("选择导出文件夹")
        panel.prompt = appLocalized("选择")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = selectedOutputURL?.deletingLastPathComponent()
            ?? outputDirectoryURL
            ?? AppPreferences.exportDirectoryURL
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        outputDirectoryURL = directory
        AppPreferences.rememberExportDirectory(directory)
        refreshSuggestedOutputURL()
    }

    var suggestedProjectName: String {
        exportScope.outputRange == nil
            ? projectDisplayName
            : "\(projectDisplayName)-\(appLocalized("选区"))"
    }

    var exportActionTitle: String {
        if exportScope.outputRange == nil {
            return appLocalized(selectedOutputKind == .video ? "开始导出视频" : "开始导出音频")
        }
        return appLocalized(selectedOutputKind == .video ? "开始导出选区视频" : "开始导出选区音频")
    }

    func exportRangeSummary(_ range: MediaTimeRange) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(format: appLocalized("已选择 %d 个主片段"), exportScope.selectedSegmentCount))
                .font(.appUI(size: 12, weight: .medium))
            Text(
                String(format: appLocalized("%@ – %@  ·  时长 %@"),
                       Self.exportTimecode(range.start), Self.exportTimecode(range.end), Self.exportTimecode(range.duration))
            )
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(appLocalized("选区导出"))
        .accessibilityValue(
            String(format: appLocalized("%d 个片段，从 %@ 到 %@"),
                   exportScope.selectedSegmentCount, Self.exportTimecode(range.start), Self.exportTimecode(range.end))
        )
    }

    static func exportTimecode(_ time: TimeInterval) -> String {
        let safe = max(time.isFinite ? time : 0, 0)
        let minutes = Int(safe) / 60
        let seconds = safe - TimeInterval(minutes * 60)
        return String(format: "%d:%05.2f", minutes, seconds)
    }

    func resolutionDetail(_ resolution: CanvasResolution) -> String {
        switch resolution {
        case .source: appLocalized("跟随素材")
        case .fullHD: appLocalized("轻量高清")
        case .quadHD: appLocalized("细节优先")
        case .ultraHD: appLocalized("超清输出")
        }
    }}
