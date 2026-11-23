import AppKit
import RecorderCore
import SwiftUI

/// The idle island. Four action triggers launch each capture mode on demand
/// without a hidden pre-selected target; three glyphs control live inputs, and
/// everything else lives behind the ellipsis.
struct RecorderSetupSurface: View {
    @ObservedObject var model: AppModel
    private static let segmentWidth: CGFloat = 70
    @ObservedObject private var dragGripHover = RecorderDragGripHoverState.shared

    private var activeSource: CaptureSource? {
        model.activeCaptureSelectionSource
    }

    var body: some View {
        HStack(spacing: 0) {
            sourceTriggers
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
        }
        .padding(.horizontal, 8)
        .frame(height: 56)
        .foregroundStyle(RecorderStyle.ink)
        .firstUseTour(.recorder, enabled: model.phase == .setup && !model.showsRequiredPermissionGate
            && !model.isQuickRecordingPending && activeSource == nil)
    }

    private var sourceTriggers: some View {
        HStack(spacing: 2) {
            ForEach(CaptureSource.allCases) { source in
                RecorderSourceTriggerButton(
                    source: source,
                    title: Self.label(for: source),
                    width: Self.segmentWidth,
                    isActive: activeSource == source,
                    action: { trigger(source) }
                )
            }
        }
        .padding(4)
        .background(RecorderStyle.well, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(appLocalized("录制范围"))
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

private struct RecorderSourceTriggerButton: View {
    let source: CaptureSource
    let title: String
    let width: CGFloat
    let isActive: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                RecorderModeGlyph(mode: source, size: 15)
                Text(appLocalized(title))
                    .font(.appUI(size: 11, weight: isActive ? .semibold : .medium))
                    .fixedSize()
            }
            .foregroundStyle(isActive || hovered ? RecorderStyle.ink : RecorderStyle.muted)
            .frame(width: width, height: 36)
            .background {
                if isActive {
                    Capsule().fill(RecorderStyle.selection)
                } else if hovered {
                    Capsule().fill(RecorderStyle.selection.opacity(0.55))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 18))
        .appButtonKeyboardFocus(in: Capsule())
        .onHover { value in
            withAnimation(RecorderMotion.fade) { hovered = value }
        }
        .animation(RecorderMotion.quick, value: isActive)
        .help(appLocalized(isActive ? "再次点击退出当前选择" : Self.helpText(for: source)))
        .accessibilityLabel(appLocalized(title))
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier(RecorderCaptureSourceAccessibilityID.value(for: source))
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

