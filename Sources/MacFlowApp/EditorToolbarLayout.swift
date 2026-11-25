import SwiftUI

/// 标题始终位于窗口中线；两侧占用取较大值，标题只缩短宽度而不左右漂移。
struct EditorToolbarGeometry: Equatable {
    let leading: CGRect
    let title: CGRect
    let trailing: CGRect

    init(width: CGFloat, leadingWidth: CGFloat, trailingWidth: CGFloat, height: CGFloat = EditorChromeMetrics.titleBarHeight) {
        let leftInset: CGFloat = 78
        let rightInset: CGFloat = 12
        let gap: CGFloat = 8
        leading = CGRect(x: leftInset, y: 0, width: leadingWidth, height: height)
        trailing = CGRect(x: width - rightInset - trailingWidth, y: 0, width: trailingWidth, height: height)
        let exclusion = max(leading.maxX + gap, width - trailing.minX + gap)
        let titleWidth = max(0, min(360, width - 2 * exclusion))
        title = CGRect(x: (width - titleWidth) / 2, y: 0, width: titleWidth, height: height)
    }
}

struct EditorToolbarLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? EditorWorkspaceLayout.minimumWindowSize.width,
               height: EditorChromeMetrics.titleBarHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let geometry = EditorToolbarGeometry(width: bounds.width,
            leadingWidth: subviews[0].sizeThatFits(.unspecified).width,
            trailingWidth: subviews[2].sizeThatFits(.unspecified).width)
        for (view, frame) in zip(subviews, [geometry.leading, geometry.title, geometry.trailing]) {
            view.place(at: CGPoint(x: bounds.minX + frame.midX, y: bounds.minY + frame.midY),
                       anchor: .center, proposal: ProposedViewSize(frame.size))
        }
    }
}
