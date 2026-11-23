import Foundation
import XCTest
@testable import MacFlowApp

final class CaptureAreaHitRegionTests: XCTestCase {
    private let selection = CGRect(x: 100, y: 100, width: 300, height: 200)

    func testInteriorMovesAndOutsideCreatesNewSelection() {
        XCTAssertEqual(region(CGPoint(x: 250, y: 200)), .move)
        XCTAssertEqual(region(CGPoint(x: 100, y: 150)), .move)
        XCTAssertEqual(region(CGPoint(x: 50, y: 50)), .create)
        XCTAssertEqual(CaptureAreaHitRegion.resolve(point: .zero,
            selection: nil, controls: nil, radius: 16), .create)
    }

    func testEightHandlesTakePriorityOverMoving() {
        let handles: [(CaptureAreaResizeHandle, CGPoint)] = [
            (.bottomLeft, CGPoint(x: 100, y: 100)), (.bottom, CGPoint(x: 250, y: 100)),
            (.bottomRight, CGPoint(x: 400, y: 100)), (.left, CGPoint(x: 100, y: 200)),
            (.right, CGPoint(x: 400, y: 200)), (.topLeft, CGPoint(x: 100, y: 300)),
            (.top, CGPoint(x: 250, y: 300)), (.topRight, CGPoint(x: 400, y: 300))
        ]
        for (handle, point) in handles { XCTAssertEqual(region(point), .resize(handle)) }
    }

    func testHoverUsesSameCircularHandleBoundaryAsMouseDown() {
        XCTAssertEqual(region(CGPoint(x: 415, y: 300)), .resize(.topRight))
        XCTAssertEqual(region(CGPoint(x: 417, y: 300)), .create)
        XCTAssertEqual(region(CGPoint(x: 412, y: 312)), .create)
        XCTAssertEqual(CaptureAreaHitRegion.resolve(point: CGPoint(x: 409, y: 300),
            selection: selection, controls: nil, radius: 8), .create)
    }

    func testToolbarDoesNotBecomeMoveOrResizeTargetWhenOverlappingSelection() {
        let controls = CGRect(x: 240, y: 90, width: 200, height: 50)
        XCTAssertEqual(CaptureAreaHitRegion.resolve(point: CGPoint(x: 250, y: 100),
            selection: selection, controls: controls, radius: 16), .controls)
    }

    private func region(_ point: CGPoint) -> CaptureAreaHitRegion {
        CaptureAreaHitRegion.resolve(point: point, selection: selection, controls: nil, radius: 16)
    }
}
