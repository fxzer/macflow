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

    @ViewBuilder
    var exportStatusRegion: some View {
        VStack(alignment: .leading, spacing: 8) {
            if exporter.isExporting {
                let progress = min(max(exporter.exportProgress, 0), 0.99)
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        Label { Text(exporter.status.title) } icon: {
                            AppLineIcon(kind: selectedOutputKind == .video ? .film : .waveform, size: 16)
                        }
                        .font(EditorTypography.controlLabel)
                        Spacer()
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .foregroundStyle(EditorTheme.primaryText)
                            .contentTransition(SpringMotion.reducesMotion ? .identity : .numericText())
                    }

                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous)
                                .fill(EditorTheme.controlWell)

                            Capsule(style: .continuous)
                                .fill(EditorTheme.platinumAccent)
                                .frame(
                                    width: progress > 0
                                        ? max(proxy.size.width * CGFloat(progress), 8)
                                        : 0
                                )
                                .animation(SpringMotion.crossfade, value: progress)
                        }
                    }
                    .frame(height: 5)
                    HStack(alignment: .top, spacing: 12) {
                        Text(exporter.status.elapsedLabel).monospacedDigit()
                        Spacer(minLength: 4)
                        Text(exporter.status.remainingLabel)
                            .multilineTextAlignment(.trailing)
                    }
                    .font(EditorTypography.helper)
                    .foregroundStyle(EditorTheme.secondaryText)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(appLocalized("导出进度"))
                .accessibilityValue("\(Int((progress * 100).rounded()))%")
            } else if exporter.wasCancelled {
                Text(appLocalized("已取消导出"))
                    .font(.appUI(size: 11))
                    .foregroundStyle(EditorTheme.secondaryText)
            } else if mediaSession.prepared == nil {
                HStack(alignment: .top, spacing: 8) {
                    if mediaSession.errorMessage == nil {
                        ProgressView().controlSize(.small)
                    } else {
                        AppLineIcon(kind: .warning, size: 16)
                            .foregroundStyle(.orange)
                    }
                    Text(mediaSession.errorMessage ?? appLocalized("正在准备与预览同一代的导出素材…"))
                        .font(.appUI(size: 11))
                        .foregroundStyle(.secondary)
                }
            } else {
                Label { Text("已准备好导出") } icon: { AppLineIcon(kind: .checkCircle, size: 16) }
                    .font(.appUI(size: 11))
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(appLocalized("导出状态"))
                    .accessibilityValue(appLocalized("已准备好导出"))
            }

            if let message = exporter.errorMessage ?? requestErrorMessage {
                Text(message)
                    .font(.appUI(size: 11))
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            RoundedRectangle(cornerRadius: EditorInterfaceRadius.tile, style: .continuous)
                .fill(EditorTheme.cardFill)
        )
        .animation(SpringMotion.hover, value: exporter.isExporting)
    }
}
