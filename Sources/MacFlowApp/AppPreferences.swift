import AppKit
import Carbon
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

enum AppPreferences {
    static let lastExportOutputKindKey = "editor.lastExportOutputKind"

    static var lastExportOutputKind: ExportOutputKind {
        get { ExportOutputKind(rawValue: UserDefaults.standard.string(forKey: lastExportOutputKindKey) ?? "") ?? .video }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: lastExportOutputKindKey) }
    }

    private static let applicationLanguagesKey = "AppleLanguages"
    static let appearancePreferenceKey = "app.appearance"
    static let exportCompletionSoundEnabledKey =
        "cn.laogou.macflow.export-completion-sound-enabled"
    static let previewResolutionModeKey = "editor.previewResolutionMode"
    static let editorTimelineHoverPreviewEnabledKey =
        "editor.timeline.hover-preview-enabled"
    private static let editorTimelineTrackVisibilityPrefix =
        "editor.timeline.visible-tracks"
    private static let editorTimelineTrackVisibilityStablePrefix =
        "editor.timeline.visible-tracks.v2"
    private static let editorTimelineZoomPrefix =
        "editor.timeline.zoom.v1"
    static let editorInspectorVisibleKey = "editor.inspector.visible"
    static let editorInspectorWidthKey = "editor.inspector.content-width"
    static let recordingCameraPreviewShapeKey =
        "recording.cameraPreviewShape"
    static let editorWindowFrameAutosaveName =
        "cn.laogou.macflow.editor-window-frame"
    static let editorWindowFullScreenKey =
        "cn.laogou.macflow.editor-window-full-screen"
    static let exportDirectoryKey =
        "cn.laogou.macflow.export-directory"
    private static let stickerCreationDefaultsKey =
        "editor.sticker.last-used-creation-defaults.v1"
    private static let zoomCreationScaleKey =
        "editor.zoom.last-used-creation-scale.v1"
    private static let recordingHotKeyShortcutKey =
        "recording.quick-hotkey.v1"
    private static let recordingCodecKey = "recording.defaults.codec"
    private static let recordingResolutionLimitKey = "recording.defaults.resolution-limit"
    private static let recordingHidesDesktopFilesKey = "recording.defaults.hides-desktop-files"
    private static let recordingHidesDockKey = "recording.defaults.hides-dock"
    static let recordingNamingTemplateKey = "recording.naming.template.v1"
    static let recordingNamingCustomPrefixKey = "recording.naming.custom-prefix.v1"

    static func recordingNamingTemplate(defaults: UserDefaults = .standard) -> RecordingNamingTemplate {
        guard let raw = defaults.string(forKey: recordingNamingTemplateKey),
              let template = RecordingNamingTemplate(rawValue: raw) else {
            return .sourceAndTime
        }
        return template
    }

    static func recordingNamingCustomPrefix(defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: recordingNamingCustomPrefixKey) ?? ""
    }

    static var applicationLanguageOverride: [String]? {
        guard let identifier = Bundle.main.bundleIdentifier else { return nil }
        // Reading only this domain distinguishes Follow System from the
        // global preferred-language list inherited by UserDefaults.standard.
        return UserDefaults.standard.persistentDomain(forName: identifier)?[
            applicationLanguagesKey
        ] as? [String]
    }

    static func setLanguagePreference(_ preference: AppLanguagePreference) {
        if let languages = preference.preferredLanguages {
            UserDefaults.standard.set(languages, forKey: applicationLanguagesKey)
        } else {
            UserDefaults.standard.removeObject(forKey: applicationLanguagesKey)
        }
    }

    static var appearancePreference: AppAppearancePreference {
        AppAppearancePreference(
            rawValue: UserDefaults.standard.string(forKey: appearancePreferenceKey) ?? ""
        ) ?? AppAppearancePreference.defaultValue
    }

    @MainActor
    static func applyAppearancePreferenceToOpenWindows() {
        let appearance = appearancePreference.appKitAppearance
        // A single preference governs existing and future windows. Inherit
        // NSApp for System so macOS changes continue to propagate naturally.
        WindowAppearanceTransition.applyAppAppearance(
            appearance,
            to: NSApplication.shared.windows
        )
    }

    static var isExportCompletionSoundEnabled: Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: exportCompletionSoundEnabledKey) != nil else {
            return true
        }
        return defaults.bool(forKey: exportCompletionSoundEnabledKey)
    }

    static var isTimelineHoverPreviewEnabled: Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: editorTimelineHoverPreviewEnabledKey) != nil else {
            return true
        }
        return defaults.bool(forKey: editorTimelineHoverPreviewEnabledKey)
    }

    static func timelineTrackVisibility(
        for project: RecorderProject
    ) -> EditorTimelineTrackVisibility {
        let defaults = UserDefaults.standard
        let stableKey = timelineTrackVisibilityKey(for: project)
        if defaults.object(forKey: stableKey) != nil {
            return EditorTimelineTrackVisibility(
                rawValue: defaults.integer(forKey: stableKey)
            )
        }

        // The original key used in-memory millisecond precision, but
        // JSONEncoder's ISO-8601 project date is restored at whole-second
        // precision. A project therefore received one key while recording and
        // a different key after reopening. Migrate any matching legacy value
        // once, then keep using the serialized-stable identity below.
        if let legacyKey = legacyTimelineTrackVisibilityKey(for: project) {
            let visibility = EditorTimelineTrackVisibility(
                rawValue: defaults.integer(forKey: legacyKey)
            )
            defaults.set(visibility.rawValue, forKey: stableKey)
            return visibility
        }
        return .initial(for: project)
    }

    static func rememberTimelineTrackVisibility(
        _ visibility: EditorTimelineTrackVisibility,
        for project: RecorderProject
    ) {
        UserDefaults.standard.set(
            visibility.rawValue,
            forKey: timelineTrackVisibilityKey(for: project)
        )
    }

    static func timelineZoom(for project: RecorderProject) -> Double {
        let defaults = UserDefaults.standard
        let key = "\(editorTimelineZoomPrefix).\(projectPresentationIdentity(for: project))"
        guard defaults.object(forKey: key) != nil else { return 1 }
        let value = defaults.double(forKey: key)
        return EditorTimelineZoomPolicy.clamped(value)
    }

    static func rememberTimelineZoom(_ zoom: Double, for project: RecorderProject) {
        let value = EditorTimelineZoomPolicy.clamped(zoom)
        UserDefaults.standard.set(
            value,
            forKey: "\(editorTimelineZoomPrefix).\(projectPresentationIdentity(for: project))"
        )
    }

    /// Newly drawn zoom clips inherit the last scale the user deliberately
    /// committed on an existing clip. Timing and focus remain unique to the
    /// new range, so reusing a scale never moves an older composition choice
    /// into an unrelated part of the recording.
    static var rememberedZoomCreationScale: Double {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: zoomCreationScaleKey) != nil else {
            return 1.6
        }
        let stored = defaults.double(forKey: zoomCreationScaleKey)
        guard stored.isFinite else { return 1.6 }
        return min(max(stored, 1), 6)
    }

    static var rememberedScreenMotionCreationStyle: ScreenMotionCreationStyle? {
        guard let data = UserDefaults.standard.data(forKey: "editor.screenMotionCreationStyle"),
              let style = try? JSONDecoder().decode(ScreenMotionCreationStyle.self, from: data),
              style.isValid else { return nil }
        return style
    }

    static func rememberScreenMotionCreationStyle(_ style: ScreenMotionCreationStyle) {
        guard style.isValid, let data = try? JSONEncoder().encode(style) else { return }
        UserDefaults.standard.set(data, forKey: "editor.screenMotionCreationStyle")
    }

    static func rememberZoomCreationScale(_ scale: Double) {
        guard scale.isFinite else { return }
        UserDefaults.standard.set(
            min(max(scale, 1), 6),
            forKey: zoomCreationScaleKey
        )
    }

    /// `createdAt` survives package renames and keeps editor chrome outside
    /// project.json. Use the precision that actually survives the project's
    /// ISO-8601 round trip; in-memory sub-second precision is not a stable ID.
    static func projectPresentationIdentity(for project: RecorderProject) -> String {
        String(Int64(floor(project.createdAt.timeIntervalSinceReferenceDate)))
    }

    private static func timelineTrackVisibilityKey(for project: RecorderProject) -> String {
        "\(editorTimelineTrackVisibilityStablePrefix).\(projectPresentationIdentity(for: project))"
    }

    private static func legacyTimelineTrackVisibilityKey(
        for project: RecorderProject
    ) -> String? {
        let defaults = UserDefaults.standard
        let createdSecond = Int64(floor(project.createdAt.timeIntervalSinceReferenceDate))
        let candidates = defaults.dictionaryRepresentation().keys.compactMap { key -> (String, Int64)? in
            let prefix = editorTimelineTrackVisibilityPrefix + "."
            guard key.hasPrefix(prefix),
                  let milliseconds = Int64(key.dropFirst(prefix.count)),
                  milliseconds / 1_000 == createdSecond else { return nil }
            return (key, milliseconds)
        }
        return candidates.max { lhs, rhs in lhs.1 < rhs.1 }?.0
    }

    /// 固定应用图标：直接从 Bundle 加载 AppIcon.icns。
    /// 图标为单一品牌资产，不再支持运行时更换或自定义导入。
    static var bundledAppIcon: NSImage? {
        guard let url = Bundle.main.url(
            forResource: "AppIcon",
            withExtension: "icns"
        ) else { return nil }
        return NSImage(contentsOf: url)
    }

    static var recordingCameraPreviewShape: RecordingCameraPreviewShape {
        let rawValue = UserDefaults.standard.string(
            forKey: recordingCameraPreviewShapeKey
        )
        return rawValue.flatMap(RecordingCameraPreviewShape.init(rawValue:))
            ?? .circle
    }

    static var isDefaultSystemAudioRecordingEnabled: Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(
            forKey: CaptureDevicePreferenceKey.systemAudioEnabled
        ) != nil else { return true }
        return defaults.bool(forKey: CaptureDevicePreferenceKey.systemAudioEnabled)
    }

    static var defaultSystemAudioScope: SystemAudioScope {
        guard let value = UserDefaults.standard.string(
            forKey: CaptureDevicePreferenceKey.systemAudioScope
        ) else { return .all }
        if value == "all" || value == SystemAudioScope.all.rawValue
            || value == "All System Audio" {
            return .all
        }
        if value == "selectedApplication"
            || value == SystemAudioScope.selectedApplication.rawValue
            || value == "Selected Window App" {
            return .selectedApplication
        }
        return .all
    }

    static func rememberDefaultSystemAudioScope(_ scope: SystemAudioScope) {
        let stableValue = scope == .all ? "all" : "selectedApplication"
        UserDefaults.standard.set(
            stableValue,
            forKey: CaptureDevicePreferenceKey.systemAudioScope
        )
    }

    static var recordingHotKeyShortcut: RecordingHotKeyShortcut {
        guard let data = UserDefaults.standard.data(forKey: recordingHotKeyShortcutKey),
              let shortcut = try? JSONDecoder().decode(RecordingHotKeyShortcut.self, from: data),
              shortcut.keyCode != UInt32(kVK_Escape), shortcut.modifiers != 0 else {
            return .standard
        }
        return shortcut
    }

    static func setRecordingHotKeyShortcut(_ shortcut: RecordingHotKeyShortcut) {
        if shortcut == .standard {
            UserDefaults.standard.removeObject(forKey: recordingHotKeyShortcutKey)
            return
        }
        guard let data = try? JSONEncoder().encode(shortcut) else { return }
        UserDefaults.standard.set(data, forKey: recordingHotKeyShortcutKey)
    }

    static func applyingRecordingDefaults(to configuration: CaptureConfiguration) -> CaptureConfiguration {
        var result = configuration
        let defaults = UserDefaults.standard
        if let rawValue = defaults.string(forKey: recordingCodecKey),
           let codec = CaptureCodec(rawValue: rawValue) {
            result.captureCodec = codec
        }
        if let rawValue = defaults.string(forKey: recordingResolutionLimitKey),
           let limit = CaptureResolutionLimit(rawValue: rawValue) {
            result.captureResolutionLimit = limit
        }
        if defaults.object(forKey: recordingHidesDesktopFilesKey) != nil {
            result.hidesDesktopFiles = defaults.bool(forKey: recordingHidesDesktopFilesKey)
        }
        if defaults.object(forKey: recordingHidesDockKey) != nil {
            result.hidesDock = defaults.bool(forKey: recordingHidesDockKey)
        }
        return result
    }

    static func rememberRecordingDefaults(from configuration: CaptureConfiguration) {
        let defaults = UserDefaults.standard
        defaults.set(configuration.captureCodec.rawValue, forKey: recordingCodecKey)
        defaults.set(
            configuration.captureResolutionLimit.rawValue,
            forKey: recordingResolutionLimitKey
        )
        defaults.set(configuration.hidesDesktopFiles, forKey: recordingHidesDesktopFilesKey)
        defaults.set(configuration.hidesDock, forKey: recordingHidesDockKey)
    }

    static var isDefaultMicrophoneRecordingEnabled: Bool {
        UserDefaults.standard.bool(
            forKey: CaptureDevicePreferenceKey.microphoneEnabled
        )
    }

    static var exportDirectoryURL: URL {
        if let path = UserDefaults.standard.string(forKey: exportDirectoryKey),
           !path.isEmpty,
           FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let movies = FileManager.default.urls(
            for: .moviesDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return movies
            .appendingPathComponent("MacFlow", isDirectory: true)
            .appendingPathComponent("导出", isDirectory: true)
    }

    static func rememberExportDirectory(_ url: URL) {
        UserDefaults.standard.set(
            url.standardizedFileURL.path,
            forKey: exportDirectoryKey
        )
    }

    static func applyRememberedStickerCreationDefaults(to sticker: inout StickerClip) {
        var defaults = rememberedStickerCreationDefaults
        defaults.normalize()
        defaults.apply(to: &sticker)
    }

    /// Save only after an existing sticker's inheritable fields actually
    /// changed. Merely selecting, moving, resizing or rotating an old sticker
    /// must never replace the user's next-sticker creation preference.
    static func rememberStickerCreationDefaultsIfChanged(
        before: StickerClip,
        after: StickerClip
    ) {
        let previous = RememberedStickerCreationDefaults(sticker: before)
        let updated = RememberedStickerCreationDefaults(sticker: after)
        guard previous != updated,
              let data = try? JSONEncoder().encode(updated) else { return }
        UserDefaults.standard.set(data, forKey: stickerCreationDefaultsKey)
    }

    private static var rememberedStickerCreationDefaults: RememberedStickerCreationDefaults {
        guard let data = UserDefaults.standard.data(forKey: stickerCreationDefaultsKey),
              var decoded = try? JSONDecoder().decode(
                  RememberedStickerCreationDefaults.self,
                  from: data
              ),
              decoded.version == 1 else {
            return .standard
        }
        decoded.normalize()
        return decoded
    }

    enum ExportDirectoryError: LocalizedError {
        case overlapsProjectDirectory(URL)

        var errorDescription: String? {
            switch self {
            case let .overlapsProjectDirectory(projectFolder):
                return String(
                    format: appLocalized("导出目录不能与项目目录重叠，请选择独立文件夹（当前项目目录：%@）。"),
                    projectFolder.path
                )
            }
        }
    }

    /// 工程包目录与成品导出目录不能相同或互为父子目录，防止清理工程或浏览成品时混淆。
    static func directoriesOverlap(_ lhs: URL, _ rhs: URL) -> Bool {
        let left = lhs.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let right = rhs.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        guard !left.isEmpty, !right.isEmpty else { return false }
        let count = min(left.count, right.count)
        return Array(left.prefix(count)) == Array(right.prefix(count))
    }

    static func setExportDirectory(_ url: URL) throws {
        let folder = url.standardizedFileURL
        if directoriesOverlap(folder, ProjectStore.savedProjectsFolder) {
            throw ExportDirectoryError.overlapsProjectDirectory(ProjectStore.savedProjectsFolder)
        }
        try FileManager.default.createDirectory(
            at: folder,
            withIntermediateDirectories: true
        )
        rememberExportDirectory(folder)
    }

    static func resetExportDirectory() {
        UserDefaults.standard.removeObject(forKey: exportDirectoryKey)
    }

    static func playExportCompletionSound() {
        guard isExportCompletionSoundEnabled else { return }
        NSSound(named: NSSound.Name("Glass"))?.play()
    }

    static func resetRememberedEditorWindowState() {
        let defaults = UserDefaults.standard
        defaults.removeObject(
            forKey: "NSWindow Frame \(editorWindowFrameAutosaveName)"
        )
        defaults.removeObject(forKey: editorWindowFullScreenKey)
    }
}
