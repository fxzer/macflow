import AppKit
import SwiftUI

/// 供控制条「项目」按钮等外部视图观察录制历史抽屉是否展开。
@MainActor
final class ProjectHistoryPresentationState: ObservableObject {
    static let shared = ProjectHistoryPresentationState()

    @Published var isPresented = false

    private init() {}
}

/// 顶部全宽录制历史抽屉的几何定位纯策略（便于多屏单元测试）。
enum ProjectHistoryPanelPlacement {
    static let preferredHeight: CGFloat = 256
    static let minimumHeight: CGFloat = 216

    static func frame(in visibleFrame: NSRect) -> NSRect {
        let clampedHeight = min(
            preferredHeight,
            max(minimumHeight, floor(visibleFrame.height * 0.34))
        )
        let height = min(clampedHeight, max(visibleFrame.height, 0))
        return NSRect(
            x: visibleFrame.minX,
            y: visibleFrame.maxY - height,
            width: visibleFrame.width,
            height: height
        )
    }

    static func intersectsRecorderPanel(_ recorderFrame: NSRect?, historyFrame: NSRect) -> Bool {
        guard let recorderFrame, !recorderFrame.isEmpty else { return false }
        return recorderFrame.intersects(historyFrame)
    }
}

/// 顶部下拉录制历史专用无边框面板，支持搜索输入、键盘导航与安全 Esc 收起。
@MainActor
final class ProjectHistoryPanel: NSPanel {
    var onEscapeKey: (() -> Void)?
    var onFocusSearch: (() -> Void)?
    var onMoveSelection: ((Int) -> Void)?
    var onOpenSelected: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscapeKey?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags == [.command], event.charactersIgnoringModifiers?.lowercased() == "f" {
            onFocusSearch?()
            return true
        }
        if event.keyCode == 53 { // Escape
            if let textView = firstResponder as? NSTextView, textView.hasMarkedText() {
                return super.performKeyEquivalent(with: event)
            }
            onEscapeKey?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if let textView = firstResponder as? NSTextView, textView.hasMarkedText() {
            super.keyDown(with: event)
            return
        }
        let isEditingText = firstResponder is NSTextView
        switch event.keyCode {
        case 53: // Escape
            onEscapeKey?()
        case 123 where !isEditingText: // Left Arrow
            onMoveSelection?(-1)
        case 124 where !isEditingText: // Right Arrow
            onMoveSelection?(1)
        case 36, 76: // Return / Keypad Enter
            if !isEditingText {
                onOpenSelected?()
            } else {
                super.keyDown(with: event)
            }
        default:
            super.keyDown(with: event)
        }
    }
}

/// 单个录制历史项目缩略图卡片。
struct ProjectHistoryCardView: View {
    let item: ProjectHistoryItem
    let isSelected: Bool
    let isRenaming: Bool
    let isEnglish: Bool
    let searchQuery: String
    let onOpen: () -> Void
    let onSelect: () -> Void
    let onRevealInFinder: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: (String) -> Void
    let onCancelRename: () -> Void
    let onTrash: () -> Void

    @State private var previewImage: CGImage?
    @State private var durationSeconds: TimeInterval?
    @State private var isHovered = false
    @State private var isTitleHovered = false
    @State private var isTrashHovered = false
    @StateObject private var trashArming = InPlaceTimedArming()
    @State private var isLoadingPreview = true
    @State private var titleDraft = ""
    @FocusState private var isTitleFieldFocused: Bool

    private static let cardWidth: CGFloat = 220
    private static let thumbHeight: CGFloat = 132

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(RecorderStyle.well)

                if let previewImage {
                    Image(decorative: previewImage, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else if isLoadingPreview {
                    ProgressView()
                        .controlSize(.small)
                        .opacity(0.6)
                } else {
                    Image(systemName: "film")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(RecorderStyle.faint)
                }
            }
            .frame(width: Self.cardWidth, height: Self.thumbHeight)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onTapGesture {
                if isRenaming {
                    commitRename()
                } else {
                    onOpen()
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let durationSeconds {
                    Text(ProjectHistoryCatalog.formattedDuration(durationSeconds))
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(RecorderStyle.mediaInk)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(RecorderStyle.mediaOverlay, in: Capsule())
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topLeading) {
                if item.isEdited {
                    Text(appLocalized("已编辑"))
                        .font(.appUI(size: 9.5, weight: .semibold))
                        .foregroundStyle(RecorderStyle.mediaInk)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(RecorderStyle.mediaOverlay, in: Capsule())
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isHovered || isRenaming || trashArming.isArmed {
                    quickActionButtons
                        .padding(8)
                        .transition(.opacity)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: isSelected ? 2 : (isHovered ? 1.25 : 0.6))
                    .allowsHitTesting(false)
            }
            .shadow(
                color: isHovered ? RecorderStyle.lift.opacity(0.6) : RecorderStyle.contactShadow.opacity(0.6),
                radius: isHovered ? 8 : 3,
                y: isHovered ? 3 : 1
            )
            .scaleEffect(isHovered && !isRenaming && !SpringMotion.reducesMotion ? 1.015 : 1)
            .animation(SpringMotion.crossfade, value: isHovered)
            .animation(SpringMotion.crossfade, value: previewImage != nil)

            VStack(alignment: .leading, spacing: 1) {
                titleEditor
                Text(ProjectHistoryCatalog.formattedDate(item.modificationDate, isEnglish: isEnglish))
                    .font(.appUI(size: 11))
                    .foregroundStyle(RecorderStyle.muted)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !isRenaming { onOpen() }
                    }
            }
        }
        .frame(width: Self.cardWidth, alignment: .leading)
        .onHover { hovering in
            isHovered = hovering
            if hovering { onSelect() }
        }
        .contextMenu {
            menuActions
        }
        .task(id: item.screenMediaURL) {
            await loadPreview()
        }
        .onChange(of: isRenaming) { _, renaming in
            if renaming {
                trashArming.disarm()
                titleDraft = item.displayTitle
                DispatchQueue.main.async {
                    isTitleFieldFocused = true
                }
            } else {
                isTitleFieldFocused = false
            }
        }
        .onDisappear {
            trashArming.disarm()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.displayTitle)
    }

    private var quickActionButtons: some View {
        HStack(spacing: 6) {
            Button(action: onRevealInFinder) {
                Image(systemName: "folder")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(RecorderStyle.mediaInk)
                    .frame(width: 24, height: 24)
                    .background(RecorderStyle.mediaOverlay, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 12))
            .help(appLocalized("在访达中显示"))
            .accessibilityLabel(appLocalized("在访达中显示"))

            let isArmed = trashArming.isArmed
            Button {
                trashArming.trigger { onTrash() }
            } label: {
                ZStack {
                    if isArmed {
                        Circle()
                            .fill(RecorderStyle.recording)
                            .transition(.scale(scale: 0.7).combined(with: .opacity))
                        InPlaceCountdownRingOverlay(arming: trashArming, inset: 2, lineWidth: 1.5)
                    } else {
                        Circle().fill(RecorderStyle.mediaOverlay)
                    }
                    Image(systemName: isArmed ? "trash.fill" : "trash")
                        .font(.system(size: 10.5, weight: isArmed ? .bold : .semibold))
                        .foregroundStyle(isArmed ? .white : (isTrashHovered ? RecorderStyle.destructiveInk : RecorderStyle.mediaInk))
                }
                .frame(width: 24, height: 24)
                .contentShape(Circle())
                .animation(SpringMotion.quick, value: isArmed)
            }
            .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 12))
            .onHover { isTrashHovered = $0 }
            .help(appLocalized(isArmed ? "再次点击确认移到废纸篓" : "移到废纸篓"))
            .accessibilityLabel(appLocalized(isArmed ? "再次点击确认移到废纸篓" : "移到废纸篓"))
        }
    }

    @ViewBuilder
    private var titleEditor: some View {
        if isRenaming {
            TextField(appLocalized("项目名称"), text: $titleDraft)
                .textFieldStyle(.plain)
                .font(.appUI(size: 12.5, weight: .medium))
                .foregroundStyle(RecorderStyle.ink)
                .padding(.horizontal, 7)
                .frame(maxWidth: .infinity)
                .frame(height: 22)
                .background(RecorderStyle.well, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(RecorderStyle.switchTint.opacity(0.65), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .focused($isTitleFieldFocused)
                .accessibilityLabel(appLocalized("项目名称"))
                .onSubmit(commitRename)
                .onExitCommand(perform: cancelRename)
                .onChange(of: isTitleFieldFocused) { wasFocused, focused in
                    if wasFocused && !focused && isRenaming {
                        commitRename()
                    }
                }
        } else {
            Button(action: beginRename) {
                HStack(spacing: 4) {
                    Text(highlightedTitle)
                        .font(.appUI(size: 12.5, weight: .medium))
                        .foregroundStyle(RecorderStyle.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if isTitleHovered || isHovered {
                        AppLineIcon(kind: .pencil, size: 10)
                            .foregroundStyle(RecorderStyle.muted)
                            .opacity(isTitleHovered ? 0.95 : 0.45)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .frame(height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isTitleHovered ? RecorderStyle.well : .clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { isTitleHovered = $0 }
            .help(appLocalized("点击重命名"))
            .accessibilityLabel(appLocalized("点击重命名"))
            .accessibilityValue(item.displayTitle)
        }
    }

    private var highlightedTitle: AttributedString {
        let text = item.displayTitle
        var attributed = AttributedString(text)
        let ranges = ProjectHistoryCatalog.highlightRanges(in: text, query: searchQuery)
        for range in ranges {
            guard let attrRange = Range(range, in: attributed) else { continue }
            attributed[attrRange].foregroundColor = RecorderStyle.positiveInk
            attributed[attrRange].backgroundColor = RecorderStyle.switchTint.opacity(0.22)
            attributed[attrRange].font = .appUI(size: 12.5, weight: .semibold)
        }
        return attributed
    }

    private func beginRename() {
        titleDraft = item.displayTitle
        onBeginRename()
    }

    private func commitRename() {
        let draft = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        isTitleFieldFocused = false
        guard !draft.isEmpty, draft != item.displayTitle else {
            onCancelRename()
            return
        }
        onCommitRename(draft)
    }

    private func cancelRename() {
        isTitleFieldFocused = false
        titleDraft = item.displayTitle
        onCancelRename()
    }

    @ViewBuilder
    private var menuActions: some View {
        Button(appLocalized("打开项目"), action: onOpen)
        Button(appLocalized("在访达中显示"), action: onRevealInFinder)
        Divider()
        Button(appLocalized("重命名…"), action: beginRename)
        Button(appLocalized("移到废纸篓"), role: .destructive) {
            trashArming.disarm()
            onTrash()
        }
    }

    private var borderColor: Color {
        if isSelected {
            return RecorderStyle.switchTint.opacity(0.85)
        }
        if isHovered {
            return RecorderStyle.chrome.opacity(0.28)
        }
        return RecorderStyle.line
    }

    @MainActor
    private func loadPreview() async {
        guard let mediaURL = item.screenMediaURL else {
            previewImage = nil
            durationSeconds = nil
            isLoadingPreview = false
            return
        }
        isLoadingPreview = true
        let preview = await ProjectHistoryThumbnailCache.shared.preview(for: mediaURL)
        guard !Task.isCancelled else { return }
        previewImage = preview.image
        durationSeconds = preview.durationSeconds
        isLoadingPreview = false
    }
}

/// 让普通鼠标垂直滚轮也能自然驱动横向卡片滚动，触控板双指横向滑动保持原生行为。
struct ProjectHistoryHorizontalScrollWheelBridge: NSViewRepresentable {
    func makeNSView(context: Context) -> ScrollWheelBridgeView {
        ScrollWheelBridgeView()
    }

    func updateNSView(_ nsView: ScrollWheelBridgeView, context: Context) {}

    static func dismantleNSView(_ nsView: ScrollWheelBridgeView, coordinator: ()) {
        nsView.removeMonitor()
    }

    final class ScrollWheelBridgeView: NSView {
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard let targetWindow = window else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self, weak targetWindow] event in
                guard let self, let targetWindow, event.window === targetWindow else { return event }
                let absX = abs(event.scrollingDeltaX)
                let absY = abs(event.scrollingDeltaY)
                guard absY > absX, absY > 0.1 else { return event }
                guard let scrollView = self.enclosingHorizontalScrollView() else { return event }
                let clipView = scrollView.contentView
                guard let docView = scrollView.documentView else { return event }
                let maxX = max(docView.bounds.width - clipView.bounds.width, 0)
                guard maxX > 0 else { return event }
                let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 24
                let currentX = clipView.bounds.origin.x
                let nextX = min(max(currentX - step, 0), maxX)
                if abs(nextX - currentX) > 0.1 {
                    clipView.scroll(to: NSPoint(x: nextX, y: clipView.bounds.origin.y))
                    scrollView.reflectScrolledClipView(clipView)
                    return nil
                }
                return event
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { removeMonitor() }
            super.viewWillMove(toWindow: newWindow)
        }

        func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private func enclosingHorizontalScrollView() -> NSScrollView? {
            var cursor: NSView? = self
            while let current = cursor {
                if let scrollView = current as? NSScrollView {
                    return scrollView
                }
                cursor = current.superview
            }
            return nil
        }
    }
}
