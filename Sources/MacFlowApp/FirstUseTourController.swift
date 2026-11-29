import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class FirstUseTourController {
    private static var controllers: [FirstUseTourKind: FirstUseTourController] = [:]
    // Focus notifications may resume a temporarily suspended tour. A complete
    // permission-page visit needs a stronger gate, including its opening film
    // and System Settings round trip, even for an already-authorized install.
    private static var permissionPageIsPresented = false
    private static var permissionIntroIsActive = false
    private static var appDialogIsPresented = false
    static func setAppDialogPresented(_ presented: Bool) {
        appDialogIsPresented = presented
        for controller in controllers.values {
            if presented { controller.suspend() }
            else { controller.resume() }
        }
    }
    static func setPermissionIntroActive(_ active: Bool) {
        guard permissionIntroIsActive != active else { return }
        permissionIntroIsActive = active
        if active {
            controllers[.permissions]?.suspend()
        }
    }
    static func setPermissionPagePresented(_ presented: Bool) {
        guard permissionPageIsPresented != presented else { return }
        permissionPageIsPresented = presented
        for kind in [FirstUseTourKind.recorder, .editor] {
            guard let controller = controllers[kind] else { continue }
            if presented { controller.suspend() }
            else { controller.resume() }
        }
    }
    static func controller(for kind: FirstUseTourKind) -> FirstUseTourController {
        if let controller = controllers[kind] { return controller }
        let controller = FirstUseTourController(kind: kind)
        controllers[kind] = controller
        return controller
    }

    private final class WeakAnchor {
        weak var view: FirstUseTourAnchorView?
        init(_ view: FirstUseTourAnchorView) { self.view = view }
    }
    let kind: FirstUseTourKind
    private weak var host: FirstUseTourAnchorView?
    private weak var owner: NSWindow?
    private var targets: [String: WeakAnchor] = [:]
    private var index = 0
    private var completed: Bool
    private var updatePending = false
    private var observers: [NSObjectProtocol] = []
    private var keyMonitor: Any?
    private var shadePanel: NSPanel?
    private var cardPanel: FirstUseTourPanel?
    private var startTask: Task<Void, Never>?
    private var isSuspended = false
    private var isDismissing = false
    private var dismissGeneration: UInt64 = 0
    private var permissionFlow: PermissionTourFlow?
    private var permissionOpenSettings: ((PermissionTourFlow.Step) -> Void)?
    private var permissionContinue: (() -> Void)?
    private var permissionRefresh: (() async -> PermissionTourFlow.Access)?
    private var permissionReturnTask: Task<Void, Never>?
    private var lastTarget = CGRect.null
    private var lastCardIndex = -1
    private var needsEntrance = false
    private var isHandedOffFromIntro = false
    /// The guide has not been finished or skipped, so it will present itself
    /// as soon as its page allows.
    var isPending: Bool { !completed }
    private var preferenceKey: String { "onboarding.tour.\(kind.rawValue).completed" }
    private var isBlockedByModalSurface: Bool {
        Self.appDialogIsPresented
            || (kind != .permissions && Self.permissionPageIsPresented)
            || (kind == .permissions && Self.permissionIntroIsActive)
    }

    private init(kind: FirstUseTourKind) {
        self.kind = kind
        completed = UserDefaults.standard.bool(forKey: "onboarding.tour.\(kind.rawValue).completed")
    }

    func configurePermissions(access: PermissionTourFlow.Access, isReview: Bool,
                              openSettings: @escaping (PermissionTourFlow.Step) -> Void,
                              onContinue: @escaping () -> Void,
                              refresh: @escaping () async -> PermissionTourFlow.Access) {
        guard kind == .permissions else { return }
        permissionReturnTask?.cancel()
        permissionReturnTask = nil
        permissionFlow = PermissionTourFlow(access: access, isReview: isReview)
        permissionOpenSettings = openSettings
        permissionContinue = onContinue
        permissionRefresh = refresh
        index = permissionFlow?.step.rawValue ?? 0
        lastCardIndex = -1
        requestUpdate()
    }

    func updatePermissions(_ access: PermissionTourFlow.Access) {
        guard var flow = permissionFlow, flow.access != access else { return }
        flow.update(access)
        permissionFlow = flow
        if index == flow.step.rawValue { lastCardIndex = -1 }
        index = flow.step.rawValue
        requestUpdate()
    }

    func beginPermissionSettings(_ step: PermissionTourFlow.Step) {
        permissionFlow?.openedSettings(for: step)
        index = permissionFlow?.step.rawValue ?? index
        suspend()
    }

    func completePermissions() {
        guard kind == .permissions else { return }
        finish()
    }

    private func refreshPermissionsOnReturn() {
        guard permissionReturnTask == nil, let refresh = permissionRefresh,
              NSApp.isActive, owner?.isVisible == true, host?.enabled == true,
              NSApp.keyWindow === owner || NSApp.keyWindow === cardPanel else { return }
        permissionReturnTask = Task { @MainActor [weak self] in
            let access = await refresh()
            guard let self, !Task.isCancelled else { return }
            self.permissionReturnTask = nil
            guard NSApp.isActive, self.owner?.isVisible == true,
                  NSApp.keyWindow === self.owner || NSApp.keyWindow === self.cardPanel else { return }
            self.permissionFlow?.returnedFromSettings(access: access)
            self.index = self.permissionFlow?.step.rawValue ?? self.index
            self.lastCardIndex = -1
            self.isSuspended = false
            self.requestUpdate()
        }
    }

    func prepareReplay() {
        completed = false
        index = 0
        suspend()
    }

    func replay() {
        prepareReplay()
        resume()
    }

    /// Called before opening System Settings or a modal App surface. Never keep
    /// a tutorial panel above an OS permission/password dialog.
    func suspend() { isSuspended = true; dismissPanels() }
    func resume() {
        guard !isDismissing, !completed, !isBlockedByModalSurface else { return }
        if kind == .permissions, permissionFlow?.settingsStep != nil {
            refreshPermissionsOnReturn()
            return
        }
        isSuspended = false
        requestUpdate()
    }
    func resumeImmediately(handedOffFromIntro: Bool = false) {
        guard !isDismissing, !completed, !isBlockedByModalSurface else { return }
        if kind == .permissions, permissionFlow?.settingsStep != nil {
            refreshPermissionsOnReturn()
            return
        }
        isSuspended = false
        updatePending = false
        isHandedOffFromIntro = handedOffFromIntro
        update()
    }

    func attach(_ view: FirstUseTourAnchorView) {
        if let target = view.target {
            if targets[target]?.view !== view { targets[target] = WeakAnchor(view) }
        } else {
            host = view
            if owner !== view.window { observe(view.window) }
        }
        guard !completed else { return }
        requestUpdate()
    }

    func detach(_ view: FirstUseTourAnchorView) {
        if host === view {
            host = nil
            observe(nil)
            dismissPanels()
        }
        if let target = view.target, targets[target]?.view === view { targets.removeValue(forKey: target) }
    }

    private func observe(_ window: NSWindow?) {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        owner = window
        guard let window else { return }
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification,
                     NSWindow.didChangeOcclusionStateNotification,
                     NSWindow.didDeminiaturizeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.requestUpdate() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willMoveNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismissPanels() }
        })
        for name in [NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismissPanels() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.resume() }
        })
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didChangeScreenParametersNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resume() }
            })
        }
        for name in [NSApplication.didResignActiveNotification, NSApplication.didHideNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismissPanels() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let next = NSApp.keyWindow,
                      next !== self.owner, next !== self.cardPanel else { return }
                self.suspend()
            }
        })
    }

    private func requestUpdate() {
        guard !completed, !isSuspended, !isBlockedByModalSurface, !updatePending else { return }
        updatePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.updatePending = false
            self.update()
        }
    }

    private func update() {
        // A layout update queued before opening Settings must not cancel the
        // fresh permission check that is resuming this suspended tour.
        guard !isSuspended, !isBlockedByModalSurface else { return }
        guard !completed, let host, host.enabled, let owner, owner.isVisible,
              !owner.isMiniaturized, NSApp.isActive, !NSApp.isHidden,
              let screen = owner.screen else { dismissPanels(); return }
        guard NSApp.keyWindow == nil || NSApp.keyWindow === owner || NSApp.keyWindow === cardPanel else {
            dismissPanels(); return
        }
        var step = kind.steps[index]
        if let flow = permissionFlow, flow.step != .ready, flow.access.grants(flow.step) {
            step = FirstUseTourStep(step.target, step.title,
                flow.step == .screen ? "屏幕录制已授权，无需重复设置。可以继续查看下一步。"
                    : "辅助功能已授权，无需重复设置。可以继续查看下一步。", step.symbol, side: step.side)
        }
        guard let anchor = targets[step.target]?.view, anchor.window === owner,
              anchor.bounds.width > 0, anchor.bounds.height > 0 else { return }
        let target = owner.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let screenBounds = screen.frame
        let visible = screen.visibleFrame.insetBy(dx: 14, dy: 14)
        if cardPanel == nil {
            if kind == .permissions {
                // The permission window has already settled into place during the introduction handoff.
                // Create panels immediately without the 350ms delay to eliminate the dimmer gap.
                makePanels()
            } else {
                guard startTask == nil else { return }
                startTask = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                    guard let self else { return }
                    self.startTask = nil
                    guard !self.isSuspended, !self.isBlockedByModalSurface,
                          self.host?.enabled == true, self.owner?.isVisible == true, NSApp.isActive,
                          NSApp.keyWindow == nil || NSApp.keyWindow === self.owner else { return }
                    self.makePanels()
                    self.requestUpdate()
                }
                return
            }
        }
        guard let shadePanel, let cardPanel else { return }
        let cardWidth = min(320, visible.width)
        let changedStep = lastCardIndex >= 0 && index != lastCardIndex
        if index != lastCardIndex {
            let content = FirstUseTourCard(step: step, index: index, count: kind.steps.count,
                                          onPrevious: { [weak self] in self?.move(-1) },
                                          onNext: { [weak self] in self?.move(1) },
                                          onSkip: { [weak self] in self?.finish() },
                                          primaryTitle: permissionPrimaryTitle,
                                          showsPrevious: permissionFlow?.isReview ?? true)
            cardPanel.contentView = NSHostingView(rootView: content.frame(width: cardWidth).appControlFocusAppearance())
            lastCardIndex = index
        }
        let height = max(160, cardPanel.contentView?.fittingSize.height ?? 190)
        let cardFrame = Self.cardFrame(target: target, size: CGSize(width: cardWidth, height: height), visible: visible, side: step.side)
        let maskFrame = kind == .editor ? owner.frame : screenBounds
        shadePanel.setFrame(maskFrame, display: false)
        shadePanel.contentView?.layoutSubtreeIfNeeded()
        let reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if let shade = shadePanel.contentView as? FirstUseTourShadeView {
            // Between steps the spotlight glides to its next control; window
            // moves and layout changes still track the live target exactly.
            shade.show(target: target.offsetBy(dx: -maskFrame.minX, dy: -maskFrame.minY),
                       highlight: anchor.highlight, glides: changedStep && !reducesMotion)
        }
        // Keep the real target aligned during window movement. Only a step
        // change gives the compact callout a short opacity transition.
        cardPanel.setFrame(cardFrame, display: true)
        cardPanel.contentView?.layoutSubtreeIfNeeded()
        if changedStep, !reducesMotion {
            // The callout lets the spotlight lead, then settles beside it.
            cardPanel.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = SpringMotion.Kind.insertion.duration
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.6, 0, 0.3, 1)
                cardPanel.animator().alphaValue = 1
            }
        }
        shadePanel.orderFront(nil)
        cardPanel.orderFront(nil)
        if isHandedOffFromIntro {
            isHandedOffFromIntro = false
            needsEntrance = false
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                cardPanel.alphaValue = 1
            } else {
                cardPanel.alphaValue = 0
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = SpringMotion.Kind.insertion.duration
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    cardPanel.animator().alphaValue = 1
                }
            }
        } else if needsEntrance {
            needsEntrance = false
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                shadePanel.alphaValue = 1
                cardPanel.alphaValue = 1
            } else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = SpringMotion.Kind.insertion.duration
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    shadePanel.animator().alphaValue = 1
                    cardPanel.animator().alphaValue = 1
                }
            }
        }
        if lastTarget != target {
            cardPanel.invalidateShadow()
            lastTarget = target
        }
    }

    private func makePanels() {
        guard let owner else { return }
        let screen = owner.screen ?? NSScreen.main
        let screenBounds = screen?.frame ?? owner.frame
        let maskFrame = kind == .editor ? owner.frame : screenBounds
        let shade = NSPanel(contentRect: maskFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        shade.ignoresMouseEvents = true
        shade.hasShadow = false
        shade.contentView = FirstUseTourShadeView(frame: NSRect(origin: .zero, size: maskFrame.size))
        let card = FirstUseTourPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        card.hasShadow = true
        for (offset, panel) in [(2, shade), (3, card)] {
            panel.sharingType = .readOnly
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = true
            panel.level = NSWindow.Level(rawValue: owner.level.rawValue + offset)
            panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
            panel.animationBehavior = .none
            owner.addChildWindow(panel, ordered: .above)
        }
        if isHandedOffFromIntro {
            shade.alphaValue = 1
            card.alphaValue = 0
            needsEntrance = false
        } else {
            shade.alphaValue = 0
            card.alphaValue = 0
            needsEntrance = true
        }
        shadePanel = shade; cardPanel = card
        card.onSkip = { [weak self] in self?.finish() }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53,
                  event.window === self.owner || event.window === self.cardPanel else { return event }
            self.finish()
            return nil
        }
    }

    private var permissionPrimaryTitle: String? {
        guard let flow = permissionFlow else { return nil }
        switch flow.primaryAction {
        case .openSettings: return appLocalized("前往系统设置")
        case .advance: return appLocalized("下一步")
        case .enter: return flow.isReview ? appLocalized("完成") : appLocalized("进入 MacFlow")
        }
    }

    private func move(_ direction: Int) {
        if var flow = permissionFlow {
            if direction < 0 {
                flow.previous()
            } else {
                switch flow.primaryAction {
                case let .openSettings(step):
                    permissionOpenSettings?(step)
                    return
                case .advance:
                    flow.advance()
                case .enter:
                    permissionContinue?()
                    return
                }
            }
            permissionFlow = flow
            index = flow.step.rawValue
            requestUpdate()
            return
        }
        let next = index + direction
        if next >= kind.steps.count { finish(); return }
        index = max(0, next)
        requestUpdate()
    }

    private func finish() {
        completed = true
        isSuspended = false
        UserDefaults.standard.set(true, forKey: preferenceKey)
        let restoresKey = cardPanel?.isKeyWindow == true
        dismissPanels(animated: true)
        if restoresKey, NSApp.isActive, owner?.isVisible == true { owner?.makeKeyAndOrderFront(nil) }
    }

    private func dismissPanels(animated: Bool = false) {
        guard !isDismissing else { return }
        isDismissing = true
        defer { isDismissing = false }
        dismissGeneration &+= 1
        let generation = dismissGeneration
        startTask?.cancel(); startTask = nil
        permissionReturnTask?.cancel(); permissionReturnTask = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        let panels: [NSPanel] = [cardPanel, shadePanel].compactMap { $0 }
        cardPanel = nil; shadePanel = nil
        lastCardIndex = -1; lastTarget = .null
        isHandedOffFromIntro = false
        for panel in panels {
            panel.parent?.removeChildWindow(panel)
            panel.ignoresMouseEvents = true
        }
        if animated && !SpringMotion.reducesMotion && !panels.isEmpty {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = SpringMotion.Kind.removal.duration
                context.timingFunction = SpringMotion.timingFunction
                for panel in panels {
                    panel.animator().alphaValue = 0
                }
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.dismissGeneration == generation else { return }
                    for panel in panels {
                        panel.orderOut(nil)
                        panel.contentView = nil
                        panel.close()
                    }
                }
            }
        } else {
            for panel in panels {
                panel.orderOut(nil)
                panel.contentView = nil
                panel.close()
            }
        }
    }

    static func cardFrame(target: CGRect, size: CGSize, visible: CGRect, side: FirstUseTourStep.Side) -> CGRect {
        let gap: CGFloat = 24
        let below = CGRect(x: target.midX - size.width / 2, y: target.minY - gap - size.height, width: size.width, height: size.height)
        let above = CGRect(x: target.midX - size.width / 2, y: target.maxY + gap, width: size.width, height: size.height)
        let left = CGRect(x: target.minX - gap - size.width, y: target.midY - size.height / 2, width: size.width, height: size.height)
        let right = CGRect(x: target.maxX + gap, y: target.midY - size.height / 2, width: size.width, height: size.height)
        let candidates: [CGRect] = switch side {
        case .below: [below, above, left, right]
        case .above: [above, below, left, right]
        case .left: [left, right, above, below]
        case .right: [right, left, above, below]
        }
        for candidate in candidates {
            let result = CGRect(x: min(max(candidate.minX, visible.minX), visible.maxX - size.width),
                                y: min(max(candidate.minY, visible.minY), visible.maxY - size.height),
                                width: size.width, height: size.height)
            if !result.intersects(target) { return result.integral }
        }
        return CGRect(x: visible.midX - size.width / 2, y: visible.minY, width: size.width, height: size.height).integral
    }
}
