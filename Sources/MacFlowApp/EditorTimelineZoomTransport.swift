import AppKit
import RecorderCore
import SwiftUI
import UniformTypeIdentifiers

extension EditorTimelineView {
func zoomTimeline(width: CGFloat, duration: TimeInterval) -> some View {
        let isZoomEnabled = editorStore.previewProject.motion.isZoomEnabled
        let segments = timelineZoomSegments
        let visibleTimeRange = EditorTimelineViewportPresentation.bufferedTimeRange(
            documentWidth: width,
            duration: duration,
            visibleRange: clampedTimelineVisibleDocumentRange(width: width)
        )
        let visibleSegmentIndices = EditorTimelineViewportPresentation.visibleIntervalIndices(
            in: segments,
            timeRange: visibleTimeRange,
            startTime: \.startTime,
            endTime: \.endTime,
            retainingIndices: [
                derivedPresentationCache.zoomSegmentIndex(for: selectedZoomID),
                derivedPresentationCache.zoomSegmentIndex(for: zoomGestureOrigin?.id),
            ].compactMap { $0 }
        )
        let visibleSegments = visibleSegmentIndices.map { (index: $0, clip: segments[$0]) }
        return ZStack(alignment: .leading) {
            timelineLaneSurface(
                tint: editorZoomClip,
                isFocused: focusedTimelineLane == .zoom
            )
            if segments.isEmpty {
                timelineEmptyTrackHint(
                    "拖拽添加",
                    documentWidth: width
                )
            }
            ForEach(visibleSegments, id: \.clip.id) { item in
                let index = item.index
                let segment = item.clip
                let startX = CGFloat(segment.startTime / max(duration, 0.001)) * width
                let segmentWidth = max(
                    CGFloat((segment.endTime - segment.startTime) / max(duration, 0.001)) * width,
                    14
                )
                let originTitle = appLocalized(segment.origin == .manual ? "手动" : "自动")
                let accessibilityValue = String(
                    format: appLocalized("%@ 至 %@，%@ 倍，%@"),
                    timelineTimestamp(segment.startTime), timelineTimestamp(segment.endTime),
                    EditorSliderValueFormat.compact(segment.scale, digits: 1), originTitle
                )
                let accessibilityTraits: AccessibilityTraits = selectedZoomID == segment.id
                    ? [.isButton, .isSelected] : .isButton
                let isSelected = selectedZoomID == segment.id
                let isHovered = hoveredZoomID == segment.id
                let emphasis = EditorTimelineClipEmphasis.resolve(
                    isEditing: isZoomClipEditing(segment.id),
                    isSelected: isSelected,
                    isHovered: isHovered
                )
                let label = "\(appLocalized("缩放")) \(EditorSliderValueFormat.compact(segment.scale, unit: "×", digits: 1)) · "
                    + originTitle
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(EditorConsole.Track.zoom.timelineSurface(emphasis))
                        .overlay {
                            if segmentWidth > 86 {
                                Text(label)
                                    .font(.appUI(size: 11, weight: .medium))
                                    .foregroundStyle(EditorConsole.Track.zoom.softInk)
                                    .lineLimit(1)
                            } else if segmentWidth > 44 {
                                Text(EditorSliderValueFormat.compact(segment.scale, unit: "×", digits: 1))
                                    .font(.appUI(size: 11, weight: .semibold))
                                    .foregroundStyle(EditorConsole.Track.zoom.softInk)
                                    .lineLimit(1)
                            } else {
                                EditorSymbol("magnifyingglass", size: 10.5)
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(EditorConsole.Track.zoom.softInk)
                            }
                        }
                        .editorTimelineClipChrome(cornerRadius: 8, emphasis: emphasis, tint: EditorConsole.Track.zoom.stroke)

                    if emphasis.showsHandles {
                        HStack(spacing: 0) {
                            zoomResizeHandle(edge: .leading)
                            Spacer(minLength: 0)
                            zoomResizeHandle(edge: .trailing)
                        }
                        .padding(.horizontal, 2)
                        .opacity(emphasis.handleOpacity)
                        .allowsHitTesting(false)
                    }
                }
                .frame(width: segmentWidth, height: zoomBarHeight)
                .saturation(isZoomEnabled ? 1 : 0.12)
                .opacity(isZoomEnabled ? 1 : 0.45)
                .animation(SpringMotion.quick, value: isZoomEnabled)
                .editorClipDragFeedback(zoomTrackDrag == .move(segment.id))
                .offset(x: startX)
                .transition(.identity)
                .zIndex(emphasis == .editing ? 4 : isSelected ? 3 : isHovered ? 1 : 0)
                .contentShape(Rectangle())
                .contextMenu {
                    clipClipboardMenu(for: .zoom(segment.id))
                    Divider()
                    Button(role: .destructive) {
                        removeZoomAnimation(id: segment.id)
                    } label: {
                        EditorSymbolLabel("删除缩放动画", systemImage: "trash")
                    }
                }
                .onHover { hovering in
                    hoveredZoomID = hovering ? segment.id : (hoveredZoomID == segment.id ? nil : hoveredZoomID)
                }
                .accessibilityElement(children: .ignore)
                .help("单击选中；拖动移动；拖两端调整保持时间；右键可删除")
                .accessibilityLabel(String(format: appLocalized("缩放动画 %d"), index + 1))
                .accessibilityValue(accessibilityValue)
                .accessibilityAddTraits(accessibilityTraits)
                .accessibilityAction {
                    activateTimelineSelection(.zoom(segment.id))
                }
                .accessibilityIdentifier(
                    "editor.timeline.zoom.\(segment.id.uuidString)"
                )
            }

            // 悬浮空白处显示创建起点；需要水平拖动形成区间，单击只定位，
            // 不会意外写入一个默认片段。
            EditorTimelineHoverIndicator(location: zoomHoverPoint) { point in
            if let indicatorX = zoomCreateIndicatorX(location: point, width: width, duration: duration) {
                EditorSymbol("plus", size: 11.5)
                    .font(.appUI(size: 10, weight: .bold))
                    .foregroundStyle(EditorConsole.Track.zoom.ink)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(EditorConsole.Track.zoom.fill))
                    .offset(x: indicatorX - 9)
                    .allowsHitTesting(false)
            }
            }

            if let dragStart = manualZoomDragStart,
               let dragEnd = manualZoomDragEnd {
                let start = min(dragStart, dragEnd)
                let end = max(dragStart, dragEnd)
                let startX = CGFloat(start / max(duration, 0.001)) * width
                let rangeWidth = max(CGFloat((end - start) / max(duration, 0.001)) * width, 4)
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(EditorConsole.Track.zoom.timelineSurface(.hovered))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(EditorConsole.Track.zoom.stroke, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    )
                    .frame(width: rangeWidth, height: zoomBarHeight)
                    .offset(x: startX)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: zoomTimelineHeight, alignment: .leading)
        .contentShape(Rectangle())
        // 整条轨道只挂这一个手势：按下时按命中区域（手柄/片段/空白）分发为
        // 调整、移动或创建。此前背景创建手势与片段手势作为兄弟手势相互竞争，
        // 按下永远先落在创建手势上，导致片段选不中、拖不动、手柄失效。
        .gesture(zoomTrackGesture(width: width, duration: duration))
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case let .active(location):
                zoomHoverPoint.update(location)
            case .ended:
                zoomHoverPoint.update(nil)
            }
        }
    }

    /// 悬浮在空白处且该处有空隙时，返回"+"指示的 x 位置（画布内容坐标）。
    func zoomCreateIndicatorX(location: CGPoint?, width: CGFloat, duration: TimeInterval) -> CGFloat? {
        guard let location,
              manualZoomDragStart == nil else { return nil }
        let zone = EditorTimelineMath.zoomHitZone(
            x: Double(location.x),
            y: Double(location.y),
            segments: timelineZoomSegments,
            width: Double(width),
            duration: duration,
            selectedID: selectedZoomID,
            hoveredID: hoveredZoomID,
            trackHeight: Double(zoomTimelineHeight),
            barHeight: Double(zoomBarHeight),
            segmentsAreOrdered: true
        )
        guard zone == .empty else { return nil }
        let time = EditorTimelineMath.clampedTime(
            atX: Double(location.x),
            width: Double(width),
            duration: duration
        )
        guard EditorTimelineMath.fitZoomAnimation(
            start: time,
            end: time,
            among: editorStore.project.zoomAnimations,
            duration: duration,
            scale: editorStore.project.motion.defaultZoomScale ?? AppPreferences.rememberedZoomCreationScale,
            transitionDuration: editorStore.project.motion.defaultZoomTransitionDuration
        ) != nil else { return nil }
        return location.x
    }

    enum ZoomTrackDrag: Equatable {
        case create
        case move(UUID)
        case resize(UUID, leading: Bool)
    }

    func isZoomClipEditing(_ id: UUID) -> Bool {
        switch zoomTrackDrag {
        case let .move(activeID), let .resize(activeID, _):
            return activeID == id
        case .create, nil:
            return false
        }
    }

    func zoomResizeHandle(edge: ZoomResizeEdge) -> some View {
        Capsule()
            .fill(EditorConsole.Track.zoom.stroke)
            .frame(width: 3, height: 14)
            .accessibilityLabel(appLocalized(edge == .leading ? "调整动画开始" : "调整动画结束"))
    }

    func zoomTrackGesture(width: CGFloat, duration: TimeInterval) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                EditorDragFrameCoalescer.shared.submit(owner: dragFrameSession) {
                if zoomTrackDrag == nil {
                    beginZoomTrackDrag(at: value.startLocation, width: width, duration: duration)
                }
                switch zoomTrackDrag {
                case .create:
                    guard gestureOwnership.activeIntent == .zoomCreate else { return }
                    manualZoomDragEnd = magneticTime(EditorTimelineMath.clampedTime(
                        atX: Double(value.location.x), width: Double(width), duration: duration
                    ), width: width, duration: duration)
                    if EditorTimelineRangeCreationPolicy.shouldCommit(
                        horizontalTranslation: value.translation.width
                    ) {
                        playbackController.pause()
                    }
                case let .move(id):
                    guard gestureOwnership.activeIntent == .zoomMove(id),
                          let origin = zoomGestureOrigin else { return }
                    let rawDelta = TimeInterval(value.translation.width / max(width, 1)) * duration
                    let delta = magneticDelta(rawDelta, start: origin.startTime, end: origin.endTime,
                        mode: .move, width: width, duration: duration)
                    let moved = EditorTimelineMath.moving(
                        animation: origin,
                        to: origin.startTime + delta,
                        among: editorStore.previewProject.zoomAnimations,
                        duration: duration,
                        defaultExit: editorStore.project.motion.defaultZoomTransitionDuration
                    )
                    timelineSnap.validate(edges: [moved.startTime, moved.endTime])
                    previewZoomAnimation(moved)
                case let .resize(id, leading):
                    guard gestureOwnership.activeIntent == .zoomResize(id, leading: leading),
                          let origin = zoomGestureOrigin else { return }
                    let rawDelta = TimeInterval(value.translation.width / max(width, 1)) * duration
                    let delta = magneticDelta(rawDelta, start: origin.startTime, end: origin.endTime,
                        mode: leading ? .leading : .trailing, width: width, duration: duration)
                    let resized: ZoomAnimationClip
                    if leading {
                        resized = EditorTimelineMath.resizing(
                            animation: origin,
                            proposedStart: origin.startTime + delta,
                            among: editorStore.previewProject.zoomAnimations,
                            duration: duration,
                            defaultExit: editorStore.project.motion.defaultZoomTransitionDuration
                        )
                    } else {
                        resized = EditorTimelineMath.resizing(
                            animation: origin,
                            proposedEnd: origin.endTime + delta,
                            among: editorStore.previewProject.zoomAnimations,
                            duration: duration,
                            defaultExit: editorStore.project.motion.defaultZoomTransitionDuration
                        )
                    }
                    timelineSnap.validate(edges: [leading ? resized.startTime : resized.endTime])
                    previewZoomAnimation(resized)
                case nil:
                    break
                }
            }
}
            .onEnded { value in
                EditorDragFrameCoalescer.shared.flush(owner: dragFrameSession)
                let drag = zoomTrackDrag
                let origin = zoomGestureOrigin
                let createStart = manualZoomDragStart
                let createEnd = manualZoomDragEnd
                zoomTrackDrag = nil
                zoomGestureOrigin = nil
                manualZoomDragStart = nil
                manualZoomDragEnd = nil
                switch drag {
                case .create:
                    guard gestureOwnership.activeIntent == .zoomCreate else { return }
                    let start = createStart ?? EditorTimelineMath.clampedTime(
                        atX: Double(value.startLocation.x), width: Double(width), duration: duration)
                    guard let range = EditorTimelineRangeCreationPolicy.committedRange(
                        start: start, end: createEnd ?? start,
                        horizontalTranslation: value.translation.width, duration: duration) else {
                        endTimelineGesture(.zoomCreate)
                        return
                    }
                    playbackController.pause()
                    createZoomRange(start: range.lowerBound, end: range.upperBound, duration: duration)
                    endTimelineGesture(.zoomCreate)
                case let .move(id):
                    let intent = EditorTimelineGestureIntent.zoomMove(id)
                    guard gestureOwnership.activeIntent == intent else { return }
                    if let origin,
                       NSEvent.modifierFlags.contains(.option),
                       abs(value.translation.width) < 5 {
                        editorStore.cancelInteraction()
                        let clipWidth = max(
                            CGFloat((origin.endTime - origin.startTime) / max(duration, 0.001)) * width,
                            1
                        )
                        let startX = CGFloat(origin.startTime / max(duration, 0.001)) * width
                        let fraction = min(max((value.location.x - startX) / clipWidth, 0), 1)
                        let splitTime = origin.startTime
                            + TimeInterval(fraction) * (origin.endTime - origin.startTime)
                        splitZoomAnimation(id: origin.id, at: splitTime)
                    } else if abs(value.translation.width) < 3 {
                        editorStore.cancelInteraction()
                        activateTimelineSelection(.zoom(id))
                    } else {
                        commitZoomInteraction()
                    }
                    endTimelineGesture(intent)
                case let .resize(id, leading):
                    let intent = EditorTimelineGestureIntent.zoomResize(id, leading: leading)
                    guard gestureOwnership.activeIntent == intent else { return }
                    commitZoomInteraction()
                    endTimelineGesture(intent)
                case nil:
                    break
                }
            }
    }

    /// 按下手只发生一次：根据起点命中区域决定这次拖动是创建、移动还是调整。
    /// 任何上一次按下遗留的状态都在这里被判定为过期（新的按下证明旧的按下
    /// 已经结束，即使它的 onEnded 因手势取消而丢失）。
    func beginZoomTrackDrag(at point: CGPoint, width: CGFloat, duration: TimeInterval) {
        // EDT-020: the semantic owner is only one part of a drag session.
        // A removed SwiftUI clip can also leave its Store preview transaction
        // and another lane's local draft alive.  Starting from that partial
        // state makes the new clip look selected while updateInteraction is
        // still targeting the previous edit.  A new physical press is a safe
        // boundary, so retire the complete previous session before hit testing.
        cancelActiveTimelineGesture()
        let zone = EditorTimelineMath.zoomHitZone(
            x: Double(point.x),
            y: Double(point.y),
            segments: timelineZoomSegments,
            width: Double(width),
            duration: duration,
            selectedID: selectedZoomID,
            hoveredID: hoveredZoomID,
            trackHeight: Double(zoomTimelineHeight),
            barHeight: Double(zoomBarHeight),
            segmentsAreOrdered: true
        )
        switch zone {
        case .empty:
            prepareEmptyTimelineClick()
            guard beginTimelineGesture(.zoomCreate) else { return }
            let start = EditorTimelineMath.clampedTime(
                atX: Double(point.x),
                width: Double(width),
                duration: duration
            )
            manualZoomDragStart = magneticTime(start, width: width, duration: duration)
            manualZoomDragEnd = manualZoomDragStart
            zoomTrackDrag = .create
        case let .move(id):
            let intent = EditorTimelineGestureIntent.zoomMove(id)
            guard beginTimelineGesture(intent) else { return }
            guard let segment = timelineZoomSegments.first(where: { $0.id == id }),
                  let clip = zoomAnimation(id: id) else {
                endTimelineGesture(intent)
                return
            }
            playbackController.pause(revealingPlayhead: false)
            beginSelectingZoom(segment)
            zoomGestureOrigin = clip
            editorStore.beginInteraction(tool: .editZoom, selection: .zoom(id))
            timelineInteractionID = editorStore.interaction?.id
            zoomTrackDrag = .move(id)
        case let .resize(id, leading):
            let intent = EditorTimelineGestureIntent.zoomResize(id, leading: leading)
            guard beginTimelineGesture(intent) else { return }
            guard let segment = timelineZoomSegments.first(where: { $0.id == id }),
                  let clip = zoomAnimation(id: id) else {
                endTimelineGesture(intent)
                return
            }
            playbackController.pause(revealingPlayhead: false)
            beginSelectingZoom(segment)
            zoomGestureOrigin = clip
            editorStore.beginInteraction(tool: .editZoom, selection: .zoom(id))
            timelineInteractionID = editorStore.interaction?.id
            zoomTrackDrag = .resize(id, leading: leading)
        }
    }

    var timelineZoomSegments: [TimelineZoomSegment] {
        derivedPresentationCache.zoomSegments(
            animations: displayedEffectTimeline.zoomClips,
            duration: timelineDuration
        )
    }

    func zoomAnimation(id: UUID) -> ZoomAnimationClip? {
        editorStore.project.zoomAnimations.first(where: { $0.id == id })
    }

    func previewZoomAnimation(_ animation: ZoomAnimationClip) {
        guard editorStore.previewProject.timeline.zoomClips.first(where: { $0.id == animation.id }) != animation else { return }
        editorStore.previewZoomEdit(animation)
    }

    func commitZoomInteraction() {
        do {
            _ = try editorStore.commitInteraction(actionName: "调整缩放")
        } catch {
            editorStore.cancelInteraction()
            onError(error.localizedDescription)
        }
    }

    func beginSelectingZoom(_ segment: TimelineZoomSegment) {
        primaryTrimDraft = nil
        primaryRetimeDraft = nil
        selectedZoomID = segment.id
    }

    func removeZoomAnimation(id: UUID) {
        guard !editorStore.cropPresentation.isActive,
              zoomAnimation(id: id) != nil else { return }
        editorStore.cancelInteraction()
        do {
            try editorStore.removeZoom(id: id, actionName: "删除缩放动画")
        } catch {
            onError(error.localizedDescription)
            return
        }
        if selectedZoomID == id {
            selectedZoomID = nil
        }
        if hoveredZoomID == id {
            hoveredZoomID = nil
        }
    }

    /// 滚轮缩放：悬停在时间线上时把纵向滚轮拦截为时间跨度缩放（正常剪辑
    /// 软件习惯），并以指针位置为锚点保持其时间不动。触控板双指捏合走
    /// magnify 手势，同样以指针为锚。返回 nil 吞掉事件，不再触发横向滚动。
    func installScrollWheelMonitor() {
        guard scrollWheelMonitor == nil else { return }
        scrollWheelMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.scrollWheel, .magnify]
        ) { event in
            guard event.window?.identifier?.rawValue == "cn.laogou.macflow.editor-window",
                  let scrollView = timelineScrollView,
                  event.window === scrollView.window else { return event }
            let point = scrollView.convert(event.locationInWindow, from: nil)
            let bounds = scrollView.bounds
            guard scrollView.visibleRect.contains(point), point.x >= bounds.minX, point.x <= bounds.maxX,
                  point.y >= bounds.minY, point.y <= bounds.maxY else { return event }

            let viewportX = point.x - bounds.origin.x
            setTimelineHoverLocation(CGPoint(x: viewportX, y: hoveredTimelineViewportY ?? 0))

            switch event.type {
            case .scrollWheel:
                // When tracks overflow, an ordinary wheel scrolls the track
                // viewport. Command-wheel retains time zoom; pinch always zooms.
                if timelineCanvasHeight > timelineViewportHeight,
                   !event.modifierFlags.contains(.command) { return event }
                let delta = event.deltaY
                guard delta.isFinite, abs(delta) > 0.01 else { return event }
                guard EditorTimelineScrollWheelPolicy.intent(
                    deltaX: event.deltaX,
                    deltaY: delta
                ) == .zoom else { return event }
                enqueueTimelineZoomWithWheel(deltaY: delta)
                return nil
            case .magnify:
                let delta = event.magnification
                guard delta.isFinite, abs(delta) > 0.001 else { return event }
                enqueueTimelineZoomWithWheel(deltaY: delta * 5)
                return nil
            default:
                return event
            }
        }
    }

    func removeScrollWheelMonitor() {
        guard let scrollWheelMonitor else { return }
        NSEvent.removeMonitor(scrollWheelMonitor)
        self.scrollWheelMonitor = nil
        timelineZoomInputCoalescer.cancel()
    }

    /// 悬浮定位与预览轴驱动。AppKit 的 mouse-moved 只投递给指针下最上层
    /// 的 tracking area：片段、缩切段、运镜段各自带悬浮高亮的 `.onHover`
    /// 之后，ScrollView 容器上的 `onContinuousHover` 在元素上方完全收不到
    /// 移动事件，预览轴因此只在标尺等空白区域跟手。改为窗口级监视器按滚
    /// 动视图坐标系换算，任何子视图都不再吞掉悬浮位置；事件照常透传。
    func installHoverTrackingMonitor() {
        guard hoverTrackingMonitor == nil else { return }
        hoverPreviewGate.isEnabled = isHoverPreviewEnabled
        let previewGate = hoverPreviewGate
        hoverTrackingMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved]
        ) { event in
            updateTimelineHoverLocation(
                with: event,
                isPreviewEnabled: previewGate.isEnabled
            )
            return event
        }
    }

    func removeHoverTrackingMonitor() {
        guard let hoverTrackingMonitor else { return }
        NSEvent.removeMonitor(hoverTrackingMonitor)
        self.hoverTrackingMonitor = nil
    }

    func updateTimelineHoverLocation(
        with event: NSEvent,
        isPreviewEnabled: Bool
    ) {
        guard !editorStore.cropPresentation.isActive else {
            clearTimelineHoverLocation()
            return
        }
        guard event.window?.identifier?.rawValue
                  == "cn.laogou.macflow.editor-window",
              let scrollView = timelineScrollView,
              event.window === scrollView.window else { return }
        let point = scrollView.convert(event.locationInWindow, from: nil)
        let bounds = scrollView.bounds
        guard scrollView.visibleRect.contains(point), point.x >= bounds.minX, point.x <= bounds.maxX,
              point.y >= bounds.minY, point.y <= bounds.maxY else {
            clearTimelineHoverLocation()
            return
        }
        // 与 SwiftUI `.local` 坐标系对齐：原点左上、y 向下。
        let viewportX = point.x - bounds.origin.x
        let viewportY = scrollView.isFlipped
            ? point.y - bounds.origin.y
            : bounds.maxY - point.y
        setTimelineHoverLocation(CGPoint(x: viewportX, y: viewportY))
        // 播放中画布由播放时钟独占，悬浮只移动参考线；暂停且开启预览时才让画布
        // 实时预览所指帧（EDT-030）。
        guard isPreviewEnabled else {
            playbackController.endHoverPreview()
            return
        }
        guard !playbackController.isPlaying else { return }
        let contentX = viewportX + scrollView.documentVisibleRect.origin.x
        let time = EditorTimelineMath.clampedTime(
            atX: Double(contentX),
            width: Double(max(timelineContentWidth, 1)),
            duration: timelineDuration
        )
        playbackController.updateHoverPreview(to: time)
    }

    func clearTimelineHoverLocation() {
        setTimelineHoverLocation(nil)
        playbackController.endHoverPreview()
    }

    func setTimelineHoverLocation(_ point: CGPoint?) {
        timelineHoverLocation.update(to: point)
        let cutPoint = isOptionHeld ? point : nil
        cutHoverPoint.update(cutPoint)
    }

    func installModifierFlagsMonitor() {
        guard modifierFlagsMonitor == nil else { return }
        modifierFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            isOptionHeld = event.modifierFlags.contains(.option)
            cutHoverPoint.update(isOptionHeld ? timelineHoverLocation.viewportPoint : nil)
            return event
        }
    }

    func removeModifierFlagsMonitor() {
        guard let modifierFlagsMonitor else { return }
        NSEvent.removeMonitor(modifierFlagsMonitor)
        self.modifierFlagsMonitor = nil
    }

    /// EDT-016/020: SwiftUI may omit `onEnded` when a view disappears during a
    /// ripple edit or loses its window. Tie every timeline gesture to AppKit's
    /// real mouse lifecycle so a stale move/resize cannot own the next click.
    func installPrimarySegmentDragCompletionMonitors() {
        guard primarySegmentDragLocalMonitor == nil else { return }
        removePrimarySegmentDragGlobalCompletionMonitor()

        primarySegmentDragLocalMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp, .keyDown]
        ) { event in
            switch event.type {
            case .leftMouseUp:
                // SwiftUI normally ends first. The deferred recovery only
                // acts when that callback was lost with a removed/rebuilt view.
                DispatchQueue.main.async {
                    recoverAbandonedTimelineGesture()
                    removePrimarySegmentDragGlobalCompletionMonitor()
                }
            case .leftMouseDown:
                // A new physical press proves any still-active semantic drag
                // belongs to an older session. Clear it before SwiftUI routes
                // this same event to the newly pressed clip.
                recoverAbandonedTimelineGesture()
                // A global mouse-up monitor is only needed between this press
                // and its release, in case the drag leaves the editor window.
                // Keeping it installed for the editor's entire lifetime made
                // every mouse-up in every other app wake our main actor.
                installPrimarySegmentDragGlobalCompletionMonitorIfNeeded()
            case .rightMouseDown:
                recoverAbandonedTimelineGesture()
                removePrimarySegmentDragGlobalCompletionMonitor()
            case .keyDown where event.keyCode == 53: // Escape
                recoverAbandonedTimelineGesture()
                removePrimarySegmentDragGlobalCompletionMonitor()
            default:
                break
            }
            return event
        }
    }

    func installPrimarySegmentDragGlobalCompletionMonitorIfNeeded() {
        guard primarySegmentDragGlobalMonitor == nil else { return }
        primarySegmentDragGlobalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: .leftMouseUp
        ) { _ in
            DispatchQueue.main.async {
                recoverAbandonedTimelineGesture()
                removePrimarySegmentDragGlobalCompletionMonitor()
            }
        }
    }

    func removePrimarySegmentDragGlobalCompletionMonitor() {
        guard let primarySegmentDragGlobalMonitor else { return }
        NSEvent.removeMonitor(primarySegmentDragGlobalMonitor)
        self.primarySegmentDragGlobalMonitor = nil
    }

    func removePrimarySegmentDragCompletionMonitors() {
        if let primarySegmentDragLocalMonitor {
            NSEvent.removeMonitor(primarySegmentDragLocalMonitor)
            self.primarySegmentDragLocalMonitor = nil
        }
        removePrimarySegmentDragGlobalCompletionMonitor()
    }

    func endPrimarySegmentDrag() {
        timelineSnap.reset()
        draggedPrimarySegmentID = nil
        primarySegmentDragTranslation = 0
        primarySegmentDragDocumentX = nil
        primaryReorderDraft = nil
        primaryReorderPreviewTimeline = nil
    }

    var hasTransientTimelineGesture: Bool {
        gestureOwnership.activeIntent != nil
            || draggedPrimarySegmentID != nil
            || primaryTrimDraft != nil
            || primaryRetimeDraft != nil
            || overlayTimelineDrag != nil
            || overlayCreateStart != nil
            || overlayCreateRange != nil
            || zoomTrackDrag != nil
            || zoomGestureOrigin != nil
            || manualZoomDragStart != nil
            || manualZoomDragEnd != nil
            || motionTrackDrag != nil
            || motionGestureOrigin != nil
            || motionCreateDrag != nil
    }

    func recoverAbandonedTimelineGesture() {
        guard hasTransientTimelineGesture else { return }
        cancelActiveTimelineGesture()
    }

    func enqueueTimelineZoomWithWheel(deltaY: CGFloat) {
        guard timelineDuration > 0 else { return }
        timelineZoomInputCoalescer.enqueue(
            currentZoom: timelineZoom,
            deltaY: deltaY,
            pointerViewportX: hoveredTimelineViewportX
        ) { targetZoom, pointerViewportX in
            zoomTimeline(to: targetZoom, pointerViewportX: pointerViewportX)
        }
    }

    /// TLZ-001/PRE-005: resize the native document and move its clip view in
    /// the same wheel event. Waiting for a later SwiftUI layout pass exposed
    /// one frame at the new width with the old offset, so a continuous wheel
    /// gesture visibly alternated between two positions.
    func zoomTimeline(to requestedZoom: Double, pointerViewportX: CGFloat?) {
        let newZoom = EditorTimelineZoomPolicy.clamped(requestedZoom)
        guard newZoom != timelineZoom else { return }
        guard let scrollView = timelineScrollView else {
            timelineZoom = newZoom
            scheduleTimelineZoomPersistence()
            return
        }
        let viewportWidth = max(scrollView.contentView.bounds.width, 1)
        let currentWidth = max(
            scrollView.documentView?.bounds.width ?? timelineContentWidth,
            viewportWidth
        )
        // GeometryReader defines the document as viewport × zoom. Deriving the
        // target from the previous native width as well made a second owner:
        // rounding/layout lag accumulated during a drag, then SwiftUI snapped
        // the document back to its canonical width on a later pass.
        let targetContentWidth = viewportWidth * CGFloat(newZoom)
        let currentOffset = scrollView.documentVisibleRect.origin.x
        let resolvedViewportX = pointerViewportX
            ?? fallbackTimelineZoomViewportX(
                contentWidth: currentWidth,
                viewportWidth: viewportWidth,
                contentOffset: currentOffset
            )
        let anchor = EditorTimelineZoomAnchor(
            pointerViewportX: resolvedViewportX,
            contentOffsetX: currentOffset,
            contentWidth: currentWidth,
            targetContentWidth: targetContentWidth
        )
        let targetOffset = anchor.scrollOffset(viewportWidth: viewportWidth)
        let targetVisibleRange: ClosedRange<CGFloat> = targetOffset...min(
            targetOffset + viewportWidth,
            targetContentWidth
        )

        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            timelineZoom = newZoom
            timelineContentWidth = targetContentWidth
            // Virtualized clips, waveforms and ruler must move to the same
            // viewport in the same state publication. Waiting for the native
            // bounds notification exposed one frame of the old range at the
            // new scale, which looked like a flash at high zoom.
            timelineVisibleDocumentRange = targetVisibleRange
        }
        scheduleTimelineZoomPersistence()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            if let documentView = scrollView.documentView {
                documentView.setFrameSize(
                    NSSize(
                        width: targetContentWidth,
                        height: documentView.frame.height
                    )
                )
            }
            let currentY = scrollView.documentVisibleRect.origin.y
            scrollView.contentView.scroll(to: NSPoint(x: targetOffset, y: currentY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    /// Timeline scale is workspace layout. Persist after the interaction has
    /// gone quiet instead of writing UserDefaults on every trackpad sample.
    func scheduleTimelineZoomPersistence() {
        timelineZoomPersistenceTask?.cancel()
        let value = timelineZoom
        let project = editorStore.project
        timelineZoomPersistenceTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            AppPreferences.rememberTimelineZoom(value, for: project)
            timelineZoomPersistenceTask = nil
        }
    }

    func persistTimelineZoomImmediately() {
        timelineZoomPersistenceTask?.cancel()
        timelineZoomPersistenceTask = nil
        AppPreferences.rememberTimelineZoom(
            timelineZoom,
            for: editorStore.project
        )
    }

    func fallbackTimelineZoomViewportX(
        contentWidth: CGFloat,
        viewportWidth: CGFloat,
        contentOffset: CGFloat
    ) -> CGFloat {
        guard timelineDuration > 0 else { return viewportWidth / 2 }
        let playheadDocumentX = CGFloat(playbackTime / timelineDuration) * contentWidth
        if playheadDocumentX >= contentOffset,
           playheadDocumentX <= contentOffset + viewportWidth {
            return playheadDocumentX - contentOffset
        }
        return viewportWidth / 2
    }

    func splitZoomAnimation(id: UUID, at time: TimeInterval) {
        guard !editorStore.cropPresentation.isActive,
              let index = editorStore.project.zoomAnimations.firstIndex(where: { $0.id == id }),
              let pair = EditorTimelineMath.split(
                animation: editorStore.project.zoomAnimations[index],
                at: time
              ) else { return }
        var timeline = editorStore.project.timeline
        timeline.zoomClips[index] = pair.0
        timeline.zoomClips.insert(pair.1, at: index + 1)
        do {
            try editorStore.replaceTimeline(with: timeline, actionName: "拆分缩放")
        } catch {
            onError(error.localizedDescription)
            return
        }
        selectedZoomID = pair.1.id
        seekTimeline(to: time)
    }

    func createZoomRange(
        start: TimeInterval,
        end: TimeInterval,
        duration: TimeInterval
    ) {
        // 空白处创建：范围拟合进两段之间的空隙（小间隙也能放下、洞口吸到相接），
        // 只有完全没有空隙时才不创建。
        guard var animation = EditorTimelineMath.fitZoomAnimation(
            start: start,
            end: end,
            among: editorStore.project.zoomAnimations,
            duration: duration,
            scale: editorStore.project.motion.defaultZoomScale ?? AppPreferences.rememberedZoomCreationScale,
            easing: editorStore.project.motion.defaultZoomEasing,
            transitionDuration: editorStore.project.motion.defaultZoomTransitionDuration
        ) else {
            onError("所选位置没有空间添加缩放，请选择空白位置。")
            return
        }
        // CAM-002/CAM-008: a range drawn by hand chooses its timing, not a
        // permanently fixed camera point. Seed the automatic composition from
        // the recorded pointer at the fitted start; the inspector still lets
        // the user opt into manual positioning for this exact clip.
        if animation.origin == .automatic,
           let pointer = mediaSession.mediaPlan?.pointer.evaluation(
               at: animation.startTime,
               motion: editorStore.project.motion,
               style: editorStore.project.cursorStyle
           ).position {
            animation.focus = pointer.constrained(
                to: ZoomViewportTransform.focusEdgeInset
            )
        }
        do {
            try editorStore.insertZoom(animation, actionName: "添加缩放")
        } catch {
            onError(error.localizedDescription)
            return
        }
        activateTimelineSelection(.zoom(animation.id))
    }

    func transportTimestamp(_ time: TimeInterval) -> String {
        let value = max(Int((time * 100).rounded(.down)), 0)
        return String(format: "%02d:%02d.%02d", value / 6000, (value / 100) % 60, value % 100)
    }

    /// Ruler marks drop zero hundredths: "0:18", but "0:18.50".
    func timelineRulerLabel(_ time: TimeInterval) -> String {
        let centiseconds = max(Int((time * 100).rounded()), 0)
        let minutes = centiseconds / 6_000
        let seconds = (centiseconds / 100) % 60
        let fraction = centiseconds % 100
        return fraction == 0
            ? String(format: "%d:%02d", minutes, seconds)
            : String(format: "%d:%02d.%02d", minutes, seconds, fraction)
    }

    /// A clip's length as people say it: "4.7s", "12s", "1:05".
    func timelineClipLength(_ duration: TimeInterval) -> String {
        if duration < 10 { return String(format: "%.1fs", duration) }
        if duration < 60 { return String(format: "%.0fs", duration.rounded()) }
        let total = Int(duration.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    func timelineTimestamp(_ time: TimeInterval) -> String {
        let centiseconds = max(Int((time * 100).rounded(.down)), 0)
        let minutes = centiseconds / 6_000
        let seconds = (centiseconds / 100) % 60
        let fraction = centiseconds % 100
        return String(format: "%d:%02d.%02d", minutes, seconds, fraction)
    }
}
