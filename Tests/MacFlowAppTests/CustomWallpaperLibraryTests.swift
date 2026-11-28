import Foundation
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
