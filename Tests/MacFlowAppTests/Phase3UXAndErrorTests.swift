import AppKit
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
}
