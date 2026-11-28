import AppKit
import CoreGraphics
import Foundation
import RecorderCore

/// 屏幕上可见窗口的轻量快照，用于纯逻辑测试焦点归还目标解析。
struct RecordingFocusWindowCandidate: Equatable, Sendable {
    let windowID: UInt32
    let ownerPID: pid_t
    let bounds: CGRect
}

/// 录制开始时前台应用焦点归还纯策略：
/// - 窗口录制：优先归还给被录制窗口所属应用（若录的是本应用编辑器窗口则保留焦点）；
/// - 区域录制：优先归还给覆盖选区中心（或与选区相交）的最顶层外部窗口所属应用；
/// - 显示器录制：优先归还给该显示器上最顶层外部窗口所属应用；
/// - 设备录制或无匹配窗口：回退至进入 MacFlow 前最近活跃的外部应用。
enum RecordingFocusHandbackPolicy {
    enum Decision: Equatable, Sendable {
        case keepCurrentApplication
        case activateApplication(pid_t)
        case deactivateCurrentApplication
    }

    static func resolve(
        source: CaptureSource,
        targetWindowID: UInt32?,
        targetRegion: CGRect?,
        visibleWindows: [RecordingFocusWindowCandidate],
        currentPID: pid_t,
        selfEditorWindowIDs: Set<UInt32>,
        lastExternalPID: pid_t?
    ) -> Decision {
        if source == .window, let targetWindowID {
            if selfEditorWindowIDs.contains(targetWindowID) {
                return .keepCurrentApplication
            }
            if let match = visibleWindows.first(where: { $0.windowID == targetWindowID && $0.ownerPID != currentPID }) {
                return .activateApplication(match.ownerPID)
            }
        }

        if let region = targetRegion, !region.isEmpty {
            let center = CGPoint(x: region.midX, y: region.midY)
            // 按系统从前到后（Z-order）遍历，优先命中覆盖选区中心的最顶层外部窗口。
            if let centerHit = visibleWindows.first(where: { $0.ownerPID != currentPID && $0.bounds.contains(center) }) {
                return .activateApplication(centerHit.ownerPID)
            }
            if let overlapping = visibleWindows.first(where: {
                $0.ownerPID != currentPID && !$0.bounds.intersection(region).isEmpty
            }) {
                return .activateApplication(overlapping.ownerPID)
            }
        }

        if let lastExternalPID, lastExternalPID != currentPID {
            return .activateApplication(lastExternalPID)
        }
        return .deactivateCurrentApplication
    }
}

/// 录制启动/倒计时期间自动将前台激活权交还给被录制应用或外部窗口，
/// 避免用户开始录制后首次点击输入框被“切回应用激活”吃掉。
@MainActor
final class RecordingFocusHandback {
    static let shared = RecordingFocusHandback()

    private var workspaceObserver: NSObjectProtocol?
    private var lastExternalPID: pid_t?

    private init() {}

    func startObserving() {
        guard workspaceObserver == nil else { return }
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != getpid(),
           frontmost.activationPolicy == .regular {
            lastExternalPID = frontmost.processIdentifier
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier
            let isRegular = app?.activationPolicy == .regular
            Task { @MainActor [weak self] in
                guard let self, let pid, isRegular, pid != getpid() else { return }
                self.lastExternalPID = pid
            }
        }
    }

    func stopObserving() {
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
    }

    func yieldFocusForRecording(
        target: CaptureSelectionTarget?,
        configuration: CaptureConfiguration
    ) {
        let source = target?.source ?? configuration.source
        let targetWindowID = resolvedWindowID(target: target, configuration: configuration)
        if source == .window, let targetWindowID, CaptureEditorWindows.shared.includes(targetWindowID) {
            return
        }

        let targetRegion = resolvedQuartzRegion(
            source: source,
            target: target,
            configuration: configuration
        )
        let currentPID = getpid()
        let visibleWindows = Self.snapshotVisibleNormalWindows()
        let editorIDs: Set<UInt32> = targetWindowID.flatMap {
            CaptureEditorWindows.shared.includes($0) ? [$0] : nil
        } ?? []

        // 兜底：若窗口录制目标不在普通列表里（例如刚被遮挡），直接按单窗查询 ownerPID。
        var effectiveWindows = visibleWindows
        if source == .window, let targetWindowID,
           !effectiveWindows.contains(where: { $0.windowID == targetWindowID }),
           let single = Self.singleWindowCandidate(for: targetWindowID) {
            effectiveWindows.insert(single, at: 0)
        }

        let validLastExternalPID: pid_t? = lastExternalPID.flatMap { pid in
            guard let app = NSRunningApplication(processIdentifier: pid),
                  !app.isTerminated,
                  app.activationPolicy == .regular else { return nil }
            return pid
        }

        let decision = RecordingFocusHandbackPolicy.resolve(
            source: source,
            targetWindowID: targetWindowID,
            targetRegion: targetRegion,
            visibleWindows: effectiveWindows,
            currentPID: currentPID,
            selfEditorWindowIDs: editorIDs,
            lastExternalPID: validLastExternalPID
        )

        switch decision {
        case .keepCurrentApplication:
            return
        case let .activateApplication(pid):
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                return
            }
            NSApp.keyWindow?.resignKey()
            if let app = NSRunningApplication(processIdentifier: pid),
               !app.isTerminated,
               app.activate(options: []) {
                return
            }
            if NSApp.isActive { NSApp.deactivate() }
        case .deactivateCurrentApplication:
            guard NSApp.isActive else { return }
            NSApp.keyWindow?.resignKey()
            NSApp.deactivate()
        }
    }

    private func resolvedWindowID(
        target: CaptureSelectionTarget?,
        configuration: CaptureConfiguration
    ) -> UInt32? {
        if case let .window(id, _, _, _) = target { return id }
        return configuration.windowID
    }

    private func resolvedQuartzRegion(
        source: CaptureSource,
        target: CaptureSelectionTarget?,
        configuration: CaptureConfiguration
    ) -> CGRect? {
        switch source {
        case .area:
            let displayID: UInt32?
            let area: NormalizedRect?
            if case let .area(id, _, rect) = target {
                displayID = id ?? configuration.displayID
                area = rect
            } else {
                displayID = configuration.displayID
                area = configuration.area
            }
            guard let displayID, let area else { return nil }
            let constrained = area.constrained()
            let bounds = CGDisplayBounds(displayID)
            guard !bounds.isEmpty else { return nil }
            return CGRect(
                x: bounds.minX + constrained.x * bounds.width,
                y: bounds.minY + constrained.y * bounds.height,
                width: constrained.width * bounds.width,
                height: constrained.height * bounds.height
            )
        case .display:
            let displayID: UInt32?
            if case let .display(id, _) = target {
                displayID = id
            } else {
                displayID = configuration.displayID
            }
            guard let displayID else { return nil }
            let bounds = CGDisplayBounds(displayID)
            return bounds.isEmpty ? nil : bounds
        case .window, .device:
            return nil
        }
    }

    private static func snapshotVisibleNormalWindows() -> [RecordingFocusWindowCandidate] {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return [] }

        var results: [RecordingFocusWindowCandidate] = []
        results.reserveCapacity(list.count)
        for info in list {
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0
            guard layer == 0, alpha > 0.01,
                  let windowID = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width > 1, bounds.height > 1 else { continue }
            results.append(RecordingFocusWindowCandidate(
                windowID: windowID,
                ownerPID: ownerPID,
                bounds: bounds
            ))
        }
        return results
    }

    private static func singleWindowCandidate(for windowID: UInt32) -> RecordingFocusWindowCandidate? {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionIncludingWindow, .excludeDesktopElements],
            CGWindowID(windowID)
        ) as? [[String: Any]],
              let info = list.first,
              let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
              let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: boundsDict) else { return nil }
        return RecordingFocusWindowCandidate(windowID: windowID, ownerPID: ownerPID, bounds: bounds)
    }
}
