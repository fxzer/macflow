import AVFoundation
import CoreVideo
import XCTest
@testable import MacFlowApp
import RecorderCore

/// 色彩契约与编码参数是画质的"静默杀手"：一旦采集标签、写入器标签与导出标签
/// 分叉，录制文件会在播放器里泛灰，而单元测试之外的构建产物看不出任何异常。
final class VideoColorContractTests: XCTestCase {
    func testDesktopContractPinsRec709Output() {
        let contract = FrameColorContract.sdrDesktop
        XCTAssertEqual(contract.outputSpace, .rec709)
        XCTAssertEqual(contract.workingSpace, .linearSRGB)
        XCTAssertFalse(contract.isHDR)
    }

    func testColorProfileMapsContractToCoreMedia709() throws {
        let profile = try CoreImageFrameColorProfile(contract: .sdrDesktop)
        // 用色彩空间名字面量断言，避免依赖 macOS 15 才有的 CGColorSpace 符号。
        let outputName = profile.outputColorSpace.name as String?
        XCTAssertTrue(
            ["kCGColorSpaceCoreMedia709", "kCGColorSpaceITUR_709", "kCGColorSpaceSMPTE_C"]
                .contains(outputName ?? ""),
            "输出必须是 BT.709 传递函数，实际 \(outputName ?? "nil")"
        )
        XCTAssertEqual(profile.workingColorSpace.name as String?, "kCGColorSpaceLinearSRGB")
        XCTAssertEqual(
            profile.avVideoColorProperties[AVVideoTransferFunctionKey],
            kCVImageBufferTransferFunction_ITU_R_709_2 as String
        )
        XCTAssertEqual(
            profile.avVideoColorProperties[AVVideoColorPrimariesKey],
            AVVideoColorPrimaries_ITU_R_709_2
        )
        XCTAssertEqual(
            profile.avVideoColorProperties[AVVideoYCbCrMatrixKey],
            AVVideoYCbCrMatrix_ITU_R_709_2
        )
    }

    /// 契约只保留 709 一条通道：其它输出空间必须在构造时显式失败，
    /// 而不是悄悄走一条与采集标签不一致的路径。
    func testNonRec709ContractIsRejected() {
        XCTAssertThrowsError(
            try CoreImageFrameColorProfile(
                contract: FrameColorContract(outputSpace: .sRGB)
            )
        )
        XCTAssertThrowsError(
            try CoreImageFrameColorProfile(
                contract: FrameColorContract(outputSpace: .rec709, isHDR: true)
            )
        )
    }

    func testCaptureWriterUsesTheSameColorContractAsExport() {
        let exportProperties = SDRVideoColorContract.videoColorProperties
        for codec in CaptureCodec.allCases {
            let produced = CaptureVideoEncoderSettings.make(
                codec: codec,
                width: 1_920,
                height: 1_080,
                frameRate: .fps60
            )
            let properties = produced.settings[AVVideoColorPropertiesKey] as? [String: String]
            XCTAssertEqual(
                properties,
                exportProperties,
                "\(codec.rawValue) 录制标签必须与导出/预览一致"
            )
        }
    }

    func testVideoToolboxAttachmentMatchesDeclaration() {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, 16, 16, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
            &buffer
        )
        guard let buffer else { return XCTFail("无法创建测试缓冲") }
        SDRVideoColorContract.apply(to: buffer)
        XCTAssertEqual(
            (CVBufferCopyAttachment(buffer, kCVImageBufferTransferFunctionKey, nil) as? String),
            kCVImageBufferTransferFunction_ITU_R_709_2 as String
        )
        XCTAssertEqual(
            (CVBufferCopyAttachment(buffer, kCVImageBufferColorPrimariesKey, nil) as? String),
            kCVImageBufferColorPrimaries_ITU_R_709_2 as String
        )
        XCTAssertEqual(
            (CVBufferCopyAttachment(buffer, kCVImageBufferYCbCrMatrixKey, nil) as? String),
            kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String
        )
    }

    /// 幂等性：重复应用附件不应改变结果（每帧都会调用）。
    func testAttachmentApplicationIsIdempotent() {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, 16, 16, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
            &buffer
        )
        guard let buffer else { return XCTFail("无法创建测试缓冲") }
        SDRVideoColorContract.apply(to: buffer)
        let first = CVBufferCopyAttachment(buffer, kCVImageBufferTransferFunctionKey, nil) as? String
        SDRVideoColorContract.apply(to: buffer)
        let second = CVBufferCopyAttachment(buffer, kCVImageBufferTransferFunctionKey, nil) as? String
        XCTAssertEqual(first, second)
    }
}
