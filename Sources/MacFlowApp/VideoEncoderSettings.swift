import AVFoundation
import Foundation
import RecorderCore
import VideoToolbox

/// 录制侧视频编码参数。
///
/// 独立于 `CaptureOutput` 的生命周期，便于断言"录制文件与导出成片使用同一套
/// 色彩标签与质量下限"，也避免色度、码率参数继续散落在 writer 初始化里。
struct CaptureVideoSettings {
    let settings: [String: Any]
    let bitrate: Int
}

enum CaptureVideoEncoderSettings {
    static func make(
        codec: CaptureCodec,
        width: Int,
        height: Int,
        frameRate: OutputFrameRate,
        // 保留与 CIContext 无关的质量下限：屏幕内容帧间差异小，硬件编码器
        // 在只有 AverageBitRate 时会大幅下冲（实测 5K 请求 130 Mbps 只分配
        // 9.45 Mbps），小字号文字随之软化。
        qualityFactor: Float = 0.90
    ) -> CaptureVideoSettings {
        switch codec {
        case .proRes422:
            return CaptureVideoSettings(
                settings: [
                    AVVideoCodecKey: AVVideoCodecType.proRes422,
                    AVVideoWidthKey: width,
                    AVVideoHeightKey: height,
                    AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
                    AVVideoColorPropertiesKey: SDRVideoColorContract.videoColorProperties,
                ],
                bitrate: 0
            )
        case .hevc, .h264:
            let bitrate = ExportEncodingPolicy.videoBitrate(
                width: width,
                height: height,
                frameRate: frameRate.rawValue
            )
            let avCodec: AVVideoCodecType = codec == .hevc ? .hevc : .h264
            let profileLevel: String = codec == .hevc
                ? kVTProfileLevel_HEVC_Main_AutoLevel as String
                : AVVideoProfileLevelH264HighAutoLevel
            var compression: [String: Any] = [
                AVVideoAverageBitRateKey: bitrate,
                // 只描述编码器容量，采集仍是 VFR：每个完整 SCK 样本保留真实 PTS。
                AVVideoExpectedSourceFrameRateKey: frameRate.rawValue,
                // 关键帧间隔 1 秒：关键帧密集便于编辑器任意位置精确寻帧。
                AVVideoMaxKeyFrameIntervalKey: frameRate.rawValue,
                AVVideoProfileLevelKey: profileLevel,
                kVTCompressionPropertyKey_RealTime as String: true,
                // 禁 B 帧：实测音视频双轨 + fragmented 分片下 B 帧重排会触发
                // MovieHeaderMaker composition-offset 错误（-16341）。
                AVVideoAllowFrameReorderingKey: false,
            ]
            if codec == .hevc {
                compression[
                    kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality
                        as String
                ] = false
                if #available(macOS 27.0, *) {
                    // CQF 在简单/复杂帧之间维持一致视觉质量，是码率软目标之外的
                    // 第二重约束。项目按 macOS 26 SDK 构建，因此使用公开的键名。
                    compression["ConstantQualityFactor"] = qualityFactor
                } else {
                    compression[kVTCompressionPropertyKey_Quality as String] = qualityFactor
                }
            }
            let encoderSpecification: [String: Any]
            if codec == .hevc {
                // 绝不静默回落到 5K 软件编码器；缺硬件路径要显式失败。
                encoderSpecification = [
                    kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder
                        as String: true,
                ]
            } else {
                encoderSpecification = [
                    kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder
                        as String: true,
                ]
            }
            return CaptureVideoSettings(
                settings: [
                    AVVideoCodecKey: avCodec,
                    AVVideoWidthKey: width,
                    AVVideoHeightKey: height,
                    // SCK 交付原生 Retina 表面，唯一的分辨率变化发生在这里，
                    // 避免 5K 桌面先被 SCK 软化再压缩。
                    AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
                    AVVideoColorPropertiesKey: SDRVideoColorContract.videoColorProperties,
                    AVVideoCompressionPropertiesKey: compression,
                    AVVideoEncoderSpecificationKey: encoderSpecification,
                ],
                bitrate: bitrate
            )
        }
    }
}

enum ExportVideoEncoderSettings {
    /// 导出是离线编码：可以关闭 realtime 提示、开启 B 帧，并用质量因子与
    /// 硬码率窗口把"平均码率软目标"变成有上限也有下限的约束。
    static func compression(
        frameRate: OutputFrameRate,
        bitrate: Int,
        qualityFactor: Float = 0.92
    ) -> [String: Any] {
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: bitrate,
            AVVideoExpectedSourceFrameRateKey: frameRate.rawValue,
            // 与录制一致的关键帧间隔，成片 seek 与缩略图解码都受益。
            AVVideoMaxKeyFrameIntervalKey: frameRate.rawValue,
            // 离线场景下编码器可以用更多时间换质量。
            kVTCompressionPropertyKey_RealTime as String: false,
            kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String: false,
            // 质量目标之上再给一个 1.5 倍的硬窗口，防止复杂片段把码率推爆。
            kVTCompressionPropertyKey_DataRateLimits as String: [
                max(bitrate / 8 * 3 / 2, 1), 1.0,
            ],
            // 导出走非分片写入，B 帧重排不会触发录制侧的 -16341；
            // 同画质可省约 10–15% 码率。
            AVVideoAllowFrameReorderingKey: true,
        ]
        if #available(macOS 27.0, *) {
            compression["ConstantQualityFactor"] = qualityFactor
        } else {
            compression[kVTCompressionPropertyKey_Quality as String] = qualityFactor
        }
        return compression
    }

    static func outputSettings(
        codec: AVVideoCodecType,
        width: Int,
        height: Int,
        frameRate: OutputFrameRate,
        bitrate: Int,
        colorProperties: [String: String] = SDRVideoColorContract.videoColorProperties
    ) -> [String: Any] {
        let profileLevel: String = codec == .hevc
            ? kVTProfileLevel_HEVC_Main_AutoLevel as String
            : AVVideoProfileLevelH264HighAutoLevel
        var compression = compression(
            frameRate: frameRate,
            bitrate: bitrate
        )
        compression[AVVideoProfileLevelKey] = profileLevel
        return [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: colorProperties,
            AVVideoEncoderSpecificationKey: [
                kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder
                    as String: true,
            ],
        ]
    }
}
