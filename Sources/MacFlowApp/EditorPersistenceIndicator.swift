import SwiftUI

/// Reflect the write pipeline, never a timer. A live editor draft has not
/// been submitted yet; even a clean persisted snapshot cannot mark it saved.
enum EditorPersistenceBadgeState: CaseIterable, Hashable {
    case saved, saving, editing, failed

    init(status: ProjectPersistenceStatus, hasDraft: Bool) {
        switch status {
        case .failed: self = .failed
        case .saving: self = .saving
        case .clean: self = hasDraft ? .editing : .saved
        }
    }

    var titleKey: String {
        switch self {
        case .saved: "已保存"
        case .saving: "正在保存"
        case .editing: "编辑中"
        case .failed: "保存失败"
        }
    }

    var accessibilityKey: String {
        switch self {
        case .saved: "项目已自动保存"
        case .saving: "正在保存项目"
        case .editing: "正在编辑项目"
        case .failed: "查看自动保存失败原因"
        }
    }

    var identifier: String {
        switch self {
        case .saved: "editor.persistence.saved"
        case .saving: "editor.persistence.saving"
        case .editing: "editor.persistence.editing"
        case .failed: "editor.persistence.failed"
        }
    }
}

/// Compact status capsule beside the centered project title.
struct EditorPersistenceBadge: View {
    let state: EditorPersistenceBadgeState
    var compact = false
    @ObservedObject private var languageSettings = AppLanguageSettings.shared

    var body: some View {
        HStack(spacing: 5) {
            marker.frame(width: 12, height: 12)
            if !compact {
                Text(appLocalized(state.titleKey))
                    .contentTransition(.opacity)
                    .font(.appUI(size: 12, weight: .medium))
                    .foregroundStyle(state == .failed ? RecorderStyle.amberInk : EditorTheme.secondaryText)
            }
        }
        .padding(.horizontal, compact ? 6 : 8)
        .frame(height: 24)
        .fixedSize(horizontal: true, vertical: false)
        .background(state == .failed ? RecorderStyle.amberInk.opacity(0.10) : EditorTheme.chrome(0.045),
            in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous).strokeBorder(
                state == .failed ? RecorderStyle.amberInk.opacity(0.25) : EditorTheme.chrome(0.06),
                lineWidth: 0.5)
        }
        .animation(SpringMotion.crossfade, value: state)
        .accessibilityElement(children: .ignore)
        .help(appLocalized(state.accessibilityKey))
        .accessibilityLabel(appLocalized(state.accessibilityKey))
        .accessibilityIdentifier(state.identifier)
    }

    @ViewBuilder private var marker: some View {
        switch state {
        case .saved:
            AppLineIcon(kind: .check, size: 12)
                .foregroundStyle(RecorderStyle.positiveInk)
        case .saving:
            EditorSaveProgressDot()
        case .editing:
            AppLineIcon(kind: .pencil, size: 11)
                .foregroundStyle(EditorTheme.secondaryText)
        case .failed:
            AppLineIcon(kind: .warning, size: 12)
                .foregroundStyle(RecorderStyle.amberInk)
        }
    }
}

private struct EditorSaveProgressDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false
    var body: some View {
        Circle().fill(EditorTheme.platinumAccent)
            .frame(width: 6, height: 6)
            .scaleEffect(reduceMotion || SpringMotion.reducesMotion ? 1 : breathing ? 1 : 0.6)
            .opacity(reduceMotion || SpringMotion.reducesMotion ? 1 : breathing ? 1 : 0.45)
            .onAppear {
                guard !reduceMotion, !SpringMotion.reducesMotion else { breathing = true; return }
                withAnimation(.easeInOut(duration: SpringMotion.indicatorBreathDuration).repeatForever(autoreverses: true)) { breathing = true }
            }
    }
}
