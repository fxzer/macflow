import AppKit
import Foundation

/// Shared recent-projects and export-folder actions for both the Dock menu and
/// the status-bar menu so neither exposes `.macflowproject` suffixes or duplicates
/// menu-construction logic.
@MainActor
enum RecorderRecentMenuBuilder {
    nonisolated static let inlineLimit = 3
    nonisolated static let totalLimit = 12

    static func resolvedEntries(
        model: AppModel?,
        cachedSummaries: [RecentProjectSummary] = []
    ) -> [RecentProjectSummary] {
        var entries: [RecentProjectSummary] = []
        var seenPaths: Set<String> = []

        func appendUnique(_ summary: RecentProjectSummary) {
            let path = summary.url.standardizedFileURL.path
            guard !path.isEmpty,
                  seenPaths.insert(path).inserted,
                  FileManager.default.fileExists(
                      atPath: summary.url.appendingPathComponent("project.json").path
                  ) else {
                return
            }
            entries.append(summary)
        }

        if let model {
            for summary in model.recentProjectSummaries {
                appendUnique(summary)
                if entries.count >= totalLimit { return entries }
            }
            for url in model.recentProjects {
                appendUnique(fallbackSummary(for: url))
                if entries.count >= totalLimit { return entries }
            }
        }
        for summary in cachedSummaries {
            appendUnique(summary)
            if entries.count >= totalLimit { return entries }
        }
        for path in ProjectStore.rememberedRecentProjectPaths() {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            appendUnique(fallbackSummary(for: url))
            if entries.count >= totalLimit { return entries }
        }
        return entries
    }

    static func appendRecentSection(
        to menu: NSMenu,
        entries: [RecentProjectSummary],
        target: AnyObject,
        openProjectAction: Selector,
        enabled: Bool = true
    ) {
        guard !entries.isEmpty else { return }
        menu.addItem(.sectionHeader(title: appLocalized("最近项目")))

        for summary in entries.prefix(inlineLimit) {
            menu.addItem(makeProjectItem(
                summary: summary,
                target: target,
                action: openProjectAction,
                enabled: enabled
            ))
        }

        let overflow = entries.dropFirst(inlineLimit).prefix(totalLimit - inlineLimit)
        if !overflow.isEmpty {
            let moreTitle = appLocalized("更多项目")
            let moreItem = NSMenuItem(title: moreTitle, action: nil, keyEquivalent: "")
            moreItem.image = NSImage(
                systemSymbolName: "ellipsis.circle",
                accessibilityDescription: moreTitle
            )
            moreItem.isEnabled = enabled
            let submenu = NSMenu(title: moreTitle)
            for summary in overflow {
                submenu.addItem(makeProjectItem(
                    summary: summary,
                    target: target,
                    action: openProjectAction,
                    enabled: enabled
                ))
            }
            moreItem.submenu = submenu
            menu.addItem(moreItem)
        }
    }

    static func openExportDirectoryInFinder() {
        let folder = AppPreferences.exportDirectoryURL
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    static func openRecentProject(at url: URL, on model: AppModel?) {
        guard let model else { return }
        WindowCoordinator.hideProjectHistory(animated: false)
        WindowCoordinator.prepareExternalProjectPresentation()
        NSApplication.shared.activate(ignoringOtherApps: true)
        model.requestOpenProject(at: url)
    }

    private static func fallbackSummary(for url: URL) -> RecentProjectSummary {
        RecentProjectSummary(
            url: url.standardizedFileURL,
            title: url.deletingPathExtension().lastPathComponent,
            hasAuthoredTitle: false,
            isEdited: false,
            modificationDate: nil
        )
    }

    private static func makeProjectItem(
        summary: RecentProjectSummary,
        target: AnyObject,
        action: Selector,
        enabled: Bool
    ) -> NSMenuItem {
        let item = NSMenuItem(
            title: summary.displayTitle,
            action: action,
            keyEquivalent: ""
        )
        item.target = target
        item.representedObject = summary.url
        item.isEnabled = enabled
        item.image = NSImage(
            systemSymbolName: "film",
            accessibilityDescription: summary.displayTitle
        )
        return item
    }
}
