import AppKit

/// 菜单栏统一使用品牌的圆角轮廓；内部标记区分待机、录制和暂停。
enum RecorderStatusIcon: Sendable {
    case app, recording, paused

    @MainActor
    var image: NSImage {
        switch self {
        case .app: Self.appImage
        case .recording: Self.recordingImage
        case .paused: Self.pausedImage
        }
    }

    @MainActor private static let appImage = makeImage(.app)
    @MainActor private static let recordingImage = makeImage(.recording)
    @MainActor private static let pausedImage = makeImage(.paused)

    @MainActor
    private static func makeImage(_ icon: Self) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let color: NSColor = switch icon {
            case .app: .black
            case .recording: .systemRed
            case .paused: .systemOrange
            }
            color.set()
            let outline = NSBezierPath(
                roundedRect: NSRect(x: 1.75, y: 2.5, width: 14.5, height: 13),
                xRadius: 4.25, yRadius: 4.25
            )
            outline.lineWidth = 1.5
            outline.stroke()

            switch icon {
            case .app:
                // 保留 App 标志的双峰波纹，省去小尺寸下难以辨认的玻璃底和渐变。
                let wave = NSBezierPath()
                wave.move(to: NSPoint(x: 3.8, y: 6.6))
                wave.curve(to: NSPoint(x: 6.3, y: 11.2),
                    controlPoint1: NSPoint(x: 4.7, y: 6.6),
                    controlPoint2: NSPoint(x: 5.2, y: 11.2))
                wave.curve(to: NSPoint(x: 9, y: 7.2),
                    controlPoint1: NSPoint(x: 7.4, y: 11.2),
                    controlPoint2: NSPoint(x: 7.9, y: 7.2))
                wave.curve(to: NSPoint(x: 11.7, y: 11.2),
                    controlPoint1: NSPoint(x: 10.1, y: 7.2),
                    controlPoint2: NSPoint(x: 10.6, y: 11.2))
                wave.curve(to: NSPoint(x: 14.2, y: 6.6),
                    controlPoint1: NSPoint(x: 12.8, y: 11.2),
                    controlPoint2: NSPoint(x: 13.3, y: 6.6))
                wave.lineWidth = 1.6
                wave.lineCapStyle = .round
                wave.lineJoinStyle = .round
                wave.stroke()
            case .recording:
                NSBezierPath(ovalIn: NSRect(x: 6, y: 6, width: 6, height: 6)).fill()
            case .paused:
                for x in [5.75, 10.0] {
                    NSBezierPath(
                        roundedRect: NSRect(x: x, y: 5.75, width: 2.25, height: 6.5),
                        xRadius: 0.75, yRadius: 0.75
                    ).fill()
                }
            }
            return true
        }
        image.isTemplate = icon == .app
        return image
    }
}
