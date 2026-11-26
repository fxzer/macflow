import AppKit
import CoreImage
import CoreText
import QuartzCore
import SwiftUI

extension FirstLaunchIntroduction {
    // MARK: - Building blocks

    static func stagePanel(frame: NSRect, level: Int) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        configure(panel, level: level)
        return panel
    }

    static func configure(_ panel: NSPanel, level: Int) {
        panel.level = NSWindow.Level(rawValue: level)
        panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
    }

    static func defocused(_ image: CGImage) -> CGImage? {
        let source = CIImage(cgImage: image)
        let blurred = source.clampedToExtent()
            .applyingGaussianBlur(sigma: Double(image.width) * 0.05)
            .cropped(to: source.extent)
        return CoreImageFrameColorProfile.sharedUtilityContext.createCGImage(
            blurred,
            from: source.extent
        )
    }

    static func font(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        // Registers the bundled faces before AppKit looks them up by name.
        _ = Font.appUI(size: size, weight: .semibold)
        let face = weight == .semibold ? "75_SemiBold" : "55_Regular"
        return NSFont(name: "AlibabaPuHuiTi_3_\(face)", size: size) ?? NSFont.systemFont(ofSize: size, weight: weight)
    }

    /// Each glyph is its own layer at the position Core Text gives it in the
    /// whole word, inside a clipping line box it can rise into.
    static func wordmark(_ text: String, size: CGFloat, backing: CGFloat)
        -> (container: CALayer, letters: [CATextLayer], width: CGFloat) {
        let font = font(size: size, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let measured = (text as NSString).size(withAttributes: attributes)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let container = CALayer()
        container.bounds = CGRect(x: 0, y: 0, width: ceil(measured.width), height: ceil(measured.height))
        container.masksToBounds = true
        var letters: [CATextLayer] = []
        let units = Array(text.utf16)
        for index in units.indices {
            let glyph = String(utf16CodeUnits: [units[index]], count: 1)
            let layer = CATextLayer()
            layer.string = glyph
            layer.font = font
            layer.fontSize = size
            layer.foregroundColor = NSColor.white.cgColor
            layer.contentsScale = backing
            layer.alignmentMode = .left
            layer.anchorPoint = .zero
            layer.bounds = CGRect(x: 0, y: 0,
                                  width: ceil((glyph as NSString).size(withAttributes: attributes).width) + 2,
                                  height: container.bounds.height)
            layer.position = CGPoint(x: CTLineGetOffsetForStringIndex(line, index, nil), y: 0)
            container.addSublayer(layer)
            letters.append(layer)
        }
        return (container, letters, measured.width)
    }

    static func textLayer(_ text: String, size: CGFloat, kern: CGFloat, color: NSColor, backing: CGFloat) -> CATextLayer {
        let font = font(size: size, weight: .regular)
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .kern: kern])
        let layer = CATextLayer()
        layer.string = attributed
        // Kerning trails the last glyph too; trimming it keeps the word centred.
        layer.bounds = CGRect(x: 0, y: 0, width: ceil(attributed.size().width - kern) + 2,
                              height: ceil(attributed.size().height) + 2)
        layer.alignmentMode = .left
        layer.contentsScale = backing
        return layer
    }

    static func animate(_ layer: CALayer, _ path: String, from: Any, to: Any, at time: CFTimeInterval, duration: CFTimeInterval,
                                timing: CAMediaTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut), key: String? = nil) {
        let animation = CABasicAnimation(keyPath: path)
        animation.fromValue = from
        animation.toValue = to
        animation.beginTime = time
        animation.duration = duration
        animation.timingFunction = timing
        // A property's first animation also holds its starting value; later
        // ones on the same property only take over once they begin.
        animation.fillMode = key == nil ? .both : .forwards
        animation.isRemovedOnCompletion = false
        layer.add(animation, forKey: key ?? path)
    }
}

@MainActor
final class IntroductionPanel: NSPanel {
    var onSkip: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onSkip?() }
        else { super.keyDown(with: event) }
    }
    override func cancelOperation(_ sender: Any?) { onSkip?() }
}
