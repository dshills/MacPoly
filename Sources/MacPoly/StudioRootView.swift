import AppKit
import CryptoKit
import simd
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyJobs
import PolyMetal
import PolyStorage

// MARK: - Main Studio Root View (5 Workspaces, UI-01 / UI-03 / UI-04 / ARCH-03)

public struct StudioRootView: View {
    @Bindable var editorState: DocumentEditorState
    @Bindable var jobManager: RenderJobManager
    @Bindable var mcpBridge: LiveMCPBridgeCoordinator
    @State private var showingDiagnosticsPopover: Bool = false
    @State private var showingAssetLibraryPopover: Bool = false
    @State private var showingPostFXPopover: Bool = false
    @State private var showingLensPopover: Bool = false
    @State private var showingSkyPopover: Bool = false
    @State private var showingQuickMatPopover: Bool = false
    @State private var showingBeautySnapPopover: Bool = false
    @State private var beautySnapSamples: Int = 64
    @State private var beautySnapResPreset: Int = 1 // 0=1280x720, 1=1920x1080, 2=3840x2160 4K UHD
    @State private var beautySnapStatus: String? = nil
    @State private var beautySnapBusy: Bool = false
    @State private var turntableSpinActive: Bool = false
    @State private var turntableSpinTask: Task<Void, Never>? = nil
    @State private var cameraBookmarks: [Int: EditorCameraState] = [:]
    @State private var nodeDrawerHeight: CGFloat = 300
    @State private var nodeDrawerDragBaseHeight: CGFloat? = nil

    public init(
        editorState: DocumentEditorState,
        jobManager: RenderJobManager = .shared,
        mcpBridge: LiveMCPBridgeCoordinator = .shared
    ) {
        self.editorState = editorState
        self.jobManager = jobManager
        self.mcpBridge = mcpBridge
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Top Studio Toolbar (UI-01)
            topToolbar
            Divider()

            // Repair / Migration / Recovery Banners (DOC-02 / DOC-04)
            bannersSection

            // Main Workspace Area with strict center viewport protection >= 480 x 320 pt (UI-01)
            GeometryReader { geo in
                let totalW = geo.size.width
                let totalH = geo.size.height

                let minCenterW: CGFloat = 480
                let minCenterH: CGFloat = 320
                let desiredLeftW: CGFloat = CGFloat(editorState.preferences.leftSidebarWidth)
                let desiredRightW: CGFloat = CGFloat(editorState.preferences.inspectorWidth)
                let desiredTimelineH: CGFloat = CGFloat(editorState.preferences.timelineHeight)

                // Auto-hide secondary panes before shrinking center below 480x320 (UI-01)
                let allowRight = !editorState.viewportOnly && editorState.showInspector && (totalW - desiredRightW >= minCenterW)
                let rightW: CGFloat = allowRight ? desiredRightW : 0
                let allowLeft = !editorState.viewportOnly && editorState.showLeftSidebar && (totalW - rightW - desiredLeftW >= minCenterW)
                let leftW: CGFloat = allowLeft ? desiredLeftW : 0

                let wantTimeline = !editorState.viewportOnly && (editorState.showTimeline || editorState.workspace == .animate)
                let wantNodeEditor = !editorState.viewportOnly && editorState.isNodeEditorOpen
                let availableBottomH = max(0, totalH - minCenterH)
                let minNodeDrawerH: CGFloat = 180
                let allowNodeEditor = wantNodeEditor && (availableBottomH >= minNodeDrawerH)
                let maxNodeHForLayout: CGFloat = wantTimeline
                    ? max(minNodeDrawerH, availableBottomH - desiredTimelineH)
                    : availableBottomH
                let effectiveNodeH: CGFloat = allowNodeEditor
                    ? min(max(nodeDrawerHeight, minNodeDrawerH), maxNodeHForLayout)
                    : 0
                let allowTimeline = wantTimeline && (availableBottomH - effectiveNodeH >= desiredTimelineH)
                let timelineH: CGFloat = allowTimeline ? desiredTimelineH : 0

                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        if allowLeft {
                            SceneTreeView(editorState: editorState)
                                .frame(width: leftW)
                            Divider()
                        }

                        // Center viewport surface (or split UV + 3D in UV & Materials workspace)
                        ZStack(alignment: .bottomLeading) {
                            centerWorkspaceSurface
                                .frame(minWidth: minCenterW, minHeight: minCenterH)

                            if editorState.showDiagnosticsPanel {
                                localDiagnosticsOverlay
                                    .padding(10)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if allowRight {
                            Divider()
                            trailingInspectorSurface
                                .frame(width: rightW)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if allowNodeEditor {
                        nodeDrawerResizeHandle(
                            minHeight: minNodeDrawerH,
                            maxHeight: max(minNodeDrawerH, availableBottomH - (allowTimeline ? timelineH : 0))
                        )
                        NodeGraphEditorView(editorState: editorState)
                            .frame(height: effectiveNodeH)
                    }

                    if allowTimeline {
                        Divider()
                        TimelineWorkspaceView(editorState: editorState)
                            .frame(height: timelineH)
                    }
                }
            }

            Divider()

            // Bottom Status Strip (UI-01 / UI-04 / REND-03)
            statusStrip
        }
        .frame(minWidth: 1024, minHeight: 700)
        .sheet(isPresented: $editorState.isCommandPalettePresented) {
            CommandPaletteView(editorState: editorState)
        }
        .sheet(isPresented: $editorState.isShortcutOverlayPresented) {
            ShortcutOverlayView(preferences: editorState.preferences)
        }
        .sheet(item: $editorState.activeExchangeSheet) { sheetKind in
            ExchangeSheetContainerView(editorState: editorState, kind: sheetKind)
        }
        .accessibilityIdentifier("macpoly.studio.root")
    }

    // MARK: - Top Studio Toolbar (UI-01)

    private var topToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // 5 Workspaces
                Picker("Workspace", selection: Binding(
                    get: { editorState.workspace },
                    set: { editorState.setWorkspace($0) }
                )) {
                    ForEach(WorkspaceKind.allCases, id: \.self) { ws in
                        Text(ws.displayName).tag(ws)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 390)
                .controlSize(.small)
                .accessibilityLabel("Workspace Switcher")
                .accessibilityIdentifier("macpoly.toolbar.workspacePicker")

                Divider().frame(height: 18)

                // Interaction Mode (Object / Edit / Sculpt)
                Picker("Mode", selection: Binding(
                    get: { editorState.selection.mode },
                    set: { editorState.setInteractionMode($0) }
                )) {
                    Text("Object").tag(InteractionMode.object)
                    Text("Edit").tag(InteractionMode.edit)
                    Text("Sculpt").tag(InteractionMode.sculpt)
                }
                .pickerStyle(.segmented)
                .frame(width: 170)
                .controlSize(.small)
                .accessibilityLabel("Interaction Mode")
                .accessibilityIdentifier("macpoly.toolbar.modePicker")

                // Edit Domain (Vertex / Edge / Face)
                if editorState.selection.mode == .edit {
                    Picker("Domain", selection: Binding(
                        get: { editorState.selection.domain },
                        set: { editorState.setComponentDomain($0) }
                    )) {
                        Text("Vertex").tag(ComponentDomain.vertex)
                        Text("Edge").tag(ComponentDomain.edge)
                        Text("Face").tag(ComponentDomain.face)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 160)
                    .controlSize(.small)
                    .accessibilityIdentifier("macpoly.toolbar.domainPicker")
                }

                Divider().frame(height: 18)

                // Segmented 3D Gizmo Tool Selector (Select / Move / Rotate / Scale)
                Picker("Gizmo", selection: Binding(
                    get: { editorState.activeGizmoTool },
                    set: { editorState.setActiveGizmoTool($0) }
                )) {
                    Image(systemName: "cursorarrow")
                        .help("Select Tool")
                        .tag(GizmoToolKind.select)
                    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                        .help("Move Gizmo (W)")
                        .tag(GizmoToolKind.translate)
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .help("Rotate Gizmo (E)")
                        .tag(GizmoToolKind.rotate)
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .help("Scale Gizmo (R)")
                        .tag(GizmoToolKind.scale)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 148)
                .controlSize(.small)
                .help("Active 3D Gizmo Tool: Select / Move (W) / Rotate (E) / Scale (R)")
                .accessibilityLabel("3D Gizmo Tool")
                .accessibilityIdentifier("macpoly.toolbar.gizmoPicker")

                // Edit-mode modeling quick tools
                if editorState.selection.mode == .edit {
                    HStack(spacing: 3) {
                        toolButton(.extrude, help: "Extrude (E)") { editorState.beginExtrudePreview() }
                        toolButton(.inset, help: "Inset (I)") { editorState.beginInsetPreview() }
                        toolButton(.bevel, help: "Bevel (⌘B)") { editorState.beginBevelPreview() }
                        toolButton(.loopCut, help: "Loop Cut (⌘R)") { editorState.beginLoopCutPreview() }
                    }
                }

                Divider().frame(height: 18)

                // Transform Space & Pivot
                Picker("Space", selection: $editorState.transformSpace) {
                    Text("World").tag(TransformSpace.world)
                    Text("Local").tag(TransformSpace.local)
                }
                .labelsHidden()
                .frame(width: 78)
                .controlSize(.small)
                .help("Transform Orientation Space")
                .accessibilityLabel("Transform Space")
                .accessibilityIdentifier("macpoly.toolbar.transformSpace")

                Picker("Pivot", selection: $editorState.pivotMode) {
                    Text("Median").tag(PivotMode.median)
                    Text("Origins").tag(PivotMode.individualOrigins)
                    Text("3D Cursor").tag(PivotMode.cursor3D)
                    Text("Active").tag(PivotMode.activeElement)
                }
                .labelsHidden()
                .frame(width: 88)
                .controlSize(.small)
                .help("Transform Pivot Mode")
                .accessibilityLabel("Pivot Mode")
                .accessibilityIdentifier("macpoly.toolbar.pivotMode")

                // Snapping toggle + target menu
                Toggle(isOn: $editorState.snapSettings.enabled) {
                    Image(systemName: "magnet")
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Toggle Snapping (Shift-Tab)")
                .accessibilityLabel("Toggle Snapping")
                .accessibilityIdentifier("macpoly.toolbar.snapToggle")

                Menu {
                    snapTargetToggle("Grid (0.1 m)", target: .grid)
                    snapTargetToggle("Vertex", target: .vertex)
                    snapTargetToggle("Edge Midpoint", target: .edgeMidpoint)
                    snapTargetToggle("Face Surface", target: .faceSurface)
                    Divider()
                    Toggle("Align to Surface Normal", isOn: $editorState.snapSettings.alignToSurfaceNormal)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 18)
                .help("Snap Targets")

                Divider().frame(height: 18)

                // Shading Mode
                Picker("Shading", selection: Binding(
                    get: { editorState.shadingMode },
                    set: { editorState.shadingMode = $0; editorState.reevaluateScene() }
                )) {
                    Text("Wireframe").tag(ShadingMode.wireframe)
                    Text("Solid").tag(ShadingMode.solid)
                    Text("Material").tag(ShadingMode.materialPreview)
                    Text("Lit").tag(ShadingMode.sceneLit)
                    Text("Path Traced").tag(ShadingMode.pathTraced)
                }
                .pickerStyle(.segmented)
                .frame(width: 320)
                .controlSize(.small)
                .accessibilityLabel("Viewport Shading Mode")
                .accessibilityIdentifier("macpoly.toolbar.shadingPicker")

                Toggle(isOn: Binding(
                    get: { editorState.xRayEnabled },
                    set: { editorState.xRayEnabled = $0; editorState.reevaluateScene() }
                )) {
                    Image(systemName: "square.on.square.dashed")
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Toggle X-Ray Selection (⌥Z)")
                .accessibilityLabel("Toggle X-Ray")
                .accessibilityIdentifier("macpoly.toolbar.xRayToggle")

                Toggle(isOn: Binding(
                    get: { editorState.isTurntableActive },
                    set: { editorState.setTurntableActive($0) }
                )) {
                    Image(systemName: "rotate.3d")
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Toggle 30°/s Turntable Camera Orbit (Non-Destructive)")
                .accessibilityLabel("Toggle Turntable Orbit")
                .accessibilityIdentifier("macpoly.toolbar.turntableToggle")

                Button {
                    editorState.togglePieMenu()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "circle.grid.cross")
                        Text("Q")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    }
                }
                .buttonStyle(.bordered)
                .tint(editorState.isPieMenuOpen ? .accentColor : .secondary)
                .controlSize(.small)
                .help("Open Quick Radial Pie Menu (Q)")
                .accessibilityLabel("Quick Radial Pie Menu")
                .accessibilityIdentifier("macpoly.toolbar.pieMenuButton")

                Toggle(isOn: $editorState.isNodeEditorOpen) {
                    Label("Nodes", systemImage: "point.3.connected.trianglepath.dotted")
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Toggle Procedural Geometry & Shader Node Graph Editor")
                .accessibilityLabel("Toggle Node Graph Editor")
                .accessibilityIdentifier("macpoly.toolbar.nodesToggle")

                Button {
                    showingAssetLibraryPopover.toggle()
                } label: {
                    Label("Assets", systemImage: "square.grid.2x2")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Open Curated Asset, Material & Studio Library")
                .accessibilityLabel("Asset & Material Library")
                .accessibilityIdentifier("macpoly.toolbar.assetLibraryButton")
                .popover(isPresented: $showingAssetLibraryPopover) {
                    AssetLibraryView(editorState: editorState, isPresented: $showingAssetLibraryPopover)
                }

                Button {
                    showingLensPopover.toggle()
                } label: {
                    Label("\(Int(editorState.editorCamera.focalLengthMM.rounded()))mm", systemImage: "camera.aperture")
                }
                .buttonStyle(.bordered)
                .tint(editorState.editorCamera.isOrthographic ? .accentColor : .secondary)
                .controlSize(.small)
                .help("Cinema Lens Presets, Projection & Auto-Framing Rig")
                .accessibilityLabel("Cinema Lens Rig")
                .accessibilityIdentifier("macpoly.toolbar.lensRigButton")
                .popover(isPresented: $showingLensPopover) {
                    cinemaLensPopover
                }

                Button {
                    showingSkyPopover.toggle()
                } label: {
                    Label("Sky", systemImage: "sun.horizon.fill")
                }
                .buttonStyle(.bordered)
                .tint(editorState.snapshot.environment.hdriVisibleInBackground ? .accentColor : .secondary)
                .controlSize(.small)
                .help("1-Click HDRI Environment Dome, Rotation & Exposure Quick-Switcher")
                .accessibilityLabel("Environment & HDRI Sky")
                .accessibilityIdentifier("macpoly.toolbar.skyQuickButton")
                .popover(isPresented: $showingSkyPopover) {
                    skyQuickPopover
                }

                Button {
                    editorState.overlayOptions.showWireframeOverlay.toggle()
                } label: {
                    Label("Wire", systemImage: "square.grid.3x3")
                }
                .buttonStyle(.bordered)
                .tint(editorState.overlayOptions.showWireframeOverlay ? .accentColor : .secondary)
                .controlSize(.small)
                .help("Toggle Wireframe-on-Shaded Topology Overlay")
                .accessibilityLabel("Toggle Wireframe Overlay")
                .accessibilityIdentifier("macpoly.toolbar.wireframeOverlayButton")

                Button {
                    showingQuickMatPopover.toggle()
                } label: {
                    Label("Mat", systemImage: "paintpalette.fill")
                }
                .buttonStyle(.bordered)
                .tint(showingQuickMatPopover ? .accentColor : .secondary)
                .controlSize(.small)
                .help("1-Click Quick PBR 2.0 Material Swatches for Selected Objects")
                .accessibilityLabel("Quick Material Swatches")
                .accessibilityIdentifier("macpoly.toolbar.quickMatButton")
                .popover(isPresented: $showingQuickMatPopover) {
                    quickMaterialSwatchPopover
                }

                Button {
                    showingPostFXPopover.toggle()
                } label: {
                    Label("FX", systemImage: "sparkles")
                }
                .buttonStyle(.bordered)
                .tint((editorState.snapshot.environment.postProcess.isActive || editorState.snapshot.environment.atmosphere.isActive) ? .accentColor : .secondary)
                .controlSize(.small)
                .help("Real-Time Post-Processing & Volumetric Atmosphere (SSAO, HDR Bloom, Height Fog, FXAA)")
                .accessibilityLabel("Post-Processing Effects")
                .accessibilityIdentifier("macpoly.toolbar.postFXButton")
                .popover(isPresented: $showingPostFXPopover) {
                    postFXPopover
                }

                Toggle(isOn: $editorState.viewportOnly) {
                    Image(systemName: "rectangle.expand.vertical")
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Viewport-Only Focus Mode (⌥⌘F)")
                .accessibilityLabel("Viewport Only Mode")
                .accessibilityIdentifier("macpoly.toolbar.viewportOnly")

                Button {
                    showingBeautySnapPopover.toggle()
                } label: {
                    Label("Snap", systemImage: "camera.shutter.button.fill")
                }
                .buttonStyle(.bordered)
                .tint(.orange)
                .controlSize(.small)
                .disabled(!editorState.isMetalAvailable || editorState.requiresRepair)
                .help("1-Click Path-Traced Beauty Shot (Copy to Clipboard or Save PNG)")
                .accessibilityLabel("Quick Path-Traced Beauty Shot")
                .accessibilityIdentifier("macpoly.toolbar.beautySnapButton")
                .popover(isPresented: $showingBeautySnapPopover) {
                    beautySnapPopover
                }

                Button {
                    editorState.setWorkspace(.render)
                } label: {
                    Label("Render", systemImage: "photo.artframe")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!editorState.isMetalAvailable || editorState.requiresRepair)
                .accessibilityIdentifier("macpoly.toolbar.renderButton")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var skyQuickPopover: some View {
        let env = editorState.snapshot.environment
        func updateEnv(_ mutate: (inout EnvironmentSettings) -> Void) {
            var next = editorState.snapshot.environment
            mutate(&next)
            _ = editorState.commit(.updateEnvironment(next))
        }

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("HDRI Studio & Sky", systemImage: "sun.horizon.fill")
                    .font(.headline)
                Spacer()
                Text(env.preset.rawValue.capitalized)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            Text("1-Click Environment Dome")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach([
                    ("Studio", EnvironmentPreset.studio),
                    ("Daylight", EnvironmentPreset.daylight),
                    ("Sunset", EnvironmentPreset.sunset),
                    ("Courtyard", EnvironmentPreset.courtyard),
                    ("Aurora Night", EnvironmentPreset.auroraNight),
                    ("Cosmic Nebula", EnvironmentPreset.cosmicNebula),
                    ("Martian Sky", EnvironmentPreset.marsDustSky),
                    ("Emerald Canopy", EnvironmentPreset.emeraldForest),
                    ("Alpine Dawn", EnvironmentPreset.alpineDawn),
                    ("Imperial Dusk", EnvironmentPreset.imperialTwilight),
                    ("Tropical Lagoon", EnvironmentPreset.tropicalLagoon),
                    ("Cyber Storm", EnvironmentPreset.cyberRainStorm),
                    ("Andean Clouds", EnvironmentPreset.andeanCloudSea),
                    ("Sahara Dunes", EnvironmentPreset.goldenSaharaDunes),
                    ("Pandora Twilight", EnvironmentPreset.bioluminescentTwilight),
                    ("Coral Atoll", EnvironmentPreset.sunlitCoralAtoll),
                    ("Key / Fill / Rim", EnvironmentPreset.keyFillRim),
                    ("Transparent", EnvironmentPreset.transparent)
                ], id: \.0) { title, preset in
                    Button(title) {
                        updateEnv {
                            $0.preset = preset
                            $0.hdriVisibleInBackground = (preset != .transparent)
                        }
                    }
                    .buttonStyle(.bordered)
                    .tint(env.preset == preset ? .accentColor : .secondary)
                    .controlSize(.small)
                }
            }

            Divider()

            HStack {
                Text("Rotation").font(.caption2).frame(width: 60, alignment: .leading)
                Slider(value: Binding(
                    get: { env.hdriRotationDegrees },
                    set: { deg in updateEnv { $0.hdriRotationDegrees = deg } }
                ), in: 0...360)
                Text("\(Int(env.hdriRotationDegrees.rounded()))°").font(.caption2.monospacedDigit()).frame(width: 34, alignment: .trailing)
            }

            HStack {
                Text("Exposure").font(.caption2).frame(width: 60, alignment: .leading)
                Slider(value: Binding(
                    get: { env.exposureStops },
                    set: { ev in updateEnv { $0.exposureStops = ev } }
                ), in: -3.0...3.0)
                Text(String(format: "%+.1f", env.exposureStops)).font(.caption2.monospacedDigit()).frame(width: 34, alignment: .trailing)
            }

            Toggle("Visible Skybox Dome", isOn: Binding(
                get: { env.hdriVisibleInBackground },
                set: { on in updateEnv { $0.hdriVisibleInBackground = on } }
            ))
            .font(.caption)

            Divider()

            Text("1-Click Auto-Light Director")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(CinemaLightingMood.allCases, id: \.self) { mood in
                    Button(mood.displayName) {
                        let rig = CinemaAutoLightRig.buildRigCommands(
                            for: editorState.snapshot,
                            mood: mood,
                            replaceExistingLights: true
                        )
                        _ = editorState.commit(.batch(commands: rig.commands, label: "Auto-Light: \(mood.displayName)"))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            HStack(spacing: 6) {
                Button {
                    addStudioCycloramaBackdrop()
                } label: {
                    Label("Add Cyclorama", systemImage: "rectangle.portrait.bottomhalf.inset.filled")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Generates a seamless curved L-cove photography cyclorama sized to the scene")

                Button {
                    dropAllMeshesToGround()
                } label: {
                    Label("Ground Y=0", systemImage: "arrow.down.to.line")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Snaps every mesh object cleanly onto Y = 0 using its evaluated world bounding box")
            }

            HStack(spacing: 6) {
                Button {
                    scaleAllSceneLights(multiplier: 0.75)
                } label: {
                    Label("Lights ×0.75", systemImage: "lightbulb.min")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Reduces intensity of every scene light by 25% in one atomic undoable step")

                Button {
                    scaleAllSceneLights(multiplier: 1.25)
                } label: {
                    Label("Lights ×1.25", systemImage: "lightbulb.max.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Boosts intensity of every scene light by 25% in one atomic undoable step")
            }

            Divider()

            let snap = editorState.snapshot
            let meshCount = snap.objects.values.filter { if case .mesh = $0.kind { return true }; return false }.count
            let lightCount = snap.objects.values.filter { if case .light = $0.kind { return true }; return false }.count
            let camCount = snap.objects.values.filter { if case .camera = $0.kind { return true }; return false }.count
            HStack(spacing: 6) {
                Image(systemName: (lightCount > 0 && camCount > 0) ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle((lightCount > 0 && camCount > 0) ? .green : .orange)
                Text("Health: \(meshCount)M · \(lightCount)L · \(camCount)C")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                if lightCount == 0 {
                    Button("Fix Lights") {
                        let rig = CinemaAutoLightRig.buildRigCommands(for: snap, mood: .goldenCinema, replaceExistingLights: false)
                        _ = editorState.commit(.batch(commands: rig.commands, label: "Auto-Light Fix"))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
            }
        }
        .padding(14)
        .frame(width: 295)
    }

    private var beautySnapPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Path-Traced Beauty Shot", systemImage: "camera.shutter.button.fill")
                    .font(.headline)
                Spacer()
                Text("\(beautySnapSamples) spp")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Picker("Quality", selection: $beautySnapSamples) {
                Text("32").tag(32)
                Text("64").tag(64)
                Text("128").tag(128)
                Text("256").tag(256)
            }
            .pickerStyle(.segmented)
            .controlSize(.small)

            Picker("Resolution", selection: $beautySnapResPreset) {
                Text("720p HD").tag(0)
                Text("1080p FHD").tag(1)
                Text("4K UHD").tag(2)
            }
            .pickerStyle(.segmented)
            .controlSize(.small)

            HStack(spacing: 8) {
                Button {
                    triggerBeautySnap(copyToClipboard: true)
                } label: {
                    Label("Copy PNG", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(beautySnapBusy)

                Button {
                    triggerBeautySnap(copyToClipboard: false)
                } label: {
                    Label("Save PNG…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(beautySnapBusy)
            }

            Divider()

            Button {
                triggerTurntableMP4Export()
            } label: {
                Label("Export 360° Turntable MP4…", systemImage: "film.stack")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(beautySnapBusy)
            .help("Hardware ray-traces a smooth 48-frame 360° orbit H.264 MP4 movie around the scene")

            Button {
                triggerShowcaseBundleExport()
            } label: {
                Label("Export All 5 Formats…", systemImage: "shippingbox.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(beautySnapBusy)
            .help("Writes client-ready .macpoly + .usdz + .glb + .obj + Path-Traced Beauty PNG + SHA-256 manifest into one folder")

            Button {
                triggerContactSheetPNGExport()
            } label: {
                Label("Export 2×2 Contact Sheet PNG…", systemImage: "square.grid.2x2")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(beautySnapBusy)
            .help("Hardware ray-traces Front, 3/4, Profile & Elevated studio views into one 2×2 PNG")

            if let status = beautySnapStatus {
                Text(status)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private func triggerBeautySnap(copyToClipboard: Bool) {
        guard let packet = editorState.currentPacket else {
            beautySnapStatus = "No evaluated scene ready yet."
            return
        }
        let spp = beautySnapSamples
        let (width, height): (Int, Int) = {
            switch beautySnapResPreset {
            case 0: return (1280, 720)
            case 2: return (3840, 2160)
            default: return (1920, 1080)
            }
        }()
        beautySnapBusy = true
        beautySnapStatus = "Hardware ray-tracing \(width)×\(height) @ \(spp) spp…"
        Task {
            do {
                let output = try await Task.detached(priority: .userInitiated) {
                    let tracer = try MetalPathTracer()
                    let settings = PathTracerSettings(samplesPerPixel: spp, maxBounces: 8, enableDenoiser: true)
                    return try tracer.renderFrame(packet: packet, width: width, height: height, settings: settings)
                }.value
                await MainActor.run {
                    beautySnapBusy = false
                    let ms = Int(output.renderTimeMilliseconds.rounded())
                    if copyToClipboard {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setData(output.pngData, forType: .png)
                        beautySnapStatus = "Copied \(width)×\(height) PNG to clipboard (\(ms) ms)!"
                    } else {
                        let panel = NSSavePanel()
                        panel.allowedContentTypes = [.png]
                        panel.nameFieldStringValue = "\(editorState.snapshot.name)_Beauty.png"
                        if panel.runModal() == .OK, let url = panel.url {
                            try? output.pngData.write(to: url, options: .atomic)
                            beautySnapStatus = "Saved \(url.lastPathComponent) (\(ms) ms)!"
                        } else {
                            beautySnapStatus = "Rendered in \(ms) ms (save cancelled)."
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    beautySnapBusy = false
                    beautySnapStatus = "Render failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func triggerTurntableMP4Export() {
        guard let basePacket = editorState.currentPacket else {
            beautySnapStatus = "No evaluated scene ready yet."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = "\(editorState.snapshot.name)_Turntable360.mp4"
        guard panel.runModal() == .OK, let outputURL = panel.url else { return }

        let snapshot = editorState.snapshot
        let bounds = basePacket.sceneBounds
        let center = bounds.isValid ? bounds.center : SIMD3<Double>(0, 0.8, 0)
        let diag = bounds.isValid ? max(1.5, simd_length(bounds.extents)) : 4.0
        let dist = diag * 1.45
        let elev = max(diag * 0.28, 0.75)
        let frameCount = 48
        let width = 960
        let height = 540

        beautySnapBusy = true
        beautySnapStatus = "Ray-tracing 360° Turntable (0/\(frameCount))…"
        Task {
            do {
                let start = CFAbsoluteTimeGetCurrent()
                let frames: [Data] = try await Task.detached(priority: .userInitiated) {
                    let evaluator = SceneEvaluator()
                    let tracer = try MetalPathTracer()
                    let settings = PathTracerSettings(samplesPerPixel: 16, maxBounces: 6, enableDenoiser: true)
                    var pngs: [Data] = []
                    pngs.reserveCapacity(frameCount)
                    for i in 0..<frameCount {
                        let angle = (Double(i) / Double(frameCount)) * 2.0 * .pi
                        let eye = center + SIMD3<Double>(sin(angle) * dist, elev, cos(angle) * dist)
                        let cam = CameraOverride.lookAt(eye: eye, target: center, aspectRatio: Double(width) / Double(height))
                        let pkt = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full, cameraOverride: cam, aspectRatio: Double(width) / Double(height))
                        let out = try tracer.renderFrame(packet: pkt, width: width, height: height, settings: settings)
                        pngs.append(out.pngData)
                        if (i + 1) % 4 == 0 || i + 1 == frameCount {
                            let done = i + 1
                            await MainActor.run {
                                beautySnapStatus = "Ray-tracing 360° Turntable (\(done)/\(frameCount))…"
                            }
                        }
                    }
                    return pngs
                }.value

                await MainActor.run {
                    beautySnapStatus = "Encoding H.264 MP4…"
                }
                let req = MovieExportRequest(outputURL: outputURL, format: .mp4H264, width: width, height: height, fps: 24, overwrite: true)
                _ = try await MovieEncoder.encodeSequence(framePNGs: frames, request: req)
                let sec = CFAbsoluteTimeGetCurrent() - start
                await MainActor.run {
                    beautySnapBusy = false
                    beautySnapStatus = String(format: "Saved 360° MP4 %@ (%.1f s)!", outputURL.lastPathComponent, sec)
                }
            } catch {
                await MainActor.run {
                    beautySnapBusy = false
                    beautySnapStatus = "Turntable MP4 failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func triggerShowcaseBundleExport() {
        guard editorState.currentPacket != nil else {
            beautySnapStatus = "No evaluated scene ready yet."
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Export Bundle Here"
        panel.message = "Choose a destination folder for the MacPoly 5-format publisher bundle (.macpoly + .usdz + .glb + .obj + Beauty PNG + SHA-256 manifest)."
        guard panel.runModal() == .OK, let parentDir = panel.url else { return }

        let snapshot = editorState.snapshot
        let rawName = snapshot.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = rawName.isEmpty ? "MacPolyShowcase" : rawName
        let bundleDir = parentDir.appendingPathComponent("\(stem)_ShowcaseBundle", isDirectory: true)
        let spp = beautySnapSamples

        beautySnapBusy = true
        beautySnapStatus = "Packaging Showcase Bundle (\(stem))…"
        Task {
            do {
                let elapsed = try await Task.detached(priority: .userInitiated) {
                    let start = CFAbsoluteTimeGetCurrent()
                    try FileManager.default.createDirectory(at: bundleDir, withIntermediateDirectories: true)
                    let evaluator = SceneEvaluator()
                    let allLosses = Set(ExchangeLossCode.allCases)

                    let macpolyURL = bundleDir.appendingPathComponent("\(stem).macpoly")
                    _ = try PackageWriter().write(snapshot: snapshot, to: macpolyURL)

                    let (usdzData, _) = try USDExporter.exportUSDZ(
                        snapshot: snapshot,
                        options: USDExportOptions(includeAnimation: true, approvedLosses: allLosses, evaluator: evaluator)
                    )
                    let usdzURL = bundleDir.appendingPathComponent("\(stem).usdz")
                    try usdzData.write(to: usdzURL, options: .atomic)

                    let glbURL = bundleDir.appendingPathComponent("\(stem).glb")
                    _ = try GLBExporter.exportGLB(
                        snapshot: snapshot,
                        to: glbURL,
                        options: GLBExportOptions(approvedLosses: allLosses, evaluator: evaluator)
                    )
                    let glbData = try Data(contentsOf: glbURL)

                    let objURL = bundleDir.appendingPathComponent("\(stem).obj")
                    _ = try OBJExchange.exportOBJ(
                        snapshot: snapshot,
                        to: objURL,
                        options: OBJExportOptions(approvedLosses: allLosses, evaluator: evaluator)
                    )
                    let objData = try Data(contentsOf: objURL)

                    let width = 1200, height = 750
                    let pkt = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full, aspectRatio: Double(width) / Double(height))
                    let tracer = try MetalPathTracer()
                    let ptOut = try tracer.renderFrame(
                        packet: pkt,
                        width: width,
                        height: height,
                        settings: PathTracerSettings(samplesPerPixel: spp, maxBounces: 8, enableDenoiser: true)
                    )
                    let pngURL = bundleDir.appendingPathComponent("\(stem)_Beauty.png")
                    try ptOut.pngData.write(to: pngURL, options: .atomic)

                    func sha256Hex(_ data: Data) -> String {
                        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    }
                    let manifestObj: [String: Any] = [
                        "bundleName": stem,
                        "macpoly": macpolyURL.lastPathComponent,
                        "usdz": usdzURL.lastPathComponent,
                        "usdzSHA256": sha256Hex(usdzData),
                        "glb": glbURL.lastPathComponent,
                        "glbSHA256": sha256Hex(glbData),
                        "obj": objURL.lastPathComponent,
                        "objSHA256": sha256Hex(objData),
                        "beautyPNG": pngURL.lastPathComponent,
                        "beautyPNGSHA256": sha256Hex(ptOut.pngData),
                        "width": width,
                        "height": height,
                        "spp": spp,
                        "renderTimeMs": ptOut.renderTimeMilliseconds
                    ]
                    let manifestData = try JSONSerialization.data(withJSONObject: manifestObj, options: [.prettyPrinted, .sortedKeys])
                    try manifestData.write(to: bundleDir.appendingPathComponent("bundle-manifest.json"), options: .atomic)
                    return CFAbsoluteTimeGetCurrent() - start
                }.value

                await MainActor.run {
                    beautySnapBusy = false
                    beautySnapStatus = String(format: "Exported %@ (%.1f s)!", bundleDir.lastPathComponent, elapsed)
                    NSWorkspace.shared.activateFileViewerSelecting([bundleDir])
                }
            } catch {
                await MainActor.run {
                    beautySnapBusy = false
                    beautySnapStatus = "Bundle export failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func addStudioCycloramaBackdrop() {
        let pkt = editorState.currentPacket
        let bounds = pkt?.sceneBounds
        let diag = (bounds?.isValid == true) ? max(2.5, simd_length(bounds!.extents)) : 4.0
        let cx = (bounds?.isValid == true) ? bounds!.center.x : 0.0
        let cz = (bounds?.isValid == true) ? bounds!.center.z : 0.0
        let w = max(10.0, diag * 3.2), d = max(10.0, diag * 2.8), h = max(6.0, diag * 2.2)
        guard let mesh = try? RoyalPavilionGenerators.studioCycloramaBackdrop(width: w, depth: d, height: h, coveRadius: min(w, min(d, h)) * 0.28) else { return }
        let matID = MaterialID()
        let mat = MaterialResource(id: matID, name: "StudioCycloramaMat", baseColorFactor: SIMD4(0.10, 0.11, 0.13, 1.0), metallicFactor: 0.0, roughnessFactor: 0.72)
        let obj = SceneObject(id: ObjectID(), name: "StudioCyclorama", collectionID: editorState.snapshot.rootCollectionID, transform: Transform(translation: SIMD3(cx, 0.0, cz)), kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [matID])))
        _ = editorState.commit(.batch(commands: [.createMaterial(material: mat), .addObject(object: obj, mesh: mesh, meshName: "StudioCycloramaMesh")], label: "Add Studio Cyclorama"))
    }

    private func dropAllMeshesToGround() {
        guard let pkt = editorState.currentPacket else { return }
        var cmds: [DocumentCommand] = []
        for inst in pkt.instances {
            guard let obj = editorState.snapshot.objects[inst.objectID],
                  inst.worldBounds.isValid, inst.worldBounds.extents.y >= 1e-3 else { continue }
            let dy = -inst.worldBounds.min.y
            if abs(dy) < 1e-5 { continue }
            var t = obj.transform
            t.translation.y += dy
            cmds.append(.setTransform(objectID: obj.id, transform: t))
        }
        if !cmds.isEmpty {
            _ = editorState.commit(.batch(commands: cmds, label: "Drop Meshes to Ground (Y=0)"))
        }
    }

    private func scaleAllSceneLights(multiplier: Double) {
        var cmds: [DocumentCommand] = []
        for obj in editorState.snapshot.objects.values {
            if case .light(var ld) = obj.kind {
                ld.intensity = max(0.01, ld.intensity * multiplier)
                cmds.append(.updateLight(objectID: obj.id, light: ld))
            }
        }
        if !cmds.isEmpty {
            _ = editorState.commit(.batch(commands: cmds, label: String(format: "Scale All Lights ×%.2f", multiplier)))
        }
    }

    private func triggerContactSheetPNGExport() {
        guard let basePacket = editorState.currentPacket else {
            beautySnapStatus = "No evaluated scene ready yet."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(editorState.snapshot.name)_ContactSheet2x2.png"
        guard panel.runModal() == .OK, let outputURL = panel.url else { return }

        let snapshot = editorState.snapshot
        let bounds = basePacket.sceneBounds
        let center = bounds.isValid ? bounds.center : SIMD3<Double>(0, 0.8, 0)
        let diag = bounds.isValid ? max(1.2, simd_length(bounds.extents)) : 4.0
        let dist = diag * 1.45
        let qW = 600, qH = 400
        let spp = min(beautySnapSamples, 32)

        beautySnapBusy = true
        beautySnapStatus = "Ray-tracing 2×2 Studio Contact Sheet…"
        Task {
            do {
                let start = CFAbsoluteTimeGetCurrent()
                let pngData: Data = try await Task.detached(priority: .userInitiated) {
                    let evaluator = SceneEvaluator()
                    let tracer = try MetalPathTracer()
                    let settings = PathTracerSettings(samplesPerPixel: spp, maxBounces: 6, enableDenoiser: true)
                    let views: [(SIMD3<Double>, Int, Int)] = [
                        (center + SIMD3(0.0, dist * 0.25, dist), 0, qH),
                        (center + SIMD3(dist * 0.72, dist * 0.34, dist * 0.72), qW, qH),
                        (center + SIMD3(dist, dist * 0.25, 0.0), 0, 0),
                        (center + SIMD3(-dist * 0.5, dist * 0.95, dist * 0.6), qW, 0)
                    ]
                    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
                    guard let ctx = CGContext(data: nil, width: qW * 2, height: qH * 2, bitsPerComponent: 8, bytesPerRow: qW * 2 * 4, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                        throw PolyMetalError.imageEncodingFailed("Failed to allocate contact sheet canvas.")
                    }
                    for (eye, ox, oy) in views {
                        let cam = CameraOverride.lookAt(eye: eye, target: center, aspectRatio: Double(qW) / Double(qH))
                        let pkt = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full, cameraOverride: cam, aspectRatio: Double(qW) / Double(qH))
                        let out = try tracer.renderFrame(packet: pkt, width: qW, height: qH, settings: settings)
                        if let src = CGImageSourceCreateWithData(out.pngData as CFData, nil),
                           let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                            ctx.draw(img, in: CGRect(x: ox, y: oy, width: qW, height: qH))
                        }
                    }
                    guard let composed = ctx.makeImage() else {
                        throw PolyMetalError.imageEncodingFailed("Failed to compose contact sheet.")
                    }
                    let buf = NSMutableData()
                    guard let dest = CGImageDestinationCreateWithData(buf, UTType.png.identifier as CFString, 1, nil) else {
                        throw PolyMetalError.imageEncodingFailed("Failed to encode contact sheet PNG.")
                    }
                    CGImageDestinationAddImage(dest, composed, nil)
                    CGImageDestinationFinalize(dest)
                    return buf as Data
                }.value
                try pngData.write(to: outputURL, options: .atomic)
                let sec = CFAbsoluteTimeGetCurrent() - start
                await MainActor.run {
                    beautySnapBusy = false
                    beautySnapStatus = String(format: "Saved 2×2 %@ (%.1f s)!", outputURL.lastPathComponent, sec)
                }
            } catch {
                await MainActor.run {
                    beautySnapBusy = false
                    beautySnapStatus = "Contact sheet failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private var cinemaLensPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Cinema Lens & Camera Rig", systemImage: "camera.aperture")
                    .font(.headline)
                Spacer()
                Text(editorState.editorCamera.isOrthographic ? "Ortho" : "\(Int(editorState.editorCamera.focalLengthMM.rounded())) mm")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Divider()

            Text("Optical Focal Length")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach([("24mm", 24.0), ("35mm", 35.0), ("50mm", 50.0), ("85mm", 85.0), ("135mm", 135.0)], id: \.0) { label, mm in
                    let active = !editorState.editorCamera.isOrthographic && abs(editorState.editorCamera.focalLengthMM - mm) < 1.0
                    Button(label) {
                        editorState.editorCamera.isOrthographic = false
                        editorState.editorCamera.focalLengthMM = mm
                        editorState.editorCamera.activeSceneCameraID = nil
                        editorState.persistEditorCamera()
                        editorState.reevaluateScene()
                    }
                    .buttonStyle(.bordered)
                    .tint(active ? .accentColor : .secondary)
                    .controlSize(.small)
                }
            }

            Toggle("Orthographic Projection", isOn: Binding(
                get: { editorState.editorCamera.isOrthographic },
                set: { isOrtho in
                    editorState.editorCamera.isOrthographic = isOrtho
                    editorState.editorCamera.activeSceneCameraID = nil
                    editorState.persistEditorCamera()
                    editorState.reevaluateScene()
                }
            ))
            .font(.caption)

            Divider()

            Text("Studio Camera Angles & Framing")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Button("Hero 3/4") {
                    editorState.editorCamera.activeSceneCameraID = nil
                    editorState.editorCamera.isOrthographic = false
                    editorState.editorCamera.yaw = 0.62
                    editorState.editorCamera.pitch = 0.36
                    editorState.frameVisibleScene()
                }
                .buttonStyle(.bordered).controlSize(.small)
                Button("Low Hero") {
                    editorState.editorCamera.activeSceneCameraID = nil
                    editorState.editorCamera.isOrthographic = false
                    editorState.editorCamera.yaw = 0.42
                    editorState.editorCamera.pitch = 0.10
                    editorState.frameVisibleScene()
                }
                .buttonStyle(.bordered).controlSize(.small)
                Button("Top Plan") {
                    editorState.alignCamera(to: .top)
                }
                .buttonStyle(.bordered).controlSize(.small)
                Button("Front") {
                    editorState.alignCamera(to: .front)
                }
                .buttonStyle(.bordered).controlSize(.small)
            }

            HStack(spacing: 8) {
                Button {
                    editorState.frameSelection()
                } label: {
                    Label("Frame Selection", systemImage: "viewfinder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    editorState.frameVisibleScene()
                } label: {
                    Label("Frame Scene", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Divider()

            // V7.2 1-Click Studio Camera Bookmarks (Slots 1-4: Save current angle or recall instantaneously!)
            VStack(alignment: .leading, spacing: 5) {
                Label("Camera Bookmarks (Click = Recall · Save)", systemImage: "bookmark.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 5) {
                    ForEach(1...4, id: \.self) { slot in
                        VStack(spacing: 3) {
                            Button("Cam \(slot)") {
                                if let saved = cameraBookmarks[slot] {
                                    editorState.editorCamera = saved
                                    editorState.reevaluateScene()
                                } else {
                                    cameraBookmarks[slot] = editorState.editorCamera
                                }
                            }
                            .buttonStyle(.bordered)
                            .tint(cameraBookmarks[slot] != nil ? .accentColor : .secondary)
                            .controlSize(.mini)
                            .help(cameraBookmarks[slot] != nil ? "Jump to saved Camera Bookmark \(slot)" : "Save current view into Camera Bookmark \(slot)")

                            Button("Save") {
                                cameraBookmarks[slot] = editorState.editorCamera
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }

            Divider()

            Button {
                applyOneClickHeroShotDirector()
            } label: {
                Label("1-Click Auto Hero Shot (AgX)", systemImage: "wand.and.stars")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.orange)
            .controlSize(.small)
            .help("Automatically frames the scene at a golden-ratio 3/4 establishing angle and enables Cinema AgX + Kodak 2383")

            Button {
                exportCameraStoryboardJSON()
            } label: {
                Label("Export Camera Storyboard JSON…", systemImage: "doc.text.magnifyingglass")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Exports all scene cameras, positions, rotations & focal lengths to a JSON storyboard manifest")

            Button {
                toggleLiveTurntableSpin()
            } label: {
                Label(turntableSpinActive ? "Stop Live Turntable Spin" : "Live 60 FPS Turntable Spin", systemImage: turntableSpinActive ? "stop.circle.fill" : "arrow.triangle.2.circlepath.camera.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(turntableSpinActive ? .red : .accentColor)
            .controlSize(.small)
            .help("Continuously orbit the live Metal viewport around your scene at 60 FPS for hands-free showcase inspection")
        }
        .padding(14)
        .frame(width: 310)
    }

    private var quickMaterialSwatchPopover: some View {
        let curated: [StudioMaterialPreset] = [
            .roseGold, .brushedAluminum, .diamondFire, .carraraMarble,
            .imperialJade, .twillCarbon, .verdigrisPatinaCopper, .edoSeigaihaBrocade,
            .cyberNeonMatrix, .neonRainGlass, .aerospaceTitaniumHex, .lagoonCausticWater,
            .petraCarvedSandstone, .kintsugiGoldPorcelain, .celestialLapisVault, .volcanicMagmaBasalt
        ]
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Quick PBR 2.0 Swatches", systemImage: "paintpalette.fill")
                    .font(.headline)
                Spacer()
                Button("Purge Unused") {
                    purgeUnusedMaterialsUI()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Remove all unreferenced orphan materials from the scene")
            }
            Divider()
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(curated) { preset in
                    Button {
                        applyQuickMaterialPreset(preset)
                        showingQuickMatPopover = false
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(preset.swatchColor)
                                .frame(width: 12, height: 12)
                                .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 0.75))
                            Text(preset.rawValue)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .frame(width: 310)
    }

    private func applyQuickMaterialPreset(_ preset: StudioMaterialPreset) {
        let mat = preset.apply(to: MaterialResource(name: preset.rawValue))
        var cmds: [DocumentCommand] = [.createMaterial(material: mat)]
        var targets = Array(editorState.selection.selectedObjectIDs)
        if targets.isEmpty, let activeID = editorState.selection.activeObjectID {
            targets = [activeID]
        }
        for id in targets {
            if case .mesh = editorState.snapshot.objects[id]?.kind {
                cmds.append(.assignMaterial(objectID: id, slotIndex: 0, materialID: mat.id))
            }
        }
        _ = editorState.commit(.batch(commands: cmds, label: "Apply \(preset.rawValue)"))
    }

    private func purgeUnusedMaterialsUI() {
        let snap = editorState.snapshot
        var used = Set<MaterialID>()
        for obj in snap.objects.values {
            if case .mesh(let m) = obj.kind {
                for slot in m.materialSlots {
                    if let mid = slot { used.insert(mid) }
                }
            }
        }
        let cmds: [DocumentCommand] = snap.materials.values
            .filter { !used.contains($0.id) }
            .map { .deleteMaterial(materialID: $0.id) }
        guard !cmds.isEmpty else { return }
        _ = editorState.commit(.batch(commands: cmds, label: "Purge Unused Materials"))
    }

    private func applyOneClickHeroShotDirector() {
        editorState.frameVisibleScene()
        editorState.editorCamera.activeSceneCameraID = nil
        editorState.editorCamera.yaw = 0.48
        editorState.editorCamera.pitch = 0.28
        editorState.editorCamera.focalLengthMM = 35.0
        var env = editorState.snapshot.environment
        env.postProcess.toneMapper = .agx
        env.postProcess.ssaoEnabled = true
        env.postProcess.bloomEnabled = true
        env.postProcess.fxaaEnabled = true
        env.postProcess.colorLook = .kodak2383
        _ = editorState.commit(.updateEnvironment(env))
        editorState.reevaluateScene()
    }

    private func toggleLiveTurntableSpin() {
        turntableSpinActive.toggle()
        turntableSpinTask?.cancel()
        turntableSpinTask = nil
        guard turntableSpinActive else { return }
        editorState.editorCamera.activeSceneCameraID = nil
        turntableSpinTask = Task { @MainActor in
            while !Task.isCancelled && turntableSpinActive {
                editorState.editorCamera.yaw += 0.011
                editorState.reevaluateScene()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func toolButton(_ tool: StudioTool, help: String, action: (() -> Void)? = nil) -> some View {
        let isSelected = editorState.activeTool == tool
        return Button {
            editorState.activeTool = tool
            action?()
            editorState.reevaluateScene()
        } label: {
            Image(systemName: tool.systemImage)
                .frame(width: 18, height: 16)
        }
        .buttonStyle(.bordered)
        .tint(isSelected ? .accentColor : .secondary)
        .controlSize(.small)
        .help(help)
        .accessibilityLabel(tool.rawValue)
        .accessibilityIdentifier("macpoly.toolbar.tool.\(tool.rawValue.lowercased())")
    }

    private func snapTargetToggle(_ title: String, target: SnapTargetKind) -> some View {
        Toggle(title, isOn: Binding(
            get: { editorState.snapSettings.targets.contains(target) },
            set: { on in
                if on { editorState.snapSettings.targets.insert(target) }
                else { editorState.snapSettings.targets.remove(target) }
            }
        ))
    }

    // MARK: - Workspace Center & Trailing Surfaces

    @ViewBuilder
    private var centerWorkspaceSurface: some View {
        if editorState.workspace == .uvMaterials {
            HSplitView {
                UVCanvasView(editorState: editorState)
                    .frame(minWidth: 260)
                ViewportContainerView(editorState: editorState)
                    .frame(minWidth: 480, minHeight: 320)
            }
        } else {
            ViewportContainerView(editorState: editorState)
        }
    }

    @ViewBuilder
    private var trailingInspectorSurface: some View {
        switch editorState.workspace {
        case .sculpt:
            SculptPanelView(editorState: editorState)
        case .uvMaterials:
            MaterialEditorPanelView(editorState: editorState)
        case .render:
            RenderWorkspaceView(editorState: editorState, jobManager: jobManager)
        case .model, .animate:
            InspectorView(editorState: editorState)
        }
    }

    // MARK: - Repair, Migration & Recovery Banners (DOC-02 / DOC-04)

    @ViewBuilder
    private var bannersSection: some View {
        if editorState.requiresRepair {
            HStack(spacing: 8) {
                Image(systemName: "wrench.and.screwdriver.fill").foregroundStyle(.red)
                Text("Repair Mode: One or more image resources are missing or corrupt. Normal save and final rendering are blocked until relinked or replaced.")
                    .font(.caption.weight(.medium))
                Spacer()
                Button("Open Image Repair") {
                    editorState.setWorkspace(.uvMaterials)
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.red.opacity(0.14))
            .accessibilityIdentifier("macpoly.banner.repairMode")
            Divider()
        }

        if let migratedVer = editorState.wasMigratedFromVersion {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill").foregroundStyle(.blue)
                Text("Migrated in memory from v\(migratedVer) to v1.0. Original file is untouched.")
                    .font(.caption)
                Spacer()
                Button("Save Migrated Copy…") {
                    _ = editorState.onRequestSaveCopy?()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.blue.opacity(0.12))
            Divider()
        }

        if let recWarn = editorState.recoveryProtectionWarning {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.orange)
                Text(recWarn).font(.caption)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.orange.opacity(0.14))
            Divider()
        }
    }

    // MARK: - Opt-In Local Diagnostics Panel (ARCH-03)

    private var localDiagnosticsOverlay: some View {
        let evalStats = editorState.lastEvaluationStats
        let vpDiag = editorState.viewportDiagnostics
        let residentMB = Double(processResidentBytes()) / (1024.0 * 1024.0)
        let gpuMB = Double(vpDiag.cacheStats.totalResidentBytes) / (1024.0 * 1024.0)

        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Local Diagnostics (Opt-In)")
                    .font(.caption2.weight(.bold))
                Spacer()
                Button {
                    editorState.showDiagnosticsPanel = false
                    editorState.preferences.showDiagnosticsPanel = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
            }
            Text(String(format: "GPU: %@ (%dx%d @ %.0fx)", vpDiag.deviceName, vpDiag.drawableWidth, vpDiag.drawableHeight, vpDiag.backingScaleFactor))
            Text(String(format: "Frame: %.2f ms · Eval: %.2f ms", vpDiag.lastFrameDurationMs, evalStats.lastEvaluationMilliseconds))
            Text("Visible Triangles: \(evalStats.visibleTriangleCount) · Draw Calls: \(vpDiag.cacheStats.lastFrameDrawCalls)")
            Text("Eval Cache Hits/Misses: \(evalStats.meshCacheHits)/\(evalStats.meshEvaluations) · Display Hits: \(evalStats.displayCacheHits)")
            Text(String(format: "Memory: %.1f MiB RSS · GPU Cache: %.1f MiB", residentMB, gpuMB))
        }
        .font(.system(size: 10, design: .monospaced))
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.3), lineWidth: 0.75))
        .accessibilityIdentifier("macpoly.diagnostics.panel")
    }

    private func processResidentBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kerr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), intPtr, &count)
            }
        }
        return kerr == KERN_SUCCESS ? info.resident_size : 0
    }

    // MARK: - Bottom Status Strip (UI-01 / UI-04 / REND-03)

    private var statusStrip: some View {
        let errorCount = editorState.diagnostics.filter { $0.severity == .error }.count
        let warnCount = editorState.diagnostics.filter { $0.severity == .warning }.count

        return HStack(spacing: 12) {
            Text(editorState.selectionSummaryText)
                .font(.caption.monospacedDigit())
                .accessibilityIdentifier("macpoly.status.selection")

            Divider().frame(height: 12)

            Label("Gizmo: \(editorState.activeGizmoToolDisplayName)", systemImage: gizmoStatusIcon)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityLabel("Active Gizmo Tool: \(editorState.activeGizmoToolDisplayName)")
                .accessibilityIdentifier("macpoly.status.gizmoTool")

            if editorState.isTurntableActive {
                Label("Turntable", systemImage: "rotate.3d")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                    .accessibilityLabel("Turntable Active")
                    .accessibilityIdentifier("macpoly.status.turntableBadge")
            }

            if editorState.snapSettings.enabled {
                Label("Snap ON", systemImage: "magnet")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }

            if let banner = editorState.statusBannerMessage {
                Text(banner)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("macpoly.status.message")
            }

            Spacer()

            // V3.3 Live Scene Statistics HUD Pill
            sceneStatsBadge

            // Live Render Job Progress Indicator (REND-03)
            if let activeJob = jobManager.primaryActiveJob {
                HStack(spacing: 6) {
                    ProgressView(value: activeJob.fractionCompleted)
                        .frame(width: 70)
                        .controlSize(.small)
                    Text("Render \(activeJob.completedFrames)/\(activeJob.totalFrames)")
                        .font(.caption2.monospacedDigit())
                    Button("Cancel") {
                        jobManager.cancel(jobID: activeJob.id)
                    }
                    .controlSize(.mini)
                }
                .accessibilityIdentifier("macpoly.status.renderProgress")
            }

            // Subtle Live MCP Bridge Status Pill
            Button {
                (NSApp.delegate as? AppDelegate)?.openSettingsWindow(tab: .mcp)
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(mcpBridge.isListening ? Color.green : Color.secondary.opacity(0.45))
                        .frame(width: 6, height: 6)
                    if mcpBridge.isListening, let lastTool = mcpBridge.lastToolName {
                        Text("MCP · \(lastTool)")
                            .font(.caption2.monospaced())
                            .lineLimit(1)
                    } else {
                        Text(mcpBridge.isListening ? "MCP" : "MCP Off")
                            .font(.caption2.weight(.medium))
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    mcpBridge.isListening ? Color.green.opacity(0.12) : Color.secondary.opacity(0.10),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .help(mcpBridge.isListening
                ? "Live MCP Bridge active (\(mcpBridge.requestCount) requests) — click to open MCP Control settings"
                : "Live MCP Bridge inactive — click to open MCP Control settings")
            .accessibilityLabel(mcpBridge.isListening ? "MCP Bridge Listening" : "MCP Bridge Inactive")
            .accessibilityIdentifier("macpoly.status.mcpPill")

            // Clickable Diagnostics Badge (UI-04)
            Button {
                showingDiagnosticsPopover.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: errorCount > 0 ? "xmark.octagon.fill" : (warnCount > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"))
                        .foregroundStyle(errorCount > 0 ? .red : (warnCount > 0 ? .orange : .green))
                    Text("\(errorCount)E / \(warnCount)W")
                        .font(.caption2.monospacedDigit())
                }
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Diagnostics: \(errorCount) errors, \(warnCount) warnings")
            .accessibilityIdentifier("macpoly.status.diagnosticsBadge")
            .popover(isPresented: $showingDiagnosticsPopover) {
                diagnosticsPopoverContent
            }

            // Pane toggles
            HStack(spacing: 4) {
                Button {
                    editorState.showLeftSidebar.toggle()
                    editorState.preferences.showLeftSidebar = editorState.showLeftSidebar
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .buttonStyle(.borderless)
                .help("Toggle Scene Tree Sidebar")

                Button {
                    editorState.showTimeline.toggle()
                    editorState.preferences.showTimeline = editorState.showTimeline
                } label: {
                    Image(systemName: "timeline.selection")
                }
                .buttonStyle(.borderless)
                .help("Toggle Timeline Drawer")

                Button {
                    editorState.isNodeEditorOpen.toggle()
                } label: {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                }
                .buttonStyle(.borderless)
                .help("Toggle Procedural Node Graph Editor")

                Button {
                    editorState.showInspector.toggle()
                    editorState.preferences.showInspector = editorState.showInspector
                } label: {
                    Image(systemName: "sidebar.right")
                }
                .buttonStyle(.borderless)
                .help("Toggle Inspector Sidebar")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.status.strip")
    }

    private var diagnosticsPopoverContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Scene Diagnostics (\(editorState.diagnostics.count))")
                    .font(.headline)
                Spacer()
                Button("Copy Raw Diagnostics") {
                    editorState.copyRawDiagnosticsToPasteboard()
                }
                .controlSize(.small)
                .accessibilityIdentifier("macpoly.diagnostics.copyRaw")
            }

            Divider()

            if editorState.diagnostics.isEmpty {
                Text("No active errors or warnings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(editorState.diagnostics, id: \.id) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Image(systemName: item.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                        .foregroundStyle(item.severity == .error ? .red : .orange)
                                    Text(item.code).font(.caption.monospaced().weight(.semibold))
                                    Spacer()
                                    if item.targetEntity != nil {
                                        Button("Reveal") {
                                            editorState.revealDiagnostic(item)
                                            showingDiagnosticsPopover = false
                                        }
                                        .controlSize(.mini)
                                    }
                                }
                                Text(item.message).font(.caption)
                                if let action = item.suggestedAction {
                                    Text("Next action: \(action)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(6)
                            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
                .frame(maxHeight: 260)
            }
        }
        .padding(12)
        .frame(width: 420)
    }

    private var gizmoStatusIcon: String {
        switch editorState.activeGizmoTool {
        case .select: return "cursorarrow"
        case .translate: return "arrow.up.and.down.and.arrow.left.and.right"
        case .rotate: return "arrow.triangle.2.circlepath"
        case .scale: return "arrow.up.left.and.arrow.down.right"
        }
    }

    private func nodeDrawerResizeHandle(minHeight: CGFloat, maxHeight: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.6))
                .frame(height: 1)
            Capsule()
                .fill(Color.secondary.opacity(0.55))
                .frame(width: 38, height: 3)
        }
        .frame(height: 7)
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    if nodeDrawerDragBaseHeight == nil {
                        nodeDrawerDragBaseHeight = nodeDrawerHeight
                    }
                    let base = nodeDrawerDragBaseHeight ?? nodeDrawerHeight
                    nodeDrawerHeight = min(maxHeight, max(minHeight, base - value.translation.height))
                }
                .onEnded { _ in
                    nodeDrawerDragBaseHeight = nil
                }
        )
        .help("Drag to resize Node Graph Editor drawer")
        .accessibilityIdentifier("macpoly.nodeEditor.resizeHandle")
    }

    private var postFXPopover: some View {
        let env = editorState.snapshot.environment
        let pp = env.postProcess
        let atmo = env.atmosphere

        func updatePP(_ mutate: (inout PostProcessSettings) -> Void) {
            var nextEnv = editorState.snapshot.environment
            mutate(&nextEnv.postProcess)
            _ = editorState.commit(.updateEnvironment(nextEnv))
        }

        func updateAtmo(_ mutate: (inout AtmosphereSettings) -> Void) {
            var nextEnv = editorState.snapshot.environment
            mutate(&nextEnv.atmosphere)
            _ = editorState.commit(.updateEnvironment(nextEnv))
        }

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Viewport Post-FX", systemImage: "sparkles")
                    .font(.headline)
                Spacer()
                Button("Cinema") {
                    var nextEnv = editorState.snapshot.environment
                    nextEnv.postProcess = .studioCinema
                    _ = editorState.commit(.updateEnvironment(nextEnv))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                Button("Reset") {
                    var nextEnv = editorState.snapshot.environment
                    nextEnv.postProcess = PostProcessSettings()
                    _ = editorState.commit(.updateEnvironment(nextEnv))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            Divider()

            // V7.1 1-Click Cinema Studio Look Director (HDRI + AgX + Film LUT + Atmosphere)
            VStack(alignment: .leading, spacing: 5) {
                Label("1-Click Studio Look Director", systemImage: "film.stack")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], spacing: 4) {
                    Button("Sunset") { applyStudioLook("mediterraneanSunset") }.buttonStyle(.bordered).controlSize(.mini)
                    Button("Cyber Noir") { applyStudioLook("cyberNoir") }.buttonStyle(.bordered).controlSize(.mini)
                    Button("Nordic") { applyStudioLook("nordicForest") }.buttonStyle(.bordered).controlSize(.mini)
                    Button("Mars") { applyStudioLook("marsFrontier") }.buttonStyle(.bordered).controlSize(.mini)
                    Button("Palace") { applyStudioLook("palaceCandlelight") }.buttonStyle(.bordered).controlSize(.mini)
                    Button("Clean") { applyStudioLook("studioClean") }.buttonStyle(.bordered).controlSize(.mini)
                }
            }

            Divider()

            HStack {
                Text("View Transform").font(.caption.weight(.semibold))
                Spacer()
                Picker("", selection: Binding(
                    get: { pp.toneMapper },
                    set: { tm in updatePP { $0.toneMapper = tm } }
                )) {
                    Text("ACES").tag(ToneMapperMode.aces)
                    Text("AgX").tag(ToneMapperMode.agx)
                    Text("Neutral").tag(ToneMapperMode.neutral)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 165)
            }

            Toggle("Screen-Space Ambient Occlusion (SSAO)", isOn: Binding(
                get: { pp.ssaoEnabled },
                set: { v in updatePP { $0.ssaoEnabled = v } }
            ))
            .font(.caption)

            if pp.ssaoEnabled {
                HStack {
                    Text("Intensity").font(.caption2).frame(width: 62, alignment: .leading)
                    Slider(value: Binding(get: { pp.ssaoIntensity }, set: { v in updatePP { $0.ssaoIntensity = v } }), in: 0...1.8)
                    Text(String(format: "%.2f", pp.ssaoIntensity)).font(.caption2.monospacedDigit()).frame(width: 34, alignment: .trailing)
                }
                HStack {
                    Text("Radius (m)").font(.caption2).frame(width: 62, alignment: .leading)
                    Slider(value: Binding(get: { pp.ssaoRadius }, set: { v in updatePP { $0.ssaoRadius = v } }), in: 0.1...2.0)
                    Text(String(format: "%.2f", pp.ssaoRadius)).font(.caption2.monospacedDigit()).frame(width: 34, alignment: .trailing)
                }
            }

            Toggle("HDR Physically-Based Bloom", isOn: Binding(
                get: { pp.bloomEnabled },
                set: { v in updatePP { $0.bloomEnabled = v } }
            ))
            .font(.caption)

            if pp.bloomEnabled {
                HStack {
                    Text("Intensity").font(.caption2).frame(width: 62, alignment: .leading)
                    Slider(value: Binding(get: { pp.bloomIntensity }, set: { v in updatePP { $0.bloomIntensity = v } }), in: 0...1.5)
                    Text(String(format: "%.2f", pp.bloomIntensity)).font(.caption2.monospacedDigit()).frame(width: 34, alignment: .trailing)
                }
                HStack {
                    Text("Threshold").font(.caption2).frame(width: 62, alignment: .leading)
                    Slider(value: Binding(get: { pp.bloomThreshold }, set: { v in updatePP { $0.bloomThreshold = v } }), in: 0.2...4.0)
                    Text(String(format: "%.2f", pp.bloomThreshold)).font(.caption2.monospacedDigit()).frame(width: 34, alignment: .trailing)
                }
            }

            Toggle("FXAA 3.11 Edge Anti-Aliasing", isOn: Binding(
                get: { pp.fxaaEnabled },
                set: { v in updatePP { $0.fxaaEnabled = v } }
            ))
            .font(.caption)

            HStack {
                Text("Vignette").font(.caption2).frame(width: 62, alignment: .leading)
                Slider(value: Binding(get: { pp.vignetteIntensity }, set: { v in updatePP { $0.vignetteIntensity = v } }), in: 0...0.8)
                Text(String(format: "%.2f", pp.vignetteIntensity)).font(.caption2.monospacedDigit()).frame(width: 34, alignment: .trailing)
            }

            HStack {
                Text("Anamorphic").font(.caption2).frame(width: 62, alignment: .leading)
                Slider(value: Binding(get: { pp.anamorphicGlare }, set: { v in updatePP { $0.anamorphicGlare = v } }), in: 0...1.0)
                Text(String(format: "%.2f", pp.anamorphicGlare)).font(.caption2.monospacedDigit()).frame(width: 34, alignment: .trailing)
            }

            HStack {
                Text("Chromatic").font(.caption2).frame(width: 62, alignment: .leading)
                Slider(value: Binding(get: { pp.chromaticAberration }, set: { v in updatePP { $0.chromaticAberration = v } }), in: 0...1.0)
                Text(String(format: "%.2f", pp.chromaticAberration)).font(.caption2.monospacedDigit()).frame(width: 34, alignment: .trailing)
            }

            HStack {
                Text("Color Look").font(.caption2).frame(width: 62, alignment: .leading)
                Picker("Color Look", selection: Binding(
                    get: { pp.colorLook },
                    set: { v in updatePP { $0.colorLook = v } }
                )) {
                    ForEach(ColorGradeLook.allCases, id: \.self) { look in
                        Text(look.displayName).tag(look)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
            }

            HStack {
                Text("Film Grain").font(.caption2).frame(width: 62, alignment: .leading)
                Slider(value: Binding(get: { pp.filmGrain }, set: { v in updatePP { $0.filmGrain = v } }), in: 0...1.0)
                Text(String(format: "%.2f", pp.filmGrain)).font(.caption2.monospacedDigit()).frame(width: 34, alignment: .trailing)
            }

            HStack {
                Text("Exposure").font(.caption2).frame(width: 62, alignment: .leading)
                Slider(value: Binding(
                    get: { env.exposureStops },
                    set: { v in
                        var nextEnv = editorState.snapshot.environment
                        nextEnv.exposureStops = v
                        _ = editorState.commit(.updateEnvironment(nextEnv))
                    }
                ), in: -3...3)
                Text(String(format: "%+.1f EV", env.exposureStops)).font(.caption2.monospacedDigit()).frame(width: 44, alignment: .trailing)
            }

            Divider()

            HStack {
                Label("Atmosphere & Fog", systemImage: "cloud.fog")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Clear") {
                    updateAtmo { $0 = .clear }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            HStack(spacing: 4) {
                Button("Golden Mist") { updateAtmo { $0 = .goldenMist } }
                    .buttonStyle(.bordered).controlSize(.mini)
                Button("Blue Hour") { updateAtmo { $0 = .blueHourHaze } }
                    .buttonStyle(.bordered).controlSize(.mini)
                Button("Alpine") { updateAtmo { $0 = .alpineFog } }
                    .buttonStyle(.bordered).controlSize(.mini)
            }

            HStack {
                Text("Density").font(.caption2).frame(width: 62, alignment: .leading)
                Slider(value: Binding(get: { atmo.fogDensity }, set: { v in updateAtmo { $0.fogDensity = v } }), in: 0...0.25)
                Text(String(format: "%.3f", atmo.fogDensity)).font(.caption2.monospacedDigit()).frame(width: 40, alignment: .trailing)
            }

            if atmo.isActive {
                HStack {
                    Text("Falloff").font(.caption2).frame(width: 62, alignment: .leading)
                    Slider(value: Binding(get: { atmo.fogHeightFalloff }, set: { v in updateAtmo { $0.fogHeightFalloff = v } }), in: 0...1.5)
                    Text(String(format: "%.2f", atmo.fogHeightFalloff)).font(.caption2.monospacedDigit()).frame(width: 40, alignment: .trailing)
                }
                HStack {
                    Text("Start (m)").font(.caption2).frame(width: 62, alignment: .leading)
                    Slider(value: Binding(get: { atmo.fogStartDistance }, set: { v in updateAtmo { $0.fogStartDistance = v } }), in: 0...10.0)
                    Text(String(format: "%.1f", atmo.fogStartDistance)).font(.caption2.monospacedDigit()).frame(width: 40, alignment: .trailing)
                }
            }
        }
        .padding(12)
        .frame(width: 310)
    }

    private func applyStudioLook(_ look: String) {
        var env = editorState.snapshot.environment
        var pp = env.postProcess
        var atm = env.atmosphere
        pp.toneMapper = .agx
        pp.ssaoEnabled = true
        pp.bloomEnabled = true
        pp.fxaaEnabled = true
        switch look {
        case "mediterraneanSunset":
            env.preset = .sunset; env.exposureStops = -0.25; env.ambientIntensity = 0.36; env.hdriVisibleInBackground = true
            pp.colorLook = .goldenHour; pp.filmGrain = 0.10; pp.anamorphicGlare = 0.44; pp.chromaticAberration = 0.08; pp.vignetteIntensity = 0.22
            atm = AtmosphereSettings(fogDensity: 0.008, fogColor: SIMD3(0.86, 0.56, 0.34), fogHeightFalloff: 0.09, fogBaseHeight: 2.0, fogStartDistance: 12.0, fogMaxOpacity: 0.46)
        case "cyberNoir":
            env.preset = .cosmicNebula; env.exposureStops = -0.50; env.ambientIntensity = 0.08; env.hdriVisibleInBackground = true
            pp.colorLook = .cyberNoir; pp.filmGrain = 0.14; pp.anamorphicGlare = 0.52; pp.chromaticAberration = 0.14; pp.vignetteIntensity = 0.30
            atm = AtmosphereSettings(fogDensity: 0.014, fogColor: SIMD3(0.05, 0.09, 0.18), fogHeightFalloff: 0.10, fogBaseHeight: 1.8, fogStartDistance: 8.0, fogMaxOpacity: 0.58)
        case "nordicForest":
            env.preset = .emeraldForest; env.exposureStops = -0.28; env.ambientIntensity = 0.36; env.hdriVisibleInBackground = true
            pp.colorLook = .fujiVelvia; pp.filmGrain = 0.10; pp.anamorphicGlare = 0.34; pp.chromaticAberration = 0.08; pp.vignetteIntensity = 0.22
            atm = AtmosphereSettings(fogDensity: 0.010, fogColor: SIMD3(0.30, 0.42, 0.38), fogHeightFalloff: 0.09, fogBaseHeight: 2.2, fogStartDistance: 12.0, fogMaxOpacity: 0.48)
        case "marsFrontier":
            env.preset = .marsDustSky; env.exposureStops = -0.45; env.ambientIntensity = 0.30; env.hdriVisibleInBackground = true
            pp.colorLook = .kodak2383; pp.filmGrain = 0.12; pp.anamorphicGlare = 0.38; pp.chromaticAberration = 0.10; pp.vignetteIntensity = 0.26
            atm = AtmosphereSettings(fogDensity: 0.011, fogColor: SIMD3(0.58, 0.24, 0.11), fogHeightFalloff: 0.08, fogBaseHeight: 2.4, fogStartDistance: 9.5, fogMaxOpacity: 0.54)
        case "palaceCandlelight":
            env.preset = .studio; env.exposureStops = -0.22; env.ambientIntensity = 0.10; env.hdriVisibleInBackground = false
            pp.colorLook = .kodak2383; pp.filmGrain = 0.12; pp.anamorphicGlare = 0.48; pp.chromaticAberration = 0.10; pp.vignetteIntensity = 0.28
            atm = AtmosphereSettings()
        default:
            env.preset = .studio; env.exposureStops = 0.0; env.ambientIntensity = 0.45; env.hdriVisibleInBackground = false
            pp.toneMapper = .neutral; pp.colorLook = .neutral; pp.filmGrain = 0.0; pp.anamorphicGlare = 0.0; pp.chromaticAberration = 0.0; pp.vignetteIntensity = 0.12
            atm = AtmosphereSettings()
        }
        env.postProcess = pp
        env.atmosphere = atm
        _ = editorState.commit(.updateEnvironment(env))
    }

    private func exportCameraStoryboardJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(editorState.snapshot.name)_Cameras.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snap = editorState.snapshot
        let activeID = snap.renderSettings.activeCameraID
        var camArr: [[String: Any]] = []
        for obj in snap.objects.values.sorted(by: { $0.name < $1.name }) {
            guard case .camera(let cam) = obj.kind else { continue }
            let pos = obj.transform.translation
            let q = obj.transform.rotation.xyzw
            var proj = "perspective"
            var fl = 36.0
            if case .perspective(let f) = cam.projection { fl = f }
            else if case .orthographic = cam.projection { proj = "orthographic"; fl = 0.0 }
            camArr.append([
                "objectID": obj.id.uuidString,
                "name": obj.name,
                "isActive": obj.id == activeID,
                "translation": [pos.x, pos.y, pos.z],
                "rotationXYZW": [q.x, q.y, q.z, q.w],
                "projection": proj,
                "focalLengthMM": fl,
                "nearClip": cam.nearClip,
                "farClip": cam.farClip
            ])
        }
        let manifest: [String: Any] = ["sceneName": snap.name, "cameraCount": camArr.count, "cameras": camArr]
        if let data = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private var sceneStatsBadge: some View {
        let snap = editorState.snapshot
        let totalFaces = snap.objects.values.reduce(0) { acc, obj in
            guard obj.viewportVisible, case .mesh(let m) = obj.kind,
                  let mesh = snap.meshes[m.meshID] else { return acc }
            return acc + mesh.faceCount
        }
        return Text("\(snap.objects.count) objs · \(totalFaces) faces · \(snap.materials.count) mats")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.secondary.opacity(0.08), in: Capsule())
            .help("Live Scene Statistics (Objects · Visible Faces · Materials)")
            .accessibilityIdentifier("macpoly.status.sceneStats")
    }
}
