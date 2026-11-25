import SwiftUI

/// 根表面的 Reduce Motion 防线，同时抑制子视图继承的显式动画事务。
private struct AppMotionSafety: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transaction { transaction in
            if reduceMotion || SpringMotion.reducesMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }
}

extension View {
    func appMotionSafety() -> some View { modifier(AppMotionSafety()) }
}
