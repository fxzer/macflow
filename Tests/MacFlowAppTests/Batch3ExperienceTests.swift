import AppKit
import QuartzCore
import SwiftUI
import XCTest
@testable import MacFlowApp

@MainActor
final class Batch3ExperienceTests: XCTestCase {
    private var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testEveryMotionTokenDisablesAnimationForReduceMotion() {
        for kind in SpringMotion.Kind.allCases {
            XCTAssertNil(SpringMotion.animation(kind, reduceMotion: true), "\(kind)")
            if !SpringMotion.reducesMotion {
                XCTAssertNotNil(SpringMotion.animation(kind, reduceMotion: false), "\(kind)")
            }
            XCTAssertGreaterThan(kind.duration, 0)
            XCTAssertLessThanOrEqual(kind.duration, kind == .layout ? 0.38 : 0.24)
        }
        XCTAssertEqual(SpringMotion.layoutSpring.dampingRatio, 1)
        XCTAssertEqual(EditorControlFeedback.scale(pressed: true, enabled: true, reduceMotion: true), 1)
        XCTAssertEqual(EditorControlFeedback.scale(pressed: false, enabled: true, reduceMotion: false), 1)
        XCTAssertEqual(EditorControlFeedback.scale(pressed: true, enabled: false, reduceMotion: false), 1)
    }

    func testRecorderContentHandoffStartsBeforeOutgoingContentDisappears() {
        XCTAssertEqual(SpringMotion.contentInsertionDelay, 0)
        XCTAssertLessThan(SpringMotion.contentInsertionDelay, SpringMotion.Kind.removal.duration)
        // 退场结束前新内容已开始显示；入场覆盖旧实现的 120 到 140 ms 空档。
        for time in stride(from: 0.12, through: 0.14, by: 0.001) {
            XCTAssertGreaterThan(time - SpringMotion.contentInsertionDelay, 0)
        }
    }

    func testAllAppearanceEntrancesShareSystemDefaultWithoutOverwritingSavedChoice() throws {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: AppPreferences.appearancePreferenceKey)
        defer { defaults.set(previous, forKey: AppPreferences.appearancePreferenceKey) }
        defaults.removeObject(forKey: AppPreferences.appearancePreferenceKey)
        XCTAssertEqual(AppPreferences.appearancePreference, .system)
        XCTAssertEqual(AppAppearancePreference.defaultValue, .system)
        defaults.set("invalid", forKey: AppPreferences.appearancePreferenceKey)
        XCTAssertEqual(AppPreferences.appearancePreference, .system)
        for choice in AppAppearancePreference.allCases {
            defaults.set(choice.rawValue, forKey: AppPreferences.appearancePreferenceKey)
            XCTAssertEqual(AppPreferences.appearancePreference, choice)
        }
        for file in ["AppSettingsView.swift"] {
            let source = try String(contentsOf: repository.appendingPathComponent("Sources/MacFlowApp/\(file)"), encoding: .utf8)
            XCTAssertTrue(source.contains("= AppAppearancePreference.defaultValue"), file)
        }
    }

    func testAppearanceTransitionIncludesOrdinaryAndHistoryWindowsButExcludesSelectionOverlays() {
        _ = NSApplication.shared
        let ordinary = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 200, height: 120),
                                styleMask: [.titled], backing: .buffered, defer: false)
        let history = NSPanel(contentRect: ordinary.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        let selection = NSPanel(contentRect: ordinary.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        history.identifier = NSUserInterfaceItemIdentifier("macflow.project-history")
        for window in [ordinary, history, selection] {
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            window.orderBack(nil)
        }
        defer { [ordinary, history, selection].forEach { $0.close() } }
        XCTAssertTrue(WindowAppearanceTransition.participates(ordinary))
        XCTAssertTrue(WindowAppearanceTransition.participates(history))
        XCTAssertFalse(WindowAppearanceTransition.participates(selection))
        history.orderOut(nil)
        XCTAssertFalse(WindowAppearanceTransition.participates(history))
    }

    func testReducedWindowVisibilitySettlesImmediatelyAndInvalidatesOldRetirement() async {
        _ = NSApplication.shared
        let window = NSPanel(contentRect: CGRect(x: -10_000, y: -10_000, width: 100, height: 100),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        defer { window.close() }
        let transition = WindowVisibilityTransition()
        transition.present(window, reduceMotion: true)
        XCTAssertEqual(window.alphaValue, 1)
        XCTAssertTrue(window.isVisible)
        transition.hide(window, reduceMotion: true)
        XCTAssertEqual(window.alphaValue, 0)
        XCTAssertFalse(window.isVisible)
        transition.present(window, reduceMotion: true)
        var retired = false
        transition.hide(window, reduceMotion: false) { retired = true }
        let retiredImmediately = retired // 系统本身可能启用了 Reduce Motion。
        transition.present(window, reduceMotion: true)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(retired, retiredImmediately)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(window.alphaValue, 1)
        XCTAssertFalse(window.ignoresMouseEvents)
    }

    func testResumingPreviewRejectsRetirementThatAlreadySetTinySize() async throws {
        _ = NSApplication.shared
        let view = SharedRenderedPreviewNSView(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        let layer = try XCTUnwrap(view.layer as? CAMetalLayer)
        let request = PreviewLayerRetirementRequest(
            layer: layer,
            generation: view.previewRetirementGeneration.withLock { $0 },
            currentGeneration: view.previewRetirementGeneration
        )

        let beganRetirement: Bool = await withCheckedContinuation { continuation in
            view.renderQueue.async {
                let accepted = request.performIfCurrent {
                    request.layer?.drawableSize = CGSize(width: 2, height: 2)
                }
                continuation.resume(returning: accepted)
            }
        }
        XCTAssertTrue(beganRetirement)
        view.installPreviewBackingLayerIfNeeded()

        let resumedSize = CGSize(width: 640, height: 360)
        let result: (accepted: Bool, size: CGSize?) = await withCheckedContinuation { continuation in
            view.renderQueue.async {
                request.layer?.drawableSize = resumedSize
                let accepted = request.performIfCurrent {
                    request.layer?.drawableSize = CGSize(width: 2, height: 2)
                }
                continuation.resume(returning: (accepted, request.layer?.drawableSize))
            }
        }
        XCTAssertFalse(result.accepted)
        XCTAssertEqual(result.size, resumedSize)
    }

    func testToolbarTitleStaysCenteredAndNeverOverlapsActionsAtMinimumWindowWidth() {
        for width: CGFloat in [840, 900, 1_080, 1_440, 1_920] {
            // 含紧凑导出进度及英文标签的上界；保存状态只占固定图标宽度。
            for trailingWidth: CGFloat in [240, 300, 360] {
                for leadingWidth: CGFloat in [110, 140] {
                    let geometry = EditorToolbarGeometry(width: width, leadingWidth: leadingWidth, trailingWidth: trailingWidth)
                    XCTAssertEqual(geometry.title.midX, width / 2, accuracy: 0.001)
                    XCTAssertGreaterThanOrEqual(geometry.title.minX, geometry.leading.maxX + 8)
                    XCTAssertLessThanOrEqual(geometry.title.maxX, geometry.trailing.minX - 8)
                    XCTAssertGreaterThan(geometry.title.width, 0)
                    XCTAssertLessThanOrEqual(geometry.trailing.maxX, width - 12)
                }
            }
        }
    }

    func testSliderDisplayAndPastedValuesKeepTheirUnits() {
        let samples: [(EditorSliderValueFormat, Double, String)] = [
            (.points, 38.2, "38px"), (.percent, 0.38, "38%"),
            (.multiplier, 1.6, "1.6×"), (.degrees, 180, "180°"), (.seconds, 0.7, "0.7s"),
        ]
        for (format, value, text) in samples {
            XCTAssertEqual(format.text(for: value), text)
            XCTAssertEqual(format.value(from: text) ?? -.infinity, format == .points ? 38 : value, accuracy: 0.001)
            XCTAssertFalse(format.editingText(for: value).contains("px"))
        }
        XCTAssertNil(EditorSliderValueFormat.points.value(from: "NaNpx"))
        XCTAssertEqual(EditorPreviewResolutionMode.allCases, [.low, .full])
    }

    func testCanonicalTerminologyExistsInBothLocalizationsAndOldTermsAreGone() throws {
        let keys = ["偏好设置…", "使用引导", "使用引导…", "前往系统设置", "前往系统设置：%@",
                    "在访达中显示", "在访达中显示导出文件", "流畅预览", "完整分辨率",
                    "恢复 ⌥R 默认快捷键", "导出项目源文件…", "录制历史", "项目目录"]
        for language in ["en", "zh-Hans"] {
            let url = repository.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
            let data = try Data(contentsOf: url)
            let table = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
            for key in keys { XCTAssertNotNil(table[key], "\(language): \(key)") }
        }
        let obsolete = ["\"设置…\"", "首次使用引导", "在 Finder 中显示", "Ctrl+R", "清晰预览", "导出源文件…", "前往授权", "打开录屏权限设置"]
        let sources = try FileManager.default.contentsOfDirectory(at: repository.appendingPathComponent("Sources/MacFlowApp"), includingPropertiesForKeys: nil)
        for file in sources where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            for term in obsolete { XCTAssertFalse(source.contains(term), "\(file.lastPathComponent): \(term)") }
        }
    }

    func testPreviewVisibilityPolicySuspendsOnlyWhenHiddenMiniaturizedOrOccluded() {
        XCTAssertFalse(PreviewPresentationVisibilityPolicy.shouldSuspend(
            hasWindow: true, isMiniaturized: false, isVisible: true, isApplicationHidden: false
        ))
        XCTAssertTrue(PreviewPresentationVisibilityPolicy.shouldSuspend(
            hasWindow: false, isMiniaturized: false, isVisible: true, isApplicationHidden: false
        ))
        XCTAssertTrue(PreviewPresentationVisibilityPolicy.shouldSuspend(
            hasWindow: true, isMiniaturized: true, isVisible: true, isApplicationHidden: false
        ))
        XCTAssertTrue(PreviewPresentationVisibilityPolicy.shouldSuspend(
            hasWindow: true, isMiniaturized: false, isVisible: false, isApplicationHidden: false
        ))
        XCTAssertTrue(PreviewPresentationVisibilityPolicy.shouldSuspend(
            hasWindow: true, isMiniaturized: false, isVisible: true, isApplicationHidden: true
        ))
    }
}
