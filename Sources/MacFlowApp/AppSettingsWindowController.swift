import AppKit
import SwiftUI

/// Presents one reusable native settings window regardless of which MacFlow
/// surface is active. The app does not own a SwiftUI WindowGroup, so relying on
/// the Settings scene's responder-chain action leaves the standard menu item
/// disabled while the editor's AppKit window is key.
@MainActor
final class AppSettingsWindowController {
    static let contentWidth: CGFloat = 560
    static let preferredContentHeight: CGFloat = 622

    static let windowIdentifier = NSUserInterfaceItemIdentifier(
        "cn.laogou.macflow.settings-window"
    )

    static let shared = AppSettingsWindowController()

    private var controller: NSWindowController?
    private let navigation = AppSettingsNavigation()
    private var activationObserver: NSObjectProtocol?
    private var closeObserver: NSObjectProtocol?
    private var clearsInitialFocus = false
    private var presentationRequest = 0
    private var pendingPresentation: Int?

    private init() {
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let closedWindowID = (notification.object as? NSWindow).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, let window = self.controller?.window,
                      closedWindowID == ObjectIdentifier(window) else { return }
                self.pendingPresentation = nil
            }
        }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: NSApp, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let request = self.pendingPresentation else { return }
                self.finishPresentation(request: request)
            }
        }
    }

    private func finishPresentation(request: Int) {
        // Activation and the menu's dismissal are separate AppKit events.
        // Finish after both, without a guessed delay or a floating window level.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pendingPresentation == request, NSApp.isActive,
                  let window = self.controller?.window else { return }
            self.pendingPresentation = nil
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            if self.clearsInitialFocus { window.makeFirstResponder(nil) }
            self.clearsInitialFocus = false
        }
    }

    func show(section: AppSettingsSection? = nil) {
        if let section { navigation.selectedSection = section }
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        let controller = controller ?? makeController(for: screen)
        let isOpening = controller.window?.isVisible != true
        if let window = controller.window, !window.isVisible, let screen {
            let height = Self.resolvedContentHeight(for: screen)
            let size = NSSize(width: Self.contentWidth, height: height)
            window.contentMinSize = size
            window.contentMaxSize = size
            (window.contentViewController as? NSHostingController<AppSettingsView>)?.rootView = makeRootView(contentHeight: height)
            window.setContentSize(size)
            window.contentView?.layoutSubtreeIfNeeded()
            let bounds = screen.visibleFrame
            window.setFrameOrigin(NSPoint(
                x: (bounds.midX - window.frame.width / 2).rounded(),
                y: (bounds.midY - window.frame.height / 2).rounded()
            ))
        }
        self.controller = controller
        presentationRequest += 1
        let request = presentationRequest
        pendingPresentation = request
        clearsInitialFocus = isOpening
        controller.showWindow(nil)
        if isOpening { controller.window?.makeFirstResponder(nil) }
        NSApplication.shared.activate(ignoringOtherApps: true)
        finishPresentation(request: request)
    }

    func hideForFirstLaunchGuide() {
        pendingPresentation = nil
        controller?.window?.orderOut(nil)
    }

    private static func resolvedContentHeight(for screen: NSScreen?) -> CGFloat {
        guard let screen else { return preferredContentHeight }
        return min(preferredContentHeight, max(screen.visibleFrame.height - 100, 440)).rounded()
    }

    private func makeController(for screen: NSScreen?) -> NSWindowController {
        let applicationName = AppIdentity.displayName
        let height = Self.resolvedContentHeight(for: screen)
        let fixedSize = NSSize(width: Self.contentWidth, height: height)
        let window = EscapeDismissibleWindow(
            contentRect: NSRect(origin: .zero, size: fixedSize),
            // The navigation bar sits directly below the native window buttons.
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let hostingController = NSHostingController(rootView: makeRootView(contentHeight: height))
        hostingController.sizingOptions = []
        window.identifier = Self.windowIdentifier
        appLocalizeWindowTitle(window, "设置", prefix: applicationName)
        window.contentViewController = hostingController
        window.appearance = nil
        window.backgroundColor = RecorderStyle.canvasNSColor
        window.isOpaque = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        // Settings is an explicit user action, not a launch-restorable surface.
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.animationBehavior = .documentWindow
        // Settings follows ordinary app-window ordering. It must not pin
        // itself above the desktop or other apps when the user switches away.
        window.level = .normal
        window.hidesOnDeactivate = true
        window.contentMinSize = fixedSize
        window.contentMaxSize = fixedSize
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.center()
        return NSWindowController(window: window)
    }

    private func makeRootView(contentHeight: CGFloat) -> AppSettingsView {
        AppSettingsView(contentHeight: contentHeight, navigation: navigation)
    }
}
