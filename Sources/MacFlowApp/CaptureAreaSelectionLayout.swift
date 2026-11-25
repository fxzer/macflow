import Foundation

/// Toolbar geometry uses the desktop's available area. The selected recording
/// rectangle continues to use the complete display, including menu bar/Dock.
enum CaptureAreaSelectionLayout {
    static func scale(in available: CGRect, preferred: CGFloat) -> CGFloat {
        min(preferred, available.width / (608 + 24), available.height / (60 + 24))
    }

    static func toolbarFrame(for selection: CGRect, in available: CGRect, scale: CGFloat) -> CGRect {
        let size = CGSize(width: 608 * scale, height: 60 * scale)
        let safe = available.insetBy(dx: 12 * scale, dy: 12 * scale)
        let below = selection.minY - size.height - 14 * scale
        let above = selection.maxY + 14 * scale
        let y: CGFloat
        if below >= safe.minY, below + size.height <= safe.maxY {
            y = below
        } else if above >= safe.minY, above + size.height <= safe.maxY {
            y = above
        } else {
            y = min(max(below, safe.minY), safe.maxY - size.height)
        }
        let x = min(max(selection.midX - size.width / 2, safe.minX), safe.maxX - size.width)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}

extension CaptureAreaSelectionLayout {
    /// 小选区把尺寸标签移到外侧；没有安全位置时省略标签，保留手柄与控制条。
    static func sizeBadgeFrame(for selection: CGRect, size: CGSize, in available: CGRect,
                               controls: CGRect?, scale: CGFloat) -> CGRect? {
        let safe = available.insetBy(dx: 8 * scale, dy: 8 * scale)
        let center = CGRect(x: selection.midX - size.width / 2,
                            y: selection.midY - size.height / 2,
                            width: size.width, height: size.height)
        var candidates: [CGRect] = []
        if selection.insetBy(dx: 20 * scale, dy: 20 * scale).contains(center) {
            candidates.append(center)
        }
        candidates += [
            CGRect(x: center.minX, y: selection.maxY + 20 * scale, width: size.width, height: size.height),
            CGRect(x: center.minX, y: selection.minY - size.height - 20 * scale, width: size.width, height: size.height),
            CGRect(x: selection.maxX + 20 * scale, y: center.minY, width: size.width, height: size.height)
        ]
        return candidates.first { candidate in
            safe.contains(candidate) && !(controls?.insetBy(dx: -6 * scale, dy: -6 * scale).intersects(candidate) ?? false)
        }
    }
}

enum CaptureWindowSelectionLayout {
    static func confirmationCardFrame(for target: CGRect, in available: CGRect) -> CGRect {
        let safe = available.insetBy(dx: 20, dy: 20)
        let size = CGSize(width: min(436, safe.width), height: min(60, safe.height))
        let below = target.minY - size.height - 14
        let above = target.maxY + 14
        let preferredY = below >= safe.minY ? below
            : (above + size.height <= safe.maxY ? above : target.maxY - size.height - 22)
        return CGRect(x: min(max(target.midX - size.width / 2, safe.minX), safe.maxX - size.width),
                      y: min(max(preferredY, safe.minY), safe.maxY - size.height),
                      width: size.width, height: size.height)
    }
}
