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

    private static let statusGlyphScale: CGFloat = 0.93

    @MainActor
    private static func makeImage(_ icon: Self) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { _ in
            if let cgContext = NSGraphicsContext.current?.cgContext {
                cgContext.saveGState()
                cgContext.translateBy(x: 10, y: 10)
                cgContext.scaleBy(x: statusGlyphScale, y: statusGlyphScale)
                cgContext.translateBy(x: -10, y: -10)
            }
            defer { NSGraphicsContext.current?.cgContext.restoreGState() }

            let color: NSColor = switch icon {
            case .app: .black
            case .recording: .systemRed
            case .paused: .systemOrange
            }
            color.set()
            let outline = NSBezierPath(
                roundedRect: NSRect(x: 1.75, y: 1.75, width: 16.5, height: 16.5),
                xRadius: 4.2, yRadius: 4.2
            )
            outline.lineWidth = 1.65
            outline.stroke()

            switch icon {
            case .app:
                // 保留 App 标志的双峰波纹，按 20×20 正方画布等比放大舒展。
                let wave = NSBezierPath()
                wave.move(to: NSPoint(x: 4.2, y: 7.4))
                wave.curve(to: NSPoint(x: 7.0, y: 12.6),
                    controlPoint1: NSPoint(x: 5.2, y: 7.4),
                    controlPoint2: NSPoint(x: 5.8, y: 12.6))
                wave.curve(to: NSPoint(x: 10.0, y: 8.1),
                    controlPoint1: NSPoint(x: 8.2, y: 12.6),
                    controlPoint2: NSPoint(x: 8.8, y: 8.1))
                wave.curve(to: NSPoint(x: 13.0, y: 12.6),
                    controlPoint1: NSPoint(x: 11.2, y: 8.1),
                    controlPoint2: NSPoint(x: 11.8, y: 12.6))
                wave.curve(to: NSPoint(x: 15.8, y: 7.4),
                    controlPoint1: NSPoint(x: 14.2, y: 12.6),
                    controlPoint2: NSPoint(x: 14.8, y: 7.4))
                wave.lineWidth = 1.75
                wave.lineCapStyle = .round
                wave.lineJoinStyle = .round
                wave.stroke()
            case .recording:
                NSBezierPath(ovalIn: NSRect(x: 6.6, y: 6.6, width: 6.8, height: 6.8)).fill()
            case .paused:
                for x in [6.25, 11.25] {
                    NSBezierPath(
                        roundedRect: NSRect(x: x, y: 6.2, width: 2.5, height: 7.6),
                        xRadius: 0.85, yRadius: 0.85
                    ).fill()
                }
            }
            return true
        }
        image.isTemplate = icon == .app
        return image
    }
}
