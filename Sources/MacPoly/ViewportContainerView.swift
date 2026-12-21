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

public struct ViewportContainerView: View {
    @Bindable var editorState: DocumentEditorState
    @State private var selectionBox: CGRect?
    @State private var viewportView: ViewportMTKView?

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    public var body: some View {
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
            } else {
                metalUnavailableFallbackView
            }
        } else {
            editingCanvas
        }
    }

    private var editingCanvas: some View {
        GeometryReader { geo in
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
                } else {
                    metalUnavailableFallbackView
                }

                // Box-selection marquee overlay
                if let rect = selectionBox {
                    Rectangle()
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .foregroundStyle(Color.accentColor)
                        .background(Color.accentColor.opacity(0.12))
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .allowsHitTesting(false)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 8) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) { statusBadges }.fixedSize()
                            VStack(alignment: .leading, spacing: 4) { statusBadges }
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if editorState.isMetalAvailable {
                            orientationWidget
                                .fixedSize()
                        }
                    }

                    if let gizmoReadout = editorState.activeGizmoReadout,
                       let drag = editorState.activeGizmoDrag {
                        gizmoReadoutHUD(readout: gizmoReadout, session: drag)
                    }

                    if let session = editorState.modalSession {
                        modalHUDView(session)
                    }
                }
                .padding(.top, 10)
                .padding(.trailing, 10)
                .padding(.leading, editorState.viewportOnly ? 10 : 62)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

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
        .frame(minWidth: 480, minHeight: 320)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var statusBadges: some View {
        if let camID = editorState.editorCamera.activeSceneCameraID,
           let camName = editorState.snapshot.objects[camID]?.name {
            Label("Camera: \(camName)", systemImage: "video.fill")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
                .accessibilityIdentifier("macpoly.viewport.activeCameraBadge")
        }

        if editorState.usedReducedSubdivision {
            Label(editorState.isNavigatingAtReducedDetail ? "Adaptive Subdivision" : "Reduced Viewport Subdivision",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.orange.opacity(0.35), lineWidth: 0.75))
                .help("Viewport uses a lower subdivision level than final render/export.")
                .accessibilityIdentifier("macpoly.viewport.reducedSubdivBadge")
        }

        if editorState.shadingMode == .pathTraced {
            Label("Path Traced · \(editorState.pathTraceSampleCount) spp", systemImage: "rays")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 0.75))
                .help("Progressive Hardware Metal Path Tracing (converges at 64 spp)")
                .accessibilityLabel("Path Traced, \(editorState.pathTraceSampleCount) samples per pixel")
                .accessibilityIdentifier("macpoly.viewport.pathTracedBadge")
        }

        if editorState.xRayEnabled {
            Label("X-Ray", systemImage: "square.on.square.dashed")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
        }

        if editorState.selection.mode == .edit && editorState.proportionalEditingEnabled {
            Button {
                editorState.toggleProportionalEditing()
            } label: {
                Label(
                    String(format: "Proportional · %@ · %.2fm", editorState.proportionalFalloff.displayName, editorState.proportionalRadius),
                    systemImage: "circle.circle.fill"
                )
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.orange.opacity(0.45), lineWidth: 0.9))
            }
            .buttonStyle(.plain)
            .help("Proportional Editing active (Press O to toggle, [ / ] to adjust radius)")
            .accessibilityIdentifier("macpoly.viewport.proportionalBadge")
        }

        if editorState.isTurntableActive {
            Button {
                editorState.stopTurntable()
            } label: {
                Label("Turntable 30°/s", systemImage: "rotate.3d")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Click to stop Turntable camera orbit")
            .accessibilityLabel("Stop Turntable")
            .accessibilityIdentifier("macpoly.viewport.turntableBadge")
        }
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
                .foregroundStyle(Color.accentColor)
                .font(.caption.weight(.bold))
            Text(readout)
                .font(.caption.monospacedDigit().weight(.semibold))
            Text("· \(spaceLabel) · Esc to cancel")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1.25)
        )
        .shadow(color: .black.opacity(0.16), radius: 6, y: 2)
        .allowsHitTesting(false)
        .accessibilityLabel("Gizmo readout: \(readout)")
        .accessibilityIdentifier("macpoly.viewport.gizmoHUD")
    }

    // MARK: - View orientation, projection and framing

    private var orientationWidget: some View {
        VStack(spacing: 5) {
            HStack(spacing: 7) {
                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        axisButton(.right, color: AppleStudioPalette.axisX)
                        axisButton(.top, color: AppleStudioPalette.axisY)
                        axisButton(.front, color: AppleStudioPalette.axisZ)
                    }
                    HStack(spacing: 4) {
                        axisButton(.left, color: AppleStudioPalette.axisX)
                        axisButton(.bottom, color: AppleStudioPalette.axisY)
                        axisButton(.back, color: AppleStudioPalette.axisZ)
                    }
                }
                StudioHairlineDivider(vertical: true, length: 40)
                VStack(spacing: 2) {
                    projectionControls
                    detailMenu
                }
            }
            Divider()
            HStack(spacing: 6) {
                Button("Fit All", systemImage: "arrow.up.left.and.arrow.down.right") {
                    editorState.frameVisibleScene()
                }
                .help("Fit all visible objects (⇧F)")
                .accessibilityIdentifier("macpoly.viewport.fitAll")

                Button("Frame Selection", systemImage: "viewfinder") {
                    editorState.frameSelection()
                }
                .help("Frame selected objects or mesh components (F)")
                .accessibilityIdentifier("macpoly.viewport.frameSelection")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .labelStyle(.titleAndIcon)
        }
        .padding(7)
        .studioGlassPanel(cornerRadius: 10, material: .regularMaterial, elevated: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Viewport navigation")
        .accessibilityIdentifier("macpoly.viewport.orientationWidget")
    }

    private var projectionControls: some View {
        let orthographic = editorState.editorCamera.isOrthographic
        let activeCamera = editorState.editorCamera.activeSceneCameraID != nil
        return HStack(spacing: 4) {
            Button(orthographic ? "Orthographic" : "Perspective") {
                editorState.toggleCameraProjection()
            }
            .font(.system(size: 11, weight: .medium))
            .help(orthographic ? "Switch to perspective" : "Switch to orthographic")
            .accessibilityLabel("Projection")
            .accessibilityValue(orthographic ? "Orthographic" : "Perspective")
            .accessibilityIdentifier("macpoly.viewport.toggleProjection")

            Button {
                editorState.toggleActiveSceneCameraView()
            } label: {
                Image(systemName: activeCamera ? "video.fill" : "video")
                    .foregroundStyle(activeCamera ? Color.accentColor : Color.primary)
                    .frame(width: 23, height: 21)
                    .contentShape(Rectangle())
            }
            .help("Toggle active scene camera")
            .accessibilityLabel("Active Camera View")
            .accessibilityAddTraits(activeCamera ? .isSelected : [])
            .accessibilityIdentifier("macpoly.viewport.toggleCameraView")
        }
        .buttonStyle(.plain)
    }

    private var detailMenu: some View {
        Menu {
            Picker("Viewport Detail", selection: $editorState.viewportDetailMode) {
                ForEach(ViewportDetailMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
        } label: {
            Label(editorState.viewportDetailMode.rawValue,
                  systemImage: editorState.viewportDetailMode == .lockedFull ? "lock.fill" : "square.3.layers.3d")
                .font(.caption.weight(.medium))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Adaptive lowers subdivision during slow navigation. Full Quality locks the viewport to render detail.")
        .accessibilityLabel("Viewport detail")
        .accessibilityValue(editorState.viewportDetailMode.rawValue)
        .accessibilityIdentifier("macpoly.viewport.detail")
    }

    private func axisButton(_ preset: AxisViewPreset, color: Color) -> some View {
        let camera = editorState.editorCamera
        let angles = preset.yawPitch
        let active = camera.activeSceneCameraID == nil && abs(camera.pitch - angles.pitch) < 0.001
            && cos(camera.yaw - angles.yaw) > 0.999999
        return Button {
            editorState.alignCamera(to: preset)
        } label: {
            Text(preset.axisLabel)
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .foregroundStyle(Color.primary)
                .frame(width: 26, height: 21)
                .background(color.opacity(active ? 0.45 : 0.18), in: RoundedRectangle(cornerRadius: 5))
                .overlay {
                    RoundedRectangle(cornerRadius: 5).strokeBorder(color.opacity(active ? 1 : 0.5),
                                                                   lineWidth: active ? 1.5 : 0.75)
                }
        }
        .buttonStyle(.plain)
        .help("\(preset.rawValue) View (\(preset.axisLabel))")
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityLabel("\(preset.rawValue) View")
        .accessibilityIdentifier("macpoly.viewport.axis.\(preset.rawValue.lowercased())")
    }

    // MARK: - Modal Tool HUD (UI-01 / UI-02)

    private func modalHUDView(_ session: ModalToolSession) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "slider.horizontal.3")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Live Preview: \(session.title)")
                    .font(.caption.weight(.bold))
                Text(modalDetailSummary(session))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Button("Apply") {
                _ = editorState.commitModalSession()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .keyboardShortcut(.return, modifiers: [])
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
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.orange.opacity(0.65), lineWidth: 1.5)
        )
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
            return "Axis: \(axisStr) · Value: \(valStr) · Return=Apply, Esc=Cancel"
        case .extrude(_, _, let dist, _):
            let count = editorState.selection.componentCount(in: .face)
            return "\(count) face(s) · Distance: \(unit.format(dist))"
        case .inset(_, let faces, let thick, let depth):
            return "\(faces.count) face(s) · Thickness: \(unit.format(thick)) · Depth: \(unit.format(depth))"
        case .bevel(_, let edges, let width, let segs):
            let value = editorState.bevelInput.isEmpty ? unit.format(width) : editorState.bevelInput
            return "\(edges.count) edge(s) · Width \(value) · [ \(segs) segments ]"
        case .knife(let first, let active):
            return String(format: "First %.3f · Active %.3f", first, active)
        case .vertexSlide(let factor, let neighbor, let count):
            return String(format: "Slide %.3f · Neighbor %d of %d · [ ] to switch", factor, neighbor + 1, count)
        case .slide(let factor):
            return String(format: "Slide %.3f", factor)
        case .loopCut(_, _, let cuts, let slide):
            return "Cuts: \(cuts) · Slide: \(String(format: "%.2f", slide))"
        }
    }

    // MARK: - Metal Unavailable Fallback Banner (PLAT-01)

    private var metalUnavailableFallbackView: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 38))
                .foregroundStyle(.yellow)
            Text("Metal GPU Device Unavailable")
                .font(.title3.weight(.semibold))
            Text(editorState.metalFailureMessage ?? "Rendering and geometry editing are disabled until a valid Metal GPU device exists. Menus, Scene Tree, Inspector, recovery checkpoints, and Save Copy remain active.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)

            HStack(spacing: 12) {
                Button("Save Copy…") {
                    _ = editorState.onRequestSaveCopy?()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("macpoly.metalFallback.saveCopy")

                Button("Retry Metal Device") {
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
