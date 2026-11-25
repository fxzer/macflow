import SwiftUI

struct AppDialogHeaderButton: View {
    let icon: AppLineIcon.Kind
    let label: String
    let identifier: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            AppLineIcon(kind: icon, size: 16)
                .foregroundStyle(EditorTheme.primaryText)
                .frame(width: 26, height: 26)
                .background(EditorTheme.chrome(hovered ? 0.18 : 0.10), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 13))
        .onHover { hovered = $0 }
        .animation(SpringMotion.reducesMotion ? nil : SpringMotion.crossfade, value: hovered)
        .accessibilityLabel(appLocalized(label))
        .accessibilityIdentifier(identifier)
        .help(appLocalized(label))
    }
}

struct AppDialogButtonStyle: ButtonStyle {
    let role: AppDialog.Action.Role
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(foreground)
            .background(background, in: Capsule())
            .overlay {
                Capsule()
                    .fill(EditorTheme.chrome(isEnabled && (hovered || configuration.isPressed) ? 0.07 : 0))
                    .allowsHitTesting(false)
            }
            .contentShape(Capsule())
            .appKeyboardFocus(in: Capsule(),
                              color: role == .primary ? EditorTheme.onAccent.opacity(0.65) : EditorTheme.chrome(0.40))
            .scaleEffect(configuration.isPressed && isEnabled && !SpringMotion.reducesMotion ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.38)
            .onHover { hovered = $0 }
            .animation(SpringMotion.reducesMotion ? nil : SpringMotion.crossfade, value: hovered)
            .animation(SpringMotion.quick, value: configuration.isPressed)
    }

    private var foreground: Color {
        switch role {
        case .primary: EditorTheme.onAccent
        case .destructive: RecorderStyle.destructiveInk
        default: EditorTheme.primaryText
        }
    }

    private var background: Color {
        switch role {
        case .primary: return EditorTheme.platinumAccent
        case .destructive: return Color(red: 1.0, green: 0.33, blue: 0.3).opacity(0.14)
        case .secondary: return EditorTheme.chrome(0.07)
        case .cancel: return EditorTheme.chrome(0.07)
        }
    }
}

