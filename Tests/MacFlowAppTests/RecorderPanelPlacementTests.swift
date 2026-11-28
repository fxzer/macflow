import XCTest
@testable import MacFlowApp

final class RecorderPanelPlacementTests: XCTestCase {
    private let layout = RecorderIslandLayout.compact(CGSize(width: 565, height: 56))

    func testSavedBuiltInDisplayCannotOverrideRequestedExternalDisplay() {
        let external = CGRect(x: 0, y: 0, width: 1920, height: 1050)
        let savedOnBrokenDisplay = CGRect(x: 2810, y: 64, width: 565, height: 56)
        let frame = RecorderPanelPolicy.frameForRequestedScreen(
            savedFrame: savedOnBrokenDisplay, layout: layout, visibleFrame: external)
        XCTAssertEqual(frame.midX, external.midX, accuracy: 1)
        XCTAssertEqual(frame.midY, external.midY, accuracy: 1)
        XCTAssertTrue(external.contains(frame))
    }

    func testRecallFollowsRequestedDisplayWithNegativeOrigin() {
        let external = CGRect(x: -1920, y: -300, width: 1920, height: 1050)
        let frame = RecorderPanelPolicy.frameForRequestedScreen(
            savedFrame: nil, layout: layout, visibleFrame: external)
        XCTAssertEqual(frame.midX, external.midX, accuracy: 1)
        XCTAssertEqual(frame.midY, external.midY, accuracy: 1)
        XCTAssertTrue(external.contains(frame))
    }

    func testStartupPreservesSavedPositionOnRequestedDisplay() {
        let external = CGRect(x: 0, y: 0, width: 1920, height: 1050)
        let saved = CGRect(x: 200, y: 300, width: 565, height: 56)
        let frame = RecorderPanelPolicy.frameForRequestedScreen(
            savedFrame: saved, layout: layout, visibleFrame: external)
        XCTAssertEqual(frame.midX, saved.midX, accuracy: 1)
        XCTAssertEqual(frame.midY, saved.midY, accuracy: 1)
    }

    func testVisibleCapsuleIsClampedInsideRequestedDisplay() {
        let external = CGRect(x: 0, y: 0, width: 1920, height: 1050)
        let partlyOffscreen = CGRect(x: 1850, y: 1000, width: 565, height: 56)
        let frame = RecorderPanelPolicy.frameForRequestedScreen(
            savedFrame: partlyOffscreen, layout: layout, visibleFrame: external)
        let capsule = CGRect(x: frame.midX - layout.placementSize.width / 2,
            y: frame.midY - layout.placementSize.height / 2,
            width: layout.placementSize.width, height: layout.placementSize.height)
        XCTAssertTrue(external.contains(capsule))
    }

    func testAreaRecordingFollowsAreaBottomAndFallsBackToTopOrClampedEdge() {
        let recordingLayout = RecorderIslandLayout(
            canvasSize: CGSize(width: 284, height: 92),
            placementSize: CGSize(width: 240, height: 48)
        )
        // 显示器 1 位于副屏负坐标区，验证不会跳回主屏。
        let display1Visible = CGRect(x: -1920, y: 70, width: 1920, height: 985)

        // 1) 底部空间充足 -> 贴区域底部居中
        let middleArea = CGRect(x: -1400, y: 320, width: 800, height: 460)
        let bottomFrame = RecorderPanelPolicy.frame(
            aroundArea: middleArea,
            layout: recordingLayout,
            visibleFrame: display1Visible
        )
        let bottomCapsule = visibleCapsule(for: bottomFrame, layout: recordingLayout)
        XCTAssertEqual(bottomCapsule.midX, middleArea.midX, accuracy: 1)
        XCTAssertEqual(bottomCapsule.maxY, middleArea.minY - 14, accuracy: 1)
        XCTAssertTrue(display1Visible.contains(bottomCapsule))

        // 2) 底部靠近 Dock 放不下 -> 自动翻到区域顶部
        let lowArea = CGRect(x: -1400, y: 90, width: 800, height: 400)
        let topFrame = RecorderPanelPolicy.frame(
            aroundArea: lowArea,
            layout: recordingLayout,
            visibleFrame: display1Visible
        )
        let topCapsule = visibleCapsule(for: topFrame, layout: recordingLayout)
        XCTAssertEqual(topCapsule.midX, lowArea.midX, accuracy: 1)
        XCTAssertEqual(topCapsule.minY, lowArea.maxY + 14, accuracy: 1)
        XCTAssertTrue(display1Visible.contains(topCapsule))

        // 3) 选区几乎占满高度（底顶都放不下）-> 夹在可视屏边缘内且不裁切
        let fullHeightArea = CGRect(x: -1910, y: 74, width: 140, height: 975)
        let clampedFrame = RecorderPanelPolicy.frame(
            aroundArea: fullHeightArea,
            layout: recordingLayout,
            visibleFrame: display1Visible
        )
        let clampedCapsule = visibleCapsule(for: clampedFrame, layout: recordingLayout)
        XCTAssertTrue(display1Visible.insetBy(dx: 12, dy: 12).contains(clampedCapsule))
    }

    private func visibleCapsule(for frame: CGRect, layout: RecorderIslandLayout) -> CGRect {
        CGRect(
            x: frame.midX - layout.placementSize.width / 2,
            y: frame.midY - layout.placementSize.height / 2,
            width: layout.placementSize.width,
            height: layout.placementSize.height
        )
    }

    func testPreparingAndRecordingShareIdenticalIslandDimensions() {
        for recordsMic in [false, true] {
            XCTAssertEqual(
                RecorderPanelPolicy.contentSize(for: .preparing, recordsMicrophone: recordsMic),
                RecorderPanelPolicy.contentSize(for: .recording, recordsMicrophone: recordsMic)
            )
        }
    }

    func testDiscardingTransitionPreservesRecordingBarDuringCaptureAndHidesEditorPanel() {
        for recordsMic in [false, true] {
            XCTAssertEqual(
                RecorderPanelPolicy.contentSize(
                    for: .finishing,
                    recordsMicrophone: recordsMic,
                    transitionStage: .discardingRecording,
                    hasActiveRecordingRun: true
                ),
                RecorderPanelPolicy.contentSize(for: .recording, recordsMicrophone: recordsMic)
            )
            XCTAssertNil(
                RecorderPanelPolicy.contentSize(
                    for: .finishing,
                    recordsMicrophone: recordsMic,
                    transitionStage: .discardingRecording,
                    hasActiveRecordingRun: false
                )
            )
            XCTAssertEqual(
                RecorderPanelPolicy.contentSize(
                    for: .finishing,
                    recordsMicrophone: recordsMic,
                    transitionStage: .finalizingTracks,
                    hasActiveRecordingRun: true,
                    showsFinishingProgressCapsule: true
                ),
                RecorderPanelPolicy.progressSize
            )
        }
    }

    func testStopSavingTransitionKeepsRecordingBarBeforeThresholdThenRevealsProgressCapsule() {
        for recordsMic in [false, true] {
            XCTAssertEqual(
                RecorderPanelPolicy.contentSize(
                    for: .finishing,
                    recordsMicrophone: recordsMic,
                    transitionStage: .finalizingTracks,
                    hasActiveRecordingRun: true,
                    showsFinishingProgressCapsule: false
                ),
                RecorderPanelPolicy.contentSize(for: .recording, recordsMicrophone: recordsMic)
            )
            XCTAssertEqual(
                RecorderPanelPolicy.contentSize(
                    for: .finishing,
                    recordsMicrophone: recordsMic,
                    transitionStage: .savingProject,
                    hasActiveRecordingRun: true,
                    showsFinishingProgressCapsule: true
                ),
                RecorderPanelPolicy.progressSize
            )
        }
    }

    func testTransientNoticeAnchorsAboveSetupCapsuleAndFlipsBelowWhenTopClipped() {
        let screenVisible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let noticeSize = CGSize(width: 210, height: 34)
        let normalSetup = CGRect(x: 439, y: 400, width: 561, height: 62)
        let aboveFrame = RecorderTransientNoticePlacement.frame(
            noticeSize: noticeSize,
            anchorCapsuleRect: normalSetup,
            visibleFrame: screenVisible
        )
        let aboveCapsule = aboveFrame.insetBy(
            dx: RecorderTransientNoticePlacement.shadowInset,
            dy: RecorderTransientNoticePlacement.shadowInset
        )
        XCTAssertEqual(aboveCapsule.midX, normalSetup.midX, accuracy: 1)
        XCTAssertEqual(aboveCapsule.minY, normalSetup.maxY + RecorderTransientNoticePlacement.gap, accuracy: 1)

        let topEdgeSetup = CGRect(x: 439, y: 826, width: 561, height: 62)
        let flippedFrame = RecorderTransientNoticePlacement.frame(
            noticeSize: noticeSize,
            anchorCapsuleRect: topEdgeSetup,
            visibleFrame: screenVisible
        )
        let flippedCapsule = flippedFrame.insetBy(
            dx: RecorderTransientNoticePlacement.shadowInset,
            dy: RecorderTransientNoticePlacement.shadowInset
        )
        XCTAssertEqual(flippedCapsule.maxY, topEdgeSetup.minY - RecorderTransientNoticePlacement.gap, accuracy: 1)
        XCTAssertTrue(screenVisible.contains(flippedCapsule))
        XCTAssertEqual(RecorderTransientNoticePlacement.defaultDisplayDuration, 1.5, accuracy: 0.001)
    }
}
