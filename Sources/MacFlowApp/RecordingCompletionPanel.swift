import AppKit

final class RecordingCompletionPanel: NSPanel, RecordingDecisionHosting {
    var onCloseRequest: (() -> Void)?
    var onDecisionReturn: (() -> Void)?
    weak var completionController: RecordingCompletionWindowController?
    var blocksPointerActions = false

    func presentRecordingDecision(_ dialog: AppDialog,
                                  respond: @escaping @MainActor (AppDialog.Response) -> Void) -> Bool {
        completionController?.presentDecision(dialog, respond: respond) ?? false
    }
    func cancelRecordingDecision() { completionController?.cancelDecision() }
    func finishRecordingDecision() { completionController?.finishDecision() }

    override func sendEvent(_ event: NSEvent) {
        if blocksPointerActions && [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown].contains(event.type) { return }
        if event.type == .leftMouseDown {
            if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
            if !isKeyWindow { makeKeyAndOrderFront(nil) }
        }
        super.sendEvent(event)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) {
        if firstResponder is NSTextView {
            super.cancelOperation(sender)
            return
        }
        onCloseRequest?()
    }
    override func performClose(_ sender: Any?) { onCloseRequest?() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if blocksPointerActions { return true }
        if (event.keyCode == 36 || event.keyCode == 76), completionController?.hasPendingDecision == true {
            onDecisionReturn?()
            return true
        }
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           event.charactersIgnoringModifiers == "w" {
            onCloseRequest?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            if firstResponder is NSTextView {
                super.keyDown(with: event)
                return
            }
            onCloseRequest?()
        }
        else if (event.keyCode == 36 || event.keyCode == 76), completionController?.hasPendingDecision == true {
            onDecisionReturn?()
        } else { super.keyDown(with: event) }
    }
}

