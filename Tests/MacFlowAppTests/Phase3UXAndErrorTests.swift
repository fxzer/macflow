import AppKit
import RecorderCore
import XCTest
@testable import MacFlowApp

@MainActor
final class Phase3UXAndErrorTests: XCTestCase {
    func testAppProblemClassifiesDomainErrorsWithoutStringMatching() {
        let folderProblem = AppProblem.from(ProjectFolderError.unavailable(URL(fileURLWithPath: "/tmp/Missing")))
        XCTAssertEqual(folderProblem.kind, .projectFolderUnavailable)
        XCTAssertEqual(folderProblem.recovery, .projectFolder)
        XCTAssertEqual(folderProblem.severity, .blocking)
        XCTAssertFalse(folderProblem.isPermissionRelated)

        let cameraProblem = AppProblem.from(CameraRecorderError.permissionDenied("摄像头"))
        XCTAssertEqual(cameraProblem.kind, .cameraPermissionDenied)
        XCTAssertEqual(cameraProblem.recovery, .camera)
        XCTAssertTrue(cameraProblem.isPermissionRelated)

        let iosProblem = AppProblem.from(CameraRecorderError.permissionDenied("iPhone/iPad 屏幕"))
        XCTAssertEqual(iosProblem.kind, .iosDevicePermissionDenied)
        XCTAssertEqual(iosProblem.recovery, .none)
        XCTAssertTrue(iosProblem.isPermissionRelated)

        let micProblem = AppProblem.from(MicrophoneRecorderError.permissionDenied)
        XCTAssertEqual(micProblem.kind, .microphonePermissionDenied)
        XCTAssertEqual(micProblem.recovery, .microphone)
        XCTAssertTrue(micProblem.isPermissionRelated)

        let screenProblem = AppProblem.from(ScreenRecorderError.permissionDenied)
        XCTAssertEqual(screenProblem.kind, .screenRecordingPermissionDenied)
        XCTAssertEqual(screenProblem.recovery, .screenRecording)
        XCTAssertTrue(screenProblem.isPermissionRelated)

        let occupied = AppProblem.from(EditorClipPasteError.occupiedLane)
        XCTAssertEqual(occupied.kind, .editorPasteOccupiedLane)
        XCTAssertEqual(occupied.severity, .info)
        XCTAssertEqual(occupied.title, appLocalized("这里已有片段"))

        let shortSpace = AppProblem.from(EditorClipPasteError.insufficientSpace)
        XCTAssertEqual(shortSpace.kind, .editorPasteInsufficientSpace)
        XCTAssertEqual(shortSpace.severity, .info)
        XCTAssertEqual(shortSpace.title, appLocalized("剩余空间不够"))
    }

    func testSetupInfoProblemRoutesToTransientNoticeWithoutBlockingDialog() {
        let model = AppModel()
        XCTAssertEqual(model.phase, .setup)
        model.reportProblem(.info(appLocalized("请先选择显示器、窗口、区域或设备。")))

        XCTAssertNil(model.lastProblem, "非阻断轻提示不应触发模态弹窗")
        let notice = model.consumePendingTransientRecorderNotice()
        XCTAssertEqual(notice?.title, appLocalized("请先选择显示器、窗口、区域或设备。"))
        XCTAssertTrue(notice?.allowsRecordingPhase == true)
    }

    func testProjectPackageDisposalMoveAndRestoreRoundTrip() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("macflow-trash-roundtrip-\(UUID().uuidString)", isDirectory: true)
        let packageURL = root.appendingPathComponent("DemoTake.macflowproject", isDirectory: true)
        try FileManager.default.createDirectory(at: packageURL, withIntermediateDirectories: true)
        let projectFile = packageURL.appendingPathComponent("project.json")
        try Data("{\"version\":1}".utf8).write(to: projectFile)

        let trashedURL = try await ProjectPackageDisposal.moveToTrash(packageURL)
        let unwrappedTrash = try XCTUnwrap(trashedURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: packageURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unwrappedTrash.path))

        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: unwrappedTrash)
        }

        try await ProjectPackageDisposal.restoreFromTrash(trashedURL: unwrappedTrash, to: packageURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: unwrappedTrash.path))
    }

    func testUndoableDiscardNoticeUsesLongerDisplayWindow() {
        var didUndo = false
        let notice = RecorderTransientNotice.recordingDiscarded { didUndo = true }
        XCTAssertNotNil(notice.action)
        XCTAssertEqual(notice.action?.title, appLocalized("撤销"))
        XCTAssertEqual(RecorderTransientNoticePlacement.undoableDisplayDuration, 5.5, accuracy: 0.001)
        notice.action?.handler()
        XCTAssertTrue(didUndo)
    }

    func testVerticallyCenteredTextFieldCellCentersLineHeight() {
        let cell = VerticallyCenteredTextFieldCell(textCell: "32")
        cell.font = NSFont.monospacedDigitSystemFont(ofSize: 11.05, weight: .semibold)
        let bounds = NSRect(x: 0, y: 0, width: 42, height: 22)
        let titleRect = cell.titleRect(forBounds: bounds)
        let editorRect = cell.drawingRect(forBounds: bounds)
        let lineHeight = NSLayoutManager().defaultLineHeight(for: cell.font!)
        XCTAssertEqual(titleRect.height, editorRect.height, accuracy: 0.01)
        XCTAssertEqual(titleRect.midY, bounds.midY, accuracy: 1.0)
        XCTAssertEqual(titleRect.height, lineHeight, accuracy: 0.01)
    }

    func testRecordingPerformanceMonitorUsesClockProcessCPUTimeAndFootprint() throws {
        let monitor = RecordingPerformanceMonitor(volumeURL: FileManager.default.temporaryDirectory)
        let first = try XCTUnwrap(monitor.sample())
        XCTAssertGreaterThan(first.processResidentBytes, 0)

        var accumulator: UInt64 = 0
        let end = ContinuousClock.now.advanced(by: .milliseconds(80))
        while ContinuousClock.now < end {
            accumulator &+= 1
        }
        XCTAssertGreaterThan(accumulator, 0)

        let second = try XCTUnwrap(monitor.sample())
        // Single-core busy loop should report near 100% (~60-130%), never ~2% under Mach-tick bug.
        XCTAssertGreaterThan(second.processCPUPercent, 40)
        XCTAssertGreaterThan(second.processResidentBytes, 0)
    }

    func testExportEstimateCapsToSourceBitrateUpperBound() throws {
        var project = RecorderProject(capture: CaptureConfiguration(captureFrameRate: .fps60, recordsSystemAudio: false))
        project.exportSettings.resolution = .source
        project.exportSettings.frameRate = .fps60
        let mediaPlan = try ProjectTimelineMediaPlan(
            project: project,
            primaryVideoRange: try XCTUnwrap(MediaTimeRange(start: 0, duration: 46.8))
        )
        let bounded = try XCTUnwrap(EditorExportEstimate.make(
            mediaPlan: mediaPlan,
            sourceDisplaySize: CGSize(width: 3_840, height: 2_160),
            sourceVideoBitrate: 11_000_000,
            project: project,
            outputKind: .video,
            includesAudio: false
        ))
        let policyOnly = try XCTUnwrap(EditorExportEstimate.make(
            mediaPlan: mediaPlan,
            sourceDisplaySize: CGSize(width: 3_840, height: 2_160),
            sourceVideoBitrate: nil,
            project: project,
            outputKind: .video,
            includesAudio: false
        ))
        XCTAssertLessThan(bounded.byteCount, policyOnly.byteCount / 4)
        XCTAssertGreaterThan(bounded.byteCount, 40_000_000)
        XCTAssertLessThan(bounded.byteCount, 100_000_000)
    }

    func testAreaSelectionStartsBlankWithGhostHintAndAllowsDragInsideOrRecall() throws {
        _ = NSApplication.shared
        let window = CaptureAreaSelectionWindow(
            contentRect: .init(x: -10_000, y: -10_000, width: 1_280, height: 800),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = CaptureAreaSelectionView(frame: .init(x: 0, y: 0, width: 1_280, height: 800))
        window.contentView = view

        let remembered = NormalizedRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)
        var didRestore = false
        view.onRestoreRememberedSelection = { didRestore = true }
        view.setRememberedAreaHint(
            normalizedRectOnThisDisplay: remembered,
            pixelSize: CGSize(width: 1_536, height: 960)
        )
        view.layoutSubtreeIfNeeded()

        XCTAssertFalse(view.hasValidSelection)
        XCTAssertNil(view.selectionRect)
        XCTAssertFalse(view.escapeHintCard.isHidden)
        let pillButtons = view.escapeHintCard.subviews.compactMap { $0 as? AreaHintPillButton }
        let restoreButton = try XCTUnwrap(
            pillButtons.first { $0.accessibilityIdentifier() == "capture.area.restore-last" }
        )
        let escapeCancelButton = try XCTUnwrap(
            pillButtons.first { $0.accessibilityIdentifier() == "capture.area.escape-cancel" }
        )
        XCTAssertFalse(restoreButton.isHidden)
        XCTAssertEqual(restoreButton.frame.height, escapeCancelButton.frame.height, accuracy: 0.5)
        XCTAssertEqual(restoreButton.frame.height, CaptureSelectionStyle.hintActionHeight, accuracy: 0.5)
        XCTAssertEqual(view.escapeHintCard.frame.height, CaptureSelectionStyle.hintCapsuleHeight, accuracy: 0.5)
        XCTAssertEqual(view.escapeHintCard.frame.minY, CaptureSelectionStyle.hintBottomPadding, accuracy: 2)
        XCTAssertLessThan(restoreButton.frame.maxX, escapeCancelButton.frame.minX)
        XCTAssertTrue((restoreButton.accessibilityLabel() ?? "").contains("恢复上次") ||
                       (restoreButton.accessibilityLabel() ?? "").contains("Use Last"))
        XCTAssertTrue((restoreButton.toolTip ?? "").contains("1536×960"))

        // Pressing R while blank recalls the remembered area.
        let rKey = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "r", charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15
        ))
        view.keyDown(with: rKey)
        XCTAssertTrue(didRestore)

        // Starting a fresh drag directly INSIDE the remembered ghost box creates a new selection cleanly.
        let start = NSPoint(x: 400, y: 400)
        let end = NSPoint(x: 560, y: 520)
        let down = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: start, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        let dragged = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDragged, location: end, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 2, clickCount: 1, pressure: 1
        ))
        let up = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp, location: end, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 3, clickCount: 1, pressure: 1
        ))
        view.mouseDown(with: down)
        view.mouseDragged(with: dragged)
        view.mouseUp(with: up)

        let drawn = try XCTUnwrap(view.selectionRect)
        XCTAssertEqual(drawn.width, 160, accuracy: 1)
        XCTAssertEqual(drawn.height, 120, accuracy: 1)
        XCTAssertTrue(view.hasValidSelection)

        // Pressing Delete clears the draft back to blank crosshair state.
        let deleteKey = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51
        ))
        view.keyDown(with: deleteKey)
        XCTAssertFalse(view.hasValidSelection)
        XCTAssertNil(view.selectionRect)

        // Window reuse after retirement must re-enable restoreLastButton and escapeCancelButton.
        view.prepareForRetirement()
        XCTAssertFalse(restoreButton.isEnabled)
        XCTAssertFalse(escapeCancelButton.isEnabled)
        view.resetForReuse(frame: view.bounds)
        var didCancel = false
        view.onComplete = { rect in if rect == nil { didCancel = true } }
        view.onRestoreRememberedSelection = { didRestore = true }
        view.setRememberedAreaHint(
            normalizedRectOnThisDisplay: remembered,
            pixelSize: CGSize(width: 1_536, height: 960)
        )
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(restoreButton.isEnabled)
        XCTAssertTrue(escapeCancelButton.isEnabled)
        let restorePointInSelf = restoreButton.convert(
            CGPoint(x: restoreButton.bounds.midX, y: restoreButton.bounds.midY),
            to: view
        )
        XCTAssertTrue(view.hitTest(restorePointInSelf) === restoreButton)
        let cancelPointInSelf = escapeCancelButton.convert(
            CGPoint(x: escapeCancelButton.bounds.midX, y: escapeCancelButton.bounds.midY),
            to: view
        )
        XCTAssertTrue(view.hitTest(cancelPointInSelf) === escapeCancelButton)
        escapeCancelButton.performClick(nil)
        XCTAssertTrue(didCancel)
    }

    func testSpotlightCancelButtonRoutesClickInWindowOverlay() throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: .init(x: -10_000, y: -10_000, width: 1_280, height: 800),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let overlay = WindowSelectionOverlayView(frame: .init(x: 0, y: 0, width: 1_280, height: 800))
        window.contentView = overlay

        var didCancel = false
        var canvasClicked = false
        overlay.onCancel = { didCancel = true }
        overlay.onCanvasClick = { _ in canvasClicked = true }
        overlay.update(
            cutoutFrame: nil,
            windowIdentity: nil,
            appName: nil,
            windowTitle: nil,
            windowSize: nil,
            appIcon: nil,
            showsControls: false,
            showsHint: true,
            selectionLocked: false,
            recordingHighlight: false
        )
        overlay.layoutSubtreeIfNeeded()

        func findCancelButton(in view: NSView) -> CaptureSpotlightCancelButton? {
            if let button = view as? CaptureSpotlightCancelButton { return button }
            for child in view.subviews {
                if let found = findCancelButton(in: child) { return found }
            }
            return nil
        }
        let cancelButton = try XCTUnwrap(findCancelButton(in: overlay))
        let cancelPoint = cancelButton.convert(
            CGPoint(x: cancelButton.bounds.midX, y: cancelButton.bounds.midY),
            to: overlay
        )
        XCTAssertTrue(overlay.hitTest(cancelPoint) === cancelButton)
        // Left side of the screen remains click-to-canvas rather than cancel.
        XCTAssertTrue(overlay.hitTest(CGPoint(x: 100, y: 400)) === overlay)

        cancelButton.performClick(nil)
        XCTAssertTrue(didCancel)
        XCTAssertFalse(canvasClicked)
    }

    func testProjectSummaryIgnoresAutomaticZoomWhenDeterminingIsEdited() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("macflow-edited-\(UUID().uuidString).macflowproject", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let createdAt = Date(timeIntervalSince1970: 1_764_380_000)
        var config = CaptureConfiguration()
        config.source = .display
        let autoTitle = RecordingProjectNaming.title(
            for: config,
            createdAt: createdAt,
            template: .sourceAndTime,
            customPrefix: ""
        )

        var project = RecorderProject(
            title: autoTitle,
            createdAt: createdAt,
            capture: config,
            zoomAnimations: [
                ZoomAnimationClip(startTime: 0, endTime: 1.5, scale: 1.6, origin: .automatic)
            ]
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let projectFile = tempRoot.appendingPathComponent("project.json")
        try encoder.encode(project).write(to: projectFile)
        XCTAssertFalse(ProjectStore.projectSummary(at: tempRoot).isEdited)

        // 手动新增缩放后应识别为已编辑
        project.zoomAnimations.append(
            ZoomAnimationClip(startTime: 2.0, endTime: 3.5, scale: 1.8, origin: .manual)
        )
        try encoder.encode(project).write(to: projectFile)
        XCTAssertTrue(ProjectStore.projectSummary(at: tempRoot).isEdited)

        // 回退仅保留自动缩放后添加马赛克，同样应识别为已编辑
        project.zoomAnimations = [
            ZoomAnimationClip(startTime: 0, endTime: 1.5, scale: 1.6, origin: .automatic)
        ]
        project.timeline.mosaicClips = [
            MosaicClip(timing: OverlayTiming(startTime: 0.2, duration: 0.8))
        ]
        try encoder.encode(project).write(to: projectFile)
        XCTAssertTrue(ProjectStore.projectSummary(at: tempRoot).isEdited)
    }
}
