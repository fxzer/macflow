import Foundation
import RecorderCore
@testable import MacFlowApp
import XCTest

final class CustomWallpaperLibraryTests: XCTestCase {
    func testBackgroundTabsExposeThreeTopLevelAndThreeWallpaperCategories() {
        XCTAssertEqual(
            BackgroundPanelTab.allCases.map(\.rawValue),
            ["壁纸", "纹理", "渐变"]
        )
        XCTAssertEqual(
            WallpaperLibraryCategory.allCases.map(\.rawValue),
            ["静态", "动态", "自定义"]
        )
    }

    func testDisabledWallpaperRestoresAfterReopeningProject() throws {
        let packageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("macflow-background-toggle-\(UUID().uuidString).macflowproject")
        let session = RecordingSession(packageURL: packageURL)
        let assetsURL = packageURL.appendingPathComponent("assets")
        try FileManager.default.createDirectory(at: assetsURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: packageURL) }

        for source in [
            BackgroundSource.projectImage(relativePath: "assets/wallpaper-test.png"),
            .projectVideo(relativePath: "assets/background-video-test.mp4"),
        ] {
            let path = source.isVideo ? "assets/background-video-test.mp4" : "assets/wallpaper-test.png"
            let assetURL = packageURL.appendingPathComponent(path)
            try Data([1, 2, 3, 4]).write(to: assetURL)
            var project = RecorderProject()
            project.canvas.backgroundSource = source
            project.canvas.aspectRatio = .square
            project.canvas.backgroundBlur = 24
            project.canvas.setBackgroundEnabled(false)
            try ProjectStore.saveProject(project, session: session)

            var canvas = try ProjectOpenSnapshot.load(at: packageURL).project.canvas
            XCTAssertTrue(canvas.usesNoBackground)
            XCTAssertEqual(canvas.backgroundSourceBeforeDisabling, source)
            XCTAssertEqual(canvas.aspectRatio, .square)
            XCTAssertEqual(canvas.backgroundBlur, 24)
            let resolver = EditorWallpaperResolver(projectSession: session)
            let canRestore: (BackgroundSource) -> Bool = { resolver.resolve($0) != nil }
            canvas.setBackgroundEnabled(true, canRestore: canRestore)
            XCTAssertEqual(canvas.backgroundSource, source)
            XCTAssertNil(canvas.backgroundSourceBeforeDisabling)

            try FileManager.default.removeItem(at: assetURL)
            canvas.setBackgroundEnabled(false)
            canvas.setBackgroundEnabled(true, canRestore: canRestore)
            XCTAssertEqual(canvas.backgroundSource, .safeFallback)
            XCTAssertNil(canvas.backgroundSourceBeforeDisabling)
        }
    }

    func testExistingDisabledCanvasWithoutRememberedBackgroundCanEnable() throws {
        let data = Data(#"{"backgroundSource":{"kind":"none"}}"#.utf8)
        var canvas = try JSONDecoder().decode(CanvasStyle.self, from: data)
        XCTAssertTrue(canvas.usesNoBackground)
        canvas.setBackgroundEnabled(true)
        XCTAssertEqual(canvas.backgroundSource, .safeFallback)
    }

    func testDisabledBackgroundPresetUsesTargetProjectsBackgroundForRestoring() {
        var source = RecorderProject()
        source.canvas.backgroundSource = .projectImage(relativePath: "assets/wallpaper-source.png")
        source.canvas.setBackgroundEnabled(false)
        let preset = EditorStylePreset(name: "关闭背景预设", project: source)
        XCTAssertNil(preset.canvas.backgroundSourceBeforeDisabling)

        var target = RecorderProject()
        target.canvas.backgroundSource = .projectImage(relativePath: "assets/wallpaper-target.png")
        var canvas = preset.applying(to: target).canvas
        XCTAssertTrue(canvas.usesNoBackground)
        canvas.setBackgroundEnabled(true)
        XCTAssertEqual(canvas.backgroundSource, target.canvas.backgroundSource)
    }

    func testListAndRemoveCustomWallpapersInProjectAssets() throws {
        let packageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("macflow-custom-wallpaper-\(UUID().uuidString).macflowproject")
        try FileManager.default.createDirectory(at: packageURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: packageURL) }

        let session = RecordingSession(packageURL: packageURL)
        let sourceDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macflow-custom-src-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let imageSrc = sourceDir.appendingPathComponent("bg.png")
        let videoSrc = sourceDir.appendingPathComponent("loop.mp4")
        let overlaySrc = sourceDir.appendingPathComponent("sticker.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: imageSrc)
        try Data([0x00, 0x00, 0x00, 0x18]).write(to: videoSrc)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: overlaySrc)

        let olderImage = try ProjectStore.importWallpaper(from: imageSrc, session: session)
        let newerVideo = try ProjectStore.importBackgroundVideo(from: videoSrc, session: session)
        let overlay = try ProjectStore.importOverlayImage(from: overlaySrc, session: session)

        // Ensure deterministic creation order even within sub-second test runs.
        try FileManager.default.setAttributes(
            [.creationDate: Date(timeIntervalSince1970: 1_700_000_000)],
            ofItemAtPath: olderImage.url.path
        )
        try FileManager.default.setAttributes(
            [.creationDate: Date(timeIntervalSince1970: 1_700_000_100)],
            ofItemAtPath: newerVideo.url.path
        )

        let listed = ProjectStore.listCustomWallpapers(in: session)
        XCTAssertEqual(listed.map(\.relativePath), [newerVideo.relativePath, olderImage.relativePath])
        XCTAssertEqual(listed.map(\.isVideo), [true, false])
        XCTAssertFalse(listed.contains(where: { $0.relativePath == overlay.relativePath }))

        XCTAssertThrowsError(
            try ProjectStore.removeCustomWallpaper(relativePath: overlay.relativePath, session: session)
        )
        XCTAssertThrowsError(
            try ProjectStore.removeCustomWallpaper(relativePath: "../escape.png", session: session)
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: overlay.url.path))

        try ProjectStore.removeCustomWallpaper(relativePath: newerVideo.relativePath, session: session)
        XCTAssertFalse(FileManager.default.fileExists(atPath: newerVideo.url.path))
        XCTAssertEqual(
            ProjectStore.listCustomWallpapers(in: session).map(\.relativePath),
            [olderImage.relativePath]
        )
    }
}
