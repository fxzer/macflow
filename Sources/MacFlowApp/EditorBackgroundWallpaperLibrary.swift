import AppKit
import RecorderCore
import SwiftUI

extension EditorBackgroundInspector {
    var backgroundEnabledToggle: some View {
        let isBackgroundEnabled = !editorStore.project.canvas.usesNoBackground
        return Toggle(
            appLocalized("启用画布背景"),
            isOn: Binding(
                get: { !editorStore.project.canvas.usesNoBackground },
                set: { enabled in
                    var canvas = editorStore.project.canvas
                    guard canvas.usesNoBackground == enabled else { return }
                    if enabled {
                        let fallback = lastStyledBackgroundSource
                            ?? SystemWallpaperLibrary.currentBackgroundSource()
                            ?? .safeFallback
                        canvas.backgroundSource = fallback
                        performEditorCommand {
                            try editorStore.replaceCanvas(with: canvas, actionName: "启用画布背景")
                        }
                    } else {
                        lastStyledBackgroundSource = canvas.backgroundSource
                        canvas.backgroundSource = .none
                        performEditorCommand {
                            try editorStore.replaceCanvas(with: canvas, actionName: "关闭画布背景")
                        }
                    }
                }
            )
        )
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(RecorderStyle.switchTint)
        .help(appLocalized(isBackgroundEnabled
            ? "关闭后为无背景原画直出（不套背景、边距与样机）"
            : "开启后恢复画布背景与边距设置"))
        .accessibilityLabel(appLocalized("启用画布背景"))
        .accessibilityValue(appLocalized(isBackgroundEnabled ? "已开启" : "未开启"))
        .accessibilityIdentifier("editor.background.enabled")
    }

    var wallpaperLibraryGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            wallpaperCategoryPicker

            Group {
                switch selectedWallpaperCategory {
                case .staticImages:
                    staticWallpaperContent
                case .videos:
                    dynamicWallpaperContent
                case .custom:
                    customWallpaperContent
                }
            }
        }
        .padding(isWallpaperDropTargeted ? 4 : 0)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    EditorTheme.selectionTint,
                    style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                )
                .opacity(isWallpaperDropTargeted ? 1 : 0)
        )
        .animation(SpringMotion.quick, value: isWallpaperDropTargeted)
        .dropDestination(for: URL.self) { urls, _ in
            handleDroppedWallpaperURLs(urls)
        } isTargeted: { targeted in
            isWallpaperDropTargeted = targeted
        }
        .task {
            refreshCustomWallpapers()
            synchronizeSystemWallpaperSelection(
                with: editorStore.project.canvas.backgroundSource
            )
            await systemWallpaperCatalog.monitorChanges()
        }
        .onChange(of: systemWallpaperCatalog.assets) { _, _ in
            synchronizeSystemWallpaperSelection(
                with: editorStore.project.canvas.backgroundSource
            )
        }
    }

    private var wallpaperCategoryPicker: some View {
        HStack(spacing: 4) {
            ForEach(WallpaperLibraryCategory.allCases) { category in
                let isSelected = selectedWallpaperCategory == category
                let countBadge = category == .custom && !customWallpapers.isEmpty
                    ? " \(customWallpapers.count)"
                    : ""
                Button {
                    withAnimation(SpringMotion.quick) {
                        selectedWallpaperCategory = category
                    }
                } label: {
                    Text(category.localizedLabel + countBadge)
                        .font(.appUI(size: 11, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? EditorTheme.primaryText : .secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            isSelected ? EditorTheme.chrome(0.11) : Color.clear,
                            in: Capsule(style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("editor.wallpaper.category.\(category.rawValue)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Spacer(minLength: 0)
            if systemWallpaperCatalog.isLoading {
                ProgressView().controlSize(.mini)
            }
        }
    }

    @ViewBuilder
    private var staticWallpaperContent: some View {
        let current = systemWallpaperCatalog.currentDesktopGroup
        let groups = (current.map { [$0] } ?? [])
            + systemWallpaperCatalog.imageGroups.filter { $0.id != current?.id }
        systemGroupGrid(groups)
        if let issue = systemWallpaperCatalog.currentDesktopIssue, current == nil {
            HStack(spacing: 6) {
                Text(issue)
                    .font(.appUI(size: 11))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button(appLocalized("重试")) {
                    Task { await systemWallpaperCatalog.refresh() }
                }
                .font(.appUI(size: 11, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(EditorTheme.selectionTint)
            }
        }
    }

    @ViewBuilder
    private var dynamicWallpaperContent: some View {
        if systemWallpaperCatalog.videoGroups.isEmpty {
            Text(appLocalized("暂无本机动态壁纸"))
                .font(.appUI(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
        } else {
            systemGroupGrid(systemWallpaperCatalog.videoGroups)
        }
    }

    @ViewBuilder
    private var customWallpaperContent: some View {
        if customWallpapers.isEmpty {
            Button(action: chooseWallpaper) {
                VStack(spacing: 6) {
                    EditorSymbol("photo.badge.plus", size: 20)
                        .foregroundStyle(.secondary)
                    Text(appLocalized("导入或拖入图片、视频"))
                        .font(.appUI(size: 12, weight: .medium))
                        .foregroundStyle(EditorTheme.primaryText)
                    Text(appLocalized("支持 PNG、JPG、HEIC、MP4、MOV"))
                        .font(.appUI(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 114)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(EditorTheme.chrome(0.03))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            EditorTheme.chrome(0.18),
                            style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                        )
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("editor.wallpaper.custom-empty-import")
        } else {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                spacing: 12
            ) {
                customWallpaperImportTile
                ForEach(Array(customWallpapers.enumerated()), id: \.element.id) { index, asset in
                    CustomWallpaperCardView(
                        asset: asset,
                        title: customWallpapers.count == 1
                            ? appLocalized("自定义")
                            : String(format: appLocalized("自定义 %d"), index + 1),
                        isSelected: isCustomWallpaperSelected(asset),
                        onSelect: { selectCustomWallpaper(asset) },
                        onRemove: { removeCustomWallpaper(asset) }
                    )
                }
            }
        }
    }

    private var customWallpaperImportTile: some View {
        VStack(spacing: 5) {
            Button(action: chooseWallpaper) {
                Color.clear.aspectRatio(16.0 / 10.0, contentMode: .fit)
                    .overlay {
                        VStack(spacing: 3) {
                            EditorSymbol("plus", size: 14)
                                .font(.appUI(size: 13, weight: .semibold))
                                .foregroundStyle(EditorTheme.primaryText)
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(EditorTheme.chrome(0.03))
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                EditorTheme.chrome(0.20),
                                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                            )
                    }
            }
            .buttonStyle(.editorThumbnail)
            .focusEffectDisabled()
            .help(appLocalized("导入或拖入图片、视频"))
            .accessibilityIdentifier("editor.wallpaper.custom-import-tile")

            Text(appLocalized("导入"))
                .font(.appUI(size: 11))
                .foregroundStyle(EditorTheme.chrome(0.65))
                .lineLimit(1)
                .frame(height: 18)
        }
    }

    func systemGroupGrid(_ groups: [SystemWallpaperGroup], columns: Int = 3) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns),
            spacing: 12
        ) {
            ForEach(groups) { group in systemWallpaperGroupCard(group) }
        }
    }

    @ViewBuilder
    func systemWallpaperGroupCard(_ group: SystemWallpaperGroup) -> some View {
        if let asset = preferredAsset(for: group) {
            let isSelected = group.assets.contains { $0.id == selectedSystemAssetID }
            let displayName = group.isCurrentDesktop
                ? appLocalized("当前桌面")
                : localizedSystemWallpaperLabel(group.name)
            let variantName = localizedSystemWallpaperLabel(asset.variantName)
            VStack(spacing: 5) {
                Button { selectSystemAsset(asset, in: group) } label: {
                    Color.clear.aspectRatio(16.0 / 10.0, contentMode: .fit)
                        .overlay { SystemWallpaperThumbnail(asset: asset) }
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(
                                    isSelected ? EditorTheme.selectionTint : EditorTheme.chrome(0.08),
                                    lineWidth: isSelected ? 2 : 0.75
                                )
                        }
                        .overlay(alignment: .topTrailing) {
                            if isSelected {
                                EditorSymbol("checkmark", size: 9.5)
                                    .font(.appUI(size: 8, weight: .semibold))
                                    // The white media badge needs dark ink in both workspace themes.
                                    .foregroundStyle(.black.opacity(0.84))
                                    .frame(width: 16, height: 16)
                                    .background(.white, in: Circle())
                                    .padding(4)
                            }
                        }
                        .overlay(alignment: .bottomLeading) {
                            if asset.isVideo {
                                EditorSymbol("play.fill", size: 9.5)
                                    .font(.appUI(size: 8))
                                    .foregroundStyle(.white)
                                    .padding(4)
                                    .background(.black.opacity(0.45), in: Circle())
                                    .padding(4)
                            }
                        }
                }
                .buttonStyle(.editorThumbnail)
                .focusEffectDisabled()
                .help("\(displayName) · \(variantName)")
                .accessibilityLabel(String(format: appLocalized("%@，%@"), displayName, variantName))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                // Keep variant switching as a sibling overlay so clicking it never triggers the thumbnail button.
                .overlay(alignment: .bottomTrailing) {
                    if group.assets.count > 1 {
                        WallpaperVariantBadgeMenu(
                            variants: group.assets,
                            selectedAssetID: selectedSystemAssetID,
                            preferredAssetID: asset.id,
                            displayName: displayName,
                            variantName: variantName,
                            localizedLabel: localizedSystemWallpaperLabel
                        ) { variant in
                            selectSystemAsset(variant, in: group)
                        }
                        .padding(5)
                    }
                }

                Text(displayName)
                    .font(.appUI(size: 11))
                    .foregroundStyle(EditorTheme.chrome(0.65))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(height: 18)
            }
            .animation(SpringMotion.quick, value: isSelected)
        }
    }

    private func localizedSystemWallpaperLabel(_ label: String) -> String {
        // The catalog keeps stable descriptors for grouping and color matching.
        // Localize only the display components, including Current Desktop's
        // combined family and appearance label.
        label.components(separatedBy: " · ").map(appLocalized).joined(separator: " · ")
    }

    func preferredAsset(for group: SystemWallpaperGroup) -> SystemWallpaperAsset? {
        if let id = selectedSystemVariantByGroup[group.id],
           let remembered = group.assets.first(where: { $0.id == id }) {
            return remembered
        }
        if let selectedSystemAssetID,
           let selected = group.assets.first(where: { $0.id == selectedSystemAssetID }) {
            return selected
        }
        return group.preferredAsset
    }

    func selectSystemAsset(
        _ asset: SystemWallpaperAsset,
        in group: SystemWallpaperGroup
    ) {
        selectedSystemVariantByGroup[group.id] = asset.id
        selectedSystemAssetID = asset.id
        selectedBackgroundTab = .wallpaper
        var canvas = editorStore.project.canvas
        canvas.backgroundSource = asset.isVideo
            ? .systemVideo(absolutePath: asset.url.path)
            : .systemImage(absolutePath: asset.url.path)
        performEditorCommand {
            try editorStore.replaceCanvas(
                with: canvas,
                actionName: asset.isVideo ? "选择屏保视频" : "选择系统壁纸"
            )
        }
    }

    func chooseWallpaper() {
        guard let source = onChooseWallpaper() else { return }
        applyCustomWallpaperSource(source)
    }

    private func handleDroppedWallpaperURLs(_ urls: [URL]) -> Bool {
        guard let url = urls.first,
              let source = onImportWallpaperURL(url) else {
            return false
        }
        applyCustomWallpaperSource(source)
        return true
    }

    private func applyCustomWallpaperSource(_ source: BackgroundSource) {
        selectedSystemAssetID = nil
        selectedBackgroundTab = .wallpaper
        selectedWallpaperCategory = .custom
        refreshCustomWallpapers()
        var canvas = editorStore.project.canvas
        canvas.backgroundSource = source
        performEditorCommand {
            try editorStore.replaceCanvas(with: canvas, actionName: "选择自定义壁纸")
        }
    }

    private func isCustomWallpaperSelected(_ asset: ProjectCustomWallpaperAsset) -> Bool {
        switch editorStore.project.canvas.backgroundSource {
        case let .projectImage(relativePath), let .projectVideo(relativePath):
            return relativePath == asset.relativePath
        default:
            return false
        }
    }

    private func selectCustomWallpaper(_ asset: ProjectCustomWallpaperAsset) {
        selectedSystemAssetID = nil
        selectedBackgroundTab = .wallpaper
        selectedWallpaperCategory = .custom
        var canvas = editorStore.project.canvas
        canvas.backgroundSource = asset.isVideo
            ? .projectVideo(relativePath: asset.relativePath)
            : .projectImage(relativePath: asset.relativePath)
        performEditorCommand {
            try editorStore.replaceCanvas(with: canvas, actionName: "选择自定义壁纸")
        }
    }

    private func removeCustomWallpaper(_ asset: ProjectCustomWallpaperAsset) {
        if isCustomWallpaperSelected(asset) {
            var canvas = editorStore.project.canvas
            canvas.backgroundSource = SystemWallpaperLibrary.currentBackgroundSource()
                ?? .safeFallback
            do {
                try editorStore.replaceCanvas(with: canvas, actionName: "移除自定义壁纸")
            } catch {
                onError(error.localizedDescription)
                return
            }
        }
        do {
            try onRemoveCustomWallpaper(asset.relativePath)
            refreshCustomWallpapers()
        } catch {
            onError(error.localizedDescription)
        }
    }

    func refreshCustomWallpapers() {
        customWallpapers = onListCustomWallpapers()
    }

    func synchronizeBackgroundNavigation(with source: BackgroundSource) {
        if !source.isNone {
            lastStyledBackgroundSource = source
        }
        switch source {
        case .none:
            selectedSystemAssetID = nil
        case .pattern:
            selectedSystemAssetID = nil
            selectedBackgroundTab = .pattern
        case .dynamicFlow:
            selectedSystemAssetID = nil
            selectedBackgroundTab = .dynamic
        case .projectImage, .projectVideo:
            selectedSystemAssetID = nil
            selectedBackgroundTab = .wallpaper
            selectedWallpaperCategory = .custom
        case let .systemImage(absolutePath):
            selectedBackgroundTab = .wallpaper
            selectedWallpaperCategory = .staticImages
            synchronizeSelectedSystemAsset(at: absolutePath)
        case let .systemVideo(absolutePath):
            selectedBackgroundTab = .wallpaper
            selectedWallpaperCategory = .videos
            synchronizeSelectedSystemAsset(at: absolutePath)
        }
    }

    /// Loading the system catalog finishes after the wallpaper browser is
    /// already visible. At that point only restore the matching system asset;
    /// re-running the full navigation synchronizer would read the project's
    /// current background (for example `.dynamicFlow`) and bounce the user's
    /// freshly selected "壁纸" tab straight back to another tab.
    func synchronizeSystemWallpaperSelection(with source: BackgroundSource) {
        let absolutePath: String
        switch source {
        case let .systemImage(path), let .systemVideo(path):
            absolutePath = path
        default:
            return
        }
        synchronizeSelectedSystemAsset(at: absolutePath)
    }

    private func synchronizeSelectedSystemAsset(at absolutePath: String) {
        let normalized = URL(fileURLWithPath: absolutePath)
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path
        selectedSystemAssetID = systemWallpaperCatalog.assets.first(where: {
            $0.url.standardizedFileURL.resolvingSymlinksInPath().path == normalized
        })?.id
    }
}
