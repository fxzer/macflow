import CoreImage
import XCTest
@testable import MacFlowApp
import RecorderCore

final class PerspectivePatternTests: XCTestCase {
    private let context = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])

    func testCanvasSettingDecodesLegacyProjectsAndReachesFrameScene() throws {
        let legacy = try JSONDecoder().decode(CanvasStyle.self, from: Data(#"{"patternAnimated":true}"#.utf8))
        XCTAssertFalse(legacy.patternPerspective3D)
        XCTAssertTrue(legacy.patternAnimated)
        XCTAssertTrue(legacy.patternMovesUp)
        XCTAssertTrue(CanvasStyle().patternMovesUp)
        for animated in [false, true] {
            let data = Data("{\"patternPerspective3D\":true,\"patternAnimated\":\(animated)}".utf8)
            let oldPerspective = try JSONDecoder().decode(CanvasStyle.self, from: data)
            XCTAssertEqual(oldPerspective.patternMovesUp, animated)
            XCTAssertEqual(oldPerspective.patternAnimated, animated)
        }
        var project = RecorderProject()
        project.canvas.backgroundSource = .pattern(.obsidianGrid)
        project.canvas.patternPerspective3D = true
        project.canvas.patternMovesUp = false
        project.canvas.patternAnimated = true
        project.canvas = try JSONDecoder().decode(CanvasStyle.self, from: JSONEncoder().encode(project.canvas))
        XCTAssertTrue(project.canvas.patternPerspective3D)
        XCTAssertFalse(project.canvas.patternMovesUp)
        let scene = background(of: project)
        XCTAssertTrue(scene.patternPerspective3D)
        XCTAssertTrue(scene.patternAnimated)
        XCTAssertFalse(scene.patternMovesUp)
    }

    func testPreparedCacheReusesStaticPerspectiveAndInvalidatesWhenToggleChanges() throws {
        let size = CompositionSize(width: 640, height: 360)
        var cache = PreviewPreparedBackgroundCache()
        var scene = FrameBackgroundScene(source: .pattern(.obsidianGrid), blurRadius: 0, patternPerspective3D: true)
        func prepared() -> CIImage? {
            cache.image(scene: scene, canvasSize: size, wallpaperSource: nil, wallpaperRevision: 0)
        }

        XCTAssertFalse(scene.isAnimated)
        let perspective = try XCTUnwrap(prepared())
        XCTAssertTrue(perspective === prepared())
        scene.patternPerspective3D = false
        let flat = try XCTUnwrap(prepared())
        XCTAssertFalse(perspective === flat)
        XCTAssertTrue(flat === prepared())
        scene.patternPerspective3D = true
        let recalculated = try XCTUnwrap(prepared())
        XCTAssertFalse(flat === recalculated)
        XCTAssertEqual(raster(perspective), raster(recalculated))
        scene.patternAnimated = true
        XCTAssertTrue(scene.isAnimated)
        XCTAssertNil(prepared())
        scene.patternAnimated = false
        scene.patternMovesUp = true
        XCTAssertTrue(scene.isAnimated)
        XCTAssertNil(prepared())
        scene.patternPerspective3D = false
        XCTAssertFalse(scene.isAnimated)
        XCTAssertNotNil(prepared())
    }

    func testPreparedCacheInvalidatesBlurWhenWallpaperRevisionChanges() throws {
        let rect = CGRect(x: 0, y: 0, width: 128, height: 72)
        let size = CompositionSize(width: rect.width, height: rect.height)
        let scene = FrameBackgroundScene(
            source: .systemImage(absolutePath: "/wallpaper.heic"), blurRadius: 4
        )
        var cache = PreviewPreparedBackgroundCache()
        let before = try XCTUnwrap(cache.image(
            scene: scene, canvasSize: size,
            wallpaperSource: CIImage(color: .blue).cropped(to: rect), wallpaperRevision: 1
        ))
        let after = try XCTUnwrap(cache.image(
            scene: scene, canvasSize: size,
            wallpaperSource: CIImage(color: .red).cropped(to: rect), wallpaperRevision: 2
        ))

        XCTAssertEqual(cache.wallpaperBlurComputeCount, 2)
        XCTAssertGreaterThan(difference(raster(before), raster(after)), 0.1)
    }

    func testPerspectiveMotionAndSpotlightRenderIndependently() {
        let rect = CGRect(x: 0, y: 0, width: 640, height: 360)
        let still = FrameBackgroundScene(source: .pattern(.obsidianGrid), blurRadius: 0, patternPerspective3D: true)
        var motion = still
        motion.patternMovesUp = true
        var light = still
        light.patternAnimated = true
        var combined = light
        combined.patternMovesUp = true
        func pixels(_ scene: FrameBackgroundScene, at time: Double) -> [UInt8] {
            raster(image(scene, in: rect, time: time))
        }

        let staticPixels = pixels(still, at: 0)
        let litFrame = pixels(light, at: 0.5)
        let movingFrame = pixels(motion, at: 0.5)
        XCTAssertEqual(staticPixels, pixels(still, at: 0.5))
        XCTAssertEqual(staticPixels, pixels(motion, at: 0))
        XCTAssertGreaterThan(difference(staticPixels, movingFrame), 0.002)
        XCTAssertEqual(pixels(light, at: 0), pixels(combined, at: 0))
        XCTAssertGreaterThan(difference(pixels(light, at: 0), litFrame), 0.002)
        XCTAssertGreaterThan(difference(litFrame, pixels(combined, at: 0.5)), 0.002)
        motion.patternSpotlightColor = HexColor(rgb24: 0xF4_72_B6)
        XCTAssertEqual(movingFrame, pixels(motion, at: 0.5))

        var flat = FrameBackgroundScene(source: .pattern(.isometricMesh), blurRadius: 0, patternAnimated: true)
        let legacyFlat = pixels(flat, at: 0.5)
        flat.patternMovesUp = true
        XCTAssertEqual(legacyFlat, pixels(flat, at: 0.5))
    }

    func testEveryPresetDrawsOpaquePerspectiveAtEveryAspectRatio() {
        XCTAssertEqual(BackgroundPatternPreset.allCases.count, 6)
        let sizes = [CGSize(width: 640, height: 360), CGSize(width: 360, height: 640), CGSize(width: 480, height: 480)]
        for preset in BackgroundPatternPreset.allCases {
            for size in sizes {
                let rect = CGRect(origin: CGPoint(x: 13, y: 9), size: size)
                let scene = FrameBackgroundScene(source: .pattern(preset), blurRadius: 0, patternPerspective3D: true)
                var flat = scene
                flat.patternPerspective3D = false
                var withoutPattern = scene
                withoutPattern.patternOpacity = 0
                let perspective = image(scene, in: rect)
                XCTAssertEqual(perspective.extent, rect)
                let actual = raster(perspective)
                let contrast = difference(actual, raster(image(withoutPattern, in: rect)))
                XCTAssertGreaterThan(contrast, 0.001, "\(preset.rawValue) \(size)")
                XCTAssertGreaterThan(
                    difference(actual, raster(image(flat, in: rect))), contrast * 0.7,
                    "\(preset.rawValue) \(size)"
                )
                let width = Int(size.width)
                let height = Int(size.height)
                for pixel in [0, width - 1, width * (height - 1), width * height - 1] {
                    XCTAssertEqual(actual[pixel * 4 + 3], 255, "\(preset.rawValue) \(size)")
                }
                XCTAssertEqual(actual, raster(image(scene, in: rect, time: 1)))
            }
        }
    }

    func testAllAnimatedPresetsChangeAcrossEachSamplePair() throws {
        let rect = CGRect(x: 0, y: 0, width: 640, height: 360)
        for preset in BackgroundPatternPreset.allCases {
            let scene = FrameBackgroundScene(
                source: .pattern(preset), blurRadius: 0,
                patternAnimated: true, patternPerspective3D: true, patternMovesUp: true
            )
            let times = [0.0, 0.5, 1.0]
            let frames = times.map { raster(image(scene, in: rect, time: $0)) }
            var staticScene = scene
            staticScene.patternAnimated = false
            staticScene.patternMovesUp = false
            var withoutPattern = staticScene
            withoutPattern.patternOpacity = 0
            let contrast = difference(raster(image(staticScene, in: rect)), raster(image(withoutPattern, in: rect)))
            // 独立验证纹理位移，避免聚光灯扫掠掩盖纹理静止。
            let masks = try times.map {
                raster(try XCTUnwrap(PerspectivePatternRenderer.mask(
                    preset: preset, canvas: rect, defaultSpacing: 40, scaleRatio: 1, time: $0
                )))
            }
            for (a, b) in [(0, 1), (1, 2), (0, 2)] {
                XCTAssertGreaterThan(difference(frames[a], frames[b]), contrast * 0.5, "\(preset.rawValue) \(a) \(b)")
                XCTAssertGreaterThan(difference(masks[a], masks[b]), 0.004, "\(preset.rawValue) \(a) \(b)")
            }
        }
    }

    func testPerspectiveMeshesUsePlaybackCadenceInIdlePreviewAndMiniature() {
        for preset in BackgroundPatternPreset.allCases {
            let isMesh = preset == .isometricMesh || preset == .lightIsometricMesh
            XCTAssertEqual(PreviewAnimationCadence.patternFramesPerSecond(preset: preset, movesInPerspective: true),
                           isMesh ? 60 : 30)
            XCTAssertEqual(PreviewAnimationCadence.patternFramesPerSecond(preset: preset, movesInPerspective: false), 30)
        }
    }

    func testBothPerspectiveMeshesAdvanceThroughLoopWithoutAJump() throws {
        let rect = CGRect(x: 0, y: 0, width: 640, height: 360)
        let spacing: CGFloat = 96
        let vanishingDistance = rect.height / 2 + 1.6 * rect.height
        for preset in [BackgroundPatternPreset.isometricMesh, .lightIsometricMesh] {
            var previousY: Double?
            // 跟踪居中菱形交点，连续采样跨过约 1.11 秒的第一处取模边界。
            for frame in 60...74 {
                let time = Double(frame) / 60
                let v = time * 0.9 * spacing
                let y = rect.midY + (0.65 * v) / (1 + 0.65 * v / vanishingDistance)
                let strip = CGRect(x: rect.midX - 1, y: floor(y) - 4, width: 2, height: 9)
                let mask = try XCTUnwrap(PerspectivePatternRenderer.mask(
                    preset: preset, canvas: rect, defaultSpacing: spacing, scaleRatio: 1, time: time
                ))
                let pixels = raster(mask.cropped(to: strip))
                var total: Double = 0
                var moment: Double = 0
                for row in 0..<Int(strip.height) {
                    let weight = Double(pixels[row * 8]) + Double(pixels[row * 8 + 4])
                    total += weight
                    moment += weight * (strip.maxY - Double(row) - 0.5)
                }
                XCTAssertGreaterThan(total, 0)
                let measuredY = moment / total
                XCTAssertEqual(measuredY, y, accuracy: 0.45)
                if let previousY { XCTAssertGreaterThan(measuredY, previousY) }
                previousY = measuredY
            }
        }
    }

    func testPerspectiveSpacingGrowsFasterThanLineWidthAndDotRadius() throws {
        let canvas = CGRect(x: 0, y: 0, width: 800, height: 480)
        let spacing: CGFloat = 80
        for ratio: CGFloat in [1, 4] {
            let gridX = canvas.midX + spacing * ratio
            let grid = try XCTUnwrap(PerspectivePatternRenderer.mask(
                preset: .obsidianGrid, canvas: canvas, defaultSpacing: spacing, scaleRatio: ratio, time: 0
            ))
            let crossSection = CGRect(x: gridX - 12, y: canvas.midY, width: 24, height: 1)
            let width = meanLinearIntensity(grid.cropped(to: crossSection)) * crossSection.width
            XCTAssertEqual(width, 0.96 * sqrt(ratio), accuracy: 0.20)
            XCTAssertEqual(meanLinearIntensity(grid.cropped(to: crossSection.offsetBy(dx: -24, dy: 0))), 0)

            let dots = try XCTUnwrap(PerspectivePatternRenderer.mask(
                preset: .midnightDots, canvas: canvas, defaultSpacing: spacing, scaleRatio: ratio, time: 0.5 / 0.9
            ))
            let dotX = canvas.midX + spacing * ratio / 2
            let dotRegion = CGRect(x: dotX - 15, y: canvas.midY - 15, width: 30, height: 30)
            let dotArea = meanLinearIntensity(dots.cropped(to: dotRegion)) * dotRegion.width * dotRegion.height
            XCTAssertEqual(sqrt(dotArea / .pi), 3.6 * sqrt(ratio), accuracy: 0.28)
        }
    }

    func testGridRowsStayLevelAndMoveUpFasterNearTheBottom() throws {
        let rect = CGRect(x: 0, y: 0, width: 640, height: 480)
        let step: CGFloat = 44
        func mask(at time: Double) throws -> [UInt8] {
            raster(try XCTUnwrap(PerspectivePatternRenderer.mask(
                preset: .obsidianGrid, canvas: rect, defaultSpacing: step, scaleRatio: 1, time: time
            )))
        }
        let width = Int(rect.width)
        let height = Int(rect.height)
        let initial = try mask(at: 0)
        let advanced = try mask(at: 0.24)
        func intensity(_ frame: [UInt8], x: Int, y: Int) -> UInt8 {
            // RGBA8 位图从顶行开始存储，测量统一使用画布向上的 Y 坐标。
            frame[((height - 1 - y) * width + x) * 4]
        }
        func rows(_ frame: [UInt8], x: Int, band: Range<Int>) -> [Int] {
            band.filter { y in
                intensity(frame, x: x, y: y) > 105 && intensity(frame, x: x, y: y - 1) <= 105
            }
        }
        func spacing(_ rows: [Int]) throws -> Double {
            XCTAssertGreaterThan(rows.count, 2)
            return Double(try XCTUnwrap(rows.last) - XCTUnwrap(rows.first)) / Double(max(rows.count - 1, 1))
        }
        let lower = 35..<165
        let upper = 320..<445
        let centerX = width / 2
        let sampleX = centerX + 15
        let lowerRows = rows(initial, x: sampleX, band: lower)
        let upperRows = rows(initial, x: sampleX, band: upper)
        XCTAssertGreaterThan(try spacing(lowerRows), try spacing(upperRows) * 1.6)

        XCTAssertEqual(lowerRows, rows(initial, x: centerX - 15, band: lower))
        XCTAssertEqual(upperRows, rows(initial, x: centerX - 15, band: upper))

        let near = try XCTUnwrap(lowerRows.dropFirst().first)
        let far = try XCTUnwrap(upperRows.dropFirst().first)
        let nearAfter = try XCTUnwrap(rows(advanced, x: sampleX, band: (near - 10)..<(near + 12)).first)
        let farAfter = try XCTUnwrap(rows(advanced, x: sampleX, band: (far - 4)..<(far + 10)).first)
        XCTAssertGreaterThan(farAfter, far)
        XCTAssertGreaterThan(nearAfter - near, farAfter - far)

        func columns(_ frame: [UInt8]) -> [Int] {
            ((centerX - 90)..<(centerX + 90)).filter { x in
                intensity(frame, x: x, y: height / 2) > 105
                    && intensity(frame, x: x - 1, y: height / 2) <= 105
            }
        }
        let initialColumns = columns(initial)
        XCTAssertGreaterThan(initialColumns.count, 2)
        XCTAssertEqual(initialColumns, columns(advanced))
        XCTAssertEqual(initial, try mask(at: 1 / 0.9))
    }

    func testGridAndDotsMirrorAcrossCenterAndPortraitConvergesMoreStrongly() throws {
        func convergence(width: Int, height: Int) throws -> Double {
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            let spacing: CGFloat = 80
            for preset in [BackgroundPatternPreset.obsidianGrid, .midnightDots] {
                let mask = try XCTUnwrap(PerspectivePatternRenderer.mask(
                    preset: preset, canvas: rect, defaultSpacing: spacing, scaleRatio: 1, time: 0
                ))
                let mirror = mask.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.width, ty: 0))
                XCTAssertLessThan(difference(raster(mask), raster(mirror)), 0.0005, "\(preset.rawValue) \(rect.size)")
            }

            let grid = try XCTUnwrap(PerspectivePatternRenderer.mask(
                preset: .obsidianGrid, canvas: rect, defaultSpacing: spacing, scaleRatio: 1, time: 0
            ))
            let pixels = raster(grid)
            let centerX = width / 2
            func intensity(x: Int, y: Int) -> UInt8 {
                pixels[(y * width + x) * 4]
            }
            func columnDistance(nearRow row: Int) throws -> Double {
                let y = try XCTUnwrap((row..<(row + 12)).first { intensity(x: centerX + 16, y: $0) == 0 })
                XCTAssertGreaterThan(intensity(x: centerX, y: y), 105)
                XCTAssertGreaterThan(intensity(x: centerX - 1, y: y), 105)
                let x = try XCTUnwrap(((centerX + 16)..<(centerX + 130)).first { intensity(x: $0, y: y) > 105 })
                return Double(x - centerX)
            }
            return try columnDistance(nearRow: height * 7 / 8) / columnDistance(nearRow: height / 8)
        }

        let landscape = try convergence(width: 640, height: 360)
        let portrait = try convergence(width: 360, height: 640)
        XCTAssertGreaterThan(landscape, 1.3)
        XCTAssertGreaterThan(portrait, landscape + 0.15)
    }

    func testScaleOpacityAndSpotlightControlsWorkInPerspective() {
        let rect = CGRect(x: 0, y: 0, width: 600, height: 600)
        var scene = FrameBackgroundScene(
            source: .pattern(.obsidianGrid), blurRadius: 0, patternScale: 0.6,
            patternOpacity: 0, patternPerspective3D: true
        )
        let backdrop = raster(image(scene, in: rect))
        scene.patternOpacity = 0.5
        let half = raster(image(scene, in: rect))
        scene.patternOpacity = 1
        let full = raster(image(scene, in: rect))
        XCTAssertGreaterThan(difference(half, backdrop), 0.003)
        XCTAssertGreaterThan(difference(full, backdrop), difference(half, backdrop) * 1.3)
        scene.patternScale = 2.5
        XCTAssertGreaterThan(difference(full, raster(image(scene, in: rect))), 0.005)
        scene.patternAnimated = true
        let automatic = raster(image(scene, in: rect, time: 0.4))
        scene.patternSpotlightColor = HexColor(rgb24: 0xF4_72_B6)
        XCTAssertGreaterThan(difference(automatic, raster(image(scene, in: rect, time: 0.4))), 0.005)
        scene.patternOpacity = 0
        XCTAssertEqual(backdrop, raster(image(scene, in: rect, time: 0.4)))
    }

    func testLowAndFullResolutionKeepSimilarPatternContrast() {
        let low = CGRect(x: 0, y: 0, width: 600, height: 600)
        let full = CGRect(x: 0, y: 0, width: 1800, height: 1800)
        for preset in BackgroundPatternPreset.allCases {
            var scene = FrameBackgroundScene(source: .pattern(preset), blurRadius: 0, patternPerspective3D: true)
            let lowImage = image(scene, in: low)
            let downsampledFull = image(scene, in: full).clampedToExtent()
                .applyingFilter("CILanczosScaleTransform", parameters: [
                    kCIInputScaleKey: low.width / full.width,
                    kCIInputAspectRatioKey: 1.0,
                ]).cropped(to: low)
            scene.patternOpacity = 0
            // 在线性光域比较净对比度，Lanczos 振铃的正负偏差会相抵。
            let backdrop = meanLinearIntensity(image(scene, in: low))
            let lowContrast = abs(meanLinearIntensity(lowImage) - backdrop)
            let fullContrast = abs(meanLinearIntensity(downsampledFull) - backdrop)
            XCTAssertGreaterThan(lowContrast, 0.001, preset.rawValue)
            XCTAssertGreaterThan(fullContrast, lowContrast * 0.70, preset.rawValue)
            XCTAssertLessThan(fullContrast, lowContrast * 1.30, preset.rawValue)
        }
    }

    func testPerspectiveDoesNotAffectLegacyDynamicPresets() {
        let rect = CGRect(x: 0, y: 0, width: 320, height: 180)
        for preset in [DynamicBackgroundPreset.cyberDriftGrid, .starfieldDots] {
            var project = RecorderProject()
            project.canvas.backgroundSource = .dynamicFlow(preset)
            let original = image(background(of: project), in: rect, time: 0.5)
            project.canvas.patternPerspective3D = true
            XCTAssertEqual(raster(original), raster(image(background(of: project), in: rect, time: 0.5)))
        }
    }

    func testPerspectiveStringsExistInBothLanguages() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let keys = [
            "3D 透视", "纹理向画布上方收拢，底部更宽", "切换纹理 3D 透视", "纹理效果",
            "向上运动", "纹理沿透视面持续向上移动", "切换纹理向上运动",
            "动态聚光", "聚光灯在纹理上缓慢扫过", "切换纹理动态聚光",
        ]
        for language in ["en", "zh-Hans"] {
            let data = try Data(contentsOf: repository.appendingPathComponent("Resources/\(language).lproj/Localizable.strings"))
            let entries = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
            for key in keys {
                let value = try XCTUnwrap(entries[key], "\(language) \(key)")
                XCTAssertFalse(value.isEmpty)
                if language == "en" { XCTAssertNotEqual(value, key) }
            }
        }
    }

    func testStaticPerspectiveMasksClampNegativeTimeAndShareVectorPaths() throws {
        let rect = CGRect(x: 0, y: 0, width: 320, height: 180)
        let zeroMask = try XCTUnwrap(PerspectivePatternRenderer.mask(
            preset: .midnightDots, canvas: rect, defaultSpacing: 28, scaleRatio: 1, time: 0
        ))
        let negativeMask = try XCTUnwrap(PerspectivePatternRenderer.mask(
            preset: .midnightDots, canvas: rect, defaultSpacing: 28, scaleRatio: 1, time: -0.5
        ))
        XCTAssertEqual(raster(zeroMask), raster(negativeMask))

        for preset in BackgroundPatternPreset.allCases {
            let staticPaths = PerspectivePatternRenderer.vectorPaths(
                preset: preset, size: CGSize(width: 96, height: 96), step: 14, elementScale: 64, time: 0
            )
            let movedPaths = PerspectivePatternRenderer.vectorPaths(
                preset: preset, size: CGSize(width: 96, height: 96), step: 14, elementScale: 64, time: 0.4
            )
            XCTAssertFalse(staticPaths.isEmpty, preset.rawValue)
            XCTAssertTrue(staticPaths.contains { !$0.isEmpty }, preset.rawValue)
            XCTAssertNotEqual(staticPaths.map(\.boundingBox), movedPaths.map(\.boundingBox), preset.rawValue)
        }
    }

    private func background(of project: RecorderProject) -> FrameBackgroundScene {
        FrameSceneEvaluator.scene(
            project: project, time: 0, canvasSize: CompositionSize(width: 640, height: 360),
            sourceAspectRatio: 16.0 / 9.0
        ).background
    }

    private func image(_ scene: FrameBackgroundScene, in rect: CGRect, time: Double = 0) -> CIImage {
        SharedFrameRenderer.backgroundImage(scene: scene, canvasRect: rect, wallpaperSource: nil, time: time)
    }

    private func raster(_ image: CIImage) -> [UInt8] {
        let rect = image.extent
        let rowBytes = Int(rect.width) * 4
        var bytes = [UInt8](repeating: 0, count: rowBytes * Int(rect.height))
        context.render(
            image, toBitmap: &bytes, rowBytes: rowBytes, bounds: rect,
            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return bytes
    }

    private func difference(_ lhs: [UInt8], _ rhs: [UInt8]) -> Double {
        XCTAssertEqual(lhs.count, rhs.count)
        let total = zip(lhs, rhs).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return Double(total) / Double(lhs.count * 255)
    }

    private func meanLinearIntensity(_ image: CIImage) -> Double {
        let average = image.applyingFilter("CIAreaAverage", parameters: [
            kCIInputExtentKey: CIVector(cgRect: image.extent),
        ])
        var rgba = [Float](repeating: 0, count: 4)
        context.render(
            average, toBitmap: &rgba, rowBytes: 4 * MemoryLayout<Float>.size, bounds: average.extent,
            format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)
        )
        return Double((rgba[0] + rgba[1] + rgba[2]) / 3)
    }
}
