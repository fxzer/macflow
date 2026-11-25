import AppKit
import RecorderCore
import SwiftUI

enum EditorExportSelectionResolution: Equatable, Sendable {
    case empty
    case contiguous(EditorExportScope)
    case nonContiguous
}

extension EditorExportScope {
    /// 选区导出只对应一段连续输出区间；非连续多选必须显式拒绝，避免把未选中的中间片段一并导出。
    static func selectionResolution(
        in segments: [ResolvedRecordingSegment],
        ids: Set<UUID>
    ) -> EditorExportSelectionResolution {
        let matches = segments.enumerated().filter { ids.contains($0.element.id) }
        guard let first = matches.first, let last = matches.last else { return .empty }
        guard matches.count == last.offset - first.offset + 1 else { return .nonContiguous }
        let start = first.element.outputStart
        let end = last.element.outputEnd
        guard let range = MediaTimeRange(start: start, duration: end - start) else { return .empty }
        return .contiguous(.timelineRange(range, selectedSegmentCount: matches.count))
    }

    static func selection(in segments: [ResolvedRecordingSegment], ids: Set<UUID>) -> Self? {
        guard case let .contiguous(scope) = selectionResolution(in: segments, ids: ids) else {
            return nil
        }
        return scope
    }
}

extension ExportWorkbench {
    var exportScopeChoices: some View {
        VStack(alignment: .leading, spacing: 6) {
            exportCaption("导出范围")
            EditorSegmentedControl(
                options: [false, true],
                title: { $0 ? "仅导出选中片段" : "导出全片" },
                optionHelp: { selectedOnly in
                    guard selectedOnly else { return "导出整条时间线作品" }
                    switch selectionResolution {
                    case .contiguous:
                        return "仅导出当前选中的连续主片段区间"
                    case .nonContiguous:
                        return "多选了不相邻的主片段，仅支持导出连续选区"
                    case .empty:
                        return "请先在时间线选择至少一个主片段"
                    }
                },
                isOptionEnabled: { !$0 || selectedScope != nil },
                selection: $prefersSelectedRange
            )
            .disabled(exporter.isExporting)
            if selectionResolution == .nonContiguous {
                Text(appLocalized("多选了不相邻的主片段，仅支持导出连续选区"))
                    .font(.appUI(size: 11))
                    .foregroundStyle(EditorTheme.secondaryText)
            }
        }
    }
}

/// 仅此子视图订阅后台进度；时间线和检查器不跟随进度计时器重建。
struct EditorExportProgressHUD: View {
    @ObservedObject var exporter: VideoExporter
    var isCropping = false
    var compact = false
    let onOpen: () -> Void

    var body: some View {
        if exporter.isExporting {
            HStack(spacing: compact ? 6 : 8) {
                Button(action: onOpen) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("后台导出 \(Int((exporter.exportProgress * 100).rounded()))%")
                            .font(.appUI(size: 11, weight: .semibold))
                        if !compact {
                            Text("\(exporter.status.elapsedLabel) · \(exporter.status.remainingLabel)")
                                .font(.appUI(size: 9)).lineLimit(1)
                        }
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: compact ? 90 : 180, alignment: .leading)
                }
                .buttonStyle(.plain)
                Button { exporter.cancelExport() } label: {
                    if compact { AppLineIcon(kind: .close, size: 12).frame(width: 24, height: 24) }
                    else { Text("取消导出") }
                }
                .help(appLocalized("取消导出"))
                .accessibilityLabel(appLocalized("取消导出"))
                .buttonStyle(.borderless)
                .disabled(exporter.status.stage == .cancelling)
                .font(.appUI(size: 11))
            }
            .padding(.horizontal, compact ? 8 : 12).padding(.vertical, 5)
            .background(EditorTheme.cardFill, in: Capsule())
            .accessibilityElement(children: .contain)
            .accessibilityLabel("后台导出进度")
        } else {
            Button(action: onOpen) {
                HStack(spacing: 6) {
                    AppLineIcon(kind: .share, size: 14)
                    Text("导出")
                }
            }
            .buttonStyle(EditorPrimaryPillButtonStyle())
            .disabled(isCropping)
            .help(appLocalized(isCropping ? "请先完成或取消裁切" : "导出成片（⌘E）"))
            .accessibilityLabel("导出")
        }
    }
}

struct EditorExportNotice: View {
    @ObservedObject var exporter: VideoExporter

    var body: some View {
        if !exporter.isExporting,
           exporter.lastExportURL != nil || exporter.wasCancelled || exporter.errorMessage != nil {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(exporter.wasCancelled ? "已取消导出" : exporter.lastExportURL != nil ? "导出完成" : "导出失败")
                        .font(.appUI(size: 13, weight: .semibold))
                    if let message = exporter.errorMessage {
                        Text(message).font(.appUI(size: 11)).lineLimit(3)
                    }
                }
                if let url = exporter.lastExportURL {
                    Button("在访达中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                    .buttonStyle(.borderless)
                }
                Button { exporter.resetResultForNewExportSelection() } label: {
                    AppLineIcon(kind: .close, size: 12)
                }
                .buttonStyle(.editorDismissIcon(size: 26))
                .accessibilityLabel("关闭导出通知")
            }
            .padding(14)
            .frame(maxWidth: 540)
            .background(EditorTheme.panelSurface, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(EditorTheme.chrome(0.08), lineWidth: 0.5)
            }
            .shadow(color: EditorTheme.softShadow, radius: 12, y: 5)
        }
    }
}
