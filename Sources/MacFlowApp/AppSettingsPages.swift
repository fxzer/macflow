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
                    url: projectsFolder,
                    change: chooseProjectsFolder
                )

                SettingsDivider()

                SettingsFolderRow(
                    kind: .export,
                    title: "导出目录",
                    url: exportFolder,
                    change: chooseExportFolder
                )

                SettingsDivider()

                SettingsRecordingNamingRow()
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
                    Text(appLocalized("首次使用引导"))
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
        .animation(RecorderMotion.fade, value: fileLocationError)
    }

    private func languageSegmentLabel(_ language: AppLanguagePreference) -> String {
        switch language {
        case .system: appLocalized("跟随系统")
        case .simplifiedChinese: "简体中文"
        case .english: "English"
        }
    }
}

private struct SettingsRowIcon: View {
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
                Text(appLocalized("新录制默认命名规则"))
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
        .animation(RecorderMotion.settle, value: template)
    }
}

private struct SettingsFolderRow: View {
    let kind: SettingsFolderArtwork.Kind
    let title: String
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
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } label: {
                HStack(spacing: 11) {
                    SettingsFolderArtwork(kind: kind, open: hovered)
                        .scaleEffect(0.84)
                        .frame(width: 36, height: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appLocalized(title))
                            .font(.appUI(size: 13, weight: .semibold))
                            .foregroundStyle(SettingsTheme.textPrimary)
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
            .buttonStyle(SettingsPressStyle(scale: 0.99))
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
        .onHover { inside in withAnimation(RecorderMotion.settle ?? RecorderMotion.fade) { hovered = inside } }
        .animation(RecorderMotion.settle, value: url)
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
        let lift = open && !RecorderMotion.reduces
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

// MARK: - Desktop picture

/// The user's current wallpaper, decoded once at preview sizes. Both the
/// editor and recording pages paint their miniatures on the real desktop.
@MainActor
final class SettingsDesktopPicture: ObservableObject {
    static let shared = SettingsDesktopPicture()
    @Published private(set) var image: NSImage?
    /// A tiny decode drawn without interpolation: honest coarse pixels.
    @Published private(set) var coarse: NSImage?
    private var loadedPath: String?

    func refresh() {
        let path: String
        let isVideo: Bool
        switch SystemWallpaperLibrary.currentBackgroundSource() {
        case let .systemImage(absolutePath): path = absolutePath; isVideo = false
        case let .systemVideo(absolutePath): path = absolutePath; isVideo = true
        default: return
        }
        guard path != loadedPath else { return }
        loadedPath = path
        let url = URL(fileURLWithPath: path)
        Task { [weak self] in
            let full = isVideo
                ? await SystemWallpaperThumbnailLoader.image(at: url, isVideo: true)
                : await WallpaperThumbnailLoader.image(at: url, maximumPixelSize: 1100, aspectRatio: nil)
            let coarse = isVideo ? nil : await WallpaperThumbnailLoader.image(at: url, maximumPixelSize: 34, aspectRatio: nil)
            guard let self, self.loadedPath == path else { return }
            withAnimation(RecorderMotion.fade) {
                self.image = full
                self.coarse = coarse
            }
        }
    }
}

/// The wallpaper filling its frame, or a calm gradient until it arrives.
private struct SettingsDesk: View {
    @ObservedObject var picture: SettingsDesktopPicture
    var coarse = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.42, green: 0.52, blue: 0.70), Color(red: 0.70, green: 0.55, blue: 0.62)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image = picture.image {
                Color.clear
                    .overlay { Image(nsImage: image).resizable().scaledToFill() }
                    .transition(.opacity)
            }
            if coarse, let tiny = picture.coarse {
                Color.clear
                    .overlay {
                        Image(nsImage: tiny)
                            .resizable()
                            .interpolation(.none)
                            .scaledToFill()
                    }
                    .transition(.opacity)
            }
        }
        .clipped()
        .animation(RecorderMotion.settle ?? RecorderMotion.fade, value: coarse)
    }
}

/// A label on the left, its control aligned cleanly on the right inside a `SettingsGroup`.
private struct SettingsControlLine<Control: View>: View {
    let title: String
    var titleWidth: CGFloat? = nil
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(spacing: 12) {
            Text(appLocalized(title))
                .font(.appUI(size: 13, weight: .semibold))
                .foregroundStyle(SettingsTheme.textPrimary)
                .lineLimit(2)
                .frame(width: titleWidth, alignment: .leading)
            if titleWidth == nil {
                Spacer(minLength: 12)
            }
            control()
        }
        .padding(.horizontal, SettingsLayout.rowPaddingHorizontal)
        .frame(minHeight: 48)
    }
}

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
            .keyframeAnimator(initialValue: CGFloat(1), trigger: resetPulse) { view, scale in
                view.scaleEffect(RecorderMotion.reduces ? 1 : scale)
            } keyframes: { _ in
                CubicKeyframe(0.94, duration: 0.14)
                SpringKeyframe(1, duration: 0.5, spring: RecorderMotion.morphSpring)
            }
        }
        .frame(height: 224)
        .clipShape(frame)
        .overlay {
            frame
                .strokeBorder(SettingsTheme.cardBorder, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .shadow(color: SettingsTheme.cardShadow, radius: 2.5, y: 1)
        .animation(RecorderMotion.settle ?? RecorderMotion.fade, value: dark)
        .animation(RecorderMotion.settle ?? RecorderMotion.fade, value: qualityNote)
        .accessibilityHidden(true)
    }
}

// MARK: - Recording

/// A miniature of the next take: the user's desktop inside the capture
/// viewfinder, the recording bar with the default inputs, and the floating
/// camera in the chosen shape. Controls underneath change the scene.
struct SettingsRecordingPage: View {
    @AppStorage(AppPreferences.automaticallyCreatesZoomsKey) private var automaticallyCreatesZooms = true
    @Binding var recordsSystemAudio: Bool
    @Binding var recordsMicrophone: Bool
    let microphoneName: String
    @Binding var cameraShape: RecordingCameraPreviewShape
    @Binding var recordingShortcut: RecordingHotKeyShortcut
    let recordingShortcutAvailable: Bool
    let recordingShortcutFailure: String?
    let setRecordingShortcut: (RecordingHotKeyShortcut) -> Bool
    @ObservedObject private var desktop = SettingsDesktopPicture.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsRecordingScene(
                systemAudio: recordsSystemAudio,
                microphone: recordsMicrophone,
                shape: cameraShape,
                desktop: desktop
            )

            SettingsGroup {
                VStack(alignment: .leading, spacing: 6) {
                    SettingsControlLine(title: "默认音频输入", titleWidth: 108) {
                        HStack(spacing: 6) {
                            SettingsInputChip(title: "系统声音", onSymbol: "speaker.wave.2.fill", offSymbol: "speaker.slash.fill",
                                              isOn: $recordsSystemAudio, accessibilityLabel: "默认录制系统声音")
                            SettingsInputChip(title: "麦克风", onSymbol: "mic.fill", offSymbol: "mic.slash.fill",
                                              isOn: $recordsMicrophone, accessibilityLabel: "默认录制麦克风声音")
                                .help(microphoneName)
                        }
                    }

                    if recordsMicrophone && !microphoneName.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: "mic.fill").font(.system(size: 9, weight: .medium))
                            Text(microphoneName).lineLimit(1).truncationMode(.middle)
                        }
                        .font(.appUI(size: 11, weight: .medium))
                        .foregroundStyle(SettingsTheme.textFaint)
                        .padding(.leading, SettingsLayout.rowPaddingHorizontal + 120)
                        .padding(.trailing, SettingsLayout.rowPaddingHorizontal)
                        .padding(.bottom, 10)
                        .transition(.opacity.combined(with: .offset(y: -4)))
                    }
                }

                SettingsDivider()

                SettingsControlLine(title: "悬浮窗形状", titleWidth: 108) {
                    SettingsSegmented(
                        options: RecordingCameraPreviewShape.allCases,
                        selection: $cameraShape,
                        label: { $0.label },
                        icon: { shape in
                            switch shape {
                            case .circle: .shapeCircle
                            case .roundedSquare: .shapeRounded
                            case .sourceAspect: .shapeWide
                            }
                        },
                        controlHeight: 28
                    )
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(appLocalized("悬浮窗形状"))
                }

                SettingsDivider()

                SettingsControlLine(title: "自动添加缩放") {
                    Toggle(appLocalized("自动添加缩放"), isOn: $automaticallyCreatesZooms)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(RecorderStyle.switchTint)
                        .accessibilityIdentifier("settings.recording.automatic-zoom")
                }

                SettingsDivider()

                VStack(alignment: .trailing, spacing: 6) {
                    SettingsControlLine(title: "全局录制快捷键") {
                        HStack(spacing: 8) {
                            RecordingHotKeyCaptureField(
                                shortcut: recordingShortcut,
                                onCapture: setRecordingShortcut
                            )
                            .frame(width: 148, height: 30)
                            .accessibilityIdentifier("settings.recording.hotkey")
                            Button {
                                _ = setRecordingShortcut(.standard)
                            } label: {
                                AppLineIcon(kind: .refresh, size: 14)
                            }
                            .buttonStyle(SettingsCircleButtonStyle(size: 30))
                            .disabled(recordingShortcut == .standard)
                            .help(appLocalized("恢复 Ctrl+R 默认快捷键"))
                            .accessibilityLabel(appLocalized("恢复 Ctrl+R 默认快捷键"))
                        }
                    }

                    Text(recordingShortcutFailure
                        ?? (recordingShortcutAvailable
                            ? appLocalized("全局生效 · 再按一次停止录制")
                            : appLocalized("快捷键未注册，可能与其他应用冲突。")))
                        .font(.appUI(size: 11, weight: .medium))
                        .foregroundStyle(recordingShortcutFailure == nil && recordingShortcutAvailable
                            ? SettingsTheme.textFaint : SettingsTheme.recording)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, SettingsLayout.rowPaddingHorizontal)
                        .padding(.bottom, 10)
                        .accessibilityIdentifier("settings.recording.hotkey-status")
                }
            }
        }
        .animation(RecorderMotion.settle, value: recordsMicrophone)
        .onAppear { desktop.refresh() }
    }
}

/// An input switch as a compact capsule: lit with the recorder's filled
/// glyph when on, sunk and struck through when off.
private struct SettingsInputChip: View {
    let title: String
    let onSymbol: String
    let offSymbol: String
    @Binding var isOn: Bool
    let accessibilityLabel: String
    @State private var hovered = false

    var body: some View {
        Button {
            withAnimation(RecorderMotion.settle) { isOn.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isOn ? onSymbol : offSymbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(isOn ? SettingsTheme.mint : SettingsTheme.textFaint)
                    .frame(width: 16)
                Text(appLocalized(title))
                    .font(.appUI(size: 12, weight: .semibold))
                    .foregroundStyle(isOn ? SettingsTheme.textPrimary : SettingsTheme.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background {
                Capsule(style: .continuous)
                    .fill(isOn ? SettingsTheme.thumb : RecorderStyle.chrome.opacity(hovered ? 0.08 : 0.05))
                    .shadow(color: isOn ? SettingsTheme.thumbShadow : .clear, radius: 3, y: 1)
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(SettingsTheme.mint.opacity(isOn ? 0.35 : 0), lineWidth: 1)
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(SettingsPressStyle(scale: 0.95))
        .appButtonKeyboardFocus(in: Capsule(style: .continuous))
        .onHover { hovered = $0 }
        .animation(RecorderMotion.settle, value: isOn)
        .animation(RecorderMotion.fade, value: hovered)
        .accessibilityLabel(appLocalized(accessibilityLabel))
        .accessibilityValue(appLocalized(isOn ? "开关状态 · 开启" : "开关状态 · 关闭"))
    }
}

private struct SettingsRecordingScene: View {
    let systemAudio: Bool
    let microphone: Bool
    let shape: RecordingCameraPreviewShape
    @ObservedObject var desktop: SettingsDesktopPicture
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let frame = RoundedRectangle(cornerRadius: SettingsLayout.cardRadius, style: .continuous)
        ZStack {
            SettingsDesk(picture: desktop)

            // A window on the recorded desktop.
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle().fill(Color.primary.opacity(0.18)).frame(width: 5, height: 5)
                    }
                }
                Capsule().fill(Color.primary.opacity(0.12)).frame(width: 96, height: 5)
                Capsule().fill(Color.primary.opacity(0.08)).frame(width: 140, height: 5)
                Capsule().fill(Color.primary.opacity(0.08)).frame(width: 74, height: 5)
            }
            .padding(12)
            .frame(width: 210, height: 108, alignment: .topLeading)
            .background(RecorderStyle.base, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.leading, 34)
            .padding(.top, 30)

            // The capture viewfinder, as on the real display selection.
            CaptureViewfinder(inset: 10, arm: 18, radius: 10)
                .stroke(Color.white.opacity(0.92), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .shadow(color: .black.opacity(0.3), radius: 3)

            // The floating camera.
            SettingsCameraBubble(shape: shape)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 24)
                .padding(.bottom, 22)

            // The recording bar, showing the defaults it will start with.
            SettingsMiniRecorderBar(systemAudio: systemAudio, microphone: microphone)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 20)
        }
        .frame(height: 206)
        .clipShape(frame)
        .overlay {
            frame
                .strokeBorder(SettingsTheme.cardBorder, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .shadow(color: SettingsTheme.cardShadow, radius: 2.5, y: 1)
        .accessibilityHidden(true)
    }
}

/// The idle recording bar at a third of its size.
private struct SettingsMiniRecorderBar: View {
    let systemAudio: Bool
    let microphone: Bool

    var body: some View {
        HStack(spacing: 2) {
            HStack(spacing: 5) {
                RecorderModeGlyph(mode: .display, size: 11)
                Text(appLocalized("显示器"))
                    .font(.appUI(size: 10, weight: .semibold))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 5.5, weight: .bold))
                    .foregroundStyle(RecorderStyle.faint)
            }
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(RecorderStyle.well, in: Capsule())

            glyph(microphone ? "mic.fill" : "mic.slash.fill", on: microphone, ring: true)
            glyph(systemAudio ? "speaker.wave.2.fill" : "speaker.slash.fill", on: systemAudio)

            ZStack {
                Circle().fill(RecorderStyle.recording).frame(width: 22, height: 22)
                Circle().fill(Color.white).frame(width: 7, height: 7)
            }
            .frame(width: 28, height: 28)
        }
        .padding(.horizontal, 5)
        .frame(height: 34)
        .foregroundStyle(RecorderStyle.ink)
        .recorderSurface(radius: 17, castsShadow: true)
    }

    private func glyph(_ symbol: String, on: Bool, ring: Bool = false) -> some View {
        ZStack {
            if ring {
                Circle()
                    .strokeBorder(SettingsTheme.mint, lineWidth: 1)
                    .frame(width: 20, height: 20)
                    .scaleEffect(on ? 1 : 0.6)
                    .opacity(on ? 1 : 0)
            }
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(on ? RecorderStyle.ink : RecorderStyle.faint)
        }
        .frame(width: 26, height: 28)
        .animation(RecorderMotion.settle, value: on)
    }
}

/// The floating camera bubble. Its size and corners travel on the morph
/// spring, so switching shape reads as one object changing form.
private struct SettingsCameraBubble: View {
    let shape: RecordingCameraPreviewShape

    var body: some View {
        let size: CGSize = switch shape {
        case .circle, .roundedSquare: CGSize(width: 62, height: 62)
        case .sourceAspect: CGSize(width: 100, height: 57)
        }
        let radius: CGFloat = switch shape {
        case .circle: 31
        case .roundedSquare: 15
        case .sourceAspect: 10
        }
        let outline = RoundedRectangle(cornerRadius: radius, style: .continuous)
        outline
            .fill(LinearGradient(
                colors: [Color(red: 0.86, green: 0.78, blue: 0.70), Color(red: 0.56, green: 0.50, blue: 0.48)],
                startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .bottom) {
                Portrait()
                    .fill(LinearGradient(colors: [Color(red: 0.24, green: 0.27, blue: 0.34), Color(red: 0.14, green: 0.15, blue: 0.20)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 46, height: 46)
            }
            .clipShape(outline)
            .overlay { outline.strokeBorder(Color.white.opacity(0.9), lineWidth: 2) }
            .frame(width: size.width, height: size.height)
            .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
            .animation(RecorderMotion.morph, value: shape)
    }

    /// Head and shoulders, filled.
    private struct Portrait: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            let head = rect.width * 0.38
            path.addEllipse(in: CGRect(x: rect.midX - head / 2, y: rect.minY + rect.height * 0.14, width: head, height: head))
            path.addRoundedRect(in: CGRect(x: rect.minX + rect.width * 0.10, y: rect.minY + rect.height * 0.64,
                                           width: rect.width * 0.80, height: rect.height * 0.6),
                                cornerSize: CGSize(width: rect.width * 0.38, height: rect.width * 0.38),
                                style: .continuous)
            return path
        }
    }
}

// MARK: - Permissions

enum SettingsPermissionStatus: Equatable {
    case granted
    case askLater(String)
    case missing(String)
}

struct SettingsPermissionItem: Identifiable {
    let title: String
    let detail: String
    let icon: AppLineIcon.Kind
    let required: Bool
    let status: SettingsPermissionStatus
    let pane: String
    var id: String { pane }
}

/// Unified grouped list matching the rest of Settings: required permissions
/// first, optional permissions below, with an amber alert banner only when a
/// required permission is missing.
struct SettingsPermissionsPage: View {
    let items: [SettingsPermissionItem]
    let requiredReady: Bool
    let openSettings: (String) -> Void

    private var requiredItems: [SettingsPermissionItem] {
        items.filter(\.required)
    }

    private var optionalItems: [SettingsPermissionItem] {
        items.filter { !$0.required }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !requiredReady {
                SettingsGroup(tint: SettingsTheme.amber) {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(SettingsTheme.amber)
                            .accessibilityHidden(true)
                        Text(appLocalized("屏幕录制或辅助功能尚未就绪，录制可能缺少画面或光标。"))
                            .font(.appUI(size: 12, weight: .medium))
                            .foregroundStyle(SettingsTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, SettingsLayout.rowPaddingHorizontal)
                    .padding(.vertical, 11)
                }
                .padding(.bottom, 10)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            SettingsCaption("必需权限", isFirst: requiredReady)
            permissionGroup(requiredItems)

            SettingsCaption("可选权限")
            permissionGroup(optionalItems)
        }
        .animation(RecorderMotion.settle, value: requiredReady)
    }

    private func permissionGroup(_ groupItems: [SettingsPermissionItem]) -> some View {
        SettingsGroup {
            ForEach(Array(groupItems.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    SettingsDivider()
                }
                permissionRow(item)
            }
        }
    }

    private func permissionRow(_ item: SettingsPermissionItem) -> some View {
        let isMissing = if case .missing = item.status { true } else { false }
        let iconTint: Color = isMissing
            ? (item.required ? SettingsTheme.amber : SettingsTheme.recording)
            : SettingsTheme.textSecondary
        let iconBackground: Color = isMissing
            ? iconTint.opacity(0.14)
            : RecorderStyle.chrome.opacity(0.06)

        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(iconBackground)
                AppLineIcon(kind: item.icon, size: 17)
                    .foregroundStyle(iconTint)
            }
            .frame(width: 34, height: 34)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(appLocalized(item.title))
                    .font(.appUI(size: 13, weight: .semibold))
                    .foregroundStyle(SettingsTheme.textPrimary)
                    .lineLimit(1)

                Text(appLocalized(item.detail))
                    .font(.appUI(size: 11.5))
                    .foregroundStyle(SettingsTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            trailingControl(for: item)
        }
        .padding(.horizontal, SettingsLayout.rowPaddingHorizontal)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .animation(RecorderMotion.settle, value: item.status)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(appLocalized(item.title))
    }

    @ViewBuilder
    private func trailingControl(for item: SettingsPermissionItem) -> some View {
        switch item.status {
        case .granted:
            HStack(spacing: 4) {
                AppLineIcon(kind: .check, size: 11.5)
                Text(appLocalized("已授权"))
                    .font(.appUI(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(RecorderStyle.positiveInk)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(SettingsTheme.mint.opacity(0.12), in: Capsule(style: .continuous))
            .transition(.opacity)
        case let .askLater(label):
            Text(label)
                .font(.appUI(size: 11.5, weight: .medium))
                .foregroundStyle(SettingsTheme.textSecondary)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(RecorderStyle.chrome.opacity(0.06), in: Capsule(style: .continuous))
                .transition(.opacity)
        case .missing:
            Button {
                openSettings(item.pane)
            } label: {
                Text(appLocalized("前往授权"))
            }
            .buttonStyle(SettingsPillButtonStyle(prominent: true, compact: true))
            .accessibilityLabel(String(format: appLocalized("前往授权：%@"), appLocalized(item.title)))
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }
}
