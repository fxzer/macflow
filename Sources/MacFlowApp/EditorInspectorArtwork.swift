import AppKit
import RecorderCore
import SwiftUI

// Inspector pages open with a picture of what they control, painted from the
// project's own paused frame on the user's desktop, like the settings pages.
// Artwork is decorative: it never takes hits or enters the accessibility tree.

/// A small studio backdrop the page stages its picture on. It is neutral on
/// purpose: the user's own desktop photo often *is* the recording, and a
/// window of the video floating on the same image read as a cropped slice.
/// A soft lit gradient with a fine dot grid matches the workspace stage.
struct EditorInspectorStage<Content: View>: View {
    var height: CGFloat = 148
    var showsMenuBar = true
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: EditorInterfaceRadius.card, style: .continuous)
        ZStack {
            EditorInspectorStageBackground().equatable()
            content()
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipShape(shape)
        .overlay { shape.strokeBorder(EditorTheme.chrome(0.05), lineWidth: 0.5) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct EditorInspectorStageBackground: View, Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { true }
    var body: some View {
        ZStack {
            LinearGradient(colors: [EditorStageBackdrop.top, EditorStageBackdrop.bottom],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [EditorStageBackdrop.glow, EditorStageBackdrop.glow.opacity(0)],
                           center: UnitPoint(x: 0.5, y: 0.38), startRadius: 0, endRadius: 220)
            Canvas { context, size in
                var dots = Path()
                for x in stride(from: CGFloat(8), to: size.width, by: 14) {
                    for y in stride(from: CGFloat(8), to: size.height, by: 14) {
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 1, height: 1))
                    }
                }
                context.fill(dots, with: .color(EditorStageBackdrop.dot))
            }
        }
        .drawingGroup()
    }
}

enum EditorStageBackdrop {
    private static func adaptive(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: RecorderStyle.adaptive(light, dark))
    }
    static let top = adaptive(NSColor(calibratedRed: 0.945, green: 0.949, blue: 0.960, alpha: 1),
                              NSColor(calibratedRed: 0.135, green: 0.140, blue: 0.156, alpha: 1))
    static let bottom = adaptive(NSColor(calibratedRed: 0.886, green: 0.893, blue: 0.910, alpha: 1),
                                 NSColor(calibratedRed: 0.090, green: 0.093, blue: 0.104, alpha: 1))
    static let glow = adaptive(NSColor(calibratedWhite: 1, alpha: 0.8),
                               NSColor(calibratedWhite: 1, alpha: 0.06))
    static let dot = adaptive(NSColor(calibratedWhite: 0, alpha: 0.08),
                              NSColor(calibratedWhite: 1, alpha: 0.06))
}

/// The paused screen frame as a floating window, or a calm sheet before a
/// frame is available.
struct EditorStageScreen: View {
    let image: NSImage?
    var radius: CGFloat = 6

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            Color(white: 0.96)
            if let image {
                Color.clear.overlay {
                    Image(nsImage: image).resizable().scaledToFill()
                }
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach([0.7, 0.9, 0.5], id: \.self) { width in
                        GeometryReader { proxy in
                            Capsule().fill(Color.black.opacity(0.1))
                                .frame(width: proxy.size.width * width, height: 4)
                        }
                        .frame(height: 4)
                    }
                }
                .padding(12)
            }
        }
        .clipShape(shape)
        .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
    }
}

/// The screen keeps the video's own proportions and fits inside a box of
/// the stage's fractions on both axes, so any frame — wide or tall — shows
/// as a floating window on the desktop instead of a cropped slice.
func editorStageScreenSize(in stage: CGSize, image: NSImage?, widthFraction: CGFloat, heightLimit: CGFloat = 0.8) -> CGSize {
    let box = CGSize(width: stage.width * widthFraction, height: stage.height * heightLimit)
    guard let size = image?.size, size.width > 1, size.height > 1 else {
        let width = min(box.width, box.height * 16.0 / 9.0)
        return CGSize(width: width, height: width * 9.0 / 16.0)
    }
    let scale = min(box.width / size.width, box.height / size.height)
    return CGSize(width: size.width * scale, height: size.height * scale)
}

// MARK: - Opening

struct EditorOpeningStageLayout: Equatable {
    let screenCenter: CGPoint
    let screenSize: CGSize
    let screenCornerRadius: CGFloat
    let cameraCenter: CGPoint
    let cameraSize: CGFloat
    let cameraCornerRadius: CGFloat
    let stickerCenter: CGPoint

    static func compute(
        in stageSize: CGSize,
        project: RecorderProject,
        screenImage: NSImage?
    ) -> Self {
        let baseScreenSize = editorStageScreenSize(
            in: stageSize,
            image: screenImage,
            widthFraction: 0.68,
            heightLimit: 0.70
        )
        let scaleFactor = min(max(CGFloat(project.canvas.contentScale), 0.35), 1.25)
        let screenSize = CGSize(
            width: baseScreenSize.width * scaleFactor,
            height: baseScreenSize.height * scaleFactor
        )
        let posX = project.canvas.contentPosition.x.isFinite
            ? min(max(CGFloat(project.canvas.contentPosition.x), 0), 1)
            : 0.5
        let posY = project.canvas.contentPosition.y.isFinite
            ? min(max(CGFloat(project.canvas.contentPosition.y), 0), 1)
            : 0.5
        let screenCenter = CGPoint(
            x: stageSize.width / 2 + (posX - 0.5) * (stageSize.width - screenSize.width),
            y: stageSize.height / 2 + (posY - 0.5) * (stageSize.height - screenSize.height)
        )
        let screenCornerRadius: CGFloat = if project.canvas.usesNoBackground {
            0
        } else {
            min(
                max(CGFloat(project.canvas.cornerRadius) * min(screenSize.width, screenSize.height) / 360, 2),
                min(screenSize.width, screenSize.height) * 0.25
            )
        }

        let cameraSize = min(max(stageSize.height * CGFloat(project.camera.size) * 0.85, 22), 50)
        let camX = project.camera.position.x.isFinite
            ? min(max(CGFloat(project.camera.position.x), 0), 1)
            : 0.85
        let camY = project.camera.position.y.isFinite
            ? min(max(CGFloat(project.camera.position.y), 0), 1)
            : 0.82
        let camInset: CGFloat = 10
        let cameraCenter = CGPoint(
            x: camInset + cameraSize / 2 + camX * max(stageSize.width - cameraSize - camInset * 2, 0),
            y: camInset + cameraSize / 2 + camY * max(stageSize.height - cameraSize - camInset * 2, 0)
        )
        let cameraCornerRadius = cameraSize * 0.5 * CGFloat(min(max(project.camera.roundness, 0), 1))

        let firstSticker = project.timeline.stickerClips.first {
            $0.timing.startTime <= 0.000_1 && $0.timing.endTime > 0.000_1
        }
        let stickerCenter: CGPoint = if let firstSticker {
            CGPoint(
                x: min(max(stageSize.width * CGFloat(firstSticker.position.x), 22), max(stageSize.width - 22, 22)),
                y: min(max(stageSize.height * CGFloat(firstSticker.position.y), 20), max(stageSize.height - 20, 20))
            )
        } else {
            CGPoint(x: stageSize.width * 0.2 + 4, y: stageSize.height * 0.24)
        }

        return Self(
            screenCenter: screenCenter,
            screenSize: screenSize,
            screenCornerRadius: screenCornerRadius,
            cameraCenter: cameraCenter,
            cameraSize: cameraSize,
            cameraCornerRadius: cameraCornerRadius,
            stickerCenter: stickerCenter
        )
    }
}

/// The opening choreography, replayed on the stage with the project's own
/// layout, order, stagger, duration and curve. Disabled openings stand still.
struct EditorOpeningStage: View {
    let project: RecorderProject
    let screenImage: NSImage?
    let elements: [OpeningSequenceElement]
    var isPaused = false
    var height: CGFloat = 158
    @Environment(\.editorIsActive) private var isEditorActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate = Date()

    private var sequence: OpeningSequence { project.openingSequence }

    private var animates: Bool {
        sequence.isEnabled && isEditorActive && !reduceMotion && !isPaused
    }

    /// Long openings are compressed so the loop stays readable.
    private var playScale: Double { min(1, 2.4 / max(sequence.duration, 0.01)) }
    private var cycle: Double { 0.5 + sequence.duration * playScale + 1.3 }

    var body: some View {
        EditorInspectorStage(height: height) {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animates)) { timeline in
                let elapsed = animates
                    ? timeline.date.timeIntervalSince(startDate).truncatingRemainder(dividingBy: cycle) - 0.5
                    : .infinity
                scene(time: elapsed / playScale)
            }
        }
        .saturation(sequence.isEnabled ? 1 : 0.35)
        .overlay(alignment: .bottomLeading) {
            if !sequence.isEnabled {
                Text(appLocalized("未启用"))
                    .font(.appUI(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .frame(height: 20)
                    .background(.black.opacity(0.5), in: Capsule())
                    .padding(10)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottomLeading)))
                    .accessibilityHidden(true)
            }
        }
        .animation(SpringMotion.hover, value: sequence.isEnabled)
        .onChange(of: sequence) { _, _ in startDate = Date() }
    }

    private func scene(time: Double) -> some View {
        let included = elements.filter { sequence.includedElements.contains($0) }
        let stagger = min(sequence.stagger, sequence.maximumStagger(for: included.count))
        let elementDuration = max(
            sequence.duration - stagger * Double(max(included.count - 1, 0)),
            OpeningSequence.minimumElementDuration
        )
        func progress(_ element: OpeningSequenceElement) -> Double {
            guard sequence.isEnabled, let slot = included.firstIndex(of: element) else { return 1 }
            let start = Double(slot) * stagger
            return ElementMotionPreview.progress((time - start) / elementDuration, curve: sequence.motionCurve)
        }
        return GeometryReader { proxy in
            let layout = EditorOpeningStageLayout.compute(
                in: proxy.size,
                project: project,
                screenImage: screenImage
            )
            ZStack {
                EditorStageScreen(image: screenImage, radius: layout.screenCornerRadius)
                    .frame(width: layout.screenSize.width, height: layout.screenSize.height)
                    .modifier(OpeningEntrance(
                        progress: progress(.screen),
                        preset: sequence.preset,
                        direction: sequence.direction,
                        element: .screen
                    ))
                    .position(layout.screenCenter)

                if elements.contains(.stickers) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 1, green: 0.78, blue: 0.4), Color(red: 0.98, green: 0.5, blue: 0.45)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay { AppLineIcon(kind: .sparkle, size: 14).foregroundStyle(.white) }
                        .frame(width: 38, height: 30)
                        .rotationEffect(.degrees(-6))
                        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                        .modifier(OpeningEntrance(
                            progress: progress(.stickers),
                            preset: sequence.preset,
                            direction: sequence.direction,
                            element: .stickers
                        ))
                        .position(layout.stickerCenter)
                }

                if elements.contains(.camera) {
                    let cameraShape = RoundedRectangle(
                        cornerRadius: layout.cameraCornerRadius,
                        style: .continuous
                    )
                    cameraShape
                        .fill(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.62)], startPoint: .top, endPoint: .bottom))
                        .overlay { AppLineIcon(kind: .person, size: max(layout.cameraSize * 0.42, 12)).foregroundStyle(.white.opacity(0.9)) }
                        .overlay { cameraShape.strokeBorder(.white, lineWidth: 2) }
                        .frame(width: layout.cameraSize, height: layout.cameraSize)
                        .shadow(color: .black.opacity(0.3), radius: 5, y: 2)
                        .modifier(OpeningEntrance(
                            progress: progress(.camera),
                            preset: sequence.preset,
                            direction: sequence.direction,
                            element: .camera
                        ))
                        .position(layout.cameraCenter)
                }
            }
        }
    }
}

/// Mirrors the renderer's curve language for the preview only.
enum ElementMotionPreview {
    static func progress(_ linear: Double, curve: ElementMotionCurve) -> Double {
        let x = min(max(linear.isFinite ? linear : 1, 0), 1)
        switch curve {
        case .smooth: return x * x * x * (x * (x * 6 - 15) + 10)
        case .swift: return 1 - pow(1 - x, 4)
        case .gentle: return 1 - pow(1 - x, 3)
        }
    }
}

private struct OpeningEntrance: ViewModifier {
    let progress: Double
    let preset: OpeningSequencePreset
    let direction: OpeningDirection
    let element: OpeningSequenceElement

    func body(content: Content) -> some View {
        let remaining = 1 - progress
        let vector = direction.incomingVector
        let isCentered = direction == .center
        switch preset {
        case .converge:
            let sign: CGFloat = element == .camera ? -1 : 1
            content
                .offset(
                    x: isCentered ? 0 : sign * CGFloat(vector.x) * 70 * remaining,
                    y: isCentered ? 0 : sign * CGFloat(vector.y) * 52 * remaining
                )
                .scaleEffect(0.76 + 0.24 * progress)
                .opacity(progress)
        case .sideSlide:
            let fallbackY: CGFloat = element == .stickers ? -12 : 14
            content
                .offset(
                    x: isCentered ? 0 : CGFloat(vector.x) * 76 * remaining,
                    y: isCentered ? fallbackY * remaining : CGFloat(vector.y) * 56 * remaining
                )
                .scaleEffect((isCentered ? 0.88 : 0.94) + (isCentered ? 0.12 : 0.06) * progress)
                .opacity(progress)
        case .light3D:
            if element == .screen {
                let pose = screen3DPose(remaining: remaining)
                content
                    .rotation3DEffect(
                        .degrees(pose.angle),
                        axis: pose.axis,
                        perspective: 0.65
                    )
                    .offset(
                        x: isCentered ? 0 : CGFloat(vector.x) * 32 * remaining,
                        y: isCentered ? 8 * remaining : CGFloat(vector.y) * 28 * remaining
                    )
                    .scaleEffect(0.86 + 0.14 * progress)
                    .opacity(progress)
            } else {
                let fallbackY: CGFloat = element == .stickers ? -8 : 10
                content
                    .offset(
                        x: isCentered ? 0 : CGFloat(vector.x) * 36 * remaining,
                        y: isCentered ? fallbackY * remaining : CGFloat(vector.y) * 28 * remaining
                    )
                    .scaleEffect(0.76 + 0.24 * progress)
                    .opacity(progress)
            }
        case .focusIn:
            content
                .blur(radius: 9 * remaining)
                .scaleEffect(1 + 0.10 * remaining)
                .offset(
                    x: CGFloat(vector.x) * 16 * remaining,
                    y: CGFloat(vector.y) * 12 * remaining
                )
                .opacity(progress)
        case .curtainReveal:
            content
                .mask {
                    revealMask
                }
                .scaleEffect(0.95 + 0.05 * progress)
                .offset(
                    x: CGFloat(vector.x) * 10 * remaining,
                    y: CGFloat(vector.y) * 8 * remaining
                )
                .opacity(min(progress * 2.2, 1))
        }
    }

    private func screen3DPose(remaining: Double) -> (angle: Double, axis: (x: CGFloat, y: CGFloat, z: CGFloat)) {
        switch direction {
        case .center: (28 * remaining, (1, -0.25, 0))
        case .bottom: (34 * remaining, (1, 0, 0))
        case .top: (-34 * remaining, (1, 0, 0))
        case .left: (-28 * remaining, (0.2, 1, 0))
        case .right: (28 * remaining, (0.2, 1, 0))
        }
    }

    @ViewBuilder
    private var revealMask: some View {
        if progress >= 0.999 {
            Color.white
        } else if progress <= 0.001 {
            Color.clear
        } else if direction == .center {
            GeometryReader { proxy in
                let maxRadius = hypot(proxy.size.width / 2, proxy.size.height / 2)
                let outer = maxRadius * 1.24 * progress
                let inner = max(outer - maxRadius * 0.24, 0)
                RadialGradient(
                    colors: [.white, .clear],
                    center: .center,
                    startRadius: inner,
                    endRadius: max(outer, inner + 0.5)
                )
            }
        } else {
            let points: (start: UnitPoint, end: UnitPoint) = switch direction {
            case .left: (.leading, .trailing)
            case .right: (.trailing, .leading)
            case .top: (.top, .bottom)
            case .bottom: (.bottom, .top)
            case .center: (.center, .center)
            }
            let lead = min(max(progress * 1.22, 0), 1)
            let trail = min(max(progress * 1.22 - 0.22, 0), lead)
            LinearGradient(
                stops: [
                    .init(color: .white, location: trail),
                    .init(color: .clear, location: lead),
                ],
                startPoint: points.start,
                endPoint: points.end
            )
        }
    }
}

// MARK: - Zoom

/// The zoom track explained by doing it: a focus point glides across the
/// frame, the viewfinder arms close around it, and the picture settles into
/// a closer view — then drifts on to the next subject. The same grammar the
/// export renderer speaks.
struct EditorZoomStage: View {
    let screenImage: NSImage?
    var height: CGFloat = 136
    @Environment(\.editorIsActive) private var isEditorActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate = Date()

    private var animates: Bool { isEditorActive && !reduceMotion }
    private static let cycle: Double = 3.6
    /// Focus points in the screen window's own unit space.
    private static let focusA = UnitPoint(x: 0.63, y: 0.38)
    private static let focusB = UnitPoint(x: 0.36, y: 0.62)

    /// Smoothstep between two times.
    private func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let x = min(max((t - a) / (b - a), 0), 1)
        return x * x * (3 - 2 * x)
    }

    var body: some View {
        EditorInspectorStage(height: height) {
            GeometryReader { proxy in
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animates)) { timeline in
                    let elapsed = animates ? timeline.date.timeIntervalSince(startDate) : 0
                    let cycleIndex = Int(floor(elapsed / Self.cycle))
                    let t = elapsed.truncatingRemainder(dividingBy: Self.cycle) / Self.cycle
                    scene(t: t, cycle: cycleIndex, in: proxy.size)
                }
            }
        }
    }

    @ViewBuilder
    private func scene(t: Double, cycle: Int, in stage: CGSize) -> some View {
        // Each cycle zooms one focus in, releases, travels, then zooms the next.
        let from = cycle.isMultiple(of: 2) ? Self.focusA : Self.focusB
        let to = cycle.isMultiple(of: 2) ? Self.focusB : Self.focusA
        let zoom = min(max(1 - ramp(t, 0.14, 0.34) + ramp(t, 0.58, 0.84), 0), 1)
        let travel = ramp(t, 0.32, 0.62)
        let focus = UnitPoint(
            x: from.x + (to.x - from.x) * travel,
            y: from.y + (to.y - from.y) * travel
        )
        let screen = editorStageScreenSize(in: stage, image: screenImage, widthFraction: 0.6, heightLimit: 0.7)
        let focusPoint = CGPoint(
            x: (stage.width - screen.width) / 2 + focus.x * screen.width,
            y: (stage.height - screen.height) / 2 + focus.y * screen.height
        )
        ZStack {
            EditorStageScreen(image: screenImage)
                .frame(width: screen.width, height: screen.height)
                .overlay {
                    CaptureViewfinder(inset: 16 - 10 * zoom, arm: 10 + 6 * zoom, radius: 6)
                        .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .shadow(color: .black.opacity(0.35), radius: 2)
                }
                .scaleEffect(1 + 0.2 * zoom, anchor: focus)
                .position(x: stage.width / 2, y: stage.height / 2)

            // The focus dot: visible while the camera travels, resting inside
            // the arms once the zoom has settled.
            Circle()
                .fill(.white)
                .frame(width: 9, height: 9)
                .overlay { Circle().strokeBorder(.white.opacity(0.5), lineWidth: 3) }
                .shadow(color: .black.opacity(0.35), radius: 2)
                .opacity(min(travel, 1 - zoom) > 0 ? 1 : 0.55)
                .position(focusPoint)
        }
    }
}

// MARK: - Screen 3D

/// What the 屏幕 3D track does, shown once: the screen window swings through
/// a slow pendulum of perspective tilt and drift, like a card being looked
/// at from slightly different seats.
struct EditorScreenMotionStage: View {
    let screenImage: NSImage?
    var height: CGFloat = 170
    @Environment(\.editorIsActive) private var isEditorActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate = Date()

    private var animates: Bool { isEditorActive && !reduceMotion }
    private static let cycle: Double = 4.8

    var body: some View {
        EditorInspectorStage(height: height) {
            GeometryReader { proxy in
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animates)) { timeline in
                    let elapsed = animates ? timeline.date.timeIntervalSince(startDate) : 0
                    scene(phase: (elapsed / Self.cycle).truncatingRemainder(dividingBy: 1), in: proxy.size)
                }
            }
        }
    }

    @ViewBuilder
    private func scene(phase: Double, in stage: CGSize) -> some View {
        let wobble = sin(phase * 2 * .pi)
        let settle = cos(phase * 2 * .pi)
        let screen = editorStageScreenSize(
            in: stage, image: screenImage, widthFraction: 0.6, heightLimit: 0.68
        )
        EditorStageScreen(image: screenImage)
            .frame(width: screen.width, height: screen.height)
            .rotation3DEffect(
                .degrees(wobble * 5),
                axis: (x: 1, y: 0, z: 0),
                anchor: .center,
                perspective: 0.55
            )
            .rotation3DEffect(
                .degrees(wobble * 10),
                axis: (x: 0, y: 1, z: 0),
                anchor: .center,
                perspective: 0.55
            )
            .offset(x: wobble * 16)
            .shadow(color: .black.opacity(0.30), radius: 12, x: -wobble * 10, y: 8)
            .scaleEffect(1 + 0.04 * settle)
            .position(x: stage.width / 2, y: stage.height / 2)
    }
}

// MARK: - Segment map

/// One thin film strip: every primary segment in output order, the edited
/// one raised and lit. Reading "which clip is this" takes a glance instead
/// of a number.
struct EditorSegmentMap: View {
    @Environment(\.consolePalette) private var palette
    let segments: [ResolvedRecordingSegment]
    let selectedIndex: Int
    let totalDuration: TimeInterval

    var body: some View {
        GeometryReader { proxy in
            let total = max(totalDuration, 0.001)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(EditorTheme.chrome(0.06))
                ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                    let x = proxy.size.width * CGFloat(segment.outputStart / total)
                    let width = max(
                        proxy.size.width * CGFloat(segment.outputDuration / total) - 2,
                        3
                    )
                    Capsule()
                        .fill(
                            index == selectedIndex
                                ? (palette?.fill ?? EditorTheme.platinumAccent)
                                : EditorTheme.chrome(0.17)
                        )
                        .frame(
                            width: width,
                            height: index == selectedIndex ? 12 : 7
                        )
                        .shadow(
                            color: index == selectedIndex
                                ? (palette?.fill ?? EditorTheme.platinumAccent).opacity(0.35)
                                : .clear,
                            radius: 3
                        )
                        .position(
                            x: x + width / 2 + 1,
                            y: proxy.size.height / 2
                        )
                }
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}
