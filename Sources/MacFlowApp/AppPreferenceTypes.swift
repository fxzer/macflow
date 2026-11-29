import AppKit
import Carbon
import Foundation
import RecorderCore
import SwiftUI

/// Localizes labels that are assembled as `String` values rather than passed
/// to SwiftUI as localization keys. Keeping this at the app boundary also
/// avoids coupling RecorderCore's persisted raw values to the UI language.
func appLocalized(_ key: String) -> String {
    AppLocalization.shared.localizedString(key)
}

/// Core errors retain their stable domain values. Translate their presentation
/// here, preserving associated versions, diagnostics and user-authored names.
func appErrorDescription(_ error: any Error) -> String {
    if let schema = error as? ProjectSchemaError {
        switch schema {
        case let .unsupportedLegacyVersion(found, minimumSupported):
            return String(format: appLocalized("项目版本 %ld 过旧；当前应用最低支持版本 %ld。"), found, minimumSupported)
        case let .unsupportedFutureVersion(found, current):
            return String(format: appLocalized("项目版本 %ld 来自更新的应用；当前应用只支持到版本 %ld，为避免损坏项目已停止打开。"), found, current)
        case let .refusingToEncodeUnsupportedVersion(found, supportedRange):
            return String(format: appLocalized("拒绝写入项目版本 %ld；可写入版本范围为 %ld...%ld。"), found, supportedRange.lowerBound, supportedRange.upperBound)
        case let .refusingToEncodeFutureVersion(found, current):
            return String(format: appLocalized("拒绝用当前应用覆盖未来项目版本 %ld；当前应用只支持到版本 %ld。"), found, current)
        }
    }
    if let validation = error as? ProjectValidationError {
        switch validation {
        case let .invalidCanvas(reason):
            return String(format: appLocalized("画布参数无效：%@"), appLocalized(reason))
        case let .invalidCamera(reason):
            return String(format: appLocalized("摄像头参数无效：%@"), appLocalized(reason))
        case let .invalidAudio(reason):
            return String(format: appLocalized("音频参数无效：%@"), appLocalized(reason))
        case let .invalidCursor(reason):
            return String(format: appLocalized("光标参数无效：%@"), appLocalized(reason))
        case let .invalidMotion(reason):
            return String(format: appLocalized("动画参数无效：%@"), appLocalized(reason))
        case let .invalidOpening(reason):
            return String(format: appLocalized("开场编排参数无效：%@"), appLocalized(reason))
        case let .invalidZoom(_, reason):
            return String(format: appLocalized("缩放片段无效：%@"), appLocalized(reason))
        case let .invalidTimeline(reason):
            return String(format: appLocalized("时间线无效：%@"), appLocalized(reason))
        case .duplicateZoomID, .overlappingZoom:
            return appLocalized(validation.localizedDescription)
        }
    }
    if let editing = error as? ProjectTimelineEditingError {
        switch editing {
        case let .duplicateClipID(track, _):
            return String(format: appLocalized("%@轨道中存在重复片段。"), appTimelineTrackName(track))
        case let .missingClip(track, _):
            return String(format: appLocalized("%@轨道中找不到要编辑的片段。"), appTimelineTrackName(track))
        case let .mismatchedClipID(track, _, _):
            return String(format: appLocalized("%@轨道中的片段已发生变化，请重新选择后再试。"), appTimelineTrackName(track))
        case let .invalidClip(track, _):
            return String(format: appLocalized("%@轨道中存在无效片段。"), appTimelineTrackName(track))
        case let .overlappingClips(track, _, _):
            return String(format: appLocalized("%@轨道中的片段发生重叠。"), appTimelineTrackName(track))
        default:
            return appLocalized(editing.localizedDescription)
        }
    }
    return appLocalized(error.localizedDescription)
}

private func appTimelineTrackName(_ track: ProjectTimelineTrack) -> String {
    switch track {
    case .primaryRecording: appLocalized("视频片段")
    case .zoom: appLocalized("缩放")
    case .screenMotion: appLocalized("屏幕 3D")
    case .cameraMotion: appLocalized("摄像运动")
    case .mosaic: appLocalized("打码")
    case .sticker: appLocalized("贴图")
    }
}

enum AppLanguagePreference: String, CaseIterable, Identifiable {
    case system
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    var id: Self { self }

    var label: String {
        switch self {
        case .system: appLocalized("跟随系统")
        case .simplifiedChinese: appLocalized("简体中文")
        case .english: "English"
        }
    }

    var preferredLanguages: [String]? {
        self == .system ? nil : [rawValue]
    }

    init(preferredLanguages: [String]?) {
        guard let language = preferredLanguages?.first?.lowercased() else {
            self = .system
            return
        }
        if language == "en" || language.hasPrefix("en-") {
            self = .english
        } else if language == "zh-hans" || language.hasPrefix("zh-hans-")
                    || language == "zh-cn" || language == "zh-sg" {
            self = .simplifiedChinese
        } else {
            self = .system
        }
    }
}

/// The native application-domain override remains the single saved preference.
/// App-owned UI observes a live bundle/locale without rebuilding its sessions.
@MainActor
final class AppLanguageSettings: ObservableObject {
    static let shared = AppLanguageSettings()

    @Published private(set) var selection: AppLanguagePreference
    private var systemLocaleObserver: NSObjectProtocol?

    private init() {
        selection = AppLanguagePreference(preferredLanguages: AppPreferences.applicationLanguageOverride)
        AppLocalization.shared.apply(selection)
        systemLocaleObserver = NotificationCenter.default.addObserver(
            forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.selection == .system { self?.refreshFromPreferences() }
            }
        }
    }

    func select(_ preference: AppLanguagePreference) {
        AppPreferences.setLanguagePreference(preference)
        refreshFromPreferences()
    }

    func refreshFromPreferences() {
        let preference = AppLanguagePreference(preferredLanguages: AppPreferences.applicationLanguageOverride)
        // Language is a content update, never a page transition or a session
        // replacement. Publish native labels in the same nonanimated change.
        withTransaction(Transaction(animation: nil)) {
            let changed = AppLocalization.shared.apply(preference)
            if selection != preference { selection = preference }
            if changed { NotificationCenter.default.post(name: .appLanguageDidChange, object: nil) }
        }
    }

}

enum AppAppearancePreference: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    static let defaultValue: Self = .system

    var id: Self { self }

    var label: String {
        switch self {
        case .system: appLocalized("跟随系统")
        case .light: appLocalized("浅色")
        case .dark: appLocalized("深色")
        }
    }

    var icon: AppLineIcon.Kind {
        switch self {
        case .system: .appearance
        case .light: .sun
        case .dark: .moon
        }
    }

    var next: Self {
        switch self {
        case .system: .light
        case .light: .dark
        case .dark: .system
        }
    }

    var switchActionTitle: String {
        switch self {
        case .system: appLocalized("切换为跟随系统外观")
        case .light: appLocalized("切换为浅色外观")
        case .dark: appLocalized("切换为深色外观")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var appKitAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum RecordingCameraPreviewShape: String, CaseIterable, Identifiable {
    case circle
    case roundedSquare
    case sourceAspect

    var id: String { rawValue }

    var label: String {
        switch self {
        case .circle: return appLocalized("圆形")
        case .roundedSquare: return appLocalized("圆角方形")
        case .sourceAspect: return appLocalized("画面比例")
        }
    }
}

enum RecordingNamingTemplate: String, CaseIterable, Identifiable, Sendable {
    case sourceAndTime
    case dateTime
    case customPrefix

    var id: Self { self }

    var label: String {
        switch self {
        case .sourceAndTime: appLocalized("来源 + 时间")
        case .dateTime: appLocalized("日期时间")
        case .customPrefix: appLocalized("自定义前缀")
        }
    }
}

/// App-level creation preferences for newly pasted/imported stickers. These
/// are deliberately limited to authoring intent that is useful across assets;
/// geometry, timing and layer order remain unique to every new sticker.
struct RememberedStickerCreationDefaults: Codable, Equatable {
    var version = 1
    var animation: StickerAnimationPreset
    /// Optional only for decoding creation defaults written before the shared
    /// motion model existed. New snapshots always store an explicit value.
    var animationCurve: ElementMotionCurve?
    var exitAnimation: StickerAnimationPreset?
    var enterDuration: TimeInterval
    var exitDuration: TimeInterval
    var backdropBlur: Double
    var backdropBlurIncludesCamera: Bool
    var hidesScreen: Bool
    var hidesCamera: Bool

    static let standard = Self(
        animation: .pop,
        animationCurve: .swift,
        exitAnimation: nil,
        enterDuration: 0.7,
        exitDuration: 0.22,
        backdropBlur: 20,
        backdropBlurIncludesCamera: false,
        hidesScreen: false,
        hidesCamera: false
    )

    init(
        animation: StickerAnimationPreset,
        animationCurve: ElementMotionCurve? = .swift,
        exitAnimation: StickerAnimationPreset?,
        enterDuration: TimeInterval,
        exitDuration: TimeInterval,
        backdropBlur: Double,
        backdropBlurIncludesCamera: Bool,
        hidesScreen: Bool,
        hidesCamera: Bool
    ) {
        self.animation = animation
        self.animationCurve = animationCurve
        self.exitAnimation = exitAnimation
        self.enterDuration = enterDuration
        self.exitDuration = exitDuration
        self.backdropBlur = backdropBlur
        self.backdropBlurIncludesCamera = backdropBlurIncludesCamera
        self.hidesScreen = hidesScreen
        self.hidesCamera = hidesCamera
        normalize()
    }

    init(sticker: StickerClip) {
        self.init(
            animation: sticker.animation,
            animationCurve: sticker.animationCurve,
            exitAnimation: sticker.exitAnimation,
            enterDuration: sticker.enterDuration,
            exitDuration: sticker.exitDuration,
            backdropBlur: sticker.backdropBlur,
            backdropBlurIncludesCamera: sticker.backdropBlurIncludesCamera,
            hidesScreen: sticker.hidesScreen,
            hidesCamera: sticker.hidesCamera
        )
    }

    mutating func normalize() {
        enterDuration = min(max(enterDuration.isFinite ? enterDuration : 0.7, 0), 2)
        exitDuration = min(max(exitDuration.isFinite ? exitDuration : 0.22, 0), 2)
        backdropBlur = min(max(backdropBlur.isFinite ? backdropBlur : 20, 0), 60)
    }

    func apply(to sticker: inout StickerClip) {
        sticker.animation = animation
        sticker.animationCurve = animationCurve ?? .swift
        sticker.exitAnimation = exitAnimation
        sticker.enterDuration = enterDuration
        sticker.exitDuration = exitDuration
        sticker.backdropBlur = backdropBlur
        sticker.backdropBlurIncludesCamera = backdropBlurIncludesCamera
        sticker.hidesScreen = hidesScreen
        sticker.hidesCamera = hidesCamera
    }
}

/// Timeline rows are editor presentation, not authored video state. Keeping
/// this bit set outside `RecorderProject` lets a user hide a busy row without
/// deleting its clips or changing preview/export output.
struct EditorTimelineTrackVisibility: OptionSet, Equatable, Sendable {
    let rawValue: Int

    static let zoom = Self(rawValue: 1 << 0)
    static let screenMotion = Self(rawValue: 1 << 1)
    static let cameraMotion = Self(rawValue: 1 << 2)
    static let mosaic = Self(rawValue: 1 << 3)
    static let sticker = Self(rawValue: 1 << 4)
    static let overlays = Self(rawValue: mosaic.rawValue | sticker.rawValue)

    static func initial(for _: RecorderProject) -> Self {
        // Keep the first timeline view focused on cutting plus the default
        // zoom lane. Existing animations still play; their rows appear only
        // after the editor explicitly asks for them from the track menu.
        [.zoom]
    }
}

extension Notification.Name {
    static let recordingCameraPreviewShapeDidChange = Notification.Name(
        "cn.laogou.macflow.recording-camera-preview-shape-did-change"
    )
}
