import AppKit
import RecorderCore
import SwiftUI
import XCTest
@testable import MacFlowApp

@MainActor
final class Batch2AInteractionTests: XCTestCase {
    func testPrimarySegmentRoutesToReachableFrameInspector() {
        let selection = EditorSelection.primarySegment(UUID())
        XCTAssertEqual(EditorInspectorRouting.tab(for: selection), .frame)
        for current in InspectorTab.allCases {
            let expected: InspectorTab = current == .audio ? .audio : .frame
            XCTAssertEqual(EditorInspectorRouting.explicitTabAfterSelectionChange(selection, current: current), expected)
        }
        XCTAssertEqual(EditorInspectorRouting.explicitTabAfterSelectionChange(selection, current: nil), .frame)
    }

    func testBlankClickAndAccidentalMicroDragNeverCommitRange() {
        for dx: CGFloat in [0, 0.5, -0.5, 3.99, -3.99, .nan, .infinity] {
            XCTAssertFalse(EditorTimelineRangeCreationPolicy.shouldCommit(horizontalTranslation: dx))
        }
        for dx: CGFloat in [4, -4, 100, -100] {
            XCTAssertTrue(EditorTimelineRangeCreationPolicy.shouldCommit(horizontalTranslation: dx))
        }
    }

    func testAllRangeCreationUsesDrawnIntervalWithoutClickFallback() throws {
        for dx: CGFloat in [0, 1, -3] {
            XCTAssertNil(EditorTimelineRangeCreationPolicy.committedRange(
                start: 4, end: 4, horizontalTranslation: dx, duration: 10))
        }
        let reverse = try XCTUnwrap(EditorTimelineRangeCreationPolicy.committedRange(
            start: 7, end: 2, horizontalTranslation: -100, duration: 10))
        XCTAssertEqual(reverse, 2...7)
        let atEnd = try XCTUnwrap(EditorTimelineRangeCreationPolicy.committedRange(
            start: 10, end: 10, horizontalTranslation: 4, duration: 10))
        XCTAssertEqual(atEnd.upperBound, 10)
        XCTAssertEqual(atEnd.upperBound - atEnd.lowerBound,
            EditorMotionTimelinePresentation.minimumDuration, accuracy: 1e-9)
    }

    func testZoomPreviewClockUpdatesOnPausedSeekWithoutPublishingWholeInspector() {
        let controller = EditorPlaybackController()
        let clock = EditorZoomFocusClock()
        controller.addNativeTimelineObserver(clock)
        XCTAssertEqual(clock.outputTime, 0)
        controller.latestOutputTime = 7
        XCTAssertEqual(clock.outputTime, 7)
        controller.removeNativeTimelineObserver(clock)
        controller.latestOutputTime = 10
        XCTAssertEqual(clock.outputTime, 7)
    }

    func testOverlayTrimUsesMotionMinimumAtEveryZoomLevel() {
        let timing = OverlayTiming(startTime: 1, duration: 2)
        for documentWidth in [400.0, 2_000, 20_000] {
            let delta = (documentWidth / documentWidth) * 10
            let leading = EditorOverlayTimingEditing.adjustedTiming(original: timing,
                mode: .leading, delta: delta, timelineDuration: 10)
            let trailing = EditorOverlayTimingEditing.adjustedTiming(original: timing,
                mode: .trailing, delta: -delta, timelineDuration: 10)
            XCTAssertEqual(leading.duration, EditorMotionTimelinePresentation.minimumDuration, accuracy: 1e-9)
            XCTAssertEqual(trailing.duration, EditorMotionTimelinePresentation.minimumDuration, accuracy: 1e-9)
        }
    }

    func testCanvasAndInspectorShareEditingLimits() {
        XCTAssertEqual(EditorCanvasEditingLimits.screenScale, 0.25...4)
        XCTAssertEqual(EditorCanvasEditingLimits.mosaicMinimumSize, 0.01)
        XCTAssertEqual(EditorCanvasEditingLimits.stickerMinimumWidth, 0.02)
        var project = RecorderProject()
        for scale in [EditorCanvasEditingLimits.screenScale.lowerBound, EditorCanvasEditingLimits.screenScale.upperBound] {
            project.canvas.contentScale = scale
            let scene = CompositionSceneEvaluator.evaluate(project: project, time: 0,
                canvasWidth: 1080, canvasHeight: 1080, sourceAspectRatio: 1)
            XCTAssertEqual(scene.screen.manualScale, scale)
        }
    }

    func testSquareAndLargeCanvasScreenTranslationMatchesRenderedPixels() {
        for width in [1080.0, 4320] {
            for contentScale in [0.25, 0.7, 2.2, 4] {
                var project = RecorderProject()
                project.canvas.contentScale = contentScale
                project.canvas.contentPosition = .init(x: 0.5, y: 0.5)
                project.canvas.borderWidth = 12
                let before = CompositionSceneEvaluator.evaluate(project: project, time: 0,
                    canvasWidth: width, canvasHeight: width, sourceAspectRatio: 1)
                let travel = width - before.screen.baseRect.width - 2 * before.screen.baseBorderWidth
                let delta = EditorCanvasEditingLimits.positionDelta(pixels: 13, travel: travel)
                project.canvas.contentPosition.x += delta
                let after = CompositionSceneEvaluator.evaluate(project: project, time: 0,
                    canvasWidth: width, canvasHeight: width, sourceAspectRatio: 1)
                XCTAssertEqual(after.screen.baseRect.x - before.screen.baseRect.x, 13, accuracy: 1e-6)
            }
        }
        XCTAssertEqual(EditorCanvasEditingLimits.positionDelta(pixels: 50, travel: 0), 0)
        XCTAssertEqual(EditorCanvasEditingLimits.positionDelta(pixels: 50, travel: -100), -0.5)
    }

    func testCameraFullscreenLayoutIsResolvedFromSelectedClip() {
        var project = RecorderProject()
        project.camera.isHidden = true
        let clip = CameraMotionClip(timing: .init(startTime: 2, duration: 4),
            target: .init(layout: .fullscreen))
        project.timeline.cameraMotionClips = [clip]
        XCTAssertEqual(EditorCanvasEditScope.camera(.motion(clip.id)).cameraLayout(in: project), .fullscreen)
        XCTAssertEqual(EditorCanvasEditScope.camera(.base).cameraLayout(in: project), .shape(project.camera.shape))
    }

    func testNativeInspectorInputsRejectDestructiveShortcuts() {
        for context in [EditorTimelineKeyboardContext.workspace, .timeline, .canvas] {
            XCTAssertTrue(EditorTimelineKeyboardContext.allowsEditing(responder: nil, context: context))
            for input in [NSTextView(), NSButton(), NSSlider(), NSSegmentedControl(), EditorSliderKeyboardView()] {
                XCTAssertFalse(EditorTimelineKeyboardContext.allowsEditing(responder: input, context: context))
            }
        }
        XCTAssertFalse(EditorTimelineKeyboardContext.allowsEditing(responder: nil, context: .inspector))
        XCTAssertFalse(EditorTimelineKeyboardContext.allowsEditing(responder: nil, context: .other))
    }

    func testZoomPreviewTracksCurrentTimeAndClampsOutsideClip() {
        let animation = ZoomAnimationClip(startTime: 3, endTime: 20)
        typealias Preview = EditorZoomFocusPreview<EmptyView>
        XCTAssertEqual(Preview.outputTime(for: animation, currentTime: 12), 12)
        XCTAssertEqual(Preview.outputTime(for: animation, currentTime: 0), 3)
        XCTAssertEqual(Preview.outputTime(for: animation, currentTime: 24), 20)
    }

    func testSelectingOffPlayheadMotionRevealsPreviewPose() throws {
        var project = RecorderProject()
        let zoom = ZoomAnimationClip(startTime: 2, endTime: 5)
        let screen = ScreenMotionClip(timing: .init(startTime: 7, duration: 3), target: .init())
        let camera = CameraMotionClip(timing: .init(startTime: 12, duration: 3), target: .init())
        project.zoomAnimations = [zoom]
        project.timeline.screenMotionClips = [screen]
        project.timeline.cameraMotionClips = [camera]
        for (selection, start, end) in [(EditorSelection.zoom(zoom.id), 2.0, 5.0),
            (.screenMotion(screen.id), 7, 10), (.cameraMotion(camera.id), 12, 15)] {
            let reveal = try XCTUnwrap(EditorTimelineSelectionReveal.time(for: selection,
                in: project, currentTime: 0, outputDuration: 20))
            XCTAssertGreaterThanOrEqual(reveal, start)
            XCTAssertLessThan(reveal, end)
            XCTAssertNil(EditorTimelineSelectionReveal.time(for: selection,
                in: project, currentTime: reveal, outputDuration: 20))
        }
    }

    func testWindowConfirmationStaysInsideVisibleScreen() {
        let visible = CGRect(x: 0, y: 60, width: 1440, height: 790)
        for target in [CGRect(x: -400, y: -100, width: 1000, height: 1000),
                       CGRect(x: 1300, y: 800, width: 1000, height: 800)] {
            XCTAssertTrue(visible.insetBy(dx: 20, dy: 20).contains(
                CaptureWindowSelectionLayout.confirmationCardFrame(for: target, in: visible)))
        }
    }

    func testSmallSelectionBadgeAvoidsHandlesAndToolbar() throws {
        let selection = CGRect(x: 300, y: 300, width: 24, height: 24)
        let controls = CGRect(x: 100, y: 210, width: 600, height: 60)
        let badge = try XCTUnwrap(CaptureAreaSelectionLayout.sizeBadgeFrame(for: selection,
            size: .init(width: 120, height: 32), in: .init(x: 0, y: 0, width: 1000, height: 800),
            controls: controls, scale: 1))
        XCTAssertFalse(selection.insetBy(dx: -16, dy: -16).intersects(badge))
        XCTAssertFalse(controls.intersects(badge))
    }

    func testTimelineEdgeGutterKeepsPlayheadClearOfLeftTrackButtonAndRightWindowBorder() {
        let viewport = EditorTimelineRulerScrubMapping.viewportWidth(
            totalWidth: 1_000, labelWidth: 156, edgeGutter: 14
        )
        XCTAssertEqual(viewport, 816)

        // Pressing in the left gutter clamps at 0s, then sweeps continuously rightward into the timeline.
        let leftPress = EditorTimelineRulerScrubMapping.documentX(
            forEdgeGutter: .left, localX: 8, gutterWidth: 14, viewportWidth: viewport, visibleMinX: 0
        )
        XCTAssertEqual(EditorTimelineMath.clampedTime(atX: Double(leftPress), width: Double(viewport), duration: 10), 0)
        let leftSweepRight = EditorTimelineRulerScrubMapping.documentX(
            forEdgeGutter: .left, localX: 14 + viewport / 2, gutterWidth: 14, viewportWidth: viewport, visibleMinX: 0
        )
        XCTAssertEqual(EditorTimelineMath.clampedTime(atX: Double(leftSweepRight), width: Double(viewport), duration: 10), 5, accuracy: 1e-6)

        // Pressing in the right gutter clamps at duration, then sweeps continuously leftward into the timeline.
        let rightPress = EditorTimelineRulerScrubMapping.documentX(
            forEdgeGutter: .right, localX: 6, gutterWidth: 14, viewportWidth: viewport, visibleMinX: 0
        )
        XCTAssertEqual(EditorTimelineMath.clampedTime(atX: Double(rightPress), width: Double(viewport), duration: 10), 10)
        let rightSweepLeft = EditorTimelineRulerScrubMapping.documentX(
            forEdgeGutter: .right, localX: -(viewport / 2), gutterWidth: 14, viewportWidth: viewport, visibleMinX: 0
        )
        XCTAssertEqual(EditorTimelineMath.clampedTime(atX: Double(rightSweepLeft), width: Double(viewport), duration: 10), 5, accuracy: 1e-6)
    }

    func testPlayheadKnobStaysVisibleAtEndOfTimelineWithSubpixelScrollBounds() {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 816, height: 100))
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 816.75, height: 100))
        scrollView.documentView = document

        let controller = EditorPlaybackController()
        let playhead = NativeTimelinePlayheadNSView(frame: NSRect(x: 0, y: 0, width: 1_000, height: 100))
        playhead.configure(
            controller,
            duration: 10,
            part: .knob,
            scrollView: scrollView,
            leadingInset: 170,
            documentWidth: 816.75
        )
        playhead.editorPlaybackTimelineDidUpdate(
            EditorPlaybackTimelineSnapshot(outputTime: 10, duration: 10, isPlaying: false)
        )

        XCTAssertFalse(playhead.isKnobHiddenForTesting, "到达时间轴最右端时准心不得因亚像素取整被隐藏")
        XCTAssertEqual(playhead.knobPositionXForTesting, 170 + 816, accuracy: 0.1)
    }

    func testEdgeScrubSessionLocksViewportOriginDuringZoomedBackwardDrag() {
        var session = EditorTimelineRulerScrubSession()
        let firstX = session.documentX(
            forEdgeGutter: .right,
            localX: 10,
            gutterWidth: 14,
            viewportWidth: 800,
            currentVisibleMinX: 400
        )
        XCTAssertEqual(firstX, 1_210)
        // 即使内部 ScrollView 在第一次拖入后向右滚动（visibleMinX 从 400 跳到 420），
        // 同一手势内向左回拖 2pt 仍应严格单调向左，不出现正反馈冲走。
        let backwardX = session.documentX(
            forEdgeGutter: .right,
            localX: 8,
            gutterWidth: 14,
            viewportWidth: 800,
            currentVisibleMinX: 420
        )
        XCTAssertEqual(backwardX, 1_208)
        XCTAssertLessThan(backwardX, firstX)

        session.reset()
        let nextX = session.documentX(
            forEdgeGutter: .right,
            localX: 8,
            gutterWidth: 14,
            viewportWidth: 800,
            currentVisibleMinX: 420
        )
        XCTAssertEqual(nextX, 1_228)
    }
}
