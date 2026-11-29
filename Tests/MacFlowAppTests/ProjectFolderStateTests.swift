import AppKit
import Combine
import RecorderCore
import XCTest
@testable import MacFlowApp

@MainActor
final class ProjectFolderStateTests: XCTestCase {
    private func withFolderPreferences(_ action: (URL) async throws -> Void) async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "cn.laogou.macflow"))
        let previous = defaults.string(forKey: ProjectStore.projectsFolderDefaultsKey)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MacFlow-folder-\(UUID().uuidString)")
        defer {
            if let previous { defaults.set(previous, forKey: ProjectStore.projectsFolderDefaultsKey) }
            else { defaults.removeObject(forKey: ProjectStore.projectsFolderDefaultsKey) }
            try? FileManager.default.removeItem(at: root)
            NotificationCenter.default.post(name: .projectFolderDidChange, object: nil)
        }
        try await action(root)
    }

    func testUnavailableCustomFolderIsRetainedAndAutomaticSaveDoesNotRecreateIt() async throws {
        try await withFolderPreferences { root in
            let folder = root.appendingPathComponent("Projects")
            try ProjectStore.setSavedProjectsFolder(folder)
            try FileManager.default.removeItem(at: folder)
            XCTAssertEqual(ProjectStore.savedProjectsFolder.standardizedFileURL.path, folder.standardizedFileURL.path)
            XCTAssertThrowsError(try ProjectStore.validateSavedProjectsFolder()) { error in
                XCTAssertEqual(AppProblem.from(error).recovery, .projectFolder)
            }
            XCTAssertThrowsError(try ProjectStore.automaticSaveDestination(for: RecorderProject(),
                session: RecordingSession(packageURL: root.appendingPathComponent("Working.macflowproject"))))
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        }
    }

    func testFolderSwitchUpdatesRecorderDestinationAndRefreshesRecentProjects() async throws {
        _ = NSApplication.shared
        try await withFolderPreferences { root in
            let folder = root.appendingPathComponent("新项目目录")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let package = folder.appendingPathComponent("Demo.macflowproject")
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: package.appendingPathComponent("project.json"))
            let model = AppModel(workspace: ProjectWorkspace(), purpose: .editing)
            let destination = expectation(description: "录制条目录同步")
            let recent = expectation(description: "最近项目同步")
            let destinationSubscription = model.$recordingDestinationName.sink { name in
                if name == folder.lastPathComponent { destination.fulfill() }
            }
            let recentSubscription = model.$recentProjects.sink { urls in
                if urls.contains(where: { $0.standardizedFileURL.path == package.standardizedFileURL.path }) { recent.fulfill() }
            }
            try ProjectStore.setSavedProjectsFolder(folder)
            await fulfillment(of: [destination, recent], timeout: 5)
            withExtendedLifetime([destinationSubscription, recentSubscription]) {}
            model.projectCatalogRefreshTask?.cancel()
        }
    }

    func testResetRemovesThePreferenceFromTheSameSuiteUsedByProjectStore() async throws {
        try await withFolderPreferences { root in
            try ProjectStore.setSavedProjectsFolder(root)
            ProjectStore.resetSavedProjectsFolder()
            XCTAssertNotEqual(ProjectStore.savedProjectsFolder, root)
            XCTAssertNil(UserDefaults(suiteName: "cn.laogou.macflow")?.object(forKey: ProjectStore.projectsFolderDefaultsKey))
        }
    }

    func testProjectAndExportFoldersRejectParentChildOverlapAndAllowSiblings() async throws {
        let standardDefaults = UserDefaults.standard
        let previousExport = standardDefaults.string(forKey: AppPreferences.exportDirectoryKey)
        try await withFolderPreferences { root in
            defer {
                if let previousExport {
                    standardDefaults.set(previousExport, forKey: AppPreferences.exportDirectoryKey)
                } else {
                    standardDefaults.removeObject(forKey: AppPreferences.exportDirectoryKey)
                }
            }

            let parent = root.appendingPathComponent("MacFlowRoot", isDirectory: true)
            let childProjects = parent.appendingPathComponent("项目", isDirectory: true)
            let siblingExports = parent.appendingPathComponent("导出", isDirectory: true)
            try FileManager.default.createDirectory(at: childProjects, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: siblingExports, withIntermediateDirectories: true)

            try ProjectStore.setSavedProjectsFolder(childProjects)
            try AppPreferences.setExportDirectory(siblingExports)
            XCTAssertFalse(AppPreferences.directoriesOverlap(childProjects, siblingExports))

            XCTAssertThrowsError(try ProjectStore.setSavedProjectsFolder(parent)) { error in
                guard case ProjectFolderError.overlapsExportDirectory = error else {
                    return XCTFail("Unexpected error: \(error)")
                }
            }
            XCTAssertThrowsError(try AppPreferences.setExportDirectory(childProjects)) { error in
                guard case AppPreferences.ExportDirectoryError.overlapsProjectDirectory = error else {
                    return XCTFail("Unexpected error: \(error)")
                }
            }
        }
    }
}
