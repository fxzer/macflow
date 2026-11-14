import XCTest
import RecorderCore
@testable import MacFlowApp

final class AdaptiveCanvasTests: XCTestCase {
    /// 检查真正送入渲染器的场景，而非只检查尺寸辅助函数。
    /// 固定画布与完整视频同时保留比例时，边距是最小安全留白，
    /// 另一轴允许因等比容纳而留得更多。
    func testPaddingSweepKeepsCanvasVideoAndExportRatiosStable() {
        for source in [(1920, 1080), (600, 400), (1080, 1920)] {
            for frame in [ScreenFrameStyle.none, .windowDark, .browserDark, .devicePhone] {
                for crop in [NormalizedCrop(), NormalizedCrop(x: 0.06, y: 0, width: 0.88, height: 1)] {
                    let ratio = Double(source.0) / Double(source.1) * crop.width / crop.height
                    for resolution in [CanvasResolution.source, .fullHD, .ultraHD] {
                        var baseline: CanvasDimensions?
                        var previousWidth = Double.infinity
                        for padding in stride(from: 0.0, through: 450, by: 25) {
                            var project = RecorderProject()
                            project.canvas.padding = padding
                            project.canvas.borderWidth = 3
                            project.canvas.screenFrame = frame
                            project.canvas.crop = crop
                            let dimensions = project.canvas.pixelDimensions(
                                resolution: resolution, sourceAspectRatio: ratio,
                                sourcePixelSize: CanvasDimensions(width: source.0, height: source.1))
                            if let baseline {
                                XCTAssertEqual(dimensions.width, baseline.width)
                                XCTAssertEqual(dimensions.height, baseline.height)
                            } else { baseline = dimensions }
                            let width = Double(dimensions.width), height = Double(dimensions.height)
                            XCTAssertEqual(width / height, ratio, accuracy: 0.01)
                            let scale = CompositionSceneEvaluator.canonicalStyleScale(canvasWidth: width, canvasHeight: height)
                            let scene = CompositionSceneEvaluator.evaluate(project: project, time: 0,
                                canvasWidth: width, canvasHeight: height,
                                sourceAspectRatio: Double(source.0) / Double(source.1), styleScale: scale)
                            let rect = scene.screen.finalRect
                            XCTAssertEqual(rect.width / rect.height, ratio, accuracy: 0.000_001)
                            XCTAssertLessThanOrEqual(rect.width, previousWidth + 0.001)
                            previousWidth = rect.width
                            let insets = ScreenFrameGeometry.decorationInsetsAtScaleOne(
                                style: frame, frameScale: project.canvas.screenFrameScale,
                                toolbarScale: project.canvas.screenFrameToolbarScale,
                                fittedWidth: rect.width, fittedHeight: rect.height, styleScale: scale)
                            let border = 3 * scale
                            let margins = [rect.x - insets.left - border, rect.y - insets.top - border,
                                width - rect.x - rect.width - insets.right - border,
                                height - rect.y - rect.height - insets.bottom - border]
                            for margin in margins { XCTAssertGreaterThanOrEqual(margin, padding * scale - 2) }
                            XCTAssertEqual(margins[0], margins[2], accuracy: 0.01)
                            XCTAssertEqual(margins[1], margins[3], accuracy: 0.01)
                        }
                    }
                }
            }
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
