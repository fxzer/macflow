import AppKit
import Foundation

/// Runtime identity of the installed bundle. User-facing chrome reads the
/// bundle metadata instead of hard-coding a separate fallback name.
enum AppIdentity {
    static var displayName: String {
        let configured = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleDisplayName"
        ) as? String
        let trimmed = configured?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.flatMap { $0.isEmpty ? nil : $0 } ?? "MacFlow"
    }
}

/// Reveals a file or folder in Finder and brings Finder to the front even when
/// triggered from a non-activating floating panel in macOS 14+.
@MainActor
enum FinderReveal {
    static func select(_ url: URL) {
        let standardized = url.standardizedFileURL
        let path = standardized.path
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-R", path]
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    return
                }
            } catch {}
            DispatchQueue.main.async {
                NSWorkspace.shared.activateFileViewerSelecting([standardized])
            }
        }
    }
}
