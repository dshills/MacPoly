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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var colors: StudioColors { editorState.preferences.appearance.palette(scheme: colorScheme) }

    @Bindable var editorState: DocumentEditorState
    @Bindable var jobManager: RenderJobManager
    @Bindable var mcpBridge: LiveMCPBridgeCoordinator
    @State private var hideRenderControls = false
    @State private var showingDiagnosticsPopover: Bool = false
    @State private var revealAfterInfo = false
    @State private var showingAssetLibraryPopover: Bool = false
    @State private var showingPostFXPopover: Bool = false
    @State private var showingLensPopover: Bool = false
    @State private var showingSkyPopover: Bool = false
    @State private var showingQuickMatPopover: Bool = false
    @State private var showingBeautySnapPopover: Bool = false
    @State private var showingPrecisionPopover: Bool = false
    @State private var showingProportionalPopover: Bool = false
    @State private var showingEditOpsPopover: Bool = false
    @State private var showingQuickAddPopover: Bool = false
    @State private var showingRenderCompareSheet: Bool = false
    @State private var quickAddSearch: String = ""
    @State private var beautySnapSamples: Int = 64
    @State private var beautySnapResPreset: Int = 1 // 0=1280x720, 1=1920x1080, 2=3840x2160 4K UHD
    @State private var beautySnapStatus: String? = nil
    @State private var beautySnapBusy: Bool = false
    @State private var turntableSpinActive: Bool = false
    @State private var turntableSpinTask: Task<Void, Never>? = nil
    @State private var showingSavedViews = false
    @State private var quickViewError: String?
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
            topToolbar

            // Repair / Migration / Recovery Banners (DOC-02 / DOC-04)
            bannersSection

            if editorState.workspace == .render {
                renderStudio
            } else {
                editingWorkspace
                statusStrip
            }
        }
        .frame(minWidth: 1024, minHeight: 700)
        .background(colors.window)
        .environment(\.studioColors, colors)
        .tint(editorState.preferences.appearance.controlTint(scheme: colorScheme))
        // Scope the studio identifier to the container so it cannot mask its controls.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.studio.root")
        .sheet(isPresented: $editorState.isCommandPalettePresented) {
            CommandPaletteView(editorState: editorState)
        }
        .sheet(item: $editorState.deletionReview) { review in
            ObjectDeletionSheet(editor: editorState, review: review)
        }
        .sheet(item: $editorState.collectionMove) { target in
            CollectionMoveSheet(editor: editorState, move: target)
        }
        .sheet(item: $editorState.arrangeSelection) { target in
            ArrangeObjectsSheet(editor: editorState, target: target)
        }
        .sheet(item: $editorState.renameSelection) { target in
            BatchRenameSheet(editor: editorState, target: target)
        }
        .sheet(item: $editorState.vertexPathRequest) { request in
            VertexPathSheet(editor: editorState, request: request)
        }
        .sheet(item: $editorState.faceMergeRequest) { mode in
            FaceMergeSheet(editor: editorState, mode: mode)
        }
        .sheet(isPresented: $editorState.showInfoReports, onDismiss: {
            if revealAfterInfo {
                revealAfterInfo = false
                showingDiagnosticsPopover = true
            }
        }) {
            InfoReportsView(editor: editorState) { revealAfterInfo = true }
        }
        .sheet(isPresented: $editorState.isShortcutOverlayPresented) {
            ShortcutOverlayView(preferences: editorState.preferences)
        }
        .sheet(isPresented: $editorState.showProjectSettings) {
            ProjectSettingsView(editor: editorState)
        }
        .sheet(isPresented: $editorState.showImageLinks) {
            ImageLinksSheet(editor: editorState)
        }
        .sheet(isPresented: $showingRenderCompareSheet) {
            RenderCompareSheetView(editorState: editorState)
        }
    }

    private var editingWorkspace: some View {
        // Main Workspace Area with strict center viewport protection >= 480 x 320 pt (UI-01)
        GeometryReader { geo in
            let uv = editorState.workspace == .uvMaterials
            let reserved = editorState.workspaceSplit.reservation(width: geo.size.width, height: geo.size.height,
                                                                  uv: uv, viewportOnly: editorState.viewportOnly)
            let totalW = geo.size.width - reserved.right
            let totalH = geo.size.height - reserved.below
            let minCenterW: CGFloat = uv ? 741 : 480
            let minCenterH: CGFloat = 320
            let desiredLeftW: CGFloat = CGFloat(editorState.preferences.leftSidebarWidth)
            let desiredRightW: CGFloat = CGFloat(editorState.preferences.inspectorWidth)
            let desiredTimelineH: CGFloat = CGFloat(editorState.preferences.timelineHeight)

            // Auto-hide secondary panes before shrinking center below 480x320 (UI-01)
            let allowRight = !editorState.viewportOnly && editorState.showInspector && (totalW - desiredRightW - 1 >= minCenterW)
            let rightW: CGFloat = allowRight ? desiredRightW : 0
            let allowLeft = !editorState.viewportOnly && editorState.showLeftSidebar && (totalW - rightW - desiredLeftW - (allowRight ? 2 : 1) >= minCenterW)
            let leftW: CGFloat = allowLeft ? desiredLeftW : 0

            let wantTimeline = !editorState.viewportOnly && (editorState.showTimeline || editorState.workspace == .animate)
            let wantNodeEditor = !editorState.viewportOnly && editorState.isNodeEditorOpen
            let availableBottomH = max(0, totalH - minCenterH - (wantNodeEditor ? 7 : 0) - (wantTimeline ? 1 : 0))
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
                        Rectangle()
                            .fill(Color.primary.opacity(0.08))
                            .frame(width: 1)
                    }

                    // Hero 3D Viewport Surface with Floating Apple Liquid Glass Tool Rail & Director Dock!
                    ZStack {
                        centerWorkspaceSurface
                            .frame(minWidth: minCenterW, minHeight: minCenterH)

                        // Left Floating Vertical Tool Rail
                        if !editorState.viewportOnly {
                            HStack {
                                ViewThatFits(in: .vertical) {
                                    floatingLeftToolRail.fixedSize()
                                    ScrollView(.vertical) {
                                        floatingLeftToolRail
                                    }
                                    .frame(width: 46)
                                }
                                .padding(.vertical, 8)
                                .padding(.leading, 10)
                                Spacer()
                            }
                            .allowsHitTesting(true)
                        }

                        VStack(spacing: 8) {
                            Spacer(minLength: 0)
                            if editorState.showDiagnosticsPanel {
                                localDiagnosticsOverlay
                                    .frame(maxWidth: 390)
                            }
                            ViewThatFits(in: .horizontal) {
                                floatingStudioDirectorDock(compact: false).fixedSize()
                                floatingStudioDirectorDock(compact: true).fixedSize()
                            }
                        }
                        .padding(.horizontal, editorState.viewportOnly ? 12 : 60)
                        .padding(.bottom, 10)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if allowRight {
                        Rectangle()
                            .fill(Color.primary.opacity(0.08))
                            .frame(width: 1)
                        trailingInspectorSurface
                            .frame(width: rightW)
                    }
                    if reserved.right > 0 {
                        WorkspaceArea(editor: editorState, edge: .right, size: reserved.right,
                                      available: geo.size.width - minCenterW)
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
                    Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
                    TimelineWorkspaceView(editorState: editorState)
                        .frame(height: timelineH)
                }
                if reserved.below > 0 {
                    WorkspaceArea(editor: editorState, edge: .below, size: reserved.below,
                                  available: geo.size.height - minCenterH)
                }
            }
        }
    }

    // Keep the modeling layout and camera independent of the shot preview.
    private var renderStudio: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ViewportContainerView(editorState: editorState)
                HStack(spacing: 12) {
                    Label(editorState.currentPacket?.activeCamera.name ?? "Preview", systemImage: "video")
                        .lineLimit(1)
                    Spacer()
                    if editorState.renderPreviewShading == .pathTraced {
                        Text("\(editorState.pathTraceSampleCount) spp")
                    }
                    Text("Frame \(editorState.currentFrame)")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .frame(height: 28)
            }
            if !hideRenderControls {
                Divider()
                RenderWorkspaceView(editorState: editorState, jobManager: jobManager)
                    .frame(width: min(400, max(320, editorState.preferences.inspectorWidth)))
            }
        }
    }

    // MARK: - Studio commands

    @ViewBuilder
    private var topToolbar: some View {
        if editorState.workspace == .render {
            ZStack {
                workspacePicker
                HStack {
                    Spacer()
                    Button(hideRenderControls ? "Show Controls" : "Hide Controls", systemImage: "sidebar.right") {
                        hideRenderControls.toggle()
                    }
                    .controlSize(.small)
                    .accessibilityIdentifier("macpoly.render.toggleControls")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: AppleStudioMetrics.headerHeight)
            .background(colors.window)
            .overlay(alignment: .bottom) { Divider() }
        } else {
            editingToolbar
        }
    }

    private var editingToolbar: some View {
        // Keep command groups in the same layout pass as the workspace buttons.
        // Overlaid toolbars could intercept clicks on the outer workspace labels.
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                StudioDockIconButton(
                    systemImage: "sidebar.left",
                    label: "Toggle Scene Outliner",
                    isActive: editorState.showLeftSidebar && !editorState.viewportOnly,
                    size: 28
                ) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        editorState.showLeftSidebar.toggle()
                        editorState.preferences.showLeftSidebar = editorState.showLeftSidebar
                    }
                }

                StudioDirectorPillButton(
                    "Library",
                    systemImage: "square.grid.2x2.fill",
                    isActive: showingAssetLibraryPopover
                ) {
                    showingAssetLibraryPopover.toggle()
                }
                .help("Browse assets, generators and materials")
                .accessibilityLabel("Asset & Material Library")
                .accessibilityIdentifier("macpoly.toolbar.assetLibraryButton")
                .popover(isPresented: $showingAssetLibraryPopover) {
                    AssetLibraryView(editorState: editorState, isPresented: $showingAssetLibraryPopover)
                }

                StudioDirectorPillButton(
                    "Add",
                    systemImage: "plus.circle.fill",
                    isActive: showingQuickAddPopover,
                    tint: .accentColor
                ) {
                    showingQuickAddPopover.toggle()
                }
                .help("Add a primitive, light, camera or landmark")
                .accessibilityLabel("Quick Add Object")
                .accessibilityIdentifier("macpoly.toolbar.quickAddButton")
                .popover(isPresented: $showingQuickAddPopover, arrowEdge: .bottom) {
                    quickAddStudioPopover
                }

                StudioDirectorPillButton("Views", systemImage: "bookmark", isActive: showingSavedViews) {
                    showingSavedViews.toggle()
                }
                .help("Save and recall editor views for this document")
                .accessibilityLabel("Saved Views")
                .accessibilityIdentifier("macpoly.toolbar.savedViews")
                .popover(isPresented: $showingSavedViews, arrowEdge: .bottom) {
                    SavedViewsPopover(editor: editorState, recall: recallSavedView)
                        .id(editorState.snapshot.documentID)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            workspacePicker

            HStack(spacing: 5) {
                HStack(spacing: 2) {
                    shadingIconButton(.wireframe, icon: "circle.grid.cross", help: "Wireframe Shading")
                    shadingIconButton(.solid, icon: "cube.fill", help: "Solid Clay Shading")
                    shadingIconButton(.materialPreview, icon: "circle.lefthalf.filled", help: "Material Preview (HDRI)")
                    shadingIconButton(.sceneLit, icon: "sun.max.fill", help: "Scene Lit Preview")
                    shadingIconButton(.pathTraced, icon: "rays", help: "Hardware Metal Path Traced")
                }
                .padding(3)
                .background(Color.primary.opacity(0.06), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Viewport Shading Mode")
                .accessibilityIdentifier("macpoly.toolbar.shadingPicker")

                StudioDirectorPillButton(
                    "Snap",
                    systemImage: "camera.shutter.button.fill",
                    tint: colors.accent,
                    prominent: true
                ) {
                    showingBeautySnapPopover.toggle()
                }
                .disabled(!editorState.isMetalAvailable || editorState.requiresRepair)
                .help("1-Click Path-Traced Beauty Shot, 360° MP4 & 5-Format Master Publisher")
                .accessibilityLabel("Quick Path-Traced Beauty Shot")
                .accessibilityIdentifier("macpoly.toolbar.beautySnapButton")
                .popover(isPresented: $showingBeautySnapPopover) {
                    beautySnapPopover
                }

                StudioDockIconButton(
                    systemImage: "sidebar.right",
                    label: "Toggle Inspector",
                    isActive: editorState.showInspector && !editorState.viewportOnly,
                    size: 28
                ) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        editorState.showInspector.toggle()
                        editorState.preferences.showInspector = editorState.showInspector
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .frame(height: AppleStudioMetrics.headerHeight)
        .background(colors.window)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Toolbar")
        .accessibilityIdentifier("macpoly.toolbar")
    }

    private var workspacePicker: some View {
        HStack(spacing: 2) {
            ForEach(WorkspaceKind.allCases, id: \.self) { ws in
                let isSelected = editorState.workspace == ws
                Button {
                    withAnimation(reduceMotion || editorState.preferences.effectiveReduceMotion ? nil :
                                  .easeOut(duration: 0.16)) {
                        editorState.setWorkspace(ws)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: workspaceIcon(ws))
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        Text(ws.displayName)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? colors.accent : Color.primary.opacity(0.86))
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background(isSelected ? colors.accent.opacity(0.15) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(ws.displayName)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("macpoly.workspace.\(workspaceIdentifierKey(ws))")
            }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Workspace Switcher")
        .accessibilityIdentifier("macpoly.toolbar.workspacePicker")
    }

    private func workspaceIcon(_ ws: WorkspaceKind) -> String {
        switch ws {
        case .model: return "cube.transparent"
        case .sculpt: return "hand.draw"
        case .uvMaterials: return "paintpalette"
        case .animate: return "timeline.selection"
        case .render: return "photo.artframe"
        }
    }

    private func workspaceIdentifierKey(_ ws: WorkspaceKind) -> String {
        switch ws {
        case .model: return "model"
        case .sculpt: return "sculpt"
        case .uvMaterials: return "uvMaterials"
        case .animate: return "animate"
        case .render: return "render"
        }
    }

    private func shadingIconButton(_ mode: ShadingMode, icon: String, help: String) -> some View {
        let isSelected = editorState.shadingMode == mode
        return Button {
            editorState.shadingMode = mode
            editorState.reevaluateScene()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? colors.accent : Color.primary.opacity(0.75))
                .frame(width: 26, height: 24)
                .background(
                    Capsule()
                        .fill(isSelected ? AnyShapeStyle(colors.accent.opacity(0.17)) : AnyShapeStyle(Color.clear))
                )
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Floating Left Liquid Glass Tool Rail (Reality Composer Pro / Freeform style!)

    private var floatingLeftToolRail: some View {
        VStack(spacing: 4) {
            // Interaction Modes (Object / Edit / Sculpt)
            StudioDockIconButton(
                systemImage: "cube",
                label: "Object Mode",
                isActive: editorState.selection.mode == .object
            ) {
                editorState.setInteractionMode(.object)
            }
            StudioDockIconButton(
                systemImage: "square.dashed",
                label: "Edit Mesh Mode",
                isActive: editorState.selection.mode == .edit
            ) {
                editorState.setInteractionMode(.edit)
            }
            StudioDockIconButton(
                systemImage: "hand.draw",
                label: "Sculpt Mode",
                isActive: editorState.selection.mode == .sculpt
            ) {
                editorState.setInteractionMode(.sculpt)
            }

            StudioHairlineDivider(vertical: false, length: 20)
                .padding(.vertical, 2)

            // 3D Gizmo Tools
            StudioDockIconButton(
                systemImage: "cursorarrow",
                label: "Select Tool",
                isActive: editorState.activeGizmoTool == .select
            ) {
                editorState.setActiveGizmoTool(.select)
            }
            StudioDockIconButton(
                systemImage: "arrow.up.and.down.and.arrow.left.and.right",
                label: "Move Gizmo (W)",
                isActive: editorState.activeGizmoTool == .translate
            ) {
                editorState.setActiveGizmoTool(.translate)
            }
            StudioDockIconButton(
                systemImage: "arrow.triangle.2.circlepath",
                label: "Rotate Gizmo (E)",
                isActive: editorState.activeGizmoTool == .rotate
            ) {
                editorState.setActiveGizmoTool(.rotate)
            }
            StudioDockIconButton(
                systemImage: "arrow.up.left.and.arrow.down.right",
                label: "Scale Gizmo (R)",
                isActive: editorState.activeGizmoTool == .scale
            ) {
                editorState.setActiveGizmoTool(.scale)
            }

            // Contextual Edit-Mode Component Domain & Modeling Actions
            if editorState.selection.mode == .edit {
                StudioHairlineDivider(vertical: false, length: 20)
                    .padding(.vertical, 2)

                StudioDockIconButton(
                    systemImage: "circle.fill",
                    label: "Vertex Domain (1)",
                    isActive: editorState.selection.domain == .vertex,
                    tint: .orange
                ) {
                    editorState.setComponentDomain(.vertex)
                }
                StudioDockIconButton(
                    systemImage: "line.diagonal",
                    label: "Edge Domain (2)",
                    isActive: editorState.selection.domain == .edge,
                    tint: .orange
                ) {
                    editorState.setComponentDomain(.edge)
                }
                StudioDockIconButton(
                    systemImage: "square.fill",
                    label: "Face Domain (3)",
                    isActive: editorState.selection.domain == .face,
                    tint: .orange
                ) {
                    editorState.setComponentDomain(.face)
                }

                StudioHairlineDivider(vertical: false, length: 20)
                    .padding(.vertical, 2)

                StudioDockIconButton(systemImage: StudioTool.extrude.systemImage, label: "Extrude (E)") {
                    editorState.activeTool = .extrude; editorState.beginExtrudePreview()
                }
                StudioDockIconButton(systemImage: StudioTool.inset.systemImage, label: "Inset (I)") {
                    editorState.activeTool = .inset; editorState.beginInsetPreview()
                }
                StudioDockIconButton(systemImage: StudioTool.bevel.systemImage, label: "Bevel (⌘B)") {
                    editorState.activeTool = .bevel; editorState.beginBevelPreview()
                }
                StudioDockIconButton(systemImage: StudioTool.loopCut.systemImage, label: "Loop Cut (⌘R)") {
                    editorState.activeTool = .loopCut; editorState.beginLoopCutPreview()
                }

                StudioHairlineDivider(vertical: false, length: 20)
                    .padding(.vertical, 2)

                // V9.1 Proportional Editing (O) + Falloff & Radius Popover
                StudioDockIconButton(
                    systemImage: editorState.proportionalEditingEnabled ? "circle.circle.fill" : "circle.circle",
                    label: "Proportional Editing (O)",
                    isActive: editorState.proportionalEditingEnabled || showingProportionalPopover,
                    tint: .orange
                ) {
                    showingProportionalPopover.toggle()
                }
                .popover(isPresented: $showingProportionalPopover, arrowEdge: .trailing) {
                    proportionalEditingPopover
                }

                // V9.1 Advanced Edit-Mode Operations Popover (Poke, Shrink/Fatten, Smooth, To Sphere, Subdivide, Symmetrize, Spin)
                StudioDockIconButton(
                    systemImage: "wand.and.stars",
                    label: "Mesh Edit Operations (Poke, Smooth, To Sphere, Symmetrize, Spin)",
                    isActive: showingEditOpsPopover,
                    tint: .orange
                ) {
                    showingEditOpsPopover.toggle()
                }
                .popover(isPresented: $showingEditOpsPopover, arrowEdge: .trailing) {
                    editOperationsPopover
                }
            }

            StudioHairlineDivider(vertical: false, length: 20)
                .padding(.vertical, 2)

            // Precision (Snapping + Space + Pivot Popover)
            StudioDockIconButton(
                systemImage: "magnet",
                label: "Snapping, Orientation & Pivot",
                isActive: editorState.snapSettings.enabled || showingPrecisionPopover
            ) {
                showingPrecisionPopover.toggle()
            }
            .popover(isPresented: $showingPrecisionPopover, arrowEdge: .trailing) {
                precisionToolsPopover
            }

            StudioDockIconButton(
                systemImage: "square.on.square.dashed",
                label: "Toggle X-Ray Selection (⌥Z)",
                isActive: editorState.xRayEnabled
            ) {
                editorState.xRayEnabled.toggle()
                editorState.reevaluateScene()
            }

            StudioDockIconButton(
                systemImage: "square.grid.3x3",
                label: "Toggle Wireframe-on-Shaded Overlay",
                isActive: editorState.overlayOptions.showWireframeOverlay
            ) {
                editorState.overlayOptions.showWireframeOverlay.toggle()
            }
        }
        .padding(5)
        .studioGlassPanel(cornerRadius: 14)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.toolbar.gizmoPicker")
    }

    // MARK: - V9.1 Proportional Editing & Advanced Edit-Mode Operations Popovers

    private var proportionalEditingPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Proportional Editing", systemImage: "circle.circle.fill")
                    .font(.headline)
                Spacer()
                Toggle("Enable", isOn: $editorState.proportionalEditingEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
            }
            Text("Soft-selection falloff when moving, rotating, or scaling components (Shortcut: O, adjust radius: [ / ]).")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                Text("Falloff Curve").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Picker("Falloff", selection: $editorState.proportionalFalloff) {
                    ForEach(FalloffMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Influence Radius").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.2f m", editorState.proportionalRadius))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.primary)
                }
                Slider(value: $editorState.proportionalRadius, in: 0.05...5.0)
            }
        }
        .padding(14)
        .frame(width: 270)
    }

    private var editOperationsPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Mesh Edit Operations", systemImage: "wand.and.stars")
                .font(.headline)

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Button {
                        editorState.pokeSelectedFaces(offset: 0.0)
                        showingEditOpsPopover = false
                    } label: {
                        Label("Poke Faces", systemImage: "star.fill").frame(maxWidth: .infinity)
                    }
                    Button {
                        editorState.pokeSelectedFaces(offset: 0.25)
                        showingEditOpsPopover = false
                    } label: {
                        Label("Spike Poke", systemImage: "pyramid.fill").frame(maxWidth: .infinity)
                    }
                }
                HStack(spacing: 6) {
                    Button {
                        editorState.shrinkFattenSelectedVertices(distance: 0.08)
                        showingEditOpsPopover = false
                    } label: {
                        Label("Fatten +", systemImage: "arrow.up.left.and.arrow.down.right").frame(maxWidth: .infinity)
                    }
                    Button {
                        editorState.shrinkFattenSelectedVertices(distance: -0.08)
                        showingEditOpsPopover = false
                    } label: {
                        Label("Shrink −", systemImage: "arrow.down.right.and.arrow.up.left").frame(maxWidth: .infinity)
                    }
                }
                HStack(spacing: 6) {
                    Button {
                        editorState.smoothSelectedVertices(factor: 0.5, iterations: 4)
                        showingEditOpsPopover = false
                    } label: {
                        Label("Smooth Verts", systemImage: "aqi.medium").frame(maxWidth: .infinity)
                    }
                    Button {
                        editorState.toSphereSelectedVertices(factor: 1.0)
                        showingEditOpsPopover = false
                    } label: {
                        Label("To Sphere", systemImage: "globe").frame(maxWidth: .infinity)
                    }
                }
                HStack(spacing: 6) {
                    Button {
                        editorState.subdivideSelectedFaces(cuts: 1)
                        showingEditOpsPopover = false
                    } label: {
                        Label("Subdivide ×2", systemImage: "square.grid.2x2").frame(maxWidth: .infinity)
                    }
                    Button {
                        editorState.subdivideSelectedFaces(cuts: 2)
                        showingEditOpsPopover = false
                    } label: {
                        Label("Subdivide ×3", systemImage: "square.grid.3x3").frame(maxWidth: .infinity)
                    }
                }
                Divider()
                HStack(spacing: 6) {
                    Button {
                        editorState.symmetrizeActiveMesh(axis: .x, positiveToNegative: true)
                        showingEditOpsPopover = false
                    } label: {
                        Label("Sym +X→−X", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right").frame(maxWidth: .infinity)
                    }
                    Button {
                        editorState.symmetrizeActiveMesh(axis: .x, positiveToNegative: false)
                        showingEditOpsPopover = false
                    } label: {
                        Label("Sym −X→+X", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right").frame(maxWidth: .infinity)
                    }
                }
                Button {
                    editorState.spinSelectedFaces(axis: .y, angleDegrees: 360.0, steps: 8)
                    showingEditOpsPopover = false
                } label: {
                    Label("Spin 360° (8 Steps around Y)", systemImage: "arrow.trianglehead.2.clockwise.rotate.90").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 280)
    }

    private var precisionToolsPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Precision & Snapping", systemImage: "magnet")
                    .font(.headline)
                Spacer()
                Toggle("Snap", isOn: $editorState.snapSettings.enabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("Orientation Space").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Picker("Space", selection: $editorState.transformSpace) {
                    Text("World").tag(TransformSpace.world)
                    Text("Local").tag(TransformSpace.local)
                    Text("Custom").tag(TransformSpace.custom).disabled(!editorState.hasCustomOrientation)
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                if editorState.selection.mode == .edit && editorState.selection.domain == .face {
                    Button("Use Active Face Orientation") { editorState.captureOrientation() }
                        .disabled(editorState.selection.selectedFaceIDs.isEmpty || editorState.hasActivePreview)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Transform Pivot").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Picker("Pivot", selection: $editorState.pivotMode) {
                    Text("Median").tag(PivotMode.median)
                    Text("Origins").tag(PivotMode.individualOrigins)
                    Text("3D Cursor").tag(PivotMode.cursor3D)
                    Text("Active").tag(PivotMode.activeElement)
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
            }
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                Text("Snap Targets").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                snapTargetToggle("Grid (0.1 m)", target: .grid)
                snapTargetToggle("Vertex", target: .vertex)
                snapTargetToggle("Edge Midpoint", target: .edgeMidpoint)
                snapTargetToggle("Face Surface", target: .faceSurface)
                Picker("Target", selection: $editorState.snapSettings.targetObjectID) {
                    Text("Visible Meshes").tag(ObjectID?.none)
                    ForEach(editorState.snapshot.objectOrder, id: \.self) { id in
                        if let object = editorState.snapshot.objects[id], object.kind.meshData != nil,
                           !editorState.selection.selectedObjectIDs.contains(id),
                           editorState.snapshot.effectiveViewportVisible(objectID: id) {
                            Text(object.name).tag(Optional(id))
                        }
                    }
                }
                .accessibilityIdentifier("macpoly.snap.target")
                if editorState.snapSettings.targets.contains(.faceSurface) {
                    HStack {
                        Text("Offset (m)")
                        TextField("Offset", value: Binding(
                            get: { editorState.snapSettings.surfaceOffsetMeters ?? 0 },
                            set: { if $0.isFinite { editorState.snapSettings.surfaceOffsetMeters = $0 } }
                        ), format: .number)
                        .accessibilityIdentifier("macpoly.snap.offset")
                    }
                    if editorState.selection.mode == .object {
                        Toggle("Align to Surface Normal", isOn: $editorState.snapSettings.alignToSurfaceNormal)
                    }
                }
            }
            .font(.caption)
        }
        .padding(14)
        .frame(width: 240)
    }

    // MARK: - Floating Bottom-Center Liquid Glass Studio Director Dock!

    private func floatingStudioDirectorDock(compact: Bool) -> some View {
        HStack(spacing: 3) {
            StudioDirectorPillButton(
                compact ? "" : "Sky",
                systemImage: "sun.horizon.fill",
                isActive: showingSkyPopover || editorState.snapshot.environment.hdriVisibleInBackground,
                tint: .cyan
            ) {
                showingSkyPopover.toggle()
            }
            .help("18 Procedural HDRI Domes, Exposure, Auto-Light & Master Light Scaler")
            .accessibilityLabel("Sky and lighting")
            .accessibilityIdentifier("macpoly.toolbar.skyQuickButton")
            .popover(isPresented: $showingSkyPopover, arrowEdge: .top) {
                skyQuickPopover
            }

            StudioDirectorPillButton(
                compact ? "" : "Materials",
                systemImage: "paintpalette.fill",
                isActive: showingQuickMatPopover,
                tint: .purple
            ) {
                showingQuickMatPopover.toggle()
            }
            .help("1-Click Quick PBR 2.0 Shaders (62 Built-In 3D Metal Shaders) & Purge Unused")
            .accessibilityLabel("Materials")
            .accessibilityIdentifier("macpoly.toolbar.quickMatButton")
            .popover(isPresented: $showingQuickMatPopover, arrowEdge: .top) {
                quickMaterialSwatchPopover
            }

            StudioDirectorPillButton(
                compact ? "" : "Look & FX",
                systemImage: "sparkles",
                isActive: showingPostFXPopover || editorState.snapshot.environment.postProcess.isActive || editorState.snapshot.environment.atmosphere.isActive,
                tint: .indigo
            ) {
                showingPostFXPopover.toggle()
            }
            .help("Studio Look Director, 8 Film LUTs, AgX, Anamorphic Glare & Height Fog")
            .accessibilityLabel("Look and effects")
            .accessibilityIdentifier("macpoly.toolbar.postFXButton")
            .popover(isPresented: $showingPostFXPopover, arrowEdge: .top) {
                postFXPopover
            }

            StudioDirectorPillButton(
                compact ? "" : "\(Int(editorState.editorCamera.focalLengthMM.rounded()))mm",
                systemImage: "camera.aperture",
                isActive: showingLensPopover || turntableSpinActive,
                tint: .teal
            ) {
                showingLensPopover.toggle()
            }
            .help("Camera lens, saved quick views, hero shot and turntable")
            .accessibilityLabel("Camera lens and bookmarks")
            .accessibilityIdentifier("macpoly.toolbar.lensRigButton")
            .popover(isPresented: $showingLensPopover, arrowEdge: .top) {
                cinemaLensPopover
            }

            StudioDirectorPillButton(
                compact ? "" : "Compare",
                systemImage: "rectangle.split.2x1",
                isActive: showingRenderCompareSheet,
                tint: .orange
            ) {
                showingRenderCompareSheet = true
            }
            .disabled(!editorState.isMetalAvailable || editorState.requiresRepair)
            .help("3-Mode Studio Previewer: Split Wipe, 4-Up Cinema Lookboard & 4-Angle Contact Sheet")
            .accessibilityLabel("Compare renders")
            .accessibilityIdentifier("macpoly.toolbar.compareRenderButton")

            StudioHairlineDivider(vertical: true, length: 16)
                .padding(.horizontal, 4)

            StudioDirectorPillButton(
                compact ? "" : "Nodes",
                systemImage: "point.3.connected.trianglepath.dotted",
                isActive: editorState.isNodeEditorOpen
            ) {
                withAnimation(.easeInOut(duration: 0.18)) {
                    editorState.isNodeEditorOpen.toggle()
                }
            }
            .help("Toggle Procedural Geometry & Shader Node Graph")
            .accessibilityLabel("Node editor")
            .accessibilityIdentifier("macpoly.toolbar.nodesToggle")

            StudioDirectorPillButton(
                compact ? "" : "Q",
                systemImage: "circle.grid.cross",
                isActive: editorState.isPieMenuOpen
            ) {
                editorState.togglePieMenu()
            }
            .help("Quick Radial Pie Menu (Q)")
            .accessibilityLabel("Quick radial menu")
            .accessibilityIdentifier("macpoly.toolbar.pieMenuButton")

            StudioDirectorPillButton(
                "",
                systemImage: editorState.viewportOnly ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                isActive: editorState.viewportOnly
            ) {
                withAnimation(.easeInOut(duration: 0.20)) {
                    editorState.viewportOnly.toggle()
                }
            }
            .help("Zen Viewport-Only Focus Mode (⌥⌘F)")
            .accessibilityLabel("Viewport only")
            .accessibilityIdentifier("macpoly.toolbar.viewportOnly")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .studioGlassCapsule()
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
                    ("Snowy Peak", EnvironmentPreset.snowyMountainPeak),
                    ("Enchanted Forest", EnvironmentPreset.enchantedBiolumForest),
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

            Button {
                triggerHTMLPortfolioExport()
            } label: {
                Label("Export Interactive HTML Portfolio…", systemImage: "safari.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(beautySnapBusy)
            .help("Exports a self-contained Apple-styled HTML5 Portfolio page with embedded Path-Traced beauty shot & scene telemetry")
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

    private func triggerHTMLPortfolioExport() {
        guard let packet = editorState.currentPacket else {
            beautySnapStatus = "No evaluated scene ready yet."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = "\(editorState.snapshot.name)_Portfolio.html"
        guard panel.runModal() == .OK, let outURL = panel.url else { return }

        let spp = beautySnapSamples
        let snapshot = editorState.snapshot
        beautySnapBusy = true
        beautySnapStatus = "Building HTML5 Studio Portfolio (\(spp) spp)…"
        Task {
            do {
                let (htmlData, ms) = try await Task.detached(priority: .userInitiated) {
                    let tracer = try MetalPathTracer()
                    let out = try tracer.renderFrame(
                        packet: packet,
                        width: 1280,
                        height: 720,
                        settings: PathTracerSettings(samplesPerPixel: spp, maxBounces: 8, enableDenoiser: true)
                    )
                    let b64 = out.pngData.base64EncodedString()
                    let totalFaces = snapshot.objects.values.reduce(0) { acc, obj in
                        if case .mesh(let md) = obj.kind, let m = snapshot.meshes[md.meshID] { return acc + m.faceCount }
                        return acc
                    }
                    let shadersUsed = Array(Set(snapshot.materials.values.map(\.surfacePattern).filter { $0 != .none }.map(\.displayName))).sorted()
                    let badges = shadersUsed.isEmpty
                        ? "<span class=\"pill\">Solid PBR 2.0</span>"
                        : shadersUsed.map { "<span class=\"pill\">\($0)</span>" }.joined(separator: " ")
                    let html = """
                    <!DOCTYPE html>
                    <html lang="en"><head><meta charset="utf-8" /><meta name="viewport" content="width=device-width,initial-scale=1" />
                    <title>\(snapshot.name) — MacPoly Studio Portfolio</title>
                    <style>:root{color-scheme:dark}body{margin:0;font-family:-apple-system,BlinkMacSystemFont,"SF Pro Display",sans-serif;background:#0a0b0f;color:#f5f5f7}.wrap{max-width:1180px;margin:0 auto;padding:36px 24px 64px}h1{margin:0;font-size:32px;font-weight:700;letter-spacing:-.02em}.sub{color:#a1a1aa;font-size:14px;margin:6px 0 22px}.hero{border-radius:20px;overflow:hidden;border:1px solid rgba(255,255,255,.12);box-shadow:0 28px 80px rgba(0,0,0,.65);background:#000}.hero img{display:block;width:100%;height:auto}.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(210px,1fr));gap:14px;margin-top:22px}.card{background:rgba(255,255,255,.05);border:1px solid rgba(255,255,255,.10);border-radius:16px;padding:16px 18px}.k{font-size:12px;color:#a1a1aa;text-transform:uppercase;letter-spacing:.05em}.v{font-size:22px;font-weight:600;margin-top:4px}.pills{margin-top:18px;display:flex;flex-wrap:wrap;gap:8px}.pill{background:rgba(10,132,255,.16);border:1px solid rgba(10,132,255,.35);color:#7cc4ff;padding:5px 12px;border-radius:999px;font-size:12px;font-weight:500}</style>
                    </head><body><div class="wrap"><h1>\(snapshot.name)</h1>
                    <div class="sub">Rendered natively on Apple Silicon Metal · Hardware Path Tracer 2.0 (\(spp) spp · \(Int(out.renderTimeMilliseconds.rounded())) ms)</div>
                    <div class="hero"><img src="data:image/png;base64,\(b64)" alt="\(snapshot.name)" /></div>
                    <div class="grid">
                      <div class="card"><div class="k">Objects</div><div class="v">\(snapshot.objects.count)</div></div>
                      <div class="card"><div class="k">Polygon Faces</div><div class="v">\(totalFaces)</div></div>
                      <div class="card"><div class="k">Materials</div><div class="v">\(snapshot.materials.count)</div></div>
                      <div class="card"><div class="k">HDRI Dome</div><div class="v">\(snapshot.environment.preset.rawValue)</div></div>
                    </div><div class="pills">\(badges)</div></div></body></html>
                    """
                    return (Data(html.utf8), out.renderTimeMilliseconds)
                }.value
                try htmlData.write(to: outURL, options: .atomic)
                await MainActor.run {
                    beautySnapBusy = false
                    beautySnapStatus = "Exported \(outURL.lastPathComponent) (\(Int(ms.rounded())) ms)!"
                }
            } catch {
                await MainActor.run {
                    beautySnapBusy = false
                    beautySnapStatus = "Portfolio export failed: \(error.localizedDescription)"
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

        let snapshot = editorState.committedSnapshot
        guard let approval = BundleExportApproval.request(snapshot: snapshot) else { return }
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

                    let macpolyURL = bundleDir.appendingPathComponent("\(stem).macpoly")
                    _ = try PackageWriter().write(snapshot: snapshot, to: macpolyURL)

                    let (usdzData, _) = try USDExporter.exportUSDZ(
                        snapshot: snapshot,
                        options: USDExportOptions(includeAnimation: true, approvedLosses: approval.usdz, evaluator: evaluator)
                    )
                    let usdzURL = bundleDir.appendingPathComponent("\(stem).usdz")
                    try usdzData.write(to: usdzURL, options: .atomic)

                    let glbURL = bundleDir.appendingPathComponent("\(stem).glb")
                    _ = try GLBExporter.exportGLB(
                        snapshot: snapshot,
                        to: glbURL,
                        options: GLBExportOptions(approvedLosses: approval.glb, evaluator: evaluator)
                    )
                    let glbData = try Data(contentsOf: glbURL)

                    let objURL = bundleDir.appendingPathComponent("\(stem).obj")
                    _ = try OBJExchange.exportOBJ(
                        snapshot: snapshot,
                        to: objURL,
                        options: OBJExportOptions(approvedLosses: approval.obj, evaluator: evaluator)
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

    private func recallSavedView(_ id: UUID) throws {
        try editorState.recallSavedView(id)
        if turntableSpinActive { toggleLiveTurntableSpin() }
    }

    private var quickViews: some View {
        let views = editorState.savedViews
        let canSave = editorState.editorCamera.activeSceneCameraID == nil
        return VStack(alignment: .leading, spacing: 5) {
            Label("Quick Views", systemImage: "bookmark")
                .font(.caption.weight(.semibold))
            HStack(spacing: 5) {
                ForEach(SavedEditorViews.slots, id: \.self) { slot in
                    let saved = views.entries.first { $0.slot == slot }
                    VStack(spacing: 3) {
                        Button("Cam \(slot)") {
                            do {
                                quickViewError = nil
                                if let saved {
                                    try recallSavedView(saved.id)
                                } else {
                                    try views.save(editorState.editorCamera, named: views.suggestedName(for: slot), slot: slot)
                                }
                            } catch { quickViewError = error.localizedDescription }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(saved == nil && !canSave)
                        .help(saved.map { "Recall \($0.name)" } ?? "Save current view in slot \(slot)")
                        .accessibilityIdentifier("macpoly.savedViews.slot.\(slot)")

                        if let saved {
                            Button("Update") {
                                do {
                                    quickViewError = nil
                                    try views.update(saved.id, from: editorState.editorCamera)
                                } catch { quickViewError = error.localizedDescription }
                            }
                            .buttonStyle(.link)
                            .disabled(!canSave)
                            .accessibilityLabel("Update \(saved.name) in slot \(slot)")
                        } else {
                            Text("Empty").foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption2)
                    .frame(maxWidth: .infinity)
                }
            }
            Text(quickViewError ?? (canSave ? "Manage names and slots in Views." : "Leave camera view to save."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear { quickViewError = nil }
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

            quickViews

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

    private struct QuickAddEntry: Identifiable {
        let id: String
        let title: String
        let category: String
        let icon: String
        let tint: Color
        let action: @MainActor () -> Void
    }

    private var quickAddStudioPopover: some View {
        let entries: [QuickAddEntry] = [
            // Primitives
            QuickAddEntry(id: "cube", title: "Cube", category: "Primitives", icon: "cube.fill", tint: .blue) {
                insertQuickAddMesh(name: "Cube", mesh: MeshHandle.cube(), liftY: 1.0)
            },
            QuickAddEntry(id: "sphere", title: "UV Sphere", category: "Primitives", icon: "globe", tint: .blue) {
                insertQuickAddMesh(name: "Sphere", mesh: MeshHandle.uvSphere(), liftY: 1.0)
            },
            QuickAddEntry(id: "cylinder", title: "Cylinder", category: "Primitives", icon: "cylinder.fill", tint: .blue) {
                insertQuickAddMesh(name: "Cylinder", mesh: MeshHandle.cylinder(), liftY: 1.0)
            },
            QuickAddEntry(id: "torus", title: "Torus", category: "Primitives", icon: "circle.circle.fill", tint: .blue) {
                insertQuickAddMesh(name: "Torus", mesh: MeshHandle.torus(), liftY: 0.25)
            },
            QuickAddEntry(id: "cone", title: "Cone", category: "Primitives", icon: "cone.fill", tint: .blue) {
                insertQuickAddMesh(name: "Cone", mesh: MeshHandle.cone(), liftY: 1.0)
            },
            QuickAddEntry(id: "plane", title: "Ground Plane", category: "Primitives", icon: "square.fill", tint: .blue) {
                insertQuickAddMesh(name: "Plane", mesh: MeshHandle.plane(width: 12.0, depth: 12.0), liftY: 0.0)
            },
            // Lighting & Cameras
            QuickAddEntry(id: "areaLight", title: "Studio Area Light", category: "Lights & Camera", icon: "light.panel.fill", tint: .orange) {
                let obj = SceneObject(
                    id: ObjectID(),
                    name: uniqueQuickName("AreaLight"),
                    collectionID: editorState.snapshot.rootCollectionID,
                    transform: Transform(translation: SIMD3(3.0, 5.0, 3.0)),
                    kind: .light(LightData(kind: .area(width: 2.4, height: 2.4), color: SIMD3(1.0, 0.96, 0.90), intensity: 8.0, range: 25.0, castsShadows: true))
                )
                _ = editorState.commit(.addObject(object: obj, mesh: nil, meshName: nil))
            },
            QuickAddEntry(id: "sunLight", title: "Directional Sun", category: "Lights & Camera", icon: "sun.max.fill", tint: .yellow) {
                let obj = SceneObject(
                    id: ObjectID(),
                    name: uniqueQuickName("SunLight"),
                    collectionID: editorState.snapshot.rootCollectionID,
                    transform: Transform(translation: SIMD3(0, 10, 0), rotation: Quatd(xyzw: SIMD4<Double>(-0.35, 0.24, 0.09, 0.90)).normalized() ?? .identity),
                    kind: .light(LightData(kind: .directional, color: SIMD3(1.0, 0.94, 0.84), intensity: 4.5, castsShadows: true))
                )
                _ = editorState.commit(.addObject(object: obj, mesh: nil, meshName: nil))
            },
            QuickAddEntry(id: "pointLight", title: "Warm Point Light", category: "Lights & Camera", icon: "lightbulb.fill", tint: .orange) {
                let obj = SceneObject(
                    id: ObjectID(),
                    name: uniqueQuickName("PointLight"),
                    collectionID: editorState.snapshot.rootCollectionID,
                    transform: Transform(translation: SIMD3(0.0, 3.0, 2.0)),
                    kind: .light(LightData(kind: .point, color: SIMD3(1.0, 0.82, 0.55), intensity: 10.0, range: 16.0, castsShadows: true))
                )
                _ = editorState.commit(.addObject(object: obj, mesh: nil, meshName: nil))
            },
            QuickAddEntry(id: "camera", title: "Cinema Camera", category: "Lights & Camera", icon: "video.fill", tint: .purple) {
                let obj = SceneObject(
                    id: ObjectID(),
                    name: uniqueQuickName("Camera"),
                    collectionID: editorState.snapshot.rootCollectionID,
                    transform: Transform(translation: SIMD3(6.0, 4.0, 8.0)),
                    kind: .camera(CameraData())
                )
                _ = editorState.commit(.addObject(object: obj, mesh: nil, meshName: nil))
            },
            // Procedural Wonders & Architecture
            QuickAddEntry(id: "palace", title: "Samarkand Palace", category: "Wonders", icon: "building.columns.fill", tint: .teal) {
                if let mesh = try? SilkRoadFantasyGenerators.orientalPalace() {
                    insertQuickAddMesh(name: "OrientalPalace", mesh: mesh, liftY: 0.0)
                }
            },
            QuickAddEntry(id: "stupa", title: "Himalayan Stupa", category: "Wonders", icon: "sparkles.rectangle.stack.fill", tint: .yellow) {
                if let mesh = try? HimalayanAlpineGenerators.himalayanStupa() {
                    insertQuickAddMesh(name: "HimalayanStupa", mesh: mesh, liftY: 0.0)
                }
            },
            QuickAddEntry(id: "cablecar", title: "Alpine Cable Car", category: "Wonders", icon: "cablecar.fill", tint: .red) {
                if let mesh = try? HimalayanAlpineGenerators.alpineCableCar() {
                    insertQuickAddMesh(name: "AlpineCableCar", mesh: mesh, liftY: 3.0)
                }
            },
            QuickAddEntry(id: "conservatory", title: "Victorian Conservatory", category: "Wonders", icon: "building.2.fill", tint: .mint) {
                if let mesh = try? VictorianAbyssalGenerators.victorianConservatory() {
                    insertQuickAddMesh(name: "VictorianConservatory", mesh: mesh, liftY: 0.0)
                }
            },
            QuickAddEntry(id: "jellyfish", title: "Biolum Jellyfish", category: "Wonders", icon: "sparkle", tint: .cyan) {
                if let mesh = try? VictorianAbyssalGenerators.deepSeaJellyfish() {
                    insertQuickAddMesh(name: "BiolumJellyfish", mesh: mesh, liftY: 1.5)
                }
            },
            QuickAddEntry(id: "mushroom", title: "Biolum Mushroom Tree", category: "Wonders", icon: "sparkles", tint: .mint) {
                if let mesh = try? SilkRoadFantasyGenerators.fantasyMushroomTree() {
                    insertQuickAddMesh(name: "BiolumMushroomTree", mesh: mesh, liftY: 0.0)
                }
            },
            QuickAddEntry(id: "bungalow", title: "Overwater Bungalow", category: "Wonders", icon: "house.lodge.fill", tint: .cyan) {
                if let mesh = try? TropicalClassicalGenerators.polynesianOverwaterBungalow() {
                    insertQuickAddMesh(name: "OverwaterBungalow", mesh: mesh, liftY: 0.0)
                }
            },
            QuickAddEntry(id: "citadel", title: "Floating Crystal Citadel", category: "Wonders", icon: "diamond.fill", tint: .indigo) {
                if let mesh = try? GrandV8WondersGenerators.floatingCrystalCitadel() {
                    insertQuickAddMesh(name: "FloatingCitadel", mesh: mesh, liftY: 0.0)
                }
            },
            QuickAddEntry(id: "terrain", title: "Alpine Terrain", category: "Wonders", icon: "mountain.2.fill", tint: .green) {
                editorState.addProceduralTerrain(style: .alpinePeaks)
            },
            QuickAddEntry(id: "character", title: "IK Rigged Character", category: "Wonders", icon: "figure.stand", tint: .pink) {
                editorState.addArticulatedCharacter(pose: .heroWave)
            }
        ]
        let query = quickAddSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = query.isEmpty ? entries : entries.filter {
            $0.title.lowercased().contains(query) || $0.category.lowercased().contains(query)
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Quick Add to Scene", systemImage: "plus.circle.fill")
                    .font(.headline)
                Spacer()
                Text("\(filtered.count) items")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search primitives, lights, landmarks…", text: $quickAddSearch)
                    .textFieldStyle(.plain)
                    .font(.callout)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(filtered) { item in
                        Button {
                            item.action()
                            showingQuickAddPopover = false
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(item.tint)
                                    .frame(width: 22, height: 22)
                                    .background(item.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Text(item.category)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 310)
        }
        .padding(14)
        .frame(width: 370)
    }

    private func uniqueQuickName(_ base: String) -> String {
        let existing = Set(editorState.snapshot.objects.values.map(\.name))
        if !existing.contains(base) { return base }
        var idx = 1
        while existing.contains("\(base).\(String(format: "%03d", idx))") { idx += 1 }
        return "\(base).\(String(format: "%03d", idx))"
    }

    private func insertQuickAddMesh(name: String, mesh: MeshHandle, liftY: Double) {
        let unique = uniqueQuickName(name)
        let obj = SceneObject(
            id: ObjectID(),
            name: unique,
            collectionID: editorState.snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(0, liftY, 0)),
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: []))
        )
        _ = editorState.commit(.addObject(object: obj, mesh: mesh, meshName: "\(unique)Mesh"))
    }

    private var quickMaterialSwatchPopover: some View {
        let curated: [StudioMaterialPreset] = [
            .roseGold, .brushedAluminum, .diamondFire, .carraraMarble,
            .imperialJade, .twillCarbon, .verdigrisPatinaCopper, .edoSeigaihaBrocade,
            .cyberNeonMatrix, .bioluminescentMycelium, .persianSilkCarpet, .lagoonCausticWater,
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
        case .model, .animate, .render:
            VStack(spacing: 0) {
                GeometrySourceInspector(editorState: editorState)
                InspectorView(editorState: editorState)
            }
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
        let usage = editorState.evaluator.resourceBroker.snapshot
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
            Text("Transforms \(evalStats.transformEvaluations) computed · \(evalStats.transformCacheHits) reused")
            Text(String(format: "Queue %.2f ms · %d branches · %d triangulations", evalStats.queueWaitMilliseconds, evalStats.scheduledBranches, evalStats.displayTriangulations))
            Text("Changed objects \(evalStats.changedObjects) · Vertex span \(evalStats.changedVertexSpan)")
            Text("Pressure \(String(describing: usage.pressure)) · \(usage.activeLeases) leases · \(usage.refusals) refusals")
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

            // Timeline Drawer toggle
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    editorState.showTimeline.toggle()
                    editorState.preferences.showTimeline = editorState.showTimeline
                }
            } label: {
                Image(systemName: "timeline.selection")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(editorState.showTimeline ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help("Toggle Animation Timeline Drawer")
        }
        .padding(.horizontal, 12)
        .frame(height: AppleStudioMetrics.statusHeight)
        .background(colors.window)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.75)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.status.strip")
    }

    private var diagnosticsForInspection: [DiagnosticItem] {
        let all = editorState.diagnostics
        guard let selection = editorState.selectedDiagnostic,
              let first = all.first(where: { $0.id == selection.id ||
                  ($0.code == selection.code && $0.targetEntity == selection.targetEntity && $0.severity == selection.severity) })
        else { return all }
        return [first] + all.filter { $0.id != first.id }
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

            Button("Info & Reports…") {
                showingDiagnosticsPopover = false
                editorState.executeCommand(id: "view.infoReports")
            }
            .accessibilityIdentifier("macpoly.diagnostics.info")

            if editorState.diagnostics.isEmpty {
                Text("No active errors or warnings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(diagnosticsForInspection, id: \.id) { item in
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

private struct SavedViewsPopover: View {
    @Bindable var editor: DocumentEditorState
    let recall: (UUID) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editingName: Bool
    @State private var draft: Draft?
    @State private var name = ""
    @State private var error: String?

    private enum Draft { case save, rename(UUID) }
    private var views: SavedEditorViews { editor.savedViews }
    private var canCapture: Bool { editor.editorCamera.activeSceneCameraID == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Saved Views").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Save Current View…", systemImage: "plus") {
                    begin(.save, name: views.suggestedName())
                }
                .disabled(!canCapture || draft != nil || views.entries.count >= SavedEditorViews.limit)
                .accessibilityIdentifier("macpoly.savedViews.add")
            }
            Text("Stored on this Mac for this document. Scene cameras stay unchanged.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !canCapture {
                Button("Return to Editor View") { editor.toggleActiveSceneCameraView() }
            } else if views.entries.count >= SavedEditorViews.limit {
                Text("Delete a view to save another.").font(.caption)
            }
            if let draft {
                HStack {
                    TextField("View name", text: $name)
                        .focused($editingName)
                        .onSubmit { submit(draft) }
                        .accessibilityIdentifier("macpoly.savedViews.name")
                    Button("Cancel") { self.draft = nil; error = nil }
                        .keyboardShortcut(.cancelAction)
                    Button("Save") { submit(draft) }
                        .buttonStyle(.borderedProminent)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("macpoly.savedViews.save")
                }
            }
            if !views.entries.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(views.entries) { view in entry(view) }
                    }
                }
                .frame(height: min(280, 37 * CGFloat(views.entries.count)))
                .disabled(draft != nil)
            } else if draft == nil {
                Text("Save the current angle and framing to return to it later.").font(.callout)
            }
            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .controlSize(.small)
        .padding(14)
        .frame(width: 340)
    }

    private func entry(_ view: SavedEditorViews.Entry) -> some View {
        HStack(spacing: 6) {
            Button {
                perform { try recall(view.id); dismiss() }
            } label: {
                Label(view.name, systemImage: view.camera.isOrthographic ? "cube.transparent" : "cube")
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Recall \(view.name)")
            .accessibilityIdentifier("macpoly.savedViews.recall.\(view.id)")
            if let slot = view.slot {
                Text("Cam \(slot)").font(.caption).foregroundStyle(.secondary)
            }
            Menu {
                Button("Rename…") { begin(.rename(view.id), name: view.name) }
                Button("Update from Current View") {
                    perform { try views.update(view.id, from: editor.editorCamera) }
                }
                .disabled(!canCapture)
                Divider()
                Button("Delete Saved View", role: .destructive) {
                    perform { try views.delete(view.id) }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Actions for \(view.name)")
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private func begin(_ draft: Draft, name: String) {
        self.name = name
        self.draft = draft
        error = nil
        editingName = true
    }

    private func submit(_ draft: Draft) {
        perform {
            switch draft {
            case .save: try views.save(editor.editorCamera, named: name)
            case .rename(let id): try views.rename(id, to: name)
            }
            self.draft = nil
        }
    }

    private func perform(_ operation: () throws -> Void) {
        error = nil
        do { try operation() } catch { self.error = error.localizedDescription }
    }
}
