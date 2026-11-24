import AppKit
import SwiftUI

/// Identity in the centre of the island and update controls in one bar.
struct AppAboutSettingsView: View {
    @ObservedObject private var updateController = AppUpdateController.shared
    @State private var heroArrived = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 76, height: 76)
                    .shadow(color: RecorderStyle.lift, radius: 12, y: 6)
                    .scaleEffect(heroArrived || RecorderMotion.reduces ? 1 : 0.84)
                    .offset(y: heroArrived || RecorderMotion.reduces ? 0 : 6)
                    .accessibilityHidden(true)

                VStack(spacing: 5) {
                    Text(AppIdentity.displayName)
                        .font(.appUI(size: 21, weight: .semibold))
                        .foregroundStyle(RecorderStyle.ink)

                    Text(appLocalized("丝滑、优雅的高性能屏幕录制工具"))
                        .font(.appUI(size: 12))
                        .foregroundStyle(SettingsTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(updateController.currentVersionDescription)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(SettingsTheme.textSecondary)
                    .padding(.horizontal, 10)
                    .frame(height: 22)
                    .background(SettingsTheme.track, in: Capsule(style: .continuous))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
            .padding(.bottom, 22)
            .onAppear {
                withAnimation((RecorderMotion.morph ?? .easeOut(duration: 0.2)).delay(0.14)) { heroArrived = true }
            }

            SettingsGroup {
                HStack(spacing: 12) {
                    AppLineIcon(kind: .refresh, size: 17)
                        .foregroundStyle(SettingsTheme.textSecondary)
                    Text(appLocalized("自动检查更新"))
                        .font(.appUI(size: 12.5, weight: .semibold))
                        .foregroundStyle(SettingsTheme.textPrimary)
                    Spacer(minLength: 8)
                    Button {
                        updateController.checkForUpdates()
                    } label: {
                        Text(appLocalized("检查更新"))
                    }
                    .buttonStyle(SettingsPillButtonStyle(compact: true))
                    .disabled(!updateController.isFormalRelease || !updateController.isReady)
                    .help(appLocalized(updateController.availabilityDescription))
                    .accessibilityHint(appLocalized("从 GitHub Release 检查并安装 MacFlow 新版本"))

                    SettingsToggle(
                        isOn: Binding(
                            get: { updateController.automaticallyChecksForUpdates },
                            set: { updateController.setAutomaticallyChecksForUpdates($0) }
                        ),
                        accessibilityLabel: "自动检查更新"
                    )
                    .disabled(!updateController.isFormalRelease)
                }
                .padding(.horizontal, SettingsLayout.rowPaddingHorizontal)
                .frame(minHeight: 52)
            }
            .padding(.top, 4)
        }
    }
}
