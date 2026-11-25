import AppKit
import AVFoundation
import CoreMedia

enum RecordingCameraPreviewScalePolicy {
    /// Some external cameras expose their landscape image inside a portrait
    /// pixel buffer. `resizeAspectFill` only sees that outer portrait buffer,
    /// so without this correction it faithfully preserves the embedded top
    /// and bottom bars. Restore the proven centre-band correction, but drive it
    /// from the pixels actually delivered instead of a possibly stale device
    /// format descriptor.
    static func correctionScale(sourceWidth: Int, sourceHeight: Int) -> CGFloat {
        guard sourceWidth > 0, sourceHeight > 0, sourceHeight > sourceWidth else {
            return 1
        }
        return CGFloat(sourceHeight) / CGFloat(sourceWidth) * 1.04
    }
}

/// Thread-safe bridge from AVCaptureVideoDataOutput to the recording-page
/// preview. Apple documents `sampleBufferRenderer` as safe to enqueue from a
/// background thread. `DisplayImmediately` replaces any pending image instead
/// of presenting an increasingly stale timestamp queue.
final class ImmediateCameraPreviewFrameSink: @unchecked Sendable {
    private struct PendingFrame: @unchecked Sendable {
        let sampleBuffer: CMSampleBuffer
    }

    private let lock = NSLock()
    private let renderQueue = DispatchQueue(
        label: "cn.laogou.macflow.camera-preview-renderer",
        qos: .userInteractive
    )
    private var renderer: AVSampleBufferVideoRenderer?
    private var pendingFrame: PendingFrame?
    private var drainIsScheduled = false

    func attach(_ renderer: AVSampleBufferVideoRenderer?) {
        lock.lock()
        self.renderer = renderer
        if renderer == nil {
            // Do not let a hidden/released preview keep the newest camera
            // IOSurface alive until a queued render block happens to run.
            pendingFrame = nil
        }
        lock.unlock()
    }

    func enqueue(_ sampleBuffer: CMSampleBuffer) {
        var shouldScheduleDrain = false
        lock.lock()
        if renderer != nil {
            // A real-time preview needs the newest image, never an ordered
            // backlog. Replacing this one retained sample also bounds the
            // preview's IOSurface ownership independently of renderer speed.
            pendingFrame = PendingFrame(sampleBuffer: sampleBuffer)
            if !drainIsScheduled {
                drainIsScheduled = true
                shouldScheduleDrain = true
            }
        }
        lock.unlock()

        guard shouldScheduleDrain else { return }
        renderQueue.async { [weak self] in
            self?.drainNewestFrames()
        }
    }

    private func drainNewestFrames() {
        while true {
            lock.lock()
            guard let renderer, let pendingFrame else {
                self.pendingFrame = nil
                drainIsScheduled = false
                lock.unlock()
                return
            }
            self.pendingFrame = nil
            lock.unlock()

            autoreleasepool {
                display(pendingFrame.sampleBuffer, using: renderer)
            }
        }
    }

    private func display(
        _ sampleBuffer: CMSampleBuffer,
        using renderer: AVSampleBufferVideoRenderer
    ) {
        if renderer.status == .failed {
            renderer.flush(removingDisplayedImage: false, completionHandler: nil)
            return
        }
        // This is a real-time source, not an offline producer that can pause
        // until the renderer drains. Apple's AVQueuedSampleBufferRendering
        // contract explicitly permits enqueueing while `isReady` is false;
        // DisplayImmediately makes this newest image replace every previously
        // enqueued image. Dropping the newest frame here retained an older
        // pending frame and made the live camera preview visibly lag behind.
        // The recording writer may still be consuming the capture sample on
        // its own queue. Sample attachment dictionaries are mutable, so never
        // add a renderer-only flag to that shared object concurrently. A
        // CMSampleBuffer shallow copy owns a separate attachment dictionary
        // while retaining the same CVPixelBuffer; this isolates metadata
        // without copying the camera image.
        guard let displaySample = Self.displaySampleBuffer(copying: sampleBuffer) else {
            return
        }
        renderer.enqueue(displaySample)
    }

    static func displaySampleBuffer(
        copying sampleBuffer: CMSampleBuffer
    ) -> CMSampleBuffer? {
        var copy: CMSampleBuffer?
        guard CMSampleBufferCreateCopy(
            allocator: nil,
            sampleBuffer: sampleBuffer,
            sampleBufferOut: &copy
        ) == noErr,
        let copy else { return nil }
        markForImmediateDisplay(copy)
        return copy
    }

    private static func markForImmediateDisplay(_ sampleBuffer: CMSampleBuffer) {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer,
            createIfNecessary: true
        ), CFArrayGetCount(attachments) > 0 else { return }
        let rawDictionary = CFArrayGetValueAtIndex(attachments, 0)
        let dictionary = unsafeBitCast(rawDictionary, to: CFMutableDictionary.self)
        CFDictionarySetValue(
            dictionary,
            Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
            Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
        )
    }
}
