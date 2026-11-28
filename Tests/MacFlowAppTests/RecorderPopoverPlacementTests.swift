import AppKit
import RecorderCore
import SwiftUI
import XCTest
@testable import MacFlowApp

@MainActor
final class RecorderPopoverPlacementTests: XCTestCase {
    private var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testPlacementFlipsAboveWhenBelowCannotFitFullHeight() {
        let visible = NSRect(x: 12, y: 90, width: 1488, height: 900)
        // 控制条位于下半屏：下方留有 315 pt（大于旧硬编码猜值 300 pt），但实际弹出层约 450 pt；上方空间充足（499 pt）。
        let barRect = NSRect(x: 500, y: 417, width: 561, height: 62)

        let layout = RecorderPopoverPresenter.placement(
            height: 450,
            anchor: barRect,
            visible: visible
        )

        XCTAssertEqual(layout.side, .above)
        XCTAssertEqual(layout.height, 450, accuracy: 0.5)
        XCTAssertEqual(layout.y, barRect.maxY + 12, accuracy: 0.5)
        XCTAssertLessThanOrEqual(layout.y + layout.height, visible.maxY)
    }

    func testPlacementChoosesLargerSideAndClampsWhenNeitherFits() {
        let visible = NSRect(x: 12, y: 90, width: 1488, height: 500)
        // 上方剩余 140 pt，下方剩余 240 pt -> 选下方并夹紧在可视区内部。
        let barRect = NSRect(x: 500, y: 342, width: 561, height: 62)

        let layout = RecorderPopoverPresenter.placement(
            height: 460,
            anchor: barRect,
            visible: visible
        )

        XCTAssertEqual(layout.side, .below)
        XCTAssertEqual(layout.height, 240, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(layout.y, visible.minY)
        XCTAssertLessThanOrEqual(layout.y + layout.height, barRect.minY - 12)
    }

    func testPlacementClampsWhenBarOverlapsBottomEdge() {
        let visible = NSRect(x: 12, y: 90, width: 1488, height: 846)
        let barRect = NSRect(x: 500, y: 60, width: 561, height: 62)

        let layout = RecorderPopoverPresenter.placement(
            height: 450,
            anchor: barRect,
            visible: visible
        )

        XCTAssertEqual(layout.side, .above)
        XCTAssertEqual(layout.y, barRect.maxY + 12, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(layout.y, visible.minY)
    }

    func testLiveResizePreservesSideUnlessCurrentSideCollapses() {
        let visible = NSRect(x: 12, y: 90, width: 1488, height: 846)
        let barRect = NSRect(x: 500, y: 450, width: 561, height: 62)

        // 初始较矮（160 pt）放下方；后续展开到 420 pt 时保持同一侧避免跨越控制条跳动。
        let initial = RecorderPopoverPresenter.placement(height: 160, anchor: barRect, visible: visible)
        XCTAssertEqual(initial.side, .below)

        let expanded = RecorderPopoverPresenter.placement(
            height: 420,
            anchor: barRect,
            visible: visible,
            preferredSide: initial.side
        )
        XCTAssertEqual(expanded.side, .below)
        XCTAssertEqual(expanded.height, barRect.minY - 12 - visible.minY, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(expanded.y, visible.minY)
    }

    func testSavePopoverOpensDirectlyAboveAtFinalHeightWithoutBottomFlash() async {
        _ = NSApplication.shared
        let model = AppModel(workspace: ProjectWorkspace(), purpose: .editing)
        let visibleFrame = NSRect(x: -10_500, y: -10_500, width: 1440, height: 900)
        // 控制条位于下方区间：下方约 320 pt（若先按 300 pt 猜值会误判到下方），实际内容高度 > 350 pt。
        let owner = OffscreenUITestWindow(size: CGSize(width: 605, height: 106))
        owner.setFrameOrigin(NSPoint(x: -10_000, y: -10_200))
        let anchorRect = NSRect(x: -9_490, y: -10_167, width: 36, height: 36)
        let barRect = NSRect(x: -9_978, y: -10_180, width: 561, height: 62)

        let presenter = RecorderPopoverPresenter.shared
        presenter.dismiss(animated: false)
        defer {
            presenter.dismiss(animated: false)
            owner.close()
        }

        presenter.present(
            id: "destination",
            anchorRect: anchorRect,
            verticalAnchor: barRect,
            verticalGap: 12,
            owner: owner,
            visibleFrame: visibleFrame,
            content: AnyView(RecorderSavePopover(model: model)),
            width: 300,
            animated: false,
            activatesKey: false
        )

        guard let immediateCardFrame = presenter.activePopoverCardFrame else {
            return XCTFail("弹出层未创建")
        }
        // 在任何 RunLoop 延迟前，首帧即必须位于控制条上方且具有完整真实高度。
        XCTAssertGreaterThanOrEqual(immediateCardFrame.minY, barRect.maxY + 11.5)
        XCTAssertGreaterThan(immediateCardFrame.height, 340)
        XCTAssertTrue(visibleFrame.contains(immediateCardFrame))

        try? await Task.sleep(for: .milliseconds(50))
        guard let settledCardFrame = presenter.activePopoverCardFrame else {
            return XCTFail("弹出层意外关闭")
        }
        XCTAssertEqual(settledCardFrame.minY, immediateCardFrame.minY, accuracy: 1.5)
        XCTAssertEqual(settledCardFrame.height, immediateCardFrame.height, accuracy: 1.5)

        // 切换至另一个短弹出层（如系统声音/质量提示）时，也必须在首帧就按真实较矮高度展开，不闪烁 300 pt 空框。
        presenter.present(
            id: "system-audio",
            anchorRect: anchorRect,
            verticalAnchor: barRect,
            verticalGap: 12,
            owner: owner,
            visibleFrame: visibleFrame,
            content: AnyView(RecorderInputPopover(model: model, kind: .systemAudio)),
            width: 290,
            animated: false,
            activatesKey: false
        )
        guard let audioImmediate = presenter.activePopoverCardFrame else {
            return XCTFail("系统声音弹出层未创建")
        }
        // 真实高度约 150-220 pt（< 下方剩余 308 pt），首帧即放下方且不会从 300 pt 缩回。
        XCTAssertLessThan(audioImmediate.height, 260)
        XCTAssertLessThanOrEqual(audioImmediate.maxY, barRect.minY - 11.5)
        try? await Task.sleep(for: .milliseconds(50))
        guard let audioSettled = presenter.activePopoverCardFrame else {
            return XCTFail("系统声音弹出层意外关闭")
        }
        XCTAssertEqual(audioSettled.minY, audioImmediate.minY, accuracy: 1.5)
        XCTAssertEqual(audioSettled.height, audioImmediate.height, accuracy: 1.5)
    }

    func testMoreButtonUsesUpdatedRecordingOptionsLabelInBothLocalizations() throws {
        let setupSource = try String(
            contentsOf: repository.appendingPathComponent("Sources/MacFlowApp/RecorderSetupSurface.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(setupSource.contains("保存与录制配置"))
        XCTAssertTrue(setupSource.contains("更多录制选项"))

        for language in ["en", "zh-Hans"] {
            let url = repository.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
            let data = try Data(contentsOf: url)
            let table = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
            XCTAssertNotNil(table["更多录制选项"], "\(language): missing 更多录制选项")
            XCTAssertNil(table["保存与录制配置"], "\(language): stale 保存与录制配置")
        }
    }
}
