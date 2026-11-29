import AVFoundation
import Foundation

struct NativeScreenSegmentCompletion {
    let url: URL
    let error: (any Error)?
}

@available(macOS 15.0, *)
extension NativeScreenRecordingFinalizer {
    struct StopResult {
        let warnings: [String]
        let canMuxAudio: Bool
    }

    static func finishSegment(_ segment: any NativeScreenRecordingSegmentProtocol) async -> NativeScreenSegmentCompletion {
        do {
            try await segment.waitForFinish(timeout: 15)
            return NativeScreenSegmentCompletion(url: segment.outputURL, error: nil)
        } catch {
            return NativeScreenSegmentCompletion(url: segment.outputURL, error: error)
        }
    }

    static func finalizeStoppedRecording(
        completedURLs: [URL],
        lastSegment: NativeScreenSegmentCompletion?,
        to finalURL: URL,
        merge: @Sendable ([URL], URL) async throws -> Void = { try await concatenate($0, to: $1) }
    ) async throws -> StopResult {
        var completedURLs = completedURLs
        var warnings: [String] = []
        if let lastSegment {
            if let error = lastSegment.error {
                guard !completedURLs.isEmpty else { throw error }
                warnings.append(String(
                    format: appLocalized("最后一段录制写入失败，已保留此前完成的片段：%@"),
                    appErrorDescription(error)
                ))
                if lastSegment.url.standardizedFileURL != finalURL.standardizedFileURL {
                    preserveUnfinishedSegment(lastSegment.url, beside: finalURL, warnings: &warnings)
                }
            } else {
                completedURLs.append(lastSegment.url)
            }
        }

        do {
            try await merge(completedURLs, finalURL)
            return StopResult(warnings: warnings, canMuxAudio: true)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // 合并需要为完整输出另写临时文件。合并失败时，保留原始片段，
            // 只在项目主片仍可用时返回它，避免把未合并的录制报告为完整成片。
            guard completedURLs.count > 1,
                  completedURLs.first?.standardizedFileURL == finalURL.standardizedFileURL,
                  await isPlayableVideo(finalURL) else { throw error }
            warnings.append(String(
                format: appLocalized("录制片段合并失败，项目已保留首段视频，其余已写完的片段仍在项目包的 media 目录中：%@"),
                appErrorDescription(error)
            ))
            return StopResult(warnings: warnings, canMuxAudio: false)
        }
    }

    private static func isPlayableVideo(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard (try? await asset.load(.isPlayable)) == true,
              let duration = try? await asset.load(.duration),
              duration.isNumeric, duration > .zero else { return false }
        return (try? await asset.loadTracks(withMediaType: .video))?.isEmpty == false
    }

    private static func preserveUnfinishedSegment(
        _ url: URL,
        beside finalURL: URL,
        warnings: inout [String]
    ) {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else { return }
        do {
            let attributes = try fileManager.attributesOfItem(atPath: url.path)
            if (attributes[.size] as? NSNumber)?.int64Value == 0 {
                try fileManager.removeItem(at: url)
                return
            }
            // 回调失败时，部分字节仍可能用于离线恢复。把它移出素材目录。
            let recoveryDirectory = finalURL.deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("recovery", isDirectory: true)
            let recoveryURL = recoveryDirectory.appendingPathComponent(
                "unfinished-\(url.lastPathComponent.drop(while: { $0 == "." }))"
            )
            try fileManager.createDirectory(at: recoveryDirectory, withIntermediateDirectories: true)
            try fileManager.moveItem(at: url, to: recoveryURL)
            warnings.append(appLocalized("未完成片段已移到项目包的 recovery 目录。"))
        } catch {
            warnings.append(appLocalized("未完成片段仍在项目包的 media 目录。"))
        }
    }
}
