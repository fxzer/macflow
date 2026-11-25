import AppKit
import AVFoundation
import Combine
import CoreImage
import RecorderCore
import XCTest
@testable import MacFlowApp

@MainActor
final class Batch2BInteractionTests: XCTestCase {
    func testNewProjectInherits30And60FPS() {
        for fps in [OutputFrameRate.fps30, .fps60] {
            let project = RecorderProject(capture: CaptureConfiguration(captureFrameRate: fps))
            XCTAssertEqual(project.exportSettings.frameRate, fps)
            XCTAssertFalse(project.exportSettings.hasCustomFrameRate)
        }
    }

    func testManualFrameRateSurvivesInheritanceAndRoundTrip() throws {
        var settings = ExportSettings()
        settings.frameRate = .fps30
        settings.inheritSourceFrameRate(.fps60)
        XCTAssertEqual(settings.frameRate, .fps30)
        let decoded = try JSONDecoder().decode(ExportSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
        XCTAssertTrue(decoded.hasCustomFrameRate)
        let old = try JSONDecoder().decode(ExportSettings.self,
            from: Data(#"{"frameRate":30,"resolution":"1080p"}"#.utf8))
        XCTAssertTrue(old.hasCustomFrameRate)
    }

    func testAutomaticFrameRateRemainsAutomaticAfterPersistence() throws {
        let settings = try JSONDecoder().decode(ExportSettings.self,
            from: JSONEncoder().encode(ExportSettings()))
        var next = settings
        next.inheritSourceFrameRate(.fps30)
        XCTAssertEqual(next.frameRate, .fps30)
        XCTAssertFalse(next.hasCustomFrameRate)
    }

    func testOutputKindPreferenceFallsBackForSilentProjectsWithoutOverwritingPreference() {
        let saved = UserDefaults.standard.object(forKey: AppPreferences.lastExportOutputKindKey)
        defer { UserDefaults.standard.set(saved, forKey: AppPreferences.lastExportOutputKindKey) }
        AppPreferences.lastExportOutputKind = .audio
        XCTAssertEqual(ExportOutputKind.preferred(AppPreferences.lastExportOutputKind, hasAudio: false), .video)
        XCTAssertEqual(AppPreferences.lastExportOutputKind, .audio)
        XCTAssertEqual(ExportOutputKind.preferred(AppPreferences.lastExportOutputKind, hasAudio: true), .audio)
    }

    func testDefaultNamesIncludeResolutionFPSAndDoNotOverwrite() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var project = RecorderProject()
        project.exportSettings = ExportSettings(frameRate: .fps60, resolution: .fullHD)
        let hd = try EditorExportRequestBuilder.makeDefaultOutputURL(for: project,
            preferredProjectName: "演示", directoryURL: directory)
        XCTAssertEqual(hd.lastPathComponent, "演示-1080p-60fps.mp4")
        try Data([1]).write(to: hd)
        let duplicate = try EditorExportRequestBuilder.makeDefaultOutputURL(for: project,
            preferredProjectName: "演示", directoryURL: directory)
        XCTAssertEqual(duplicate.lastPathComponent, "演示-1080p-60fps-2.mp4")
        project.exportSettings.resolution = .ultraHD
        let uhd = try EditorExportRequestBuilder.makeDefaultOutputURL(for: project,
            preferredProjectName: "演示", directoryURL: directory)
        XCTAssertEqual(uhd.lastPathComponent, "演示-4K-60fps.mp4")
        XCTAssertNotEqual(uhd, hd)
    }

    func testSelectionScopeCanSwitchToFullAndRejectStaleOrNonContiguousSelection() throws {
        let first = UUID(), second = UUID(), third = UUID()
        let segments = [
            ResolvedRecordingSegment(id: first, sourceStart: 0, sourceDuration: 2, outputStart: 0),
            ResolvedRecordingSegment(id: second, sourceStart: 5, sourceDuration: 4, outputStart: 2),
            ResolvedRecordingSegment(id: third, sourceStart: 10, sourceDuration: 3, outputStart: 6),
        ]
        let scope = try XCTUnwrap(EditorExportScope.selection(in: segments, ids: [second]))
        XCTAssertEqual(scope.outputRange, MediaTimeRange(start: 2, duration: 4))
        XCTAssertEqual(scope.selectedSegmentCount, 1)
        XCTAssertNil(EditorExportScope.fullProject.outputRange)
        XCTAssertNil(EditorExportScope.selection(in: segments, ids: [UUID()]))
        XCTAssertEqual(EditorExportScope.selection(in: segments, ids: [first, second])?.outputRange,
            MediaTimeRange(start: 0, duration: 6))
        XCTAssertEqual(EditorExportScope.selectionResolution(in: segments, ids: [first, third]), .nonContiguous)
        XCTAssertNil(EditorExportScope.selection(in: segments, ids: [first, third]))
    }

    func testContinuousCanvasUpdatesDoNotBroadcastToDocumentOrTimeline() {
        let store = EditorStore(project: RecorderProject())
        store.beginInteraction(tool: .moveScreen, selection: .screen)
        var documentNotifications = 0, previewNotifications = 0, timelineNotifications = 0
        let document = store.objectWillChange.sink { documentNotifications += 1 }
        let preview = store.interactionUpdates.objectWillChange.sink { previewNotifications += 1 }
        let timeline = store.timelineInteractionUpdates.objectWillChange.sink { timelineNotifications += 1 }
        let started = ProcessInfo.processInfo.systemUptime
        for frame in 1...600 {
            store.updateInteraction { $0.canvas.contentPosition.x = Double(frame) / 1_000 }
            XCTAssertEqual(store.previewProject.canvas.contentPosition.x, Double(frame) / 1_000)
        }
        print("Batch2B 600 次画布更新: \((ProcessInfo.processInfo.systemUptime - started) * 1_000) ms; 文档=\(documentNotifications), 预览=\(previewNotifications), 时间线=\(timelineNotifications)")
        XCTAssertEqual(documentNotifications, 0)
        XCTAssertEqual(timelineNotifications, 0)
        XCTAssertEqual(previewNotifications, 600)
        withExtendedLifetime([document, preview, timeline]) {}
    }

    func testTimelineDraftBroadcastsOnlyWhenTimelineChangesAndCommitPublishesDocument() throws {
        let store = EditorStore(project: RecorderProject())
        store.beginInteraction(tool: .select, selection: .canvas)
        var count = 0, commits = 0
        let timeline = store.timelineInteractionUpdates.objectWillChange.sink { count += 1 }
        let document = store.objectWillChange.sink { commits += 1 }
        store.updateInteraction { $0.canvas.padding = 60 }
        store.updateInteraction { $0.timeline.zoomClips = [ZoomAnimationClip(startTime: 1, endTime: 4)] }
        XCTAssertEqual(count, 1)
        XCTAssertEqual(commits, 0)
        _ = try store.commitInteraction(actionName: "测试连续编辑")
        XCTAssertNil(store.interaction)
        XCTAssertEqual(store.project.canvas.padding, 60)
        XCTAssertGreaterThan(commits, 0)
        withExtendedLifetime([timeline, document]) {}
    }

    func testAudioDraftCommitDoesNotRevertToOldMix() throws {
        let store = EditorStore(project: RecorderProject())
        store.beginContinuousInteraction(commandScope: .audio)
        var levels: [Double] = []
        let updates = store.audioPreviewUpdates.sink { levels.append($0.audio.systemVolume) }
        store.updateInteraction { $0.audio.systemVolume = 0.2 }
        _ = try store.commitInteraction(actionName: "调整音量")
        XCTAssertEqual(levels, [0.2], "提交草稿不能先回滚旧混音再重建一次")
        XCTAssertEqual(store.project.audio.systemVolume, 0.2)
        withExtendedLifetime(updates) {}
    }

    func testHoverChannelsAreIsolatedAndDuplicateCoordinatesAreSuppressed() {
        let zoom = EditorTimelineHoverPoint(), motion = EditorTimelineHoverPoint(), cut = EditorTimelineHoverPoint()
        var zoomCount = 0, motionCount = 0, cutCount = 0
        let z = zoom.objectWillChange.sink { zoomCount += 1 }
        let m = motion.objectWillChange.sink { motionCount += 1 }
        let c = cut.objectWillChange.sink { cutCount += 1 }
        for x in 0..<600 {
            let point = CGPoint(x: x, y: 10)
            zoom.update(point)
            zoom.update(point)
        }
        XCTAssertEqual(zoomCount, 600)
        XCTAssertEqual(motionCount, 0)
        XCTAssertEqual(cutCount, 0)
        zoom.update(nil)
        XCTAssertNil(zoom.point)
        withExtendedLifetime([z, m, c]) {}
    }

    func testDiscontinuityDoesNotPublishWholePlaybackController() {
        let controller = EditorPlaybackController()
        var count = 0
        let subscription = controller.objectWillChange.sink { count += 1 }
        for _ in 0..<600 { controller.advanceDiscontinuity() }
        XCTAssertEqual(controller.discontinuityID, 600)
        XCTAssertEqual(count, 0)
        withExtendedLifetime(subscription) {}
    }

    func testHoverPreviewFramesDoNotInvalidateTransportSubscribers() {
        let controller = EditorPlaybackController()
        var wholeController = 0, preview = 0
        let whole = controller.objectWillChange.sink { wholeController += 1 }
        let frames = controller.previewState.objectWillChange.sink { preview += 1 }
        for frame in 0..<600 { controller.hoverPreviewTime = Double(frame) / 60 }
        XCTAssertEqual(wholeController, 0)
        XCTAssertEqual(preview, 600)
        controller.pausedScreenImage = NSImage(size: NSSize(width: 16, height: 16))
        XCTAssertEqual(wholeController, 0)
        XCTAssertEqual(preview, 601)
        withExtendedLifetime([whole, frames]) {}
    }

    func testPausedGeneratorsUseFiniteModeSpecificMaximumSizes() {
        for mode in EditorPreviewResolutionMode.allCases {
            let request = PausedPreviewFrameRequest(AVMutableComposition(), maximumSize: mode.maximumDecodeSize)
            XCTAssertEqual(request.maximumSize, mode.maximumDecodeSize)
            XCTAssertLessThanOrEqual(request.maximumSize.width, 2_560)
            XCTAssertGreaterThan(request.maximumSize.width, 0)
            request.cancel()
        }
        XCTAssertLessThan(EditorPreviewResolutionMode.low.maximumDecodeSize.width,
            EditorPreviewResolutionMode.full.maximumDecodeSize.width)
    }

    func testBackgroundRasterPreservesAspectAndCaps5KFrame() async throws {
        let source = CIImage(color: .red).cropped(to: CGRect(x: 30, y: 40, width: 5_120, height: 2_880))
        let image = await PreviewImageRasterizer.image(source,
            context: CIContext(), maximumSize: CGSize(width: 1_280, height: 1_280))
        let output = try XCTUnwrap(image)
        XCTAssertEqual(output.width, 1_280)
        XCTAssertEqual(output.height, 720)
    }
}
