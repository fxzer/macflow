import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

/// Reads ScreenCaptureKit's Core Media attachment dictionary without bridging
/// the complete CFArray/CFDictionary pair into new Swift collections on every
/// captured frame.
enum ScreenCaptureFrameMetadata {
    private static let statusKey = SCStreamFrameInfo.status.rawValue
    private static let contentRectKey = SCStreamFrameInfo.contentRect.rawValue
    private static let scaleFactorKey = SCStreamFrameInfo.scaleFactor.rawValue

    private static func attachmentDictionary(of sampleBuffer: CMSampleBuffer) -> NSDictionary? {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer,
            createIfNecessary: false
        ),
            CFArrayGetCount(attachments) > 0,
            let rawDictionary = CFArrayGetValueAtIndex(attachments, 0)
        else { return nil }
        return Unmanaged<NSDictionary>
            .fromOpaque(rawDictionary)
            .takeUnretainedValue()
    }

    static func status(of sampleBuffer: CMSampleBuffer) -> SCFrameStatus? {
        guard let dictionary = attachmentDictionary(of: sampleBuffer),
              let rawStatus = dictionary.object(forKey: statusKey) as? NSNumber else {
            return nil
        }
        return SCFrameStatus(rawValue: rawStatus.intValue)
    }

    /// 返回 SCK 本帧在 IOSurface 中的有效像素矩形（`contentRect * scaleFactor`）。
    /// 当单窗口因阴影或合成层波动被 SCK 缩进缓冲区左上角时，该矩形严格界定非黑边画面。
    static func pixelContentRect(of sampleBuffer: CMSampleBuffer) -> CGRect? {
        guard let dictionary = attachmentDictionary(of: sampleBuffer),
              let rectDictionary = dictionary.object(forKey: contentRectKey) as? NSDictionary,
              let contentRect = CGRect(dictionaryRepresentation: rectDictionary),
              contentRect.width.isFinite, contentRect.height.isFinite,
              contentRect.width > 0, contentRect.height > 0 else {
            return nil
        }
        let scale = (dictionary.object(forKey: scaleFactorKey) as? NSNumber)?.doubleValue ?? 1
        let safeScale = scale.isFinite && scale > 0 ? scale : 1
        return CGRect(
            x: contentRect.origin.x * safeScale,
            y: contentRect.origin.y * safeScale,
            width: contentRect.size.width * safeScale,
            height: contentRect.size.height * safeScale
        )
    }
}
