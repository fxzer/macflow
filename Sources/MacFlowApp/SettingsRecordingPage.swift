import AppKit
import AVKit
import Combine
import QuartzCore
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Recording

/// A miniature of the next take: the user's desktop inside the capture
/// viewfinder, the recording bar with the default inputs, and the floating
/// camera in the chosen shape. Controls underneath change the scene.
struct SettingsRecordingPage: View {
    @AppStorage(AppPreferences.automaticallyCreatesZoomsKey) private var automaticallyCreatesZooms = true
    @Binding var recordsSystemAudio: Bool
    @Binding var recordsMicrophone: Bool
    let microphoneName: String
    @Binding var cameraShape: RecordingCameraPreviewShape
    @Binding var recordingShortcut: RecordingHotKeyShortcut
    let recordingShortcutAvailable: Bool
    let recordingShortcutFailure: String?
    let setRecordingShortcut: (RecordingHotKeyShortcut) -> Bool
    @ObservedObject private var desktop = SettingsDesktopPicture.shared
    @State private var isCapturingHotKey = false
    @State private var hotKeyValidationError: String?
    @State private var showsHotKeyInfo = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsRecordingScene(
                systemAudio: recordsSystemAudio,
                microphone: recordsMicrophone,
                shape: cameraShape,
                desktop: desktop
            )

            SettingsGroup {
                VStack(alignment: .leading, spacing: 4) {
                    SettingsControlLine(title: "默认音频输入", titleWidth: 108) {
                        HStack(spacing: 6) {
                            SettingsInputChip(title: "系统声音", onSymbol: "speaker.wave.2.fill", offSymbol: "speaker.slash.fill",
                                              isOn: $recordsSystemAudio, accessibilityLabel: "默认录制系统声音")
                            SettingsInputChip(title: "麦克风", onSymbol: "mic.fill", offSymbol: "mic.slash.fill",
                                              isOn: $recordsMicrophone, accessibilityLabel: "默认录制麦克风声音")
                                .help(microphoneName)
                        }
                    }

                    if recordsMicrophone && !microphoneName.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: "mic.fill").font(.system(size: 9, weight: .medium))
                            Text(microphoneName).lineLimit(1).truncationMode(.middle)
                        }
                        .font(.appUI(size: 11, weight: .medium))
                        .foregroundStyle(SettingsTheme.textFaint)
                        .padding(.leading, SettingsLayout.rowPaddingHorizontal + 120)
                        .padding(.trailing, SettingsLayout.rowPaddingHorizontal)
                        .padding(.bottom, 8)
                        .transition(.opacity.combined(with: .offset(y: -4)))
                    }
                }

                SettingsDivider()

                SettingsControlLine(title: "悬浮窗形状", titleWidth: 108) {
                    SettingsSegmented(
                        options: RecordingCameraPreviewShape.allCases,
                        selection: $cameraShape,
                        label: { $0.label },
                        icon: { shape in
                            switch shape {
                            case .circle: .shapeCircle
                            case .roundedSquare: .shapeRounded
                            case .sourceAspect: .shapeWide
                            }
                        },
                        controlHeight: 28
                    )
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(appLocalized("悬浮窗形状"))
                }

                SettingsDivider()

                SettingsControlLine(title: "自动添加缩放") {
                    Toggle(appLocalized("自动添加缩放"), isOn: $automaticallyCreatesZooms)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(RecorderStyle.switchTint)
                        .accessibilityIdentifier("settings.recording.automatic-zoom")
                }

                SettingsDivider()

                hotKeyControlRow
            }
        }
        .animation(SpringMotion.layout, value: recordsMicrophone)
        .onAppear { desktop.refresh() }
    }

    private var hotKeyControlRow: some View {
        let errorMessage = hotKeyValidationError
            ?? recordingShortcutFailure
            ?? (recordingShortcutAvailable ? nil : appLocalized("快捷键未注册，可能与其他应用冲突。"))

        return HStack(spacing: 12) {
            HStack(spacing: 5) {
                Text(appLocalized("全局录制快捷键"))
                    .font(.appUI(size: 13, weight: .semibold))
                    .foregroundStyle(SettingsTheme.textPrimary)
                    .lineLimit(1)

                Button {
                    showsHotKeyInfo.toggle()
                } label: {
                    AppLineIcon(kind: .info, size: 13)
                        .foregroundStyle(showsHotKeyInfo ? SettingsTheme.textPrimary : SettingsTheme.textFaint)
                        .frame(width: 20, height: 20)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(appLocalized("全局生效 · 再按一次停止录制"))
                .accessibilityLabel(appLocalized("全局生效 · 再按一次停止录制"))
                .popover(isPresented: $showsHotKeyInfo, arrowEdge: .top) {
                    Text(appLocalized("全局生效 · 再按一次停止录制"))
                        .font(.appUI(size: 12, weight: .medium))
                        .foregroundStyle(SettingsTheme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                }
            }

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                if let errorMessage {
                    Text(errorMessage)
                        .font(.appUI(size: 11, weight: .medium))
                        .foregroundStyle(SettingsTheme.recording)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .help(errorMessage)
                        .accessibilityIdentifier("settings.recording.hotkey-status")
                        .transition(.opacity.combined(with: .offset(x: 6)))
                }

                RecordingHotKeyCaptureField(
                    shortcut: recordingShortcut,
                    onCapture: setRecordingShortcut,
                    onCaptureStateChanged: { capturing in
                        withAnimation(SpringMotion.layout) {
                            isCapturingHotKey = capturing
                        }
                    },
                    onValidationErrorChanged: { error in
                        withAnimation(SpringMotion.layout) {
                            hotKeyValidationError = error
                        }
                    }
                )
                .frame(
                    width: RecordingHotKeyCaptureField.preferredWidth(
                        for: recordingShortcut,
                        isCapturing: isCapturingHotKey
                    ),
                    height: 30
                )
                .animation(SpringMotion.layout, value: isCapturingHotKey)
                .animation(SpringMotion.layout, value: recordingShortcut)
                .accessibilityIdentifier("settings.recording.hotkey")

                if recordingShortcut != .standard {
                    Button {
                        _ = setRecordingShortcut(.standard)
                    } label: {
                        AppLineIcon(kind: .refresh, size: 14)
                    }
                    .buttonStyle(SettingsCircleButtonStyle(size: 30))
                    .help(appLocalized("恢复 ⌥R 默认快捷键"))
                    .accessibilityLabel(appLocalized("恢复 ⌥R 默认快捷键"))
                    .transition(.scale(scale: 0.78).combined(with: .opacity))
                }
            }
            .animation(SpringMotion.layout, value: recordingShortcut)
            .animation(SpringMotion.layout, value: errorMessage)
        }
        .padding(.horizontal, SettingsLayout.rowPaddingHorizontal)
        .frame(minHeight: 48)
    }
}

/// An input switch as a compact capsule: lit with the recorder's filled
/// glyph when on, sunk and struck through when off.
private struct SettingsInputChip: View {
    let title: String
    let onSymbol: String
    let offSymbol: String
    @Binding var isOn: Bool
    let accessibilityLabel: String
    @State private var hovered = false

    var body: some View {
        Button {
            withAnimation(SpringMotion.layout) { isOn.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isOn ? onSymbol : offSymbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .contentTransition(SpringMotion.reducesMotion ? .identity : .symbolEffect(.replace))
                    .foregroundStyle(isOn ? SettingsTheme.mint : SettingsTheme.textFaint)
                    .frame(width: 16)
                Text(appLocalized(title))
                    .font(.appUI(size: 12, weight: .semibold))
                    .foregroundStyle(isOn ? SettingsTheme.textPrimary : SettingsTheme.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background {
                Capsule(style: .continuous)
                    .fill(isOn ? SettingsTheme.thumb : RecorderStyle.chrome.opacity(hovered ? 0.08 : 0.05))
                    .shadow(color: isOn ? SettingsTheme.thumbShadow : .clear, radius: 3, y: 1)
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(SettingsTheme.mint.opacity(isOn ? 0.35 : 0), lineWidth: 1)
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(SettingsPressStyle(scale: EditorControlFeedback.pressedScale))
        .appButtonKeyboardFocus(in: Capsule(style: .continuous))
        .onHover { hovered = $0 }
        .animation(SpringMotion.layout, value: isOn)
        .animation(SpringMotion.hover, value: hovered)
        .accessibilityLabel(appLocalized(accessibilityLabel))
        .accessibilityValue(appLocalized(isOn ? "开关状态 · 开启" : "开关状态 · 关闭"))
    }
}

private struct SettingsRecordingScene: View {
    let systemAudio: Bool
    let microphone: Bool
    let shape: RecordingCameraPreviewShape
    @ObservedObject var desktop: SettingsDesktopPicture
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let frame = RoundedRectangle(cornerRadius: SettingsLayout.cardRadius, style: .continuous)
        ZStack {
            SettingsDesk(picture: desktop)

            // A window on the recorded desktop.
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle().fill(Color.primary.opacity(0.18)).frame(width: 5, height: 5)
                    }
                }
                Capsule().fill(Color.primary.opacity(0.12)).frame(width: 96, height: 5)
                Capsule().fill(Color.primary.opacity(0.08)).frame(width: 140, height: 5)
                Capsule().fill(Color.primary.opacity(0.08)).frame(width: 74, height: 5)
            }
            .padding(12)
            .frame(width: 210, height: 108, alignment: .topLeading)
            .background(RecorderStyle.base, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.leading, 34)
            .padding(.top, 30)

            // The capture viewfinder, as on the real display selection.
            CaptureViewfinder(inset: 10, arm: 18, radius: 10)
                .stroke(Color.white.opacity(0.92), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .shadow(color: .black.opacity(0.3), radius: 3)

            // The floating camera.
            SettingsCameraBubble(shape: shape)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 18)
                .padding(.bottom, 18)

            // The recording bar, showing the defaults it will start with.
            SettingsMiniRecorderBar(systemAudio: systemAudio, microphone: microphone)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 18)
        }
        .frame(height: 284)
        .clipShape(frame)
        .overlay {
            frame
                .strokeBorder(SettingsTheme.cardBorder, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .shadow(color: SettingsTheme.cardShadow, radius: 2.5, y: 1)
        .accessibilityHidden(true)
    }
}

/// A 1:1 miniature of `RecorderSetupSurface` (561x62 at 0.52x scale).
private struct SettingsMiniRecorderBar: View {
    let systemAudio: Bool
    let microphone: Bool

    private static let naturalSize = CGSize(width: 561, height: 62)
    private static let scale: CGFloat = 0.52
    private static let endcapSize: CGFloat = 36
    private static let itemSize: CGFloat = 50
    private static let itemCornerRadius: CGFloat = 14

    var body: some View {
        HStack(spacing: 0) {
            // Left dismiss endcap.
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(RecorderStyle.muted)
                .frame(width: Self.endcapSize, height: Self.endcapSize)
                .background(RecorderStyle.silver, in: Circle())

            barDivider

            // Left 4 capture source triggers.
            HStack(spacing: 2) {
                sourceItem(.display, title: "显示器")
                sourceItem(.window, title: "窗口")
                sourceItem(.area, title: "区域")
                sourceItem(.device, title: "设备")
            }

            barDivider

            // Right 4 controls: microphone, camera, system audio, projects.
            HStack(spacing: 2) {
                inputItem(
                    title: "麦克风",
                    symbol: microphone ? "mic.fill" : "mic.slash.fill",
                    active: microphone,
                    showActiveRing: true
                )
                inputItem(
                    title: "摄像头",
                    symbol: "video.fill",
                    active: true,
                    showActiveRing: false
                )
                inputItem(
                    title: "系统声音",
                    symbol: systemAudio ? "speaker.wave.2.fill" : "speaker.slash.fill",
                    active: systemAudio,
                    showActiveRing: false
                )
                inputItem(
                    title: "项目",
                    symbol: "folder",
                    active: true,
                    mutedWhenActive: true,
                    showActiveRing: false
                )
            }

            barDivider

            // Right more endcap.
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(RecorderStyle.muted)
                .frame(width: Self.endcapSize, height: Self.endcapSize)
                .background(RecorderStyle.silver, in: Circle())
        }
        .padding(.horizontal, 13)
        .frame(width: Self.naturalSize.width, height: Self.naturalSize.height)
        .foregroundStyle(RecorderStyle.ink)
        .recorderSurface(radius: 31, castsShadow: true)
        .scaleEffect(Self.scale, anchor: .center)
        .frame(
            width: (Self.naturalSize.width * Self.scale).rounded(),
            height: (Self.naturalSize.height * Self.scale).rounded()
        )
    }

    private var barDivider: some View {
        Rectangle()
            .fill(RecorderStyle.line)
            .frame(width: 1, height: 22)
            .padding(.horizontal, 8)
    }

    private func sourceItem(_ mode: CaptureSource, title: String) -> some View {
        VStack(spacing: 4) {
            RecorderModeGlyph(mode: mode, size: 17)
            Text(appLocalized(title))
                .font(.appUI(size: 10.5, weight: .medium))
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(RecorderStyle.ink.opacity(0.78))
        .frame(width: Self.itemSize, height: Self.itemSize)
        .background(Color.clear, in: RoundedRectangle(cornerRadius: Self.itemCornerRadius, style: .continuous))
    }

    private func inputItem(
        title: String,
        symbol: String,
        active: Bool,
        mutedWhenActive: Bool = false,
        showActiveRing: Bool
    ) -> some View {
        VStack(spacing: 3) {
            ZStack {
                if showActiveRing {
                    Circle()
                        .strokeBorder(SettingsTheme.mint, lineWidth: 1.5)
                        .frame(width: 22, height: 22)
                        .scaleEffect(active ? 1 : 0.6)
                        .opacity(active ? 1 : 0)
                }
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .contentTransition(SpringMotion.reducesMotion ? .identity : .symbolEffect(.replace))
                    .foregroundStyle(
                        active
                            ? (mutedWhenActive ? RecorderStyle.ink.opacity(0.82) : RecorderStyle.ink)
                            : RecorderStyle.faint
                    )
            }
            .frame(width: 22, height: 22)

            Text(appLocalized(title))
                .font(.appUI(size: 10.5, weight: active && !mutedWhenActive ? .semibold : .medium))
                .foregroundStyle(
                    active
                        ? (mutedWhenActive ? RecorderStyle.muted : RecorderStyle.ink)
                        : RecorderStyle.faint
                )
                .lineLimit(1)
                .fixedSize()
        }
        .frame(width: Self.itemSize, height: Self.itemSize)
        .animation(SpringMotion.layout, value: active)
    }
}

/// The floating camera bubble. Its size and corners travel on the morph
/// spring, so switching shape reads as one object changing form.
private struct SettingsCameraBubble: View {
    let shape: RecordingCameraPreviewShape

    var body: some View {
        let size: CGSize = switch shape {
        case .circle, .roundedSquare: CGSize(width: 54, height: 54)
        case .sourceAspect: CGSize(width: 82, height: 48)
        }
        let radius: CGFloat = switch shape {
        case .circle: 27
        case .roundedSquare: 13
        case .sourceAspect: 9
        }
        let outline = RoundedRectangle(cornerRadius: radius, style: .continuous)
        outline
            .fill(LinearGradient(
                colors: [Color(red: 0.86, green: 0.78, blue: 0.70), Color(red: 0.56, green: 0.50, blue: 0.48)],
                startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .bottom) {
                Portrait()
                    .fill(LinearGradient(colors: [Color(red: 0.24, green: 0.27, blue: 0.34), Color(red: 0.14, green: 0.15, blue: 0.20)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 40, height: 40)
            }
            .clipShape(outline)
            .overlay { outline.strokeBorder(Color.white.opacity(0.9), lineWidth: 2) }
            .frame(width: size.width, height: size.height)
            .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
            .animation(SpringMotion.layout, value: shape)
    }

    /// Head and shoulders, filled.
    private struct Portrait: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            let head = rect.width * 0.38
            path.addEllipse(in: CGRect(x: rect.midX - head / 2, y: rect.minY + rect.height * 0.14, width: head, height: head))
            path.addRoundedRect(in: CGRect(x: rect.minX + rect.width * 0.10, y: rect.minY + rect.height * 0.64,
                                           width: rect.width * 0.80, height: rect.height * 0.6),
                                cornerSize: CGSize(width: rect.width * 0.38, height: rect.width * 0.38),
                                style: .continuous)
            return path
        }
    }
}
