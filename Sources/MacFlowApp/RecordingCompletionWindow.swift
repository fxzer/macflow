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
    private var dismissalID: UUID?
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
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        appLocalizeWindowTitle(window, "录制完成")
        window.identifier = NSUserInterfaceItemIdentifier("macflow.recording-completion")
        window.isOpaque = false
        window.backgroundColor = .clear
        // 透明画布内自绘阴影，避免 WindowServer 在过渡时反复重算阴影。
        window.hasShadow = false
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.hidesOnDeactivate = false
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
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
            guard !model.isExportingCompletedRecording else { return }
            // 关闭卡片即静默收起并保留自动归档项目，不再弹出二次确认或抢占前台焦点。
            Task { await model.requestCloseCompletedRecording(relativeTo: window) }
        }
        window.onDecisionReturn = { [weak self] in self?.chooseDefaultDecision() }
        let card = RecordingCompletionCard(model: model, width: width,
            previewHeight: previewHeight, close: { [weak window] in window?.onCloseRequest?() },
            export: { [weak model] in
                model?.exportCompletedRecording()
            },
            discard: { [weak model] restart in
                guard let model else { return }
                Task { @MainActor in
                    if restart { _ = await model.rerecordCompletedRecording() }
                    else { _ = await model.discardCompletedRecording(resumingLiveInputs: true) }
                }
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
        if reducesMotion { window.orderFrontRegardless(); return }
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

    func dismiss(animated: Bool = true) {
        guard let panel else { return }
        let reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard animated, !reducesMotion, panel.isVisible, let layer = entranceSurface?.layer else {
            close()
            return
        }
        guard dismissalID == nil else { return }
        let id = UUID()
        dismissalID = id
        entranceID = nil
        panel.ignoresMouseEvents = true
        let travel = panel.frame.width + 28
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = 0
        slide.toValue = travel
        slide.duration = SpringMotion.Kind.quick.duration
        slide.timingFunction = CAMediaTimingFunction(name: .easeIn)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
        fade.toValue = 0
        fade.duration = SpringMotion.Kind.removal.duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak panel] in
            Task { @MainActor in
                guard let self, let panel, self.panel === panel, self.dismissalID == id else { return }
                self.close()
            }
        }
        layer.transform = CATransform3DMakeTranslation(travel, 0, 0)
        layer.opacity = 0
        layer.add(slide, forKey: "recording-completion-exit-slide")
        layer.add(fade, forKey: "recording-completion-exit-fade")
        CATransaction.commit()
    }

    func close() {
        pageTransition.stop()
        decisionReply = nil
        decision = nil
        decisionHost = nil
        panel?.completionController = nil
        panel?.onDecisionReturn = nil
        entranceID = nil
        dismissalID = nil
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
        let cardSize = contentHost.fittingSize
        let size = RecordingCompletionSurfaceView.canvasSize(for: cardSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentHost.setFrameSize(cardSize)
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
            dialog: dialog, input: AppDialogInput(dialog.input ?? ""), width: panel.frame.width - RecordingCompletionSurfaceView.shadowInset * 2,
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

    private func frame(for cardSize: NSSize) -> NSRect {
        let size = RecordingCompletionSurfaceView.canvasSize(for: cardSize)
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
