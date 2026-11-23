import XCTest
import RecorderCore
@testable import MacFlowApp

final class RecordingTargetPreferencesTests: XCTestCase {
    func testModesDoNotOverwriteEachOtherAndMigrateOldTarget() throws {
        let suite = "MacFlowTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let display = CaptureSelectionTarget.display(id: 1, name: "Screen")
        let window = CaptureSelectionTarget.window(id: 2, name: "Editor", applicationBundleIdentifier: "test.editor", applicationName: "Editor")
        let area = CaptureSelectionTarget.area(displayID: 1, displayName: "Screen", rect: NormalizedRect(x: 0.1, y: 0.2, width: 0.5, height: 0.4))
        let device = CaptureSelectionTarget.device(id: "phone", name: "Phone")
        defaults.set(try JSONEncoder().encode(window), forKey: "recording.quick-target.v1")
        for target in [display, area, device] { RecordingTargetPreferences.remember(target, defaults: defaults) }
        for target in [display, window, area, device] {
            XCTAssertEqual(RecordingTargetPreferences.target(for: target.source, defaults: defaults), target)
        }
        XCTAssertNil(defaults.object(forKey: "recording.quick-target.v1"))
    }

    func testAreaToolbarStaysInsideAvailableScreenAtAllEdges() {
        for available in [CGRect(x: -1920, y: 30, width: 1920, height: 1050),
                          CGRect(x: 0, y: 0, width: 800, height: 600)] {
            let scale = CaptureAreaSelectionLayout.scale(in: available, preferred: 0.85)
            for selection in [CGRect(x: available.minX, y: available.minY, width: 100, height: 80),
                              CGRect(x: available.maxX - 100, y: available.maxY - 80, width: 100, height: 80),
                              available] {
                let toolbar = CaptureAreaSelectionLayout.toolbarFrame(for: selection, in: available, scale: scale)
                XCTAssertTrue(available.contains(toolbar), "工具栏越过可视边界：\(toolbar)")
            }
        }
    }

    func testCountdownDefaultsAndDisabledValue() throws {
        let suite = "MacFlowTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(RecordingTargetPreferences.countdownSeconds(defaults: defaults), 0)
        for value in [0, 1, 3, 5] {
            defaults.set(value, forKey: RecordingTargetPreferences.countdownKey)
            XCTAssertEqual(RecordingTargetPreferences.countdownSeconds(defaults: defaults), value)
        }
        defaults.set(-1, forKey: RecordingTargetPreferences.countdownKey)
        XCTAssertEqual(RecordingTargetPreferences.countdownSeconds(defaults: defaults), 0)
    }

    func testLastRecordedSourceTracksMostRecentRememberedTarget() throws {
        let suite = "MacFlowTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(RecordingTargetPreferences.lastRecordedSource(defaults: defaults), .display)
        RecordingTargetPreferences.remember(
            .area(displayID: 1, displayName: "Screen", rect: NormalizedRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)),
            defaults: defaults
        )
        XCTAssertEqual(RecordingTargetPreferences.lastRecordedSource(defaults: defaults), .area)
        RecordingTargetPreferences.remember(.device(id: "phone", name: "Phone"), defaults: defaults)
        XCTAssertEqual(RecordingTargetPreferences.lastRecordedSource(defaults: defaults), .device)
    }

    func testRecordingNamingTemplatePreferencesAndFormatting() throws {
        let suite = "MacFlowTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(AppPreferences.recordingNamingTemplate(defaults: defaults), .sourceAndTime)
        XCTAssertEqual(AppPreferences.recordingNamingCustomPrefix(defaults: defaults), "")

        defaults.set(RecordingNamingTemplate.dateTime.rawValue, forKey: AppPreferences.recordingNamingTemplateKey)
        defaults.set("产品演示", forKey: AppPreferences.recordingNamingCustomPrefixKey)
        XCTAssertEqual(AppPreferences.recordingNamingTemplate(defaults: defaults), .dateTime)
        XCTAssertEqual(AppPreferences.recordingNamingCustomPrefix(defaults: defaults), "产品演示")

        var config = CaptureConfiguration()
        config.source = .window
        config.selectedApplicationName = "Safari"
        let date = Date(timeIntervalSince1970: 1_760_000_000)

        let sourceAndTime = RecordingProjectNaming.title(
            for: config,
            createdAt: date,
            template: .sourceAndTime,
            customPrefix: ""
        )
        let dateTime = RecordingProjectNaming.title(
            for: config,
            createdAt: date,
            template: .dateTime,
            customPrefix: ""
        )
        let custom = RecordingProjectNaming.title(
            for: config,
            createdAt: date,
            template: .customPrefix,
            customPrefix: "  产品演示  "
        )
        let blankCustomFallback = RecordingProjectNaming.title(
            for: config,
            createdAt: date,
            template: .customPrefix,
            customPrefix: "   "
        )

        XCTAssertTrue(sourceAndTime.hasPrefix("Safari · "))
        XCTAssertFalse(dateTime.contains("Safari"))
        XCTAssertTrue(custom.hasPrefix("产品演示 · "))
        XCTAssertEqual(blankCustomFallback, sourceAndTime)
        XCTAssertEqual(
            RecordingProjectNaming.preview(template: .customPrefix, customPrefix: "产品演示", sampleDate: date),
            custom
        )
        XCTAssertTrue(RecordingProjectNaming.isAutomaticTitle(sourceAndTime, configuration: config, createdAt: date))
    }
}

@MainActor
final class CaptureSetupFlowTests: XCTestCase {
    private func controller(_ presenter: SelectorSpy) -> CaptureSetupController {
        CaptureSetupController(presenter: presenter, providers: CaptureSetupProviders(
            displays: { [CaptureDisplay(id: 1, name: "Screen", width: 1920, height: 1080, refreshRate: 60)] },
            windows: { [] }, screenDevices: { [] },
            readiness: { fps, codec, _ in
                CaptureReadiness(hasScreenRecordingPermission: true, availableDiskBytes: nil,
                    estimatedOneMinuteBytes: 1, displayRefreshRate: 60, targetFrameRate: fps, captureCodec: codec)
            }, hasScreenRecordingPermission: { true }
        ), isDesignReview: false)
    }

    func testCancelledRegionRestoresPreviousDisplayAndIgnoresLateCompletion() async throws {
        let spy = SelectorSpy()
        let setup = controller(spy)
        let original = CaptureSelectionTarget.display(id: 1, name: "Screen")
        let restored = await setup.restoreQuickRecordingTarget(original)
        XCTAssertTrue(restored)
        setup.selectSource(.area)
        let token = try XCTUnwrap(setup.selectionToken)
        let callback = try XCTUnwrap(spy.areaCompletion)
        callback(token, .cancelled)
        XCTAssertEqual(setup.target, original)
        callback(token, .selected(CaptureAreaSelectionResult(
            display: CaptureDisplayIdentity(id: 1, name: "Screen"),
            rect: NormalizedRect(x: 0, y: 0, width: 0.5, height: 0.5))))
        XCTAssertEqual(setup.target, original)
    }

    func testUnavailableOrObsoleteRestoreDoesNotChangeTarget() async {
        let setup = controller(SelectorSpy())
        let target = CaptureSelectionTarget.display(id: 1, name: "Screen")
        let initial = await setup.restoreQuickRecordingTarget(target)
        XCTAssertTrue(initial)
        let stale = await setup.restoreQuickRecordingTarget(.display(id: 99, name: "Gone"))
        XCTAssertFalse(stale)
        let obsolete = await setup.restoreQuickRecordingTarget(
            .area(displayID: 1, displayName: "Screen", rect: NormalizedRect(x: 0, y: 0, width: 1, height: 1)),
            isCurrent: { false })
        XCTAssertFalse(obsolete)
        let empty = await setup.restoreQuickRecordingTarget(
            .area(displayID: 1, displayName: "Screen", rect: NormalizedRect(x: 1, y: 0, width: 0, height: 1)))
        XCTAssertFalse(empty)
        XCTAssertEqual(setup.target, target)
    }

    func testSelectionStartsOnceAndCountdownCancelKeepsTarget() throws {
        let spy = SelectorSpy()
        let setup = controller(spy)
        var starts = 0
        setup.onStartRequested = { starts += 1 }
        setup.selectSource(.display)
        let token = try XCTUnwrap(setup.selectionToken)
        let display = try XCTUnwrap(setup.availableDisplays.first)
        spy.onDisplayStart?(display, token)
        spy.onDisplayStart?(display, token)
        XCTAssertEqual(starts, 1)
        setup.presentCountdown()
        XCTAssertFalse(setup.hasActiveSelection)
        XCTAssertEqual(spy.countdownPresentations, 1)
        setup.cancelCountdown()
        XCTAssertEqual(setup.target, .display(id: 1, name: "Screen"))
    }

    func testExplicitCancelRestoresPreviousTargetForEverySource() async throws {
        for source in CaptureSource.allCases {
            let spy = SelectorSpy()
            let setup = controller(spy)
            let original = CaptureSelectionTarget.display(id: 1, name: "Screen")
            let restored = await setup.restoreQuickRecordingTarget(original)
            XCTAssertTrue(restored)
            var ended = 0
            setup.onSelectionPresentationEnded = { ended += 1 }
            setup.selectSource(source)
            XCTAssertTrue(setup.hasActiveSelection)

            setup.cancelCurrentSelection()

            XCTAssertFalse(setup.hasActiveSelection)
            XCTAssertEqual(setup.target, original)
            XCTAssertEqual(ended, 1)
            // 重复“显示控制条”不能清除已恢复的录制目标。
            setup.cancelCurrentSelection()
            XCTAssertEqual(setup.target, original)
            XCTAssertEqual(ended, 1)
        }
    }

    func testExplicitCancelRejectsLateSelectionCallbacks() throws {
        let spy = SelectorSpy()
        let setup = controller(spy)
        var starts = 0
        setup.onStartRequested = { starts += 1 }
        setup.selectSource(.area)
        let areaToken = try XCTUnwrap(setup.selectionToken)
        let completion = try XCTUnwrap(spy.areaCompletion)
        setup.cancelCurrentSelection()
        completion(areaToken, .selected(CaptureAreaSelectionResult(
            display: CaptureDisplayIdentity(id: 1, name: "Screen"),
            rect: NormalizedRect(x: 0, y: 0, width: 0.5, height: 0.5))))
        XCTAssertNil(setup.target)

        setup.selectSource(.display)
        let displayToken = try XCTUnwrap(setup.selectionToken)
        let display = try XCTUnwrap(setup.availableDisplays.first)
        setup.cancelCurrentSelection()
        spy.onDisplayStart?(display, displayToken)
        XCTAssertNil(setup.target)
        XCTAssertFalse(setup.hasActiveSelection)
        XCTAssertEqual(starts, 0)
    }

    func testExplicitCancelLeavesCountdownTargetIntact() throws {
        let spy = SelectorSpy()
        let setup = controller(spy)
        setup.selectSource(.display)
        let token = try XCTUnwrap(setup.selectionToken)
        let display = try XCTUnwrap(setup.availableDisplays.first)
        spy.onDisplayStart?(display, token)
        setup.presentCountdown()

        setup.cancelCurrentSelection()

        XCTAssertEqual(setup.target, .display(id: 1, name: "Screen"))
        XCTAssertEqual(spy.countdownPresentations, 1)
    }

    func testActivePresentationSourceTracksSelectionLifecycle() throws {
        let spy = SelectorSpy()
        let setup = controller(spy)
        XCTAssertNil(setup.activePresentationSource)

        setup.selectSource(.area)
        XCTAssertEqual(setup.activePresentationSource, .area)

        setup.cancelCurrentSelection()
        XCTAssertNil(setup.activePresentationSource)

        setup.selectSource(.display)
        XCTAssertEqual(setup.activePresentationSource, .display)
        let token = try XCTUnwrap(setup.selectionToken)
        let display = try XCTUnwrap(setup.availableDisplays.first)
        spy.onDisplayStart?(display, token)
        setup.presentCountdown()
        XCTAssertNil(setup.activePresentationSource)
    }

    func testAreaSelectionViewSeedsDefaultAndRestoredSelections() throws {
        let view = CaptureAreaSelectionView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800))
        XCTAssertFalse(view.hasValidSelection)

        let seeded = try XCTUnwrap(view.setDefaultSelection())
        XCTAssertTrue(view.hasValidSelection)
        XCTAssertGreaterThan(seeded.width, 0.3)
        XCTAssertGreaterThan(seeded.height, 0.3)

        let target = NormalizedRect(x: 0.2, y: 0.15, width: 0.5, height: 0.4)
        let restored = try XCTUnwrap(view.setInitialSelection(normalizedRect: target))
        XCTAssertTrue(view.hasValidSelection)
        XCTAssertEqual(restored.x, target.x, accuracy: 0.01)
        XCTAssertEqual(restored.y, target.y, accuracy: 0.01)
        XCTAssertEqual(restored.width, target.width, accuracy: 0.01)
        XCTAssertEqual(restored.height, target.height, accuracy: 0.01)
    }
}

@MainActor
private final class SelectorSpy: CaptureSetupSelectorPresenting {
    var onDisplaySelect: ((CaptureDisplay, CaptureSelectionToken) -> Void)?
    var onDisplayStart: ((CaptureDisplay, CaptureSelectionToken) -> Void)?
    var onDisplayCancel: ((CaptureSelectionToken) -> Void)?
    var onWindowSelect: ((CaptureWindowInfo, CaptureSelectionToken) -> Void)?
    var onWindowUnlock: ((CaptureSelectionToken) -> Void)?
    var onWindowStart: ((CaptureWindowInfo, CaptureSelectionToken) -> Void)?
    var onWindowCancel: ((CaptureSelectionToken) -> Void)?
    var onDeviceSelect: ((CaptureDeviceInfo, CaptureSelectionToken) -> Void)?
    var onDeviceStart: ((CaptureDeviceInfo, CaptureSelectionToken) -> Void)?
    var onDeviceCancel: ((CaptureSelectionToken) -> Void)?
    var onDeviceRefresh: (() -> Void)?
    var onAreaSelectionChanged: ((NormalizedRect?) -> Void)?
    var areaCompletion: ((CaptureSelectionToken, CaptureAreaSelectionOutcome) -> Void)?
    var lastAreaInitialSelection: CaptureAreaInitialSelection?
    var countdownPresentations = 0
    func startDisplay(displays: [CaptureDisplay], token: CaptureSelectionToken) {}
    func startWindow(token: CaptureSelectionToken) {}
    func startArea(displayID: UInt32?, displays: [CaptureDisplay],
                   initialSelection: CaptureAreaInitialSelection?,
                   token: CaptureSelectionToken,
                   completion: @escaping (CaptureSelectionToken, CaptureAreaSelectionOutcome) -> Void) {
        lastAreaInitialSelection = initialSelection
        areaCompletion = completion
    }
    func startDevice(devices: [CaptureDeviceInfo], displayID: UInt32?, token: CaptureSelectionToken) {}
    func startCurrentSelection() {}
    func updateScreenDevices(_ devices: [CaptureDeviceInfo]) {}
    func stopAll() {}
    func beginRecordingPresentation(configuration: CaptureConfiguration) { countdownPresentations += 1 }
    func updateWindowRecordingGeometry(_ geometry: CaptureWindowGeometry?) {}
}
