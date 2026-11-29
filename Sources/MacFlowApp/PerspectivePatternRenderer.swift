import CoreImage
import RecorderCore

enum PerspectivePatternRenderer {
    // 世界坐标 v 向远处增大，Core Image 画布的 Y 也朝上。
    private struct Projection {
        private let center: CGPoint
        private let pitch: CGFloat = 0.65
        private let depth: CGFloat

        init(canvas: CGRect) {
            center = CGPoint(x: canvas.midX, y: canvas.midY)
            // 灭点在画布中轴上，距上边缘 1.6 个短边，竖屏也能保留明显汇聚。
            let shortEdge = min(canvas.width, canvas.height)
            depth = 1 / (canvas.height / 2 + shortEdge * 1.6)
        }

        func scale(at v: CGFloat) -> CGFloat {
            1 / (1 + depth * pitch * v)
        }

        func screen(u: CGFloat, v: CGFloat) -> CGPoint {
            let scale = scale(at: v)
            return CGPoint(x: center.x + u * scale, y: center.y + pitch * v * scale)
        }

        func world(at screen: CGPoint) -> CGPoint {
            let x = screen.x - center.x
            let y = screen.y - center.y
            let denominator = 1 - depth * y
            return CGPoint(x: x / denominator, y: y / denominator / pitch)
        }

        func rowSpacing(atScreenY y: CGFloat, step: CGFloat) -> CGFloat {
            let scale = 1 - depth * (y - center.y)
            return step * pitch * scale * scale
        }
    }

    static func spacingMultiplier(for preset: BackgroundPatternPreset) -> CGFloat {
        switch preset {
        case .obsidianGrid, .engineeringWhiteGrid: 2.65
        case .midnightDots, .architecturalDots: 1.35
        case .isometricMesh, .lightIsometricMesh: 1.8
        }
    }

    static func mask(
        preset: BackgroundPatternPreset,
        canvas: CGRect,
        defaultSpacing: CGFloat,
        scaleRatio: CGFloat,
        time: Double
    ) -> CIImage? {
        let width = Int(ceil(canvas.width))
        let height = Int(ceil(canvas.height))
        let step = defaultSpacing * scaleRatio
        guard width > 0, height > 0, step.isFinite, step > 0 else { return nil }
        // 格距随滑块线性变化，笔触和圆点只随平方根变化。
        let elementScale = defaultSpacing * sqrt(scaleRatio)
        let gray = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }

        let shortEdge = min(canvas.width, canvas.height)
        let projection = Projection(canvas: canvas)
        let paths = patternPaths(
            preset: preset,
            canvas: canvas,
            projection: projection,
            step: step,
            elementScale: elementScale,
            time: time,
            flipY: false
        )

        context.translateBy(x: -canvas.minX, y: -canvas.minY)
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(canvas)
        context.setFillColor(gray: 1, alpha: 1)
        for path in paths {
            context.addPath(path)
            context.fillPath()
        }

        let visible = canvas.insetBy(dx: -shortEdge * 0.04, dy: -shortEdge * 0.04)
        let (vMin, vMax) = worldVBounds(for: visible, projection: projection)
        fadeDistantDetail(in: context, projection: projection, vMin: vMin, vMax: vMax, step: step, shortEdge: shortEdge)
        guard let image = context.makeImage() else { return nil }
        return CIImage(cgImage: image, options: [.colorSpace: NSNull()])
            .transformed(by: CGAffineTransform(translationX: canvas.minX, y: canvas.minY))
            .cropped(to: canvas)
    }

    static func vectorPaths(
        preset: BackgroundPatternPreset,
        size: CGSize,
        step: CGFloat,
        elementScale: CGFloat,
        time: Double
    ) -> [CGPath] {
        guard size.width > 0, size.height > 0, step.isFinite, step > 0, elementScale.isFinite, elementScale > 0 else {
            return []
        }
        let canvas = CGRect(origin: .zero, size: size)
        let projection = Projection(canvas: canvas)
        return patternPaths(
            preset: preset,
            canvas: canvas,
            projection: projection,
            step: step,
            elementScale: elementScale,
            time: time,
            flipY: true
        )
    }

    private static func worldVBounds(for visible: CGRect, projection: Projection) -> (min: CGFloat, max: CGFloat) {
        let corners = [
            CGPoint(x: visible.minX, y: visible.minY), CGPoint(x: visible.maxX, y: visible.minY),
            CGPoint(x: visible.minX, y: visible.maxY), CGPoint(x: visible.maxX, y: visible.maxY),
        ].map { projection.world(at: $0) }
        return (corners.map(\.y).min() ?? 0, corners.map(\.y).max() ?? 0)
    }

    private static func patternPaths(
        preset: BackgroundPatternPreset,
        canvas: CGRect,
        projection: Projection,
        step: CGFloat,
        elementScale: CGFloat,
        time: Double,
        flipY: Bool
    ) -> [CGPath] {
        let shortEdge = min(canvas.width, canvas.height)
        let visible = canvas.insetBy(dx: -shortEdge * 0.04, dy: -shortEdge * 0.04)
        let corners = [
            CGPoint(x: visible.minX, y: visible.minY), CGPoint(x: visible.maxX, y: visible.minY),
            CGPoint(x: visible.minX, y: visible.maxY), CGPoint(x: visible.maxX, y: visible.maxY),
        ].map { projection.world(at: $0) }
        let uMin = corners.map(\.x).min() ?? 0
        let uMax = corners.map(\.x).max() ?? 0
        let vMin = corners.map(\.y).min() ?? 0
        let vMax = corners.map(\.y).max() ?? 0
        // 每秒沿世界纵轴推进 0.9 格，正交网格的纵线始终锚定。
        let safeTime = time.isFinite ? max(time, 0) : 0
        let period = 1.0 / 0.9
        let cycle = safeTime.truncatingRemainder(dividingBy: period) / period
        let phase = CGFloat(cycle) * step

        func positions(from min: CGFloat, through max: CGFloat, offset: CGFloat) -> StrideThrough<CGFloat> {
            stride(from: ceil((min - offset) / step) * step + offset, through: max, by: step)
        }

        func outputPoint(_ point: CGPoint) -> CGPoint {
            flipY ? CGPoint(x: point.x, y: canvas.maxY - point.y) : point
        }

        switch preset {
        case .midnightDots, .architecturalDots:
            let path = CGMutablePath()
            for v in positions(from: vMin, through: vMax, offset: phase + step / 2) {
                let radius = elementScale * 0.045 * projection.scale(at: v)
                for u in positions(from: uMin, through: uMax, offset: step / 2) {
                    let point = projection.screen(u: u, v: v)
                    guard visible.contains(point) else { continue }
                    let mapped = outputPoint(point)
                    path.addEllipse(in: CGRect(
                        x: mapped.x - radius, y: mapped.y - radius, width: 2 * radius, height: 2 * radius
                    ))
                }
            }
            return [path]
        case .obsidianGrid, .engineeringWhiteGrid, .isometricMesh, .lightIsometricMesh:
            let isOrthogonal = preset == .obsidianGrid || preset == .engineeringWhiteGrid
            let lineWidth = elementScale * 0.012

            func appendLine(to path: CGMutablePath, from u0: CGFloat, _ v0: CGFloat, to u1: CGFloat, _ v1: CGFloat) {
                let start = projection.screen(u: u0, v: v0)
                let end = projection.screen(u: u1, v: v1)
                let length = hypot(end.x - start.x, end.y - start.y)
                guard length > 0 else { return }
                let nx = (start.y - end.y) / length * lineWidth / 2
                let ny = (end.x - start.x) / length * lineWidth / 2
                let near = projection.scale(at: v0)
                let far = projection.scale(at: v1)
                path.move(to: outputPoint(CGPoint(x: start.x + nx * near, y: start.y + ny * near)))
                path.addLine(to: outputPoint(CGPoint(x: end.x + nx * far, y: end.y + ny * far)))
                path.addLine(to: outputPoint(CGPoint(x: end.x - nx * far, y: end.y - ny * far)))
                path.addLine(to: outputPoint(CGPoint(x: start.x - nx * near, y: start.y - ny * near)))
                path.closeSubpath()
            }

            // 同一方向的线互不交叠，按方向分路径批量填充，避免交叉线反绕镂空与逐条光栅化。
            let primary = CGMutablePath()
            let secondary = CGMutablePath()
            if isOrthogonal {
                for u in positions(from: uMin, through: uMax, offset: 0) {
                    appendLine(to: primary, from: u, vMin, to: u, vMax)
                }
                for v in positions(from: vMin, through: vMax, offset: phase + step / 2) {
                    appendLine(to: secondary, from: uMin, v, to: uMax, v)
                }
            } else {
                for offset in positions(from: uMin + vMin, through: uMax + vMax, offset: phase) {
                    appendLine(to: primary, from: offset - vMin, vMin, to: offset - vMax, vMax)
                }
                for offset in positions(from: uMin - vMax, through: uMax - vMin, offset: -phase) {
                    appendLine(to: secondary, from: offset + vMin, vMin, to: offset + vMax, vMax)
                }
            }
            return [primary, secondary]
        }
    }

    private static func fadeDistantDetail(
        in context: CGContext,
        projection: Projection,
        vMin: CGFloat,
        vMax: CGFloat,
        step: CGFloat,
        shortEdge: CGFloat
    ) {
        let near = projection.screen(u: 0, v: vMin)
        let far = projection.screen(u: 0, v: vMax)
        // 按低清参考画布判断最小可分辨间距，避免导出在相同区域恢复过密细节。
        let pixelScale = max(shortEdge / 600, 1)
        guard projection.rowSpacing(atScreenY: far.y, step: step) / pixelScale < 4 else { return }
        let locations = (0...12).map { CGFloat($0) / 12 }
        let components: [CGFloat] = locations.flatMap { fraction in
            let y = near.y + (far.y - near.y) * fraction
            let spacing = projection.rowSpacing(atScreenY: y, step: step) / pixelScale
            let visibility = min(max((spacing - 1.5) / 2.5, 0), 1)
            return [0, 1 - visibility * visibility * (3 - 2 * visibility)]
        }
        guard let gradient = CGGradient(
            colorSpace: CGColorSpaceCreateDeviceGray(), colorComponents: components,
            locations: locations, count: locations.count
        ) else { return }
        context.drawLinearGradient(
            gradient,
            start: near,
            end: far,
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    static func overlay(mask: CIImage, color: CGColor, opacity: Double) -> CIImage {
        let color = color.copy(alpha: color.alpha * opacity) ?? color
        return CIImage(color: CIColor(cgColor: color)).cropped(to: mask.extent)
            .applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: mask.extent),
                kCIInputMaskImageKey: mask,
            ])
    }
}
