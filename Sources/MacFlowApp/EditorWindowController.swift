import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

private final class EditorFirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns one editor session at a time. Closing its traffic-light button asks the
/// model to close the project; the model's phase transition then tears down this
/// window and restores the recorder bar. Returning `false` from the delegate is
/// important because the close request may be cancelled by the save alert.
@MainActor
final class EditorWindowController: NSObject, NSWindowDelegate {
    private weak var model: AppModel?
    private var windowController: NSWindowController?
    /// Keep the type-erased hosting view so phase teardown can replace its
    /// root before AppKit detaches the window. Merely setting
    /// `contentViewController = nil` does not synchronously dismantle a
    /// SwiftUI graph; its local event monitors can otherwise keep the entire
    /// editor generation (players and Core Image surfaces included) alive in
    /// the recorder phase.
    private var hostingView: EditorFirstMouseHostingView<AnyView>?
    private var firstMouseActivationMonitor: Any?
    private var isClosingForPhaseChange = false
    private var isRequestingProjectClose = false

    /// Finder/Dock project opens are explicit navigation requests. If an editor
    /// already exists, move that same authoritative window to the system main
    /// display instead of leaving it on the autosaved secondary display.
    func moveVisibleWindow(to visibleFrame: NSRect) -> Bool {
        guard let window = windowController?.window else { return false }
        window.setFrame(
            centeredFrame(preserving: window.frame, inside: visibleFrame),
            display: true
        )
        return true
    }

    func show(model: AppModel, preferredVisibleFrame: NSRect? = nil) {
        if self.model !== model { closeForPhaseChange() }
        self.model = model

        if let window = windowController?.window {
            NSApplication.shared.activate(ignoringOtherApps: true)
            if let preferredVisibleFrame {
                window.setFrame(
                    centeredFrame(
                        preserving: window.frame,
                        inside: preferredVisibleFrame
                    ),
                    display: true
                )
            }
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            CaptureEditorWindows.shared.register(window)
            return
        }

        let hostingController = NSViewController()
        let hostingView = EditorFirstMouseHostingView(
            rootView: AnyView(EditorSessionHost(model: model))
        )
        // The window owns its frame and minimum size. Content fitting must
        // not replace the display-sized initial frame during attachment.
        hostingView.sizingOptions = []
        self.hostingView = hostingView
        hostingController.view = hostingView
        let initialFrame = preferredVisibleFrame ?? systemMainScreen()?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1728, height: 900)
        let styleMask: NSWindow.StyleMask = [
            .titled,
            .closable,
            .miniaturizable,
            .resizable,
            .fullSizeContentView,
        ]
        let window = NSWindow(
            contentRect: NSWindow.contentRect(
                forFrameRect: initialFrame,
                styleMask: styleMask
            ),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        window.identifier = recorderEditorWindowIdentifier
        window.title = "\(AppIdentity.displayName) \(appLocalized("编辑器"))"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.appearance = AppPreferences.appearancePreference.appKitAppearance
        window.backgroundColor = .windowBackgroundColor
        window.hasShadow = true
        window.animationBehavior = .none
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        window.tabbingMode = .disallowed
        window.sharingType = .readOnly
        window.collectionBehavior = [.managed]
        window.contentMinSize = editorMinimumSize()
        window.contentViewController = hostingController
        window.delegate = self
        let restoredFrame = window.setFrameUsingName(
            AppPreferences.editorWindowFrameAutosaveName
        )
        if !restoredFrame {
            // Apply the whole-window frame after installing its content.
            // Centering the host's current frame can preserve a small fitting
            // size on a fresh install instead of the intended work area.
            window.setFrame(initialFrame, display: false)
        } else if let preferredVisibleFrame {
            window.setFrame(
                centeredFrame(
                    preserving: window.frame,
                    inside: preferredVisibleFrame
                ),
                display: false
            )
        }
        _ = window.setFrameAutosaveName(
            AppPreferences.editorWindowFrameAutosaveName
        )
        let controller = NSWindowController(window: window)
        windowController = controller
        installFirstMouseActivationMonitor(for: window)
        NSApplication.shared.activate(ignoringOtherApps: true)
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        CaptureEditorWindows.shared.register(window)
        // 不把键盘焦点交给第一个可聚焦控件（导出按钮等），避免无边框
        // 窗口出现"键盘控制"焦点环；与录制条面板同一先例。
        window.makeFirstResponder(nil)
        if UserDefaults.standard.bool(
            forKey: AppPreferences.editorWindowFullScreenKey
        ) {
            DispatchQueue.main.async { [weak window] in
                guard let window,
                      !window.styleMask.contains(.fullScreen) else { return }
                window.toggleFullScreen(nil)
            }
        }
    }

    func closeForPhaseChange() {
        guard let controller = windowController else { return }
        removeFirstMouseActivationMonitor()
        isClosingForPhaseChange = true
        // Force SwiftUI's disappearance hooks while the host still has a live
        // window. They own the editor's keyboard/mouse monitors and explicit
        // player/preview invalidation; relying on AppKit's later controller
        // release left those hooks deferred indefinitely.
        hostingView?.rootView = AnyView(EmptyView())
        hostingView?.layoutSubtreeIfNeeded()
        if let window = controller.window {
            CaptureEditorWindows.shared.unregister(window)
            window.delegate = nil
            window.orderOut(nil)
            window.contentViewController = nil
            window.close()
        }
        hostingView = nil
        windowController = nil
        model = nil
        isRequestingProjectClose = false
        isClosingForPhaseChange = false
    }

    func isShowing(model: AppModel) -> Bool {
        windowController != nil && self.model === model
    }

    func bringToFront() {
        guard let window = windowController?.window else { return }
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// SwiftUI controls normally consume the first click only to reactivate an
    /// inactive AppKit window. A notification can therefore leave the timeline
    /// looking active while its first click does nothing. Make this editor key
    /// in the local-event preflight and return the same event so the intended
    /// timeline button/drag also executes on that click.
    private func installFirstMouseActivationMonitor(for editorWindow: NSWindow) {
        removeFirstMouseActivationMonitor()
        firstMouseActivationMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self, weak editorWindow] event in
            guard self != nil,
                  let editorWindow,
                  event.window === editorWindow else { return event }
            if !NSApplication.shared.isActive || !editorWindow.isKeyWindow {
                NSApplication.shared.activate(ignoringOtherApps: true)
                editorWindow.makeKey()
            }

            // `.fullSizeContentView` leaves a thin native title-bar band above
            // the custom SwiftUI toolbar on some MacBook layouts. The toolbar's
            // backmost interaction view cannot cover that separate AppKit
            // region, so handle its blank area at the owning window boundary.
            // Standard traffic-light buttons are explicitly excluded.
            if event.type == .leftMouseDown,
               event.clickCount == 2,
               self?.isBlankNativeTitlebarHit(
                   event.locationInWindow,
                   in: editorWindow
               ) == true {
                EditorWindowTitlebarDoubleClickAction.perform(on: editorWindow)
                return nil
            }
            return event
        }
    }

    private func isBlankNativeTitlebarHit(
        _ location: NSPoint,
        in window: NSWindow
    ) -> Bool {
        // contentLayoutRect excludes AppKit's native title-bar safe area even
        // when the content view itself extends beneath that area.
        guard location.y >= window.contentLayoutRect.maxY else { return false }

        let trafficLights: [NSWindow.ButtonType] = [
            .closeButton,
            .miniaturizeButton,
            .zoomButton,
        ]
        for buttonType in trafficLights {
            guard let button = window.standardWindowButton(buttonType),
                  let container = button.superview else { continue }
            let buttonFrameInWindow = container.convert(button.frame, to: nil)
            if buttonFrameInWindow.insetBy(dx: -4, dy: -4).contains(location) {
                return false
            }
        }
        return true
    }

    private func removeFirstMouseActivationMonitor() {
        guard let firstMouseActivationMonitor else { return }
        NSEvent.removeMonitor(firstMouseActivationMonitor)
        self.firstMouseActivationMonitor = nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !isClosingForPhaseChange else { return true }
        guard !isRequestingProjectClose else { return false }
        isRequestingProjectClose = true
        // Run after AppKit finishes the current close dispatch. A successful
        // request changes the phase and closes this window through the method
        // above; cancelling the alert leaves the editor exactly as it was.
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.model?.requestCloseProject()
            if self.model?.phase == .editor {
                self.isRequestingProjectClose = false
            }
        }
        return false
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        if let window = windowController?.window { CaptureEditorWindows.shared.register(window) }
        UserDefaults.standard.set(
            true,
            forKey: AppPreferences.editorWindowFullScreenKey
        )
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        if let window = windowController?.window { CaptureEditorWindows.shared.register(window) }
        UserDefaults.standard.set(
            false,
            forKey: AppPreferences.editorWindowFullScreenKey
        )
    }

    private func editorMinimumSize() -> NSSize {
        // Match SwiftUI's content minimum on every display. A window created
        // on a large monitor must still fit when moved to a small one.
        EditorWorkspaceLayout.minimumWindowSize
    }

    private func centeredFrame(
        preserving frame: NSRect,
        inside visibleFrame: NSRect
    ) -> NSRect {
        let size = NSSize(
            width: min(frame.width, visibleFrame.width),
            height: min(frame.height, visibleFrame.height)
        )
        return NSRect(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.midY - size.height / 2,
            width: size.width,
            height: size.height
        ).integral
    }

    private func systemMainScreen() -> NSScreen? {
        let displayID = UInt32(CGMainDisplayID())
        return NSScreen.screens.first { screen in
            (screen.deviceDescription[
                NSDeviceDescriptionKey("NSScreenNumber")
            ] as? NSNumber)?.uint32Value == displayID
        } ?? NSScreen.screens.first
    }
}
