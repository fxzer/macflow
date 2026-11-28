import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

extension EditorView {
    func toolbarCapsule<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 2) { content() }
    }

    var projectMenu: some View {
        EditorActionMenu(title: "项目", items: [
            .action("打开…", systemImage: "folder") { hostActions.openProject() },
            .action("在访达中显示", systemImage: "macwindow") { hostActions.revealProjectInFinder() },
            .separator,
            .action("导出项目源文件…", systemImage: "arrow.down.doc", isEnabled: context.media.source != nil) { hostActions.exportProjectSourceMedia() },
            .action("替换摄像头…", systemImage: "camera", isEnabled: editorStore.project.media?.camera != nil) { hostActions.importCameraReplacement() }
        ]) {
            HStack(spacing: 3) {
                AppLineIcon(kind: .folder, size: 15)
                AppLineIcon(kind: .chevronDown, size: 9)
            }.foregroundStyle(EditorTheme.secondaryText).frame(width: 44, height: 30)
        }
        .disabled(isCropping)
        .accessibilityIdentifier("editor.project.menu")
    }

    /// The title bar: project identity centered, lifecycle actions on the left,
    /// scene and output actions on the right (Screen Studio symmetrical layout).
    /// It leaves room for the native traffic lights and stays one flat band.
    func editorToolbar(layout: EditorWorkspaceLayout) -> some View {
        ZStack {
            EditorWindowChromeInteraction().accessibilityHidden(true)

            EditorToolbarLayout {
                HStack(spacing: 2) {
                    projectMenu
                    deleteProjectToolbarButton
                    persistenceIndicator
                }

                titleEditor
                    .clipped()
                HStack(spacing: layout.isCompact ? 2 : 4) {
                    Button { undoManager?.undo() } label: {
                        EditorToolbarIconSurface(systemName: "arrow.uturn.backward")
                    }
                    .buttonStyle(EditorToolbarPressButtonStyle())
                    .disabled(isCropping || undoManager?.canUndo != true)
                    .help("撤销（⌘Z）").accessibilityLabel("撤销")

                    Button { undoManager?.redo() } label: {
                        EditorToolbarIconSurface(systemName: "arrow.uturn.forward")
                    }
                    .buttonStyle(EditorToolbarPressButtonStyle())
                    .disabled(isCropping || undoManager?.canRedo != true)
                    .help("重做（⌘⇧Z）").accessibilityLabel("重做")

                    EditorToolbarDivider()

                    stylePresetControl(compact: layout.isCompact)
                        .disabled(isCropping || isSavingStylePreset)
                        .help("保存或复用完整场景配置")

                    Button {
                        projectDeleteArming.disarm()
                        _ = presentExport(scope: .fullProject)
                    } label: {
                        HStack(spacing: 6) {
                            AppLineIcon(kind: .share, size: 14)
                            Text("导出")
                        }
                    }
                    .buttonStyle(EditorPrimaryPillButtonStyle())
                    .disabled(isCropping || exporter.isExporting)
                    .help(appLocalized(isCropping ? "请先完成或取消裁切" : "导出成片（⌘E）"))
                    .accessibilityLabel("导出")
                    .firstUseTourTarget("editor.export", in: .editor, highlight: .rounded(16))
                }
            }
        }
        .frame(height: EditorChromeMetrics.titleBarHeight)
        .background(EditorTheme.chromeBar)
        .background(EditorKeyboardRegion(context: .workspace))
        .zIndex(100)
        .onChange(of: isCropping) { _, cropping in if cropping { projectDeleteArming.disarm() } }
        .onChange(of: isEditingTitle) { _, editing in if editing { projectDeleteArming.disarm() } }
        .onDisappear { projectDeleteArming.disarm() }
    }

    private var deleteProjectToolbarButton: some View {
        let isArmed = projectDeleteArming.isArmed
        return Button {
            projectDeleteArming.trigger { hostActions.deleteProject() }
        } label: {
            ZStack {
                if isArmed {
                    Circle()
                        .fill(Color(nsColor: .systemRed))
                        .frame(width: 28, height: 28)
                        .transition(.scale(scale: 0.72).combined(with: .opacity))
                    InPlaceCountdownRingOverlay(arming: projectDeleteArming, inset: 2.5, lineWidth: 1.5)
                        .frame(width: 28, height: 28)
                    Image(systemName: "trash.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                } else {
                    EditorToolbarIconSurface(systemName: "trash")
                }
            }
            .frame(width: 30, height: 30)
            .animation(SpringMotion.quick, value: isArmed)
        }
        .buttonStyle(EditorToolbarPressButtonStyle(isDestructive: !isArmed))
        .disabled(isCropping || isEditingTitle)
        .help(appLocalized(isArmed ? "再次点击确认移到废纸篓" : "删除当前项目"))
        .accessibilityLabel(appLocalized(isArmed ? "再次点击确认移到废纸篓" : "删除当前项目"))
        .accessibilityIdentifier("editor.project.delete")
    }

    /// Canvas tools and transport share one floating capsule under the
    /// picture, so everything about "what is on screen now" sits together.
    func stageHUD(layout: EditorWorkspaceLayout) -> some View {
        HStack(spacing: 2) {
            previewControls
            if !isCropping {
                EditorActionMenu(title: "添加到画面", anchorEdge: .top, items: [
                    .action("柔化或突出", systemImage: "viewfinder") { addMosaicAtPlayhead() },
                    .action("导入贴图…", systemImage: "photo.badge.plus") { addStickerAtPlayhead() },
                    .action("粘贴图片", systemImage: "doc.on.clipboard", isEnabled: canPasteOverlayImage) { addPastedSticker() }
                ]) { EditorToolbarIconSurface(systemName: "plus") }
                .disabled(mediaSession.outputDuration <= 0)
                EditorActionMenu(title: "预览选项", anchorEdge: .top, items: [
                    .action(EditorPreviewResolutionMode.low.label, detail: EditorPreviewResolutionMode.low.detail,
                            isOn: previewResolutionMode == .low) { previewResolutionMode = .low },
                    .action(EditorPreviewResolutionMode.full.label, detail: EditorPreviewResolutionMode.full.detail,
                            isOn: previewResolutionMode == .full) { previewResolutionMode = .full }
                ]) { EditorToolbarIconSurface(systemName: "slider.horizontal.3") }
                EditorToolbarDivider()
                transportControls
            }
        }
        .padding(4)
        .frame(height: 44)
        .fixedSize()
        .background {
            Capsule(style: .continuous)
                .fill(.regularMaterial)
                .overlay { Capsule(style: .continuous).fill(EditorTheme.panelSurface.opacity(0.55)) }
                .overlay { Capsule(style: .continuous).strokeBorder(EditorTheme.islandOutline, lineWidth: 0.5) }
                .shadow(color: EditorTheme.contactShadow, radius: 1, y: 0.5)
                .shadow(color: EditorTheme.softShadow, radius: 16, y: 6)
        }
        .animation(SpringMotion.layout, value: isCropping)
    }

    var transportFrameDuration: TimeInterval {
        1 / Double(max(editorStore.project.capture.captureFrameRate.rawValue, 1))
    }

    func stepTransport(byFrames frames: Int) {
        let duration = max(mediaSession.outputDuration, 0)
        let target = min(max(playbackController.outputTime + Double(frames) * transportFrameDuration, 0), duration)
        playbackController.seek(to: target, pausing: true)
    }

    var transportControls: some View {
        HStack(spacing: 2) {
            Button { stepTransport(byFrames: -1) } label: {
                AppLineIcon(kind: .previousFrame, size: 15).frame(width: 32, height: 32)
            }
            .buttonStyle(EditorToolbarPressButtonStyle())
            .foregroundStyle(EditorTheme.secondaryText)
            .help("上一帧（←；Shift+← 移动 5 帧）")
            .accessibilityLabel("上一帧")
            Button { playbackController.togglePlayback() } label: {
                ZStack {
                    AppLineIcon(kind: .play, size: 15)
                        .opacity(playbackController.isPlaying ? 0 : 1)
                        .scaleEffect(playbackController.isPlaying ? 0.6 : 1)
                    AppLineIcon(kind: .pause, size: 15)
                        .opacity(playbackController.isPlaying ? 1 : 0)
                        .scaleEffect(playbackController.isPlaying ? 1 : 0.6)
                }
                .animation(SpringMotion.quick, value: playbackController.isPlaying)
                .foregroundStyle(EditorTheme.onAccent)
                .frame(width: 36, height: 36)
                .background(EditorTheme.platinumAccent, in: Circle())
                .shadow(color: playbackController.isPlaying ? EditorTheme.accentGlow : .clear, radius: 6)
                .animation(SpringMotion.crossfade, value: playbackController.isPlaying)
            }
            .buttonStyle(EditorToolbarPressButtonStyle(showsHover: false))
            .disabled(!playbackController.canPlay)
            .help(appLocalized(playbackController.isPlaying ? "暂停（空格）" : "播放（空格）"))
            .accessibilityLabel(appLocalized(playbackController.isPlaying ? "暂停" : "播放"))
            Button { stepTransport(byFrames: 1) } label: {
                AppLineIcon(kind: .nextFrame, size: 15).frame(width: 32, height: 32)
            }
            .buttonStyle(EditorToolbarPressButtonStyle())
            .foregroundStyle(EditorTheme.secondaryText)
            .help("下一帧（→；Shift+→ 移动 5 帧）")
            .accessibilityLabel("下一帧")
            HStack(spacing: 5) {
                NativePlaybackTimeView(playbackController: playbackController)
                    .frame(width: 66, height: 20)
                Text("/ " + Self.transportTimestamp(mediaSession.outputDuration))
                    .font(.system(size: 13.5, weight: .regular).monospacedDigit())
                    .foregroundStyle(EditorTheme.tertiaryText)
            }
            .padding(.leading, 4)
            .padding(.trailing, 10)
        }
    }

    static func transportTimestamp(_ time: TimeInterval) -> String {
        let centiseconds = max(Int((max(time, 0) * 100).rounded(.down)), 0)
        return String(format: "%02d:%02d.%02d", centiseconds / 6_000, (centiseconds / 100) % 60, centiseconds % 100)
    }

    @ViewBuilder
    var persistenceIndicator: some View {
        let state = EditorPersistenceBadgeState(
            status: hostActions.persistenceStatus, hasDraft: editorStore.interaction != nil
        )
        if case let .failed(message) = hostActions.persistenceStatus {
            Button {
                hostActions.reportError(String(format: appLocalized("自动保存失败：%@"), message))
            } label: {
                EditorPersistenceBadge(state: state, compact: true)
            }
            .buttonStyle(.editorToolbarPress)
            .help("自动保存失败：\(message)；点击查看")
            .accessibilityLabel("查看自动保存失败原因")
        } else {
            EditorPersistenceBadge(state: state, compact: true)
        }
    }

    @ViewBuilder
    var titleEditor: some View {
        if isEditingTitle {
            TextField(appLocalized("项目名称"), text: $titleDraft)
                .textFieldStyle(.plain).font(.appUI(size: 13, weight: .medium))
                .tint(nil)
                .padding(.horizontal, 10).frame(height: 28)
                .background(EditorTheme.controlWell, in: Capsule(style: .continuous))
                .background(EditorTextInputRegionAnchor(region: titleInputRegion))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(EditorTheme.selectionTint.opacity(0.5))
                        .allowsHitTesting(false)
                }
                .focused($titleFieldFocused)
                .accessibilityLabel(appLocalized("项目名称"))
                .accessibilityIdentifier("editor.project.title-input")
                .onSubmit(commitTitleEdit)
                .onExitCommand(perform: cancelTitleEdit)
                .onChange(of: titleFieldFocused) { _, focused in
                    if !focused { commitTitleEdit() }
                }
        } else {
            Button {
                titleDraft = context.projectIdentity.titleDraft(for: editorStore.project.title)
                isEditingTitle = true
                titleFieldFocused = true
            } label: {
                HStack(spacing: 10) {
                    Text(projectDisplayTitle)
                        .font(.appUI(size: 13, weight: .medium))
                        .foregroundStyle(EditorTheme.primaryText)
                        .lineLimit(1).truncationMode(.middle)
                    AppLineIcon(kind: .pencil, size: 11)
                        .foregroundStyle(EditorTheme.tertiaryText)
                }
                .padding(.horizontal, 10).frame(height: 28)
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(EditorToolbarPressButtonStyle())
            .accessibilityLabel("重命名项目").accessibilityValue(projectDisplayTitle)
            .help("点击重命名项目")
        }
    }

    var projectDisplayTitle: String {
        context.projectIdentity.displayTitle(for: editorStore.project.title)
    }

    func cancelTitleEdit() {
        guard isEditingTitle else { return }
        // End editing before releasing focus so the blur callback cannot save
        // the discarded draft or create a rename transaction.
        isEditingTitle = false
        titleDraft = context.projectIdentity.titleDraft(for: editorStore.project.title)
        titleFieldFocused = false
    }

    func commitTitleEdit() {
        guard isEditingTitle else { return }
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditingTitle = false
        titleFieldFocused = false
        guard !trimmed.isEmpty, trimmed != editorStore.project.title else { return }
        var renamed = editorStore.project
        renamed.title = trimmed
        do {
            try editorStore.replaceProject(with: renamed, actionName: "重命名项目")
            hostActions.saveProjectImmediately()
            _ = hostActions.renameProject(to: trimmed)
        } catch {
            hostActions.reportError(error.localizedDescription)
        }
    }


}
