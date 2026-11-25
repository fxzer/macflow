import AppKit
import AVFoundation
import CoreMedia

final class CameraPreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class CameraPreviewSurface: NSView {
    var mirrored = true
    private let session: AVCaptureSession
    private let frameSink: ImmediateCameraPreviewFrameSink
    private let previewLayer: AVSampleBufferDisplayLayer
    private let statusView = NSView()
    private let statusSpinner = NSProgressIndicator()
    private let statusTitle = NSTextField(labelWithString: "")
    private var statusTitleKey = ""
    private var languageBinding: AppLanguageBinding?
    private let statusDeviceName = NSTextField(labelWithString: "")
    private var previewShape = AppPreferences.recordingCameraPreviewShape
    private var sourceSize: CGSize?
    private let apertureMaskLayer = CAShapeLayer()
    private let apertureBorderLayer = CAShapeLayer()
    /// The compositor draws video outside an arbitrary path mask, which left a
    /// circular bubble with four flat sides. A corner radius on the video's
    /// own container is honoured exactly.
    private let videoClipLayer = CALayer()
    /// Clear space the window keeps around the bubble on every side.
    static let margin: CGFloat = 12

    init(
        frame frameRect: NSRect,
        session: AVCaptureSession,
        frameSink: ImmediateCameraPreviewFrameSink
    ) {
        self.session = session
        self.frameSink = frameSink
        previewLayer = AVSampleBufferDisplayLayer()
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        // Opaque inside the aperture: wherever the picture does not reach, the
        // bubble is still a whole shape instead of a clipped one.
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.mask = apertureMaskLayer
        apertureMaskLayer.fillColor = NSColor.black.cgColor
        apertureBorderLayer.fillColor = NSColor.clear.cgColor
        apertureBorderLayer.strokeColor = NSColor.white.withAlphaComponent(0.22).cgColor
        apertureBorderLayer.lineWidth = 1
        layer?.addSublayer(apertureBorderLayer)
        previewLayer.videoGravity = .resizeAspectFill
        frameSink.attach(previewLayer.sampleBufferRenderer)
        videoClipLayer.masksToBounds = true
        videoClipLayer.cornerCurve = .circular
        videoClipLayer.addSublayer(previewLayer)
        layer?.insertSublayer(videoClipLayer, below: apertureBorderLayer)

        statusView.wantsLayer = true
        statusView.layer?.backgroundColor = RecorderStyle.baseNSColor.withAlphaComponent(0.94).cgColor
        statusView.isHidden = true
        addSubview(statusView)

        statusSpinner.style = .spinning
        statusSpinner.controlSize = .small
        statusSpinner.appearance = nil
        statusView.addSubview(statusSpinner)

        statusTitle.alignment = .center
        statusTitle.font = .systemFont(ofSize: 15, weight: .semibold)
        statusTitle.textColor = RecorderStyle.inkNSColor
        statusView.addSubview(statusTitle)

        statusDeviceName.alignment = .center
        statusDeviceName.font = .systemFont(ofSize: 11, weight: .medium)
        statusDeviceName.textColor = RecorderStyle.inkNSColor.withAlphaComponent(0.58)
        statusDeviceName.lineBreakMode = .byTruncatingMiddle
        statusView.addSubview(statusDeviceName)
        languageBinding = AppLanguageBinding { [weak self] in
            guard let self else { return }
            self.statusTitle.stringValue = appLocalized(self.statusTitleKey)
            self.needsLayout = true
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            statusView.layer?.backgroundColor = RecorderStyle.baseNSColor.withAlphaComponent(0.94).cgColor
            CATransaction.commit()
        }
    }

    func releaseResources() {
        statusSpinner.stopAnimation(nil)
        previewLayer.stopRequestingMediaData()
        previewLayer.flushAndRemoveImage()
        previewLayer.removeFromSuperlayer()
        frameSink.attach(nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { true }

    func showConnecting(deviceName: String) {
        previewLayer.flushAndRemoveImage()
        statusTitleKey = "正在连接"
        statusTitle.stringValue = appLocalized(statusTitleKey)
        statusDeviceName.stringValue = deviceName
        statusSpinner.isHidden = false
        statusSpinner.startAnimation(nil)
        statusView.isHidden = false
        needsLayout = true
    }

    func showDisconnected(deviceName: String) {
        statusTitleKey = "设备已断开"
        statusTitle.stringValue = appLocalized(statusTitleKey)
        statusDeviceName.stringValue = deviceName
        statusSpinner.stopAnimation(nil)
        statusSpinner.isHidden = true
        statusView.isHidden = false
        needsLayout = true
    }

    func showPreview() {
        statusSpinner.stopAnimation(nil)
        statusView.isHidden = true
        needsLayout = true
    }

    func apply(shape: RecordingCameraPreviewShape) {
        previewShape = shape
        needsLayout = true
    }

    func updateSourceSize(width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        sourceSize = CGSize(width: width, height: height)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // The window carries a clear margin around the bubble, so the shape
        // is never drawn against the window's own edge.
        let aperture = bounds.insetBy(dx: Self.margin, dy: Self.margin)
        let aperturePath = Self.aperturePath(
            shape: previewShape,
            bounds: aperture
        )
        // The picture overscans the aperture. A camera that delivers a frame
        // slightly short of its buffer otherwise leaves the circle with flat,
        // empty edges.
        let viewport = CGRect(origin: .zero, size: aperture.size)
        let overscan: CGFloat = 1.1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        apertureMaskLayer.frame = bounds
        apertureMaskLayer.path = aperturePath
        apertureBorderLayer.frame = bounds
        apertureBorderLayer.path = Self.aperturePath(
            shape: previewShape,
            bounds: aperture.insetBy(dx: 0.5, dy: 0.5)
        )
        videoClipLayer.frame = aperture
        switch previewShape {
        case .circle: videoClipLayer.cornerRadius = min(aperture.width, aperture.height) / 2
        case .roundedSquare: videoClipLayer.cornerRadius = 42
        case .sourceAspect: videoClipLayer.cornerRadius = min(28, min(aperture.width, aperture.height) * 0.16)
        }
        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.bounds = CGRect(origin: .zero, size: viewport.size)
        previewLayer.position = CGPoint(x: viewport.midX, y: viewport.midY)
        let sourceWidth = Int(sourceSize?.width ?? 0)
        let sourceHeight = Int(sourceSize?.height ?? 0)
        let fillScale = RecordingCameraPreviewScalePolicy.correctionScale(
            sourceWidth: sourceWidth,
            sourceHeight: sourceHeight
        )
        previewLayer.setAffineTransform(
            CGAffineTransform(scaleX: (mirrored ? -fillScale : fillScale) * overscan, y: fillScale * overscan)
        )
        CATransaction.commit()

        statusView.frame = aperture
        statusView.layer?.cornerRadius = 0
        let centerY = aperture.height / 2
        if statusSpinner.isHidden {
            statusTitle.frame = CGRect(
                x: 22,
                y: centerY - 4,
                width: aperture.width - 44,
                height: 22
            )
        } else {
            statusSpinner.frame = CGRect(
                x: aperture.width / 2 - 9,
                y: centerY + 24,
                width: 18,
                height: 18
            )
            statusTitle.frame = CGRect(
                x: 22,
                y: centerY - 8,
                width: aperture.width - 44,
                height: 22
            )
        }
        statusDeviceName.frame = CGRect(
            x: 30,
            y: centerY - 31,
            width: aperture.width - 60,
            height: 18
        )
    }

    private static func aperturePath(
        shape: RecordingCameraPreviewShape,
        bounds: CGRect
    ) -> CGPath {
        switch shape {
        case .circle:
            // An explicit ellipse path is immune to stale corner-radius and
            // backing-layer bounds, and produces a true round aperture when the
            // requested surface is square.
            return CGPath(ellipseIn: bounds, transform: nil)
        case .roundedSquare:
            return CGPath(
                roundedRect: bounds,
                cornerWidth: 42,
                cornerHeight: 42,
                transform: nil
            )
        case .sourceAspect:
            let radius = min(28, min(bounds.width, bounds.height) * 0.16)
            return CGPath(
                roundedRect: bounds,
                cornerWidth: radius,
                cornerHeight: radius,
                transform: nil
            )
        }
    }
}
