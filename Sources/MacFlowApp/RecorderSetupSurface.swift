import AppKit
import RecorderCore
import SwiftUI

/// The idle island. A symmetric glass capsule: matching circular endcaps
/// (dismiss on the left, more on the right) framing 8 uniform 50x50 top-icon
/// controls split 4 vs 4 across the center line.
struct RecorderSetupSurface: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var historyPresentation = ProjectHistoryPresentationState.shared
    private static let endcapSize: CGFloat = 36
    private static let itemSize: CGFloat = 50
    private static let itemCornerRadius: CGFloat = 14

    private var activeSource: CaptureSource? {
        model.activeCaptureSelectionSource
    }

    var body: some View {
        HStack(spacing: 0) {
            dismissButton

            divider(horizontalPadding: 8)

            sourceTriggers
                .firstUseTourTarget("recorder.source", in: .recorder, highlight: .rounded(14))

            divider(horizontalPadding: 8)

            rightMainControls

            divider(horizontalPadding: 8)

            moreButton
        }
        // 外高 62pt（圆角半径 31），两端 36pt 圆钮距左右边缘 13pt 形成绝对同心圆。
        .padding(.horizontal, 13)
        .frame(height: 62)
        .foregroundStyle(RecorderStyle.ink)
        .firstUseTour(.recorder, enabled: model.phase == .setup && !model.showsRequiredPermissionGate
            && !model.isQuickRecordingPending && activeSource == nil)
    }

    private var dismissButton: some View {
        RecorderNativeActionButton(
            accessibilityLabel: appLocalized("收起控制条"),
            accessibilityIdentifier: "recorder.dismiss",
            width: Self.endcapSize,
            height: Self.endcapSize,
            cornerRadius: Self.endcapSize / 2,
            highlightOpacity: 0.06,
            action: { WindowCoordinator.hideRecorderPanel() }
        ) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(RecorderStyle.muted)
                .frame(width: Self.endcapSize, height: Self.endcapSize)
                .background(RecorderStyle.silver, in: Circle())
        }
        .help(appLocalized("收起控制条（可从菜单栏重新打开）"))
    }

    private var moreButton: some View {
        RecorderPopoverButton(
            id: "destination",
            title: "保存与录制配置",
            width: Self.endcapSize,
            height: Self.endcapSize,
            panelWidth: 300,
            showsRestingCircle: true
        ) {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(RecorderStyle.muted)
                .frame(width: Self.endcapSize, height: Self.endcapSize)
        } panel: { RecorderSavePopover(model: model) }
        .firstUseTourTarget("recorder.save", in: .recorder, highlight: .rounded(18))
    }

    private var sourceTriggers: some View {
        HStack(spacing: 2) {
            ForEach(CaptureSource.allCases) { source in
                RecorderSourceTriggerButton(
                    source: source,
                    title: Self.label(for: source),
                    width: Self.itemSize,
                    height: Self.itemSize,
                    cornerRadius: Self.itemCornerRadius,
                    isActive: activeSource == source,
                    action: { trigger(source) }
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(appLocalized("录制范围"))
    }

    private var rightMainControls: some View {
        HStack(spacing: 2) {
            HStack(spacing: 2) {
                RecorderPopoverButton(
                    id: "microphone",
                    title: "麦克风",
                    width: Self.itemSize,
                    height: Self.itemSize,
                    cornerRadius: Self.itemCornerRadius
                ) {
                    RecorderStackedItem(title: "麦克风", active: model.configuration.recordsMicrophone) {
                        RecorderMicrophoneGlyph(
                            meter: model.microphoneInputLevel,
                            enabled: model.configuration.recordsMicrophone,
                            iconSize: 15,
                            ringSize: 22
                        )
                    }
                } panel: { RecorderInputPopover(model: model, kind: .microphone) }

                RecorderPopoverButton(
                    id: "camera",
                    title: "摄像头",
                    width: Self.itemSize,
                    height: Self.itemSize,
                    cornerRadius: Self.itemCornerRadius
                ) {
                    RecorderStackedItem(title: "摄像头", active: model.configuration.recordsCamera) {
                        RecorderInputGlyph(
                            on: "video.fill",
                            off: "video.slash.fill",
                            enabled: model.configuration.recordsCamera,
                            size: 15,
                            frameSize: 22
                        )
                    }
                } panel: { RecorderInputPopover(model: model, kind: .camera) }

                RecorderPopoverButton(
                    id: "system-audio",
                    title: "系统声音",
                    width: Self.itemSize,
                    height: Self.itemSize,
                    cornerRadius: Self.itemCornerRadius
                ) {
                    RecorderStackedItem(title: "系统声", active: model.configuration.recordsSystemAudio) {
                        RecorderInputGlyph(
                            on: "speaker.wave.2.fill",
                            off: "speaker.slash.fill",
                            enabled: model.configuration.recordsSystemAudio,
                            size: 15,
                            frameSize: 22
                        )
                    }
                } panel: { RecorderInputPopover(model: model, kind: .systemAudio) }
            }
            .firstUseTourTarget("recorder.inputs", in: .recorder, highlight: .recorderInputs)

            RecorderNativeActionButton(
                accessibilityLabel: appLocalized("录制历史"),
                accessibilityIdentifier: "recorder.projects",
                width: Self.itemSize,
                height: Self.itemSize,
                cornerRadius: Self.itemCornerRadius,
                action: {
                    RecorderPopoverPresenter.shared.dismiss()
                    WindowCoordinator.toggleProjectHistory()
                }
            ) {
                RecorderStackedItem(
                    title: "项目",
                    active: true,
                    mutedWhenActive: !historyPresentation.isPresented
                ) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: historyPresentation.isPresented ? "folder.fill" : "folder")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(
                                historyPresentation.isPresented
                                    ? RecorderStyle.ink
                                    : RecorderStyle.ink.opacity(0.82)
                            )
                            .frame(width: 22, height: 22)
                        if !model.recoverableProjects.isEmpty {
                            Circle()
                                .fill(RecorderStyle.amberInk)
                                .frame(width: 6, height: 6)
                                .offset(x: 1, y: 1)
                        }
                    }
                }
                .background {
                    if historyPresentation.isPresented {
                        RoundedRectangle(cornerRadius: Self.itemCornerRadius, style: .continuous)
                            .fill(RecorderStyle.selection)
                    }
                }
            }
            .help(appLocalized("显示或收起录制历史"))
        }
    }

    private func divider(horizontalPadding: CGFloat) -> some View {
        Rectangle()
            .fill(RecorderStyle.line)
            .frame(width: 1, height: 22)
            .padding(.horizontal, horizontalPadding)
            .accessibilityHidden(true)
    }

    private func trigger(_ source: CaptureSource) {
        model.cancelQuickRecordingCountdown()
        RecorderPopoverPresenter.shared.dismiss()
        if activeSource == source {
            model.cancelCurrentCaptureSelection()
        } else {
            model.selectCaptureSource(source)
        }
    }

    private static func label(for mode: CaptureSource) -> String {
        switch mode {
        case .display: "显示器"
        case .window: "窗口"
        case .area: "区域"
        case .device: "设备"
        }
    }
}

private struct RecorderStackedItem<Icon: View>: View {
    let title: String
    let active: Bool
    var mutedWhenActive = false
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        VStack(spacing: 3) {
            icon()
            Text(appLocalized(title))
                .font(.appUI(size: 10.5, weight: active && !mutedWhenActive ? .semibold : .medium))
                .foregroundStyle(
                    active
                        ? (mutedWhenActive ? RecorderStyle.muted : RecorderStyle.ink)
                        : RecorderStyle.faint
                )
                .lineLimit(1)
                .fixedSize()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct RecorderSourceTriggerButton: View {
    let source: CaptureSource
    let title: String
    let width: CGFloat
    let height: CGFloat
    let cornerRadius: CGFloat
    let isActive: Bool
    let action: () -> Void
    @State private var pressed = false

    var body: some View {
        ZStack {
            VStack(spacing: 4) {
                RecorderModeGlyph(mode: source, size: 17)
                Text(appLocalized(title))
                    .font(.appUI(size: 10.5, weight: isActive ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(isActive ? RecorderStyle.ink : RecorderStyle.ink.opacity(0.78))
            .frame(width: width, height: height)
            .background {
                if isActive {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(RecorderStyle.selection)
                }
            }
            .modifier(RecorderPressFeedback(isPressed: pressed, cornerRadius: cornerRadius))
            .accessibilityHidden(true)

            RecorderActionTrigger(
                action: action,
                accessibilityLabel: title,
                accessibilityIdentifier: RecorderCaptureSourceAccessibilityID.value(for: source),
                cornerRadius: cornerRadius,
                highlightOpacity: isActive ? 0.03 : 0.055,
                onPressChange: { pressed = $0 }
            )
        }
        .frame(width: width, height: height)
        .animation(RecorderMotion.quick, value: isActive)
        .help(appLocalized(isActive ? "再次点击退出当前选择" : Self.helpText(for: source)))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private static func helpText(for source: CaptureSource) -> String {
        switch source {
        case .display: "选择显示器并录制"
        case .window: "选择窗口并录制"
        case .area: "框选区域并录制"
        case .device: "选择设备并录制"
        }
    }
}

/// The app's own pictograms for the four things it can record, drawn on one
/// grid with one stroke so they read as a family.
struct RecorderModeGlyph: View {
    let mode: CaptureSource
    var size: CGFloat = 18
    var body: some View {
        RecorderModeShape(mode: mode)
            .stroke(style: StrokeStyle(lineWidth: size / 11, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct RecorderModeShape: Shape {
    let mode: CaptureSource
    func path(in rect: CGRect) -> Path {
        let u = rect.width / 18
        func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: rect.minX + x * u, y: rect.minY + y * u, width: w * u, height: h * u)
        }
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * u, y: rect.minY + y * u) }
        var path = Path()
        switch mode {
        case .display:
            path.addRoundedRect(in: r(1.5, 2.5, 15, 10), cornerSize: CGSize(width: 2.4 * u, height: 2.4 * u), style: .continuous)
            path.move(to: p(6, 15.6)); path.addLine(to: p(12, 15.6))
        case .window:
            path.addRoundedRect(in: r(1.5, 3, 15, 12), cornerSize: CGSize(width: 2.6 * u, height: 2.6 * u), style: .continuous)
            path.move(to: p(4.6, 6.2)); path.addLine(to: p(7.4, 6.2))
        case .area:
            path.addPath(CaptureViewfinder(inset: 2 * u, arm: 4.4 * u, radius: 2.4 * u).path(in: rect))
        case .device:
            path.addRoundedRect(in: r(5, 1.5, 8, 15), cornerSize: CGSize(width: 2.4 * u, height: 2.4 * u), style: .continuous)
            path.move(to: p(8, 13.6)); path.addLine(to: p(10, 13.6))
        }
        return path
    }
}

/// An input says whether it will be recorded with its own shape: a filled
/// glyph when live, a struck-through one when off. No badge, no tinted disc.
struct RecorderInputGlyph: View {
    let on: String
    let off: String
    var enabled = true
    var size: CGFloat = 16
    var frameSize: CGFloat = 44

    var body: some View {
        Image(systemName: enabled ? on : off)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(enabled ? RecorderStyle.ink : RecorderStyle.faint)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: frameSize, height: frameSize)
            .animation(RecorderMotion.quick, value: enabled)
    }
}

/// The microphone also shows that it can hear: a ring that opens with the
/// live input level and rests when the room is quiet.
struct RecorderMicrophoneGlyph: View {
    @ObservedObject var meter: LiveMicrophoneLevelState
    var enabled: Bool
    var iconSize: CGFloat = 16
    var ringSize: CGFloat = 30

    var body: some View {
        let level = enabled ? min(max(meter.value, 0), 1) : 0
        ZStack {
            Circle()
                .strokeBorder(RecorderStyle.mint, lineWidth: 1.5)
                .frame(width: ringSize, height: ringSize)
                .scaleEffect(0.78 + 0.30 * level)
                .opacity(min(1, level * 4))
                .animation(RecorderMotion.reduces ? nil : .spring(response: 0.2, dampingFraction: 0.62), value: level)
            RecorderInputGlyph(on: "mic.fill", off: "mic.slash.fill", enabled: enabled, size: iconSize, frameSize: ringSize)
        }
        .frame(width: ringSize, height: ringSize)
        .accessibilityLabel(appLocalized("输入电平"))
        .accessibilityValue("\(Int(meter.value * 100))%")
    }
}

/// A handful of bars that move with the microphone. Used wherever a compact
/// "this is being heard" signal is enough.
struct RecorderLevelBars: View {
    @ObservedObject var meter: LiveMicrophoneLevelState
    var active = true
    var count = 4
    var height: CGFloat = 14
    private static let response: [Double] = [0.62, 1, 0.8, 0.5, 0.9, 0.7, 0.55, 0.95]

    var body: some View {
        let level = active ? min(max(meter.value, 0), 1) : 0
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<count, id: \.self) { index in
                let reach = min(1, level * 1.6 * Self.response[index % Self.response.count])
                Capsule()
                    .fill(level > 0.02 ? RecorderStyle.mint : RecorderStyle.faint)
                    .frame(width: 2.5, height: 3 + (height - 3) * reach)
            }
        }
        .frame(height: height)
        .animation(RecorderMotion.reduces ? nil : .spring(response: 0.18, dampingFraction: 0.6), value: level)
        .accessibilityHidden(true)
    }
}

