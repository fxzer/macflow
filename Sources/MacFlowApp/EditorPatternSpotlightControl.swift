import RecorderCore
import SwiftUI

/// 共享的纹理聚光灯配色推导逻辑，确保全屏渲染器与侧边栏微缩图颜色一致。
enum PatternSpotlightStyle {
    struct RGBA: Sendable {
        let r: CGFloat
        let g: CGFloat
        let b: CGFloat
        let alpha: CGFloat
    }

    nonisolated static func effectiveColor(
        for preset: BackgroundPatternPreset,
        custom: HexColor?
    ) -> HexColor {
        custom ?? preset.defaultSpotlightColor
    }

    nonisolated static func ambientRGBA(
        for preset: BackgroundPatternPreset,
        custom: HexColor?
    ) -> RGBA {
        let hex = effectiveColor(for: preset, custom: custom)
        let c = hex.components
        let alpha: CGFloat = if custom != nil {
            preset.isLightAppearance ? 0.34 : 0.18
        } else {
            switch preset {
            case .obsidianGrid, .midnightDots: 0.14
            case .isometricMesh: 0.12
            case .engineeringWhiteGrid: 0.34
            case .architecturalDots, .lightIsometricMesh: 0.32
            }
        }
        return RGBA(r: c.red, g: c.green, b: c.blue, alpha: alpha)
    }

    nonisolated static func highlightedElementRGBA(
        for preset: BackgroundPatternPreset,
        custom: HexColor
    ) -> RGBA {
        let c = custom.components
        if preset.isLightAppearance {
            // 浅色背景按比例压深高亮笔触，确保亮色聚光下网格线条依然清晰可读。
            return RGBA(
                r: c.red * 0.64,
                g: c.green * 0.64,
                b: c.blue * 0.64,
                alpha: 0.95
            )
        }
        // 暗色背景向白色轻度提亮，使聚光区域的网线与星点比背景光晕更锐利。
        return RGBA(
            r: c.red + (1 - c.red) * 0.22,
            g: c.green + (1 - c.green) * 0.22,
            b: c.blue + (1 - c.blue) * 0.22,
            alpha: 0.92
        )
    }
}

/// 纹理聚光灯色板选择器：支持一键恢复预设默认光色、常用光效预设及全彩自定义拾色器。
struct PatternSpotlightColorPicker: View {
    @ObservedObject var editorStore: EditorStore
    let selectedColor: HexColor?
    let defaultColor: HexColor
    let onError: (String) -> Void
    let onSelect: (HexColor?) -> Void

    private static let presets: [(name: String, hex: HexColor)] = [
        ("钴蓝", HexColor(rgb24: 0x4F_7C_F7)),
        ("电光青", HexColor(rgb24: 0x22_D3_EE)),
        ("翡翠绿", HexColor(rgb24: 0x34_D3_99)),
        ("青柠绿", HexColor(rgb24: 0xA3_E6_35)),
        ("琥珀金", HexColor(rgb24: 0xFA_CC_15)),
        ("橙红", HexColor(rgb24: 0xFB_92_3C)),
        ("绯红", HexColor(rgb24: 0xF4_3F_5E)),
        ("兰花紫", HexColor(rgb24: 0xE8_79_F9)),
        ("紫罗兰", HexColor(rgb24: 0x8B_5C_F6)),
    ]

    @Environment(\.consolePalette) private var palette
    @State private var showsCustomColor = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(appLocalized("聚光色"))
                    .font(EditorTypography.controlLabel)
                    .foregroundStyle(EditorTheme.primaryText)
                    .fixedSize()
                Spacer(minLength: 0)
                Button { onSelect(nil) } label: {
                    AppLineIcon(kind: .undo, size: 13)
                        .foregroundStyle(EditorTheme.chrome(selectedColor == nil ? 0.32 : 0.62))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.editorToolbarPress)
                .disabled(selectedColor == nil)
                .help(appLocalized("恢复默认光色"))
                .appButtonKeyboardFocus(in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityLabel(appLocalized("聚光色：跟随纹理默认"))
            }

            // 均分撑满整行宽度：左侧色板与右侧彩虹拾色器贴齐滑块左右边界。
            HStack(spacing: 0) {
                ForEach(Self.presets, id: \.hex) { preset in
                    let isSelected = selectedColor == preset.hex
                    Button { onSelect(preset.hex) } label: {
                        Circle()
                            .fill(Color(hex: preset.hex))
                            .overlay(Circle().strokeBorder(EditorTheme.chrome(0.12), lineWidth: 0.5))
                            .frame(width: 18, height: 18)
                            .padding(3.5)
                            .overlay(
                                Circle().strokeBorder(
                                    (palette?.stroke ?? EditorTheme.selectionTint).opacity(isSelected ? 0.95 : 0),
                                    lineWidth: 1.5
                                )
                            )
                            .animation(SpringMotion.quick, value: isSelected)
                    }
                    .buttonStyle(EditorToolbarPressButtonStyle(cornerRadius: 13, cornerStyle: .circular))
                    .help(appLocalized(preset.name))
                    .appButtonKeyboardFocus(in: Circle())
                    .accessibilityLabel(String(format: appLocalized("预设颜色：%@"), appLocalized(preset.name)))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])

                    Spacer(minLength: 2)
                }

                Button { showsCustomColor = true } label: {
                    let custom = selectedColor.flatMap { hex in
                        Self.presets.contains { $0.hex == hex } ? nil : hex
                    }
                    Circle()
                        .fill(
                            AngularGradient(
                                colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red],
                                center: .center
                            )
                        )
                        .overlay {
                            Circle()
                                .fill(custom.map { Color(hex: $0) } ?? EditorTheme.cardElevated)
                                .padding(custom == nil ? 4 : 3)
                        }
                        .overlay {
                            if custom == nil {
                                EditorSymbol("plus", size: 10.5)
                                    .font(.appUI(size: 8, weight: .bold))
                                    .foregroundStyle(EditorTheme.chrome(0.6))
                            }
                        }
                        .frame(width: 20, height: 20)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(EditorToolbarPressButtonStyle(cornerRadius: 13, cornerStyle: .circular))
                .accessibilityLabel(appLocalized("自定义聚光色"))
                .appButtonKeyboardFocus(in: Circle())
                .editorPopoverKeyboardEntry { showsCustomColor = true }
                .editorPopover(isPresented: $showsCustomColor, establishesKeyboardEntry: false) {
                    EditorTransactionalColorInput(
                        editorStore: editorStore,
                        title: "聚光色",
                        value: customColorBinding,
                        commandScope: .canvas,
                        actionName: "调整纹理聚光灯颜色",
                        onError: onError,
                        presentsPalette: true
                    )
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var customColorBinding: Binding<HexColor> {
        let optional = editorCanvasBinding(
            store: editorStore,
            keyPath: \.patternSpotlightColor,
            actionName: "调整纹理聚光灯颜色",
            onError: onError
        )
        return Binding(
            get: { optional.wrappedValue ?? defaultColor },
            set: { optional.wrappedValue = $0 }
        )
    }
}
