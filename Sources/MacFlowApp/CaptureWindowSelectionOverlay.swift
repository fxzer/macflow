import AppKit
import CoreText
import RecorderCore
import SwiftUI

final class WindowSelectionOverlayView: NSView {
    var onStart: (() -> Void)?
    var onCancel: (() -> Void)?
    var onCanvasClick: ((CGPoint) -> Void)?
    private let dimmingLayer = CAShapeLayer()
    private let outlineLayer = CAShapeLayer()
    private let cornerOutlineLayer = CAShapeLayer()
    private let card = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let checkmark = NSImageView()
    private let separator = NSView()
    private let cancelButton = CaptureSelectionNativeButton()
    private let startButton = CaptureSelectionNativeButton()
    private let hintState = WindowSpotlightHintState()
    private lazy var hintHost = InteractiveCancelWindowHintHostingView(
        rootView: WindowSpotlightHintOverlay(
            state: hintState,
            onCancel: { [weak self] in self?.cancelFromSpotlightHint() }
        )
    )
    private var cutoutFrame: CGRect?
    private var windowIdentity: UInt32?
    private var showsControls = false
    private var selectionLocked = false
    private var recordingHighlight = false
    private var thumbnailTask: Task<Void, Never>?
    private var acceptsSelectionInput = true
    private let cardTransition = CaptureSelectionCardTransition()
    private var languageBinding: AppLanguageBinding?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureSubviews()
    }
    required init?(coder: NSCoder) { super.init(coder: coder); configureSubviews() }

    private func configureSubviews() {
        wantsLayer = true
        dimmingLayer.fillRule = .evenOdd
        outlineLayer.fillColor = nil
        outlineLayer.strokeColor = CaptureSelectionStyle.selectionBorderNSColor.cgColor
        outlineLayer.shadowColor = CaptureSelectionStyle.borderShadowNSColor.cgColor
        outlineLayer.shadowOpacity = 1
        outlineLayer.shadowRadius = CaptureSelectionStyle.borderShadowRadius
        outlineLayer.shadowOffset = .zero
        cornerOutlineLayer.fillColor = nil
        cornerOutlineLayer.strokeColor = CaptureSelectionStyle.recordingBorderNSColor.cgColor
        cornerOutlineLayer.lineWidth = CaptureSelectionStyle.recordingCornerLineWidth
        cornerOutlineLayer.lineCap = .square
        cornerOutlineLayer.lineJoin = .miter
        cornerOutlineLayer.shadowColor = CaptureSelectionStyle.borderShadowNSColor.cgColor
        cornerOutlineLayer.shadowOpacity = 1
        cornerOutlineLayer.shadowRadius = CaptureSelectionStyle.borderShadowRadius
        cornerOutlineLayer.shadowOffset = .zero
        layer?.addSublayer(dimmingLayer)
        layer?.addSublayer(outlineLayer)
        layer?.addSublayer(cornerOutlineLayer)
        addSubview(hintHost)
        hintHost.autoresizingMask = [.width, .height]
        card.wantsLayer = true
        card.layer?.backgroundColor = captureSelectionSurfaceNSColor.cgColor
        card.layer?.cornerRadius = 30
        card.layer?.cornerCurve = .continuous
        card.layer?.borderColor = RecorderStyle.chromeNSColor.withAlphaComponent(0.12).cgColor
        card.layer?.borderWidth = 1
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOpacity = 0.38
        card.layer?.shadowRadius = 30
        card.layer?.shadowOffset = CGSize(width: 0, height: -14)
        addSubview(card)
        card.isHidden = true
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 7
        iconView.layer?.masksToBounds = true
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = captureSelectionInkNSColor
        titleLabel.lineBreakMode = .byTruncatingTail
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = captureSelectionInkNSColor.withAlphaComponent(0.56)
        detailLabel.lineBreakMode = .byTruncatingTail
        checkmark.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: appLocalized("已选择"))
        checkmark.contentTintColor = captureSelectionAccentNSColor
        separator.wantsLayer = true
        separator.layer?.backgroundColor = captureSelectionInkNSColor.withAlphaComponent(0.08).cgColor
        for view in [iconView, titleLabel, detailLabel, checkmark, separator, cancelButton, startButton] { card.addSubview(view) }
        for button in [cancelButton, startButton] {
            button.isBordered = false
            button.focusRingType = .none
            button.font = .systemFont(ofSize: 13, weight: .semibold)
            button.wantsLayer = true
            button.layer?.cornerRadius = 22
            button.target = self
        }
        cancelButton.title = appLocalized("取消")
        cancelButton.contentTintColor = captureSelectionInkNSColor
        cancelButton.layer?.backgroundColor = RecorderStyle.selectionNSColor.cgColor
        // Locking is shown by the frame and by the action lighting up.
        checkmark.isHidden = true
        separator.isHidden = true
        cancelButton.action = #selector(cancelSelection(_:))
        startButton.contentTintColor = .white
        startButton.captureKeyboardFocusColor = RecorderStyle.chromeNSColor.withAlphaComponent(0.65)
        startButton.layer?.backgroundColor = captureSelectionPlatinumNSColor.cgColor
        startButton.action = #selector(startRecording(_:))
        languageBinding = AppLanguageBinding { [weak self] in self?.refreshLanguage() }
    }

    private func refreshLanguage() {
        cancelButton.title = appLocalized("取消")
        checkmark.image?.accessibilityDescription = appLocalized("已选择")
        updateStartAppearance()
    }

    private func updateStartAppearance() {
        startButton.layer?.backgroundColor = (selectionLocked
            ? captureSelectionPlatinumNSColor : RecorderStyle.chromeNSColor.withAlphaComponent(0.1)).cgColor
        let startTitle = NSMutableAttributedString(string: selectionLocked
            ? "●  " + appLocalized("开始录制（窗口选择）") : appLocalized("单击窗口开始录制"), attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: selectionLocked ? NSColor.white : captureSelectionInkNSColor.withAlphaComponent(0.56)])
        if selectionLocked {
            startTitle.append(NSAttributedString(string: "  ⌘R", attributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: NSColor.white.withAlphaComponent(0.62)]))
        }
        startButton.attributedTitle = startTitle
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            card.layer?.backgroundColor = captureSelectionSurfaceNSColor.cgColor
            card.layer?.borderColor = RecorderStyle.chromeNSColor.withAlphaComponent(0.12).cgColor
            card.layer?.shadowOpacity = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.38 : 0.16
            separator.layer?.backgroundColor = captureSelectionInkNSColor.withAlphaComponent(0.08).cgColor
            cancelButton.layer?.backgroundColor = RecorderStyle.selectionNSColor.cgColor
            updateStartAppearance()
            CATransaction.commit()
        }
    }

    func update(cutoutFrame: CGRect?, windowIdentity: UInt32?, appName: String?, windowTitle: String?,
                windowSize: CGSize?, appIcon: NSImage?, showsControls: Bool, showsHint: Bool, selectionLocked: Bool, recordingHighlight: Bool) {
        let targetChanged = self.windowIdentity != windowIdentity
        let firstLock = selectionLocked && !self.selectionLocked
        let highlightChanged = recordingHighlight != self.recordingHighlight
        let previousDimmingColor = dimmingLayer.presentation()?.fillColor ?? dimmingLayer.fillColor
        self.cutoutFrame = cutoutFrame
        self.windowIdentity = windowIdentity
        self.showsControls = appName != nil && showsControls && !recordingHighlight
        self.selectionLocked = selectionLocked
        self.recordingHighlight = recordingHighlight
        hintState.update(
            visible: showsHint && !recordingHighlight,
            appIcon: appIcon,
            appName: appName,
            windowTitle: windowTitle,
            windowSize: windowSize
        )
        if self.showsControls {
            titleLabel.stringValue = appName ?? ""
            // A window titled after its own app says nothing new; show its size.
            let size = windowSize.map { "\(Int($0.width)) × \(Int($0.height))" } ?? ""
            if let windowTitle, !windowTitle.isEmpty, windowTitle != appName { detailLabel.stringValue = windowTitle }
            else { detailLabel.stringValue = size }
        }
        cancelButton.isEnabled = self.showsControls
        startButton.isEnabled = selectionLocked && self.showsControls
        startButton.alphaValue = 1
        updateStartAppearance()
        if targetChanged {
            thumbnailTask?.cancel()
        }
        if (targetChanged || firstLock), self.showsControls { iconView.image = appIcon }
        if recordingHighlight { thumbnailTask?.cancel() }
        needsLayout = true
        needsDisplay = true
        layoutSubtreeIfNeeded()
        if highlightChanged, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let tint = CABasicAnimation(keyPath: "fillColor")
            tint.fromValue = previousDimmingColor
            tint.toValue = dimmingLayer.fillColor
            tint.duration = 0.18
            tint.timingFunction = CAMediaTimingFunction(name: .easeOut)
            dimmingLayer.add(tint, forKey: "recording-highlight-tint")
        }
    }

    func prepareForRetirement() {
        acceptsSelectionInput = false
        onStart = nil
        onCancel = nil
        onCanvasClick = nil
        thumbnailTask?.cancel()
        thumbnailTask = nil
        cardTransition.stop()
        hintState.visible = false
        cancelButton.isEnabled = false
        startButton.isEnabled = false
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard acceptsSelectionInput, !recordingHighlight else { return nil }
        if let cancelHit = hintHost.hitTest(point) { return cancelHit }
        guard showsControls else { return self }
        let visibleFrame = cardTransition.visibleFrame(of: card)
        guard visibleFrame.contains(point) else { return self }
        return card.hitTest(CGPoint(
            x: point.x - visibleFrame.minX + card.frame.minX,
            y: point.y - visibleFrame.minY + card.frame.minY
        )) ?? self
    }

    override func mouseDown(with event: NSEvent) {
        guard acceptsSelectionInput, !recordingHighlight else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard !showsControls || !cardTransition.visibleFrame(of: card).contains(point) else { return }
        onCanvasClick?(point)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard acceptsSelectionInput, !recordingHighlight else { return }
        onCancel?()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        hintHost.frame = availableControlsBounds
        updateSelectionMask()
        guard let target = cutoutFrame, showsControls else {
            cardTransition.hide(card)
            return
        }
        cardTransition.show(card, at: confirmationCardFrame(for: target))
        iconView.frame = CGRect(x: 16, y: 15, width: 30, height: 30)
        titleLabel.frame = CGRect(x: 56, y: 31, width: 150, height: 17)
        detailLabel.frame = CGRect(x: 56, y: 14, width: 150, height: 15)
        cancelButton.frame = CGRect(x: 214, y: 8, width: 62, height: 44)
        startButton.frame = CGRect(x: card.bounds.width - 152, y: 8, width: 144, height: 44)
    }
    @objc private func startRecording(_ sender: Any?) {
        guard acceptsSelectionInput, showsControls, selectionLocked else { return }
        onStart?()
    }
    @objc private func cancelSelection(_ sender: Any?) {
        guard acceptsSelectionInput, showsControls else { return }
        onCancel?()
    }
    @objc private func cancelFromSpotlightHint() {
        guard acceptsSelectionInput, !recordingHighlight else { return }
        onCancel?()
    }

    /// An independent, full-screen shape keeps the outside dimmed while the
    /// confirmation card and its preview update. The chosen window is a hole.
    private func updateSelectionMask() {
        let visibleTarget = cutoutFrame?.intersection(bounds)
        let hasTarget = visibleTarget.map {
            !$0.isNull && !$0.isInfinite && $0.width > 1 && $0.height > 1
        } ?? false
        let maskPath = CGMutablePath()
        maskPath.addRect(bounds)
        var borderPath: CGPath?
        var bracketPath: CGPath?
        if hasTarget, let target = visibleTarget {
            maskPath.addRoundedRect(in: target.insetBy(dx: -1, dy: -1), cornerWidth: 9, cornerHeight: 9)
            if recordingHighlight {
                let outer = CaptureSelectionStyle.recordingOuterFrame(
                    for: target,
                    in: bounds,
                    strokeWidth: CaptureSelectionStyle.recordingCornerLineWidth
                )
                bracketPath = CaptureSelectionStyle.cornerBracketPath(around: outer)
            } else {
                borderPath = CGPath(roundedRect: target.insetBy(dx: 1.5, dy: 1.5),
                                    cornerWidth: 9, cornerHeight: 9, transform: nil)
            }
        }
        let reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let previousMask = dimmingLayer.presentation()?.path ?? dimmingLayer.path
        let previousBorder = outlineLayer.presentation()?.path ?? outlineLayer.path
        let lockedNow = selectionLocked && outlineLayer.lineWidth < 3 && borderPath != nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dimmingLayer.frame = bounds
        dimmingLayer.path = maskPath
        dimmingLayer.fillColor = NSColor.black.withAlphaComponent(
            recordingHighlight
                ? CaptureSelectionStyle.recordingDimmingAlpha
                : CaptureSelectionStyle.dimmingAlpha
        ).cgColor
        outlineLayer.frame = bounds
        outlineLayer.path = borderPath
        outlineLayer.strokeColor = CaptureSelectionStyle.selectionBorderNSColor.cgColor
        outlineLayer.lineWidth = CaptureSelectionStyle.selectionBorderWidth
        cornerOutlineLayer.frame = bounds
        effectiveAppearance.performAsCurrentDrawingAppearance {
            cornerOutlineLayer.strokeColor = CaptureSelectionStyle.recordingBorderNSColor.cgColor
        }
        cornerOutlineLayer.lineWidth = CaptureSelectionStyle.recordingCornerLineWidth
        cornerOutlineLayer.path = bracketPath
        CATransaction.commit()
        guard !reducesMotion, !recordingHighlight else { return }
        // The frame glides from one window to the next instead of jumping,
        // and the hole in the dimmer travels with it.
        if let previousBorder, let borderPath, previousBorder != borderPath,
           let previousMask, previousBorder.boundingBox != borderPath.boundingBox {
            for (layer, from, to) in [(dimmingLayer, previousMask, maskPath as CGPath), (outlineLayer, previousBorder, borderPath)] {
                let glide = CABasicAnimation(keyPath: "path")
                glide.fromValue = from
                glide.toValue = to
                glide.duration = 0.26
                glide.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.2, 1)
                layer.add(glide, forKey: "glide")
            }
        } else if previousBorder == nil, borderPath != nil {
            let arrive = CABasicAnimation(keyPath: "opacity")
            arrive.fromValue = 0
            arrive.toValue = 1
            arrive.duration = 0.18
            outlineLayer.add(arrive, forKey: "arrive")
        }
        // Locking a window rings once around its frame.
        if lockedNow, let borderPath {
            let ring = CAShapeLayer()
            ring.frame = bounds
            ring.path = borderPath
            ring.fillColor = nil
            ring.strokeColor = NSColor.white.cgColor
            ring.opacity = 0
            layer?.addSublayer(ring)
            let widen = CABasicAnimation(keyPath: "lineWidth")
            widen.fromValue = 3
            widen.toValue = 16
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.55
            fade.toValue = 0
            let group = CAAnimationGroup()
            group.animations = [widen, fade]
            group.duration = 0.5
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
            CATransaction.begin()
            CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
            ring.add(group, forKey: "lock")
            CATransaction.commit()
        }
    }

    private var availableControlsBounds: CGRect {
        guard let window, let screen = window.screen else { return bounds }
        return bounds.intersection(screen.visibleFrame.offsetBy(
            dx: -window.frame.minX, dy: -window.frame.minY))
    }

    private func confirmationCardFrame(for target: CGRect) -> CGRect {
        CaptureWindowSelectionLayout.confirmationCardFrame(for: target, in: availableControlsBounds)
    }
}

@MainActor
private final class WindowSpotlightHintState: ObservableObject {
    @Published var visible = false
    @Published var appIcon: NSImage?
    @Published var title = ""
    @Published var detail: String?
    @Published var hasWindow = false

    func update(
        visible: Bool,
        appIcon: NSImage?,
        appName: String?,
        windowTitle: String?,
        windowSize: CGSize?
    ) {
        let nextHasWindow = appName != nil
        let nextTitle: String
        let nextDetail: String?
        if let appName {
            nextTitle = appName
            if let windowSize, windowSize.width > 0, windowSize.height > 0 {
                nextDetail = "\(Int(windowSize.width.rounded())) × \(Int(windowSize.height.rounded()))"
            } else if let windowTitle, !windowTitle.isEmpty, windowTitle != appName {
                nextDetail = windowTitle
            } else {
                nextDetail = nil
            }
        } else {
            nextTitle = appLocalized("选择窗口")
            nextDetail = nil
        }

        if self.visible != visible { self.visible = visible }
        if self.hasWindow != nextHasWindow { self.hasWindow = nextHasWindow }
        if self.title != nextTitle { self.title = nextTitle }
        if self.detail != nextDetail { self.detail = nextDetail }
        if self.appIcon !== appIcon { self.appIcon = appIcon }
    }
}

private final class InteractiveCancelWindowHintHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point), hit is CaptureSpotlightCancelButton else { return nil }
        return hit
    }
}

private struct WindowSpotlightHintOverlay: View {
    @ObservedObject var state: WindowSpotlightHintState
    let onCancel: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
            if state.visible {
                CaptureSpotlightHintCapsule(
                    icon: state.hasWindow
                        ? (state.appIcon.map { .appIcon($0) } ?? .mode(.window))
                        : .mode(.window),
                    title: state.title,
                    detail: state.detail,
                    actionText: state.hasWindow ? "单击录制" : nil,
                    onCancel: onCancel
                )
                .padding(.bottom, CaptureSelectionStyle.hintBottomPadding)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .animation(SpringMotion.crossfade, value: state.visible)
    }
}
