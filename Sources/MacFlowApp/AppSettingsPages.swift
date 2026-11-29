import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

import AppKit
import RecorderCore
import SwiftUI

// Each settings page is composed for what it holds, from the same parts:
// tiles on the island, the recorder's glyphs, and small live illustrations
// that show the result of a choice instead of describing it.

// MARK: - General

/// App-wide appearance & language, storage & naming, and auxiliary preferences.
struct SettingsGeneralPage: View {
    @Binding var appearance: AppAppearancePreference
    let projectsFolder: URL
    let exportFolder: URL
    let fileLocationError: String?
    let chooseProjectsFolder: () -> Void
    let chooseExportFolder: () -> Void
    let separateOverlappingFolders: () -> Void
    @Binding var soundEnabled: Bool
    let isPlayingSound: Bool
    let playSound: () -> Void
    @ObservedObject private var languageSettings = AppLanguageSettings.shared
    @ObservedObject private var guideAccess = FirstLaunchGuideAccess.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsCaption("外观与语言", isFirst: true)
            SettingsGroup {
                HStack(spacing: 12) {
                    SettingsRowIcon(kind: .appearance)
                    Text(appLocalized("外观"))
                        .font(.appUI(size: 13, weight: .semibold))
                        .foregroundStyle(SettingsTheme.textPrimary)
                    Spacer(minLength: 12)
                    SettingsSegmented(
                        options: AppAppearancePreference.allCases,
                        selection: $appearance,
                        label: { $0.label },
                        icon: \.icon,
                        controlHeight: 28
                    )
                    .frame(width: 288)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(appLocalized("外观偏好"))
                }
                .padding(.horizontal, SettingsLayout.rowPaddingHorizontal)
                .frame(minHeight: 48)

                SettingsDivider()

                HStack(spacing: 12) {
                    SettingsRowIcon(kind: .globe)
                    Text(appLocalized("界面语言"))
                        .font(.appUI(size: 13, weight: .semibold))
                        .foregroundStyle(SettingsTheme.textPrimary)
                    Spacer(minLength: 12)
                    SettingsSegmented(
                        options: AppLanguagePreference.allCases,
                        selection: Binding(
                            get: { languageSettings.selection },
                            set: { languageSettings.select($0) }
                        ),
                        label: languageSegmentLabel,
                        controlHeight: 28
                    )
                    .frame(width: 288)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(appLocalized("界面语言"))
                    .accessibilityValue(languageSettings.selection.label)
                    .accessibilityIdentifier("settings.interface-language")
                    .help(appLocalized("切换后立即生效，无需重新打开 MacFlow"))
                }
                .padding(.horizontal, SettingsLayout.rowPaddingHorizontal)
                .frame(minHeight: 48)
            }

            SettingsCaption("存储与命名")
            SettingsGroup {
                SettingsFolderRow(
                    kind: .project,
                    title: "项目目录",
                    subtitle: "工程源文件包，在录制历史中继续剪辑",
                    url: projectsFolder,
                    change: chooseProjectsFolder
                )

                SettingsDivider()

                SettingsFolderRow(
                    kind: .export,
                    title: "导出目录",
                    subtitle: "导出的 MP4 与音频成品文件",
                    url: exportFolder,
                    change: chooseExportFolder
                )

                SettingsDivider()

                SettingsRecordingNamingRow()
            }

            if AppPreferences.directoriesOverlap(projectsFolder, exportFolder) {
                HStack(spacing: 8) {
                    Text(appLocalized("当前项目目录与导出目录存在包含关系，建议分开存放以避免混淆。"))
                        .font(EditorTypography.helper)
                        .foregroundStyle(SettingsTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Button(appLocalized("恢复推荐分离目录"), action: separateOverlappingFolders)
                        .buttonStyle(SettingsPillButtonStyle(compact: true))
                }
                .padding(.horizontal, 6)
                .padding(.top, 6)
            }

            if let fileLocationError {
                Text(fileLocationError)
                    .font(EditorTypography.helper)
                    .foregroundStyle(SettingsTheme.recording)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
                    .padding(.top, 6)
                    .transition(.opacity)
            }

            SettingsCaption("其他")
            SettingsGroup {
                HStack(spacing: 12) {
                    SettingsRingingBell(ringing: isPlayingSound, enabled: soundEnabled, size: 17)
                        .frame(width: 20)
                    Text(appLocalized("导出完成提示音"))
                        .font(.appUI(size: 13, weight: .semibold))
                        .foregroundStyle(SettingsTheme.textPrimary)
                    Spacer(minLength: 12)
                    SettingsSoundPreviewButton(isPlaying: isPlayingSound, action: playSound)
                    SettingsToggle(isOn: $soundEnabled, accessibilityLabel: "导出完成提示音")
                }
                .padding(.horizontal, SettingsLayout.rowPaddingHorizontal)
                .frame(minHeight: 46)

                SettingsDivider()

                HStack(spacing: 12) {
                    SettingsRowIcon(kind: .sparkle)
                    Text(appLocalized("使用引导"))
                        .font(.appUI(size: 13, weight: .semibold))
                        .foregroundStyle(SettingsTheme.textPrimary)
                    Spacer(minLength: 12)
                    Button {
                        WindowCoordinator.showFirstLaunchGuide()
                    } label: {
                        Text(appLocalized("重新开始"))
                    }
                    .buttonStyle(SettingsPillButtonStyle(compact: true))
                    .disabled(!guideAccess.isAvailable)
                    .help(appLocalized("重看启动动画与功能教学"))
                    .accessibilityIdentifier("settings.first-launch-guide")
                }
                .padding(.horizontal, SettingsLayout.rowPaddingHorizontal)
                .frame(minHeight: 46)
            }
        }
        .animation(SpringMotion.crossfade, value: fileLocationError)
    }

    private func languageSegmentLabel(_ language: AppLanguagePreference) -> String {
        switch language {
        case .system: appLocalized("跟随系统")
        case .simplifiedChinese: "简体中文"
        case .english: "English"
        }
    }
}

struct SettingsRowIcon: View {
    let kind: AppLineIcon.Kind
    var body: some View {
        AppLineIcon(kind: kind, size: 17)
            .foregroundStyle(SettingsTheme.textSecondary)
            .frame(width: 20)
            .accessibilityHidden(true)
    }
}

private struct SettingsRecordingNamingRow: View {
    @AppStorage(AppPreferences.recordingNamingTemplateKey)
    private var storedTemplate = RecordingNamingTemplate.sourceAndTime.rawValue
    @AppStorage(AppPreferences.recordingNamingCustomPrefixKey)
    private var customPrefix = ""

    private var templateBinding: Binding<RecordingNamingTemplate> {
        Binding(
            get: { RecordingNamingTemplate(rawValue: storedTemplate) ?? .sourceAndTime },
            set: { storedTemplate = $0.rawValue }
        )
    }

    private var template: RecordingNamingTemplate {
        RecordingNamingTemplate(rawValue: storedTemplate) ?? .sourceAndTime
    }

    private var previewText: String {
        RecordingProjectNaming.preview(template: template, customPrefix: customPrefix)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text(appLocalized("录制命名"))
                    .font(.appUI(size: 13, weight: .semibold))
                    .foregroundStyle(SettingsTheme.textPrimary)
                Spacer(minLength: 8)
                Text(previewText)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(SettingsTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(SettingsTheme.track, in: Capsule())
                    .accessibilityLabel(appLocalized("命名样例"))
                    .accessibilityValue(previewText)
            }

            SettingsSegmented(
                options: RecordingNamingTemplate.allCases,
                selection: templateBinding,
                label: \.label,
                controlHeight: 28
            )

            if template == .customPrefix {
                TextField(appLocalized("输入自定义前缀，例如：产品演示"), text: $customPrefix)
                    .textFieldStyle(.plain)
                    .font(.appUI(size: 12.5))
                    .foregroundStyle(SettingsTheme.textPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(SettingsTheme.track, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .accessibilityLabel(appLocalized("自定义文件名前缀"))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, SettingsLayout.rowPaddingHorizontal)
        .padding(.vertical, 12)
        .animation(SpringMotion.layout, value: template)
    }
}

private struct SettingsFolderRow: View {
    let kind: SettingsFolderArtwork.Kind
    let title: String
    let subtitle: String
    let url: URL
    let change: () -> Void
    @State private var hovered = false

    private var compactPath: String {
        let raw = url.path(percentEncoded: false)
        let home = NSHomeDirectory()
        if raw == home { return "~" }
        if raw.hasPrefix(home + "/") {
            return "~" + String(raw.dropFirst(home.count))
        }
        return raw
    }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                FinderReveal.select(url)
            } label: {
                HStack(spacing: 11) {
                    SettingsFolderArtwork(kind: kind, open: hovered)
                        .scaleEffect(0.84)
                        .frame(width: 36, height: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(appLocalized(title))
                                .font(.appUI(size: 13, weight: .semibold))
                                .foregroundStyle(SettingsTheme.textPrimary)
                            Text(appLocalized(subtitle))
                                .font(.appUI(size: 11))
                                .foregroundStyle(SettingsTheme.textSecondary.opacity(0.85))
                                .lineLimit(1)
                        }
                        Text(compactPath)
                            .font(.appUI(size: 11.5))
                            .foregroundStyle(SettingsTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .id(url)
                            .transition(.opacity)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(SettingsPressStyle(scale: EditorControlFeedback.cardPressedScale))
            .appButtonKeyboardFocus(in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .help(appLocalized("在访达中显示"))
            .accessibilityLabel(String(format: appLocalized("在访达中显示%@"), appLocalized(title)))
            .accessibilityValue(url.path(percentEncoded: false))

            Button(action: change) {
                Text(appLocalized("更改…"))
            }
            .buttonStyle(SettingsPillButtonStyle(compact: true))
            .accessibilityLabel(String(format: appLocalized("更改%@"), appLocalized(title)))
        }
        .padding(.horizontal, SettingsLayout.rowPaddingHorizontal)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hovered ? SettingsTheme.hover : .clear)
        .onHover { inside in withAnimation(SpringMotion.layout) { hovered = inside } }
        .animation(SpringMotion.layout, value: url)
    }
}

/// A folder whose front tilts open while the pointer is over its tile,
/// lifting the sheet inside. The badge says what lives there.
struct SettingsFolderArtwork: View {
    enum Kind { case project, export }
    let kind: Kind
    let open: Bool

    // Every layer is opaque so nothing behind the front panel shows through.
    // Matched saturation/luminance pair: soft Finder blue (projects) & muted sage teal (exports).
    private static let projectBack = Color(nsColor: RecorderStyle.adaptive(
        NSColor(calibratedRed: 0.357, green: 0.557, blue: 0.788, alpha: 1),
        NSColor(calibratedRed: 0.239, green: 0.369, blue: 0.529, alpha: 1)))
    private static let projectFront = Color(nsColor: RecorderStyle.adaptive(
        NSColor(calibratedRed: 0.463, green: 0.659, blue: 0.878, alpha: 1),
        NSColor(calibratedRed: 0.325, green: 0.478, blue: 0.675, alpha: 1)))
    private static let exportBack = Color(nsColor: RecorderStyle.adaptive(
        NSColor(calibratedRed: 0.294, green: 0.569, blue: 0.494, alpha: 1),
        NSColor(calibratedRed: 0.184, green: 0.400, blue: 0.345, alpha: 1)))
    private static let exportFront = Color(nsColor: RecorderStyle.adaptive(
        NSColor(calibratedRed: 0.384, green: 0.678, blue: 0.596, alpha: 1),
        NSColor(calibratedRed: 0.255, green: 0.502, blue: 0.439, alpha: 1)))
    private static let sheet = Color(nsColor: RecorderStyle.adaptive(
        NSColor(calibratedRed: 0.949, green: 0.957, blue: 0.969, alpha: 1),
        NSColor(white: 0.90, alpha: 1)))

    var body: some View {
        let lift = open && !SpringMotion.reducesMotion
        let back = kind == .project ? Self.projectBack : Self.exportBack
        let front = kind == .project ? Self.projectFront : Self.exportFront
        ZStack(alignment: .bottom) {
            // Back panel with its tab, one opaque silhouette.
            ZStack(alignment: .topLeading) {
                UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3, style: .continuous)
                    .frame(width: 17, height: 8)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .frame(width: 42, height: 30)
                    .offset(y: 4)
            }
            .frame(width: 42, height: 34, alignment: .topLeading)
            .foregroundStyle(back)

            // The sheet inside.
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Self.sheet)
                .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
                .frame(width: 32, height: 22)
                .offset(y: lift ? -12 : -7)

            // Front panel with a fine highlight along its top edge.
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(front)
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0)],
                                                     startPoint: .top, endPoint: .center), lineWidth: 1)
                }
                .overlay {
                    AppLineIcon(kind: kind == .project ? .film : .share, size: 12)
                        .foregroundStyle(Color.white)
                }
                .shadow(color: .black.opacity(0.12), radius: 1.5, y: -0.5)
                .frame(width: 42, height: 24)
                .rotation3DEffect(.degrees(lift ? -28 : 0), axis: (x: 1, y: 0, z: 0),
                                  anchor: .bottom, perspective: 0.6)
        }
        .frame(width: 42, height: 36)
        .accessibilityHidden(true)
    }
}
