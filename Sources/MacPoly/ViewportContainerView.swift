import AppKit
import SwiftUI
import PolyCore
import PolyMetal

// MARK: - SwiftUI Representable for ViewportMTKView

private struct ViewportMTKRepresentable: NSViewRepresentable {
    let editorState: DocumentEditorState
    @Binding var selectionBox: CGRect?
    let onViewCreated: (ViewportMTKView) -> Void

    func makeNSView(context: Context) -> ViewportMTKView {
        let view = ViewportMTKView(editorState: editorState)
        view.onSelectionBoxChanged = { rect in
            DispatchQueue.main.async {
                selectionBox = rect
            }
        }
        DispatchQueue.main.async {
            onViewCreated(view)
        }
        return view
    }

    func updateNSView(_ nsView: ViewportMTKView, context: Context) {
        if nsView.editorState !== editorState {
            nsView.editorState = editorState
        }
        nsView.syncRendererFromState()
    }
}

// MARK: - ViewportContainerView (Orientation Widget + Modal HUD + Metal Fallback)

struct ViewportContainerView: View {
    @Bindable var editorState: DocumentEditorState
    let chrome: StudioChrome
    @Environment(\.studioColors) private var colors
    @State private var selectionBox: CGRect?
    @State private var viewportView: ViewportMTKView?

    init(editorState: DocumentEditorState, chrome: StudioChrome) {
        self.editorState = editorState
        self.chrome = chrome
    }

    var body: some View {
        if editorState.workspace == .render {
            if editorState.isMetalAvailable {
                GeometryReader { geo in
                    let aspect = CGFloat(editorState.snapshot.renderSettings.aspectRatio)
                    let width = min(geo.size.width, geo.size.height * aspect)
                    ViewportMTKRepresentable(editorState: editorState, selectionBox: .constant(nil),
                                             onViewCreated: { _ in })
                        .frame(width: width, height: width / aspect)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("macpoly.render.shotPreview")
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
                .background(Color.black)
                .overlay { gettingReadyNote }
            } else {
                metalUnavailableFallbackView
            }
        } else {
            editingCanvas
        }
    }

    private var editingCanvas: some View {
        GeometryReader { geo in
            let _ = RefreshCount.add("canvas")
            ZStack(alignment: .topTrailing) {
                if editorState.isMetalAvailable {
                    ViewportMTKRepresentable(
                        editorState: editorState,
                        selectionBox: $selectionBox,
                        onViewCreated: { view in
                            viewportView = view
                        }
                    )
                    .accessibilityIdentifier("macpoly.viewport.canvas")
                    .onChange(of: editorState.workspaceSplit.focusRequest) { _, _ in
                        guard let viewportView else { return }
                        viewportView.window?.makeFirstResponder(viewportView)
                    }
                    .onChange(of: editorState.lastAction.focusRequests) { _, _ in
                        guard let viewportView else { return }
                        viewportView.window?.makeFirstResponder(viewportView)
                    }
                } else {
                    metalUnavailableFallbackView
                }
                gettingReadyNote

                if editorState.agent?.isQuiet != true { CameraViewfinderOverlay(editor: editorState) }

                // Box-selection marquee overlay
                if let rect = selectionBox {
                    Rectangle()
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .foregroundStyle(colors.accent)
                        .background(colors.accent.opacity(0.12))
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .allowsHitTesting(false)
                }

                LightHandlesOverlay(editor: editorState).coordinateSpace(name: "lights")
                if editorState.agent?.isQuiet != true {
                    if let bone = editorState.boneAttach.label(editorState, in: geo.size) { BoneNameTag(name: bone.name).position(bone.at) }
                    if editorState.select.owns(editorState) { SelectCanvasOverlay(tool: editorState.select, editor: editorState) }
                    if let pointer = editorState.toolPointer, let session = editorState.modalSession {
                        ToolPointerReadout(text: editorState.pointerReadout(session) ?? modalDetailSummary(session), pointer: pointer, area: geo.size)
                    }
                    if editorState.paint.isOn { PaintCanvasOverlay(paint: editorState.paint, editor: editorState) }

                    if !editorState.shapes.onCanvas(editorState).isEmpty { FaceControlOverlay(editor: editorState) }

                    StudioCanvasControls(editor: editorState, chrome: chrome) {
                        if let gizmoReadout = editorState.activeGizmoReadout, let drag = editorState.activeGizmoDrag {
                            gizmoReadoutHUD(readout: gizmoReadout, session: drag)
                        }
                        if let session = editorState.modalSession {
                            // Below the top row and beside the view controls, without pushing either.
                            ViewThatFits(in: .horizontal) {
                                modalHUDView(session, details: true)
                                modalHUDView(session, details: false)
                            }
                            .padding(.leading, besideTools(geo.size))
                            .frame(width: max(200, geo.size.width - (geo.size.width >= 800 ? 170 : 120)), alignment: .topLeading)
                            .frame(width: 0, alignment: .topLeading)
                        }
                        if editorState.selection.mode != .sculpt { LastActionCard(editor: editorState, few: geo.size.height < 900 ? 2 : 4).padding(.leading, besideTools(geo.size)).frame(width: 0, alignment: .topLeading) }
                        if editorState.select.owns(editorState), !editorState.knife.owns(editorState), !editorState.quadDraw.owns(editorState), !editorState.paint.isOn { SelectHUD(editor: editorState) }
                        if ShapeKeyHUD.owns(editorState) { ShapeKeyHUD(editor: editorState) }
                        if editorState.knife.owns(editorState) { KnifeHUD(editor: editorState) }
                        VolumeHUD(editor: editorState)
                        if let id = editorState.cameraView.active(in: editorState), case .camera(let camera)? = editorState.snapshot.objects[id]?.kind {
                            CameraViewfinderBar(editor: editorState, id: id, camera: camera)
                        }
                        if editorState.sculptTool.owns(editorState) { SculptOutlineHUD(editor: editorState) }
                        if editorState.boneAttach.owns(editorState) { BoneAttachHUD(editor: editorState) }
                        if let held = editorState.boneAttach.shownObject(editorState) {
                            HeldObjectCard(editor: editorState, object: held.object, constraint: held.constraint, attachment: held.attachment)
                        }
                        if editorState.rig.owns(editorState) || editorState.rig.job != nil {
                            // Below the bars of the top row and beside the view controls, without pushing either.
                            RigHUD(editor: editorState, room: geo.size.width - (geo.size.width >= 800 ? 156 : 106))
                                .frame(width: 0, alignment: .topLeading)
                        }
                        if CurveHUD.isShown(editorState) {
                            CurveHUD(editor: editorState, room: geo.size.width - (geo.size.width >= 800 ? 156 : 106))
                                .frame(width: 0, alignment: .topLeading)
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) { statusBadges }.fixedSize()
                            VStack(alignment: .leading, spacing: 4) { statusBadges }.lineLimit(1)
                        }
                    }
                    PoseKeyCard(editor: editorState, area: geo.size)
                } else {
                    fixableErrors.padding(12)
                }

                // Quick Radial Pie Menu Overlay (Q)
                if editorState.isPieMenuOpen && editorState.isMetalAvailable {
                    RadialPieMenuView(
                        editorState: editorState,
                        center: editorState.pieMenuOrigin ?? CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5),
                        containerSize: geo.size
                    )
                }
            }
        }
        .coordinateSpace(.named(RigHUD.canvas))
        // Not wider than the narrowest place it gets, beside the map in Unwrap, or its right edge is cut off.
        .frame(minWidth: 440, minHeight: 312)
        .background(colors.window)
        .onChange(of: editorState.preferences.appearance) { editorState.onRequestViewportRedraw?() }
    }

    /// The tool column starts right below the top row in a low window, so a card then stands beside it.
    private func besideTools(_ size: CGSize) -> CGFloat {
        guard !editorState.viewportOnly, editorState.selection.mode != .sculpt, size.height < 900 || editorState.lastAction.showsAll else { return 0 }
        return size.width >= 800 && size.height >= 560 ? 70 : 52
    }

    @ViewBuilder
    private var statusBadges: some View {
        // The camera's own bar says so where it shows.
        if let id = editorState.viewedCameraID, let name = editorState.snapshot.objects[id]?.name,
           editorState.cameraView.active(in: editorState) == nil {
            notice("Looking through \(name)", "video.fill", help: "Click to look around freely") { editorState.toggleActiveSceneCameraView() }
                .accessibilityIdentifier("macpoly.viewport.activeCameraBadge")
        }
        if editorState.snapshot.isolatedObjectIDs != nil {
            notice("Isolated", "scope", help: "Click to show the whole scene again") { editorState.changeVisibility(.isolate) }
                .accessibilityIdentifier("macpoly.viewport.isolatedBadge")
        }
        if let hidden = editorState.hiddenCountText {
            notice(hidden, "eye.slash", help: "Click to show again what is hidden") { editorState.changeVisibility(.reveal) }
                .accessibilityIdentifier("macpoly.viewport.hiddenPartsBadge")
        }
        if editorState.usedReducedSubdivision {
            notice(editorState.isNavigatingAtReducedDetail ? "Simplified while moving" : "Simplified in this view", "square.3.layers.3d.down.right",
                   help: "Renders and exports use full detail. Click to show full detail here too.") { editorState.viewportDetailMode = .lockedFull }
                .accessibilityIdentifier("macpoly.viewport.reducedSubdivBadge")
        }
        fixableErrors
        if editorState.shadingMode == .pathTraced && !editorState.tracingStopped && editorState.tracingReset.isShown {
            notice(editorState.tracingReset.text, "arrow.clockwise", help: "The view shows another picture until then")
                .accessibilityIdentifier("macpoly.viewport.tracingResetBadge")
        } else if editorState.shadingMode == .pathTraced && !editorState.tracingStopped {
            notice("Ray tracing, pass \(min(editorState.pathTraceSampleCount, 64)) of 64", "rays", help: "The picture gets cleaner with each pass")
                .accessibilityIdentifier("macpoly.viewport.pathTracedBadge")
        }
        if editorState.xRayEnabled {
            notice("Seeing through objects", "square.on.square.dashed", help: "Click to turn X-ray off") {
                editorState.xRayEnabled = false
                editorState.reevaluateScene()
            }
        }
        if editorState.selection.mode == .edit && editorState.proportionalEditingEnabled {
            notice(String(format: "Soft Select, %.2f m", editorState.proportionalRadius), "circle.circle",
                   help: "Click to turn off. [ and ] change the reach.") { editorState.toggleProportionalEditing() }
                .accessibilityIdentifier("macpoly.viewport.proportionalBadge")
        }
        if case .solving(let done) = editorState.effects.state(in: editorState.snapshot) {
            notice("Getting the particles ready, \(ParticleRunState.percent(done))", "sparkles", help: "Click to stop. Particles, on the right, goes on with it.") {
                editorState.effects.stopParticles()
            }
            .accessibilityIdentifier("macpoly.viewport.particlesBadge")
        }
        if editorState.rig.trails.isOn {
            notice("Motion Trails", "point.topleft.down.to.point.bottomright.curvepath", help: "Click to turn off") { editorState.rig.run("animate.motionTrails", editor: editorState) }
                .accessibilityIdentifier("macpoly.viewport.trailsBadge")
        }
        if editorState.isTurntableActive {
            notice("Turning", "rotate.3d", help: "Click to stop") { editorState.stopTurntable() }
                .accessibilityIdentifier("macpoly.viewport.turntableBadge")
        }
    }

    /// Errors the person can do something about. They also show while an agent builds and everything else is hidden.
    @ViewBuilder
    private var fixableErrors: some View {
        if editorState.shadingMode == .pathTraced && editorState.tracingStopped {
            notice(Self.tracingStopped(editorState), "exclamationmark.triangle", help: Self.tracingStoppedHelp, action: "arrow.clockwise") {
                editorState.onRetryTracing?()
            }
            .accessibilityIdentifier("macpoly.viewport.tracingStoppedBadge")
        }
    }

    /// Short, so that a small window shows all of it.
    static func tracingStopped(_ editor: DocumentEditorState) -> String {
        editor.tracingStoppedByResets ? GraphicsResetNotice.liveViewStopped : "Ray tracing failed. Click to try again."
    }
    static let tracingStoppedHelp = "It failed several times, so this is the normal view. Trying again starts from the first pass."

    /// Something that changes what the canvas shows. The cross turns it off, another symbol names what a click does.
    @ViewBuilder
    private func notice(_ text: String, _ symbol: String, help: String, action: String = "xmark",
                        dismiss: (() -> Void)? = nil) -> some View {
        let isLong = text.count > 45
        let label = HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(colors.accent)
            // A sentence takes two or three lines. It must never be cut, also not in a small window,
            // and it gets narrower before it pushes the view controls out of the canvas.
            if isLong { Text(text).lineLimit(nil).multilineTextAlignment(.leading).frame(idealWidth: 300, maxWidth: 300, alignment: .leading).fixedSize(horizontal: false, vertical: true) }
            else { Text(text).monospacedDigit() }
            if dismiss != nil { Image(systemName: action).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary) }
        }
        .font(.system(size: 11.5, weight: .medium))
        .padding(.horizontal, 10).padding(.vertical, isLong ? 6 : 0).frame(minHeight: 26)
        .studioGlassPanel(cornerRadius: 8, elevated: false)
        if let dismiss {
            Button(action: dismiss) { label.contentShape(Rectangle()) }.buttonStyle(.plain).help(help).accessibilityHint(help)
        } else { label.help(help) }
    }

    // MARK: - Live Gizmo Drag Readout HUD (V1.1)

    private func gizmoReadoutHUD(readout: String, session: GizmoDragSession) -> some View {
        let iconName: String
        switch session.tool {
        case .translate: iconName = "arrow.up.and.down.and.arrow.left.and.right"
        case .rotate: iconName = "arrow.triangle.2.circlepath"
        case .scale: iconName = "arrow.up.left.and.arrow.down.right"
        case .select: iconName = "cursorarrow"
        }
        let spaceLabel = session.space == .local ? "Local" : "World"

        return HStack(spacing: 8) {
            Image(systemName: iconName)
                .foregroundStyle(colors.accent)
                .font(.caption.weight(.bold))
            Text(readout)
                .font(.caption.monospacedDigit().weight(.semibold))
            Text("\(spaceLabel) direction. Esc cancels")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .studioGlassPanel(cornerRadius: 9)
        .allowsHitTesting(false)
        .accessibilityLabel("Gizmo readout: \(readout)")
        .accessibilityIdentifier("macpoly.viewport.gizmoHUD")
    }

    // MARK: - Modal Tool HUD (UI-01 / UI-02)

    private func modalHUDView(_ session: ModalToolSession, details: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "slider.horizontal.3")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title)
                    .font(.caption.weight(.bold))
                if details {
                    Text(modalDetailSummary(session))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Button("Apply") {
                _ = editorState.commitModalSession()
            }
            .buttonStyle(.studioPrimary)
            .controlSize(.small)
            .keyboardShortcut(.return, modifiers: [])
            .disabled(editorState.isBudgetRefused)
            .accessibilityIdentifier("macpoly.modal.apply")

            Button("Cancel") {
                editorState.cancelModalSession()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .keyboardShortcut(.escape, modifiers: [])
            .accessibilityIdentifier("macpoly.modal.cancel")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .lineLimit(1)
        .fixedSize()
        .studioGlassPanel(cornerRadius: 11)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.viewport.modalHUD")
    }

    private func modalDetailSummary(_ session: ModalToolSession) -> String {
        let unit = editorState.snapshot.displayUnit
        switch session {
        case .transform(let kind, _, let text, let value, _, _, _, _, _, _):
            let axisStr = session.axisConstraintLabel ?? "Free"
            let valStr: String
            if !text.isEmpty {
                valStr = text
            } else if kind == .move || kind == .extrudeEdges {
                valStr = unit.format(value)
            } else if kind == .rotate {
                valStr = String(format: "%.1f°", value)
            } else {
                valStr = String(format: "%.3f×", value)
            }
            return "Axis: \(axisStr) · Value: \(valStr)"
        case .extrude(_, _, let dist, _):
            let count = editorState.selection.componentCount(in: .face)
            return "\(StudioGuide.count(count, "face")) · Distance \(unit.format(dist))"
        case .inset(_, let faces, let thick, let depth, let each):
            return "\(StudioGuide.count(faces.count, "face"))\(each ? ", each on its own" : "") · Thickness \(unit.format(thick)) · Depth \(unit.format(depth))"
        case .bevel(_, let edges, let width, let segs):
            let value = editorState.bevelInput.isEmpty ? unit.format(width) : editorState.bevelInput
            return "\(StudioGuide.count(edges.count, "edge")) · Width \(value) · \(StudioGuide.count(Int(segs), "segment"))"
        case .knife(let first, let active):
            return String(format: "First %.3f · Active %.3f", first, active)
        case .vertexSlide(let factor, let neighbor, let count):
            return String(format: "Slide %.3f · Neighbor %d of %d · [ ] to switch", factor, neighbor + 1, count)
        case .slide(let factor):
            return String(format: "Slide %.3f", factor)
        case .tool(let tool, let values, _):
            return editorState.meshToolSummary(tool, values)
        case .budget(let budget):
            return budget.summary
        case .volumeMesh(let session):
            return session.summary
        case .loopCut(_, _, let cuts, let slide):
            return "Cuts: \(cuts) · Slide: \(String(format: "%.2f", slide))"
        }
    }

    // MARK: - First start after an update

    @ViewBuilder private var gettingReadyNote: some View {
        if editorState.viewIsGettingReady && editorState.isMetalAvailable {
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Getting the 3D view ready…").font(.callout.weight(.medium))
                Text("This takes a few seconds, once after an update.").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(colors.window)
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("macpoly.viewport.gettingReady")
        }
    }

    // MARK: - Metal Unavailable Fallback Banner (PLAT-01)

    private var metalUnavailableFallbackView: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 38))
                .foregroundStyle(.yellow)
            Text("3D Graphics Are Not Available")
                .font(.title3.weight(.semibold))
            Text(editorState.metalFailureMessage ?? "MacPoly cannot use the graphics processor, so it cannot draw or edit shapes. You can still look at the scene and save a copy.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)

            HStack(spacing: 12) {
                Button("Save Copy…") {
                    _ = editorState.onRequestSaveCopy?()
                }
                .buttonStyle(.studioPrimary)
                .accessibilityIdentifier("macpoly.metalFallback.saveCopy")

                Button("Try Again") {
                    viewportView?.retryMetalDevice()
                    if MTLCreateSystemDefaultDevice() != nil && ProcessInfo.processInfo.environment["MACPOLY_SIMULATE_NO_METAL"] != "1" {
                        editorState.handleMetalDeviceState(available: true, message: nil)
                    }
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("macpoly.metalFallback.retry")
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.viewport.metalUnavailableBanner")
    }
}
