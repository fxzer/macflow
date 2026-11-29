import AppKit
import CoreImage
import RecorderCore
import XCTest
@testable import MacFlowApp

final class Batch2BRenderingTests: XCTestCase {
    func testBlurCaps5KWorkingEdgeAndKeepsOriginalExtent() {
        let bounds = CGRect(x: 40, y: 70, width: 5_120, height: 2_880)
        let scale = SharedGaussianBlur.scale(for: bounds)
        XCTAssertEqual(bounds.width * scale, 1_600)
        let output = SharedGaussianBlur.apply(CIImage(color: .red).cropped(to: bounds), radius: 40, bounds: bounds)
        XCTAssertEqual(output.extent, bounds)
    }

    func testClampedPhotoBlurDoesNotCreateBlackEdges() {
        let bounds = CGRect(x: 40, y: 70, width: 5_120, height: 2_880)
        let image = SharedGaussianBlur.apply(CIImage(color: .red).cropped(to: bounds), radius: 80, bounds: bounds)
        let context = CIContext()
        for point in [CGPoint(x: 40, y: 70), CGPoint(x: 5_159, y: 2_949)] {
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(image, toBitmap: &pixel, rowBytes: 4,
                bounds: CGRect(origin: point, size: CGSize(width: 1, height: 1)),
                format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            XCTAssertGreaterThan(pixel[0], 250)
            XCTAssertEqual(pixel[1], 0)
            XCTAssertEqual(pixel[2], 0)
            XCTAssertEqual(pixel[3], 255)
        }
    }

    func testShadowBlurPreservesTransparentOutsideAndSoftEdge() {
        let bounds = CGRect(x: 0, y: 0, width: 1_920, height: 1_080)
        let mask = CIImage(color: .white).cropped(to: CGRect(x: 400, y: 300, width: 800, height: 400))
        let output = SharedGaussianBlur.apply(mask, radius: 24, bounds: bounds, clampsEdges: false)
        let context = CIContext()
        func alpha(x: CGFloat, y: CGFloat) -> UInt8 {
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(output, toBitmap: &pixel, rowBytes: 4,
                bounds: CGRect(x: x, y: y, width: 1, height: 1),
                format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return pixel[3]
        }
        XCTAssertLessThan(alpha(x: 0, y: 0), 2)
        XCTAssertGreaterThan(alpha(x: 800, y: 500), 250)
        XCTAssertGreaterThan(alpha(x: 400, y: 500), 80)
        XCTAssertLessThan(alpha(x: 400, y: 500), 180)
    }

    /// 实际执行 Core Image 像素渲染，排除只测构图 API 的虚假加速。
    func test5KBlurPixelEquivalenceAndMeasuredRenderCost() throws {
        let bounds = CGRect(x: 0, y: 0, width: 5_120, height: 2_880)
        let source = try XCTUnwrap(CIFilter(name: "CICheckerboardGenerator", parameters: [
            "inputWidth": 28.0, "inputSharpness": 0.8,
            "inputColor0": CIColor(red: 0.1, green: 0.3, blue: 0.8),
            "inputColor1": CIColor(red: 0.9, green: 0.7, blue: 0.2),
        ])?.outputImage).cropped(to: bounds)
        let baseline = source.clampedToExtent().applyingFilter("CIGaussianBlur",
            parameters: [kCIInputRadiusKey: 32]).cropped(to: bounds)
        let optimized = SharedGaussianBlur.apply(source, radius: 32, bounds: bounds)
        let context = CIContext(options: [.cacheIntermediates: false])
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: 5_120 * 2_880 * 4)
        func render(_ image: CIImage) -> Double {
            let start = ProcessInfo.processInfo.systemUptime
            context.render(image, toBitmap: &pixels, rowBytes: 5_120 * 4, bounds: bounds,
                format: .RGBA8, colorSpace: colorSpace)
            return (ProcessInfo.processInfo.systemUptime - start) * 1_000
        }
        _ = render(baseline); _ = render(optimized)
        var old: [Double] = [], new: [Double] = []
        for _ in 0..<5 { old.append(render(baseline)); new.append(render(optimized)) }
        let smallBounds = CGRect(x: 0, y: 0, width: 320, height: 180)
        func sample(_ image: CIImage) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 320 * 180 * 4)
            context.render(image.transformed(by: CGAffineTransform(scaleX: 1.0 / 16, y: 1.0 / 16)),
                toBitmap: &bytes, rowBytes: 320 * 4, bounds: smallBounds, format: .RGBA8, colorSpace: colorSpace)
            return bytes
        }
        let a = sample(baseline), b = sample(optimized)
        let meanError = zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count) / 255
        XCTAssertLessThan(meanError, 0.025)
        print("Batch2B 5K Gaussian radius32, 预热各1次/实测各5次: 原路径ms=\(old), 新路径ms=\(new), 均值绝对像素误差=\(meanError)")
    }

    @MainActor
    func testCursorImageLayerDoesNotCastRectangularShadowBox() throws {
        _ = NSApplication.shared
        let view = SharedRenderedPreviewNSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.layer?.backgroundColor = NSColor.white.cgColor
        let events = [
            PointerEventRecord(time: 0, location: NormalizedPoint(x: 0.5, y: 0.5), kind: .leftClick),
            PointerEventRecord(time: 0.4, location: NormalizedPoint(x: 0.65, y: 0.55), kind: .move),
        ]
        let timelineMap = try TimelineMap(sourceSequence: .fullRecording, fullSourceDuration: 1.0)
        let pointerTrack = ProjectPointerTrack(timelineMap: timelineMap, sourceEvents: events)
        var project = RecorderProject()
        project.cursorStyle.clickEffectStyle = .ripple
        project.cursorStyle.size = 2
        let arrowMetrics = try XCTUnwrap(CursorAssetLibrary.resolvedAsset(for: .automatic)?.metrics)
        XCTAssertEqual(arrowMetrics.scaleReferenceHeight, arrowMetrics.intrinsicSize.height)
        let plan = FrameSceneEvaluator.renderPlan(
            project: project,
            presentationTime: 0.08,
            outputDuration: 1.0,
            frameRate: 60,
            canvasSize: CompositionSize(width: 400, height: 300),
            sourceAspectRatio: 16.0 / 9.0,
            pointerTrack: pointerTrack,
            cursorMetrics: arrowMetrics,
            cursorMetricsByAssetID: CursorAssetLibrary.metricsByAssetID
        )

        view.updateCursorOverlay(scene: plan.scene, separatesCursor: true)
        XCTAssertFalse(view.cursorImageLayer.isHidden)
        XCTAssertNil(view.cursorImageLayer.shadowPath, "透明箭头光标的阴影不能设矩形 shadowPath，否则透明区会变实心灰方块")
        XCTAssertFalse(view.cursorClickLayer.isHidden, "涟漪点击外环应可见")
        XCTAssertNil(view.cursorClickLayer.fillColor, "涟漪点击外环必须是空心描边环")
        XCTAssertGreaterThan(view.cursorClickLayer.lineWidth, 0)

        // 单独验证阴影。系统光标的字形与涟漪会因环境和采样位置覆盖角点。
        var cursorOnly = plan.scene
        cursorOnly.cursor?.isClicking = false
        cursorOnly.cursor?.clickPhase = nil
        view.updateCursorOverlay(scene: cursorOnly, separatesCursor: true)
        let ciContext = CIContext()
        let spriteExtent = CGRect(x: 0, y: 0, width: 64, height: 64)
        let sprite = CIImage(color: .black).cropped(to: spriteExtent.insetBy(dx: 22, dy: 22))
            .composited(over: CIImage(color: .clear).cropped(to: spriteExtent))
        view.cursorImageLayer.contents = try XCTUnwrap(ciContext.createCGImage(sprite, from: spriteExtent))

        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 300,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let gfx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        view.layer?.render(in: gfx.cgContext)
        let box = view.cursorImageLayer.frame
        let cornerSamples = [
            CGPoint(x: box.maxX - 2, y: box.minY + 2),
            CGPoint(x: box.minX + 2, y: box.minY + 2),
            CGPoint(x: box.maxX - 2, y: box.maxY - 2),
        ]
        for pt in cornerSamples {
            let color = try XCTUnwrap(rep.colorAt(x: Int(pt.x), y: 299 - Int(pt.y))?.usingColorSpace(.deviceRGB))
            XCTAssertGreaterThan(color.redComponent, 0.94, "预览光标四角应为白底，不能出现灰矩形")
            XCTAssertGreaterThan(color.greenComponent, 0.94)
            XCTAssertGreaterThan(color.blueComponent, 0.94)
        }

        let canvasRect = CGRect(x: 0, y: 0, width: 400, height: 300)
        let exported = SharedFrameCursorRenderer.render(
            source: sprite,
            scene: try XCTUnwrap(cursorOnly.cursor),
            over: CIImage(color: .white).cropped(to: canvasRect),
            canvasRect: canvasRect
        )
        for pt in cornerSamples {
            var pixel = [UInt8](repeating: 0, count: 4)
            ciContext.render(exported, toBitmap: &pixel, rowBytes: 4,
                bounds: CGRect(x: floor(pt.x), y: floor(pt.y), width: 1, height: 1),
                format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            XCTAssertGreaterThan(pixel[0], 240, "导出光标四角应为白底，不能出现灰矩形")
            XCTAssertGreaterThan(pixel[1], 240)
            XCTAssertGreaterThan(pixel[2], 240)
        }
    }

    func testShadowBlurPadsOutsideBoundsSoEdgeMasksStillGlowInside() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        let outsideEdgeMask = CIImage(color: .white).cropped(to: CGRect(x: -10, y: 50, width: 12, height: 120))
        let output = SharedGaussianBlur.apply(outsideEdgeMask, radius: 24, bounds: bounds, clampsEdges: false)
        XCTAssertTrue(bounds.contains(output.extent))
        XCTAssertGreaterThan(output.extent.maxX, 20)
        let context = CIContext()
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(output, toBitmap: &pixel, rowBytes: 4,
            bounds: CGRect(x: 4, y: 110, width: 1, height: 1),
            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        XCTAssertGreaterThan(pixel[3], 20, "画布边缘外延伸出的阴影应保留柔和扩散，不应被硬裁剪成零")
    }

    func testCachedRoundedShadowMatchesSharedGaussianBlurForContainedAndClippedCards() {
        SharedShadowMaskCache.resetCache()
        let context = CIContext(options: [.cacheIntermediates: false])
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let shadow = FrameShadow(opacity: 0.45, radius: 24, offset: CompositionPoint(x: 0, y: 12))

        for (canvasRect, sourceRect) in [
            (CGRect(x: 0, y: 0, width: 1_920, height: 1_080), CGRect(x: 240, y: 160, width: 1_440, height: 760)),
            (CGRect(x: 0, y: 0, width: 1_920, height: 1_080), CGRect(x: -120, y: -80, width: 2_160, height: 1_240)),
        ] {
            let unblurred = ContinuousCornerMask.mask(rect: sourceRect, radius: 24)
                .transformed(by: CGAffineTransform(translationX: shadow.offset.x, y: -shadow.offset.y))
            let reference = SharedGaussianBlur.apply(
                unblurred,
                radius: shadow.radius,
                bounds: canvasRect,
                clampsEdges: false
            )
            let cachedFirst = SharedShadowMaskCache.mask(
                sourceRect: sourceRect,
                cornerRadius: 24,
                shadow: shadow,
                canvasRect: canvasRect
            )
            let cachedSecond = SharedShadowMaskCache.mask(
                sourceRect: sourceRect,
                cornerRadius: 24,
                shadow: shadow,
                canvasRect: canvasRect
            )
            XCTAssertTrue(canvasRect.contains(cachedFirst.extent))
            XCTAssertEqual(cachedFirst.extent, cachedSecond.extent)
            XCTAssertFalse(cachedFirst.extent.isEmpty)

            var refBytes = [UInt8](repeating: 0, count: 192 * 108 * 4)
            var cacheBytes = [UInt8](repeating: 0, count: 192 * 108 * 4)
            let sampleBounds = CGRect(x: 0, y: 0, width: 192, height: 108)
            let downscale = CGAffineTransform(scaleX: 0.1, y: 0.1)
            context.render(
                reference.transformed(by: downscale),
                toBitmap: &refBytes,
                rowBytes: 192 * 4,
                bounds: sampleBounds,
                format: .RGBA8,
                colorSpace: colorSpace
            )
            context.render(
                cachedSecond.transformed(by: downscale),
                toBitmap: &cacheBytes,
                rowBytes: 192 * 4,
                bounds: sampleBounds,
                format: .RGBA8,
                colorSpace: colorSpace
            )
            let alphaDiff = zip(stride(from: 3, to: refBytes.count, by: 4), stride(from: 3, to: cacheBytes.count, by: 4))
                .reduce(0.0) { $0 + abs(Double(refBytes[$1.0]) - Double(cacheBytes[$1.1])) } / Double(192 * 108) / 255.0
            XCTAssertLessThan(alphaDiff, 0.015)
        }
    }
}
