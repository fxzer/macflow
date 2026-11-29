import AppKit
import SwiftUI

enum RecorderPopoverSide: Equatable {
    case below
    case above
}

struct RecorderPopoverLayout: Equatable {
    let side: RecorderPopoverSide
    let y: CGFloat
    let height: CGFloat
}

/// Custom floating surface, shared by inputs, destination and recording actions.
/// One panel owns outside-click / Escape dismissal; switching anchors replaces it.
@MainActor
final class RecorderPopoverPresenter {
    static let shared = RecorderPopoverPresenter()
    private var panel: RecorderConfigurationPanel?
    private let visibilityTransition = WindowVisibilityTransition()
    private var identifier: String?
    var isPresented: Bool { panel != nil }
    var activePanelFrame: NSRect? { panel?.frame }
    var activePopoverCardFrame: NSRect? {
        panel?.frame.insetBy(dx: Self.shadowInset, dy: Self.shadowInset)
    }
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var currentScrolls = false
    private var lockedSide: RecorderPopoverSide?
    private var measuredContentHeight: CGFloat?
    private var isLiveSession = false
    // 从控制条外缘起留出 12 pt 可见空隙；若未取到控制条外框则按按钮内缩 6 pt 兜底为 18 pt。
    private static let cardGap: CGFloat = 12
    private static let fallbackAnchorGap: CGFloat = 18
    // 与控制条保持一致的 22 pt 透明阴影画布，关闭系统默认窗框硬边。
    static let shadowInset: CGFloat = 22

    func toggle(id: String, anchor: NSView, content: AnyView, width: CGFloat) {
        if identifier == id { dismiss(); return }
        guard let owner = anchor.window else { return }
        let anchorRect = owner.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        guard let screen = owner.screen
            ?? NSScreen.screens.first(where: { $0.frame.intersects(anchorRect) })
            ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let islandFrame = (owner as? RecorderPanel)?.islandScreenFrame.flatMap {
            $0.isEmpty ? nil : $0
        }
        let verticalAnchor = islandFrame ?? anchorRect
        let verticalGap = islandFrame != nil ? Self.cardGap : Self.fallbackAnchorGap
        present(
            id: id,
            anchorRect: anchorRect,
            verticalAnchor: verticalAnchor,
            verticalGap: verticalGap,
            owner: owner,
            visibleFrame: screen.visibleFrame,
            content: content,
            width: width
        )
    }

    func present(
        id: String,
        anchorRect: NSRect,
        verticalAnchor: NSRect,
        verticalGap: CGFloat = 12,
        owner: NSWindow,
        visibleFrame: NSRect,
        content: AnyView,
        width: CGFloat,
        animated: Bool = true,
        activatesKey: Bool = true
    ) {
        let existingPanel = self.panel
        let canMorphInPlace = animated
            && !SpringMotion.reducesMotion
            && existingPanel?.parent === owner
            && existingPanel?.isVisible == true
            && (existingPanel?.contentViewController is NSHostingController<AnyView>)

        if !canMorphInPlace {
            dismiss(animated: false)
        } else {
            removeMonitorsAndObservers()
        }

        let visible = visibleFrame.insetBy(dx: 12, dy: 12)
        let cardX = min(
            max((anchorRect.midX - width / 2).rounded(), visible.minX),
            max(visible.minX, visible.maxX - width)
        )
        let probeSize = NSSize(
            width: width + Self.shadowInset * 2,
            height: max(800, visible.height + Self.shadowInset * 2)
        )

        if canMorphInPlace,
           let panel = existingPanel,
           let host = panel.contentViewController as? NSHostingController<AnyView> {
            let probeHost = NSHostingController(rootView: AnyView(
                RecorderPopoverViewport(
                    id: id,
                    content: content,
                    width: width,
                    shadowInset: Self.shadowInset,
                    height: nil,
                    scrolls: false,
                    onMeasure: { _ in }
                ).appControlFocusAppearance()
            ))
            probeHost.view.setFrameSize(probeSize)
            probeHost.view.layoutSubtreeIfNeeded()
            let nextHeight = Self.fallbackMeasuredHeight(
                of: probeHost,
                contentWidth: width,
                shadowInset: Self.shadowInset
            )
            let nextLayout = Self.placement(
                height: nextHeight,
                anchor: verticalAnchor,
                visible: visible,
                gap: verticalGap
            )
            let nextScrolls = nextHeight > nextLayout.height + 0.5
            lockedSide = nextLayout.side
            currentScrolls = nextScrolls
            measuredContentHeight = nextHeight
            identifier = id
            isLiveSession = true

            let targetFrame = Self.panelFrame(x: cardX, y: nextLayout.y, width: width, height: nextLayout.height)
            panel.identifier = NSUserInterfaceItemIdentifier("recorder.popover.\(id)")
            panel.level = NSWindow.Level(rawValue: owner.level.rawValue + 1)
            withAnimation(SpringMotion.crossfade) {
                host.rootView = makeViewport(
                    id: id,
                    content: content,
                    width: width,
                    height: nextLayout.height,
                    scrolls: nextScrolls,
                    cardX: cardX,
                    verticalAnchor: verticalAnchor,
                    visible: visible,
                    verticalGap: verticalGap,
                    panel: panel
                )
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = SpringMotion.Kind.insertion.duration
                context.timingFunction = SpringMotion.timingFunction
                context.allowsImplicitAnimation = true
                panel.animator().alphaValue = 1
                panel.animator().setFrame(targetFrame, display: true)
            }
            if activatesKey {
                panel.makeKey()
            }
            installMonitorsAndObservers(panel: panel, owner: owner, anchorRect: anchorRect)
            return
        }

        let panel = RecorderConfigurationPanel(
            contentRect: NSRect(origin: NSPoint(x: cardX - Self.shadowInset, y: -20_000), size: probeSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.appearance = nil
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.level = NSWindow.Level(rawValue: owner.level.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.identifier = NSUserInterfaceItemIdentifier("recorder.popover.\(id)")

        measuredContentHeight = nil
        currentScrolls = false
        lockedSide = nil
        isLiveSession = false

        let initialViewport = makeViewport(
            id: id,
            content: content,
            width: width,
            height: nil,
            scrolls: false,
            cardX: cardX,
            verticalAnchor: verticalAnchor,
            visible: visible,
            verticalGap: verticalGap,
            panel: panel
        )
        let host = NSHostingController(rootView: initialViewport)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.contentViewController = host
        host.view.setFrameSize(probeSize)
        host.view.layoutSubtreeIfNeeded()

        let initialHeight = measuredContentHeight ?? Self.fallbackMeasuredHeight(
            of: host,
            contentWidth: width,
            shadowInset: Self.shadowInset
        )
        let initialLayout = Self.placement(
            height: initialHeight,
            anchor: verticalAnchor,
            visible: visible,
            gap: verticalGap
        )
        let initialScrolls = initialHeight > initialLayout.height + 0.5
        lockedSide = initialLayout.side
        currentScrolls = initialScrolls

        let frame = Self.panelFrame(x: cardX, y: initialLayout.y, width: width, height: initialLayout.height)
        host.rootView = makeViewport(
            id: id,
            content: content,
            width: width,
            height: initialLayout.height,
            scrolls: initialScrolls,
            cardX: cardX,
            verticalAnchor: verticalAnchor,
            visible: visible,
            verticalGap: verticalGap,
            panel: panel
        )
        panel.setFrame(frame, display: false)
        host.view.layoutSubtreeIfNeeded()
        panel.contentView?.displayIfNeeded()
        CATransaction.commit()

        self.panel = panel
        identifier = id
        isLiveSession = true
        owner.addChildWindow(panel, ordered: .above)
        visibilityTransition.present(panel, reduceMotion: !animated || SpringMotion.reducesMotion)
        if activatesKey {
            panel.makeKey()
        }
        installMonitorsAndObservers(panel: panel, owner: owner, anchorRect: anchorRect)
    }

    private func installMonitorsAndObservers(
        panel: RecorderConfigurationPanel,
        owner: NSWindow,
        anchorRect: NSRect
    ) {
        removeMonitorsAndObservers()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self, weak panel] event in
            if event.type == .keyDown, event.keyCode == 53 { self?.dismiss(); return nil }
            if event.type != .keyDown {
                let mouse = NSEvent.mouseLocation
                let visibleCard = panel?.frame.insetBy(dx: Self.shadowInset, dy: Self.shadowInset)
                let insideCard = event.window === panel && visibleCard?.contains(mouse) == true
                if !insideCard {
                    // Clicking the same trigger should close, not close then reopen.
                    if anchorRect.contains(mouse) { self?.dismiss(); return nil }
                    self?.dismiss()
                }
            }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.dismiss() }
        }
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.willCloseNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: owner, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss() }
            })
        }
    }

    private func removeMonitorsAndObservers() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    private func makeViewport(
        id: String,
        content: AnyView,
        width: CGFloat,
        height: CGFloat?,
        scrolls: Bool,
        cardX: CGFloat,
        verticalAnchor: NSRect,
        visible: NSRect,
        verticalGap: CGFloat,
        panel: RecorderConfigurationPanel
    ) -> AnyView {
        AnyView(RecorderPopoverViewport(
            id: id,
            content: content,
            width: width,
            shadowInset: Self.shadowInset,
            height: height,
            scrolls: scrolls
        ) { [weak self, weak panel] measuredHeight in
            guard let self else { return }
            self.measuredContentHeight = measuredHeight
            guard self.isLiveSession else { return }
            DispatchQueue.main.async { [weak self, weak panel] in
                guard let self, let panel, self.identifier == id, self.panel === panel,
                      let host = panel.contentViewController as? NSHostingController<AnyView> else { return }
                let layout = Self.placement(
                    height: measuredHeight,
                    anchor: verticalAnchor,
                    visible: visible,
                    gap: verticalGap,
                    preferredSide: self.lockedSide
                )
                self.lockedSide = layout.side
                let targetFrame = Self.panelFrame(x: cardX, y: layout.y, width: width, height: layout.height)
                let needsScroll = measuredHeight > layout.height + 0.5
                guard abs(panel.frame.height - targetFrame.height) > 1
                    || abs(panel.frame.minY - targetFrame.minY) > 1
                    || needsScroll != self.currentScrolls else { return }
                self.currentScrolls = needsScroll
                host.rootView = self.makeViewport(
                    id: id,
                    content: content,
                    width: width,
                    height: layout.height,
                    scrolls: needsScroll,
                    cardX: cardX,
                    verticalAnchor: verticalAnchor,
                    visible: visible,
                    verticalGap: verticalGap,
                    panel: panel
                )
                if SpringMotion.reducesMotion {
                    panel.setFrame(targetFrame, display: true)
                    host.view.layoutSubtreeIfNeeded()
                } else {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = SpringMotion.Kind.quick.duration
                        context.timingFunction = SpringMotion.timingFunction
                        context.allowsImplicitAnimation = true
                        panel.animator().setFrame(targetFrame, display: true)
                        host.view.layoutSubtreeIfNeeded()
                    }
                }
            }
        }.appControlFocusAppearance())
    }

    private static func fallbackMeasuredHeight(
        of host: NSHostingController<AnyView>,
        contentWidth: CGFloat,
        shadowInset: CGFloat
    ) -> CGFloat {
        let fitted = host.sizeThatFits(in: CGSize(
            width: contentWidth + shadowInset * 2,
            height: 10_000
        ))
        return max(1, ceil(fitted.height - shadowInset * 2))
    }

    private static func panelFrame(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> NSRect {
        NSRect(
            x: x - shadowInset,
            y: y - shadowInset,
            width: width + shadowInset * 2,
            height: height + shadowInset * 2
        )
    }

    static func placement(
        height: CGFloat,
        anchor: NSRect,
        visible: NSRect,
        gap: CGFloat = cardGap,
        preferredSide: RecorderPopoverSide? = nil
    ) -> RecorderPopoverLayout {
        let targetHeight = max(1, ceil(height))
        let belowTop = min(anchor.minY - gap, visible.maxY)
        let belowAvailable = max(0, belowTop - visible.minY)
        let aboveBottom = max(anchor.maxY + gap, visible.minY)
        let aboveAvailable = max(0, visible.maxY - aboveBottom)

        let side: RecorderPopoverSide
        if let preferredSide {
            switch preferredSide {
            case .below:
                side = (belowAvailable > 0 || aboveAvailable <= 0) ? .below : .above
            case .above:
                side = (aboveAvailable > 0 || belowAvailable <= 0) ? .above : .below
            }
        } else {
            let useBelow = targetHeight <= belowAvailable
                || (targetHeight > aboveAvailable && belowAvailable >= aboveAvailable)
            side = useBelow ? .below : .above
        }

        let available = side == .below ? belowAvailable : aboveAvailable
        let maxHeight = max(1, floor(available))
        let fittedHeight = min(targetHeight, maxHeight)
        let rawY = side == .below ? floor(belowTop - fittedHeight) : ceil(aboveBottom)
        let clampedY = min(max(rawY, visible.minY), max(visible.minY, visible.maxY - fittedHeight))
        return RecorderPopoverLayout(side: side, y: clampedY, height: fittedHeight)
    }

    func dismiss(animated: Bool = true) {
        removeMonitorsAndObservers()
        isLiveSession = false
        lockedSide = nil
        measuredContentHeight = nil
        currentScrolls = false
        let current = panel
        panel = nil; identifier = nil
        if let current { current.parent?.removeChildWindow(current) }
        guard let current else { return }
        visibilityTransition.hide(current, reduceMotion: !animated || SpringMotion.reducesMotion) {
            current.contentViewController = nil
            current.close()
        }
    }

    /// Finish the triggering mouse-up and dispose of its hosting tree before
    /// handing focus to an open panel or changing the app's workspace phase.
    func dismissAndPerform(_ action: @escaping @MainActor () -> Void) {
        let owner = panel?.parent
        dismiss(animated: false)
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            if owner?.isVisible == true { owner?.makeKeyAndOrderFront(nil) }
            action()
        }
    }
}

private struct RecorderPopoverViewport: View {
    let id: String
    let content: AnyView
    let width: CGFloat
    let shadowInset: CGFloat
    let height: CGFloat?
    let scrolls: Bool
    let onMeasure: (CGFloat) -> Void
    var body: some View {
        ScrollView(.vertical) {
            content
                .id(id)
                .transition(.opacity)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { value in
                    guard value > 0 else { return }
                    onMeasure(value)
                }
        }
        .scrollDisabled(!scrolls)
        .scrollIndicators(scrolls ? .automatic : .hidden)
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .recorderSurface(radius: 18, castsShadow: true)
        .padding(shadowInset)
    }
}

final class RecorderConfigurationPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
