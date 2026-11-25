import SwiftUI

/// Cycles through the same three appearance modes shown in Settings
/// (System -> Light -> Dark) and keeps the toolbar glyph in sync.
struct EditorAppearanceToggleButton: View {
    @AppStorage(AppPreferences.appearancePreferenceKey)
    private var preference = AppAppearancePreference.defaultValue
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    private var actionTitle: String {
        preference.next.switchActionTitle
    }

    private var helpText: String {
        String(
            format: appLocalized("界面外观：%@ · %@"),
            preference.label,
            actionTitle
        )
    }

    var body: some View {
        Button {
            preference = preference.next
            AppPreferences.applyAppearancePreferenceToOpenWindows()
        } label: {
            ZStack {
                EditorToolbarIconSurface(kind: preference.icon)
                    .id(preference)
                    .transition(reducesMotion ? .opacity : .asymmetric(
                        insertion: .scale(scale: 0.6).combined(with: .opacity),
                        removal: .scale(scale: 1.3).combined(with: .opacity)))
            }
            .animation(SpringMotion.animation(.quick, reduceMotion: reducesMotion), value: preference)
        }
        .buttonStyle(EditorToolbarPressButtonStyle(cornerRadius: 16))
        .help(helpText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(appLocalized("界面外观"))
        .accessibilityValue(preference.label)
        .accessibilityHint(actionTitle)
        .accessibilityIdentifier("editor.appearance")
    }
}
