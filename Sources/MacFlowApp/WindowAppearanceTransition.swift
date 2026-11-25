import AppKit
import QuartzCore

/// Fade the composited window contents as one surface. Animating only SwiftUI
/// colours misses native scroll views and dynamic NSColor-backed controls.
@MainActor
enum WindowAppearanceTransition {
    static func participates(_ window: NSWindow) -> Bool {
        guard window.isVisible, !window.isMiniaturized else { return false }
        return window.styleMask.contains(.titled)
            || window.identifier == recorderMainWindowIdentifier
            || window.identifier?.rawValue == "macflow.project-history"
            || window.identifier?.rawValue == "macflow.recording-completion"
            || window.identifier?.rawValue.hasPrefix("recorder.popover.") == true
    }

    static func applyAppAppearance(_ appearance: NSAppearance?, to windows: [NSWindow]) {
        let names: [NSAppearance.Name] = [.darkAqua, .aqua]
        let canAnimateApp = NSApp.isActive && !NSApp.isHidden
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        struct PendingTransition {
            let window: NSWindow
            let frameView: NSView
            let previous: NSAppearance.Name?
            let snapshot: WindowSnapshotView
        }

        var pending: [PendingTransition] = []
        if canAnimateApp {
            let explicitNext = appearance?.bestMatch(from: names)
            for window in windows where participates(window) {
                guard window.isVisible, !window.isMiniaturized,
                      window.occlusionState.contains(.visible),
                      let frameView = window.contentView?.superview ?? window.contentView else { continue }
                let previous = window.effectiveAppearance.bestMatch(from: names)
                if let explicitNext, previous == explicitNext { continue }
                if appearance == nil, NSApp.appearance == nil, window.appearance == nil { continue }
                if let snapshot = WindowSnapshotView(capturing: frameView) {
                    pending.append(PendingTransition(
                        window: window,
                        frameView: frameView,
                        previous: previous,
                        snapshot: snapshot
                    ))
                }
            }
        }

        NSApplication.shared.appearance = appearance
        for window in windows { window.appearance = nil }

        for item in pending {
            let next = item.window.effectiveAppearance.bestMatch(from: names)
            guard item.previous != next else { continue }
            fadeOutSnapshot(item.snapshot, over: item.frameView, duration: SpringMotion.Kind.insertion.duration)
        }
    }

    /// Dissolves the window from its current pixels into whatever the next
    /// state change draws. A frozen snapshot covers the window while SwiftUI,
    /// AppKit layers and asynchronous canvases all redraw underneath; only
    /// once they have settled does the snapshot fade away, so nothing pops
    /// in late or flashes through a half-updated layout.
    static func crossfade(_ window: NSWindow?, duration: TimeInterval = SpringMotion.Kind.insertion.duration, change: () -> Void) {
        guard let window, let frameView = window.contentView,
              window.isVisible, window.occlusionState.contains(.visible),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let snapshot = WindowSnapshotView(capturing: frameView) else {
            change()
            return
        }
        change()
        fadeOutSnapshot(snapshot, over: frameView, duration: duration)
    }

    private static func fadeOutSnapshot(_ snapshot: WindowSnapshotView, over frameView: NSView, duration: TimeInterval) {
        frameView.addSubview(snapshot, positioned: .above, relativeTo: nil)
        // Two short beats let SwiftUI commit and late-drawing layers catch up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
                snapshot.animator().alphaValue = 0
            } completionHandler: {
                MainActor.assumeIsolated { snapshot.removeFromSuperview() }
            }
        }
    }
}

/// A frozen picture of the window that never takes clicks. The window
/// server already holds the composited pixels (including Metal canvases), so
/// copying them is near-instant; redrawing the view tree into a bitmap on the
/// main thread is the slow path and only a fallback.
private final class WindowSnapshotView: NSImageView {
    init?(capturing view: NSView) {
        let bounds = view.bounds
        guard bounds.width > 1, bounds.height > 1 else { return nil }
        let image: NSImage
        if let window = view.window, let cgImage = Self.windowServerImage(of: window) {
            image = NSImage(cgImage: cgImage, size: bounds.size)
        } else {
            guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
            view.cacheDisplay(in: bounds, to: rep)
            image = NSImage(size: bounds.size)
            image.addRepresentation(rep)
        }
        super.init(frame: bounds)
        self.image = image
        imageScaling = .scaleAxesIndependently
        autoresizingMask = [.width, .height]
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private typealias WindowImageFunction = @convention(c) (
        CGRect, UInt32, UInt32, UInt32
    ) -> Unmanaged<CGImage>?

    /// Looked up at run time: the call is still the fastest way to copy one
    /// window's own pixels, and needs no capture session or async hop.
    private static let windowImageFunction: WindowImageFunction? = {
        guard let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(symbol, to: WindowImageFunction.self)
    }()

    private static func windowServerImage(of window: NSWindow) -> CGImage? {
        guard let capture = windowImageFunction else { return nil }
        // .null bounds = the window's own frame; option 1<<3 = including
        // window; image option 1<<0 = ignore framing (no shadow).
        return capture(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0)?.takeRetainedValue()
    }
}
