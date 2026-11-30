import AVFoundation
import RecorderCore
import XCTest
@testable import MacFlowApp

@MainActor
func writeLifecycleTestVideo(to url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
        sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
    writer.add(input)
    XCTAssertTrue(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    var buffer: CVPixelBuffer?
    XCTAssertEqual(CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer), kCVReturnSuccess)
    let pixel = try XCTUnwrap(buffer)
    CVPixelBufferLockBaseAddress(pixel, [])
    memset(try XCTUnwrap(CVPixelBufferGetBaseAddress(pixel)), 0x60, CVPixelBufferGetDataSize(pixel))
    CVPixelBufferUnlockBaseAddress(pixel, [])
    XCTAssertTrue(adaptor.append(pixel, withPresentationTime: .zero))
    XCTAssertTrue(adaptor.append(pixel, withPresentationTime: CMTime(value: 30, timescale: 30)))
    input.markAsFinished()
    await writer.finishWriting()
    XCTAssertEqual(writer.status, .completed)
}

@MainActor
final class RecordingRecoveryRegressionTests: XCTestCase {
    private final class FailedSegment: NativeScreenRecordingSegmentProtocol {
        let outputURL: URL
        var startedAtHostTime: TimeInterval? { nil }

        init(outputURL: URL) { self.outputURL = outputURL }

        func waitForStart(timeout: TimeInterval) async throws -> Date { Date() }

        func waitForFinish(timeout: TimeInterval) async throws {
            throw CocoaError(.fileWriteOutOfSpace)
        }
    }

    func testStoppedRecordingMergesCompletedSegmentsAndPreservesNonemptyFailedTail() async throws {
        guard #available(macOS 15.0, *) else { throw XCTSkip("需要苹果原生录制后端") }
        let (root, session) = try makeSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let finalURL = session.screenRecordingURL
        let media = finalURL.deletingLastPathComponent()
        let second = media.appendingPathComponent(".native-segment-finished.mp4")
        let failed = media.appendingPathComponent(".native-segment-unfinished.mp4")
        try await writeLifecycleTestVideo(to: finalURL)
        try await writeLifecycleTestVideo(to: second)
        let firstDuration = try await AVURLAsset(url: finalURL).load(.duration).seconds
        let secondDuration = try await AVURLAsset(url: second).load(.duration).seconds
        let partial = Data([1, 2, 3])
        try partial.write(to: failed)

        let tail = await NativeScreenRecordingFinalizer.finishSegment(FailedSegment(outputURL: failed))
        let result = try await NativeScreenRecordingFinalizer.finalizeStoppedRecording(
            completedURLs: [finalURL, second], lastSegment: tail, to: finalURL
        )

        let merged = AVURLAsset(url: finalURL)
        let duration = try await merged.load(.duration).seconds
        XCTAssertEqual(duration, firstDuration + secondDuration, accuracy: 0.001)
        XCTAssertTrue(result.canMuxAudio)
        XCTAssertEqual(result.warnings.count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: failed.path))
        let recovery = session.recoveryManifestURL.deletingLastPathComponent()
        let preserved = recovery.appendingPathComponent("unfinished-native-segment-unfinished.mp4")
        XCTAssertEqual(try Data(contentsOf: preserved), partial)
    }

    func testStoppedRecordingPreservesReadableFirstSegmentWhenMergeFails() async throws {
        guard #available(macOS 15.0, *) else { throw XCTSkip("需要苹果原生录制后端") }
        let (root, session) = try makeSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = session.screenRecordingURL
        let second = first.deletingLastPathComponent().appendingPathComponent(".native-segment-finished.mp4")
        try await writeLifecycleTestVideo(to: first)
        try await writeLifecycleTestVideo(to: second)
        let firstData = try Data(contentsOf: first)
        let secondData = try Data(contentsOf: second)

        let result = try await NativeScreenRecordingFinalizer.finalizeStoppedRecording(
            completedURLs: [first, second], lastSegment: nil, to: first
        ) { _, _ in
            throw CocoaError(.fileWriteOutOfSpace)
        }

        XCTAssertFalse(result.canMuxAudio)
        let warning = try XCTUnwrap(result.warnings.first)
        XCTAssertTrue(warning.contains("项目文件夹") || warning.contains("project folder"))
        XCTAssertEqual(try Data(contentsOf: first), firstData)
        XCTAssertEqual(try Data(contentsOf: second), secondData)
    }

    func testStoppedRecordingPropagatesOriginalErrorWhenNoSegmentCompleted() async throws {
        guard #available(macOS 15.0, *) else { throw XCTSkip("需要苹果原生录制后端") }
        let (root, session) = try makeSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let tail = await NativeScreenRecordingFinalizer.finishSegment(FailedSegment(outputURL: session.screenRecordingURL))
        do {
            _ = try await NativeScreenRecordingFinalizer.finalizeStoppedRecording(
                completedURLs: [], lastSegment: tail, to: session.screenRecordingURL
            )
            XCTFail("没有完成片段时必须保留写入失败原因")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileWriteOutOfSpace)
        }
    }

    func testIndependentSystemAudioSurvivesFailedVideoReplacement() async throws {
        guard #available(macOS 15.0, *) else { throw XCTSkip("需要苹果原生录制后端") }
        let (root, session) = try makeSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let videoURL = session.screenRecordingURL
        try await writeLifecycleTestVideo(to: videoURL)
        let audio = try writeIndependentAudio(beside: videoURL)
        let originalVideo = try Data(contentsOf: videoURL)

        do {
            try await NativeScreenRecordingFinalizer.muxSystemAudio(
                audio, videoStartedAtHostTime: 10, into: videoURL
            ) { _, stagedVideo in
                guard FileManager.default.fileExists(atPath: stagedVideo.path) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                throw CocoaError(.fileWriteOutOfSpace)
            }
            XCTFail("主视频替换失败应报告错误")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileWriteOutOfSpace)
        }

        XCTAssertEqual(try Data(contentsOf: videoURL), originalVideo)
        let recoveredAudio = try AVAudioFile(forReading: audio.outputURL)
        XCTAssertGreaterThan(recoveredAudio.length, 0)
        let remainingFiles = try FileManager.default.contentsOfDirectory(
            atPath: videoURL.deletingLastPathComponent().path
        )
        XCTAssertEqual(Set(remainingFiles), [videoURL.lastPathComponent, audio.outputURL.lastPathComponent])
    }

    func testIndependentSystemAudioIsRemovedAfterSuccessfulMux() async throws {
        guard #available(macOS 15.0, *) else { throw XCTSkip("需要苹果原生录制后端") }
        let (root, session) = try makeSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let videoURL = session.screenRecordingURL
        try await writeLifecycleTestVideo(to: videoURL)
        let audio = try writeIndependentAudio(beside: videoURL)

        try await NativeScreenRecordingFinalizer.muxSystemAudio(audio, videoStartedAtHostTime: 10, into: videoURL)

        let result = AVURLAsset(url: videoURL)
        let videoTracks = try await result.loadTracks(withMediaType: .video)
        let audioTracks = try await result.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertEqual(audioTracks.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audio.outputURL.path))
    }

    func testRecoveryCheckpointSurvivesPerformanceLogWriteFailure() async throws {
        let (root, session) = try makeSession()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(repeating: 1, count: 2048).write(to: session.screenRecordingURL)
        // 在日志路径创建目录，令日志写入失败，同时保留清单目录的写权限。
        try FileManager.default.createDirectory(at: session.recordingDiagnosticsURL, withIntermediateDirectories: false)
        let monitor = RecordingPerformanceMonitor(volumeURL: root, metalDevice: nil)
        let journal = RecordingRecoveryJournal()

        try await journal.persist(RecordingRecoverySnapshot(
            state: "recording", session: session, frameRate: .fps60,
            performanceMonitor: monitor, appendsPerformanceSample: true
        ))
        XCTAssertEqual(monitor.summary?.sampleCount, 1)
        let manifest = try XCTUnwrap(ProjectStore.recoveryManifest(at: session.packageURL))
        XCTAssertEqual(manifest.state, "recording")
        XCTAssertNil(manifest.performanceDiagnosticsFile)
    }

    func testPauseClockPreservesSilentVideoGapsAndRejectsSamplesFromTwoPauses() {
        func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 48_000) }
        var clock = CapturePauseClock()
        let videoOrigin = time(100)
        let lastFrameBeforeStaticPeriod = time(102)
        XCTAssertTrue(clock.accepts(lastFrameBeforeStaticPeriod))
        clock.setPaused(true, at: time(110))
        XCTAssertFalse(clock.accepts(time(111)))
        clock.setPaused(false, at: time(113))
        XCTAssertFalse(clock.accepts(time(112.99)))
        XCTAssertTrue(clock.accepts(time(113.02)))
        let audioAfterResume = time(113.02) - videoOrigin - clock.removedDuration
        XCTAssertEqual(audioAfterResume.seconds, 10.02, accuracy: 0.0001)
        XCTAssertGreaterThan(audioAfterResume, time(9.99))

        clock.setPaused(true, at: time(120))
        clock.setPaused(false, at: time(122))
        XCTAssertFalse(clock.accepts(time(121.99)))
        XCTAssertEqual(clock.removedDuration.seconds, 5, accuracy: 0.0001)
        XCTAssertEqual((time(122.02) - videoOrigin - clock.removedDuration).seconds, 17.02, accuracy: 0.0001)
    }

    private func writeIndependentAudio(beside videoURL: URL) throws -> NativeSystemAudioCaptureResult {
        let audioURL = videoURL.deletingLastPathComponent().appendingPathComponent("independent-system-audio.m4a")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 24_000))
        buffer.frameLength = buffer.frameCapacity
        try XCTUnwrap(buffer.floatChannelData?[0]).initialize(repeating: 0.1, count: Int(buffer.frameLength))
        let writer = try AVAudioFile(forWriting: audioURL, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: 1,
        ])
        try writer.write(from: buffer)
        return NativeSystemAudioCaptureResult(
            outputURL: audioURL,
            firstRawPresentationTime: 10,
            diagnostics: AudioCaptureDiagnostics(receivedSampleBuffers: 1, appendedSampleBuffers: 1, elapsed: 0.5)
        )
    }

    private func makeSession() throws -> (root: URL, session: RecordingSession) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session = RecordingSession(packageURL: root.appendingPathComponent("take.macflowproject"))
        for directory in [
            session.screenRecordingURL.deletingLastPathComponent(),
            session.recoveryManifestURL.deletingLastPathComponent(),
        ] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return (root, session)
    }
}
