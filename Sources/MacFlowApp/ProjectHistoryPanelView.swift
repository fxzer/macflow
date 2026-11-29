import AppKit
import SwiftUI

/// 录制历史面板视图状态（负责异步扫描、过滤、键盘选中与任务取消）。
@MainActor
final class ProjectHistoryViewModel: ObservableObject {
    @Published var items: [ProjectHistoryItem] = []
    @Published var searchText = "" {
        didSet { reconcileSelection() }
    }
    @Published var selectedItemID: String?
    @Published var keyboardSelectionID: String?
    @Published var renamingItemID: String?
    @Published var isLoading = false
    @Published var isClearingAll = false
    @Published var focusSearchTrigger: UInt64 = 0
    @Published var statusNotice: String?

    private var refreshTask: Task<Void, Never>?
    private var refreshGeneration: UInt64 = 0

    var filteredItems: [ProjectHistoryItem] {
        ProjectHistoryCatalog.filter(items, query: searchText)
    }

    var selectedItem: ProjectHistoryItem? {
        let visible = filteredItems
        if let selectedItemID,
           let matched = visible.first(where: { $0.id == selectedItemID }) {
            return matched
        }
        return visible.first
    }

    func refresh(model: AppModel) {
        refreshTask?.cancel()
        refreshGeneration &+= 1
        let generation = refreshGeneration
        if items.isEmpty { isLoading = true }
        let remembered = ProjectStore.rememberedRecentProjectPaths()
        let folder = ProjectStore.savedProjectsFolder

        let loader = Task.detached(priority: .userInitiated) {
            ProjectHistoryCatalog.loadItems(
                limit: ProjectHistoryCatalog.defaultLimit,
                recentPaths: remembered,
                projectsFolder: folder
            )
        }
        refreshTask = Task { @MainActor [weak self, weak model] in
            let loaded = await withTaskCancellationHandler {
                await loader.value
            } onCancel: {
                loader.cancel()
            }
            guard let self, !Task.isCancelled, self.refreshGeneration == generation else { return }
            self.items = loaded
            self.isLoading = false
            self.reconcileSelection()
            model?.refreshRecentProjects()
        }
    }

    func clearTransientState() {
        searchText = ""
        renamingItemID = nil
        statusNotice = nil
        reconcileSelection()
    }

    func cancelPendingLoads() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    func requestSearchFocus() {
        focusSearchTrigger &+= 1
    }

    func moveSelection(delta: Int) {
        let visible = filteredItems
        guard !visible.isEmpty else {
            selectedItemID = nil
            return
        }
        guard let currentID = selectedItemID,
              let index = visible.firstIndex(where: { $0.id == currentID }) else {
            selectedItemID = delta >= 0 ? visible.first?.id : visible.last?.id
            keyboardSelectionID = selectedItemID
            return
        }
        let nextIndex = min(max(index + delta, 0), visible.count - 1)
        selectedItemID = visible[nextIndex].id
        keyboardSelectionID = selectedItemID
    }

    private func reconcileSelection() {
        let visible = filteredItems
        if let selectedItemID, visible.contains(where: { $0.id == selectedItemID }) {
            return
        }
        selectedItemID = visible.first?.id
    }
}

/// 顶部全宽录制历史下拉抽屉主视图。
struct ProjectHistoryPanelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var viewModel: ProjectHistoryViewModel
    let onClose: () -> Void
    let onOpenProject: (URL) -> Void
    let onOpenProjectsFolder: () -> Void
    let onOpenExportsFolder: () -> Void
    let onRecoverInterrupted: () -> Void
    let onStartNewRecording: () -> Void
    let onCommitRename: (ProjectHistoryItem, String) -> Void
    let onRequestTrash: (ProjectHistoryItem) -> Void
    let onRequestClearAll: () -> Void

    @FocusState private var isSearchFocused: Bool
    @State private var isClearAllHovered = false

    var body: some View {
        // 触发 Observation 依赖，使中英文实时切换后相对日期立即重绘。
        let isEnglish = AppLocalization.shared.locale.identifier.lowercased().hasPrefix("en")
        let visibleItems = viewModel.filteredItems

        VStack(spacing: 0) {
            headerBar(totalCount: viewModel.items.count)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 10)

            if let notice = viewModel.statusNotice, !notice.isEmpty {
                noticeBanner(notice)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }

            contentArea(visibleItems: visibleItems, isEnglish: isEnglish)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(RecorderStyle.ink)
        .background {
            ZStack {
                ProjectHistoryBackdropBlurView()
                RecorderStyle.glassTint
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(RecorderStyle.line)
                    .frame(height: 0.75)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .projectFolderDidChange)) { _ in
            viewModel.refresh(model: model)
        }
        .onChange(of: viewModel.focusSearchTrigger) { _, _ in
            isSearchFocused = true
        }
        .appControlFocusAppearance()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("project.history.panel")
    }

    private func headerBar(totalCount: Int) -> some View {
        HStack(spacing: 10) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(RecorderStyle.muted)
                    .frame(width: 26, height: 26)
                    .background(RecorderStyle.well, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 13))
            .help(appLocalized("关闭录制历史"))
            .accessibilityLabel(appLocalized("关闭录制历史"))
            .accessibilityIdentifier("project.history.close")

            HStack(spacing: 7) {
                Text(appLocalized("录制历史"))
                    .font(.appUI(size: 13.5, weight: .semibold))
                    .foregroundStyle(RecorderStyle.ink)
                if totalCount > 0 {
                    Text("\(totalCount)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(RecorderStyle.muted)
                        .padding(.horizontal, 7)
                        .frame(height: 19)
                        .background(RecorderStyle.well, in: Capsule())
                }
            }

            if !model.recoverableProjects.isEmpty {
                Button(action: onRecoverInterrupted) {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(appLocalized("恢复中断录制"))
                            .font(.appUI(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(RecorderStyle.amberInk)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(RecorderStyle.amberInk.opacity(0.14), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 13))
                .accessibilityIdentifier("project.history.recover")
            }

            Spacer(minLength: 12)

            if !viewModel.items.isEmpty {
                clearAllButton
            }

            headerActionButton(
                title: "项目文件夹",
                symbol: "folder",
                identifier: "project.history.open-folder",
                action: onOpenProjectsFolder
            )

            headerActionButton(
                title: "成品文件夹",
                symbol: "folder.badge.gearshape",
                identifier: "project.history.open-exports",
                action: onOpenExportsFolder
            )

            searchField
        }
    }

    private var clearAllButton: some View {
        Button(action: onRequestClearAll) {
            HStack(spacing: 6) {
                Image(systemName: "trash")
                    .font(.system(size: 11.5, weight: .medium))
                Text(appLocalized("清空所有"))
                    .font(.appUI(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(
                RecorderStyle.destructiveInk.opacity(isClearAllHovered ? 1.0 : 0.86)
            )
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(
                RecorderStyle.destructiveInk.opacity(isClearAllHovered ? 0.19 : 0.09),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        RecorderStyle.destructiveInk.opacity(isClearAllHovered ? 0.42 : 0.22),
                        lineWidth: 0.6
                    )
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .animation(SpringMotion.hover, value: isClearAllHovered)
        }
        .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 8))
        .disabled(viewModel.isClearingAll)
        .onHover { isClearAllHovered = $0 }
        .help(appLocalized("将所有录制历史项目移到废纸篓"))
        .accessibilityIdentifier("project.history.clear-all")
    }

    private func headerActionButton(
        title: String,
        symbol: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RecorderStyle.muted)
                Text(appLocalized(title))
                    .font(.appUI(size: 12, weight: .medium))
                    .foregroundStyle(RecorderStyle.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(RecorderStyle.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(RecorderStyle.line, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 8))
        .accessibilityIdentifier(identifier)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(RecorderStyle.faint)
            TextField(appLocalized("搜索项目"), text: $viewModel.searchText)
                .textFieldStyle(.plain)
                .font(.appUI(size: 12))
                .foregroundStyle(RecorderStyle.ink)
                .focused($isSearchFocused)
                .onSubmit {
                    if let target = viewModel.selectedItem {
                        onOpenProject(target.url)
                    }
                }
                .accessibilityIdentifier("project.history.search")
            if !viewModel.searchText.isEmpty {
                Button {
                    viewModel.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(RecorderStyle.faint)
                }
                .buttonStyle(.plain)
                .help(appLocalized("清除搜索"))
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 216, height: 28)
        .background(RecorderStyle.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isSearchFocused ? RecorderStyle.switchTint.opacity(0.65) : RecorderStyle.line,
                    lineWidth: isSearchFocused ? 1 : 0.5
                )
                .allowsHitTesting(false)
        }
    }

    private func noticeBanner(_ notice: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(RecorderStyle.destructiveInk)
            Text(notice)
                .font(.appUI(size: 11.5, weight: .medium))
                .foregroundStyle(RecorderStyle.ink)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button {
                viewModel.statusNotice = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(RecorderStyle.muted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(RecorderStyle.destructiveInk.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private func contentArea(visibleItems: [ProjectHistoryItem], isEnglish: Bool) -> some View {
        if viewModel.isLoading && viewModel.items.isEmpty {
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(appLocalized("正在加载录制历史…"))
                    .font(.appUI(size: 12))
                    .foregroundStyle(RecorderStyle.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.items.isEmpty {
            emptyState
        } else if visibleItems.isEmpty {
            searchEmptyState
        } else {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(visibleItems) { item in
                            ProjectHistoryCardView(
                                item: item,
                                isSelected: viewModel.selectedItemID == item.id,
                                isRenaming: viewModel.renamingItemID == item.id,
                                isEnglish: isEnglish,
                                searchQuery: viewModel.searchText,
                                onOpen: { onOpenProject(item.url) },
                                onSelect: { viewModel.selectedItemID = item.id },
                                onRevealInFinder: {
                                    FinderReveal.select(item.url)
                                },
                                onBeginRename: {
                                    viewModel.selectedItemID = item.id
                                    viewModel.renamingItemID = item.id
                                },
                                onCommitRename: { newTitle in
                                    viewModel.renamingItemID = nil
                                    onCommitRename(item, newTitle)
                                },
                                onCancelRename: {
                                    if viewModel.renamingItemID == item.id {
                                        viewModel.renamingItemID = nil
                                    }
                                },
                                onTrash: {
                                    viewModel.renamingItemID = nil
                                    onRequestTrash(item)
                                }
                            )
                            .id(item.id)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 14)
                }
                .background(ProjectHistoryHorizontalScrollWheelBridge())
                .onChange(of: viewModel.keyboardSelectionID) { _, newID in
                    guard let newID else { return }
                    withAnimation(SpringMotion.quick) {
                        proxy.scrollTo(newID, anchor: .center)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "film.stack")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(RecorderStyle.faint)
            Text(appLocalized("暂无录制历史"))
                .font(.appUI(size: 13, weight: .medium))
                .foregroundStyle(RecorderStyle.muted)
            Button(action: onStartNewRecording) {
                Text(appLocalized("开始新录制"))
                    .font(.appUI(size: 12, weight: .semibold))
                    .foregroundStyle(RecorderStyle.onPrimary)
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .background(RecorderStyle.primaryFill, in: Capsule())
            }
            .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 14))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var searchEmptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(RecorderStyle.faint)
            Text(String(format: appLocalized("没有找到与“%@”相关的项目"), viewModel.searchText))
                .font(.appUI(size: 12.5))
                .foregroundStyle(RecorderStyle.muted)
            Button {
                viewModel.searchText = ""
            } label: {
                Text(appLocalized("清除搜索"))
                    .font(.appUI(size: 11.5, weight: .medium))
                    .foregroundStyle(RecorderStyle.ink)
                    .padding(.horizontal, 12)
                    .frame(height: 24)
                    .background(RecorderStyle.well, in: Capsule())
            }
            .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 12))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ProjectHistoryBackdropBlurView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
