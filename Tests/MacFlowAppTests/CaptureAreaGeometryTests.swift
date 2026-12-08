import CoreGraphics
import RecorderCore
import XCTest
@testable import MacFlowApp

final class CaptureAreaGeometryTests: XCTestCase {
    func testReportedOneXRecordingUsesMatchingSourceAndStreamPixels() throws {
        let geometry = try XCTUnwrap(CaptureAreaGeometry(
            area: NormalizedRect(
                x: 0.2755208333333333, y: 0.19166666666666665,
                width: 0.7109375, height: 0.8083333333333333
            ),
            displaySize: CGSize(width: 1_920, height: 1_080),
            pointPixelScale: 1
        ))

        XCTAssertEqual(geometry.sourceRect, CGRect(x: 529, y: 207, width: 1_364, height: 872))
        let streamSize = NativeScreenRecordingBackendPolicy.streamSurfaceDimensions(
            sourceWidth: geometry.pixelDimensions.width,
            sourceHeight: geometry.pixelDimensions.height
        )
        XCTAssertEqual(streamSize, geometry.pixelDimensions)
        XCTAssertEqual(CGFloat(streamSize.width), geometry.sourceRect.width)
        XCTAssertEqual(CGFloat(streamSize.height), geometry.sourceRect.height)
    }

    func testRetinaSelectionPreservesHalfPointOriginAndAlignsPointerFrame() throws {
        let displayFrame = CGRect(x: -1_920, y: 125, width: 1_920, height: 1_080)
        let geometry = try XCTUnwrap(CaptureAreaGeometry(
            area: NormalizedRect(x: 321 / 3_840, y: 111 / 2_160, width: 1_001 / 3_840, height: 601 / 2_160),
            displaySize: displayFrame.size,
            pointPixelScale: 2
        ))

        XCTAssertEqual(geometry.sourceRect, CGRect(x: 160.5, y: 55.5, width: 500, height: 300))
        XCTAssertEqual(geometry.pixelDimensions, CaptureDimensions(width: 1_000, height: 600))
        XCTAssertEqual(geometry.pointerFrame(in: displayFrame),
                       CGRect(x: -1_759.5, y: 849.5, width: 500, height: 300))
    }

    func testEvenSelectionAtDisplayEdgeKeepsAllSelectedPixels() throws {
        let geometry = try XCTUnwrap(CaptureAreaGeometry(
            area: NormalizedRect(x: 0.75, y: 0.75, width: 0.25, height: 0.25),
            displaySize: CGSize(width: 1_920, height: 1_080),
            pointPixelScale: 1
        ))

        XCTAssertEqual(geometry.sourceRect, CGRect(x: 1_440, y: 810, width: 480, height: 270))
        XCTAssertEqual(geometry.pixelDimensions, CaptureDimensions(width: 480, height: 270))
    }

    func testInvalidSelectionDoesNotProduceACaptureRect() {
        for area in [
            NormalizedRect(x: 1, y: 0, width: 0.5, height: 0.5),
            NormalizedRect(x: 0, y: 0, width: .nan, height: 0.5),
        ] {
            XCTAssertNil(CaptureAreaGeometry(
                area: area, displaySize: CGSize(width: 1_920, height: 1_080), pointPixelScale: 1
            ))
        }
    }
}
