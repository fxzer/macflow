import AppKit
import RecorderCore
import Combine
import CoreGraphics
import SwiftUI

let recorderMainWindowIdentifier = NSUserInterfaceItemIdentifier(
    "cn.laogou.macflow.main-window"
)

/// FOC-001: an inactive SwiftUI hosting view normally consumes the activation
/// click before its timeline/control receives it. The editor explicitly
/// accepts that first mouse so the same click both restores key status and
/// performs the intended edit after a notification or another app took focus.


@main
enum MacFlowApplication {
    @MainActor
    static func main() {
        _ = AppLanguageSettings.shared
        // SceneBuilder cannot conditionally apply newer scene modifiers.
        // Choose the host before creating the one application delegate.
        if #available(macOS 15.0, *) {
            MacFlowModernApp.main()
        } else {
            MacFlowApp.main()
        }
    }
}

private struct MacFlowApp: App {
    @NSApplicationDelegateAdaptor(MacFlowApplicationDelegate.self)
    private var applicationDelegate

    var body: some Scene { MacFlowSettingsScene() }
}

@available(macOS 15.0, *)
private struct MacFlowModernApp: App {
    @NSApplicationDelegateAdaptor(MacFlowApplicationDelegate.self)
    private var applicationDelegate

    var body: some Scene {
        MacFlowSettingsScene()
            // AppKit owns launch and Dock reopening. Settings is never a
            // default or restored main window, even with old saved state.
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
    }
}

private struct MacFlowSettingsScene: Scene {
    @ObservedObject private var guideAccess = FirstLaunchGuideAccess.shared

    var body: some Scene {
        // The normal app owns no SwiftUI-created main window. A dedicated
        // RecorderPanelController presents the compact recorder surface, while
        // EditorWindowController continues to own the full editor window.
        Settings { AppSettingsView() }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(appLocalized("偏好设置…")) {
                    AppSettingsWindowController.shared.show()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            // Declare this with the scene so SwiftUI retains it when rebuilding
            // the application menu for a different AppKit key window.
            CommandGroup(after: .appSettings) {
                Button(appLocalized("使用引导…")) {
                    WindowCoordinator.showFirstLaunchGuide()
                }
                .disabled(!guideAccess.isAvailable)
            }
            CommandGroup(after: .toolbar) {
                Button(appLocalized("显示/隐藏检查器")) {
                    EditorMenuBridge.shared.inspectorVisibilityRequest.send()
                }
                .keyboardShortcut("i", modifiers: [.option, .command])
                Button(appLocalized("快捷键速查")) {
                    EditorMenuBridge.shared.shortcutCheatsheetRequest.send()
                }
            }
        }
        .environment(\.locale, AppLocalization.shared.locale)
    }

}

/// The menu and settings entry share the same recording-phase gate.
@MainActor
final class FirstLaunchGuideAccess: ObservableObject {
    static let shared = FirstLaunchGuideAccess()
    @Published var isAvailable = false
}

@MainActor
final class RecorderPanelPresentationState: ObservableObject {
    @Published var phase: AppPhase
    @Published var showsFinishingProgressCapsule: Bool
    @Published var presentationRevision: UInt64
    @Published var appearanceEpoch: UInt64
    @Published var bootstrapSize: CGSize
    var onWindowLayoutChange: (RecorderIslandLayout) -> Void = { _ in }
    var acceptsMeasurement: (UInt64) -> Bool = { _ in true }

    init(
        phase: AppPhase,
        showsFinishingProgressCapsule: Bool = false,
        bootstrapSize: CGSize,
        presentationRevision: UInt64 = 0,
        appearanceEpoch: UInt64 = 0
    ) {
        self.phase = phase
        self.showsFinishingProgressCapsule = showsFinishingProgressCapsule
        self.bootstrapSize = bootstrapSize
        self.presentationRevision = presentationRevision
        self.appearanceEpoch = appearanceEpoch
    }
}

private struct RecorderIslandLayoutMeasurement: Equatable {
    let presentationRevision: UInt64
    let appearanceEpoch: UInt64
    let size: CGSize
}

private struct RecorderIslandLayoutReporter {
    let report: (RecorderIslandLayout) -> Void
    let acceptsMeasurement: () -> Bool
}

/// Keep the v0.1.5 size spring inside a temporary drawing canvas. AppKit only
/// reserves/reclaims that canvas; SwiftUI remains the sole animation owner.
struct RecorderMainWindowRoot: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var model: AppModel
    @ObservedObject var presentation: RecorderPanelPresentationState

    var body: some View {
        RecorderMainWindowIslandContent(
            model: model,
            presentation: presentation,
            phase: presentation.phase,
            presentationRevision: presentation.presentationRevision,
            appearanceEpoch: presentation.appearanceEpoch,
            initialSize: presentation.bootstrapSize
        )
        // 隐藏后再出现时以新的 appearanceEpoch 复位布局状态，避免沿用旧阶段残留尺寸触发反向弹簧。
        .id(presentation.appearanceEpoch)
    }
}

private struct RecorderMainWindowIslandContent: View {
    @ObservedObject var model: AppModel
    let presentation: RecorderPanelPresentationState
    let phase: AppPhase
    let presentationRevision: UInt64
    let appearanceEpoch: UInt64
    @State private var islandSize: CGSize
    @State private var windowLayout: RecorderIslandLayout
    @State private var hasMeasuredCurrentEpoch = false
    @State private var sizeAnimationRevision: UInt64 = 0
    @State private var layoutReporter: RecorderIslandLayoutReporter?

    init(
        model: AppModel,
        presentation: RecorderPanelPresentationState,
        phase: AppPhase,
        presentationRevision: UInt64,
        appearanceEpoch: UInt64,
        initialSize: CGSize
    ) {
        self.model = model
        self.presentation = presentation
        self.phase = phase
        self.presentationRevision = presentationRevision
        self.appearanceEpoch = appearanceEpoch
        _islandSize = State(initialValue: initialSize)
        _windowLayout = State(initialValue: .compact(initialSize))
    }

    var body: some View {
        ZStack {
            RecorderSurfaceShape(radius: islandSize.height / 2, castsShadow: true)
                .frame(width: islandSize.width, height: islandSize.height)
                .allowsHitTesting(false)
            // Keep entering and retiring controls inside the same animated
            // capsule as the surface, independent of their intrinsic sizes.
            ZStack {
                switch phase {
                case .setup:
                    if model.isQuickRecordingPending {
                        island { RecorderCountdownBar(model: model) }
                    } else {
                        island { SetupView(model: model) }
                    }
                case .preparing, .recording:
                    island { RecordingBar(model: model) }
                case .finishing:
                    if RecorderPanelPolicy.keepsRecordingBar(
                        phase: .finishing,
                        transitionStage: model.recorderTransitionStage,
                        hasActiveRecordingRun: model.recordingRuns.active != nil,
                        showsFinishingProgressCapsule: presentation.showsFinishingProgressCapsule
                    ) {
                        island { RecordingBar(model: model) }
                    } else {
                        island {
                            RecorderPhaseProgressView(
                                title: model.recorderTransitionStage.title,
                                phase: .finishing,
                                accessibilityIdentifier: RecorderAccessibilityID.phaseFinishing
                            )
                        }
                    }
                case .editor, .recordingComplete:
                    // The panel is already ordered out for this phase; a compact
                    // root remains only to keep the generic host type stable.
                    island {
                        RecorderPhaseProgressView(
                            title: appLocalized("正在打开编辑器…"),
                            phase: .editor,
                            accessibilityIdentifier: "recorder.phase.editor-transition"
                        )
                    }
                }
            }
            .frame(width: islandSize.width, height: islandSize.height)
            .clipShape(Capsule())
        }
        .appMotionSafety()
        .background {
            RecorderIslandInteractionRegion()
                .frame(width: islandSize.width, height: islandSize.height)
                .allowsHitTesting(false)
        }
        .contentShape(Capsule())
        .modifier(RecorderSystemWindowDragModifier())
        .animation(SpringMotion.layout, value: islandSize)
        .animation(SpringMotion.layout, value: phase)
        .animation(SpringMotion.layout, value: model.isQuickRecordingPending)
        .frame(width: windowLayout.canvasSize.width, height: windowLayout.canvasSize.height)
        .animation(nil, value: windowLayout)
        .font(.appUI(.body))
        .appControlFocusAppearance()
    }

    private func island<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .fixedSize()
            .onGeometryChange(for: RecorderIslandLayoutMeasurement.self) { geometry in
                RecorderIslandLayoutMeasurement(
                    presentationRevision: presentationRevision,
                    appearanceEpoch: appearanceEpoch,
                    size: geometry.size
                )
            } action: { measurement in
                let size = measurement.size
                guard measurement.presentationRevision == presentationRevision,
                      measurement.appearanceEpoch == appearanceEpoch,
                      presentation.acceptsMeasurement(measurement.presentationRevision),
                      size.width.isFinite, size.height.isFinite,
                      size.width > 0, size.height > 0 else { return }
                updateIslandSize(size)
            }
            .transition(.recorderContent)
    }

    private func updateIslandSize(_ size: CGSize) {
        let rev = presentationRevision
        // A same-size return to setup still needs the current presentation's
        // reporter. A running spring may finish after its old phase retired.
        layoutReporter = RecorderIslandLayoutReporter(
            report: presentation.onWindowLayoutChange,
            acceptsMeasurement: { presentation.acceptsMeasurement(rev) }
        )
        let isFirstEpochMeasurement = !hasMeasuredCurrentEpoch
        hasMeasuredCurrentEpoch = true
        guard size != islandSize else {
            presentation.onWindowLayoutChange(windowLayout)
            return
        }
        sizeAnimationRevision &+= 1
        let revision = sizeAnimationRevision
        if isFirstEpochMeasurement || islandSize == .zero || SpringMotion.reducesMotion {
            withoutSizeAnimation {
                islandSize = size
                windowLayout = .compact(size)
                presentation.onWindowLayoutChange(windowLayout)
            }
            return
        }

        withoutSizeAnimation {
            windowLayout = .morph(from: islandSize, to: size, retaining: windowLayout)
            presentation.onWindowLayoutChange(windowLayout)
        }
        withAnimation(SpringMotion.layout, completionCriteria: .removed) {
            islandSize = size
        } completion: {
            guard revision == sizeAnimationRevision else { return }
            withoutSizeAnimation {
                windowLayout = .compact(size)
                if let layoutReporter, layoutReporter.acceptsMeasurement() {
                    layoutReporter.report(windowLayout)
                }
            }
        }
    }

    private func withoutSizeAnimation(_ action: () -> Void) {
        var layout = Transaction(animation: nil)
        layout.disablesAnimations = true
        withTransaction(layout, action)
    }
}

/// Content leaves quickly and soft, and arrives a beat after the surface has
/// started to move, pulling into focus as it settles.
private struct RecorderContentPhase: ViewModifier {
    let hidden: Bool
    func body(content: Content) -> some View {
        content
            .opacity(hidden ? 0 : 1)
            .scaleEffect(hidden ? 0.96 : 1)
    }
}

extension AnyTransition {
    static var recorderContent: AnyTransition {
        guard !SpringMotion.reducesMotion else { return .opacity }
        return .asymmetric(
            insertion: .modifier(active: RecorderContentPhase(hidden: true), identity: RecorderContentPhase(hidden: false))
                .animation(SpringMotion.insertion),
            removal: .modifier(active: RecorderContentPhase(hidden: true), identity: RecorderContentPhase(hidden: false))
                .animation(SpringMotion.removal)
        )
    }
}

/// Only the island owns the official window gesture. Its transparent shadow
/// canvas is drawing space, never a drag target.
private struct RecorderSystemWindowDragModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.gesture(WindowDragGesture())
        } else {
            content
        }
    }
}

struct RecorderPhaseProgressView: View {
    let title: String
    let phase: AppPhase
    let accessibilityIdentifier: String

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(title).font(.appUI(size: 13, weight: .medium))
                .fixedSize(horizontal: true, vertical: false)
                .contentTransition(.identity)
                .transaction { $0.animation = nil }
        }
        .foregroundStyle(RecorderStyle.ink)
        .padding(.horizontal, 20)
        .frame(height: 44)
        .animation(SpringMotion.crossfade, value: title)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

/// Holds one immutable editor generation. Opening another project recreates
/// the editor window and therefore constructs a fresh context atomically.
struct EditorSessionHost: View {
    @StateObject private var contextProvider: EditorSessionContextProvider

    init(model: AppModel) {
        _contextProvider = StateObject(
            wrappedValue: EditorSessionContextProvider(model: model)
        )
    }

    var body: some View {
        EditorView(context: contextProvider.context)
            .id(contextProvider.context.id)
            .appControlFocusAppearance()
        // NSWindow owns appearance so native and SwiftUI chrome change in
        // the same transition, before either tree redraws in the new theme.
    }
}
