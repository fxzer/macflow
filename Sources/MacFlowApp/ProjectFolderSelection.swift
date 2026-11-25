import AppKit

extension Notification.Name {
    static let projectFolderDidChange = Notification.Name("MacFlow.projectFolderDidChange")
}

enum ProjectFolderError: LocalizedError {
    case unavailable(URL)
    var errorDescription: String? {
        switch self {
        case .unavailable(let url):
            "保存目录不可用：\(url.path)。请重新连接磁盘或选择项目保存位置。"
        }
    }
}

@MainActor
enum ProjectFolderSelection {
    /// 设置页与录制条共用选择、验证和通知，不各自维护目录副本。
    static func choose() throws -> Bool {
        let panel = NSOpenPanel()
        panel.title = appLocalized("选择项目保存位置")
        panel.prompt = appLocalized("选择")
        panel.message = appLocalized("后续录制的项目会自动保存到所选文件夹。")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = ProjectStore.savedProjectsFolder
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        try ProjectStore.setSavedProjectsFolder(url)
        return true
    }
}
