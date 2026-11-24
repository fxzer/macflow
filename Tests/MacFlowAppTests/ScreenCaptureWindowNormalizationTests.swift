import CoreGraphics
import CoreMedia
import CoreVideo
import XCTest
@testable import MacFlowApp

final class ScreenCaptureWindowNormalizationTests: XCTestCase {
    func testCropRectIfNeededSkipsFullFrameAndAspectMismatches() {
        XCTAssertNil(
            ScreenCaptureWindowFrameNormalizer.cropRectIfNeeded(
                pixelContentRect: CGRect(x: 0, y: 0, width: 3840, height: 2084),
                bufferWidth: 3840,
                bufferHeight: 2084
            )
        )
        // 2 px 舍入误差不触发重采样
        XCTAssertNil(
            ScreenCaptureWindowFrameNormalizer.cropRectIfNeeded(
                pixelContentRect: CGRect(x: 0, y: 0, width: 3838, height: 2083),
                bufferWidth: 3840,
                bufferHeight: 2084
            )
        )
        // 宽高比差异超过 10%（用户主动改成竖窗）不拉伸变形
        XCTAssertNil(
            ScreenCaptureWindowFrameNormalizer.cropRectIfNeeded(
                pixelContentRect: CGRect(x: 0, y: 0, width: 2000, height: 2000),
                bufferWidth: 3840,
                bufferHeight: 2084
            )
        )
        // 实测单窗口阴影缩框（3759x2040 in 3840x2084）命中偶数对齐裁切
        let rect = ScreenCaptureWindowFrameNormalizer.cropRectIfNeeded(
            pixelContentRect: CGRect(x: 0, y: 0, width: 3759, height: 2040),
            bufferWidth: 3840,
            bufferHeight: 2084
        )
        XCTAssertEqual(rect, CGRect(x: 0, y: 0, width: 3758, height: 2040))
    }

    func testCroppedPixelBufferRemovesRightAndBottomBlackMarginsInNV12() throws {
        let width = 640
        let height = 360
        let contentWidth = 620
        let contentHeight = 348
        let source = try makeNV12Buffer(
            width: width,
            height: height,
            fillRect: CGRect(x: 0, y: 0, width: contentWidth, height: contentHeight),
            insideLuma: 210,
            outsideLuma: 16
        )
        let normalizer = ScreenCaptureWindowFrameNormalizer()
        let cropRect = try XCTUnwrap(
            ScreenCaptureWindowFrameNormalizer.cropRectIfNeeded(
                pixelContentRect: CGRect(x: 0, y: 0, width: contentWidth, height: contentHeight),
                bufferWidth: width,
                bufferHeight: height
            )
        )
        let destination = try XCTUnwrap(
            normalizer.croppedPixelBuffer(from: source, cropRect: cropRect)
        )
        XCTAssertEqual(CVPixelBufferGetWidth(destination), width)
        XCTAssertEqual(CVPixelBufferGetHeight(destination), height)

        // 裁切铺满后，四个角及最右/最底边缘都不再是黑边（16），而是有效内容亮度（~210）
        XCTAssertGreaterThan(luma(of: destination, x: 4, y: 4), 180)
        XCTAssertGreaterThan(luma(of: destination, x: width - 4, y: 4), 180)
        XCTAssertGreaterThan(luma(of: destination, x: 4, y: height - 4), 180)
        XCTAssertGreaterThan(luma(of: destination, x: width - 4, y: height - 4), 180)
    }

    func testCroppedPixelBufferRespectsTopAndLeftOffsetsInNV12() throws {
        let width = 640
        let height = 360
        let source = try makeNV12Buffer(
            width: width,
            height: height,
            fillRect: CGRect(x: 20, y: 12, width: 620, height: 348),
            insideLuma: 210,
            outsideLuma: 16
        )
        let normalizer = ScreenCaptureWindowFrameNormalizer()
        let cropRect = try XCTUnwrap(
            ScreenCaptureWindowFrameNormalizer.cropRectIfNeeded(
                pixelContentRect: CGRect(x: 20, y: 12, width: 620, height: 348),
                bufferWidth: width,
                bufferHeight: height
            )
        )
        let destination = try XCTUnwrap(
            normalizer.croppedPixelBuffer(from: source, cropRect: cropRect)
        )
        // 验证 CleanAperture 水平与垂直偏移符号方向正确：左上角也完全去掉黑边
        XCTAssertGreaterThan(luma(of: destination, x: 4, y: 4), 180)
        XCTAssertGreaterThan(luma(of: destination, x: width - 4, y: height - 4), 180)
    }

    private func makeNV12Buffer(
        width: Int,
        height: Int,
        fillRect: CGRect,
        insideLuma: UInt8,
        outsideLuma: UInt8
    ) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            attrs as CFDictionary,
            &pixelBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        let yBase = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 0))
            .assumingMemoryBound(to: UInt8.self)
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        for y in 0..<height {
            for x in 0..<width {
                let inside = fillRect.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5))
                yBase[y * yStride + x] = inside ? insideLuma : outsideLuma
            }
        }
        let uvBase = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 1))
            .assumingMemoryBound(to: UInt8.self)
        let uvStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        let uvHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
        memset(uvBase, 128, uvStride * uvHeight)
        return buffer
    }

    private func luma(of buffer: CVPixelBuffer, x: Int, y: Int) -> UInt8 {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)?
            .assumingMemoryBound(to: UInt8.self) else { return 0 }
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        return base[y * stride + x]
    }
}
