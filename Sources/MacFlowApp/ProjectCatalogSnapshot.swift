import Foundation

/// Immutable filesystem snapshot for recorder/Dock/status-menu presentation.
/// Directory enumeration and recovery-manifest reads can touch slow external
/// volumes, so callers load this away from MainActor and publish it atomically.
struct ProjectCatalogSnapshot: Equatable, Sendable {
    let recent: [URL]
    let recoverable: [URL]
    let recentSummaries: [RecentProjectSummary]

    var latestSummary: RecentProjectSummary? { recentSummaries.first }

    nonisolated static func load() -> ProjectCatalogSnapshot {
        let recentCandidates = ProjectStore.recentProjectURLs(limit: 50)
        let recent = Array(recentCandidates.prefix(12))
        return ProjectCatalogSnapshot(
            recent: recent,
            recoverable: ProjectStore.recoverableProjectURLs(
                recentCandidates: recentCandidates
            ),
            recentSummaries: recent.map { ProjectStore.projectSummary(at: $0) }
        )
    }
}
