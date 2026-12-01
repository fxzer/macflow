import AppKit
import AVFoundation
import Carbon
import CoreGraphics
import RecorderCore
import XCTest
@testable import MacFlowApp

final class ProjectHistoryAndStatusMenuTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("macflow-history-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    func testCatalogMergesRecentAndFolderDeduplicatesAndSortsByModificationDate() throws {
        let folder = tempRoot.appendingPathComponent("Saved", isDirectory: true)
        let external = tempRoot.appendingPathComponent("External", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)

        let older = try makeProjectPackage(
            in: folder,
            name: "AlphaDemo",
            title: "产品演示 Alpha",
            modificationDate: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let newest = try makeProjectPackage(
            in: external,
            name: "BetaExternal",
            title: "外部项目 Beta",
            modificationDate: Date(timeIntervalSince1970: 1_700_200_000)
        )
        let middle = try makeProjectPackage(
            in: folder,
            name: "GammaMiddle",
            title: "交互验证 Gamma",
            modificationDate: Date(timeIntervalSince1970: 1_700_100_000)
        )
        // 无 project.json 的残缺目录应被忽略。
        let invalid = folder.appendingPathComponent("Broken.\(ProjectPackageFormat.fileExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: invalid, withIntermediateDirectories: true)

        let items = ProjectHistoryCatalog.loadItems(
            limit: 10,
            recentPaths: [older.path, newest.path],
            projectsFolder: folder
        )

        XCTAssertEqual(items.map(\.url), [newest.standardizedFileURL, middle.standardizedFileURL, older.standardizedFileURL])
        XCTAssertEqual(items.map(\.displayTitle), ["外部项目 Beta", "交互验证 Gamma", "产品演示 Alpha"])
    }

    func testClearAllDiscoveryIncludesMoreThanDisplayLimitAndExternalRecentProjects() throws {
        let folder = tempRoot.appendingPathComponent("Many", isDirectory: true)
        let external = tempRoot.appendingPathComponent("External", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        for index in 0..<65 {
            _ = try makeProjectPackage(in: folder, name: "Take-\(index)", title: "录制 \(index)",
                modificationDate: Date(timeIntervalSince1970: Double(index)))
        }
        let outside = try makeProjectPackage(in: external, name: "Outside", title: "外部项目",
            modificationDate: Date())
        XCTAssertEqual(ProjectHistoryCatalog.discoverProjectURLs(recentPaths: [outside.path], projectsFolder: folder).count, 60)
        let all = ProjectHistoryCatalog.discoverAllProjectURLs(recentPaths: [outside.path, outside.path], projectsFolder: folder)
        XCTAssertEqual(all.count, 66)
        XCTAssertTrue(all.contains(outside.standardizedFileURL))
    }

    @MainActor
    func testSuccessfulClearAllReportsExactCountAndHoverDoesNotRequestScroll() {
        let notice = ProjectHistoryPanelController.batchTrashNotice(for: .init(trashedCount: 66, skippedInUseCount: 0, failedCount: 0))
        XCTAssertNotNil(notice)
        XCTAssertTrue(notice?.contains("66") == true)
        let viewModel = ProjectHistoryViewModel()
        viewModel.selectedItemID = "hovered-card"
        XCTAssertNil(viewModel.keyboardSelectionID)
    }

    func testCatalogSearchFilterMatchesTitleAndFilenameAcrossMultipleTerms() throws {
        let folder = tempRoot.appendingPathComponent("Search", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        _ = try makeProjectPackage(
            in: folder,
            name: "Checkout-Flow",
            title: "支付流程演示",
            modificationDate: Date(timeIntervalSince1970: 1_700_000_200)
        )
        _ = try makeProjectPackage(
            in: folder,
            name: "Onboarding",
            title: "首次启动引导",
            modificationDate: Date(timeIntervalSince1970: 1_700_000_100)
        )

        let items = ProjectHistoryCatalog.loadItems(limit: 10, recentPaths: [], projectsFolder: folder)
        XCTAssertEqual(ProjectHistoryCatalog.filter(items, query: "   ").count, 2)
        XCTAssertEqual(ProjectHistoryCatalog.filter(items, query: "checkout 演示").map(\.displayTitle), ["支付流程演示"])
        XCTAssertEqual(ProjectHistoryCatalog.filter(items, query: "ONBOARDING").map(\.displayTitle), ["首次启动引导"])
        XCTAssertTrue(ProjectHistoryCatalog.filter(items, query: "不存在").isEmpty)
    }

    func testSearchHighlightRangesHandlesCaseMultiTermAndOverlaps() {
        let text = "ChatGPT 演示 Demo-2026"
        XCTAssertTrue(ProjectHistoryCatalog.highlightRanges(in: text, query: "   ").isEmpty)

        let multi = ProjectHistoryCatalog.highlightRanges(in: text, query: "gpt demo")
        XCTAssertEqual(multi.map { String(text[$0]) }, ["GPT", "Demo"])

        let overlapping = ProjectHistoryCatalog.highlightRanges(in: text, query: "chat chatgpt")
        XCTAssertEqual(overlapping.map { String(text[$0]) }, ["ChatGPT"])
    }

    func testRelativeDateAndDurationFormatting() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 15, minute: 0))!
        let today = calendar.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 9, minute: 5))!
        let yesterday = calendar.date(from: DateComponents(year: 2026, month: 11, day: 22, hour: 21, minute: 50))!
        let earlierThisYear = calendar.date(from: DateComponents(year: 2026, month: 11, day: 14, hour: 11, minute: 9))!
        let lastYear = calendar.date(from: DateComponents(year: 2025, month: 8, day: 3, hour: 10, minute: 0))!

        XCTAssertEqual(ProjectHistoryCatalog.formattedDate(today, relativeTo: now, calendar: calendar, isEnglish: false), "今天 09:05")
        XCTAssertEqual(ProjectHistoryCatalog.formattedDate(yesterday, relativeTo: now, calendar: calendar, isEnglish: false), "昨天 21:50")
        XCTAssertEqual(ProjectHistoryCatalog.formattedDate(earlierThisYear, relativeTo: now, calendar: calendar, isEnglish: false), "11月14日")
        XCTAssertEqual(ProjectHistoryCatalog.formattedDate(lastYear, relativeTo: now, calendar: calendar, isEnglish: false), "2025年8月3日")

        XCTAssertEqual(ProjectHistoryCatalog.formattedDate(today, relativeTo: now, calendar: calendar, isEnglish: true), "Today 09:05")
        XCTAssertEqual(ProjectHistoryCatalog.formattedDate(yesterday, relativeTo: now, calendar: calendar, isEnglish: true), "Yesterday 21:50")
        XCTAssertEqual(ProjectHistoryCatalog.formattedDate(earlierThisYear, relativeTo: now, calendar: calendar, isEnglish: true), "Nov 14")
        XCTAssertEqual(ProjectHistoryCatalog.formattedDate(lastYear, relativeTo: now, calendar: calendar, isEnglish: true), "Aug 3, 2025")

        XCTAssertEqual(ProjectHistoryCatalog.formattedDuration(84), "01:24")
        XCTAssertEqual(ProjectHistoryCatalog.formattedDuration(3725), "1:02:05")
    }

    func testThumbnailCacheDoesNotMutateProjectPackageModificationDate() async throws {
        let folder = tempRoot.appendingPathComponent("ThumbSource", isDirectory: true)
        let cacheDir = tempRoot.appendingPathComponent("ThumbCache", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let fixedDate = Date(timeIntervalSince1970: 1_700_050_000)
        let packageURL = try makeProjectPackage(
            in: folder,
            name: "VideoTake",
            title: "视频测试",
            modificationDate: fixedDate,
            includeTinyVideo: true
        )
        let session = RecordingSession(packageURL: packageURL)
        try FileManager.default.setAttributes([.modificationDate: fixedDate], ofItemAtPath: packageURL.path)

        let beforeModDate = (try FileManager.default.attributesOfItem(atPath: packageURL.path)[.modificationDate]) as? Date
        let beforePackageContents = try FileManager.default.contentsOfDirectory(atPath: packageURL.path).sorted()

        let cache = ProjectHistoryThumbnailCache(cacheDirectory: cacheDir, maxConcurrentDecodes: 2, maxDiskEntries: 20)
        let firstPreview = await cache.preview(for: session.screenRecordingURL)
        XCTAssertNotNil(firstPreview.image)
        XCTAssertNotNil(firstPreview.durationSeconds)

        // 清空内存后再次读取，应命中外部磁盘缓存。
        await cache.invalidateAllMemory()
        let secondPreview = await cache.preview(for: session.screenRecordingURL)
        XCTAssertNotNil(secondPreview.image)

        let afterModDate = (try FileManager.default.attributesOfItem(atPath: packageURL.path)[.modificationDate]) as? Date
        let afterPackageContents = try FileManager.default.contentsOfDirectory(atPath: packageURL.path).sorted()
        let cacheFiles = try FileManager.default.contentsOfDirectory(atPath: cacheDir.path)

        XCTAssertEqual(beforeModDate, afterModDate)
        XCTAssertEqual(beforePackageContents, afterPackageContents)
        XCTAssertTrue(cacheFiles.contains(where: { $0.hasSuffix(".jpg") }))
    }

    func testTopFullWidthPanelPlacementAcrossDisplaysAndRecorderOverlap() {
        let mainVisible = NSRect(x: 0, y: 40, width: 1512, height: 900)
        let mainFrame = ProjectHistoryPanelPlacement.frame(in: mainVisible)
        XCTAssertEqual(mainFrame.minX, mainVisible.minX)
        XCTAssertEqual(mainFrame.width, mainVisible.width)
        XCTAssertEqual(mainFrame.maxY, mainVisible.maxY)
        XCTAssertEqual(mainFrame.height, ProjectHistoryPanelPlacement.preferredHeight)

        let compactVisible = NSRect(x: -1280, y: 0, width: 1280, height: 600)
        let compactFrame = ProjectHistoryPanelPlacement.frame(in: compactVisible)
        XCTAssertEqual(compactFrame.minX, -1280)
        XCTAssertEqual(compactFrame.width, 1280)
        XCTAssertEqual(compactFrame.maxY, 600)
        XCTAssertEqual(compactFrame.height, ProjectHistoryPanelPlacement.minimumHeight)

        let bottomRecorder = NSRect(x: 480, y: 120, width: 560, height: 62)
        let topRecorder = NSRect(x: 480, y: 800, width: 560, height: 62)
        XCTAssertFalse(ProjectHistoryPanelPlacement.intersectsRecorderPanel(bottomRecorder, historyFrame: mainFrame))
        XCTAssertTrue(ProjectHistoryPanelPlacement.intersectsRecorderPanel(topRecorder, historyFrame: mainFrame))
    }

    @MainActor
    func testStatusMenuPolicyAndShortcutKeyEquivalent() {
        let setupPolicy = RecorderStatusMenuPolicy(
            phase: .setup,
            hasActiveEditor: false,
            isManualGuideActive: false,
            showsPermissionGate: false
        )
        XCTAssertTrue(setupPolicy.canStartRecording)
        XCTAssertTrue(setupPolicy.canOpenProjectHistory)
        XCTAssertFalse(setupPolicy.showsCurrentWindowFocusItem)

        let recordingPolicy = RecorderStatusMenuPolicy(
            phase: .recording,
            hasActiveEditor: false,
            isManualGuideActive: false,
            showsPermissionGate: false
        )
        XCTAssertFalse(recordingPolicy.canStartRecording)
        XCTAssertFalse(recordingPolicy.canOpenProjectHistory)
        XCTAssertFalse(recordingPolicy.canToggleAudioDefaults)

        let editorPolicy = RecorderStatusMenuPolicy(
            phase: .editor,
            hasActiveEditor: true,
            isManualGuideActive: false,
            showsPermissionGate: false
        )
        XCTAssertTrue(editorPolicy.canStartRecording)
        XCTAssertTrue(editorPolicy.canOpenProjectHistory)
        XCTAssertTrue(editorPolicy.showsCurrentWindowFocusItem)

        let keyEquiv = RecorderStatusMenuController.menuKeyEquivalent(for: .standard)
        XCTAssertEqual(keyEquiv?.key, "r")
        XCTAssertEqual(keyEquiv?.modifiers, [.option])
    }

    @MainActor
    func testStatusMenuDoesNotDuplicateStopOrCancelItemDuringRecordingAndPreparing() throws {
        _ = NSApplication.shared
        let model = AppModel(workspace: ProjectWorkspace(), purpose: .editing)
        let controller = RecorderStatusMenuController(
            model: model,
            installsStatusItem: false,
            onOpenSettings: {},
            onQuit: { _ in }
        )
        defer { controller.invalidate() }

        let menu = NSMenu(title: "MacFlow")
        model.phase = .recording
        controller.rebuildMenu(menu)
        let stopItems = menu.items.filter { $0.title == appLocalized("结束录制") }
        XCTAssertEqual(stopItems.count, 1)
        XCTAssertEqual(stopItems.first?.keyEquivalent, "r")
        XCTAssertEqual(stopItems.first?.keyEquivalentModifierMask, [.option])
        XCTAssertEqual(menu.items.filter { $0.title == appLocalized("暂停录制") }.count, 1)
        XCTAssertEqual(menu.items.filter { $0.title == appLocalized("使用引导…") }.count, 0)

        model.phase = .preparing
        controller.rebuildMenu(menu)
        let cancelItems = menu.items.filter { $0.title == appLocalized("取消准备录制") }
        XCTAssertEqual(cancelItems.count, 1)
        XCTAssertEqual(cancelItems.first?.keyEquivalent, "r")

        let recent = try makeProjectPackage(in: tempRoot, name: "Recent", title: "菜单测试项目",
            modificationDate: Date())
        model.recentProjects = [recent]
        model.phase = .setup
        controller.rebuildMenu(menu)
        XCTAssertFalse(menu.items.contains { $0.representedObject is URL || $0.title == appLocalized("最近项目") })
        let groups = menu.items.split(whereSeparator: { $0.isSeparatorItem }).map { $0.map(\.title) }
        XCTAssertEqual(groups.count, 4)
        XCTAssertEqual(groups.first, ["新建录制…", "录制显示器", "录制窗口", "录制区域", "录制 iOS 设备"].map { appLocalized($0) })
        XCTAssertEqual(groups.dropFirst().first, ["系统声音", "麦克风"].map { appLocalized($0) })
        XCTAssertEqual(groups.dropFirst(2).first?.suffix(3).map { $0 },
            ["打开项目…", "显示录制历史…", "打开成品文件夹"].map { appLocalized($0) })
        XCTAssertEqual(menu.items.filter { $0.title == appLocalized("新建录制…") }.count, 1)
        XCTAssertEqual(menu.items.filter { $0.title == appLocalized("结束录制") }.count, 0)
        XCTAssertEqual(menu.items.filter { $0.title == appLocalized("使用引导…") }.count, 0)
    }

    @MainActor
    func testNewRecordingMenuCentersSetupConsoleInsteadOfAutoStartingLastTarget() {
        XCTAssertEqual(
            WindowCoordinator.newRecordingMenuAction(
                phase: .setup,
                source: nil,
                isBlockedByOnboardingOrPermission: false
            ),
            .presentCenteredConsole
        )
        XCTAssertEqual(
            WindowCoordinator.newRecordingMenuAction(
                phase: .setup,
                source: .area,
                isBlockedByOnboardingOrPermission: false
            ),
            .selectSource(.area)
        )
        XCTAssertEqual(
            WindowCoordinator.newRecordingMenuAction(
                phase: .recording,
                source: nil,
                isBlockedByOnboardingOrPermission: false
            ),
            .stopRecording
        )
        XCTAssertEqual(
            WindowCoordinator.newRecordingMenuAction(
                phase: .preparing,
                source: nil,
                isBlockedByOnboardingOrPermission: false
            ),
            .cancelPreparation
        )
        XCTAssertEqual(
            WindowCoordinator.newRecordingMenuAction(
                phase: .editor,
                source: nil,
                isBlockedByOnboardingOrPermission: false
            ),
            .closeEditorFirst
        )
    }

    func testRecordingOverlayOuterFrameClearsTargetAndProducesCornerBrackets() {
        let bounds = CGRect(x: 0, y: 0, width: 1_920, height: 1_080)
        let target = CGRect(x: 100, y: 120, width: 800, height: 500)
        let outer = CaptureSelectionStyle.recordingOuterFrame(
            for: target,
            in: bounds,
            strokeWidth: CaptureSelectionStyle.recordingCornerLineWidth
        )
        XCTAssertTrue(outer.contains(target))
        XCTAssertGreaterThan(outer.width, target.width)
        XCTAssertGreaterThan(outer.height, target.height)

        let edgeTarget = CGRect(x: 0, y: 0, width: 400, height: 300)
        let clampedOuter = CaptureSelectionStyle.recordingOuterFrame(
            for: edgeTarget,
            in: bounds,
            strokeWidth: CaptureSelectionStyle.recordingCornerLineWidth
        )
        XCTAssertGreaterThan(clampedOuter.minX, bounds.minX)
        XCTAssertGreaterThan(clampedOuter.minY, bounds.minY)

        let brackets = CaptureSelectionStyle.cornerBracketPath(around: outer)
        XCTAssertEqual(brackets.boundingBoxOfPath.integral, outer.integral)

        let displayCornerFrame = CaptureSelectionStyle.displayRecordingCornerFrame(in: bounds)
        XCTAssertEqual(displayCornerFrame, bounds.insetBy(dx: 5, dy: 5))
        let displayBrackets = CaptureSelectionStyle.cornerBracketPath(
            around: displayCornerFrame,
            preferredLength: 22
        )
        XCTAssertEqual(displayBrackets.boundingBoxOfPath.integral, displayCornerFrame.integral)
    }

    func testSetupBarHidesDuringAreaWindowAndDisplaySelectionToPreventControlOverlap() {
        XCTAssertTrue(
            RecorderPanelPolicy.hidesSetupBarForSelection(
                phase: .setup,
                selectionIsActive: true,
                source: .area
            )
        )
        XCTAssertTrue(
            RecorderPanelPolicy.hidesSetupBarForSelection(
                phase: .setup,
                selectionIsActive: true,
                source: .window
            )
        )
        XCTAssertTrue(
            RecorderPanelPolicy.hidesSetupBarForSelection(
                phase: .setup,
                selectionIsActive: true,
                source: .display
            )
        )
        XCTAssertFalse(
            RecorderPanelPolicy.hidesSetupBarForSelection(
                phase: .setup,
                selectionIsActive: true,
                source: .device
            )
        )
        XCTAssertFalse(
            RecorderPanelPolicy.hidesSetupBarForSelection(
                phase: .setup,
                selectionIsActive: false,
                source: .area
            )
        )
    }

    func testAttentionNudgeOnlyRunsWhenSetupConsoleWasAlreadyVisible() {
        XCTAssertFalse(
            RecorderPanelPolicy.shouldNudgeOnAttentionReveal(
                wasVisible: false,
                reducesMotion: false
            )
        )
        XCTAssertTrue(
            RecorderPanelPolicy.shouldNudgeOnAttentionReveal(
                wasVisible: true,
                reducesMotion: false
            )
        )
        XCTAssertFalse(
            RecorderPanelPolicy.shouldNudgeOnAttentionReveal(
                wasVisible: true,
                reducesMotion: true
            )
        )
    }

    func testRecordingFocusHandbackPolicyAcrossAllCaptureSources() {
        let selfPID: pid_t = 100
        let browserPID: pid_t = 200
        let terminalPID: pid_t = 300
        let windows = [
            RecordingFocusWindowCandidate(windowID: 10, ownerPID: selfPID, bounds: CGRect(x: 0, y: 0, width: 1440, height: 900)),
            RecordingFocusWindowCandidate(windowID: 20, ownerPID: browserPID, bounds: CGRect(x: 100, y: 100, width: 800, height: 600)),
            RecordingFocusWindowCandidate(windowID: 30, ownerPID: terminalPID, bounds: CGRect(x: 950, y: 100, width: 400, height: 600)),
        ]

        // 窗口录制：精准激活目标窗口所属应用；录本应用编辑器窗口时保留焦点。
        XCTAssertEqual(
            RecordingFocusHandbackPolicy.resolve(
                source: .window,
                targetWindowID: 30,
                targetRegion: nil,
                visibleWindows: windows,
                currentPID: selfPID,
                selfEditorWindowIDs: [],
                lastExternalPID: browserPID
            ),
            .activateApplication(terminalPID)
        )
        XCTAssertEqual(
            RecordingFocusHandbackPolicy.resolve(
                source: .window,
                targetWindowID: 10,
                targetRegion: nil,
                visibleWindows: windows,
                currentPID: selfPID,
                selfEditorWindowIDs: [10],
                lastExternalPID: browserPID
            ),
            .keepCurrentApplication
        )

        // 区域录制：优先命中覆盖选区中心的最顶层外部窗口。
        XCTAssertEqual(
            RecordingFocusHandbackPolicy.resolve(
                source: .area,
                targetWindowID: nil,
                targetRegion: CGRect(x: 1000, y: 200, width: 300, height: 300),
                visibleWindows: windows,
                currentPID: selfPID,
                selfEditorWindowIDs: [],
                lastExternalPID: browserPID
            ),
            .activateApplication(terminalPID)
        )

        // 显示器录制：命中屏幕内最顶层外部窗口。
        XCTAssertEqual(
            RecordingFocusHandbackPolicy.resolve(
                source: .display,
                targetWindowID: nil,
                targetRegion: CGRect(x: 0, y: 0, width: 1440, height: 900),
                visibleWindows: windows,
                currentPID: selfPID,
                selfEditorWindowIDs: [],
                lastExternalPID: terminalPID
            ),
            .activateApplication(browserPID)
        )

        // 设备录制或空区域：回退到最近活跃的外部应用；无外部应用时主动让出焦点。
        XCTAssertEqual(
            RecordingFocusHandbackPolicy.resolve(
                source: .device,
                targetWindowID: nil,
                targetRegion: nil,
                visibleWindows: windows,
                currentPID: selfPID,
                selfEditorWindowIDs: [],
                lastExternalPID: terminalPID
            ),
            .activateApplication(terminalPID)
        )
        XCTAssertEqual(
            RecordingFocusHandbackPolicy.resolve(
                source: .device,
                targetWindowID: nil,
                targetRegion: nil,
                visibleWindows: [],
                currentPID: selfPID,
                selfEditorWindowIDs: [],
                lastExternalPID: nil
            ),
            .deactivateCurrentApplication
        )
    }

    private func makeProjectPackage(
        in parent: URL,
        name: String,
        title: String,
        modificationDate: Date,
        includeTinyVideo: Bool = false
    ) throws -> URL {
        let packageURL = parent.appendingPathComponent("\(name).\(ProjectPackageFormat.fileExtension)", isDirectory: true)
        let mediaURL = packageURL.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: mediaURL, withIntermediateDirectories: true)

        var project = RecorderProject(title: title, createdAt: modificationDate)
        if includeTinyVideo {
            let videoURL = mediaURL.appendingPathComponent("screen-0001.mp4")
            try writeSingleFrameMP4(to: videoURL)
            project.media = .init(screen: ProjectMediaReference(relativePath: "media/screen-0001.mp4"))
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(project)
        try data.write(to: packageURL.appendingPathComponent("project.json"), options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: modificationDate], ofItemAtPath: packageURL.path)
        return packageURL
    }

    private func writeSingleFrameMP4(to url: URL) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 64,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 64,
                kCVPixelBufferHeightKey as String: 64,
            ]
        )
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
        XCTAssertEqual(status, kCVReturnSuccess)
        if let buffer {
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                memset(base, 0x60, CVPixelBufferGetDataSize(buffer))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: .zero))
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: 30, timescale: 30)))
        }
        input.markAsFinished()

        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting {
            semaphore.signal()
        }
        semaphore.wait()
        XCTAssertEqual(writer.status, .completed)
    }

    @MainActor
    func testRecentMenuBuilderShowsTopThreeInlineAndMovesOverflowToSubmenu() {
        let entries = (1...5).map { index in
            RecentProjectSummary(
                url: tempRoot.appendingPathComponent("Take-\(index).\(ProjectPackageFormat.fileExtension)", isDirectory: true),
                title: "录制项目 \(index)",
                hasAuthoredTitle: true,
                isEdited: false,
                modificationDate: nil
            )
        }
        let target = NSObject()
        let action = #selector(NSObject.description)

        let compactMenu = NSMenu(title: "Compact")
        RecorderRecentMenuBuilder.appendRecentSection(
            to: compactMenu,
            entries: Array(entries.prefix(3)),
            target: target,
            openProjectAction: action
        )
        XCTAssertEqual(compactMenu.items.filter { $0.representedObject != nil }.map(\.title), ["录制项目 1", "录制项目 2", "录制项目 3"])
        XCTAssertNil(compactMenu.items.first(where: { $0.title == appLocalized("更多项目") }))

        let overflowMenu = NSMenu(title: "Overflow")
        RecorderRecentMenuBuilder.appendRecentSection(
            to: overflowMenu,
            entries: entries,
            target: target,
            openProjectAction: action
        )
        XCTAssertEqual(overflowMenu.items.filter { $0.representedObject != nil }.map(\.title), ["录制项目 1", "录制项目 2", "录制项目 3"])
        let moreItem = overflowMenu.items.first(where: { $0.title == appLocalized("更多项目") })
        XCTAssertEqual(moreItem?.submenu?.items.map(\.title), ["录制项目 4", "录制项目 5"])
        XCTAssertFalse(overflowMenu.items.contains { $0.title.contains(ProjectPackageFormat.fileExtension) })
    }
}
