import AppKit
import SwiftUI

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
    var body: some View {
        content().padding(10).frame(width: width)
            .foregroundStyle(RecorderStyle.ink)
            .font(.appUI(size: 13))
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
