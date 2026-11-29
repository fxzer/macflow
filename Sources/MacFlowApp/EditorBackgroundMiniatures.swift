import RecorderCore
import SwiftUI

private struct HoverPreviewMotionModifier: ViewModifier {
    let enabled: Bool
    let isEditorActive: Bool
    let reducesMotion: Bool
    @Binding var isAnimating: Bool
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .onHover { isHovered = $0 }
            .task(id: "\(enabled):\(isHovered):\(isEditorActive)") {
                isAnimating = enabled && isHovered && isEditorActive && !reducesMotion
                guard isAnimating else { return }
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                isAnimating = false
            }
    }
}

struct PatternMiniatureView: View {
    let preset: BackgroundPatternPreset
    let hasDynamicGlow: Bool
    let isPerspective3D: Bool
    let movesUp: Bool
    var spotlightColor: HexColor? = nil
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.editorIsActive) private var isEditorActive
    @State private var isAnimating = false
    @State private var animationStart: TimeInterval?
    @State private var animationElapsed: TimeInterval = 0

    var body: some View {
        let movesInPerspective = isPerspective3D && movesUp
        let framesPerSecond = PreviewAnimationCadence.patternFramesPerSecond(preset: preset, movesInPerspective: movesInPerspective)
        let hasAnimation = hasDynamicGlow || movesInPerspective
        let animates = hasAnimation && !reducesMotion && isEditorActive && isAnimating
        TimelineView(.animation(minimumInterval: 1.0 / Double(framesPerSecond), paused: !animates)) { timeline in
            let _ = timeline.date
            let time = animationElapsed + currentElapsed()
            miniatureSurface(time: time, movesInPerspective: movesInPerspective)
        }
        .modifier(HoverPreviewMotionModifier(
            enabled: hasAnimation,
            isEditorActive: isEditorActive,
            reducesMotion: reducesMotion,
            isAnimating: $isAnimating
        ))
        .onChange(of: animates) { _, running in
            if running {
                animationStart = ProcessInfo.processInfo.systemUptime
            } else {
                animationElapsed += currentElapsed()
                animationStart = nil
            }
        }
        .onChange(of: hasAnimation) { _, enabled in
            if !enabled {
                animationElapsed = 0
                animationStart = nil
            }
        }
    }

    private func currentElapsed() -> TimeInterval {
        guard let animationStart else { return 0 }
        return max(ProcessInfo.processInfo.systemUptime - animationStart, 0)
    }

    private func miniatureSurface(time: Double, movesInPerspective: Bool) -> some View {
        let isDots = preset == .midnightDots || preset == .architecturalDots
        let isOrthogonalGrid = preset == .obsidianGrid || preset == .engineeringWhiteGrid
        let isLight = preset.isLightAppearance
        let phaseX = (hasDynamicGlow && !isOrthogonalGrid) ? CGFloat((time * (isDots ? 6 : 8)).truncatingRemainder(dividingBy: 14)) : 0
        let phaseY = (hasDynamicGlow && !isOrthogonalGrid) ? CGFloat((time * (isDots ? 4 : 5)).truncatingRemainder(dividingBy: 14)) : 0
        let perspectiveTime = movesInPerspective ? time : 0
        let glowCenter = UnitPoint(
            x: 0.5 + 0.22 * cos(time * 0.52 + 0.90),
            y: 0.5 + 0.22 * sin(time * 0.41 + 0.50)
        )
        return ZStack {
            layerSurface(
                phaseX: phaseX, phaseY: phaseY, perspectiveTime: perspectiveTime,
                highlighted: false, transparentBackground: false
            )
            if hasDynamicGlow {
                RadialGradient(
                    colors: [miniatureGlowColor.opacity(isLight ? 0.34 : 0.16), Color.clear],
                    center: glowCenter,
                    startRadius: 0,
                    endRadius: 34
                )
                layerSurface(
                    phaseX: phaseX, phaseY: phaseY, perspectiveTime: perspectiveTime,
                    highlighted: true, transparentBackground: true
                )
                .mask(
                    RadialGradient(
                        colors: [Color.white, Color.clear],
                        center: glowCenter,
                        startRadius: 0,
                        endRadius: 34
                    )
                )
            }
        }
    }

    @ViewBuilder
    private func layerSurface(
        phaseX: CGFloat,
        phaseY: CGFloat,
        perspectiveTime: Double,
        highlighted: Bool,
        transparentBackground: Bool
    ) -> some View {
        if isPerspective3D {
            perspectiveVectorView(
                time: perspectiveTime,
                highlighted: highlighted,
                transparentBackground: transparentBackground
            )
        } else {
            patternSurface(
                phaseX: phaseX,
                phaseY: phaseY,
                highlighted: highlighted,
                transparentBackground: transparentBackground
            )
        }
    }

    private func perspectiveVectorView(
        time: Double,
        highlighted: Bool,
        transparentBackground: Bool
    ) -> some View {
        let colors = patternColors(highlighted: highlighted)
        let background = transparentBackground ? Color.clear : colors.background
        let isDots = preset == .midnightDots || preset == .architecturalDots
        return ZStack {
            background
            Canvas { context, size in
                let shortEdge = min(size.width, size.height)
                guard shortEdge > 0 else { return }
                let step = shortEdge * (isDots ? 0.12 : 0.16)
                let elementScale = shortEdge * (isDots ? 0.28 : 0.72)
                let paths = PerspectivePatternRenderer.vectorPaths(
                    preset: preset,
                    size: size,
                    step: step,
                    elementScale: elementScale,
                    time: time
                )
                for path in paths {
                    context.fill(Path(path), with: .color(colors.foreground))
                }
            }
        }
    }

    private var miniatureGlowColor: Color {
        Color(hex: PatternSpotlightStyle.effectiveColor(for: preset, custom: spotlightColor))
    }

    private func customHighlightedColor(defaultColor: Color) -> Color {
        guard let spotlightColor else { return defaultColor }
        let rgba = PatternSpotlightStyle.highlightedElementRGBA(for: preset, custom: spotlightColor)
        return Color(red: rgba.r, green: rgba.g, blue: rgba.b).opacity(rgba.alpha)
    }

    private func patternColors(highlighted: Bool) -> (background: Color, foreground: Color) {
        switch preset {
        case .obsidianGrid:
            return (
                Color(white: 0.06),
                highlighted
                    ? customHighlightedColor(defaultColor: Color(red: 0.56, green: 0.68, blue: 0.86))
                    : Color(white: 0.24)
            )
        case .engineeringWhiteGrid:
            return (
                Color(white: 0.97),
                highlighted
                    ? customHighlightedColor(defaultColor: Color(red: 0.22, green: 0.48, blue: 0.88))
                    : Color(white: 0.79)
            )
        case .midnightDots:
            return (
                Color(white: 0.065),
                highlighted
                    ? customHighlightedColor(defaultColor: Color(red: 1.00, green: 0.88, blue: 0.62))
                    : Color(red: 0.76, green: 0.68, blue: 0.54)
            )
        case .architecturalDots:
            return (
                Color(white: 0.975),
                highlighted
                    ? customHighlightedColor(defaultColor: Color(red: 0.34, green: 0.32, blue: 0.78))
                    : Color(white: 0.58)
            )
        case .isometricMesh:
            return (
                Color(white: 0.075),
                highlighted
                    ? customHighlightedColor(defaultColor: Color(red: 0.82, green: 0.77, blue: 0.70))
                    : Color(red: 0.31, green: 0.29, blue: 0.26)
            )
        case .lightIsometricMesh:
            return (
                Color(white: 0.968),
                highlighted
                    ? customHighlightedColor(defaultColor: Color(red: 0.16, green: 0.52, blue: 0.60))
                    : Color(red: 0.76, green: 0.78, blue: 0.81)
            )
        }
    }

    @ViewBuilder
    private func patternSurface(
        phaseX: CGFloat,
        phaseY: CGFloat,
        highlighted: Bool,
        transparentBackground: Bool = false
    ) -> some View {
        let colors = patternColors(highlighted: highlighted)
        let background = transparentBackground ? Color.clear : colors.background
        switch preset {
        case .obsidianGrid, .engineeringWhiteGrid:
            orthogonalGridView(background: background, stroke: colors.foreground, phaseX: phaseX, phaseY: phaseY)
        case .midnightDots, .architecturalDots:
            dotsView(background: background, dotColor: colors.foreground, phaseX: phaseX, phaseY: phaseY)
        case .isometricMesh, .lightIsometricMesh:
            isometricMeshView(background: background, stroke: colors.foreground, phaseX: phaseX)
        }
    }

    private func orthogonalGridView(background: Color, stroke: Color, phaseX: CGFloat, phaseY: CGFloat) -> some View {
        ZStack {
            background
            Canvas { context, size in
                var path = Path()
                let step: CGFloat = 12
                let ox = phaseX.truncatingRemainder(dividingBy: step)
                let oy = phaseY.truncatingRemainder(dividingBy: step)
                for x in stride(from: -step + ox, through: size.width + step, by: step) {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                }
                for y in stride(from: -step + oy, through: size.height + step, by: step) {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(path, with: .color(stroke), lineWidth: 0.75)
            }
        }
    }

    private func dotsView(background: Color, dotColor: Color, phaseX: CGFloat, phaseY: CGFloat) -> some View {
        ZStack {
            background
            Canvas { context, size in
                let step: CGFloat = 10
                let ox = phaseX.truncatingRemainder(dividingBy: step)
                let oy = phaseY.truncatingRemainder(dividingBy: step)
                for x in stride(from: -step / 2 + ox, through: size.width + step, by: step) {
                    for y in stride(from: -step / 2 + oy, through: size.height + step, by: step) {
                        let dotRect = CGRect(x: x - 1, y: y - 1, width: 2, height: 2)
                        context.fill(Path(ellipseIn: dotRect), with: .color(dotColor))
                    }
                }
            }
        }
    }

    private func isometricMeshView(background: Color, stroke: Color, phaseX: CGFloat) -> some View {
        ZStack {
            background
            Canvas { context, size in
                var path = Path()
                let step: CGFloat = 14
                let ox = phaseX.truncatingRemainder(dividingBy: step)
                for offset in stride(from: -size.height - step + ox, through: size.width + size.height + step, by: step) {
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

struct DynamicFlowMiniatureView: View {
    let preset: DynamicBackgroundPreset
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.editorIsActive) private var isEditorActive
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
        .modifier(HoverPreviewMotionModifier(
            enabled: true,
            isEditorActive: isEditorActive,
            reducesMotion: reducesMotion,
            isAnimating: $isAnimating
        ))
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
