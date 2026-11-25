import AppKit
import SwiftUI

/// Custom floating surface, shared by inputs, destination and recording actions.
/// One panel owns outside-click / Escape dismissal; switching anchors replaces it.
@MainActor
final class RecorderPopoverPresenter {
    static let shared = RecorderPopoverPresenter()
    private var panel: RecorderConfigurationPanel?
    private let visibilityTransition = WindowVisibilityTransition()
    private var identifier: String?
    var isPresented: Bool { panel != nil }
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    // 按钮比控制条外缘内缩约 6 pt，18 pt 定位间距留下约 12 pt 可见空隙。
    private static let gap: CGFloat = 18
    // 与控制条保持一致的 22 pt 透明阴影画布，关闭系统默认窗框硬边。
    private static let shadowInset: CGFloat = 22

    func toggle(id: String, anchor: NSView, content: AnyView, width: CGFloat) {
        if identifier == id { dismiss(); return }
        dismiss()
        guard let owner = anchor.window, let screen = owner.screen else { return }
        let anchorRect = owner.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let visible = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        let initialPlacement = Self.placement(height: 300, anchor: anchorRect, visible: visible)
        let sizing = RecorderPopoverSizing(height: initialPlacement.height)
        let cardX = min(max(anchorRect.midX - width / 2, visible.minX), visible.maxX - width)
        let host = NSHostingController(rootView: RecorderPopoverViewport(
            content: content,
            width: width,
            shadowInset: Self.shadowInset,
            sizing: sizing
        ) { [weak self] height in
            // 首次测量可能早于 panel 注册，延到下一轮主线程再应用。
            DispatchQueue.main.async { [weak self] in
                guard let self, self.identifier == id, let panel = self.panel else { return }
                let placement = Self.placement(height: height, anchor: anchorRect, visible: visible)
                let targetFrame = Self.panelFrame(x: cardX, y: placement.y, width: width, height: placement.height)
                guard abs(panel.frame.height - targetFrame.height) > 1 ||
                      abs(panel.frame.minY - targetFrame.minY) > 1 else { return }
                sizing.height = placement.height
                panel.setFrame(targetFrame, display: true)
            }
        }.appControlFocusAppearance())
        let frame = Self.panelFrame(x: cardX, y: initialPlacement.y, width: width, height: initialPlacement.height)
        let panel = RecorderConfigurationPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.setFrame(frame, display: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.appearance = nil
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.level = NSWindow.Level(rawValue: owner.level.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.contentViewController = host
        panel.identifier = NSUserInterfaceItemIdentifier("recorder.popover.\(id)")
        self.panel = panel
        identifier = id
        owner.addChildWindow(panel, ordered: .above)
        visibilityTransition.present(panel)
        panel.makeKey()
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
        for name in [NSWindow.didMoveNotification, NSWindow.willCloseNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: owner, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss() }
            })
        }
    }

    private static func panelFrame(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> NSRect {
        NSRect(
            x: x - shadowInset,
            y: y - shadowInset,
            width: width + shadowInset * 2,
            height: height + shadowInset * 2
        )
    }

    private static func placement(height: CGFloat, anchor: NSRect, visible: NSRect) -> (y: CGFloat, height: CGFloat) {
        let below = max(0, anchor.minY - gap - visible.minY)
        let above = max(0, visible.maxY - anchor.maxY - gap)
        let useBelow = height <= below || (height > above && below >= above)
        let available = useBelow ? below : above
        let fittedHeight = max(1, min(height, available))
        let y = useBelow ? anchor.minY - gap - fittedHeight : anchor.maxY + gap
        return (y, fittedHeight)
    }

    func dismiss(animated: Bool = true) {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil; globalMonitor = nil
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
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

@MainActor
private final class RecorderPopoverSizing: ObservableObject {
    @Published var height: CGFloat
    init(height: CGFloat) { self.height = height }
}

private struct RecorderPopoverViewport: View {
    let content: AnyView
    let width: CGFloat
    let shadowInset: CGFloat
    @ObservedObject var sizing: RecorderPopoverSizing
    let onResize: (CGFloat) -> Void
    var body: some View {
        ScrollView(.vertical) {
            content.fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { value in
                    guard value > 0 else { return }
                    onResize(value)
                }
        }
        .scrollIndicators(.automatic)
        .frame(width: width, height: sizing.height)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .recorderSurface(radius: 18, castsShadow: true)
        .padding(shadowInset)
    }
}

final class RecorderConfigurationPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

struct RecorderPopoverButton<Label: View, Panel: View>: View {
    let id: String
    let title: String
    let width: CGFloat
    let height: CGFloat
    var panelWidth: CGFloat = 290
    var showsRestingCircle = false
    var cornerRadius: CGFloat? = nil
    @ViewBuilder let label: () -> Label
    @ViewBuilder let panel: () -> Panel
    @State private var pressed = false
    private var resolvedCornerRadius: CGFloat {
        cornerRadius ?? (width == height ? height / 2 : EditorInterfaceRadius.group)
    }
    var body: some View {
        ZStack {
            label()
                .frame(width: width, height: height)
                .background {
                    if showsRestingCircle {
                        Circle().fill(RecorderStyle.silver)
                    }
                }
                .modifier(RecorderPressFeedback(isPressed: pressed, cornerRadius: resolvedCornerRadius))
                .accessibilityHidden(true)
            RecorderPopoverTrigger(id: id, title: title, content: AnyView(panel()), panelWidth: panelWidth,
                                   cornerRadius: resolvedCornerRadius,
                                   onPressChange: { pressed = $0 })
        }
        .frame(width: width, height: height)
        .help(appLocalized(title))
    }
}

private struct RecorderPopoverTrigger: NSViewRepresentable {
    @Environment(\.locale) private var locale
    let id: String
    let title: String
    let content: AnyView
    let panelWidth: CGFloat
    let cornerRadius: CGFloat
    let onPressChange: (Bool) -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> RecorderMenuButtonNSView {
        let button = RecorderMenuButtonNSView()
        button.isBordered = false
        button.title = ""
        button.focusRingType = .none
        button.sendAction(on: .leftMouseUp)
        button.target = context.coordinator
        button.action = #selector(Coordinator.show(_:))
        return button
    }
    func updateNSView(_ view: RecorderMenuButtonNSView, context: Context) {
        _ = locale
        view.onPressChange = onPressChange
        view.hoverCornerRadius = cornerRadius
        context.coordinator.id = id
        context.coordinator.content = content
        context.coordinator.width = panelWidth
        view.setAccessibilityLabel(appLocalized(title))
        view.setAccessibilityIdentifier("recorder.config.\(id)")
    }
    @MainActor final class Coordinator: NSObject {
        var id = ""
        var content = AnyView(EmptyView())
        var width: CGFloat = 290
        @objc func show(_ sender: NSView) {
            RecorderPopoverPresenter.shared.toggle(id: id, anchor: sender, content: content, width: width)
        }
    }
}

struct RecorderPopoverSurface<Content: View>: View {
    var width: CGFloat = 290
    @ViewBuilder let content: () -> Content
    @State private var arrived = false
    var body: some View {
        content().padding(10).frame(width: width)
            .foregroundStyle(RecorderStyle.ink)
            .font(.appUI(size: 13))
            // The panel fades in; its content settles a few points behind it.
            .opacity(arrived ? 1 : 0)
            .offset(y: arrived || SpringMotion.reducesMotion ? 0 : -6)
            .onAppear { withAnimation(SpringMotion.layout) { arrived = true } }
    }
}

/// One line in a list. As an alternative it carries a radio mark; as a menu
/// action it is plain text, ticked when it is a setting that is on.
struct RecorderChoiceRow: View {
    let title: String
    var symbol: String? = nil
    var selected = false
    var enabled = true
    var subtitle: String? = nil
    var isAlternative = false
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                if isAlternative {
                    ZStack {
                        Circle().strokeBorder(selected ? RecorderStyle.ink : RecorderStyle.faint, lineWidth: 1.5)
                        Circle().fill(RecorderStyle.ink).padding(4)
                            .scaleEffect(selected ? 1 : 0.01).opacity(selected ? 1 : 0)
                    }
                    .frame(width: 15, height: 15)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(appLocalized(title)).font(.appUI(size: 13, weight: selected ? .medium : .regular))
                        .lineLimit(2).multilineTextAlignment(.leading)
                        .foregroundStyle(selected || !isAlternative ? RecorderStyle.ink : RecorderStyle.muted)
                    if let subtitle { Text(subtitle).font(.appUI(size: 11)).foregroundStyle(RecorderStyle.faint).lineLimit(2) }
                }
                Spacer(minLength: 4)
                if !isAlternative {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(RecorderStyle.ink)
                        .opacity(selected ? 1 : 0).scaleEffect(selected ? 1 : 0.4)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7).frame(maxWidth: .infinity, minHeight: 36)
            .background(hovered ? RecorderStyle.well : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 10))
        .appButtonKeyboardFocus(in: RoundedRectangle(cornerRadius: 10))
        .disabled(!enabled).opacity(enabled ? 1 : 0.4)
        .onHover { value in withAnimation(SpringMotion.crossfade) { hovered = value } }
        .animation(SpringMotion.quick, value: selected)
        .accessibilityValue(selected ? appLocalized("已选择") : "")
    }
}

struct RecorderActionList: View {
    let title: String
    let items: [RecorderMenuItem]
    var body: some View {
        RecorderPopoverSurface {
            VStack(alignment: .leading, spacing: 2) {
                Text(appLocalized(title))
                    .font(.appUI(size: 15, weight: .semibold))
                    .foregroundStyle(RecorderStyle.ink)
                    .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 6)
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    switch item.kind {
                    case .separator: Rectangle().fill(RecorderStyle.line).frame(height: 0.5).padding(.horizontal, 8).padding(.vertical, 5)
                    case .info: Text(appLocalized(item.title)).font(.appUI(size: 12)).foregroundStyle(RecorderStyle.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).padding(.vertical, 4)
                    case .action:
                        RecorderChoiceRow(title: item.title, selected: item.isOn, enabled: item.isEnabled) {
                            RecorderPopoverPresenter.shared.dismissAndPerform { item.handler?() }
                        }
                    }
                }
            }
        }
    }
}
