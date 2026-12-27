import AppKit
import simd
import SwiftUI
import PolyCore
import PolyEvaluation
import PolyJobs
import PolyMetal

/// The document window: toolbar, panels around the canvas, and the guide line.
public struct StudioRootView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var colors: StudioColors { editorState.preferences.appearance.palette(scheme: colorScheme) }

    @Bindable var editorState: DocumentEditorState
    @Bindable var jobManager: RenderJobManager
    @Bindable var mcpBridge: LiveMCPBridgeCoordinator
    @Bindable private var chrome: StudioChrome
    @State private var revealAfterInfo = false
    /// Nil until the artist drags the edge.
    @State private var nodeDrawerHeight: CGFloat?
    @State private var nodeDrawerDragBaseHeight: CGFloat?

    init(editorState: DocumentEditorState, jobManager: RenderJobManager = .shared,
         mcpBridge: LiveMCPBridgeCoordinator = .shared, chrome: StudioChrome) {
        self.editorState = editorState
        self.jobManager = jobManager
        self.mcpBridge = mcpBridge
        self.chrome = chrome
    }

    public var body: some View {
        VStack(spacing: 0) {
            bannersSection
            if editorState.workspace == .render { renderStudio } else { editingWorkspace }
            if editorState.agent?.isQuiet != true {
                StudioGuideBar(editor: editorState, chrome: chrome, jobs: jobManager)
            }
        }
        .frame(minWidth: 1024, minHeight: 640)
        .background(colors.window)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { chrome.width = $0 }
        .toolbar {
            StudioToolbar(editor: editorState, chrome: chrome, colors: colors,
                          reduceMotion: reduceMotion || editorState.preferences.effectiveReduceMotion)
        }
        .overlay { if chrome.isDropTarget { DropOutline() } }
        .dropDestination(for: URL.self) { urls, _ in chrome.receive(urls) } isTargeted: { chrome.isDropTarget = $0 }
        .environment(\.studioColors, colors)
        .tint(colors.accent)
        .onChange(of: editorState.workspace) { chrome.panel = nil }
        .onChange(of: editorState.selection.mode) { chrome.panel = nil }
        // Scope the studio identifier to the container so it cannot mask its controls.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.studio.root")
        .sheet(isPresented: $editorState.isCommandPalettePresented) {
            CommandPaletteView(editorState: editorState)
        }
        .sheet(item: $editorState.deletionReview) { review in
            ObjectDeletionSheet(editor: editorState, review: review)
        }
        .sheet(item: $editorState.figureReference) { FigureReferenceSheet(editor: editorState, session: $0) }
        .sheet(isPresented: $editorState.showGameSet) { GameSetSheet(editor: editorState) }
        .sheet(item: $editorState.motionKeys) { MotionKeysSheet(editor: editorState, request: $0) }
        .sheet(item: $editorState.collectionMove) { target in
            CollectionMoveSheet(editor: editorState, move: target)
        }
        .sheet(item: $editorState.arrangeSelection) { target in
            ArrangeObjectsSheet(editor: editorState, target: target)
        }
        .sheet(item: $editorState.assetEditing) { AssetSheet(editor: editorState, target: $0.target) }
        .sheet(item: $editorState.renameSelection) { target in
            BatchRenameSheet(editor: editorState, target: target)
        }
        .sheet(item: $editorState.vertexPathRequest) { request in
            VertexPathSheet(editor: editorState, request: request)
        }
        .sheet(item: $editorState.axisSelectionRequest) { request in
            AxisSelectionSheet(editor: editorState, request: request)
        }
        .sheet(item: $editorState.linkedFlatRequest) { request in
            LinkedFlatSheet(editor: editorState, request: request)
        }
        .sheet(item: $editorState.checkerRequest) { request in
            CheckerDeselectSheet(editor: editorState, request: request)
        }
        .sheet(item: $editorState.similarityRequest) { request in
            SimilaritySheet(editor: editorState, request: request)
        }
        .sheet(item: $editorState.meshJoinRequest) { request in
            MeshJoinSheet(editor: editorState, request: request)
        }
        .sheet(item: $editorState.faceMergeRequest) { mode in
            FaceMergeSheet(editor: editorState, mode: mode)
        }
        .sheet(item: $editorState.quadRemeshRequest) { request in
            QuadRemeshSheet(editor: editorState, request: request)
        }
        .sheet(isPresented: $editorState.showInfoReports, onDismiss: {
            if revealAfterInfo {
                revealAfterInfo = false
                chrome.panel = .problems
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
        .sheet(isPresented: $chrome.isComparing) {
            RenderCompareSheetView(editorState: editorState)
        }
    }

    private var editingWorkspace: some View {
        // Main Workspace Area with strict center viewport protection >= 480 x 320 pt (UI-01)
        GeometryReader { geo in
            let uv = showsUnwrap
            let reserved = editorState.workspaceSplit.reservation(width: geo.size.width, height: geo.size.height,
                                                                  uv: uv, viewportOnly: isQuiet)
            let totalW = geo.size.width - reserved.right - 2 * AppleStudioMetrics.gutter
            let totalH = geo.size.height - reserved.below
            // Unwrap has its tools in the right-hand panel. In a small window the 3D view gets narrower before the panel goes.
            let minCenterW: CGFloat = uv ? Self.unwrapMinimum : 480
            let roomyCenterW: CGFloat = uv ? 741 : 480
            let minCenterH: CGFloat = 320
            let desiredLeftW: CGFloat = CGFloat(editorState.preferences.leftSidebarWidth)
            let desiredRightW: CGFloat = uv
                ? min(CGFloat(editorState.preferences.inspectorWidth), max(280, totalW - 1 - minCenterW))
                : CGFloat(editorState.preferences.inspectorWidth)
            let desiredTimelineH: CGFloat = CGFloat(editorState.preferences.timelineHeight)
            let gutter = AppleStudioMetrics.gutter

            // Auto-hide secondary panes before shrinking center below 480x320 (UI-01)
            let allowRight = !isQuiet && editorState.showInspector && (totalW - desiredRightW - 1 >= minCenterW)
            let rightW: CGFloat = allowRight ? desiredRightW : 0
            let allowLeft = !isQuiet && editorState.showLeftSidebar && (totalW - rightW - desiredLeftW - (allowRight ? 2 : 1) >= roomyCenterW)
            let leftW: CGFloat = allowLeft ? desiredLeftW : 0

            let wantTimeline = !isQuiet && (editorState.showTimeline || editorState.workspace == .animate)
            let wantNodeEditor = !isQuiet && editorState.isNodeEditorOpen
            let availableBottomH = max(0, totalH - minCenterH - (wantNodeEditor ? 7 : 0) - (wantTimeline ? 1 : 0))
            let minNodeDrawerH: CGFloat = 180
            let allowNodeEditor = wantNodeEditor && (availableBottomH >= minNodeDrawerH)
            let maxNodeHForLayout: CGFloat = wantTimeline
                ? max(minNodeDrawerH, availableBottomH - desiredTimelineH)
                : availableBottomH
            // Material cards are tall, so they get more of a large window.
            let usualNodeH = editorState.nodeEditorMode == .shader ? max(300, totalH * 0.42) : 300
            let effectiveNodeH: CGFloat = allowNodeEditor
                ? min(max(nodeDrawerHeight ?? usualNodeH, minNodeDrawerH), maxNodeHForLayout)
                : 0
            let allowTimeline = wantTimeline && (availableBottomH - effectiveNodeH >= min(desiredTimelineH, 180))
            let timelineH: CGFloat = allowTimeline ? min(desiredTimelineH, availableBottomH - effectiveNodeH) : 0

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if allowLeft {
                        SceneTreeView(editorState: editorState).frame(width: leftW)
                    }
                    canvas
                        .frame(minWidth: minCenterW, maxWidth: .infinity, minHeight: minCenterH - gutter, maxHeight: .infinity)
                        .padding(.horizontal, gutter)
                    if allowRight {
                        trailingInspectorSurface.frame(width: rightW)
                    }
                    if reserved.right > 0 {
                        WorkspaceArea(editor: editorState, edge: .right, size: reserved.right,
                                      available: geo.size.width - roomyCenterW)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if allowNodeEditor {
                    nodeDrawerResizeHandle(
                        height: effectiveNodeH,
                        minHeight: minNodeDrawerH,
                        maxHeight: max(minNodeDrawerH, availableBottomH - (allowTimeline ? timelineH : 0))
                    )
                    NodeGraphEditorView(editorState: editorState).frame(height: effectiveNodeH)
                }
                if allowTimeline {
                    TimelineWorkspaceView(editorState: editorState)
                        .frame(height: timelineH - gutter)
                        .clipShape(RoundedRectangle(cornerRadius: AppleStudioMetrics.canvasRadius, style: .continuous))
                        .padding(.horizontal, gutter).padding(.top, gutter)
                }
                if reserved.below > 0 {
                    WorkspaceArea(editor: editorState, edge: .below, size: reserved.below,
                                  available: geo.size.height - minCenterH)
                }
            }
        }
    }

    /// Nothing around the canvas: the person asked for it, or watches an agent build.
    private var isQuiet: Bool { editorState.viewportOnly || editorState.agent?.isQuiet == true }

    /// The map, the divider and the 3D view. With the panel they fit into the smallest window, which is 1024 wide.
    private static let unwrapMinimum: CGFloat = 260 + 1 + 440

    private var showsUnwrap: Bool { editorState.workspace == .uvMaterials && chrome.surfaceTask == .unwrap }

    private var canvas: some View {
        Group {
            if showsUnwrap {
                HSplitView {
                    UVCanvasView(editorState: editorState)
                        .frame(minWidth: 260)
                    ViewportContainerView(editorState: editorState, chrome: chrome)
                        .frame(minWidth: 440, minHeight: 312)
                }
            } else {
                ViewportContainerView(editorState: editorState, chrome: chrome)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if editorState.showDiagnosticsPanel {
                localDiagnosticsOverlay.frame(maxWidth: 390).padding(12).padding(.bottom, 44)
            }
        }
        .overlay(alignment: .bottom) {
            if let agent = editorState.agent { LiveAgentCaption(agent: agent, editor: editorState) }
        }
        .modifier(StudioCanvasCard())
    }

    private var renderStudio: some View {
        HStack(spacing: 0) {
            Group {
                if chrome.showsCompositing { CompositeEditor(editor: editorState) { chrome.showsCompositing = false } } else { renderShot }
            }
            .modifier(StudioCanvasCard())
            .padding(.horizontal, AppleStudioMetrics.gutter)
            if !chrome.hidesRenderControls {
                RenderWorkspaceView(editorState: editorState, jobManager: jobManager, chrome: chrome)
                    .frame(width: min(400, max(320, editorState.preferences.inspectorWidth)))
            }
        }
    }

    private var renderShot: some View {
        ViewportContainerView(editorState: editorState, chrome: chrome)
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 10) {
                    Label(editorState.currentPacket?.activeCamera.name ?? "Shot", systemImage: "video")
                    Text("Frame \(editorState.currentFrame)")
                    if editorState.renderPreviewShading == .pathTraced && editorState.tracingStopped {
                        Button { editorState.onRetryTracing?() } label: {
                            Label(ViewportContainerView.tracingStopped(editorState), systemImage: "arrow.clockwise")
                                .multilineTextAlignment(.leading)
                        }
                        .buttonStyle(.plain)
                        .help(ViewportContainerView.tracingStoppedHelp)
                        .accessibilityIdentifier("macpoly.render.tracingStoppedButton")
                    } else if editorState.renderPreviewShading == .pathTraced && editorState.tracingReset.isShown {
                        Label(editorState.tracingReset.text, systemImage: "arrow.clockwise")
                            .accessibilityIdentifier("macpoly.render.tracingResetNotice")
                    } else if editorState.renderPreviewShading == .pathTraced {
                        Text("Ray traced, pass \(editorState.pathTraceSampleCount)")
                    }
                }
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .padding(.horizontal, 11).padding(.vertical, 6).frame(minHeight: 28)
                .studioGlassPanel(cornerRadius: 9)
                .padding(10)
            }
    }

    @ViewBuilder
    private var trailingInspectorSurface: some View {
        switch editorState.workspace {
        case .sculpt:
            SculptPanelView(editorState: editorState)
        case .uvMaterials:
            SurfacePanelView(editorState: editorState, chrome: chrome)
        case .model, .animate, .render:
            VStack(spacing: 0) {
                GeometrySourceInspector(editorState: editorState)
                InspectorView(editorState: editorState)
            }
        }
    }

    @ViewBuilder
    private var bannersSection: some View {
        if editorState.requiresRepair {
            HStack(spacing: 8) {
                Image(systemName: "wrench.and.screwdriver.fill").foregroundStyle(.red)
                Text("Some image files are missing or damaged. Relink or replace them before you save or render.")
                    .font(.caption.weight(.medium))
                Spacer()
                Button("Fix Images") {
                    editorState.setWorkspace(.uvMaterials)
                }
                .controlSize(.small)
                .buttonStyle(.studioPrimary)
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
                Text("This project was made with an older version (\(migratedVer)). Your original file has not been changed.")
                    .font(.caption)
                Spacer()
                Button("Save an Updated Copy…") {
                    _ = editorState.onRequestSaveCopy?()
                }
                .controlSize(.small)
                .buttonStyle(.studioPrimary)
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
                    .accessibilityIdentifier("macpoly.recovery.protectionWarning")
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.orange.opacity(0.14))
            Divider()
        }
    }

    private var localDiagnosticsOverlay: some View {
        let evalStats = editorState.lastEvaluationStats
        let usage = editorState.evaluator.resourceBroker.snapshot
        let vpDiag = editorState.viewportDiagnostics
        let residentMB = Double(processResidentBytes()) / (1024.0 * 1024.0)
        let gpuMB = Double(vpDiag.cacheStats.totalResidentBytes) / (1024.0 * 1024.0)

        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Performance")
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

    private func nodeDrawerResizeHandle(height: CGFloat, minHeight: CGFloat, maxHeight: CGFloat) -> some View {
        ZStack {
            Color.clear
            Capsule()
                .fill(Color.secondary.opacity(0.55))
                .frame(width: 38, height: 3)
        }
        .frame(height: 9)
        .frame(maxWidth: .infinity)
        
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    if nodeDrawerDragBaseHeight == nil {
                        nodeDrawerDragBaseHeight = height
                    }
                    let base = nodeDrawerDragBaseHeight ?? height
                    nodeDrawerHeight = min(maxHeight, max(minHeight, base - value.translation.height))
                }
                .onEnded { _ in
                    nodeDrawerDragBaseHeight = nil
                }
        )
        .help("Drag to resize Node Graph Editor drawer")
        .accessibilityIdentifier("macpoly.nodeEditor.resizeHandle")
    }
}

private struct StudioCanvasCard: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: AppleStudioMetrics.canvasRadius, style: .continuous)
        content.clipShape(shape).overlay(shape.strokeBorder(Color.primary.opacity(0.10), lineWidth: 1).allowsHitTesting(false))
    }
}
