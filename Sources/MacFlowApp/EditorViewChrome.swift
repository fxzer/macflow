import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    /// Sent synchronously before the editor handles a user-initiated Space
    /// transport command. Timeline tools use it to release transient editing
    /// state so a selected control cannot keep ownership of playback.
    static let editorWillTogglePlaybackFromSpace = Notification.Name(
        "cn.laogou.macflow.editor-will-toggle-playback-from-space"
    )
}

enum EditorInspectorRouting {
    static func tab(for selection: EditorSelection?) -> InspectorTab {
        switch selection {
        case .canvas, .screen, .crop,
             .mosaic, .sticker, nil: return .frame
        case .primarySegment: return .frame
        case .zoomTrack, .zoom, .screenMotionTrack, .screenMotion: return .zoom
        case .cursor: return .cursor
        case .camera, .cameraMotion: return .camera
        case .audio: return .audio
        }
    }

    /// 主片段默认进入画面页展示片段信息；若用户已显式停留在声音页，
    /// 切换主片段时保留在声音页以支持单段音量/静音调节。
    static func explicitTabAfterSelectionChange(
        _ selection: EditorSelection?,
        current: InspectorTab?
    ) -> InspectorTab? {
        if case .primarySegment = selection {
            return current == .audio ? .audio : .frame
        }
        guard let current else { return nil }
        if selection == .canvas,
           current == .opening {
            return current
        }
        return tab(for: selection) == current ? current : nil
    }
}

struct EditorPlaybackInstallIdentity: Equatable {
    let lifecycle: EditorMediaSessionLifecycle
    let cameraTimingRevision: UInt64
}

/// The inspector is a workspace pane, not fixed chrome. Mirroring the
/// timeline lane sizing (PRE-033): the drag writes only memory, mouse-up
/// persists, double-click restores the default.
enum EditorInspectorSizing {
    static let defaultContentWidth: CGFloat = 384
    static let minimumContentWidth: CGFloat = 340
    static let maximumContentWidth: CGFloat = 480

    static func clampedContentWidth(_ proposed: CGFloat) -> CGFloat {
        min(max(proposed.isFinite ? proposed : defaultContentWidth,
                minimumContentWidth),
            maximumContentWidth)
    }
}

struct EditorToolbarIconSurface: View {
    private let resolvedKind: AppLineIcon.Kind?
    private let fallbackSystemName: String
    var isActive = false
    var tint: Color? = nil

    init(systemName: String, isActive: Bool = false, tint: Color? = nil) {
        self.resolvedKind = Self.lineIcon(for: systemName)
        self.fallbackSystemName = systemName
        self.isActive = isActive
        self.tint = tint
    }

    init(kind: AppLineIcon.Kind, isActive: Bool = false, tint: Color? = nil) {
        self.resolvedKind = kind
        self.fallbackSystemName = ""
        self.isActive = isActive
        self.tint = tint
    }

    @ViewBuilder
    private var iconView: some View {
        if let kind = resolvedKind {
            AppLineIcon(kind: kind, size: 16)
        } else {
            EditorSymbol(fallbackSystemName, size: 18).font(.appUI(size: 14, weight: .regular))
        }
    }

    var body: some View {
        Group {
            if let tint {
                iconView.foregroundStyle(tint)
            } else if isActive {
                iconView.foregroundStyle(EditorTheme.selectionTint)
            } else {
                iconView
            }
        }
        .frame(width: 30, height: 30)
        .background(isActive ? EditorTheme.selectionWash : .clear,
                    in: Circle())
        .contentShape(Circle())
    }

    static func lineIcon(for systemName: String) -> AppLineIcon.Kind? {
        EditorSymbolCatalog.kind(for: systemName)
    }
}

/// The one solid action on the editor's top edge: an ink capsule with an
/// inverted label. Hover only lifts its tone; press settles it slightly.
struct EditorPrimaryPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Pill(configuration: configuration) }

    private struct Pill: View {
        let configuration: ButtonStyle.Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovered = false
        var body: some View {
            let pressed = configuration.isPressed && isEnabled
            configuration.label
                .font(.appUI(size: 13, weight: .semibold))
                .foregroundStyle(EditorTheme.onAccent)
                .padding(.horizontal, 14)
                .frame(height: 30)
                // The one primary action is the editor's black ink slab;
                // hover lifts it slightly, press settles it.
                .background(EditorTheme.platinumAccent.opacity(pressed ? 0.82 : 1),
                            in: Capsule(style: .continuous))
                .overlay(Capsule(style: .continuous).fill(EditorTheme.onAccent.opacity(hovered && isEnabled && !pressed ? 0.12 : 0)))
                .shadow(color: hovered && isEnabled ? EditorTheme.accentGlow : .clear, radius: 6, y: 2)
                .contentShape(Capsule(style: .continuous))
                .appKeyboardFocus(in: Capsule(style: .continuous))
                .scaleEffect(EditorControlFeedback.scale(pressed: pressed, enabled: isEnabled, kind: .standard))
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { hovered = $0 }
                .animation(SpringMotion.quick, value: pressed)
                .animation(SpringMotion.hover, value: hovered)
        }
    }
}

struct EditorToolbarControlSurface<Content: View>: View {
    let accessibilityTitle: String
    var isActive = false
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .font(.appUI(size: 12, weight: .medium))
            .foregroundStyle(EditorTheme.secondaryText)
            .padding(.horizontal, 10).frame(height: 30)
            .background(isActive ? EditorTheme.selectionWash : .clear,
                        in: Capsule(style: .continuous))
            .contentShape(Capsule(style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(appLocalized(accessibilityTitle))
    }
}

enum EditorChromeMetrics {
    static let titleBarHeight: CGFloat = 46
}

/// A short vertical rule between toolbar groups.
struct EditorToolbarDivider: View {
    var body: some View {
        Rectangle().fill(EditorTheme.hairline).frame(width: 1, height: 16).padding(.horizontal, 6)
            .accessibilityHidden(true)
    }
}


struct EditorUndoToast: Equatable {
    let id: Int
    let isRedo: Bool
    let actionName: String
}

/// The chip shown at the top of the canvas after ⌘Z / ⇧⌘Z.
struct EditorUndoToastView: View {
    let toast: EditorUndoToast

    var body: some View {
        HStack(spacing: 7) {
            AppLineIcon(kind: toast.isRedo ? .redo : .undo, size: 13)
            Text(appLocalized(toast.isRedo ? "重做" : "撤销"))
                .font(.appUI(size: 12, weight: .semibold))
            if !toast.actionName.isEmpty {
                Text(appLocalized(toast.actionName))
                    .font(.appUI(size: 12))
                    .opacity(0.72)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(.black.opacity(0.62), in: Capsule(style: .continuous))
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
