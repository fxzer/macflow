import SwiftUI


// MARK: - Slider

/// One drag/one undo command, with a thin track and a raised thumb. The
/// inspector pairs this control with a separate editable numeric readout.
struct EditorSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var title: String? = nil
    var formatValue: ((Double) -> String)? = nil
    var showsFloatingValue = true
    var scale: EditorSliderScale = .linear
    var onEditingChanged: (Bool) -> Void = { _ in }

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.consolePalette) private var palette
    @State private var isDragging = false
    @State private var dragStartValue: Double?
    @State private var isFocused = false
    @State private var isHovered = false

    private var fraction: Double { scale.fraction(value, in: range) }

    var body: some View {
        HStack(spacing: 14) {
            if let title {
                Text(appLocalized(title)).font(.appUI(size: 13)).foregroundStyle(EditorTheme.chrome(0.8))
                    .frame(width: 90, alignment: .leading).lineLimit(2)
            }
            GeometryReader { proxy in
                let width = max(proxy.size.width, 20)
                let inset: CGFloat = 7
                let travel = max(width - inset * 2, 1)
                let center = inset + fraction * travel
                let engaged = isDragging || (isHovered && isEnabled)
                // The rail spans the full column so its ends line up with the
                // title and readout above; the thumb travels inside it.
                ZStack(alignment: .leading) {
                    Capsule().fill(EditorTheme.sliderRail).frame(height: 3)
                    Capsule().fill(palette?.stroke ?? EditorTheme.sliderInk)
                        .frame(width: max(center, 3), height: 3)
                    Circle().fill(EditorTheme.sliderThumb)
                        .overlay { Circle().strokeBorder(EditorTheme.chrome(isFocused ? 0.4 : 0.1), lineWidth: 0.5) }
                        .shadow(color: .black.opacity(0.22), radius: 1.5, y: 1)
                        .frame(width: 14, height: 14)
                        .scaleEffect(reduceMotion || SpringMotion.reducesMotion ? 1 : isDragging ? 1.22 : engaged ? 1.1 : 1)
                        .offset(x: center - 7)
                }
                .frame(height: 32)
                .animation(SpringMotion.quick, value: isDragging)
                .animation(reduceMotion ? nil : SpringMotion.hover, value: engaged)
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
                .overlay(alignment: .topLeading) {
                    if showsFloatingValue && isDragging {
                        Text(formatValue?(value) ?? String(format: "%.0f", value))
                            .font(.appUI(size: 11, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(EditorTheme.onAccent)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(EditorTheme.platinumAccent, in: Capsule(style: .continuous))
                            .shadow(color: EditorTheme.softShadow, radius: 6, y: 3)
                            .fixedSize()
                            .frame(width: 64)
                            .offset(x: min(max(center - 32, -4), max(width - 60, 0)), y: -26)
                            .transition(.asymmetric(
                                insertion: .scale(scale: 0.7, anchor: .bottom).combined(with: .opacity),
                                removal: .opacity
                            ))
                            .allowsHitTesting(false)
                    }
                }
                .animation(reduceMotion ? nil : SpringMotion.quick, value: isDragging)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard isEnabled else { return }
                        if !isDragging {
                            isDragging = true
                            if abs(drag.startLocation.x - center) <= 12 { dragStartValue = value }
                            onEditingChanged(true)
                        }
                        let proposed: Double
                        if let dragStartValue {
                            proposed = scale.fraction(dragStartValue, in: range) + Double(drag.translation.width / travel)
                        } else { proposed = Double((drag.location.x - inset) / travel) }
                        value = scale.value(proposed, in: range)
                    }
                    .onEnded { _ in
                        guard isDragging else { return }
                        isDragging = false; dragStartValue = nil; onEditingChanged(false)
                    })
            }.frame(height: 32)
        }
        .opacity(isEnabled ? 1 : 0.4)
        .background {
            EditorSliderKeyboardBridge(requestsFocus: isDragging, isEnabled: isEnabled,
                onFocusChange: { isFocused = $0 }, onStep: { direction, coarse in adjust(direction, coarse: coarse) })
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .appKeyboardFocusScrollTarget(isFocused: isFocused)
        .accessibilityElement()
        .accessibilityValue(formatValue?(value) ?? String(format: "%.0f", value))
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            switch direction { case .increment: adjust(1); case .decrement: adjust(-1); @unknown default: break }
        }
        .onDisappear {
            if isDragging { isDragging = false; dragStartValue = nil; onEditingChanged(false) }
        }
    }

    private func adjust(_ direction: Double, coarse: Bool = false) {
        let step = 1.0 / (coarse ? 10 : 100)
        onEditingChanged(true)
        value = scale.value(fraction + direction * step, in: range)
        onEditingChanged(false)
    }

}

/// Optional direct-entry lifecycle for a parameter readout. Parsing belongs
/// to the semantic value format while this small configuration keeps the
/// visual control independent from any particular editor command domain.
