import AppKit
import SwiftUI

/// 稳定的素材网格：悬浮不改变尺寸，点击沿用项目的即时应用与撤销。
struct EditorWallpaperBrowser<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(appLocalized("墙纸背景")).font(.appUI(size: 18, weight: .semibold))
                Spacer()
                Button { dismiss() } label: { AppLineIcon(kind: .close, size: 12) }
                    .buttonStyle(.editorDismissIcon(size: 28))
                    .accessibilityLabel(appLocalized("关闭壁纸浏览器"))
            }
            Text(appLocalized("点击应用背景，关闭面板后可按 ⌘Z 撤销。"))
                .font(.appUI(size: 12)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { content() }
                    .padding(4)
            }
        }
        .padding(22)
        .frame(width: min(780, (NSApp.keyWindow?.screen?.visibleFrame.width ?? 900) - 40),
               height: min(580, (NSApp.keyWindow?.screen?.visibleFrame.height ?? 800) - 100))
        .background(EditorTheme.panelSurface)
        .onExitCommand { dismiss() }
        .accessibilityIdentifier("editor.wallpaper.browser")
    }
}
