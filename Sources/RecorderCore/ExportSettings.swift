import Foundation

/// 每个项目的导出设置；手动选过的帧率不再被源帧率覆盖。
public struct ExportSettings: Codable, Equatable, Sendable {
    public var frameRate: OutputFrameRate {
        didSet { hasCustomFrameRate = true }
    }
    public var resolution: CanvasResolution
    public private(set) var hasCustomFrameRate: Bool

    public init(frameRate: OutputFrameRate? = nil, resolution: CanvasResolution = .source) {
        self.frameRate = frameRate ?? .fps60
        self.resolution = resolution
        self.hasCustomFrameRate = frameRate != nil
    }

    public mutating func inheritSourceFrameRate(_ source: OutputFrameRate) {
        guard !hasCustomFrameRate else { return }
        frameRate = source
        hasCustomFrameRate = false
    }

    private enum CodingKeys: String, CodingKey { case frameRate, resolution, hasCustomFrameRate }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        frameRate = try values.decode(OutputFrameRate.self, forKey: .frameRate)
        resolution = try values.decode(CanvasResolution.self, forKey: .resolution)
        // 旧项目已有明确输出规格，保留它们，避免重新打开后静默改变帧率。
        hasCustomFrameRate = try values.decodeIfPresent(Bool.self, forKey: .hasCustomFrameRate) ?? true
    }
}
