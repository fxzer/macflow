import AVFoundation
import CoreVideo
import XCTest
@testable import MacFlowApp
import RecorderCore

/// 录制侧参数字典必须被硬件编码器接受，且写出的文件标签与采集、导出一致。
///
/// 这条测试会真的启动一次 HEVC 硬件编码；项目本身以
/// `RequireHardwareAcceleratedVideoEncoder` 为前提，缺硬件路径时应用也无法录制，
/// 因此这里的失败是有效信号而不是环境噪音。
final class CaptureEncoderSettingsTests: XCTestCase {
    func testCaptureSettingsEncodeHEVCWithRec709Tags() throws {
        let width = 640, height = 360
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("capture-settings-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }

        let produced = CaptureVideoEncoderSettings.make(
            codec: .hevc, width: width, height: height, frameRate: .fps60
        )
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: produced.settings)
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            ]
        )
        XCTAssertTrue(writer.canAdd(input))
        writer.add(input)
        XCTAssertTrue(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)

        let done = expectation(description: "frames")
        var index = 0
        input.requestMediaDataWhenReady(on: DispatchQueue(label: "tmp.enc")) {
            while input.isReadyForMoreMediaData {
                if index >= 20 {
                    input.markAsFinished(); done.fulfill(); return
                }
                var buffer: CVPixelBuffer?
                CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                                    [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &buffer)
                if let buffer { adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index) * 1500, timescale: 90_000)) }
                index += 1
            }
        }
        wait(for: [done], timeout: 30)
        let finished = expectation(description: "finish")
        writer.finishWriting { finished.fulfill() }
        wait(for: [finished], timeout: 30)
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")

        let track = try XCTUnwrap(AVURLAsset(url: url).tracks(withMediaType: .video).first)
        let raw = try XCTUnwrap(track.formatDescriptions.first)
        let description = unsafeBitCast(raw as AnyObject, to: CMFormatDescription.self)
        let extensions = CMFormatDescriptionGetExtensions(description) as? [String: Any]
        print("HEVC 录制文件标签: transfer=\(extensions?[kCMFormatDescriptionExtension_TransferFunction as String] ?? "nil") primaries=\(extensions?[kCMFormatDescriptionExtension_ColorPrimaries as String] ?? "nil")")
        XCTAssertEqual(
            extensions?[kCMFormatDescriptionExtension_TransferFunction as String] as? String,
            "ITU_R_709_2"
        )
        XCTAssertEqual(
            extensions?[kCMFormatDescriptionExtension_ColorPrimaries as String] as? String,
            "ITU_R_709_2"
        )
    }
}
