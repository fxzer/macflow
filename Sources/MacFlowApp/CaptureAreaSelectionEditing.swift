import AppKit
import RecorderCore

extension CaptureAreaSelectionView {
    @objc func changeAspectPreset(_ sender: AreaPresetButton) {
        guard let preset = AspectPreset(rawValue: sender.tag) else { return }
        guard preset != selectedPreset else {
            if preset == .free {
                dimensionLinkEnabled = false
                lockedAspectRatio = nil
                updateDimensionLink()
            }
            refreshControlHover()
            return
        }
        selectedPreset = preset
        dimensionLinkEnabled = preset.ratio != nil
        lockedAspectRatio = preset.ratio
        updatePresetButtons()
        updateDimensionLink()
        if let aspect = preset.ratio {
            // 已有选区时保持其中心只改比例，避免整个选区跳走；
            // 还没有选区时按可用区域中心生成一个。
            let target = selectionRect.map { existing in
                aspectRect(aspect, preservingCenter: existing)
            } ?? centeredSelectionRect(aspect: aspect)
            transitionSelection(to: target)
        } else {
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
    }

    /// Rebuilds the selection at the requested aspect ratio while keeping the
    /// current selection's center fixed (area preserved, then clamped to the
    /// screen bounds). Clamping uses the full bounds — not the "usable" area,
    /// which depends on the toolbar position that itself follows the selection.
    func aspectRect(_ aspect: CGFloat, preservingCenter selection: CGRect) -> CGRect {
        let center = CGPoint(x: selection.midX, y: selection.midY)
        var width = sqrt(selection.width * selection.height * aspect)
        var height = width / aspect
        let maxWidth = bounds.width - 16
        let maxHeight = bounds.height - 16
        if width > maxWidth {
            width = maxWidth
            height = width / aspect
        }
        if height > maxHeight {
            height = maxHeight
            width = height * aspect
        }
        return CGRect(
            x: min(max(center.x - width / 2, bounds.minX + 8), bounds.maxX - width - 8),
            y: min(max(center.y - height / 2, bounds.minY + 8), bounds.maxY - height - 8),
            width: width,
            height: height
        ).integral
    }

    @objc func toggleDimensionLink(_ sender: Any?) {
        if dimensionLinkEnabled {
            dimensionLinkEnabled = false
            lockedAspectRatio = nil
        } else if let rect = selectionRect, rect.width >= 24, rect.height >= 24 {
            dimensionLinkEnabled = true
            lockedAspectRatio = rect.width / rect.height
        }
        updateDimensionLink()
    }

    func controlTextDidChange(_ notification: Notification) {
        pendingSizeField = notification.object as? NSTextField
        clearSizeFeedback()
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        if let field = notification.object as? NSTextField { pendingSizeField = field }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard !isApplyingManualSize else { return }
        guard pendingSizeField != nil || changedSizeFieldFromSelection() != nil else { return }
        _ = commitPendingSizeInput()
    }

    /// 当前正在编辑（有 field editor）的尺寸输入框。
    func activeSizeFieldEditor() -> NSTextField? {
        [widthField, heightField].first(where: { $0.currentEditor() != nil })
    }

    /// 输入框文本与当前选区尺寸不一致时返回对应输入框。
    func changedSizeFieldFromSelection() -> NSTextField? {
        guard let rect = selectionRect else { return nil }
        let scale = max(window?.backingScaleFactor ?? 1, 1)
        let expectedWidth = String(Int((rect.width * scale).rounded()))
        let expectedHeight = String(Int((rect.height * scale).rounded()))
        let widthText = (widthField.currentEditor()?.string ?? widthField.stringValue)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let heightText = (heightField.currentEditor()?.string ?? heightField.stringValue)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if heightText != expectedHeight { return heightField }
        if widthText != expectedWidth { return widthField }
        return nil
    }

    var hasPendingOrModifiedSizeInput: Bool {
        pendingSizeField != nil || activeSizeFieldEditor() != nil || changedSizeFieldFromSelection() != nil
    }

    @objc func applyManualSize(_ sender: Any?) {
        if let field = sender as? NSTextField { pendingSizeField = field }
        _ = commitPendingSizeInput(force: true)
    }

    @discardableResult
    func commitPendingSizeInput(force: Bool = false) -> Bool {
        guard !isApplyingManualSize else { return true }
        let editedField = pendingSizeField ?? activeSizeFieldEditor() ?? changedSizeFieldFromSelection()
        guard force || editedField != nil else { return true }
        isApplyingManualSize = true
        defer { isApplyingManualSize = false }
        let widthText = (widthField.currentEditor()?.string ?? widthField.stringValue)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let heightText = (heightField.currentEditor()?.string ?? heightField.stringValue)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let typedWidth = Int(widthText), let typedHeight = Int(heightText),
              typedWidth >= 64, typedHeight >= 64 else {
            NSSound.beep()
            showSizeFeedback(appLocalized("尺寸需不少于 64×64 像素"), shakeTarget: sizeWell)
            return false
        }
        var pixelWidth = typedWidth
        var pixelHeight = typedHeight
        if let aspect = selectedAspectRatio {
            if editedField === heightField {
                pixelWidth = max(Int((CGFloat(pixelHeight) * aspect).rounded()), 64)
            } else {
                pixelHeight = max(Int((CGFloat(pixelWidth) / aspect).rounded()), 64)
            }
        } else {
            selectedPreset = .free
            updatePresetButtons()
        }
        pixelWidth = max(pixelWidth / 2 * 2, 64)
        pixelHeight = max(pixelHeight / 2 * 2, 64)
        let scale = max(window?.backingScaleFactor ?? 1, 1)
        let size = CGSize(width: CGFloat(pixelWidth) / scale, height: CGFloat(pixelHeight) / scale)
        guard size.width <= bounds.width, size.height <= bounds.height else {
            NSSound.beep()
            let maxWidth = Int((bounds.width * scale).rounded(.down))
            let maxHeight = Int((bounds.height * scale).rounded(.down))
            showSizeFeedback(
                String(format: appLocalized("超出屏幕，最大 %d×%d"), maxWidth, maxHeight),
                shakeTarget: sizeWell
            )
            return false
        }
        clearSizeFeedback()
        let center = selectionRect.map { CGPoint(x: $0.midX, y: $0.midY) }
            ?? usableSelectionBounds.center
        let origin = CGPoint(
            x: min(max(center.x - size.width / 2, bounds.minX), bounds.maxX - size.width),
            y: min(max(center.y - size.height / 2, bounds.minY), bounds.maxY - size.height))
        pendingSizeField = nil
        widthField.stringValue = String(pixelWidth)
        heightField.stringValue = String(pixelHeight)
        transitionSelection(to: CGRect(origin: origin, size: size), updateFields: false)
        if let rect = selectionRect {
            onSelectionChanged?(NormalizedRect(x: rect.minX / bounds.width,
                y: 1 - rect.maxY / bounds.height,
                width: rect.width / bounds.width, height: rect.height / bounds.height))
        }
        return true
    }

    @objc func confirmSelection(_ sender: Any?) {
        guard commitPendingSizeInput() else { return }
        stopSizeTransition()
        guard let rect = selectionRect,
              rect.width >= 24,
              rect.height >= 24,
              bounds.width > 0,
              bounds.height > 0 else {
            NSSound.beep()
            showSizeFeedback(appLocalized("选区太小，至少需要 24×24"), shakeTarget: nil)
            return
        }
        clearSizeFeedback()
        onComplete?(NormalizedRect(
            x: rect.minX / bounds.width,
            y: 1 - rect.maxY / bounds.height,
            width: rect.width / bounds.width,
            height: rect.height / bounds.height
        ))
    }

    @objc func cancelSelection(_ sender: Any?) {
        onComplete?(nil)
    }

    var selectedAspectRatio: CGFloat? { dimensionLinkEnabled ? lockedAspectRatio : nil }

    var usableSelectionBounds: CGRect {
        bounds.insetBy(dx: 24 * interfaceScale, dy: 24 * interfaceScale)
    }

    func centeredSelectionRect(aspect: CGFloat) -> CGRect {
        let usable = usableSelectionBounds
        var width = usable.width * 0.72
        var height = width / aspect
        if height > usable.height * 0.78 {
            height = usable.height * 0.78
            width = height * aspect
        }
        return CGRect(
            x: usable.midX - width / 2,
            y: usable.midY - height / 2,
            width: width,
            height: height
        ).integral
    }

    func selectionRect(
        from anchor: CGPoint,
        to point: CGPoint,
        constrainedAspect: CGFloat?
    ) -> CGRect {
        let horizontalDirection: CGFloat = point.x >= anchor.x ? 1 : -1
        let verticalDirection: CGFloat = point.y >= anchor.y ? 1 : -1
        let maximumWidth = horizontalDirection > 0
            ? bounds.maxX - anchor.x : anchor.x - bounds.minX
        let maximumHeight = verticalDirection > 0
            ? bounds.maxY - anchor.y : anchor.y - bounds.minY
        var width = min(abs(point.x - anchor.x), maximumWidth)
        var height = min(abs(point.y - anchor.y), maximumHeight)

        if let aspect = constrainedAspect, width > 0, height > 0 {
            if width / height > aspect {
                height = width / aspect
            } else {
                width = height * aspect
            }
            if width > maximumWidth {
                width = maximumWidth
                height = width / aspect
            }
            if height > maximumHeight {
                height = maximumHeight
                width = height * aspect
            }
        }

        return CGRect(
            x: horizontalDirection > 0 ? anchor.x : anchor.x - width,
            y: verticalDirection > 0 ? anchor.y : anchor.y - height,
            width: width,
            height: height
        ).integral
    }

    func resizedRect(
        _ original: CGRect,
        handle: CaptureAreaResizeHandle,
        to point: CGPoint
    ) -> CGRect {
        if handle.isCorner {
            let anchor: CGPoint
            switch handle {
            case .bottomLeft: anchor = CGPoint(x: original.maxX, y: original.maxY)
            case .bottomRight: anchor = CGPoint(x: original.minX, y: original.maxY)
            case .topLeft: anchor = CGPoint(x: original.maxX, y: original.minY)
            case .topRight: anchor = CGPoint(x: original.minX, y: original.minY)
            default: return original
            }
            // 角手柄的比例约束跟随当前预设：预设模式保持比例（拖角等比），
            // “自由”模式自由缩放（不受原选区比例限制）。
            return selectionRect(
                from: anchor,
                to: point,
                constrainedAspect: selectedAspectRatio
            )
        }

        var result = original
        switch handle {
        case .left:
            let newMinX = min(max(point.x, bounds.minX), original.maxX - 24)
            result.origin.x = newMinX
            result.size.width = original.maxX - newMinX
        case .right:
            result.size.width = min(max(point.x - original.minX, 24), bounds.maxX - original.minX)
        case .bottom:
            let newMinY = min(max(point.y, bounds.minY), original.maxY - 24)
            result.origin.y = newMinY
            result.size.height = original.maxY - newMinY
        case .top:
            result.size.height = min(max(point.y - original.minY, 24), bounds.maxY - original.minY)
        default:
            break
        }
        return result.integral
    }

    func showSizeFeedback(_ message: String, shakeTarget: NSView?) {
        sizeFeedbackClearWork?.cancel()
        sizeFeedbackMessage = message
        sizeFeedbackLabel.stringValue = message
        sizeFeedbackCard.setAccessibilityValue(message)
        sizeFeedbackCard.setAccessibilityLabel(message)
        updateSizeWellErrorBorder(active: true)
        layoutSizeFeedback(scale: controlCardScale)
        if sizeFeedbackCard.isHidden {
            sizeFeedbackCard.isHidden = false
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                sizeFeedbackCard.alphaValue = 1
            } else {
                sizeFeedbackCard.alphaValue = 0
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = SpringMotion.Kind.insertion.duration
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    sizeFeedbackCard.animator().alphaValue = 1
                }
            }
        } else {
            sizeFeedbackCard.alphaValue = 1
        }
        if let shakeTarget, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let shake = CAKeyframeAnimation(keyPath: "transform.translation.x")
            shake.values = [0, -5, 5, -3.5, 3.5, -1.5, 0]
            shake.duration = 0.28
            shake.timingFunction = CAMediaTimingFunction(name: .easeOut)
            shakeTarget.layer?.add(shake, forKey: "capture.size.shake")
        }
        let clearWork = DispatchWorkItem { [weak self] in
            self?.clearSizeFeedback(animated: true)
        }
        sizeFeedbackClearWork = clearWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: clearWork)
    }

    func clearSizeFeedback(animated: Bool = false) {
        sizeFeedbackClearWork?.cancel()
        sizeFeedbackClearWork = nil
        guard sizeFeedbackMessage != nil || !sizeFeedbackCard.isHidden else { return }
        sizeFeedbackMessage = nil
        updateSizeWellErrorBorder(active: false)
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = SpringMotion.Kind.removal.duration
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                sizeFeedbackCard.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.sizeFeedbackMessage == nil else { return }
                    self.sizeFeedbackCard.isHidden = true
                }
            }
        } else {
            sizeFeedbackCard.alphaValue = 0
            sizeFeedbackCard.isHidden = true
        }
    }

    func layoutSizeFeedback(scale: CGFloat) {
        guard let message = sizeFeedbackMessage else {
            sizeFeedbackCard.isHidden = true
            return
        }
        let font = NSFont.systemFont(ofSize: 12 * scale, weight: .medium)
        sizeFeedbackLabel.font = font
        sizeFeedbackLabel.stringValue = message
        let measured = sizeFeedbackLabel.sizeThatFits(NSSize(width: 420 * scale, height: 32 * scale))
        let available = controlsAvailableBounds
        let horizontalPad = 14 * scale
        let cardWidth = min(max(ceil(measured.width) + horizontalPad * 2, 120 * scale), max(available.width - 16 * scale, 120 * scale))
        let cardHeight = 30 * scale

        let x: CGFloat
        let y: CGFloat
        if !controlCard.isHidden {
            let controlFrame = controlCardTransition.visibleFrame(of: controlCard)
            let wellInView = convert(sizeWell.frame, from: controlCard)
            let preferredX = wellInView.midX - cardWidth / 2
            x = min(max(preferredX, available.minX + 8 * scale), available.maxX - cardWidth - 8 * scale)
            let aboveY = controlFrame.maxY + 8 * scale
            if aboveY + cardHeight <= available.maxY - 6 * scale {
                y = aboveY
            } else {
                y = max(available.minY + 6 * scale, controlFrame.minY - cardHeight - 8 * scale)
            }
        } else if !escapeHintCard.isHidden {
            let hintFrame = escapeHintCard.frame
            x = min(max(hintFrame.midX - cardWidth / 2, available.minX + 8 * scale), available.maxX - cardWidth - 8 * scale)
            let aboveY = hintFrame.maxY + 8 * scale
            y = aboveY + cardHeight <= available.maxY - 6 * scale
                ? aboveY : max(available.minY + 6 * scale, hintFrame.minY - cardHeight - 8 * scale)
        } else {
            x = available.midX - cardWidth / 2
            y = available.midY - cardHeight / 2
        }

        sizeFeedbackCard.frame = CGRect(x: x, y: y, width: cardWidth, height: cardHeight).integral
        sizeFeedbackCard.layer?.cornerRadius = cardHeight / 2
        sizeFeedbackCard.layer?.cornerCurve = .continuous
        sizeFeedbackLabel.frame = CGRect(
            x: horizontalPad,
            y: (cardHeight - measured.height) / 2,
            width: cardWidth - horizontalPad * 2,
            height: measured.height
        ).integral
    }

    private func updateSizeWellErrorBorder(active: Bool) {
        sizeWell.layer?.borderWidth = active ? max(1, controlCardScale * 1.2) : 0
        sizeWell.layer?.borderColor = active ? NSColor.systemRed.withAlphaComponent(0.75).cgColor : nil
    }
}
