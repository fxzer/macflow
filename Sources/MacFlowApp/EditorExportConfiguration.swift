import AppKit
import RecorderCore
import SwiftUI

extension ExportWorkbench {
    var exportDestination: some View {
        VStack(alignment: .leading, spacing: 6) {
            exportCaption("文件")
            VStack(spacing: 2) {
                exportFileNameRow
                    .disabled(exporter.isExporting)
                Button { chooseOutputLocation() } label: {
                    HStack(spacing: 8) {
                        AppLineIcon(kind: .folder, size: 14)
                        Text(selectedOutputDirectory ?? appLocalized("选择保存位置"))
                            .font(.appUI(size: 12)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        AppLineIcon(kind: .chevron, size: 10)
                    }
                    .foregroundStyle(EditorTheme.secondaryText)
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(EditorToolbarPressButtonStyle(cornerRadius: EditorInterfaceRadius.control))
                .disabled(exporter.isExporting)
                .help(appLocalized("选择导出文件夹"))
                .accessibilityLabel(appLocalized("保存位置")).accessibilityValue(selectedOutputDirectory ?? appLocalized("尚未选择"))
            }
            .padding(4)
            .background(EditorTheme.cardFill,
                        in: RoundedRectangle(cornerRadius: EditorInterfaceRadius.tile, style: .continuous))
            if let outputNameError {
                Text(appLocalized(outputNameError))
                    .font(.appUI(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 4)
            }
        }
    }

    func exportCaption(_ key: String) -> some View {
        Text(appLocalized(key))
            .font(.appUI(size: 12, weight: .medium))
            .foregroundStyle(EditorTheme.tertiaryText)
            .padding(.leading, 4)
            .accessibilityAddTraits(.isHeader)
    }

    var exportFileNameRow: some View {
        HStack(spacing: 8) {
            ZStack(alignment: .leading) {
                if isEditingOutputName {
                    TextField("", text: $outputNameDraft)
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .tint(nil)
                        .font(.appUI(size: 13, weight: .medium))
                        .focused($outputNameFocused)
                        .onSubmit { _ = commitOutputNameEditing() }
                        .onExitCommand { cancelOutputNameEditing() }
                        .onChange(of: outputNameDraft) { _, _ in
                            outputNameError = nil
                        }
                        .onChange(of: outputNameFocused) { _, focused in
                            guard !focused, isEditingOutputName else { return }
                            commitOutputNameEditingFromBlur()
                        }
                        .accessibilityLabel(appLocalized("文件名"))
                } else {
                    Text(selectedOutputURL?.deletingPathExtension().lastPathComponent ?? projectDisplayName)
                        .font(.appUI(size: 13, weight: .medium))
                        .foregroundStyle(EditorTheme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 20, maxHeight: 20, alignment: .leading)

            Text("." + selectedOutputKind.fileExtension)
                .font(.appUI(size: 12))
                .foregroundStyle(EditorTheme.tertiaryText)
                .fixedSize()

            // 编辑态保留图标占位宽度，防止扩展名水平瞬移引发视觉抖动。
            AppLineIcon(kind: .pencil, size: 12)
                .foregroundStyle(EditorTheme.tertiaryText)
                .opacity(isEditingOutputName ? 0 : 1)
                .frame(width: 12, height: 12)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .contentShape(RoundedRectangle(cornerRadius: EditorInterfaceRadius.control, style: .continuous))
        .background(
            EditorTheme.chrome(
                isEditingOutputName
                    ? 0.06
                    : (isHoveringOutputName && !exporter.isExporting ? EditorStateWash.hover : 0)
            ),
            in: RoundedRectangle(cornerRadius: EditorInterfaceRadius.control, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: EditorInterfaceRadius.control, style: .continuous)
                .strokeBorder(
                    isEditingOutputName
                        ? EditorTheme.platinumAccent.opacity(0.45)
                        : EditorTheme.chrome(isHoveringOutputName && !exporter.isExporting ? 0.06 : 0),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
        }
        .background(EditorTextInputRegionAnchor(region: outputNameInputRegion))
        .onHover { isHoveringOutputName = $0 }
        .overlay {
            if !isEditingOutputName {
                Button { beginOutputNameEditing() } label: {
                    RoundedRectangle(cornerRadius: EditorInterfaceRadius.control, style: .continuous)
                        .fill(.clear)
                        .contentShape(RoundedRectangle(cornerRadius: EditorInterfaceRadius.control, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(appLocalized("更改文件名"))
                .accessibilityLabel(appLocalized("更改文件名"))
                .accessibilityValue(selectedOutputURL?.lastPathComponent ?? "\(projectDisplayName).\(selectedOutputKind.fileExtension)")
            }
        }
        .transaction { $0.animation = nil }
    }

    var exportPreviewSummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                EditorCanvasRestingCover(showsNote: false)
                if selectedOutputKind == .video {
                    CanvasPreview(
                        editorStore: editorStore, mediaSession: mediaSession,
                        playbackController: playbackController, renderProject: editorStore.project,
                        previewResolutionMode: .constant(.low), isCropping: false,
                        showsEditingControls: false,
                        cropDraft: .constant(editorStore.project.canvas.crop),
                        wallpaperURLResolver: wallpaperURLResolver,
                        projectAssetURLResolver: projectAssetURLResolver,
                        onCanvasFocused: {}, onError: { requestErrorMessage = $0 }
                    )
                    .allowsHitTesting(false).accessibilityHidden(true)
                } else {
                    VStack(spacing: 10) {
                        AppLineIcon(kind: .waveform, size: 38)
                        Text("M4A").font(.appUI(size: 12)).foregroundStyle(.secondary)
                    }.foregroundStyle(EditorTheme.platinumMuted)
                }
            }
            .frame(height: exportScope.outputRange == nil ? 190 : 160)
            .clipShape(RoundedRectangle(cornerRadius: EditorInterfaceRadius.control, style: .continuous))
            .accessibilityHidden(true)
            VStack(spacing: 0) {
                exportSummaryRow("格式", value: selectedOutputKind == .video ? "MP4" : "M4A")
                if selectedOutputKind == .video {
                    exportSummaryRow("分辨率", value: exportDimensionsText)
                    exportSummaryRow("帧率", value: "\(editorStore.project.exportSettings.frameRate.rawValue) fps")
                }
                exportSummaryRow("时长", value: Self.exportTimecode(exportScope.outputRange?.duration ?? mediaSession.outputDuration))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(appLocalized("导出规格")).accessibilityValue(outputConfigurationSummary)
            if let range = exportScope.outputRange {
                exportRangeSummary(range)
            }
        }
    }

    func exportSummaryRow(_ title: String, value: String) -> some View {
        HStack {
            Text(appLocalized(title)).foregroundStyle(EditorTheme.secondaryText)
            Spacer()
            Text(value).foregroundStyle(EditorTheme.primaryText).monospacedDigit()
        }.font(.appUI(size: 12)).frame(height: 30)
    }

    var exportDimensionsText: String {
        let source = mediaSession.sourceDisplaySize
        guard source.width > 0, source.height > 0 else { return appLocalized("准备中") }
        let canvas = editorStore.project.canvas
        let crop = canvas.crop.clamped()
        let dimensions = canvas.pixelDimensions(
            resolution: editorStore.project.exportSettings.resolution,
            sourceAspectRatio: Double(source.width / source.height) * crop.width / crop.height,
            sourcePixelSize: CanvasDimensions(width: max(Int(source.width.rounded()), 2), height: max(Int(source.height.rounded()), 2)))
        return "\(dimensions.width) × \(dimensions.height)"
    }

    var exportOutputKindChoices: some View {
        VStack(alignment: .leading, spacing: 6) {
            exportCaption("导出内容")
            EditorSegmentedControl(
                options: [ExportOutputKind.video, .audio],
                title: { $0 == .video ? "视频成片" : "仅音频" },
                icon: { $0 == .video ? "film" : "waveform" },
                optionHelp: { $0 == .audio && !preparedMixHasAudio ? "当前剪辑没有可导出的声音" : ($0 == .video ? "画面与剪辑后的混音" : "M4A · 剪辑后的混音") },
                isOptionEnabled: { $0 == .video || preparedMixHasAudio },
                selection: outputKindBinding
            )
            .disabled(exporter.isExporting)
        }
    }

    var outputKindBinding: Binding<ExportOutputKind> {
        Binding<ExportOutputKind>(get: { selectedOutputKind }, set: { kind in
            selectedOutputKind = kind
            AppPreferences.lastExportOutputKind = kind
        })
    }

    var outputConfigurationSummary: String {
        let duration = exportScope.outputRange?.duration ?? mediaSession.outputDuration
        let time = Self.exportTimecode(duration)
        guard selectedOutputKind == .video else { return "M4A · \(time)" }
        let size = mediaSession.sourceDisplaySize
        guard size.width > 0, size.height > 0 else { return "MP4 · \(time)" }
        let crop = editorStore.project.canvas.crop.clamped()
        let settings = editorStore.project.exportSettings
        let dimensions = editorStore.project.canvas.pixelDimensions(
            resolution: settings.resolution,
            sourceAspectRatio: Double(size.width / size.height) * crop.width / crop.height,
            sourcePixelSize: CanvasDimensions(width: max(Int(size.width.rounded()), 2), height: max(Int(size.height.rounded()), 2))
        )
        return "\(dimensions.width) × \(dimensions.height) px · \(settings.frameRate.rawValue) fps · \(time) · MP4"
    }

    var exportSpecChoices: some View {
        VStack(alignment: .leading, spacing: 6) {
            exportCaption("规格")
            VStack(alignment: .leading, spacing: 10) {
                exportResolutionChoices
                exportFrameRateChoices
            }
            .padding(12)
            .background(EditorTheme.cardFill,
                        in: RoundedRectangle(cornerRadius: EditorInterfaceRadius.tile, style: .continuous))
        }
    }

    var exportResolutionChoices: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("分辨率").font(.appUI(size: 12)).foregroundStyle(EditorTheme.secondaryText)
            EditorSegmentedControl(
                options: CanvasResolution.allCases,
                title: { $0 == .source ? "原始素材" : $0.rawValue },
                accessibilityTitle: { ($0 == .source ? appLocalized("原始素材") : $0.rawValue) + " · " + resolutionDetail($0) },
                optionHelp: resolutionDetail,
                selection: resolutionBinding
            )
            .disabled(exporter.isExporting)
        }
    }

    var exportFrameRateChoices: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("帧率").font(.appUI(size: 12)).foregroundStyle(EditorTheme.secondaryText)
            EditorSegmentedControl(
                options: OutputFrameRate.exportProductChoices,
                title: { $0.label },
                accessibilityTitle: { $0.label + " · " + appLocalized($0 == .fps60 ? "更流畅" : "更小体积") },
                optionHelp: { $0 == .fps60 ? "更流畅" : "更小体积" },
                selection: frameRateBinding
            )
            .disabled(exporter.isExporting)
        }
    }

}
