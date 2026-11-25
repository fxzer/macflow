import SwiftUI

/// The inspector's task switcher, docked at the top of the panel: six
/// evenly spaced icon tabs and a short ink indicator that glides beneath
/// the current one. The parent owns the existing routing binding.
struct EditorInspectorTabBar: View {
    static let height: CGFloat = 60
    @Binding var selection: InspectorTab
    let isCropping: Bool
    let cameraAvailable: Bool
    let audioAvailable: Bool
    let cursorAvailable: Bool
    @State private var hoveredTab: InspectorTab?
    @Namespace private var indicator

    // Same grammar as the Settings navigation island: 44 pt targets, only
    // the current task shows its name, one pill glides between them.
    var body: some View {
        HStack(spacing: 2) {
            ForEach(InspectorTab.allCases) { tab in
                tabButton(tab)
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .animation(SpringMotion.hover, value: hoveredTab)
        .animation(SpringMotion.layout, value: selection)
        .disabled(isCropping)
        .opacity(isCropping ? 0.45 : 1)
    }

    private func tabButton(_ tab: InspectorTab) -> some View {
        let selected = selection == tab
        let hovered = hoveredTab == tab && !selected
        return AppChoiceButton(isSelected: selected) {
            guard selection != tab else { return }
            withAnimation(SpringMotion.layout) { selection = tab }
        } label: {
            VStack(spacing: 4) {
                AppLineIcon(kind: tab.lineIcon, size: 17)
                    .modifier(AppChoiceIconFeedback())
                Text(tab.localizedLabel)
                    .font(.appUI(size: 11, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

            }
            .modifier(AppChoiceContentFeedback())
            .foregroundStyle(
                selected
                    ? EditorTheme.onAccent
                    : hovered ? EditorTheme.primaryText : EditorTheme.secondaryText
            )
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 14, style: .circular)
                        .fill(EditorTheme.platinumAccent)
                        .matchedGeometryEffect(id: "inspector.tab.thumb", in: indicator)
                } else if hovered {
                    RoundedRectangle(cornerRadius: 14).fill(SettingsTheme.hover)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .circular))
        }
        .disabled(!isAvailable(tab))
        .opacity(isAvailable(tab) ? 1 : 0.35)
        .help(help(for: tab))
        .accessibilityLabel(tab.localizedLabel)
        .accessibilityIdentifier("editor.workspace.tool.\(tab.id)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hovering in
            if hovering { hoveredTab = tab } else if hoveredTab == tab { hoveredTab = nil }
        }
    }

    private func isAvailable(_ tab: InspectorTab) -> Bool {
        switch tab {
        case .camera: cameraAvailable
        case .audio: audioAvailable
        case .cursor: cursorAvailable
        case .frame, .opening, .zoom: true
        }
    }

    private func help(for tab: InspectorTab) -> String {
        guard !isAvailable(tab) else { return tab.localizedLabel }
        switch tab {
        case .camera: return appLocalized("当前项目没有摄像头素材")
        case .audio: return appLocalized("当前项目没有系统声音或麦克风素材")
        case .cursor: return appLocalized("当前项目没有记录鼠标事件")
        case .frame, .opening, .zoom: return tab.localizedLabel
        }
    }
}
