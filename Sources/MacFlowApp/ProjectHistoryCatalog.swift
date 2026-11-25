import AppKit
import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import RecorderCore
import UniformTypeIdentifiers

/// 录制历史面板使用的单个项目轻量快照。
struct ProjectHistoryItem: Identifiable, Equatable, Sendable {
    let url: URL
    let title: String
    let displayTitle: String
    let isEdited: Bool
    let modificationDate: Date
    let createdAt: Date?
    let captureSource: CaptureSource?
    let screenMediaURL: URL?

    var id: String { url.standardizedFileURL.path }
}

/// 异步解析后的缩略图与视频时长。
struct ProjectHistoryPreview: Sendable {
    let image: CGImage?
    let durationSeconds: TimeInterval?
}

/// 录制历史扫描、过滤与时间格式化纯逻辑（所有磁盘枚举均在后台调用）。
enum ProjectHistoryCatalog {
    static let defaultLimit = 60

    nonisolated static func loadItems(
        limit: Int = defaultLimit,
        recentPaths: [String]? = nil,
        projectsFolder: URL? = nil
    ) -> [ProjectHistoryItem] {
        let urls = discoverProjectURLs(
            limit: limit,
            recentPaths: recentPaths,
            projectsFolder: projectsFolder
        )
        return urls.map { makeItem(at: $0) }
    }

    /// 清空历史使用全量发现结果，不受界面展示条数限制。
    nonisolated static func discoverAllProjectURLs(
        recentPaths: [String]? = nil, projectsFolder: URL? = nil
    ) -> [URL] {
        discoverProjectURLs(limit: Int.max, recentPaths: recentPaths, projectsFolder: projectsFolder)
    }

    nonisolated static func discoverProjectURLs(
        limit: Int = defaultLimit,
        recentPaths: [String]? = nil,
        projectsFolder: URL? = nil
    ) -> [URL] {
        let fileManager = FileManager.default
        let rememberedRaw = recentPaths ?? ProjectStore.rememberedRecentProjectPaths()
        let remembered = rememberedRaw
            .map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
            .filter { url in
                ProjectPackageFormat.recognizes(url)
                    && fileManager.fileExists(atPath: url.appendingPathComponent("project.json").path)
            }

        let folder = projectsFolder ?? ProjectStore.savedProjectsFolder
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isDirectoryKey]
        let discovered = ((try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        )) ?? [])
            .map { $0.standardizedFileURL }
            .filter { url in
                ProjectPackageFormat.recognizes(url)
                    && fileManager.fileExists(atPath: url.appendingPathComponent("project.json").path)
            }

        var seen = Set<String>()
        let merged = (remembered + discovered)
            .filter { seen.insert($0.standardizedFileURL.path).inserted }
            .sorted { lhs, rhs in
                let leftDate = modificationDate(for: lhs)
                let rightDate = modificationDate(for: rhs)
                if leftDate != rightDate { return leftDate > rightDate }
                return lhs.lastPathComponent > rhs.lastPathComponent
            }

        return Array(merged.prefix(max(limit, 0)))
    }

    nonisolated static func makeItem(at packageURL: URL) -> ProjectHistoryItem {
        let standardized = packageURL.standardizedFileURL
        let modDate = modificationDate(for: standardized)
        let summary = ProjectStore.projectSummary(at: standardized)
        let projectURL = standardized.appendingPathComponent("project.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let project: RecorderProject? = (try? Data(contentsOf: projectURL))
            .flatMap { try? decoder.decode(RecorderProject.self, from: $0) }

        let session = RecordingSession(packageURL: standardized)
        let resolvedScreen = ProjectStore.resolve(
            relativePath: project?.media?.screen.relativePath,
            session: session
        ) ?? (FileManager.default.fileExists(atPath: session.screenRecordingURL.path)
            ? session.screenRecordingURL
            : nil)

        return ProjectHistoryItem(
            url: standardized,
            title: summary.title,
            displayTitle: summary.displayTitle,
            isEdited: summary.isEdited,
            modificationDate: modDate,
            createdAt: project?.createdAt,
            captureSource: project?.capture.source,
            screenMediaURL: resolvedScreen
        )
    }

    static func searchTerms(from query: String) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var seen = Set<String>()
        return trimmed
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { seen.insert($0.lowercased()).inserted }
            .sorted { $0.count > $1.count }
    }

    static func highlightRanges(in text: String, query: String) -> [Range<String.Index>] {
        let terms = searchTerms(from: query)
        guard !terms.isEmpty, !text.isEmpty else { return [] }

        var rawRanges: [Range<String.Index>] = []
        for term in terms {
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let range = text.range(
                      of: term,
                      options: [.caseInsensitive, .diacriticInsensitive],
                      range: searchStart..<text.endIndex
                  ) {
                rawRanges.append(range)
                searchStart = range.upperBound
            }
        }
        guard !rawRanges.isEmpty else { return [] }

        rawRanges.sort { lhs, rhs in
            if lhs.lowerBound != rhs.lowerBound { return lhs.lowerBound < rhs.lowerBound }
            return lhs.upperBound < rhs.upperBound
        }

        var merged: [Range<String.Index>] = []
        for range in rawRanges {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    static func filter(_ items: [ProjectHistoryItem], query: String) -> [ProjectHistoryItem] {
        let terms = searchTerms(from: query)
        guard !terms.isEmpty else { return items }
        return items.filter { item in
            let filename = item.url.deletingPathExtension().lastPathComponent
            let haystack = "\(item.displayTitle) \(item.title) \(filename)"
            return terms.allSatisfy { term in
                haystack.localizedCaseInsensitiveContains(term)
            }
        }
    }

    static func formattedDate(
        _ date: Date,
        relativeTo now: Date = Date(),
        calendar: Calendar = .current,
        isEnglish: Bool = AppLocalization.shared.locale.identifier.lowercased().hasPrefix("en")
    ) -> String {
        let timeFormatter = DateFormatter()
        timeFormatter.calendar = calendar
        timeFormatter.locale = Locale(identifier: isEnglish ? "en_US_POSIX" : "zh_CN")
        timeFormatter.dateFormat = "HH:mm"

        if calendar.isDate(date, inSameDayAs: now) {
            let prefix = isEnglish ? "Today" : "今天"
            return "\(prefix) \(timeFormatter.string(from: date))"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            let prefix = isEnglish ? "Yesterday" : "昨天"
            return "\(prefix) \(timeFormatter.string(from: date))"
        }

        let dateFormatter = DateFormatter()
        dateFormatter.calendar = calendar
        dateFormatter.locale = Locale(identifier: isEnglish ? "en_US" : "zh_CN")
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        if isEnglish {
            dateFormatter.dateFormat = sameYear ? "MMM d" : "MMM d, yyyy"
        } else {
            dateFormatter.dateFormat = sameYear ? "M月d日" : "yyyy年M月d日"
        }
        return dateFormatter.string(from: date)
    }

    static func formattedDuration(_ duration: TimeInterval) -> String {
        let total = max(Int(duration.rounded()), 0)
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total / 60) % 60, total % 60)
        }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private nonisolated static func modificationDate(for url: URL) -> Date {
        if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
           let date = values.contentModificationDate {
            return date
        }
        if let date = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date {
            return date
        }
        return .distantPast
    }
}

/// 外部缓存目录缩略图与时长管理器。
/// 严禁向 `.macflowproject` 包内写入任何缓存文件，确保不改变原项目包的修改时间与排序。
actor ProjectHistoryThumbnailCache {
    static let shared = ProjectHistoryThumbnailCache()

    private struct CacheMetadata: Codable, Sendable {
        let durationSeconds: TimeInterval?
    }

    private let cacheDirectory: URL
    private let maxConcurrentDecodes: Int
    private let maxDiskEntries: Int
    private var activeDecodes = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var memoryImages: [String: CGImage] = [:]
    private var memoryOrder: [String] = []
    private var memoryDurations: [String: TimeInterval] = [:]
    private var hasPrunedDisk = false

    init(
        cacheDirectory: URL? = nil,
        maxConcurrentDecodes: Int = 3,
        maxDiskEntries: Int = 200
    ) {
        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.cacheDirectory = base
                .appendingPathComponent("cn.laogou.macflow", isDirectory: true)
                .appendingPathComponent("ProjectThumbnails", isDirectory: true)
        }
        self.maxConcurrentDecodes = max(maxConcurrentDecodes, 1)
        self.maxDiskEntries = max(maxDiskEntries, 20)
    }

    func preview(for mediaURL: URL) async -> ProjectHistoryPreview {
        let key = Self.cacheKey(for: mediaURL)
        if let cachedImage = memoryImages[key] {
            return ProjectHistoryPreview(image: cachedImage, durationSeconds: memoryDurations[key])
        }

        if let diskHit = readDiskCache(forKey: key) {
            storeInMemory(image: diskHit.image, duration: diskHit.durationSeconds, key: key)
            return diskHit
        }

        await acquireDecodeSlot()
        defer { releaseDecodeSlot() }

        if Task.isCancelled {
            return ProjectHistoryPreview(image: nil, durationSeconds: nil)
        }
        if let cachedImage = memoryImages[key] {
            return ProjectHistoryPreview(image: cachedImage, durationSeconds: memoryDurations[key])
        }

        let decoded = await Self.decodePreview(from: mediaURL)
        guard !Task.isCancelled else {
            return ProjectHistoryPreview(image: nil, durationSeconds: nil)
        }
        if decoded.image != nil || decoded.durationSeconds != nil {
            storeInMemory(image: decoded.image, duration: decoded.durationSeconds, key: key)
            writeDiskCache(decoded, forKey: key)
        }
        return decoded
    }

    func invalidateAllMemory() {
        memoryImages.removeAll()
        memoryOrder.removeAll()
        memoryDurations.removeAll()
    }

    nonisolated static func cacheKey(for mediaURL: URL) -> String {
        let standardized = mediaURL.standardizedFileURL
        let attrs = try? FileManager.default.attributesOfItem(atPath: standardized.path)
        let modTime = (attrs?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let raw = "\(standardized.path)|\(Int64(modTime * 1000))|\(size)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func acquireDecodeSlot() async {
        if activeDecodes < maxConcurrentDecodes {
            activeDecodes += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func releaseDecodeSlot() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        } else {
            activeDecodes = max(activeDecodes - 1, 0)
        }
    }

    private func storeInMemory(image: CGImage?, duration: TimeInterval?, key: String) {
        if let duration, duration.isFinite, duration >= 0 {
            memoryDurations[key] = duration
        }
        guard let image else { return }
        memoryImages[key] = image
        memoryOrder.removeAll { $0 == key }
        memoryOrder.append(key)
        while memoryOrder.count > 80 {
            let oldest = memoryOrder.removeFirst()
            memoryImages.removeValue(forKey: oldest)
        }
    }

    private func imageURL(forKey key: String) -> URL {
        cacheDirectory.appendingPathComponent("\(key).jpg")
    }

    private func metaURL(forKey key: String) -> URL {
        cacheDirectory.appendingPathComponent("\(key).json")
    }

    private func readDiskCache(forKey key: String) -> ProjectHistoryPreview? {
        let jpgURL = imageURL(forKey: key)
        guard FileManager.default.fileExists(atPath: jpgURL.path),
              let source = CGImageSourceCreateWithURL(jpgURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        var duration: TimeInterval?
        if let data = try? Data(contentsOf: metaURL(forKey: key)),
           let meta = try? JSONDecoder().decode(CacheMetadata.self, from: data) {
            duration = meta.durationSeconds
        }
        return ProjectHistoryPreview(image: image, durationSeconds: duration)
    }

    private func writeDiskCache(_ preview: ProjectHistoryPreview, forKey key: String) {
        let fm = FileManager.default
        try? fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        if let image = preview.image {
            let destinationURL = imageURL(forKey: key)
            let tmpURL = cacheDirectory.appendingPathComponent(".\(key)-\(UUID().uuidString).tmp")
            if let destination = CGImageDestinationCreateWithURL(
                tmpURL as CFURL,
                UTType.jpeg.identifier as CFString,
                1,
                nil
            ) {
                let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.78]
                CGImageDestinationAddImage(destination, image, options as CFDictionary)
                if CGImageDestinationFinalize(destination) {
                    try? fm.removeItem(at: destinationURL)
                    try? fm.moveItem(at: tmpURL, to: destinationURL)
                } else {
                    try? fm.removeItem(at: tmpURL)
                }
            }
        }

        if let data = try? JSONEncoder().encode(CacheMetadata(durationSeconds: preview.durationSeconds)) {
            try? data.write(to: metaURL(forKey: key), options: .atomic)
        }

        if !hasPrunedDisk {
            hasPrunedDisk = true
            pruneDiskCacheIfNeeded()
        }
    }

    private func pruneDiskCacheIfNeeded() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let files = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return }
        let jpgs = files.filter { $0.pathExtension.lowercased() == "jpg" }
        guard jpgs.count > maxDiskEntries else { return }
        let sorted = jpgs.sorted { lhs, rhs in
            let l = (try? lhs.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            let r = (try? rhs.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            return l > r
        }
        for stale in sorted.dropFirst(maxDiskEntries) {
            let stem = stale.deletingPathExtension().lastPathComponent
            try? fm.removeItem(at: stale)
            try? fm.removeItem(at: metaURL(forKey: stem))
        }
    }

    private nonisolated static func decodePreview(from mediaURL: URL) async -> ProjectHistoryPreview {
        let asset = AVURLAsset(url: mediaURL)
        var durationSeconds: TimeInterval?
        if let duration = try? await asset.load(.duration), duration.isNumeric {
            let seconds = duration.seconds
            if seconds.isFinite, seconds >= 0 {
                durationSeconds = seconds
            }
        }
        guard !Task.isCancelled else {
            return ProjectHistoryPreview(image: nil, durationSeconds: nil)
        }

        let targetTime: CMTime
        if let durationSeconds, durationSeconds > 0.4 {
            targetTime = CMTime(seconds: min(0.25, durationSeconds * 0.1), preferredTimescale: 600)
        } else {
            targetTime = .zero
        }
        let request = ProjectHistoryPreviewDecodeRequest(asset: asset)
        let image = await request.load(at: targetTime)
        return ProjectHistoryPreview(image: image, durationSeconds: durationSeconds)
    }
}

/// 单次受控首帧解码请求，隔离 `AVAssetImageGenerator` 以满足 Swift 6 并发检查。
private final class ProjectHistoryPreviewDecodeRequest: @unchecked Sendable {
    private let generator: AVAssetImageGenerator

    init(asset: AVAsset) {
        generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 300)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1.0, preferredTimescale: 600)
    }

    func load(at targetTime: CMTime) async -> CGImage? {
        await withTaskCancellationHandler {
            if let frame = try? await generator.image(at: targetTime).image {
                return frame
            }
            return try? await generator.image(at: .zero).image
        } onCancel: {
            self.generator.cancelAllCGImageGeneration()
        }
    }
}
