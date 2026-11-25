import AppKit
import SwiftUI

enum FirstUseTourKind: String, CaseIterable {
    case permissions, recorder, editor

    var steps: [FirstUseTourStep] {
        switch self {
        case .permissions:
            [
                .init("permission.screen", "先允许录制屏幕", "打开系统设置，允许 MacFlow 录制屏幕。返回后会自动检查。", "display"),
                .init("permission.pointer", "让鼠标动作被记录", "辅助功能用于记录鼠标移动与点击。设置列表里没有 MacFlow 时，把下方悬浮条中的图标拖进去，再打开开关。", "cursorarrow"),
                .init("permission.finish", "授权已完成", "屏幕录制与辅助功能已就绪。进入后即可选择录制范围；摄像头和麦克风仍在启用时授权。", "checkmark.circle")
            ]
        case .recorder:
            [
                .init("recorder.source", "选择录制范围", "点击显示器、窗口、区域或设备即可直接开始对应流程。区域模式会直接出现可调选框，同时保持控制条可用。", "viewfinder"),
                .init("recorder.inputs", "按需开启声音与摄像头", "在这里选择麦克风、摄像头和系统声音。只开启这次录制需要的输入。", "mic"),
                .init("recorder.save", "更多录制选项", "设置编码、画质和开始延时，选择项目保存位置；也可打开已有项目或进入应用设置。", "ellipsis")
            ]
        case .editor:
            [
                .init("editor.tools", "从这里选择要调整的内容", "画面、开场、运镜、光标、摄像头与声音，都从右侧面板顶部进入。", "slider.horizontal.3", side: .right),
                .init("editor.inspector", "调整画面外观", "右侧显示当前选项的详细设置。背景、布局与样机的变化会显示在预览中。", "macwindow", side: .left),
                .init("editor.timeline", "在时间线上剪辑", "移动播放指针定位内容，拖动片段边缘调整长度。吸附和预览可以在时间线上方开关。", "film", side: .above),
                .init("editor.export", "完成后导出", "从这里选择导出格式和画质，生成成片。项目会继续保留，方便回来修改。", "square.and.arrow.up")
            ]
        }
    }
}

struct FirstUseTourStep {
    enum Side { case below, above, left, right }
    let target: String
    let title: String
    let detail: String
    let symbol: String
    var side: Side

    init(_ target: String, _ title: String, _ detail: String, _ symbol: String, side: Side = .below) {
        self.target = target; self.title = title; self.detail = detail; self.symbol = symbol; self.side = side
    }
}

extension View {
    func firstUseTourTarget(_ target: String, in kind: FirstUseTourKind, highlight: FirstUseTourHighlight) -> some View {
        background(FirstUseTourBridge(kind: kind, target: target, enabled: true, highlight: highlight).allowsHitTesting(false))
    }

    func firstUseTour(_ kind: FirstUseTourKind, enabled: Bool = true) -> some View {
        background(FirstUseTourBridge(kind: kind, target: nil, enabled: enabled).allowsHitTesting(false))
    }
}

/// Anchors follow the live controls' layout, including resizing and display moves.
/// They do not publish into AppModel or the editor render/timeline state.
private struct FirstUseTourBridge: NSViewRepresentable {
    let kind: FirstUseTourKind
    let target: String?
    let enabled: Bool
    var highlight = FirstUseTourHighlight.rounded(0)

    func makeNSView(context: Context) -> FirstUseTourAnchorView {
        FirstUseTourAnchorView(kind: kind, target: target)
    }
    func updateNSView(_ view: FirstUseTourAnchorView, context: Context) {
        view.enabled = enabled
        view.highlight = highlight
        view.refresh()
    }
    static func dismantleNSView(_ view: FirstUseTourAnchorView, coordinator: Void) {
        FirstUseTourController.controller(for: view.kind).detach(view)
    }
}

final class FirstUseTourAnchorView: NSView {
    let kind: FirstUseTourKind
    let target: String?
    var enabled = true
    var highlight = FirstUseTourHighlight.rounded(0)
    private var lastHighlight: FirstUseTourHighlight?
    private var lastWindowNumber: Int?
    private var lastRect = CGRect.null
    private var lastEnabled: Bool?
    init(kind: FirstUseTourKind, target: String?) {
        self.kind = kind; self.target = target
        super.init(frame: .zero)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); refresh() }
    override func layout() { super.layout(); refresh() }
    func refresh() {
        let rect = convert(bounds, to: nil)
        guard lastWindowNumber != window?.windowNumber || lastRect != rect || lastEnabled != enabled || lastHighlight != highlight else { return }
        lastWindowNumber = window?.windowNumber
        lastRect = rect
        lastEnabled = enabled
        lastHighlight = highlight
        FirstUseTourController.controller(for: kind).attach(self)
    }
}
