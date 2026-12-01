import XCTest
@testable import RecorderCore
@testable import MacFlowApp

final class ZoomRegressionTests: XCTestCase {
    func testPaddedZoomDoesNotReverseWhenScreenCrossesCanvasSize() {
        let clip = ZoomAnimationClip(startTime: 0.388, endTime: 2.933, scale: 1.6,
            focus: .init(x: 0.06, y: 0.06), origin: .automatic, easing: .spring)
        let track = ZoomAnimationTrack([clip])
        // 原片有边距，放大途中录屏宽高都会经过刚好填满画布的尺寸。
        let canvas = CompositionRect(x: -0.087, y: -0.087, width: 1.174, height: 1.174)
        let held = ZoomViewportTransform.make(from: track.sample(at: 2), covering: canvas)
        XCTAssertGreaterThan(held.translation.x, 0.2)
        XCTAssertGreaterThan(held.translation.y, 0.2)
        for frame in 0...218 {
            let sample = track.sample(at: Double(frame) / 60)
            let viewport = ZoomViewportTransform.make(from: sample, covering: canvas)
            XCTAssertEqual(viewport.translation.x, held.translation.x * sample.framingProgress,
                accuracy: 0.000_001, "第 \(frame) 帧水平位移偏离缩放进度")
            XCTAssertEqual(viewport.translation.y, held.translation.y * sample.framingProgress,
                accuracy: 0.000_001, "第 \(frame) 帧垂直位移偏离缩放进度")
        }
    }

    func testAutomaticFollowSlowsAtEdgeAndHandsOffSameViewport() {
        let clip = ZoomAnimationClip(startTime: 0, endTime: 2, scale: 1.6,
            focus: .init(x: 0.06, y: 0.06), origin: .automatic)
        let manual = ZoomAnimationClip(startTime: 2, endTime: 4, scale: 2, origin: .manual)
        let track = ZoomAnimationTrack([clip, manual])
        let canvas = CompositionRect(x: -0.087, y: -0.087, width: 1.174, height: 1.174)
        // 匀速向左移动焦点，镜头靠近边缘时仍在前进，并在端点减速。
        var positions: [Double] = []
        for i in 0...50 {
            let focus = NormalizedPoint(x: Double(50 - i) / 100, y: 0.5)
            let sample = track.sample(at: 1, automaticFocus: focus)
            positions.append(ZoomViewportTransform.make(from: sample, covering: canvas).translation.x)
        }
        let steps = zip(positions, positions.dropFirst()).map { $1 - $0 }
        XCTAssertTrue(steps.allSatisfy { $0 > 0 })
        XCTAssertLessThan(steps.last!, steps.first! / 10)
        let held = track.sample(at: 1.99, automaticFocus: clip.focus)
        let next = track.sample(at: 2, inheritedAutomaticFocus: clip.focus)
        XCTAssertEqual(ZoomViewportTransform.make(from: held, covering: canvas),
            ZoomViewportTransform.make(from: next, covering: canvas))
    }

    func testAdjacentGapNeverReturnsToIdentity() {
        let first = ZoomAnimationClip(startTime: 0, endTime: 2, scale: 2)
        let second = ZoomAnimationClip(startTime: 2.008, endTime: 4, scale: 3)
        for duration: Double? in [nil, 6] {
            let track = ZoomAnimationTrack([first, second], outputDuration: duration)
            for t in stride(from: 2.0, through: 2.008, by: 0.000_5) {
                XCTAssertEqual(track.sample(at: t).scale, 2, accuracy: 0.000_001)
                XCTAssertNotNil(track.activeClip(at: t))
            }
            XCTAssertEqual(track.sample(at: 0.0 / 0.0).scale, 1)
        }
    }

    func testSplittingPreservesEntireViewportCurveIncludingRepeatedSplits() throws {
        for easing in ZoomEasingPreset.allCases {
            let previous = ZoomAnimationClip(startTime: 0, endTime: 1, scale: 2,
                focus: .init(x: 0.05, y: 0.85), easing: easing, exitDuration: 0)
            let clip = ZoomAnimationClip(startTime: 1, endTime: 3, scale: 3,
                focus: .init(x: 0.95, y: 0.15), easing: easing, enterDuration: 0.7)
            let pair = try XCTUnwrap(EditorTimelineMath.split(animation: clip, at: 1.2))
            let repeated = try XCTUnwrap(EditorTimelineMath.split(animation: pair.1, at: 1.45))
            let before = ZoomAnimationTrack([previous, clip], outputDuration: 5)
            let after = ZoomAnimationTrack([previous, pair.0, repeated.0, repeated.1], outputDuration: 5)
            let decoded = try JSONDecoder().decode([ZoomAnimationClip].self,
                from: JSONEncoder().encode([previous, pair.0, repeated.0, repeated.1]))
            XCTAssertEqual(after, ZoomAnimationTrack(decoded, outputDuration: 5))
            for t in stride(from: 0.0, through: 4.0, by: 0.007) {
                for crop in [NormalizedCrop.full, .init(x: 0.2, y: 0.1, width: 0.6, height: 0.7)] {
                    let lhs = ZoomViewportTransform.make(from: before.sample(at: t), crop: crop)
                    let rhs = ZoomViewportTransform.make(from: after.sample(at: t), crop: crop)
                    XCTAssertEqual(lhs.scale, rhs.scale, accuracy: 0.000_01)
                    XCTAssertEqual(lhs.translation.x, rhs.translation.x, accuracy: 0.000_01)
                    XCTAssertEqual(lhs.translation.y, rhs.translation.y, accuracy: 0.000_01)
                }
            }
        }
    }

    func testExplicitZeroEntryOnAdjacentClipIsImmediate() {
        let first = ZoomAnimationClip(startTime: 0, endTime: 2, scale: 2)
        let second = ZoomAnimationClip(startTime: 2, endTime: 4, scale: 3,
            enterDuration: 0, preferredEnterDuration: 0)
        let track = ZoomAnimationTrack([first, second], outputDuration: 6)
        XCTAssertEqual(track.sample(at: 2).scale, 3)
        XCTAssertEqual(track.sample(at: 2.1).scale, 3)
    }

    func testCroppedAutomaticCameraKeepsPointerVisible() throws {
        let pointer = try makePointer()
        let clip = ZoomAnimationClip(startTime: 0, endTime: 3, scale: 2, origin: .automatic)
        let crop = NormalizedCrop(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let focus = pointer.automaticCameraFocus(at: 2.5, clip: clip, crop: crop)
        let transform = ZoomViewportTransform.make(from: ZoomSample(scale: 2, focus: focus), crop: crop)
        let cursor = transform.applying(to: .init(x: (0.63 - 0.25) / 0.5, y: 0.5))
        XCTAssertLessThan(cursor.x, 1)
        XCTAssertGreaterThan(focus.x, 0.55)
        // crop 是缓存键的一部分；完整源图的死区保持原目标。
        XCTAssertEqual(pointer.automaticCameraFocus(at: 2.5, clip: clip).x, 0.5)
    }

    func testValidatedSpringExtremesStayFiniteAndSettle() throws {
        let pointer = try makePointer()
        let clip = ZoomAnimationClip(startTime: 0, endTime: 3, scale: 4, origin: .automatic)
        for mass in [0.01, 2.4, 20] {
            for stiffness in [1.0, 210, 5_000] {
                for damping in [0.1, 42, 1_000] {
                    var motion = MotionStyle()
                    motion.screenSpringMass = mass
                    motion.screenSpringStiffness = stiffness
                    motion.screenSpringDamping = damping
                    try ProjectValidator.validate(motion)
                    for t in stride(from: 0.0, through: 3.0, by: 1.0 / 60) {
                        let focus = pointer.automaticCameraFocus(at: t, clip: clip, motion: motion)
                        XCTAssertTrue(focus.x.isFinite && focus.y.isFinite)
                        XCTAssertTrue((0...1).contains(focus.x))
                    }
                }
            }
        }
        var motion = MotionStyle()
        motion.screenSpringMass = 0.01
        let settled = pointer.automaticCameraFocus(at: 2.99, clip: clip, motion: motion).x
        XCTAssertTrue((0.56...0.64).contains(settled))
        XCTAssertEqual(settled, pointer.automaticCameraFocus(at: 2.9, clip: clip, motion: motion).x, accuracy: 0.001)
    }

    func testAutomaticSplitUsesOneContinuousCameraClock() throws {
        let pointer = try makePointer()
        let clip = ZoomAnimationClip(startTime: 0, endTime: 3, scale: 4, origin: .automatic)
        for split in [0.2, 1.5] {
            let pair = try XCTUnwrap(EditorTimelineMath.split(animation: clip, at: split))
            let before = ZoomAnimationTrack([clip], outputDuration: 5)
            let after = ZoomAnimationTrack([pair.0, pair.1], outputDuration: 5)
            for t in stride(from: 0.0, through: 3.7, by: 0.013) {
                let lhsFocus = before.focusEvaluation(at: t, pointer: pointer, motion: MotionStyle(), crop: .full)
                let rhsFocus = after.focusEvaluation(at: t, pointer: pointer, motion: MotionStyle(), crop: .full)
                let lhs = before.sample(at: t, automaticFocus: lhsFocus.automaticFocus,
                    inheritedAutomaticFocus: lhsFocus.inheritedFocus)
                let rhs = after.sample(at: t, automaticFocus: rhsFocus.automaticFocus,
                    inheritedAutomaticFocus: rhsFocus.inheritedFocus)
                let a = ZoomViewportTransform.make(from: lhs)
                let b = ZoomViewportTransform.make(from: rhs)
                XCTAssertEqual(a.scale, b.scale, accuracy: 0.000_01)
                XCTAssertEqual(a.translation.x, b.translation.x, accuracy: 0.000_01)
            }
        }
    }

    func testLongCameraPathIsLazyAndRandomAccessIsDeterministic() {
        let clip = ZoomAnimationClip(startTime: 0, endTime: 3_600, scale: 4, origin: .automatic)
        let events = [PointerEventRecord(time: 0, location: .init(x: 0.5, y: 0.5), kind: .leftClick),
            PointerEventRecord(time: 1, location: .init(x: 0.8, y: 0.2), kind: .move)]
        let segments = ProjectPointerTrack(timelineMap: try! TimelineMap(sourceSequence: .fullRecording,
            fullSourceDuration: 3_600), sourceEvents: events).segments
        func makePath() -> AutomaticCameraPath {
            AutomaticCameraPath(clip: clip, baseFocus: clip.focus, segments: segments,
                motion: MotionStyle(), crop: .full)
        }
        let path = makePath()
        XCTAssertNotNil(path.focus(at: 0))
        XCTAssertEqual(path.evaluatedSteps, 0)
        let forward = path.focus(at: 125.237)
        XCTAssertLessThan(path.evaluatedSteps, 15_100)
        _ = path.focus(at: 2.345)
        XCTAssertEqual(path.focus(at: 125.237), forward)
        XCTAssertEqual(makePath().focus(at: 125.237), forward)
        XCTAssertEqual(path.focus(at: 2.345), makePath().focus(at: 2.345))
    }

    func testCancelledCameraEvaluationDoesNotPopulateWholePath() async {
        let clip = ZoomAnimationClip(startTime: 0, endTime: 3_600, origin: .automatic)
        let path = AutomaticCameraPath(clip: clip, baseFocus: clip.focus, segments: [],
            motion: MotionStyle(), crop: .full)
        let task = Task { () -> NormalizedPoint? in
            while !Task.isCancelled { await Task.yield() }
            return path.focus(at: 3_000)
        }
        task.cancel()
        let result = await task.value
        XCTAssertNil(result)
        XCTAssertEqual(path.evaluatedSteps, 0)
        XCTAssertNotNil(path.focus(at: 0.1))
    }

    func testEditingSplitTargetOrRemovingSourceRetiresContinuation() throws {
        let original = ZoomAnimationClip(startTime: 0, endTime: 2, scale: 2, easing: .linear)
        let pair = try XCTUnwrap(EditorTimelineMath.split(animation: original, at: 0.2))
        var right = pair.1
        right.scale = 3
        let edited = ZoomAnimationTrack([pair.0, right], outputDuration: 5)
        XCTAssertNil(edited.clip(id: right.id)?.entryContinuationID)
        let leftEnd = ZoomViewportTransform.make(from: edited.sample(at: 0.2 - 0.000_001))
        let rightStart = ZoomViewportTransform.make(from: edited.sample(at: 0.2))
        XCTAssertEqual(leftEnd.scale, rightStart.scale, accuracy: 0.000_01)
        XCTAssertEqual(leftEnd.translation.x, rightStart.translation.x, accuracy: 0.000_01)
        let removed = ZoomAnimationTrack([pair.1], outputDuration: 5)
        XCTAssertNil(removed.clip(id: pair.1.id)?.entryContinuationID)
        XCTAssertEqual(removed.sample(at: 0.2).scale, 1)
        let heldSplit = try XCTUnwrap(EditorTimelineMath.split(animation: original, at: 1.5))
        let shortTail = ZoomAnimationTrack([heldSplit.1], outputDuration: 1.7)
        XCTAssertNotNil(shortTail.activeClip(at: 1.55))
        XCTAssertGreaterThan(shortTail.sample(at: 1.55).scale, 1)
    }

    func testPartialEntryReturnsContinuouslyAfterRemovingRightSide() throws {
        let previous = ZoomAnimationClip(startTime: 0, endTime: 1, scale: 2,
            focus: .init(x: 0.01, y: 0.95), exitDuration: 0)
        let clip = ZoomAnimationClip(startTime: 1, endTime: 3, scale: 3,
            focus: .init(x: 0.99, y: 0.05), easing: .linear)
        let pair = try XCTUnwrap(EditorTimelineMath.split(animation: clip, at: 1.2))
        for clips in [[pair.0], [previous, pair.0]] {
            let track = ZoomAnimationTrack(clips, outputDuration: 5)
            let atEnd = ZoomViewportTransform.make(from: track.sample(at: 1.2))
            let returning = ZoomViewportTransform.make(from: track.sample(at: 1.2 + 0.000_001))
            XCTAssertEqual(atEnd.scale, returning.scale, accuracy: 0.000_01)
            XCTAssertEqual(atEnd.translation.x, returning.translation.x, accuracy: 0.000_01)
            XCTAssertEqual(track.sample(at: 3).scale, 1)
        }
    }

    func testCheckpointMemoryIsBoundedOnLongSeeks() {
        let clip = ZoomAnimationClip(startTime: 0, endTime: 3_600, origin: .automatic)
        let path = AutomaticCameraPath(clip: clip, baseFocus: clip.focus, segments: [],
            motion: MotionStyle(), crop: .full)
        XCTAssertNotNil(path.focus(at: 3_000))
        XCTAssertLessThanOrEqual(path.checkpointCount, 512)
        XCTAssertEqual(path.focus(at: 0), clip.focus)
    }

    func testSplittingPreservesTailFittingWhenChildrenBecomeHidden() throws {
        let clip = ZoomAnimationClip(startTime: 0, endTime: 2, scale: 2, easing: .cubic)
        let pair = try XCTUnwrap(EditorTimelineMath.split(animation: clip, at: 0.2))
        for duration in [0.15, 0.4, 0.400_5, 0.401, 1.5, 2, 5] {
            let before = ZoomAnimationTrack([clip], outputDuration: duration)
            let after = ZoomAnimationTrack([pair.0, pair.1], outputDuration: duration)
            for t in stride(from: 0.0, through: duration + 0.1, by: 0.003) {
                let a = ZoomViewportTransform.make(from: before.sample(at: t))
                let b = ZoomViewportTransform.make(from: after.sample(at: t))
                XCTAssertEqual(a.scale, b.scale, accuracy: 0.000_01)
                XCTAssertEqual(a.translation.x, b.translation.x, accuracy: 0.000_01)
            }
        }
    }

    func testResizingSplitLeftTrailingEdgeRestoresFullEntryPhase() throws {
        let clip = ZoomAnimationClip(startTime: 0, endTime: 2, scale: 2, easing: .linear, enterDuration: 0.7)
        let pair = try XCTUnwrap(EditorTimelineMath.split(animation: clip, at: 0.2))
        XCTAssertLessThan(pair.0.enterProgressEnd, 1)
        let resized = EditorTimelineMath.resizing(
            animation: pair.0, proposedEnd: 2.0, among: [pair.0], duration: 5
        )
        XCTAssertEqual(resized.enterProgressEnd, 1, accuracy: 0.000_001)
        XCTAssertEqual(resized.enterDuration, 0.7, accuracy: 0.000_001)
        let track = ZoomAnimationTrack([resized], outputDuration: 5)
        XCTAssertEqual(track.sample(at: 1.0).scale, 2.0, accuracy: 0.000_001)
    }

    func testDetachingHoldSplitRightClipRestoresEnterDurationWithoutOutputDuration() throws {
        let clip = ZoomAnimationClip(startTime: 0, endTime: 3, scale: 2, enterDuration: 0.7)
        let pair = try XCTUnwrap(EditorTimelineMath.split(animation: clip, at: 1.5))
        var right = pair.1
        XCTAssertEqual(right.enterDuration, 0)
        right.scale = 3
        right.detachEntryContinuation()
        XCTAssertEqual(right.enterDuration, 0.7, accuracy: 0.000_001)
        XCTAssertNil(right.entryContinuationID)
        let track = ZoomAnimationTrack([pair.0, right])
        XCTAssertGreaterThan(track.sample(at: 1.6).scale, 2.0)
        XCTAssertLessThan(track.sample(at: 1.6).scale, 3.0)
    }

    func testMultiHopAutomaticInheritedFocusAcrossPartialEntry() throws {
        let events = [
            PointerEventRecord(time: 0, location: .init(x: 0.2, y: 0.5), kind: .leftClick),
            PointerEventRecord(time: 0.8, location: .init(x: 0.85, y: 0.5), kind: .move),
            PointerEventRecord(time: 2.0, location: .init(x: 0.85, y: 0.5), kind: .move),
        ]
        let pointer = ProjectPointerTrack(
            timelineMap: try TimelineMap(sourceSequence: .fullRecording, fullSourceDuration: 5),
            sourceEvents: events
        )
        let autoA = ZoomAnimationClip(
            startTime: 0, endTime: 1.5, scale: 3, focus: .init(x: 0.2, y: 0.5),
            origin: .automatic, enterDuration: 0.3, exitDuration: 0
        )
        let manualBC = ZoomAnimationClip(
            startTime: 1.5, endTime: 3.5, scale: 2, focus: .init(x: 0.5, y: 0.5),
            origin: .manual, easing: .linear, enterDuration: 0.7
        )
        let split = try XCTUnwrap(EditorTimelineMath.split(animation: manualBC, at: 1.7))
        var clipC = split.1
        clipC.scale = 4
        let track = ZoomAnimationTrack([autoA, split.0, clipC], outputDuration: 5)
        let motion = MotionStyle()
        let endEval = track.focusEvaluation(at: 1.7 - 0.000_001, pointer: pointer, motion: motion, crop: .full)
        let startEval = track.focusEvaluation(at: 1.7, pointer: pointer, motion: motion, crop: .full)
        let endSample = track.sample(
            at: 1.7 - 0.000_001, motion: motion,
            automaticFocus: endEval.automaticFocus,
            inheritedAutomaticFocus: endEval.inheritedFocus,
            inheritedAutomaticFocuses: endEval.inheritedFocuses
        )
        let startSample = track.sample(
            at: 1.7, motion: motion,
            automaticFocus: startEval.automaticFocus,
            inheritedAutomaticFocus: startEval.inheritedFocus,
            inheritedAutomaticFocuses: startEval.inheritedFocuses
        )
        let before = ZoomViewportTransform.make(from: endSample)
        let after = ZoomViewportTransform.make(from: startSample)
        XCTAssertEqual(before.scale, after.scale, accuracy: 0.000_1)
        XCTAssertEqual(before.translation.x, after.translation.x, accuracy: 0.000_1)
        XCTAssertEqual(before.translation.y, after.translation.y, accuracy: 0.000_1)
    }

    func testFocusEffectProgressRemainsContinuousAcrossSplit() throws {
        var clip = ZoomAnimationClip(
            startTime: 0, endTime: 2, scale: 2, easing: .linear, enterDuration: 0.7
        )
        clip.focusEffect = FocusEffect()
        let pair = try XCTUnwrap(EditorTimelineMath.split(animation: clip, at: 0.2))
        let motion = MotionStyle()
        let beforeEnd = try XCTUnwrap(FocusEffectEvaluator.scene(
            zoom: pair.0, screen: nil, zoomFocus: pair.0.focus, crop: .full,
            pointer: nil, time: 0.2 - 0.000_001, motion: motion
        ))
        let afterStart = try XCTUnwrap(FocusEffectEvaluator.scene(
            zoom: pair.1, screen: nil, zoomFocus: pair.1.focus, crop: .full,
            pointer: nil, time: 0.2, motion: motion
        ))
        XCTAssertEqual(beforeEnd.progress, 0.2 / 0.7, accuracy: 0.000_1)
        XCTAssertEqual(beforeEnd.progress, afterStart.progress, accuracy: 0.000_1)
    }

    func testCursorSpringValidatedExtremesStayFiniteAndSettle() throws {
        let events = [
            PointerEventRecord(time: 0, location: .init(x: 0.2, y: 0.2), kind: .move),
            PointerEventRecord(time: 0.5, location: .init(x: 0.8, y: 0.7), kind: .move),
            PointerEventRecord(time: 2.0, location: .init(x: 0.8, y: 0.7), kind: .move),
        ]
        let track = PointerTrack(events)
        for mass in [0.01, 1.0, 20.0] {
            for stiffness in [1.0, 210.0, 5_000.0] {
                for damping in [0.1, 42.0, 1_000.0] {
                    var motion = MotionStyle()
                    motion.cursor = .smooth
                    motion.cursorSpringMass = mass
                    motion.cursorSpringStiffness = stiffness
                    motion.cursorSpringDamping = damping
                    try ProjectValidator.validate(motion)
                    for t in stride(from: 0.0, through: 2.0, by: 1.0 / 30.0) {
                        let pos = try XCTUnwrap(track.evaluation(at: t, motion: motion).position)
                        XCTAssertTrue(pos.x.isFinite && pos.y.isFinite)
                        XCTAssertTrue((0...1).contains(pos.x) && (0...1).contains(pos.y))
                    }
                }
            }
        }
    }

    func testLegacyZeroEntryMigrationPreservesExplicitZero() {
        let first = ZoomAnimationClip(startTime: 0, endTime: 2, scale: 2, exitDuration: 0)
        let legacySecond = ZoomAnimationClip(
            startTime: 2, endTime: 4, scale: 3, enterDuration: 0, preferredEnterDuration: nil
        )
        let explicitZeroThird = ZoomAnimationClip(
            startTime: 4, endTime: 6, scale: 4, enterDuration: 0, preferredEnterDuration: 0
        )
        let repaired = ProjectTimelineEditing.repairingLegacyZoomTransitions(
            ProjectTimeline(zoomClips: [first, legacySecond, explicitZeroThird]),
            defaultTransitionDuration: 0.7
        )
        XCTAssertEqual(repaired.zoomClips[1].enterDuration, 0.7, accuracy: 0.000_001)
        XCTAssertEqual(repaired.zoomClips[1].preferredEnterDuration, 0.7)
        XCTAssertEqual(repaired.zoomClips[2].enterDuration, 0, accuracy: 0.000_001)
        XCTAssertEqual(repaired.zoomClips[2].preferredEnterDuration, 0)
    }

    private func makePointer() throws -> ProjectPointerTrack {
        let events = [
            PointerEventRecord(time: 0, location: .init(x: 0.5, y: 0.5), kind: .leftClick),
            PointerEventRecord(time: 1, location: .init(x: 0.5, y: 0.5), kind: .move),
            PointerEventRecord(time: 1.1, location: .init(x: 0.63, y: 0.5), kind: .move),
            PointerEventRecord(time: 3, location: .init(x: 0.63, y: 0.5), kind: .move),
        ]
        return ProjectPointerTrack(timelineMap: try TimelineMap(sourceSequence: .fullRecording,
            fullSourceDuration: 4), sourceEvents: events)
    }
}

@MainActor
final class ZoomDragLifecycleTests: XCTestCase {
    func testCancellationDropsOldUpdatesWithoutFlushingAnotherEditor() {
        let coalescer = EditorDragFrameCoalescer(schedulesDisplayFrames: false)
        let first = EditorDragFrameSession(coalescer: coalescer)
        let second = EditorDragFrameSession(coalescer: coalescer)
        var values: [Int] = []
        coalescer.submit(owner: first) { values.append(1) }
        coalescer.submit(owner: second) { values.append(2) }
        XCTAssertTrue(coalescer.hasPendingUpdates(for: first))
        first.cancelPendingUpdates()
        XCTAssertFalse(coalescer.hasPendingUpdates(for: first))
        XCTAssertTrue(coalescer.hasPendingUpdates(for: second))
        coalescer.flush(owner: first)
        XCTAssertEqual(values, [])
        coalescer.flush(owner: second)
        XCTAssertEqual(values, [2])
        coalescer.submit(owner: first) { values.append(3) }
        coalescer.flush(owner: first)
        XCTAssertEqual(values, [2, 3])
    }

    func testCancellationDuringDrainInvalidatesAlreadyExtractedCallbacks() {
        let coalescer = EditorDragFrameCoalescer(schedulesDisplayFrames: false)
        let owner = EditorDragFrameSession(coalescer: coalescer)
        var values: [Int] = []
        coalescer.submit(owner: owner, line: 1) { values.append(1); owner.cancelPendingUpdates() }
        coalescer.submit(owner: owner, line: 2) { values.append(2) }
        coalescer.flush(owner: owner)
        XCTAssertEqual(values, [1])
    }

    func testInspectorZoomTrackCacheRevisionOnlyBumpsOnChange() {
        let cache = EditorInspectorZoomTrackCache()
        let clip = ZoomAnimationClip(startTime: 0, endTime: 2, scale: 2)
        let first = cache.resolved(for: [clip], duration: 5)
        let same = cache.resolved(for: [clip], duration: 5)
        XCTAssertEqual(first.revision, same.revision)
        let changedDuration = cache.resolved(for: [clip], duration: 6)
        XCTAssertGreaterThan(changedDuration.revision, same.revision)
        var edited = clip
        edited.scale = 3
        let changedClip = cache.resolved(for: [edited], duration: 6)
        XCTAssertGreaterThan(changedClip.revision, changedDuration.revision)
    }
}
