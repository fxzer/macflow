import Foundation

extension RecorderPanelPolicy {
    /// 屏幕由本次调用决定；保存的位置只能在这块屏幕内复用。
    static func frameForRequestedScreen(
        savedFrame: CGRect?,
        layout: RecorderIslandLayout,
        visibleFrame: CGRect
    ) -> CGRect {
        let anchor = savedFrame.flatMap { saved in
            saved.intersection(visibleFrame).isEmpty ? nil : saved
        } ?? visibleFrame
        return frame(centeredOn: anchor, layout: layout, visibleFrame: visibleFrame)
    }
}
