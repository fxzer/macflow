import Foundation

public struct NormalizedPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public func constrained(to safeInset: Double) -> NormalizedPoint {
        let inset = min(max(safeInset, 0), 0.5)
        return NormalizedPoint(
            x: min(max(x, inset), 1 - inset),
            y: min(max(y, inset), 1 - inset)
        )
    }
}

public struct PointerClick: Codable, Equatable, Sendable {
    public var time: TimeInterval
    public var location: NormalizedPoint

    public init(time: TimeInterval, location: NormalizedPoint) {
        self.time = time
        self.location = location
    }
}

public enum PointerEventKind: String, Codable, Sendable {
    case move
    case leftClick
    case rightClick
}

public enum PointerModifier: String, Codable, CaseIterable, Sendable {
    case command
    case option
    case control
    case shift
    case capsLock
    case function
}

public struct PointerEventRecord: Codable, Equatable, Sendable {
    public var time: TimeInterval
    public var location: NormalizedPoint
    public var kind: PointerEventKind
    public var modifiers: [PointerModifier]
    /// System cursor visible at this moment. Legacy projects omit it and
    /// continue to render the selected manual cursor.
    public var cursorAssetID: CursorAssetID?

    public init(
        time: TimeInterval,
        location: NormalizedPoint,
        kind: PointerEventKind,
        modifiers: [PointerModifier] = [],
        cursorAssetID: CursorAssetID? = nil
    ) {
        self.time = time
        self.location = location
        self.kind = kind
        self.modifiers = modifiers
        self.cursorAssetID = cursorAssetID
    }

    private enum CodingKeys: String, CodingKey {
        case time, location, kind, modifiers, cursorAssetID
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        time = try container.decode(TimeInterval.self, forKey: .time)
        location = try container.decode(NormalizedPoint.self, forKey: .location)
        kind = try container.decode(PointerEventKind.self, forKey: .kind)
        modifiers = try container.decodeIfPresent([PointerModifier].self, forKey: .modifiers) ?? []
        cursorAssetID = try container.decodeIfPresent(
            CursorAssetID.self,
            forKey: .cursorAssetID
        )
    }
}

