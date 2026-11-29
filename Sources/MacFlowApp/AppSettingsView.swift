import AppKit
import AVFoundation
import CoreGraphics
import SwiftUI

enum AppSettingsSection: String, CaseIterable, Identifiable {
    case general
    case recording
    case editor
    case permissions
    case about

    var id: Self { self }

    var label: String {
        switch self {
        case .general: appLocalized("通用")
        case .recording: appLocalized("录制")
        case .editor: appLocalized("编辑器")
        case .permissions: appLocalized("权限")
        case .about: appLocalized("关于")
        }
    }

    var icon: AppLineIcon.Kind {
        switch self {
        case .general: .settings
        case .recording: .record
        case .editor: .sliders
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
    /// Fixed window content height resolved for the active display.
    var contentHeight: CGFloat = AppSettingsWindowController.preferredContentHeight
    @ObservedObject var navigation = AppSettingsNavigation()

    @AppStorage(AppPreferences.exportCompletionSoundEnabledKey)
    private var exportCompletionSoundEnabled = true
    @AppStorage(AppPreferences.previewResolutionModeKey)
    private var previewResolutionMode = EditorPreviewResolutionMode.defaultValue
    @AppStorage(AppPreferences.recordingCameraPreviewShapeKey)
    private var recordingCameraPreviewShape = RecordingCameraPreviewShape.circle
    @AppStorage(AppPreferences.appearancePreferenceKey)
    private var appearancePreference = AppAppearancePreference.defaultValue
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

    private var requiredPermissionsReady: Bool {
        hasScreenRecordingPermission && hasAccessibilityPermission
    }

    private var topInset: CGFloat { contentHeight < 520 ? 38 : 44 }
    private var navigationHeight: CGFloat { 42 }
    private var navigationBottomGap: CGFloat { 14 }
    /// Space occupied above the page container: top traffic-light clearance,
    /// navigation segmented bar, and gap before the first section.
    private var chromeHeight: CGFloat { topInset + navigationHeight + navigationBottomGap }

    var body: some View {
        VStack(spacing: 0) {
            navigationBar
                .padding(.top, topInset)
                .padding(.bottom, navigationBottomGap)

            SettingsPageContainer(
                pageID: navigation.selectedSection,
                viewportHeight: max(160, contentHeight - chromeHeight)
            ) {
                pageContent(for: navigation.selectedSection)
            }
            .frame(width: SettingsLayout.windowWidth)
        }
        .frame(width: SettingsLayout.windowWidth, height: contentHeight, alignment: .top)
        .background(SettingsTheme.canvasBackground)
        .ignoresSafeArea(.container, edges: .top)
        .tint(RecorderStyle.switchTint)
        .appControlFocusAppearance()
        .appMotionSafety()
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
            projectsFolder = ProjectStore.savedProjectsFolder
            do { try ProjectStore.validateSavedProjectsFolder() }
            catch { fileLocationError = error.localizedDescription }
            updateController.startIfEligible()
        }
        .onReceive(NotificationCenter.default.publisher(for: .projectFolderDidChange)) { _ in
            projectsFolder = ProjectStore.savedProjectsFolder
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

    // MARK: - Navigation bar

    /// 五个标签平分页面宽度，轻量化槽道替代厚重悬浮岛。
    private var navigationBar: some View {
        HStack(spacing: 2) {
            ForEach(AppSettingsSection.allCases) { section in
                navigationItem(section)
            }
        }
        .padding(4)
        .frame(width: SettingsLayout.pageWidth, height: navigationHeight)
        .background(SettingsTheme.navTrack, in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(SettingsTheme.navTrackBorder, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .animation(SpringMotion.hover, value: hoveredSection)
        .animation(SpringMotion.layout, value: navigation.selectedSection)
    }

    private func navigationItem(_ section: AppSettingsSection) -> some View {
        let isSelected = navigation.selectedSection == section
        return AppChoiceButton(isSelected: isSelected) {
            switchTab(to: section)
        } label: {
            HStack(spacing: 6) {
                AppLineIcon(kind: section.icon, size: 15)
                    .modifier(AppChoiceIconFeedback())
                    .overlay(alignment: .topTrailing) {
                        if section == .permissions && !requiredPermissionsReady {
                            Circle()
                                .fill(RecorderStyle.recording)
                                .frame(width: 6, height: 6)
                                .overlay { Circle().strokeBorder(SettingsTheme.cardBackground, lineWidth: 1.5).padding(-1.5) }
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
            .foregroundStyle(isSelected || hoveredSection == section ? SettingsTheme.textPrimary : SettingsTheme.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if isSelected {
                    Capsule(style: .continuous)
                        .fill(SettingsTheme.thumb)
                        .shadow(color: SettingsTheme.thumbShadow, radius: 2.5, y: 1)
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
        navigation.selectedSection = section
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
                separateOverlappingFolders: separateOverlappingFolders,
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
                withAnimation(SpringMotion.layout) { didResetWindowState = true }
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
            SettingsPermissionItem(
                title: "屏幕录制",
                detail: "捕获显示器、窗口或指定区域画面",
                icon: .display,
                required: true,
                status: hasScreenRecordingPermission ? .granted : .missing(appLocalized("未授权")),
                pane: "Privacy_ScreenCapture"
            ),
            SettingsPermissionItem(
                title: "辅助功能",
                detail: "追踪光标轨迹与点击，用于自动缩放",
                icon: .cursor,
                required: true,
                status: hasAccessibilityPermission ? .granted : .missing(appLocalized("未授权")),
                pane: "Privacy_Accessibility"
            ),
            SettingsPermissionItem(
                title: "摄像头",
                detail: "在录制画面中叠加人像画中画",
                icon: .camera,
                required: false,
                status: status(for: cameraPermission),
                pane: "Privacy_Camera"
            ),
            SettingsPermissionItem(
                title: "麦克风",
                detail: "录制人声旁白与解说",
                icon: .microphone,
                required: false,
                status: status(for: microphonePermission),
                pane: "Privacy_Microphone"
            ),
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
        withAnimation(SpringMotion.quick) { isPlayingSoundPreview = true }
        NSSound(named: NSSound.Name("Glass"))?.play()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            withAnimation(SpringMotion.quick) { isPlayingSoundPreview = false }
        }
    }

    private func openPrivacySettings(_ section: String) {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?\(section)"
        ) else { return }
        NSWorkspace.shared.open(url)
    }

    private func refreshPermissionStates() {
        withAnimation(SpringMotion.layout) {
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
        do {
            if try ProjectFolderSelection.choose() {
                projectsFolder = ProjectStore.savedProjectsFolder
                fileLocationError = nil
            }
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

    private func separateOverlappingFolders() {
        ProjectStore.resetSavedProjectsFolder()
        AppPreferences.resetExportDirectory()
        projectsFolder = ProjectStore.savedProjectsFolder
        exportFolder = AppPreferences.exportDirectoryURL
        fileLocationError = nil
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
