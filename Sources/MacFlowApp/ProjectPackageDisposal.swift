import Foundation

/// Large recording packages must never be moved or recursively removed on
/// MainActor. These operations can block on APFS metadata, external volumes or
/// Finder's Trash bookkeeping even when the apparent action is just a rename.
enum ProjectPackageDisposal {
    @discardableResult
    nonisolated static func moveToTrash(_ url: URL) async throws -> URL? {
        try await perform(priority: .userInitiated) {
            var trashedURL: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &trashedURL)
            return trashedURL as URL?
        }
    }

    nonisolated static func restoreFromTrash(trashedURL: URL, to originalURL: URL) async throws {
        try await perform(priority: .userInitiated) {
            let manager = FileManager.default
            guard manager.fileExists(atPath: trashedURL.path) else {
                throw NSError(
                    domain: NSCocoaErrorDomain,
                    code: NSFileNoSuchFileError,
                    userInfo: [NSLocalizedDescriptionKey: appLocalized("废纸篓中的文件已被移除或清空。")]
                )
            }
            let parent = originalURL.deletingLastPathComponent()
            if !manager.fileExists(atPath: parent.path) {
                try manager.createDirectory(at: parent, withIntermediateDirectories: true)
            }
            if manager.fileExists(atPath: originalURL.path) {
                try manager.trashItem(at: originalURL, resultingItemURL: nil)
            }
            try manager.moveItem(at: trashedURL, to: originalURL)
        }
    }

    nonisolated static func removeIfPresent(_ url: URL) async {
        try? await perform(priority: .utility) {
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Runs file-system work outside MainActor and preserves cancellation.
    nonisolated static func perform<Result: Sendable>(
        priority: TaskPriority,
        operation: @escaping @Sendable () throws -> Result
    ) async throws -> Result {
        let worker = Task.detached(priority: priority) {
            try Task.checkCancellation()
            let result = try operation()
            try Task.checkCancellation()
            return result
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}
