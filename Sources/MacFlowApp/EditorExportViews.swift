import AppKit
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

struct EditorExportEstimate: Equatable, Sendable {
    let outputDuration: TimeInterval
    let byteCount: Int64

    static func make(
        mediaPlan: ProjectTimelineMediaPlan,
        sourceDisplaySize: CGSize,
        sourceVideoBitrate: Double? = nil,
        project: RecorderProject,
        outputKind: ExportOutputKind,
        includesAudio: Bool,
        outputRange: MediaTimeRange? = nil
    ) -> EditorExportEstimate? {
        let outputDuration = outputRange?.duration ?? mediaPlan.outputDuration
        guard outputDuration.isFinite,
              outputDuration > 0 else { return nil }
        let totalBitsPerSecond: Int
        switch outputKind {
        case .audio:
            guard includesAudio else { return nil }
            totalBitsPerSecond = ExportEncodingPolicy.audioBitrate
        case .video:
            guard sourceDisplaySize.width.isFinite,
                  sourceDisplaySize.height.isFinite,
                  sourceDisplaySize.width > 0,
                  sourceDisplaySize.height > 0 else { return nil }
            let sourceAspectRatio = Double(
                sourceDisplaySize.width / sourceDisplaySize.height
            )
            let crop = project.canvas.crop.clamped()
            let croppedSourceAspectRatio = sourceAspectRatio * crop.width / crop.height
            let settings = project.exportSettings
            let dimensions = project.canvas.pixelDimensions(
                resolution: settings.resolution,
                sourceAspectRatio: croppedSourceAspectRatio,
                sourcePixelSize: CanvasDimensions(
                    width: max(Int(sourceDisplaySize.width.rounded()), 2),
                    height: max(Int(sourceDisplaySize.height.rounded()), 2)
                )
            )
            let policyBitrate = ExportEncodingPolicy.videoBitrate(
                width: dimensions.width,
                height: dimensions.height,
                frameRate: settings.frameRate.rawValue
            )
            let estimatedVideoBitrate = if let sourceVideoBitrate,
                sourceVideoBitrate.isFinite,
                sourceVideoBitrate > 0 {
                min(policyBitrate, max(Int((sourceVideoBitrate * 1.25).rounded()), 12_000_000))
            } else {
                policyBitrate
            }
            totalBitsPerSecond = estimatedVideoBitrate + (includesAudio ? ExportEncodingPolicy.audioBitrate : 0)
        }
        let byteCount = Double(totalBitsPerSecond)
            * outputDuration / 8
        guard byteCount.isFinite,
              byteCount >= 0,
              byteCount <= Double(Int64.max) else { return nil }
        return EditorExportEstimate(
            outputDuration: outputDuration,
            byteCount: Int64(byteCount)
        )
    }
}

struct ExportWorkbench: View {
    let wallpaperURLResolver: EditorSessionContext.WallpaperURLResolver
    let projectAssetURLResolver: EditorSessionContext.ProjectAssetURLResolver
    let projectDisplayName: String
    let selectedPrimarySegmentIDs: Set<UUID>
    let onClose: () -> Void
    @State var prefersSelectedRange: Bool

    var selectionResolution: EditorExportSelectionResolution {
        guard let map = try? EditorPrimaryTimelinePresentation.timelineMap(
            fullSourceDuration: mediaSession.inventories.source.videoTimeRange?.duration ?? 0,
            project: editorStore.project
        ) else { return .empty }
        return EditorExportScope.selectionResolution(in: map.segments, ids: selectedPrimarySegmentIDs)
    }

    var selectedScope: EditorExportScope? {
        guard case let .contiguous(scope) = selectionResolution else { return nil }
        return scope
    }

    var exportScope: EditorExportScope {
        prefersSelectedRange ? (selectedScope ?? .fullProject) : .fullProject
    }
    @ObservedObject var exporter: VideoExporter
    @ObservedObject var editorStore: EditorStore
    @ObservedObject var mediaSession: EditorMediaSession
    @ObservedObject var playbackController: EditorPlaybackController
    @State var requestErrorMessage: String?
    @State var selectedOutputURL: URL?
    @State var customOutputBaseName: String?
    @State var outputDirectoryURL: URL?
    @State var isEditingOutputName = false
    @State var isHoveringOutputName = false
    @State var outputNameDraft = ""
    @State var outputNameAtEditingStart = ""
    @State var outputNameError: String?
    @FocusState var outputNameFocused: Bool
    @State var outputNameInputRegion = EditorTextInputRegion()
    @State var outputNameMouseMonitor: Any?
    @State var selectedOutputKind: ExportOutputKind = .video
    @State var didPrepareOutput = false

    init(
        wallpaperURLResolver: @escaping EditorSessionContext.WallpaperURLResolver,
        projectAssetURLResolver: @escaping EditorSessionContext.ProjectAssetURLResolver,
        projectDisplayName: String,
        exportScope: EditorExportScope = .fullProject,
        selectedPrimarySegmentIDs: Set<UUID> = [],
        onClose: @escaping () -> Void,
        exporter: VideoExporter,
        editorStore: EditorStore,
        mediaSession: EditorMediaSession,
        playbackController: EditorPlaybackController
    ) {
        self.wallpaperURLResolver = wallpaperURLResolver
        self.projectAssetURLResolver = projectAssetURLResolver
        self.projectDisplayName = projectDisplayName
        self.selectedPrimarySegmentIDs = selectedPrimarySegmentIDs
        self.onClose = onClose
        _prefersSelectedRange = State(initialValue: exportScope.outputRange != nil)
        self.exporter = exporter
        self.editorStore = editorStore
        self.mediaSession = mediaSession
        self.playbackController = playbackController
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Text(appLocalized(exportScope.outputRange == nil ? "导出作品" : "导出选区"))
                    .font(.appUI(size: 17, weight: .semibold))
                    .foregroundStyle(EditorTheme.primaryText)
                Spacer()
                Button { onClose() } label: { AppLineIcon(kind: .close, size: 12) }
                    .buttonStyle(.editorDismissIcon(size: 28))
                    .disabled(exporter.isExporting)
                    .help(appLocalized(exporter.isExporting ? "取消导出后可关闭" : "关闭导出面板"))
                    .accessibilityLabel(appLocalized("关闭导出面板"))
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)
            HStack(alignment: .top, spacing: 16) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        exportScopeChoices
                        exportDestination
                        exportOutputKindChoices
                        if selectedOutputKind == .video {
                            exportSpecChoices
                        } else {
                            Text("导出剪辑后的系统声音与麦克风混音。")
                                .font(.appUI(size: 12)).foregroundStyle(EditorTheme.secondaryText)
                                .padding(.leading, 4)
                        }
                    }
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.automatic)
                .frame(width: 380)
                exportPreviewSummary
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .background(EditorTheme.cardFill,
                                in: RoundedRectangle(cornerRadius: EditorInterfaceRadius.tile, style: .continuous))
            }
            .padding(.horizontal, 24).frame(height: exportContentHeight)
            exportFooter.padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 22)
        }
        .frame(width: 820)
        .background(EditorTheme.panelSurface)
        .appControlFocusAppearance()
        .animation(SpringMotion.quick, value: selectedOutputKind)
        .interactiveDismissDisabled(exporter.isExporting)
        .onExitCommand {
            guard !exporter.isExporting else { return }
            if isEditingOutputName {
                cancelOutputNameEditing()
            } else {
                onClose()
            }
        }
        .onAppear {
            guard !didPrepareOutput else { return }
            didPrepareOutput = true
            if !exporter.isExporting {
                exporter.resetResultForNewExportSelection()
            }
            selectedOutputKind = .preferred(AppPreferences.lastExportOutputKind, hasAudio: preparedMixHasAudio)
            prepareSuggestedOutputURLIfNeeded()
        }
        .onChange(of: selectedOutputURL) { _, _ in
            resetExportCompletionIfNeeded()
        }
        .onChange(of: editorStore.project.exportSettings) { _, _ in
            resetExportCompletionIfNeeded()
        }
        .onChange(of: editorStore.project.exportSettings) { _, _ in
            guard selectedOutputKind == .video,
                  customOutputBaseName == nil,
                  !exporter.isExporting else { return }
            refreshSuggestedOutputURL()
        }
        .onChange(of: exportScope) { _, _ in
            resetExportCompletionIfNeeded()
            refreshAutomaticOutputNameIfNeeded()
        }
        .onChange(of: preparedMixHasAudio) { _, hasAudio in
            if !exporter.isExporting {
                selectedOutputKind = .preferred(AppPreferences.lastExportOutputKind, hasAudio: hasAudio)
            }
        }
        .onChange(of: selectedOutputKind) { _, _ in
            guard !exporter.isExporting else { return }
            exporter.resetResultForNewExportSelection()
            refreshSuggestedOutputURL()
        }
        .onReceive(NotificationCenter.default.publisher(for: .appLanguageDidChange)) { _ in
            refreshAutomaticOutputNameIfNeeded()
        }
        .onChange(of: isEditingOutputName) { _, editing in
            if editing {
                installOutputNameMouseMonitor()
            } else {
                removeOutputNameMouseMonitor()
                refreshAutomaticOutputNameIfNeeded()
            }
        }
        .onDisappear {
            removeOutputNameMouseMonitor()
        }
    }

    var exportFooter: some View {
        Group {
            if let url = completedExportURL {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label { Text("导出完成").foregroundStyle(EditorTheme.primaryText) } icon: {
                            AppLineIcon(kind: .checkCircle, size: 18).foregroundStyle(EditorTheme.success)
                        }
                        .font(.appUI(size: 13, weight: .medium))
                        .fixedSize()

                        if let fileSize = exporter.lastExportFileSize {
                            Text("\(url.lastPathComponent) · " + String(
                                format: appLocalized("文件大小 · %@"),
                                ByteCountFormatter.string(
                                    fromByteCount: fileSize,
                                    countStyle: .file
                                )
                            ))
                            .font(.appUI(size: 11))
                            .foregroundStyle(EditorTheme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        } else {
                            Text(url.lastPathComponent)
                                .font(.appUI(size: 11))
                                .foregroundStyle(EditorTheme.secondaryText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: 16)

                    Button { FinderReveal.select(url) } label: {
                        Label { Text("在访达中显示") } icon: { AppLineIcon(kind: .folder, size: 16) }
                            .fixedSize()
                    }
                    .buttonStyle(.editorQuiet)
                    .accessibilityLabel(appLocalized("在访达中显示导出文件"))

                    Button { onClose() } label: {
                        Text("完成").frame(minWidth: 44)
                    }
                    .buttonStyle(EditorPrimaryPillButtonStyle())
                    .keyboardShortcut(.defaultAction)
                }
                .accessibilityElement(children: .contain)
                .transition(.opacity)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    if showsExportStatusRegion { exportStatusRegion }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            if let disabledExportReason {
                                Text(appLocalized(disabledExportReason)).foregroundStyle(.secondary)
                            } else if let outputEstimate {
                                Text(String(format: appLocalized("预计大小 · 最多约 %@"), ByteCountFormatter.string(fromByteCount: outputEstimate.byteCount, countStyle: .file)))
                                    .foregroundStyle(.secondary)
                            }
                            if mediaSession.prepared == nil, let message = mediaSession.errorMessage {
                                Text(message).foregroundStyle(.orange).lineLimit(2)
                            }
                        }.font(.appUI(size: 11))
                        Spacer(minLength: 12)
                        if !exporter.isExporting {
                            Button { onClose() } label: {
                                Text("取消").frame(minWidth: 44)
                            }.buttonStyle(.editorQuiet)
                        }
                        Button {
                            if exporter.isExporting { exporter.cancelExport() }
                            else { startExport() }
                        } label: {
                            Label {
                                Text(exporter.isExporting ? appLocalized("取消导出") : exportActionTitle)
                            } icon: {
                                AppLineIcon(kind: exporter.isExporting ? .stop : .share, size: 16)
                            }
                            // Balance the drawn icon's inset against the text edge.
                            .padding(.trailing, 1)
                        }
                        .buttonStyle(EditorPrimaryPillButtonStyle())
                        .disabled(!exporter.isExporting && !canStartExport)
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(SpringMotion.layout, value: completedExportURL != nil)
    }

    var completedExportURL: URL? {
        guard !exporter.isExporting, !isEditingOutputName,
              exporter.errorMessage == nil, requestErrorMessage == nil else { return nil }
        return exporter.lastExportURL
    }

    func resetExportCompletionIfNeeded() {
        guard !exporter.isExporting, exporter.lastExportURL != nil else { return }
        exporter.resetResultForNewExportSelection()
    }

    var exportContentHeight: CGFloat {
        let preferred: CGFloat = selectedOutputKind == .video
            ? (exportScope.outputRange == nil ? 480 : 504)
            : (exportScope.outputRange == nil ? 336 : 372)
        let screenHeight = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        return min(preferred, max(240, screenHeight - 160))
    }

    var disabledExportReason: String? {
        guard !exporter.isExporting else { return nil }
        if mediaSession.prepared == nil {
            return mediaSession.errorMessage == nil
                ? "预览素材准备完成后即可导出"
                : "请先解决上方的素材错误"
        }
        if isEditingOutputName, let error = outputFileNameValidationError(outputNameDraft) {
            return error
        }
        if selectedOutputURL == nil {
            return "请先选择保存位置"
        }
        if selectedOutputKind == .audio, !preparedMixHasAudio {
            return "当前剪辑没有可导出的声音"
        }
        return nil
    }

    var canStartExport: Bool {
        mediaSession.prepared != nil
            && selectedOutputURL != nil
            && (!isEditingOutputName || outputFileNameValidationError(outputNameDraft) == nil)
            && (selectedOutputKind == .video || preparedMixHasAudio)
    }

    var showsExportStatusRegion: Bool {
        exporter.isExporting
            || exporter.wasCancelled
            || exporter.errorMessage != nil
            || requestErrorMessage != nil
    }

    var selectedOutputDirectory: String? {
        guard let selectedOutputURL else { return nil }
        return (selectedOutputURL.deletingLastPathComponent().path as NSString)
            .abbreviatingWithTildeInPath
    }

    var outputEstimate: EditorExportEstimate? {
        return mediaSession.prepared.flatMap {
            EditorExportEstimate.make(
                mediaPlan: $0.plan,
                sourceDisplaySize: $0.sourceDisplaySize,
                sourceVideoBitrate: $0.inventories.source.estimatedDataRate,
                project: editorStore.project,
                outputKind: selectedOutputKind,
                includesAudio: preparedMixHasAudio,
                outputRange: exportScope.outputRange
            )
        }
    }

    var preparedMixHasAudio: Bool {
        guard let composition = mediaSession.prepared?.composition else { return false }
        return composition.systemAudioTrack != nil
            || composition.microphoneAudioTrack != nil
    }

    var frameRateBinding: Binding<OutputFrameRate> {
        Binding(
            get: { editorStore.project.exportSettings.frameRate },
            set: { frameRate in
                updateExportSettings(actionName: "调整导出帧率") {
                    $0.frameRate = frameRate
                }
            }
        )
    }

    var resolutionBinding: Binding<CanvasResolution> {
        Binding(
            get: { editorStore.project.exportSettings.resolution },
            set: { resolution in
                updateExportSettings(actionName: "调整导出分辨率") {
                    $0.resolution = resolution
                }
            }
        )
    }

    func updateExportSettings(
        actionName: String,
        _ update: (inout ExportSettings) -> Void
    ) {
        var settings = editorStore.project.exportSettings
        update(&settings)
        do {
            try editorStore.replaceExportSettings(
                with: settings,
                actionName: actionName
            )
            requestErrorMessage = nil
        } catch {
            requestErrorMessage = error.localizedDescription
        }
    }

}
