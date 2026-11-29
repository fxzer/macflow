import AppKit
import AVFoundation
import Combine
import RecorderCore
import SwiftUI

enum RecorderInputKind { case microphone, camera, systemAudio }

struct RecorderInputPopover: View {
    @ObservedObject var model: AppModel
    let kind: RecorderInputKind
    private var title: String {
        switch kind { case .microphone: "麦克风"; case .camera: "摄像头"; case .systemAudio: model.configuration.source == .device ? "设备声音" : "系统声音" }
    }
    private var isOn: Bool {
        switch kind { case .microphone: model.configuration.recordsMicrophone; case .camera: model.configuration.recordsCamera; case .systemAudio: model.configuration.recordsSystemAudio }
    }
    private var enabled: Binding<Bool> {
        Binding(get: { isOn }, set: { value in
            switch kind {
            case .microphone: model.setDefaultMicrophoneRecordingEnabled(value)
            case .camera: model.selectCamera(value ? model.availableCameras.first : nil)
            case .systemAudio: model.setDefaultSystemAudioRecordingEnabled(value)
            }
        })
    }
    @State private var expandedResolution = false

    var body: some View {
        RecorderPopoverSurface {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: enabled) {
                    Text(appLocalized(title))
                        .font(.appUI(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(RecorderStyle.switchTint)
                .padding(.horizontal, 10).frame(height: 40)
                switch kind {
                case .microphone: microphone
                case .camera: camera
                case .systemAudio: systemAudio
                }
            }
            .animation(SpringMotion.layout, value: isOn)
        }
        // The list is always current when it opens; nobody should have to ask.
        .onAppear { if kind != .systemAudio { model.refreshCaptureDevicesInBackground() } }
    }

    private var microphone: some View {
        VStack(alignment: .leading, spacing: 4) {
            deviceList(model.availableMicrophones, selectedID: model.configuration.microphoneDeviceID, action: model.selectMicrophone)
            if model.configuration.recordsMicrophone {
                RecorderLevelWave(meter: model.microphoneInputLevel)
                    .frame(height: 40)
                    .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 6)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .accessibilityLabel(appLocalized("输入电平"))
            }
        }
    }

    private var camera: some View {
        VStack(alignment: .leading, spacing: 4) {
            deviceList(model.availableCameras, selectedID: model.configuration.cameraDeviceID, action: model.selectCamera)
            if model.configuration.recordsCamera {
                RecorderCameraPreview(sink: model.configurationCameraFrameSink, mirrored: model.recordingCameraMirrored)
                    .frame(height: 152).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        if model.cameraRuntimeFormat == nil {
                            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(RecorderStyle.silver, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        // The two things done to the picture sit on the picture.
                        HStack(spacing: 6) {
                            previewButton("arrow.left.and.right", title: "镜像画面", active: model.recordingCameraMirrored) {
                                model.recordingCameraMirrored.toggle()
                            }
                            previewButton("wand.and.stars", title: "系统视频效果…", active: false) {
                                RecorderPopoverPresenter.shared.dismiss()
                                CaptureDeviceCatalog.showSystemVideoEffects()
                            }
                        }
                        .padding(8)
                    }
                    .padding(.horizontal, 10).padding(.top, 6)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                Button {
                    withAnimation(SpringMotion.layout) { expandedResolution.toggle() }
                } label: {
                    HStack {
                        Text(model.cameraRuntimeFormat?.label ?? appLocalized("采集分辨率"))
                            .font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit()
                            .foregroundStyle(RecorderStyle.muted)
                        Spacer()
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(RecorderStyle.faint)
                            .rotationEffect(.degrees(expandedResolution ? 180 : 0))
                    }
                    .padding(.horizontal, 10).frame(height: 34)
                    .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 10))
                .appButtonKeyboardFocus(in: RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel(appLocalized("采集分辨率"))
                if expandedResolution {
                    VStack(spacing: 2) {
                        RecorderChoiceRow(title: "自动", selected: model.configuration.cameraCaptureResolution == nil, isAlternative: true) { model.selectCameraCaptureResolution(nil) }
                        ForEach(model.availableCameraResolutions) { size in
                            RecorderChoiceRow(title: size.label, selected: model.configuration.cameraCaptureResolution == size, isAlternative: true) { model.selectCameraCaptureResolution(size) }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private func previewButton(_ symbol: String, title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(active ? RecorderStyle.onPrimary : RecorderStyle.mediaInk)
                .frame(width: 28, height: 28)
                .background(active ? RecorderStyle.primaryFill.opacity(0.95) : RecorderStyle.mediaOverlay, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 14))
        .appButtonKeyboardFocus(in: Circle(), color: RecorderStyle.chrome.opacity(0.7))
        .help(appLocalized(title)).accessibilityLabel(appLocalized(title))
        .animation(SpringMotion.quick, value: active)
    }

    private var selectedSystemAudioScope: SystemAudioScope {
        model.configuration.systemAudioScope
    }

    private var systemAudio: some View {
        VStack(alignment: .leading, spacing: 2) {
            if model.configuration.source == .device {
                Text("录制所选设备的声音").foregroundStyle(RecorderStyle.muted).padding(.horizontal, 10).padding(.vertical, 6)
            } else {
                RecorderChoiceRow(title: "全部系统声音", selected: selectedSystemAudioScope == .all, isAlternative: true) {
                    model.setDefaultSystemAudioRecordingEnabled(true, scope: .all)
                }
                RecorderChoiceRow(title: "所选窗口 App", selected: selectedSystemAudioScope == .selectedApplication,
                                  subtitle: model.configuration.selectedApplicationName, isAlternative: true) {
                    model.setDefaultSystemAudioRecordingEnabled(true, scope: .selectedApplication)
                }
                .disabled(model.configuration.source != .window
                    || model.configuration.selectedApplicationBundleIdentifier == nil)
                .help(appLocalized("选择窗口后可只录制该 App 的声音"))
            }
        }.disabled(!model.configuration.recordsSystemAudio).opacity(model.configuration.recordsSystemAudio ? 1 : 0.4)
    }

    private func deviceList(_ devices: [CaptureDeviceInfo], selectedID: String?, action: @escaping (CaptureDeviceInfo?) -> Void) -> some View {
        VStack(spacing: 2) {
            if devices.isEmpty {
                let status = AVCaptureDevice.authorizationStatus(for: kind == .camera ? .video : .audio)
                if status == .denied || status == .restricted {
                    HStack {
                        Text("未授权").foregroundStyle(RecorderStyle.muted)
                        Spacer()
                        Button("前往系统设置") {
                            let isCamera = kind == .camera
                            RecorderPopoverPresenter.shared.dismissAndPerform {
                                if isCamera { model.openCameraPrivacySettings() }
                                else { model.openMicrophonePrivacySettings() }
                            }
                        }.buttonStyle(.plain)
                    }.padding(.horizontal, 10).padding(.vertical, 8)
                } else if status == .notDetermined {
                    Button("授权访问设备") {
                        Task { @MainActor in
                            _ = await AVCaptureDevice.requestAccess(for: kind == .camera ? .video : .audio)
                            model.refreshCaptureDevicesInBackground()
                        }
                    }.buttonStyle(.plain).padding(10)
                } else {
                    Text("未发现设备").foregroundStyle(RecorderStyle.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 8)
                }
            }
            ForEach(devices) { device in
                RecorderChoiceRow(title: device.name, selected: selectedID == device.id, isAlternative: true) { action(device) }
            }
        }
    }
}

/// The last couple of seconds of the microphone, scrolling. Quiet rooms draw
/// a resting line; speech draws itself.
struct RecorderLevelWave: View {
    @ObservedObject var meter: LiveMicrophoneLevelState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var samples = [Double](repeating: 0, count: 44)
    private let fastClock = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
    private let reducedClock = Timer.publish(every: 0.12, on: .main, in: .common).autoconnect()

    var body: some View {
        let shouldReduce = reduceMotion || SpringMotion.reducesMotion
        Canvas { context, size in
            let spacing: CGFloat = 2.5
            let count = samples.count
            let width = max(1, (size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            for index in samples.indices {
                let value = samples[index]
                let barHeight = max(2.5, size.height * min(1, value * 1.5))
                let x = CGFloat(index) * (width + spacing)
                let y = (size.height - barHeight) / 2
                let rect = CGRect(x: x, y: y, width: width, height: barHeight)
                let path = Capsule(style: .continuous).path(in: rect)
                let opacity = 0.35 + 0.65 * Double(index) / Double(count - 1)
                let baseColor: Color = value > 0.03 ? RecorderStyle.mint : RecorderStyle.faint
                context.fill(path, with: .color(baseColor.opacity(opacity)))
            }
        }
        .onReceive(fastClock) { _ in
            guard !shouldReduce else { return }
            appendSample()
        }
        .onReceive(reducedClock) { _ in
            guard shouldReduce else { return }
            appendSample()
        }
    }

    private func appendSample() {
        var next = samples
        next.removeFirst()
        next.append(min(max(meter.value, 0), 1))
        samples = next
    }
}

/// Everything that is not needed for every take: where it goes, how it is
/// encoded, old projects, the memo, and the way out. Controls explain
/// themselves; there are no captions.
struct RecorderSavePopover: View {
    @AppStorage(AppPreferences.automaticallyCreatesZoomsKey) private var automaticallyCreatesZooms = true
    @AppStorage(RecordingTargetPreferences.countdownKey) private var countdownSeconds = 0
    @ObservedObject var model: AppModel
    @ObservedObject private var memo = RecorderMemoController.shared
    @Namespace private var codecSelection
    private var countdownChoices: [RecordingCountdownDelay] {
        countdownSeconds == RecordingCountdownDelay.brief.rawValue
            ? RecordingCountdownDelay.allCases
            : [.off, .standard, .extended]
    }
    var body: some View {
        RecorderPopoverSurface(width: 300) {
            VStack(alignment: .leading, spacing: 4) {
                // 1. 高频录前行为
                countdownControl
                if model.configuration.source != .device {
                    RecorderSaveToggleRow(
                        title: "隐藏程序坞",
                        symbol: "dock.rectangle",
                        isOn: Binding(get: { model.configuration.hidesDock }, set: { model.setHidesDock($0) })
                    )
                    RecorderSaveToggleRow(
                        title: "隐藏桌面文件",
                        symbol: "menubar.dock.rectangle",
                        isOn: Binding(get: { model.configuration.hidesDesktopFiles }, set: { model.setHidesDesktopFiles($0) })
                    )
                }
                RecorderSaveToggleRow(title: "自动添加缩放", symbol: "viewfinder", isOn: $automaticallyCreatesZooms)
                    .accessibilityIdentifier("recorder.automatic-zoom")

                // 2. 画质与编码
                if model.configuration.source != .device {
                    rule
                    resolutionControl
                    codecControl
                }

                rule

                // 3. 工具与应用
                if !model.captureReadiness.hasScreenRecordingPermission {
                    projectAction("前往系统设置", symbol: "lock.shield") { model.openScreenRecordingSettings() }
                }
                RecorderSaveActionRow(title: memo.isVisible ? "收起备忘录" : "打开备忘录", symbol: "text.alignleft", showsChevron: false) {
                    RecorderPopoverPresenter.shared.dismissAndPerform { WindowCoordinator.toggleRecorderMemo() }
                }
                RecorderSaveActionRow(title: "偏好设置…", symbol: "gearshape", showsChevron: false) {
                    RecorderPopoverPresenter.shared.dismissAndPerform {
                        AppSettingsWindowController.shared.show()
                    }
                }
                RecorderSaveActionRow(title: "退出 MacFlow", symbol: "power", showsChevron: false) {
                    RecorderPopoverPresenter.shared.dismissAndPerform {
                        MacFlowApplicationDelegate.requestApplicationTermination()
                    }
                }
                if let warning = model.captureReadiness.frameRateWarningText {
                    Text(warning).font(.appUI(size: 11)).foregroundStyle(RecorderStyle.muted)
                        .padding(.horizontal, 8).padding(.top, 4)
                }
            }
        }
    }

    private var rule: some View {
        Rectangle()
            .fill(RecorderStyle.chrome.opacity(0.11))
            .frame(height: 1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
    }

    private var resolutionControl: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles.tv").font(.system(size: 13, weight: .medium))
                    .frame(width: 18).foregroundStyle(RecorderStyle.muted)
                Text(appLocalized("录制分辨率"))
                    .font(.appUI(size: 13, weight: .medium))
                Spacer(minLength: 4)
                Text(appLocalized(model.configuration.captureResolutionLimit.rawValue))
                    .font(.appUI(size: 11, weight: .medium))
                    .foregroundStyle(RecorderStyle.muted)
                    .accessibilityIdentifier("recorder.resolution.value")
            }
            HStack(spacing: 0) {
                ForEach(CaptureResolutionLimit.allCases) { limit in
                    let selected = model.configuration.captureResolutionLimit == limit
                    Button {
                        withAnimation(SpringMotion.quick) {
                            model.captureSetup.setResolutionLimit(limit)
                        }
                    } label: {
                        Text(resolutionSegmentLabel(for: limit))
                            .font(.appUI(size: 11, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? RecorderStyle.ink : RecorderStyle.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity).frame(height: 28)
                            .background {
                                if selected {
                                    Capsule().fill(RecorderStyle.selection)
                                        .matchedGeometryEffect(id: "resolution", in: codecSelection)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 14))
                    .appButtonKeyboardFocus(in: Capsule())
                    .accessibilityLabel(appLocalized(limit.rawValue))
                    .accessibilityValue(selected ? appLocalized("已选择") : "")
                    .accessibilityIdentifier("recorder.resolution.\(limit.rawValue)")
                }
            }
            .padding(2)
            .background(RecorderStyle.silver, in: Capsule())
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .animation(SpringMotion.quick, value: model.configuration.captureResolutionLimit)
    }

    private func resolutionSegmentLabel(for limit: CaptureResolutionLimit) -> String {
        switch limit {
        case .native: appLocalized("原始")
        case .uhd: "4K"
        case .fullHD: "1080p"
        }
    }

    private var codecControl: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "film").font(.system(size: 13, weight: .medium))
                    .frame(width: 18).foregroundStyle(RecorderStyle.muted)
                Text(appLocalized("视频编码"))
                    .font(.appUI(size: 13, weight: .medium))
                Spacer(minLength: 4)
                Text(codecLabel(for: model.configuration.captureCodec))
                    .font(.appUI(size: 11, weight: .medium))
                    .foregroundStyle(RecorderStyle.muted)
            }
            HStack(spacing: 0) {
                ForEach(CaptureCodec.allCases) { codec in
                    let selected = model.configuration.captureCodec == codec
                    Button {
                        withAnimation(SpringMotion.quick) {
                            model.captureSetup.setCaptureCodec(codec)
                        }
                    } label: {
                        Text(codecLabel(for: codec))
                            .font(.appUI(size: 11, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? RecorderStyle.ink : RecorderStyle.muted)
                            .frame(maxWidth: .infinity).frame(height: 28)
                            .background {
                                if selected {
                                    Capsule().fill(RecorderStyle.selection)
                                        .matchedGeometryEffect(id: "codec", in: codecSelection)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 14))
                    .appButtonKeyboardFocus(in: Capsule())
                    .accessibilityValue(selected ? appLocalized("已选择") : "")
                }
            }
            .padding(2)
            .background(RecorderStyle.silver, in: Capsule())
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .animation(SpringMotion.quick, value: model.configuration.captureCodec)
    }

    private func codecLabel(for codec: CaptureCodec) -> String {
        codec == .proRes422 ? "ProRes" : codec.rawValue
    }

    private var countdownControl: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "timer").font(.system(size: 13, weight: .medium))
                    .frame(width: 18).foregroundStyle(RecorderStyle.muted)
                Text(appLocalized("开始前倒计时"))
                    .font(.appUI(size: 13, weight: .medium))
                Spacer(minLength: 4)
                Text(appLocalized(RecordingCountdownDelay(rawValue: countdownSeconds)?.label ?? "关闭"))
                    .font(.appUI(size: 11, weight: .medium))
                    .foregroundStyle(RecorderStyle.muted)
                    .accessibilityIdentifier("recorder.countdown.value")
            }
            HStack(spacing: 0) {
                ForEach(countdownChoices) { delay in
                    let selected = countdownSeconds == delay.rawValue
                    Button {
                        withAnimation(SpringMotion.quick) { countdownSeconds = delay.rawValue }
                    } label: {
                        Text(appLocalized(delay.label))
                            .font(.appUI(size: 11, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? RecorderStyle.ink : RecorderStyle.muted)
                            .frame(maxWidth: .infinity).frame(height: 28)
                            .background {
                                if selected {
                                    Capsule().fill(RecorderStyle.selection)
                                        .matchedGeometryEffect(id: "countdown", in: codecSelection)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(RecorderPlainPressButtonStyle(cornerRadius: 14))
                    .appButtonKeyboardFocus(in: Capsule())
                    .accessibilityValue(selected ? appLocalized("已选择") : "")
                    .accessibilityIdentifier("recorder.countdown.\(delay.rawValue)")
                }
            }
            .padding(2)
            .background(RecorderStyle.silver, in: Capsule())
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
    }

    private func projectAction(_ title: String, symbol: String, enabled: Bool = true, action: @escaping @MainActor () -> Void) -> some View {
        RecorderSaveActionRow(title: title, symbol: symbol, enabled: enabled, showsChevron: false) {
            RecorderPopoverPresenter.shared.dismissAndPerform(action)
        }
    }
}

struct RecorderCameraPreview: NSViewRepresentable {
    let sink: ImmediateCameraPreviewFrameSink
    let mirrored: Bool
    func makeNSView(context: Context) -> RecorderCameraPreviewView { RecorderCameraPreviewView(sink: sink) }
    func updateNSView(_ view: RecorderCameraPreviewView, context: Context) { view.mirrored = mirrored; view.needsLayout = true }
    static func dismantleNSView(_ view: RecorderCameraPreviewView, coordinator: ()) { view.releasePreview() }
}
final class RecorderCameraPreviewView: NSView {
    private let sink: ImmediateCameraPreviewFrameSink
    private let displayLayer = AVSampleBufferDisplayLayer()
    var mirrored = true
    init(sink: ImmediateCameraPreviewFrameSink) {
        self.sink = sink
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = RecorderStyle.chromeNSColor.withAlphaComponent(0.06).cgColor
        displayLayer.videoGravity = .resizeAspectFill
        layer?.addSublayer(displayLayer)
        sink.attach(displayLayer.sampleBufferRenderer)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = RecorderStyle.chromeNSColor.withAlphaComponent(0.06).cgColor
        }
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        displayLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        displayLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        displayLayer.setAffineTransform(CGAffineTransform(scaleX: mirrored ? -1 : 1, y: 1))
        CATransaction.commit()
    }
    func releasePreview() { sink.attach(nil); displayLayer.flushAndRemoveImage() }
}
