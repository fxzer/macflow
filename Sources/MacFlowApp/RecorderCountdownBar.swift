import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

struct RecorderCountdownBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            if let countdown = model.quickRecordingCountdown {
                ZStack {
                    Circle().fill(RecorderStyle.recording).frame(width: 26, height: 26)
                    Text("\(countdown)")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .contentTransition(reduceMotion || SpringMotion.reducesMotion ? .identity : .numericText())
                }
                .animation(SpringMotion.animation(.quick, reduceMotion: reduceMotion), value: countdown)
                Text(appLocalized("即将开始录制"))
                    .font(.appUI(size: 13, weight: .semibold))
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                ProgressView().controlSize(.small)
                Text(appLocalized(model.isWaitingForRerecordCamera ? "正在等待摄像头就绪（最多 6 秒）…" : model.isCancellingPreparation ? "正在取消准备…" : "正在准备录制…"))
                    .font(.appUI(size: 13, weight: .medium))
                    .fixedSize(horizontal: true, vertical: false)
            }

            Button(action: model.cancelQuickRecordingCountdown) {
                HStack(spacing: 6) {
                    Text(appLocalized("取消"))
                    RecorderKeyHint(key: "ESC")
                }
                .font(.appUI(size: 12, weight: .medium))
                .foregroundStyle(RecorderStyle.muted)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RecorderStyle.well, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 15))
            .help(appLocalized(model.isWaitingForRerecordCamera ? "取消重新录制" : model.quickRecordingCountdown != nil ? "取消录制倒计时" : "取消准备录制"))
            .accessibilityLabel(appLocalized(model.isWaitingForRerecordCamera ? "取消重新录制" : model.quickRecordingCountdown != nil ? "取消录制倒计时" : "取消准备录制"))
            .disabled(model.isCancellingPreparation)
        }
        .padding(.leading, 12)
        .padding(.trailing, 9)
        .frame(height: 48)
        .fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(RecorderStyle.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recorder.phase.countdown")
    }
}
