import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

final class FirstUseTourPanel: NSPanel {
    var onSkip: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onSkip?() }
}

/// The dimmer never receives input, even inside its opaque region. The live
/// permission button remains clickable; there is no synthetic forwarded click.
/// Two shape layers draw the shade and the spotlight's edge, so moving between
/// steps is a compositor animation rather than a full-screen redraw.
final class FirstUseTourShadeView: NSView {
    private let shade = CAShapeLayer()
    private let edge = CAShapeLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        shade.fillRule = .evenOdd
        shade.fillColor = NSColor(white: 0.04, alpha: 0.48).cgColor
        edge.fillColor = nil
        edge.strokeColor = NSColor.white.withAlphaComponent(0.80).cgColor
        edge.lineWidth = 1.2
        layer?.addSublayer(shade)
        layer?.addSublayer(edge)
        shade.frame = bounds
        edge.frame = bounds
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        shade.frame = bounds
        edge.frame = bounds
    }

    func show(target: CGRect, highlight: FirstUseTourHighlight, glides: Bool) {
        let viewBounds = bounds.isEmpty ? CGRect(origin: .zero, size: window?.frame.size ?? .zero) : bounds
        guard !viewBounds.isEmpty else { return }
        let outline = highlight.path(in: target)
        let cover = CGMutablePath()
        cover.addRect(viewBounds)
        cover.addPath(outline)
        if glides, !SpringMotion.reducesMotion, let previousCover = shade.path, let previousOutline = edge.path {
            for (layer, from, to) in [(shade, previousCover, cover as CGPath), (edge, previousOutline, outline)] {
                let glide = CABasicAnimation(keyPath: "path")
                glide.fromValue = layer.presentation()?.path ?? from
                glide.toValue = to
                glide.duration = SpringMotion.Kind.insertion.duration
                glide.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.1, 1)
                layer.add(glide, forKey: "glide")
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.frame = viewBounds
        edge.frame = viewBounds
        shade.path = cover
        edge.path = outline
        CATransaction.commit()
    }
}

struct FirstUseTourCard: View {
    let step: FirstUseTourStep
    let index: Int
    let count: Int
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onSkip: () -> Void
    var primaryTitle: String? = nil
    var showsPrevious = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                Image(systemName: step.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 30, height: 30)
                    .background(RecorderStyle.chrome.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                Text(appLocalized(step.title)).font(.appUI(size: 15, weight: .semibold))
            }
            Text(appLocalized(step.detail))
                .font(.appUI(size: 13)).foregroundStyle(RecorderStyle.chrome.opacity(0.68))
                .fixedSize(horizontal: false, vertical: true).lineSpacing(4)
                .padding(.top, 12)
            HStack(spacing: 8) {
                progress
                Spacer(minLength: 0)
                Button(action: onSkip) { Text("跳过引导").font(.appUI(size: 11)).padding(.horizontal, 6).frame(height: 30) }
                    .buttonStyle(FirstUseTourButtonStyle())
                if showsPrevious, index > 0 {
                    Button(action: onPrevious) { Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold)).frame(width: 28, height: 30) }
                        .buttonStyle(FirstUseTourButtonStyle()).accessibilityLabel("上一步")
                }
                Button(action: onNext) {
                    HStack(spacing: 6) {
                        Text(primaryTitle ?? (index == count - 1 ? appLocalized("知道了") : appLocalized("下一步")))
                        Image(systemName: index == count - 1 ? "checkmark" : "arrow.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.appUI(size: 12, weight: .medium)).padding(.horizontal, 12).frame(height: 30)
                }
                .buttonStyle(FirstUseTourButtonStyle(primary: true))
            }
            .padding(.top, 18)
        }
        .padding(18)
        .foregroundStyle(RecorderStyle.chrome.opacity(0.96))
        // The guide card follows the same appearance as its owning controls.
        .recorderSurface(radius: 16)
        .accessibilityElement(children: .contain)
        .appMotionSafety()
        .accessibilityLabel("使用引导")
    }

    /// The current step is the long mark; the count stays readable to VoiceOver.
    private var progress: some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { position in
                Capsule()
                    .fill(RecorderStyle.chrome.opacity(position == index ? 0.95 : 0.24))
                    .frame(width: position == index ? 16 : 5, height: 5)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(String(format: appLocalized("第 %d 步，共 %d 步"), index + 1, count))
    }
}

private struct FirstUseTourButtonStyle: ButtonStyle {
    var primary = false
    @State private var hovered = false
    @FocusState private var focused: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(primary ? RecorderStyle.onPrimary : RecorderStyle.chrome.opacity(0.72))
            .background(primary ? RecorderStyle.primaryFill.opacity(configuration.isPressed ? 0.8 : hovered ? 1 : 0.94)
                        : RecorderStyle.chrome.opacity(configuration.isPressed ? 0.16 : hovered ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(RecorderStyle.chrome.opacity(focused ? 0.7 : 0), lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 9))
            .onHover { hovered = $0 }
            .animation(SpringMotion.hover, value: hovered)
            .focused($focused).focusEffectDisabled()
    }
}
