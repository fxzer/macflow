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

    @Environment(\.consolePalette) private var palette
    @State var selectedBackgroundTab: BackgroundPanelTab = .wallpaper
    @State var selectedWallpaperCategory: WallpaperLibraryCategory = .staticImages
    @State private var backgroundSwapEdge: Edge = .trailing
    @State var selectedSystemAssetID: String?
    @State var selectedSystemVariantByGroup: [String: String] = [:]
    @State var customWallpapers: [ProjectCustomWallpaperAsset] = []
    @State var isWallpaperDropTargeted = false
    @State var lastStyledBackgroundSource: BackgroundSource?

    var body: some View {
            // The frame subnavigation already names this task. In a short
            // browser, spend that repeated heading's space on actual media.
            EditorInspectorSection(
                "背景素材",
                showsTitle: !usesCompactLayout || editorStore.previewProject.canvas.usesNoBackground,
                headerAccessory: AnyView(backgroundEnabledToggle)
            ) {
                if editorStore.previewProject.canvas.usesNoBackground {
                    Text(appLocalized("背景已关闭，恢复背景后可调整素材与效果。"))
                        .font(.appUI(size: 11)).foregroundStyle(.secondary)
                } else {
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
                synchronizeBackgroundNavigation(
                    with: editorStore.project.canvas.backgroundSource
                )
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
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay { PatternMiniatureView(preset: preset) }
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                            .overlay(alignment: .bottomLeading) {
                                backgroundTagOverlay(preset.rawValue)
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 9)
                                    .strokeBorder(
                                        isSelected ? EditorTheme.selectionTint : EditorTheme.chrome(0.12),
                                        lineWidth: isSelected ? 2 : 1
                                    )
                            )
                    }
                    .buttonStyle(.editorThumbnail)
                    .accessibilityLabel(appLocalized(preset.rawValue))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            backgroundMotionToggleRow(
                title: "动态光效",
                subtitle: "开启后纹理缓慢流动并叠加光晕",
                keyPath: \.patternAnimated,
                actionName: "切换纹理动态光效"
            )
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
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay { DynamicFlowMiniatureView(preset: preset) }
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                            .overlay(alignment: .bottomLeading) {
                                backgroundTagOverlay(preset.displayName)
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 9)
                                    .strokeBorder(
                                        isSelected ? EditorTheme.selectionTint : EditorTheme.chrome(0.12),
                                        lineWidth: isSelected ? 2 : 1
                                    )
                            )
                    }
                    .buttonStyle(.editorThumbnail)
                    .accessibilityLabel(appLocalized(preset.displayName))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            backgroundMotionToggleRow(
                title: "流光动效",
                subtitle: "开启后渐变光晕在预览与导出中缓慢流动",
                keyPath: \.gradientAnimated,
                actionName: "切换渐变流光动效"
            )
            backgroundControlSliders(dynamic: true)
        }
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
            actionName: dynamic ? "调整流光大小" : "调整图案大小",
            onError: onError
        )
    }

    private func backgroundOpacityBinding(dynamic: Bool) -> Binding<Double> {
        editorCanvasBinding(
            store: editorStore,
            keyPath: dynamic ? \.gradientOpacity : \.patternOpacity,
            actionName: dynamic ? "调整流光浓度" : "调整图案不透明度",
            onError: onError
        )
    }

    private func backgroundControlSliders(dynamic: Bool) -> some View {
        let canvas = editorStore.previewProject.canvas
        let isAtDefaults = dynamic
            ? (abs(canvas.gradientScale - 1) < 0.000_1
                && abs(canvas.gradientOpacity - 1) < 0.000_1
                && canvas.gradientAnimated)
            : (abs(canvas.patternScale - 1) < 0.000_1
                && abs(canvas.patternOpacity - 1) < 0.000_1
                && !canvas.patternAnimated)
        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text(appLocalized(dynamic ? "流光调节" : "纹理调节"))
                    .font(.appUI(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                EditorInspectorResetButton(isDisabled: isAtDefaults) {
                    var next = editorStore.project.canvas
                    if dynamic {
                        next.gradientScale = 1
                        next.gradientOpacity = 1
                        next.gradientAnimated = true
                    } else {
                        next.patternScale = 1
                        next.patternOpacity = 1
                        next.patternAnimated = false
                    }
                    performEditorCommand {
                        try editorStore.replaceCanvas(
                            with: next,
                            actionName: dynamic ? "还原流光参数" : "还原纹理参数"
                        )
                    }
                }
            }

            EditorTransactionalSliderRow(
                editorStore: editorStore,
                title: dynamic ? "流光大小" : "图案大小",
                value: backgroundScaleBinding(dynamic: dynamic),
                range: 0.5...5.0,
                commandScope: .canvas,
                format: .multiplier,
                onError: onError
            )

            EditorTransactionalSliderRow(
                editorStore: editorStore,
                title: dynamic ? "流彩浓度" : "图案不透明度",
                value: backgroundOpacityBinding(dynamic: dynamic),
                range: 0.0...1.0,
                commandScope: .canvas,
                format: .percent,
                onError: onError
            )
        }
        .padding(.top, 6)
    }


    func performEditorCommand(_ operation: () throws -> Void) {
        do {
            try operation()
        } catch {
            onError(error.localizedDescription)
        }
    }

}

private struct PatternMiniatureView: View {
    let preset: BackgroundPatternPreset

    var body: some View {
        ZStack {
            switch preset {
            case .obsidianGrid:
                Color(white: 0.06)
                Canvas { context, size in
                    var path = Path()
                    let step: CGFloat = 12
                    for x in stride(from: CGFloat(0), through: size.width, by: step) {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for y in stride(from: CGFloat(0), through: size.height, by: step) {
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(path, with: .color(Color(white: 0.24)), lineWidth: 0.75)
                }
            case .engineeringWhiteGrid:
                Color(white: 0.97)
                Canvas { context, size in
                    var path = Path()
                    let step: CGFloat = 12
                    for x in stride(from: CGFloat(0), through: size.width, by: step) {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for y in stride(from: CGFloat(0), through: size.height, by: step) {
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(path, with: .color(Color(white: 0.79)), lineWidth: 0.75)
                }
            case .midnightDots:
                Color(white: 0.065)
                Canvas { context, size in
                    let step: CGFloat = 10
                    for x in stride(from: step / 2, through: size.width, by: step) {
                        for y in stride(from: step / 2, through: size.height, by: step) {
                            let dotRect = CGRect(x: x - 1, y: y - 1, width: 2, height: 2)
                            context.fill(Path(ellipseIn: dotRect), with: .color(Color(red: 0.76, green: 0.68, blue: 0.54)))
                        }
                    }
                }
            case .architecturalDots:
                Color(white: 0.975)
                Canvas { context, size in
                    let step: CGFloat = 10
                    for x in stride(from: step / 2, through: size.width, by: step) {
                        for y in stride(from: step / 2, through: size.height, by: step) {
                            let dotRect = CGRect(x: x - 1, y: y - 1, width: 2, height: 2)
                            context.fill(Path(ellipseIn: dotRect), with: .color(Color(white: 0.58)))
                        }
                    }
                }
            case .isometricMesh:
                isometricMeshView(
                    background: Color(white: 0.075),
                    stroke: Color(red: 0.31, green: 0.29, blue: 0.26)
                )
            case .lightIsometricMesh:
                isometricMeshView(
                    background: Color(white: 0.968),
                    stroke: Color(red: 0.76, green: 0.78, blue: 0.81)
                )
            }
        }
    }

    private func isometricMeshView(background: Color, stroke: Color) -> some View {
        ZStack {
            background
            Canvas { context, size in
                var path = Path()
                let step: CGFloat = 14
                for offset in stride(from: -size.height, through: size.width + size.height, by: step) {
                    path.move(to: CGPoint(x: offset, y: 0))
                    path.addLine(to: CGPoint(x: offset + size.height, y: size.height))
                    path.move(to: CGPoint(x: offset, y: size.height))
                    path.addLine(to: CGPoint(x: offset + size.height, y: 0))
                }
                context.stroke(path, with: .color(stroke), lineWidth: 0.75)
            }
        }
    }
}

private struct DynamicFlowMiniatureView: View {
    let preset: DynamicBackgroundPreset
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.editorIsActive) private var isEditorActive
    @State private var isHovered = false
    @State private var isAnimating = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reducesMotion || !isEditorActive || !isAnimating)) { timeline in
            let time = reducesMotion || !isEditorActive || !isAnimating ? 0 : timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                switch preset {
                case .cyberDriftGrid:
                    RadialGradient(
                        colors: [
                            Color(red: 0.28, green: 0.20, blue: 0.11),
                            Color(white: 0.045),
                        ],
                        center: UnitPoint(
                            x: 0.5 + 0.12 * sin(time * 0.35),
                            y: 0.5 + 0.12 * cos(time * 0.35)
                        ),
                        startRadius: 4,
                        endRadius: 50
                    )
                    movingGrid(time: time)
                case .starfieldDots:
                    Color(white: 0.055)
                    movingDots(time: time)
                case .auroraFluid, .twilightViolet, .amberHorizon, .emeraldMist, .crimsonVelvet, .silverGraphite,
                     .morningSkyMist, .peachBlossom, .lavenderCloud:
                    fluidClouds(time: time, palette: preset.gradientPalette)
                }
            }
        }
        .onHover { isHovered = $0 }
        .task(id: "\(isHovered):\(isEditorActive)") {
            isAnimating = isHovered && isEditorActive && !reducesMotion
            guard isAnimating else { return }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            isAnimating = false
        }
    }

    private func swiftUIColor(_ rgb: DynamicGradientRGB) -> Color {
        Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    private func fluidClouds(
        time: TimeInterval,
        palette: DynamicGradientPalette
    ) -> some View {
        let haloColors = palette.halos.map { swiftUIColor($0.color) }
        return GeometryReader { proxy in
            ZStack {
                LinearGradient(
                    colors: [swiftUIColor(palette.base0), swiftUIColor(palette.base1)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                if haloColors.count >= 3 {
                    fluidBlob(
                        color: haloColors[0],
                        alpha: palette.halos[0].color.alpha,
                        size: proxy.size.width * 0.92,
                        x: proxy.size.width * (0.50 + 0.26 * cos(time * palette.halos[0].freqX + 0.95)),
                        y: proxy.size.height * (0.50 + 0.24 * sin(time * palette.halos[0].freqY + 0.70))
                    )
                    fluidBlob(
                        color: haloColors[1],
                        alpha: palette.halos[1].color.alpha,
                        size: proxy.size.width * 0.70,
                        x: proxy.size.width * (0.50 + 0.24 * cos(time * palette.halos[1].freqX + 3.13)),
                        y: proxy.size.height * (0.50 + 0.24 * sin(time * palette.halos[1].freqY + 2.28))
                    )
                    fluidBlob(
                        color: haloColors[2],
                        alpha: palette.halos[2].color.alpha,
                        size: proxy.size.width * 0.48,
                        x: proxy.size.width * (0.50 + 0.22 * cos(time * palette.halos[2].freqX + 5.31)),
                        y: proxy.size.height * (0.50 + 0.22 * sin(time * palette.halos[2].freqY + 3.88))
                    )
                }
            }
            .clipped()
        }
    }

    private func fluidBlob(
        color: Color,
        alpha: Double,
        size: CGFloat,
        x: CGFloat,
        y: CGFloat
    ) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [color.opacity(alpha), color.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: size / 2
                )
            )
            .frame(width: size, height: size)
            .position(x: x, y: y)
    }

    private func movingGrid(time: TimeInterval) -> some View {
        Canvas { context, size in
            var path = Path()
            let step: CGFloat = 18
            let xPhase = CGFloat((time * 1.8).truncatingRemainder(dividingBy: step))
            let yPhase = CGFloat((time * 1.2).truncatingRemainder(dividingBy: step))
            for x in stride(from: -step + xPhase, through: size.width + step, by: step) {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: -step + yPhase, through: size.height + step, by: step) {
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(
                path,
                with: .color(Color(red: 0.72, green: 0.62, blue: 0.46).opacity(0.55)),
                lineWidth: 0.75
            )
        }
    }

    private func movingDots(time: TimeInterval) -> some View {
        Canvas { context, size in
            let step: CGFloat = 15
            let xPhase = CGFloat((time * 1.1).truncatingRemainder(dividingBy: step))
            let yPhase = CGFloat((time * 0.7).truncatingRemainder(dividingBy: step))
            for x in stride(from: -step / 2 + xPhase, through: size.width + step, by: step) {
                for y in stride(from: -step / 2 + yPhase, through: size.height + step, by: step) {
                    let dotRect = CGRect(x: x - 1, y: y - 1, width: 2, height: 2)
                    context.fill(
                        Path(ellipseIn: dotRect),
                        with: .color(Color(red: 0.78, green: 0.69, blue: 0.54).opacity(0.82))
                    )
                }
            }
        }
    }
}
