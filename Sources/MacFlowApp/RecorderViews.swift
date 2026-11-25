import AppKit
import RecorderCore
import SwiftUI

// 全局表面跟随统一明暗外观；内容身份色与侧栏任务调色板同源。
let appBackground = EditorTheme.backgroundDeep
let panelBackground = EditorTheme.panelSurface
let dividerColor = EditorTheme.hairline
/// 中性控件的基础强调色；任务控件使用各自的 EditorConsole 调色板。
let editorAccent = EditorTheme.platinumAccent
/// 缩放／屏幕运镜片段的身份色。
let editorZoomClip = EditorTheme.timelineZoomAccent
let editorCameraSyncClip = EditorConsole.Track.cameraSync.fill
let editorOverlayClip = EditorConsole.Track.overlay.fill

func setupWindowWidth() -> CGFloat { 714 }
func recordingWindowWidth(recordsMicrophone: Bool) -> CGFloat {
    // Initial size only; the live bar reports its actual localized width.
    recordsMicrophone ? 396 : 360
}

struct RecordingQualityWarningPresentation: Equatable, Sendable {
    let title: String
    let recentDroppedFramesText: String
    let recentWriteHealthText: String
    let droppedFramesText: String

    var helpText: String {
        [
            title,
            recentDroppedFramesText,
            recentWriteHealthText,
            droppedFramesText,
            appLocalized("这是画面写入提示，与麦克风录音无关。"),
        ]
            .joined(separator: appLocalized("；"))
    }

    static func make(
        recentWrittenFrames: Int,
        recentDroppedFrames: Int,
        recentElapsed: TimeInterval,
        totalDroppedFrames: Int
    ) -> Self {
        let recentTotal = max(recentWrittenFrames + recentDroppedFrames, 1)
        let dropRatio = Double(recentDroppedFrames) / Double(recentTotal)
        return Self(
            title: appLocalized("画面写入出现丢帧"),
            recentDroppedFramesText: String(
                format: appLocalized("最近 %.1f 秒明确丢弃 %d 帧"),
                max(recentElapsed, 0),
                recentDroppedFrames
            ),
            recentWriteHealthText: String(
                format: appLocalized("同期成功写入 %d 帧 · 丢弃比例 %.1f%%"),
                recentWrittenFrames,
                dropRatio * 100
            ),
            droppedFramesText: String(format: appLocalized("本次录制累计明确丢弃 %ld 帧"), totalDroppedFrames)
        )
    }
}

struct RecordingQualityWarningMonitor: Equatable, Sendable {
    private(set) var warning: RecordingQualityWarningPresentation?
    private var previousMeasurement: FrameRateMeasurement?
    private var consecutiveDropWindows = 0
    private var healthyWindowsAfterWarning = 0

    /// A single isolated dropped frame remains in the project diagnostics but
    /// does not interrupt the user. A visible warning requires either a real
    /// burst or explicit drops in two consecutive measurement windows.
    private static let immediateBurstFrameCount = 3
    private static let immediateBurstRatio = 0.05
    private static let healthyWindowsToClear = 5

    mutating func consume(
        measurement: FrameRateMeasurement?,
        isPaused: Bool
    ) {
        guard let measurement else {
            self = Self()
            return
        }
        guard !isPaused else {
            previousMeasurement = measurement
            consecutiveDropWindows = 0
            return
        }
        guard let previousMeasurement,
              measurement.elapsed >= previousMeasurement.elapsed,
              measurement.deliveredFrames >= previousMeasurement.deliveredFrames,
              measurement.writerDroppedFrames >= previousMeasurement.writerDroppedFrames
        else {
            self.previousMeasurement = measurement
            consecutiveDropWindows = 0
            return
        }

        let recentElapsed = measurement.elapsed - previousMeasurement.elapsed
        let recentWrittenFrames = measurement.deliveredFrames
            - previousMeasurement.deliveredFrames
        let recentDroppedFrames = measurement.writerDroppedFrames
            - previousMeasurement.writerDroppedFrames
        self.previousMeasurement = measurement

        guard recentDroppedFrames > 0 else {
            consecutiveDropWindows = 0
            guard warning != nil else { return }
            healthyWindowsAfterWarning += 1
            if healthyWindowsAfterWarning >= Self.healthyWindowsToClear {
                warning = nil
                healthyWindowsAfterWarning = 0
            }
            return
        }

        consecutiveDropWindows += 1
        healthyWindowsAfterWarning = 0
        let recentTotal = max(recentWrittenFrames + recentDroppedFrames, 1)
        let recentDropRatio = Double(recentDroppedFrames) / Double(recentTotal)
        let isImmediateBurst = recentDroppedFrames >= Self.immediateBurstFrameCount
            || (recentDroppedFrames >= 2
                && recentDropRatio >= Self.immediateBurstRatio)
        guard warning != nil || isImmediateBurst || consecutiveDropWindows >= 2 else {
            return
        }
        warning = RecordingQualityWarningPresentation.make(
            recentWrittenFrames: recentWrittenFrames,
            recentDroppedFrames: recentDroppedFrames,
            recentElapsed: recentElapsed,
            totalDroppedFrames: measurement.writerDroppedFrames
        )
    }
}

struct SetupView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        RecorderSetupSurface(model: model)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(RecorderAccessibilityID.phaseSetup)
        .popover(isPresented: Binding(
            get: { model.recordingTargetNotice != nil },
            set: { if !$0 { model.recordingTargetNotice = nil } }
        ), arrowEdge: .top) {
            Text(model.recordingTargetNotice ?? "")
                .font(.appUI(size: 12, weight: .medium)).padding(14)
                .accessibilityIdentifier("recorder.target.notice")
        }
        .onChange(of: model.captureSetup.target) { _, target in
            if target != nil && model.captureSetup.canStartRecording { model.recordingTargetNotice = nil }
        }
        .onChange(of: model.captureSetup.canStartRecording) { _, available in
            if available { model.recordingTargetNotice = nil }
        }
        .onAppear {
            do { try ProjectStore.validateSavedProjectsFolder() }
            catch { model.errorMessage = error.localizedDescription }
            model.refreshRecentProjects()
            model.refreshCaptureReadiness()
            model.refreshCaptureDevicesInBackground()
        }
        .appDialog(isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) { setupErrorDialog }
    }

    private var setupErrorDialog: AppDialog {
        let message = model.errorMessage ?? "未知错误"
        let recovery = RecorderSetupErrorRecovery.forMessage(message)
        let actions: [AppDialog.Action]
        if recovery == .projectFolder {
            actions = [
                .init(id: "cancel", title: "取消", role: .cancel),
                .init(id: "default", title: "使用默认位置") { _ in
                    ProjectStore.resetSavedProjectsFolder()
                },
                .init(id: "choose", title: "重新选择文件夹…", role: .primary) { _ in model.chooseProjectsFolder() }
            ]
        } else if recovery == .camera {
            actions = [
                .init(id: "cancel", title: "暂不使用摄像头", role: .cancel) { _ in model.selectCamera(nil) },
                .init(id: "settings", title: "打开系统设置", role: .primary) { _ in model.openCameraPrivacySettings() }
            ]
        } else if recovery == .microphone {
            actions = [
                .init(id: "cancel", title: "暂不使用麦克风", role: .cancel) { _ in model.selectMicrophone(nil) },
                .init(id: "settings", title: "打开系统设置", role: .primary) { _ in model.openMicrophonePrivacySettings() }
            ]
        } else {
            actions = [.init(id: "acknowledge", title: "知道了", role: .primary)]
        }
        return AppDialog(title: "操作未完成", message: message, symbol: "exclamationmark.circle", actions: actions)

    }

}
