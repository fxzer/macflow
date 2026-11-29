import AppKit
import AVFoundation

/// 暂停精确帧双路解码（PRE-014/PRE-018），从
/// `EditorPlaybackController.swift` 拆出以满足架构行数预算。主声明里放宽到
/// 模块内访问的暂停帧任务/令牌/请求数组只允许这里的代码写入。
extension EditorPlaybackController {
    func setPreviewResolutionMode(_ mode: EditorPreviewResolutionMode) {
        guard pausedFrameMaximumSize != mode.maximumDecodeSize else { return }
        pausedFrameMaximumSize = mode.maximumDecodeSize
        refreshPausedFrames(at: outputTime)
    }

    func schedulePausedFrameRefresh(
        at time: TimeInterval,
        seekToken: UInt64,
        delay: Duration = .milliseconds(150)
    ) {
        cancelPausedFrameDecode()
        let capturedToken = seekToken
        pausedFrameDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled,
                  let self,
                  self.seekToken == capturedToken,
                  self.isPreviewActive,
                  !self.isPlaying else { return }
            self.pausedFrameDebounceTask = nil
            self.refreshPausedFrames(at: time, seekToken: capturedToken)
        }
    }

    func refreshPausedFrames(at time: TimeInterval, seekToken: UInt64? = nil) {
        guard isPreviewActive, let preparedMedia, !isPlaying else { return }
        let requestedGeneration = preparedMedia.generation
        let requestedSeek = seekToken ?? self.seekToken
        let pausedFrameRate = max(frameRate, 1)
        let clampedTime = EditorPlaybackClockPolicy.clampedTime(time, duration: duration)
        let exactItemTime = CMTime(seconds: clampedTime, preferredTimescale: 60_000)
        let frame = floor(clampedTime * Double(pausedFrameRate))
        let requestedTime = CMTime(
            seconds: frame / Double(pausedFrameRate),
            preferredTimescale: 60_000
        )
        let primaryAsset = ImmutablePreviewAsset(
            preparedMedia.composition.primaryComposition,
            videoComposition: preparedMedia.composition.primaryVideoComposition
        )
        let cameraAsset = preparedMedia.composition.cameraComposition.map {
            ImmutablePreviewAsset($0)
        }
        let shouldLoadCamera = cameraIsAvailable(at: clampedTime)
        let currentEndpoints = endpoints?.generation == requestedGeneration ? endpoints : nil
        let maximumDecodeSize = pausedFrameMaximumSize
        cancelPausedFrameDecode()
        let requestedDecode = pausedFrameDecodeToken
        pausedFrameTask = Task { [weak self] in
            guard let self else { return }
            // 优先复用 AVPlayerItemVideoOutput 已解码的当前帧，避免与 seek 并发双解码。
            async let reusedScreenTask: NSImage? = {
                guard let output = currentEndpoints?.screenOutput else { return nil }
                return await self.loadInitialFrame(
                    output, exactItemTime, currentEndpoints?.screenPreferredTransform ?? .identity
                )
            }()
            async let reusedCameraTask: NSImage? = {
                guard shouldLoadCamera, let output = currentEndpoints?.cameraOutput else { return nil }
                return await self.loadInitialFrame(
                    output, exactItemTime, currentEndpoints?.cameraPreferredTransform ?? .identity
                )
            }()
            let (reusedScreen, reusedCamera) = await (reusedScreenTask, reusedCameraTask)
            guard !Task.isCancelled,
                  self.preparedMedia?.generation == requestedGeneration,
                  self.seekToken == requestedSeek,
                  self.pausedFrameDecodeToken == requestedDecode,
                  !self.isPlaying else { return }

            var resolvedScreen = reusedScreen
            var resolvedCamera = reusedCamera
            if resolvedScreen == nil || (shouldLoadCamera && resolvedCamera == nil && cameraAsset != nil) {
                let fallbackScreenRequest = resolvedScreen == nil
                    ? PausedPreviewFrameRequest(
                        primaryAsset.asset,
                        videoComposition: primaryAsset.videoComposition,
                        maximumSize: maximumDecodeSize
                    )
                    : nil
                let fallbackCameraRequest = (shouldLoadCamera && resolvedCamera == nil)
                    ? cameraAsset.map { PausedPreviewFrameRequest($0.asset, maximumSize: maximumDecodeSize) }
                    : nil
                self.pausedFrameRequests = [fallbackScreenRequest, fallbackCameraRequest].compactMap { $0 }
                async let fallbackScreenImage = fallbackScreenRequest?.image(at: requestedTime)
                async let fallbackCameraImage = fallbackCameraRequest?.image(at: requestedTime)
                let (cgScreen, cgCamera) = await (try? fallbackScreenImage, try? fallbackCameraImage)
                guard !Task.isCancelled,
                      self.preparedMedia?.generation == requestedGeneration,
                      self.seekToken == requestedSeek,
                      self.pausedFrameDecodeToken == requestedDecode,
                      !self.isPlaying else { return }
                if let cgScreen {
                    resolvedScreen = NSImage(cgImage: cgScreen, size: NSSize(width: cgScreen.width, height: cgScreen.height))
                }
                if let cgCamera {
                    resolvedCamera = NSImage(cgImage: cgCamera, size: NSSize(width: cgCamera.width, height: cgCamera.height))
                }
            }

            if let resolvedScreen {
                self.pausedScreenImage = resolvedScreen
            }
            if let resolvedCamera {
                self.pausedCameraImage = resolvedCamera
            } else if !shouldLoadCamera {
                self.pausedCameraImage = nil
            }
            self.pausedFrameTask = nil
            self.pausedFrameRequests.removeAll(keepingCapacity: true)
        }
    }

    func cancelPausedFrameDecode() {
        pausedFrameDebounceTask?.cancel()
        pausedFrameDebounceTask = nil
        pausedFrameDecodeToken &+= 1
        pausedFrameTask?.cancel()
        pausedFrameTask = nil
        pausedFrameRequests.forEach { $0.cancel() }
        pausedFrameRequests.removeAll(keepingCapacity: true)
    }
}
