import AppKit
import RecorderCore

/// 所有显示器共享一次选择会话。按下鼠标才锁定屏幕，重新框选才替换草稿。
@MainActor
final class CaptureAreaSelector {
    private var selectionWindows: [UInt32: CaptureAreaSelectionWindow] = [:]
    private var recordingOverlayWindow: NSWindow?
    private var activeToken: CaptureSelectionToken?
    private var completion: ((CaptureSelectionToken, CaptureAreaSelectionOutcome) -> Void)?
    private var escapeKeyMonitor: Any?
    private var globalEscapeKeyMonitor: Any?
    private var screenParametersObserver: NSObjectProtocol?
    private var pointerMonitor: Any?
    private var activeDisplay: CaptureDisplayIdentity?
    private var hasDraft = false
    private var activeSelectionChanged: ((NormalizedRect?) -> Void)?
    private let transition = CaptureSelectionTransition()
    var onSelectionChanged: ((NormalizedRect?) -> Void)?

    func start(
        on displayID: UInt32?,
        displays: [CaptureDisplay],
        initialSelection: CaptureAreaInitialSelection? = nil,
        token: CaptureSelectionToken,
        completion: @escaping (CaptureSelectionToken, CaptureAreaSelectionOutcome) -> Void,
        onSelectionChanged: ((NormalizedRect?) -> Void)? = nil
    ) {
        cancel()
        hideRecordingOverlay()
        guard !NSScreen.screens.isEmpty else {
            completion(token, .displayUnavailable(requestedID: displayID))
            return
        }
        activeToken = token
        self.completion = completion
        activeSelectionChanged = onSelectionChanged ?? self.onSelectionChanged
        for screen in NSScreen.screens { addWindow(on: screen, token: token) }
        escapeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, !RecorderPopoverPresenter.shared.isPresented else { return event }
            if event.keyCode == 53 {
                self.complete(with: nil, token: token)
                return nil
            }
            if event.keyCode == 36,
               self.hasDraft,
               event.window?.identifier == recorderMainWindowIdentifier,
               !(event.window?.firstResponder is NSTextView) {
                self.confirmCurrentSelection()
                return nil
            }
            return event
        }
        globalEscapeKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return }
            Task { @MainActor in
                guard let self, !RecorderPopoverPresenter.shared.isPresented else { return }
                self.complete(with: nil, token: token)
            }
        }
        pointerMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            self?.followPointer()
            return event
        }
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcileScreens() }
        }
        if !applyInitialOrDefaultSelection(initialSelection, preferredDisplayID: displayID) {
            followPointer()
        }
    }

    private func applyInitialOrDefaultSelection(
        _ initialSelection: CaptureAreaInitialSelection?,
        preferredDisplayID: UInt32?
    ) -> Bool {
        if let initialSelection,
           let window = selectionWindows[initialSelection.displayID],
           let screen = NSScreen.screens.first(where: { $0.frame == window.frame }),
           let display = AppKitCaptureDisplayResolver.identity(for: screen),
           let view = window.contentView as? CaptureAreaSelectionView,
           let applied = view.setInitialSelection(normalizedRect: initialSelection.rect) {
            activateInitialSelection(on: display, window: window, rect: applied)
            return true
        }
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? preferredDisplayID.flatMap { AppKitCaptureDisplayResolver.resolveScreen(requestedID: $0) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let targetScreen,
              let display = AppKitCaptureDisplayResolver.identity(for: targetScreen),
              let window = selectionWindows[display.id],
              let view = window.contentView as? CaptureAreaSelectionView,
              let applied = view.setDefaultSelection() else {
            return false
        }
        activateInitialSelection(on: display, window: window, rect: applied)
        return true
    }

    private func activateInitialSelection(
        on display: CaptureDisplayIdentity,
        window: CaptureAreaSelectionWindow,
        rect: NormalizedRect
    ) {
        activeDisplay = display
        hasDraft = true
        updateHints()
        activeSelectionChanged?(rect)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(window.contentView)
    }

    private func addWindow(on screen: NSScreen, token: CaptureSelectionToken) {
        guard let display = AppKitCaptureDisplayResolver.identity(for: screen) else { return }
        let view = CaptureAreaSelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
        let window = CaptureAreaSelectionWindow(
            contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        window.setFrame(screen.frame, display: false)
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.autoresizingMask = [.width, .height]
        view.onInteractionBegan = { [weak self] in self?.beginSelection(on: display, token: token) }
        view.onSelectionChanged = { [weak self] rect in
            guard let self, activeToken == token, activeDisplay?.id == display.id else { return }
            hasDraft = rect != nil
            activeSelectionChanged?(rect)
        }
        view.onComplete = { [weak self] rect in
            guard let self, activeToken == token, activeDisplay?.id == display.id else { return }
            complete(with: rect, token: token)
        }
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = false
        window.hidesOnDeactivate = false
        window.acceptsMouseMovedEvents = true
        window.level = CaptureWindowLevelPolicy.level(for: .selectionOverlay)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.sharingType = .readOnly
        selectionWindows[display.id] = window
        transition.present(window)
    }

    private func beginSelection(on display: CaptureDisplayIdentity, token: CaptureSelectionToken) {
        guard activeToken == token else { return }
        if activeDisplay?.id != display.id {
            for (id, window) in selectionWindows where id != display.id {
                (window.contentView as? CaptureAreaSelectionView)?.clearSelection()
            }
            activeSelectionChanged?(nil)
        }
        activeDisplay = display
        hasDraft = true
        updateHints()
    }

    private func followPointer() {
        guard !hasDraft, NSEvent.pressedMouseButtons == 0,
              let (_, window) = selectionWindows.first(where: { $0.value.frame.contains(NSEvent.mouseLocation) }),
              let screen = NSScreen.screens.first(where: { $0.frame == window.frame }),
              let display = AppKitCaptureDisplayResolver.identity(for: screen) else { return }
        activeDisplay = display
        updateHints()
        if !window.isKeyWindow {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(window.contentView)
        }
    }

    private func updateHints() {
        for (id, window) in selectionWindows {
            (window.contentView as? CaptureAreaSelectionView)?.showPointerHint(id == activeDisplay?.id)
        }
    }

    private func reconcileScreens() {
        guard let token = activeToken else { return }
        let screens = NSScreen.screens
        let connected = Set(screens.compactMap { AppKitCaptureDisplayResolver.identity(for: $0)?.id })
        if let activeDisplay, !connected.contains(activeDisplay.id), hasDraft {
            let callback = completion
            clearSession()
            callback?(token, .displayUnavailable(requestedID: activeDisplay.id))
            return
        }
        for id in Array(selectionWindows.keys) where !connected.contains(id) {
            if let window = selectionWindows.removeValue(forKey: id) { retire(window) }
        }
        for screen in screens {
            guard let display = AppKitCaptureDisplayResolver.identity(for: screen) else { continue }
            if let window = selectionWindows[display.id] {
                if window.frame != screen.frame {
                    (window.contentView as? CaptureAreaSelectionView)?.resetSelectionForDisplayResize(to: screen.frame.size)
                    window.setFrame(screen.frame, display: true)
                    if activeDisplay?.id == display.id { hasDraft = false }
                }
            } else { addWindow(on: screen, token: token) }
        }
        if screens.isEmpty { complete(with: nil, token: token) }
        else { followPointer() }
    }

    func confirmCurrentSelection() {
        guard let id = activeDisplay?.id else { return }
        (selectionWindows[id]?.contentView as? CaptureAreaSelectionView)?.confirmCurrentSelection()
    }

    func cancel(preservingRetiringPanels: Bool = false) {
        if let token = activeToken { complete(with: nil, token: token) }
        if !preservingRetiringPanels { transition.finishImmediately() }
    }

    func dismissWithoutCompleting() {
        clearSession()
        transition.finishImmediately()
    }

    private func retire(_ window: CaptureAreaSelectionWindow) {
        (window.contentView as? CaptureAreaSelectionView)?.prepareForRetirement()
        window.retiring = true
        transition.retire([window], animated: false)
    }

    private func clearSession(keeping retainedID: UInt32? = nil) {
        activeToken = nil
        if let escapeKeyMonitor { NSEvent.removeMonitor(escapeKeyMonitor) }
        if let globalEscapeKeyMonitor { NSEvent.removeMonitor(globalEscapeKeyMonitor) }
        if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }
        if let screenParametersObserver { NotificationCenter.default.removeObserver(screenParametersObserver) }
        escapeKeyMonitor = nil
        globalEscapeKeyMonitor = nil
        pointerMonitor = nil
        screenParametersObserver = nil
        let windows = selectionWindows
        selectionWindows = [:]
        completion = nil
        activeDisplay = nil
        activeSelectionChanged = nil
        hasDraft = false
        for (id, window) in windows where id != retainedID { retire(window) }
    }

    private func complete(with selection: NormalizedRect?, token: CaptureSelectionToken) {
        guard activeToken == token else { return }
        let callback = completion
        let display = activeDisplay
        if let selection, let display, let window = selectionWindows[display.id],
           let view = window.contentView as? CaptureAreaSelectionView, view.hasValidSelection {
            clearSession(keeping: display.id)
            hideRecordingOverlay()
            window.retiring = true
            window.ignoresMouseEvents = true
            window.makeFirstResponder(nil)
            window.resignKey()
            transition.settlePresentation([window])
            window.level = CaptureWindowLevelPolicy.level(for: .recordingGuideOverlay)
            _ = view.beginRecordingHighlight()
            recordingOverlayWindow = window
            callback?(token, .selected(CaptureAreaSelectionResult(display: display, rect: selection.constrained())))
        } else {
            clearSession()
            callback?(token, .cancelled)
        }
    }

    func showRecordingOverlay(selection: NormalizedRect, on displayID: UInt32?) {
        guard let screen = AppKitCaptureDisplayResolver.resolveScreen(requestedID: displayID) else {
            hideRecordingOverlay()
            return
        }
        if let window = recordingOverlayWindow, window.frame == screen.frame,
           let view = window.contentView as? CaptureAreaSelectionView,
           view.beginRecordingHighlight(selection: selection.constrained()) {
            window.orderFrontRegardless()
            return
        }
        hideRecordingOverlay()
        let window = CaptureAreaRecordingOverlayWindow(
            contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.setFrame(screen.frame, display: false)
        window.animationBehavior = .none
        window.contentView = CaptureAreaRecordingOverlayView(
            frame: CGRect(origin: .zero, size: screen.frame.size), selection: selection.constrained()
        )
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.level = CaptureWindowLevelPolicy.level(for: .recordingGuideOverlay)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.sharingType = .readOnly
        window.orderFrontRegardless()
        recordingOverlayWindow = window
    }

    func hideRecordingOverlay() {
        (recordingOverlayWindow?.contentView as? CaptureAreaSelectionView)?.prepareForRetirement()
        recordingOverlayWindow?.orderOut(nil)
        recordingOverlayWindow?.close()
        recordingOverlayWindow = nil
    }
}
