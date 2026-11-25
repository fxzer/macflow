import Foundation

enum EditorTimelineRangeCreationPolicy {
    static let minimumHorizontalDrag: CGFloat = 4

    static func shouldCommit(horizontalTranslation: CGFloat) -> Bool {
        horizontalTranslation.isFinite
            && abs(horizontalTranslation) >= minimumHorizontalDrag
    }

    /// 所有空轨道共用提交入口，纯单击没有默认时长的回退路径。
    static func committedRange(start: TimeInterval, end: TimeInterval,
                               horizontalTranslation: CGFloat,
                               duration: TimeInterval) -> ClosedRange<TimeInterval>? {
        guard shouldCommit(horizontalTranslation: horizontalTranslation),
              start.isFinite, end.isFinite, duration.isFinite,
              duration >= EditorMotionTimelinePresentation.minimumDuration else { return nil }
        let length = min(max(abs(end - start), EditorMotionTimelinePresentation.minimumDuration), duration)
        let lower = min(max(min(start, end), 0), duration - length)
        return lower...(lower + length)
    }
}
