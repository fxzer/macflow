import AppKit
import AVFoundation
import Combine
import Foundation
import OSLog
import RecorderCore
import UniformTypeIdentifiers

let preparationLogger = Logger(
    subsystem: "cn.laogou.macflow",
    category: "recording-preparation"
)

enum AppPhase: Equatable {
    case setup
    case preparing
    case recording
    case finishing
    case recordingComplete
    case editor

    /// Device preferences may create live camera/microphone sessions. Only the
    /// setup surface is allowed to restore them automatically; reconnect
    /// notifications received while editing must remain catalog-only state.
    var allowsAutomaticLiveInputRestoration: Bool {
        self == .setup
    }
}

enum AppModelPurpose {
    case recording
    case editing
}

enum RecorderTransitionStage: Equatable, Sendable {
    case idle
    case checkingPermissions
    case creatingProject
    case startingCamera
    case startingMicrophone
    case startingPrimaryCapture
    case aligningTimeline
    case finalizingTracks
    case validatingRecording
    case savingProject
    case discardingRecording
    case openingEditor

    var title: String {
        switch self {
        case .idle, .checkingPermissions, .creatingProject,
             .startingCamera, .startingMicrophone, .startingPrimaryCapture,
             .aligningTimeline, .discardingRecording:
            appLocalized("正在处理…")
        case .finalizingTracks, .validatingRecording, .savingProject:
            appLocalized("正在保存录制…")
        case .openingEditor:
            appLocalized("正在打开编辑器…")
        }
    }
}

enum CaptureDevicePreferenceKey {
    static let cameraEnabled = "capture.camera.enabled"
    static let cameraID = "capture.camera.device-id"
    static let cameraName = "capture.camera.device-name"
    static let systemAudioEnabled = "capture.system-audio.enabled"
    static let systemAudioScope = "capture.system-audio.scope"
    static let microphoneEnabled = "capture.microphone.enabled"
    static let microphoneID = "capture.microphone.device-id"
    static let microphoneName = "capture.microphone.device-name"
}

enum DeviceScreenFrameRecommendation {
    static func style(
        deviceName: String?,
        width: Int? = nil,
        height: Int? = nil
    ) -> ScreenFrameStyle {
        // The authored shell follows the actual source dimensions; separate
        // phone/tablet and orientation choices duplicate the same frame.
        .devicePhone
    }
}

/// Fast microphone-meter updates live outside AppModel.objectWillChange.
/// Otherwise every 55 ms level sample invalidates the complete setup toolbar,
/// including camera menus and device-format discovery.
@MainActor
final class LiveMicrophoneLevelState: ObservableObject {
    @Published private(set) var value: Double = 0

    func update(_ value: Double) {
        let normalized = min(max(value, 0), 1)
        guard abs(normalized - self.value) >= 0.002 || normalized == 0 else { return }
        self.value = normalized
    }
}

/// Upgrades only the untouched legacy motion preset. User-authored spring
/// values remain authoritative. The new values form separate near-critically
/// damped cursor and screen systems, so the cursor can lead while the camera
/// settles without oscillation or locking onto each input sample.
enum LegacyMotionDefaultsUpgrade {
    static func upgraded(_ motion: MotionStyle) -> MotionStyle {
        var result = motion
        let tolerance = 0.000_001
        if abs(motion.screenSpringMass - 1) < tolerance,
           abs(motion.screenSpringStiffness - 180) < tolerance,
           abs(motion.screenSpringDamping - 24) < tolerance {
            result.screenSpringMass = 2.4
            result.screenSpringStiffness = 210
            result.screenSpringDamping = 42
        }
        if abs(motion.cursorSpringMass - 1) < tolerance,
           abs(motion.cursorSpringStiffness - 260) < tolerance,
           abs(motion.cursorSpringDamping - 30) < tolerance {
            result.cursorSpringMass = 2.8
            result.cursorSpringStiffness = 450
            result.cursorSpringDamping = 66
        }
        if motion.defaultZoomEasing == .cubic,
           abs(motion.defaultZoomTransitionDuration - 0.55) < tolerance {
            result.defaultZoomEasing = .spring
            result.defaultZoomTransitionDuration = 0.7
        } else if motion.defaultZoomEasing == .spring,
                  abs(motion.defaultZoomTransitionDuration - 0.6) < tolerance {
            // Upgrade the immediately preceding untouched default without
            // changing any user-authored duration.
            result.defaultZoomTransitionDuration = 0.7
        }
        return result
    }
}

@MainActor
final class AppModel: ObservableObject {
    let purpose: AppModelPurpose
    @Published var phase: AppPhase = .setup
    @Published var recorderTransitionStage = RecorderTransitionStage.idle
    /// 结束录制后前 300ms 保持原地停顿转圈；超过 300ms 才切为 `"正在保存录制…"` 胶囊，避免短录闪现中间框。
    @Published var showsFinishingProgressCapsule = false
    @Published var pendingTransientRecorderNotice: RecorderTransientNotice?
    let workspace: ProjectWorkspace
    let captureSetup: CaptureSetupController
    var projectDocument: ProjectDocument { workspace.document }
    var project: RecorderProject {
        get { projectDocument.project }
        set { projectDocument.replace(with: newValue) }
    }
    @Published var recordingURL: URL?
    @Published var cameraRecordingURL: URL?
    @Published var microphoneRecordingURL: URL?
    @Published var pointerEvents: [PointerEventRecord] = []
    @Published var recentProjects: [URL] = []
    @Published var recentProjectSummaries: [RecentProjectSummary] = []
    @Published var latestRecentProjectSummary: RecentProjectSummary?
    @Published var recoverableProjects: [URL] = []
    @Published var availableCameras: [CaptureDeviceInfo] = []
    @Published var availableMicrophones: [CaptureDeviceInfo] = []
    @Published var availableCameraResolutions: [CameraCaptureResolution] = []
    @Published var cameraRuntimeFormat: CameraRuntimeFormat?
    @Published var lastProblem: AppProblem?
    /// Completion decisions own the current project until their persistence
    /// barrier finishes. Keep the completion card present and disable repeat
    /// actions instead of briefly opening an editor or another recording.
    @Published var isResolvingCompletedRecording = false
    /// 录制完成卡原位直出导出前的媒体准备期。与 `exporter.isExporting` 合并为
    /// `isExportingCompletedRecording`，用于锁定其他流转并允许用户取消。
    @Published var isPreparingCompletedRecordingExport = false
    @Published var completedRecordingExportError: String?
    var completedRecordingExportTask: Task<Void, Never>?
    var completedRecordingExportGeneration: UInt64 = 0
    var completedRecordingMediaPreparation: EditorMediaSession.Preparation = {
        try await TimelinePreviewCompositionLoader.prepare(request: $0)
    }
    var completedRecordingExportDirectoryProvider: () -> URL = {
        AppPreferences.exportDirectoryURL
    }

    var isExportingCompletedRecording: Bool {
        phase == .recordingComplete && (isPreparingCompletedRecordingExport || exporter.isExporting)
    }
    /// Non-fatal mid-recording interruptions (e.g. microphone unplugged).
    /// Merged into the stop-reporting message once recording finalizes.
    var recordingInterruptionWarnings: [String] = []
    /// A stream terminal error that arrived while preparation was still in
    /// flight. Checked right before `.recording` so a dead stream surfaces as
    /// a preparation rollback instead of a silent "recording" phase.
    var preparingInterruptedError: (any Error)?
    @Published var startedAt: Date?
    @Published var isRecordingPaused = false
    @Published var isPauseTransitioning = false
    @Published var recordingMarkerShortcutAvailable = false
    @Published var recordingTargetIsResolving = false
    var quickRecordingGeneration: UInt64 = 0
    /// 编辑器通过安全关闭屏障回到 `.setup` 后需要自动续接的动作（例如菜单栏跨阶段发起新录制）。
    var pendingPostCloseAction: (@MainActor () -> Void)?
    @Published var quickRecordingCountdown: Int?
    var quickRecordingTask: Task<Void, Never>?
    var quickRecordingEscapeMonitor: Any?
    var quickRecordingLocalEscapeMonitor: Any?
    let microphoneInputLevel = LiveMicrophoneLevelState()
    let configurationCameraFrameSink = ImmediateCameraPreviewFrameSink()
    @Published var recordingDestinationName = ProjectStore.savedProjectsFolder.lastPathComponent
    @Published var recordingCameraMirrored = UserDefaults.standard.object(forKey: "recording.camera-mirrored") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(recordingCameraMirrored, forKey: "recording.camera-mirrored")
            cameraPreviewController.setMirrored(recordingCameraMirrored)
        }
    }
    @Published var editorSessionID = UUID()
    @Published var editorContextRevision: UInt64 = 0
    @Published var isMediaExchangeRunning = false
    @Published var hasVerifiedScreenRecordingPermission = false
    @Published var hasAccessibilityPermission = AXIsProcessTrusted()
    @Published var isCheckingRequiredPermissions = false
    @Published var hasCompletedRequiredPermissionOnboarding = UserDefaults.standard.bool(
        forKey: "permissions.required-onboarding-completed"
    )

    /// A freshly recorded project may be discarded from its first editor
    /// session only while the user has not authored any edit. The project is
    /// already archived on disk; this flag controls close UX, not durability.
    var offersDiscardForUntouchedRecording = false

    var isCurrentProjectSaved: Bool { workspace.isSaved }
    var persistenceStatus: ProjectPersistenceStatus { workspace.status }
    var configuration: CaptureConfiguration { captureSetup.configuration }
    var availableDisplays: [CaptureDisplay] { captureSetup.availableDisplays }
    var availableWindows: [CaptureWindowInfo] { captureSetup.availableWindows }
    var availableScreenDevices: [CaptureDeviceInfo] { captureSetup.availableScreenDevices }
    var isRefreshingWindows: Bool { captureSetup.isRefreshingWindows }
    var captureReadiness: CaptureReadiness { captureSetup.readiness }

    var hasScreenRecordingPermissionForOnboarding: Bool {
        hasVerifiedScreenRecordingPermission
            || (hasCompletedRequiredPermissionOnboarding
                && captureReadiness.hasScreenRecordingPermission)
    }

    var hasRequiredRecordingPermissions: Bool {
        hasScreenRecordingPermissionForOnboarding && hasAccessibilityPermission
    }

    var showsRequiredPermissionGate: Bool {
        phase == .setup
            && (!hasRequiredRecordingPermissions
                || !hasCompletedRequiredPermissionOnboarding)
    }

    lazy var recorder = ScreenRecorder()
    let exporter = VideoExporter()
    lazy var cameraRecorder = CameraRecorder()
    lazy var deviceRecorder = CameraRecorder(role: .iosDevice)
    lazy var microphoneRecorder = MicrophoneRecorder()
    lazy var cameraPreviewController = CameraPreviewWindowController(
        session: cameraRecorder.previewSession
    )
    lazy var pointerRecorder = PointerEventRecorder()
    lazy var trackFinalizer = RecordingTrackFinalizer(operations: .live(
        screenRecorder: recorder,
        iosDeviceRecorder: deviceRecorder,
        cameraRecorder: cameraRecorder,
        microphoneRecorder: microphoneRecorder,
        pointerRecorder: pointerRecorder
    ))
    var workspaceSubscriptions = Set<AnyCancellable>()
    var projectOpenTask: Task<Void, Never>?
    var projectCatalogRefreshTask: Task<Void, Never>?
    var projectCatalogRefreshGeneration: UInt64 = 0
    var currentSession: RecordingSession? { workspace.session }
    var recoveryHeartbeatTask: Task<Void, Never>?
    let recordingRecoveryJournal = RecordingRecoveryJournal()
    var recordingPerformanceMonitor: RecordingPerformanceMonitor?
    var surfaceVisibilityTask: Task<Void, Never>?
    var captureCatalogTask: Task<Void, Never>?
    var cameraResolutionTask: Task<Void, Never>?
    var cameraResolutionDeviceID: String?
    var cameraPreviewTask: Task<Void, Never>?
    var pendingRecordingRestartTask: Task<Void, Never>?
    var pendingRecordingRestartGeneration: UInt64 = 0
    var microphoneMeterTask: Task<Void, Never>?
    var recordingRuns = RecordingRunState()
    var isApplicationTerminationPending = false
    @Published var isCancellingPreparation = false
    @Published var isWaitingForRerecordCamera = false
    var preparationTask: Task<Void, Never>?
    var finishingTask: Task<Void, Never>?
    var finishingProgressDelayTask: Task<Void, Never>?
    lazy var captureDeviceLifecycle = CaptureDeviceLifecycle { [weak self] in
        self?.refreshCaptureDevicesInBackground()
    }
    var stopRequestedDuringPauseTransition = false
    var pauseStartedAt: Date?
    var accumulatedPausedDuration: TimeInterval = 0

    func consumePendingTransientRecorderNotice() -> RecorderTransientNotice? {
        defer { pendingTransientRecorderNotice = nil }
        return pendingTransientRecorderNotice
    }

    func reportProblem(_ problem: AppProblem?) {
        guard let problem else {
            lastProblem = nil
            return
        }
        if purpose == .recording,
           problem.severity == .info,
           phase == .setup || phase == .recording {
            lastProblem = nil
            pendingTransientRecorderNotice = problem.asRecorderTransientNotice()
            return
        }
        lastProblem = problem
    }

    func clearProblem() {
        lastProblem = nil
    }

    convenience init() {
        self.init(
            workspace: ProjectWorkspace(),
            captureSetup: CaptureSetupController()
        )
        project = EditorStylePresetStore.applyingLastUsedStyle(to: project)
        if EditorStylePresetStore.defaultPresetID == nil,
           !EditorStylePresetStore.hasLastUsedStyle,
           let currentDesktop = SystemWallpaperLibrary.currentBackgroundSource() {
            project.canvas.backgroundSource = currentDesktop
        }
        applySavedSystemAudioPreference()
    }

    init(
        workspace: ProjectWorkspace,
        captureSetup: CaptureSetupController? = nil,
        purpose: AppModelPurpose = .recording
    ) {
        self.purpose = purpose
        self.workspace = workspace
        self.captureSetup = captureSetup ?? CaptureSetupController()
        workspace.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &workspaceSubscriptions)
        self.captureSetup.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &workspaceSubscriptions)
        NotificationCenter.default.publisher(for: .projectFolderDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.recordingDestinationName = ProjectStore.savedProjectsFolder.lastPathComponent
                self.refreshRecentProjects()
            }
            .store(in: &workspaceSubscriptions)
        workspace.onFailure = { [weak self] message in
            self?.reportProblem(.blocking(message))
        }
        // A saved-project editor owns persistence and file playback only. It
        // must never install a second set of live-input/device callbacks.
        guard purpose == .recording else { return }
        recorder.onUnexpectedStop = { [weak self] runID, error in
            self?.handleUnexpectedCaptureStop(runID: runID, error: error)
        }
        deviceRecorder.onUnexpectedStop = { [weak self] error in
            guard let self, let runID = self.recordingRuns.active?.id else { return }
            self.handleUnexpectedCaptureStop(runID: runID, error: error)
        }
        cameraRecorder.onUnexpectedStop = { [weak self] error in
            guard let self, let runID = self.recordingRuns.active?.id else { return }
            self.handleUnexpectedCaptureStop(runID: runID, error: error)
        }
        microphoneRecorder.onUnexpectedStop = { [weak self] error in
            // 麦克风中途断连只丢失一条音轨：提示但不终止整段录制。
            guard let self,
                  self.recordingRuns.active?.startedTracks.contains(.microphone) == true
            else { return }
            self.recordingInterruptionWarnings.append(
                String(format: appLocalized("麦克风连接已中断：%@"), appErrorDescription(error))
            )
        }
        // REC-PRE-001: present the newest capture sample immediately. The sink
        // is thread-safe and intentionally receives samples on the capture
        // queue, avoiding a per-frame MainActor task that could itself backlog.
        let cameraPreviewFrameSink = cameraPreviewController.frameSink
        let configurationFrameSink = configurationCameraFrameSink
        cameraRecorder.onPreviewSampleBuffer = { sampleBuffer in
            cameraPreviewFrameSink.enqueue(sampleBuffer)
            configurationFrameSink.enqueue(sampleBuffer)
        }
        self.captureSetup.onProblem = { [weak self] problem in self?.reportProblem(problem) }
        self.captureSetup.onStartRequested = { [weak self] in self?.startConfirmedRecordingCountdown() }
        self.captureSetup.onSelectionPresentationStarted = { source in
            WindowCoordinator.beginCaptureSourceSelection(source: source)
        }
        self.captureSetup.onSelectionPresentationEnded = {
            WindowCoordinator.endCaptureSourceSelection(restoringRecorder: false)
        }
        self.captureSetup.onFocusRestorationRequested = { [weak self] in
            guard let self, phase == .setup else { return }
            WindowCoordinator.restoreCaptureSourceSelectionFocus()
        }
        self.captureSetup.recorderDisplayID = {
            WindowCoordinator.recorderDisplayID()
        }
        captureDeviceLifecycle.start()
        refreshRecentProjects()
    }
    var selectedCaptureSource: CaptureSource? {
        captureSetup.selectedSource
    }

    var activeCaptureSelectionSource: CaptureSource? {
        captureSetup.activePresentationSource
    }

    var isQuickRecordingPending: Bool {
        quickRecordingCountdown != nil || recordingTargetIsResolving || isWaitingForRerecordCamera
    }

    /// A source button can be active while its full-screen selector is still
    /// waiting for a concrete display/window/area/device. Do not present that
    /// transient mode as a confirmed recording target.
    var confirmedCaptureSource: CaptureSource? {
        captureSetup.target?.source
    }
    var cameraReadiness: RecorderCameraReadiness {
        RecorderCameraReadiness(
            recordsCamera: configuration.recordsCamera,
            runtimeFormat: cameraRuntimeFormat
        )
    }

    var recorderStartAvailability: RecorderStartAvailability {
        RecorderStartAvailability(
            hasCaptureTarget: captureSetup.canStartRecording,
            cameraReadiness: cameraReadiness
        )
    }

    var canStartRecording: Bool { recorderStartAvailability.permitsRecording }

    func setHidesDesktopFiles(_ hidden: Bool) {
        updateSurfaceVisibility(hidesDesktopFiles: hidden)
    }

    func setHidesDock(_ hidden: Bool) {
        updateSurfaceVisibility(hidesDock: hidden)
    }
}
