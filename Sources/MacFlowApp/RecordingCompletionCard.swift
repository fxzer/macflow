import AppKit
import AVFoundation
import SwiftUI

struct RecordingCompletionCard: View {
    @ObservedObject var model: AppModel
    let width: CGFloat
    let previewHeight: CGFloat
    let close: () -> Void
    let export: () -> Void
    let discard: (Bool) -> Void
    let layoutChanged: () -> Void
    @State private var image: CGImage?
    @State private var duration: TimeInterval?
    @State private var dimensions: CGSize?
    @State private var loadingPreview = true
    @State private var loadedPreviewSessionID: UUID?

    @State private var arrived = false
    @State private var isEditingTitle = false
    @State private var titleDraft = ""
    @State private var titleHovered = false
    @FocusState private var titleFieldFocused: Bool

    /// The take itself is the card: its first frame, what it is called, and
    /// the actions that can be done with it.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(RecorderStyle.silver)
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                        .transition(.opacity.combined(with: .scale(scale: 1.04)))
                } else if loadingPreview {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "film").font(.system(size: 20, weight: .medium))
                        .foregroundStyle(RecorderStyle.faint)
                        .accessibilityLabel("预览暂不可用")
                }
            }
            // A wide window thumbnail must not enlarge the stack's reported
            // width and shift every row outside the native card's viewport.
            .frame(width: width - RecordingCompletionLayout.inset * 2, height: previewHeight)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("录制画面预览")
            .overlay(alignment: .bottomLeading) {
                if !metadata.isEmpty {
                    Text(metadata).font(.system(size: 10.5, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(RecorderStyle.mediaInk)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(RecorderStyle.mediaOverlay, in: Capsule())
                        .padding(10)
                }
            }
            .overlay(alignment: .topLeading) {
                Button {
                    cancelTitleEdit()
                    discard(true)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "record.circle")
                        Text(appLocalized("重录"))
                    }
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(RecorderStyle.mediaInk)
                    .frame(width: 58, height: 26)
                    .background(RecorderStyle.mediaOverlay, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 13))
                .help(appLocalized("丢弃本次项目并重新录制（需确认）"))
                .accessibilityLabel(appLocalized("丢弃并重新录制"))
                .accessibilityIdentifier("recording.completion.rerecord")
                .disabled(model.isResolvingCompletedRecording)
                .padding(10)
            }
            .overlay(alignment: .topTrailing) {
                Button {
                    commitTitleEditIfNeeded()
                    close()
                } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(RecorderStyle.mediaInk)
                        .frame(width: 26, height: 26)
                        .background(RecorderStyle.mediaOverlay, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 13))
                .help(appLocalized("收起卡片（项目已自动保存）"))
                .accessibilityLabel(appLocalized("收起卡片（项目已自动保存）"))
                .accessibilityIdentifier("recording.completion.close")
                .disabled(model.isResolvingCompletedRecording)
                .padding(10)
            }
            .animation(SpringMotion.layout, value: image != nil)

            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RecorderStyle.switchTint)
                    .scaleEffect(arrived || SpringMotion.reducesMotion ? 1 : 0.3)
                    .opacity(arrived ? 1 : 0)
                    .accessibilityLabel("录制完成")
                titleEditor
                if !isEditingTitle {
                    Spacer(minLength: 6)
                    Text(appLocalized("已自动保存"))
                        .font(.appUI(size: 11, weight: .medium))
                        .foregroundStyle(RecorderStyle.faint)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10).padding(.top, 14)

            if let error = model.errorMessage, !error.isEmpty {
                ScrollView {
                    Text(error)
                        .font(.appUI(size: 12)).foregroundStyle(RecorderStyle.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .frame(height: 56).padding(.horizontal, 10).padding(.top, 8)
            }

            HStack(spacing: RecordingCompletionLayout.actionSpacing) {
                Button {
                    cancelTitleEdit()
                    discard(false)
                } label: {
                    Text(model.isResolvingCompletedRecording && model.recorderTransitionStage == .discardingRecording
                        ? model.recorderTransitionStage.title : appLocalized("丢弃"))
                        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                }
                .buttonStyle(RecorderPillButtonStyle(kind: .destructive))
                .help(appLocalized("移到废纸篓（可在废纸篓中找回）"))
                .accessibilityIdentifier("recording.completion.discard")

                Button {
                    commitTitleEditIfNeeded()
                    export()
                } label: {
                    Text(appLocalized("导出成片"))
                        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                }
                .buttonStyle(RecorderPillButtonStyle(kind: .soft))
                .help(appLocalized("导出成片"))
                .accessibilityIdentifier("recording.completion.export")

                Button {
                    commitTitleEditIfNeeded()
                    model.editCompletedRecording()
                } label: {
                    Text("进入编辑")
                        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                }
                .buttonStyle(RecorderPillButtonStyle(kind: .primary))
                .keyboardShortcut(isEditingTitle ? nil : .defaultAction)
                .accessibilityIdentifier("recording.completion.edit")
            }
            .frame(height: RecordingCompletionLayout.actionHeight)
            .disabled(model.isResolvingCompletedRecording)
            .padding(.top, 14)
        }
        .foregroundStyle(RecorderStyle.ink)
        .padding(RecordingCompletionLayout.inset).frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            withAnimation(SpringMotion.reducesMotion ? nil : SpringMotion.quick) { arrived = true }
        }
        .appControlFocusAppearance()
        .accessibilityIdentifier("recording.completion.card")
        .task(id: model.recordingURL) { await loadPreview() }
        .onChange(of: model.errorMessage) { _, _ in
            DispatchQueue.main.async { layoutChanged() }
        }
    }

    @ViewBuilder
    private var titleEditor: some View {
        if isEditingTitle {
            TextField(appLocalized("项目名称"), text: $titleDraft)
                .textFieldStyle(.plain)
                .font(.appUI(size: 14, weight: .semibold))
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(RecorderStyle.well, in: Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(RecorderStyle.switchTint.opacity(0.55), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .focused($titleFieldFocused)
                .accessibilityLabel(appLocalized("项目名称"))
                .accessibilityIdentifier("recording.completion.title.field")
                .onSubmit(commitTitleEdit)
                .onExitCommand(perform: cancelTitleEdit)
                .onChange(of: titleFieldFocused) { wasFocused, focused in
                    if wasFocused && !focused { commitTitleEdit() }
                }
        } else {
            Button(action: beginTitleEdit) {
                HStack(spacing: 6) {
                    Text(model.project.title)
                        .font(.appUI(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    AppLineIcon(kind: .pencil, size: 11)
                        .foregroundStyle(RecorderStyle.muted)
                        .opacity(titleHovered ? 1 : 0.45)
                }
                .padding(.horizontal, 6)
                .frame(height: 26)
                .background(
                    Capsule(style: .continuous)
                        .fill(titleHovered ? RecorderStyle.well : .clear)
                )
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(model.isResolvingCompletedRecording)
            .onHover { titleHovered = $0 }
            .help(appLocalized("点击重命名"))
            .accessibilityLabel(appLocalized("点击重命名"))
            .accessibilityValue(model.project.title)
            .accessibilityIdentifier("recording.completion.title")
        }
    }

    private func beginTitleEdit() {
        guard !model.isResolvingCompletedRecording else { return }
        titleDraft = model.project.title
        isEditingTitle = true
        DispatchQueue.main.async {
            titleFieldFocused = true
        }
    }

    private func cancelTitleEdit() {
        guard isEditingTitle else { return }
        isEditingTitle = false
        titleDraft = model.project.title
        titleFieldFocused = false
    }

    private func commitTitleEdit() {
        guard isEditingTitle else { return }
        let draft = titleDraft
        isEditingTitle = false
        titleFieldFocused = false
        _ = model.renameCompletedRecording(to: draft)
    }

    private func commitTitleEditIfNeeded() {
        if isEditingTitle { commitTitleEdit() }
    }

    private var metadata: String {
        var values: [String] = []
        if let duration, duration.isFinite {
            let seconds = Int(max(duration, 0))
            values.append(String(format: "%02d:%02d", seconds / 60, seconds % 60))
        }
        if let dimensions {
            values.append("\(Int(dimensions.width.rounded())) × \(Int(dimensions.height.rounded()))")
        }
        return values.isEmpty ? appLocalized("屏幕录制") : values.joined(separator: " · ")
    }

    @MainActor
    private func loadPreview() async {
        if loadedPreviewSessionID == model.editorSessionID, image != nil {
            return
        }
        image = nil
        duration = nil
        dimensions = nil
        loadingPreview = true
        guard let url = model.recordingURL else { loadingPreview = false; return }
        loadedPreviewSessionID = model.editorSessionID
        let asset = AVURLAsset(url: url)
        do {
            let loadedDuration = try await asset.load(.duration).seconds
            let track = try await asset.loadTracks(withMediaType: .video).first
            if let track {
                let size = try await track.load(.naturalSize)
                let transform = try await track.load(.preferredTransform)
                let rect = CGRect(origin: .zero, size: size).applying(transform)
                try Task.checkCancellation()
                dimensions = CGSize(width: abs(rect.width), height: abs(rect.height))
            }
            duration = loadedDuration
            let request = RecordingCompletionPreviewRequest(asset: asset)
            let frame = try await request.load()
            try Task.checkCancellation()
            image = frame
        } catch is CancellationError { return }
        catch { /* A missing thumbnail must never block saving or editing. */ }
        guard !Task.isCancelled else { return }
        loadingPreview = false
    }
}

/// One bounded still-frame decode; the generator is isolated to this request.
private final class RecordingCompletionPreviewRequest: @unchecked Sendable {
    private let generator: AVAssetImageGenerator

    init(asset: AVAsset) {
        generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 960, height: 540)
    }

    func load() async throws -> CGImage {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await generator.image(at: .zero).image
        } onCancel: {
            self.generator.cancelAllCGImageGeneration()
        }
    }
}
