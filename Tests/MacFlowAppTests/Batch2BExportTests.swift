import AppKit
import AVFoundation
import CoreImage
import Combine
import SwiftUI
import RecorderCore
import XCTest
@testable import MacFlowApp

@MainActor
final class Batch2BExportTests: XCTestCase {
    func testBackgroundExportAllowsEditingCancelAndImmediateRetryAfterCleanup() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("batch2b-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source.mp4")
        try await makeVideo(at: source)
        var project = RecorderProject(capture: CaptureConfiguration(captureFrameRate: .fps30,
            recordsSystemAudio: false))
        project.media = ProjectMediaManifest(screen: ProjectMediaReference(relativePath: "source.mp4"))
        project.canvas.padding = 0
        project.canvas.shadowStrength = 0
        let document = ProjectDocument(project: project)
        let store = EditorStore(document: document)
        let media = EditorMediaSession()
        await media.prepare(EditorMediaRequest(editorSessionID: store.sessionID,
            sourceURL: source, cameraURL: nil, microphoneURL: nil,
            sourceSequence: project.timeline.sourceSequence, mediaManifest: project.media, pointerEvents: []))
        let prepared = try XCTUnwrap(media.prepared, media.errorMessage ?? "素材准备失败")
        let output = folder.appendingPathComponent("result.mp4")
        let range = try XCTUnwrap(MediaTimeRange(start: 0, duration: 0.5))
        let request = try EditorExportRequestBuilder.make(editorSessionID: store.sessionID,
            mediaGeneration: prepared.generation, project: project, preparedMedia: prepared,
            wallpaperURL: nil, outputURL: output, outputRange: range)
        let exporter = VideoExporter()
        exporter.export(request: request)
        XCTAssertTrue(exporter.isExporting)
        // 后台导出快照不可变：进行中编辑项目不影响本次导出输入。
        var canvas = store.project.canvas
        canvas.cornerRadius = 88
        try store.replaceCanvas(with: canvas)
        XCTAssertEqual(store.project.canvas.cornerRadius, 88)
        XCTAssertNotEqual(request.project.canvas.cornerRadius, 88)
        exporter.cancelExport()
        XCTAssertEqual(exporter.status.stage, .cancelling)
        try await waitForExport(exporter)
        XCTAssertTrue(exporter.wasCancelled)
        XCTAssertNil(exporter.lastExportURL)
        XCTAssertNil(exporter.errorMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["source.mp4"])

        exporter.export(request: request)
        XCTAssertTrue(exporter.isExporting)
        XCTAssertFalse(exporter.wasCancelled)
        try await waitForExport(exporter)
        XCTAssertNil(exporter.errorMessage)
        XCTAssertEqual(exporter.lastExportURL, output)
        XCTAssertEqual(exporter.exportProgress, 1)
        XCTAssertGreaterThan(exporter.lastExportFileSize ?? 0, 0)
        let result = AVURLAsset(url: output)
        let duration = try await result.load(.duration)
        XCTAssertEqual(duration.seconds, 0.5, accuracy: 0.04)
        let frame = try await AVAssetImageGenerator(asset: result).image(at: .zero).image
        XCTAssertGreaterThan(frame.width, 0)
        let tracks = try await result.loadTracks(withMediaType: .video)
        let fps = try await XCTUnwrap(tracks.first).load(.nominalFrameRate)
        XCTAssertEqual(fps, 30, accuracy: 0.1)
        print("Batch2B 真实导出: 时长=\(duration.seconds)s, fps=\(fps), 尺寸=\(frame.width)x\(frame.height), 字节=\(exporter.lastExportFileSize ?? 0)")
        exporter.resetResultForNewExportSelection()
        XCTAssertNil(exporter.lastExportURL)
        XCTAssertFalse(exporter.wasCancelled)
        XCTAssertNil(NSApplication.shared.modalWindow)
    }

    func testExportModalSheetCenteringAndQuitNoticeOnDesktopEditorWindow() async throws {
        try DesktopUITestGate.requireDesktopWindowServer()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("batch2b-desktop-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source.mp4")
        try await makeVideo(at: source)
        var project = RecorderProject(capture: CaptureConfiguration(captureFrameRate: .fps30,
            recordsSystemAudio: false))
        project.media = ProjectMediaManifest(screen: ProjectMediaReference(relativePath: "source.mp4"))
        project.canvas.padding = 0
        project.canvas.shadowStrength = 0
        let document = ProjectDocument(project: project)
        let store = EditorStore(document: document)
        let media = EditorMediaSession()
        await media.prepare(EditorMediaRequest(editorSessionID: store.sessionID,
            sourceURL: source, cameraURL: nil, microphoneURL: nil,
            sourceSequence: project.timeline.sourceSequence, mediaManifest: project.media, pointerEvents: []))
        let prepared = try XCTUnwrap(media.prepared, media.errorMessage ?? "素材准备失败")
        let output = folder.appendingPathComponent("result.mp4")
        let range = try XCTUnwrap(MediaTimeRange(start: 0, duration: 0.5))
        let request = try EditorExportRequestBuilder.make(editorSessionID: store.sessionID,
            mediaGeneration: prepared.generation, project: project, preparedMedia: prepared,
            wallpaperURL: nil, outputURL: output, outputRange: range)
        let exporter = VideoExporter()
        var quitNotice: AppProblem?
        let problemUpdates = PassthroughSubject<AppProblem?, Never>()
        let actions = EditorHostActions(persistenceStatus: .clean, lastProblem: nil,
            persistenceStatusUpdates: Empty().eraseToAnyPublisher(),
            problemUpdates: problemUpdates.eraseToAnyPublisher(),
            openProject: {}, deleteProject: {}, chooseWallpaper: { nil },
            setProblem: { quitNotice = $0; problemUpdates.send($0) })
        let context = EditorSessionContext(id: store.sessionID, document: document,
            media: EditorSessionMediaInputs(sourceURL: source, cameraURL: nil, microphoneURL: nil, pointerEvents: []),
            exporter: exporter, hostActions: actions, projectAssetTransfer: EditorProjectAssetTransfer(session: nil),
            mediaPreparation: { try await TimelinePreviewCompositionLoader.prepare(request: $0) },
            wallpaperURLResolver: { _ in nil }, projectAssetURLResolver: { _ in nil })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1_280, height: 900),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Batch 2B 交互验收"
        window.contentView = NSHostingView(rootView: EditorView(context: context))
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil; window.close() }
        try await Task.sleep(for: .milliseconds(150))
        EditorMenuBridge.shared.exportRequest.send()
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        let sheet = try XCTUnwrap(window.attachedSheet, "导出配置必须居中挂载在窗口模态 sheet，不能歪在右上角")
        XCTAssertEqual(sheet.frame.midX, window.frame.midX, accuracy: 2, "导出弹窗必须在编辑器窗口内水平居中")
        exporter.export(request: request)
        XCTAssertTrue(exporter.isExporting)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNotNil(window.attachedSheet, "点击导出后导出面板必须保持打开以在弹窗内展示进度")
        EditorMenuBridge.shared.quitRequest.send()
        XCTAssertTrue(quitNotice?.message.contains("正在导出") == true)
        XCTAssertTrue(exporter.isExporting, "退出请求必须保留进行中的导出任务")
        exporter.cancelExport()
        try await waitForExport(exporter)
    }

    func testPausedGeneratorActuallyLimitsDecodedDimensions() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("batch2b-size-\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try await makeVideo(at: url)
        let request = PausedPreviewFrameRequest(AVURLAsset(url: url), maximumSize: CGSize(width: 160, height: 160))
        let image = try await request.image(at: .zero)
        XCTAssertEqual(image.width, 160)
        XCTAssertEqual(image.height, 90)
    }

    func testExportWorkbenchFitsFrameRateWithoutClippingAndShowsInModalProgressAndResult() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("batch2b-ui-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source.mp4")
        try await makeVideo(at: source)
        var project = RecorderProject(capture: CaptureConfiguration(captureFrameRate: .fps30, recordsSystemAudio: false))
        project.media = ProjectMediaManifest(screen: ProjectMediaReference(relativePath: "source.mp4"))
        project.canvas.padding = 0
        project.canvas.shadowStrength = 0
        let document = ProjectDocument(project: project)
        let store = EditorStore(document: document)
        let media = EditorMediaSession()
        await media.prepare(EditorMediaRequest(editorSessionID: store.sessionID,
            sourceURL: source, cameraURL: nil, microphoneURL: nil,
            sourceSequence: project.timeline.sourceSequence, mediaManifest: project.media, pointerEvents: []))
        let prepared = try XCTUnwrap(media.prepared, media.errorMessage ?? "素材准备失败")
        let exporter = VideoExporter()
        let playback = EditorPlaybackController()
        let workbench = ExportWorkbench(
            wallpaperURLResolver: { _ in nil },
            projectAssetURLResolver: { _ in nil },
            projectDisplayName: "导出弹窗验收",
            exportScope: .fullProject,
            onClose: {},
            exporter: exporter,
            editorStore: store,
            mediaSession: media,
            playbackController: playback
        )
        let hosting = NSHostingView(rootView: workbench)
        _ = NSApplication.shared
        let window = OffscreenUITestWindow(size: CGSize(width: 820, height: 680))
        window.contentView = hosting
        window.orderBack(nil)
        defer { window.contentView = nil; window.close() }
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))

        let scrollViews = collectSubviews(ofType: NSScrollView.self, in: hosting)
        let leftScroll = try XCTUnwrap(scrollViews.first, "未找到导出左侧配置 ScrollView")
        let docHeight = leftScroll.documentView?.bounds.height ?? 0
        let clipHeight = leftScroll.contentView.bounds.height
        XCTAssertGreaterThan(docHeight, 0)
        XCTAssertLessThanOrEqual(docHeight, clipHeight + 1, "左侧配置内容高度(\(docHeight))超过可视区高度(\(clipHeight))，会导致底部帧率被裁切")
        XCTAssertFalse(workbench.showsExportStatusRegion)
        XCTAssertNil(workbench.completedExportURL)

        let output = folder.appendingPathComponent("in-sheet.mp4")
        let request = try EditorExportRequestBuilder.make(
            editorSessionID: store.sessionID,
            mediaGeneration: prepared.generation,
            project: store.project,
            preparedMedia: prepared,
            wallpaperURL: nil,
            outputURL: output,
            outputRange: MediaTimeRange(start: 0, duration: 0.4)
        )
        exporter.export(request: request)
        hosting.layoutSubtreeIfNeeded()
        XCTAssertTrue(workbench.showsExportStatusRegion, "导出中必须在弹窗内展示进度区域")
        XCTAssertNil(workbench.completedExportURL)

        exporter.cancelExport()
        try await waitForExport(exporter)
        hosting.layoutSubtreeIfNeeded()
        XCTAssertTrue(exporter.wasCancelled)
        XCTAssertTrue(workbench.showsExportStatusRegion, "取消导出后必须在弹窗内展示取消状态供重试")
        XCTAssertNil(workbench.completedExportURL)

        exporter.export(request: request)
        try await waitForExport(exporter)
        hosting.layoutSubtreeIfNeeded()
        XCTAssertFalse(workbench.showsExportStatusRegion)
        XCTAssertEqual(workbench.completedExportURL, output, "导出完成后必须在弹窗内展示结果及完成操作")
    }

    func testExportFileNameEditingDoesNotJitterLayoutAndCommitsOnBlur() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("batch2b-rename-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source.mp4")
        try await makeVideo(at: source)
        var project = RecorderProject(capture: CaptureConfiguration(captureFrameRate: .fps30, recordsSystemAudio: false))
        project.media = ProjectMediaManifest(screen: ProjectMediaReference(relativePath: "source.mp4"))
        project.canvas.padding = 0
        project.canvas.shadowStrength = 0
        let document = ProjectDocument(project: project)
        let store = EditorStore(document: document)
        let media = EditorMediaSession()
        await media.prepare(EditorMediaRequest(editorSessionID: store.sessionID,
            sourceURL: source, cameraURL: nil, microphoneURL: nil,
            sourceSequence: project.timeline.sourceSequence, mediaManifest: project.media, pointerEvents: []))
        _ = try XCTUnwrap(media.prepared)
        let exporter = VideoExporter()
        let playback = EditorPlaybackController()
        let workbench = ExportWorkbench(
            wallpaperURLResolver: { _ in nil },
            projectAssetURLResolver: { _ in nil },
            projectDisplayName: "Antigravity - 2026-11-25 17-54-45-1920x1050-60fps-long-name",
            exportScope: .fullProject,
            onClose: {},
            exporter: exporter,
            editorStore: store,
            mediaSession: media,
            playbackController: playback
        )
        let hosting = NSHostingView(rootView: workbench)
        _ = NSApplication.shared
        let window = OffscreenUITestWindow(size: CGSize(width: 820, height: 680))
        window.contentView = hosting
        window.makeKey()
        window.orderBack(nil)
        defer { window.contentView = nil; window.close() }
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))

        let leftScroll = try XCTUnwrap(collectSubviews(ofType: NSScrollView.self, in: hosting).first)
        let docView = try XCTUnwrap(leftScroll.documentView)
        let initialSize = docView.frame.size
        let anchorView = try XCTUnwrap(collectSubviews(ofType: EditorTextInputAnchorView.self, in: hosting).first)
        let initialAnchorFrame = anchorView.convert(anchorView.bounds, to: nil)

        func sendMouseClick(at point: NSPoint) {
            for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(
                    with: type,
                    location: point,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: 1,
                    pressure: 1
                ) {
                    NSApp.sendEvent(event)
                }
            }
        }

        let clickPoint = NSPoint(x: initialAnchorFrame.midX, y: initialAnchorFrame.midY)
        sendMouseClick(at: clickPoint)
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))

        let fieldEditor = try XCTUnwrap(window.firstResponder as? NSTextView, "点击文件名后必须直接聚焦为可编辑输入框")
        XCTAssertTrue(fieldEditor.isEditable)
        XCTAssertEqual(docView.frame.width, initialSize.width, accuracy: 0.5, "进入编辑态后左栏宽度不得抖动")
        XCTAssertEqual(docView.frame.height, initialSize.height, accuracy: 0.5, "进入编辑态后左栏高度不得抖动")
        let editingAnchorFrame = anchorView.convert(anchorView.bounds, to: nil)
        XCTAssertEqual(editingAnchorFrame.origin.y, initialAnchorFrame.origin.y, accuracy: 0.5)
        XCTAssertEqual(editingAnchorFrame.height, initialAnchorFrame.height, accuracy: 0.5)

        fieldEditor.selectAll(nil)
        fieldEditor.insertText("失焦自动保存名称", replacementRange: NSRange(location: 0, length: fieldEditor.string.utf16.count))
        try await Task.sleep(for: .milliseconds(50))

        sendMouseClick(at: NSPoint(x: 20, y: 20))
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))

        XCTAssertFalse((window.firstResponder as? NSTextView)?.isEditable == true, "点击外部区域后必须退出输入焦点")
        XCTAssertEqual(docView.frame.height, initialSize.height, accuracy: 0.5)

        sendMouseClick(at: clickPoint)
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))
        let reopenedEditor = try XCTUnwrap(window.firstResponder as? NSTextView)
        XCTAssertEqual(reopenedEditor.string, "失焦自动保存名称", "失焦后必须已自动保存修改后的文件名")
    }

    private func collectSubviews<T: NSView>(ofType type: T.Type, in view: NSView) -> [T] {
        var matches: [T] = []
        if let match = view as? T { matches.append(match) }
        for subview in view.subviews {
            matches.append(contentsOf: collectSubviews(ofType: type, in: subview))
        }
        return matches
    }

    private func waitForExport(_ exporter: VideoExporter) async throws {
        for _ in 0..<800 {
            if !exporter.isExporting { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        exporter.cancelExport()
        XCTFail("导出在 20 秒内未退出：\(exporter.status.title)")
    }

    private func makeVideo(at url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let context = CIContext()
        for frame in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
            var pixelBuffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA,
                [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &pixelBuffer)
            let buffer = try XCTUnwrap(pixelBuffer)
            context.render(CIImage(color: CIColor(red: CGFloat(frame) / 30, green: 0.3, blue: 0.8)), to: buffer)
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
    }

    func testCompletedRecordingQuickExportWritesDirectlyWithoutOpeningEditor() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("quick-export-\(UUID())")
        let packageURL = folder.appendingPathComponent("take.macflowproject", isDirectory: true)
        let exportDir = folder.appendingPathComponent("exports", isDirectory: true)
        let session = RecordingSession(packageURL: packageURL)
        try FileManager.default.createDirectory(
            at: session.screenRecordingURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let source = session.screenRecordingURL
        try await makeVideo(at: source)

        let model = AppModel()
        var project = RecorderProject(capture: CaptureConfiguration(captureFrameRate: .fps30,
            recordsSystemAudio: false))
        project.title = "快捷直出测试"
        project.media = ProjectMediaManifest(screen: ProjectMediaReference(relativePath: "media/screen-0001.mp4"))
        project.canvas.padding = 0
        project.canvas.shadowStrength = 0
        model.workspace.activate(session: session, isSaved: false)
        model.project = project
        model.recordingURL = source
        model.phase = .recordingComplete
        model.completedRecordingExportDirectoryProvider = { exportDir }

        model.exportCompletedRecording()
        for _ in 0..<200 where model.isPreparingCompletedRecordingExport {
            try await Task.sleep(for: .milliseconds(15))
        }
        try await waitForExport(model.exporter)

        XCTAssertEqual(model.phase, .recordingComplete, "直出导出全程不得跳转到编辑器")
        let exportedURL = try XCTUnwrap(model.exporter.lastExportURL, model.lastProblem?.message ?? model.exporter.errorMessage ?? "未产出导出文件")
        XCTAssertEqual(exportedURL.deletingLastPathComponent().standardizedFileURL, exportDir.standardizedFileURL)
        XCTAssertTrue(exportedURL.lastPathComponent.hasPrefix("快捷直出测试"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: exportedURL.path))
        XCTAssertFalse(model.isExportingCompletedRecording)
    }

    func testCompletedRecordingQuickExportCancelsCleanlyDuringPreparation() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("quick-export-cancel-\(UUID())")
        let packageURL = folder.appendingPathComponent("take.macflowproject", isDirectory: true)
        let session = RecordingSession(packageURL: packageURL)
        try FileManager.default.createDirectory(
            at: session.screenRecordingURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: folder) }

        let source = session.screenRecordingURL
        try await makeVideo(at: source)

        let model = AppModel()
        var project = RecorderProject(capture: CaptureConfiguration(captureFrameRate: .fps30,
            recordsSystemAudio: false))
        project.media = ProjectMediaManifest(screen: ProjectMediaReference(relativePath: "media/screen-0001.mp4"))
        model.workspace.activate(session: session, isSaved: false)
        model.project = project
        model.recordingURL = source
        model.phase = .recordingComplete
        model.completedRecordingMediaPreparation = { _ in
            try await Task.sleep(for: .seconds(10))
            throw CancellationError()
        }

        model.exportCompletedRecording()
        XCTAssertTrue(model.isExportingCompletedRecording)
        model.cancelCompletedRecordingExport()
        try await Task.sleep(for: .milliseconds(30))

        XCTAssertFalse(model.isExportingCompletedRecording)
        XCTAssertFalse(model.isPreparingCompletedRecordingExport)
        XCTAssertEqual(model.phase, .recordingComplete)
        XCTAssertNil(model.exporter.lastExportURL)
        XCTAssertNil(model.lastProblem)
    }

    func testQuitAbortExportDuringCompletedRecordingExportWaitsForCleanupThenPermitsTermination() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("quick-export-quit-\(UUID())")
        let savedProjectsFolder = folder.appendingPathComponent("saved-projects", isDirectory: true)
        let packageURL = folder.appendingPathComponent("take.macflowproject", isDirectory: true)
        let exportDir = folder.appendingPathComponent("exports", isDirectory: true)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "cn.laogou.macflow"))
        let isolatedKeys = [
            ProjectStore.projectsFolderDefaultsKey,
            "cn.laogou.macflow.recent-project-paths",
            "editor-last-used-style-v1",
        ]
        let previousDefaults = isolatedKeys.map { defaults.object(forKey: $0) }
        try FileManager.default.createDirectory(at: savedProjectsFolder, withIntermediateDirectories: true)
        defaults.set(savedProjectsFolder.path, forKey: ProjectStore.projectsFolderDefaultsKey)
        defer {
            for (key, value) in zip(isolatedKeys, previousDefaults) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            try? FileManager.default.removeItem(at: folder)
        }

        let session = RecordingSession(packageURL: packageURL)
        try FileManager.default.createDirectory(
            at: session.screenRecordingURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)

        let source = session.screenRecordingURL
        try await makeVideo(at: source)

        let model = AppModel()
        var project = RecorderProject(capture: CaptureConfiguration(captureFrameRate: .fps30,
            recordsSystemAudio: false))
        project.media = ProjectMediaManifest(screen: ProjectMediaReference(relativePath: "media/screen-0001.mp4"))
        model.workspace.activate(session: session, isSaved: false)
        model.project = project
        model.recordingURL = source
        model.phase = .recordingComplete
        model.completedRecordingExportDirectoryProvider = { exportDir }

        let panel = NSPanel(contentRect: NSRect(x: -10_000, y: -10_000, width: 100, height: 50),
            styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.orderFront(nil)
        defer {
            AppDialogPresenter.testingResponseHandler = nil
            panel.close()
        }
        AppDialogPresenter.testingResponseHandler = { dialog, _ in
            XCTAssertTrue(dialog.actions.contains(where: { $0.id == "abort-export" }))
            return .init(actionID: "abort-export")
        }

        model.exportCompletedRecording()
        for _ in 0..<200 {
            if model.exporter.isExporting { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(model.exporter.isExporting)

        let shouldTerminate = await model.prepareForApplicationTermination(relativeTo: panel)
        XCTAssertTrue(shouldTerminate)
        XCTAssertFalse(model.isExportingCompletedRecording)
        XCTAssertFalse(model.exporter.isExporting)
        XCTAssertTrue(model.exporter.wasCancelled)

        let persisted = await model.confirmCompletedRecordingForTermination(relativeTo: panel)
        XCTAssertTrue(persisted, "取消导出并退出后，持久化屏障必须放行应用退出")
    }

    func testQuickExportCancelThenImmediateRestartPreservesNewPreparationState() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("quick-export-race-\(UUID())")
        let packageURL = folder.appendingPathComponent("take.macflowproject", isDirectory: true)
        let session = RecordingSession(packageURL: packageURL)
        try FileManager.default.createDirectory(
            at: session.screenRecordingURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: folder) }

        let source = session.screenRecordingURL
        try await makeVideo(at: source)

        let model = AppModel()
        var project = RecorderProject(capture: CaptureConfiguration(captureFrameRate: .fps30,
            recordsSystemAudio: false))
        project.media = ProjectMediaManifest(screen: ProjectMediaReference(relativePath: "media/screen-0001.mp4"))
        model.workspace.activate(session: session, isSaved: false)
        model.project = project
        model.recordingURL = source
        model.phase = .recordingComplete
        var attempt = 0
        model.completedRecordingMediaPreparation = { _ in
            attempt += 1
            if attempt == 1 {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(20))
                }
                throw CancellationError()
            }
            try await Task.sleep(for: .seconds(10))
            throw CancellationError()
        }

        model.exportCompletedRecording()
        model.cancelCompletedRecordingExport()
        model.exportCompletedRecording()
        try await Task.sleep(for: .milliseconds(50))

        XCTAssertTrue(model.isPreparingCompletedRecordingExport, "旧准备任务取消收尾不得清掉新一次导出准备的状态")
        XCTAssertTrue(model.isExportingCompletedRecording)
        await model.cancelCompletedRecordingExportAndWait()
        XCTAssertFalse(model.isExportingCompletedRecording)
    }

    func testCompletedRecordingExportPreparationFailureDoesNotPolluteQuitWarning() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("quick-export-err-\(UUID())")
        let packageURL = folder.appendingPathComponent("take.macflowproject", isDirectory: true)
        let session = RecordingSession(packageURL: packageURL)
        try FileManager.default.createDirectory(
            at: session.screenRecordingURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: folder) }

        let source = session.screenRecordingURL
        try await makeVideo(at: source)

        let model = AppModel()
        var project = RecorderProject(capture: CaptureConfiguration(captureFrameRate: .fps30, recordsSystemAudio: false))
        project.media = ProjectMediaManifest(screen: ProjectMediaReference(relativePath: "media/screen-0001.mp4"))
        model.workspace.activate(session: session, isSaved: false)
        model.project = project
        model.recordingURL = source
        model.phase = .recordingComplete
        model.completedRecordingMediaPreparation = { _ in
            throw VideoExporterError.exportFailed("准备测试失败")
        }

        model.exportCompletedRecording()
        try await Task.sleep(for: .milliseconds(50))

        XCTAssertNotNil(model.completedRecordingExportError)
        XCTAssertNil(model.lastProblem, "完成卡导出准备期错误不得污染录制保存退出拦截提示")
        let canQuit = await model.prepareForApplicationTermination(relativeTo: nil)
        XCTAssertTrue(canQuit)
    }
}
