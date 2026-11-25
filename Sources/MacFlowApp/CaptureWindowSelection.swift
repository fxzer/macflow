import AppKit
import CoreText
import RecorderCore
import ScreenCaptureKit
import SwiftUI

struct CaptureWindowInfo: Identifiable, Equatable, Sendable {
    let id: UInt32
    let title: String
    let applicationName: String
    let applicationBundleIdentifier: String?
    let applicationProcessID: pid_t
    let frame: CGRect

    var pickerLabel: String {
        title.isEmpty ? applicationName : "\(applicationName) · \(title)"
    }

    @MainActor
    static func available() async throws -> [CaptureWindowInfo] {
        let content = try await SCShareableContent.excludingDesktopWindows(
            true,
            // Full-screen windows live in separate Spaces. Keep their exact
            // identities in the catalog; CGWindowList still restricts hover
            // and clicks to the frontmost visible window under the pointer.
            onScreenWindowsOnly: false
        )
        let ignoredSystemApplications: Set<String> = [
            "com.apple.dock",
            "com.apple.WindowManager",
            "com.apple.controlcenter",
            "com.apple.notificationcenterui",
        ]
        return content.windows
            .filter { window in
                let bundleIdentifier = window.owningApplication?.bundleIdentifier
                guard window.windowID != 0,
                      window.frame.width >= 160,
                      window.frame.height >= 100,
                      window.owningApplication?.processID != getpid()
                        || CaptureEditorWindows.shared.includes(window.windowID),
                      !ignoredSystemApplications.contains(bundleIdentifier ?? "")
                else { return false }
                return window.owningApplication != nil
            }
            .map { window in
                CaptureWindowInfo(
                    id: window.windowID,
                    title: window.title ?? "",
                    applicationName: window.owningApplication?.applicationName ?? appLocalized("应用窗口"),
                    applicationBundleIdentifier: window.owningApplication?.bundleIdentifier,
                    applicationProcessID: window.owningApplication?.processID ?? 0,
                    frame: window.frame
                )
            }
            .sorted { left, right in
                left.pickerLabel.localizedStandardCompare(right.pickerLabel) == .orderedAscending
            }
    }
}

let windowSelectionOverlayIdentifier = NSUserInterfaceItemIdentifier(
    "cn.laogou.macflow.window-selection-overlay"
)

@MainActor
final class CaptureWindowSelector {
    private struct PendingSelectionClick {
        let token: CaptureSelectionToken
        let generation: UInt64
        let screenPoint: CGPoint
        let windowID: UInt32
    }

    var onSelect: ((CaptureWindowInfo, CaptureSelectionToken) -> Void)?
    var onUnlock: ((CaptureSelectionToken) -> Void)?
    var onStart: ((CaptureWindowInfo, CaptureSelectionToken) -> Void)?
    var onCancel: ((CaptureSelectionToken) -> Void)?

    private var overlayPanels: [WindowSelectionPanel] = []
    private var pollingTask: Task<Void, Never>?
    private var localKeyMonitor: Any?
    private var screenParametersObserver: NSObjectProtocol?
    private var globalKeyMonitor: Any?
    private var windows: [CaptureWindowInfo] = []
    // Hover is presentation only; selectedWindowID owns the confirmed identity.
    private var hoveredWindow: CaptureWindowInfo?
    private var selectedWindowID: UInt32?
    private var pointerScreenIndex: Int?
    private var pendingSelectionClick: PendingSelectionClick?
    private var selectionClickGeneration: UInt64 = 0
    private var refreshCounter = 0
    private var isRecordingHighlight = false
    private var activeToken: CaptureSelectionToken?
    private var trackedGeometry: CaptureWindowGeometry?
    private let transition = CaptureSelectionTransition()
    private let geometryLookup: @MainActor (UInt32) -> CaptureWindowGeometry?

    init(
        geometryLookup: @escaping @MainActor (UInt32) -> CaptureWindowGeometry?
            = CaptureWindowGeometryLookup.live(windowID:)
    ) {
        self.geometryLookup = geometryLookup
    }

    func start(token: CaptureSelectionToken) {
        stop()
        activeToken = token
        isRecordingHighlight = false
        selectedWindowID = nil
        trackedGeometry = nil
        createOverlayPanels(token: token)
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshScreenLayout() }
        }
        installSelectionKeyMonitor(token: token)
        makePointerScreenOverlayKey()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                await self.refreshAndTrackSelection(token: token)
                try? await Task.sleep(for: .milliseconds(75))
            }
        }
    }

    func stop(preservingRetiringPanels: Bool = false) {
        closeSelection(animated: false)
        if !preservingRetiringPanels { transition.finishImmediately() }
    }

    private func closeSelection(animated: Bool) {
        activeToken = nil
        invalidatePendingSelectionClick()
        pollingTask?.cancel()
        pollingTask = nil
        removeSelectionKeyMonitor()
        if let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
            self.screenParametersObserver = nil
        }
        let retiringPanels = overlayPanels
        overlayPanels = []
        windows = []
        hoveredWindow = nil
        selectedWindowID = nil
        pointerScreenIndex = nil
        refreshCounter = 0
        isRecordingHighlight = false
        trackedGeometry = nil
        retiringPanels.forEach { $0.prepareForRetirement() }
        transition.retire(retiringPanels, animated: animated)
    }

    func lockSelectionForRecording(windowID: UInt32) {
        invalidatePendingSelectionClick()
        guard let geometry = validGeometry(for: windowID),
              let selected = windows.first(where: { $0.id == windowID })
                ?? hoveredWindow.flatMap({ $0.id == windowID ? $0 : nil })
                ?? recordingGuideWindow(windowID: windowID, geometry: geometry) else {
            stop()
            return
        }
        let createsGuidePanels = overlayPanels.isEmpty
        if createsGuidePanels {
            // A new take has no selector session. Rebuild only the guide for
            // the original window ID, without selection callbacks or focus.
            overlayPanels = NSScreen.screens.map { WindowSelectionPanel(screen: $0) }
            windows = [selected]
        }
        hoveredWindow = selected
        selectedWindowID = windowID
        activeToken = nil
        pollingTask?.cancel()
        pollingTask = nil
        removeSelectionKeyMonitor()
        isRecordingHighlight = true
        if !createsGuidePanels { transition.settlePresentation(overlayPanels) }
        overlayPanels.forEach {
            $0.ignoresMouseEvents = true
            $0.makeFirstResponder(nil)
            $0.resignKey()
            $0.resignMain()
        }
        trackedGeometry = geometry
        updateOverlays(
            for: selected,
            targetFrameOverride: geometry.frame,
            orderFront: !createsGuidePanels
        )
        if createsGuidePanels {
            // The first visible frame is already a noninteractive recording
            // guide; the initial selection hint and card never appear.
            overlayPanels.forEach { transition.present($0) }
        }
    }

    func updateRecordingGeometry(_ geometry: CaptureWindowGeometry?) {
        guard isRecordingHighlight, let selectedWindowID else { return }
        guard let geometry else {
            trackedGeometry = nil
            updateOverlays(for: nil)
            return
        }
        guard geometry.windowID == selectedWindowID,
              let selected = selectedWindow ?? hoveredWindow.flatMap({
                  $0.id == selectedWindowID ? $0 : nil
              }) else { return }
        trackedGeometry = geometry
        hoveredWindow = selected
        updateOverlays(for: selected, targetFrameOverride: geometry.frame)
    }

    private var selectedWindow: CaptureWindowInfo? {
        guard let selectedWindowID else { return nil }
        return windows.first(where: { $0.id == selectedWindowID })
    }

    private func createOverlayPanels(token: CaptureSelectionToken) {
        overlayPanels.forEach { $0.orderOut(nil) }
        overlayPanels = NSScreen.screens.map { screen in
            let panel = WindowSelectionPanel(screen: screen)
            panel.onStart = { [weak self] in
                self?.startSelectedWindow(token: token)
            }
            panel.onCancel = { [weak self] in
                self?.cancelSelection(token: token)
            }
            panel.onCanvasClick = { [weak self] point in
                self?.handleSelectionClick(at: point, token: token)
            }
            transition.present(panel)
            return panel
        }
        updateOverlays(for: nil)
    }

    private func refreshScreenLayout() {
        guard let token = activeToken else { return }
        invalidatePendingSelectionClick()
        let retiring = overlayPanels
        overlayPanels = []
        retiring.forEach { $0.prepareForRetirement() }
        transition.retire(retiring, animated: false)
        createOverlayPanels(token: token)
        if let selectedWindow {
            trackedGeometry = validGeometry(for: selectedWindow.id)
            updateOverlays(for: selectedWindow, targetFrameOverride: trackedGeometry?.frame)
        }
        if !isRecordingHighlight { makePointerScreenOverlayKey() }
    }

    private func makePointerScreenOverlayKey() {
        guard let index = CaptureOverlayScreenPolicy.keyScreenIndex(
            pointer: NSEvent.mouseLocation,
            screenFrames: overlayPanels.map(\.frame)
        ) else { return }
        let keyPanel = overlayPanels[index]
        keyPanel.makeKeyAndOrderFront(nil)
        keyPanel.makeKey()
    }

    private func installSelectionKeyMonitor(token: CaptureSelectionToken) {
        removeSelectionKeyMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            if event.keyCode == 53 {
                self?.cancelSelection(token: token)
                return nil
            }
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == 36 || (modifiers.contains(.command)
                && event.charactersIgnoringModifiers?.lowercased() == "r") {
                self?.confirmCurrentSelection()
                return nil
            }
            return event
        }
        // 悬浮主条和选择遮罩均为 nonactivatingPanel，未激活 MacFlow 时本地监听收不到 Esc。
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            guard event.keyCode == 53 else { return }
            Task { @MainActor in
                self?.cancelSelection(token: token)
            }
        }
    }

    private func removeSelectionKeyMonitor() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let globalKeyMonitor {
            NSEvent.removeMonitor(globalKeyMonitor)
            self.globalKeyMonitor = nil
        }
    }

    private func cancelSelection(token: CaptureSelectionToken) {
        guard activeToken == token else { return }
        closeSelection(animated: true)
        onCancel?(token)
    }

    private func refreshAndTrackSelection(token: CaptureSelectionToken) async {
        guard activeToken == token else { return }
        if let pendingSelectionClick,
           !isClickTargetStillValid(pendingSelectionClick) {
            invalidatePendingSelectionClick()
        }
        if windows.isEmpty || refreshCounter % 8 == 0 || pendingSelectionClick != nil {
            let pendingClickAtRefresh = pendingSelectionClick
            let refreshedWindows = try? await CaptureWindowInfo.available()
            guard activeToken == token, !Task.isCancelled else { return }
            // A successful empty catalog means the window disappeared. A
            // transient ScreenCaptureKit error must not impersonate that state.
            if let refreshedWindows {
                windows = refreshedWindows
                if let pendingClickAtRefresh {
                    completeSelectionClick(pendingClickAtRefresh)
                } else if let pendingSelectionClick,
                          windows.contains(where: { $0.id == pendingSelectionClick.windowID }) {
                    // A click made during the initial catalog fetch may use its
                    // exact identity as soon as that identity becomes available.
                    completeSelectionClick(pendingSelectionClick)
                }
            }
        }
        guard activeToken == token, !Task.isCancelled else { return }
        refreshCounter += 1

        if let selectedWindowID {
            let geometry = validGeometry(for: selectedWindowID)
            guard let selectedWindow = CaptureWindowSelectionPolicy.lockedWindow(
                id: selectedWindowID,
                catalog: windows,
                geometry: geometry
            ) else {
                unlockMissingSelection(token: token)
                return
            }
            guard hoveredWindow != selectedWindow || trackedGeometry != geometry else { return }
            hoveredWindow = selectedWindow
            trackedGeometry = geometry
            updateOverlays(for: selectedWindow, targetFrameOverride: geometry?.frame)
            return
        }
        refreshHoverHighlight(token: token)
    }

    private func refreshHoverHighlight(token: CaptureSelectionToken, forceUpdate: Bool = false) {
        guard activeToken == token, !isRecordingHighlight, selectedWindowID == nil else { return }
        let pointer = NSEvent.mouseLocation
        let candidate: CaptureWindowInfo?
        let geometry: CaptureWindowGeometry?
        if let windowID = frontmostWindowID(at: quartzPoint(for: pointer)),
           let window = windows.first(where: { $0.id == windowID }),
           let currentGeometry = validGeometry(for: windowID),
           currentGeometry.frame.contains(pointer) {
            candidate = window
            geometry = currentGeometry
        } else {
            candidate = nil
            geometry = nil
        }
        let nextPointerScreenIndex = CaptureOverlayScreenPolicy.keyScreenIndex(
            pointer: pointer,
            screenFrames: overlayPanels.map(\.frame)
        )
        guard forceUpdate || hoveredWindow != candidate || trackedGeometry != geometry
                || pointerScreenIndex != nextPointerScreenIndex else { return }
        hoveredWindow = candidate
        trackedGeometry = geometry
        pointerScreenIndex = nextPointerScreenIndex
        updateOverlays(for: candidate, targetFrameOverride: geometry?.frame)
    }

    private func frontmostWindowID(at quartzPoint: CGPoint) -> UInt32? {
        guard let windowDescriptions = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return nil }

        for description in windowDescriptions {
            let ownerPID = (description[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            let windowID = (description[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0
            let layer = (description[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            let alpha = (description[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0
            guard ownerPID != getpid() || CaptureEditorWindows.shared.includes(windowID),
                  layer == 0, alpha > 0.01,
                  let boundsDictionary = description[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(
                      dictionaryRepresentation: boundsDictionary as CFDictionary
                  ),
                  bounds.contains(quartzPoint)
            else { continue }

            // Snapshot the exact visible surface at the event point. Catalog
            // validation happens later and never falls through to a window
            // hidden behind an unavailable target.
            return windowID
        }
        return nil
    }

    func confirmCurrentSelection() {
        guard let token = activeToken else { return }
        if selectedWindowID == nil, hoveredWindow != nil {
            handleSelectionClick(at: NSEvent.mouseLocation, token: token)
        } else {
            startSelectedWindow(token: token)
        }
    }

    private func startSelectedWindow(token: CaptureSelectionToken) {
        guard activeToken == token else { return }
        guard let selectedWindow else { return }
        hoveredWindow = selectedWindow
        lockSelectionForRecording(windowID: selectedWindow.id)
        onSelect?(selectedWindow, token)
        onStart?(selectedWindow, token)
    }

    private func handleSelectionClick(
        at screenPoint: CGPoint,
        token: CaptureSelectionToken
    ) {
        guard activeToken == token else { return }
        guard !isRecordingHighlight else { return }
        invalidatePendingSelectionClick()

        if let selectedWindowID {
            let geometry = validGeometry(for: selectedWindowID)
            guard let selectedWindow = CaptureWindowSelectionPolicy.lockedWindow(
                id: selectedWindowID,
                catalog: windows,
                geometry: geometry
            ), let geometry else {
                unlockMissingSelection(token: token)
                return
            }
            guard !geometry.frame.contains(screenPoint) else {
                hoveredWindow = selectedWindow
                trackedGeometry = geometry
                updateOverlays(for: selectedWindow, targetFrameOverride: geometry.frame)
                return
            }
            unlockMissingSelection(token: token)
            return
        }

        guard let windowID = frontmostWindowID(at: quartzPoint(for: screenPoint)) else { return }
        let click = PendingSelectionClick(
            token: token,
            generation: selectionClickGeneration,
            screenPoint: screenPoint,
            windowID: windowID
        )
        pendingSelectionClick = click
        if windows.contains(where: { $0.id == windowID }) {
            completeSelectionClick(click)
        }
    }

    private func completeSelectionClick(_ click: PendingSelectionClick) {
        guard activeToken == click.token, !isRecordingHighlight,
              selectedWindowID == nil,
              pendingSelectionClick?.generation == click.generation,
              selectionClickGeneration == click.generation else { return }
        pendingSelectionClick = nil
        guard let window = windows.first(where: { $0.id == click.windowID }),
              let geometry = validGeometry(for: click.windowID),
              geometry.frame.contains(click.screenPoint),
              frontmostWindowID(at: quartzPoint(for: click.screenPoint)) == click.windowID else { return }
        hoveredWindow = window
        selectedWindowID = window.id
        trackedGeometry = geometry
        onSelect?(window, click.token)
        guard activeToken == click.token,
              selectionClickGeneration == click.generation,
              selectedWindowID == window.id else { return }
        updateOverlays(for: window, targetFrameOverride: geometry.frame)
    }

    private func isClickTargetStillValid(_ click: PendingSelectionClick) -> Bool {
        activeToken == click.token && selectionClickGeneration == click.generation
            && validGeometry(for: click.windowID)?.frame.contains(click.screenPoint) == true
            && frontmostWindowID(at: quartzPoint(for: click.screenPoint)) == click.windowID
    }

    private func invalidatePendingSelectionClick() {
        selectionClickGeneration &+= 1
        pendingSelectionClick = nil
    }

    private func validGeometry(for windowID: UInt32) -> CaptureWindowGeometry? {
        guard let geometry = geometryLookup(windowID), geometry.windowID == windowID,
              geometry.frame.minX.isFinite, geometry.frame.minY.isFinite,
              geometry.frame.width.isFinite, geometry.frame.height.isFinite,
              geometry.frame.width > 0, geometry.frame.height > 0 else { return nil }
        return geometry
    }

    private func recordingGuideWindow(
        windowID: UInt32,
        geometry: CaptureWindowGeometry
    ) -> CaptureWindowInfo? {
        guard geometry.windowID == windowID,
              let descriptions = CGWindowListCopyWindowInfo(
                [.optionIncludingWindow, .excludeDesktopElements],
                CGWindowID(windowID)
              ) as? [[String: Any]],
              let description = descriptions.first(where: {
                ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == windowID
              }),
              (description[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
              let ownerPID = (description[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
              ownerPID != getpid() || CaptureEditorWindows.shared.includes(windowID) else { return nil }
        let application = NSRunningApplication(processIdentifier: ownerPID)
        let frame = geometry.frame
        return CaptureWindowInfo(
            id: windowID,
            title: description[kCGWindowName as String] as? String ?? "",
            applicationName: application?.localizedName
                ?? description[kCGWindowOwnerName as String] as? String
                ?? appLocalized("应用窗口"),
            applicationBundleIdentifier: application?.bundleIdentifier,
            applicationProcessID: ownerPID,
            frame: CGRect(
                x: frame.minX,
                y: CGDisplayBounds(CGMainDisplayID()).height - frame.maxY,
                width: frame.width,
                height: frame.height
            )
        )
    }

    private func unlockMissingSelection(token: CaptureSelectionToken) {
        guard activeToken == token, selectedWindowID != nil else { return }
        invalidatePendingSelectionClick()
        selectedWindowID = nil
        hoveredWindow = nil
        trackedGeometry = nil
        onUnlock?(token)
        guard activeToken == token, selectedWindowID == nil else { return }
        refreshHoverHighlight(token: token, forceUpdate: true)
    }

    private func updateOverlays(
        for window: CaptureWindowInfo?,
        targetFrameOverride: CGRect? = nil,
        orderFront: Bool = true
    ) {
        let targetFrame = targetFrameOverride ?? window.map { appKitFrame(for: $0.frame) }
        let controlPanel = targetFrame.flatMap { target in
            CaptureOverlayScreenPolicy.largestIntersectionIndex(
                targetFrame: target,
                screenFrames: overlayPanels.map(\.frame)
            ).map { overlayPanels[$0] }
        }

        let pointerPanelIndex = CaptureOverlayScreenPolicy.keyScreenIndex(
            pointer: NSEvent.mouseLocation,
            screenFrames: overlayPanels.map(\.frame)
        )
        let pointerPanel = pointerPanelIndex.map { overlayPanels[$0] }

        for panel in overlayPanels {
            let localCutout = targetFrame.map {
                $0.offsetBy(dx: -panel.frame.minX, dy: -panel.frame.minY)
                    .intersection(panel.contentView?.bounds ?? .zero)
            }
            let showsControls = !isRecordingHighlight
                && selectedWindowID == window?.id
                && selectedWindowID != nil
                && window != nil
                && panel === controlPanel
            let showsHint = !isRecordingHighlight && !showsControls && panel === pointerPanel
            panel.update(
                cutoutFrame: localCutout,
                window: window,
                showsControls: showsControls,
                showsHint: showsHint,
                selectionLocked: selectedWindowID != nil,
                recordingHighlight: isRecordingHighlight
            )
            if orderFront { panel.orderFrontRegardless() }
        }
    }

    private func quartzPoint(for appKitPoint: CGPoint) -> CGPoint {
        CGPoint(
            x: appKitPoint.x,
            y: CGDisplayBounds(CGMainDisplayID()).height - appKitPoint.y
        )
    }

    private func appKitFrame(for quartzFrame: CGRect) -> CGRect {
        let mainDisplayHeight = CGDisplayBounds(CGMainDisplayID()).height
        return CGRect(
            x: quartzFrame.minX,
            y: mainDisplayHeight - quartzFrame.maxY,
            width: quartzFrame.width,
            height: quartzFrame.height
        )
    }
}

private final class WindowSelectionPanel: NSPanel {
    var onStart: (() -> Void)? { didSet { selectionView.onStart = onStart } }
    var onCancel: (() -> Void)? { didSet { selectionView.onCancel = onCancel } }
    var onCanvasClick: ((CGPoint) -> Void)?

    private let selectionView = WindowSelectionOverlayView()
    private var retiring = false
    private var recordingGuide = false

    init(screen: NSScreen) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        setFrame(screen.frame, display: false)
        identifier = windowSelectionOverlayIdentifier
        appearance = nil
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = CaptureWindowLevelPolicy.level(for: .selectionOverlay)
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .ignoresCycle]
        sharingType = .readOnly
        selectionView.frame = CGRect(origin: .zero, size: screen.frame.size)
        selectionView.autoresizingMask = [.width, .height]
        contentView = selectionView
        ignoresMouseEvents = false
        selectionView.onCanvasClick = { [weak self] localPoint in
            guard let self else { return }
            self.onCanvasClick?(CGPoint(
                x: self.frame.minX + localPoint.x,
                y: self.frame.minY + localPoint.y
            ))
        }
    }

    override var canBecomeKey: Bool { !retiring && !recordingGuide }
    override var canBecomeMain: Bool { false }

    func prepareForRetirement() {
        retiring = true
        onStart = nil
        onCancel = nil
        onCanvasClick = nil
        selectionView.prepareForRetirement()
    }

    func update(
        cutoutFrame: CGRect?,
        window: CaptureWindowInfo?,
        showsControls: Bool,
        showsHint: Bool,
        selectionLocked: Bool,
        recordingHighlight: Bool
    ) {
        recordingGuide = recordingHighlight
        level = CaptureWindowLevelPolicy.level(
            for: recordingHighlight ? .recordingGuideOverlay : .selectionOverlay
        )
        let icon = window.flatMap {
            NSRunningApplication(processIdentifier: $0.applicationProcessID)?.icon
        }
        selectionView.update(
            cutoutFrame: cutoutFrame,
            windowIdentity: window?.id,
            appName: window?.applicationName,
            windowTitle: window?.title,
            windowSize: window?.frame.size,
            appIcon: icon,
            showsControls: showsControls,
            showsHint: showsHint,
            selectionLocked: selectionLocked,
            recordingHighlight: recordingHighlight
        )
        ignoresMouseEvents = recordingHighlight
    }
}
