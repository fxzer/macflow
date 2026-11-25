import AppKit
import AVFoundation
import CoreMedia

@MainActor
final class CameraPreviewWindowController {
    private let session: AVCaptureSession
    let frameSink = ImmediateCameraPreviewFrameSink()
    private var panel: CameraPreviewPanel?
    private let visibilityTransition = WindowVisibilityTransition()
    private var presentationGeneration = 0
    private var hasPositionedPanel = false
    private var mirrored = UserDefaults.standard.object(forKey: "recording.camera-mirrored") as? Bool ?? true
    func setMirrored(_ value: Bool) {
        mirrored = value
        (panel?.contentView as? CameraPreviewSurface)?.mirrored = value
        panel?.contentView?.needsLayout = true
    }
    private var sourceAspectRatio: CGFloat?
    private var sourcePixelSize: CGSize?
    private var shapeObserver: NSObjectProtocol?

    init(session: AVCaptureSession) {
        self.session = session
        shapeObserver = NotificationCenter.default.addObserver(
            forName: .recordingCameraPreviewShapeDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.applyPreferredShapeToPanel()
            }
        }
    }

    func showConnecting(deviceName: String) {
        presentationGeneration += 1
        let panel = preparedPanel()
        (panel.contentView as? CameraPreviewSurface)?.showConnecting(
            deviceName: deviceName
        )
        present(panel)
    }

    func showPreview() {
        presentationGeneration += 1
        let panel = preparedPanel()
        (panel.contentView as? CameraPreviewSurface)?.showPreview()
        present(panel)
    }

    func showDisconnected(deviceName: String) {
        presentationGeneration += 1
        let generation = presentationGeneration
        let panel = preparedPanel()
        (panel.contentView as? CameraPreviewSurface)?.showDisconnected(
            deviceName: deviceName
        )
        present(panel)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.presentationGeneration == generation else { return }
            self.hide()
        }
    }

    func hide() {
        presentationGeneration += 1
        if let panel { visibilityTransition.hide(panel) }
    }

    func updateSourceSize(width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        sourcePixelSize = CGSize(width: width, height: height)
        sourceAspectRatio = CGFloat(width) / CGFloat(height)
        (panel?.contentView as? CameraPreviewSurface)?.updateSourceSize(
            width: width,
            height: height
        )
        applyPreferredShapeToPanel()
    }

    /// Leaving the live-capture surface must release more than window
    /// visibility. AVSampleBufferDisplayLayer retains its renderer and last
    /// IOSurface even after the panel is ordered out, which keeps unnecessary
    /// CoreMedia/VideoToolbox state alive throughout an editor session.
    func releaseResources() {
        presentationGeneration += 1
        guard let panel else {
            frameSink.attach(nil)
            return
        }
        visibilityTransition.cancel(panel)
        (panel.contentView as? CameraPreviewSurface)?.releaseResources()
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
        self.panel = nil
        hasPositionedPanel = false
        frameSink.attach(nil)
    }

    private func preparedPanel() -> CameraPreviewPanel {
        let panel = panel ?? makePanel()
        self.panel = panel
        applyPreferredShape(to: panel)
        panel.contentView?.needsLayout = true
        panel.contentView?.layoutSubtreeIfNeeded()
        return panel
    }

    private func present(_ panel: CameraPreviewPanel) {
        if !hasPositionedPanel {
            position(panel)
            hasPositionedPanel = true
        }
        visibilityTransition.present(panel)
    }

    private func makePanel() -> CameraPreviewPanel {
        let size = CGSize(width: 240, height: 240)
        let panel = CameraPreviewPanel(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.identifier = cameraPreviewWindowIdentifier
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.sharingType = .readOnly
        panel.isMovableByWindowBackground = true
        let surface = CameraPreviewSurface(
            frame: CGRect(origin: .zero, size: size),
            session: session,
            frameSink: frameSink
        )
        surface.mirrored = mirrored
        surface.autoresizingMask = [.width, .height]
        panel.contentView = surface
        return panel
    }

    private func applyPreferredShapeToPanel() {
        guard let panel else { return }
        let previousCentre = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        applyPreferredShape(to: panel)
        var frame = panel.frame
        frame.origin = CGPoint(
            x: previousCentre.x - frame.width / 2,
            y: previousCentre.y - frame.height / 2
        )
        panel.setFrame(frame, display: true)
    }

    private func applyPreferredShape(to panel: CameraPreviewPanel) {
        let shape = AppPreferences.recordingCameraPreviewShape
        let bubble: CGSize
        switch shape {
        case .circle, .roundedSquare:
            bubble = CGSize(width: 240, height: 240)
        case .sourceAspect:
            let longEdge: CGFloat = 288
            let aspect = max(sourceAspectRatio ?? 16 / 9, 0.01)
            bubble = aspect >= 1
                ? CGSize(width: longEdge, height: longEdge / aspect)
                : CGSize(width: longEdge * aspect, height: longEdge)
        }
        let margin = CameraPreviewSurface.margin
        let size = CGSize(width: bubble.width + margin * 2, height: bubble.height + margin * 2)
        if abs(panel.frame.width - size.width) > 0.5
            || abs(panel.frame.height - size.height) > 0.5 {
            panel.setContentSize(size)
        }
        if let surface = panel.contentView as? CameraPreviewSurface {
            // `setContentSize` does not guarantee that an existing custom
            // content view has completed its resize before this layout pass.
            // A stale rectangular surface is exactly what flattens the top and
            // bottom of a requested circle, so establish the aperture here.
            surface.frame = CGRect(origin: .zero, size: size)
            if let sourcePixelSize {
                surface.updateSourceSize(
                    width: Int(sourcePixelSize.width),
                    height: Int(sourcePixelSize.height)
                )
            }
            surface.apply(shape: shape)
            surface.layoutSubtreeIfNeeded()
        }
    }

    private func position(_ panel: NSPanel) {
        let recorderScreen = NSApplication.shared.windows.first(where: {
            $0.identifier == recorderMainWindowIdentifier
        })?.screen
        guard let visibleFrame = recorderScreen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSScreen.screens.first?.visibleFrame
        else { return }
        var frame = panel.frame
        frame.origin = CGPoint(
            x: visibleFrame.maxX - frame.width - 24,
            y: visibleFrame.midY - frame.height / 2
        )
        panel.setFrame(frame, display: false)
    }
}
