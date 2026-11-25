import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

struct EditorView: View {
    let context: EditorSessionContext
    @ObservedObject var hostActions: EditorHostActions
    let exporter: VideoExporter
    @StateObject var editorStore: EditorStore
    @StateObject var mediaSession: EditorMediaSession
    @StateObject var playbackController: EditorPlaybackController
    @Environment(\.undoManager) var undoManager
    @State var showsExportSheet = false
    @State var exportScope: EditorExportScope = .fullProject
    @State var showsShortcutCheatsheet = false
    /// A short "Undo: Adjust Zoom" chip, so ⌘Z is never a silent jump.
    @State var undoToast: EditorUndoToast?
    @State var showsScenePresetPopover = false
    @State var savedStylePresets: [EditorStylePreset] = []
    @State var isNamingStylePreset = false
    @State var stylePresetName = ""
    @State var activeStylePresetID: UUID?
    @State var activeStyleSnapshot: EditorStylePreset?
    @State var activeStylePresetBackgroundSources: [BackgroundSource] = []
    @State var updatingStylePresetID: UUID?
    @State var defaultStylePresetID: UUID?
    @State var stylePresetTask: Task<Void, Never>?
    @State var isSavingStylePreset = false
    @State var stylePresetError: String?
    @State var stylePresetNotice: String?
    @State var pendingStylePreset: EditorStylePreset?
    @State var spaceKeyMonitor: Any?
    @State var titleEditingMouseMonitor: Any?
    @State var titleInputRegion = EditorTextInputRegion()
    @State var isEditingTitle = false
    @State var titleDraft = ""
    /// Sync repair is an exceptional workflow, not a permanent editor lane.
    /// The camera inspector owns its disclosure while the timeline mirrors it.
    @State var isCameraSyncEditing = false
    @State var explicitInspectorTab: InspectorTab?
    @State var inspectorMovesDown = true
    @State var timelineTrackVisibility: EditorTimelineTrackVisibility
    @AppStorage(AppPreferences.previewResolutionModeKey)
    var previewResolutionMode = EditorPreviewResolutionMode.defaultValue
    @State var preferredTimelineHeight: CGFloat?
    @AppStorage("editor.inspector.width") var preferredInspectorWidth = 384.0
    @AppStorage("editor.inspector.visible") var showsInspector = true
    @State var inspectorWidthDraft: CGFloat?
    @State var isEditorActive = true
    @State var workspaceScreenSize = NSScreen.main?.visibleFrame.size
    @State var isSplitterResizing = false
    @FocusState var titleFieldFocused: Bool
    @FocusState var previewCanvasFocused: Bool
    /// A notification or another panel can take key status while this process
    /// remains active. Timeline-local gestures need that window boundary too;
    /// an application-level resign notification alone is insufficient.
    @State var windowDeactivationRevision: UInt64 = 0
    /// The last-focused primary clip remains `EditorStore.selection`; this set
    /// adds transient multi-selection for ranged export without changing the
    /// persisted project or the inspector's single-target editing semantics.
    @State var selectedPrimarySegmentIDs: Set<UUID> = []

    init(context: EditorSessionContext) {
        self.context = context
        _hostActions = ObservedObject(wrappedValue: context.hostActions)
        exporter = context.exporter
        _editorStore = StateObject(
            wrappedValue: EditorStore(
                sessionID: context.id,
                document: context.document
            )
        )
        _mediaSession = StateObject(wrappedValue: context.makeMediaSession())
        _playbackController = StateObject(wrappedValue: EditorPlaybackController())
        _timelineTrackVisibility = State(
            initialValue: AppPreferences.timelineTrackVisibility(
                for: context.document.project
            )
        )

    }

    var body: some View {
        GeometryReader { window in
            let layout = EditorWorkspaceLayout(size: window.size, screenSize: workspaceScreenSize)
            // Docked studio layout: a slim title bar, the stage with its
            // transport HUD, the inspector docked to the right edge, and the
            // timeline spanning the full width below. Panels meet at hairlines.
            VStack(spacing: 0) {
                editorToolbar(layout: layout)
                Rectangle().fill(EditorTheme.hairline).frame(height: 1)
                GeometryReader { geometry in
                    let timelineHeight = layout.timelineHeight(
                        preferred: preferredTimelineHeight,
                        availableHeight: geometry.size.height
                    )
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            GeometryReader { stage in
                                editorStage(size: stage.size, layout: layout)
                            }
                            .background(EditorTheme.stage)
                            if showsInspector {
                                EditorInspectorDivider(width: resolvedInspectorWidth(layout)) { proposed in
                                    isSplitterResizing = true
                                    inspectorWidthDraft = EditorInspectorSizing.clampedContentWidth(proposed)
                                } onEnd: {
                                    if let inspectorWidthDraft { preferredInspectorWidth = inspectorWidthDraft }
                                    inspectorWidthDraft = nil
                                    isSplitterResizing = false
                                } onReset: {
                                    preferredInspectorWidth = 384; inspectorWidthDraft = nil
                                    isSplitterResizing = false
                                }
                                editorInspectorColumn(layout: layout)
                            }
                        }
                        Rectangle().fill(EditorTheme.hairline).frame(height: 1)
                        timeline(panelHeight: timelineHeight, layout: layout)
                            .background(EditorTheme.panelSurface)
                            .firstUseTourTarget("editor.timeline", in: .editor, highlight: .rounded(0))
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                }
            }
        }
        // The title bar starts at the window's top edge; the native traffic
        // lights are re-centred on its midline by the lifecycle bridge.
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: EditorWorkspaceLayout.minimumWindowSize.width,
               minHeight: EditorWorkspaceLayout.minimumWindowSize.height)
        .background(EditorTheme.backgroundDeep)
        // 界面交互使用铂金强调；橙/红/绿只表达内容身份与录制状态。
        .tint(editorAccent)
        .font(.appUI(size: 13))
        .focusEffectDisabled()
        .firstUseTour(.editor, enabled: !showsExportSheet && !isCropping && !isNamingStylePreset && !showsShortcutCheatsheet)
        .environment(\.editorIsActive, isEditorActive)
        .onReceive(EditorMenuBridge.shared.inspectorVisibilityRequest) { _ in
            guard !isCropping else { return }
            isSplitterResizing = false
            showsInspector.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: .editorDidPerformTimelineEdit)) { note in
            guard let store = note.object as? EditorStore, store === editorStore else { return }
            presentUndoToast(redo: false, actionName: note.userInfo?["actionName"] as? String ?? "编辑片段", isEdit: true)
        }
        .onChange(of: editorStore.selection) { _, selection in
            if editorStore.interaction == nil, let selection, let time = EditorTimelineSelectionReveal.time(
                for: selection, in: editorStore.project,
                currentTime: playbackController.outputTime, outputDuration: mediaSession.outputDuration
            ) {
                playbackController.seek(to: time, pausing: true)
            }
            synchronizePrimarySegmentSelection(with: selection)
            explicitInspectorTab = EditorInspectorRouting
                .explicitTabAfterSelectionChange(
                    selection,
                    current: explicitInspectorTab
                )
        }
        .background {
            EditorWindowLifecycleBridge(
                projectTitle: projectDisplayTitle,
                onResignKey: {
                    isSplitterResizing = false
                    resolveExternalAction(.windowDeactivation)
                    windowDeactivationRevision &+= 1
                },
                onActivityChanged: { active in
                    isEditorActive = active
                    playbackController.setPreviewActive(active)
                },
                onScreenSizeChanged: { workspaceScreenSize = $0 }
            )
            .frame(width: 0, height: 0)
        }
        .overlay(alignment: .topTrailing) {
            VStack(spacing: 0) {
                if let message = hostActions.errorMessage {
                    let revision = hostActions.errorRevision
                    EditorTransientNotice(message: message) {
                        guard hostActions.errorRevision == revision else { return }
                        hostActions.clearError()
                    }
                    .id(revision)
                    .transition(SpringMotion.reducesMotion ? .opacity : .asymmetric(
                        insertion: .opacity
                            .combined(with: .offset(y: -10))
                            .combined(with: .scale(scale: 0.96, anchor: .topTrailing)),
                        removal: .opacity.combined(with: .scale(scale: 0.98, anchor: .topTrailing))
                    ))
                }
            }
            .padding(.top, EditorChromeMetrics.titleBarHeight + 12)
            .padding(.trailing, 12)
            .animation(SpringMotion.layout, value: hostActions.errorRevision)
            .animation(SpringMotion.layout, value: hostActions.errorMessage)
            .zIndex(20)
        }
        .overlay(alignment: .topTrailing) {
            if showsExportSheet {
                ExportWorkbench(
                    wallpaperURLResolver: context.wallpaperURL,
                    projectAssetURLResolver: context.projectAssetURL,
                    projectDisplayName: projectDisplayTitle,
                    exportScope: exportScope,
                    selectedPrimarySegmentIDs: selectedPrimarySegmentIDs,
                    onClose: { showsExportSheet = false },
                    exporter: exporter,
                    editorStore: editorStore,
                    mediaSession: mediaSession,
                    playbackController: playbackController
                )
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
                .padding(.top, EditorChromeMetrics.titleBarHeight + 8)
                .padding(.trailing, 12)
                .zIndex(40)
            }
        }
        .overlay(alignment: .topTrailing) {
            EditorExportNotice(exporter: exporter)
                .padding(.top, EditorChromeMetrics.titleBarHeight + 8)
                .padding(.trailing, 12)
        }
        .sheet(isPresented: $showsShortcutCheatsheet) {
            EditorShortcutCheatsheet()
        }
        .sheet(isPresented: $isNamingStylePreset) {
            EditorScenePresetSheet(
                name: $stylePresetName,
                project: editorStore.project,
                sourceSize: mediaSession.sourceDisplaySize,
                isUpdating: updatingStylePresetID != nil,
                isSaving: isSavingStylePreset,
                error: stylePresetError,
                nameConflict: stylePresetNameConflict,
                onCancel: { isNamingStylePreset = false },
                onSave: saveCurrentStylePreset
            )
        }
        .sheet(item: $pendingStylePreset) { preset in
            EditorScenePresetPreview(
                preset: preset,
                mediaSession: mediaSession,
                outputTime: playbackController.outputTime,
                sourceSize: mediaSession.sourceDisplaySize,
                onCancel: { pendingStylePreset = nil },
                onApply: {
                    pendingStylePreset = nil
                    applyStylePreset(preset)
                }
            )
        }
        .appDialog(isPresented: Binding(
            get: { stylePresetNotice != nil },
            set: { if !$0 { stylePresetNotice = nil } }
        )) {
            AppDialog(title: "场景预设", message: stylePresetNotice ?? "", symbol: "rectangle.3.group",
                      actions: [.init(id: "acknowledge", title: "知道了", role: .primary)])
        }
        .onReceive(EditorMenuBridge.shared.exportRequest) { _ in
            // 菜单栏 ⌘E 与工具栏导出按钮同一条路径。
            presentExport(scope: .fullProject)
        }
        .onReceive(EditorMenuBridge.shared.shortcutCheatsheetRequest) { _ in
            guard !isCropping, !showsShortcutCheatsheet else { return }
            showsShortcutCheatsheet = true
        }
        .onReceive(EditorMenuBridge.shared.quitRequest) { _ in
            guard !exporter.isExporting else {
                hostActions.reportError("正在后台导出。请等待完成，或点击顶部的“取消导出”后再退出。")
                return
            }
            let needsPanelDismissal = showsExportSheet
                || showsShortcutCheatsheet
                || isNamingStylePreset
                || pendingStylePreset != nil
            showsExportSheet = false
            showsShortcutCheatsheet = false
            isNamingStylePreset = false
            pendingStylePreset = nil
            if needsPanelDismissal {
                // Let AppKit detach the SwiftUI sheet/alert before it asks the
                // editor window to close. The following terminate call still
                // uses the existing save barrier in windowShouldClose.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    MacFlowApplicationDelegate.requestApplicationTermination()
                }
            } else {
                MacFlowApplicationDelegate.requestApplicationTermination()
            }
        }
        .onChange(of: previewResolutionMode, initial: true) { _, mode in
            playbackController.setPreviewResolutionMode(mode)
        }
        .task(id: editorMediaRequest) {
            await mediaSession.prepare(editorMediaRequest)
        }
        .task(id: context.cameraTimingRequest(for: editorStore.project)) {
            await mediaSession.updateCameraTiming(
                context.cameraTimingRequest(for: editorStore.project)
            )
        }
        .task(id: EditorPlaybackInstallIdentity(
            lifecycle: mediaSession.lifecycle,
            cameraTimingRevision: mediaSession.cameraTimingRevision
        )) {
            await playbackController.install(
                mediaSession.prepared,
                audio: editorStore.project.audio,
                primarySegmentAudioOverrides:
                    editorStore.project.timeline.primarySegmentAudioOverrides,
                frameRate: editorStore.project.capture.captureFrameRate.rawValue,
                cameraTimingRevision: mediaSession.cameraTimingRevision
            )
            playbackController.updateAudio(
                editorStore.project.audio,
                primarySegmentAudioOverrides:
                    editorStore.project.timeline.primarySegmentAudioOverrides
            )
        }
        .task(id: mediaSession.lifecycle) {
            await prewarmReadyPointerTrack()
        }
        .onChange(of: editorStore.project.audio) { _, audio in
            playbackController.updateAudio(
                audio,
                primarySegmentAudioOverrides:
                    editorStore.previewProject.timeline.primarySegmentAudioOverrides
            )
        }
        .onChange(of: editorStore.project.timeline.primarySegmentAudioOverrides) { _, overrides in
            playbackController.updateAudio(editorStore.project.audio, primarySegmentAudioOverrides: overrides)
        }
        .onReceive(editorStore.audioPreviewUpdates) { preview in
            playbackController.updateAudio(preview.audio, primarySegmentAudioOverrides: preview.overrides)
        }
        .onChange(of: timelineTrackVisibility) { _, visibility in
            AppPreferences.rememberTimelineTrackVisibility(
                visibility,
                for: editorStore.project
            )
            restoreSelectionAfterHidingTimelineTrack(visibility)
        }
        .onChange(of: isCropping) { _, active in
            EditorMenuBridge.shared.setCropModeActive(active)
            if !active { consumePendingFullProjectExportIntent() }
        }
        .onChange(of: mediaSession.cameraTimingErrorMessage) { _, message in
            if let message { hostActions.reportError(message) }
        }
        .onAppear {
            savedStylePresets = EditorStylePresetStore.load()
            defaultStylePresetID = EditorStylePresetStore.defaultPresetID
            if let matching = savedStylePresets.first(where: { $0.matchesConfiguration(of: editorStore.project, zoomCreationScale: AppPreferences.rememberedZoomCreationScale) }) {
                activeStylePresetID = matching.id
                activeStyleSnapshot = matching
                activeStylePresetBackgroundSources = matching.backgroundAsset == nil ? [] : [editorStore.project.canvas.backgroundSource]
            }
            editorStore.attachUndoManager(undoManager)
            if editorStore.selection == nil {
                editorStore.selection = .canvas
            }
            synchronizePrimarySegmentSelection(with: editorStore.selection)
            installSpaceKeyMonitor()
            installTitleEditingMouseMonitor()
            EditorMenuBridge.shared.attachEditor(undoManager: undoManager)
            EditorMenuBridge.shared.setCropModeActive(isCropping)
            consumePendingFullProjectExportIntent()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidUndoChange)) { note in
            guard let manager = note.object as? UndoManager, manager === undoManager else { return }
            presentUndoToast(redo: false, actionName: manager.redoActionName)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidRedoChange)) { note in
            guard let manager = note.object as? UndoManager, manager === undoManager else { return }
            presentUndoToast(redo: true, actionName: manager.undoActionName)
        }
        .onChange(of: undoManager) { _, manager in
            editorStore.attachUndoManager(manager)
            EditorMenuBridge.shared.attachEditor(undoManager: manager)
        }
        .onDisappear {
            stylePresetTask?.cancel()
            resolveExternalAction(.windowClosing)
            playbackController.invalidate()
            mediaSession.invalidate()
            editorStore.detachUndoManager()
            removeSpaceKeyMonitor()
            removeTitleEditingMouseMonitor()
            EditorMenuBridge.shared.detachEditor(undoManager: undoManager)
        }
        .appMotionSafety()
    }


}
