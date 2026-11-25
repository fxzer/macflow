import AppKit
import RecorderCore
import SwiftUI

extension EditorView {
    var activeScenePreset: EditorStylePreset? {
        savedStylePresets.first { $0.id == activeStylePresetID }
    }

    var scenePresetIsModified: Bool {
        guard let activeStyleSnapshot else { return false }
        var current = editorStore.project
        if let preset = activeScenePreset,
           isKnownScenePresetBackground(current.canvas.backgroundSource, for: preset) {
            current.canvas.backgroundSource = activeStyleSnapshot.canvas.backgroundSource
        }
        return !activeStyleSnapshot.matchesConfiguration(of: current, zoomCreationScale: AppPreferences.rememberedZoomCreationScale)
    }

    private func isKnownScenePresetBackground(_ source: BackgroundSource, for preset: EditorStylePreset) -> Bool {
        guard activeStylePresetID == preset.id,
              let asset = preset.backgroundAsset, asset.isAvailable,
              activeStyleSnapshot?.backgroundAsset == asset,
              activeStylePresetBackgroundSources.contains(source),
              let url = context.wallpaperURL(for: source)
        else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    var stylePresetNameConflict: Bool {
        let name = stylePresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        return savedStylePresets.contains {
            $0.id != updatingStylePresetID && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
    }

    var nextStylePresetName: String {
        var index = 1
        let prefix = appLocalized("场景")
        while savedStylePresets.contains(where: {
            $0.name.localizedCaseInsensitiveCompare("\(prefix) \(index)") == .orderedSame
        }) { index += 1 }
        return "\(prefix) \(index)"
    }

    func beginSavingScenePreset(updating preset: EditorStylePreset? = nil) {
        updatingStylePresetID = preset?.id
        stylePresetName = preset?.name ?? nextStylePresetName
        stylePresetError = nil
        isNamingStylePreset = true
    }

    @ViewBuilder
    func stylePresetControl(compact: Bool) -> some View {
        if savedStylePresets.isEmpty {
            Button { beginSavingScenePreset() } label: {
                scenePresetLabel(title: appLocalized("保存场景"), compact: compact, showsMenu: false)
            }
            .buttonStyle(EditorToolbarPressButtonStyle(cornerRadius: 16))
        } else {
            Button { showsScenePresetPopover.toggle() } label: {
                scenePresetLabel(title: activeScenePreset?.name ?? appLocalized("场景预设"),
                                 compact: compact, showsMenu: true)
            }
            .buttonStyle(EditorToolbarPressButtonStyle(cornerRadius: 16))
            .focusEffectDisabled()
            .editorPopoverKeyboardEntry { showsScenePresetPopover = true }
            .editorPopover(isPresented: $showsScenePresetPopover, arrowEdge: .bottom) {
                scenePresetMenu
            }
        }
    }

    private var scenePresetMenu: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("场景预设").font(EditorTypography.sectionTitle)
                Spacer()
                Button {
                    showsScenePresetPopover = false
                    beginSavingScenePreset()
                } label: { EditorSymbol("plus", size: 14).frame(width: 30, height: 30) }
                .buttonStyle(EditorSoftRaisedButtonStyle()).help("另存为新预设")
                .appButtonKeyboardFocus(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel("另存为新预设")
            }
            let cardList = VStack(spacing: 8) {
                ForEach(savedStylePresets) { preset in
                    scenePresetCard(preset)
                }
            }

            if savedStylePresets.count <= 3 {
                cardList
            } else {
                ScrollView {
                    cardList
                        .padding(.trailing, 2)
                }
                .background { PopoverOverlayScrollerBridge() }
                .frame(height: 148)
            }
            if let active = activeScenePreset {
                Button {
                    showsScenePresetPopover = false
                    beginSavingScenePreset(updating: active)
                } label: {
                    EditorSymbolLabel("更新此预设…", systemImage: "arrow.triangle.2.circlepath")
                        .font(.appUI(size: 13)).frame(maxWidth: .infinity).frame(height: 36)
                }.buttonStyle(EditorSoftRaisedButtonStyle())
                    .appButtonKeyboardFocus(in: RoundedRectangle(cornerRadius: EditorInterfaceRadius.control, style: .continuous))
            }
        }
        .padding(18).frame(width: 320)
    }

    private func scenePresetCard(_ preset: EditorStylePreset) -> some View {
        let isSelected = preset.id == activeStylePresetID
        return HStack(spacing: 8) {
            Button {
                if isSelected {
                    activeStylePresetID = nil
                    setDefaultScenePreset(nil)
                } else {
                    requestScenePresetApplication(preset)
                    setDefaultScenePreset(preset.id)
                }
            } label: {
                HStack(spacing: 10) {
                    EditorSymbol("rectangle.3.group", size: 14)
                        .foregroundStyle(isSelected ? EditorTheme.primaryText : EditorTheme.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(
                            isSelected ? EditorTheme.selectionWash : EditorTheme.chrome(0.06),
                            in: RoundedRectangle(cornerRadius: EditorInterfaceRadius.compact, style: .continuous)
                        )
                        .accessibilityHidden(true)
                    Text(preset.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .font(.appUI(size: 13, weight: .medium))
                        .foregroundStyle(EditorTheme.primaryText)
                    Spacer(minLength: 8)
                }
                .padding(.leading, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .appButtonKeyboardFocus(in: RoundedRectangle(cornerRadius: EditorInterfaceRadius.control, style: .continuous))
            .accessibilityLabel(preset.name)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            Button {
                deleteStylePreset(preset)
            } label: {
                EditorSymbol("trash", size: 13)
                    .foregroundStyle(EditorTheme.popoverSecondaryText)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.editorToolbarPress)
            .help(String(format: appLocalized("删除预设：%@"), preset.name))
            .appButtonKeyboardFocus(in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityLabel(String(format: appLocalized("删除预设：%@"), preset.name))
            .padding(.trailing, 8)
        }
        .frame(height: 44)
        .background(
            EditorTheme.cardFill,
            in: RoundedRectangle(cornerRadius: EditorInterfaceRadius.group, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: EditorInterfaceRadius.group, style: .continuous)
                .strokeBorder(
                    EditorTheme.platinumAccent.opacity(isSelected ? 1 : 0),
                    lineWidth: 1.5
                )
                .allowsHitTesting(false)
        }
    }

    private func scenePresetLabel(title: String, compact: Bool, showsMenu: Bool) -> some View {
        EditorToolbarControlSurface(accessibilityTitle: title) {
            HStack(spacing: 6) {
                AppLineIcon(kind: .layers, size: 15)
                if !compact {
                    Text(title.count > 14 ? String(title.prefix(13)) + "…" : title)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                if scenePresetIsModified {
                    EditorSymbol("circle.fill", size: 9)
                        .font(.appUI(size: 5))
                        .foregroundStyle(EditorTheme.amberAccent)
                        .accessibilityLabel("已修改")
                }
                if showsMenu {
                    AppLineIcon(kind: .chevronDown, size: 10)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityValue(scenePresetIsModified ? appLocalized("已修改") : appLocalized("场景预设"))
    }

    private func setDefaultScenePreset(_ id: UUID?) {
        defaultStylePresetID = id
        EditorStylePresetStore.defaultPresetID = id
    }

    func requestScenePresetApplication(_ preset: EditorStylePreset) {
        if preset.includesCrop, preset.canvas.crop != .full,
           let dimensions = preset.sourceDimensions, dimensions != scenePresetSourceDimensions {
            pendingStylePreset = preset
        } else {
            applyStylePreset(preset)
        }
    }

    func saveCurrentStylePreset() {
        let name = stylePresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !stylePresetNameConflict, !isSavingStylePreset else { return }
        let project = editorStore.project
        let sourceURL = context.wallpaperURL(for: project.canvas.backgroundSource)
        var snapshot = EditorStylePreset(
            id: updatingStylePresetID ?? UUID(), name: name, project: project,
            sourceDimensions: scenePresetSourceDimensions,
            zoomCreationScale: AppPreferences.rememberedZoomCreationScale
        )
        isSavingStylePreset = true
        stylePresetError = nil
        stylePresetTask = Task { @MainActor in
            var copiedAsset: ScenePresetBackgroundAsset?
            defer { isSavingStylePreset = false }
            do {
                if project.canvas.backgroundSource.usesWallpaperMedia {
                    guard let sourceURL else { throw CocoaError(.fileReadNoSuchFile) }
                    let asset = try await ScenePresetBackgroundAsset.retain(
                        from: sourceURL, isVideo: project.canvas.backgroundSource.isVideo
                    )
                    copiedAsset = asset
                    snapshot.backgroundAsset = asset
                    snapshot.includesBackground = true
                    snapshot.canvas.backgroundSource = asset.availableSource ?? snapshot.canvas.backgroundSource
                }
                try Task.checkCancellation()
                var updated = savedStylePresets
                if let index = updated.firstIndex(where: { $0.id == snapshot.id }) {
                    updated[index] = snapshot
                } else {
                    updated.append(snapshot)
                }
                try EditorStylePresetStore.save(updated)
                savedStylePresets = updated
                activeStylePresetID = snapshot.id
                activeStyleSnapshot = EditorStylePreset(name: name, project: project, zoomCreationScale: AppPreferences.rememberedZoomCreationScale)
                activeStyleSnapshot?.backgroundAsset = snapshot.backgroundAsset
                activeStylePresetBackgroundSources = snapshot.backgroundAsset == nil ? [] : [project.canvas.backgroundSource]
                isNamingStylePreset = false
            } catch {
                if let copiedAsset { await copiedAsset.discardUncommittedCopy() }
                if !Task.isCancelled {
                    stylePresetError = appLocalized("预设未保存。请确认背景文件可读取后重试。")
                }
            }
        }
    }

    func applyStylePreset(_ preset: EditorStylePreset) {
        guard !isSavingStylePreset else { return }
        let baseline = editorStore.project
        let knownBackgroundSources = activeStylePresetID == preset.id
            && activeStyleSnapshot?.backgroundAsset == preset.backgroundAsset
            ? activeStylePresetBackgroundSources : []
        isSavingStylePreset = true
        stylePresetTask = Task { @MainActor in
            var imported: ImportedProjectOverlayAsset?
            defer { isSavingStylePreset = false }
            do {
                var background: BackgroundSource?
                if let asset = preset.backgroundAsset, asset.isAvailable, let url = asset.url {
                    // Keep references proven to represent this asset during
                    // the current preset session, including references restored by Undo.
                    let currentSource = baseline.canvas.backgroundSource
                    if isKnownScenePresetBackground(currentSource, for: preset) {
                        background = currentSource
                    } else {
                        let copy = try await context.projectAssetTransfer.importBackgroundAsset(from: url, isVideo: asset.isVideo)
                        imported = copy
                        background = asset.isVideo
                            ? .projectVideo(relativePath: copy.relativePath)
                            : .projectImage(relativePath: copy.relativePath)
                    }
                }
                try Task.checkCancellation()
                guard editorStore.project == baseline else {
                    throw ProjectCommandError.staleState(domain: "场景配置")
                }
                let result = preset.applying(to: baseline, backgroundOverride: background)
                try editorStore.performBatch([
                    ProjectCommand.replacingCanvas(in: baseline, with: result.canvas),
                    ProjectCommand.replacingCamera(in: baseline, with: result.camera),
                    ProjectCommand.replacingCursor(in: baseline, with: result.cursorStyle),
                    ProjectCommand.replacingMotion(in: baseline, with: result.motion),
                    ProjectCommand.replacingAudio(in: baseline, with: result.audio),
                    baseline.openingSequence == result.openingSequence ? nil
                        : .replaceOpening(before: baseline.openingSequence, after: result.openingSequence),
                ], actionName: "\(appLocalized("应用场景预设"))“\(preset.name)”")
                activeStylePresetID = preset.id
                activeStyleSnapshot = EditorStylePreset(name: preset.name, project: editorStore.project, zoomCreationScale: AppPreferences.rememberedZoomCreationScale)
                activeStylePresetBackgroundSources = []
                if let background {
                    activeStyleSnapshot?.backgroundAsset = preset.backgroundAsset
                    activeStylePresetBackgroundSources = knownBackgroundSources
                    if !activeStylePresetBackgroundSources.contains(background) {
                        activeStylePresetBackgroundSources.append(background)
                    }
                }
                var notices: [String] = []
                if !preset.hasAvailableBackground {
                    notices.append(appLocalized("此预设的背景未包含或已不可用，已保留当前背景。"))
                }
                if !preset.includesCrop {
                    notices.append(appLocalized("这是旧版外观预设，已保留当前裁切和摄像头显隐。更新此预设后可保存完整场景。"))
                }
                if !result.camera.isHidden, baseline.media?.camera == nil {
                    notices.append(appLocalized("摄像头布局已应用；当前项目没有摄像头素材。"))
                }
                if !notices.isEmpty { stylePresetNotice = notices.joined(separator: "\n\n") }
            } catch {
                if let imported { try? await context.projectAssetTransfer.discard(imported) }
                if !Task.isCancelled { hostActions.reportError(error.localizedDescription) }
            }
        }
    }

    func deleteStylePreset(_ preset: EditorStylePreset) {
        do {
            let updated = savedStylePresets.filter { $0.id != preset.id }
            try EditorStylePresetStore.save(updated)
            savedStylePresets = updated
            if defaultStylePresetID == preset.id { setDefaultScenePreset(nil) }
            if activeStylePresetID == preset.id {
                activeStylePresetID = nil
                activeStyleSnapshot = nil
                activeStylePresetBackgroundSources = []
            }
        } catch {
            hostActions.reportError(error.localizedDescription)
        }
    }
}

private struct PopoverOverlayScrollerBridge: NSViewRepresentable {
    func makeNSView(context: Context) -> ScrollerObserverView {
        ScrollerObserverView()
    }

    func updateNSView(_ nsView: ScrollerObserverView, context: Context) {
        nsView.applyOverlayStyle()
    }

    final class ScrollerObserverView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            applyOverlayStyle()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyOverlayStyle()
        }

        func applyOverlayStyle() {
            guard let scrollView = enclosingScrollView else { return }
            scrollView.scrollerStyle = .overlay
            scrollView.verticalScroller?.controlSize = .mini
            scrollView.scrollerKnobStyle = .light
        }
    }
}
