import AppKit
import SwiftUI

/// Borderless elevated dropdown card aligned with the editor's light/dark
/// paper-and-graphite surface tokens (no arrow beak, no dark outline, soft shadow).
struct EditorActionMenu<Label: View>: View {
    let title: String
    let panelWidth: CGFloat
    let anchorEdge: Edge
    let items: [RecorderMenuItem]
    @ViewBuilder let label: () -> Label
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPresented = false
    @State private var isHoveringTrigger = false
    @State private var isHoveringCard = false
    @State private var localMonitor: Any?

    init(
        title: String,
        panelWidth: CGFloat = 208,
        anchorEdge: Edge = .bottom,
        items: [RecorderMenuItem],
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.title = title
        self.panelWidth = panelWidth
        self.anchorEdge = anchorEdge
        self.items = items
        self.label = label
    }

    private var resolvedWidth: CGFloat {
        items.contains(where: { $0.detail != nil }) ? max(panelWidth, 240) : panelWidth
    }

    var body: some View {
        Button {
            withAnimation(SpringMotion.animation(.quick, reduceMotion: reduceMotion)) {
                isPresented.toggle()
            }
        } label: {
            label()
        }
        .buttonStyle(.editorToolbarPress)
        .onHover { isHoveringTrigger = $0 }
        .overlay(alignment: anchorEdge == .top ? .bottomLeading : .topLeading) {
            if isPresented {
                menuCard
                    .offset(y: anchorEdge == .top ? -40 : 34)
                    .transition(
                        reduceMotion || SpringMotion.reducesMotion
                            ? .identity
                            : .opacity.combined(with: .scale(
                                scale: 0.98,
                                anchor: anchorEdge == .top ? .bottomLeading : .topLeading
                            ))
                    )
                    .zIndex(100)
            }
        }
        .onChange(of: isPresented) { _, presented in
            if presented {
                attachMonitor()
            } else {
                isHoveringCard = false
                detachMonitor()
            }
        }
        .onDisappear {
            detachMonitor()
        }
        .appMotionSafety()
        .help(appLocalized(title))
        .accessibilityLabel(appLocalized(title))
    }

    private func attachMonitor() {
        detachMonitor()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { event in
            if event.type == .keyDown && event.keyCode == 53 {
                DispatchQueue.main.async {
                    withAnimation(SpringMotion.animation(.quick, reduceMotion: reduceMotion)) {
                        self.isPresented = false
                    }
                }
                return nil
            }
            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                if !self.isHoveringCard && !self.isHoveringTrigger {
                    DispatchQueue.main.async {
                        withAnimation(SpringMotion.animation(.quick, reduceMotion: reduceMotion)) {
                            self.isPresented = false
                        }
                    }
                }
            }
            return event
        }
    }

    private func detachMonitor() {
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
    }

    private var menuCard: some View {
        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                switch item.kind {
                case .separator:
                    Rectangle()
                        .fill(EditorTheme.hairline)
                        .frame(height: 1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                case .info:
                    Text(item.title)
                        .font(.appUI(size: 12))
                        .foregroundStyle(EditorTheme.secondaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                case .action:
                    EditorActionItemRow(item: item) {
                        withAnimation(SpringMotion.animation(.quick, reduceMotion: reduceMotion)) { isPresented = false }
                        item.handler?()
                    }
                }
            }
        }
        .padding(6)
        .frame(width: resolvedWidth)
        .background(EditorTheme.cardElevated, in: cardShape)
        .overlay {
            cardShape
                .strokeBorder(EditorTheme.islandOutline, lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .shadow(color: EditorTheme.contactShadow, radius: 3, y: 1.5)
        .shadow(color: EditorTheme.softShadow, radius: 14, y: 6)
        .onHover { isHoveringCard = $0 }
    }
}

private struct EditorActionItemRow: View {
    let item: RecorderMenuItem
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let symbol = item.systemImage {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 18)
                        .foregroundStyle(
                            item.isDestructive && hovered
                                ? Color(nsColor: .systemRed)
                                : EditorTheme.secondaryText
                        )
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.appUI(size: 13, weight: .regular))
                        .lineLimit(1)
                        .foregroundStyle(
                            item.isDestructive && hovered
                                ? Color(nsColor: .systemRed)
                                : EditorTheme.primaryText
                        )
                    if let detail = item.detail {
                        Text(detail)
                            .font(.appUI(size: 11))
                            .lineLimit(1)
                            .foregroundStyle(EditorTheme.secondaryText)
                    }
                }
                Spacer(minLength: 4)
                if item.isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(EditorTheme.primaryText)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: item.detail == nil ? 32 : 44)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        item.isDestructive && hovered
                            ? Color(nsColor: .systemRed).opacity(0.10)
                            : (hovered ? EditorTheme.controlWell : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!item.isEnabled)
        .opacity(item.isEnabled ? 1 : 0.4)
        .onHover { isHovering in
            withAnimation(SpringMotion.hover) {
                hovered = isHovering
            }
        }
    }
}
