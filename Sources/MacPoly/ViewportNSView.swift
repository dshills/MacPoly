import AppKit
import Metal
import MetalKit
import simd
import PolyCore
import PolyEvaluation
import PolyMetal

// MARK: - Interactive Metal Viewport NSView (UI-02 / UI-03 / GEO-04 / REND-01)

@MainActor
public final class ViewportMTKView: MTKView {
    public let renderer: MetalViewportRenderer
    public var editorState: DocumentEditorState {
        didSet {
            guard oldValue !== editorState else { return }
            navigationPending = false
            dragMode = .none
            boxContext = nil
            onSelectionBoxChanged?(nil)
            bindState()
            syncRendererFromState()
        }
    }

    public var onSelectionBoxChanged: ((CGRect?) -> Void)?

    private enum DragMode {
        case none
        case orbit
        case pan
        case boxSelect(start: NSPoint, current: NSPoint)
        case select(SelectionScene)
        case modalDrag(start: NSPoint, original: ModalToolSession)
        case gizmoDrag
        case volumeSide
        case sculpt
        case sculptOutline
        case texturePaint
    }

    private var dragMode: DragMode = .none
    private var boxContext: SelectionScene?
    private var navigationPending = false
    private var viewKeeper: Task<Void, Never>?
    private var lastMousePoint: NSPoint = .zero
    private var lastHoverPoint: NSPoint? = nil
    private var optionPress: NSPoint?
    private var trackingAreaRef: NSTrackingArea?

    // V1.4 Progressive Path Tracing display timer (~30 Hz up to 64 spp, stops cleanly when converged)
    private static let maxProgressivePathTraceSamples: Int = 64
    private var pathTraceTimerTask: Task<Void, Never>?
    private var pendingDiagnosticsDispatch: Bool = false

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
        let device: (any MTLDevice)?
        if ProcessInfo.processInfo.environment["MACPOLY_SIMULATE_NO_METAL"] == "1" {
            device = nil
        } else {
            device = MTLCreateSystemDefaultDevice()
        }
        self.renderer = MetalViewportRenderer(device: device, waitsForShaders: false)
        super.init(frame: CGRect(x: 0, y: 0, width: 800, height: 600), device: device)
        self.renderer.attach(to: self)
        installLaunchMeasurement()
        self.wantsLayer = true
        self.allowedTouchTypes = [.indirect]
        registerForDraggedTypes([.fileURL, AssetDrag.type, .string])
        self.setAccessibilityElement(true)
        self.setAccessibilityRole(.group)
        self.setAccessibilityIdentifier("macpoly.viewport")
        self.setAccessibilityLabel("3D Viewport")
        self.setAccessibilityHelp("Option-Tab moves to the next control. Option-Shift-Tab moves to the previous control.")
        bindState()
        syncRendererFromState()
    }

    @available(*, unavailable)
    public required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func bindState() {
        renderer.onDeviceStateChanged = { [weak self] available, msg in
            DispatchQueue.main.async {
                guard let self else { return }
                self.editorState.handleMetalDeviceState(available: available, message: msg)
                self.editorState.viewIsGettingReady = false
                if available { self.syncRendererFromState() }
            }
        }
        if renderer.isGettingReady {
            // Usually it takes a moment that nobody notices.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.renderer.isGettingReady else { return }
                self.editorState.viewIsGettingReady = true
            }
        }
        renderer.onFirstPicture = { [weak self] in DispatchQueue.main.async { self?.replayClicks() } }
        let available = renderer.isDeviceAvailable || renderer.isGettingReady
        let msg = renderer.deviceFailureMessage
        DispatchQueue.main.async { [weak self] in
            self?.editorState.handleMetalDeviceState(available: available, message: msg)
        }
        // A frame may be drawing now, so tell the interface afterwards.
        renderer.onTracingStopped = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                let stopped = self.renderer.tracingStopped, byResets = stopped && self.renderer.stoppedByResets
                if byResets, !self.editorState.tracingStoppedByResets { GraphicsResetNotice.say(GraphicsResetNotice.liveViewStopped) }
                self.editorState.tracingStopped = stopped
                self.editorState.tracingStoppedByResets = byResets
                self.scheduleViewportDiagnostics()
            }
        }
        renderer.onRecovery = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                let notice = self.editorState.tracingReset
                if self.renderer.recoversFromReset { notice.hear(.repeating) }
                else if self.renderer.tracingStopped || self.renderer.shadingMode != .pathTraced { notice.end() }
                else { notice.hear(.caughtUp) }
            }
        }
        renderer.onTraceStarted = { [weak self] in self?.scheduleViewportDiagnostics() }
        editorState.onRetryTracing = { [weak self] in self?.renderer.retryTracing() }
        editorState.onRequestViewportRedraw = { [weak self] in
            self?.syncRendererFromState()
        }
    }

    public func retryMetalDevice() {
        let dev = MTLCreateSystemDefaultDevice()
        _ = renderer.configureWithDevice(dev)
        syncRendererFromState()
    }

    public func syncRendererFromState() {
        renderer.isShotPreview = editorState.workspace == .render
        renderer.shadingMode = editorState.displayedShading
        renderer.xRayEnabled = !renderer.isShotPreview && editorState.xRayEnabled
        renderer.showsBakedLight = editorState.showsBakedLight
        var overlays = editorState.buildOverlayContext()
        let light = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        let backdrop = editorState.preferences.appearance.palette(scheme: light ? .light : .dark).backdrop
        overlays.backdrop = ViewportBackdrop(top: backdrop.top, bottom: backdrop.bottom)
        BeautifulView.shared.dress(renderer, overlays: &overlays, packet: editorState.currentPacket, isDark: !light,
                                   showsSkeletons: editorState.worksOnSkeleton)
        // Its colors depend on the canvas that is really shown.
        overlays.physics = editorState.effectsCanvas.overlay(over: editorState.physicsCanvas.overlay(in: editorState, backdrop: overlays.backdrop),
                                                             in: editorState, backdrop: overlays.backdrop)
        if editorState.hidesSkeletons { overlays.showsSkeletons = false }
        renderer.overlayContext = overlays
        renderer.paintStroke = editorState.activePaintStroke
        renderer.currentPacket = editorState.currentPacket
        renderer.requestRedraw()
        updateAccessibilityDescription()
        scheduleViewportDiagnostics()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncRendererFromState()
    }

    /// The size that this canvas had on screen before. None until it was shown once.
    private var canvasSize: CGSize?

    private func scheduleViewportDiagnostics() {
        // Defer any @Observable writebacks out of AppKit/SwiftUI layout & updateNSView passes
        // so we never trigger _postWindowNeedsUpdateConstraints during an active display cycle.
        if !pendingDiagnosticsDispatch {
            pendingDiagnosticsDispatch = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.pendingDiagnosticsDispatch = false
                let size = self.bounds.size
                let sampleCount = self.editorState.displayedShading == .pathTraced ? self.renderer.pathTraceSampleCount : 0
                if self.window != nil, self.editorState.workspace != .render, size.width > 1 && size.height > 1 {
                    let aspect = Double(size.width / size.height)
                    defer { self.canvasSize = size }
                    if self.editorState.viewportSizePoints != size || abs(self.editorState.viewportAspectRatio - aspect) > 1e-4 {
                        self.editorState.resizeCanvas(to: size, from: self.canvasSize)
                    }
                }
                if self.editorState.pathTraceSampleCount != sampleCount {
                    self.editorState.pathTraceSampleCount = sampleCount
                }
                self.updateProgressivePathTraceTimer()
                self.editorState.updateViewportDiagnostics(self.renderer.diagnostics())
            }
        }
    }

    private func updateProgressivePathTraceTimer() {
        guard editorState.displayedShading == .pathTraced,
              renderer.isDeviceAvailable,
              !renderer.tracingStopped,
              window != nil,
              MetalPathTracer.isSupported(device: renderer.device) else {
            stopProgressivePathTraceTimer()
            if editorState.displayedShading != .pathTraced && editorState.pathTraceSampleCount != 0 {
                editorState.pathTraceSampleCount = 0
            }
            return
        }

        let currentSamples = renderer.pathTraceSampleCount
        if editorState.pathTraceSampleCount != currentSamples {
            editorState.pathTraceSampleCount = currentSamples
        }
        if currentSamples >= Self.maxProgressivePathTraceSamples {
            stopProgressivePathTraceTimer()
            return
        }
        guard pathTraceTimerTask == nil else { return }

        pathTraceTimerTask = Task { @MainActor [weak self] in
            var zeroSampleTicks = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 33_333_333)
                guard !Task.isCancelled, let self else { break }
                guard self.editorState.displayedShading == .pathTraced,
                      self.renderer.isDeviceAvailable,
                      !self.renderer.tracingStopped,
                      self.window != nil else {
                    self.stopProgressivePathTraceTimer()
                    break
                }
                let samples = self.renderer.pathTraceSampleCount
                if self.editorState.pathTraceSampleCount != samples {
                    self.editorState.pathTraceSampleCount = samples
                }
                if samples >= Self.maxProgressivePathTraceSamples {
                    self.stopProgressivePathTraceTimer()
                    break
                }
                if samples == 0 {
                    zeroSampleTicks += 1
                    if zeroSampleTicks > 150 {
                        self.stopProgressivePathTraceTimer()
                        break
                    }
                } else {
                    zeroSampleTicks = 0
                }
                self.renderer.requestRedraw()
            }
        }
    }

    private func stopProgressivePathTraceTimer() {
        pathTraceTimerTask?.cancel()
        pathTraceTimerTask = nil
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        renderer.backingPropertiesChanged()
        scheduleViewportDiagnostics()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        renderer.backingPropertiesChanged()
        if window == nil {
            stopProgressivePathTraceTimer()
        } else {
            scheduleViewportDiagnostics()
            updateProgressivePathTraceTimer()
            // Otherwise a new window focuses the scene search field, which swallows viewport shortcuts.
            if window?.initialFirstResponder == nil { window?.initialFirstResponder = self }
        }
    }

    private func updateAccessibilityDescription() {
        setAccessibilityValue("\(editorState.selectionSummaryText), Shading: \(editorState.displayedShading.rawValue)")
    }

    /// The dots on the sides of a selected smoke box, by name, for VoiceOver and the interface tests.
    public override func accessibilityChildren() -> [Any]? {
        let sides = volumeView().map { view in editorState.volumeHandlePlaces(view).map { $0.0 } } ?? []
        guard !sides.isEmpty, window != nil else { return super.accessibilityChildren() }
        return (super.accessibilityChildren() ?? []) + sides.map { side in
            if let element = volumeHandleElements[side] { return element }
            let element = VolumeHandleElement(side, of: self)
            volumeHandleElements[side] = element
            return element
        }
    }

    /// Screen readers hold no element alive, so the view has to keep them.
    private var volumeHandleElements: [GasSettings.Side: VolumeHandleElement] = [:]

    /// Where a dot is now. Empty when it is not shown.
    fileprivate func volumeHandleFrame(_ side: GasSettings.Side) -> NSRect {
        guard let window, let at = volumeView().flatMap({ view in editorState.volumeHandlePlaces(view).first { $0.0 == side }?.1 }) else { return .zero }
        return window.convertToScreen(convert(NSRect(x: at.x - 8, y: at.y - 8, width: 16, height: 16), to: nil))
    }

    // MARK: - First Responder & Tracking

    public override var acceptsFirstResponder: Bool { editorState.workspace != .render }
    public override var isFlipped: Bool { true }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard newSize.width > 1 && newSize.height > 1 else { return }
        scheduleViewportDiagnostics()
    }

    // MARK: - Mouse & Trackpad Input (UI-02 / UI-03 / GEO-04)

    // Apply every relative delta, including clamped orbits. Only the expensive scene
    // publication is coalesced. A final mouse-up must flush before syncing the camera.
    private func scheduleNavigation() {
        guard !navigationPending else { return }
        navigationPending = true
        DispatchQueue.main.async { [weak self] in self?.flushNavigation() }
    }

    /// Saving the view writes to the settings, which every open section of the interface listens to. So it waits until the view rests.
    private func keepViewSoon() {
        viewKeeper?.cancel()
        viewKeeper = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            self?.editorState.persistEditorCamera()
        }
    }

    private func flushNavigation() {
        guard navigationPending else { return }
        navigationPending = false
        keepViewSoon()
        editorState.reevaluateNavigation(lastPresentation: renderer.lastPresentation)
    }

    private func selectionContext() -> PickContextToken? {
        guard let context = renderer.selectableContext(),
              context.packetIdentity == editorState.currentPacket?.packetIdentity || editorState.isPlaying,
              context.documentID == editorState.snapshot.documentID,
              context.revision == editorState.snapshot.revision else { return nil }
        return context
    }

    /// What a press began on. A box or a stroke counts as long as this stays the same, however far the clip has played meanwhile.
    private struct SelectionScene: Equatable {
        let documentID: DocumentID?, viewport: ViewportMetrics?, mode: InteractionMode, objects: Set<ObjectID>
        /// Faces, bones and points can change in any edit. Whole objects only come and go.
        let revision: UInt64?
    }

    private func scene(_ token: PickContextToken) -> SelectionScene {
        let mode = editorState.selection.mode, isWhole = mode == .object && !editorState.rig.isPosing(editorState) && editorState.pointTool == nil
        return SelectionScene(documentID: token.documentID, viewport: token.viewport, mode: mode,
                              objects: Set(editorState.snapshot.objects.keys), revision: isWhole ? nil : token.revision)
    }

    /// The picture on screen now, if it still shows what the press began on.
    private func context(for start: SelectionScene?) -> PickContextToken? {
        guard let start, let token = selectionContext(), scene(token) == start else { return nil }
        return token
    }

    public override func mouseExited(with event: NSEvent) {
        lastHoverPoint = nil
        editorState.select.hover(nil, editor: editorState)
        editorState.hoverPoint = nil
        editorState.quadDraw.leave(editor: editorState)
        editorState.knife.leave(editor: editorState)
        editorState.paint.leave()
        if !editorState.colorPaint.isPainting { editorState.colorPaint.hover(nil, editor: editorState) }
        editorState.rig.leave(editor: editorState)
        editorState.curve.leave(editor: editorState)
        if editorState.activeGizmoDrag == nil {
            editorState.updateHoveredGizmoHandle(nil)
        }
        editorState.hoverVolume(nil, nil)
    }

    public override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        lastHoverPoint = pt
        editorState.select.hover(pt, editor: editorState)
        editorState.hoverPoint = pt
        if editorState.quadDraw.hover(pt, event.modifierFlags, view: quadDrawView(), editor: editorState)
            || editorState.knife.hover(pt, view: quadDrawView(), editor: editorState)
            || editorState.boneAttach.hover(pt, view: quadDrawView(), surface: { self.surfaceHit(at: pt)?.objectID }, editor: editorState)
            || editorState.rig.hover(pt, view: quadDrawView(), surface: { self.pickSurfaceForSculpt(at: pt) }, editor: editorState)
            || editorState.curve.hover(pt, view: quadDrawView(), surface: { self.drawingSurface(at: pt) }, editor: editorState) {
            renderer.recordInput()
        } else if editorState.colorPaint.isOn {
            editorState.colorPaint.hover(surfaceHit(at: pt), editor: editorState)
        } else if editorState.paint.isOn {
            editorState.paint.hover(SIMD2(pt.x, pt.y), view: paintView())
        } else if editorState.selection.mode == .sculpt {
            if !editorState.sculptTool.owns(editorState) { updateSculptHoverCursor(at: pt) }
        } else if editorState.modalSession != nil {
            renderer.recordInput()
            handleModalPointerMove(to: pt)
        } else if editorState.activeGizmoDrag == nil && !editorState.isPieMenuOpen {
            let point = SIMD2(Double(pt.x), Double(pt.y)), view = volumeView()
            if let view, editorState.isOnClearVolumeHandle(point, view) { editorState.updateHoveredGizmoHandle(nil) } else { updateGizmoHover(at: pt) }
            editorState.hoverVolume(point, view)
        }
    }

    /// While an agent builds, the person can look around but not edit.
    private var onlyLooks: Bool { editorState.agent?.personMayEdit == false }

    /// Clicks on a canvas that has no picture yet. They count as soon as it has one.
    private(set) var heldClicks: [NSEvent] = []

    private func holds(_ event: NSEvent) -> Bool {
        guard renderer.awaitsFirstPicture || !heldClicks.isEmpty else { return false }
        if event.type == .leftMouseDown { heldClicks.removeAll() } else if heldClicks.isEmpty { return true }
        heldClicks.append(event)
        return true
    }

    /// The first picture may be out of date already, for example after an edit. Then the clicks wait up to two seconds for the next one.
    private func replayClicks(tries: Int = 40) {
        guard !heldClicks.isEmpty else { return }
        if renderer.isDeviceAvailable, window != nil, tries > 0, selectionContext() == nil {
            renderer.requestRedraw()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.replayClicks(tries: tries - 1) }
            return
        }
        let clicks = heldClicks
        heldClicks.removeAll()
        guard renderer.isDeviceAvailable, window != nil else { return }
        for event in clicks {
            switch event.type {
            case .leftMouseDown: mouseDown(with: event)
            case .leftMouseDragged: mouseDragged(with: event)
            default: mouseUp(with: event)
            }
        }
    }

    public override func mouseDown(with event: NSEvent) {
        if holds(event) { window?.makeFirstResponder(self); return }
        if onlyLooks { return otherMouseDown(with: event) }
        renderer.recordInput()
        flushNavigation()
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        lastMousePoint = pt
        lastHoverPoint = pt

        if editorState.isPieMenuOpen {
            editorState.closePieMenu()
        }

        // If modal transform is active, left-click commits it (Return also commits)
        if case .transform = editorState.modalSession {
            _ = editorState.commitModalSession()
            dragMode = .none
            return
        }

        let mods = event.modifierFlags
        // Option + Drag orbits; Shift + Option + Drag pans (UI-02)
        if mods.contains(.option) {
            editorState.stopTurntable()
            dragMode = mods.contains(.shift) ? .pan : .orbit
            optionPress = pt
            return
        }
        if editorState.isPlacingAnchor {
            placeAnchor(at: pt)
            dragMode = .none
            return
        }

        // A preview owns the selection until it is applied or cancelled.
        if let original = editorState.modalSession {
            dragMode = .modalDrag(start: pt, original: original)
            editorState.prepareRipSides()
            return
        }
        // The person was just asked to click what should be sharp, so this goes before every other tool.
        if editorState.cameraView.focusing != nil {
            dragMode = .none
            guard selectionContext() != nil else { renderer.requestRedraw(); return }
            let place = SIMD2<Double>(Double(pt.x), Double(pt.y))
            if case .hit(let hit) = renderer.pickObject(at: place, useGPUIDPass: false) { editorState.cameraView.focus(on: hit, in: editorState) }
            else { editorState.cameraView.focus(on: nil, in: editorState) }
            return
        }
        if editorState.quadDraw.press(pt, mods, view: quadDrawView(), editor: editorState)
            || editorState.knife.press(pt, view: quadDrawView(), editor: editorState)
            || editorState.boneAttach.press(pt, view: quadDrawView(), surface: { self.surfaceHit(at: pt)?.objectID }, editor: editorState)
            || editorState.rig.press(pt, mods, view: quadDrawView(), surface: { self.pickSurfaceForSculpt(at: pt) }, editor: editorState)
            || editorState.curve.pressGrip(pt, pressure: penPressure(event), view: quadDrawView(), surface: { self.drawingSurface(at: pt) }, editor: editorState) {
            dragMode = .none
            return
        }
        if editorState.sculptTool.press(pt, view: quadDrawView(), editor: editorState) {
            dragMode = .sculptOutline
            return
        }
        guard let token = selectionContext() else {
            dragMode = .none
            renderer.requestRedraw()
            return
        }

        if editorState.hairDraw.owns(editorState) {
            dragMode = .none
            if let ray = worldRayForViewportPoint(pt) { editorState.hairDraw.press((ray.origin, ray.direction), editor: editorState) }
            return
        }

        if editorState.hairShape.owns(editorState) {
            dragMode = .none
            if let ray = worldRayForViewportPoint(pt), let beside = worldRayForViewportPoint(NSPoint(x: pt.x + HairShapeTool.reach, y: pt.y)) {
                editorState.hairShape.press((ray.origin, ray.direction), beside: (beside.origin, beside.direction), editor: editorState)
            }
            return
        }

        if editorState.references.isMarking(in: editorState) {
            dragMode = .none
            if let ray = worldRayForViewportPoint(pt) { editorState.references.mark(ray, in: editorState) }
            return
        }

        if editorState.isPickingVolumeSource {
            dragMode = .none
            let outcome = renderer.visibleObjectSelection(at: SIMD2(Double(pt.x), Double(pt.y)), expectedContext: token)
            if case .hit(let hit) = outcome { editorState.pickVolumeSource(hit.objectID) } else if case .empty = outcome { editorState.pickVolumeSource(nil) }
            return
        }

        if editorState.colorPaint.isOn {
            dragMode = .none
            editorState.colorPaint.press(surfaceHit(at: pt), pressure: penPressure(event), editor: editorState)
            return
        }

        if editorState.paint.isOn {
            let started = editorState.paint.press(SIMD2(pt.x, pt.y), view: paintView(), pressure: event.subtype == .tabletPoint ? Double(event.pressure) : 1)
            dragMode = started ? .texturePaint : .none
            return
        }

        let groom = editorState.groomTool
        if editorState.selection.mode == .object, let host = groom.activeHost, host == editorState.selection.activeObjectID,
           editorState.snapshot.grooms[host] != nil {
            dragMode = .none
            groom.begin(editor: editorState)
            sampleGroom(at: pt, event: event)
            return
        }

        // Sculpt stroke initiation (GEO-04)
        if editorState.selection.mode == .sculpt {
            if let hit = pickSurfaceForSculpt(at: pt) {
                dragMode = .sculpt
                let tablet = event.subtype == .tabletPoint
                let pressure = tablet ? Double(event.pressure) : 1.0
                let tilt = tablet ? SIMD2(Double(event.tilt.x), Double(event.tilt.y)) : .zero
                editorState.beginSculptStroke(worldPoint: hit.worldPoint, worldNormal: hit.worldNormal, pressure: pressure, tilt: tilt)
            }
            return
        }

        // The next click is where the object breaks.
        if editorState.effectsCanvas.isChoosingPoint(in: editorState) {
            dragMode = .none
            switch renderer.pickObject(at: SIMD2(Double(pt.x), Double(pt.y)), expectedContext: token, useGPUIDPass: false) {
            case .hit(let hit): editorState.effectsCanvas.setPoint((hit.objectID, hit.worldPoint), in: editorState)
            case .empty: editorState.effectsCanvas.setPoint(nil, in: editorState)
            case .stale: break
            }
            return
        }

        // The Select tool draws from anywhere, also on top of an object. A press that does not move is a click.
        // Points of a curve or a lattice are grabbed first.
        if event.clickCount < 2, editorState.select.owns(editorState) {
            if !editorState.rig.isPosing(editorState), let tool = editorState.pointTool {
                let toggle = !mods.isDisjoint(with: [.shift, .command]) || editorState.select.way != .replace
                switch tool.press(pt, toggle: toggle, clicks: event.clickCount, view: quadDrawView(), editor: editorState) {
                case .grab(let place):
                    dragMode = .none
                    beginGrab(at: pt, place: place)
                    return
                case .handled:
                    dragMode = .none
                    return
                case nil: break
                }
            }
            dragMode = .select(scene(token))
            editorState.select.press(pt)
            return
        }

        // Interactive 3D Gizmo hit-testing FIRST in Object or Edit mode (V1.1)
        // An arrow may cross a dot on the side of a smoke box. The dot is the smaller target, so it comes first there.
        let onDot = volumeView().map { editorState.isOnClearVolumeHandle(SIMD2(Double(pt.x), Double(pt.y)), $0) } == true
        if !onDot, tryBeginGizmoDrag(at: pt) {
            return
        }

        // The sides of a smoke box.
        if let view = volumeView(), editorState.pressVolume(at: SIMD2(Double(pt.x), Double(pt.y)), view) {
            dragMode = .volumeSide
            return
        }

        if editorState.rig.isPosing(editorState) {
            if editorState.rig.pickBone(pt, toggle: mods.contains(.shift), view: quadDrawView(), editor: editorState) {
                dragMode = .none
            } else {
                boxContext = scene(token)
                dragMode = .boxSelect(start: pt, current: pt)
            }
            return
        }

        if let tool = editorState.pointTool {
            dragMode = .none
            switch tool.press(pt, toggle: mods.contains(.shift), clicks: event.clickCount, view: quadDrawView(), editor: editorState) {
            case .grab(let place): beginGrab(at: pt, place: place)
            case .handled: break
            case nil:
                boxContext = scene(token)
                dragMode = .boxSelect(start: pt, current: pt)
            }
            return
        }

        // Double-click edit edge -> quad edge loop selection (UI-02)
        if event.clickCount == 2 && editorState.selection.mode == .edit && editorState.selection.domain == .edge {
            let outcome = pickEditableComponent(at: SIMD2(Double(pt.x), Double(pt.y)), token: token)
            if case .hit(let hit) = outcome {
                editorState.selectEdgeLoop(startEdgeID: hit.elementID, additive: mods.contains(.shift), owner: hit.objectID)
                return
            }
        }

        // Check whether click hit something or empty space (drag on empty space starts box select per UI-02)
        if !click(at: pt, toggle: mods.contains(.shift), token: token) {
            boxContext = scene(token)
            dragMode = .boxSelect(start: pt, current: pt)
        } else {
            dragMode = .none
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        if holds(event) { return }
        if onlyLooks { return otherMouseDragged(with: event) }
        renderer.recordInput()
        let pt = convert(event.locationInWindow, from: nil)
        if editorState.hairDraw.isDrawing {
            if let ray = worldRayForViewportPoint(pt) { editorState.hairDraw.drag((ray.origin, ray.direction), editor: editorState) }
            return
        }
        if editorState.hairShape.isDragging {
            if let ray = worldRayForViewportPoint(pt) { editorState.hairShape.drag((ray.origin, ray.direction), editor: editorState) }
            return
        }
        if editorState.groomTool.drawing {
            sampleGroom(at: pt, event: event)
            return
        }
        if editorState.quadDraw.isDragging {
            lastMousePoint = pt
            lastHoverPoint = pt
            editorState.quadDraw.drag(pt, view: quadDrawView(), editor: editorState)
            return
        }
        if editorState.colorPaint.isPainting {
            lastMousePoint = pt
            lastHoverPoint = pt
            editorState.colorPaint.move(surfaceHit(at: pt), pressure: penPressure(event), editor: editorState)
            return
        }
        if editorState.rig.isHolding {
            lastMousePoint = pt
            lastHoverPoint = pt
            editorState.rig.move(pt, view: quadDrawView(), surface: { self.pickSurfaceForSculpt(at: pt) }, editor: editorState)
            return
        }
        if editorState.curve.isHolding {
            lastMousePoint = pt
            lastHoverPoint = pt
            editorState.curve.drag(pt, pressure: penPressure(event), view: quadDrawView(), surface: { self.drawingSurface(at: pt) }, editor: editorState)
            return
        }
        let dx = Double(pt.x - lastMousePoint.x)
        let dy = Double(pt.y - lastMousePoint.y)
        lastMousePoint = pt
        lastHoverPoint = pt

        switch dragMode {
        case .orbit:
            editorState.navigateCamera { $0.orbit(deltaX: dx, deltaY: dy) }
            scheduleNavigation()

        case .pan:
            editorState.navigateCamera { $0.pan(deltaX: dx, deltaY: dy, viewportSize: self.bounds.size) }
            scheduleNavigation()

        case .boxSelect(let start, _):
            dragMode = .boxSelect(start: start, current: pt)
            let rect = CGRect(
                x: min(start.x, pt.x),
                y: min(start.y, pt.y),
                width: abs(pt.x - start.x),
                height: abs(pt.y - start.y)
            )
            onSelectionBoxChanged?(rect)

        case .select(let start):
            if let step = editorState.select.drag(pt), context(for: start).map({ gather(step, token: $0) }) != true { cancelSelectDrag() }

        case .modalDrag(let start, let original):
            guard editorState.modalSession != nil else { return }
            editorState.toolPointer = pt
            let dx = Double(pt.x - start.x)
            let dy = Double(pt.y - start.y)
            // Measure from mouse-down so snapping accumulates small movements.
            // Hold Shift for precision or Control to snap to a tenth.
            let fine = event.modifierFlags.contains(.shift)
            let snap = event.modifierFlags.contains(.control)
            let scale = fine ? 0.0005 : 0.005
            func adjusted(_ base: Double, _ pixels: Double, _ lower: Double) -> Double {
                let value = base + pixels * scale
                return min(0.999, max(lower, snap ? (value * 10).rounded() / 10 : value))
            }
            switch original {
            case .bevel(_, _, let width, let segments):
                let change = dx * editorState.editorCamera.distance * (fine ? 0.00005 : 0.0005)
                editorState.updateBevelPreview(width: max(0.00001, width + change), segments: segments)
            case .knife(let first, let active):
                editorState.updateKnifePreview(first: adjusted(first, dx, 0.001),
                                               active: adjusted(active, dy, 0.001))
            case .vertexSlide(let factor, let neighbor, _):
                editorState.updateVertexSlidePreview(factor: adjusted(factor, dx, 0), neighbor: neighbor)
            case .slide(let factor):
                editorState.updateEdgeSlidePreview(factor: adjusted(factor, dx, -0.999))
            case .budget(let budget):
                // Each stretch of the drag takes away or gives back the same share.
                editorState.changeTriangleBudget { $0.triangles = Int((Double(budget.budget.triangles) * exp(dx * (fine ? 0.0005 : 0.005))).rounded()) }
            case .volumeMesh(let session):
                editorState.dragVolumeMesh(from: session, by: dx * (fine ? 0.0002 : 0.002))
            case .tool(_, let values, _):
                editorState.dragMeshTool(from: values, pixels: dx, down: dy, fine: fine)
            default: handleModalPointerMove(to: pt)
            }

        case .gizmoDrag:
            continueGizmoDrag(to: pt)

        case .volumeSide:
            if let view = volumeView() {
                editorState.volumeCanvas.move(to: SIMD2(Double(pt.x), Double(pt.y)), view, rounded: event.modifierFlags.contains(.control), in: editorState)
            }

        case .sculptOutline:
            _ = editorState.sculptTool.drag(pt, editor: editorState)

        case .sculpt:
            if let ray = worldRayForViewportPoint(pt), let point = editorState.sculptDragPoint(origin: ray.origin, direction: ray.direction) {
                editorState.continueSculptStroke(worldPoint: point, worldNormal: -ray.direction,
                                                 pressure: event.subtype == .tabletPoint ? Double(event.pressure) : 1)
            } else if let hit = pickSurfaceForSculpt(at: pt) {
                let tablet = event.subtype == .tabletPoint
                let pressure = tablet ? Double(event.pressure) : 1.0
                let tilt = tablet ? SIMD2(Double(event.tilt.x), Double(event.tilt.y)) : .zero
                editorState.updateBrushCursor(worldPoint: hit.worldPoint, worldNormal: hit.worldNormal)
                editorState.continueSculptStroke(worldPoint: hit.worldPoint, worldNormal: hit.worldNormal, pressure: pressure, tilt: tilt)
            }

        case .texturePaint:
            editorState.paint.drag(SIMD2(pt.x, pt.y), view: paintView(), pressure: event.subtype == .tabletPoint ? Double(event.pressure) : 1)

        case .none:
            break
        }
    }

    private func sampleGroom(at point: NSPoint, event: NSEvent) {
        guard let ray = worldRayForViewportPoint(point) else { return }
        let tablet = event.subtype == .tabletPoint
        let tilt = tablet ? SIMD2<Double>(Double(event.tilt.x), Double(event.tilt.y)) : .zero
        editorState.groomTool.sample(origin: ray.origin, direction: ray.direction,
                                      pressure: tablet ? Double(event.pressure) : 1, tilt: tilt)
    }

    public override func mouseUp(with event: NSEvent) {
        if holds(event) { return }
        if onlyLooks { return otherMouseUp(with: event) }
        if editorState.hairDraw.isDrawing {
            editorState.hairDraw.release(editor: editorState)
            return
        }
        if editorState.hairShape.isDragging {
            editorState.hairShape.release(editor: editorState)
            return
        }
        if editorState.groomTool.drawing {
            editorState.groomTool.finish(editor: editorState)
            return
        }
        if editorState.quadDraw.isDragging {
            renderer.recordInput()
            editorState.quadDraw.release(convert(event.locationInWindow, from: nil), view: quadDrawView(), editor: editorState)
            return
        }
        renderer.recordInput()
        flushNavigation()
        let pt = convert(event.locationInWindow, from: nil)
        if editorState.colorPaint.isPainting {
            editorState.colorPaint.finish(editor: editorState)
            dragMode = .none
            return
        }
        if editorState.rig.isHolding {
            editorState.rig.release(editor: editorState)
            dragMode = .none
            return
        }
        editorState.toolPointer = nil
        if editorState.curve.isHolding {
            editorState.curve.release(pt, view: quadDrawView(), editor: editorState)
            dragMode = .none
            return
        }
        switch dragMode {
        case .select(let start):
            finishSelectDrag(at: pt, event.modifierFlags, from: start)

        case .boxSelect(let start, _):
            onSelectionBoxChanged?(nil)
            defer { boxContext = nil }
            guard let token = context(for: boxContext) else { break }
            let rect = CGRect(
                x: min(start.x, pt.x),
                y: min(start.y, pt.y),
                width: abs(pt.x - start.x),
                height: abs(pt.y - start.y)
            )
            if rect.width >= 4.0 || rect.height >= 4.0 {
                performBoxSelect(rect: rect, way: editorState.select.way(event.modifierFlags, editor: editorState), token: token)
            } else if event.modifierFlags.isDisjoint(with: [.shift, .command]) {
                if editorState.rig.isPosing(editorState) { editorState.rig.clearBones(editor: editorState); break }
                // Empty click selects a picture behind the scene, or clears the selection (UI-03)
                if !pickReference(at: start, overModel: false, token: token) { editorState.clearSelection() }
            }

        case .gizmoDrag:
            if !editorState.commitGizmoPreview() { editorState.pointTool?.clicked(editorState) }
            updateGizmoHover(at: pt)

        case .volumeSide:
            editorState.volumeCanvas.release(in: editorState)
            editorState.hoverVolume(SIMD2(Double(pt.x), Double(pt.y)), volumeView())
            editorState.onRequestViewportRedraw?()

        case .sculpt:
            editorState.endSculptStroke()

        case .sculptOutline:
            _ = editorState.sculptTool.release(editor: editorState)

        case .texturePaint:
            editorState.paint.releasePress()

        case .orbit, .pan:
            editorState.syncLockedCameraIfNeeded()
            // Option without a drag picks the place that Clone copies from.
            if let press = optionPress, hypot(press.x - pt.x, press.y - pt.y) < 3 {
                editorState.paint.setCloneSource(at: SIMD2(pt.x, pt.y), view: paintView())
                if editorState.colorPaint.isOn { editorState.colorPaint.pick(surfaceHit(at: pt), editor: editorState) }
            }
            optionPress = nil

        case .modalDrag, .none:
            break
        }
        dragMode = .none
    }

    // Middle-button drag orbits; Shift+middle-drag pans (optional 3-button mouse, UI-02)
    public override func otherMouseDown(with event: NSEvent) {
        renderer.recordInput()
        flushNavigation()
        window?.makeFirstResponder(self)
        editorState.stopTurntable()
        lastMousePoint = convert(event.locationInWindow, from: nil)
        dragMode = event.modifierFlags.contains(.shift) ? .pan : .orbit
    }

    public override func otherMouseDragged(with event: NSEvent) {
        editorState.agent?.personMovedView()
        renderer.recordInput()
        let pt = convert(event.locationInWindow, from: nil)
        let dx = Double(pt.x - lastMousePoint.x)
        let dy = Double(pt.y - lastMousePoint.y)
        lastMousePoint = pt
        if case .pan = dragMode {
            editorState.navigateCamera { $0.pan(deltaX: dx, deltaY: dy, viewportSize: self.bounds.size) }
        } else {
            editorState.navigateCamera { $0.orbit(deltaX: dx, deltaY: dy) }
        }
        scheduleNavigation()
    }

    public override func otherMouseUp(with event: NSEvent) {
        renderer.recordInput()
        flushNavigation()
        editorState.syncLockedCameraIfNeeded()
        dragMode = .none
    }

    // Two-finger trackpad scroll pans in view plane; mouse scroll wheel zooms about cursor (UI-02)
    public override func scrollWheel(with event: NSEvent) {
        editorState.agent?.personMovedView()
        renderer.recordInput()
        flushNavigation()
        let pt = convert(event.locationInWindow, from: nil)
        if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.option) {
            // Trackpad two-finger pan
            let size = bounds.size
            editorState.navigateCamera {
                $0.pan(deltaX: Double(event.scrollingDeltaX), deltaY: Double(event.scrollingDeltaY), viewportSize: size)
            }
        } else {
            // Mouse scroll wheel or Option+scroll zooms about cursor
            let delta = Double(event.scrollingDeltaY)
            let factor = exp(delta * 0.04)
            let size = bounds.size
            editorState.navigateCamera {
                $0.zoom(scaleFactor: factor, cursorTopLeft: SIMD2<Double>(Double(pt.x), Double(pt.y)), viewportSize: size)
            }
        }
        editorState.persistEditorCamera()
        editorState.reevaluateNavigation(lastPresentation: renderer.lastPresentation)
    }

    // Trackpad pinch zooms about cursor (UI-02)
    public override func magnify(with event: NSEvent) {
        editorState.agent?.personMovedView()
        renderer.recordInput()
        flushNavigation()
        let pt = convert(event.locationInWindow, from: nil)
        let factor = max(0.5, 1.0 + Double(event.magnification))
        let size = bounds.size
        editorState.navigateCamera {
            $0.zoom(scaleFactor: factor, cursorTopLeft: SIMD2<Double>(Double(pt.x), Double(pt.y)), viewportSize: size)
        }
        editorState.persistEditorCamera()
        editorState.reevaluateNavigation(lastPresentation: renderer.lastPresentation)
    }

    // MARK: - Keyboard Handling (Yields to Text Fields & Sheets per UI-02)

    public override func keyDown(with event: NSEvent) {
        guard editorState.workspace != .render, !onlyLooks else { super.keyDown(with: event); return }
        renderer.recordInput()
        flushNavigation()
        // Never intercept if a text field or modal sheet is focused
        if editorState.isTextFieldFocused || window?.attachedSheet != nil {
            super.keyDown(with: event)
            return
        }
        if let firstResponder = window?.firstResponder, firstResponder is NSTextView {
            super.keyDown(with: event)
            return
        }

        let chars = (event.charactersIgnoringModifiers ?? "").lowercased()
        let keyCode = event.keyCode
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Quick Radial Pie Menu keyboard dispatch (zero-latency selection & dismissal)
        if editorState.isPieMenuOpen {
            if keyCode == 53 || (chars == "q" && mods.isEmpty) {
                editorState.closePieMenu()
                return
            }
            if handlePieMenuShortcut(chars: chars, keyCode: keyCode, mods: mods) {
                return
            }
        }

        if editorState.volumeCanvas.isDragging {
            if keyCode == 53 { editorState.volumeCanvas.cancel(in: editorState) } else if keyCode == 36 || keyCode == 76 { editorState.volumeCanvas.release(in: editorState) } else { return }
            dragMode = .none
            return
        }

        if editorState.rig.isHolding {
            if keyCode == 53 { editorState.rig.cancelHold(editor: editorState) }
            return
        }
        if mods.isDisjoint(with: [.command, .option, .control]), editorState.colorPaint.key(keyCode, chars, editor: editorState) { return }

        if editorState.select.isDrawing {
            if keyCode == 53 { cancelSelectDrag() }
            return
        }

        // A piece in the hand is a preview of its own: Escape drops it, other keys wait for the hand.
        if editorState.curve.pieces.isHolding {
            _ = editorState.curve.pieces.key(keyCode, editor: editorState)
            return
        }

        if keyCode == 53, editorState.isPlacingAnchor {
            editorState.isPlacingAnchor = false
            editorState.statusBannerMessage = nil
            return
        }

        if editorState.curve.type(chars, keyCode: keyCode, editor: editorState) { return }

        // Active gizmo drag: Escape cancels cleanly, Return commits
        if editorState.activeGizmoDrag != nil {
            if keyCode == 53 { // Escape
                editorState.cancelGizmoPreview()
                dragMode = .none
                return
            }
            if keyCode == 36 || keyCode == 76 { // Return / Enter
                _ = editorState.commitGizmoPreview()
                dragMode = .none
                return
            }
            return
        }

        // Active modal session controls: Return commits, Escape cancels, X/Y/Z constrains, digits/units type value
        if editorState.hasActivePreview {
            if keyCode == 36 || keyCode == 76 { // Return / Enter
                _ = editorState.commitModalSession()
                return
            }
            if keyCode == 53 { // Escape
                editorState.cancelModalSession()
                return
            }
            if case .bevel(_, _, let width, let segments) = editorState.modalSession {
                if chars == "[" || chars == "]" {
                    editorState.updateBevelPreview(width: width, segments: segments + (chars == "]" ? 1 : -1))
                    return
                }
                if keyCode == 51 { editorState.typeBevelWidth("\u{7F}"); return }
                if let c = chars.first, "0123456789.cm".contains(c), !mods.contains(.command) {
                    editorState.typeBevelWidth(c)
                }
                return
            }
            if case .budget = editorState.modalSession, !mods.contains(.command) {
                editorState.typeTriangleBudget(chars, isDelete: keyCode == 51)
                return
            }
            if case .tool = editorState.modalSession, !mods.contains(.command) {
                _ = editorState.meshToolKey(chars, isDelete: keyCode == 51, isTab: keyCode == 48)
                return
            }
            if case .vertexSlide(let factor, let neighbor, let count) = editorState.modalSession,
               chars == "[" || chars == "]" {
                let next = (neighbor + (chars == "]" ? 1 : count - 1)) % count
                editorState.updateVertexSlidePreview(factor: factor, neighbor: next)
                return
            }
            if case .transform = editorState.modalSession {
                if chars == "x" && mods.isEmpty {
                    editorState.setModalAxisConstraint(.axis(.x)); return
                }
                if chars == "y" && mods.isEmpty {
                    editorState.setModalAxisConstraint(.axis(.y)); return
                }
                if chars == "z" && mods.isEmpty {
                    editorState.setModalAxisConstraint(.axis(.z)); return
                }
                if chars == "x" && mods == .shift {
                    editorState.setModalAxisConstraint(.plane(normalAxis: .x)); return
                }
                if chars == "y" && mods == .shift {
                    editorState.setModalAxisConstraint(.plane(normalAxis: .y)); return
                }
                if chars == "z" && mods == .shift {
                    editorState.setModalAxisConstraint(.plane(normalAxis: .z)); return
                }
                if keyCode == 51 { // Backspace
                    editorState.appendModalNumericCharacter("\u{7F}"); return
                }
                if let ch = chars.first, "0123456789.-+cm".contains(ch), mods.isEmpty {
                    editorState.appendModalNumericCharacter(ch); return
                }
            }
            return
        }

        if keyCode == 53 && editorState.cameraView.focusing != nil {
            editorState.cameraView.stopChoosing(in: editorState)
            return
        }
        if mods.intersection([.command, .option, .control]).isEmpty, editorState.knife.key(keyCode, editor: editorState) { return }
        if mods.intersection([.command, .option, .control]).isEmpty, editorState.boneAttach.key(keyCode, editor: editorState) || editorState.rig.key(keyCode, chars, editor: editorState) { return }
        if editorState.curve.key(keyCode, chars, mods.intersection([.command, .option, .control, .shift]), pointer: lastHoverPoint, editor: editorState)
            || editorState.lattice.key(keyCode, mods.intersection([.command, .option, .control, .shift]), editor: editorState) { return }
        if keyCode == 53 && editorState.quadDraw.owns(editorState) {
            editorState.quadDraw.escape(editor: editorState)
            return
        }
        if keyCode == 53 && editorState.hairDraw.owns(editorState) {
            editorState.hairDraw.escape(editor: editorState)
            return
        }
        if editorState.hairShape.owns(editorState), mods.intersection([.command, .option, .control]).isEmpty, [51, 53, 117].contains(keyCode) {
            if keyCode == 53 { editorState.hairShape.escape(editor: editorState) } else { editorState.hairShape.remove(editor: editorState) }
            return
        }
        if keyCode == 53 && editorState.references.isMarking(in: editorState) {
            editorState.references.stopMarking(in: editorState)
            return
        }
        if keyCode == 53 && editorState.effectsCanvas.isChoosingPoint(in: editorState) {
            editorState.effectsCanvas.stopChoosing(in: editorState)
            return
        }
        if keyCode == 53 && editorState.isPickingVolumeSource {
            editorState.volumeCanvas.stopPicking()
            return
        }
        if keyCode == 53 && editorState.physicsCanvas.selected(in: editorState) != nil {
            editorState.selectedPhysicsJointID = nil
            return
        }
        if keyCode == 53 && editorState.groomTool.drawing {
            editorState.groomTool.cancel()
            return
        }
        // Escape during active sculpt or texture paint stroke cancels cleanly
        if keyCode == 53 && editorState.isTexturePaintModeEnabled {
            editorState.cancelTexturePaintStroke()
            dragMode = .none
            return
        }
        if keyCode == 53 && editorState.sculptTool.owns(editorState) {
            editorState.sculptTool.escape(editor: editorState)
            return
        }
        if keyCode == 53 && editorState.selection.mode == .sculpt {
            editorState.cancelSculptStroke()
            return
        }

        let preferences = editorState.preferences
        let mode: CommandScope = switch editorState.selection.mode {
        case .edit: .editMode
        case .sculpt: .sculptMode
        default: .objectMode
        }
        switch preferences.keymap.changedKey(Self.shortcut(chars, keyCode, mods), in: [.viewport, mode], from: preferences.commandRegistry) {
        case .runs(let id):
            let found = preferences.commandRegistry.evaluateAvailability(commandID: id, context: editorState.currentCommandContext)
            if case .disabled(let reason) = found { editorState.reportTransientError(reason) } else { editorState.executeCommand(id: id) }
            return
        case .isFree: return
        case nil: break
        }

        // Direct viewport keys (UI-02 + V1.1 Gizmo & Pie Menu)
        if keyCode == 48 { // Tab
            // Preserve plain Tab and Shift-Tab as modeling commands. Let the key
            // window own traversal so a second document never receives focus.
            let navigation = mods.intersection([.option, .control, .command, .shift])
            if navigation == .option {
                window?.selectNextKeyView(self)
            } else if navigation == [.option, .shift] {
                window?.selectPreviousKeyView(self)
            } else if mods == .shift {
                editorState.snapSettings.enabled.toggle()
            } else if mods.isEmpty {
                editorState.toggleEditMode()
            }
            return
        }

        if chars == "a", mods.isEmpty, editorState.selection.mode == .edit { editorState.selectAll(); return }

        if mods.isEmpty {
            switch chars {
            case "q":
                let origin = lastHoverPoint ?? NSPoint(x: bounds.midX, y: bounds.midY)
                editorState.togglePieMenu(at: CGPoint(x: origin.x, y: origin.y))
                return
            case "w":
                editorState.setActiveGizmoTool(.translate)
                return
            case "v": editorState.select.choose(.box, editor: editorState); return
            case "l": editorState.select.choose(.lasso, editor: editorState); return
            case "b": editorState.select.choose(.brush, editor: editorState); return
            case "[" where editorState.select.shape == .brush && editorState.select.owns(editorState):
                editorState.select.resize(larger: false); return
            case "]" where editorState.select.shape == .brush && editorState.select.owns(editorState):
                editorState.select.resize(larger: true); return
            case "f": editorState.frameSelection(); return
            case "1": if editorState.selection.mode == .edit { editorState.setComponentDomain(.vertex); return }
            case "2": if editorState.selection.mode == .edit { editorState.setComponentDomain(.edge); return }
            case "3": if editorState.selection.mode == .edit { editorState.setComponentDomain(.face); return }
            case "g": editorState.beginModalTransform(.move); return
            case "r":
                if editorState.selection.mode == .edit || editorState.rig.isPosing(editorState) {
                    editorState.beginModalTransform(.rotate)
                } else {
                    editorState.setActiveGizmoTool(.scale)
                }
                return
            case "s": editorState.beginModalTransform(.scale); return
            case "e":
                if editorState.selection.mode == .edit {
                    if editorState.selection.domain == .edge {
                        editorState.beginModalTransform(.extrudeEdges)
                    } else {
                        editorState.beginExtrudePreview()
                    }
                } else {
                    editorState.setActiveGizmoTool(.rotate)
                }
                return
            case "i": if editorState.selection.mode == .edit { editorState.beginInsetPreview(); return }
            case "m":
                if editorState.selection.mode == .edit {
                    editorState.applyMeshOperation(.merge(toActive: false), label: "Merge Vertices to Center")
                    return
                }
            case "k": editorState.insertKeyframeForActiveSelection(); return
            case "o":
                if editorState.selection.mode == .edit {
                    editorState.toggleProportionalEditing()
                    return
                }
            case "[":
                if editorState.selection.mode == .edit && editorState.proportionalEditingEnabled {
                    editorState.adjustProportionalRadius(factor: 0.85)
                    return
                }
            case "]":
                if editorState.selection.mode == .edit && editorState.proportionalEditingEnabled {
                    editorState.adjustProportionalRadius(factor: 1.18)
                    return
                }
            case " ": editorState.togglePlayback(); return
            case "h": editorState.changeVisibility(.hide); return
            case "/": editorState.changeVisibility(.isolate); return
            case ".": editorState.repeatLastAction(); return
            case ",": editorState.toggleAdjustCard(); return
            case "p":
                if let point = lastHoverPoint, bounds.contains(point) { placeAnchor(at: point) } else { editorState.perform(.placeAnchor) }
                return
            default: break
            }
        }

        if mods == .shift {
            switch chars {
            case "f": editorState.frameVisibleScene(); return
            case "r": editorState.beginModalTransform(.rotate); return
            case "h": editorState.changeVisibility(.hideOthers); return
            case "d":
                if editorState.references.duplicateSelected(in: editorState) { return }
                if !editorState.selection.selectedObjectIDs.isEmpty {
                    editorState.duplicate(editorState.selection.selectedObjectIDs, linked: false)
                }
                return
            default: break
            }
        }

        if mods == .option {
            switch chars {
            case "z": editorState.xRayEnabled.toggle(); editorState.reevaluateScene(); return
            case "h": editorState.changeVisibility(.reveal); return
            case "s":
                if editorState.selection.mode == .edit {
                    editorState.shrinkFattenSelectedVertices(distance: 0.08)
                    return
                }
            case "d":
                if !editorState.selection.selectedObjectIDs.isEmpty {
                    editorState.duplicate(editorState.selection.selectedObjectIDs, linked: true)
                }
                return
            default: break
            }
        }

        if mods == .command {
            switch chars {
            case "b": if editorState.selection.mode == .edit { editorState.beginBevelPreview(); return }
            case "r": if editorState.selection.mode == .edit { editorState.beginLoopCutPreview(); return }
            default: break
            }
        }

        if keyCode == 51 || keyCode == 117 { // Delete / Forward Delete
            editorState.deleteSelection()
            return
        }

        super.keyDown(with: event)
    }

    // MARK: - Picking & Modal Drag Helpers

    private func pickEditableComponent(at point: SIMD2<Double>, token: PickContextToken) -> PickOutcome<ComponentPickHit> {
        var best: ComponentPickHit?
        for id in editorState.selection.selectedObjectIDs {
            let outcome = renderer.pickComponent(at: point, activeObjectID: id, domain: editorState.selection.domain,
                                                 expectedContext: token)
            switch outcome {
            case .hit(let hit):
                if PickService.isBetterComponentHit(hit, than: best) {
                    let real = editorState.realComponents([hit.elementID], of: id).first ?? hit.elementID
                    best = ComponentPickHit(objectID: id, domain: hit.domain, elementID: real, screenDistancePoints: hit.screenDistancePoints,
                                            ndcDepth: hit.ndcDepth, worldPoint: hit.worldPoint)
                }
            case .empty: break
            case .stale: return .stale
            }
        }
        return best.map(PickOutcome.hit) ?? .empty
    }

    /// Selects the reference picture at a point. `overModel` limits the search to pictures that stand in front of the model,
    /// so that a drag which starts on empty space can still draw a selection box.
    private func pickReference(at pt: NSPoint, overModel: Bool, token: PickContextToken) -> Bool {
        guard editorState.selection.mode == .object, !editorState.snapshot.referencePictures.isEmpty,
              let ray = worldRayForViewportPoint(pt), let forward = editorState.currentPacket?.activeCamera.forward else { return false }
        var nearest: Double?
        if overModel {
            switch renderer.pickObject(at: SIMD2(Double(pt.x), Double(pt.y)), expectedContext: token, useGPUIDPass: false) {
            case .hit(let hit): nearest = simd_distance(hit.worldPoint, ray.origin)
            case .empty: nearest = .infinity
            case .stale: return false
            }
        }
        guard let id = ReferencePicture.pick(editorState.snapshot.referencePictures, origin: ray.origin, direction: ray.direction,
                                             forward: forward, nearest: nearest) else { return false }
        editorState.references.select(id, in: editorState)
        return true
    }

    private func performClickPick(at pt: NSPoint, toggle: Bool, token: PickContextToken) -> Bool {
        let viewPt = SIMD2<Double>(Double(pt.x), Double(pt.y))

        switch editorState.selection.mode {
        case .object:
            let outcome = renderer.visibleObjectSelection(at: viewPt, expectedContext: token)
            switch outcome {
            case .hit(let hit):
                let pickedID = hit.objectID
                editorState.updateSelection { sel in
                    if toggle {
                        if let idx = sel.selectedObjectIDs.firstIndex(of: pickedID) {
                            sel.selectedObjectIDs.remove(at: idx)
                            if sel.activeObjectID == pickedID {
                                sel.activeObjectID = sel.selectedObjectIDs.last
                            }
                        } else {
                            sel.selectedObjectIDs.append(pickedID)
                            sel.activeObjectID = pickedID
                        }
                    } else {
                        sel.selectSingleObject(pickedID)
                    }
                    sel.activePlacementID = sel.activeObjectID == pickedID ? hit.stableID : nil
                }
                return true
            case .empty:
                return false
            case .stale:
                return true // Consume without clearing or starting an empty-space selection.
            }

        case .edit:
            switch pickEditableComponent(at: viewPt, token: token) {
            case .hit(let hit):
                editorState.updateSelection { sel in
                    if !toggle { sel.clearComponentSelection() }
                    sel.focusComponents(on: hit.objectID)
                    var set = sel.components(for: hit.objectID)
                    if toggle && set[sel.domain].contains(hit.elementID) {
                        set[sel.domain].remove(hit.elementID)
                        set.active = set[sel.domain].min()
                    } else {
                        set[sel.domain].insert(hit.elementID)
                        set.active = hit.elementID
                    }
                    sel.setComponents(set, for: hit.objectID)
                }
                return true
            case .empty:
                return false
            case .stale:
                return true // Consume without clearing or starting an empty-space selection.
            }

        case .sculpt:
            return false
        }
    }

    private func performBoxSelect(rect: CGRect, way: SelectionCombine, token: PickContextToken) {
        editorState.select.cancel()
        if gather(ScreenRegion(rect: rect), token: token) { applyGathered(way) }
        editorState.select.cancel()
    }

    private func cancelSelectDrag() {
        editorState.select.cancel()
        dragMode = .none
    }

    /// Selects what a click hits, with any tool. False over empty space.
    private func click(at pt: NSPoint, toggle: Bool, token: PickContextToken) -> Bool {
        let point = SIMD2(Double(pt.x), Double(pt.y))
        return CanvasClick.hit(adding: toggle) {
            switch $0 {
            case .joint: editorState.physicsCanvas.pick(at: point, size: SIMD2(Double(bounds.width), Double(bounds.height)), in: editorState)
            case .force: editorState.effectsCanvas.pick(at: point, toggle: toggle, in: editorState)
            case .volume: volumeView().map { editorState.pickVolume(at: point, $0, toggle: toggle) { self.surfaceHit(at: pt)?.worldPoint } } ?? false
            case .picture: pickReference(at: pt, overModel: true, token: token)
            case .model: performClickPick(at: pt, toggle: toggle, token: token)
            }
        } != nil
    }

    private func finishSelectDrag(at pt: NSPoint, _ flags: NSEvent.ModifierFlags, from scene: SelectionScene) {
        let tool = editorState.select
        defer { tool.cancel() }
        guard let start = tool.path.first, let token = context(for: scene) else { return }
        let way = tool.way(flags, editor: editorState)
        if tool.shape == .brush {
            // A dab counts like a stroke.
            guard gather(tool.stroke(from: tool.path.last ?? pt, to: pt), token: token) else { return }
            applyGathered(way)
            return
        }
        _ = tool.drag(pt)
        if !tool.isClick {
            if let outline = tool.outline, gather(outline, token: token) { applyGathered(way) }
            return
        }
        let toggle = !flags.isDisjoint(with: [.shift, .command]) || tool.way != .replace
        if editorState.rig.isPosing(editorState) {
            if !editorState.rig.pickBone(start, toggle: toggle, view: quadDrawView(), editor: editorState), !toggle {
                editorState.rig.clearBones(editor: editorState)
            }
        } else if let points = editorState.pointTool {
            // A press on a point never gets here.
            if !toggle { points.clear(editorState) }
        } else if !click(at: start, toggle: toggle, token: token), !toggle, !pickReference(at: start, overModel: false, token: token) {
            editorState.clearSelection()
        }
    }

    private func handleModalPointerMove(to pt: NSPoint) {
        guard case .transform(let kind, _, _, _, _, _, _, let pivot, _, _) = editorState.modalSession else {
            return
        }
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let dx = Double(pt.x - center.x)
        let dy = Double(pt.y - center.y)
        let scale = max(editorState.editorCamera.distance * 0.004, 0.002)
        let worldDelta = editorState.editorCamera.rightVector * (dx * scale) - editorState.editorCamera.upVector * (dy * scale)
        let scalarDelta: Double
        switch kind {
        case .move, .extrudeEdges: scalarDelta = simd_length(worldDelta)
        case .rotate: scalarDelta = dx * 0.5
        case .scale: scalarDelta = dx * 0.005
        }
        _ = pivot
        editorState.updateModalTransformFromDrag(
            worldDelta: worldDelta,
            scalarDelta: scalarDelta,
            cursorScreen: SIMD2<Double>(Double(pt.x), Double(pt.y)),
            viewportSize: bounds.size
        )
    }

    private func pickSurfaceForSculpt(at pt: NSPoint) -> ObjectPickHit? {
        let outcome = renderer.pickObject(at: SIMD2<Double>(Double(pt.x), Double(pt.y)), useGPUIDPass: false)
        if case .hit(let hit) = outcome, hit.objectID == editorState.selection.activeObjectID {
            return hit
        }
        return nil
    }

    private func surfaceHit(at pt: NSPoint) -> ObjectPickHit? {
        guard case .hit(let hit) = renderer.pickObject(at: SIMD2(Double(pt.x), Double(pt.y)), useGPUIDPass: false) else { return nil }
        return hit
    }

    /// Any visible surface, for drawing on it.
    private func drawingSurface(at pt: NSPoint) -> CurveDrawing.Hit? {
        guard case .hit(let hit) = renderer.pickObject(at: SIMD2(Double(pt.x), Double(pt.y)), useGPUIDPass: false),
              hit.objectID != editorState.curve.draw.continued?.object else { return nil }
        return .init(point: hit.worldPoint, normal: hit.worldNormal)
    }

    private func penPressure(_ event: NSEvent) -> Double { event.subtype == .tabletPoint ? Double(event.pressure) : 1 }

    /// Drags a point in the plane of the view, whatever gizmo is chosen.
    private func beginGrab(at pt: NSPoint, place: SIMD3<Double>) {
        guard let camera = editorState.currentPacket?.activeCamera,
              let session = GizmoController.beginDrag(screenPointTopLeft: SIMD2(Double(pt.x), Double(pt.y)),
                                                      viewportSizePoints: SIMD2(max(Double(bounds.width), 1), max(Double(bounds.height), 1)),
                                                      camera: camera, tool: .translate, handle: .uniform, space: editorState.transformSpace,
                                                      pivotWorld: place, axisFrame: editorState.constraintBasisMatrix()),
              editorState.beginGizmoPreview(session: session) else { return }
        dragMode = .gizmoDrag
    }

    private func paintView() -> PaintView? {
        guard let camera = editorState.currentPacket?.activeCamera, bounds.width > 1, bounds.height > 1 else { return nil }
        return PaintView(viewProjection: camera.viewProjMatrix, size: SIMD2(Double(bounds.width), Double(bounds.height)))
    }

    func quadDrawView() -> QuadDrawTool.Lens? {
        guard let cam = editorState.currentPacket?.activeCamera, bounds.width > 1, bounds.height > 1 else { return nil }
        return .init(viewProjection: cam.viewProjMatrix, size: SIMD2(Double(bounds.width), Double(bounds.height)))
    }

    private func volumeView() -> VolumeView? {
        guard let cam = editorState.currentPacket?.activeCamera, bounds.width > 1, bounds.height > 1 else { return nil }
        return VolumeView(viewProjection: cam.viewProjMatrix, size: SIMD2(Double(bounds.width), Double(bounds.height)))
    }

    func worldRayForViewportPoint(_ pt: NSPoint) -> (origin: SIMD3<Double>, direction: SIMD3<Double>)? {
        guard let cam = editorState.currentPacket?.activeCamera,
              bounds.width > 1.0, bounds.height > 1.0 else {
            return nil
        }
        return CameraMath.screenRay(
            screenPoint: SIMD2<Double>(Double(pt.x), Double(pt.y)),
            inverseViewProjection: cam.viewProjMatrix.inverse,
            viewportSize: SIMD2<Double>(Double(bounds.width), Double(bounds.height))
        )
    }

    private func updateSculptHoverCursor(at pt: NSPoint) {
        if let hit = pickSurfaceForSculpt(at: pt) {
            editorState.updateBrushCursor(worldPoint: hit.worldPoint, worldNormal: hit.worldNormal)
        } else {
            editorState.updateBrushCursor(worldPoint: nil, worldNormal: nil)
        }
    }

    /// The surface under a point, whatever it belongs to.
    func surface(at pt: NSPoint) -> (point: SIMD3<Double>, normal: SIMD3<Double>)? {
        guard let token = selectionContext(),
              case .hit(let hit) = renderer.pickObject(at: SIMD2(Double(pt.x), Double(pt.y)), expectedContext: token, useGPUIDPass: false) else { return nil }
        return (hit.worldPoint, hit.worldNormal)
    }

    /// The unlocked mesh at a point and the material slot there, for a picture dropped on it.
    func dropTarget(at pt: NSPoint) -> DropTarget? {
        guard editorState.workspace != .render, let token = selectionContext(),
              case .hit(let hit) = renderer.pickObject(at: SIMD2(Double(pt.x), Double(pt.y)), expectedContext: token, useGPUIDPass: false),
              let object = editorState.snapshot.objects[hit.objectID], let data = object.kind.meshData,
              !editorState.snapshot.effectiveLocked(objectID: hit.objectID) else { return nil }
        let face = hit.faceID.flatMap { id in
            editorState.currentPacket?.instances.first { $0.objectID == hit.objectID }
                .flatMap { editorState.currentPacket?.meshes[$0.contentKey]?.meshHandle.faces.first { $0.id == id } }
        }
        let slot = Int(face?.materialSlot ?? 0)
        return DropTarget(objectID: hit.objectID, slot: slot < max(data.materialSlots.count, 1) ? slot : 0)
    }

    // MARK: - Interactive 3D Gizmo Hit-Test & Drag Helpers (V1.1)

    private func updateGizmoHover(at pt: NSPoint) {
        guard editorState.shownOverlays.showGizmos, !editorState.isTexturePaintModeEnabled,
              editorState.selection.mode != .sculpt,
              editorState.activeGizmoTool != .select,
              let cam = editorState.currentPacket?.activeCamera,
              let pivot = editorState.computeCurrentPivotWorld() else {
            editorState.updateHoveredGizmoHandle(nil)
            return
        }

        let screenPt = SIMD2<Double>(Double(pt.x), Double(pt.y))
        let vpSize = SIMD2<Double>(max(Double(bounds.width), 1.0), max(Double(bounds.height), 1.0))
        let axisFrame = editorState.constraintBasisMatrix()
        let hit = GizmoController.hitTest(
            screenPointTopLeft: screenPt,
            viewportSizePoints: vpSize,
            camera: cam,
            tool: editorState.activeGizmoTool,
            pivotWorld: pivot,
            axisFrame: axisFrame
        )
        editorState.updateHoveredGizmoHandle(hit)
    }

    private static func shortcut(_ chars: String, _ keyCode: UInt16, _ mods: NSEvent.ModifierFlags) -> KeyShortcut {
        var modifiers: KeyModifiers = []
        if mods.contains(.command) { modifiers.insert(.command) }
        if mods.contains(.shift) { modifiers.insert(.shift) }
        if mods.contains(.option) { modifiers.insert(.option) }
        if mods.contains(.control) { modifiers.insert(.control) }
        let named: [UInt16: String] = [48: "tab", 36: "return", 76: "return", 53: "escape", 51: "delete"]
        return KeyShortcut(key: named[keyCode] ?? chars, modifiers: modifiers)
    }

    private func placeAnchor(at point: NSPoint) {
        editorState.placeAnchor(at: SIMD2(Double(point.x), Double(point.y)), viewport: SIMD2(Double(bounds.width), Double(bounds.height)))
    }

    private func tryBeginGizmoDrag(at pt: NSPoint) -> Bool {
        guard editorState.shownOverlays.showGizmos, !editorState.isTexturePaintModeEnabled,
              editorState.selection.mode != .sculpt,
              editorState.activeGizmoTool != .select,
              editorState.modalSession == nil,
              let cam = editorState.currentPacket?.activeCamera,
              let pivot = editorState.computeCurrentPivotWorld() else {
            return false
        }

        let screenPt = SIMD2<Double>(Double(pt.x), Double(pt.y))
        let vpSize = SIMD2<Double>(max(Double(bounds.width), 1.0), max(Double(bounds.height), 1.0))
        let axisFrame = editorState.constraintBasisMatrix()

        guard let handle = GizmoController.hitTest(
            screenPointTopLeft: screenPt,
            viewportSizePoints: vpSize,
            camera: cam,
            tool: editorState.activeGizmoTool,
            pivotWorld: pivot,
            axisFrame: axisFrame
        ) else {
            return false
        }

        guard let session = GizmoController.beginDrag(
            screenPointTopLeft: screenPt,
            viewportSizePoints: vpSize,
            camera: cam,
            tool: editorState.activeGizmoTool,
            handle: handle,
            space: editorState.transformSpace,
            pivotWorld: pivot,
            axisFrame: axisFrame
        ) else {
            return false
        }

        if editorState.beginGizmoPreview(session: session) {
            dragMode = .gizmoDrag
            return true
        }
        return false
    }

    private func continueGizmoDrag(to pt: NSPoint) {
        guard let session = editorState.activeGizmoDrag,
              let cam = editorState.currentPacket?.activeCamera else {
            return
        }
        let screenPt = SIMD2<Double>(Double(pt.x), Double(pt.y))
        let vpSize = SIMD2<Double>(max(Double(bounds.width), 1.0), max(Double(bounds.height), 1.0))
        var snapping = editorState.snapSettings
        if session.tool == .translate { snapping.enabled = false }
        let delta = GizmoController.updateDrag(
            session: session,
            screenPointTopLeft: screenPt,
            viewportSizePoints: vpSize,
            camera: cam,
            snapSettings: snapping
        )
        editorState.updateGizmoPreview(delta: delta, cursor: screenPt, viewport: vpSize)
    }

    private func handlePieMenuShortcut(chars: String, keyCode: UInt16, mods: NSEvent.ModifierFlags) -> Bool {
        if keyCode == 48 && mods.isEmpty { // Tab
            editorState.closePieMenu()
            editorState.toggleEditMode()
            return true
        }
        if editorState.selection.mode == .edit {
            if mods.isEmpty {
                switch chars {
                case "1": editorState.closePieMenu(); editorState.setComponentDomain(.vertex); return true
                case "2": editorState.closePieMenu(); editorState.setComponentDomain(.edge); return true
                case "3": editorState.closePieMenu(); editorState.setComponentDomain(.face); return true
                case "e":
                    editorState.closePieMenu()
                    if editorState.selection.domain == .edge { editorState.beginModalTransform(.extrudeEdges) }
                    else { editorState.beginExtrudePreview() }
                    return true
                case "i": editorState.closePieMenu(); editorState.beginInsetPreview(); return true
                default: break
                }
            } else if mods == .command {
                switch chars {
                case "b": editorState.closePieMenu(); editorState.beginBevelPreview(); return true
                case "r": editorState.closePieMenu(); editorState.beginLoopCutPreview(); return true
                default: break
                }
            }
        } else if mods.isEmpty {
            switch chars {
            case "1": editorState.closePieMenu(); editorState.shadingMode = .wireframe; editorState.reevaluateScene(); return true
            case "2": editorState.closePieMenu(); editorState.shadingMode = .solid; editorState.reevaluateScene(); return true
            case "3": editorState.closePieMenu(); editorState.shadingMode = .materialPreview; editorState.reevaluateScene(); return true
            case "4": editorState.closePieMenu(); editorState.shadingMode = .sceneLit; editorState.reevaluateScene(); return true
            case "5": editorState.closePieMenu(); editorState.shadingMode = .pathTraced; editorState.reevaluateScene(); return true
            case "a":
                editorState.closePieMenu()
                _ = editorState.addShape(editorState.fitting(.cube()))
                return true
            case "f": editorState.closePieMenu(); editorState.frameSelection(); return true
            case "t": editorState.closePieMenu(); editorState.toggleTurntable(); return true
            default: break
            }
        }
        return false
    }
}

/// A dot on the side of a smoke box, for VoiceOver. Its place is worked out when it is asked for, so that it follows the view.
private final class VolumeHandleElement: NSAccessibilityElement {
    private weak var canvas: ViewportMTKView?
    private let side: GasSettings.Side

    init(_ side: GasSettings.Side, of canvas: ViewportMTKView) {
        self.side = side
        self.canvas = canvas
        super.init()
        setAccessibilityRole(.handle)
        setAccessibilityParent(canvas)
        setAccessibilityLabel("\(side.title) side of the box")
        setAccessibilityIdentifier("macpoly.volume.handle.\(side.rawValue)")
    }

    override func accessibilityFrame() -> NSRect {
        let (canvas, side) = (canvas, side)
        return MainActor.assumeIsolated { canvas?.volumeHandleFrame(side) ?? .zero }
    }
}
