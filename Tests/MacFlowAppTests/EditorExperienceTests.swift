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
                    let rect = scene.screen.fittedRect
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
