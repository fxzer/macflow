import RecorderCore

@MainActor
final class EditorInspectorZoomTrackCache {
    private var clips: [ZoomAnimationClip] = []
    private var duration: Double?
    private var track = ZoomAnimationTrack([])
    private(set) var revision: UInt64 = 0

    func resolved(for clips: [ZoomAnimationClip], duration: Double) -> (track: ZoomAnimationTrack, revision: UInt64) {
        if self.clips != clips || self.duration != duration {
            self.clips = clips
            self.duration = duration
            track = ZoomAnimationTrack(clips, outputDuration: duration)
            revision &+= 1
        }
        return (track, revision)
    }

    func track(for clips: [ZoomAnimationClip], duration: Double) -> ZoomAnimationTrack {
        resolved(for: clips, duration: duration).track
    }
}
