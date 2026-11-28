import AppKit
import CoreImage
import XCTest
@testable import MacFlowApp
@testable import RecorderCore

@MainActor
final class OpeningSequenceDirectionTests: XCTestCase {
    private var repository: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func testOpeningSequenceLegacyDecodeAndModernRoundTrip() throws {
        let legacyJSON = """
        {
          "isEnabled": true,
          "preset": "轻 3D",
          "motionCurve": "swift",
          "duration": 1.8,
          "stagger": 0.16,
          "includedElements": ["屏幕"],
          "elementOrder": ["屏幕", "摄像头", "贴图"]
        }
        """
        let legacy = try JSONDecoder().decode(
            OpeningSequence.self,
            from: Data(legacyJSON.utf8)
        )
        XCTAssertEqual(legacy.direction, .left)

        let modern = OpeningSequence(
            isEnabled: true,
            preset: .focusIn,
            direction: .top
        )
        let encoded = try JSONEncoder().encode(modern)
        let decoded = try JSONDecoder().decode(OpeningSequence.self, from: encoded)
        XCTAssertEqual(decoded.preset, .focusIn)
        XCTAssertEqual(decoded.direction, .top)
        XCTAssertEqual(OpeningSequence().direction, .bottom)
    }

    func testOpeningDirectionsEnterFromExpectedSidesCentered() {
        var baseProject = RecorderProject()
        baseProject.canvas.padding = 80
        baseProject.openingSequence.isEnabled = false
        let resting = FrameSceneEvaluator.scene(
            project: baseProject,
            time: 0,
            canvasSize: CompositionSize(width: 1920, height: 1080),
            sourceAspectRatio: 16.0 / 9.0
        ).screen.finalRect

        func openingRect(preset: OpeningSequencePreset, direction: OpeningDirection) -> CompositionRect {
            var project = baseProject
            project.openingSequence.isEnabled = true
            project.openingSequence.preset = preset
            project.openingSequence.direction = direction
            project.openingSequence.duration = 1.6
            return FrameSceneEvaluator.scene(
                project: project,
                time: 0.1,
                canvasSize: CompositionSize(width: 1920, height: 1080),
                sourceAspectRatio: 16.0 / 9.0
            ).screen.finalRect
        }

        for preset in [OpeningSequencePreset.sideSlide, .light3D] {
            let fromTop = openingRect(preset: preset, direction: .top)
            XCTAssertEqual(fromTop.midX, resting.midX, accuracy: 1, "\(preset) top must stay horizontally centered")
            XCTAssertLessThan(fromTop.midY, resting.midY - 50)

            let fromBottom = openingRect(preset: preset, direction: .bottom)
            XCTAssertEqual(fromBottom.midX, resting.midX, accuracy: 1, "\(preset) bottom must stay horizontally centered")
            XCTAssertGreaterThan(fromBottom.midY, resting.midY + 50)

            let fromRight = openingRect(preset: preset, direction: .right)
            XCTAssertGreaterThan(fromRight.midX, resting.midX + 50)

            let centered = openingRect(preset: preset, direction: .center)
            XCTAssertEqual(centered.midX, resting.midX, accuracy: 1, "\(preset) center must stay horizontally centered")
        }
    }

    func testFocusInProducesBlurDuringOpeningAndSharpensAtCompletion() {
        var project = RecorderProject()
        project.openingSequence = OpeningSequence(
            isEnabled: true,
            preset: .focusIn,
            direction: .center,
            duration: 1.5
        )
        let midScene = FrameSceneEvaluator.scene(
            project: project,
            time: 0.2,
            canvasSize: CompositionSize(width: 1920, height: 1080),
            sourceAspectRatio: 16.0 / 9.0
        )
        XCTAssertGreaterThan(midScene.screen.openingBlurRadius, 1)

        let settledScene = FrameSceneEvaluator.scene(
            project: project,
            time: 1.5,
            canvasSize: CompositionSize(width: 1920, height: 1080),
            sourceAspectRatio: 16.0 / 9.0
        )
        XCTAssertEqual(settledScene.screen.openingBlurRadius, 0, accuracy: 0.001)
    }

    func testCurtainRevealRendersDirectionallyAndCompletes() throws {
        let canvas = CompositionSize(width: 640, height: 360)
        let screenImage = CIImage(color: CIColor(red: 0.95, green: 0.25, blue: 0.2)).cropped(
            to: CGRect(x: 0, y: 0, width: 640, height: 360)
        )
        let context = CIContext(options: nil)

        func renderRep(direction: OpeningDirection, time: TimeInterval) throws -> (NSBitmapImageRep, CompositionRect) {
            var project = RecorderProject()
            project.canvas.padding = 40
            project.canvas.backgroundSource = .pattern(.obsidianGrid)
            project.canvas.shadowStrength = 0
            project.openingSequence = OpeningSequence(
                isEnabled: true,
                preset: .curtainReveal,
                direction: direction,
                motionCurve: .smooth,
                duration: 1.0
            )
            let scene = FrameSceneEvaluator.scene(
                project: project,
                time: time,
                canvasSize: canvas,
                sourceAspectRatio: 16.0 / 9.0
            )
            let rendered = SharedFrameRenderer.render(
                scene: scene,
                resources: SharedFrameRenderResources(screen: screenImage)
            )
            let cgImage = try XCTUnwrap(context.createCGImage(rendered, from: CGRect(x: 0, y: 0, width: 640, height: 360)))
            return (NSBitmapImageRep(cgImage: cgImage), scene.screen.finalRect)
        }

        // Top reveal at early progress: top edge inside card is already redder than bottom edge.
        let (topRep, topRect) = try renderRep(direction: .top, time: 0.4)
        let topSample = try XCTUnwrap(topRep.colorAt(x: Int(topRect.midX), y: Int(topRect.y + 12))?.usingColorSpace(.sRGB))
        let bottomSample = try XCTUnwrap(topRep.colorAt(x: Int(topRect.midX), y: Int(topRect.y + topRect.height - 12))?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(topSample.redComponent, bottomSample.redComponent + 0.2)

        // Bottom reveal at early progress: bottom edge is redder than top edge.
        let (bottomRep, bottomRect) = try renderRep(direction: .bottom, time: 0.4)
        let bTopSample = try XCTUnwrap(bottomRep.colorAt(x: Int(bottomRect.midX), y: Int(bottomRect.y + 12))?.usingColorSpace(.sRGB))
        let bBottomSample = try XCTUnwrap(bottomRep.colorAt(x: Int(bottomRect.midX), y: Int(bottomRect.y + bottomRect.height - 12))?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(bBottomSample.redComponent, bTopSample.redComponent + 0.2)

        // Center reveal at early progress: center is redder than corner.
        let (centerRep, centerRect) = try renderRep(direction: .center, time: 0.35)
        let cMid = try XCTUnwrap(centerRep.colorAt(x: Int(centerRect.midX), y: Int(centerRect.midY))?.usingColorSpace(.sRGB))
        let cCorner = try XCTUnwrap(centerRep.colorAt(x: Int(centerRect.x + 8), y: Int(centerRect.y + 8))?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(cMid.redComponent, cCorner.redComponent + 0.2)
    }

    func testOpeningLocalizationKeysExist() throws {
        let keys = ["滑入", "光学合焦", "揭幕", "更换开场方向", "方向", "居中", "从上", "从下", "从左", "从右"]
        for language in ["en", "zh-Hans"] {
            let url = repository.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
            let data = try Data(contentsOf: url)
            let table = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
            for key in keys {
                XCTAssertNotNil(table[key], "\(language): missing key \(key)")
            }
        }
    }

    func testOpeningStageLayoutCentersWhenContentPositionIsCenteredAndTracksAuthoredLayout() {
        let stageSize = CGSize(width: 280, height: 172)
        var project = RecorderProject()
        project.canvas.contentPosition = NormalizedPoint(x: 0.5, y: 0.5)
        project.canvas.contentScale = 1.0

        let centered = EditorOpeningStageLayout.compute(
            in: stageSize,
            project: project,
            screenImage: nil
        )
        XCTAssertEqual(centered.screenCenter.x, stageSize.width / 2, accuracy: 0.001)
        XCTAssertEqual(centered.screenCenter.y, stageSize.height / 2, accuracy: 0.001)

        let topMargin = centered.screenCenter.y - centered.screenSize.height / 2
        let bottomMargin = stageSize.height - (centered.screenCenter.y + centered.screenSize.height / 2)
        let leftMargin = centered.screenCenter.x - centered.screenSize.width / 2
        let rightMargin = stageSize.width - (centered.screenCenter.x + centered.screenSize.width / 2)
        XCTAssertEqual(topMargin, bottomMargin, accuracy: 0.001)
        XCTAssertEqual(leftMargin, rightMargin, accuracy: 0.001)

        // When user moves content position and camera position, stage tracks both.
        project.canvas.contentPosition = NormalizedPoint(x: 0.25, y: 0.20)
        project.canvas.contentScale = 0.75
        project.camera.position = NormalizedPoint(x: 0.1, y: 0.9)
        project.camera.roundness = 0.0
        let custom = EditorOpeningStageLayout.compute(
            in: stageSize,
            project: project,
            screenImage: nil
        )
        XCTAssertLessThan(custom.screenCenter.x, centered.screenCenter.x)
        XCTAssertLessThan(custom.screenCenter.y, centered.screenCenter.y)
        XCTAssertEqual(custom.screenSize.width, centered.screenSize.width * 0.75, accuracy: 0.001)
        XCTAssertLessThan(custom.cameraCenter.x, stageSize.width * 0.3)
        XCTAssertGreaterThan(custom.cameraCenter.y, stageSize.height * 0.7)
        XCTAssertEqual(custom.cameraCornerRadius, 0, accuracy: 0.001)
    }

    func testOpeningDisabledByDefaultAndImplicitLastUsedStyleDoesNotEnableIt() {
        XCTAssertFalse(RecorderProject().openingSequence.isEnabled)
        XCTAssertFalse(OpeningSequence().isEnabled)

        var source = RecorderProject()
        source.openingSequence = OpeningSequence(
            isEnabled: true,
            preset: .focusIn,
            direction: .top,
            duration: 1.8
        )
        var snapshot = EditorStylePreset(name: "上次使用", project: source)
        snapshot.formatVersion = 1
        snapshot.opening?.isEnabled = false

        let applied = snapshot.applying(to: RecorderProject())
        XCTAssertFalse(applied.openingSequence.isEnabled)
        XCTAssertEqual(applied.openingSequence.preset, .focusIn)
        XCTAssertEqual(applied.openingSequence.direction, .top)
        XCTAssertEqual(applied.openingSequence.duration, 1.8, accuracy: 0.001)
    }
}
