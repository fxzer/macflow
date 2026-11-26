import SwiftUI

private struct ConsoleRevealKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var consoleReveal: Bool {
        get { self[ConsoleRevealKey.self] }
        set { self[ConsoleRevealKey.self] = newValue }
    }
}

/// 页面内容立即可读；只用一次短位移提示切换，不按屏幕位置排队。
private struct ConsoleRevealModifier: ViewModifier {
    @Environment(\.consoleReveal) private var reveals
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .offset(y: reveals && !shown && !reduceMotion && !SpringMotion.reducesMotion ? 6 : 0)
            .onAppear {
                withAnimation(SpringMotion.animation(.insertion, reduceMotion: reduceMotion)) { shown = true }
            }
    }
}

extension View {
    func consoleReveal() -> some View { modifier(ConsoleRevealModifier()) }
    func consolePageArrival() -> some View { modifier(ConsoleRevealModifier()) }
}

extension AnyTransition {
    static var consolePage: AnyTransition {
        guard !SpringMotion.reducesMotion else { return .identity }
        return .opacity.animation(SpringMotion.crossfade)
    }

    static func editorSubpage(edge: Edge) -> AnyTransition {
        guard !SpringMotion.reducesMotion else { return .identity }
        let drift: CGSize = switch edge {
        case .leading: CGSize(width: -6, height: 0)
        case .trailing: CGSize(width: 6, height: 0)
        case .top: CGSize(width: 0, height: -6)
        case .bottom: CGSize(width: 0, height: 6)
        }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(drift)).animation(SpringMotion.insertion),
            removal: .opacity.animation(SpringMotion.removal)
        )
    }
}

/// 整行文字短淡变；不再逐字错拍、模糊或改变基线。
struct EditorRollingTitle: View {
    let text: String
    var size: CGFloat = 38
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(text)
            .font(.appUI(size: size, weight: .semibold))
            .tracking(-size * 0.03)
            .foregroundStyle(EditorTheme.primaryText)
            .frame(height: size * 1.22, alignment: .leading)
            .contentTransition(.opacity)
            .animation(SpringMotion.animation(.crossfade, reduceMotion: reduceMotion), value: text)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Live readout on the canvas

/// While a knob, slider or curve node is being moved, the canvas itself says
/// what is changing: the frame corners draw in and a small readout appears.
/// The inspector controls post here; the stage draws it.
@MainActor
final class EditorConsoleHUD: ObservableObject {
    static let shared = EditorConsoleHUD()

    @Published private(set) var label = ""
    @Published private(set) var value = ""
    @Published private(set) var isActive = false
    private var hideTask: Task<Void, Never>?

    func show(title: String, text: String) { show(label: title, value: text) }

    func show(label: String, value: String) {
        if self.label != label { self.label = label }
        if self.value != value { self.value = value }
        if !isActive { isActive = true }
        scheduleHide(after: 1.6)
    }

    /// The gesture ended: keep the readout a moment so the final value can
    /// be read, then let it go.
    func release() { scheduleHide(after: 0.9) }

    private func scheduleHide(after seconds: Double) {
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.isActive = false
        }
    }
}

struct EditorConsoleHUDOverlay: View {
    @ObservedObject private var hud = EditorConsoleHUD.shared
    var color: Color = .white

    var body: some View {
        GeometryReader { proxy in
            let inset: CGFloat = hud.isActive ? 20 : 8
            ZStack(alignment: .bottomLeading) {
                EditorConsoleHUDBrackets(color: color, inset: inset, size: proxy.size)
                    .equatable()
                HStack(spacing: 7) {
                    Text(appLocalized(hud.label))
                        .font(.appUI(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.78))
                    Text(hud.value)
                        .font(.appUI(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(.black.opacity(0.58), in: Capsule(style: .continuous))
                .padding(.leading, inset + 4)
                .padding(.bottom, inset + 2)
                .opacity(hud.isActive ? 1 : 0)
                .offset(y: hud.isActive ? 0 : 6)
            }
            .opacity(hud.isActive ? 1 : 0)
            .animation(SpringMotion.reducesMotion ? nil : SpringMotion.quick, value: hud.isActive)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct EditorConsoleHUDBrackets: View, Equatable {
        let color: Color
        let inset: CGFloat
        let size: CGSize

        var body: some View {
            ForEach(0..<4, id: \.self) { corner in
                Bracket(corner: corner)
                    .stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    .frame(width: 18, height: 18)
                    .shadow(color: .black.opacity(0.45), radius: 2)
                    .position(
                        x: corner % 2 == 0 ? inset + 9 : size.width - inset - 9,
                        y: corner < 2 ? inset + 9 : size.height - inset - 9
                    )
            }
        }
    }

    private struct Bracket: Shape {
        let corner: Int
        func path(in rect: CGRect) -> Path {
            var path = Path()
            let r: CGFloat = 5
            switch corner {
            case 0:
                path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
                path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            case 1:
                path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
                path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            case 2:
                path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r))
                path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.maxY), control: CGPoint(x: rect.minX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            default:
                path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.maxY))
                path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY - r), control: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            }
            return path
        }
    }
}
