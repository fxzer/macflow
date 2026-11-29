import AppKit
import QuartzCore

@MainActor
final class EditorDragFrameSession {
    let id = UUID()
    private weak var coalescer: EditorDragFrameCoalescer?
    private(set) var generation: UInt64 = 0

    init(coalescer: EditorDragFrameCoalescer = .shared) {
        self.coalescer = coalescer
    }

    func cancelPendingUpdates() {
        generation &+= 1
        coalescer?.cancel(owner: self)
    }
}

/// 每个视图拥有独立会话；取消后连已取出的旧帧更新也不能重新创建事务。
@MainActor
final class EditorDragFrameCoalescer: NSObject {
    static let shared = EditorDragFrameCoalescer()

    private struct Key: Hashable {
        let owner: UUID
        let file: String
        let line: Int
    }
    private struct Update {
        let owner: EditorDragFrameSession
        let generation: UInt64
        let work: () -> Void
    }
    private var pending: [Key: Update] = [:]
    private var order: [Key] = []
    private var link: CADisplayLink?
    private let schedulesDisplayFrames: Bool

    init(schedulesDisplayFrames: Bool = true) {
        self.schedulesDisplayFrames = schedulesDisplayFrames
        super.init()
    }

    func submit(owner: EditorDragFrameSession, file: String = #fileID, line: Int = #line,
                _ work: @escaping () -> Void) {
        let key = Key(owner: owner.id, file: file, line: line)
        let update = Update(owner: owner, generation: owner.generation, work: work)
        if pending.updateValue(update, forKey: key) == nil { order.append(key) }
        guard schedulesDisplayFrames, link == nil else { return }
        guard let screen = NSApp?.keyWindow?.screen ?? NSScreen.main else {
            flush(owner: owner)
            return
        }
        let link = screen.displayLink(target: self, selector: #selector(displayLinkDidFire(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func displayLinkDidFire(_ link: CADisplayLink) {
        drain(keys: order)
    }

    func flush(owner: EditorDragFrameSession) {
        drain(keys: order.filter { $0.owner == owner.id })
    }

    func cancel(owner: EditorDragFrameSession) {
        let keys = order.filter { $0.owner == owner.id }
        for key in keys { pending.removeValue(forKey: key) }
        order.removeAll { $0.owner == owner.id }
        stopDisplayLinkIfIdle()
    }

    func hasPendingUpdates(for owner: EditorDragFrameSession) -> Bool {
        order.contains { $0.owner == owner.id }
    }

    private func drain(keys: [Key]) {
        let updates = keys.compactMap { pending.removeValue(forKey: $0) }
        let removed = Set(keys)
        order.removeAll { removed.contains($0) }
        stopDisplayLinkIfIdle()
        for update in updates where update.owner.generation == update.generation {
            update.work()
        }
    }

    private func stopDisplayLinkIfIdle() {
        guard pending.isEmpty else { return }
        link?.invalidate()
        link = nil
    }
}
