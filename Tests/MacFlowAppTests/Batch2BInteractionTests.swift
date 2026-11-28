import AppKit
import AVFoundation
import Combine
import CoreImage
import RecorderCore
import SwiftUI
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
        var wholeController = 0, preview = 0, pausedImages = 0
        let whole = controller.objectWillChange.sink { wholeController += 1 }
        let frames = controller.previewState.objectWillChange.sink { preview += 1 }
        let paused = controller.pausedImagesState.objectWillChange.sink { pausedImages += 1 }
        for frame in 0..<600 { controller.hoverPreviewTime = Double(frame) / 60 }
        XCTAssertEqual(wholeController, 0)
        XCTAssertEqual(preview, 600)
        XCTAssertEqual(pausedImages, 0)
        controller.pausedScreenImage = NSImage(size: NSSize(width: 16, height: 16))
        XCTAssertEqual(wholeController, 0)
        XCTAssertEqual(preview, 600, "静态暂停图更新不得广播给高频 previewState")
        XCTAssertEqual(pausedImages, 1)
        withExtendedLifetime([whole, frames, paused]) {}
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

    func testWorkspaceContextAllowsTimelineEditingWhileInspectorDoesNot() {
        XCTAssertTrue(EditorTimelineKeyboardContext.workspace.allowsEditing)
        XCTAssertFalse(EditorTimelineKeyboardContext.inspector.allowsEditing)
    }

    func testScrubPreviewFramesPublishToCanvasPreviewStateWithoutPublishingController() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("scrub-test-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source.mp4")
        let writer = try AVAssetWriter(outputURL: source, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer), kCVReturnSuccess)
        let pixel = try XCTUnwrap(buffer)
        for frame in 0..<45 {
            while !input.isReadyForMoreMediaData { await Task.yield() }
            XCTAssertTrue(adaptor.append(pixel, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)

        var project = RecorderProject(capture: CaptureConfiguration(captureFrameRate: .fps30, recordsSystemAudio: false))
        project.media = ProjectMediaManifest(screen: ProjectMediaReference(relativePath: "source.mp4"))
        let media = EditorMediaSession()
        await media.prepare(EditorMediaRequest(
            editorSessionID: EditorSessionID(), sourceURL: source, cameraURL: nil, microphoneURL: nil,
            sourceSequence: project.timeline.sourceSequence, mediaManifest: project.media, pointerEvents: []
        ))
        let prepared = try XCTUnwrap(media.prepared)
        let controller = EditorPlaybackController()
        await controller.install(prepared, audio: project.audio, primarySegmentAudioOverrides: [:], frameRate: 30)
        defer { controller.invalidate() }

        var wholeController = 0, preview = 0
        let whole = controller.objectWillChange.sink { wholeController += 1 }
        let frames = controller.previewState.objectWillChange.sink { preview += 1 }

        controller.beginScrubbing()
        let before = preview
        controller.updateScrubbing(to: 0.75)
        for _ in 0..<100 where controller.previewState.scrubTime == nil || abs((controller.previewState.scrubTime ?? -1) - 0.75) > 0.01 {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(controller.previewState.scrubTime ?? -1, 0.75, accuracy: 0.01)
        XCTAssertEqual(controller.stationaryRenderTick?.outputTime ?? -1, 0.75, accuracy: 0.01)
        XCTAssertGreaterThan(preview, before, "拖动时间轴准心时必须触发 previewState 更新画布")
        XCTAssertEqual(wholeController, 0, "拖动刷帧不得广播整棵 playbackController 视图树")

        controller.endScrubbing()
        XCTAssertFalse(controller.scrubIsActive)
        XCTAssertNil(controller.previewState.scrubTime)
        withExtendedLifetime([whole, frames]) {}
    }

    func testBackgroundAndMotionInspectorControlsObserveLiveInteractionUpdates() {
        let store = EditorStore(project: RecorderProject())
        let catalog = SystemWallpaperCatalog()
        let binding = Binding<Double>(get: { store.previewProject.canvas.patternScale }, set: { _ in })
        let backgroundInspector = EditorBackgroundInspector(
            editorStore: store, systemWallpaperCatalog: catalog, onChooseWallpaper: { nil }, onError: { _ in }
        )
        XCTAssertNil(
            Mirror(reflecting: backgroundInspector).children.first { $0.label == "_liveInteractionUpdates" },
            "拖动背景滑块时不应重绘壁纸/流彩缩略图网格"
        )
        let media = EditorMediaSession()
        let playback = EditorPlaybackController()
        let inspector = EditorInspectorView(
            editorStore: store,
            mediaSession: media,
            playbackController: playback,
            pointerEvents: [],
            selectedInspector: .constant(.frame),
            isCameraSyncEditing: .constant(false),
            visibleTimelineTracks: .constant([.zoom]),
            isCropping: false,
            cropDraft: .constant(.full),
            onChooseWallpaper: { nil },
            onError: { _ in }
        )
        XCTAssertNil(
            Mirror(reflecting: inspector).children.first { $0.label == "_liveInteractionUpdates" },
            "检查器顶层不得直接订阅 60Hz liveInteractionUpdates"
        )
        XCTAssertNil(
            Mirror(reflecting: inspector).children.first { $0.label == "_playbackPreviewState" },
            "检查器顶层不得直接订阅高频 scrubTime/hoverTime/discontinuityID"
        )

        let pointBinding = Binding<NormalizedPoint>(
            get: { store.previewProject.canvas.contentPosition },
            set: { _ in }
        )
        let colorBinding = Binding<HexColor>(
            get: { store.previewProject.canvas.borderColor },
            set: { _ in }
        )
        let views: [Any] = [
            EditorFocusEffectInspector(editorStore: store, selection: .canvas, onError: { _ in }),
            ScreenMotionTargetInspector(editorStore: store, clipID: UUID(), onError: { _ in }),
            CameraMotionTargetInspector(editorStore: store, clipID: UUID(), onError: { _ in }),
            EditorOpeningTimeline(
                editorStore: store, sequence: store.previewProject.openingSequence,
                elements: [], stagger: binding, duration: binding,
                title: { $0.rawValue }, icon: { _ in "" }, onError: { _ in }
            ),
            EditorZoomEnvelope(
                editorStore: store,
                animation: ZoomAnimationClip(startTime: 0, endTime: 1, scale: 1.5),
                timelineDuration: 10, scale: binding, enter: binding, exit: binding,
                playbackTime: 0, onError: { _ in }
            ),
            EditorTransactionalPositionPad(
                editorStore: store, title: "位置", point: pointBinding,
                commandScope: .canvas, actionName: "位置", onError: { _ in }
            ),
            EditorTransactionalColorInput(
                editorStore: store, title: "颜色", value: colorBinding,
                commandScope: .canvas, actionName: "颜色", onError: { _ in }
            ),
            ZoomFocusMap(
                mediaSession: media, liveInteractionUpdates: store.interactionUpdates,
                outputTime: 0, sourcePixelSize: CGSize(width: 100, height: 100),
                focus: pointBinding
            ),
            EditorTransactionalSliderRow(
                editorStore: store, title: "流彩大小", value: binding, range: 0.5...5.0,
                commandScope: .canvas, format: .multiplier, onError: { _ in }
            ),
            EditorTransactionalKnob(
                editorStore: store, title: "大小", value: binding, range: 0.5...5.0,
                commandScope: .canvas, format: .multiplier, onError: { _ in }
            ),
            EditorCropInspectorView(
                liveInteractionUpdates: store.interactionUpdates,
                sourcePixelSize: CGSize(width: 1920, height: 1050),
                cropDraft: .constant(.full)
            ),
        ]
        for view in views {
            let updates = Mirror(reflecting: view).children
                .first { $0.label == "_liveInteractionUpdates" }?
                .value as? ObservedObject<EditorInteractionUpdates>
            XCTAssertTrue(updates?.wrappedValue === store.interactionUpdates,
                          "\(type(of: view)) 必须订阅 interactionUpdates 才能在拖动期间实时跟手")
        }
    }

    func testFullPreviewRasterNeverDropsBelowRetinaBackingOnSmallPortraitCrop() {
        let points = CGSize(width: 300, height: 533)
        let tinySourceEnvelope = CGSize(width: 148, height: 264)
        let low = CanvasPreviewRasterPolicy.pixelSize(
            points: points,
            displayScale: 2,
            mode: .low,
            fullResolution: tinySourceEnvelope
        )
        let full = CanvasPreviewRasterPolicy.pixelSize(
            points: points,
            displayScale: 2,
            mode: .full,
            fullResolution: tinySourceEnvelope
        )
        XCTAssertGreaterThanOrEqual(full.width, points.width * 2)
        XCTAssertGreaterThanOrEqual(full.height, points.height * 2)
        XCTAssertGreaterThan(full.width, low.width)
        XCTAssertEqual(full.width / full.height, tinySourceEnvelope.width / tinySourceEnvelope.height, accuracy: 0.01)
    }

    func testEditorConsoleHUDCoalescesDuplicateNotificationsDuringSliderDrag() {
        let hud = EditorConsoleHUD.shared
        var changes = 0
        let sub = hud.objectWillChange.sink { changes += 1 }
        hud.show(title: "画布边距", text: "100px")
        let settledCount = changes
        for _ in 0..<20 {
            hud.show(title: "画布边距", text: "100px")
        }
        XCTAssertEqual(changes, settledCount, "相同数值重复刷新不得广播 HUD 重绘")
        hud.release()
        withExtendedLifetime(sub) {}
    }

    func testSliderCoalescerDeliversOnlyLatestSampleOnFlush() {
        let coalescer = EditorDragFrameCoalescer(schedulesDisplayFrames: true)
        let session = EditorDragFrameSession(coalescer: coalescer)
        var delivered: [Double] = []
        for step in 1...10 {
            coalescer.submit(owner: session) { delivered.append(Double(step)) }
        }
        coalescer.flush(owner: session)
        XCTAssertEqual(delivered, [10], "高频拖拽合批后每帧仅提交最新采样值")
    }

    func testHoverPreviewTimeQuantizesSubFrameJitterToFrameGrid() {
        let duration: TimeInterval = 10.0
        let first = EditorPlaybackController.quantizedHoverPreviewTime(1.001, frameRate: 60, duration: duration)
        let second = EditorPlaybackController.quantizedHoverPreviewTime(1.004, frameRate: 60, duration: duration)
        let third = EditorPlaybackController.quantizedHoverPreviewTime(1.020, frameRate: 60, duration: duration)
        XCTAssertEqual(first, second, accuracy: 0.000_001)
        XCTAssertGreaterThan(third, first)
        XCTAssertEqual(EditorPlaybackController.quantizedHoverPreviewTime(10.0, frameRate: 60, duration: duration), 10.0)
        XCTAssertEqual(EditorPlaybackController.quantizedHoverPreviewTime(0.0, frameRate: 60, duration: duration), 0.0)
    }

    func testPreviewPreparedBackgroundCacheReusesBlurredWallpaperAcrossCanvasPaddingChanges() {
        var cache = PreviewPreparedBackgroundCache()
        let wallpaper = CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 5_120, height: 2_880))

        let sizes = [
            CompositionSize(width: 1_920, height: 1_080),
            CompositionSize(width: 1_840, height: 1_080),
            CompositionSize(width: 1_760, height: 1_080),
            CompositionSize(width: 1_680, height: 1_080),
            CompositionSize(width: 1_600, height: 1_080),
        ]
        for size in sizes {
            let scene = FrameBackgroundScene(
                source: .systemImage(absolutePath: "/System/Library/Desktop Pictures/TahoeLight.heic"),
                blurRadius: 17 * (size.height / 1_080)
            )
            let result = cache.image(
                scene: scene,
                canvasSize: size,
                wallpaperSource: wallpaper,
                wallpaperRevision: 1
            )
            XCTAssertNotNil(result)
            XCTAssertEqual(result?.extent.size.width ?? 0, size.width, accuracy: 0.5)
            XCTAssertEqual(result?.extent.size.height ?? 0, size.height, accuracy: 0.5)
        }
        XCTAssertEqual(cache.wallpaperBlurComputeCount, 1)
    }

    func testPatternAndGradientBackgroundParametersAreIndependentAndAnimatedFlagWorks() throws {
        XCTAssertEqual(BackgroundPatternPreset.allCases.count, 6)
        XCTAssertEqual(DynamicBackgroundPreset.gradientCases.count, 9)

        var canvas = CanvasStyle()
        XCTAssertEqual(canvas.patternScale, 1.2, accuracy: 0.000_1)
        XCTAssertEqual(canvas.patternOpacity, 0.8, accuracy: 0.000_1)
        canvas.patternScale = 0.75
        canvas.patternOpacity = 0.40
        canvas.patternAnimated = true
        canvas.patternSpotlightColor = HexColor(rgb24: 0xF4_72_B6)
        canvas.gradientScale = 1.65
        canvas.gradientOpacity = 0.85
        canvas.gradientAnimated = false

        let encoded = try JSONEncoder().encode(canvas)
        let decoded = try JSONDecoder().decode(CanvasStyle.self, from: encoded)
        XCTAssertEqual(decoded.patternScale, 0.75, accuracy: 0.000_1)
        XCTAssertEqual(decoded.patternOpacity, 0.40, accuracy: 0.000_1)
        XCTAssertTrue(decoded.patternAnimated)
        XCTAssertEqual(decoded.patternSpotlightColor, HexColor(rgb24: 0xF4_72_B6))
        XCTAssertEqual(decoded.gradientScale, 1.65, accuracy: 0.000_1)
        XCTAssertEqual(decoded.gradientOpacity, 0.85, accuracy: 0.000_1)
        XCTAssertFalse(decoded.gradientAnimated)

        var cache = PreviewPreparedBackgroundCache()
        let staticPattern = FrameBackgroundScene(
            source: .pattern(.obsidianGrid),
            blurRadius: 0,
            patternScale: 0.75,
            patternOpacity: 0.40,
            patternAnimated: false
        )
        XCTAssertFalse(staticPattern.isAnimated)
        XCTAssertNotNil(cache.image(
            scene: staticPattern,
            canvasSize: CompositionSize(width: 1_280, height: 720),
            wallpaperSource: nil,
            wallpaperRevision: 0
        ))

        let animatedPattern = FrameBackgroundScene(
            source: .pattern(.obsidianGrid),
            blurRadius: 0,
            patternScale: 0.75,
            patternOpacity: 0.40,
            patternAnimated: true
        )
        XCTAssertTrue(animatedPattern.isAnimated)
        XCTAssertNil(cache.image(
            scene: animatedPattern,
            canvasSize: CompositionSize(width: 1_280, height: 720),
            wallpaperSource: nil,
            wallpaperRevision: 0
        ))

        let staticGradient = FrameBackgroundScene(
            source: .dynamicFlow(.auroraFluid),
            blurRadius: 0,
            gradientScale: 1.65,
            gradientOpacity: 0.85,
            gradientAnimated: false
        )
        XCTAssertFalse(staticGradient.isAnimated)
        XCTAssertNotNil(cache.image(
            scene: staticGradient,
            canvasSize: CompositionSize(width: 1_280, height: 720),
            wallpaperSource: nil,
            wallpaperRevision: 0
        ))

        let canvasRect = CGRect(x: 0, y: 0, width: 120, height: 80)
        let animatedGradientScene = FrameBackgroundScene(
            source: .dynamicFlow(.auroraFluid),
            blurRadius: 0,
            gradientScale: 1.0,
            gradientOpacity: 1.0,
            gradientAnimated: true
        )
        let g0 = SharedFrameRenderer.backgroundImage(
            scene: animatedGradientScene,
            canvasRect: canvasRect,
            wallpaperSource: nil,
            time: 0
        )
        let g1 = SharedFrameRenderer.backgroundImage(
            scene: animatedGradientScene,
            canvasRect: canvasRect,
            wallpaperSource: nil,
            time: 0.8
        )
        XCTAssertGreaterThan(meanPixelDifference(between: g0, and: g1, extent: canvasRect), 0.005)
        let staticG0 = SharedFrameRenderer.backgroundImage(
            scene: staticGradient,
            canvasRect: canvasRect,
            wallpaperSource: nil,
            time: 0
        )
        let staticG1 = SharedFrameRenderer.backgroundImage(
            scene: staticGradient,
            canvasRect: canvasRect,
            wallpaperSource: nil,
            time: 0.8
        )
        XCTAssertEqual(meanPixelDifference(between: staticG0, and: staticG1, extent: canvasRect), 0, accuracy: 0.000_1)

        let defaultPattern = SharedFrameRenderer.backgroundImage(
            scene: animatedPattern,
            canvasRect: canvasRect,
            wallpaperSource: nil,
            time: 0
        )
        var customSpotlightScene = animatedPattern
        customSpotlightScene.patternSpotlightColor = HexColor(rgb24: 0xF4_72_B6)
        let customPattern = SharedFrameRenderer.backgroundImage(
            scene: customSpotlightScene,
            canvasRect: canvasRect,
            wallpaperSource: nil,
            time: 0
        )
        XCTAssertGreaterThan(meanPixelDifference(between: defaultPattern, and: customPattern, extent: canvasRect), 0.005)
    }

    func testPatternCoverageRemainsConsistentBetweenLowAndFullRasterResolutions() {
        for preset in [BackgroundPatternPreset.engineeringWhiteGrid, .architecturalDots] {
            let lowRect = CGRect(x: 0, y: 0, width: 600, height: 600)
            let fullRect = CGRect(x: 0, y: 0, width: 1_800, height: 1_800)
            let scene = FrameBackgroundScene(
                source: .pattern(preset),
                blurRadius: 0,
                patternScale: CanvasStyle.defaultPatternScale,
                patternOpacity: CanvasStyle.defaultPatternOpacity,
                patternAnimated: false
            )
            let lowImage = SharedFrameRenderer.backgroundImage(scene: scene, canvasRect: lowRect, wallpaperSource: nil, time: 0)
            let fullImage = SharedFrameRenderer.backgroundImage(scene: scene, canvasRect: fullRect, wallpaperSource: nil, time: 0)
            // 将全清画布与低清画布均下采样至相同 600×600 视口尺度比较平均亮度差，
            // 若线宽/点半径随分辨率等比缩放，两者整幅纹理覆盖度应接近，不得骤减变淡。
            let scaledFull = fullImage.applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: lowRect.width / fullRect.width,
                kCIInputAspectRatioKey: 1.0,
            ])
            let white = CIImage(color: CIColor(red: 0.975, green: 0.975, blue: 0.975)).cropped(to: lowRect)
            let lowContrast = meanPixelDifference(between: lowImage, and: white, extent: lowRect)
            let fullContrast = meanPixelDifference(between: scaledFull, and: white, extent: lowRect)
            XCTAssertGreaterThan(fullContrast, lowContrast * 0.70, "\(preset.rawValue) 全清分辨率下纹理覆盖骤淡")
        }
    }

    private func meanPixelDifference(between lhs: CIImage, and rhs: CIImage, extent: CGRect) -> Double {
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let width = Int(extent.width)
        let height = Int(extent.height)
        var leftBytes = [UInt8](repeating: 0, count: width * height * 4)
        var rightBytes = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        context.render(lhs, toBitmap: &leftBytes, rowBytes: width * 4, bounds: extent, format: .RGBA8, colorSpace: colorSpace)
        context.render(rhs, toBitmap: &rightBytes, rowBytes: width * 4, bounds: extent, format: .RGBA8, colorSpace: colorSpace)
        let total = zip(leftBytes, rightBytes).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return Double(total) / Double(leftBytes.count * 255)
    }
}
