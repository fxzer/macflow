import AppKit
import AVFoundation
import QuartzCore
import SwiftUI

/// Both completion pages keep the same bottom action geometry while their
/// content crossfades. The shared native window is anchored at that bottom edge.
enum RecordingCompletionLayout {
    static let inset: CGFloat = 8
    static let actionSpacing: CGFloat = 6
    static let actionHeight: CGFloat = 44
}

/// A finished take stays outside the editor until the user chooses its next step.
@MainActor
final class RecordingCompletionWindowController {
    private var panel: RecordingCompletionPanel?
    private var contentHost: RecordingCompletionHostingView?
    private var entranceSurface: RecordingCompletionSurfaceView?
    private var sessionID: UUID?
    private var entranceID: UUID?
    private let pageTransition = RecordingCompletionTransition()
    private var decision: AppDialog?
    private var decisionHost: RecordingDecisionHostingView?
    private var decisionReply: (@MainActor (AppDialog.Response) -> Void)?
    private weak var model: AppModel?

    func show(model: AppModel, preferredScreen: NSScreen?) {
        guard sessionID != model.editorSessionID || panel == nil else { return }
        close()
        self.model = model
        let visible = (preferredScreen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
        let width = min(392, visible.width - 40)
        // Reserve room for shadow margins and an inline failure notice too.
        let previewHeight = min((width - 16) * 9 / 16, max(48, visible.height - 350))
        let window = RecordingCompletionPanel(contentRect: .zero,
            styleMask: [.borderless], backing: .buffered, defer: false)
        appLocalizeWindowTitle(window, "录制完成")
        window.identifier = NSUserInterfaceItemIdentifier("macflow.recording-completion")
        window.isOpaque = false
        window.backgroundColor = .clear
        // Shadow follows the single native contour outside its hit bounds.
        window.hasShadow = true
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.hidesOnDeactivate = false
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = false
        window.completionController = self
        window.level = .floating
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        // Part of the recording workflow, so it shares the recorder's glass.
        window.appearance = nil
        window.onCloseRequest = { [weak self, weak model, weak window] in
            guard let self, let model else { return }
            if self.decision != nil {
                self.cancelDecision()
                return
            }
            // 关闭卡片即静默收起并保留自动归档项目，不再弹出二次确认或抢占前台焦点。
            Task { await model.requestCloseCompletedRecording(relativeTo: window) }
        }
        window.onDecisionReturn = { [weak self] in self?.chooseDefaultDecision() }
        let card = RecordingCompletionCard(model: model, width: width,
            previewHeight: previewHeight, close: { [weak window] in window?.onCloseRequest?() },
            export: { [weak model] in
                guard let model else { return }
                WindowCoordinator.openCompletedRecordingForExport(model: model)
            },
            layoutChanged: { [weak self] in self?.resizeToFit(visible: visible) })
        let host = RecordingCompletionHostingView(rootView: card)
        host.sizingOptions = [.intrinsicContentSize]
        host.wantsLayer = true
        host.frame.size = host.fittingSize
        let motionSurface = RecordingCompletionSurfaceView(resultView: host)
        // AppKit owns the contentView's backing layer. Animate a child so
        // ordering the window cannot reset the entrance transform.
        let root = NSView()
        root.wantsLayer = true
        motionSurface.autoresizingMask = [.width, .height]
        root.addSubview(motionSurface)
        window.contentView = root
        contentHost = host
        entranceSurface = motionSurface
        panel = window
        sessionID = model.editorSessionID
        resizeToFit(visible: visible, anchorsToCorner: true)
        FirstUseTourController.controller(for: .recorder).suspend()
        FirstUseTourController.controller(for: .editor).suspend()
        presentFromScreenEdge(window)
    }

    /// Keep the native window on its destination display. Translating its
    /// clipped contents gives a real edge entrance without briefly showing the
    /// card on the neighbouring monitor or letting AppKit clamp an offscreen
    /// window back into place.
    private func presentFromScreenEdge(_ window: RecordingCompletionPanel) {
        guard let layer = entranceSurface?.layer else {
            window.orderFrontRegardless()
            return
        }
        let reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let travel = window.frame.width + 28
        // Resolve both hosting views while hidden, before the first visible
        // commit. Never order a resting card and attach its motion next turn.
        window.contentView?.layoutSubtreeIfNeeded()
        entranceSurface?.layoutCards()
        window.contentView?.displayIfNeeded()
        let id = UUID()
        entranceID = id
        let motion = CABasicAnimation(keyPath: reducesMotion ? "opacity" : "transform.translation.x")
        motion.fromValue = reducesMotion ? 0 : travel
        motion.toValue = reducesMotion ? 1 : 0
        motion.duration = reducesMotion ? 0.14 : 0.38
        motion.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.72, 0.18, 1)
        // The visible layer moves while AppKit's hit rectangles stay at the
        // destination. Keep work clicks passing through until it settles.
        window.ignoresMouseEvents = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak window] in
            Task { @MainActor in
                guard let self, let window, self.panel === window,
                      self.entranceID == id else { return }
                self.entranceID = nil
                window.ignoresMouseEvents = false
                window.invalidateShadow()
            }
        }
        layer.opacity = 1
        layer.transform = CATransform3DIdentity
        layer.add(motion, forKey: "recording-completion-entrance")
        window.orderFrontRegardless()
        CATransaction.commit()
    }

    func bringToFront() {
        guard let panel else { return }
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main ?? NSScreen.screens.first {
            let size = panel.frame.size
            panel.setFrame(RecorderPanelPolicy.frameForRequestedScreen(
                savedFrame: panel.frame,
                layout: RecorderIslandLayout(canvasSize: size, placementSize: size),
                visibleFrame: screen.visibleFrame
            ), display: true, animate: false)
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func hide() {
        guard let panel, !panel.blocksPointerActions else { return }
        // 隐藏窗口不结束确认、不保存或删除，也不销毁当前页面。
        panel.orderOut(nil)
    }

    var hasPendingDecision: Bool { decision != nil }

    func close() {
        pageTransition.stop()
        decisionReply = nil
        decision = nil
        decisionHost = nil
        panel?.completionController = nil
        panel?.onDecisionReturn = nil
        entranceID = nil
        entranceSurface?.layer?.removeAllAnimations()
        panel?.onCloseRequest = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        contentHost = nil
        entranceSurface = nil
        panel?.close()
        panel = nil
        sessionID = nil
        model = nil
    }

    private func resizeToFit(visible: NSRect, anchorsToCorner: Bool = false) {
        guard let panel, let contentHost, let entranceSurface else { return }
        contentHost.layoutSubtreeIfNeeded()
        let size = contentHost.fittingSize
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentHost.setFrameSize(size)
        if decision == nil {
            let currentScreen = panel.screen?.visibleFrame ?? visible
            let anchor = anchorsToCorner ? visible.insetBy(dx: 28, dy: 28) : panel.frame
            let proposed = NSRect(x: anchor.maxX - size.width, y: anchor.minY,
                                  width: size.width, height: size.height)
            panel.setFrame(RecorderPanelPolicy.frame(centeredOn: proposed, contentSize: size,
                                                     visibleFrame: currentScreen), display: false)
        }
        entranceSurface.layoutCards()
        CATransaction.commit()
        panel.invalidateShadow()
    }

    func presentDecision(_ dialog: AppDialog,
                                     respond: @escaping @MainActor (AppDialog.Response) -> Void) -> Bool {
        guard let panel, let contentHost, let entranceSurface, decision == nil else { return false }
        // Explicit interaction can finish an automatic edge entrance, but
        // never lets its delayed callback reset a later transition's state.
        entranceID = nil
        entranceSurface.layer?.removeAllAnimations()
        entranceSurface.layer?.transform = CATransform3DIdentity
        entranceSurface.layer?.opacity = 1
        panel.ignoresMouseEvents = false
        panel.blocksPointerActions = true
        decision = dialog
        decisionReply = respond
        let host = RecordingDecisionHostingView(rootView: AppDialogCard(
            dialog: dialog, input: AppDialogInput(dialog.input ?? ""), width: panel.frame.width,
            drawsSurface: false, hide: { [weak self] in self?.hide() },
            respond: { [weak self] response in self?.chooseDecision(response) }))
        host.sizingOptions = [.intrinsicContentSize]
        host.wantsLayer = true
        host.isHidden = true
        host.alphaValue = 0
        host.frame.size = host.fittingSize
        decisionHost = host
        entranceSurface.setDecisionView(host)
        pageTransition.start(window: panel, surface: entranceSurface, from: contentHost, to: host,
                             targetFrame: frame(for: host.fittingSize)) { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel else { return }
            self.contentHost?.isHidden = true
            panel.blocksPointerActions = false
            panel.makeFirstResponder(nil)
        }
        return true
    }

    func cancelDecision() {
        guard let decision else { return }
        chooseDecision(.init(actionID: decision.cancelActionID))
    }

    private func chooseDefaultDecision() {
        guard let decision, let action = decision.actions.first(where: { $0.id == decision.defaultActionID }),
              decision.isEnabled(action, input: "") else { return }
        chooseDecision(.init(actionID: action.id))
    }

    private func chooseDecision(_ response: AppDialog.Response) {
        guard let decision, let reply = decisionReply, panel?.blocksPointerActions == false else { return }
        decisionReply = nil
        if response.actionID == nil || response.actionID == decision.cancelActionID {
            returnToResult { reply(response) }
        } else {
            // Keep the same decision card while save/trash crosses its I/O
            // barrier. The model's defer returns here on failure; success
            // closes the completion window through the normal phase change.
            panel?.blocksPointerActions = true
            reply(response)
        }
    }

    func finishDecision() {
        guard model?.phase == .recordingComplete, decision != nil, decisionReply == nil else { return }
        returnToResult()
    }

    private func returnToResult(completion: @escaping () -> Void = {}) {
        guard let panel, let contentHost, let entranceSurface, let decisionHost else {
            completion()
            return
        }
        panel.blocksPointerActions = true
        contentHost.alphaValue = 0
        contentHost.isHidden = false
        contentHost.layoutSubtreeIfNeeded()
        contentHost.setFrameSize(contentHost.fittingSize)
        pageTransition.start(window: panel, surface: entranceSurface, from: decisionHost, to: contentHost,
                             targetFrame: frame(for: contentHost.fittingSize)) { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel else { completion(); return }
            self.entranceSurface?.setDecisionView(nil)
            self.decisionHost = nil
            self.decision = nil
            panel.blocksPointerActions = false
            panel.makeFirstResponder(nil)
            completion()
        }
    }

    private func frame(for size: NSSize) -> NSRect {
        guard let panel else { return .zero }
        let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? panel.frame
        let proposed = NSRect(x: panel.frame.maxX - size.width, y: panel.frame.minY,
                              width: size.width, height: size.height)
        return RecorderPanelPolicy.frame(centeredOn: proposed, contentSize: size, visibleFrame: visible)
    }
}

/// The result is shown without activating the app. Its first click should
/// perform the chosen action, rather than being consumed as activation.
private final class RecordingCompletionHostingView: NSHostingView<RecordingCompletionCard> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { true }
}

private final class RecordingDecisionHostingView: NSHostingView<AppDialogCard> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { true }
}

private struct RecordingCompletionCard: View {
    @ObservedObject var model: AppModel
    let width: CGFloat
    let previewHeight: CGFloat
    let close: () -> Void
    let export: () -> Void
    let layoutChanged: () -> Void
    @State private var image: CGImage?
    @State private var duration: TimeInterval?
    @State private var dimensions: CGSize?
    @State private var loadingPreview = true
    @State private var loadedPreviewSessionID: UUID?

    @State private var arrived = false
    @State private var isEditingTitle = false
    @State private var titleDraft = ""
    @State private var titleHovered = false
    @FocusState private var titleFieldFocused: Bool

    /// The take itself is the card: its first frame, what it is called, and
    /// the actions that can be done with it.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(RecorderStyle.silver)
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                        .transition(.opacity.combined(with: .scale(scale: 1.04)))
                } else if loadingPreview {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "film").font(.system(size: 20, weight: .medium))
                        .foregroundStyle(RecorderStyle.faint)
                        .accessibilityLabel("预览暂不可用")
                }
            }
            // A wide window thumbnail must not enlarge the stack's reported
            // width and shift every row outside the native card's viewport.
            .frame(width: width - RecordingCompletionLayout.inset * 2, height: previewHeight)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("录制画面预览")
            .overlay(alignment: .bottomLeading) {
                if !metadata.isEmpty {
                    Text(metadata).font(.system(size: 10.5, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(RecorderStyle.mediaInk)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(RecorderStyle.mediaOverlay, in: Capsule())
                        .padding(10)
                }
            }
            .overlay(alignment: .topLeading) {
                Button {
                    cancelTitleEdit()
                    Task { await model.rerecordCompletedRecording() }
                } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(RecorderStyle.mediaInk)
                        .frame(width: 26, height: 26)
                        .background(RecorderStyle.mediaOverlay, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 13))
                .help(appLocalized("丢弃并重新录制"))
                .accessibilityLabel(appLocalized("丢弃并重新录制"))
                .accessibilityIdentifier("recording.completion.rerecord")
                .disabled(model.isResolvingCompletedRecording)
                .padding(10)
            }
            .overlay(alignment: .topTrailing) {
                Button {
                    commitTitleEditIfNeeded()
                    close()
                } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(RecorderStyle.mediaInk)
                        .frame(width: 26, height: 26)
                        .background(RecorderStyle.mediaOverlay, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 13))
                .help(appLocalized("收起卡片（项目已自动保存）"))
                .accessibilityLabel(appLocalized("收起卡片（项目已自动保存）"))
                .accessibilityIdentifier("recording.completion.close")
                .disabled(model.isResolvingCompletedRecording)
                .padding(10)
            }
            .animation(RecorderMotion.settle, value: image != nil)

            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RecorderStyle.switchTint)
                    .scaleEffect(arrived || RecorderMotion.reduces ? 1 : 0.3)
                    .opacity(arrived ? 1 : 0)
                    .accessibilityLabel("录制完成")
                titleEditor
                if !isEditingTitle {
                    Spacer(minLength: 6)
                    Text(appLocalized("已自动保存"))
                        .font(.appUI(size: 11, weight: .medium))
                        .foregroundStyle(RecorderStyle.faint)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10).padding(.top, 14)

            if let error = model.errorMessage, !error.isEmpty {
                ScrollView {
                    Text(error)
                        .font(.appUI(size: 12)).foregroundStyle(RecorderStyle.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .frame(height: 56).padding(.horizontal, 10).padding(.top, 8)
            }

            HStack(spacing: RecordingCompletionLayout.actionSpacing) {
                Button {
                    cancelTitleEdit()
                    Task { await model.discardCompletedRecording(resumingLiveInputs: true) }
                } label: {
                    Text(model.isResolvingCompletedRecording && model.recorderTransitionStage == .discardingRecording
                        ? model.recorderTransitionStage.title : appLocalized("丢弃"))
                        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                }
                .buttonStyle(RecorderPillButtonStyle(kind: .destructive))
                .help(appLocalized("移到废纸篓（可在废纸篓中找回）"))
                .accessibilityIdentifier("recording.completion.discard")

                Button {
                    commitTitleEditIfNeeded()
                    export()
                } label: {
                    Text(appLocalized("导出成片"))
                        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                }
                .buttonStyle(RecorderPillButtonStyle(kind: .soft))
                .help(appLocalized("导出成片"))
                .accessibilityIdentifier("recording.completion.export")

                Button {
                    commitTitleEditIfNeeded()
                    model.editCompletedRecording()
                } label: {
                    Text("进入编辑")
                        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                }
                .buttonStyle(RecorderPillButtonStyle(kind: .primary))
                .keyboardShortcut(isEditingTitle ? nil : .defaultAction)
                .accessibilityIdentifier("recording.completion.edit")
            }
            .frame(height: RecordingCompletionLayout.actionHeight)
            .disabled(model.isResolvingCompletedRecording)
            .padding(.top, 14)
        }
        .foregroundStyle(RecorderStyle.ink)
        .padding(RecordingCompletionLayout.inset).frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            withAnimation(RecorderMotion.reduces ? nil : .spring(response: 0.42, dampingFraction: 0.6).delay(0.25)) { arrived = true }
        }
        .appControlFocusAppearance()
        .accessibilityIdentifier("recording.completion.card")
        .task(id: model.recordingURL) { await loadPreview() }
        .onChange(of: model.errorMessage) { _, _ in
            DispatchQueue.main.async { layoutChanged() }
        }
    }

    @ViewBuilder
    private var titleEditor: some View {
        if isEditingTitle {
            TextField(appLocalized("项目名称"), text: $titleDraft)
                .textFieldStyle(.plain)
                .font(.appUI(size: 14, weight: .semibold))
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(RecorderStyle.well, in: Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(RecorderStyle.switchTint.opacity(0.55), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .focused($titleFieldFocused)
                .accessibilityLabel(appLocalized("项目名称"))
                .accessibilityIdentifier("recording.completion.title.field")
                .onSubmit(commitTitleEdit)
                .onExitCommand(perform: cancelTitleEdit)
                .onChange(of: titleFieldFocused) { wasFocused, focused in
                    if wasFocused && !focused { commitTitleEdit() }
                }
        } else {
            Button(action: beginTitleEdit) {
                HStack(spacing: 6) {
                    Text(model.project.title)
                        .font(.appUI(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    AppLineIcon(kind: .pencil, size: 11)
                        .foregroundStyle(RecorderStyle.muted)
                        .opacity(titleHovered ? 1 : 0.45)
                }
                .padding(.horizontal, 6)
                .frame(height: 26)
                .background(
                    Capsule(style: .continuous)
                        .fill(titleHovered ? RecorderStyle.well : .clear)
                )
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(model.isResolvingCompletedRecording)
            .onHover { titleHovered = $0 }
            .help(appLocalized("点击重命名"))
            .accessibilityLabel(appLocalized("点击重命名"))
            .accessibilityValue(model.project.title)
            .accessibilityIdentifier("recording.completion.title")
        }
    }

    private func beginTitleEdit() {
        guard !model.isResolvingCompletedRecording else { return }
        titleDraft = model.project.title
        isEditingTitle = true
        DispatchQueue.main.async {
            titleFieldFocused = true
        }
    }

    private func cancelTitleEdit() {
        guard isEditingTitle else { return }
        isEditingTitle = false
        titleDraft = model.project.title
        titleFieldFocused = false
    }

    private func commitTitleEdit() {
        guard isEditingTitle else { return }
        let draft = titleDraft
        isEditingTitle = false
        titleFieldFocused = false
        _ = model.renameCompletedRecording(to: draft)
    }

    private func commitTitleEditIfNeeded() {
        if isEditingTitle { commitTitleEdit() }
    }

    private var metadata: String {
        var values: [String] = []
        if let duration, duration.isFinite {
            let seconds = Int(max(duration, 0))
            values.append(String(format: "%02d:%02d", seconds / 60, seconds % 60))
        }
        if let dimensions {
            values.append("\(Int(dimensions.width.rounded())) × \(Int(dimensions.height.rounded()))")
        }
        return values.isEmpty ? appLocalized("屏幕录制") : values.joined(separator: " · ")
    }

    @MainActor
    private func loadPreview() async {
        if loadedPreviewSessionID == model.editorSessionID, image != nil {
            return
        }
        image = nil
        duration = nil
        dimensions = nil
        loadingPreview = true
        guard let url = model.recordingURL else { loadingPreview = false; return }
        loadedPreviewSessionID = model.editorSessionID
        let asset = AVURLAsset(url: url)
        do {
            let loadedDuration = try await asset.load(.duration).seconds
            let track = try await asset.loadTracks(withMediaType: .video).first
            if let track {
                let size = try await track.load(.naturalSize)
                let transform = try await track.load(.preferredTransform)
                let rect = CGRect(origin: .zero, size: size).applying(transform)
                try Task.checkCancellation()
                dimensions = CGSize(width: abs(rect.width), height: abs(rect.height))
            }
            duration = loadedDuration
            let request = RecordingCompletionPreviewRequest(asset: asset)
            let frame = try await request.load()
            try Task.checkCancellation()
            image = frame
        } catch is CancellationError { return }
        catch { /* A missing thumbnail must never block saving or editing. */ }
        guard !Task.isCancelled else { return }
        loadingPreview = false
    }
}

/// One bounded still-frame decode; the generator is isolated to this request.
private final class RecordingCompletionPreviewRequest: @unchecked Sendable {
    private let generator: AVAssetImageGenerator

    init(asset: AVAsset) {
        generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 960, height: 540)
    }

    func load() async throws -> CGImage {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await generator.image(at: .zero).image
        } onCancel: {
            self.generator.cancelAllCGImageGeneration()
        }
    }
}
