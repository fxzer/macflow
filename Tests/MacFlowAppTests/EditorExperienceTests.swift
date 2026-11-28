import XCTest
import RecorderCore
@testable import MacFlowApp

final class AdaptiveCanvasTests: XCTestCase {
    /// 检查真正送入渲染器的场景，而非只检查尺寸辅助函数。
    /// “适应”模式下外画布锁定素材与样机包络比例（随边距变化保持稳定），录屏卡片严格保持原始比例并对称留白。
    func testPaddingSweepKeepsCanvasVideoAndExportRatiosStable() {
        for source in [(1920, 1080), (600, 400), (1080, 1920)] {
            for frame in [ScreenFrameStyle.none, .windowDark, .browserDark, .devicePhone] {
                for crop in [NormalizedCrop(), NormalizedCrop(x: 0.06, y: 0, width: 0.88, height: 1)] {
                    let ratio = Double(source.0) / Double(source.1) * crop.width / crop.height
                    for resolution in [CanvasResolution.source, .fullHD, .ultraHD] {
                        var previousWidth = Double.infinity
                        var lockedCanvasRatio: Double?
                        for padding in stride(from: 0.0, through: 450, by: 25) {
                            var project = RecorderProject()
                            project.canvas.padding = padding
                            project.canvas.borderWidth = 3
                            project.canvas.screenFrame = frame
                            project.canvas.crop = crop
                            let dimensions = project.canvas.pixelDimensions(
                                resolution: resolution, sourceAspectRatio: ratio,
                                sourcePixelSize: CanvasDimensions(width: source.0, height: source.1))
                            let width = Double(dimensions.width), height = Double(dimensions.height)
                            let expectedCanvas = project.canvas.adaptiveLayout(sourceAspectRatio: ratio).canvas
                            let expectedRatio = expectedCanvas.width / expectedCanvas.height
                            if let locked = lockedCanvasRatio {
                                XCTAssertEqual(expectedRatio, locked, accuracy: 0.000_001)
                            } else {
                                lockedCanvasRatio = expectedRatio
                            }
                            XCTAssertEqual(width / height, expectedRatio, accuracy: 0.01)
                            let scale = CompositionSceneEvaluator.canonicalStyleScale(canvasWidth: width, canvasHeight: height)
                            let scene = CompositionSceneEvaluator.evaluate(project: project, time: 0,
                                canvasWidth: width, canvasHeight: height,
                                sourceAspectRatio: Double(source.0) / Double(source.1), styleScale: scale)
                            let rect = scene.screen.finalRect
                            XCTAssertEqual(rect.width / rect.height, ratio, accuracy: 0.000_001)
                            if resolution != .source {
                                XCTAssertLessThanOrEqual(rect.width, previousWidth + 2)
                                previousWidth = rect.width
                            }
                            let insets = ScreenFrameGeometry.decorationInsetsAtScaleOne(
                                style: frame, frameScale: project.canvas.screenFrameScale,
                                toolbarScale: project.canvas.screenFrameToolbarScale,
                                fittedWidth: rect.width, fittedHeight: rect.height, styleScale: scale)
                            let border = 3 * scale
                            let margins = [rect.x - insets.left - border, rect.y - insets.top - border,
                                width - rect.x - rect.width - insets.right - border,
                                height - rect.y - rect.height - insets.bottom - border]
                            XCTAssertEqual(margins[0], margins[2], accuracy: 0.01)
                            XCTAssertEqual(margins[1], margins[3], accuracy: 0.01)
                            XCTAssertEqual(min(margins[0], margins[1]), padding * scale, accuracy: 2.5)
                            XCTAssertGreaterThanOrEqual(margins[0], padding * scale - 2.5)
                            XCTAssertGreaterThanOrEqual(margins[1], padding * scale - 2.5)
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

    func testPaddedCanvasZoomCoversViewportWithoutAsymmetricVoidOrEdgeClip() {
        var project = RecorderProject()
        project.canvas.aspectRatio = .adaptive
        project.canvas.padding = 100
        project.canvas.cornerRadius = 24
        project.canvas.screenFrame = .none
        let sourceAspect = 674.0 / 867.0
        let width = 1080.0
        let height = 1080.0 / sourceAspect
        let styleScale = CompositionSceneEvaluator.canonicalStyleScale(canvasWidth: width, canvasHeight: height)

        // 1.6x 缩放超过画布尺寸时，画面应铺满视口而非向右上偏飞露出大块偏心背景。
        project.timeline.zoomClips = [
            ZoomAnimationClip(
                startTime: 1,
                endTime: 8,
                scale: 1.6,
                focus: NormalizedPoint(x: 0.26, y: 0.91),
                origin: .automatic,
                enterDuration: 0.5,
                exitDuration: 0.5
            )
        ]
        let zoomed = CompositionSceneEvaluator.evaluate(
            project: project,
            time: 3.3,
            canvasWidth: width,
            canvasHeight: height,
            sourceAspectRatio: sourceAspect,
            styleScale: styleScale,
            automaticZoomFocus: NormalizedPoint(x: 0.26, y: 0.91)
        )
        XCTAssertLessThanOrEqual(zoomed.screen.finalRect.x, 0.01)
        XCTAssertGreaterThanOrEqual(zoomed.screen.finalRect.x + zoomed.screen.finalRect.width, width - 0.01)
        XCTAssertLessThanOrEqual(zoomed.screen.finalRect.y, 0.01)
        XCTAssertGreaterThanOrEqual(zoomed.screen.finalRect.y + zoomed.screen.finalRect.height, height - 0.01)
        XCTAssertEqual(zoomed.screen.finalCornerRadius, 0, accuracy: 0.001)

        // 1.1x 缩放仍小于画布尺寸时，卡片应保持在画布边界内，不把单侧推到画布外裁断。
        project.timeline.zoomClips = [
            ZoomAnimationClip(
                startTime: 1,
                endTime: 8,
                scale: 1.1,
                focus: NormalizedPoint(x: 0.12, y: 0.90),
                origin: .manual,
                enterDuration: 0.5,
                exitDuration: 0.5
            )
        ]
        let mild = CompositionSceneEvaluator.evaluate(
            project: project,
            time: 3.3,
            canvasWidth: width,
            canvasHeight: height,
            sourceAspectRatio: sourceAspect,
            styleScale: styleScale
        )
        XCTAssertGreaterThanOrEqual(mild.screen.finalRect.x, -0.01)
        XCTAssertLessThanOrEqual(mild.screen.finalRect.x + mild.screen.finalRect.width, width + 0.01)
        XCTAssertGreaterThanOrEqual(mild.screen.finalRect.y, -0.01)
        XCTAssertLessThanOrEqual(mild.screen.finalRect.y + mild.screen.finalRect.height, height + 0.01)
    }

    func testNoBackgroundModeOutputsFullBleedAndPreservesAuthoredStyling() throws {
        var project = RecorderProject()
        project.canvas.padding = 100
        project.canvas.cornerRadius = 24
        project.canvas.borderWidth = 4
        project.canvas.shadowStrength = 0.35
        project.canvas.screenFrame = .browserDark
        project.canvas.backgroundSource = .none

        let encoded = try JSONEncoder().encode(project.canvas.backgroundSource)
        let decoded = try JSONDecoder().decode(BackgroundSource.self, from: encoded)
        XCTAssertEqual(decoded, .none)
        XCTAssertTrue(decoded.isNone)
        XCTAssertFalse(decoded.usesWallpaperMedia)

        let sourceAspect = 16.0 / 9.0
        let width = 1920.0
        let height = 1080.0
        let styleScale = CompositionSceneEvaluator.canonicalStyleScale(canvasWidth: width, canvasHeight: height)
        let scene = CompositionSceneEvaluator.evaluate(
            project: project,
            time: 0,
            canvasWidth: width,
            canvasHeight: height,
            sourceAspectRatio: sourceAspect,
            styleScale: styleScale
        )
        XCTAssertEqual(scene.screen.baseRect.x, 0, accuracy: 0.01)
        XCTAssertEqual(scene.screen.baseRect.y, 0, accuracy: 0.01)
        XCTAssertEqual(scene.screen.baseRect.width, width, accuracy: 0.01)
        XCTAssertEqual(scene.screen.baseRect.height, height, accuracy: 0.01)
        XCTAssertEqual(scene.screen.baseCornerRadius, 0, accuracy: 0.001)
        XCTAssertEqual(scene.screen.finalCornerRadius, 0, accuracy: 0.001)
        XCTAssertEqual(scene.screen.baseBorderWidth, 0, accuracy: 0.001)

        let frameScene = FrameSceneEvaluator.scene(
            project: project,
            time: 0,
            outputDuration: 5,
            canvasSize: CompositionSize(width: width, height: height),
            sourceAspectRatio: sourceAspect
        )
        XCTAssertNil(frameScene.screen.shadow)
        XCTAssertEqual(frameScene.screen.decoration, .none)

        // 切回任意背景后，此前设置的边距、圆角、阴影与样机立即恢复。
        project.canvas.backgroundSource = .pattern(.obsidianGrid)
        let restored = FrameSceneEvaluator.scene(
            project: project,
            time: 0,
            outputDuration: 5,
            canvasSize: CompositionSize(width: width, height: height),
            sourceAspectRatio: sourceAspect
        )
        XCTAssertNotNil(restored.screen.shadow)
        XCTAssertNotEqual(restored.screen.decoration, .none)
        XCTAssertGreaterThan(restored.screen.baseRect.x, 0)
    }

    func testDisablingProjectZoomBypassesZoomWhilePreservingClips() throws {
        var project = RecorderProject()
        project.canvas.padding = 100
        project.timeline.zoomClips = [
            ZoomAnimationClip(
                startTime: 1,
                endTime: 6,
                scale: 1.6,
                focus: NormalizedPoint(x: 0.3, y: 0.7),
                origin: .automatic,
                enterDuration: 0.5,
                exitDuration: 0.5
            )
        ]

        // 停用项目缩放后，预览与导出求值均退回 1x 且保留全部缩放片段。
        project.motion.isZoomEnabled = false
        let encoded = try JSONEncoder().encode(project.motion)
        let decoded = try JSONDecoder().decode(MotionStyle.self, from: encoded)
        XCTAssertFalse(decoded.isZoomEnabled)

        let bypassed = CompositionSceneEvaluator.evaluate(
            project: project,
            time: 3,
            canvasWidth: 1920,
            canvasHeight: 1080,
            sourceAspectRatio: 16.0 / 9.0,
            styleScale: 1
        )
        XCTAssertEqual(bypassed.screen.zoom.scale, 1, accuracy: 0.000_1)
        XCTAssertEqual(bypassed.screen.finalRect, bypassed.screen.baseRect)
        XCTAssertEqual(project.timeline.zoomClips.count, 1)

        // 重新启用后立即恢复 1.6x 缩放。
        project.motion.isZoomEnabled = true
        let enabled = CompositionSceneEvaluator.evaluate(
            project: project,
            time: 3,
            canvasWidth: 1920,
            canvasHeight: 1080,
            sourceAspectRatio: 16.0 / 9.0,
            styleScale: 1
        )
        XCTAssertEqual(enabled.screen.zoom.scale, 1.6, accuracy: 0.01)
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

final class AppearancePreferenceTests: XCTestCase {
    func testAppearanceModesAndIconsMatchSettingsThreeWayCycle() {
        XCTAssertEqual(AppAppearancePreference.allCases, [.system, .light, .dark])
        XCTAssertEqual(AppAppearancePreference.system.next, .light)
        XCTAssertEqual(AppAppearancePreference.light.next, .dark)
        XCTAssertEqual(AppAppearancePreference.dark.next, .system)

        XCTAssertEqual(AppAppearancePreference.system.icon, .appearance)
        XCTAssertEqual(AppAppearancePreference.light.icon, .sun)
        XCTAssertEqual(AppAppearancePreference.dark.icon, .moon)
    }
}
