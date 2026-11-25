import Combine
import SwiftUI

/// 坐标变化只由对应指示器订阅，轨道本体持有引用，不订阅鼠标位置。
@MainActor
final class EditorTimelineHoverPoint: ObservableObject {
    @Published private(set) var point: CGPoint?
    func update(_ point: CGPoint?) {
        guard self.point != point else { return }
        self.point = point
    }
}

struct EditorTimelineHoverIndicator<Content: View>: View {
    @ObservedObject var location: EditorTimelineHoverPoint
    @ViewBuilder let content: (CGPoint?) -> Content
    var body: some View { content(location.point).transaction { $0.animation = nil } }
}
