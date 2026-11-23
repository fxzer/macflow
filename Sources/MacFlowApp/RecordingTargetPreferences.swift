import Foundation
import RecorderCore

/// 每种范围保存独立目标；旧版的单个目标只在首次读取时迁移。
enum RecordingTargetPreferences {
    static let countdownKey = "recording.countdown-seconds"
    private static let lastSourceKey = "recording.last-source.v2"

    static func target(for source: CaptureSource, defaults: UserDefaults = .standard) -> CaptureSelectionTarget? {
        migrate(defaults)
        guard let data = defaults.data(forKey: key(for: source)),
              let target = try? JSONDecoder().decode(CaptureSelectionTarget.self, from: data),
              target.source == source else { return nil }
        return target
    }

    static func lastRecordedSource(defaults: UserDefaults = .standard) -> CaptureSource {
        migrate(defaults)
        if let raw = defaults.string(forKey: lastSourceKey),
           let source = CaptureSource(rawValue: raw) {
            return source
        }
        return .display
    }

    static func remember(_ target: CaptureSelectionTarget, defaults: UserDefaults = .standard) {
        migrate(defaults)
        guard let data = try? JSONEncoder().encode(target) else { return }
        defaults.set(data, forKey: key(for: target.source))
        defaults.set(target.source.rawValue, forKey: lastSourceKey)
    }

    static func countdownSeconds(defaults: UserDefaults = .standard) -> Int {
        guard defaults.object(forKey: countdownKey) != nil else { return 0 }
        let value = defaults.integer(forKey: countdownKey)
        // Keep honoring an existing 1-second preference; new choices are 0, 3, and 5.
        return [0, 1, 3, 5].contains(value) ? value : 0
    }

    private static func key(for source: CaptureSource) -> String {
        "recording.target.\(source.rawValue).v2"
    }

    private static func migrate(_ defaults: UserDefaults) {
        let oldKey = "recording.quick-target.v1"
        guard let data = defaults.data(forKey: oldKey) else { return }
        if let target = try? JSONDecoder().decode(CaptureSelectionTarget.self, from: data),
           defaults.data(forKey: key(for: target.source)) == nil {
            defaults.set(data, forKey: key(for: target.source))
        }
        defaults.removeObject(forKey: oldKey)
    }
}

/// 与录制设置中的滑块选项一一对应。
enum RecordingCountdownDelay: Int, CaseIterable, Identifiable {
    case off = 0, brief = 1, standard = 3, extended = 5
    var id: Self { self }
    var label: String {
        switch self {
        case .off: "关闭倒计时"
        case .brief: "1 秒"
        case .standard: "3 秒"
        case .extended: "5 秒"
        }
    }
}
