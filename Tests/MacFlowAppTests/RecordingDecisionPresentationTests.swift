import AppKit
import XCTest
@testable import MacFlowApp

@MainActor
final class RecordingDecisionPresentationTests: XCTestCase {
    private var dialog: AppDialog {
        AppDialog(title: "保留这次录制吗？", message: "", layout: .recordingDecision,
            actions: [.init(id: "cancel", title: "取消", role: .cancel),
                      .init(id: "save", title: "保存项目", role: .primary)])
    }

    func testHiddenDecisionKeepsResponsePendingWithoutBlockingApplicationMenu() async {
        _ = NSApplication.shared
        let panel = DecisionPanel()
        let shown = expectation(description: "显示录制确认")
        panel.onPresent = { shown.fulfill() }
        panel.orderFront(nil)
        let id = UUID()
        var responses: [String?] = []
        AppDialogPresenter.present(dialog, relativeTo: panel, id: id) {
            responses.append($0.actionID)
        }
        await fulfillment(of: [shown], timeout: 2)
        defer { AppDialogPresenter.cancel(id: id); panel.close() }

        XCTAssertNil(NSApp.modalWindow)
        XCTAssertTrue(AppDialogPresenter.isPresenting)
        panel.orderOut(nil)
        XCTAssertTrue(responses.isEmpty)
        XCTAssertTrue(AppDialogPresenter.isPresenting)

        panel.orderFront(nil)
        panel.reply?(.init(actionID: "save"))
        panel.reply?(.init(actionID: "save"))
        XCTAssertEqual(responses.count, 1)
        XCTAssertEqual(responses.compactMap { $0 }, ["save"])
        XCTAssertFalse(AppDialogPresenter.isPresenting)
    }

    func testClosingOwnerResolvesPendingDecisionExactlyOnce() async {
        _ = NSApplication.shared
        let panel = DecisionPanel()
        let shown = expectation(description: "显示录制确认")
        panel.onPresent = { shown.fulfill() }
        panel.orderFront(nil)
        var count = 0
        AppDialogPresenter.present(dialog, relativeTo: panel) { _ in count += 1 }
        await fulfillment(of: [shown], timeout: 2)

        panel.close()
        panel.reply?(.init(actionID: "save"))
        XCTAssertEqual(count, 1)
        XCTAssertFalse(AppDialogPresenter.isPresenting)
    }
}

@MainActor
private final class DecisionPanel: NSPanel, RecordingDecisionHosting {
    var onPresent: (() -> Void)?
    var reply: (@MainActor (AppDialog.Response) -> Void)?

    init() {
        super.init(contentRect: NSRect(x: -10000, y: -10000, width: 100, height: 50),
            styleMask: .borderless, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
    }

    func presentRecordingDecision(_ dialog: AppDialog,
        respond: @escaping @MainActor (AppDialog.Response) -> Void) -> Bool {
        reply = respond
        onPresent?()
        return true
    }

    func cancelRecordingDecision() { reply?(.init(actionID: "cancel")) }
    func finishRecordingDecision() {}
}
