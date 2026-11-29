import SwiftUI

// MARK: - Camera layout preset tile

/// 布局预设卡片按钮：图标 + 标题的大块可点面，悬停时底与描边同步提亮并微浮起。
struct EditorCameraLayoutPresetButton: View {
    let title: String
    let icon: String
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                EditorSymbol(icon, size: 19.5)
                    .font(.appUI(size: 15, weight: .medium))
                Text(appLocalized(title))
                    .font(.appUI(size: 11, weight: .medium))
            }
            .foregroundStyle(EditorTheme.primaryText.opacity(isHovered ? 1 : 0.8))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            // Resting tiles sit flat on the island; hover lifts one into the
            // same paper-and-shadow slab as a selected segment.
            .background {
                RoundedRectangle(cornerRadius: EditorInterfaceRadius.group, style: .continuous)
                    .fill(EditorTheme.chrome(isHovered ? 0.075 : 0.04))
            }
            .contentShape(RoundedRectangle(cornerRadius: EditorInterfaceRadius.group, style: .continuous))
        }
        .buttonStyle(EditorToolbarPressButtonStyle(cornerRadius: EditorInterfaceRadius.group, showsHover: false))
        .appButtonKeyboardFocus(in: RoundedRectangle(cornerRadius: EditorInterfaceRadius.group, style: .continuous))
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : SpringMotion.hover, value: isHovered)
    }
}

// MARK: - Disclosure (平滑展开折叠卡片)

/// 卡片式折叠组：标题行 + 弹簧旋转箭头，展开时内容平滑淡入。
struct EditorDisclosure<Content: View>: View {
    @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.editorInsideTile) private var insideTile
    let title: String
    let detail: String?
    let icon: String?
    let iconTint: Color?
    let accessibilityHint: String?
    private let externalExpansion: Binding<Bool>?
    @State private var localExpanded = false
    @State private var isHovered = false
    let content: Content

    init(
        _ title: String,
        detail: String? = nil,
        icon: String? = nil,
        iconTint: Color? = nil,
        expanded externalExpansion: Binding<Bool>? = nil,
        accessibilityHint: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.detail = detail
        self.icon = icon
        self.iconTint = iconTint
        self.externalExpansion = externalExpansion
        self.accessibilityHint = accessibilityHint
        self.content = content()
    }

    private var expansion: Binding<Bool> {
        externalExpansion ?? $localExpanded
    }

    var body: some View {
        let isExpanded = expansion.wrappedValue
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(SpringMotion.layout) {
                    expansion.wrappedValue.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    if let icon {
                        EditorSymbol(icon, size: 15.5)
                            .font(.appUI(size: 12, weight: .semibold))
                            .foregroundStyle(
                                iconTint ?? EditorTheme.chrome(0.65)
                            )
                            .frame(width: 26, height: 26)
                            .background(
                                (iconTint ?? EditorTheme.platinumAccent).opacity(
                                    isExpanded ? 0.10 : 0.06
                                ),
                                in: RoundedRectangle(cornerRadius: EditorInterfaceRadius.compact, style: .continuous)
                            )
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appLocalized(title))
                            .font(EditorTypography.controlLabel)
                            .foregroundStyle(
                                Color.primary.opacity(isExpanded ? 0.96 : 0.82)
                            )
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        if let detail {
                            Text(appLocalized(detail))
                                .font(EditorTypography.caption).monospacedDigit()
                                .foregroundStyle(EditorTheme.secondaryText)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                                .contentTransition(SpringMotion.reducesMotion ? .identity : .numericText())
                        }
                    }
                    Spacer(minLength: 4)
                    AppLineIcon(kind: .chevron, size: 12)
                        .foregroundStyle(
                            EditorTheme.chrome(isExpanded ? 0.86 : 0.46)
                        )
                        .frame(width: 24, height: 24)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .animation(SpringMotion.layout, value: isExpanded)
                }
                .padding(.horizontal, insideTile ? 0 : 12)
                .padding(.vertical, 6)
                .frame(minHeight: detail == nil ? 32 : 44)
                .background(
                    // The header row touches the card's edges, so its hover
                    // wash uses the card's own radius instead of a smaller one.
                    RoundedRectangle(cornerRadius: insideTile ? EditorInterfaceRadius.control : EditorInterfaceRadius.tile, style: .continuous)
                        .fill(EditorTheme.chrome(!isEnabled ? 0 : isHovered ? 0.04 : 0))
                )
                .contentShape(RoundedRectangle(cornerRadius: EditorInterfaceRadius.tile, style: .continuous))
            }
            .buttonStyle(EditorToolbarPressButtonStyle(cornerRadius: EditorInterfaceRadius.tile, showsHover: false))
            .onHover { isHovered = $0 }
            .animation(reduceMotion ? nil : SpringMotion.hover, value: isHovered)
            .appButtonKeyboardFocus(in: RoundedRectangle(cornerRadius: EditorInterfaceRadius.card, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(appLocalized(title))
            .accessibilityValue(
                [detail.map(appLocalized), appLocalized(isExpanded ? "已展开" : "已折叠")]
                    .compactMap { $0 }
                    .joined(separator: appLocalized("，"))
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(accessibilityHint.map(appLocalized) ?? "")

            if isExpanded {
                content
                    .padding(.horizontal, insideTile ? 0 : 12)
                    .padding(.top, 2)
                    .padding(.bottom, insideTile ? 4 : 12)
                    .transition(.editorSwap(edge: .top))
            }
        }
        .background {
            RoundedRectangle(cornerRadius: EditorInterfaceRadius.tile, style: .continuous)
                .fill(EditorTheme.cardFill.opacity(insideTile ? 0 : 1))
        }
        .environment(\.editorInsideTile, true)
        .animation(SpringMotion.layout, value: isExpanded)
    }
}
