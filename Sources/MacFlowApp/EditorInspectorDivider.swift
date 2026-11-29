import SwiftUI

struct EditorInspectorDivider: View {
    let width: CGFloat
    let onChange: (CGFloat) -> Void
    let onEnd: () -> Void
    let onReset: () -> Void
    @State private var initialWidth: CGFloat?
    @GestureState private var isDragging = false
    @State private var hovered = false

    var body: some View {
        Rectangle().fill(EditorTheme.hairline)
            .frame(width: 1).frame(width: 6)
            .background(hovered ? EditorTheme.selectionWash : .clear)
            .contentShape(Rectangle())
            .editorCursor(.resizeLeftRight)
            .onHover { hovered = $0 }
            .animation(SpringMotion.hover, value: hovered)
            .onTapGesture(count: 2, perform: onReset)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .updating($isDragging) { _, dragging, _ in dragging = true }
                .onChanged { value in
                    if initialWidth == nil { initialWidth = width }
                    onChange((initialWidth ?? width) - value.translation.width)
                }
                .onEnded { _ in initialWidth = nil; onEnd() })
            .onChange(of: isDragging) { wasDragging, dragging in
                if wasDragging && !dragging, initialWidth != nil {
                    initialWidth = nil
                    onEnd()
                }
            }
            .onDisappear {
                if initialWidth != nil { initialWidth = nil; onEnd() }
            }
            .accessibilityLabel(appLocalized("调整检查器宽度"))
            .accessibilityValue("\(Int(width))")
            .accessibilityAdjustableAction { direction in
                onChange(width + (direction == .increment ? 20 : -20)); onEnd()
            }
            .accessibilityIdentifier("editor.inspector.resize")
            .help(appLocalized("拖动调整宽度，双击恢复默认"))
    }
}
