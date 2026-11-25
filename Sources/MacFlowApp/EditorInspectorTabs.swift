import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

enum InspectorTab: String, CaseIterable, Identifiable {
    case frame = "画面"
    case opening = "开场"
    case zoom = "运镜"
    case cursor = "光标"
    case camera = "摄像头"
    case audio = "声音"

    var id: String { rawValue }
    var localizedLabel: String { appLocalized(rawValue) }

    var icon: String {
        switch self {
        case .frame: return "photo.on.rectangle.angled"
        case .opening: return "sparkles.rectangle.stack"
        case .zoom: return "viewfinder"
        case .cursor: return "cursorarrow.motionlines"
        case .camera: return "video"
        case .audio: return "speaker.wave.2"
        }
    }
}

/// The frame inspector contains several different authoring tasks. Keeping
/// them as a second, horizontal level prevents a long wallpaper browser from
/// burying high-frequency layout and appearance controls.
enum FrameInspectorTab: String, CaseIterable, Identifiable {
    case background = "背景"
    case layout = "布局"
    case mockup = "样机"

    var id: String { rawValue }
    var localizedLabel: String { appLocalized(rawValue) }

    var icon: String {
        switch self {
        case .background: "square.3.layers.3d"
        case .layout: "rectangle.inset.filled"
        case .mockup: "macwindow"
        }
    }
}

enum BackgroundPanelTab: String, CaseIterable, Identifiable {
    case wallpaper = "壁纸"
    case pattern = "网格"
    case dynamic = "动效"
    case image = "自定"

    var id: String { rawValue }
    var localizedLabel: String { appLocalized(rawValue) }

    var icon: String {
        switch self {
        case .wallpaper: return "photo"
        case .pattern: return "grid"
        case .dynamic: return "waveform.path.ecg.rectangle"
        case .image: return "photo.badge.plus"
        }
    }
}

enum CropEdge {
    case left
    case right
    case top
    case bottom
}

enum CropHandle: CaseIterable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left
}

enum ZoomResizeEdge {
    case leading
    case trailing
}
