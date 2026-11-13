import AppKit
import SwiftUI

/// Native buttons own nearly all of the compact bar. The island background is
/// already a drag target through the root's WindowDragGesture, but it is made
/// up of thin gaps between native buttons, so keep one explicit six-dot target
/// between the bar's two control groups. The dots sit above the optical centre
/// so they read as belonging to the whole bar, not to either group. The shadow
/// remains click-through.
struct RecorderDragGrip: View {
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(spacing: 3) {
                    Circle().frame(width: 2, height: 2)
                    Circle().frame(width: 2, height: 2)
                }
            }
        }
        .foregroundStyle(RecorderStyle.faint)
        .frame(width: 30, height: 40, alignment: .top)
        .padding(.top, 10)
        .contentShape(Rectangle())
        .overlay { RecorderDragGripInput() }
        .help(appLocalized("拖动录制条"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(appLocalized("拖动录制条"))
        .accessibilityIdentifier("recorder.window-drag-grip")
    }
}

private struct RecorderDragGripInput: NSViewRepresentable {
    func makeNSView(context: Context) -> GripView { GripView() }
    func updateNSView(_ view: GripView, context: Context) {}

    final class GripView: NSView {
        private var isDragging = false
        private var dragTask: Task<Void, Never>?
        private var dragGeneration: UInt64 = 0

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: isDragging ? .closedHand : .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            dragTask?.cancel()
            dragGeneration &+= 1
            let generation = dragGeneration
            isDragging = true
            window.invalidateCursorRects(for: self)
            NSCursor.closedHand.set()
            window.performDrag(with: event)
            // AppKit hands the drag to Window Server and returns immediately;
            // its mouse-up may never reach this view. Track the button only
            // while held so the hand remains closed for the entire drag.
            dragTask = Task { @MainActor [weak self] in
                while !Task.isCancelled, self?.dragGeneration == generation,
                      NSEvent.pressedMouseButtons & 1 != 0 {
                    NSCursor.closedHand.set()
                    try? await Task.sleep(for: .milliseconds(30))
                }
                guard self?.dragGeneration == generation else { return }
                self?.finishDrag()
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                dragTask?.cancel()
                dragGeneration &+= 1
                dragTask = nil
                isDragging = false
            }
        }

        private func finishDrag() {
            dragTask = nil
            isDragging = false
            guard let window else { return }
            window.invalidateCursorRects(for: self)
            let point = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            (bounds.contains(point) ? NSCursor.openHand : NSCursor.arrow).set()
        }
    }
}

/// Background SwiftUI regions must accept the first press just like the
/// recorder's native buttons. Otherwise an inactive panel consumes that press
/// to focus and its WindowDragGesture cannot start until the next attempt.
final class RecorderHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The window includes shadow drawing room, but only the visible island may
/// receive pointer input. NSView.hitTest alone cannot pass a click to another
/// process; change the window's acceptance before the next mouse-down instead.
@MainActor
final class RecorderPanelPointerRegion {
    private weak var window: NSWindow?
    private weak var islandView: NSView?
    private var enabled = false
    private var localMonitor: Any?
    private var globalMonitor: Any?

    init(window: NSWindow) { self.window = window }

    func setIslandView(_ view: NSView?) {
        islandView = view
        refresh()
    }

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        if enabled, localMonitor == nil {
            let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseUp, .rightMouseUp, .otherMouseUp]
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
                MainActor.assumeIsolated { self?.refresh() }
                return event
            }
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        } else if !enabled {
            if let localMonitor { NSEvent.removeMonitor(localMonitor) }
            if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
            localMonitor = nil
            globalMonitor = nil
        }
        refresh()
    }

    func refresh() {
        guard let window else { return }
        guard enabled, let islandView, islandView.window === window else {
            window.ignoresMouseEvents = true
            return
        }
        // Keep the recipient stable until a native control or window drag
        // receives its mouse-up, even if the pointer leaves the island.
        guard NSEvent.pressedMouseButtons == 0 else { return }
        let point = islandView.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        let bounds = islandView.bounds
        let radius = min(bounds.width, bounds.height) / 2
        let outline = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        window.ignoresMouseEvents = !outline.contains(point)
    }
}

/// The same layout that draws the island supplies its pointer boundary. No
/// hard-coded setup width, screen polling, event swallowing or replay is used.
struct RecorderIslandInteractionRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> RecorderIslandInteractionView {
        RecorderIslandInteractionView()
    }

    func updateNSView(_ view: RecorderIslandInteractionView, context: Context) {
        view.refresh()
    }
}

final class RecorderIslandInteractionView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (window as? RecorderPanel)?.refreshSurfaceShadow()
        refresh()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        (window as? RecorderPanel)?.refreshSurfaceShadow()
    }

    override func layout() {
        super.layout()
        refresh()
    }

    func refresh() {
        (window as? RecorderPanel)?.setIslandInteractionView(self)
    }
}
