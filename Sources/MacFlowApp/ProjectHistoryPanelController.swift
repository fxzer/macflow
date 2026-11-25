import AppKit
import QuartzCore
import SwiftUI

private final class ProjectHistoryFlippedClipView: NSView {
    override var isFlipped: Bool { true }
}

private final class ProjectHistoryHostingView: NSHostingView<ProjectHistoryPanelView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { true }
}

/// 管理顶部全宽录制历史下拉抽屉的展示、动效、外部点击收起与控制条避让。
@MainActor
final class ProjectHistoryPanelController {
    private var panel: ProjectHistoryPanel?
    private var contentContainer: NSView?
    private var hostingView: ProjectHistoryHostingView?
    private let viewModel = ProjectHistoryViewModel()
    private weak var model: AppModel?
    private weak var avoidedRecorderWindow: NSWindow?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var resignActiveObserver: NSObjectProtocol?
    private var animationToken: UInt64 = 0
    private var isClosing = false

    var isVisible: Bool {
        ProjectHistoryPresentationState.shared.isPresented
    }

    func toggle(
        model: AppModel,
        preferredScreen: NSScreen? = nil,
        recorderWindow: NSWindow? = nil
    ) {
        if isVisible {
            hide(animated: true)
        } else {
            show(model: model, preferredScreen: preferredScreen, recorderWindow: recorderWindow)
        }
    }

    func show(
        model: AppModel,
        preferredScreen: NSScreen? = nil,
        recorderWindow: NSWindow? = nil
    ) {
        self.model = model
        RecorderPopoverPresenter.shared.dismiss()
        let screen = preferredScreen
            ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else { return }

        let targetFrame = ProjectHistoryPanelPlacement.frame(in: screen.visibleFrame)
        let window = ensurePanel(for: model, frame: targetFrame)
        isClosing = false
        animationToken &+= 1
        let token = animationToken

        window.setFrame(targetFrame, display: true, animate: false)
        window.contentView?.frame = NSRect(origin: .zero, size: targetFrame.size)
        contentContainer?.frame = NSRect(origin: .zero, size: targetFrame.size)
        hostingView?.frame = NSRect(origin: .zero, size: targetFrame.size)

        applyRecorderAvoidanceIfNeeded(recorderWindow: recorderWindow, historyFrame: targetFrame)
        installDismissMonitors(recorderWindow: recorderWindow)

        viewModel.clearTransientState()
        viewModel.refresh(model: model)
        ProjectHistoryPresentationState.shared.isPresented = true

        NSApplication.shared.activate(ignoringOtherApps: true)
        animateIn(window: window, height: targetFrame.height, token: token)
    }

    func hide(animated: Bool = true) {
        guard panel != nil else {
            ProjectHistoryPresentationState.shared.isPresented = false
            restoreAvoidedRecorderWindow()
            removeDismissMonitors()
            return
        }
        guard !isClosing || !animated else { return }
        isClosing = true
        animationToken &+= 1
        let token = animationToken

        ProjectHistoryPresentationState.shared.isPresented = false
        removeDismissMonitors()
        viewModel.cancelPendingLoads()

        guard let window = panel else {
            restoreAvoidedRecorderWindow()
            return
        }

        let finishHide: @MainActor () -> Void = { [weak self, weak window] in
            guard let self else { return }
            guard self.animationToken == token else { return }
            window?.orderOut(nil)
            window?.ignoresMouseEvents = false
            self.restoreAvoidedRecorderWindow()
            self.isClosing = false
        }

        let reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard animated, window.isVisible, let layer = contentContainer?.layer else {
            finishHide()
            return
        }

        let height = window.frame.height
        window.ignoresMouseEvents = true
        let motion = CABasicAnimation(keyPath: reducesMotion ? "opacity" : "transform.translation.y")
        motion.fromValue = reducesMotion ? 1 : 0
        motion.toValue = reducesMotion ? 0 : -height
        motion.duration = reducesMotion ? 0.12 : 0.22
        motion.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock {
            Task { @MainActor in finishHide() }
        }
        layer.opacity = reducesMotion ? 0 : 1
        layer.transform = reducesMotion
            ? CATransform3DIdentity
            : CATransform3DMakeTranslation(0, -height, 0)
        layer.add(motion, forKey: "project-history-exit")
        CATransaction.commit()
    }

    func shutdown() {
        hide(animated: false)
        panel?.close()
        panel = nil
        contentContainer = nil
        hostingView = nil
        model = nil
    }

    private func ensurePanel(for model: AppModel, frame: NSRect) -> ProjectHistoryPanel {
        if let panel, let hostingView {
            hostingView.rootView = makeRootView(model: model, panel: panel)
            return panel
        }

        let window = ProjectHistoryPanel(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        appLocalizeWindowTitle(window, "录制历史")
        window.identifier = NSUserInterfaceItemIdentifier("macflow.project-history")
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        window.isMovable = false
        window.isMovableByWindowBackground = false
        window.hidesOnDeactivate = false
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = false
        window.level = .floating
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        window.appearance = nil

        window.onEscapeKey = { [weak self] in
            guard let self else { return }
            if self.viewModel.renamingItemID != nil {
                self.viewModel.renamingItemID = nil
            } else if !self.viewModel.searchText.isEmpty {
                self.viewModel.searchText = ""
            } else {
                self.hide(animated: true)
            }
        }
        window.onFocusSearch = { [weak self] in
            self?.viewModel.requestSearchFocus()
        }
        window.onMoveSelection = { [weak self] delta in
            self?.viewModel.moveSelection(delta: delta)
        }
        window.onOpenSelected = { [weak self] in
            guard let self, let item = self.viewModel.selectedItem else { return }
            self.openProject(item.url)
        }

        let root = ProjectHistoryFlippedClipView(frame: NSRect(origin: .zero, size: frame.size))
        root.wantsLayer = true
        root.layer?.masksToBounds = true

        let container = ProjectHistoryFlippedClipView(frame: NSRect(origin: .zero, size: frame.size))
        container.wantsLayer = true
        container.autoresizingMask = [.width, .height]

        let host = ProjectHistoryHostingView(rootView: makeRootView(model: model, panel: window))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]

        container.addSubview(host)
        root.addSubview(container)
        window.contentView = root

        self.panel = window
        self.contentContainer = container
        self.hostingView = host
        return window
    }

    private func makeRootView(model: AppModel, panel: ProjectHistoryPanel) -> ProjectHistoryPanelView {
        ProjectHistoryPanelView(
            model: model,
            viewModel: viewModel,
            onClose: { [weak self] in self?.hide(animated: true) },
            onOpenProject: { [weak self] url in self?.openProject(url) },
            onOpenProjectsFolder: { [weak self] in
                let folder = ProjectStore.savedProjectsFolder
                do { try ProjectStore.validateSavedProjectsFolder() }
                catch { self?.viewModel.statusNotice = error.localizedDescription; return }
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                self?.hide(animated: true)
                NSWorkspace.shared.open(folder)
            },
            onRecoverInterrupted: { [weak self] in
                guard let self, let model = self.model else { return }
                self.hide(animated: true)
                model.recoverMostRecentProject()
            },
            onStartNewRecording: { [weak self] in
                self?.hide(animated: true)
                WindowCoordinator.startNewRecordingFromMenu(source: nil)
            },
            onCommitRename: { [weak self] item, newTitle in
                self?.commitInlineRename(for: item, to: newTitle)
            },
            onRequestTrash: { [weak self, weak panel] item in
                self?.presentTrashDialog(for: item, relativeTo: panel)
            },
            onRequestClearAll: { [weak self, weak panel] in
                self?.presentClearAllDialog(relativeTo: panel)
            }
        )
    }

    private func openProject(_ url: URL) {
        guard let model else { return }
        hide(animated: false)
        WindowCoordinator.prepareExternalProjectPresentation()
        model.requestOpenProject(at: url)
    }

    private func commitInlineRename(for item: ProjectHistoryItem, to newTitle: String) {
        guard let model else { return }
        do {
            let renamedURL = try model.renameProjectFromHistory(at: item.url, to: newTitle)
            viewModel.selectedItemID = renamedURL.standardizedFileURL.path
            viewModel.statusNotice = nil
            viewModel.refresh(model: model)
        } catch {
            viewModel.statusNotice = String(
                format: appLocalized("重命名失败：%@"),
                appErrorDescription(error)
            )
        }
    }

    private func presentTrashDialog(for item: ProjectHistoryItem, relativeTo window: NSWindow?) {
        guard let model else { return }
        if model.isProjectCurrentlyInUse(at: item.url) {
            viewModel.statusNotice = appLocalized("该项目当前正在使用中，请先关闭后再删除。")
            return
        }
        let dialog = AppDialog(
            title: "删除这个项目？",
            message: "项目和其中的录制素材将移到废纸篓，需要时可从废纸篓恢复。",
            symbol: "trash",
            itemTitle: item.displayTitle,
            actions: [
                .init(id: "cancel", title: "取消", role: .cancel),
                .init(id: "delete", title: "移到废纸篓", role: .destructive)
            ]
        )
        AppDialogPresenter.present(dialog, relativeTo: window) { [weak self, weak model] response in
            guard let self, let model, response.actionID == "delete" else { return }
            Task { @MainActor in
                do {
                    try await model.trashProjectFromHistory(at: item.url)
                    self.viewModel.statusNotice = nil
                    self.viewModel.refresh(model: model)
                } catch {
                    self.viewModel.statusNotice = String(
                        format: appLocalized("无法删除项目：%@"),
                        appErrorDescription(error)
                    )
                }
            }
        }
    }

    private func presentClearAllDialog(relativeTo window: NSWindow?) {
        guard let model, !viewModel.items.isEmpty, !viewModel.isClearingAll else { return }
        viewModel.isClearingAll = true
        let paths = ProjectStore.rememberedRecentProjectPaths()
        let folder = ProjectStore.savedProjectsFolder
        Task { @MainActor [weak self, weak model, weak window] in
            let urls = await Task.detached(priority: .userInitiated) {
                ProjectHistoryCatalog.discoverAllProjectURLs(recentPaths: paths, projectsFolder: folder)
            }.value
            guard let self, let model else { return }
            self.viewModel.isClearingAll = false
            guard !urls.isEmpty else {
                self.viewModel.statusNotice = appLocalized("没有可清空的录制历史。")
                return
            }
            self.presentClearAllDialog(urls: urls, model: model, relativeTo: window)
        }
    }

    private func presentClearAllDialog(urls: [URL], model: AppModel, relativeTo window: NSWindow?) {
        let dialog = AppDialog(
            title: "清空所有录制历史？",
            message: String(
                format: appLocalized("将 %d 个项目及素材移到废纸篓（当前正在使用的项目会自动保留），需要时可从废纸篓恢复。"),
                urls.count
            ),
            symbol: "trash",
            actions: [
                .init(id: "cancel", title: "取消", role: .cancel),
                .init(id: "clear-all", title: "全部移到废纸篓", role: .destructive)
            ]
        )
        AppDialogPresenter.present(dialog, relativeTo: window) { [weak self, weak model] response in
            guard let self, let model, response.actionID == "clear-all" else { return }
            self.viewModel.renamingItemID = nil
            self.viewModel.isClearingAll = true
            Task { @MainActor in
                defer { self.viewModel.isClearingAll = false }
                let result = await model.trashProjectsFromHistory(urls)
                self.viewModel.statusNotice = Self.batchTrashNotice(for: result)
                self.viewModel.refresh(model: model)
            }
        }
    }

    static func batchTrashNotice(for result: AppModel.HistoryBatchTrashResult) -> String? {
        if result.failedCount > 0 {
            return String(
                format: appLocalized("已移到废纸篓 %d 个项目，%d 个未能删除。"),
                result.trashedCount, result.failedCount
            )
        }
        if result.skippedInUseCount > 0 {
            return String(
                format: appLocalized("已移到废纸篓 %d 个项目，已保留正在使用的 %d 个项目。"),
                result.trashedCount, result.skippedInUseCount
            )
        }
        return String(format: appLocalized("已将全部 %d 个项目移到废纸篓。"), result.trashedCount)
    }

    private func animateIn(window: ProjectHistoryPanel, height: CGFloat, token: UInt64) {
        guard let layer = contentContainer?.layer else {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.contentView?.layoutSubtreeIfNeeded()
        window.contentView?.displayIfNeeded()

        let motion = CABasicAnimation(keyPath: reducesMotion ? "opacity" : "transform.translation.y")
        motion.fromValue = reducesMotion ? 0 : -height
        motion.toValue = reducesMotion ? 1 : 0
        motion.duration = reducesMotion ? 0.14 : 0.30
        motion.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.85, 0.24, 1)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak window] in
            Task { @MainActor in
                guard let self, self.animationToken == token else { return }
                window?.invalidateShadow()
            }
        }
        layer.opacity = 1
        layer.transform = CATransform3DIdentity
        layer.add(motion, forKey: "project-history-entrance")
        window.makeKeyAndOrderFront(nil)
        CATransaction.commit()
    }

    private func applyRecorderAvoidanceIfNeeded(
        recorderWindow: NSWindow?,
        historyFrame: NSRect
    ) {
        restoreAvoidedRecorderWindow()
        guard let recorderWindow,
              recorderWindow.isVisible,
              ProjectHistoryPanelPlacement.intersectsRecorderPanel(
                  recorderWindow.frame,
                  historyFrame: historyFrame
              ) else { return }
        avoidedRecorderWindow = recorderWindow
        recorderWindow.alphaValue = 0
        recorderWindow.ignoresMouseEvents = true
    }

    private func restoreAvoidedRecorderWindow() {
        guard let avoidedRecorderWindow else { return }
        avoidedRecorderWindow.alphaValue = 1
        avoidedRecorderWindow.ignoresMouseEvents = false
        self.avoidedRecorderWindow = nil
    }

    private func installDismissMonitors(recorderWindow: NSWindow?) {
        removeDismissMonitors()
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !AppDialogPresenter.isPresenting else { return }
                self.hide(animated: true)
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self, weak recorderWindow] event in
            guard let self, let panel = self.panel, self.isVisible else { return event }
            guard !AppDialogPresenter.isPresenting else { return event }
            if event.window === panel { return event }
            // 点击控制条本身交由控制条按钮（如「项目」切换钮或录制模式钮）处理，避免抢先收起。
            if let recorderWindow, event.window === recorderWindow { return event }
            if let eventWindow = event.window, eventWindow.level.rawValue >= NSWindow.Level.popUpMenu.rawValue {
                return event
            }
            self.hide(animated: true)
            return event
        }
        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isVisible, !AppDialogPresenter.isPresenting else { return }
                self.hide(animated: true)
            }
        }
    }

    private func removeDismissMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let resignActiveObserver {
            NotificationCenter.default.removeObserver(resignActiveObserver)
            self.resignActiveObserver = nil
        }
    }
}
