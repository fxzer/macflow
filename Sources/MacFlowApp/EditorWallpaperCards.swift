import AppKit
import SwiftUI

/// Frosted-glass variant badge that opens a native NSMenu directly below the
/// pill, bypassing SwiftUI Menu's macOS indicator arrow chrome.
struct WallpaperVariantBadgeMenu: View {
    let variants: [SystemWallpaperAsset]
    let selectedAssetID: String?
    let preferredAssetID: String?
    let displayName: String
    let variantName: String
    let localizedLabel: (String) -> String
    let onSelect: (SystemWallpaperAsset) -> Void

    @State private var anchorView: NSView?
    @State private var isHovered = false

    var body: some View {
        Button(action: presentMenu) {
            HStack(spacing: 3) {
                Image(systemName: "square.stack.fill")
                    .font(.system(size: 8.5, weight: .semibold))
                Text("\(variants.count)")
                    .font(.appUI(size: 10, weight: .semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 6.5)
            .frame(height: 18)
            .background {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Capsule(style: .continuous)
                            .fill(Color.black.opacity(isHovered ? 0.42 : 0.30))
                    )
                    .environment(\.colorScheme, .dark)
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(.white.opacity(isHovered ? 0.30 : 0.18), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.20), radius: 3, y: 1)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .background(
            VariantMenuAnchorRepresentable(anchorView: $anchorView)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        )
        .onHover { isHovered = $0 }
        .animation(SpringMotion.quick, value: isHovered)
        .help(appLocalized("切换壁纸版本"))
        .accessibilityLabel(String(
            format: appLocalized("%@ 版本，当前 %@"),
            displayName,
            variantName
        ))
    }

    private func presentMenu() {
        guard let anchorView else { return }
        let menu = NSMenu(title: displayName)
        let activeID = selectedAssetID ?? preferredAssetID
        var selectedItem: NSMenuItem?

        for variant in variants {
            let title = localizedLabel(variant.variantName)
            let target = VariantMenuItemTarget {
                onSelect(variant)
            }
            let item = NSMenuItem(
                title: title,
                action: #selector(VariantMenuItemTarget.invoke(_:)),
                keyEquivalent: ""
            )
            item.target = target
            item.representedObject = target
            if variant.id == activeID {
                item.state = .on
                selectedItem = item
            }
            menu.addItem(item)
        }

        menu.popUp(
            positioning: selectedItem,
            at: NSPoint(x: 0, y: anchorView.bounds.height + 4),
            in: anchorView
        )
    }
}

private final class VariantMenuAnchorNSView: NSView {
    override var isFlipped: Bool { true }
}

private struct VariantMenuAnchorRepresentable: NSViewRepresentable {
    @Binding var anchorView: NSView?

    func makeNSView(context: Context) -> NSView {
        let view = VariantMenuAnchorNSView(frame: .zero)
        DispatchQueue.main.async {
            if anchorView !== view {
                anchorView = view
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if anchorView !== nsView {
            DispatchQueue.main.async {
                anchorView = nsView
            }
        }
    }
}

@MainActor
private final class VariantMenuItemTarget: NSObject {
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
    }

    @objc func invoke(_ sender: NSMenuItem) {
        action()
    }
}

struct CustomWallpaperCardView: View {
    let asset: ProjectCustomWallpaperAsset
    let title: String
    let isSelected: Bool
    let onSelect: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 5) {
            Button(action: onSelect) {
                Color.clear.aspectRatio(16.0 / 10.0, contentMode: .fit)
                    .overlay { CustomWallpaperThumbnail(asset: asset) }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(
                                isSelected ? EditorTheme.selectionTint : EditorTheme.chrome(0.08),
                                lineWidth: isSelected ? 2 : 0.75
                            )
                    }
                    .overlay(alignment: .bottomLeading) {
                        if asset.isVideo {
                            EditorSymbol("play.fill", size: 9.5)
                                .font(.appUI(size: 8))
                                .foregroundStyle(.white)
                                .padding(4)
                                .background(.black.opacity(0.45), in: Circle())
                                .padding(4)
                        }
                    }
            }
            .buttonStyle(.editorThumbnail)
            .focusEffectDisabled()
            .help(asset.displayName)
            .accessibilityLabel(title)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .overlay(alignment: .topTrailing) {
                ZStack {
                    if isHovered {
                        Button(action: onRemove) {
                            EditorSymbol("xmark", size: 8.5)
                                .font(.appUI(size: 8, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 16, height: 16)
                                .background(.black.opacity(0.62), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help(appLocalized("移除自定义壁纸"))
                        .accessibilityLabel(appLocalized("移除自定义壁纸"))
                        .transition(.opacity)
                    } else if isSelected {
                        BackgroundSelectionCheckmarkBadge()
                            .transition(.opacity)
                    }
                }
                .padding(5)
                .animation(SpringMotion.quick, value: isHovered)
            }
            .onHover { isHovered = $0 }
            .contextMenu {
                Button(appLocalized("移除自定义壁纸"), role: .destructive, action: onRemove)
            }

            Text(title)
                .font(.appUI(size: 11))
                .foregroundStyle(EditorTheme.chrome(0.65))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(height: 18)
        }
        .animation(SpringMotion.quick, value: isSelected)
    }
}

struct CustomWallpaperThumbnail: View {
    let asset: ProjectCustomWallpaperAsset
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color(white: 0.10)
                    Image(systemName: asset.isVideo ? "film.fill" : "photo.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .clipped()
        .task(id: asset.id) {
            image = nil
            image = await SystemWallpaperThumbnailLoader.image(
                at: asset.url,
                isVideo: asset.isVideo
            )
        }
    }
}

/// 高对比双环圆形选中角标：深石墨实底 + 纯白对勾 + 亮白外环，确保纯白、纯黑及彩色背景卡片均清晰可见。
struct BackgroundSelectionCheckmarkBadge: View {
    var body: some View {
        EditorSymbol("checkmark", size: 9.5)
            .font(.appUI(size: 8.5, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 16, height: 16)
            .background(Color(white: 0.12).opacity(0.90), in: Circle())
            .overlay {
                Circle()
                    .strokeBorder(Color.white.opacity(0.86), lineWidth: 1.1)
            }
            .shadow(color: Color.black.opacity(0.28), radius: 2, y: 1)
            .allowsHitTesting(false)
    }
}
