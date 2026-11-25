import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Permissions

enum SettingsPermissionStatus: Equatable {
    case granted
    case askLater(String)
    case missing(String)
}

struct SettingsPermissionItem: Identifiable {
    let title: String
    let detail: String
    let icon: AppLineIcon.Kind
    let required: Bool
    let status: SettingsPermissionStatus
    let pane: String
    var id: String { pane }
}

/// Unified grouped list matching the rest of Settings: required permissions
/// first, optional permissions below, with an amber alert banner only when a
/// required permission is missing.
struct SettingsPermissionsPage: View {
    let items: [SettingsPermissionItem]
    let requiredReady: Bool
    let openSettings: (String) -> Void

    private var requiredItems: [SettingsPermissionItem] {
        items.filter(\.required)
    }

    private var optionalItems: [SettingsPermissionItem] {
        items.filter { !$0.required }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !requiredReady {
                SettingsGroup(tint: SettingsTheme.amber) {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(SettingsTheme.amber)
                            .accessibilityHidden(true)
                        Text(appLocalized("屏幕录制或辅助功能尚未就绪，录制可能缺少画面或光标。"))
                            .font(.appUI(size: 12, weight: .medium))
                            .foregroundStyle(SettingsTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, SettingsLayout.rowPaddingHorizontal)
                    .padding(.vertical, 11)
                }
                .padding(.bottom, 10)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            SettingsCaption("必需权限", isFirst: requiredReady)
            permissionGroup(requiredItems)

            SettingsCaption("可选权限")
            permissionGroup(optionalItems)
        }
        .animation(SpringMotion.layout, value: requiredReady)
    }

    private func permissionGroup(_ groupItems: [SettingsPermissionItem]) -> some View {
        SettingsGroup {
            ForEach(Array(groupItems.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    SettingsDivider()
                }
                permissionRow(item)
            }
        }
    }

    private func permissionRow(_ item: SettingsPermissionItem) -> some View {
        let isMissing = if case .missing = item.status { true } else { false }
        let iconTint: Color = isMissing
            ? (item.required ? SettingsTheme.amber : SettingsTheme.recording)
            : SettingsTheme.textSecondary
        let iconBackground: Color = isMissing
            ? iconTint.opacity(0.14)
            : RecorderStyle.chrome.opacity(0.06)

        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(iconBackground)
                AppLineIcon(kind: item.icon, size: 17)
                    .foregroundStyle(iconTint)
            }
            .frame(width: 34, height: 34)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(appLocalized(item.title))
                    .font(.appUI(size: 13, weight: .semibold))
                    .foregroundStyle(SettingsTheme.textPrimary)
                    .lineLimit(1)

                Text(appLocalized(item.detail))
                    .font(.appUI(size: 11.5))
                    .foregroundStyle(SettingsTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            trailingControl(for: item)
        }
        .padding(.horizontal, SettingsLayout.rowPaddingHorizontal)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .animation(SpringMotion.layout, value: item.status)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(appLocalized(item.title))
    }

    @ViewBuilder
    private func trailingControl(for item: SettingsPermissionItem) -> some View {
        switch item.status {
        case .granted:
            HStack(spacing: 4) {
                AppLineIcon(kind: .check, size: 11.5)
                Text(appLocalized("已授权"))
                    .font(.appUI(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(RecorderStyle.positiveInk)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(SettingsTheme.mint.opacity(0.12), in: Capsule(style: .continuous))
            .transition(.opacity)
        case let .askLater(label):
            Text(label)
                .font(.appUI(size: 11.5, weight: .medium))
                .foregroundStyle(SettingsTheme.textSecondary)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(RecorderStyle.chrome.opacity(0.06), in: Capsule(style: .continuous))
                .transition(.opacity)
        case .missing:
            Button {
                openSettings(item.pane)
            } label: {
                Text(appLocalized("前往系统设置"))
            }
            .buttonStyle(SettingsPillButtonStyle(prominent: true, compact: true))
            .accessibilityLabel(String(format: appLocalized("前往系统设置：%@"), appLocalized(item.title)))
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }
}
