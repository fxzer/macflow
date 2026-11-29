import Foundation

enum AppProblemSeverity: Equatable, Sendable {
    /// Non-blocking notice: transient recorder pill in setup/recording, or transient banner in editor.
    case info
    /// Recoverable blocking failure (missing folder, device permission, busy barrier, save/open failure).
    case blocking
    /// Fatal / unexpected capture stop or unplayable recording finalization failure.
    case fatal
}

enum AppProblemRecovery: Equatable, Sendable {
    case projectFolder
    case camera
    case microphone
    case screenRecording
    case none

    var isPermissionRelated: Bool {
        switch self {
        case .camera, .microphone, .screenRecording: true
        case .projectFolder, .none: false
        }
    }
}

enum AppProblemKind: Equatable, Sendable {
    case projectFolderUnavailable
    case cameraPermissionDenied
    case iosDevicePermissionDenied
    case microphonePermissionDenied
    case screenRecordingPermissionDenied
    case editorPasteOccupiedLane
    case editorPasteInsufficientSpace
    case projectOpenedWithWarnings
    case recordingNotice
    case surfaceVisibilityUpdateFailed
    case unexpectedStop
    case recordingFinalizationWarning
    case operationFailed

    var isPermissionRelated: Bool {
        switch self {
        case .cameraPermissionDenied,
             .iosDevicePermissionDenied,
             .microphonePermissionDenied,
             .screenRecordingPermissionDenied:
            true
        default:
            false
        }
    }
}

/// Structured application error/notice replacing prefix/substring matching
/// across recorder dialogs, transient pills, and editor notices.
struct AppProblem: Equatable, Sendable {
    let kind: AppProblemKind
    let severity: AppProblemSeverity
    let recovery: AppProblemRecovery
    let title: String?
    let message: String

    init(
        kind: AppProblemKind = .operationFailed,
        severity: AppProblemSeverity = .blocking,
        recovery: AppProblemRecovery = .none,
        title: String? = nil,
        message: String
    ) {
        self.kind = kind
        self.severity = severity
        self.recovery = recovery
        self.title = title
        self.message = message
    }

    var isPermissionRelated: Bool {
        kind.isPermissionRelated || recovery.isPermissionRelated
    }

    static func info(
        _ message: String,
        kind: AppProblemKind = .recordingNotice,
        title: String? = nil
    ) -> Self {
        Self(kind: kind, severity: .info, recovery: .none, title: title, message: message)
    }

    static func blocking(
        _ message: String,
        kind: AppProblemKind = .operationFailed,
        recovery: AppProblemRecovery = .none,
        title: String? = nil
    ) -> Self {
        Self(kind: kind, severity: .blocking, recovery: recovery, title: title, message: message)
    }

    static func fatal(
        _ message: String,
        kind: AppProblemKind = .unexpectedStop,
        recovery: AppProblemRecovery = .none,
        title: String? = nil
    ) -> Self {
        Self(kind: kind, severity: .fatal, recovery: recovery, title: title, message: message)
    }

    static func projectOpenedWithWarnings(_ warnings: [String]) -> Self {
        Self(
            kind: .projectOpenedWithWarnings,
            severity: .info,
            recovery: .none,
            title: appLocalized("项目已打开，需要留意"),
            message: appLocalized(warnings.joined(separator: " "))
        )
    }

    static func from(
        _ error: any Error,
        prefixFormat: String? = nil,
        defaultSeverity: AppProblemSeverity = .blocking
    ) -> Self {
        if let pasteError = error as? EditorClipPasteError {
            switch pasteError {
            case .occupiedLane:
                return Self(
                    kind: .editorPasteOccupiedLane,
                    severity: .info,
                    recovery: .none,
                    title: appLocalized("这里已有片段"),
                    message: appLocalized("移到空白处，或贴近边缘再粘贴")
                )
            case .insufficientSpace:
                return Self(
                    kind: .editorPasteInsufficientSpace,
                    severity: .info,
                    recovery: .none,
                    title: appLocalized("剩余空间不够"),
                    message: appLocalized("移到更靠前的位置，保留完整片段")
                )
            case .unavailableImage, .unavailableCamera, .changedDuringImport:
                return Self(
                    kind: .operationFailed,
                    severity: .info,
                    recovery: .none,
                    message: appErrorDescription(pasteError)
                )
            }
        }

        let description = appErrorDescription(error)
        let message = prefixFormat.map { String(format: appLocalized($0), description) } ?? description

        if error is ProjectFolderError {
            return Self(
                kind: .projectFolderUnavailable,
                severity: .blocking,
                recovery: .projectFolder,
                message: message
            )
        }
        if let cameraError = error as? CameraRecorderError,
           case let .permissionDenied(targetName) = cameraError {
            let isCamera = targetName == "摄像头" || targetName == appLocalized("摄像头")
            return Self(
                kind: isCamera ? .cameraPermissionDenied : .iosDevicePermissionDenied,
                severity: .blocking,
                recovery: isCamera ? .camera : .none,
                message: message
            )
        }
        if let micError = error as? MicrophoneRecorderError,
           case .permissionDenied = micError {
            return Self(
                kind: .microphonePermissionDenied,
                severity: .blocking,
                recovery: .microphone,
                message: message
            )
        }
        if let screenError = error as? ScreenRecorderError,
           case .permissionDenied = screenError {
            return Self(
                kind: .screenRecordingPermissionDenied,
                severity: .blocking,
                recovery: .screenRecording,
                message: message
            )
        }

        return Self(
            kind: .operationFailed,
            severity: defaultSeverity,
            recovery: .none,
            message: message
        )
    }

    func asRecorderTransientNotice() -> RecorderTransientNotice {
        RecorderTransientNotice(
            symbol: severity == .info ? "info.circle.fill" : "exclamationmark.circle.fill",
            title: message,
            allowsRecordingPhase: true
        )
    }
}
