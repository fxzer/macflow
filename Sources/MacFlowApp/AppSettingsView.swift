import AppKit
import AVFoundation
import CoreGraphics
import SwiftUI

enum AppSettingsSection: String, CaseIterable, Identifiable {
    case general
    case editor
    case recording
    case permissions
    case about

    var id: Self { self }

    var label: String {
        switch self {
        case .general: appLocalized("通用")
        case .editor: appLocalized("编辑器")
        case .recording: appLocalized("录制")
        case .permissions: appLocalized("权限")
        case .about: appLocalized("关于")
        }
    }

    var icon: AppLineIcon.Kind {
        switch self {
        case .general: .settings
        case .editor: .sliders
        case .recording: .record
        case .permissions: .shield
        case .about: .info
        }
    }
}

@MainActor
final class AppSettingsNavigation: ObservableObject {
    @Published var selectedSection = AppSettingsSection.general
}

/// 设置导航与下方页面等宽，切换页面时保持五个标签的位置稳定。
struct AppSettingsView: View {
    @ObservedObject private var languageSettings = AppLanguageSettings.shared
    @ObservedObject private var updateController = AppUpdateController.shared
    @ObservedObject private var guideAccess = FirstLaunchGuideAccess.shared
    /// The tallest the window may become on this screen.
    var contentHeight: CGFloat = 640
    @ObservedObject var navigation = AppSettingsNavigation()
    /// The window follows the island; it reports the content height it needs.
    var onPreferredHeightChange: (CGFloat) -> Void = { _ in }

    @AppStorage(AppPreferences.exportCompletionSoundEnabledKey)
    private var exportCompletionSoundEnabled = true
    @AppStorage(AppPreferences.previewResolutionModeKey)
    private var previewResolutionMode = EditorPreviewResolutionMode.defaultValue
    @AppStorage(AppPreferences.recordingCameraPreviewShapeKey)
    private var recordingCameraPreviewShape = RecordingCameraPreviewShape.circle
    @AppStorage(AppPreferences.appearancePreferenceKey)
    private var appearancePreference = AppAppearancePreference.dark
    @AppStorage(CaptureDevicePreferenceKey.systemAudioEnabled)
    private var recordsSystemAudioByDefault = true
    @AppStorage(CaptureDevicePreferenceKey.microphoneEnabled)
    private var recordsMicrophoneByDefault = false
    @AppStorage(CaptureDevicePreferenceKey.microphoneName)
    private var preferredMicrophoneName = ""

    @Namespace private var tabHighlight
    @State private var hoveredSection: AppSettingsSection?
    @State private var didResetWindowState = false
    @State private var isPlayingSoundPreview = false
    @State private var recordingHotKeyShortcut = AppPreferences.recordingHotKeyShortcut
    @State private var recordingHotKeyError: String?
    @ObservedObject private var recordingHotKeyStatus = RecordingHotKeyStatus.shared
    @State private var projectsFolder = ProjectStore.savedProjectsFolder
    @State private var exportFolder = AppPreferences.exportDirectoryURL
    @State private var fileLocationError: String?

    @State private var hasScreenRecordingPermission = CGPreflightScreenCaptureAccess()
    @State private var hasAccessibilityPermission = AXIsProcessTrusted()
    @State private var cameraPermission = CapturePermissionState(
        authorizationStatus: AVCaptureDevice.authorizationStatus(for: .video)
    )
    @State private var microphonePermission = CapturePermissionState(
        authorizationStatus: AVCaptureDevice.authorizationStatus(for: .audio)
    )

    private static let pageWidth: CGFloat = 496

    private var requiredPermissionsReady: Bool {
        hasScreenRecordingPermission && hasAccessibilityPermission
    }

    private var topInset: CGFloat { contentHeight < 520 ? 34 : 44 }
    /// Everything around the page island: top inset, navigation, the gap
    /// beneath it and room for the island's shadow at the bottom.
    private var chromeHeight: CGFloat { topInset + 56 + 18 + 30 }

    var body: some View {
        VStack(spacing: 0) {
            navigationIsland
                .padding(.top, topInset)
                .padding(.bottom, 18)

            SettingsIsland(
                pageID: navigation.selectedSection,
                maxHeight: max(160, contentHeight - chromeHeight),
                onHeightChange: { onPreferredHeightChange($0 + chromeHeight) }
            ) {
                pageContent(for: navigation.selectedSection)
            }
            .frame(width: Self.pageWidth)

            Spacer(minLength: 0)
        }
        .frame(width: 560)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(SettingsTheme.canvasBackground)
        .ignoresSafeArea(.container, edges: .top)
        .tint(RecorderStyle.switchTint)
        .appControlFocusAppearance()
        .onChange(of: appearancePreference) { _, _ in
            AppPreferences.applyAppearancePreferenceToOpenWindows()
        }
        .onChange(of: recordingCameraPreviewShape) { _, _ in
            NotificationCenter.default.post(
                name: .recordingCameraPreviewShapeDidChange,
                object: nil
            )
        }
        .onChange(of: recordsSystemAudioByDefault) { _, enabled in
            WindowCoordinator.setDefaultSystemAudioRecordingEnabled(enabled)
        }
        .onChange(of: recordsMicrophoneByDefault) { _, enabled in
            WindowCoordinator.setDefaultMicrophoneRecordingEnabled(enabled)
        }
        .onAppear {
            languageSettings.refreshFromPreferences()
            refreshPermissionStates()
            updateController.startIfEligible()
        }
        .onChange(of: navigation.selectedSection) { _, section in
            if section == .permissions { refreshPermissionStates() }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            languageSettings.refreshFromPreferences()
            refreshPermissionStates()
        }
    }

    // MARK: - Navigation island

    /// 五个标签平分页面宽度，图标和文字始终可见。
    private var navigationIsland: some View {
        HStack(spacing: 2) {
            ForEach(AppSettingsSection.allCases) { section in
                navigationItem(section)
            }
        }
        .padding(6)
        .frame(width: Self.pageWidth, height: 56)
        .recorderSurface(radius: 28, castsShadow: true)
        .animation(RecorderMotion.fade, value: hoveredSection)
    }

    private func navigationItem(_ section: AppSettingsSection) -> some View {
        let isSelected = navigation.selectedSection == section
        return AppChoiceButton(isSelected: isSelected) {
            switchTab(to: section)
        } label: {
            HStack(spacing: 7) {
                AppLineIcon(kind: section.icon, size: 17)
                    .modifier(AppChoiceIconFeedback())
                    .overlay(alignment: .topTrailing) {
                        if section == .permissions && !requiredPermissionsReady {
                            Circle()
                                .fill(RecorderStyle.recording)
                                .frame(width: 6, height: 6)
                                .overlay { Circle().strokeBorder(RecorderStyle.base, lineWidth: 1.5).padding(-1.5) }
                                .offset(x: 3, y: -2)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }

                Text(section.label)
                    .font(.appUI(size: 12, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .modifier(AppChoiceContentFeedback())
            .foregroundStyle(isSelected || hoveredSection == section ? RecorderStyle.ink : SettingsTheme.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                if isSelected {
                    Capsule(style: .continuous)
                        .fill(RecorderStyle.selection)
                        .matchedGeometryEffect(id: "nav.tab.thumb", in: tabHighlight)
                } else if hoveredSection == section {
                    Capsule(style: .continuous).fill(SettingsTheme.hover)
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .onHover { inside in
            if inside { hoveredSection = section }
            else if hoveredSection == section { hoveredSection = nil }
        }
        .help(section.label)
        .accessibilityLabel(section.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("settings.section.\(section.rawValue)")
    }

    private func switchTab(to section: AppSettingsSection) {
        guard navigation.selectedSection != section else { return }
        withAnimation(RecorderMotion.settle) {
            navigation.selectedSection = section
        }
    }

    // MARK: - Pages

    @ViewBuilder
    private func pageContent(for section: AppSettingsSection) -> some View {
        switch section {
        case .general:
            SettingsGeneralPage(
                appearance: $appearancePreference,
                projectsFolder: projectsFolder,
                exportFolder: exportFolder,
                fileLocationError: fileLocationError,
                chooseProjectsFolder: chooseProjectsFolder,
                chooseExportFolder: chooseExportFolder,
                soundEnabled: $exportCompletionSoundEnabled,
                isPlayingSound: isPlayingSoundPreview,
                playSound: playSampleSound
            )
        case .editor:
            SettingsEditorPage(
                previewMode: $previewResolutionMode,
                didResetWindowState: didResetWindowState
            ) {
                AppPreferences.resetRememberedEditorWindowState()
                withAnimation(SettingsMotion.springMorph) { didResetWindowState = true }
            }
        case .recording:
            SettingsRecordingPage(
                recordsSystemAudio: $recordsSystemAudioByDefault,
                recordsMicrophone: $recordsMicrophoneByDefault,
                microphoneName: preferredMicrophoneName,
                cameraShape: $recordingCameraPreviewShape,
                recordingShortcut: $recordingHotKeyShortcut,
                recordingShortcutAvailable: recordingHotKeyStatus.isRegistered,
                recordingShortcutFailure: recordingHotKeyError ?? recordingHotKeyStatus.failureMessage,
                setRecordingShortcut: { shortcut in
                    guard recordingHotKeyStatus.requestShortcut(shortcut) else {
                        recordingHotKeyError = recordingHotKeyStatus.failureMessage
                        return false
                    }
                    recordingHotKeyShortcut = shortcut
                    recordingHotKeyError = nil
                    return true
                }
            )
        case .permissions:
            SettingsPermissionsPage(
                items: permissionItems,
                requiredReady: requiredPermissionsReady,
                openSettings: openPrivacySettings
            )
        case .about:
            AppAboutSettingsView()
        }
    }

    private var permissionItems: [SettingsPermissionItem] {
        [
            SettingsPermissionItem(title: "屏幕录制", icon: .display, required: true,
                                   status: hasScreenRecordingPermission ? .granted : .missing(appLocalized("未授权")),
                                   pane: "Privacy_ScreenCapture"),
            SettingsPermissionItem(title: "辅助功能", icon: .cursor, required: true,
                                   status: hasAccessibilityPermission ? .granted : .missing(appLocalized("未授权")),
                                   pane: "Privacy_Accessibility"),
            SettingsPermissionItem(title: "摄像头", icon: .camera, required: false,
                                   status: status(for: cameraPermission), pane: "Privacy_Camera"),
            SettingsPermissionItem(title: "麦克风", icon: .microphone, required: false,
                                   status: status(for: microphonePermission), pane: "Privacy_Microphone"),
        ]
    }

    private func status(for state: CapturePermissionState) -> SettingsPermissionStatus {
        switch state {
        case .authorized: .granted
        case .notDetermined: .askLater(state.label)
        case .denied, .restricted: .missing(state.label)
        }
    }

    // MARK: - 操作方法

    private func playSampleSound() {
        withAnimation(SettingsMotion.springSnappy) { isPlayingSoundPreview = true }
        NSSound(named: NSSound.Name("Glass"))?.play()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            withAnimation(SettingsMotion.springSnappy) { isPlayingSoundPreview = false }
        }
    }

    private func openPrivacySettings(_ section: String) {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?\(section)"
        ) else { return }
        NSWorkspace.shared.open(url)
    }

    private func refreshPermissionStates() {
        withAnimation(RecorderMotion.settle) {
            hasScreenRecordingPermission = CGPreflightScreenCaptureAccess()
            hasAccessibilityPermission = AXIsProcessTrusted()
            cameraPermission = CapturePermissionState(
                authorizationStatus: AVCaptureDevice.authorizationStatus(for: .video)
            )
            microphonePermission = CapturePermissionState(
                authorizationStatus: AVCaptureDevice.authorizationStatus(for: .audio)
            )
        }
    }

    private func chooseProjectsFolder() {
        guard let url = chooseDirectory(
            title: "选择项目自动保存位置",
            initialURL: projectsFolder
        ) else { return }
        do {
            try ProjectStore.setSavedProjectsFolder(url)
            projectsFolder = ProjectStore.savedProjectsFolder
            fileLocationError = nil
        } catch {
            fileLocationError = String(format: appLocalized("无法设置项目位置：%@"), error.localizedDescription)
        }
    }

    private func chooseExportFolder() {
        guard let url = chooseDirectory(
            title: "选择成片导出位置",
            initialURL: exportFolder
        ) else { return }
        do {
            try AppPreferences.setExportDirectory(url)
            exportFolder = AppPreferences.exportDirectoryURL
            fileLocationError = nil
        } catch {
            fileLocationError = String(format: appLocalized("无法设置导出位置：%@"), error.localizedDescription)
        }
    }

    private func chooseDirectory(title: String, initialURL: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.title = appLocalized(title)
        panel.prompt = appLocalized("选择")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = initialURL
        return panel.runModal() == .OK ? panel.url : nil
    }
}
