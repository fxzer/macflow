import SwiftUI

struct EditorInspectorParameterEditConfiguration {
    let draftText: String
    let onBegin: () -> Void
    let onPreview: (String) -> Bool
    let onCommit: () -> Void
    let onCancel: () -> Void
}

/// A single visual header for inspector parameters. The value stays visible
/// before, during, and after a drag, while the active surface and numeric
/// transition make continuous edits readable without a second tooltip.
/// When an edit configuration is supplied, the readout itself becomes the
/// exact-value input instead of adding a second text field beside the slider.
struct EditorInspectorParameterReadout: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    let title: String
    let valueText: String
    var accessibilityTitle: String? = nil
    var isEditing = false
    var editConfiguration: EditorInspectorParameterEditConfiguration? = nil
    var showsTitle = true
    var isEmbedded = false
    var compact = false
    var centered = false

    @State private var isValueHovered = false
    @State private var isTextEditing = false
    @State private var draftText = ""
    @State private var draftIsValid = true
    @State private var validationFailed = false
    @FocusState private var valueFieldFocused: Bool

    var body: some View {
        let isActive = isEditing || isTextEditing

        let readout = HStack(spacing: compact ? 6 : 10) {
            if showsTitle {
                Text(appLocalized(title))
                    .font(EditorTypography.controlLabel)
                    .foregroundStyle(
                        EditorTheme.chrome(
                            isEnabled ? (isActive ? 0.94 : 0.72) : 0.34
                        )
                    )
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)

                if !compact { Spacer(minLength: 8) }
            }

            if let editConfiguration {
                editableValue(editConfiguration, isActive: isActive)
            } else {
                valueLabel(isActive: isActive)
            }
        }

        // Only hide the read-only group. An explicit visible override on the
        // editable group can expose its decorative coordinate labels again.
        return Group {
            if editConfiguration == nil {
                readout.accessibilityHidden(true)
            } else {
                readout
            }
        }
        .animation(SpringMotion.quick, value: isActive)
        .onDisappear {
            guard isTextEditing, let editConfiguration else { return }
            cancelTextEditing(editConfiguration)
        }
    }

    private var localizedInputTitle: String {
        appLocalized(accessibilityTitle ?? title)
    }

    private func valueLabel(isActive: Bool, showsValue: Bool = true) -> some View {
        Text(valueText)
            .font(.appUI(size: 13, weight: .medium)).monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(EditorTheme.primaryText.opacity(isEnabled ? 1 : 0.4))
            .opacity(showsValue ? 1 : 0)
            .contentTransition(reduceMotion || SpringMotion.reducesMotion ? .identity : .numericText())
            .padding(.horizontal, 7)
            .frame(minWidth: 44, minHeight: 24, maxHeight: 24, alignment: centered ? .center : .trailing)
            .background(valueBackground(isActive: isActive))
    }

    @ViewBuilder
    private func editableValue(
        _ configuration: EditorInspectorParameterEditConfiguration,
        isActive: Bool
    ) -> some View {
        if isTextEditing {
            // The displayed value remains the layout anchor. An overlay cannot
            // introduce the native field's wider ideal size or move the capsule.
            valueLabel(isActive: true, showsValue: false)
                .overlay {
                    TextField("", text: $draftText)
                        .textFieldStyle(.plain)
                        .tint(nil)
                        .font(EditorTypography.controlValue).monospacedDigit()
                        .foregroundStyle(
                            validationFailed
                                ? Color.red.opacity(0.92)
                                : EditorTheme.platinumAccent
                        )
                        .multilineTextAlignment(centered ? .center : .trailing)
                        .padding(.horizontal, 7)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .focused($valueFieldFocused)
                        .appKeyboardFocusScrollTarget(isFocused: valueFieldFocused)
                        .onSubmit { commitTextEditing(configuration) }
                        .onExitCommand { cancelTextEditing(configuration) }
                        .onChange(of: draftText) { _, newValue in
                            draftIsValid = configuration.onPreview(newValue)
                            validationFailed = false
                        }
                        .onChange(of: valueFieldFocused) { _, focused in
                            guard !focused, isTextEditing else { return }
                            if draftIsValid {
                                commitTextEditing(configuration)
                            } else {
                                cancelTextEditing(configuration)
                            }
                        }
                        .accessibilityLabel(String(format: appLocalized("输入%@"), localizedInputTitle))
                        .accessibilityValue(draftText)
                }
                .overlay {
                    if validationFailed {
                        Capsule(style: .continuous)
                            .stroke(Color.red.opacity(0.58), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
        } else {
            Button {
                beginTextEditing(configuration)
            } label: {
                valueLabel(isActive: isActive || isValueHovered)
            }
            .buttonStyle(.plain)
            .appButtonKeyboardFocus(in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .onHover { hovering in
                withAnimation(SpringMotion.hover) {
                    isValueHovered = hovering
                }
            }
            .help(String(format: appLocalized("点击输入%@"), localizedInputTitle))
            .accessibilityLabel(String(format: appLocalized("编辑%@"), localizedInputTitle))
            .accessibilityValue(valueText)
            .disabled(!isEnabled)
        }
    }

    /// The value is plain text at rest; a soft well appears only while it is
    /// hovered, dragged or typed into, telling the user it is editable.
    private func valueBackground(isActive: Bool) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(EditorTheme.chrome(isEmbedded ? 0 : isTextEditing ? 0.08 : isActive ? 0.055 : 0))
    }

    private func beginTextEditing(_ configuration: EditorInspectorParameterEditConfiguration) {
        draftText = configuration.draftText
        draftIsValid = true
        validationFailed = false
        isTextEditing = true
        configuration.onBegin()
        DispatchQueue.main.async {
            valueFieldFocused = true
        }
    }

    private func commitTextEditing(_ configuration: EditorInspectorParameterEditConfiguration) {
        guard isTextEditing else { return }
        guard draftIsValid else {
            validationFailed = true
            valueFieldFocused = true
            return
        }
        isTextEditing = false
        valueFieldFocused = false
        configuration.onCommit()
    }

    private func cancelTextEditing(_ configuration: EditorInspectorParameterEditConfiguration) {
        guard isTextEditing else { return }
        isTextEditing = false
        valueFieldFocused = false
        validationFailed = false
        configuration.onCancel()
    }
}

/// Two related scalar values presented as one compact row. Spatial controls
/// use this for X/Y coordinates and X/Y tilt so exact entry, validation,
/// preview, commit and cancellation stay identical without duplicating focus
/// state in every graphical pad.
struct EditorPairedParameterValue {
    let title: String
    let accessibilityTitle: String
    let value: Double
    let range: ClosedRange<Double>
    let displayText: String
    let inputFormat: EditorSliderValueFormat
}

struct EditorPairedParameterReadouts: View {
    private enum Slot: Hashable {
        case first
        case second
    }

    let first: EditorPairedParameterValue
    let second: EditorPairedParameterValue
    let onChanged: (Double, Double) -> Void
    let onEnded: () -> Void
    let onCancelled: () -> Void
    var onEditingChanged: (Bool) -> Void = { _ in }
    var onTextPreviewValidityChanged: (Bool) -> Void = { _ in }

    var vertical = false

    @State private var activeSlot: Slot?
    @State private var hasPreview = false

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 14)) : AnyLayout(HStackLayout(spacing: 10))
        // Side by side, the pair hangs from the pad's two edges.
        return layout {
            readout(first, slot: .first)
                .frame(maxWidth: vertical ? nil : .infinity, alignment: .leading)
            readout(second, slot: .second)
                .frame(maxWidth: vertical ? nil : .infinity, alignment: .trailing)
        }
    }

    private func readout(
        _ parameter: EditorPairedParameterValue,
        slot: Slot
    ) -> some View {
        EditorInspectorParameterReadout(
            title: parameter.title,
            valueText: parameter.displayText,
            accessibilityTitle: parameter.accessibilityTitle,
            isEditing: activeSlot == slot,
            editConfiguration: EditorInspectorParameterEditConfiguration(
                draftText: parameter.inputFormat.editingText(for: parameter.value),
                onBegin: { begin(slot) },
                onPreview: { preview($0, slot: slot) },
                onCommit: { finish(slot, commits: true) },
                onCancel: { finish(slot, commits: false) }
            ),
            compact: true
        )
    }

    private func begin(_ slot: Slot) {
        activeSlot = slot
        hasPreview = false
        onEditingChanged(true)
    }

    private func preview(_ text: String, slot: Slot) -> Bool {
        let parameter = slot == .first ? first : second
        guard let parsed = parameter.inputFormat.value(from: text) else {
            onTextPreviewValidityChanged(false)
            return false
        }
        onTextPreviewValidityChanged(true)
        let clamped = min(max(parsed, parameter.range.lowerBound), parameter.range.upperBound)
        hasPreview = true
        switch slot {
        case .first:
            onChanged(clamped, second.value)
        case .second:
            onChanged(first.value, clamped)
        }
        return true
    }

    private func finish(_ slot: Slot, commits: Bool) {
        guard activeSlot == slot else { return }
        activeSlot = nil
        onEditingChanged(false)
        if hasPreview {
            commits ? onEnded() : onCancelled()
        }
        hasPreview = false
    }
}
