import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Editor

/// One live miniature of the editor, standing on the user's desktop, paired
/// with one grouped settings card underneath.
struct SettingsEditorPage: View {
    @Binding var previewMode: EditorPreviewResolutionMode
    let didResetWindowState: Bool
    let resetWindowState: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var desktop = SettingsDesktopPicture.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsEditorMiniature(
                dark: colorScheme == .dark,
                sharp: previewMode == .full,
                qualityNote: previewMode.detail,
                resetPulse: didResetWindowState,
                desktop: desktop
            )

            SettingsGroup {
                SettingsControlLine(title: "预览画质", titleWidth: 108) {
                    SettingsSegmented(
                        options: EditorPreviewResolutionMode.allCases,
                        selection: $previewMode,
                        label: { $0.label },
                        help: { $0.detail },
                        controlHeight: 28
                    )
                }

                SettingsDivider()

                SettingsControlLine(title: "编辑窗口布局") {
                    HStack(spacing: 8) {
                        if didResetWindowState {
                            Text(appLocalized("已恢复默认大小与位置"))
                                .font(.appUI(size: 11, weight: .medium))
                                .foregroundStyle(SettingsTheme.mint)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .transition(.opacity.combined(with: .offset(x: 6)))
                        }
                        Button(action: resetWindowState) {
                            HStack(spacing: 5) {
                                AppLineIcon(kind: didResetWindowState ? .check : .refresh, size: 12)
                                    .contentTransition(.opacity)
                                Text(appLocalized(didResetWindowState ? "已重置" : "重置布局"))
                            }
                            .foregroundStyle(didResetWindowState ? SettingsTheme.mint : SettingsTheme.textPrimary)
                        }
                        .buttonStyle(SettingsPillButtonStyle(compact: true))
                        .accessibilityLabel(appLocalized(didResetWindowState ? "编辑窗口布局已重置" : "重置编辑窗口布局"))
                    }
                }
            }
        }
        .onAppear { desktop.refresh() }
    }
}

/// A small but complete editor: title bar, canvas, inspector and timeline.
private struct SettingsEditorMiniature: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let dark: Bool
    let sharp: Bool
    let qualityNote: String
    let resetPulse: Bool
    @ObservedObject var desktop: SettingsDesktopPicture

    var body: some View {
        let chrome = Color(white: dark ? 0.115 : 0.985)
        let panel = Color(white: dark ? 0.19 : 0.925)
        let line = Color(white: dark ? 0.30 : 0.80)
        let stage = Color(white: dark ? 0.05 : 0.88)
        let frame = RoundedRectangle(cornerRadius: SettingsLayout.cardRadius, style: .continuous)

        ZStack {
            SettingsDesk(picture: desktop)
                .overlay(Color.black.opacity(dark ? 0.18 : 0.04))

            // A menu bar sells the wallpaper as a display, not a cropped
            // picture behind the window.
            HStack(spacing: 5) {
                Image(systemName: "applelogo")
                    .font(.system(size: 7))
                Capsule().fill(.primary.opacity(0.5)).frame(width: 20, height: 3)
                Capsule().fill(.primary.opacity(0.3)).frame(width: 13, height: 3)
                Spacer(minLength: 0)
                Image(systemName: "wifi")
                    .font(.system(size: 6, weight: .semibold))
                Image(systemName: "battery.100")
                    .font(.system(size: 7))
                Capsule().fill(.primary.opacity(0.5)).frame(width: 16, height: 3)
            }
            .foregroundStyle(.primary.opacity(0.8))
            .padding(.horizontal, 9)
            .frame(height: 15)
            .background(.ultraThinMaterial)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            VStack(spacing: 0) {
                // Title bar.
                HStack(spacing: 4) {
                    Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 6, height: 6)
                    Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 6, height: 6)
                    Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25)).frame(width: 6, height: 6)
                    Spacer()
                    Capsule().fill(line).frame(width: 54, height: 5)
                    Spacer()
                    Capsule().fill(panel).frame(width: 30, height: 10)
                    Capsule().fill(Color(white: dark ? 0.92 : 0.14)).frame(width: 26, height: 10)
                }
                .padding(.horizontal, 9)
                .frame(height: 22)

                HStack(spacing: 6) {
                    // Canvas: the picture drawn at the chosen quality.
                    ZStack(alignment: .bottomLeading) {
                        stage
                        SettingsDesk(picture: desktop, coarse: !sharp)
                            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        Text(qualityNote)
                            .font(.appUI(size: 9, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 6)
                            .frame(height: 15)
                            .background(Color.black.opacity(0.55), in: Capsule())
                            .padding(6)
                            .id(qualityNote)
                            .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottomLeading)))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

                    // Inspector.
                    VStack(alignment: .leading, spacing: 7) {
                        Capsule().fill(line).frame(width: 40, height: 4)
                        RoundedRectangle(cornerRadius: 3).fill(panel).frame(height: 18)
                        Capsule().fill(line.opacity(0.7)).frame(width: 52, height: 4)
                        ZStack(alignment: .leading) {
                            Capsule().fill(panel).frame(height: 3)
                            Capsule().fill(SettingsTheme.mint).frame(width: 34, height: 3)
                            Circle().fill(Color.white).frame(width: 8, height: 8)
                                .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                                .offset(x: 30)
                        }
                        Capsule().fill(line.opacity(0.7)).frame(width: 34, height: 4)
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 3).fill(panel)
                            RoundedRectangle(cornerRadius: 3).fill(panel)
                        }
                        .frame(height: 16)
                        Spacer(minLength: 0)
                    }
                    .padding(7)
                    .frame(width: 88)
                    .background(panel.opacity(0.45), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .padding(.horizontal, 6)

                // Timeline.
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(panel.opacity(0.6))
                    HStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.36, green: 0.55, blue: 0.95).opacity(0.85)).frame(width: 120)
                        RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.30, green: 0.78, blue: 0.55).opacity(0.85)).frame(width: 70)
                        RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.98, green: 0.66, blue: 0.30).opacity(0.85)).frame(width: 96)
                    }
                    .padding(4)
                    Rectangle().fill(Color(white: dark ? 0.95 : 0.15)).frame(width: 1.5).offset(x: 150)
                }
                .frame(height: 26)
                .padding(6)
            }
            .background(chrome, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(dark ? 0.10 : 0.5), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(dark ? 0.5 : 0.25), radius: 16, y: 7)
            .padding(.horizontal, 40)
            .padding(.top, 30)
            .padding(.bottom, 20)
            // Resetting the layout settles the window back into place.
            .keyframeAnimator(initialValue: CGFloat(1), trigger: resetPulse) { [reduceMotion] view, scale in
                view.scaleEffect(reduceMotion || SpringMotion.reducesMotion ? 1 : scale)
            } keyframes: { _ in
                CubicKeyframe(0.94, duration: 0.14)
                SpringKeyframe(1, duration: 0.5, spring: SpringMotion.layoutSpring)
            }
        }
        .frame(height: 290)
        .clipShape(frame)
        .overlay {
            frame
                .strokeBorder(SettingsTheme.cardBorder, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .shadow(color: SettingsTheme.cardShadow, radius: 2.5, y: 1)
        .animation(SpringMotion.layout, value: dark)
        .animation(SpringMotion.layout, value: qualityNote)
        .accessibilityHidden(true)
    }
}
