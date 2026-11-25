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
        var quitNotice: String?
        let errorUpdates = PassthroughSubject<String?, Never>()
        let actions = EditorHostActions(persistenceStatus: .clean, errorMessage: nil,
            persistenceStatusUpdates: Empty().eraseToAnyPublisher(),
            errorMessageUpdates: errorUpdates.eraseToAnyPublisher(),
            openProject: {}, deleteProject: {}, chooseWallpaper: { nil },
            setError: { quitNotice = $0; errorUpdates.send($0) })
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
        XCTAssertTrue(quitNotice?.contains("正在导出") == true)
        XCTAssertTrue(exporter.isExporting, "退出请求必须保留进行中的导出任务")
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
        XCTAssertNotNil(window.attachedSheet, "导出完成后结果必须留在导出弹窗内展示，不得静默关闭弹窗")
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
        if let artifactDirectory = ProcessInfo.processInfo.environment["MACFLOW_BATCH2B_ARTIFACTS"],
           let view = window.contentView,
           let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            EditorMenuBridge.shared.exportRequest.send()
            try await Task.sleep(for: .milliseconds(100))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(
                to: URL(fileURLWithPath: artifactDirectory).appendingPathComponent("export-workbench.png"))
            if ProcessInfo.processInfo.environment["MACFLOW_BATCH2B_UI_WAIT"] == "1" {
                try await Task.sleep(for: .seconds(45))
            }
        }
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
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 680),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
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
}
