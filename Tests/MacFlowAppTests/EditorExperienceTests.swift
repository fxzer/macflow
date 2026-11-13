import XCTest
import RecorderCore
@testable import MacFlowApp

final class AdaptiveCanvasTests: XCTestCase {
    func testAdaptiveMarginsMatchForLandscapePortraitAndFrameChromeAtEveryExportSize() {
        for source in [(1920, 1080), (600, 400), (1080, 1920)] {
            for frame in [ScreenFrameStyle.none, .windowDark, .browserDark, .devicePhone] {
                var project = RecorderProject()
                project.canvas.padding = 100
                project.canvas.borderWidth = 3
                project.canvas.screenFrame = frame
                let ratio = Double(source.0) / Double(source.1)
                for resolution in [CanvasResolution.source, .fullHD, .ultraHD] {
                    let dimensions = project.canvas.pixelDimensions(
                        resolution: resolution, sourceAspectRatio: ratio,
                        sourcePixelSize: CanvasDimensions(width: source.0, height: source.1)
                    )
                    let width = Double(dimensions.width), height = Double(dimensions.height)
                    let scale = CompositionSceneEvaluator.canonicalStyleScale(canvasWidth: width, canvasHeight: height)
                    let scene = CompositionSceneEvaluator.evaluate(project: project, time: 0,
                        canvasWidth: width, canvasHeight: height, sourceAspectRatio: ratio, styleScale: scale)
                    // 摆放断言必须落在渲染矩形上：fittedRect 只是内容基准框，
                    // 真实位置还叠加了 placement 的整卡居中偏移。
                    let rect = scene.screen.finalRect
                    let insets = ScreenFrameGeometry.decorationInsetsAtScaleOne(
                        style: frame, frameScale: project.canvas.screenFrameScale,
                        toolbarScale: project.canvas.screenFrameToolbarScale,
                        fittedWidth: rect.width, fittedHeight: rect.height, styleScale: scale)
                    let border = 3 * scale
                    let margins = [rect.x - insets.left - border, rect.y - insets.top - border,
                                   width - rect.x - rect.width - insets.right - border,
                                   height - rect.y - rect.height - insets.bottom - border]
                    for margin in margins { XCTAssertEqual(margin, 100 * scale, accuracy: 2) }
                    XCTAssertEqual(rect.width / rect.height, ratio, accuracy: 0.000_001)
                }
            }
        }
    }

    /// 用户验收契约：拖动“边距”旋钮的全程，视频卡片宽高比必须恒定（不拉伸
    /// 不压缩），四边留白保持相等。遍历整个边距范围与裁切组合。
    func testPaddingSweepKeepsVideoAspectAndEqualMargins() {
        let crop = NormalizedCrop(x: 0.06, y: 0, width: 0.88, height: 1) // 模拟 16:9 裁切
        for padding in [0.0, 12, 60, 120, 193, 240, 310, 380, 450] {
            var project = RecorderProject()
            project.canvas.padding = padding
            project.canvas.borderWidth = 3
            project.canvas.screenFrame = .none
            project.canvas.crop = crop
            let sourceRatio = 600.0 / 400.0
            let croppedRatio = sourceRatio * crop.width / crop.height
            let dimensions = project.canvas.pixelDimensions(
                resolution: .fullHD,
                // 生产调用方（VideoExporter.outputSize）传入的是预乘裁切的比例
                sourceAspectRatio: croppedRatio,
                sourcePixelSize: CanvasDimensions(width: 600, height: 400)
            )
            let width = Double(dimensions.width), height = Double(dimensions.height)
            let scale = CompositionSceneEvaluator.canonicalStyleScale(canvasWidth: width, canvasHeight: height)
            let scene = CompositionSceneEvaluator.evaluate(project: project, time: 0,
                canvasWidth: width, canvasHeight: height, sourceAspectRatio: sourceRatio, styleScale: scale)
            let rect = scene.screen.finalRect
            // 视频内容比例恒等于裁切比例：旋钮不得拉伸或压缩画面
            XCTAssertEqual(rect.width / rect.height, croppedRatio, accuracy: 0.000_001,
                           "padding=\(padding) 时视频被拉伸")
            // 四边留白（含描边）全部等于 padding
            let border = 3 * scale
            let margins = [rect.x - border, rect.y - border,
                           width - rect.x - rect.width - border,
                           height - rect.y - rect.height - border]
            for margin in margins {
                XCTAssertEqual(margin, padding * scale, accuracy: 2,
                               "padding=\(padding) 时四边留白不等")
            }
            // 画布比例必须与布局模型一致，否则预览会出额外留白
            let layout = project.canvas.adaptiveLayout(sourceAspectRatio: croppedRatio)
            XCTAssertEqual(Double(width) / Double(height),
                           layout.canvas.width / layout.canvas.height, accuracy: 0.01)
        }
    }

    func testFixedCanvasRatioKeepsItsAuthoredDimensions() {
        var canvas = CanvasStyle()
        canvas.aspectRatio = .landscape
        canvas.padding = 180
        let dimensions = canvas.pixelDimensions(resolution: .fullHD, sourceAspectRatio: 1.5)
        XCTAssertEqual(dimensions.width, 1920)
        XCTAssertEqual(dimensions.height, 1080)
    }

    func testDisablingAutomaticZoomKeepsPointerEventsWithoutAddingAnimations() throws {
        let events = [PointerEventRecord(time: 2, location: .init(x: 0.3, y: 0.4), kind: .leftClick)]
        let disabled = try RecordingPointerFinalization.prepare(events: events, startOffset: 0,
            sourceStartTime: 0, createsAutomaticZooms: false, easing: .spring, transitionDuration: 0.7)
        let enabled = try RecordingPointerFinalization.prepare(events: events, startOffset: 0,
            sourceStartTime: 0, createsAutomaticZooms: true, easing: .spring, transitionDuration: 0.7)
        XCTAssertEqual(disabled.events, enabled.events)
        XCTAssertTrue(disabled.automaticZoomAnimations.isEmpty)
        XCTAssertFalse(enabled.automaticZoomAnimations.isEmpty)
    }
}

final class ZoomOriginSemanticsTests: XCTestCase {
    func testLegacyRepairNeverRegroupsTracksContainingManualClips() {
        let clicks = [PointerClick(time: 1, location: .init(x: 0.4, y: 0.5))]
        let events = [PointerEventRecord(time: 1, location: .init(x: 0.4, y: 0.5), kind: .leftClick)]
        let expected = AutoZoomPlanner.makeAnimations(for: clicks)
        XCTAssertFalse(expected.isEmpty)

        // 用户手动编辑过的自动片段会转成 manual（EditorInspectorCommands），
        // 因此任何含 manual 的轨道都必须原样返回，避免"移除自动缩放"误删。
        var mixed = expected
        mixed[0].origin = .manual
        XCTAssertEqual(AutoZoomPlanner.repairingLegacyAutomaticAnimations(mixed, for: events), mixed)

        let handDrawn = [ZoomAnimationClip(startTime: 2, endTime: 4, origin: .manual)]
        XCTAssertEqual(AutoZoomPlanner.repairingLegacyAutomaticAnimations(handDrawn, for: events), handDrawn)
    }
}
