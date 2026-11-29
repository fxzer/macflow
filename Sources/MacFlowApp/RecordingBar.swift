import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

struct RecordingBar: View {
    @ObservedObject var model: AppModel
    var onContentWidthChange: (CGFloat) -> Void = { _ in }
    @State private var qualityWarningMonitor = RecordingQualityWarningMonitor()
    @State private var armedAction: RecordingBarAction?
    @State private var armedRunID: RecordingRunID?
    @State private var armedCountdownProgress: CGFloat = 1
    @State private var disarmTask: Task<Void, Never>?
    @State private var armedGeneration = UUID()

    var body: some View {
        let isPreparing = model.phase == .preparing
        let isDiscarding = model.phase == .finishing && model.recorderTransitionStage == .discardingRecording
        let isSaving = model.phase == .finishing && model.recorderTransitionStage != .discardingRecording
        let isPendingTransition = isPreparing || isDiscarding || isSaving
        HStack(spacing: 0) {
            recordingStatusCapsule(isPreparing: isPreparing, isDiscarding: isDiscarding, isSaving: isSaving)
            barDivider
            recordingToolsGroup(isDisabled: isPendingTransition)
            barDivider
            recordingTransportGroup(isPreparing: isPreparing, isDisabled: isDiscarding || isSaving)
            stopButton(isPreparing: isPreparing, isDiscarding: isDiscarding, isSaving: isSaving).padding(.leading, 4)
        }
        // 外框高 48pt（圆角 24），左右 6pt 间距配合左 36pt 跑道胶囊与右 36pt 红停圆钮形成绝对同心平衡。
        .padding(.horizontal, 6)
        .frame(height: 48)
        .fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(RecorderStyle.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(
            isPreparing
                ? RecorderAccessibilityID.phasePreparing
                : RecorderAccessibilityID.phaseRecording
        )
        .appDialog(isPresented: Binding(
            get: { model.lastProblem.map { $0.severity != .info } ?? false },
            set: { if !$0 { model.clearProblem() } }
        )) {
            AppDialog(title: "录制提示", message: model.lastProblem?.message ?? appLocalized("未知错误"),
                      symbol: "exclamationmark.circle",
                      actions: [.init(id: "acknowledge", title: "知道了", role: .primary)])
        }
        .onAppear {
            qualityWarningMonitor.consume(
                measurement: model.recorder.liveMeasurement,
                isPaused: model.isRecordingPaused
            )
        }
        .onChange(of: model.recorder.liveMeasurement) { _, measurement in
            qualityWarningMonitor.consume(
                measurement: measurement,
                isPaused: model.isRecordingPaused
            )
        }
        .onChange(of: model.isRecordingPaused) { _, isPaused in
            qualityWarningMonitor.consume(
                measurement: model.recorder.liveMeasurement,
                isPaused: isPaused
            )
        }
        .onChange(of: model.isPauseTransitioning) { _, transitioning in
            if transitioning { disarm() }
        }
        .onChange(of: isPendingTransition) { _, pending in
            if pending { disarm() }
        }
        .onDisappear { disarm() }
    }

    /// 左端 36pt 同心椭圆跑道胶囊：收口呼吸红点、计时器与麦克风音量条，稳住左侧视觉重心。
    private func recordingStatusCapsule(isPreparing: Bool, isDiscarding: Bool, isSaving: Bool) -> some View {
        let isMutedState = isPreparing || isDiscarding || isSaving || model.isRecordingPaused
        return HStack(spacing: 8) {
            RecordingIndicator(
                isPaused: model.isRecordingPaused,
                isPreparing: isPreparing,
                isQuiescent: isDiscarding || isSaving,
                isCancelling: model.isCancellingPreparation || isDiscarding
            )
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                Text(isPreparing ? "00:00" : elapsedText(at: context.date))
                    .font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(
                        isMutedState
                            ? RecorderStyle.muted
                            : RecorderStyle.ink
                    )
                    .contentTransition(
                        (isPreparing || isDiscarding || isSaving || SpringMotion.reducesMotion) ? .identity : .numericText()
                    )
                    .frame(minWidth: 44, alignment: .leading)
            }
            .accessibilityLabel(appLocalized(
                isPreparing
                    ? (model.isCancellingPreparation ? "正在取消准备" : "正在准备录制")
                    : (isSaving ? "正在保存录制" : (model.isRecordingPaused ? "已暂停" : "录制中"))
            ))
            if model.configuration.recordsMicrophone {
                RecorderLevelBars(
                    meter: model.microphoneInputLevel,
                    active: !isPreparing && !isDiscarding && !isSaving && !model.isRecordingPaused
                )
                    .help("麦克风实时音量")
            }
            recordingQualityWarning
        }
        .padding(.leading, 12)
        .padding(.trailing, 13)
        .frame(height: 36)
        .background(
            Capsule(style: .continuous)
                .fill(
                    isMutedState
                        ? RecorderStyle.well
                        : RecorderStyle.recording.opacity(0.11)
                )
        )
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(
                    isMutedState
                        ? RecorderStyle.line
                        : RecorderStyle.recording.opacity(0.18),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
        }
        .fixedSize(horizontal: true, vertical: false)
        .animation(SpringMotion.quick, value: isPreparing)
        .animation(SpringMotion.quick, value: isDiscarding)
        .animation(SpringMotion.quick, value: isSaving)
        .animation(SpringMotion.quick, value: model.isRecordingPaused)
    }

    private var barDivider: some View {
        Rectangle()
            .fill(RecorderStyle.line)
            .frame(width: 1, height: 16)
            .padding(.horizontal, 6)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var recordingQualityWarning: some View {
        if let warning = qualityWarningMonitor.warning {
            RecorderPopoverButton(id: "recording-quality", title: warning.title, width: 24, height: 28) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.orange)
            } panel: {
                RecorderActionList(title: warning.title, items: [
                    .info(warning.recentDroppedFramesText), .info(warning.recentWriteHealthText),
                    .info(warning.droppedFramesText), .separator,
                    .info("可变帧率的正常降帧不会触发此提示"), .info("这是画面写入提示，与录音无关")
                ])
            }.help(warning.helpText)
        }
    }

    /// 辅助工具组：标记与备忘录（统一空心线性图标）。
    private func recordingToolsGroup(isDisabled: Bool) -> some View {
        HStack(spacing: 2) {
            recordingActionButton(icon: "bookmark", accessibilityLabel: appLocalized("添加录制标记"),
                accessibilityIdentifier: "recorder.recording.marker",
                isEnabled: !isDisabled && model.canAddRecordingMarker, action: {
                    disarm()
                    model.addRecordingMarker()
                })
                .overlay(alignment: .topTrailing) {
                    if !model.project.recordingMarkers.isEmpty {
                        Text(model.project.recordingMarkers.count, format: .number)
                            .font(.system(size: 9, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(RecorderStyle.ink)
                            .contentTransition(SpringMotion.reducesMotion ? .identity : .numericText())
                            .offset(x: -3, y: 7)
                            .allowsHitTesting(false)
                    }
                }
                .help(appLocalized(model.recordingMarkerShortcutAvailable
                    ? "添加录制标记（⌃⌥M）；保存到项目，不会录入画面"
                    : "添加录制标记；全局快捷键不可用，请使用此按钮"))
            RecorderMemoButton(size: 36)
                .disabled(isDisabled)
                .opacity(isDisabled ? 0.4 : 1)
        }
    }

    /// 高频录控组：暂停/继续、重新录制（二次点击防误触）、丢弃录制（二次点击防误触）。
    private func recordingTransportGroup(isPreparing: Bool, isDisabled: Bool) -> some View {
        HStack(spacing: 2) {
            recordingActionButton(icon: model.isRecordingPaused ? "play" : "pause",
                accessibilityLabel: model.isRecordingPaused ? "继续录制" : "暂停录制",
                accessibilityIdentifier: RecorderAccessibilityID.recordingPauseResume,
                isEnabled: !isPreparing && !isDisabled && !model.isPauseTransitioning, action: {
                    disarm()
                    model.toggleRecordingPause()
                })
            armedControlButton(
                action: .restart,
                icon: "arrow.counterclockwise",
                title: "重新录制",
                armedTitle: "再次点击确认重录",
                identifier: "recorder.recording.restart",
                isPreparing: isPreparing,
                isDisabled: isDisabled
            )
            armedControlButton(
                action: .discard,
                icon: "trash",
                title: "丢弃录制",
                armedTitle: "再次点击确认丢弃",
                identifier: "recorder.recording.discard",
                isPreparing: isPreparing,
                isDisabled: isDisabled
            )
        }
    }

    private func armedControlButton(
        action: RecordingBarAction,
        icon: String,
        title: String,
        armedTitle: String,
        identifier: String,
        isPreparing: Bool,
        isDisabled: Bool
    ) -> some View {
        let isArmed = !isPreparing && !isDisabled && armedAction == action
        let canInteract = !isDisabled && (isPreparing
            ? (action == .discard && !model.isCancellingPreparation)
            : !model.isPauseTransitioning)
        let labelText = appLocalized(
            isPreparing && action == .discard
                ? (model.isCancellingPreparation ? "正在取消准备…" : "取消准备录制")
                : (isArmed ? armedTitle : title)
        )
        let armedFill: Color = action == .discard
            ? RecorderStyle.recording
            : Color(red: 0.94, green: 0.56, blue: 0.14)
        return RecorderNativeActionButton(
            accessibilityLabel: labelText,
            accessibilityIdentifier: identifier,
            isEnabled: canInteract,
            width: 36,
            height: 36,
            cornerRadius: 18,
            highlightOpacity: isArmed ? 0 : 0.05,
            action: {
                if isPreparing {
                    if action == .discard { model.cancelRecordingPreparation() }
                } else {
                    handleArmedTap(action)
                }
            }
        ) {
            ZStack {
                if isArmed {
                    Circle()
                        .fill(armedFill)
                        .padding(3)
                        .transition(.scale(scale: 0.65).combined(with: .opacity))
                    Circle()
                        .inset(by: 5)
                        .trim(from: 1 - armedCountdownProgress, to: 1)
                        .stroke(.white.opacity(0.65), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .id(armedGeneration)
                        .transition(.opacity)
                }
                Image(systemName: isArmed ? (action == .discard ? "trash.fill" : "arrow.counterclockwise") : icon)
                    .font(.system(size: isArmed ? 12.5 : 13.5, weight: isArmed ? .bold : .medium))
                    .foregroundStyle(isArmed ? .white : RecorderStyle.ink)
                    .contentTransition(SpringMotion.reducesMotion ? .identity : .symbolEffect(.replace))
            }
            .frame(width: 36, height: 36)
            .animation(SpringMotion.quick, value: isArmed)
        }
        .help(labelText)
    }

    private func handleArmedTap(_ action: RecordingBarAction) {
        if armedAction == action {
            let targetRunID = armedRunID
            disarmTask?.cancel()
            disarmTask = nil
            armedAction = nil
            armedRunID = nil
            armedCountdownProgress = 1
            guard model.recordingRuns.active?.id == targetRunID else { return }
            if action == .restart {
                model.restartCurrentRecording()
            } else {
                model.discardCurrentRecording()
            }
            return
        }
        disarmTask?.cancel()
        let generation = UUID()
        armedGeneration = generation
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) { armedCountdownProgress = 1 }
        withAnimation(SpringMotion.quick) {
            armedAction = action
            armedRunID = model.recordingRuns.active?.id
        }
        DispatchQueue.main.async {
            guard self.armedAction == action, self.armedGeneration == generation else { return }
            withAnimation(.linear(duration: 3.0)) {
                self.armedCountdownProgress = 0
            }
        }
        disarmTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            disarm()
        }
    }

    private func disarm() {
        disarmTask?.cancel()
        disarmTask = nil
        armedGeneration = UUID()
        guard armedAction != nil || armedRunID != nil else { return }
        withAnimation(SpringMotion.quick) {
            armedAction = nil
            armedRunID = nil
            armedCountdownProgress = 1
        }
    }

    /// Ending the take is the island's one solid, coloured control.
    private func stopButton(isPreparing: Bool, isDiscarding: Bool, isSaving: Bool) -> some View {
        let canStopOrCancel = !isDiscarding && !isSaving && (!isPreparing || !model.isCancellingPreparation)
        let label = appLocalized(
            isPreparing
                ? (model.isCancellingPreparation ? "正在取消准备…" : "取消准备录制")
                : (isSaving ? "正在保存录制" : "结束录制")
        )
        return RecorderNativeActionButton(accessibilityLabel: label,
            accessibilityIdentifier: RecorderAccessibilityID.recordingStop,
            isEnabled: canStopOrCancel,
            width: 36, height: 36, cornerRadius: 18, highlightOpacity: 0, action: {
                disarm()
                if isPreparing {
                    model.cancelRecordingPreparation()
                } else {
                    model.stopRecording()
                }
            }) {
            ZStack {
                Circle().fill(RecorderStyle.recording)
                if isSaving {
                    RecordingStopSpinner()
                } else {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(.white).frame(width: 11, height: 11)
                }
            }
            .frame(width: 36, height: 36)
        }
    }

    private func recordingActionButton(icon: String, accessibilityLabel: String,
        accessibilityIdentifier: String, isEnabled: Bool = true,
        action: @escaping () -> Void) -> some View {
        RecorderNativeActionButton(accessibilityLabel: appLocalized(accessibilityLabel),
            accessibilityIdentifier: accessibilityIdentifier, isEnabled: isEnabled,
            width: 36, height: 36, cornerRadius: 18, highlightOpacity: 0.05, action: action) {
            Image(systemName: icon).font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(RecorderStyle.ink)
                .contentTransition(SpringMotion.reducesMotion ? .identity : .symbolEffect(.replace))
                .frame(width: 36, height: 36)
        }
    }

    private func elapsedText(at date: Date) -> String {
        let seconds = max(Int(model.elapsedRecordingTime(at: date)), 0)
        // Past an hour, "75:03" stops reading as a duration.
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

private enum RecordingBarAction {
    case restart
    case discard
}

private struct RecordingStopSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spinPhase = false

    var body: some View {
        Group {
            if reduceMotion {
                Circle()
                    .fill(.white.opacity(0.9))
                    .frame(width: 8, height: 8)
            } else {
                Circle()
                    .trim(from: 0.14, to: 0.80)
                    .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: 12.5, height: 12.5)
                    .rotationEffect(.degrees(spinPhase ? 360 : 0))
                    .animation(.linear(duration: SpringMotion.indicatorSpinDuration).repeatForever(autoreverses: false), value: spinPhase)
                    .onAppear { spinPhase = true }
                    .onDisappear { spinPhase = false }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A live take breathes; a preparing one spins a lightweight arc in the same 8pt slot; a paused one holds still in amber.
private struct RecordingIndicator: View {
    let isPaused: Bool
    let isPreparing: Bool
    let isQuiescent: Bool
    let isCancelling: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false
    @State private var spinPhase = false

    var body: some View {
        Group {
            if isPreparing {
                if reduceMotion {
                    Circle()
                        .fill(RecorderStyle.recording.opacity(isCancelling ? 0.45 : 0.72))
                        .frame(width: 8, height: 8)
                } else {
                    Circle()
                        .trim(from: 0.12, to: 0.78)
                        .stroke(
                            RecorderStyle.recording.opacity(isCancelling ? 0.5 : 0.9),
                            style: StrokeStyle(lineWidth: 1.8, lineCap: .round)
                        )
                        .frame(width: 8, height: 8)
                        .rotationEffect(.degrees(spinPhase ? 360 : 0))
                        .animation(.linear(duration: SpringMotion.indicatorSpinDuration).repeatForever(autoreverses: false), value: spinPhase)
                        .onAppear { spinPhase = true }
                        .onDisappear { spinPhase = false }
                }
            } else {
                let breathes = !isPaused && !isQuiescent && !isCancelling && !reduceMotion
                let settledOpacity: Double = isCancelling ? 0.45 : (isQuiescent ? 0.78 : (breathes && dimmed ? 0.32 : 1))
                Circle()
                    .fill(isPaused ? Color(red: 0.95, green: 0.62, blue: 0.2) : RecorderStyle.recording)
                    .frame(width: 8, height: 8)
                    .opacity(settledOpacity)
                    .animation(
                        breathes ? .easeInOut(duration: SpringMotion.indicatorBreathDuration).repeatForever(autoreverses: true) : SpringMotion.crossfade,
                        value: dimmed
                    )
                    .onAppear { dimmed = breathes }
                    .onChange(of: breathes) { _, value in dimmed = value }
            }
        }
        .accessibilityHidden(true)
    }
}
