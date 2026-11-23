import AppKit
import RecorderCore
import SwiftUI

/// The idle island. One sliding choice picks what to record, three glyphs say which
/// inputs are live, and the red button records the prepared target. Everything else
/// lives behind the ellipsis.
struct RecorderSetupSurface: View {
    @ObservedObject var model: AppModel
    @AppStorage("recorder.capture-mode") private var storedMode = CaptureSource.display.rawValue
    private static let segmentWidth: CGFloat = 70
    @ObservedObject private var dragGripHover = RecorderDragGripHoverState.shared

    private var mode: CaptureSource {
        CaptureSource(rawValue: storedMode) ?? .display
    }

    var body: some View {
        HStack(spacing: 0) {
            sourceSlider
                .firstUseTourTarget("recorder.source", in: .recorder, highlight: .rounded(20))

            Color.clear
                .frame(width: 16, height: 44)
                .overlay(alignment: .top) {
                    RecorderDragGrip(isRevealed: dragGripHover.isHovering)
                        .offset(y: 3)
                }

            HStack(spacing: 6) {
                RecorderPopoverButton(id: "microphone", title: "麦克风", width: 44, height: 44, showsRestingCircle: true) {
                    RecorderMicrophoneGlyph(meter: model.microphoneInputLevel, enabled: model.configuration.recordsMicrophone)
                } panel: { RecorderInputPopover(model: model, kind: .microphone) }
                RecorderPopoverButton(id: "camera", title: "摄像头", width: 44, height: 44, showsRestingCircle: true) {
                    RecorderInputGlyph(on: "video.fill", off: "video.slash.fill", enabled: model.configuration.recordsCamera)
                } panel: { RecorderInputPopover(model: model, kind: .camera) }
                RecorderPopoverButton(id: "system-audio", title: "系统声音", width: 44, height: 44, showsRestingCircle: true) {
                    RecorderInputGlyph(on: "speaker.wave.2.fill", off: "speaker.slash.fill", enabled: model.configuration.recordsSystemAudio)
                } panel: { RecorderInputPopover(model: model, kind: .systemAudio) }
            }
            .firstUseTourTarget("recorder.inputs", in: .recorder, highlight: .recorderInputs)

            Rectangle()
                .fill(RecorderStyle.line)
                .frame(width: 1, height: 18)
                .padding(.horizontal, 3)
                .accessibilityHidden(true)

            RecorderPopoverButton(id: "destination", title: "保存与录制配置", width: 44, height: 44, panelWidth: 300, showsRestingCircle: true) {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(RecorderStyle.muted)
                    .frame(width: 44, height: 44)
            } panel: { RecorderSavePopover(model: model) }
            .firstUseTourTarget("recorder.save", in: .recorder, highlight: .rounded(22))

            recordButton.padding(.leading, 6)

        }
        .padding(.horizontal, 8)
        .frame(height: 56)
        .foregroundStyle(RecorderStyle.ink)
        .firstUseTour(.recorder, enabled: model.phase == .setup && !model.showsRequiredPermissionGate
            && model.quickRecordingCountdown == nil && !model.recordingTargetIsResolving)
        .onAppear { syncConfirmedSource(model.selectedCaptureSource) }
        .task { await model.prepareRecorderTarget() }
        .onChange(of: model.selectedCaptureSource) { _, source in syncConfirmedSource(source) }
    }

    /// 拖动结束后才打开选择器，避免滑块经过中间选项时打断手势。
    private var sourceSlider: some View {
        HStack(spacing: 0) {
            ForEach(CaptureSource.allCases) { source in
                Button {
                    choose(source)
                } label: {
                    HStack(spacing: 4) {
                        RecorderModeGlyph(mode: source, size: 15)
                        Text(appLocalized(Self.label(for: source)))
                            .font(.appUI(size: 11, weight: source == mode ? .semibold : .medium))
                            .fixedSize()
                    }
                    .foregroundStyle(source == mode ? RecorderStyle.ink : RecorderStyle.muted)
                    .frame(width: Self.segmentWidth, height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(source == mode
                    ? model.recorderTargetDescription(for: source) + "\n" + appLocalized("再次点击可重新选择目标")
                    : appLocalized(Self.label(for: source)))
                .accessibilityLabel(appLocalized(Self.label(for: source)))
                .accessibilityValue(source == mode ? model.recorderTargetDescription(for: source) : "")
                .accessibilityAddTraits(source == mode ? .isSelected : [])
                .accessibilityIdentifier("recorder.mode.\(Self.index(of: source))")
            }
        }
        .background(alignment: .leading) {
            Capsule()
                .fill(RecorderStyle.selection)
                .frame(width: Self.segmentWidth, height: 36)
                .offset(x: CGFloat(Self.index(of: mode)) * Self.segmentWidth)
                .animation(RecorderMotion.quick, value: mode)
        }
        .padding(4)
        .background(RecorderStyle.well, in: Capsule())
        .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { value in
            let index = min(max(Int((value.location.x - 4) / Self.segmentWidth), 0), CaptureSource.allCases.count - 1)
            model.cancelQuickRecordingCountdown()
            storedMode = CaptureSource.allCases[index].rawValue
        }.onEnded { _ in
            model.selectCaptureSource(mode)
        })
        .onMoveCommand { direction in
            switch direction {
            case .left: step(-1)
            case .right: step(1)
            default: break
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(appLocalized("录制范围"))
    }

    private var recordButton: some View {
        let isCountingDown = model.quickRecordingCountdown != nil
        let isResolving = model.recordingTargetIsResolving
        let title = appLocalized(isCountingDown
            ? "取消录制倒计时" : isResolving ? "取消准备录制" : model.recorderStartTitle(for: mode))
        return RecorderNativeActionButton(
            accessibilityLabel: title,
            accessibilityIdentifier: RecorderCaptureSourceAccessibilityID.value(for: mode),
            isEnabled: true,
            width: 44,
            height: 44,
            cornerRadius: 22,
            highlightOpacity: 0,
            action: {
                if isCountingDown {
                    model.cancelQuickRecordingCountdown()
                } else {
                    RecorderPopoverPresenter.shared.dismiss()
                    model.requestRecording(for: mode)
                }
            }
        ) {
            ZStack {
                Circle().fill(RecorderStyle.recording).frame(width: 44, height: 44)
                if let countdown = model.quickRecordingCountdown {
                    Text("\(countdown)")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                } else if isResolving {
                    ProgressView().controlSize(.small).tint(.white)
                } else if model.hasRecorderTarget(for: mode) {
                    Circle().fill(.white).frame(width: 12, height: 12)
                } else {
                    Image(systemName: "viewfinder").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                }
            }
            .frame(width: 44, height: 44)
            .animation(RecorderMotion.quick, value: model.quickRecordingCountdown)
        }
        .help(title + "\n" + model.recorderTargetDescription(for: mode))
    }

    private func choose(_ source: CaptureSource) {
        let reselecting = source == mode
        model.cancelQuickRecordingCountdown()
        RecorderPopoverPresenter.shared.dismiss()
        storedMode = source.rawValue
        if source == .display && !reselecting {
            Task { await model.prepareRecorderTarget() }
        } else {
            model.selectCaptureSource(source)
        }
    }

    private func step(_ distance: Int) {
        let index = min(max(Self.index(of: mode) + distance, 0), CaptureSource.allCases.count - 1)
        choose(CaptureSource.allCases[index])
    }

    private func syncConfirmedSource(_ source: CaptureSource?) {
        if let source { storedMode = source.rawValue }
    }

    private static func index(of mode: CaptureSource) -> Int {
        CaptureSource.allCases.firstIndex(of: mode) ?? 0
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

    var body: some View {
        Image(systemName: enabled ? on : off)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(enabled ? RecorderStyle.ink : RecorderStyle.faint)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 44, height: 44)
            .animation(RecorderMotion.quick, value: enabled)
    }
}

/// The microphone also shows that it can hear: a ring that opens with the
/// live input level and rests when the room is quiet.
struct RecorderMicrophoneGlyph: View {
    @ObservedObject var meter: LiveMicrophoneLevelState
    var enabled: Bool

    var body: some View {
        let level = enabled ? min(max(meter.value, 0), 1) : 0
        ZStack {
            Circle()
                .strokeBorder(RecorderStyle.mint, lineWidth: 1.5)
                .frame(width: 30, height: 30)
                .scaleEffect(0.78 + 0.34 * level)
                .opacity(min(1, level * 4))
                .animation(RecorderMotion.reduces ? nil : .spring(response: 0.2, dampingFraction: 0.62), value: level)
            RecorderInputGlyph(on: "mic.fill", off: "mic.slash.fill", enabled: enabled)
        }
        .frame(width: 44, height: 44)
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

