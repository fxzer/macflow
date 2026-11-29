import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

extension EditorView {
    func timeline(panelHeight: CGFloat, layout: EditorWorkspaceLayout) -> some View {
        EditorTimelineView(
            context: context,
            editorStore: editorStore,
            mediaSession: mediaSession,
            playbackController: playbackController,
            isCameraSyncEditing: isCameraSyncEditing && selectedInspector == .camera,
            windowDeactivationRevision: windowDeactivationRevision,
            panelHeight: panelHeight,
            layout: layout,
            visibleTracks: timelineTrackVisibilityBinding,
            selectedPrimarySegmentIDs: $selectedPrimarySegmentIDs,
            onError: hostActions.reportError,
            onProblem: { hostActions.reportProblem($0) },
            onPreferredHeightChange: updatePreferredTimelineHeight
        )
        .background(EditorKeyboardRegion(context: .timeline))
        .disabled(isCropping)
        .allowsHitTesting(!isCropping)
    }

    func updatePreferredTimelineHeight(_ height: CGFloat, animated: Bool) {
        guard preferredTimelineHeight != height else { return }
        guard preferredTimelineHeight != nil, animated else {
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) { preferredTimelineHeight = height }
            return
        }
        performWorkspaceReflow { preferredTimelineHeight = height }
    }

    var timelineTrackVisibilityBinding: Binding<EditorTimelineTrackVisibility> {
        Binding(get: { timelineTrackVisibility }, set: { visibility in
            guard visibility != timelineTrackVisibility else { return }
            performWorkspaceReflow { timelineTrackVisibility = visibility }
        })
    }

    func performWorkspaceReflow(_ changes: () -> Void) {
        withAnimation(SpringMotion.layout, changes)
    }

    func installSpaceKeyMonitor() {
        guard spaceKeyMonitor == nil else { return }
        spaceKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.window?.identifier?.rawValue
                    == "cn.laogou.macflow.editor-window", NSApp.modalWindow == nil,
                  !event.targetsPresentedContent else { return event }
            if event.keyCode == 53, isCropping {
                discardCrop()
                return nil
            }
            if let textView = NSApplication.shared.keyWindow?.firstResponder as? NSTextView,
               textView.isEditable {
                return event
            }
            let exportModifiers = event.modifierFlags.intersection([
                .command, .control, .option,
            ])
            if event.keyCode == 7, // X
               exportModifiers == [.option],
               !event.isARepeat {
                guard !isCropping else { return nil }
                presentSelectedPrimaryRangeExport()
                return nil
            }
            guard event.keyCode == 49, !event.isARepeat else { return event }
            guard !isCropping else { return nil }
            // EDT-015: transport owns Space whenever the user is not typing.
            // A focused AppKit button/slider must not remain the first
            // responder and replay its own action on the next key press.
            NSApplication.shared.keyWindow?.makeFirstResponder(nil)
            // Release timeline-only selections/auditions before transport.
            // Posting synchronously ensures the normal playback request wins
            // over any pending camera-sync audition.
            NotificationCenter.default.post(
                name: .editorWillTogglePlaybackFromSpace,
                object: playbackController
            )
            // Media can be rebuilding after a sync-point edit. Do not discard
            // Space in that interval: queue the user's play request and start
            // as soon as the new generation is ready.
            playbackController.togglePlaybackFromUserIntent()
            return nil
        }
    }

    func consumePendingFullProjectExportIntent() {
        let intents = EditorSessionExportIntentStore.shared
        guard intents.hasPendingFullProjectExport(for: context.id),
              presentExport(scope: .fullProject) else { return }
        _ = intents.consumeFullProjectExport(for: context.id)
    }

    @discardableResult
    func presentExport(scope: EditorExportScope) -> Bool {
        guard !isCropping, !showsExportSheet else { return false }
        exportScope = scope
        hostActions.clearError()
        _ = editorStore.prepareForExternalAction(.export)
        showsExportSheet = true
        return true
    }

    func presentSelectedPrimaryRangeExport() {
        guard !isCropping, !showsExportSheet else { return }
        let sourceDuration = mediaSession.inventories.source.videoTimeRange?.duration ?? 0
        let map = try? EditorPrimaryTimelinePresentation.timelineMap(
            fullSourceDuration: sourceDuration,
            project: editorStore.project
        )
        guard let map else {
            hostActions.reportError("时间线尚未准备完成，暂时无法导出选区。")
            return
        }
        switch EditorExportScope.selectionResolution(in: map.segments, ids: selectedPrimarySegmentIDs) {
        case let .contiguous(scope):
            presentExport(scope: scope)
        case .nonContiguous:
            hostActions.reportError("多选了不相邻的片段，仅支持导出连续选区")
        case .empty:
            hostActions.reportError("请先选择一个或多个视频片段，再按 ⌥X 导出选区。")
        }
    }

    func synchronizePrimarySegmentSelection(with selection: EditorSelection?) {
        guard case let .primarySegment(id) = selection else {
            selectedPrimarySegmentIDs.removeAll()
            return
        }
        guard !selectedPrimarySegmentIDs.contains(id) else { return }
        selectedPrimarySegmentIDs = [id]
    }

    func removeSpaceKeyMonitor() {
        if let spaceKeyMonitor {
            NSEvent.removeMonitor(spaceKeyMonitor)
            self.spaceKeyMonitor = nil
        }
    }

    /// SwiftUI's title TextField lives in the full-size custom title bar. In
    /// that hierarchy, clicking the canvas or timeline does not consistently
    /// resign the field editor. Observe editor mouse-downs and end title
    /// editing only when the click is outside any text input; the original
    /// event is still delivered to the clicked control.
    func installTitleEditingMouseMonitor() {
        guard titleEditingMouseMonitor == nil else { return }
        titleEditingMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { event in
            guard event.window?.identifier?.rawValue
                    == "cn.laogou.macflow.editor-window",
                  !event.targetsPresentedContent else { return event }
            let targetsTextInput = (isEditingTitle && titleInputRegion.contains(event))
                || mouseEventTargetsTextInput(event)

            // NSTextView keeps its caret even after the user resumes working
            // on empty inspector/timeline chrome. End any editable field when
            // the click is genuinely outside another text input, restoring
            // S/Q/E/Space to the global editor shortcut router immediately.
            if !targetsTextInput,
               let textView = event.window?.firstResponder as? NSTextView,
               textView.isEditable {
                event.window?.makeFirstResponder(nil)
            }

            guard isEditingTitle, !targetsTextInput else { return event }
            DispatchQueue.main.async {
                if isEditingTitle { commitTitleEdit() }
            }
            return event
        }
    }

    func removeTitleEditingMouseMonitor() {
        if let titleEditingMouseMonitor {
            NSEvent.removeMonitor(titleEditingMouseMonitor)
            self.titleEditingMouseMonitor = nil
        }
    }

    func mouseEventTargetsTextInput(_ event: NSEvent) -> Bool {
        guard let window = event.window else { return false }
        return EditorTextInputHitTesting.targetsTextInput(at: event.locationInWindow, in: window)
    }

    func editorInspector(contentWidth: CGFloat, contentHeight: CGFloat) -> some View {
        EditorInspectorView(
            editorStore: editorStore,
            mediaSession: mediaSession,
            playbackController: playbackController,
            pointerEvents: context.media.pointerEvents,
            selectedInspector: selectedInspectorBinding,
            isCameraSyncEditing: $isCameraSyncEditing,
            visibleTimelineTracks: timelineTrackVisibilityBinding,
            isCropping: cropPresentation.inspectorMode == .cropInspector,
            cropDraft: cropDraftBinding,
            contentWidth: contentWidth,
            contentHeight: contentHeight,
            tabMovesDown: inspectorMovesDown,
            onChooseWallpaper: hostActions.chooseWallpaper,
            onImportWallpaperURL: hostActions.importWallpaper(from:),
            onListCustomWallpapers: hostActions.listCustomWallpapers,
            onRemoveCustomWallpaper: hostActions.removeCustomWallpaper(relativePath:),
            wallpaperURL: context.wallpaperURL(for:),
            onError: hostActions.reportError
        )
    }

}
