import AppKit
import AVFoundation
import SwiftUI

struct RecordingCompletionCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var exporter: VideoExporter
    let width: CGFloat
    let previewHeight: CGFloat
    let close: () -> Void
    let export: () -> Void
    let cancelExport: (() -> Void)?
    let revealExport: ((URL) -> Void)?
    let discard: (Bool) -> Void
    let layoutChanged: () -> Void
    @State private var image: CGImage?
    @State private var duration: TimeInterval?
    @State private var dimensions: CGSize?
    @State private var loadingPreview = true
    @State private var loadedPreviewSessionID: UUID?

    @StateObject private var rerecordArming = InPlaceTimedArming()
    @StateObject private var discardArming = InPlaceTimedArming()
    @State private var arrived = false
    @State private var isEditingTitle = false
    @State private var titleDraft = ""
    @State private var titleHovered = false
    @FocusState private var titleFieldFocused: Bool

    init(
        model: AppModel,
        width: CGFloat,
        previewHeight: CGFloat,
        close: @escaping () -> Void,
        export: @escaping () -> Void,
        cancelExport: (() -> Void)? = nil,
        revealExport: ((URL) -> Void)? = nil,
        discard: @escaping (Bool) -> Void,
        layoutChanged: @escaping () -> Void
    ) {
        self.model = model
        self._exporter = ObservedObject(wrappedValue: model.exporter)
        self.width = width
        self.previewHeight = previewHeight
        self.close = close
        self.export = export
        self.cancelExport = cancelExport
        self.revealExport = revealExport
        self.discard = discard
        self.layoutChanged = layoutChanged
    }

    private var isExporting: Bool {
        model.isPreparingCompletedRecordingExport || exporter.isExporting
    }

    private var isBusy: Bool {
        model.isResolvingCompletedRecording || isExporting
    }

    private var completedExportURL: URL? {
        guard !isExporting else { return nil }
        return exporter.lastExportURL
    }

    private var displayedError: String? {
        let messages = [
            model.errorMessage,
            model.completedRecordingExportError,
            exporter.errorMessage,
        ]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return messages.isEmpty ? nil : messages.joined(separator: "\n\n")
    }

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
                let isArmed = rerecordArming.isArmed
                Button {
                    cancelTitleEdit()
                    discardArming.disarm()
                    rerecordArming.trigger { discard(true) }
                } label: {
                    ZStack {
                        if isArmed {
                            TopStartCapsule()
                                .inset(by: 1.75)
                                .trim(from: 1 - rerecordArming.countdownProgress, to: 1)
                                .stroke(.white.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                                .id(rerecordArming.generation)
                                .allowsHitTesting(false)
                                .transition(.opacity)
                        }
                        HStack(spacing: 4) {
                            Image(systemName: "record.circle")
                            Text(appLocalized(isArmed ? "确认重录" : "重录"))
                        }
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(isArmed ? Color.white : RecorderStyle.mediaInk)
                    }
                    .frame(width: 74, height: 26)
                    .background(
                        isArmed ? Color(red: 0.94, green: 0.56, blue: 0.14) : RecorderStyle.mediaOverlay,
                        in: Capsule()
                    )
                    .contentShape(Capsule())
                    .animation(SpringMotion.quick, value: isArmed)
                }
                .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 13))
                .help(appLocalized(isArmed ? "再次点击确认重录" : "丢弃本次项目并重新录制"))
                .accessibilityLabel(appLocalized(isArmed ? "再次点击确认重录" : "丢弃并重新录制"))
                .accessibilityIdentifier("recording.completion.rerecord")
                .disabled(isBusy)
                .padding(10)
            }
            .overlay(alignment: .topTrailing) {
                Button {
                    disarm()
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
                .disabled(isBusy)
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

            if let url = completedExportURL {
                RecordingCompletionExportLocationRow(
                    url: url,
                    fileSize: exporter.lastExportFileSize,
                    revealExport: revealExportFile(at:)
                )
            }

            if let error = displayedError {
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
                if completedExportURL != nil {
                    Button {
                        disarm()
                        commitTitleEditIfNeeded()
                        close()
                    } label: {
                        Text("完成")
                            .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RecorderPillButtonStyle(kind: .soft))
                    .help(appLocalized("完成并收起卡片（项目已自动保存）"))
                    .accessibilityLabel(appLocalized("完成并收起卡片"))
                    .accessibilityIdentifier("recording.completion.done")
                    .disabled(isBusy)
                } else {
                    let isDiscardArmed = discardArming.isArmed
                    let isDiscarding = model.isResolvingCompletedRecording && model.recorderTransitionStage == .discardingRecording
                    Button {
                        cancelTitleEdit()
                        rerecordArming.disarm()
                        discardArming.trigger { discard(false) }
                    } label: {
                        Text(isDiscarding
                            ? model.recorderTransitionStage.title
                            : appLocalized(isDiscardArmed ? "确认丢弃" : "丢弃"))
                            .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RecorderPillButtonStyle(kind: isDiscardArmed ? .record : .destructive))
                    .overlay {
                        if isDiscardArmed && !isDiscarding {
                            TopStartCapsule()
                                .inset(by: 2.5)
                                .trim(from: 1 - discardArming.countdownProgress, to: 1)
                                .stroke(.white.opacity(0.72), style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
                                .id(discardArming.generation)
                                .allowsHitTesting(false)
                                .transition(.opacity)
                        }
                    }
                    .animation(SpringMotion.quick, value: isDiscardArmed)
                    .help(appLocalized(isDiscardArmed ? "再次点击确认丢弃" : "移到废纸篓（可在废纸篓中找回）"))
                    .accessibilityLabel(appLocalized(isDiscardArmed ? "再次点击确认丢弃" : "丢弃"))
                    .accessibilityIdentifier("recording.completion.discard")
                    .disabled(isBusy)
                }

                RecordingCompletionExportButton(
                    model: model,
                    exporter: exporter,
                    startExport: {
                        disarm()
                        commitTitleEditIfNeeded()
                        export()
                    },
                    cancelExport: {
                        cancelExport?() ?? model.cancelCompletedRecordingExport()
                    },
                    revealExport: { url in
                        disarm()
                        commitTitleEditIfNeeded()
                        revealExportFile(at: url)
                    }
                )

                Button {
                    disarm()
                    commitTitleEditIfNeeded()
                    model.editCompletedRecording()
                } label: {
                    Text("进入编辑")
                        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                }
                .buttonStyle(RecorderPillButtonStyle(kind: .primary))
                .keyboardShortcut(isEditingTitle ? nil : .defaultAction)
                .accessibilityIdentifier("recording.completion.edit")
                .disabled(isBusy)
            }
            .frame(height: RecordingCompletionLayout.actionHeight)
            .padding(.top, 14)
        }
        .foregroundStyle(RecorderStyle.ink)
        .padding(RecordingCompletionLayout.inset).frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            withAnimation(SpringMotion.reducesMotion ? nil : SpringMotion.quick) { arrived = true }
        }
        .onChange(of: isBusy) { _, busy in
            if busy { disarm() }
        }
        .onDisappear { disarm() }
        .appControlFocusAppearance()
        .accessibilityIdentifier("recording.completion.card")
        .task(id: model.recordingURL) { await loadPreview() }
        .onChange(of: displayedError) { _, _ in
            DispatchQueue.main.async { layoutChanged() }
        }
        .onChange(of: completedExportURL) { _, _ in
            DispatchQueue.main.async { layoutChanged() }
        }
    }

    private func revealExportFile(at url: URL) {
        if let revealExport {
            revealExport(url)
        } else {
            FinderReveal.select(url)
        }
    }

    private func disarm() {
        rerecordArming.disarm()
        discardArming.disarm()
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
            .disabled(isBusy)
            .onHover { titleHovered = $0 }
            .help(appLocalized("点击重命名"))
            .accessibilityLabel(appLocalized("点击重命名"))
            .accessibilityValue(model.project.title)
            .accessibilityIdentifier("recording.completion.title")
        }
    }

    private func beginTitleEdit() {
        guard !isBusy else { return }
        disarm()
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
