import AppKit
import SwiftUI

/// SwiftUI 按钮不一定夺走 firstResponder，需同时记录鼠标所在的编辑区域。
enum EditorTimelineKeyboardContext: Equatable {
    case workspace, timeline, canvas, inspector, other

    var allowsEditing: Bool {
        self == .workspace || self == .timeline || self == .canvas
    }

    @MainActor
    static func allowsEditing(responder: NSResponder?, context: Self) -> Bool {
        guard context.allowsEditing else { return false }
        var current = responder
        while let candidate = current {
            if candidate is NSTextView || candidate is NSControl
                || candidate is EditorSliderKeyboardView { return false }
            current = (candidate as? NSView)?.superview
        }
        return true
    }

    @MainActor
    static func at(_ point: CGPoint, in window: NSWindow?) -> Self {
        guard let content = window?.contentView else { return .other }
        func find(_ view: NSView) -> Self? {
            guard !view.isHidden else { return nil }
            if let region = view as? EditorKeyboardRegionView,
               region.bounds.contains(region.convert(point, from: nil)) {
                return region.context
            }
            for child in view.subviews {
                if let result = find(child) { return result }
            }
            return nil
        }
        return find(content) ?? .other
    }
}

struct EditorKeyboardRegion: NSViewRepresentable {
    let context: EditorTimelineKeyboardContext
    func makeNSView(context: Context) -> EditorKeyboardRegionView {
        EditorKeyboardRegionView()
    }
    func updateNSView(_ view: EditorKeyboardRegionView, context: Context) {
        view.context = self.context
    }
}

final class EditorKeyboardRegionView: NSView {
    var context = EditorTimelineKeyboardContext.other
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension Notification.Name {
    static let editorDidPerformTimelineEdit = Notification.Name(
        "cn.laogou.macflow.editor-did-perform-timeline-edit"
    )
}

extension EditorTimelineView {
    /// revision 变化才提示，边界处无效按键不会冒出成功提示。
    func performTimelineKeyboardEdit(_ actionName: String, _ edit: () -> Void) {
        let previousRevision = editorStore.revision
        edit()
        publishTimelineEditFeedback(since: previousRevision, actionName: actionName)
    }

    func publishTimelineEditFeedback(since revision: UInt64, actionName: String) {
        guard editorStore.revision != revision else { return }
        NotificationCenter.default.post(name: .editorDidPerformTimelineEdit,
            object: editorStore, userInfo: ["actionName": actionName])
    }
}
