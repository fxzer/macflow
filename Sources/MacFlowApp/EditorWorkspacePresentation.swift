import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

extension EditorView {
    var scenePresetSourceDimensions: CanvasDimensions {
        let size = mediaSession.sourceDisplaySize
        return CanvasDimensions(width: max(Int(size.width.rounded()), 2), height: max(Int(size.height.rounded()), 2))
    }

    func prewarmReadyPointerTrack() async {
        guard case .ready = mediaSession.lifecycle,
              let pointerTrack = mediaSession.mediaPlan?.pointer else { return }
        let motion = editorStore.project.motion
        guard motion.cursor == .smooth else { return }
        let worker = Task.detached(priority: .utility) {
            pointerTrack.prewarmCursorSpring(motion: motion)
        }
        await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    var selectedInspector: InspectorTab {
        get {
            explicitInspectorTab
                ?? EditorInspectorRouting.tab(for: editorStore.selection)
        }
        nonmutating set {
            let order = InspectorTab.allCases
            inspectorMovesDown = (order.firstIndex(of: newValue) ?? 0) >= (order.firstIndex(of: selectedInspector) ?? 0)
            explicitInspectorTab = newValue
            if newValue == .opening {
                editorStore.selection = .canvas
                return
            }
            switch newValue {
            case .frame: editorStore.selection = .canvas
            case .opening: break
            case .zoom:
                if selectedZoomID == nil { editorStore.selection = .zoomTrack }
            case .cursor: editorStore.selection = .cursor
            case .camera: editorStore.selection = .camera
            case .audio:
                if case .primarySegment = editorStore.selection { break }
                editorStore.selection = .audio(sourceHasAudio ? .system : .microphone)
            }
        }
    }

    var sourceHasAudio: Bool { mediaSession.inventories.source.hasAudio }
    var microphoneHasAudio: Bool { mediaSession.inventories.microphone.hasAudio }

    /// A hidden row can no longer explain or reselect the clip being edited.
    /// Leave the authored animation untouched, but return the inspector to the
    /// matching track/global context as soon as its selected row is hidden.
    func restoreSelectionAfterHidingTimelineTrack(
        _ visibility: EditorTimelineTrackVisibility
    ) {
        let fallback: EditorSelection?
        switch editorStore.selection {
        case .zoom where !visibility.contains(.zoom):
            fallback = .zoomTrack
        case .screenMotion where !visibility.contains(.screenMotion):
            fallback = .screenMotionTrack
        case .cameraMotion where !visibility.contains(.cameraMotion):
            fallback = .camera
        case .mosaic where !visibility.contains(.mosaic):
            fallback = .canvas
        case .sticker where !visibility.contains(.sticker):
            fallback = .canvas
        default:
            fallback = nil
        }
        guard let fallback else { return }
        editorStore.cancelInteraction()
        editorStore.selection = fallback
    }

    /// Crop mode is not independent view state. The interaction draft is the
    /// single owner of both the active tool and its preview project, so every
    /// toolbar, inspector and canvas branch observes the same fact.
    var cropPresentation: EditorCropPresentation {
        editorStore.cropPresentation
    }

    var isCropping: Bool {
        cropPresentation.isActive
    }

    var editorMediaRequest: EditorMediaRequest {
        context.mediaRequest(for: editorStore.project)
    }

    var selectedZoomID: UUID? {
        get {
            guard case let .zoom(id) = editorStore.selection else { return nil }
            return id
        }
        nonmutating set {
            editorStore.selection = newValue.map(EditorSelection.zoom) ?? .zoomTrack
        }
    }

    var selectedInspectorBinding: Binding<InspectorTab> {
        Binding(get: { selectedInspector }, set: { selectedInspector = $0 })
    }

    /// The stage: the canvas centred at its true aspect ratio, with the
    /// floating HUD (canvas tools + transport) beneath it.
    func editorStage(size: CGSize, layout: EditorWorkspaceLayout) -> some View {
        let inset = layout.value(regular: 32, compact: 16)
        let hudReserve: CGFloat = layout.value(regular: 84, compact: 72)
        let availableWidth = max(size.width - inset * 2, 160)
        let availableHeight = max(size.height - inset - hudReserve, 120)
        return ZStack {
            // A quiet dot field marks the workspace as "not the picture", so
            // a white or flat-colour canvas never melts into its surroundings.
            EditorStageDots()
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !isCropping else { return }
                    selectedPrimarySegmentIDs.removeAll()
                    editorStore.selection = nil
                }
            VStack(spacing: 0) {
                Spacer(minLength: inset)
                EditorStagePreviewContainer(
                    editorStore: editorStore,
                    isCropping: isCropping,
                    sourceDisplaySize: mediaSession.sourceDisplaySize,
                    availableWidth: availableWidth,
                    availableHeight: availableHeight,
                    hudColor: inspectorPalette.fill,
                    undoToast: undoToast,
                    previewArea: previewArea
                )
                Spacer(minLength: 16)
                stageHUD(layout: layout)
                    .zIndex(50)
                Spacer(minLength: 16)
            }
            .frame(width: size.width, height: size.height)
        }
        .background(EditorKeyboardRegion(context: .workspace))
        .animation(nil, value: isCropping)
    }

    /// The colour identity of the current inspector tab (first 3 tabs use
    /// primary lime green, last 3 tabs use secondary coral orange).
    var inspectorPalette: EditorConsolePalette {
        EditorConsole.palette(for: selectedInspector)
    }

    func presentUndoToast(redo: Bool, actionName: String) {
        let id = (undoToast?.id ?? 0) + 1
        undoToast = EditorUndoToast(id: id, isRedo: redo, actionName: actionName)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1400))
            if undoToast?.id == id { undoToast = nil }
        }
    }

    func resolvedInspectorWidth(_ layout: EditorWorkspaceLayout) -> CGFloat {
        min(EditorInspectorSizing.clampedContentWidth(inspectorWidthDraft ?? preferredInspectorWidth),
            max(EditorInspectorSizing.minimumContentWidth, layout.size.width - 380))
    }

    func editorInspectorColumn(layout: EditorWorkspaceLayout) -> some View {
        GeometryReader { column in
            VStack(spacing: 0) {
                EditorInspectorTabBar(
                    selection: Binding(get: { selectedInspector }, set: { selectedInspector = $0 }),
                    isCropping: isCropping,
                    cameraAvailable: mediaSession.inventories.camera.hasVideo,
                    audioAvailable: sourceHasAudio || microphoneHasAudio,
                    cursorAvailable: !context.media.pointerEvents.isEmpty
                )
                .firstUseTourTarget("editor.tools", in: .editor, highlight: .rounded(22))
                editorInspector(
                    contentWidth: resolvedInspectorWidth(layout),
                    contentHeight: max(column.size.height - EditorInspectorTabBar.height - 1, 0)
                )
                .frame(maxHeight: .infinity, alignment: .top)
                .firstUseTourTarget("editor.inspector", in: .editor, highlight: .rounded(0))
            }
        }
        .frame(width: resolvedInspectorWidth(layout))
        .environment(\.consolePalette, inspectorPalette)
        .background(EditorTheme.panelSurface)
        .background(EditorKeyboardRegion(context: .inspector))
        .clipped()
    }


}

/// 隔离订阅 `interactionUpdates`：仅在高频拖拽草稿期间同步外框容器比例与阴影/HUD 边界，避免重绘顶层 `EditorView`。
private struct EditorStagePreviewContainer<PreviewArea: View>: View {
    let editorStore: EditorStore
    @ObservedObject private var liveInteractionUpdates: EditorInteractionUpdates
    let isCropping: Bool
    let sourceDisplaySize: CGSize
    let availableWidth: CGFloat
    let availableHeight: CGFloat
    let hudColor: Color
    let undoToast: EditorUndoToast?
    let previewArea: PreviewArea

    init(
        editorStore: EditorStore,
        isCropping: Bool,
        sourceDisplaySize: CGSize,
        availableWidth: CGFloat,
        availableHeight: CGFloat,
        hudColor: Color,
        undoToast: EditorUndoToast?,
        previewArea: PreviewArea
    ) {
        self.editorStore = editorStore
        _liveInteractionUpdates = ObservedObject(wrappedValue: editorStore.interactionUpdates)
        self.isCropping = isCropping
        self.sourceDisplaySize = sourceDisplaySize
        self.availableWidth = availableWidth
        self.availableHeight = availableHeight
        self.hudColor = hudColor
        self.undoToast = undoToast
        self.previewArea = previewArea
    }

    var body: some View {
        let _ = liveInteractionUpdates.revision
        var workspaceCanvas = editorStore.previewProject.canvas
        if isCropping {
            workspaceCanvas.aspectRatio = .adaptive
            workspaceCanvas.crop = .full
        }
        let ratio = EditorWorkspaceGeometry.aspectRatio(
            canvas: workspaceCanvas,
            sourceSize: sourceDisplaySize
        )
        let canvasWidth = min(availableWidth, availableHeight * ratio)
        let canvasHeight = canvasWidth / ratio

        return previewArea
            .frame(width: canvasWidth, height: canvasHeight)
            .clipped()
            .overlay { EditorConsoleHUDOverlay(color: hudColor) }
            .overlay(alignment: .top) {
                if let undoToast {
                    EditorUndoToastView(toast: undoToast)
                        .id(undoToast.id)
                        .padding(.top, 14)
                        .transition(SpringMotion.reducesMotion ? .opacity : .asymmetric(
                            insertion: .move(edge: .top).combined(with: .opacity),
                            removal: .opacity
                        ))
                }
            }
            .animation(SpringMotion.quick, value: undoToast?.id)
            // Clipping trims pixels, not the hit regions of enlarged
            // screen/camera overlays. Fence them inside the monitor.
            .contentShape(Rectangle())
            .shadow(color: EditorTheme.softShadow, radius: 22, y: 10)
            .animation(editorStore.interaction == nil && !isCropping ? SpringMotion.layout : nil, value: ratio)
    }
}
