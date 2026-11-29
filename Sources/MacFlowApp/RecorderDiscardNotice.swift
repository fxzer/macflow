import AppKit
import Combine
import QuartzCore
import SwiftUI

struct RecorderTransientNoticeAction: Equatable, @unchecked Sendable {
    let id: UUID
    let title: String
    let handler: @MainActor () -> Void

    init(
        id: UUID = UUID(),
        title: String,
        handler: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.title = title
        self.handler = handler
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title
    }
}

struct RecorderTransientNotice: Equatable, Sendable {
    let id: UUID
    let symbol: String
    let title: String
    let allowsRecordingPhase: Bool
    let action: RecorderTransientNoticeAction?

    init(
        id: UUID = UUID(),
        symbol: String = "checkmark.circle.fill",
        title: String,
        allowsRecordingPhase: Bool = false,
        action: RecorderTransientNoticeAction? = nil
    ) {
        self.id = id
        self.symbol = symbol
        self.title = title
        self.allowsRecordingPhase = allowsRecordingPhase
        self.action = action
    }

    static var recordingDiscarded: Self {
        Self(
            symbol: "checkmark.circle.fill",
            title: appLocalized("已丢弃录制 · 可在废纸篓找回")
        )
    }

    static func recordingDiscarded(undo: @escaping @MainActor () -> Void) -> Self {
        Self(
            symbol: "checkmark.circle.fill",
            title: appLocalized("已丢弃录制 · 可在废纸篓找回"),
            action: RecorderTransientNoticeAction(title: appLocalized("撤销"), handler: undo)
        )
    }

    static var recordingRestored: Self {
        Self(
            symbol: "checkmark.circle.fill",
            title: appLocalized("已恢复至录制历史")
        )
    }
}

enum RecorderTransientNoticePlacement {
    static let gap: CGFloat = 10
    static let shadowInset: CGFloat = 22
    static let preferredHeight: CGFloat = 34
    static let liftOffset: CGFloat = 6
    static let defaultDisplayDuration: TimeInterval = 1.5
    static let undoableDisplayDuration: TimeInterval = 5.5

    /// 计算轻提示透明画布窗口位置：默认紧贴主控制条上方 10pt，顶部放不下时翻到下方 10pt，横向保持在可视屏内。
    static func frame(
        noticeSize: CGSize,
        anchorCapsuleRect: CGRect,
        visibleFrame: CGRect
    ) -> CGRect {
        let safe = visibleFrame.insetBy(dx: 12, dy: 8)
        let width = max(1, ceil(noticeSize.width))
        let height = max(1, ceil(noticeSize.height))
        let minX = safe.minX
        let maxX = max(safe.minX, safe.maxX - width)
        let x = min(max((anchorCapsuleRect.midX - width / 2).rounded(), minX), maxX)

        let aboveY = (anchorCapsuleRect.maxY + gap).rounded()
        let belowY = (anchorCapsuleRect.minY - gap - height).rounded()
        let y: CGFloat
        if aboveY + height <= safe.maxY {
            y = aboveY
        } else if belowY >= safe.minY {
            y = belowY
        } else {
            let aboveSpace = max(0, safe.maxY - anchorCapsuleRect.maxY)
            let belowSpace = max(0, anchorCapsuleRect.minY - safe.minY)
            y = aboveSpace >= belowSpace ? max(safe.minY, safe.maxY - height) : safe.minY
        }

        return CGRect(x: x, y: y, width: width, height: height)
            .insetBy(dx: -shadowInset, dy: -shadowInset)
    }
}

private struct RecorderTransientNoticeView: View {
    let notice: RecorderTransientNotice
    let onAction: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: notice.symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(RecorderStyle.switchTint)
                .accessibilityHidden(true)
            Text(notice.title)
                .font(.appUI(size: 12.5, weight: .medium))
                .foregroundStyle(RecorderStyle.ink)
                .fixedSize()
            if let action = notice.action {
                Button(action.title) {
                    onAction()
                }
                .buttonStyle(.plain)
                .font(.appUI(size: 11.5, weight: .semibold))
                .foregroundStyle(RecorderStyle.ink)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(RecorderStyle.well, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(RecorderStyle.line, lineWidth: 0.5)
                }
                .contentShape(Capsule())
                .accessibilityIdentifier("recorder.transient-notice.action")
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, notice.action == nil ? 13 : 8)
        .frame(height: RecorderTransientNoticePlacement.preferredHeight)
        .modifier(RecorderSurface(
            radius: RecorderTransientNoticePlacement.preferredHeight / 2,
            castsShadow: true
        ))
        .padding(RecorderTransientNoticePlacement.shadowInset)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(notice.title)
        .accessibilityIdentifier("recorder.transient-notice")
        .appControlFocusAppearance()
    }
}

private final class RecorderNoticePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class RecorderNoticeWindowController {
    private var panel: RecorderNoticePanel?
    private var hostingView: NSHostingView<RecorderTransientNoticeView>?
    private var lifecycleTask: Task<Void, Never>?
    private var modelSubscriptions = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []
    private var presentationToken: UInt64 = 0

    func show(
        _ notice: RecorderTransientNotice,
        relativeTo anchorPanel: NSWindow,
        model: AppModel,
        duration: TimeInterval? = nil
    ) {
        let resolvedDuration = duration ?? (
            notice.action != nil
                ? RecorderTransientNoticePlacement.undoableDisplayDuration
                : RecorderTransientNoticePlacement.defaultDisplayDuration
        )
        dismiss(animated: false)
        presentationToken &+= 1
        let token = presentationToken

        installInterruptionObservers(
            anchorPanel: anchorPanel,
            model: model,
            allowsRecordingPhase: notice.allowsRecordingPhase
        )

        lifecycleTask = Task { @MainActor [weak self, weak anchorPanel, weak model] in
            // 留出 100ms 让从录制条切回主设置台的首帧布局落稳，避免刚浮出就随面板夹紧微移。
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled,
                  let self,
                  self.presentationToken == token,
                  let anchorPanel,
                  let model,
                  Self.canPresent(
                    anchorPanel: anchorPanel,
                    model: model,
                    allowsRecordingPhase: notice.allowsRecordingPhase
                  ) else {
                self?.clearObservers()
                return
            }

            self.presentPanel(notice, anchorPanel: anchorPanel, token: token)

            do {
                try await Task.sleep(for: .seconds(resolvedDuration))
            } catch {
                return
            }
            guard !Task.isCancelled, self.presentationToken == token else { return }
            self.dismiss(animated: true)
        }
    }

    func dismiss(animated: Bool) {
        lifecycleTask?.cancel()
        lifecycleTask = nil
        presentationToken &+= 1
        let token = presentationToken
        clearObservers()

        guard let panel else { return }
        if !animated || SpringMotion.reducesMotion || !panel.isVisible || panel.alphaValue <= 0.01 {
            panel.orderOut(nil)
            panel.alphaValue = 0
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = SpringMotion.Kind.removal.duration
            context.timingFunction = SpringMotion.timingFunction
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self, weak panel] in
            Task { @MainActor in
                guard let self, self.presentationToken == token else { return }
                panel?.orderOut(nil)
            }
        }
    }

    private func presentPanel(
        _ notice: RecorderTransientNotice,
        anchorPanel: NSWindow,
        token: UInt64
    ) {
        let root = RecorderTransientNoticeView(notice: notice) { [weak self] in
            guard let self, self.presentationToken == token else { return }
            self.dismiss(animated: true)
            notice.action?.handler()
        }
        let host: NSHostingView<RecorderTransientNoticeView>
        let noticePanel: RecorderNoticePanel
        if let existingPanel = panel, let existingHost = hostingView {
            existingHost.rootView = root
            host = existingHost
            noticePanel = existingPanel
        } else {
            host = NSHostingView(rootView: root)
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.clear.cgColor
            noticePanel = RecorderNoticePanel(
                contentRect: .zero,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            noticePanel.appearance = nil
            noticePanel.isOpaque = false
            noticePanel.backgroundColor = .clear
            noticePanel.hasShadow = false
            noticePanel.animationBehavior = .none
            noticePanel.hidesOnDeactivate = false
            noticePanel.isReleasedWhenClosed = false
            noticePanel.sharingType = .none
            noticePanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            noticePanel.contentView = host
            self.panel = noticePanel
            self.hostingView = host
        }
        noticePanel.ignoresMouseEvents = notice.action == nil

        host.layoutSubtreeIfNeeded()
        let fitted = host.fittingSize
        let contentSize = NSSize(
            width: max(1, ceil(fitted.width - RecorderTransientNoticePlacement.shadowInset * 2)),
            height: RecorderTransientNoticePlacement.preferredHeight
        )
        let islandFrame = (anchorPanel as? RecorderPanel)?.islandScreenFrame
        let anchorCapsuleRect: CGRect
        if let islandFrame, !islandFrame.isEmpty {
            anchorCapsuleRect = islandFrame
        } else {
            anchorCapsuleRect = RecorderPanelPolicy.frame(
                centeredOn: anchorPanel.frame,
                contentSize: RecorderPanelPolicy.setupSize,
                visibleFrame: nil
            )
        }
        let screen = anchorPanel.screen
            ?? NSScreen.screens.first(where: { $0.frame.intersects(anchorCapsuleRect) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let destination = RecorderTransientNoticePlacement.frame(
            noticeSize: contentSize,
            anchorCapsuleRect: anchorCapsuleRect,
            visibleFrame: visibleFrame
        )

        noticePanel.level = NSWindow.Level(
            rawValue: max(anchorPanel.level.rawValue + 1, NSWindow.Level.floating.rawValue)
        )
        noticePanel.setFrame(destination, display: false)
        host.frame = NSRect(origin: .zero, size: destination.size)
        noticePanel.alphaValue = 0
        noticePanel.order(.above, relativeTo: anchorPanel.windowNumber)

        let reducesMotion = SpringMotion.reducesMotion
        if reducesMotion {
            noticePanel.alphaValue = 1
            return
        }

        if let layer = host.layer {
            layer.removeAnimation(forKey: "noticeLift")
            let lift = CABasicAnimation(keyPath: "transform.translation.y")
            lift.fromValue = -RecorderTransientNoticePlacement.liftOffset
            lift.toValue = 0
            lift.duration = SpringMotion.Kind.insertion.duration
            lift.timingFunction = SpringMotion.timingFunction
            layer.add(lift, forKey: "noticeLift")
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = SpringMotion.Kind.insertion.duration
            context.timingFunction = SpringMotion.timingFunction
            noticePanel.animator().alphaValue = 1
        } completionHandler: { [weak self, weak noticePanel] in
            Task { @MainActor in
                guard let self, self.presentationToken == token else { return }
                noticePanel?.alphaValue = 1
            }
        }
    }

    private func installInterruptionObservers(
        anchorPanel: NSWindow,
        model: AppModel,
        allowsRecordingPhase: Bool
    ) {
        clearObservers()
        let dismissOnInterrupt: () -> Void = { [weak self] in
            self?.dismiss(animated: true)
        }

        model.$phase
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { phase in
                let allowed = phase == .setup || (allowsRecordingPhase && phase == .recording)
                if !allowed { dismissOnInterrupt() }
            }
            .store(in: &modelSubscriptions)

        model.$quickRecordingCountdown
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { countdown in
                if countdown != nil { dismissOnInterrupt() }
            }
            .store(in: &modelSubscriptions)

        model.$isWaitingForRerecordCamera
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { waiting in
                if waiting { dismissOnInterrupt() }
            }
            .store(in: &modelSubscriptions)

        model.captureSetup.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak model] _ in
                if model?.activeCaptureSelectionSource != nil { dismissOnInterrupt() }
            }
            .store(in: &modelSubscriptions)

        ProjectHistoryPresentationState.shared.$isPresented
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { presented in
                if presented { dismissOnInterrupt() }
            }
            .store(in: &modelSubscriptions)

        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: anchorPanel,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss(animated: true) }
        })

        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                if RecorderPopoverPresenter.shared.isPresented {
                    self?.dismiss(animated: true)
                }
            }
        })
    }

    private func clearObservers() {
        modelSubscriptions.removeAll()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    private static func canPresent(
        anchorPanel: NSWindow,
        model: AppModel,
        allowsRecordingPhase: Bool
    ) -> Bool {
        let phaseAllowed = model.phase == .setup || (allowsRecordingPhase && model.phase == .recording)
        return phaseAllowed
            && !model.isQuickRecordingPending
            && !model.showsRequiredPermissionGate
            && model.activeCaptureSelectionSource == nil
            && !RecorderPopoverPresenter.shared.isPresented
            && !ProjectHistoryPresentationState.shared.isPresented
            && anchorPanel.isVisible
            && anchorPanel.alphaValue > 0.05
    }
}
