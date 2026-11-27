import AppKit
import CoreImage
import XCTest
@testable import MacFlowApp
@testable import RecorderCore

@MainActor
final class Batch1AuditFixesTests: XCTestCase {
    private var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testKnobDragSupportsVerticalFromCenterAndCircularOuterOrbit() {
        let center = CGPoint(x: 26, y: 26)

        // Vertical drag straight up through knob center must increase smoothly.
        var verticalUp = EditorKnobDragState(fraction: 0.25, point: center, center: center)
        let afterUp = verticalUp.update(point: CGPoint(x: center.x, y: center.y - 70), fine: false)
        XCTAssertEqual(afterUp, 0.75, accuracy: 0.001)

        // Vertical drag straight down with Shift fine mode scales by 0.2.
        let afterFineDown = verticalUp.update(point: CGPoint(x: center.x, y: center.y - 70 + 70), fine: true)
        XCTAssertEqual(afterFineDown, 0.65, accuracy: 0.001)

        // Circular clockwise drag around the outer ring (9 o'clock -> 12 o'clock -> 3 o'clock = 180°).
        var circular = EditorKnobDragState(fraction: 0.1, point: CGPoint(x: center.x - 22, y: center.y), center: center)
        _ = circular.update(point: CGPoint(x: center.x, y: center.y - 22), fine: false)
        let afterHalfTurn = circular.update(point: CGPoint(x: center.x + 22, y: center.y), fine: false)
        XCTAssertEqual(afterHalfTurn, 0.1 + 180.0 / EditorKnobDragState.sweepAngle, accuracy: 0.01)
    }

    func testWindowMockupLargeOuterRadiusCapsAndKeepsTrafficLightsVisible() throws {
        var project = RecorderProject()
        project.canvas.padding = 100
        project.canvas.screenFrame = .windowLight
        project.canvas.screenFrameScale = 1
        project.canvas.screenFrameToolbarScale = 0.9
        project.canvas.screenFrameOuterCornerRadius = 122

        let scene = FrameSceneEvaluator.scene(
            project: project,
            time: 0,
            canvasSize: CompositionSize(width: 1920, height: 1080),
            sourceAspectRatio: 16.0 / 9.0
        )
        guard case let .chrome(chrome) = scene.screen.decoration else {
            return XCTFail("Expected window chrome decoration")
        }
        XCTAssertLessThanOrEqual(chrome.outerCornerRadius, chrome.toolbarRect.height * 0.85 + 0.001)

        // Render and verify the red traffic light center pixel is actually painted in the toolbar.
        let screen = CIImage(color: CIColor(red: 0.2, green: 0.25, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let rendered = SharedFrameRenderer.render(
            scene: scene,
            resources: SharedFrameRenderResources(screen: screen)
        )
        let context = CIContext(options: nil)
        let cgImage = try XCTUnwrap(context.createCGImage(rendered, from: CGRect(x: 0, y: 0, width: 1920, height: 1080)))
        let rep = NSBitmapImageRep(cgImage: cgImage)

        let toolbarTop = Int(chrome.toolbarRect.y.rounded())
        let toolbarBottom = Int((chrome.toolbarRect.y + chrome.toolbarRect.height).rounded())
        let scanMaxX = Int((chrome.toolbarRect.x + chrome.toolbarRect.height * 2.2).rounded())
        let scanMinX = Int(chrome.toolbarRect.x.rounded())
        var foundRedTrafficLight = false
        for y in toolbarTop...toolbarBottom {
            for x in scanMinX...scanMaxX {
                if let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                   color.redComponent > 0.75, color.greenComponent < 0.50, color.blueComponent < 0.50 {
                    foundRedTrafficLight = true
                    break
                }
            }
            if foundRedTrafficLight { break }
        }
        XCTAssertTrue(foundRedTrafficLight, "Red traffic light pixel was clipped or missing")
    }

    func testDeviceMockupKeepsContentCornerRadiusConcentricWithOuterFrame() throws {
        XCTAssertEqual(ScreenFrameStyle.devicePhone.defaults.outerRadius - ScreenFrameStyle.devicePhone.defaults.contentRadius, 22, accuracy: 0.001)

        var project = RecorderProject()
        project.canvas.padding = 100
        project.canvas.screenFrame = .devicePhone
        project.canvas.screenFrameScale = 0.9
        project.canvas.screenFrameOuterCornerRadius = 64
        project.canvas.screenFrameContentCornerRadius = 147

        let scene = FrameSceneEvaluator.scene(
            project: project,
            time: 0,
            canvasSize: CompositionSize(width: 1920, height: 1080),
            sourceAspectRatio: 16.0 / 9.0
        )
        guard case let .chrome(chrome) = scene.screen.decoration else {
            return XCTFail("Expected device chrome decoration")
        }
        let bezel = chrome.contentRect.x - chrome.outerRect.x
        XCTAssertGreaterThan(bezel, 0)
        XCTAssertLessThanOrEqual(chrome.contentCornerRadius, max(chrome.outerCornerRadius - bezel, 0) + 0.001)
    }

    func testCyberDriftGridGlowIsNotOccludedByOpaqueGridBackground() throws {
        let rect = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let background = SharedFrameRenderer.backgroundImage(
            scene: FrameBackgroundScene(
                source: .dynamicFlow(.cyberDriftGrid),
                blurRadius: 0,
                patternScale: 1,
                patternOpacity: 1
            ),
            canvasRect: rect,
            wallpaperSource: nil,
            time: 0
        )
        let context = CIContext(options: nil)
        let cgImage = try XCTUnwrap(context.createCGImage(background, from: rect))
        let rep = NSBitmapImageRep(cgImage: cgImage)

        // At time = 0, cos(0) = 1 moves the radial glow upward from midY; sample near glow center vs far bottom-left corner.
        let glowCenterY = Int((rect.height - (rect.midY + rect.height * 0.08)).rounded())
        let glowColor = try XCTUnwrap(rep.colorAt(x: Int(rect.midX), y: glowCenterY)?.usingColorSpace(.sRGB))
        let cornerColor = try XCTUnwrap(rep.colorAt(x: 8, y: 8)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(glowColor.redComponent, cornerColor.redComponent + 0.05)
        XCTAssertGreaterThan(glowColor.redComponent, glowColor.blueComponent + 0.04)
    }

    func testZoomEasingShortNamesExistInBothLocalizations() throws {
        let keys = ["缓动曲线", "线性", "二次", "三次", "五次", "弹簧", "自定义",
                    "控制点 X1", "控制点 Y1", "控制点 X2", "控制点 Y2",
                    "上下或绕圈拖动 · Option 滚动 · Shift 精调"]
        for language in ["en", "zh-Hans"] {
            let url = repository.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
            let data = try Data(contentsOf: url)
            let table = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
            for key in keys {
                XCTAssertNotNil(table[key], "\(language): missing key \(key)")
            }
        }
    }
}
