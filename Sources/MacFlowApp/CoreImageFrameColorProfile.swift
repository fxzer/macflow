import AVFoundation
import CoreImage
import CoreVideo
import Metal
import RecorderCore

enum FrameColorProfileError: LocalizedError {
    case unsupported(FrameColorContract)
    case unavailableColorSpace

    var errorDescription: String? {
        switch self {
        case .unsupported:
            "当前版本只支持桌面 SDR 成片。"
        case .unavailableColorSpace:
            "系统无法建立所需色彩空间。"
        }
    }
}

/// 采集、自研写入器、导出与预览共用的 SDR 色彩标签。
///
/// 必须使用 BT.709 传递函数的原因：`SCRecordingOutput` 不接受任何色彩配置，
/// 只会把缓冲区写成 BT.709。若采集像素仍是 sRGB 编码而文件标签是 709，
/// 播放器会按 709 EOTF 解码 sRGB 码值，暗部亮度翻倍（实测码值 32 偏高 103%、
/// 64 偏高 53%），原始录制文件在系统播放器里整体泛灰。
enum SDRVideoColorContract {
    static let primaries: String = kCVImageBufferColorPrimaries_ITU_R_709_2 as String
    static let transferFunction: String = kCVImageBufferTransferFunction_ITU_R_709_2 as String
    static let yCbCrMatrix: String = kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String

    static let videoColorProperties: [String: String] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2 as String,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ]

    /// 部署目标仍是 macOS 14，`CGColorSpace.coreMedia709` 从 15 才有；
    /// 两者是同一套 709 原色 + 传递曲线，回退到 `itur_709` 不改变像素语义。
    static var rec709ColorSpace: CGColorSpace? {
        if #available(macOS 15.0, *) {
            return CGColorSpace(name: CGColorSpace.coreMedia709)
        }
        return CGColorSpace(name: CGColorSpace.itur_709)
    }

    static func apply(to pixelBuffer: CVPixelBuffer) {
        CVBufferSetAttachment(
            pixelBuffer,
            kCVImageBufferColorPrimariesKey,
            primaries as CFString,
            .shouldPropagate
        )
        CVBufferSetAttachment(
            pixelBuffer,
            kCVImageBufferTransferFunctionKey,
            transferFunction as CFString,
            .shouldPropagate
        )
        CVBufferSetAttachment(
            pixelBuffer,
            kCVImageBufferYCbCrMatrixKey,
            yCbCrMatrix as CFString,
            .shouldPropagate
        )
        if let colorSpace = SDRVideoColorContract.rec709ColorSpace {
            CVBufferSetAttachment(
                pixelBuffer,
                kCVImageBufferCGColorSpaceKey,
                colorSpace,
                .shouldPropagate
            )
        }
    }
}

/// One executable lowering of RecorderCore's color contract. Preview and
/// export must construct their Core Image contexts through this value instead
/// of falling back to a display-dependent RGB space.
struct CoreImageFrameColorProfile: @unchecked Sendable {
    static let sharedUtilityContext = CIContext(options: [.cacheIntermediates: false])

    let contract: FrameColorContract
    let workingColorSpace: CGColorSpace
    let outputColorSpace: CGColorSpace

    init(contract: FrameColorContract) throws {
        // 输出空间必须与写文件/缓冲区标签同源：avVideoColorProperties 与
        // applyAttachments 固定发送 BT.709，因此这里只接受 709 输出，
        // 否则渲染出的像素会与标签不一致（即本次修复前的缺陷形态）。
        guard !contract.isHDR,
              contract.workingSpace == .linearSRGB,
              contract.outputSpace == .rec709,
              let output = Self.colorSpace(for: contract.outputSpace) else {
            throw FrameColorProfileError.unsupported(contract)
        }
        guard let working = CGColorSpace(name: CGColorSpace.linearSRGB) else {
            throw FrameColorProfileError.unavailableColorSpace
        }
        self.contract = contract
        workingColorSpace = working
        outputColorSpace = output
    }

    static func colorSpace(for space: FrameColorSpace) -> CGColorSpace? {
        switch space {
        case .linearSRGB:
            CGColorSpace(name: CGColorSpace.linearSRGB)
        case .sRGB:
            CGColorSpace(name: CGColorSpace.sRGB)
        case .rec709:
            SDRVideoColorContract.rec709ColorSpace
        }
    }

    func makeContext(cacheIntermediates: Bool) -> CIContext {
        CIContext(options: [
            .cacheIntermediates: cacheIntermediates,
            .workingColorSpace: workingColorSpace,
            .outputColorSpace: outputColorSpace,
            // macOS 默认已是高质量降采样；显式声明避免默认值变化后
            // 画布缩放悄悄退回低质量滤波。
            .highQualityDownsample: true,
        ])
    }

    /// PRE-001...PRE-006: the editor presents through a CAMetalLayer. Building
    /// the context against that exact device lets Core Image encode directly
    /// into the drawable instead of creating a CPU-backed CGImage every tick.
    func makeMetalContext(
        commandQueue: MTLCommandQueue,
        cacheIntermediates: Bool
    ) -> CIContext {
        CIContext(mtlCommandQueue: commandQueue, options: [
            .cacheIntermediates: cacheIntermediates,
            .workingColorSpace: workingColorSpace,
            .outputColorSpace: outputColorSpace,
            .highQualityDownsample: true,
        ])
    }

    /// 仅 Rec.709 是当前产品合法的 SDR 输出；写文件时与
    /// `applyAttachments` 使用同一套标签，不允许两处各写一份。
    var avVideoColorProperties: [String: String] {
        SDRVideoColorContract.videoColorProperties
    }

    func applyAttachments(to pixelBuffer: CVPixelBuffer) {
        SDRVideoColorContract.apply(to: pixelBuffer)
    }
}
