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

    var wallpaperReloadButton: some View {
        Button {
            Task { await systemWallpaperCatalog.refresh() }
        } label: {
            ZStack {
                EditorSymbol("arrow.clockwise", size: 14)
                    .opacity(usesCompactLayout && systemWallpaperCatalog.isLoading ? 0 : 1)
                if usesCompactLayout, systemWallpaperCatalog.isLoading {
                    ProgressView().controlSize(.mini)
                }
            }
            .frame(width: 14, height: 14)
        }
        .buttonStyle(.editorQuiet)
        .disabled(systemWallpaperCatalog.isLoading)
        .help("重新读取本机壁纸")
        .accessibilityLabel("重新读取本机壁纸")
    }

    var wallpaperLibraryGrid: some View {
        systemWallpaperSection
            .task {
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

    @ViewBuilder
    var systemWallpaperSection: some View {
        HStack(spacing: 8) {
            Text(appLocalized("本机壁纸"))
                .font(.appUI(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
            if systemWallpaperCatalog.isLoading {
                ProgressView().controlSize(.mini)
            }
            Button {
                showsWallpaperBrowser = true
            } label: {
                HStack(spacing: 3) {
                    Text(appLocalized("全部"))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                }
                .font(.appUI(size: 11, weight: .medium))
                .foregroundStyle(EditorTheme.primaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(EditorTheme.chrome(0.08), in: Capsule(style: .continuous))
                .overlay(Capsule(style: .continuous).strokeBorder(EditorTheme.chrome(0.14), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(appLocalized("浏览全部壁纸…"))
            .accessibilityLabel(appLocalized("浏览全部壁纸"))
            .accessibilityIdentifier("editor.wallpaper.browse-all")
            wallpaperReloadButton
        }

        let current = systemWallpaperCatalog.currentDesktopGroup
        let initial = Array(systemWallpaperCatalog.imageGroups.prefix(systemImageGroupLimit))
        let selected = systemWallpaperCatalog.imageGroups.first {
            $0.assets.contains { $0.id == selectedSystemAssetID }
        }
        let images = initial + (selected.map { item in initial.contains(where: { $0.id == item.id }) ? [] : [item] } ?? [])
        let groups = (current.map { [$0] } ?? []) + images.filter { $0.id != current?.id }
        systemGroupGrid(groups)
        if let issue = systemWallpaperCatalog.currentDesktopIssue, current == nil {
            Text(issue).font(.appUI(size: 11)).foregroundStyle(.secondary)
        }
        if !systemWallpaperCatalog.videoGroups.isEmpty {
            Text("动态壁纸").font(.appUI(size: 11)).foregroundStyle(.secondary)
            systemGroupGrid(Array(systemWallpaperCatalog.videoGroups.prefix(systemVideoGroupLimit)))
            if systemWallpaperCatalog.videoGroups.count > systemVideoGroupLimit {
                Button("显示更多动态壁纸") { systemVideoGroupLimit += 16 }
                    .buttonStyle(.editorGhost)
            }
        }
    }

    func systemGroupGrid(_ groups: [SystemWallpaperGroup], columns: Int = 2) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 14) {
            ForEach(groups) { group in systemWallpaperGroupCard(group) }
        }
    }

    @ViewBuilder
    func systemWallpaperGroupCard(_ group: SystemWallpaperGroup) -> some View {
        if let asset = preferredAsset(for: group) {
            let isSelected = group.assets.contains { $0.id == selectedSystemAssetID }
            let displayName = group.isCurrentDesktop ? appLocalized("当前桌面") : localizedSystemWallpaperLabel(group.name)
            let variantName = localizedSystemWallpaperLabel(asset.variantName)
            VStack(spacing: 5) {
                Button { selectSystemAsset(asset, in: group) } label: {
                    Color.clear.aspectRatio(16.0 / 10.0, contentMode: .fit)
                        .overlay { SystemWallpaperThumbnail(asset: asset) }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(isSelected ? EditorTheme.selectionTint : EditorTheme.chrome(0.08), lineWidth: isSelected ? 2 : 0.75)
                        }
                        .overlay(alignment: .topTrailing) {
                            if isSelected {
                                EditorSymbol("checkmark", size: 10.5)
                                    .font(.appUI(size: 8, weight: .semibold))
                                    // The white media badge needs dark ink in both workspace themes.
                                    .foregroundStyle(.black.opacity(0.84))
                                    .frame(width: 17, height: 17).background(.white, in: Circle()).padding(5)
                            }
                        }
                        .overlay(alignment: .bottomLeading) {
                            if asset.isVideo {
                                EditorSymbol("play.fill", size: 10.5).font(.appUI(size: 8))
                                    .foregroundStyle(.white).padding(5)
                                    .background(.black.opacity(0.4), in: Circle()).padding(5)
                            }
                        }
                }
                .buttonStyle(.editorThumbnail)
                .focusEffectDisabled()
                .help("\(displayName) · \(variantName)")
                .accessibilityLabel(String(format: appLocalized("%@，%@"), displayName, variantName))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                if group.assets.count > 1 {
                    EditorActionMenu(title: displayName, items: group.assets.map { variant in
                        .action(localizedSystemWallpaperLabel(variant.variantName), isOn: selectedSystemAssetID == variant.id) {
                            selectSystemAsset(variant, in: group)
                        }
                    }) {
                        HStack(spacing: 3) {
                            Text(displayName).lineLimit(1).truncationMode(.middle)
                            EditorSymbol("chevron.down", size: 10.5).font(.appUI(size: 8))
                        }.font(.appUI(size: 11)).foregroundStyle(EditorTheme.chrome(0.65))
                            .frame(maxWidth: .infinity).frame(height: 20)
                    }
                    .accessibilityLabel(String(format: appLocalized("%@ 版本，当前 %@"), displayName, variantName))
                } else {
                    Text(displayName).font(.appUI(size: 11)).foregroundStyle(EditorTheme.chrome(0.65))
                        .lineLimit(1).frame(height: 20)
                }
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
        selectedSystemAssetID = nil
        var canvas = editorStore.project.canvas
        canvas.backgroundSource = source
        performEditorCommand {
            try editorStore.replaceCanvas(with: canvas, actionName: "选择自定义壁纸")
        }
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
            selectedBackgroundTab = .image
        case let .systemImage(absolutePath), let .systemVideo(absolutePath):
            selectedBackgroundTab = .wallpaper
            let normalized = URL(fileURLWithPath: absolutePath)
                .standardizedFileURL
                .resolvingSymlinksInPath()
                .path
            selectedSystemAssetID = systemWallpaperCatalog.assets.first(where: {
                $0.url.standardizedFileURL.resolvingSymlinksInPath().path == normalized
            })?.id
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

        let normalized = URL(fileURLWithPath: absolutePath)
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path
        selectedSystemAssetID = systemWallpaperCatalog.assets.first(where: {
            $0.url.standardizedFileURL.resolvingSymlinksInPath().path == normalized
        })?.id
    }

}
