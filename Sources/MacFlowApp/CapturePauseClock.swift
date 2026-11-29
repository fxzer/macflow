import CoreMedia

/// 从视频和系统声音共同的 host clock 上切除明确的暂停区间。
struct CapturePauseClock {
    private var pausedAt: CMTime?
    private var resumedAt: CMTime?
    private(set) var removedDuration: CMTime = .zero

    mutating func setPaused(_ paused: Bool, at hostTime: CMTime) {
        if paused {
            if pausedAt == nil { pausedAt = hostTime }
        } else if let pausedAt {
            removedDuration = removedDuration + max(hostTime - pausedAt, .zero)
            resumedAt = hostTime
            self.pausedAt = nil
        }
    }

    func accepts(_ timestamp: CMTime) -> Bool {
        guard pausedAt == nil else { return false }
        guard let resumedAt else { return true }
        // 恢复时，采集回调队列可能仍持有暂停区间中的样本。
        return timestamp.isNumeric && timestamp >= resumedAt
    }
}
