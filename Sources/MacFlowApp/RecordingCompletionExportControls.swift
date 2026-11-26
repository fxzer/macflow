import AppKit
import AVFoundation
import SwiftUI

/// 完成卡中间的快捷导出药丸按钮：未开始显示「导出成片」，导出中在外轮廓展示
/// 实时进度并支持悬停点击取消，完成后切换为「打开目录」定位导出文件。
struct RecordingCompletionExportButton: View {
    @ObservedObject var model: AppModel
    @ObservedObject var exporter: VideoExporter
    let startExport: () -> Void
    let cancelExport: () -> Void
    let revealExport: (URL) -> Void

    @State private var isHoveringExport = false

    private var isExporting: Bool {
        model.isPreparingCompletedRecordingExport || exporter.isExporting
    }

    private var completedExportURL: URL? {
        guard !isExporting else { return nil }
        return exporter.lastExportURL
    }

    var body: some View {
        Group {
            if let url = completedExportURL {
                Button {
                    revealExport(url)
                } label: {
                    Text(appLocalized("打开目录"))
                        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                }
                .buttonStyle(RecorderPillButtonStyle(kind: .soft))
                .overlay {
                    Capsule(style: .continuous)
                        .inset(by: 1.5)
                        .stroke(RecorderStyle.switchTint.opacity(0.6), lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
                .help(appLocalized("在访达中显示导出文件"))
                .accessibilityLabel(appLocalized("在访达中显示导出文件"))
                .accessibilityIdentifier("recording.completion.export")
            } else if isExporting {
                let progress = min(max(exporter.exportProgress, 0), 1)
                let ringProgress = model.isPreparingCompletedRecordingExport
                    ? 0.06
                    : max(progress, 0.04)
                let percent = Int((progress * 100).rounded())
                Button {
                    cancelExport()
                } label: {
                    Text(progressTitle(percent: percent))
                        .monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                }
                .buttonStyle(RecorderPillButtonStyle(kind: .soft))
                .overlay {
                    ZStack {
                        Capsule(style: .continuous)
                            .inset(by: 2)
                            .stroke(RecorderStyle.chrome.opacity(0.14), lineWidth: 1.75)
                        TopStartCapsule()
                            .inset(by: 2)
                            .trim(from: 0, to: ringProgress)
                            .stroke(
                                isHoveringExport ? RecorderStyle.destructiveInk : RecorderStyle.switchTint,
                                style: StrokeStyle(lineWidth: 1.75, lineCap: .round)
                            )
                            .animation(.linear(duration: 0.12), value: ringProgress)
                    }
                    .allowsHitTesting(false)
                }
                .onHover { isHoveringExport = $0 }
                .help(appLocalized("取消导出"))
                .accessibilityLabel(appLocalized("取消导出"))
                .accessibilityValue("\(percent)%")
                .accessibilityIdentifier("recording.completion.export")
            } else {
                Button {
                    startExport()
                } label: {
                    Text(appLocalized("导出成片"))
                        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                }
                .buttonStyle(RecorderPillButtonStyle(kind: .soft))
                .help(appLocalized("导出成片"))
                .accessibilityIdentifier("recording.completion.export")
            }
        }
        .onChange(of: isExporting) { _, exporting in
            if !exporting { isHoveringExport = false }
        }
    }

    private func progressTitle(percent: Int) -> String {
        if isHoveringExport {
            return appLocalized("取消")
        }
        if model.isPreparingCompletedRecordingExport {
            return appLocalized("准备中…")
        }
        return String(format: appLocalized("导出 %d%%"), percent)
    }
}

/// 导出完成后的紧凑文件夹路径条：左侧显示目录与体积（点击定位文件），右侧支持一键复制路径。
struct RecordingCompletionExportLocationRow: View {
    let url: URL
    let fileSize: Int64?
    let revealExport: (URL) -> Void

    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        let folderPath = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        HStack(spacing: 6) {
            Button {
                revealExport(url)
            } label: {
                HStack(spacing: 5) {
                    AppLineIcon(kind: .folder, size: 12)
                        .foregroundStyle(RecorderStyle.switchTint)
                    Text(folderPath)
                        .font(.appUI(size: 11, weight: .medium))
                        .foregroundStyle(RecorderStyle.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let fileSize {
                        Text("· \(ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))")
                            .font(.appUI(size: 11))
                            .foregroundStyle(RecorderStyle.muted)
                            .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(url.path)
            .accessibilityIdentifier("recording.completion.export.path")

            Button {
                copyPath()
            } label: {
                AppLineIcon(kind: copied ? .check : .copy, size: 11.5)
                    .foregroundStyle(copied ? RecorderStyle.switchTint : RecorderStyle.muted)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(appLocalized(copied ? "已复制路径" : "复制文件路径"))
            .accessibilityLabel(appLocalized(copied ? "已复制路径" : "复制文件路径"))
            .accessibilityIdentifier("recording.completion.export.copy")
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(RecorderStyle.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .onDisappear {
            resetTask?.cancel()
            resetTask = nil
        }
    }

    private func copyPath() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
        copied = true
        resetTask?.cancel()
        resetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            copied = false
        }
    }
}

/// One bounded still-frame decode; the generator is isolated to this request.
final class RecordingCompletionPreviewRequest: @unchecked Sendable {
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
