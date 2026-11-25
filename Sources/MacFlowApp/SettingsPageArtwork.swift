import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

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
            withAnimation(SpringMotion.crossfade) {
                self.image = full
                self.coarse = coarse
            }
        }
    }
}

/// The wallpaper filling its frame, or a calm gradient until it arrives.
struct SettingsDesk: View {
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
        .animation(SpringMotion.layout, value: coarse)
    }
}

/// A label on the left, its control aligned cleanly on the right inside a `SettingsGroup`.
struct SettingsControlLine<Control: View>: View {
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
