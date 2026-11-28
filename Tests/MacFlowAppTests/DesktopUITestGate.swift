import AppKit
import XCTest

enum DesktopUITestGate {
    static let envKey = "MACFLOW_DESKTOP_UI_TESTS"

    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment[envKey] == "1"
    }

    static func requireDesktopWindowServer() throws {
        guard isEnabled else {
            throw XCTSkip("桌面窗口层与系统 Sheet 集成测试默认跳过（避免弹窗抢焦点）；需要验证时设置 \(envKey)=1。")
        }
    }
}

/// 离屏可接收键鼠事件但绝不抢占前台激活的测试窗口。
@MainActor
final class OffscreenUITestWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(size: CGSize) {
        super.init(
            contentRect: NSRect(x: -10_000, y: -10_000, width: size.width, height: size.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        isReleasedWhenClosed = false
        hasShadow = false
        ignoresMouseEvents = true
    }
}
