import AppKit
import AVFoundation
import Carbon
import RecorderCore
import XCTest
@testable import MacFlowApp

@MainActor
final class RecordingLifecycleSafetyTests: XCTestCase {
    private func makeModel() -> AppModel {
        _ = NSApplication.shared
        return AppModel(workspace: ProjectWorkspace(), purpose: .editing)
    }

    private func makePlan() throws -> RecordingPlan {
        let target = CaptureSelectionTarget.display(id: 1, name: "测试屏幕")
        var configuration = target.materializing(in: CaptureConfiguration())
        configuration.recordsCamera = false
        configuration.recordsMicrophone = false
        configuration.recordsSystemAudio = false
        return try RecordingPlan(target: target, configuration: configuration,
            pointerCaptureFrame: CGRect(x: 0, y: 0, width: 64, height: 64))
    }

    func testModalDialogCannotHideAndStaysAboveItsOwner() {
        _ = NSApplication.shared
        let owner = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 100, height: 80),
            styleMask: [.titled], backing: .buffered, defer: false)
        let modal = NSPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        owner.level = .floating
        AppDialogPresenter.configureModalPanel(modal, owner: owner)
        XCTAssertFalse(modal.hidesOnDeactivate)
        XCTAssertGreaterThan(modal.level.rawValue, owner.level.rawValue)
        modal.close()
        owner.close()
    }

    func testClosingRecorderPopoverIsNotUsedAsTerminationDialogOwner() {
        let popover = RecorderConfigurationPanel(contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        XCTAssertNil(MacFlowApplicationDelegate.terminationDialogOwner(keyWindow: popover, mainWindow: nil))
        popover.close()
    }

    func testRepeatedQuitDoesNotTriggerSystemTerminationWhileReplyIsPending() {
        XCTAssertFalse(MacFlowApplicationDelegate.shouldTriggerSystemTerminate(
            isWaiting: true, terminationPending: false, dialogPresenting: true, phase: .recording))
        XCTAssertFalse(MacFlowApplicationDelegate.shouldTriggerSystemTerminate(
            isWaiting: false, terminationPending: true, dialogPresenting: true, phase: .recording))
        XCTAssertFalse(MacFlowApplicationDelegate.shouldTriggerSystemTerminate(
            isWaiting: false, terminationPending: false, dialogPresenting: true, phase: .recording))
        XCTAssertFalse(MacFlowApplicationDelegate.shouldTriggerSystemTerminate(
            isWaiting: false, terminationPending: false, dialogPresenting: true, phase: .recordingComplete))
        XCTAssertTrue(MacFlowApplicationDelegate.shouldTriggerSystemTerminate(
            isWaiting: false, terminationPending: false, dialogPresenting: false, phase: .recording))
    }

    func testTerminationWaitsForExistingFinalizationWithoutCancellingIt() async {
        let model = makeModel()
        model.phase = .finishing
        let entered = expectation(description: "收尾任务已开始")
        var release: CheckedContinuation<Void, Never>?
        var wasCancelled = true
        model.finishingTask = Task { @MainActor in
            await withCheckedContinuation { continuation in
                release = continuation
                entered.fulfill()
            }
            wasCancelled = Task.isCancelled
            model.finishingTask = nil
            model.phase = .setup
        }
        await fulfillment(of: [entered], timeout: 2)
        var replied = false
        let termination = Task { @MainActor in
            let result = await model.prepareForApplicationTermination(relativeTo: nil)
            replied = true
            return result
        }
        await Task.yield()
        XCTAssertFalse(replied)
        release?.resume()
        let result = await termination.value
        XCTAssertTrue(result)
        XCTAssertFalse(wasCancelled)
        XCTAssertNil(model.finishingTask)
    }

    func testPreparingTerminationCancelsThenWaitsForCleanup() async {
        let model = makeModel()
        model.phase = .preparing
        let entered = expectation(description: "准备任务已开始")
        let cleaned = expectation(description: "清理完成")
        var sawCancellation = false
        model.preparationTask = Task { @MainActor in
            entered.fulfill()
            do { try await Task.sleep(for: .seconds(30)) }
            catch { sawCancellation = Task.isCancelled }
            await Task { @MainActor in
                XCTAssertFalse(Task.isCancelled)
                model.phase = .setup
                model.preparationTask = nil
                model.isCancellingPreparation = false
                cleaned.fulfill()
            }.value
        }
        await fulfillment(of: [entered], timeout: 2)
        let result = await model.prepareForApplicationTermination(relativeTo: nil)
        XCTAssertTrue(result)
        XCTAssertTrue(sawCancellation)
        await fulfillment(of: [cleaned], timeout: 2)
        XCTAssertEqual(model.phase, .setup)
        XCTAssertNil(model.preparationTask)
    }

    func testCancellingTerminationKeepsRecordingAndDoesNotStopTracks() async throws {
        let model = makeModel()
        let run = model.recordingRuns.begin(try makePlan())
        model.phase = .recording
        let panel = NSPanel(contentRect: NSRect(x: -10000, y: -10000, width: 100, height: 50),
            styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.orderFront(nil)
        defer {
            AppDialogPresenter.testingResponseHandler = nil
            panel.close()
        }
        AppDialogPresenter.testingResponseHandler = { dialog, _ in
            XCTAssertEqual(dialog.layout, .standard)
            return .init(actionID: "cancel")
        }
        let result = await model.prepareForApplicationTermination(relativeTo: panel)
        XCTAssertFalse(result)
        XCTAssertFalse(model.isApplicationTerminationPending)
        XCTAssertEqual(model.phase, .recording)
        XCTAssertTrue(model.recordingRuns.isCurrent(run.id))
        XCTAssertNil(model.finishingTask)
    }

    func testConfirmedTerminationStopsAndArchivesBeforeReturning() async throws {
        let model = makeModel()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "cn.laogou.macflow"))
        let keys = ["editor-last-used-style-v1", "cn.laogou.macflow.recent-project-paths"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        let plan = try makePlan()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = RecordingSession(packageURL: root.appendingPathComponent("Saved.macflowproject"))
        let video = session.recordingURL(relativePath: plan.primaryRecordingRelativePath)
        try FileManager.default.createDirectory(at: video.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: session.recoveryManifestURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await writeLifecycleTestVideo(to: video)
        model.workspace.activate(session: session, isSaved: true)
        model.project.capture = plan.configuration
        model.project.media = plan.initialMediaManifest
        let run = model.recordingRuns.begin(plan)
        model.recordingRuns.markStarted(.screen, for: run.id)
        model.phase = .recording
        var stops = 0
        model.trackFinalizer = RecordingTrackFinalizer(operations: RecordingTrackFinalizerOperations(
            freezePointer: { _ in Task { [] } },
            stopScreen: { _ in
                stops += 1
                XCTAssertFalse(Task.isCancelled)
                return video
            },
            stopIOSDevice: { _ in }, stopCamera: { _ in }, stopMicrophone: { _ in }
        ))
        let panel = NSPanel(contentRect: NSRect(x: -10000, y: -10000, width: 100, height: 50),
            styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.orderFront(nil)
        defer {
            AppDialogPresenter.testingResponseHandler = nil
            panel.close()
        }
        AppDialogPresenter.testingResponseHandler = { dialog, _ in
            XCTAssertEqual(dialog.layout, .standard)
            return .init(actionID: "save-and-quit")
        }
        let result = await model.prepareForApplicationTermination(relativeTo: panel)
        XCTAssertTrue(result)
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(model.phase, .recordingComplete)
        XCTAssertNil(model.finishingTask)
        XCTAssertNil(model.recordingRuns.active)
        XCTAssertTrue(FileManager.default.fileExists(atPath: session.packageURL.appendingPathComponent("project.json").path))
        let isUsable = await model.isUsableVideoFile(video)
        XCTAssertTrue(isUsable)
        let recovery = try String(contentsOf: session.recoveryManifestURL, encoding: .utf8)
        XCTAssertTrue(recovery.contains("complete"))
        // 退出仍须跨过完成卡的最终 flush/invalidate 边界。
        let persisted = await model.confirmCompletedRecordingForTermination()
        XCTAssertTrue(persisted)
        ProjectStore.forgetRecentProject(session.packageURL)
    }

    func testPreparingCancelIsIdempotentAndDoesNotAffectRecording() {
        let model = makeModel()
        model.phase = .preparing
        model.cancelRecordingPreparation()
        model.cancelRecordingPreparation()
        XCTAssertTrue(model.isCancellingPreparation)
        model.isCancellingPreparation = false
        model.phase = .recording
        model.cancelRecordingPreparation()
        XCTAssertFalse(model.isCancellingPreparation)
    }

    func testShortcutCaptureShowsInvalidAndConflictingErrorsInline() throws {
        let view = RecordingHotKeyCaptureNativeView(frame: NSRect(x: 0, y: 0, width: 250, height: 36))
        view.update(shortcut: .standard, onCapture: { _ in false })
        XCTAssertTrue(view.becomeFirstResponder())
        defer { _ = view.resignFirstResponder() }
        let invalid = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, characters: "r", charactersIgnoringModifiers: "r",
            isARepeat: false, keyCode: UInt16(kVK_ANSI_R)))
        view.keyDown(with: invalid)
        XCTAssertNotNil(view.validationError)
        let conflict = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control],
            timestamp: 0, windowNumber: 0, context: nil, characters: "r", charactersIgnoringModifiers: "r",
            isARepeat: false, keyCode: UInt16(kVK_ANSI_R)))
        view.keyDown(with: conflict)
        XCTAssertTrue(view.validationError?.contains("冲突") == true)
        XCTAssertTrue(view.resignFirstResponder())
        XCTAssertNil(view.validationError)
        XCTAssertTrue(view.becomeFirstResponder())
        view.keyDown(with: invalid)
        XCTAssertNotNil(view.validationError)
        view.update(shortcut: .standard, onCapture: { _ in true })
        view.keyDown(with: conflict)
        XCTAssertNil(view.validationError)
    }

    func testQuickRecordingPendingCoversWaitingForRerecordCamera() {
        let model = makeModel()
        XCTAssertFalse(model.isQuickRecordingPending)
        model.isWaitingForRerecordCamera = true
        XCTAssertTrue(model.isQuickRecordingPending)
        model.isWaitingForRerecordCamera = false
        XCTAssertFalse(model.isQuickRecordingPending)
    }

    func testQuitDuringDiscardWaitsForDisposalAndDoesNotRequireACompletedTake() async throws {
        let model = makeModel()
        let run = model.recordingRuns.begin(try makePlan())
        model.phase = .finishing
        model.recorderTransitionStage = .discardingRecording
        model.finishingTask = Task { @MainActor in
            await Task.yield()
            XCTAssertTrue(model.isApplicationTerminationPending)
            model.recordingRuns.end(run.id)
            model.finishingTask = nil
            model.phase = .setup
        }
        let result = await model.prepareForApplicationTermination(relativeTo: nil)
        XCTAssertTrue(result)
        XCTAssertNil(model.recordingRuns.active)
    }

    func testPauseFailureReportsAnErrorAndKeepsRecordingRunning() async throws {
        let model = makeModel()
        let run = model.recordingRuns.begin(try makePlan())
        model.recordingRuns.markStarted(.screen, for: run.id)
        model.phase = .recording
        let failed = expectation(description: "暂停错误可见")
        let subscription = model.$lastProblem.sink { if $0 != nil { failed.fulfill() } }
        // 记录器未启动时拒绝暂停，上层必须显示错误，不能把界面改成已暂停。
        model.toggleRecordingPause()
        await fulfillment(of: [failed], timeout: 2)
        XCTAssertFalse(model.isRecordingPaused)
        XCTAssertEqual(model.phase, .recording)
        withExtendedLifetime(subscription) {}
    }

    func testReduceMotionTransitionCompletesWithoutAFrameClockAndKeepsShadowMargins() {
        let outgoing = NSView(frame: NSRect(x: 0, y: 0, width: 392, height: 300))
        let incoming = NSView(frame: NSRect(x: 0, y: 0, width: 392, height: 180))
        let surface = RecordingCompletionSurfaceView(resultView: outgoing)
        surface.setDecisionView(incoming)
        let canvas = RecordingCompletionSurfaceView.canvasSize(for: incoming.frame.size)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.contentView = surface
        defer { window.close() }
        let target = NSRect(origin: CGPoint(x: -10000, y: -10000), size: canvas)
        var completed = false
        let transition = RecordingCompletionTransition()
        transition.start(window: window, surface: surface, from: outgoing, to: incoming,
            targetFrame: target, reducesMotion: true) { completed = true }
        XCTAssertTrue(completed)
        XCTAssertEqual(window.frame, target)
        XCTAssertEqual(incoming.alphaValue, 1)
        XCTAssertEqual(outgoing.alphaValue, 0)
        XCTAssertEqual(incoming.superview?.frame, surface.bounds.insetBy(dx: 22, dy: 22))
        XCTAssertFalse(window.hasShadow)
    }

    func testFrameIntervalAccumulatorMatchesExactCountsAndApproximatesPercentiles() {
        var intervals: [TimeInterval] = []
        var accumulator = FrameIntervalAccumulator()
        for index in 0..<600 {
            let value: TimeInterval = switch index {
            case 100...103: 0.045 // 4 consecutive >33ms
            case 200: 0.060       // >50ms
            case 300: 0.028       // >25ms
            default: 1.0 / 60.0 + Double(index % 5) * 0.000_2
            }
            intervals.append(value)
            accumulator.record(value)
        }
        let exact = FrameIntervalDiagnostics(intervals: intervals)
        let accumulated = accumulator.buildDiagnostics()
        XCTAssertEqual(accumulated.sampleCount, exact.sampleCount)
        XCTAssertEqual(accumulated.maximum, exact.maximum)
        XCTAssertEqual(accumulated.over25Milliseconds, exact.over25Milliseconds)
        XCTAssertEqual(accumulated.over33Milliseconds, exact.over33Milliseconds)
        XCTAssertEqual(accumulated.over50Milliseconds, exact.over50Milliseconds)
        XCTAssertEqual(accumulated.maximumConsecutiveOver33Milliseconds, exact.maximumConsecutiveOver33Milliseconds)
        XCTAssertEqual(accumulated.p50, exact.p50, accuracy: 0.000_5)
        XCTAssertEqual(accumulated.p95, exact.p95, accuracy: 0.000_5)
        XCTAssertEqual(accumulated.p99, exact.p99, accuracy: 0.001)
    }

    func testPointerEventBufferChunkedSpoolingPreservesFrozenRecordsAndCleansTempFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pointer-spool-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let spoolURL = root.appendingPathComponent(".pointer-spool.jsonl.tmp")

        let buffer = PointerEventBuffer()
        buffer.start(
            at: 100,
            captureFrame: CGRect(x: 0, y: 0, width: 1_000, height: 800),
            initialPointer: CGPoint(x: 500, y: 400),
            mainDisplayHeight: 1_000,
            initialCursorAssetID: .systemArrow,
            spoolURL: spoolURL
        )
        for index in 1...5_000 {
            buffer.appendForTesting(
                PointerEventRecord(
                    time: Double(index) * 0.005,
                    location: NormalizedPoint(x: 0.5, y: 0.5),
                    kind: index.isMultiple(of: 250) ? .leftClick : .move,
                    cursorAssetID: .systemArrow
                )
            )
        }
        let readFrozenEvents = buffer.freeze()
        buffer.receive(
            type: .leftMouseDown, timestamp: 126,
            quartzLocation: CGPoint(x: 500, y: 600), flags: []
        )
        let stopped = await Task.detached { readFrozenEvents() }.value
        XCTAssertEqual(stopped.count, 5_001)
        XCTAssertEqual(stopped.first?.time ?? -1, 0, accuracy: 0.000_001)
        XCTAssertEqual(stopped.last?.time ?? -1, 25.0, accuracy: 0.000_001)
        XCTAssertFalse(FileManager.default.fileExists(atPath: spoolURL.path))
    }

    func testLowDiskRequestsOneControlledStopForCurrentRun() async throws {
        let model = makeModel()
        let run = model.recordingRuns.begin(try makePlan())
        model.phase = .recording
        let stopped = expectation(description: "低磁盘余量走正常收尾")
        model.trackFinalizer = RecordingTrackFinalizer(operations: RecordingTrackFinalizerOperations(
            freezePointer: { _ in Task { [] } },
            stopScreen: { _ in stopped.fulfill(); return nil },
            stopIOSDevice: { _ in },
            stopCamera: { _ in },
            stopMicrophone: { _ in }
        ))
        _ = model.recordingRuns.markStarted(.screen, for: run.id)
        let minimum = RecordingPerformanceMonitor.minimumFinalizationDiskBytes

        XCTAssertFalse(model.stopRecordingIfDiskSpaceIsLow(nil, runID: run.id))
        XCTAssertFalse(model.stopRecordingIfDiskSpaceIsLow(minimum, runID: run.id))
        XCTAssertFalse(model.stopRecordingIfDiskSpaceIsLow(0, runID: RecordingRunID()))
        XCTAssertTrue(model.stopRecordingIfDiskSpaceIsLow(minimum - 1, runID: run.id))
        XCTAssertEqual(model.phase, .finishing)
        XCTAssertFalse(model.stopRecordingIfDiskSpaceIsLow(0, runID: run.id))
        await fulfillment(of: [stopped], timeout: 2)
        await model.finishingTask?.value
        XCTAssertTrue(model.lastProblem?.message.contains(appLocalized("磁盘空间不足，录制已提前结束以保存素材。")) == true)
    }

    func testStopRecordingDelaysFinishingProgressCapsuleAndUnifiedTitle() async throws {
        let model = makeModel()
        var resumeStop: CheckedContinuation<URL?, Never>?
        let stopEntered = expectation(description: "进入停止收尾")
        model.trackFinalizer = RecordingTrackFinalizer(operations: RecordingTrackFinalizerOperations(
            freezePointer: { _ in Task { [] } },
            stopScreen: { _ in
                await withCheckedContinuation { continuation in
                    resumeStop = continuation
                    stopEntered.fulfill()
                }
            },
            stopIOSDevice: { _ in },
            stopCamera: { _ in },
            stopMicrophone: { _ in }
        ))
        let run = model.recordingRuns.begin(try makePlan())
        model.recordingRuns.markStarted(.screen, for: run.id)
        model.phase = .recording

        model.stopRecording()
        XCTAssertEqual(model.phase, .finishing)
        XCTAssertFalse(model.showsFinishingProgressCapsule)
        XCTAssertEqual(model.recorderTransitionStage.title, appLocalized("正在保存录制…"))

        await fulfillment(of: [stopEntered], timeout: 2)
        try await Task.sleep(for: .milliseconds(380))
        XCTAssertTrue(model.showsFinishingProgressCapsule)

        resumeStop?.resume(returning: nil)
        await model.finishingTask?.value
        XCTAssertEqual(model.phase, .setup)
        XCTAssertFalse(model.showsFinishingProgressCapsule)
        XCTAssertNil(model.consumePendingTransientRecorderNotice())
    }

    func testAbandonRecordingPublishesDiscardNoticeWithoutProgressCapsule() async throws {
        let model = makeModel()
        model.trackFinalizer = RecordingTrackFinalizer(operations: RecordingTrackFinalizerOperations(
            freezePointer: { _ in Task { [] } },
            stopScreen: { _ in nil },
            stopIOSDevice: { _ in },
            stopCamera: { _ in },
            stopMicrophone: { _ in }
        ))
        let run = model.recordingRuns.begin(try makePlan())
        model.recordingRuns.markStarted(.screen, for: run.id)
        model.phase = .recording

        model.abandonCurrentRecording(restart: false)
        XCTAssertEqual(model.phase, .finishing)
        XCTAssertFalse(model.showsFinishingProgressCapsule)

        await model.finishingTask?.value
        XCTAssertEqual(model.phase, .setup)
        XCTAssertFalse(model.showsFinishingProgressCapsule)
        let notice = model.consumePendingTransientRecorderNotice()
        XCTAssertEqual(notice?.title, RecorderTransientNotice.recordingDiscarded.title)
        XCTAssertEqual(notice?.symbol, RecorderTransientNotice.recordingDiscarded.symbol)
        XCTAssertNil(model.consumePendingTransientRecorderNotice())
    }
}
