import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

extension EditorView {
    func addMosaicAtPlayhead() {
        let insertionTime = overlayInsertionTime
        playbackController.seek(to: insertionTime, pausing: true)
        do {
            _ = try editorStore.addMosaic(
                at: insertionTime,
                outputDuration: mediaSession.outputDuration
            )
            timelineTrackVisibilityBinding.wrappedValue = timelineTrackVisibility.union(.overlays)
            previewCanvasFocused = true
        } catch {
            hostActions.reportError(error.localizedDescription)
        }
    }

    func addStickerAtPlayhead() {
        guard let relativePath = hostActions.importOverlayImage() else { return }
        addSticker(relativePath: relativePath)
    }

    func addPastedSticker() {
        guard !isCropping,
              mediaSession.outputDuration > 0,
              let relativePath = hostActions.pasteOverlayImage() else { return }
        addSticker(relativePath: relativePath)
    }

    func addSticker(
        relativePath: String,
        insertionTime: TimeInterval? = nil
    ) {
        do {
            try commitSticker(
                relativePath: relativePath,
                insertionTime: insertionTime
            )
        } catch {
            hostActions.reportError(error.localizedDescription)
        }
    }

    func commitSticker(
        relativePath: String,
        insertionTime: TimeInterval? = nil
    ) throws {
        let insertionTime = insertionTime ?? overlayInsertionTime
        playbackController.seek(to: insertionTime, pausing: true)
        _ = try editorStore.addSticker(
            relativePath: relativePath,
            at: insertionTime,
            outputDuration: mediaSession.outputDuration
        )
        timelineTrackVisibilityBinding.wrappedValue = timelineTrackVisibility.union(.overlays)
        previewCanvasFocused = true
    }

    var overlayInsertionTime: TimeInterval {
        let duration = max(mediaSession.outputDuration, 0)
        let minimumVisibleDuration = min(0.25, duration)
        return min(
            max(playbackController.outputTime, 0),
            max(duration - minimumVisibleDuration, 0)
        )
    }

    var canPasteOverlayImage: Bool {
        let pasteboard = NSPasteboard.general
        if pasteboard.canReadItem(
            withDataConformingToTypes: [UTType.image.identifier]
        ) {
            return true
        }
        guard let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: nil
        ) as? [URL] else {
            return false
        }
        return urls.contains { url in
            guard let type = UTType(filenameExtension: url.pathExtension) else {
                return false
            }
            return type.conforms(to: .image)
        }
    }


    var previewControls: some View {
        toolbarCapsule {
            HStack(spacing: 2) {
                if cropPresentation.toolbarMode == .cropControls {
                    HStack(spacing: 6) {
                        AppLineIcon(kind: .crop, size: 13)
                        Text("裁切模式")
                            .font(.appUI(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(EditorTheme.primaryText)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(EditorTheme.selectionWash, in: Capsule(style: .continuous))
                    .padding(.trailing, 4)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))

                    Button("清除裁切") { resetCrop() }
                        .buttonStyle(.editorGhost)
                    Button("取消") { discardCrop() }
                        .buttonStyle(.editorGhost)
                    Button("完成") { confirmCrop() }
                        .buttonStyle(.editorPrimary(minHeight: 30))
                } else {
                    EditorCanvasRatioSelector(canvas: Binding(
                        get: { editorStore.project.canvas },
                        set: { value in
                            guard cropPresentation.permits(.changeCanvasAspectRatio) else { return }
                            performEditorCommand {
                                try editorStore.replaceCanvas(with: value, actionName: "调整画布比例")
                            }
                        }))
                        .accessibilityIdentifier("editor.canvas.aspect-ratio")

                    Button { beginCrop() } label: {
                        EditorToolbarControlSurface(accessibilityTitle: "裁切") {
                            EditorSymbolLabel("裁切", systemImage: "crop")
                        }
                    }
                    .buttonStyle(.editorToolbarPress)
                    .accessibilityIdentifier("editor.crop.begin")
                    .help("直接拖动八个控制点裁切素材；按 Esc 取消")
                }
            }
        }
        .animation(nil, value: isCropping)
    }

    var previewArea: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    guard cropPresentation.canvasMode != .cropEditor else { return }
                    previewCanvasFocused = true
                    editorStore.selection = .canvas
                }
            CanvasPreview(
                editorStore: editorStore,
                mediaSession: mediaSession,
                playbackController: playbackController,
                renderProject: editorStore.project,
                previewResolutionMode: $previewResolutionMode,
                isCropping: cropPresentation.canvasMode == .cropEditor,
                isSplitterResizing: isSplitterResizing,
                cropDraft: cropDraftBinding,
                wallpaperURLResolver: context.wallpaperURL,
                projectAssetURLResolver: context.projectAssetURL,
                onCanvasFocused: { previewCanvasFocused = true },
                onError: hostActions.reportError
            )
            .background(EditorKeyboardRegion(context: .canvas))
            .focusable(true)
            .focused($previewCanvasFocused)
            .focusEffectDisabled()
            .onPasteCommand(of: [.image, .fileURL]) { _ in
                addPastedSticker()
            }

            previewPreparationOverlay
                .padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(SpringMotion.layout, value: mediaSession.lifecycle)
        .animation(SpringMotion.layout, value: playbackController.lifecycle)
    }

    @ViewBuilder
    var previewPreparationOverlay: some View {
        switch (mediaSession.lifecycle, playbackController.lifecycle) {
        case (.ready, .ready):
            EmptyView()
        case (_, let .failed(message)):
            previewStatusCard(
                title: "预览准备失败",
                detail: message,
                systemImage: "exclamationmark.triangle.fill",
                showsProgress: false,
                isBlocking: true
            )
        case (.empty, _):
            previewStatusCard(
                title: "正在载入项目",
                detail: "准备录屏、摄像头和声音素材",
                systemImage: nil,
                showsProgress: true,
                isBlocking: true
            )
        case (.preparing, _):
            previewStatusCard(
                title: mediaSession.prepared == nil ? "正在准备预览" : "正在更新预览",
                detail: mediaSession.prepared == nil
                    ? "首帧就绪后会自动显示"
                    : "当前画面保持可见，更新完成后自动切换",
                systemImage: nil,
                showsProgress: true,
                isBlocking: mediaSession.prepared == nil
            )
        case (.failed, _):
            previewStatusCard(
                title: "预览准备失败",
                detail: mediaSession.errorMessage ?? "无法读取当前项目素材",
                systemImage: "exclamationmark.triangle.fill",
                showsProgress: false,
                isBlocking: true
            )
        case (.ready, .empty), (.ready, .preparing):
            previewStatusCard(
                title: "正在准备首帧",
                detail: "画面就绪后再启用播放，避免出现黑闪",
                systemImage: nil,
                showsProgress: true,
                isBlocking: playbackController.endpoints == nil
            )
        }
    }

    func previewStatusCard(
        title: String,
        detail: String,
        systemImage: String?,
        showsProgress: Bool,
        isBlocking: Bool
    ) -> some View {
        let tint = showsProgress ? EditorTheme.platinumAccent : EditorTheme.amberAccent
        return HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(tint.opacity(showsProgress ? 0.10 : 0.13))

                if showsProgress {
                    ProgressView()
                        .controlSize(.small)
                        .tint(tint)
                } else if let systemImage {
                    EditorSymbol(systemImage, size: 17)
                        .font(.appUI(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(appLocalized(title))
                    .font(.appUI(size: 14, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.94))
                Text(appLocalized(detail))
                    .font(.appUI(size: 10))
                    .foregroundStyle(Color.secondary.opacity(0.92))
                    .lineLimit(isBlocking ? 3 : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, isBlocking ? 14 : 12)
        .padding(.vertical, isBlocking ? 12 : 10)
        .frame(maxWidth: isBlocking ? 320 : 280, alignment: .leading)
        .background(EditorTheme.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(EditorTheme.chrome(0.08), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        // Cast one shadow from the opaque card, not from its text/spinner or
        // a second highlight strip that forms a double outline on entrance.
        .compositingGroup()
        .shadow(color: EditorTheme.softShadow.opacity(0.28), radius: 10, y: 4)
        .transition(
            .asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.985)),
                removal: .opacity
            )
        )
        .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: isBlocking ? .center : .topTrailing
        )
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: appLocalized("预览状态 · %@，%@"), appLocalized(title), appLocalized(detail)))
        .accessibilityValue(appLocalized(showsProgress ? "处理中" : "需要注意"))
    }


}
