import SwiftUI

/// 原地 3 秒倒计时二次确认状态器：第 1 次点击进入武装并沿环形进度条倒计时，
/// 3 秒内再次点击立即触发动作；超时或失焦时自动复位，避免打断操作的弹窗。
@MainActor
final class InPlaceTimedArming: ObservableObject {
    @Published private(set) var isArmed = false
    @Published private(set) var countdownProgress: CGFloat = 1
    @Published private(set) var generation = UUID()

    private var disarmTask: Task<Void, Never>?

    deinit {
        disarmTask?.cancel()
    }

    func trigger(duration: TimeInterval = 3.0, action: () -> Void) {
        if isArmed {
            disarm()
            action()
            return
        }
        disarmTask?.cancel()
        let nextGeneration = UUID()
        generation = nextGeneration
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) {
            countdownProgress = 1
        }
        withAnimation(SpringMotion.quick) {
            isArmed = true
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isArmed, self.generation == nextGeneration else { return }
            withAnimation(.linear(duration: duration)) {
                self.countdownProgress = 0
            }
        }
        disarmTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.disarm()
        }
    }

    func disarm() {
        disarmTask?.cancel()
        disarmTask = nil
        generation = UUID()
        guard isArmed else { return }
        withAnimation(SpringMotion.quick) {
            isArmed = false
            countdownProgress = 1
        }
    }
}

/// 圆形/胶囊按键武装态的 3 秒白色倒计时外环，避免各页面重复描边实现。
struct InPlaceCountdownRingOverlay: View {
    @ObservedObject var arming: InPlaceTimedArming
    var inset: CGFloat = 2
    var lineWidth: CGFloat = 1.5

    var body: some View {
        if arming.isArmed {
            Circle()
                .inset(by: inset)
                .trim(from: 1 - arming.countdownProgress, to: 1)
                .stroke(.white.opacity(0.82), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .id(arming.generation)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }
}

/// Capsule path whose trim origin sits at 12 o'clock (top center) and advances
/// clockwise, matching circular progress and countdown rings without rotating
/// a wide capsule by 90 degrees.
struct TopStartCapsule: InsettableShape {
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let bounds = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard bounds.width > 0, bounds.height > 0 else { return Path() }
        let radius = min(bounds.width, bounds.height) * 0.5
        var path = Path()
        if bounds.width <= bounds.height {
            path.addArc(
                center: CGPoint(x: bounds.midX, y: bounds.midY),
                radius: radius,
                startAngle: .degrees(-90),
                endAngle: .degrees(270),
                clockwise: false
            )
            return path
        }
        let leftCenterX = bounds.minX + radius
        let rightCenterX = bounds.maxX - radius
        let centerY = bounds.midY
        path.move(to: CGPoint(x: bounds.midX, y: bounds.minY))
        path.addLine(to: CGPoint(x: rightCenterX, y: bounds.minY))
        path.addArc(
            center: CGPoint(x: rightCenterX, y: centerY),
            radius: radius,
            startAngle: .degrees(-90),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: leftCenterX, y: bounds.maxY))
        path.addArc(
            center: CGPoint(x: leftCenterX, y: centerY),
            radius: radius,
            startAngle: .degrees(90),
            endAngle: .degrees(270),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}
