import AppKit
import RecorderCore
import SwiftUI

/// All supported mockups stay visible together for direct comparison and selection.
struct EditorMockupGrid: View {
    let styles: [ScreenFrameStyle]
    let selected: ScreenFrameStyle
    let screenImage: NSImage?
    let onSelect: (ScreenFrameStyle) -> Void

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .center, spacing: 12) {
            ForEach(styles) { style in
                Button { onSelect(style) } label: {
                    VStack(spacing: 6) {
                        EditorMockupCard(
                            style: style,
                            screenImage: screenImage,
                            isSelected: style == selected || (style == .devicePhone && selected.isDeviceFrame)
                        )
                        Text(appLocalized(style.gridDisplayName))
                            .font(.appUI(size: 11, weight: style == selected ? .medium : .regular))
                            .foregroundStyle(style == selected ? EditorTheme.primaryText : EditorTheme.secondaryText)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(appLocalized(style.gridDisplayName))
                .accessibilityAddTraits(style == selected || (style == .devicePhone && selected.isDeviceFrame) ? .isSelected : [])
                .accessibilityIdentifier("editor.mockup.\(style.rawValue)")
                .help("直接应用此样机")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(appLocalized("选择样机"))
    }
}

private extension ScreenFrameStyle {
    var gridDisplayName: String {
        switch self {
        case .none: "无边框"
        case .windowLight: "macOS 窗口·浅色"
        case .windowDark: "macOS 窗口·深色"
        case .browserLight: "浏览器·浅色"
        case .browserDark: "浏览器·深色"
        case .devicePhone: "自适应设备框"
        case .deviceTablet: "通用平板样机"
        case .devicePhonePortrait: "手机·竖屏"
        case .devicePhoneLandscape: "手机·横屏"
        case .deviceTabletPortrait: "平板·竖屏"
        case .deviceTabletLandscape: "平板·横屏"
        }
    }
}
