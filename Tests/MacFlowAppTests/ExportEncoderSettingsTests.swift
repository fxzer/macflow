import AVFoundation
import CoreVideo
import XCTest
@testable import MacFlowApp
import RecorderCore

/// 导出编码器此前只有 `AVVideoAverageBitRateKey`（软目标）。硬件编码器在屏幕
/// 内容上会大幅下冲，滚动/运镜段的小字随即出现块效应。这些测试固定"质量下限"
/// 与离线编码模式的存在，并做一次真实编码闭环，避免参数只写进字典却没生效。
final class ExportEncoderSettingsTests: XCTestCase {
    func testCompressionDeclaresQualityFloorAndOfflineMode() throws {
        let settings = ExportVideoEncoderSettings.compression(
            frameRate: .fps60,
            bitrate: 80_000_000
        )
        XCTAssertEqual(settings[AVVideoAverageBitRateKey] as? Int, 80_000_000)
        XCTAssertEqual(settings[AVVideoExpectedSourceFrameRateKey] as? Int, 60)
        XCTAssertEqual(settings[AVVideoMaxKeyFrameIntervalKey] as? Int, 60)
        XCTAssertEqual(settings[kVTCompressionPropertyKey_RealTime as String] as? Bool, false)
        XCTAssertEqual(
            settings[kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String] as? Bool,
            false
        )
        XCTAssertEqual(settings[AVVideoAllowFrameReorderingKey] as? Bool, true)
        let limits = try XCTUnwrap(settings[kVTCompressionPropertyKey_DataRateLimits as String] as? [Any])
        XCTAssertEqual(limits.count, 2)
        XCTAssertEqual(limits[0] as? Int, 15_000_000)
        XCTAssertEqual(limits[1] as? Double, 1.0)
        // 质量因子：新系统用 CQF，旧系统回落到 Quality，两者必有其一。
        let cqf = settings["ConstantQualityFactor"] as? Float
        let quality = settings[kVTCompressionPropertyKey_Quality as String] as? Float
        XCTAssertNotNil(cqf ?? quality)
    }

    func testOutputSettingsCarryProfileColorTags() {
        let tags = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2 as String,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
        ]
        let settings = ExportVideoEncoderSettings.outputSettings(
            codec: .h264,
            width: 1_920,
            height: 1_080,
            frameRate: .fps30,
            bitrate: 20_000_000,
            colorProperties: tags
        )
        XCTAssertEqual(settings[AVVideoColorPropertiesKey] as? [String: String], tags)
        XCTAssertEqual(settings[AVVideoCodecKey] as? AVVideoCodecType, .h264)
        XCTAssertEqual(settings[AVVideoWidthKey] as? Int, 1_920)
        XCTAssertEqual(settings[AVVideoHeightKey] as? Int, 1_080)
        let compression = settings[AVVideoCompressionPropertiesKey] as? [String: Any]
        XCTAssertEqual(compression?[AVVideoExpectedSourceFrameRateKey] as? Int, 30)
    }

    /// 真实编码闭环：B 帧 + DataRateLimits + 质量因子必须能被硬件编码器接受，
    /// 且写出的文件可解码。参数不被接受时 AVAssetWriter 会直接失败。
    func testOfflineSettingsEncodeAndDecode() throws {
        let width = 320, height = 180
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("export-encoder-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: ExportVideoEncoderSettings.outputSettings(
                codec: .h264,
                width: width,
                height: height,
                frameRate: .fps30,
                bitrate: 4_000_000
            )
        )
        input.expectsMediaDataInRealTime = false
        input.mediaTimeScale = 90_000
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

        let ready = expectation(description: "encoder consumed frames")
        var frame = 0
        let totalFrames = 24
        input.requestMediaDataWhenReady(on: DispatchQueue(label: "test.encoder")) {
            while input.isReadyForMoreMediaData {
                if frame >= totalFrames {
                    input.markAsFinished()
                    ready.fulfill()
                    return
                }
                guard let buffer = Self.makePixelBuffer(width: width, height: height, seed: frame) else {
                    input.markAsFinished()
                    ready.fulfill()
                    return
                }
                adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame) * 3_000, timescale: 90_000))
                frame += 1
            }
        }
        wait(for: [ready], timeout: 30)

        let finished = expectation(description: "writer finished")
        writer.finishWriting { finished.fulfill() }
        wait(for: [finished], timeout: 30)
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")

        let asset = AVURLAsset(url: url)
        let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
        XCTAssertEqual(Int(track.naturalSize.width), width)
        XCTAssertEqual(Int(track.naturalSize.height), height)
        // AVFoundation 把格式描述以 `Any` 暴露；这里是唯一能读到文件真实色彩标签的位置。
        let rawDescription = try XCTUnwrap(track.formatDescriptions.first)
        let description = unsafeBitCast(rawDescription as AnyObject, to: CMFormatDescription.self)
        let extensions = CMFormatDescriptionGetExtensions(description) as? [String: Any]
        XCTAssertEqual(
            extensions?[kCMFormatDescriptionExtension_TransferFunction as String] as? String,
            "ITU_R_709_2"
        )
        XCTAssertGreaterThan(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0, 0)
    }

    private static func makePixelBuffer(width: Int, height: Int, seed: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, width, height, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
            &buffer
        )
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                let offset = y * row + x * 4
                // 移动的棋盘格：给编码器真实的帧间差异，而不是全静止画面。
                let checker = ((x + seed * 4) / 16 + y / 16) % 2 == 0
                bytes[offset] = checker ? 235 : 16
                bytes[offset + 1] = checker ? 120 : 128
                bytes[offset + 2] = checker ? 30 : 200
                bytes[offset + 3] = 255
            }
        }
        return buffer
    }
}
