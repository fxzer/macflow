import AppKit
import RecorderCore
import SwiftUI

/// Keeps the canvas background focused on three sources: wallpapers (static,
/// dynamic, and custom media), patterns, and gradients.
struct EditorBackgroundInspector: View {
    @ObservedObject var editorStore: EditorStore
    @ObservedObject var systemWallpaperCatalog: SystemWallpaperCatalog
    let onChooseWallpaper: () -> BackgroundSource?
    let onError: (String) -> Void
    var usesCompactLayout = false
    var onImportWallpaperURL: (URL) -> BackgroundSource? = { _ in nil }
    var onListCustomWallpapers: () -> [ProjectCustomWallpaperAsset] = { [] }
    var onRemoveCustomWallpaper: (String) throws -> Void = { _ in }
    var wallpaperURL: (BackgroundSource) -> URL? = { _ in nil }

    @Environment(\.consolePalette) private var palette
    @State var selectedBackgroundTab: BackgroundPanelTab = .wallpaper
    @State private var hasSynchronizedInitialNavigation = false
    @State var selectedWallpaperCategory: WallpaperLibraryCategory = .staticImages
    @State private var backgroundSwapEdge: Edge = .trailing
    @State var selectedSystemAssetID: String?
    @State var selectedSystemVariantByGroup: [String: String] = [:]
    @State var customWallpapers: [ProjectCustomWallpaperAsset] = []
    @State var isWallpaperDropTargeted = false

    var body: some View {
            // The frame subnavigation already names this task. In a short
            // browser, spend that repeated heading's space on actual media.
            EditorInspectorSection(
                "背景素材",
                showsTitle: !usesCompactLayout || editorStore.previewProject.canvas.usesNoBackground,
                headerAccessory: AnyView(backgroundEnabledToggle)
            ) {
                if !editorStore.previewProject.canvas.usesNoBackground {
                // 页签切换只浏览候选；真正选择资源或调整颜色时才写入项目。
                backgroundSourceNavigation

                // Layered, not stacked: the outgoing grid fades under the
                // incoming one instead of pushing the column taller.
                ZStack(alignment: .topLeading) {
                // One VStack per page: the wallpaper page is several sibling
                // views and must never be layered on top of each other.
                VStack(alignment: .leading, spacing: EditorInterfaceSpacing.controlGap) {
                switch selectedBackgroundTab {
                case .wallpaper:
                    wallpaperLibraryGrid
                    if editorStore.previewProject.canvas.backgroundSource.usesWallpaperMedia {
                        wallpaperControlSection
                    }
                case .pattern:
                    patternGrid
                case .dynamic:
                    dynamicFlowGrid
                }
                }
                .id(selectedBackgroundTab)
                .transition(.editorSubpage(edge: backgroundSwapEdge))
                .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .clipped()
                }
            }
            .onAppear {
                refreshCustomWallpapers()
                if !hasSynchronizedInitialNavigation {
                    hasSynchronizedInitialNavigation = true
                    synchronizeBackgroundNavigation(
                        with: editorStore.project.canvas.backgroundSource
                    )
                }
            }
            .onChange(of: editorStore.project.canvas.backgroundSource) { _, source in
                refreshCustomWallpapers()
                synchronizeBackgroundNavigation(with: source)
            }
            .task {
                await systemWallpaperCatalog.loadIfNeeded()
            }
    }

    var backgroundSourceNavigation: some View {
        HStack(spacing: 8) {
            EditorSegmentedControl(
                options: BackgroundPanelTab.allCases,
                title: { $0.localizedLabel },
                icon: { $0.icon },
                selection: Binding(
                    get: { selectedBackgroundTab },
                    set: { next in
                        // Same swap as the frame sub-pages above: content
                        // arrives from the side of the chosen source.
                        backgroundSwapEdge = editorSwapEdge(
                            from: selectedBackgroundTab, to: next, in: BackgroundPanelTab.allCases
                        )
                        selectedBackgroundTab = next
                    }
                )
            )
            if usesCompactLayout {
                backgroundEnabledToggle
            }
        }
    }

    var patternGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(BackgroundPatternPreset.allCases) { preset in
                    let isSelected = editorStore.project.canvas.backgroundSource == .pattern(preset)
                    Button {
                        var canvas = editorStore.project.canvas
                        canvas.backgroundSource = .pattern(preset)
                        performEditorCommand {
                            try editorStore.replaceCanvas(with: canvas, actionName: "选择纹理网格")
                        }
                    } label: {
                        backgroundPresetThumbnail(
                            title: preset.rawValue,
                            isSelected: isSelected
                        ) {
                            PatternMiniatureView(
                                preset: preset,
                                hasDynamicGlow: editorStore.previewProject.canvas.patternAnimated,
                                isPerspective3D: editorStore.previewProject.canvas.patternPerspective3D,
                                movesUp: editorStore.previewProject.canvas.patternMovesUp,
                                spotlightColor: editorStore.previewProject.canvas.patternSpotlightColor
                            )
                        }
                    }
                    .buttonStyle(.editorThumbnail)
                    .help(appLocalized(preset.rawValue))
                    .accessibilityLabel(appLocalized(preset.rawValue))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            backgroundControlSliders(dynamic: false)
        }
    }

    var dynamicFlowGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(DynamicBackgroundPreset.gradientCases) { preset in
                    let isSelected = editorStore.project.canvas.backgroundSource == .dynamicFlow(preset)
                    Button {
                        var canvas = editorStore.project.canvas
                        canvas.backgroundSource = .dynamicFlow(preset)
                        performEditorCommand {
                            try editorStore.replaceCanvas(with: canvas, actionName: "选择渐变背景")
                        }
                    } label: {
                        backgroundPresetThumbnail(
                            title: preset.displayName,
                            isSelected: isSelected
                        ) {
                            DynamicFlowMiniatureView(preset: preset)
                        }
                    }
                    .buttonStyle(.editorThumbnail)
                    .help(appLocalized(preset.displayName))
                    .accessibilityLabel(appLocalized(preset.displayName))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            backgroundControlSliders(dynamic: true)
        }
    }

    private var wallpaperControlSection: some View {
        let blur = editorStore.previewProject.canvas.backgroundBlur
        return VStack(spacing: 8) {
            backgroundSubgroupHeader(
                "壁纸调节",
                resetDisabled: blur < 0.000_1
            ) {
                var next = editorStore.project.canvas
                next.backgroundBlur = 0
                performEditorCommand {
                    try editorStore.replaceCanvas(with: next, actionName: "还原壁纸参数")
                }
            }

            EditorTransactionalSliderRow(
                editorStore: editorStore,
                title: "背景模糊",
                value: editorCanvasBinding(
                    store: editorStore,
                    keyPath: \.backgroundBlur,
                    actionName: "调整背景模糊",
                    onError: onError
                ),
                range: 0...80,
                commandScope: .canvas,
                format: .points,
                onError: onError
            )
        }
        .padding(.top, 4)
    }

    private func backgroundPresetThumbnail<Content: View>(
        title: String,
        isSelected: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay { content() }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .bottomLeading) {
                backgroundTagOverlay(title)
            }
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    BackgroundSelectionCheckmarkBadge()
                        .padding(6)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        isSelected ? EditorTheme.selectionTint : EditorTheme.chrome(0.08),
                        lineWidth: isSelected ? 2 : 0.75
                    )
            )
            .animation(SpringMotion.quick, value: isSelected)
    }

    private func backgroundMotionToggleRow(
        title: String,
        subtitle: String,
        keyPath: WritableKeyPath<CanvasStyle, Bool>,
        actionName: String
    ) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(appLocalized(title))
                    .font(.appUI(size: 12, weight: .medium))
                    .foregroundStyle(EditorTheme.primaryText)
                Text(appLocalized(subtitle))
                    .font(.appUI(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            Toggle(
                appLocalized(title),
                isOn: Binding(
                    get: { editorStore.previewProject.canvas[keyPath: keyPath] },
                    set: { enabled in
                        var canvas = editorStore.project.canvas
                        guard canvas[keyPath: keyPath] != enabled else { return }
                        canvas[keyPath: keyPath] = enabled
                        performEditorCommand {
                            try editorStore.replaceCanvas(with: canvas, actionName: actionName)
                        }
                    }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(RecorderStyle.switchTint)
        }
    }

    private func backgroundTagOverlay(_ title: String) -> some View {
        Text(appLocalized(title))
            .font(.appUI(size: 11, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.68)
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.black.opacity(0.55), in: Capsule())
            .padding(6)
    }

    private func backgroundScaleBinding(dynamic: Bool) -> Binding<Double> {
        editorCanvasBinding(
            store: editorStore,
            keyPath: dynamic ? \.gradientScale : \.patternScale,
            actionName: dynamic ? "调整流光大小" : "调整纹理大小",
            onError: onError
        )
    }

    private func backgroundOpacityBinding(dynamic: Bool) -> Binding<Double> {
        editorCanvasBinding(
            store: editorStore,
            keyPath: dynamic ? \.gradientOpacity : \.patternOpacity,
            actionName: dynamic ? "调整流光浓度" : "调整纹理透明度",
            onError: onError
        )
    }

    private func backgroundControlSliders(dynamic: Bool) -> some View {
        let canvas = editorStore.previewProject.canvas
        let activePatternPreset: BackgroundPatternPreset? = if case let .pattern(preset) = canvas.backgroundSource {
            preset
        } else {
            nil
        }
        let isAtDefaults = dynamic
            ? (abs(canvas.gradientScale - 1) < 0.000_1
                && abs(canvas.gradientOpacity - 1) < 0.000_1)
            : (abs(canvas.patternScale - CanvasStyle.defaultPatternScale) < 0.000_1
                && abs(canvas.patternOpacity - CanvasStyle.defaultPatternOpacity) < 0.000_1)
        return VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                backgroundSubgroupHeader(dynamic ? "光效设置" : "纹理效果")
                if dynamic {
                    backgroundMotionToggleRow(
                        title: "流光动效",
                        subtitle: "开启后渐变光晕在预览与导出中缓慢流动",
                        keyPath: \.gradientAnimated,
                        actionName: "切换渐变流光动效"
                    )
                } else {
                    backgroundMotionToggleRow(
                        title: "3D 透视",
                        subtitle: "纹理向画布上方收拢，底部更宽",
                        keyPath: \.patternPerspective3D,
                        actionName: "切换纹理 3D 透视"
                    )
                    if canvas.patternPerspective3D {
                        backgroundMotionToggleRow(
                            title: "向上运动",
                            subtitle: "纹理沿透视面持续向上移动",
                            keyPath: \.patternMovesUp,
                            actionName: "切换纹理向上运动"
                        )
                    }
                    backgroundMotionToggleRow(
                        title: canvas.patternPerspective3D ? "动态聚光" : "动态光效",
                        subtitle: canvas.patternPerspective3D
                            ? "聚光灯在纹理上缓慢扫过" : "开启后纹理缓慢流动并叠加光晕",
                        keyPath: \.patternAnimated,
                        actionName: canvas.patternPerspective3D ? "切换纹理动态聚光" : "切换纹理动态光效"
                    )
                    if canvas.patternAnimated {
                        PatternSpotlightColorPicker(
                            editorStore: editorStore,
                            selectedColor: canvas.patternSpotlightColor,
                            defaultColor: (activePatternPreset ?? .obsidianGrid).defaultSpotlightColor,
                            onError: onError,
                            onSelect: { newColor in
                                var next = editorStore.project.canvas
                                guard next.patternSpotlightColor != newColor else { return }
                                next.patternSpotlightColor = newColor
                                performEditorCommand {
                                    try editorStore.replaceCanvas(
                                        with: next,
                                        actionName: "调整纹理聚光灯颜色"
                                    )
                                }
                            }
                        )
                    }
                }
            }

            Rectangle()
                .fill(EditorTheme.hairline)
                .frame(height: 1)

            VStack(spacing: 8) {
                backgroundSubgroupHeader(
                    dynamic ? "流光调节" : "纹理调节",
                    resetDisabled: isAtDefaults
                ) {
                    var next = editorStore.project.canvas
                    if dynamic {
                        next.gradientScale = 1
                        next.gradientOpacity = 1
                    } else {
                        next.patternScale = CanvasStyle.defaultPatternScale
                        next.patternOpacity = CanvasStyle.defaultPatternOpacity
                    }
                    performEditorCommand {
                        try editorStore.replaceCanvas(
                            with: next,
                            actionName: dynamic ? "还原流光参数" : "还原纹理参数"
                        )
                    }
                }

                EditorTransactionalSliderRow(
                    editorStore: editorStore,
                    title: dynamic ? "流光大小" : "纹理大小",
                    value: backgroundScaleBinding(dynamic: dynamic),
                    range: 0.5...5.0,
                    commandScope: .canvas,
                    format: .multiplier,
                    onError: onError
                )

                EditorTransactionalSliderRow(
                    editorStore: editorStore,
                    title: dynamic ? "流光浓度" : "纹理透明度",
                    value: backgroundOpacityBinding(dynamic: dynamic),
                    range: 0.0...1.0,
                    commandScope: .canvas,
                    format: .percent,
                    onError: onError
                )
            }
        }
        .padding(.top, 2)
    }

    /// 统一背景检查器内各子分组（光效设置 / 纹理调节 / 流光调节 / 壁纸调节）的标题样式与行高。
    private func backgroundSubgroupHeader(
        _ title: String,
        resetDisabled: Bool? = nil,
        onReset: (() -> Void)? = nil
    ) -> some View {
        HStack(spacing: 6) {
            Text(appLocalized(title))
                .font(.appUI(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let resetDisabled, let onReset {
                EditorInspectorResetButton(isDisabled: resetDisabled, action: onReset)
            }
        }
        .frame(minHeight: 20)
    }

    func performEditorCommand(_ operation: () throws -> Void) {
        do {
            try operation()
        } catch {
            onError(error.localizedDescription)
        }
    }
}
