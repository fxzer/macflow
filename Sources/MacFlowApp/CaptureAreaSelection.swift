import AppKit
import CoreText
import RecorderCore
import ScreenCaptureKit
import SwiftUI

final class CaptureAreaSelectionView: NSView, NSTextFieldDelegate {
    var onComplete: ((NormalizedRect?) -> Void)?
    /// Publishes or invalidates the region draft as the user edits the selection.
    var onSelectionChanged: ((NormalizedRect?) -> Void)?
    var onInteractionBegan: (() -> Void)?
    var onRestoreRememberedSelection: (() -> Void)?
    private var pointerHintVisible = true

    func showPointerHint(_ visible: Bool) {
        guard pointerHintVisible != visible else { return }
        pointerHintVisible = visible
        needsLayout = true
    }

    private func rememberedAreaTooltip(for pixelSize: CGSize) -> String {
        String(
            format: appLocalized("恢复上次 %d×%d（快捷键 R）"),
            Int(pixelSize.width.rounded()),
            Int(pixelSize.height.rounded())
        )
    }

    func setRememberedAreaHint(
        normalizedRectOnThisDisplay: NormalizedRect?,
        pixelSize: CGSize?
    ) {
        rememberedNormalizedRect = normalizedRectOnThisDisplay?.constrained()
        if let pixelSize, pixelSize.width >= 24, pixelSize.height >= 24 {
            rememberedPixelSize = pixelSize
            restoreLastButton.updateTitle(appLocalized("恢复上次"))
            let tooltip = rememberedAreaTooltip(for: pixelSize)
            restoreLastButton.toolTip = tooltip
            restoreLastButton.setAccessibilityHelp(tooltip)
        } else {
            rememberedPixelSize = nil
            restoreLastButton.toolTip = nil
            restoreLastButton.setAccessibilityHelp(appLocalized("点击或按 R 恢复上次录制区域"))
        }
        needsLayout = true
        needsDisplay = true
    }

    func resetForReuse(frame: NSRect) {
        self.frame = frame
        acceptsSelectionInput = true
        recordingHighlight = false
        pointerHintVisible = true
        selectionRect = nil
        rememberedNormalizedRect = nil
        rememberedPixelSize = nil
        restoreLastButton.toolTip = nil
        restoreLastButton.setAccessibilityHelp(appLocalized("点击或按 R 恢复上次录制区域"))
        selectionBeforeCreation = nil
        pendingSizeField = nil
        dragOperation = nil
        presentedSelectionRect = nil
        presentedControlCardFrame = nil
        selectedPreset = .free
        dimensionLinkEnabled = false
        lockedAspectRatio = nil
        stopSizeTransition()
        clearSizeFeedback()
        controlCardTransition.stop()
        controlCard.isHidden = true
        controlCard.alphaValue = 0
        escapeHintCard.isHidden = false
        presetButtons.forEach { $0.isEnabled = true }
        [applySizeButton, cancelButton, dimensionLinkButton, restoreLastButton, escapeCancelButton].forEach {
            $0.isEnabled = true
        }
        confirmButton.isEnabled = false
        widthField.isEditable = true
        heightField.isEditable = true
        updatePresetButtons()
        updateDimensionLink()
        updateSelectionUI()
    }

    func clearSelection() {
        stopSizeTransition()
        clearSizeFeedback()
        selectionRect = nil
        selectionBeforeCreation = nil
        pendingSizeField = nil
        dragOperation = nil
        updateSelectionUI()
        needsLayout = true
        needsDisplay = true
    }

    func confirmCurrentSelection() {
        guard dragOperation == nil else { return }
        confirmSelection(nil)
    }

    @discardableResult
    func setInitialSelection(normalizedRect: NormalizedRect) -> NormalizedRect? {
        let clamped = normalizedRect.constrained()
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let rawRect = CGRect(
            x: bounds.width * clamped.x,
            y: bounds.height * (1 - clamped.y - clamped.height),
            width: bounds.width * clamped.width,
            height: bounds.height * clamped.height
        ).integral.intersection(bounds)
        guard rawRect.width >= 24, rawRect.height >= 24 else { return nil }
        return applySeededSelection(rawRect)
    }

    @discardableResult
    func setDefaultSelection() -> NormalizedRect? {
        guard bounds.width >= 48, bounds.height >= 48 else { return nil }
        let usable = usableSelectionBounds
        let aspect: CGFloat = 16 / 9
        var width = usable.width * 0.62
        var height = width / aspect
        if height > usable.height * 0.68 {
            height = usable.height * 0.68
            width = height * aspect
        }
        let rect = CGRect(
            x: usable.midX - width / 2,
            y: usable.midY - height / 2,
            width: width,
            height: height
        ).integral.intersection(bounds)
        guard rect.width >= 24, rect.height >= 24 else { return nil }
        return applySeededSelection(rect)
    }

    private func applySeededSelection(_ rect: CGRect) -> NormalizedRect? {
        stopSizeTransition()
        dragOperation = nil
        selectedPreset = .free
        dimensionLinkEnabled = false
        lockedAspectRatio = nil
        selectionRect = rect
        updatePresetButtons()
        updateDimensionLink()
        updateSelectionUI()
        layoutSubtreeIfNeeded()
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        return NormalizedRect(
            x: rect.minX / bounds.width,
            y: 1 - rect.maxY / bounds.height,
            width: rect.width / bounds.width,
            height: rect.height / bounds.height
        ).constrained()
    }

    enum AspectPreset: Int, CaseIterable {
        case free
        case landscape16x9
        case landscape4x3
        case square
        case portrait9x16

        var title: String {
            switch self {
            case .free: "自由"
            case .landscape16x9: "16:9"
            case .landscape4x3: "4:3"
            case .square: "1:1"
            case .portrait9x16: "9:16"
            }
        }

        var symbolName: String {
            switch self {
            case .free: "viewfinder"
            case .landscape16x9: "rectangle"
            case .landscape4x3: "rectangle.inset.filled"
            case .square: "square"
            case .portrait9x16: "rectangle.portrait"
            }
        }

        var ratio: CGFloat? {
            switch self {
            case .free: nil
            case .landscape16x9: 16 / 9
            case .landscape4x3: 4 / 3
            case .square: 1
            case .portrait9x16: 9 / 16
            }
        }
    }

    private enum DragOperation {
        case create(anchor: CGPoint)
        case move(offset: CGPoint)
        case resize(handle: CaptureAreaResizeHandle, original: CGRect)
    }

    let controlCard = NSView()
    private let presetSelection = AreaPresetSelectionView()
    let escapeHintCard = NSView()
    private let escapeHintContent = EscapeHintContentView()
    private lazy var escapeCancelButton = AreaEscapeCancelButton(
        target: self,
        action: #selector(cancelSelection(_:))
    )
    private let escapeHintDivider = NSView()
    private lazy var restoreLastButton: AreaActionButton = {
        let button = AreaActionButton(
            title: "恢复上次",
            primary: false,
            target: self,
            action: #selector(restoreLastSelectionClicked(_:))
        )
        button.setAccessibilityIdentifier("capture.area.restore-last")
        button.setAccessibilityHelp(appLocalized("点击或按 R 恢复上次录制区域"))
        return button
    }()
    let sizeFeedbackCard = NSView()
    let sizeFeedbackLabel = NSTextField(labelWithString: "")
    var sizeFeedbackMessage: String?
    var sizeFeedbackClearWork: DispatchWorkItem?
    private let controlDividers = (0..<3).map { _ in NSView() }
    private let widthCaption = NSTextField(labelWithString: appLocalized("宽"))
    private let heightCaption = NSTextField(labelWithString: appLocalized("高"))
    /// Width and height read as one value inside a single pill.
    let sizeWell = NSView()
    let widthField = VerticallyCenteredTextField()
    let heightField = VerticallyCenteredTextField()
    private lazy var dimensionLinkButton = AreaDimensionLinkButton(
        target: self,
        action: #selector(toggleDimensionLink(_:))
    )
    private lazy var applySizeButton = AreaActionButton(
        title: "应用尺寸",
        primary: false,
        plain: true,
        target: self,
        action: #selector(applyManualSize(_:))
    )
    private lazy var cancelButton = AreaActionButton(
        title: "取消",
        primary: false,
        target: self,
        action: #selector(cancelSelection(_:))
    )
    private lazy var confirmButton = AreaActionButton(
        title: "区域录制按钮",
        primary: true,
        target: self,
        action: #selector(confirmSelection(_:))
    )
    private lazy var presetButtons: [AreaPresetButton] = AspectPreset.allCases.map { preset in
        let button = AreaPresetButton(title: preset.title, symbolName: preset.symbolName)
        button.tag = preset.rawValue
        button.target = self
        button.action = #selector(changeAspectPreset(_:))
        return button
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() {
        super.resetCursorRects()
        cursorFeedback.refresh()
    }

    private lazy var cursorFeedback = CaptureAreaCursorFeedback(view: self) { [weak self] point in
        self?.cursor(at: point) ?? .arrow
    }

    private func hitRegion(at point: CGPoint) -> CaptureAreaHitRegion {
        CaptureAreaHitRegion.resolve(point: point, selection: visibleSelectionRect,
            controls: controlCard.isHidden ? nil : controlCardTransition.visibleFrame(of: controlCard),
            radius: 16 * interfaceScale)
    }

    private func cursor(at point: CGPoint) -> NSCursor {
        guard acceptsSelectionInput else { return .arrow }
        switch dragOperation {
        case .move: return .closedHand
        case .resize(let handle, _): return handle.cursor
        case .create: return .crosshair
        case nil: break
        }
        guard bounds.contains(point) else { return .arrow }
        if !escapeHintCard.isHidden {
            if escapeCancelButton.convert(escapeCancelButton.bounds, to: self).contains(point) {
                return .arrow
            }
            if !restoreLastButton.isHidden,
               restoreLastButton.convert(restoreLastButton.bounds, to: self).contains(point) {
                return .arrow
            }
        }
        switch hitRegion(at: point) {
        case .create: return .crosshair
        case .move: return .openHand
        case .resize(let handle): return handle.cursor
        case .controls:
            return [widthField, heightField].contains(where: {
                $0.convert($0.bounds, to: self).contains(point)
            }) ? .iBeam : .arrow
        }
    }

    var selectedPreset: AspectPreset = .free
    var dimensionLinkEnabled = false
    var lockedAspectRatio: CGFloat?
    private var selectionBeforeCreation: CGRect?
    var pendingSizeField: NSTextField?
    var isApplyingManualSize = false
    private var dragOperation: DragOperation?
    var selectionRect: CGRect?
    private var rememberedNormalizedRect: NormalizedRect?
    private var rememberedPixelSize: CGSize?
    private var presentedSelectionRect: CGRect?
    private var presentedControlCardFrame: CGRect?
    private let sizeTransition = CaptureAreaSelectionMotion()
    private var visibleSelectionRect: CGRect? { presentedSelectionRect ?? selectionRect }
    private var acceptsSelectionInput = true
    private var recordingHighlight = false
    let controlCardTransition = CaptureSelectionCardTransition()
    private var languageBinding: AppLanguageBinding?

    var hasValidSelection: Bool {
        selectionRect.map { $0.width >= 24 && $0.height >= 24 } ?? false
    }

    private var isCreatingSelection: Bool {
        guard let dragOperation else { return false }
        if case .create = dragOperation { return true }
        return false
    }

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureControls()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureControls()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        cursorFeedback.updateTracking()
        refreshControlAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshControlAppearance()
    }

    private func refreshControlAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for card in [controlCard, escapeHintCard, sizeFeedbackCard] {
                card.layer?.backgroundColor = captureSelectionSurfaceNSColor.cgColor
                card.layer?.borderColor = card === sizeFeedbackCard
                    ? NSColor.systemRed.withAlphaComponent(0.55).cgColor
                    : captureSelectionInkNSColor.withAlphaComponent(0.12).cgColor
                card.layer?.shadowOpacity = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.36 : 0.16
            }
            sizeWell.layer?.backgroundColor = RecorderStyle.chromeNSColor.withAlphaComponent(0.09).cgColor
            sizeWell.layer?.borderWidth = sizeFeedbackMessage == nil ? 0 : max(1, controlCardScale * 1.2)
            sizeWell.layer?.borderColor = sizeFeedbackMessage == nil
                ? nil : NSColor.systemRed.withAlphaComponent(0.75).cgColor
            sizeFeedbackLabel.textColor = NSColor(cgColor: captureSelectionInkNSColor.cgColor) ?? .white
            for divider in controlDividers + [escapeHintDivider] {
                divider.layer?.backgroundColor = captureSelectionInkNSColor.withAlphaComponent(0.08).cgColor
            }
            let ink = NSColor(cgColor: captureSelectionInkNSColor.cgColor)!
            for caption in [widthCaption, heightCaption] {
                caption.textColor = ink.withAlphaComponent(0.65)
            }
            for field in [widthField, heightField] {
                field.textColor = ink
                field.layer?.borderColor = captureSelectionInkNSColor.withAlphaComponent(0.08).cgColor
            }
            CATransaction.commit()
        }
        needsDisplay = true
    }

    private func configureControls() {
        wantsLayer = true

        [controlCard, escapeHintCard, sizeFeedbackCard].forEach { card in
            card.appearance = nil
            card.wantsLayer = true
            card.layer?.cornerRadius = 18
            card.layer?.backgroundColor = captureSelectionSurfaceNSColor.cgColor
            card.layer?.borderWidth = 1
            card.layer?.borderColor = card === sizeFeedbackCard
                ? NSColor.systemRed.withAlphaComponent(0.55).cgColor
                : captureSelectionInkNSColor.withAlphaComponent(0.12).cgColor
            card.layer?.shadowColor = NSColor.black.cgColor
            card.layer?.shadowOpacity = 0.36
            card.layer?.shadowRadius = 26
            card.layer?.shadowOffset = CGSize(width: 0, height: -12)
            addSubview(card)
        }
        sizeFeedbackCard.isHidden = true
        sizeFeedbackCard.alphaValue = 0
        sizeFeedbackCard.setAccessibilityElement(true)
        sizeFeedbackCard.setAccessibilityRole(.staticText)
        sizeFeedbackCard.setAccessibilityIdentifier("capture.area.size-feedback")
        sizeFeedbackLabel.alignment = .center
        sizeFeedbackLabel.maximumNumberOfLines = 1
        sizeFeedbackLabel.lineBreakMode = .byTruncatingTail
        sizeFeedbackLabel.drawsBackground = false
        sizeFeedbackLabel.backgroundColor = .clear
        sizeFeedbackLabel.textColor = captureSelectionInkNSColor
        sizeFeedbackCard.addSubview(sizeFeedbackLabel)
        sizeWell.wantsLayer = true
        sizeWell.layer?.backgroundColor = RecorderStyle.chromeNSColor.withAlphaComponent(0.09).cgColor
        sizeWell.layer?.cornerCurve = .circular
        controlCard.addSubview(sizeWell)
        controlCard.addSubview(presetSelection)

        // The first screen is only the dimmed desktop and its central hint.
        // The toolbar becomes available after the user draws a valid region.
        controlCard.isHidden = true
        controlCard.alphaValue = 0
        controlDividers.forEach { divider in
            divider.wantsLayer = true
            divider.layer?.backgroundColor = captureSelectionInkNSColor.withAlphaComponent(0.08).cgColor
            controlCard.addSubview(divider)
        }

        presetButtons.forEach(controlCard.addSubview)
        updatePresetButtons()

        [widthCaption, heightCaption].forEach { caption in
            caption.font = .systemFont(ofSize: 11.5, weight: .medium)
            caption.textColor = captureSelectionInkNSColor.withAlphaComponent(0.65)
            caption.alignment = .center
            caption.drawsBackground = false
            caption.backgroundColor = .clear
            controlCard.addSubview(caption)
        }

        [widthField, heightField].forEach { field in
            field.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
            field.alignment = .center
            field.textColor = captureSelectionInkNSColor
            field.backgroundColor = .clear
            field.isBezeled = false
            field.drawsBackground = false
            field.wantsLayer = true
            field.layer?.cornerRadius = 8
            field.layer?.borderWidth = 1
            field.layer?.borderColor = captureSelectionInkNSColor.withAlphaComponent(0.08).cgColor
            field.focusRingType = .none
            field.delegate = self
            field.target = self
            field.action = #selector(applyManualSize(_:))
            controlCard.addSubview(field)
        }
        widthField.placeholderString = appLocalized("宽度")
        heightField.placeholderString = appLocalized("高度")
        widthField.setAccessibilityLabel(appLocalized("录制区域宽度（像素）"))
        heightField.setAccessibilityLabel(appLocalized("录制区域高度（像素）"))

        controlCard.addSubview(dimensionLinkButton)
        updateDimensionLink()

        confirmButton.keyEquivalent = "\r"
        confirmButton.isEnabled = false
        cancelButton.setAccessibilityHelp(appLocalized("按 Esc 取消区域选择"))
        confirmButton.setAccessibilityHelp(appLocalized("按 Return 开始录制"))
        [applySizeButton, cancelButton, confirmButton].forEach(controlCard.addSubview)

        configureEscapeHint()
        languageBinding = AppLanguageBinding { [weak self] in self?.refreshLanguage() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenParametersDidChange(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
    }

    private func refreshLanguage() {
        widthCaption.stringValue = appLocalized("宽")
        heightCaption.stringValue = appLocalized("高")
        widthField.placeholderString = appLocalized("宽度")
        heightField.placeholderString = appLocalized("高度")
        widthField.setAccessibilityLabel(appLocalized("录制区域宽度（像素）"))
        heightField.setAccessibilityLabel(appLocalized("录制区域高度（像素）"))
        cancelButton.setAccessibilityHelp(appLocalized("按 Esc 取消区域选择"))
        confirmButton.setAccessibilityHelp(appLocalized("按 Return 开始录制"))
        presetButtons.forEach { $0.refreshLanguage() }
        [applySizeButton, cancelButton, confirmButton, restoreLastButton].forEach { $0.refreshLanguage() }
        escapeHintContent.refreshLanguage()
        escapeCancelButton.refreshLanguage()
        if let rememberedPixelSize {
            let tooltip = rememberedAreaTooltip(for: rememberedPixelSize)
            restoreLastButton.toolTip = tooltip
            restoreLastButton.setAccessibilityHelp(tooltip)
        } else {
            restoreLastButton.toolTip = nil
            restoreLastButton.setAccessibilityHelp(appLocalized("点击或按 R 恢复上次录制区域"))
        }
        dimensionLinkButton.refreshLanguage()
        refreshControlAppearance()
        needsLayout = true
        needsDisplay = true
    }

    private func configureEscapeHint() {
        escapeHintDivider.wantsLayer = true
        escapeHintDivider.layer?.backgroundColor = captureSelectionInkNSColor.withAlphaComponent(0.12).cgColor
        escapeHintCard.addSubview(escapeHintContent)
        escapeHintCard.addSubview(escapeCancelButton)
        escapeHintCard.addSubview(escapeHintDivider)
        escapeHintCard.addSubview(restoreLastButton)
        restoreLastButton.isHidden = true
        escapeHintDivider.isHidden = true
    }

    @objc private func restoreLastSelectionClicked(_ sender: Any?) {
        onRestoreRememberedSelection?()
    }

    func prepareForRetirement() {
        stopSizeTransition()
        clearSizeFeedback()
        acceptsSelectionInput = false
        onComplete = nil
        onSelectionChanged = nil
        onInteractionBegan = nil
        onRestoreRememberedSelection = nil
        dragOperation = nil
        cursorFeedback.refresh()
        controlCardTransition.stop()
        presetButtons.forEach { $0.isEnabled = false }
        [applySizeButton, cancelButton, confirmButton, dimensionLinkButton, restoreLastButton, escapeCancelButton].forEach {
            $0.isEnabled = false
        }
        widthField.isEditable = false
        heightField.isEditable = false
    }

    func beginRecordingHighlight(selection: NormalizedRect? = nil) -> Bool {
        if let selection {
            selectionRect = CGRect(
                x: bounds.width * selection.x,
                y: bounds.height * (1 - selection.y - selection.height),
                width: bounds.width * selection.width,
                height: bounds.height * selection.height
            ).integral
        }
        guard let selectionRect, selectionRect.width >= 24, selectionRect.height >= 24 else {
            return false
        }
        if !recordingHighlight {
            prepareForRetirement()
            recordingHighlight = true
            escapeHintCard.isHidden = true
            sizeFeedbackCard.isHidden = true
            if !controlCard.isHidden {
                controlCardTransition.show(controlCard, at: controlCard.frame)
                controlCardTransition.hide(controlCard)
            }
        }
        needsDisplay = true
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard acceptsSelectionInput else { return nil }
        let visibleFrame = controlCardTransition.visibleFrame(of: controlCard)
        if !controlCard.isHidden, visibleFrame.contains(point) {
            return controlCard.hitTest(CGPoint(
                x: point.x - visibleFrame.minX + controlCard.frame.minX,
                y: point.y - visibleFrame.minY + controlCard.frame.minY
            )) ?? self
        }
        if !escapeHintCard.isHidden, escapeHintCard.frame.contains(point) {
            let hintPoint = escapeHintCard.convert(point, from: self)
            if !escapeCancelButton.isHidden, escapeCancelButton.frame.contains(hintPoint) {
                return escapeCancelButton
            }
            if !restoreLastButton.isHidden, restoreLastButton.frame.contains(hintPoint) {
                return restoreLastButton
            }
        }
        // Hint text and its empty background remain part of the drawing canvas.
        return self
    }

    override func layout() {
        super.layout()
        guard !recordingHighlight else { return }
        layoutControlCard(scale: controlCardScale)
        layoutEscapeHint(scale: interfaceScale)
        layoutSizeFeedback(scale: controlCardScale)
    }

    @objc private func screenParametersDidChange(_ notification: Notification) {
        // A Dock move/resize must not leave a toolbar animation targeting the
        // old available area.
        stopSizeTransition()
    }

    func resetSelectionForDisplayResize(to newSize: CGSize) {
        guard newSize != bounds.size else { return }
        let hadDraft = selectionRect != nil || dragOperation != nil
        stopSizeTransition()
        selectionRect = nil
        selectionBeforeCreation = nil
        pendingSizeField = nil
        dragOperation = nil
        if hadDraft { onSelectionChanged?(nil) }
        updateSelectionUI()
        needsLayout = true
        needsDisplay = true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { stopSizeTransition() }
        super.viewWillMove(toWindow: newWindow)
    }

    /// Initial appearance and pointer drags follow the region immediately.
    /// Explicit size choices interpolate from the currently visible geometry.
    private func layoutControlCard(scale: CGFloat) {
        guard hasValidSelection, !isCreatingSelection, let selectionRect = visibleSelectionRect else {
            controlCardTransition.hide(controlCard, animated: false)
            controlCard.isHidden = true
            refreshControlHover()
            return
        }

        let target = presentedControlCardFrame ?? controlCardFrame(for: selectionRect, scale: scale)

        // One row on one surface: shapes, size, then the two actions. Nothing
        // is boxed or ruled off; the groups are told apart by spacing alone.
        let presetOrigins: [CGFloat] = [8, 58, 108, 158, 208]
        for (button, origin) in zip(presetButtons, presetOrigins) {
            button.frame = CGRect(
                x: origin * scale,
                y: 8 * scale,
                width: 48 * scale,
                height: 44 * scale
            )
            button.updateScale(scale)
        }
        presetSelection.frame = CGRect(origin: .zero, size: target.size)
        presetSelection.move(to: presetButtons[selectedPreset.rawValue].frame,
                             animated: !controlCard.isHidden)
        controlDividers.forEach { $0.isHidden = true }
        [widthCaption, heightCaption].forEach { $0.isHidden = true }
        // Typing a size and pressing Return applies it; no button is needed.
        applySizeButton.isHidden = true
        sizeWell.frame = CGRect(x: 268 * scale, y: 8 * scale, width: 172 * scale, height: 44 * scale)
        sizeWell.layer?.cornerRadius = sizeWell.bounds.height / 2
        widthField.frame = CGRect(x: 276 * scale, y: 14 * scale, width: 60 * scale, height: 32 * scale)
        dimensionLinkButton.frame = CGRect(x: 340 * scale, y: 16 * scale, width: 28 * scale, height: 28 * scale)
        heightField.frame = CGRect(x: 372 * scale, y: 14 * scale, width: 60 * scale, height: 32 * scale)
        cancelButton.frame = CGRect(x: 452 * scale, y: 8 * scale, width: 62 * scale, height: 44 * scale)
        confirmButton.frame = CGRect(x: 522 * scale, y: 8 * scale, width: 78 * scale, height: 44 * scale)

        controlCard.layer?.cornerRadius = 30 * scale
        controlCard.layer?.cornerCurve = .circular
        controlCard.layer?.borderWidth = scale
        controlCard.layer?.shadowRadius = 22 * scale
        controlCard.layer?.shadowOffset = CGSize(width: 0, height: -10 * scale)
        widthCaption.font = .systemFont(ofSize: 11.5 * scale, weight: .medium)
        heightCaption.font = .systemFont(ofSize: 11.5 * scale, weight: .medium)
        widthField.font = .monospacedDigitSystemFont(ofSize: 13 * scale, weight: .semibold)
        heightField.font = .monospacedDigitSystemFont(ofSize: 13 * scale, weight: .semibold)
        widthField.layer?.cornerRadius = 8 * scale
        heightField.layer?.cornerRadius = 8 * scale
        widthField.layer?.borderWidth = 0
        heightField.layer?.borderWidth = 0
        [applySizeButton, cancelButton, confirmButton].forEach {
            $0.updateScale(scale)
        }
        dimensionLinkButton.updateScale(scale)
        controlCardTransition.show(controlCard, at: target)
        refreshControlHover()
        window?.invalidateCursorRects(for: self)
    }

    private func controlCardFrame(for rect: CGRect, scale: CGFloat) -> CGRect {
        CaptureAreaSelectionLayout.toolbarFrame(
            for: rect, in: controlsAvailableBounds, scale: scale
        )
    }

    func refreshControlHover() {
        for case let button as CaptureSelectionNativeButton in controlCard.subviews {
            button.refreshCapturePointerState()
        }
    }

    func stopSizeTransition(adoptingVisibleSelection: Bool = false) {
        sizeTransition.stop()
        if adoptingVisibleSelection, let presentedSelectionRect {
            selectionRect = presentedSelectionRect.integral
        }
        presentedSelectionRect = nil
        presentedControlCardFrame = nil
        needsLayout = true
        needsDisplay = true
    }

    func transitionSelection(to target: CGRect, updateFields: Bool = true) {
        let start = visibleSelectionRect
        let cardStart = controlCard.frame
        stopSizeTransition()
        // The confirmed model always contains the final region. Intermediate
        // animation frames must never become the recorded crop on Return.
        selectionRect = target
        updateSelectionUI(updateFields: updateFields)
        guard let start, start != target, !controlCard.isHidden,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let window else {
            layoutSubtreeIfNeeded()
            return
        }
        let cardTarget = controlCardFrame(for: target, scale: controlCardScale)
        sizeTransition.start(in: window) { [weak self] progress in
            guard let self else { return }
            func interpolate(_ from: CGRect, _ to: CGRect) -> CGRect {
                CGRect(x: from.minX + (to.minX - from.minX) * progress,
                       y: from.minY + (to.minY - from.minY) * progress,
                       width: from.width + (to.width - from.width) * progress,
                       height: from.height + (to.height - from.height) * progress)
            }
            self.presentedSelectionRect = progress < 1 ? interpolate(start, target) : nil
            self.presentedControlCardFrame = progress < 1 ? interpolate(cardStart, cardTarget) : nil
            self.needsLayout = true
            self.needsDisplay = true
            self.layoutSubtreeIfNeeded()
        }
    }

    private func layoutEscapeHint(scale: CGFloat) {
        let ready = hasValidSelection && dragOperation == nil
        escapeHintContent.showsStartShortcut = ready
        // 已有选框且控制条可见时不再叠放中央/顶部引导条，保持画面干净。
        escapeHintCard.isHidden = dragOperation != nil || !pointerHintVisible || (ready && !controlCard.isHidden)
        guard !escapeHintCard.isHidden else { return }

        let showsRestore = !ready && rememberedPixelSize != nil && onRestoreRememberedSelection != nil
        escapeHintContent.interfaceScale = scale
        escapeCancelButton.interfaceScale = scale
        let contentWidth = escapeHintContent.preferredWidth(for: scale)
        let cancelWidth = escapeCancelButton.preferredWidth(for: scale)
        let cancelHeight = 28 * scale
        let hintHeight: CGFloat = 44 * scale
        let available = controlsAvailableBounds

        if showsRestore {
            restoreLastButton.isHidden = false
            escapeHintDivider.isHidden = false
            restoreLastButton.updateScale(scale)
            let buttonLabelSize = NSAttributedString(
                string: appLocalized("恢复上次"),
                attributes: [.font: NSFont.systemFont(ofSize: 13 * scale, weight: .semibold)]
            ).size()
            let buttonWidth = ceil(buttonLabelSize.width + 26 * scale)
            let buttonHeight = 30 * scale
            let dividerWidth = max(1, scale)
            let dividerLeftGap = 4 * scale
            let dividerRightGap = 8 * scale
            let trailingGap = 8 * scale
            let fixedTrailing = cancelWidth + dividerLeftGap + dividerWidth + dividerRightGap + buttonWidth + trailingGap
            let totalWidth = min(contentWidth + fixedTrailing, available.width - 16 * scale)
            let hintFrame = CGRect(
                x: available.midX - totalWidth / 2,
                y: available.midY - hintHeight / 2,
                width: totalWidth,
                height: hintHeight
            )
            escapeHintCard.frame = hintFrame
            escapeHintCard.layer?.cornerRadius = hintHeight / 2
            escapeHintCard.layer?.cornerCurve = .continuous
            let clampedContentWidth = max(0, totalWidth - fixedTrailing)
            escapeHintContent.frame = CGRect(x: 0, y: 0, width: clampedContentWidth, height: hintHeight)
            escapeCancelButton.frame = CGRect(
                x: clampedContentWidth,
                y: floor((hintHeight - cancelHeight) / 2),
                width: cancelWidth,
                height: cancelHeight
            )
            escapeHintDivider.frame = CGRect(
                x: escapeCancelButton.frame.maxX + dividerLeftGap,
                y: floor((hintHeight - 16 * scale) / 2),
                width: dividerWidth,
                height: 16 * scale
            )
            restoreLastButton.frame = CGRect(
                x: escapeHintDivider.frame.maxX + dividerRightGap,
                y: floor((hintHeight - buttonHeight) / 2),
                width: buttonWidth,
                height: buttonHeight
            )
        } else {
            restoreLastButton.isHidden = true
            escapeHintDivider.isHidden = true
            let trailingPad = 11 * scale
            let totalWidth = min(contentWidth + cancelWidth + trailingPad, available.width - 16 * scale)
            let hintFrame = CGRect(
                x: available.midX - totalWidth / 2,
                y: available.midY - hintHeight / 2,
                width: totalWidth,
                height: hintHeight
            )
            escapeHintCard.frame = hintFrame
            escapeHintCard.layer?.cornerRadius = hintHeight / 2
            escapeHintCard.layer?.cornerCurve = .continuous
            let clampedContentWidth = max(0, totalWidth - cancelWidth - trailingPad)
            escapeHintContent.frame = CGRect(x: 0, y: 0, width: clampedContentWidth, height: hintHeight)
            escapeCancelButton.frame = CGRect(
                x: clampedContentWidth,
                y: floor((hintHeight - cancelHeight) / 2),
                width: cancelWidth,
                height: cancelHeight
            )
        }
        window?.invalidateCursorRects(for: self)
    }

    override func mouseDown(with event: NSEvent) {
        guard acceptsSelectionInput else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard controlCard.isHidden || !controlCardTransition.visibleFrame(of: controlCard).contains(point) else {
            let cardPoint = convert(point, to: controlCard)
            let insideSizeInput = [widthField, heightField].contains { $0.frame.contains(cardPoint) }
            if !insideSizeInput {
                let hadActiveField = activeSizeFieldEditor() != nil
                window?.makeKey()
                window?.makeFirstResponder(self)
                if !hadActiveField, pendingSizeField != nil || changedSizeFieldFromSelection() != nil {
                    _ = commitPendingSizeInput(force: true)
                }
            }
            return
        }

        let previousSelection = selectionRect
        let hadActiveField = activeSizeFieldEditor() != nil
        window?.makeKey()
        window?.makeFirstResponder(self)
        if !hadActiveField, pendingSizeField != nil || changedSizeFieldFromSelection() != nil {
            _ = commitPendingSizeInput(force: true)
        }
        let didCommitManualSize = selectionRect != previousSelection
        onInteractionBegan?()
        stopSizeTransition(adoptingVisibleSelection: !didCommitManualSize)

        switch hitRegion(at: point) {
        case .resize(let handle):
            guard let selectionRect else { return }
            dragOperation = .resize(handle: handle, original: selectionRect)
        case .move:
            guard let selectionRect else { return }
            dragOperation = .move(offset: CGPoint(
                x: point.x - selectionRect.minX,
                y: point.y - selectionRect.minY
            ))
        case .create:
            selectionBeforeCreation = selectionRect
            dragOperation = .create(anchor: point)
        case .controls: return
        }
        updateSelectionUI()
        layoutSubtreeIfNeeded()
        cursorFeedback.refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        guard acceptsSelectionInput, let dragOperation else { return }
        let point = convert(event.locationInWindow, from: nil)
        switch dragOperation {
        case .create(let anchor):
            let candidate = selectionRect(from: anchor, to: point,
                constrainedAspect: selectedAspectRatio)
            selectionRect = candidate.width >= 24 && candidate.height >= 24
                ? candidate : selectionBeforeCreation
        case .move(let offset):
            guard let selectionRect else { return }
            let origin = CGPoint(
                x: min(max(point.x - offset.x, bounds.minX), bounds.maxX - selectionRect.width),
                y: min(max(point.y - offset.y, bounds.minY), bounds.maxY - selectionRect.height)
            )
            self.selectionRect = CGRect(origin: origin, size: selectionRect.size)
        case .resize(let handle, let original):
            selectionRect = resizedRect(original, handle: handle, to: point)
        }
        updateSelectionUI()
        layoutSubtreeIfNeeded()
        cursorFeedback.refresh()
    }

    override func mouseUp(with event: NSEvent) {
        guard acceptsSelectionInput else { return }
        defer {
            cursorFeedback.refresh(allowOutside: true)
            selectionBeforeCreation = nil
        }
        dragOperation = nil
        guard let rect = selectionRect, rect.width >= 24, rect.height >= 24 else {
            selectionRect = nil
            onSelectionChanged?(nil)
            updateSelectionUI()
            layoutSubtreeIfNeeded()
            NSSound.beep()
            showSizeFeedback(appLocalized("选区太小，至少需要 24×24"), shakeTarget: nil)
            return
        }
        clearSizeFeedback()
        updateSelectionUI()
        layoutSubtreeIfNeeded()
        guard bounds.width > 0, bounds.height > 0 else { return }
        onSelectionChanged?(NormalizedRect(
            x: rect.minX / bounds.width,
            y: 1 - rect.maxY / bounds.height,
            width: rect.width / bounds.width,
            height: rect.height / bounds.height
        ))
    }

    override func keyDown(with event: NSEvent) {
        guard acceptsSelectionInput else { return }
        let cleanModifiers = event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        if event.keyCode == 53 {
            onComplete?(nil)
        } else if event.keyCode == 36 {
            confirmSelection(nil)
        } else if !hasValidSelection, dragOperation == nil, cleanModifiers,
                  onRestoreRememberedSelection != nil,
                  (event.keyCode == 15 || (event.keyCode == 49 && !event.isARepeat)) {
            onRestoreRememberedSelection?()
        } else if hasValidSelection, dragOperation == nil, cleanModifiers,
                  !(window?.firstResponder is NSTextView),
                  (event.keyCode == 51 || event.keyCode == 117) {
            clearSelection()
            onSelectionChanged?(nil)
        } else if event.keyCode == 49, !event.isARepeat,
                  cleanModifiers,
                  window?.firstResponder === self, hasValidSelection, dragOperation == nil {
            // Only the drawing canvas owns this shortcut. Space in a size
            // field or a focused native button retains its normal behavior.
            confirmSelection(nil)
        } else {
            super.keyDown(with: event)
        }
    }

    func updatePresetButtons() {
        presetButtons.forEach { button in
            button.setSelected(button.tag == selectedPreset.rawValue)
        }
    }

    func updateDimensionLink() {
        dimensionLinkButton.setLinked(dimensionLinkEnabled)
        dimensionLinkButton.toolTip = appLocalized(dimensionLinkEnabled ? "宽高比例已锁定" : "宽高比例未锁定")
    }

    private func updateSelectionUI(updateFields: Bool = true) {
        if updateFields && pendingSizeField == nil && activeSizeFieldEditor() == nil {
            if let selectionRect {
                let scale = max(window?.backingScaleFactor ?? 1, 1)
                widthField.stringValue = String(Int((selectionRect.width * scale).rounded()))
                heightField.stringValue = String(Int((selectionRect.height * scale).rounded()))
            } else {
                widthField.stringValue = ""
                heightField.stringValue = ""
            }
        }

        confirmButton.isEnabled = selectionRect.map {
            $0.width >= 24 && $0.height >= 24
        } ?? false
        confirmButton.alphaValue = confirmButton.isEnabled ? 1 : 0.46
        // Visibility is derived in one place. A new drag keeps the controls
        // hidden; moving/resizing a settled region updates their anchor now.
        needsLayout = true
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if recordingHighlight {
            drawRecordingHighlight(in: context)
            return
        }
        context.setFillColor(NSColor.black.withAlphaComponent(CaptureSelectionStyle.dimmingAlpha).cgColor)
        context.fill(bounds)

        guard let selectionRect = visibleSelectionRect else {
            if let ghost = rememberedRectOnBounds() {
                let scale = interfaceScale
                context.saveGState()
                context.setStrokeColor(NSColor.white.withAlphaComponent(0.22).cgColor)
                context.setLineWidth(1.0 * scale)
                context.setLineDash(phase: 0, lengths: [6 * scale, 4 * scale])
                context.stroke(ghost.insetBy(dx: 0.5 * scale, dy: 0.5 * scale))
                context.restoreGState()
            }
            return
        }
        context.clear(selectionRect)
        // WindowServer 会把完全透明的像素排除出窗口鼠标命中区域。
        // 选择态保留近乎透明的底层，确保内部拖动交给选框而不是下层应用。
        context.setFillColor(NSColor.black.withAlphaComponent(0.01).cgColor)
        context.fill(selectionRect)

        let scale = interfaceScale
        let lineWidth = CaptureSelectionStyle.selectionBorderWidth * scale
        let borderRect = selectionRect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        context.saveGState()
        context.setShadow(
            offset: .zero,
            blur: CaptureSelectionStyle.borderShadowRadius * scale,
            color: CaptureSelectionStyle.borderShadowNSColor.cgColor
        )
        context.setStrokeColor(CaptureSelectionStyle.selectionBorderNSColor.cgColor)
        context.setLineWidth(lineWidth)
        context.stroke(borderRect)
        context.restoreGState()

        for handle in CaptureAreaResizeHandle.allCases {
            let point = handle.point(in: selectionRect)
            context.saveGState()
            context.setShadow(
                offset: .zero,
                blur: 2.5 * scale,
                color: CaptureSelectionStyle.borderShadowNSColor.cgColor
            )
            context.setFillColor(CaptureSelectionStyle.selectionBorderNSColor.cgColor)
            context.fillEllipse(in: CGRect(
                x: point.x - 6.5 * scale,
                y: point.y - 6.5 * scale,
                width: 13 * scale,
                height: 13 * scale
            ))
            context.restoreGState()
            context.setFillColor(NSColor.white.cgColor)
            context.fillEllipse(in: CGRect(
                x: point.x - 4 * scale,
                y: point.y - 4 * scale,
                width: 8 * scale,
                height: 8 * scale
            ))
        }

        let backingScale = max(window?.backingScaleFactor ?? 1, 1)
        let targetRect = self.selectionRect ?? selectionRect
        let sizeText = "\(Int((targetRect.width * backingScale).rounded())) × "
            + "\(Int((targetRect.height * backingScale).rounded()))"
        let string = NSAttributedString(
            string: sizeText,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5 * scale, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
        )
        let textSize = string.size()
        guard let badge = CaptureAreaSelectionLayout.sizeBadgeFrame(
            for: selectionRect, size: CGSize(width: textSize.width + 28 * scale, height: 32 * scale),
            in: controlsAvailableBounds, controls: controlCard.isHidden ? nil : controlCard.frame,
            scale: scale) else { return }
        NSColor.black.withAlphaComponent(0.78).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 9 * scale, yRadius: 9 * scale).fill()
        string.draw(at: CGPoint(
            x: badge.midX - textSize.width / 2,
            y: badge.midY - textSize.height / 2
        ))
    }

    private func drawRecordingHighlight(in context: CGContext) {
        CaptureSelectionStyle.drawRecordingOverlay(
            in: bounds,
            targetRect: selectionRect,
            context: context
        )
    }

    private func rememberedRectOnBounds() -> CGRect? {
        guard let rememberedNormalizedRect, bounds.width > 0, bounds.height > 0 else { return nil }
        let clamped = rememberedNormalizedRect.constrained()
        let rect = CGRect(
            x: bounds.width * clamped.x,
            y: bounds.height * (1 - clamped.y - clamped.height),
            width: bounds.width * clamped.width,
            height: bounds.height * clamped.height
        ).integral.intersection(bounds)
        return rect.width >= 24 && rect.height >= 24 ? rect : nil
    }

    // Compact only the toolbar; region geometry and drag handles retain their
    // existing screen scale, independent of the toolbar's visual size.
    var controlCardScale: CGFloat {
        CaptureAreaSelectionLayout.scale(
            in: controlsAvailableBounds, preferred: min(0.85, interfaceScale)
        )
    }

    var controlsAvailableBounds: CGRect {
        guard let window, let screen = window.screen else { return bounds }
        // NSScreen is global bottom-left geometry; convert through the actual
        // window so secondary/negative-origin screens share the same rule.
        let local = convert(window.convertFromScreen(screen.visibleFrame), from: nil)
            .intersection(bounds)
        return local.isEmpty || local.isNull ? bounds : local
    }

    var interfaceScale: CGFloat {
        min(1, max(0.1, min((bounds.width - 24) / 830, (bounds.height - 24) / 76)))
    }
}
