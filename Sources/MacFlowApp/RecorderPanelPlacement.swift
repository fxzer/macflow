import Foundation
import RecorderCore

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

    /// 将左上角归一化的区域选框换算为 AppKit 全局屏幕坐标（左下角原点）。
    static func areaScreenRect(
        selection: NormalizedRect,
        screenFrame: CGRect
    ) -> CGRect {
        let clamped = selection.constrained()
        return CGRect(
            x: screenFrame.minX + screenFrame.width * clamped.x,
            y: screenFrame.minY + screenFrame.height * (1 - clamped.y - clamped.height),
            width: screenFrame.width * clamped.width,
            height: screenFrame.height * clamped.height
        ).integral
    }

    /// 区域录制控制条跟随选框定位：同屏优先放区域底部，底部空间不足切到顶部，
    /// 顶部与底部都放不下时按剩余空间较大的一侧夹在可视屏内，避免越界或跳到其他屏幕。
    static func frame(
        aroundArea area: CGRect,
        layout: RecorderIslandLayout,
        visibleFrame: CGRect,
        gap: CGFloat = 14,
        edgeMargin: CGFloat = 12
    ) -> CGRect {
        let placementSize = layout.placementSize
        let safe = visibleFrame.insetBy(dx: edgeMargin, dy: edgeMargin)
        let minX = safe.minX
        let maxX = max(safe.minX, safe.maxX - placementSize.width)
        let x = min(max((area.midX - placementSize.width / 2).rounded(), minX), maxX)

        let belowY = (area.minY - gap - placementSize.height).rounded()
        let aboveY = (area.maxY + gap).rounded()
        let minY = safe.minY
        let maxY = max(safe.minY, safe.maxY - placementSize.height)

        let y: CGFloat
        if belowY >= minY && belowY <= maxY {
            y = belowY
        } else if aboveY >= minY && aboveY <= maxY {
            y = aboveY
        } else {
            let bottomSpace = max(0, area.minY - safe.minY)
            let topSpace = max(0, safe.maxY - area.maxY)
            y = bottomSpace >= topSpace ? minY : maxY
        }

        let placementRect = CGRect(origin: CGPoint(x: x, y: y), size: placementSize)
        return frame(centeredOn: placementRect, contentSize: layout.canvasSize, visibleFrame: nil)
    }
}
