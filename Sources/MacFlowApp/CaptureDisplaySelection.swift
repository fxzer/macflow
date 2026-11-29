import AppKit
import CoreText
import RecorderCore
import ScreenCaptureKit
import SwiftUI

@MainActor
final class CaptureDisplaySelector {
    var onSelect: ((CaptureDisplay, CaptureSelectionToken) -> Void)?
    var onStart: ((CaptureDisplay, CaptureSelectionToken) -> Void)?
    var onCancel: ((CaptureSelectionToken) -> Void)?

    private var panels: [DisplaySelectionPanel] = []
    private var displays: [CaptureDisplay] = []
    private var hoveredDisplayID: UInt32?
    private var selectedDisplayID: UInt32?
    private var localKeyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localPointerMonitor: Any?
    private var globalPointerMonitor: Any?
    private var screenParametersObserver: NSObjectProtocol?
    private var activeToken: CaptureSelectionToken?
    private let transition = CaptureSelectionTransition()
    private var recordingOverlayWindow: CaptureAreaRecordingOverlayWindow?

    func start(displays: [CaptureDisplay], token: CaptureSelectionToken) {
        stop()
        hideRecordingOverlay()
        activeToken = token
        self.displays = displays
        hoveredDisplayID = nil
        selectedDisplayID = nil

        reconcilePanels(screens: NSScreen.screens, token: token)
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshConnectedDisplays(token: token)
            }
        }
        installKeyMonitor()
        installPointerMonitors()
        updateHoveredDisplay(forceKey: true)
    }

    private func reconcilePanels(screens: [NSScreen], token: CaptureSelectionToken) {
        var previousPanels = panels
        panels = screens.compactMap { screen in
            guard let displayID = screen.deviceDescription[
                NSDeviceDescriptionKey("NSScreenNumber")
            ] as? NSNumber,
                  let display = displays.first(where: { $0.id == displayID.uint32Value })
            else { return nil }

            if let index = previousPanels.firstIndex(where: { $0.display == display }) {
                let panel = previousPanels.remove(at: index)
                panel.setFrame(screen.frame, display: true)
                return panel
            }
            let panel = DisplaySelectionPanel(screen: screen, display: display)
            panel.onSelect = { [weak self] in self?.select(display, token: token) }
            panel.onCancel = { [weak self] in self?.cancelSelection(token: token) }
            transition.present(panel)
            return panel
        }
        previousPanels.forEach { $0.prepareForRetirement() }
        transition.retire(previousPanels, animated: false)
        updateSelection()
    }

    private func refreshConnectedDisplays(token: CaptureSelectionToken) {
        guard activeToken == token else { return }
        let screens = NSScreen.screens
        displays = CaptureDisplay.available(screens: screens)
        // A removed target must never silently become the built-in display.
        if displays.isEmpty || selectedDisplayID.map({ selected in
            !displays.contains(where: { $0.id == selected })
        }) == true {
            cancelSelection(token: token)
            return
        }
        reconcilePanels(screens: screens, token: token)
        updateHoveredDisplay(forceKey: true)
    }

    private func updateHoveredDisplay(forceKey: Bool = false) {
        guard activeToken != nil else { return }
        let pointer = NSEvent.mouseLocation
        let targetPanel = panels.first(where: { $0.frame.contains(pointer) }) ?? panels.first
        let nextID = targetPanel?.display.id
        let changed = nextID != hoveredDisplayID
        hoveredDisplayID = nextID
        if changed || forceKey {
            updateSelection()
            // A selector belongs over the currently visible desktop, including
            // another app's full-screen Space. Taking key input must not activate
            // MacFlow and move the user back to the editor's Space.
            targetPanel?.makeKeyAndOrderFront(nil)
            DispatchQueue.main.async { [weak self] in
                self?.panels.forEach { $0.makeFirstResponder(nil) }
            }
        }
    }

    func stop(preservingRetiringPanels: Bool = false) {
        closeSelection(animated: false)
        if !preservingRetiringPanels { transition.finishImmediately() }
    }

    func showRecordingOverlay(on displayID: UInt32?) {
        guard let screen = AppKitCaptureDisplayResolver.resolveScreen(requestedID: displayID) else {
            hideRecordingOverlay()
            return
        }
        if let existing = recordingOverlayWindow, existing.frame == screen.frame {
            existing.orderFrontRegardless()
            return
        }
        hideRecordingOverlay()
        let window = CaptureAreaRecordingOverlayWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.animationBehavior = .none
        window.setFrame(screen.frame, display: false)
        window.contentView = DisplayRecordingOverlayView(
            frame: CGRect(origin: .zero, size: screen.frame.size)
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
        recordingOverlayWindow?.orderOut(nil)
        recordingOverlayWindow?.close()
        recordingOverlayWindow = nil
    }

    private func closeSelection(animated: Bool) {
        activeToken = nil
        if let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
            self.screenParametersObserver = nil
        }
        removeKeyMonitor()
        removePointerMonitors()
        let retiringPanels = panels
        panels = []
        displays = []
        hoveredDisplayID = nil
        selectedDisplayID = nil
        retiringPanels.forEach { $0.prepareForRetirement() }
        transition.retire(retiringPanels, animated: animated)
    }

    private func select(_ display: CaptureDisplay, token: CaptureSelectionToken) {
        guard activeToken == token, displays.contains(display) else { return }
        hoveredDisplayID = display.id
        selectedDisplayID = display.id
        updateSelection()
        onSelect?(display, token)
        startSelectedDisplay(token: token)
    }

    func confirmCurrentSelection() {
        guard let token = activeToken,
              let panel = panels.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? panels.first(where: { $0.display.id == hoveredDisplayID })
                ?? panels.first else { return }
        select(panel.display, token: token)
    }

    private func startSelectedDisplay(token: CaptureSelectionToken) {
        guard activeToken == token else { return }
        guard let selectedDisplayID,
              let display = displays.first(where: { $0.id == selectedDisplayID }) else { return }
        closeSelection(animated: true)
        onStart?(display, token)
    }

    private func cancelSelection(token: CaptureSelectionToken) {
        guard activeToken == token else { return }
        closeSelection(animated: true)
        onCancel?(token)
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            if event.keyCode == 53 {
                guard let token = self?.activeToken else { return nil }
                self?.cancelSelection(token: token)
                return nil
            }
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == 36 || (modifiers.contains(.command)
                && event.charactersIgnoringModifiers?.lowercased() == "r") {
                self?.confirmCurrentSelection()
                return nil
            }
            return event
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            guard event.keyCode == 53 else { return }
            Task { @MainActor in
                guard let self, let token = self.activeToken else { return }
                self.cancelSelection(token: token)
            }
        }
    }

    private func removeKeyMonitor() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let globalKeyMonitor {
            NSEvent.removeMonitor(globalKeyMonitor)
            self.globalKeyMonitor = nil
        }
    }

    private func installPointerMonitors() {
        removePointerMonitors()
        localPointerMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) {
            [weak self] event in
            self?.updateHoveredDisplay()
            return event
        }
        globalPointerMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) {
            [weak self] _ in
            Task { @MainActor in
                self?.updateHoveredDisplay()
            }
        }
    }

    private func removePointerMonitors() {
        if let localPointerMonitor {
            NSEvent.removeMonitor(localPointerMonitor)
            self.localPointerMonitor = nil
        }
        if let globalPointerMonitor {
            NSEvent.removeMonitor(globalPointerMonitor)
            self.globalPointerMonitor = nil
        }
    }

    private func updateSelection() {
        panels.forEach { panel in
            panel.update(
                hovered: panel.display.id == hoveredDisplayID,
                selected: panel.display.id == selectedDisplayID
            )
        }
    }
}

private final class DisplaySelectionPanel: NSPanel {
    let display: CaptureDisplay
    var onSelect: (() -> Void)?
    var onCancel: (() -> Void)?

    private var hostingView: NSHostingView<DisplaySelectionOverlay>!
    private let presentation = DisplaySelectionPresentation()
    private var retiring = false

    init(screen: NSScreen, display: CaptureDisplay) {
        self.display = display
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        setFrame(screen.frame, display: false)
        animationBehavior = .none
        appearance = nil
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        level = CaptureWindowLevelPolicy.level(for: .selectionOverlay)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .ignoresCycle]
        sharingType = .readOnly
        hostingView = NSHostingView(
            rootView: DisplaySelectionOverlay(
                presentation: presentation,
                display: display,
                onCancel: { [weak self] in self?.onCancel?() }
            )
        )
        contentView = hostingView
    }

    override var canBecomeKey: Bool { !retiring }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if !retiring {
            if event.type == .rightMouseDown {
                onCancel?()
                return
            }
            if event.type == .leftMouseDown {
                if let contentView,
                   let hit = contentView.hitTest(event.locationInWindow),
                   hit is CaptureSpotlightCancelButton {
                    super.sendEvent(event)
                    return
                }
                onSelect?()
                return
            }
        }
        super.sendEvent(event)
    }

    func update(hovered: Bool, selected: Bool) {
        guard !retiring else { return }
        if presentation.isHovered != hovered {
            presentation.isHovered = hovered
        }
        if presentation.isSelected != selected {
            presentation.isSelected = selected
        }
    }

    func prepareForRetirement() {
        retiring = true
        onSelect = nil
        onCancel = nil
        presentation.retiring = true
    }
}

private final class DisplaySelectionPresentation: ObservableObject {
    @Published var isHovered = false
    @Published var isSelected = false
    @Published var retiring = false
}

/// Choosing a display mirrors choosing a window: the pointer spotlights one
/// display with a clear frame and a minimal glass cue, while other displays dim.
/// Left-click anywhere starts immediately; Esc or right-click cancels.
private struct DisplaySelectionOverlay: View {
    @ObservedObject var presentation: DisplaySelectionPresentation
    @State private var arrived = false
    let display: CaptureDisplay
    let onCancel: () -> Void

    var body: some View {
        let shown = arrived
        let focused = presentation.isHovered || presentation.isSelected
        ZStack(alignment: .bottom) {
            // 保留极低透明度命中面，防止 WindowServer 把点击透传给下层窗口。
            Color.black.opacity(shown ? (focused ? 0.01 : CaptureSelectionStyle.dimmingAlpha) : 0)
            if focused {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .inset(by: CaptureSelectionStyle.selectionBorderWidth / 2)
                    .stroke(
                        Color(nsColor: CaptureSelectionStyle.selectionBorderNSColor),
                        lineWidth: CaptureSelectionStyle.selectionBorderWidth
                    )
                    .shadow(
                        color: Color(nsColor: CaptureSelectionStyle.borderShadowNSColor),
                        radius: CaptureSelectionStyle.borderShadowRadius
                    )
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            if focused {
                CaptureSpotlightHintCapsule(
                    icon: .mode(.display),
                    title: display.name,
                    detail: "\(display.width) × \(display.height)",
                    onCancel: onCancel
                )
                .compositingGroup()
                .opacity(shown ? 1 : 0)
                .offset(y: shown || SpringMotion.reducesMotion ? 0 : 18)
                .scaleEffect(shown || SpringMotion.reducesMotion ? 1 : 0.96)
                .padding(.bottom, CaptureSelectionStyle.hintBottomPadding)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .animation(SpringMotion.crossfade, value: shown)
        .animation(SpringMotion.crossfade, value: focused)
        .allowsHitTesting(!presentation.retiring)
        .onAppear { arrived = true }
    }
}

private final class DisplayRecordingOverlayView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        CaptureSelectionStyle.drawDisplayRecordingOverlay(in: bounds, context: context)
    }
}
