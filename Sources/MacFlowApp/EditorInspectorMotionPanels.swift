import RecorderCore
import SwiftUI

extension EditorInspectorView {
    @ViewBuilder
    var motionInspector: some View {
        VStack(alignment: .leading, spacing: 14) {
            if motionInspectorMode == .zoom {
                EditorAutomaticZoomControls(
                    store: editorStore,
                    hasPointerClicks: hasRecordedPointerClicks,
                    onAdd: addZoomAtPlayhead,
                    onGenerateAutomatic: generateAutomaticZoomsFromPointerEvents,
                    onError: onError
                )
            }
            if motionInspectorMode == .zoom, let index = selectedZoomAnimationIndex {
                EditorSegmentedControl(
                    options: [ZoomKeyframeOrigin.automatic, .manual],
                    title: { $0 == .automatic ? "自动跟随" : "手动定位" },
                    selection: zoomAnimationOriginBinding(index)
                )
            }

            if motionInspectorMode == .zoom {
                zoomInspector
            } else if case let .screenMotion(id) = editorStore.selection {
                ScreenMotionTargetInspector(
                    sourceImage: playbackController.pausedScreenImage,
                    editorStore: editorStore,
                    clipID: id,
                    onError: onError
                )
            } else {
                EditorScreenMotionStage(
                    screenImage: playbackController.pausedScreenImage,
                    height: 170
                )

                MotionInspectorScopeHeader(
                    title: "屏幕 3D",
                    statusTitle: "未选中片段",
                    showsContextHeader: false,
                    addTitle: "在播放头添加屏幕 3D",
                    onAdd: addScreenMotionAtPlayhead
                )

                if !editorStore.project.timeline.screenMotionClips.isEmpty,
                   !visibleTimelineTracks.contains(.screenMotion) {
                    Button {
                        visibleTimelineTracks.insert(.screenMotion)
                    } label: {
                        EditorSymbolLabel("显示屏幕 3D 轨道", systemImage: "eye")
                    }
                    .buttonStyle(.editorQuiet)
                }

                motionGlobalDefaults
            }
        }
    }

    var motionTypeSelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            EditorSegmentedControl(
                options: EditorMotionInspectorMode.allCases,
                title: { $0 == .screen3D ? "屏幕 3D" : "缩放" },
                icon: { $0 == .screen3D ? "cube.transparent" : "scope" },
                selection: Binding(
                    get: { motionInspectorMode },
                    set: { mode in
                        motionInspectorMode = mode
                        switch mode {
                        case .zoom:
                            if case .zoom = editorStore.selection { return }
                            if editorStore.selection != .zoomTrack {
                                editorStore.selection = .zoomTrack
                            }
                        case .screen3D:
                            if case .screenMotion = editorStore.selection { return }
                            if editorStore.selection != .screenMotionTrack {
                                editorStore.selection = .screenMotionTrack
                            }
                        }
                    }
                )
            )
        }
    }

    var zoomInspector: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let index = selectedZoomAnimationIndex {
                let animation = editorStore.previewProject.zoomAnimations[index]
                let resolvedZoom = zoomTrackCache.resolved(
                    for: editorStore.previewProject.zoomAnimations, duration: timelineDuration
                )
                let zoomTrack = resolvedZoom.track
                EditorZoomFocusPreview(playbackController: playbackController, animation: animation) { previewTime in
                    ZoomFocusMap(
                        mediaSession: mediaSession,
                        liveInteractionUpdates: editorStore.interactionUpdates,
                        outputTime: previewTime,
                        sourcePixelSize: sourcePixelSize,
                        focus: displayedZoomFocusBinding(index),
                        refreshesDuringPlayback: animation.origin == .automatic,
                        isPlaying: playbackController.isPlaying,
                        onEditingChanged: {
                            updateEditorContinuousInteraction(
                                store: editorStore, isEditing: $0,
                                commandScope: .selection,
                                actionName: "调整缩放焦点",
                                onError: onError
                            )
                        },
                        onEditingCancelled: { editorStore.cancelInteraction() },
                        onTextPreviewValidityChanged: {
                            updateEditorTextPreviewValidity(
                                store: editorStore, isValid: $0,
                                commandScope: .selection, selection: .zoom(animation.id),
                                actionName: "调整缩放焦点"
                            )
                        }
                    )
                }
                if animation.origin == .automatic {
                    EditorInfoNote(
                        systemImage: "cursorarrow.motionlines",
                        lines: [appLocalized("录制鼠标位置 · 调整焦点切换为手动定位")]
                    )
                }

                EditorInspectorSection("缩放曲线") {
                    EditorZoomEnvelope(
                        editorStore: editorStore,
                        animation: zoomTrack.clip(id: animation.id) ?? animation,
                        timelineDuration: timelineDuration,
                        scale: zoomAnimationDoubleBinding(index, keyPath: \.scale),
                        enter: zoomAnimationTransitionDurationBinding(index, entering: true),
                        exit: zoomAnimationTransitionDurationBinding(index, entering: false),
                        playbackTime: playbackTime,
                        onError: onError
                    )
                    EditorKnobRow {
                        knob(
                            "放大比例", label: "放大",
                            value: zoomAnimationDoubleBinding(index, keyPath: \.scale),
                            range: 1...6, format: .multiplier
                        )
                        knob(
                            "进入时长", label: "进入",
                            value: zoomAnimationTransitionDurationBinding(index, entering: true),
                            range: 0...3, format: .seconds
                        )
                        knob(
                            "退出时长", label: "退出",
                            value: zoomAnimationTransitionDurationBinding(index, entering: false),
                            range: 0...3, format: .seconds
                        )
                    }
                    .padding(.top, 4)
                    VStack(alignment: .leading, spacing: 7) {
                        Text(appLocalized("缓动曲线"))
                            .font(EditorTypography.controlLabel)
                            .foregroundStyle(EditorTheme.primaryText)
                        EditorTileSelector(
                            options: ZoomEasingPreset.allCases,
                            title: { $0.shortName },
                            icon: zoomEasingIcon,
                            selection: zoomAnimationEasingBinding(index),
                            columnCount: 3
                        )
                        .accessibilityIdentifier("editor.zoom.easing")
                    }
                    if animation.easing == .custom {
                        VStack(spacing: 6) {
                            sliderRow(
                                "控制点 X1",
                                value: zoomAnimationCustomCurveBinding(index, keyPath: \.x1),
                                range: 0...1,
                                format: .decimal2
                            )
                            sliderRow(
                                "控制点 Y1",
                                value: zoomAnimationCustomCurveBinding(index, keyPath: \.y1),
                                range: 0...1,
                                format: .decimal2
                            )
                            sliderRow(
                                "控制点 X2",
                                value: zoomAnimationCustomCurveBinding(index, keyPath: \.x2),
                                range: 0...1,
                                format: .decimal2
                            )
                            sliderRow(
                                "控制点 Y2",
                                value: zoomAnimationCustomCurveBinding(index, keyPath: \.y2),
                                range: 0...1,
                                format: .decimal2
                            )
                        }
                    }
                    zoomTransitionAvailability(animation, resolved: zoomTrack.clip(id: animation.id))
                    Button {
                        applySelectedZoomScaleToAll(animation.scale)
                    } label: {
                        EditorSymbolLabel("将倍率应用到全部缩放", systemImage: "square.stack.3d.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.editorQuiet)
                    .appButtonKeyboardFocus(in: Capsule(style: .continuous))
                    .disabled(editorStore.previewProject.zoomAnimations.count < 2)
                    .help("应用倍率到全部缩放")
                }

                EditorInspectorSection("片段时间", showsTitle: false) {
                    EditorDisclosure(
                        "片段时间",
                        detail: String(
                            format: appLocalized("开始 %@ · 范围 %@"),
                            EditorSliderValueFormat.seconds.text(for: animation.startTime),
                            EditorSliderValueFormat.seconds.text(for: animation.duration)
                        )
                    ) {
                        VStack(spacing: 9) {
                            zoomTimeStepper(
                                "开始位置",
                                value: zoomAnimationStartBinding(index),
                                range: 0...max(timelineDuration - 0.16, 0),
                                resolvedValue: { resolvedZoomStartValue(index, proposed: $0) }
                            )
                            zoomTimeStepper(
                                "片段长度",
                                value: zoomAnimationDurationBinding(index),
                                range: 0.16...max(timelineDuration, 0.16),
                                resolvedValue: { resolvedZoomDurationValue(index, proposed: $0) }
                            )
                        }
                    }
                }

                EditorFocusEffectInspector(editorStore: editorStore,
                    selection: .zoom(animation.id), onError: onError)

                Button("删除片段", role: .destructive) {
                    if let selectedZoomID {
                        do {
                            try editorStore.removeZoom(id: selectedZoomID, actionName: "删除缩放")
                        } catch {
                            onError(error.localizedDescription)
                        }
                    }
                    selectedZoomID = nil
                }
                .buttonStyle(.editorDestructive)
                .appButtonKeyboardFocus(in: Capsule(style: .continuous))
                .padding(.top, 4)
            } else if case .zoom = editorStore.selection {
                EditorInspectorEmptyState(
                    title: "缩放片段已不存在",
                    detail: "它可能已在时间线中删除或被撤销。",
                    systemImage: "scope",
                    actionTitle: "返回缩放",
                    action: { editorStore.selection = .zoomTrack }
                )
            } else {
                // Selection stays on the timeline. When its track is hidden,
                // reveal that workspace before offering the creation gesture.
                if visibleTimelineTracks.contains(.zoom) {
                    VStack(alignment: .leading, spacing: 10) {
                        EditorZoomStage(
                            screenImage: playbackController.pausedScreenImage,
                            height: 170
                        )
                        EditorSymbolLabel(
                            "在“缩放”轨道拖动创建；选中片段后在这里调整",
                            systemImage: "timeline.selection"
                        )
                        .font(.appUI(size: 12))
                        .foregroundStyle(EditorTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    HStack(spacing: 10) {
                        EditorSymbolLabel("缩放轨道已隐藏", systemImage: "eye.slash")
                            .font(.appUI(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("显示缩放轨道") {
                            visibleTimelineTracks.insert(.zoom)
                        }
                        .buttonStyle(.editorQuiet)
                        .fixedSize(horizontal: true, vertical: false)
                        .appButtonKeyboardFocus(in: RoundedRectangle(cornerRadius: EditorInterfaceRadius.control, style: .continuous))
                        .accessibilityIdentifier("editor.inspector.zoom.show-track")
                        .onKeyPress(keys: [.return], phases: .down) { press in
                            guard !isCropping,
                                  press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty else {
                                return .ignored
                            }
                            visibleTimelineTracks.insert(.zoom)
                            return .handled
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)

                }

                motionGlobalDefaults
            }
        }
    }

    @ViewBuilder
    var motionGlobalDefaults: some View {
        EditorDisclosure(
            "新动画过渡",
            detail: EditorSliderValueFormat.seconds.text(
                for: editorStore.previewProject.motion.defaultZoomTransitionDuration
            )
        ) {
            sliderRow(
                "过渡时长",
                value: motionBinding(
                    \.defaultZoomTransitionDuration,
                    actionName: "调整默认过渡时长"
                ),
                range: 0...3,
                interactionScope: .motion,
                format: .seconds
            )
        }

    }

    private func zoomEasingIcon(_ preset: ZoomEasingPreset) -> String {
        switch preset {
        case .linear: "line.diagonal"
        case .quadratic: "point.topleft.down.curvedto.point.bottomright.up"
        case .cubic: "waveform.path"
        case .quintic: "wind"
        case .spring: "dot.radiowaves.left.and.right"
        case .custom: "slider.horizontal.3"
        }
    }
}
