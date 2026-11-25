import AppKit
import Carbon
import Combine

struct RecordingHotKeyShortcut: Codable, Equatable, Sendable {
    let keyCode: UInt32
    let modifiers: UInt32
    let keyLabel: String

    static let standard = Self(
        keyCode: UInt32(kVK_ANSI_R),
        modifiers: UInt32(controlKey),
        keyLabel: "R"
    )

    var displayName: String {
        var prefix = ""
        if modifiers & UInt32(controlKey) != 0 { prefix += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { prefix += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { prefix += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { prefix += "⌘" }
        return prefix + keyLabel
    }

    /// 至少包含 control、option、command 中的一个主修饰键；仅带 shift 的组合不可用于全局快捷键。
    static func hasPrimaryModifier(modifiers: UInt32) -> Bool {
        let primary = UInt32(controlKey) | UInt32(optionKey) | UInt32(cmdKey)
        return modifiers & primary != 0
    }

    static func captured(from event: NSEvent) -> Self? {
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        guard !flags.isEmpty, event.keyCode != UInt16(kVK_Escape),
              let key = keyLabel(for: event) else { return nil }

        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        guard hasPrimaryModifier(modifiers: modifiers) else { return nil }
        return Self(keyCode: UInt32(event.keyCode), modifiers: modifiers, keyLabel: key)
    }

    private static func keyLabel(for event: NSEvent) -> String? {
        switch Int(event.keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Space: return "Space"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_DownArrow: return "↓"
        case kVK_UpArrow: return "↑"
        default:
            guard let key = event.charactersIgnoringModifiers?.uppercased(),
                  !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            return key
        }
    }
}

@MainActor
final class RecordingHotKeyStatus: ObservableObject {
    static let shared = RecordingHotKeyStatus()

    @Published private(set) var isRegistered = false
    @Published private(set) var isCapturingShortcut = false
    @Published private(set) var failureMessage: String?

    private var replaceShortcut: ((RecordingHotKeyShortcut) -> Bool)?
    private var captureStateChanged: ((Bool) -> Void)?

    private init() {}

    @discardableResult
    func requestShortcut(_ shortcut: RecordingHotKeyShortcut) -> Bool {
        guard let replaceShortcut, replaceShortcut(shortcut) else {
            failureMessage = appLocalized("快捷键注册失败，可能已被其他应用占用。")
            return false
        }
        AppPreferences.setRecordingHotKeyShortcut(shortcut)
        failureMessage = nil
        return true
    }

    func beginShortcutCapture() {
        guard !isCapturingShortcut else { return }
        isCapturingShortcut = true
        captureStateChanged?(true)
    }

    func endShortcutCapture() {
        guard isCapturingShortcut else { return }
        isCapturingShortcut = false
        captureStateChanged?(false)
    }

    fileprivate func install(
        isRegistered: Bool,
        failureMessage: String?,
        replaceShortcut: ((RecordingHotKeyShortcut) -> Bool)? = nil,
        captureStateChanged: ((Bool) -> Void)? = nil
    ) {
        self.isRegistered = isRegistered
        self.failureMessage = failureMessage.map(appLocalized)
        if let replaceShortcut { self.replaceShortcut = replaceShortcut }
        if let captureStateChanged { self.captureStateChanged = captureStateChanged }
    }

    fileprivate func removeRegistrar() {
        replaceShortcut = nil
        captureStateChanged = nil
        isRegistered = false
        isCapturingShortcut = false
    }
}

/// 采用 Carbon 注册系统级快捷键，使其他应用位于前台时也能触发 MacFlow。
@MainActor
final class QuickRecordingHotKey {
    private weak var model: AppModel?
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private var shortcut = AppPreferences.recordingHotKeyShortcut
    private var isCapturingShortcut = false
    private static let signature: OSType = 0x44475243 // DGRC

    init(model: AppModel) {
        self.model = model
        var event = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var identifier = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &identifier
                )
                guard status == noErr,
                      identifier.signature == 0x44475243,
                      identifier.id == 1 else { return OSStatus(eventNotHandledErr) }
                MainActor.assumeIsolated {
                    Unmanaged<QuickRecordingHotKey>.fromOpaque(context)
                        .takeUnretainedValue().model?.handleQuickRecordingHotKey()
                }
                return noErr
            },
            1,
            &event,
            Unmanaged.passUnretained(self).toOpaque(),
            &handler
        )
        guard status == noErr else {
            RecordingHotKeyStatus.shared.install(
                isRegistered: false,
                failureMessage: "快捷键事件处理器安装失败。",
                replaceShortcut: { [weak self] in self?.replace(with: $0) ?? false },
                captureStateChanged: { [weak self] in self?.setShortcutCaptureActive($0) }
            )
            return
        }
        RecordingHotKeyStatus.shared.install(
            isRegistered: register(shortcut),
            failureMessage: hotKey == nil ? "快捷键注册失败，可能已被其他应用占用。" : nil,
            replaceShortcut: { [weak self] in self?.replace(with: $0) ?? false },
            captureStateChanged: { [weak self] in self?.setShortcutCaptureActive($0) }
        )
    }

    private func register(_ shortcut: RecordingHotKeyShortcut) -> Bool {
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            EventHotKeyID(signature: Self.signature, id: 1),
            GetApplicationEventTarget(),
            0,
            &reference
        )
        guard status == noErr, let reference else { return false }
        hotKey = reference
        self.shortcut = shortcut
        return true
    }

    private func replace(with candidate: RecordingHotKeyShortcut) -> Bool {
        guard handler != nil,
              candidate.keyCode != UInt32(kVK_Escape),
              RecordingHotKeyShortcut.hasPrimaryModifier(modifiers: candidate.modifiers) else {
            return false
        }
        if candidate == shortcut, hotKey != nil { return true }

        var replacement: EventHotKeyRef?
        let status = RegisterEventHotKey(
            candidate.keyCode,
            candidate.modifiers,
            EventHotKeyID(signature: Self.signature, id: 1),
            GetApplicationEventTarget(),
            0,
            &replacement
        )
        guard status == noErr, let replacement else { return false }
        if isCapturingShortcut {
            UnregisterEventHotKey(replacement)
        } else {
            if let hotKey { UnregisterEventHotKey(hotKey) }
            hotKey = replacement
        }
        shortcut = candidate
        RecordingHotKeyStatus.shared.install(isRegistered: true, failureMessage: nil)
        return true
    }

    private func setShortcutCaptureActive(_ active: Bool) {
        guard handler != nil, active != isCapturingShortcut else { return }
        isCapturingShortcut = active
        if active {
            if let hotKey { UnregisterEventHotKey(hotKey) }
            hotKey = nil
            return
        }

        let registered = register(shortcut)
        RecordingHotKeyStatus.shared.install(
            isRegistered: registered,
            failureMessage: registered ? nil : "快捷键注册失败，可能已被其他应用占用。"
        )
    }

    func invalidate() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        RecordingHotKeyStatus.shared.removeRegistrar()
    }
}
