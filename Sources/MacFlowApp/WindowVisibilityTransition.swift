import AppKit
import QuartzCore

/// 原生浮层共用入退场。每个窗口独立持有版本，旧退场不能关闭重新显示的窗口。
@MainActor
final class WindowVisibilityTransition {
    private var revisions: [ObjectIdentifier: UUID] = [:]

    func present(_ window: NSWindow, reduceMotion: Bool = SpringMotion.reducesMotion) {
        let wasVisible = window.isVisible
        cancel(window)
        window.ignoresMouseEvents = false
        if !wasVisible { window.alphaValue = reduceMotion ? 1 : 0 }
        window.orderFrontRegardless()
        fade(window, to: 1, reduceMotion: reduceMotion) {}
    }

    func hide(_ window: NSWindow, reduceMotion: Bool = SpringMotion.reducesMotion,
              completion: @escaping @MainActor () -> Void = {}) {
        window.ignoresMouseEvents = true
        fade(window, to: 0, reduceMotion: reduceMotion) {
            window.orderOut(nil)
            completion()
        }
    }

    func cancel(_ window: NSWindow) {
        revisions.removeValue(forKey: ObjectIdentifier(window))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            window.animator().alphaValue = window.alphaValue
        }
    }

    private func fade(_ window: NSWindow, to alpha: CGFloat, reduceMotion: Bool,
                      completion: @escaping @MainActor () -> Void) {
        cancel(window)
        guard !reduceMotion, !SpringMotion.reducesMotion else {
            window.alphaValue = alpha
            completion()
            return
        }
        let key = ObjectIdentifier(window)
        let revision = UUID()
        revisions[key] = revision
        NSAnimationContext.runAnimationGroup { context in
            context.duration = alpha == 1 ? SpringMotion.Kind.insertion.duration : SpringMotion.Kind.removal.duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = alpha
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.revisions[key] == revision else { return }
                self.revisions.removeValue(forKey: key)
                completion()
            }
        }
    }
}
