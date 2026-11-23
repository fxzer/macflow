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
}
