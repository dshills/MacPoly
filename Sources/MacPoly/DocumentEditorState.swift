import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import simd
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import PolyGeometry

// MARK: - Studio Active Tool & Modal Preview Types

public enum StudioTool: String, CaseIterable, Sendable, Identifiable {
    case select = "Select"
    case move = "Move"
    case rotate = "Rotate"
    case scale = "Scale"
    case extrude = "Extrude"
    case inset = "Inset"
    case bevel = "Bevel"
    case loopCut = "Loop Cut"
    case sculpt = "Sculpt"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .select: return "cursorarrow"
        case .move: return "arrow.up.and.down.and.arrow.left.and.right"
        case .rotate: return "arrow.triangle.2.circlepath"
        case .scale: return "arrow.up.left.and.arrow.down.right"
        case .extrude: return "square.stack.3d.up"
        case .inset: return "square.dashed.inset.filled"
        case .bevel: return "skew"
        case .loopCut: return "scissors"
        case .sculpt: return "paintbrush.pointed"
        }
    }

    public var gizmoKind: GizmoKind {
        switch self {
        case .move: return .translate
        case .rotate: return .rotate
        case .scale: return .scale
        default: return .none
        }
    }
}

public enum ModalTransformKind: String, Sendable, Equatable {
    case move = "Move"
    case rotate = "Rotate"
    case scale = "Scale"
}

public enum ModalToolSession: Sendable, Equatable {
    case transform(
        kind: ModalTransformKind,
        axis: SnapAxisConstraint,
        numericText: String,
        deltaValue: Double,
        deltaVector: SIMD3<Double>,
        baseTransforms: [ObjectID: Transform],
        baseVertexIDs: [UInt64],
        pivotWorld: SIMD3<Double>,
        proportional: Bool,
        proportionalRadius: Double
    )
    case extrude(objectID: ObjectID, faceIDs: [UInt64], distance: Double)
    case inset(objectID: ObjectID, faceIDs: [UInt64], thickness: Double, depth: Double)
    case bevel(objectID: ObjectID, edgeIDs: [UInt64], width: Double, segments: Int)
    case loopCut(objectID: ObjectID, startEdgeID: UInt64, cutCount: Int, slide: Double)

    public var title: String {
        switch self {
        case .transform(let kind, _, _, _, _, _, _, _, _, _): return kind.rawValue
        case .extrude: return "Extrude Region"
        case .inset: return "Inset Faces"
        case .bevel: return "Bevel Edges"
        case .loopCut: return "Loop Cut & Slide"
        }
    }

    public var axisConstraintLabel: String? {
        guard case .transform(_, let axis, _, _, _, _, _, _, _, _) = self else { return nil }
        switch axis {
        case .none: return "Free"
        case .axis(let a): return a.rawValue.uppercased()
        case .plane(let n): return "Plane ⟂ \(n.rawValue.uppercased())"
        }
    }
}

public struct SculptBrushSettings: Sendable, Equatable {
    public var brush: SculptBrushKind = .draw
    public var radiusMeters: Double = 0.25
    public var strength: Double = 0.45
    public var symmetryX: Bool = false
    public var radialSymmetryCount: Int = 1
    public var radialSymmetryAxis: Axis3D = .y
    public var voxelRemeshSize: Double = 0.08
    public var frontFaceOnly: Bool = true
    public var invert: Bool = false
    public var pressureSensitivity: Bool = true
}

public struct UVOverlayOptions: Sendable, Equatable {
    public var showCheckerboard: Bool = true
    public var showOverlaps: Bool = true
    public var showFlipped: Bool = true
    public var showSeams: Bool = true
    public var packTextureSize: UInt32 = 2048
    public var packPaddingPixels: UInt32 = 4
    public var targetTexelsPerMeter: Double = 512.0
}

public enum NodeEditorMode: String, CaseIterable, Sendable, Identifiable {
    case geometry = "Geometry Nodes"
    case shader = "Shader Nodes"

    public var id: String { rawValue }
}

/// A transient control. Changing viewport detail never edits a modifier or history.
public enum ViewportDetailMode: String, CaseIterable, Sendable {
    case adaptive = "Adaptive"
    case authored = "As Authored"
    case lockedFull = "Full Quality"
}

// MARK: - Main-Actor Document Editor Authority (ARCH-02 / EDIT-01 / UI-01)

@MainActor
@Observable
public final class DocumentEditorState {
    // Core immutable/transactional engines
    public let history: TransactionHistory
    public let evaluator: SceneEvaluator
    @ObservationIgnored private lazy var previews = ScenePreviewSession(evaluator: evaluator)
    @ObservationIgnored private var playbackEvaluation: Task<Void, Never>?
    public let preferences: UserPreferences
    public weak var undoManager: UndoManager?

    // Published snapshot & evaluated render packet (driven by mutation revision)
    public private(set) var snapshot: DocumentSnapshot
    public private(set) var selection: SelectionState
    public private(set) var currentPacket: RenderPacket?
    public private(set) var lastEvaluationStats: EvaluationStats = EvaluationStats()
    public private(set) var viewportDiagnostics: ViewportDiagnosticsSnapshot = ViewportDiagnosticsSnapshot()

    // Workspaces & layout state
    public var workspace: WorkspaceKind = .model
    public var activeTool: StudioTool = .move
    public var activeGizmoTool: GizmoToolKind = .translate
    public var hoveredGizmoHandle: GizmoHandle? = nil
    public private(set) var activeGizmoDrag: GizmoDragSession? = nil
    public private(set) var activeGizmoReadout: String? = nil
    public var isTurntableActive: Bool = false
    public var isPieMenuOpen: Bool = false
    public var pieMenuOrigin: CGPoint? = nil
    public var shadingMode: ShadingMode = .solid
    public var pathTraceSampleCount: Int = 0
    public var renderEngine: RenderEngineKind = .raster
    public var pathTracerSettings: PathTracerSettings = PathTracerSettings()
    public var xRayEnabled: Bool = false
    public var overlayOptions: OverlayOptions = OverlayOptions()
    public var snapSettings: SnapSettings = SnapSettings()
    public var transformSpace: TransformSpace = .world
    public var pivotMode: PivotMode = .median
    public var editorCamera: EditorCameraState
    public var viewportAspectRatio: Double = 16.0 / 9.0
    public var viewportSizePoints: CGSize = CGSize(width: 800, height: 600)
    public var viewportOnly: Bool = false
    @ObservationIgnored private var detailRecovery: Task<Void, Never>?
    public var viewportDetailMode: ViewportDetailMode = .adaptive {
        didSet {
            if oldValue != viewportDetailMode { reevaluateScene() }
        }
    }
    public var isNavigatingAtReducedDetail: Bool { currentPacket?.quality == .interactive }
    public var showLeftSidebar: Bool
    public var showInspector: Bool
    public var showTimeline: Bool
    public var showDiagnosticsPanel: Bool

    // Gizmo drag preview capture
    private var gizmoBaseTransforms: [ObjectID: Transform] = [:]
    private var gizmoBaseVertexIDs: [UInt64] = []
    private var gizmoEditObjectID: ObjectID? = nil
    private var gizmoEditMeshID: MeshID? = nil
    private var turntableTask: Task<Void, Never>?

    // Modal live preview & sculpt
    public private(set) var modalSession: ModalToolSession?
    public var sculptSettings: SculptBrushSettings = SculptBrushSettings()
    public var uvOptions: UVOverlayOptions = UVOverlayOptions()
    public private(set) var uvAnalysis: UVAnalysisReport?
    public private(set) var activeSnapMarker: SnapMarkerOverlayState?
    public private(set) var activeBrushCursor: BrushCursorOverlayState?

    private var activeSculptSession: SculptSessionHandle?
    private var activeSculptObjectID: ObjectID?
    private var activeSculptMeshID: MeshID?
    private var lastSculptWorldPos: SIMD3<Double>?
    private var sculptPreviewMeshOverride: (meshID: MeshID, mesh: MeshHandle)?

    // V1.3 3D Texture Paint state
    public var isTexturePaintModeEnabled: Bool = false
    public var paintBrushSettings: PaintBrushSettings = PaintBrushSettings()
    // V1.9 Weight Heatmap overlay state
    public var showWeightHeatmap: Bool = false
    public var weightHeatmapJointIndex: Int = 0
    private var activePaintCanvas: TexturePaintCanvas?
    private var activePaintObjectID: ObjectID?
    private var activePaintImageID: ImageID?
    private var activePaintImageName: String = "Painted BaseColor.png"
    private var activePaintMesh: MeshHandle?
    private var lastPaintUV: SIMD2<Float>?
    private var paintDidModifyCanvas: Bool = false
    private var paintPreviewImageOverride: (objectID: ObjectID, image: PolyCore.ImageResource)?
    private var lastPaintPreviewRefreshTime: CFAbsoluteTime = 0.0

    // Animation & timeline state (Auto Key starts OFF per ANIM-02!)
    public var currentFrame: Int = 0 {
        didSet {
            if currentFrame != oldValue {
                refreshScene(deferred: isPlaying && !history.hasActivePreview)
            }
        }
    }
    public private(set) var isPlaying: Bool = false
    public private(set) var actualFPS: Double = 0.0
    public var autoKeyEnabled: Bool = false
    public var selectedTrackID: TrackID?
    public var selectedKeyIDs: Set<KeyID> = []
    public var copiedKeyframes: [(target: TrackTarget, relativeTick: Int64, keyframe: Keyframe)] = []
    public var pendingTemporaryPoseWarning: String?
    public var isTextFieldFocused: Bool = false

    private var playbackTask: Task<Void, Never>?
    private var playbackStartTime: CFAbsoluteTime = 0.0
    private var playbackStartFrame: Int = 0
    private var playbackFrameCounter: Int = 0
    private var playbackFPSWindowStart: CFAbsoluteTime = 0.0

    // Health, repair, migration, Metal & recovery banners
    public var isMetalAvailable: Bool = true
    public var metalFailureMessage: String?
    public var wasMigratedFromVersion: String?
    public var recoveryProtectionWarning: String?
    public private(set) var diagnostics: [DiagnosticItem] = []
    public var selectedDiagnostic: DiagnosticItem?
    public var statusBannerMessage: String?
    public var highlightedModifierID: ModifierID?

    // Sheets / overlays driven by document state
    public var isCommandPalettePresented: Bool = false
    public var isShortcutOverlayPresented: Bool = false
    public var showImageLinks = false
    public var activeExchangeSheet: ExchangeSheetKind?

    // V1.6 Procedural Geometry & Shader Node Graph Editor state
    public var isNodeEditorOpen: Bool = false
    public var nodeEditorMode: NodeEditorMode = .geometry
    public var activeNodeShaderMaterialID: MaterialID? = nil

    // Document callbacks wired by MacPolyDocument
    public var onCommittedRevisionChanged: ((DocumentSnapshot) -> Void)?
    public var onRequestSaveCopy: (() -> Bool)?
    public var onDirtyStateChanged: ((Bool) -> Void)?
    public var onRequestViewportRedraw: (() -> Void)?

    // Measurement two-point tool state
    public var measurePointA: SIMD3<Double>?
    public var measurePointB: SIMD3<Double>?

    // V9.1 Proportional Editing (Soft Selection) state for Edit Mode (O hotkey + Falloff + Radius)
    public var proportionalEditingEnabled: Bool = false
    public var proportionalRadius: Double = 0.75
    public var proportionalFalloff: FalloffMode = .smooth

    // Internal guard against re-entrant NSUndoManager callbacks
    private var isPerformingUndoRedo: Bool = false

    public enum ExchangeSheetKind: Identifiable, Sendable {
        case exportGLB(currentPose: Bool)
        case exportUSDZ(currentPose: Bool)
        case importGLB
        case exportOBJ
        case importOBJ

        public var id: String {
            switch self {
            case .exportGLB(let pose): return pose ? "exportGLBPose" : "exportGLB"
            case .exportUSDZ(let pose): return pose ? "exportUSDZPose" : "exportUSDZ"
            case .importGLB: return "importGLB"
            case .exportOBJ: return "exportOBJ"
            case .importOBJ: return "importOBJ"
            }
        }
    }

    // MARK: - Initialization

    public init(
        initialSnapshot: DocumentSnapshot,
        preferences: UserPreferences = .shared
    ) {
        self.preferences = preferences
        self.history = TransactionHistory(initialSnapshot: initialSnapshot)
        self.evaluator = SceneEvaluator()
        self.snapshot = initialSnapshot
        self.selection = initialSnapshot.defaultInitialSelection
        self.editorCamera = EditorCameraState(persisted: preferences.lastEditorCamera)
        self.showLeftSidebar = preferences.showLeftSidebar
        self.showInspector = preferences.showInspector
        self.showTimeline = preferences.showTimeline
        self.showDiagnosticsPanel = preferences.showDiagnosticsPanel

        // Detect simulated Metal unavailability for PLAT-01 testing
        if ProcessInfo.processInfo.environment["MACPOLY_SIMULATE_NO_METAL"] == "1" {
            self.isMetalAvailable = false
            self.metalFailureMessage = PolyMetalError.noMetalDevice.localizedDescription
        }

        reevaluateScene()
    }

    // MARK: - Computed Properties

    public var isDirty: Bool { history.isDirty }
    public var canUndo: Bool { history.canUndo && !hasActivePreview }
    public var canRedo: Bool { history.canRedo && !hasActivePreview }
    public var undoLabel: String? { history.undoLabel }
    public var redoLabel: String? { history.redoLabel }
    public var hasActivePreview: Bool { modalSession != nil || activeGizmoDrag != nil || history.hasActivePreview }
    public var committedSnapshot: DocumentSnapshot { history.committedSnapshot }

    public var activeGizmoToolDisplayName: String {
        switch activeGizmoTool {
        case .select: return "Select"
        case .translate: return "Move"
        case .rotate: return "Rotate"
        case .scale: return "Scale"
        }
    }

    public var requiresRepair: Bool {
        !snapshot.repairIssues.isEmpty || snapshot.images.values.contains(where: \.isMissingOrCorrupt)
    }

    public var usedReducedSubdivision: Bool {
        currentPacket?.instances.contains(where: \.usedReducedViewportLevel) ?? false
    }

    public var activeObject: SceneObject? {
        selection.activeObjectID.flatMap { snapshot.objects[$0] }
    }

    public var activeMeshObjectData: MeshObjectData? {
        activeObject?.kind.meshData
    }

    public var activeMeshHandle: MeshHandle? {
        guard let mData = activeMeshObjectData else { return nil }
        if let override = sculptPreviewMeshOverride, override.meshID == mData.meshID {
            return override.mesh
        }
        return snapshot.meshes[mData.meshID]
    }

    public var activeMeshSharedCount: Int {
        guard let mData = activeMeshObjectData else { return 0 }
        return snapshot.meshInstanceCount(meshID: mData.meshID)
    }

    public var activeClip: AnimationClip? {
        if let id = snapshot.renderSettings.activeClipID, let clip = snapshot.clips[id] {
            return clip
        }
        let sorted = snapshot.clips.values.sorted { $0.id < $1.id }
        return sorted.first
    }

    public var activeMeshNeedsTriangulationForSculpt: Bool {
        guard let mesh = activeMeshHandle else { return false }
        for face in mesh.faces {
            if face.cornerCount != 3 { return true }
        }
        return false
    }

    public var currentCommandContext: CommandContext {
        CommandContext(
            workspace: workspace,
            mode: selection.mode,
            domain: selection.domain,
            selection: selection,
            hasActivePreview: hasActivePreview,
            isReadOnly: snapshot.isReadOnly,
            canUndo: history.canUndo,
            canRedo: history.canRedo,
            hasMetalDevice: isMetalAvailable,
            isTextFieldFocused: isTextFieldFocused
        )
    }

    public var selectionSummaryText: String {
        switch selection.mode {
        case .object:
            let count = selection.selectedObjectIDs.count
            if count == 0 { return "No selection" }
            if count == 1, let name = activeObject?.name {
                return "1 object (\(name))"
            }
            return "\(count) objects"
        case .edit:
            let domainName: String
            let count: Int
            switch selection.domain {
            case .vertex: domainName = "vert"; count = selection.selectedVertexIDs.count
            case .edge: domainName = "edge"; count = selection.selectedEdgeIDs.count
            case .face: domainName = "face"; count = selection.selectedFaceIDs.count
            }
            let objName = activeObject?.name ?? "Mesh"
            return "Edit \(objName): \(count) \(domainName)\(count == 1 ? "" : "s")"
        case .sculpt:
            let objName = activeObject?.name ?? "Mesh"
            return "Sculpt \(objName) (\(sculptSettings.brush.rawValue.capitalized))"
        }
    }

    // MARK: - Scene Evaluation & Viewport Synchronization

    public func updateViewportDiagnostics(_ diag: ViewportDiagnosticsSnapshot) {
        self.viewportDiagnostics = diag
    }

    public func handleMetalDeviceState(available: Bool, message: String?) {
        self.isMetalAvailable = available
        self.metalFailureMessage = message
        if !available && hasActivePreview {
            cancelModalSession()
        }
    }

    public func reevaluateScene() {
        refreshScene(deferred: false)
    }

    /// Lower subdivision by one level only during expensive camera motion. Once
    /// reduced, hold that level until navigation stops to avoid oscillating per frame.
    public func reevaluateNavigation(lastPresentation: ViewportPresentation?) {
        let target = 1000.0 / 60
        let prior = lastPresentation.flatMap { sample -> Double? in
            guard sample.documentID == snapshot.documentID, sample.revision == snapshot.revision else { return nil }
            return (sample.presentedTime - sample.drawTime) * 1000
        } ?? 0
        let overBudget = prior > target || lastEvaluationStats.lastEvaluationMilliseconds > target ||
            viewportDiagnostics.lastFrameDurationMs > target || lastEvaluationStats.visibleTriangleCount >= 250_000
        guard viewportDetailMode == .adaptive, !isPlaying, !hasActivePreview,
              selection.mode == .object,
              isNavigatingAtReducedDetail || (overBudget && canReduceSubdivision) else {
            reevaluateScene()
            return
        }
        refreshScene(deferred: false, navigating: true)
        detailRecovery = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard !Task.isCancelled, let self, self.isNavigatingAtReducedDetail else { return }
            self.reevaluateScene()
        }
    }

    private var canReduceSubdivision: Bool {
        currentPacket?.instances.contains { instance in
            guard instance.viewportVisible,
                  let data = snapshot.objects[instance.objectID]?.kind.meshData else { return false }
            return data.modifiers.contains { modifier in
                guard modifier.enabled, case .subdivide(let levels, let viewport, _, _) = modifier.kind else { return false }
                return min(levels, viewport ?? levels) > 0
            }
        } ?? false
    }

    public func closeEvaluation() {
        detailRecovery?.cancel()
        detailRecovery = nil
        playbackTask?.cancel()
        playbackTask = nil
        isPlaying = false
        previews.close()
        playbackEvaluation?.cancel()
        playbackEvaluation = nil
        evaluator.clearCaches()
    }

    private func refreshScene(deferred: Bool, navigating: Bool = false) {
        detailRecovery?.cancel()
        detailRecovery = nil
        let quality: EvaluationQuality = viewportDetailMode == .lockedFull ? .viewportFull :
            (navigating ? .interactive : .viewport)
        previews.cancel()
        playbackEvaluation?.cancel()
        playbackEvaluation = nil
        var evalSnapshot = history.effectiveSnapshot
        if let sculptOverride = sculptPreviewMeshOverride {
            evalSnapshot.meshes[sculptOverride.meshID] = sculptOverride.mesh
        }
        if let paintOverride = paintPreviewImageOverride {
            evalSnapshot.images[paintOverride.image.id] = paintOverride.image
            if var obj = evalSnapshot.objects[paintOverride.objectID],
               case .mesh(var mData) = obj.kind {
                if mData.materialSlots.isEmpty {
                    mData.materialSlots.append(nil)
                }
                if let matID = mData.materialSlots[0], var mat = evalSnapshot.materials[matID] {
                    if mat.baseColorTexture?.imageID != paintOverride.image.id {
                        if mat.baseColorTexture == nil {
                            mat.baseColorFactor = SIMD4<Double>(1.0, 1.0, 1.0, 1.0)
                        }
                        mat.baseColorTexture = TextureBinding(imageID: paintOverride.image.id)
                        evalSnapshot.materials[matID] = mat
                    }
                } else {
                    let previewMat = MaterialResource(
                        name: "\(obj.name) Paint Preview",
                        baseColorFactor: SIMD4<Double>(1.0, 1.0, 1.0, 1.0),
                        baseColorTexture: TextureBinding(imageID: paintOverride.image.id)
                    )
                    evalSnapshot.materials[previewMat.id] = previewMat
                    mData.materialSlots[0] = previewMat.id
                    obj.kind = .mesh(mData)
                    evalSnapshot.objects[paintOverride.objectID] = obj
                }
            }
        }
        self.snapshot = evalSnapshot
        self.selection = history.effectiveSelection

        let clipID = activeClip?.id
        let camOverride: CameraOverride?
        let camObjectID: ObjectID?
        if let sceneCamID = editorCamera.activeSceneCameraID,
           evalSnapshot.objects[sceneCamID]?.kind.cameraData != nil {
            camOverride = nil
            camObjectID = sceneCamID
        } else {
            camOverride = editorCamera.cameraOverride(aspectRatio: viewportAspectRatio)
            camObjectID = nil
        }

        if deferred {
            playbackEvaluation = previews.submit(snapshot: evalSnapshot, clipID: clipID, frame: currentFrame,
                selection: selection, cameraOverride: camOverride, cameraObjectID: camObjectID,
                aspectRatio: viewportAspectRatio, history: history, quality: quality) { [weak self] packet in
                guard let self else { return }
                self.playbackFrameCounter += 1
                self.publishScene(packet, repairIssues: evalSnapshot.repairIssues)
            }
            if let task = playbackEvaluation {
                Task { [weak self] in
                    await task.value
                    if self?.playbackEvaluation == task { self?.playbackEvaluation = nil }
                }
                return
            }
        }
        let packet = evaluator.evaluate(
            snapshot: evalSnapshot,
            clipID: clipID,
            frame: currentFrame,
            quality: quality,
            selection: selection,
            cameraOverride: camOverride,
            cameraObjectID: camObjectID,
            aspectRatio: viewportAspectRatio,
            changes: history.hasActivePreview ? history.previewSession?.latestOutcome?.changes : history.lastChanges
        )
        publishScene(packet, repairIssues: evalSnapshot.repairIssues)
    }

    private func publishScene(_ packet: RenderPacket, repairIssues: [DiagnosticItem]) {
        self.currentPacket = packet
        self.lastEvaluationStats = packet.stats

        // Merge document repair diagnostics + evaluation diagnostics
        var mergedDiags = repairIssues
        mergedDiags.append(contentsOf: packet.diagnostics)
        if let recoveryWarn = recoveryProtectionWarning {
            mergedDiags.append(DiagnosticItem(
                code: "DOC_RECOVERY_UNPROTECTED",
                severity: .warning,
                message: recoveryWarn,
                suggestedAction: "Verify disk space and permissions for Application Support/MacPoly/Recovery."
            ))
        }
        self.diagnostics = mergedDiags

        onRequestViewportRedraw?()
    }

    public func buildOverlayContext() -> ViewportOverlayContext {
        var icons: [SceneIconOverlayItem] = []
        let selectedSet = Set(selection.selectedObjectIDs)
        let pose = currentPacket?.evaluatedPose

        for oid in snapshot.objectOrder {
            guard snapshot.effectiveViewportVisible(objectID: oid),
                  let obj = snapshot.objects[oid] else { continue }
            guard let worldMat = currentPacket?.worldMatrices[oid] else { continue }
            let isSel = selectedSet.contains(oid)
            switch obj.kind {
            case .camera(let cam):
                let fl: Double
                switch cam.projection {
                case .perspective(let f): fl = pose?.cameraFocalLengths[oid] ?? f
                case .orthographic: fl = 36.0
                }
                icons.append(SceneIconOverlayItem(
                    objectID: oid,
                    kind: .camera(focalLengthMM: fl, aspectRatio: snapshot.renderSettings.aspectRatio),
                    worldMatrix: worldMat,
                    isSelected: isSel
                ))
            case .light(let light):
                let iconKind: SceneIconOverlayItem.Kind
                switch light.kind {
                case .directional: iconKind = .directionalLight
                case .point: iconKind = .pointLight
                case .spot(_, let outer): iconKind = .spotLight(outerConeRadians: outer * .pi / 180.0)
                case .area(let width, let height): iconKind = .areaLight(width: width, height: height)
                }
                icons.append(SceneIconOverlayItem(
                    objectID: oid,
                    kind: iconKind,
                    worldMatrix: worldMat,
                    isSelected: isSel
                ))
            case .empty:
                icons.append(SceneIconOverlayItem(
                    objectID: oid,
                    kind: .empty,
                    worldMatrix: worldMat,
                    isSelected: isSel
                ))
            case .mesh:
                break
            }
        }

        var gizmo: GizmoOverlayState? = nil
        if overlayOptions.showGizmos && selection.mode != .sculpt {
            let effectiveTool: GizmoToolKind
            if case .transform(let kind, _, _, _, _, _, _, _, _, _) = modalSession {
                switch kind {
                case .move: effectiveTool = .translate
                case .rotate: effectiveTool = .rotate
                case .scale: effectiveTool = .scale
                }
            } else {
                effectiveTool = activeGizmoTool
            }

            if effectiveTool != .select, let pivot = computeCurrentPivotWorld() {
                let axisFrame = activeGizmoDrag?.axisFrame ?? constraintBasisMatrix()
                let effectivePivot = activeGizmoDrag?.pivotWorld ?? pivot

                var activeAxis: Axis3D? = nil
                if let dragHandle = activeGizmoDrag?.handle {
                    switch dragHandle {
                    case .xAxis: activeAxis = .x
                    case .yAxis: activeAxis = .y
                    case .zAxis: activeAxis = .z
                    default: activeAxis = nil
                    }
                } else if case .transform(_, .axis(let a), _, _, _, _, _, _, _, _) = modalSession {
                    activeAxis = a
                }

                let worldScale: Double
                if let cam = currentPacket?.activeCamera {
                    let vpSize = SIMD2<Double>(
                        max(Double(viewportSizePoints.width), 1.0),
                        max(Double(viewportSizePoints.height), 1.0)
                    )
                    worldScale = GizmoController.gizmoWorldScale(
                        pivotWorld: effectivePivot,
                        camera: cam,
                        viewportSizePoints: vpSize
                    )
                } else {
                    let camDist = simd_length(editorCamera.eyePosition - effectivePivot)
                    worldScale = max(0.3, min(3.0, camDist * 0.14))
                }

                let gizmoKind: GizmoKind
                switch effectiveTool {
                case .select: gizmoKind = .none
                case .translate: gizmoKind = .translate
                case .rotate: gizmoKind = .rotate
                case .scale: gizmoKind = .scale
                }

                var overlayGizmo = GizmoOverlayState(
                    kind: gizmoKind,
                    worldPosition: effectivePivot,
                    worldOrientation: axisFrame,
                    scale: worldScale,
                    activeAxis: activeAxis
                )
                overlayGizmo.tool = effectiveTool
                overlayGizmo.activeHandle = activeGizmoDrag?.handle
                overlayGizmo.hoveredHandle = hoveredGizmoHandle
                overlayGizmo.axisFrame = axisFrame
                overlayGizmo.worldScale = worldScale
                gizmo = overlayGizmo
            }
        }

        var heatmapPoints: [WeightHeatmapPoint] = []
        if showWeightHeatmap,
           let activeOID = selection.activeObjectID,
           let activeObj = snapshot.objects[activeOID],
           case .mesh(let mData) = activeObj.kind,
           let binding = mData.skinBinding,
           let mesh = snapshot.meshes[mData.meshID],
           let worldMat = currentPacket?.worldMatrices[activeOID] {
            let verts = Array(mesh.vertices)
            let step = max(1, verts.count / 2500)
            heatmapPoints.reserveCapacity(min(verts.count, 2500))
            for i in stride(from: 0, to: verts.count, by: step) {
                let v = verts[i]
                let wp4 = worldMat * SIMD4<Double>(v.position.x, v.position.y, v.position.z, 1.0)
                let w = binding.weight(forVertexID: v.id, jointIndex: weightHeatmapJointIndex)
                heatmapPoints.append(WeightHeatmapPoint(worldPosition: SIMD3<Double>(wp4.x, wp4.y, wp4.z), weight: w))
            }
        }

        return ViewportOverlayContext(
            options: overlayOptions,
            selection: selection,
            gizmo: gizmo,
            brushCursor: selection.mode == .sculpt ? activeBrushCursor : nil,
            snapMarker: activeSnapMarker,
            sceneIcons: icons,
            weightHeatmapPoints: heatmapPoints,
            show3DCursor: overlayOptions.showOrigin,
            highContrast: preferences.effectiveHighContrast
        )
    }

    /// V1.9 One-Click Mesh Auto-Repair for the active mesh object (full undo support).
    @discardableResult
    public func autoRepairActiveMesh(
        weldTolerance: Double = 1e-5,
        fillHoles: Bool = true,
        maxHoleEdges: UInt32 = 32,
        recalculateNormals: Bool = true
    ) -> MeshHandle.MeshRepairReport? {
        guard let oid = selection.activeObjectID,
              let obj = snapshot.objects[oid],
              case .mesh(let mData) = obj.kind,
              let baseMesh = snapshot.meshes[mData.meshID] else {
            reportTransientError("Select a mesh object before running Auto-Repair.")
            return nil
        }
        switch baseMesh.autoRepair(
            weldTolerance: weldTolerance,
            fillHoles: fillHoles,
            maxHoleEdges: maxHoleEdges,
            recalculateNormals: recalculateNormals
        ) {
        case .success(let (repaired, report)):
            let ok = commit(.replaceMesh(meshID: mData.meshID, newMesh: repaired, label: "Auto-Repair Mesh"))
            if ok {
                let sealStr = report.isWatertightAfter ? "Watertight" : "\(report.openBoundaryEdgesAfter) open edges"
                statusBannerMessage = "Auto-Repaired '\(obj.name)': welded \(report.weldedVertices)v, cleaned \(report.removedDegenerateFaces + report.removedDuplicateFaces)f, filled \(report.filledHoles) holes, flipped \(report.flippedFaces)f (\(sealStr))"
            }
            return ok ? report : nil
        case .failure(let err):
            reportTransientError("Auto-Repair failed: \(err.localizedDescription)")
            return nil
        }
    }

    /// V2.0 Replace active document snapshot from a USD/USDZ import.
    public func replaceDocumentFromImport(snapshot newSnapshot: DocumentSnapshot) {
        self.snapshot = newSnapshot
        self.selection = newSnapshot.defaultInitialSelection
        self.reevaluateScene()
    }

    /// V2.0 Run deterministic rigid-body drop simulation on visible mesh objects and bake into an undoable AnimationClip.
    public func simulateAndBakeRigidBodies(frameCount: Int = 60, fps: Int = 24) {
        let meshIDs = snapshot.objectOrder.filter { oid in
            guard let o = snapshot.objects[oid], o.viewportVisible else { return false }
            return o.kind.meshData != nil
        }
        guard !meshIDs.isEmpty else {
            reportTransientError("No visible mesh objects to simulate.")
            return
        }
        let bodies = meshIDs.map { RigidBodyConfig(objectID: $0) }
        let baked = PhysicsSimulator.simulateRigidBodies(
            snapshot: snapshot,
            bodies: bodies,
            options: RigidBodySimulationOptions(frameCount: frameCount, fps: fps, clipName: "PhysicsSim")
        )
        if commit(.createClip(clip: baked.clip)) {
            statusBannerMessage = "Baked Rigid-Body Physics '\(baked.clip.name)' (\(baked.dynamicObjectCount) bodies, \(baked.totalCollisionContacts) contacts)"
        }
    }

    /// V2.0 Drape active mesh object as deterministic XPBD cloth (full undo support).
    public func drapeActiveMeshAsCloth(steps: Int = 90) {
        guard let oid = selection.activeObjectID,
              let obj = snapshot.objects[oid],
              case .mesh(let mData) = obj.kind,
              let baseMesh = snapshot.meshes[mData.meshID] else {
            reportTransientError("Select a subdivided mesh object before draping cloth.")
            return
        }
        do {
            let res = try PhysicsSimulator.simulateClothDrape(
                mesh: baseMesh,
                worldMatrix: snapshot.worldMatrix(objectID: oid),
                options: ClothSimulationOptions(steps: steps)
            )
            if commit(.replaceMesh(meshID: mData.meshID, newMesh: res.drapedMesh, label: "Simulate Cloth Drape")) {
                statusBannerMessage = String(format: "Draped Cloth '%@' (%d pinned, max disp %.3fm)", obj.name, res.pinnedVertexCount, res.maxDisplacementMeters)
            }
        } catch {
            reportTransientError("Cloth simulation failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Single Undo Authority & Committed Mutations (EDIT-01 / PLAT-02)

    @discardableResult
    public func commit(_ command: DocumentCommand, policy: OversizedEditPolicy = .warn) -> Bool {
        if hasActivePreview {
            reportTransientError("Apply (Return) or Cancel (Escape) the active '\(modalSession?.title ?? "Preview")' preview first.")
            return false
        }
        if !isMetalAvailable && isGeometryEditingCommand(command) {
            reportTransientError("Geometry editing is disabled until a valid Metal GPU device is available.")
            return false
        }

        let result = history.commit(command: command, policy: policy)
        return handleHistoryCommitResult(result, retryCommand: command)
    }

    /// Executes a `DocumentCommand` synchronously on the main actor for programmatic/MCP callers,
    /// integrating directly with `NSUndoManager` and refreshing the live Metal viewport.
    @discardableResult
    public func executeCommand(
        _ command: DocumentCommand,
        label: String? = nil
    ) throws -> (snapshot: DocumentSnapshot, selection: SelectionState, diagnostics: [DiagnosticItem]) {
        if hasActivePreview {
            throw PolyCoreError.invalidPreviewState(
                "Apply or cancel the active '\(modalSession?.title ?? "Preview")' preview before running an automated command."
            )
        }
        if !isMetalAvailable && isGeometryEditingCommand(command) {
            throw PolyCoreError.invalidOperation(
                "Geometry editing is disabled until a valid Metal GPU device is available."
            )
        }

        let result = history.commit(command: command, policy: .warn)
        switch result {
        case .committed(_, _, let outcome):
            let effectiveLabel = (label?.isEmpty == false) ? label! : outcome.label
            if let um = undoManager, !isPerformingUndoRedo {
                let openedGroup = (um.groupingLevel == 0)
                if openedGroup { um.beginUndoGrouping() }
                registerNSUndoStep(label: effectiveLabel)
                if openedGroup { um.endUndoGrouping() }
            }
            if !outcome.diagnostics.isEmpty {
                statusBannerMessage = outcome.diagnostics.first?.message
            } else {
                statusBannerMessage = nil
            }
            reevaluateScene()
            onCommittedRevisionChanged?(history.committedSnapshot)
            onDirtyStateChanged?(history.isDirty)
            return (
                snapshot: history.committedSnapshot,
                selection: history.currentSelection,
                diagnostics: outcome.diagnostics
            )

        case .requiresConfirmation(let warning):
            throw PolyCoreError.invalidOperation(warning.message)

        case .failed(let error):
            reportTransientError(error.localizedDescription)
            throw error
        }
    }

    private func handleHistoryCommitResult(
        _ result: HistoryCommitResult,
        retryCommand: DocumentCommand?
    ) -> Bool {
        switch result {
        case .committed(_, _, let outcome):
            registerNSUndoStep(label: outcome.label)
            if !outcome.diagnostics.isEmpty {
                statusBannerMessage = outcome.diagnostics.first?.message
            } else {
                statusBannerMessage = nil
            }
            reevaluateScene()
            onCommittedRevisionChanged?(history.committedSnapshot)
            onDirtyStateChanged?(history.isDirty)
            return true

        case .requiresConfirmation(let warning):
            let shouldContinue = presentOversizedEditConfirmation(warning: warning)
            guard shouldContinue else { return false }
            if let retryCommand {
                let forced = history.commit(command: retryCommand, policy: .allowWithoutUndo)
                return handleHistoryCommitResult(forced, retryCommand: nil)
            } else if history.hasActivePreview {
                let forced = history.commitPreview(policy: .allowWithoutUndo)
                return handleHistoryCommitResult(forced, retryCommand: nil)
            }
            return false

        case .failed(let error):
            reportTransientError(error.localizedDescription)
            return false
        }
    }

    private func presentOversizedEditConfirmation(warning: OversizedEditWarning) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Edit Exceeds Undo History Budget"
        let mb = Double(warning.estimatedBytes) / (1024.0 * 1024.0)
        let budgetMB = Double(warning.budgetBytes) / (1024.0 * 1024.0)
        alert.informativeText = String(
            format: "The operation '%@' requires approximately %.1f MiB, exceeding the %.0f MiB undo history budget. Proceeding will clear undo history so no edits are silently lost.",
            warning.label, mb, budgetMB
        )
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Save Copy and Continue")
        let response = alert.runModal()
        if response == .alertSecondButtonReturn {
            if let saveCopy = onRequestSaveCopy {
                let saved = saveCopy()
                if !saved { return false }
            }
            undoManager?.removeAllActions()
            return true
        }
        return false
    }

    private func registerNSUndoStep(label: String) {
        guard let um = undoManager, !isPerformingUndoRedo else { return }
        um.registerUndo(withTarget: self) { target in
            target.performUndoFromNSUndoManager()
        }
        um.setActionName(label)
    }

    private func performUndoFromNSUndoManager() {
        guard !isPerformingUndoRedo else { return }
        isPerformingUndoRedo = true
        defer { isPerformingUndoRedo = false }
        let label = history.undoLabel ?? "Edit"
        if case .success = history.undo() {
            undoManager?.registerUndo(withTarget: self) { target in
                target.performRedoFromNSUndoManager()
            }
            undoManager?.setActionName(label)
            reevaluateScene()
            onCommittedRevisionChanged?(history.committedSnapshot)
            onDirtyStateChanged?(history.isDirty)
        }
    }

    private func performRedoFromNSUndoManager() {
        guard !isPerformingUndoRedo else { return }
        isPerformingUndoRedo = true
        defer { isPerformingUndoRedo = false }
        let label = history.redoLabel ?? "Edit"
        if case .success = history.redo() {
            undoManager?.registerUndo(withTarget: self) { target in
                target.performUndoFromNSUndoManager()
            }
            undoManager?.setActionName(label)
            reevaluateScene()
            onCommittedRevisionChanged?(history.committedSnapshot)
            onDirtyStateChanged?(history.isDirty)
        }
    }

    public func performUndo() {
        if hasActivePreview {
            reportTransientError("Apply or cancel the active preview before undoing.")
            return
        }
        if let um = undoManager, um.canUndo {
            um.undo()
            return
        }
        if case .success = history.undo() {
            reevaluateScene()
            onCommittedRevisionChanged?(history.committedSnapshot)
            onDirtyStateChanged?(history.isDirty)
        }
    }

    public func performRedo() {
        if hasActivePreview {
            reportTransientError("Apply or cancel the active preview before redoing.")
            return
        }
        if let um = undoManager, um.canRedo {
            um.redo()
            return
        }
        if case .success = history.redo() {
            reevaluateScene()
            onCommittedRevisionChanged?(history.committedSnapshot)
            onDirtyStateChanged?(history.isDirty)
        }
    }

    /// Undoes the last committed edit, throwing if no undo step is available or a live preview is active.
    public func performUndoThrowing() throws -> (snapshot: DocumentSnapshot, selection: SelectionState) {
        if hasActivePreview {
            throw PolyCoreError.invalidPreviewState("Apply or cancel the active preview before undoing.")
        }
        guard history.canUndo else {
            throw PolyCoreError.invalidOperation("Nothing to undo.")
        }
        if let um = undoManager, um.canUndo {
            um.undo()
            return (snapshot: history.committedSnapshot, selection: history.currentSelection)
        }
        switch history.undo() {
        case .success:
            reevaluateScene()
            onCommittedRevisionChanged?(history.committedSnapshot)
            onDirtyStateChanged?(history.isDirty)
            return (snapshot: history.committedSnapshot, selection: history.currentSelection)
        case .failure(let error):
            throw error
        }
    }

    /// Redoes the last undone edit, throwing if no redo step is available or a live preview is active.
    public func performRedoThrowing() throws -> (snapshot: DocumentSnapshot, selection: SelectionState) {
        if hasActivePreview {
            throw PolyCoreError.invalidPreviewState("Apply or cancel the active preview before redoing.")
        }
        guard history.canRedo else {
            throw PolyCoreError.invalidOperation("Nothing to redo.")
        }
        if let um = undoManager, um.canRedo {
            um.redo()
            return (snapshot: history.committedSnapshot, selection: history.currentSelection)
        }
        switch history.redo() {
        case .success:
            reevaluateScene()
            onCommittedRevisionChanged?(history.committedSnapshot)
            onDirtyStateChanged?(history.isDirty)
            return (snapshot: history.committedSnapshot, selection: history.currentSelection)
        case .failure(let error):
            throw error
        }
    }

    /// Replaces the current non-dirtying selection state and refreshes viewport overlays.
    public func setSelectionDirectly(_ newSelection: SelectionState) {
        if hasActivePreview {
            cancelGizmoPreview()
            cancelModalSession()
        }
        history.updateSelection(newSelection)
        reevaluateScene()
    }

    private func isGeometryEditingCommand(_ command: DocumentCommand) -> Bool {
        switch command {
        case .replaceMesh, .addPrimitive, .applyModifiersThrough, .applyObjectTransform:
            return true
        default:
            return false
        }
    }

    public func replaceLoadedSnapshot(_ loaded: PackageLoadResult) {
        cancelGizmoPreview()
        cancelModalSession()
        cancelSculptStroke()
        cancelTexturePaintStroke()
        stopTurntable()
        closePieMenu()
        // Re-sync TransactionHistory by replacing via new state? Since history is `let`,
        // MacPolyDocument creates a fresh DocumentEditorState on Revert/Reload!
        self.wasMigratedFromVersion = loaded.wasMigrated ? (loaded.migratedFromVersion ?? "0.9") : nil
        reevaluateScene()
    }

    // MARK: - Selection & Mode Switching (Non-Dirtying per EDIT-01 / UI-01)

    public func updateSelection(_ mutate: (inout SelectionState) -> Void) {
        if hasActivePreview {
            reportTransientError("Apply (Return) or Cancel (Escape) the active '\(modalSession?.title ?? "Preview")' preview before changing selection.")
            return
        }
        var next = history.currentSelection
        mutate(&next)
        history.updateSelection(next)
        reevaluateScene()
    }

    public func setWorkspace(_ newWorkspace: WorkspaceKind) {
        workspace = newWorkspace
        switch newWorkspace {
        case .sculpt:
            if selection.mode != .sculpt, activeMeshHandle != nil {
                setInteractionMode(.sculpt)
            }
        case .animate:
            showTimeline = true
        case .model, .uvMaterials, .render:
            if selection.mode == .sculpt {
                setInteractionMode(.object)
            }
        }
        reevaluateScene()
    }

    public func setInteractionMode(_ newMode: InteractionMode) {
        if hasActivePreview {
            reportTransientError("Apply (Return) or Cancel (Escape) the active preview before switching modes.")
            return
        }
        if newMode != .object {
            guard isMetalAvailable else {
                reportTransientError("Geometry editing is disabled until a valid Metal device is available.")
                return
            }
            guard let activeObj = activeObject, activeObj.kind.meshData != nil else {
                reportTransientError("Select a mesh object before entering \(newMode.rawValue.capitalized) mode.")
                return
            }
            if snapshot.effectiveLocked(objectID: activeObj.id) {
                reportTransientError("Unlock '\(activeObj.name)' before editing.")
                return
            }
        }
        var next = history.currentSelection
        next.mode = newMode
        if newMode == .object {
            next.clearComponentSelection()
        }
        history.updateSelection(next)
        if newMode == .sculpt {
            activeTool = .sculpt
        } else if activeTool == .sculpt {
            activeTool = .select
        }
        reevaluateScene()
    }

    public func toggleEditMode() {
        setInteractionMode(selection.mode == .edit ? .object : .edit)
    }

    public func setComponentDomain(_ domain: ComponentDomain) {
        if hasActivePreview {
            reportTransientError("Apply or cancel the active preview before changing component domain.")
            return
        }
        guard selection.mode == .edit else {
            reportTransientError("Enter Edit mode (Tab) to switch component domains.")
            return
        }
        var next = history.currentSelection
        next.domain = domain
        history.updateSelection(next)
        reevaluateScene()
    }

    public func selectAll() {
        updateSelection { sel in
            switch sel.mode {
            case .object:
                let selectable = snapshot.objectOrder.filter {
                    snapshot.effectiveViewportVisible(objectID: $0) && !snapshot.effectiveLocked(objectID: $0)
                }
                sel.selectedObjectIDs = selectable
                sel.activeObjectID = selectable.last
            case .edit:
                guard let mesh = activeMeshHandle else { return }
                switch sel.domain {
                case .vertex:
                    sel.selectedVertexIDs = Set(mesh.vertices.map(\.id))
                    sel.activeElementID = sel.selectedVertexIDs.first
                case .edge:
                    sel.selectedEdgeIDs = Set(mesh.edges.map(\.id))
                    sel.activeElementID = sel.selectedEdgeIDs.first
                case .face:
                    sel.selectedFaceIDs = Set(mesh.faces.map(\.id))
                    sel.activeElementID = sel.selectedFaceIDs.first
                }
            case .sculpt:
                break
            }
        }
    }

    public func invertSelection() {
        updateSelection { sel in
            switch sel.mode {
            case .object:
                let all = snapshot.objectOrder.filter {
                    snapshot.effectiveViewportVisible(objectID: $0) && !snapshot.effectiveLocked(objectID: $0)
                }
                let current = Set(sel.selectedObjectIDs)
                let inverted = all.filter { !current.contains($0) }
                sel.selectedObjectIDs = inverted
                sel.activeObjectID = inverted.last
            case .edit:
                guard let mesh = activeMeshHandle else { return }
                switch sel.domain {
                case .vertex:
                    let all = Set(mesh.vertices.map(\.id))
                    sel.selectedVertexIDs = all.subtracting(sel.selectedVertexIDs)
                    sel.activeElementID = sel.selectedVertexIDs.first
                case .edge:
                    let all = Set(mesh.edges.map(\.id))
                    sel.selectedEdgeIDs = all.subtracting(sel.selectedEdgeIDs)
                    sel.activeElementID = sel.selectedEdgeIDs.first
                case .face:
                    let all = Set(mesh.faces.map(\.id))
                    sel.selectedFaceIDs = all.subtracting(sel.selectedFaceIDs)
                    sel.activeElementID = sel.selectedFaceIDs.first
                }
            case .sculpt:
                break
            }
        }
    }

    public func clearSelection() {
        updateSelection { sel in
            if sel.mode == .object {
                sel.selectedObjectIDs.removeAll()
                sel.activeObjectID = nil
            } else {
                sel.clearComponentSelection()
            }
        }
    }

    public func selectEdgeLoop(startEdgeID: UInt64, additive: Bool) {
        guard let mesh = activeMeshHandle else { return }
        switch mesh.selectLoop(startEdgeID: startEdgeID) {
        case .success(let loopIDs):
            updateSelection { sel in
                sel.domain = .edge
                if additive {
                    sel.selectedEdgeIDs.formUnion(loopIDs)
                } else {
                    sel.selectedEdgeIDs = Set(loopIDs)
                }
                sel.activeElementID = startEdgeID
            }
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    public func selectEdgeRing(startEdgeID: UInt64) {
        guard let mesh = activeMeshHandle else { return }
        switch mesh.selectRing(startEdgeID: startEdgeID) {
        case .success(let ids):
            updateSelection { sel in
                sel.domain = .edge
                sel.selectedEdgeIDs = Set(ids)
                sel.activeElementID = startEdgeID
            }
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    public func growOrShrinkSelection(grow: Bool) {
        guard selection.mode == .edit, let mesh = activeMeshHandle else { return }
        let domain = MeshDomain(componentDomain: selection.domain)
        let currentIDs = currentSelectedComponentIDs()
        guard !currentIDs.isEmpty else { return }
        let res = grow ? mesh.selectGrow(domain: domain, ids: currentIDs) : mesh.selectShrink(domain: domain, ids: currentIDs)
        switch res {
        case .success(let updated):
            applySelectedComponentIDs(Set(updated))
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    public func selectConnectedComponents() {
        guard selection.mode == .edit, let mesh = activeMeshHandle else { return }
        let domain = MeshDomain(componentDomain: selection.domain)
        let currentIDs = currentSelectedComponentIDs()
        guard !currentIDs.isEmpty else { return }
        switch mesh.selectConnected(domain: domain, ids: currentIDs) {
        case .success(let updated):
            applySelectedComponentIDs(Set(updated))
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    private func currentSelectedComponentIDs() -> [UInt64] {
        switch selection.domain {
        case .vertex: return Array(selection.selectedVertexIDs).sorted()
        case .edge: return Array(selection.selectedEdgeIDs).sorted()
        case .face: return Array(selection.selectedFaceIDs).sorted()
        }
    }

    private func applySelectedComponentIDs(_ ids: Set<UInt64>) {
        updateSelection { sel in
            switch sel.domain {
            case .vertex: sel.selectedVertexIDs = ids
            case .edge: sel.selectedEdgeIDs = ids
            case .face: sel.selectedFaceIDs = ids
            }
            sel.activeElementID = ids.min()
        }
    }

    // MARK: - Camera Navigation & Framing (UI-02 / SURF-03)

    public func persistEditorCamera() {
        preferences.lastEditorCamera = editorCamera.persisted
    }

    public func evaluatedBounds(_ ids: [ObjectID]) -> BoundingBox3d {
        guard let packet = currentPacket, !packet.hasBlockingErrors else { return .empty }
        let selected = Set(ids)
        var bounds = BoundingBox3d.empty
        var found = Set<ObjectID>()
        for instance in packet.instances where selected.contains(instance.objectID) {
            bounds = bounds.union(instance.worldBounds)
            found.insert(instance.objectID)
        }
        for oid in selected.subtracting(found) {
            if let world = packet.worldMatrices[oid] { bounds = bounds.expanded(by: world.transformPoint(.zero)) }
        }
        return bounds
    }

    public func frameSelection() {
        var bounds = BoundingBox3d.empty
        if selection.mode == .edit, let activeID = selection.activeObjectID, let mesh = activeMeshHandle {
            guard let wm = currentPacket?.worldMatrices[activeID] else { return }
            let vIDs = selectedVerticesForCurrentDomain(in: mesh)
            if !vIDs.isEmpty {
                for vid in vIDs {
                    if let v = mesh.findVertex(id: vid) {
                        bounds = bounds.expanded(by: wm.transformPoint(SIMD3<Double>(pgVec3d: v.position)))
                    }
                }
            }
        }
        if !bounds.isValid && !selection.selectedObjectIDs.isEmpty {
            bounds = evaluatedBounds(Array(selection.selectedObjectIDs))
        }
        if !bounds.isValid {
            bounds = currentPacket?.sceneBounds ?? .empty
        }
        editorCamera.frame(bounds: bounds, marginFraction: 0.10, aspectRatio: viewportAspectRatio)
        persistEditorCamera()
        reevaluateScene()
    }

    public func frameVisibleScene() {
        let visibleIDs = snapshot.objectOrder.filter { snapshot.effectiveViewportVisible(objectID: $0) }
        var bounds = evaluatedBounds(visibleIDs)
        if !bounds.isValid, let packetBounds = currentPacket?.sceneBounds, packetBounds.isValid {
            bounds = packetBounds
        }
        editorCamera.frame(bounds: bounds, marginFraction: 0.10, aspectRatio: viewportAspectRatio)
        persistEditorCamera()
        reevaluateScene()
    }

    public func alignCamera(to preset: AxisViewPreset) {
        stopTurntable()
        editorCamera.align(to: preset)
        persistEditorCamera()
        reevaluateScene()
    }

    // MARK: - Interactive 3D Gizmo Controls & Live Drag Preview (V1.1)

    public func setActiveGizmoTool(_ tool: GizmoToolKind) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview before switching gizmo tools.")
            return
        }
        activeGizmoTool = tool
        hoveredGizmoHandle = nil
        switch tool {
        case .select: activeTool = .select
        case .translate: activeTool = .move
        case .rotate: activeTool = .rotate
        case .scale: activeTool = .scale
        }
        onRequestViewportRedraw?()
    }

    public func updateHoveredGizmoHandle(_ handle: GizmoHandle?) {
        guard hoveredGizmoHandle != handle else { return }
        hoveredGizmoHandle = handle
        onRequestViewportRedraw?()
    }

    @discardableResult
    public func beginGizmoPreview(session: GizmoDragSession) -> Bool {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return false
        }
        guard isMetalAvailable else {
            reportTransientError("Editing is disabled until a valid Metal device is available.")
            return false
        }

        let label = gizmoActionLabel(for: session.tool)

        if selection.mode == .object {
            guard !selection.selectedObjectIDs.isEmpty else { return false }
            for oid in selection.selectedObjectIDs {
                if snapshot.effectiveLocked(objectID: oid) {
                    reportTransientError("Cannot transform locked object '\(snapshot.objects[oid]?.name ?? oid.uuidString)'.")
                    return false
                }
            }
            var captured: [ObjectID: Transform] = [:]
            for oid in selection.selectedObjectIDs {
                if let obj = history.committedSnapshot.objects[oid] {
                    captured[oid] = obj.transform
                }
            }
            guard !captured.isEmpty else { return false }
            guard case .success = history.beginPreview(label: label) else { return false }

            gizmoBaseTransforms = captured
            gizmoBaseVertexIDs = []
            gizmoEditObjectID = nil
            gizmoEditMeshID = nil
            activeGizmoDrag = session
            activeGizmoReadout = nil
            hoveredGizmoHandle = session.handle
            onRequestViewportRedraw?()
            return true
        } else if selection.mode == .edit {
            guard let activeID = selection.activeObjectID,
                  let obj = history.committedSnapshot.objects[activeID],
                  case .mesh(let mData) = obj.kind,
                  let baseMesh = history.committedSnapshot.meshes[mData.meshID] else {
                return false
            }
            let vertIDs = selectedVerticesForCurrentDomain(in: baseMesh)
            guard !vertIDs.isEmpty else { return false }
            guard case .success = history.beginPreview(label: "\(label) Components") else { return false }

            gizmoBaseTransforms = [:]
            gizmoBaseVertexIDs = vertIDs
            gizmoEditObjectID = activeID
            gizmoEditMeshID = mData.meshID
            activeGizmoDrag = session
            activeGizmoReadout = nil
            hoveredGizmoHandle = session.handle
            onRequestViewportRedraw?()
            return true
        }

        return false
    }

    public func updateGizmoPreview(delta: GizmoDragDelta) {
        guard let session = activeGizmoDrag else { return }
        activeGizmoReadout = delta.readoutLabel
        let label = gizmoActionLabel(for: session.tool)

        if selection.mode == .object {
            let baseSnap = history.committedSnapshot
            var updated: [ObjectID: Transform] = [:]

            for (oid, baseT) in gizmoBaseTransforms {
                var nextT = baseT
                let parentID = baseSnap.objects[oid]?.parentID
                let parentWorld = parentID.map { baseSnap.worldMatrix(objectID: $0) }
                let invParentWorld = parentWorld?.inverse

                switch session.tool {
                case .translate:
                    let localDelta = invParentWorld?.transformDirection(delta.translationDelta) ?? delta.translationDelta
                    nextT.translation = baseT.translation + localDelta

                case .rotate:
                    let qWorld = Quatd(axis: delta.rotationAxis, angleRadians: delta.rotationAngleRadians)
                    if let pWorld = parentWorld {
                        let baseWorld = baseSnap.worldMatrix(objectID: oid)
                        let toOrigin = Transform(translation: -session.pivotWorld).matrix
                        let fromOrigin = Transform(translation: session.pivotWorld).matrix
                        let rotMat = Transform(rotation: qWorld).matrix
                        let newWorld: simd_double4x4
                        if pivotMode == .individualOrigins {
                            let objOrigin = baseWorld.transformPoint(.zero)
                            let t0 = Transform(translation: -objOrigin).matrix
                            let t1 = Transform(translation: objOrigin).matrix
                            newWorld = t1 * rotMat * t0 * baseWorld
                        } else {
                            newWorld = fromOrigin * rotMat * toOrigin * baseWorld
                        }
                        if let reparented = try? Transform.reparent(worldMatrix: newWorld, newParentWorld: pWorld) {
                            nextT = reparented
                        }
                    } else {
                        nextT.rotation = (qWorld * baseT.rotation).normalized() ?? baseT.rotation
                        if pivotMode != .individualOrigins {
                            let offset = baseT.translation - session.pivotWorld
                            nextT.translation = session.pivotWorld + qWorld.rotate(offset)
                        }
                    }

                case .scale:
                    let sf = SIMD3<Double>(
                        abs(delta.scaleFactor.x) < 1e-4 ? (delta.scaleFactor.x < 0 ? -1e-4 : 1e-4) : delta.scaleFactor.x,
                        abs(delta.scaleFactor.y) < 1e-4 ? (delta.scaleFactor.y < 0 ? -1e-4 : 1e-4) : delta.scaleFactor.y,
                        abs(delta.scaleFactor.z) < 1e-4 ? (delta.scaleFactor.z < 0 ? -1e-4 : 1e-4) : delta.scaleFactor.z
                    )
                    nextT.scale = SIMD3<Double>(
                        baseT.scale.x * sf.x,
                        baseT.scale.y * sf.y,
                        baseT.scale.z * sf.z
                    )
                    if pivotMode != .individualOrigins {
                        let baseWorldPos = baseSnap.worldMatrix(objectID: oid).transformPoint(.zero)
                        let offsetWorld = baseWorldPos - session.pivotWorld
                        let frameT = session.axisFrame.transpose
                        let offsetInFrame = frameT * offsetWorld
                        let scaledInFrame = SIMD3<Double>(
                            offsetInFrame.x * sf.x,
                            offsetInFrame.y * sf.y,
                            offsetInFrame.z * sf.z
                        )
                        let newWorldPos = session.pivotWorld + (session.axisFrame * scaledInFrame)
                        let worldShift = newWorldPos - baseWorldPos
                        let localShift = invParentWorld?.transformDirection(worldShift) ?? worldShift
                        nextT.translation = baseT.translation + localShift
                    }

                case .select:
                    break
                }

                updated[oid] = nextT
            }

            if !updated.isEmpty {
                _ = history.updatePreview(command: .transformObjects(transforms: updated, label: label))
                reevaluateScene()
            }
        } else if selection.mode == .edit,
                  let activeID = gizmoEditObjectID,
                  let meshID = gizmoEditMeshID,
                  let baseMesh = history.committedSnapshot.meshes[meshID] {
            let worldMat = history.committedSnapshot.worldMatrix(objectID: activeID)
            let invWorld = worldMat.inverse
            let localPivot = invWorld.transformPoint(session.pivotWorld)
            let localMat: simd_double4x4

            switch session.tool {
            case .translate:
                let localDelta = invWorld.transformDirection(delta.translationDelta)
                localMat = Transform(translation: localDelta).matrix

            case .rotate:
                let localAxis = invWorld.transformDirection(delta.rotationAxis).normalized() ?? SIMD3<Double>(0, 1, 0)
                let q = Quatd(axis: localAxis, angleRadians: delta.rotationAngleRadians)
                localMat = Transform(rotation: q).matrix

            case .scale:
                let sf = SIMD3<Double>(
                    abs(delta.scaleFactor.x) < 1e-4 ? 1e-4 : delta.scaleFactor.x,
                    abs(delta.scaleFactor.y) < 1e-4 ? 1e-4 : delta.scaleFactor.y,
                    abs(delta.scaleFactor.z) < 1e-4 ? 1e-4 : delta.scaleFactor.z
                )
                let diag = simd_double3x3(diagonal: sf)
                let worldScale3 = session.axisFrame * diag * session.axisFrame.transpose
                let localScale3 = invWorld.upperLeft3x3 * worldScale3 * worldMat.upperLeft3x3
                localMat = simd_double4x4(
                    SIMD4<Double>(localScale3.columns.0, 0),
                    SIMD4<Double>(localScale3.columns.1, 0),
                    SIMD4<Double>(localScale3.columns.2, 0),
                    SIMD4<Double>(0, 0, 0, 1)
                )

            case .select:
                localMat = matrix_identity_double4x4
            }

            switch baseMesh.transformVertices(
                vertexIDs: gizmoBaseVertexIDs,
                transform: localMat,
                pivot: localPivot,
                proportional: proportionalEditingEnabled,
                proportionalRadius: proportionalRadius,
                falloff: proportionalFalloff
            ) {
            case .success(let editRes):
                _ = history.updatePreview(command: .replaceMesh(meshID: meshID, newMesh: editRes.mesh, label: "\(label) Components"))
                reevaluateScene()
            case .failure(let err):
                statusBannerMessage = err.localizedDescription
            }
        }
    }

    @discardableResult
    public func commitGizmoPreview() -> Bool {
        guard activeGizmoDrag != nil else { return false }
        let transformedObjectIDs = Array(gizmoBaseTransforms.keys)
        clearGizmoDragState()

        let result = history.commitPreview(policy: .warn)
        let committed: Bool
        if result.isCommitted {
            committed = handleHistoryCommitResult(result, retryCommand: nil)
        } else if case .requiresConfirmation = result {
            committed = handleHistoryCommitResult(result, retryCommand: nil)
        } else {
            history.cancelPreview()
            reevaluateScene()
            committed = false
        }

        if committed && !transformedObjectIDs.isEmpty {
            let hasKeyed = transformedObjectIDs.contains { snapshot.hasTransformAnimationTracks(for: $0) }
            if hasKeyed {
                if autoKeyEnabled {
                    insertKeyframeForActiveSelection()
                } else {
                    pendingTemporaryPoseWarning = "Transformed keyed object(s) with Auto Key OFF. Press K to keyframe."
                }
            }
        }
        return committed
    }

    public func cancelGizmoPreview() {
        guard activeGizmoDrag != nil || !gizmoBaseTransforms.isEmpty || gizmoEditObjectID != nil else { return }
        clearGizmoDragState()
        history.cancelPreview()
        statusBannerMessage = nil
        reevaluateScene()
    }

    private func clearGizmoDragState() {
        activeGizmoDrag = nil
        activeGizmoReadout = nil
        activeSnapMarker = nil
        gizmoBaseTransforms = [:]
        gizmoBaseVertexIDs = []
        gizmoEditObjectID = nil
        gizmoEditMeshID = nil
    }

    private func gizmoActionLabel(for tool: GizmoToolKind) -> String {
        switch tool {
        case .select: return "Select"
        case .translate: return "Move"
        case .rotate: return "Rotate"
        case .scale: return "Scale"
        }
    }

    // MARK: - Turntable Camera Review (Non-Dirtying, 30°/s)

    public func toggleTurntable() {
        setTurntableActive(!isTurntableActive)
    }

    public func setTurntableActive(_ active: Bool) {
        if active {
            guard !isTurntableActive else { return }
            isTurntableActive = true
            editorCamera.activeSceneCameraID = nil
            turntableTask?.cancel()
            turntableTask = Task { [weak self] in
                var lastTime = CFAbsoluteTimeGetCurrent()
                let radiansPerSecond = 30.0 * .pi / 180.0
                while !Task.isCancelled {
                    guard let self, self.isTurntableActive else { break }
                    let now = CFAbsoluteTimeGetCurrent()
                    let dt = min(max(now - lastTime, 0.0), 0.1)
                    lastTime = now
                    self.editorCamera.yaw += dt * radiansPerSecond
                    self.reevaluateScene()
                    try? await Task.sleep(nanoseconds: 16_000_000)
                }
            }
        } else {
            stopTurntable()
        }
    }

    public func stopTurntable() {
        guard isTurntableActive || turntableTask != nil else { return }
        isTurntableActive = false
        turntableTask?.cancel()
        turntableTask = nil
        persistEditorCamera()
    }

    // MARK: - Quick Radial Pie Menu (Q)

    public func togglePieMenu(at origin: CGPoint? = nil) {
        if isPieMenuOpen {
            closePieMenu()
        } else if !hasActivePreview {
            pieMenuOrigin = origin
            isPieMenuOpen = true
        }
    }

    public func closePieMenu() {
        isPieMenuOpen = false
        pieMenuOrigin = nil
    }

    // MARK: - HDRI Environment Import (.hdr Radiance)

    public func importHDRIWithOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "Import Equirectangular HDRI Environment"
        panel.allowedContentTypes = [.init(filenameExtension: "hdr") ?? .data]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importHDRIEnvironment(from: url)
    }

    public func importHDRIEnvironment(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let header = try ImageHeaderInspector.inspect(
                data: data,
                expectedFormat: .hdr,
                memberName: url.lastPathComponent
            )
            let resource = PolyCore.ImageResource(
                name: url.lastPathComponent,
                format: header.format,
                width: header.width,
                height: header.height,
                encodedBytes: data,
                isMissingOrCorrupt: false
            )
            if commit(.addImage(image: resource)) {
                var nextEnv = snapshot.environment
                nextEnv.hdriImageID = resource.id
                nextEnv.hdriVisibleInBackground = true
                _ = commit(.updateEnvironment(nextEnv))
                statusBannerMessage = "Loaded HDRI '\(url.lastPathComponent)' (\(header.width)×\(header.height))."
            }
        } catch {
            reportTransientError("Failed to import HDRI '\(url.lastPathComponent)': \(error.localizedDescription)")
        }
    }

    public func toggleCameraProjection() {
        editorCamera.toggleProjection()
        persistEditorCamera()
        reevaluateScene()
    }

    public func toggleActiveSceneCameraView() {
        if editorCamera.activeSceneCameraID != nil {
            editorCamera.activeSceneCameraID = nil
        } else if let activeCam = snapshot.renderSettings.activeCameraID,
                  snapshot.objects[activeCam]?.kind.cameraData != nil {
            editorCamera.activeSceneCameraID = activeCam
        } else if let firstCam = snapshot.objectOrder.first(where: { snapshot.objects[$0]?.kind.cameraData != nil }) {
            editorCamera.activeSceneCameraID = firstCam
        } else {
            reportTransientError("Scene has no camera object. Add one from Add → Camera or Create Camera from View.")
            return
        }
        reevaluateScene()
    }

    public func createCameraFromView() {
        let camTransform = editorCamera.toWorldTransform()
        let camObj = SceneObject(
            name: makeUniqueName("Camera"),
            collectionID: snapshot.rootCollectionID,
            transform: camTransform,
            kind: .camera(editorCamera.cameraData)
        )
        if commit(.addObject(object: camObj)) {
            _ = commit(.setActiveCamera(camObj.id))
        }
    }

    public func syncLockedCameraIfNeeded() {
        guard let camID = editorCamera.activeSceneCameraID,
              let camObj = snapshot.objects[camID],
              case .camera(let camData) = camObj.kind,
              camData.lockedToView else { return }
        _ = commit(.setTransform(objectID: camID, transform: editorCamera.toWorldTransform()))
    }

    // MARK: - Modal Live Preview Tools (G/R/S, Extrude, Inset, Bevel, Loop Cut)

    public func beginModalTransform(_ kind: ModalTransformKind) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard isMetalAvailable else {
            reportTransientError("Editing is disabled until a valid Metal device is available.")
            return
        }
        if selection.mode == .object {
            guard !selection.selectedObjectIDs.isEmpty else {
                reportTransientError("Select at least one object to \(kind.rawValue.lowercased()).")
                return
            }
            for oid in selection.selectedObjectIDs {
                if snapshot.effectiveLocked(objectID: oid) {
                    reportTransientError("Cannot transform locked object '\(snapshot.objects[oid]?.name ?? oid.uuidString)'.")
                    return
                }
            }
            var baseTransforms: [ObjectID: Transform] = [:]
            for oid in selection.selectedObjectIDs {
                if let obj = snapshot.objects[oid] {
                    baseTransforms[oid] = obj.transform
                }
            }
            let pivot = computeCurrentPivotWorld() ?? .zero
            guard case .success = history.beginPreview(label: kind.rawValue) else { return }
            activeTool = toolForTransformKind(kind)
            modalSession = .transform(
                kind: kind,
                axis: .none,
                numericText: "",
                deltaValue: 0.0,
                deltaVector: .zero,
                baseTransforms: baseTransforms,
                baseVertexIDs: [],
                pivotWorld: pivot,
                proportional: false,
                proportionalRadius: 0.5
            )
            reevaluateScene()
        } else if selection.mode == .edit {
            guard let mesh = activeMeshHandle else { return }
            let vertIDs = selectedVerticesForCurrentDomain(in: mesh)
            guard !vertIDs.isEmpty else {
                reportTransientError("Select at least one vertex, edge, or face to \(kind.rawValue.lowercased()).")
                return
            }
            let pivot = computeCurrentPivotWorld() ?? .zero
            guard case .success = history.beginPreview(label: "\(kind.rawValue) Components") else { return }
            activeTool = toolForTransformKind(kind)
            modalSession = .transform(
                kind: kind,
                axis: .none,
                numericText: "",
                deltaValue: 0.0,
                deltaVector: .zero,
                baseTransforms: [:],
                baseVertexIDs: vertIDs,
                pivotWorld: pivot,
                proportional: proportionalEditingEnabled,
                proportionalRadius: proportionalRadius
            )
            reevaluateScene()
        }
    }

    public func setModalAxisConstraint(_ constraint: SnapAxisConstraint) {
        guard case .transform(let kind, _, let text, let val, let vec, let baseT, let baseV, let pivot, let prop, let propR) = modalSession else {
            return
        }
        modalSession = .transform(
            kind: kind,
            axis: constraint,
            numericText: text,
            deltaValue: val,
            deltaVector: vec,
            baseTransforms: baseT,
            baseVertexIDs: baseV,
            pivotWorld: pivot,
            proportional: prop,
            proportionalRadius: propR
        )
        applyModalTransformPreview(deltaValue: val, deltaVector: vec)
    }

    public func appendModalNumericCharacter(_ char: Character) {
        guard case .transform(let kind, let axis, var text, _, let vec, let baseT, let baseV, let pivot, let prop, let propR) = modalSession else {
            return
        }
        if char == "\u{7F}" || char == "\u{08}" {
            if !text.isEmpty { text.removeLast() }
        } else {
            text.append(char)
        }
        let parsed: Double?
        if kind == .move {
            parsed = LengthUnit.parse(text, defaultUnit: snapshot.displayUnit)
        } else {
            parsed = Double(text.trimmingCharacters(in: .whitespaces))
        }
        let nextVal = (parsed != nil && parsed!.isFinite) ? parsed! : 0.0
        modalSession = .transform(
            kind: kind,
            axis: axis,
            numericText: text,
            deltaValue: nextVal,
            deltaVector: vec,
            baseTransforms: baseT,
            baseVertexIDs: baseV,
            pivotWorld: pivot,
            proportional: prop,
            proportionalRadius: propR
        )
        if let valid = parsed, valid.isFinite {
            applyModalTransformPreview(deltaValue: valid, deltaVector: vectorForModalValue(valid, kind: kind, axis: axis))
        }
    }

    public func updateModalTransformFromDrag(worldDelta: SIMD3<Double>, scalarDelta: Double, cursorScreen: SIMD2<Double>?, viewportSize: CGSize) {
        guard case .transform(let kind, let axis, let text, _, _, let baseT, let baseV, let pivot, let prop, let propR) = modalSession else {
            return
        }
        guard text.isEmpty else { return } // Typed numeric input overrides pointer drag

        var effectiveVec = worldDelta
        var effectiveScalar = scalarDelta
        activeSnapMarker = nil

        if kind == .move {
            let rawTarget = pivot + worldDelta
            let basis = constraintBasisMatrix()
            let constrained = SnapEngine.projectOntoConstraint(target: rawTarget, origin: pivot, constraint: axis, basis: basis)
            if snapSettings.enabled {
                let candidates = SnapEngine.collectMeshCandidates(
                    from: history.committedSnapshot,
                    excludingObjectIDs: Set(selection.selectedObjectIDs),
                    viewProjection: currentPacket?.activeCamera.viewProjMatrix,
                    viewportSize: SIMD2<Double>(Double(viewportSize.width), Double(viewportSize.height)),
                    settings: snapSettings
                )
                if let snap = SnapEngine.findBestSnap(
                    rawWorldPosition: constrained,
                    referenceOrigin: pivot,
                    cursorScreenPoint: cursorScreen,
                    candidates: candidates,
                    settings: snapSettings,
                    constraint: axis,
                    constraintBasis: basis
                ) {
                    effectiveVec = snap.snappedPosition - pivot
                    activeSnapMarker = SnapMarkerOverlayState(worldPosition: snap.snappedPosition)
                } else {
                    effectiveVec = constrained - pivot
                }
            } else {
                effectiveVec = constrained - pivot
            }
            effectiveScalar = simd_length(effectiveVec)
        } else if kind == .rotate {
            if snapSettings.enabled {
                effectiveScalar = SnapEngine.snapAngleDegrees(scalarDelta, increment: snapSettings.rotationIncrementDegrees)
            }
        } else if kind == .scale {
            let factor = max(0.01, 1.0 + scalarDelta)
            if snapSettings.enabled {
                let snapped = SnapEngine.snapScale(SIMD3<Double>(repeating: factor), increment: snapSettings.scaleIncrement)
                effectiveScalar = snapped.x
            } else {
                effectiveScalar = factor
            }
        }

        modalSession = .transform(
            kind: kind,
            axis: axis,
            numericText: text,
            deltaValue: effectiveScalar,
            deltaVector: effectiveVec,
            baseTransforms: baseT,
            baseVertexIDs: baseV,
            pivotWorld: pivot,
            proportional: prop,
            proportionalRadius: propR
        )
        applyModalTransformPreview(deltaValue: effectiveScalar, deltaVector: effectiveVec)
    }

    private func vectorForModalValue(_ value: Double, kind: ModalTransformKind, axis: SnapAxisConstraint) -> SIMD3<Double> {
        let basis = constraintBasisMatrix()
        switch axis {
        case .axis(let a):
            return (basis * a.unitVector) * value
        case .plane(let n):
            switch n {
            case .x: return SIMD3<Double>(0, value, value)
            case .y: return SIMD3<Double>(value, 0, value)
            case .z: return SIMD3<Double>(value, value, 0)
            }
        case .none:
            if kind == .scale {
                return SIMD3<Double>(repeating: value)
            }
            return SIMD3<Double>(value, 0, 0)
        }
    }

    private func applyModalTransformPreview(deltaValue: Double, deltaVector: SIMD3<Double>) {
        guard case .transform(let kind, let axis, _, _, _, let baseTransforms, let baseVertexIDs, let pivotWorld, let prop, let propR) = modalSession else {
            return
        }

        if selection.mode == .object {
            var updated: [ObjectID: Transform] = [:]
            let baseSnap = history.committedSnapshot
            for (oid, baseT) in baseTransforms {
                var t = baseT
                switch kind {
                case .move:
                    t.translation = baseT.translation + deltaVector
                case .rotate:
                    let rotAxis: SIMD3<Double>
                    switch axis {
                    case .axis(let a): rotAxis = (constraintBasisMatrix() * a.unitVector).normalized() ?? a.unitVector
                    case .plane(let n): rotAxis = (constraintBasisMatrix() * n.unitVector).normalized() ?? n.unitVector
                    case .none: rotAxis = editorCamera.forwardVector
                    }
                    let qDelta = Quatd(axis: rotAxis, angleDegrees: deltaValue)
                    t.rotation = (qDelta * baseT.rotation).normalized() ?? baseT.rotation
                    if pivotMode != .individualOrigins {
                        let offset = baseT.translation - pivotWorld
                        t.translation = pivotWorld + qDelta.rotate(offset)
                    }
                case .scale:
                    let sFactor = abs(deltaValue) < 1e-6 ? 1.0 : deltaValue
                    var sMul = SIMD3<Double>(sFactor, sFactor, sFactor)
                    if case .axis(let a) = axis {
                        sMul = SIMD3<Double>(a == .x ? sFactor : 1.0, a == .y ? sFactor : 1.0, a == .z ? sFactor : 1.0)
                    } else if case .plane(let n) = axis {
                        sMul = SIMD3<Double>(n == .x ? 1.0 : sFactor, n == .y ? 1.0 : sFactor, n == .z ? 1.0 : sFactor)
                    }
                    t.scale = SIMD3<Double>(baseT.scale.x * sMul.x, baseT.scale.y * sMul.y, baseT.scale.z * sMul.z)
                }
                _ = baseSnap
                updated[oid] = t
            }
            if !updated.isEmpty {
                _ = history.updatePreview(command: .transformObjects(transforms: updated, label: kind.rawValue))
                reevaluateScene()
            }
        } else if selection.mode == .edit,
                  let activeID = selection.activeObjectID,
                  let obj = history.committedSnapshot.objects[activeID],
                  case .mesh(let mData) = obj.kind,
                  let baseMesh = history.committedSnapshot.meshes[mData.meshID] {
            let invWorld = history.committedSnapshot.worldMatrix(objectID: activeID).inverse
            let localPivot = invWorld.transformPoint(pivotWorld)
            let localMat: simd_double4x4
            switch kind {
            case .move:
                let localDelta = invWorld.transformDirection(deltaVector)
                localMat = Transform(translation: localDelta).matrix
            case .rotate:
                let worldAxis: SIMD3<Double>
                switch axis {
                case .axis(let a): worldAxis = (constraintBasisMatrix() * a.unitVector).normalized() ?? a.unitVector
                case .plane(let n): worldAxis = (constraintBasisMatrix() * n.unitVector).normalized() ?? n.unitVector
                case .none: worldAxis = editorCamera.forwardVector
                }
                let localAxis = invWorld.transformDirection(worldAxis).normalized() ?? SIMD3<Double>(0, 1, 0)
                let q = Quatd(axis: localAxis, angleDegrees: deltaValue)
                localMat = Transform(rotation: q).matrix
            case .scale:
                let sFactor = abs(deltaValue) < 1e-6 ? 1.0 : deltaValue
                var sVec = SIMD3<Double>(sFactor, sFactor, sFactor)
                if case .axis(let a) = axis {
                    sVec = SIMD3<Double>(a == .x ? sFactor : 1.0, a == .y ? sFactor : 1.0, a == .z ? sFactor : 1.0)
                }
                localMat = Transform(scale: sVec).matrix
            }
            switch baseMesh.transformVertices(
                vertexIDs: baseVertexIDs,
                transform: localMat,
                pivot: localPivot,
                proportional: prop || proportionalEditingEnabled,
                proportionalRadius: proportionalEditingEnabled ? proportionalRadius : propR,
                falloff: proportionalFalloff
            ) {
            case .success(let editRes):
                _ = history.updatePreview(command: .replaceMesh(meshID: mData.meshID, newMesh: editRes.mesh, label: "\(kind.rawValue) Components"))
                reevaluateScene()
            case .failure(let err):
                statusBannerMessage = err.localizedDescription
            }
        }
    }

    // MARK: - Modeling Live Preview Sessions (Extrude, Inset, Bevel, Loop Cut)

    public func beginExtrudePreview(initialDistance: Double = 0.25) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard selection.mode == .edit, let activeID = selection.activeObjectID else {
            reportTransientError("Enter Edit mode (Tab) and select faces to extrude.")
            return
        }
        let faces = Array(selection.selectedFaceIDs).sorted()
        guard !faces.isEmpty else {
            reportTransientError("Select at least one face before running Extrude.")
            return
        }
        guard case .success = history.beginPreview(label: "Extrude Region") else { return }
        activeTool = .extrude
        modalSession = .extrude(objectID: activeID, faceIDs: faces, distance: initialDistance)
        updateExtrudePreview(distance: initialDistance)
    }

    public func updateExtrudePreview(distance: Double) {
        guard case .extrude(let oid, let faceIDs, _) = modalSession,
              let obj = history.committedSnapshot.objects[oid],
              case .mesh(let mData) = obj.kind,
              let baseMesh = history.committedSnapshot.meshes[mData.meshID] else { return }
        modalSession = .extrude(objectID: oid, faceIDs: faceIDs, distance: distance)
        switch baseMesh.extrudeRegion(faceIDs: faceIDs, distance: distance) {
        case .success(let res):
            var nextSel = history.currentSelection
            nextSel.domain = .face
            nextSel.selectedFaceIDs = Set(res.remap.selectedResult)
            nextSel.activeElementID = res.remap.selectedResult.first
            _ = history.updatePreview(command: .replaceMesh(meshID: mData.meshID, newMesh: res.mesh, label: "Extrude Region", newSelection: nextSel))
            statusBannerMessage = res.remap.discardedSplitNormals ? "Note: Authored split normals were discarded on extruded faces." : nil
            reevaluateScene()
        case .failure(let err):
            statusBannerMessage = err.localizedDescription
        }
    }

    public func beginInsetPreview(initialThickness: Double = 0.12, depth: Double = 0.0) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard selection.mode == .edit, let activeID = selection.activeObjectID else {
            reportTransientError("Enter Edit mode (Tab) and select planar faces to inset.")
            return
        }
        let faces = Array(selection.selectedFaceIDs).sorted()
        guard !faces.isEmpty else {
            reportTransientError("Select at least one face before running Inset.")
            return
        }
        guard case .success = history.beginPreview(label: "Inset Faces") else { return }
        activeTool = .inset
        modalSession = .inset(objectID: activeID, faceIDs: faces, thickness: initialThickness, depth: depth)
        updateInsetPreview(thickness: initialThickness, depth: depth)
    }

    public func updateInsetPreview(thickness: Double, depth: Double) {
        guard case .inset(let oid, let faceIDs, _, _) = modalSession,
              let obj = history.committedSnapshot.objects[oid],
              case .mesh(let mData) = obj.kind,
              let baseMesh = history.committedSnapshot.meshes[mData.meshID] else { return }
        modalSession = .inset(objectID: oid, faceIDs: faceIDs, thickness: thickness, depth: depth)
        switch baseMesh.insetFaces(faceIDs: faceIDs, thickness: thickness, depth: depth) {
        case .success(let res):
            var nextSel = history.currentSelection
            nextSel.domain = .face
            nextSel.selectedFaceIDs = Set(res.remap.selectedResult)
            nextSel.activeElementID = res.remap.selectedResult.first
            _ = history.updatePreview(command: .replaceMesh(meshID: mData.meshID, newMesh: res.mesh, label: "Inset Faces", newSelection: nextSel))
            statusBannerMessage = nil
            reevaluateScene()
        case .failure(let err):
            statusBannerMessage = err.localizedDescription
        }
    }

    public func beginBevelPreview(initialWidth: Double = 0.08, segments: Int = 2) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard selection.mode == .edit, let activeID = selection.activeObjectID else {
            reportTransientError("Enter Edit mode (Tab) and select edges to bevel.")
            return
        }
        let edges = Array(selection.selectedEdgeIDs).sorted()
        guard !edges.isEmpty else {
            reportTransientError("Select at least one manifold edge before running Bevel.")
            return
        }
        guard case .success = history.beginPreview(label: "Bevel Edges") else { return }
        activeTool = .bevel
        modalSession = .bevel(objectID: activeID, edgeIDs: edges, width: initialWidth, segments: segments)
        updateBevelPreview(width: initialWidth, segments: segments)
    }

    public func updateBevelPreview(width: Double, segments: Int) {
        guard case .bevel(let oid, let edgeIDs, _, _) = modalSession,
              let obj = history.committedSnapshot.objects[oid],
              case .mesh(let mData) = obj.kind,
              let baseMesh = history.committedSnapshot.meshes[mData.meshID] else { return }
        let clampedSegs = min(max(segments, 1), 8)
        modalSession = .bevel(objectID: oid, edgeIDs: edgeIDs, width: width, segments: clampedSegs)
        switch baseMesh.bevelEdges(edgeIDs: edgeIDs, width: width, segments: UInt32(clampedSegs)) {
        case .success(let res):
            _ = history.updatePreview(command: .replaceMesh(meshID: mData.meshID, newMesh: res.mesh, label: "Bevel Edges"))
            statusBannerMessage = nil
            reevaluateScene()
        case .failure(let err):
            statusBannerMessage = err.localizedDescription
        }
    }

    public func beginLoopCutPreview(cuts: Int = 1, slide: Double = 0.0) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard selection.mode == .edit, let activeID = selection.activeObjectID else {
            reportTransientError("Enter Edit mode (Tab) and select an edge for Loop Cut.")
            return
        }
        guard let edgeID = selection.activeElementID ?? selection.selectedEdgeIDs.min() else {
            reportTransientError("Select a starting edge on a quad strip for Loop Cut.")
            return
        }
        guard case .success = history.beginPreview(label: "Loop Cut") else { return }
        activeTool = .loopCut
        modalSession = .loopCut(objectID: activeID, startEdgeID: edgeID, cutCount: cuts, slide: slide)
        updateLoopCutPreview(cutCount: cuts, slide: slide)
    }

    public func updateLoopCutPreview(cutCount: Int, slide: Double) {
        guard case .loopCut(let oid, let startEdgeID, _, _) = modalSession,
              let obj = history.committedSnapshot.objects[oid],
              case .mesh(let mData) = obj.kind,
              let baseMesh = history.committedSnapshot.meshes[mData.meshID] else { return }
        let clampedCuts = min(max(cutCount, 1), 32)
        let clampedSlide = min(max(slide, -0.95), 0.95)
        modalSession = .loopCut(objectID: oid, startEdgeID: startEdgeID, cutCount: clampedCuts, slide: clampedSlide)
        switch baseMesh.loopCut(startEdgeID: startEdgeID, cutCount: UInt32(clampedCuts), slide: clampedSlide) {
        case .success(let res):
            var nextSel = history.currentSelection
            nextSel.domain = .edge
            nextSel.selectedEdgeIDs = Set(res.remap.createdEdges)
            nextSel.activeElementID = res.remap.createdEdges.first
            _ = history.updatePreview(command: .replaceMesh(meshID: mData.meshID, newMesh: res.mesh, label: "Loop Cut", newSelection: nextSel))
            statusBannerMessage = nil
            reevaluateScene()
        case .failure(let err):
            statusBannerMessage = err.localizedDescription
        }
    }

    @discardableResult
    public func commitModalSession() -> Bool {
        guard modalSession != nil else { return false }
        activeSnapMarker = nil
        let result = history.commitPreview(policy: .warn)
        if result.isCommitted {
            modalSession = nil
            return handleHistoryCommitResult(result, retryCommand: nil)
        } else if case .requiresConfirmation = result {
            let ok = handleHistoryCommitResult(result, retryCommand: nil)
            if ok { modalSession = nil }
            return ok
        } else {
            // No change or invalid preview — restore cleanly
            cancelModalSession()
            return false
        }
    }

    public func cancelModalSession() {
        if activeGizmoDrag != nil {
            cancelGizmoPreview()
            return
        }
        guard modalSession != nil || history.hasActivePreview else { return }
        activeSnapMarker = nil
        modalSession = nil
        history.cancelPreview()
        statusBannerMessage = nil
        reevaluateScene()
    }

    // MARK: - Direct Edit-Mode & Object-Mode Modeling Actions (GEO-02 / SCN-03)

    public func runDirectMeshEdit(label: String, transform: (MeshHandle) -> Result<MeshEditResult, PolyCoreError>) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh(let mData) = obj.kind,
              let mesh = snapshot.meshes[mData.meshID] else {
            reportTransientError("Select a mesh object first.")
            return
        }
        switch transform(mesh) {
        case .success(let res):
            var nextSel = selection
            if !res.remap.selectedResult.isEmpty {
                switch nextSel.domain {
                case .vertex: nextSel.selectedVertexIDs = Set(res.remap.selectedResult)
                case .edge: nextSel.selectedEdgeIDs = Set(res.remap.selectedResult)
                case .face: nextSel.selectedFaceIDs = Set(res.remap.selectedResult)
                }
                nextSel.activeElementID = res.remap.selectedResult.first
            }
            if commit(.replaceMesh(meshID: mData.meshID, newMesh: res.mesh, label: label, newSelection: nextSel)) {
                if res.remap.mergedCount > 0 {
                    statusBannerMessage = "Merged \(res.remap.mergedCount) vertices."
                }
            }
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    // MARK: - V9.1 Proportional Editing & Blender Parity Edit-Mode Operations

    public func toggleProportionalEditing() {
        proportionalEditingEnabled.toggle()
        if case .transform(let kind, let axis, let text, let val, let vec, let baseT, let baseV, let pivot, _, _) = modalSession {
            modalSession = .transform(
                kind: kind,
                axis: axis,
                numericText: text,
                deltaValue: val,
                deltaVector: vec,
                baseTransforms: baseT,
                baseVertexIDs: baseV,
                pivotWorld: pivot,
                proportional: proportionalEditingEnabled,
                proportionalRadius: proportionalRadius
            )
            applyModalTransformPreview(deltaValue: val, deltaVector: vec)
        }
        statusBannerMessage = proportionalEditingEnabled
            ? "Proportional Editing ON (\(proportionalFalloff.displayName), radius \(String(format: "%.2f", proportionalRadius)) m)"
            : "Proportional Editing OFF"
    }

    public func adjustProportionalRadius(factor: Double) {
        proportionalRadius = max(0.05, min(25.0, proportionalRadius * factor))
        if case .transform(let kind, let axis, let text, let val, let vec, let baseT, let baseV, let pivot, _, _) = modalSession {
            modalSession = .transform(
                kind: kind,
                axis: axis,
                numericText: text,
                deltaValue: val,
                deltaVector: vec,
                baseTransforms: baseT,
                baseVertexIDs: baseV,
                pivotWorld: pivot,
                proportional: proportionalEditingEnabled,
                proportionalRadius: proportionalRadius
            )
            applyModalTransformPreview(deltaValue: val, deltaVector: vec)
        }
        statusBannerMessage = String(format: "Proportional Radius: %.2f m", proportionalRadius)
    }

    private func runSimpleMeshTransform(label: String, transform: (MeshHandle) -> Result<MeshHandle, PolyCoreError>) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh(let mData) = obj.kind,
              let mesh = snapshot.meshes[mData.meshID] else {
            reportTransientError("Select a mesh object first.")
            return
        }
        switch transform(mesh) {
        case .success(let newMesh):
            var nextSel = selection
            nextSel.selectedVertexIDs = []
            nextSel.selectedEdgeIDs = []
            nextSel.selectedFaceIDs = []
            nextSel.activeElementID = nil
            _ = commit(.replaceMesh(meshID: mData.meshID, newMesh: newMesh, label: label, newSelection: nextSel))
            statusBannerMessage = "\(label) applied (\(newMesh.faceCount) faces)."
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    public func pokeSelectedFaces(offset: Double = 0.0) {
        let fids = selection.mode == .edit && !selection.selectedFaceIDs.isEmpty ? Array(selection.selectedFaceIDs).sorted() : nil
        runSimpleMeshTransform(label: "Poke Faces") { $0.pokeFaces(faceIDs: fids, offset: offset) }
    }

    public func shrinkFattenSelectedVertices(distance: Double = 0.08) {
        runSimpleMeshTransform(label: distance >= 0 ? "Fatten Along Normals" : "Shrink Along Normals") { mesh in
            let vids = selection.mode == .edit ? selectedVerticesForCurrentDomain(in: mesh) : []
            return mesh.shrinkFatten(vertexIDs: vids.isEmpty ? nil : vids, distance: distance)
        }
    }

    public func smoothSelectedVertices(factor: Double = 0.5, iterations: Int = 3) {
        runSimpleMeshTransform(label: "Smooth Vertices") { mesh in
            let vids = selection.mode == .edit ? selectedVerticesForCurrentDomain(in: mesh) : []
            return mesh.smoothVertices(vertexIDs: vids.isEmpty ? nil : vids, factor: factor, iterations: iterations)
        }
    }

    public func toSphereSelectedVertices(factor: Double = 1.0) {
        runSimpleMeshTransform(label: "To Sphere") { mesh in
            let vids = selection.mode == .edit ? selectedVerticesForCurrentDomain(in: mesh) : []
            return mesh.toSphere(vertexIDs: vids.isEmpty ? nil : vids, factor: factor)
        }
    }

    public func symmetrizeActiveMesh(axis: Axis3D = .x, positiveToNegative: Bool = true) {
        runSimpleMeshTransform(label: "Symmetrize \(positiveToNegative ? "+" : "-")\(axis.rawValue.uppercased())") {
            $0.symmetrize(axis: axis, positiveToNegative: positiveToNegative)
        }
    }

    public func subdivideSelectedFaces(cuts: Int = 1) {
        let fids = selection.mode == .edit && !selection.selectedFaceIDs.isEmpty ? Array(selection.selectedFaceIDs).sorted() : nil
        runSimpleMeshTransform(label: "Subdivide Faces") { $0.subdivideFaces(faceIDs: fids, cuts: cuts) }
    }

    public func spinSelectedFaces(axis: Axis3D = .y, angleDegrees: Double = 360.0, steps: Int = 8) {
        let fids = selection.mode == .edit && !selection.selectedFaceIDs.isEmpty ? Array(selection.selectedFaceIDs).sorted() : nil
        runSimpleMeshTransform(label: "Spin Faces") { $0.spinFaces(faceIDs: fids, axis: axis, angleDegrees: angleDegrees, steps: steps) }
    }

    public func runDirectMeshOp(label: String, transform: (MeshHandle) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError>) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh(let mData) = obj.kind,
              let mesh = snapshot.meshes[mData.meshID] else {
            reportTransientError("Select a mesh object first.")
            return
        }
        switch transform(mesh) {
        case .success(let res):
            _ = commit(.replaceMesh(meshID: mData.meshID, newMesh: res.mesh, label: label))
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    public func deleteSelection() {
        if selection.mode == .edit {
            let domain = MeshDomain(componentDomain: selection.domain)
            let ids = currentSelectedComponentIDs()
            guard !ids.isEmpty else {
                reportTransientError("Select elements to delete.")
                return
            }
            runDirectMeshEdit(label: "Delete \(selection.domain.rawValue.capitalized)s") { mesh in
                mesh.deleteElements(domain: domain, elementIDs: ids)
            }
            updateSelection { $0.clearComponentSelection() }
        } else {
            guard !selection.selectedObjectIDs.isEmpty else { return }
            let hasChildren = selection.selectedObjectIDs.contains { !snapshot.childObjectIDs(of: $0).isEmpty }
            if hasChildren {
                let alert = NSAlert()
                alert.messageText = "Delete Parent Object(s)?"
                alert.informativeText = "Selected objects have children. Choose whether to delete the entire subtree or keep children in place."
                alert.addButton(withTitle: "Delete Subtree")
                alert.addButton(withTitle: "Keep Children in Place")
                alert.addButton(withTitle: "Cancel")
                let resp = alert.runModal()
                if resp == .alertFirstButtonReturn {
                    _ = commit(.deleteObjects(objectIDs: selection.selectedObjectIDs, keepChildren: false))
                } else if resp == .alertSecondButtonReturn {
                    _ = commit(.deleteObjects(objectIDs: selection.selectedObjectIDs, keepChildren: true))
                }
            } else {
                _ = commit(.deleteObjects(objectIDs: selection.selectedObjectIDs, keepChildren: false))
            }
        }
    }

    public func separateSelectedFaces() {
        guard selection.mode == .edit,
              let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh(let mData) = obj.kind,
              let mesh = snapshot.meshes[mData.meshID] else { return }
        let faces = Array(selection.selectedFaceIDs).sorted()
        guard !faces.isEmpty else {
            reportTransientError("Select faces to separate into a new object.")
            return
        }
        let newMeshID = MeshID()
        switch mesh.separateFaces(faceIDs: faces, newMeshID: newMeshID) {
        case .success(let res):
            var nextSel = selection
            nextSel.clearComponentSelection()
            if commit(.replaceMesh(meshID: mData.meshID, newMesh: res.remaining, label: "Separate Faces", newSelection: nextSel)) {
                let sepObj = SceneObject(
                    name: makeUniqueName("\(obj.name) Part"),
                    collectionID: obj.collectionID,
                    parentID: obj.parentID,
                    transform: obj.transform,
                    kind: .mesh(MeshObjectData(meshID: newMeshID, materialSlots: mData.materialSlots, modifiers: []))
                )
                _ = commit(.addObject(object: sepObj, mesh: res.separated, meshName: sepObj.name))
            }
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    public func joinSelectedObjects() {
        guard selection.mode == .object,
              selection.selectedObjectIDs.count >= 2,
              let primaryID = selection.activeObjectID,
              let primaryObj = snapshot.objects[primaryID],
              case .mesh(let primaryMeshData) = primaryObj.kind,
              var combinedMesh = snapshot.meshes[primaryMeshData.meshID] else {
            reportTransientError("Select at least two mesh objects in Object mode to Join.")
            return
        }
        let invPrimaryWorld = snapshot.worldMatrix(objectID: primaryID).inverse
        let secondaryIDs = selection.selectedObjectIDs.filter { $0 != primaryID }
        for sid in secondaryIDs {
            guard let secObj = snapshot.objects[sid], case .mesh(let secData) = secObj.kind,
                  let secMesh = snapshot.meshes[secData.meshID] else {
                reportTransientError("Join only supports mesh objects.")
                return
            }
            if !secData.modifiers.isEmpty {
                reportTransientError("Apply or remove modifiers on '\(secObj.name)' before joining.")
                return
            }
            let relMat = invPrimaryWorld * snapshot.worldMatrix(objectID: sid)
            switch combinedMesh.join(secondary: secMesh, secondaryToPrimary: relMat) {
            case .success(let res):
                combinedMesh = res.mesh
            case .failure(let err):
                reportTransientError(err.localizedDescription)
                return
            }
        }
        if commit(.replaceMesh(meshID: primaryMeshData.meshID, newMesh: combinedMesh, label: "Join Meshes")) {
            _ = commit(.deleteObjects(objectIDs: secondaryIDs, keepChildren: true))
        }
    }

    public func applyModifiersThrough(_ modifierID: ModifierID) {
        guard let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh(let mData) = obj.kind,
              let baseMesh = snapshot.meshes[mData.meshID] else { return }
        do {
            // Build live ModifierSceneContext so Boolean modifiers bake cleanly with exact world-to-local transforms!
            guard let hostWorld = currentPacket?.worldMatrices[activeID] else { return }
            var targets: [ObjectID: ModifierTargetMeshInfo] = [:]
            for mod in mData.modifiers where mod.enabled {
                if case .boolean(_, let tid) = mod.kind, let tid, tid != activeID,
                   let tObj = snapshot.objects[tid],
                   case .mesh(let tData) = tObj.kind,
                   let tMesh = snapshot.meshes[tData.meshID] {
                    guard let targetWorld = currentPacket?.worldMatrices[tid] else { return }
                    targets[tid] = ModifierTargetMeshInfo(
                        mesh: tMesh,
                        worldMatrix: targetWorld,
                        meshHash: tMesh.contentHashHex
                    )
                }
            }
            let sceneCtx = targets.isEmpty ? nil : ModifierSceneContext(hostWorldMatrix: hostWorld, targets: targets)
            let applied = try ModifierStackEvaluator.applyThrough(
                modifierID: modifierID,
                in: mData.modifiers,
                baseMesh: baseMesh,
                quality: .full,
                sceneContext: sceneCtx
            )
            _ = commit(.applyModifiersThrough(objectID: activeID, modifierID: modifierID, evaluatedMesh: applied.mesh))
        } catch {
            reportTransientError(error.localizedDescription)
        }
    }

    // MARK: - Sculpt Stroke Lifecycle (GEO-04)

    public func triangulateActiveForSculpt() {
        runDirectMeshEdit(label: "Triangulate Base Mesh") { $0.commitTriangulate() }
    }

    public func beginSculptStroke(worldPoint: SIMD3<Double>, worldNormal: SIMD3<Double>, pressure: Double) {
        guard selection.mode == .sculpt,
              isMetalAvailable,
              let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh(let mData) = obj.kind,
              let baseMesh = snapshot.meshes[mData.meshID] else { return }

        if activeMeshNeedsTriangulationForSculpt {
            reportTransientError("Sculpting requires a triangulated base mesh. Click 'Triangulate Base Mesh' in the Sculpt panel.")
            return
        }

        switch baseMesh.beginSculptSession() {
        case .success(let handle):
            activeSculptSession = handle
            activeSculptObjectID = activeID
            activeSculptMeshID = mData.meshID
            lastSculptWorldPos = worldPoint
            applySculptDab(worldPoint: worldPoint, worldNormal: worldNormal, pressure: pressure)
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    public func continueSculptStroke(worldPoint: SIMD3<Double>, worldNormal: SIMD3<Double>, pressure: Double) {
        guard activeSculptSession != nil else { return }
        let stepSpacing = max(sculptSettings.radiusMeters * 0.25, 0.005)
        if let prev = lastSculptWorldPos {
            let dist = simd_distance(prev, worldPoint)
            if dist > stepSpacing {
                let steps = min(32, Int(ceil(dist / stepSpacing)))
                for i in 1...steps {
                    let t = Double(i) / Double(steps)
                    let p = prev + (worldPoint - prev) * t
                    applySculptDab(worldPoint: p, worldNormal: worldNormal, pressure: pressure)
                }
                return
            }
        }
        applySculptDab(worldPoint: worldPoint, worldNormal: worldNormal, pressure: pressure)
    }

    private func applySculptDab(worldPoint: SIMD3<Double>, worldNormal: SIMD3<Double>, pressure: Double) {
        guard let session = activeSculptSession,
              let oid = activeSculptObjectID,
              let meshID = activeSculptMeshID else { return }

        guard let invWorld = currentPacket?.worldMatrices[oid]?.inverse else { return }
        let localPos = invWorld.transformPoint(worldPoint)
        let localPrev = invWorld.transformPoint(lastSculptWorldPos ?? worldPoint)
        let localNorm = invWorld.transformNormal(worldNormal)
        let localViewDir = invWorld.transformDirection(editorCamera.forwardVector).normalized() ?? SIMD3<Double>(0, 0, -1)
        let effPressure = sculptSettings.pressureSensitivity ? max(0.05, min(1.0, pressure)) : 1.0

        let radialN = max(1, min(16, sculptSettings.radialSymmetryCount))
        let radialAxis = sculptSettings.radialSymmetryAxis.unitVector
        var failedErr: PolyCoreError?
        for k in 0..<radialN {
            let deg = (360.0 / Double(radialN)) * Double(k)
            let q = k == 0 ? Quatd.identity : Quatd(axis: radialAxis, angleDegrees: deg)
            let rPos = k == 0 ? localPos : q.rotate(localPos)
            let rPrev = k == 0 ? localPrev : q.rotate(localPrev)
            let rNorm = k == 0 ? localNorm : q.rotate(localNorm)
            let rView = k == 0 ? localViewDir : q.rotate(localViewDir)
            if case .failure(let err) = session.dab(
                brush: sculptSettings.brush,
                worldPos: rPos,
                prevWorldPos: rPrev,
                surfaceNormal: rNorm,
                radius: sculptSettings.radiusMeters,
                strength: sculptSettings.strength,
                pressure: effPressure,
                symmetryX: sculptSettings.symmetryX,
                frontFaceOnly: sculptSettings.frontFaceOnly,
                viewDirection: rView,
                invert: sculptSettings.invert
            ) {
                failedErr = err
                break
            }
        }
        if let err = failedErr {
            statusBannerMessage = err.localizedDescription
            cancelSculptStroke()
        } else {
            lastSculptWorldPos = worldPoint
            if let liveSnap = session.snapshot() {
                sculptPreviewMeshOverride = (meshID, liveSnap)
                reevaluateScene()
            }
        }
    }

    public func applySculptMeshFilter(_ kind: SculptMeshFilterKind, strength: Double = 0.22, iterations: Int = 2) {
        guard !hasActivePreview,
              let obj = activeObject,
              case .mesh(let mData) = obj.kind,
              let mesh = snapshot.meshes[mData.meshID] else { return }
        switch mesh.applySculptFilter(kind: kind, strength: strength, iterations: iterations) {
        case .success(let updated):
            _ = commit(.replaceMesh(meshID: mData.meshID, newMesh: updated, label: "Sculpt Filter: \(kind.displayName)"))
            statusBannerMessage = "Applied \(kind.displayName) filter."
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    public func voxelRemeshActiveForSculpt(voxelSize: Double? = nil) {
        guard !hasActivePreview,
              let obj = activeObject,
              case .mesh(let mData) = obj.kind,
              let mesh = snapshot.meshes[mData.meshID] else { return }
        let vs = max(0.02, min(0.5, voxelSize ?? sculptSettings.voxelRemeshSize))
        switch mesh.voxelRemesh(voxelSize: vs, maxResolution: 128) {
        case .success(let remeshed):
            let finalMesh: MeshHandle
            if remeshed.faces.contains(where: { $0.cornerCount != 3 }),
               case .success(let tri) = remeshed.commitTriangulate() {
                finalMesh = tri.mesh
            } else {
                finalMesh = remeshed
            }
            _ = commit(.replaceMesh(meshID: mData.meshID, newMesh: finalMesh, label: "Sculpt Voxel Remesh"))
            statusBannerMessage = "Voxel remeshed (\(finalMesh.faceCount) triangles)."
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    public func endSculptStroke() {
        guard let session = activeSculptSession, let meshID = activeSculptMeshID else { return }
        activeSculptSession = nil
        activeSculptObjectID = nil
        activeSculptMeshID = nil
        lastSculptWorldPos = nil
        sculptPreviewMeshOverride = nil

        switch session.finish() {
        case .success(let res):
            let label = "Sculpt \(sculptSettings.brush.rawValue.capitalized)"
            _ = commit(.replaceMesh(meshID: meshID, newMesh: res.mesh, label: label))
        case .failure(let err):
            reportTransientError(err.localizedDescription)
            reevaluateScene()
        }
    }

    public func cancelSculptStroke() {
        activeSculptSession?.cancel()
        activeSculptSession = nil
        activeSculptObjectID = nil
        activeSculptMeshID = nil
        lastSculptWorldPos = nil
        sculptPreviewMeshOverride = nil
        reevaluateScene()
    }

    public func updateBrushCursor(worldPoint: SIMD3<Double>?, worldNormal: SIMD3<Double>?) {
        if let pt = worldPoint, let n = worldNormal {
            activeBrushCursor = BrushCursorOverlayState(
                worldPosition: pt,
                worldNormal: n,
                radiusMeters: sculptSettings.radiusMeters
            )
        } else {
            activeBrushCursor = nil
        }
        onRequestViewportRedraw?()
    }

    // MARK: - UV Authoring Helpers (SURF-01)

    public func refreshUVAnalysis() {
        guard let mesh = activeMeshHandle else {
            uvAnalysis = nil
            return
        }
        if case .success(let report) = mesh.uvAnalyze() {
            uvAnalysis = report
        }
    }

    public func creaseSelectedEdges(_ mark: Bool) {
        let edges = selection.selectedEdgeIDs.sorted()
        guard !edges.isEmpty else { return }
        let flag = UInt32(PG_EDGE_CREASE.rawValue)
        runDirectMeshOp(label: mark ? "Crease Edges" : "Clear Creases") { mesh in
            mesh.setEdgeFlags(edgeIDs: edges, setFlags: mark ? flag : 0, clearFlags: mark ? 0 : flag)
        }
    }

    public func markSelectedEdgesSeam(_ mark: Bool) {
        let edges = Array(selection.selectedEdgeIDs).sorted()
        guard !edges.isEmpty else {
            reportTransientError("Select edges in Edit mode to mark or clear UV seams.")
            return
        }
        let seamBit = UInt32(PG_EDGE_SEAM.rawValue)
        runDirectMeshOp(label: mark ? "Mark UV Seams" : "Clear UV Seams") { mesh in
            mesh.setEdgeFlags(edgeIDs: edges, setFlags: mark ? seamBit : 0, clearFlags: mark ? 0 : seamBit)
        }
    }

    public func unwrapUVLSCM() {
        let faces: [UInt64]? = selection.selectedFaceIDs.isEmpty ? nil : Array(selection.selectedFaceIDs).sorted()
        runDirectMeshOp(label: "UV Unwrap (LSCM)") { mesh in
            mesh.uvUnwrapLSCM(faceIDs: faces)
        }
        refreshUVAnalysis()
    }

    public func projectUVBox() {
        let faces: [UInt64]? = selection.selectedFaceIDs.isEmpty ? nil : Array(selection.selectedFaceIDs).sorted()
        runDirectMeshOp(label: "Box UV Projection") { $0.uvProjectBox(faceIDs: faces, scale: 1.0) }
        refreshUVAnalysis()
    }

    public func projectUVPlanar(axis: Axis3D) {
        let faces: [UInt64]? = selection.selectedFaceIDs.isEmpty ? nil : Array(selection.selectedFaceIDs).sorted()
        runDirectMeshOp(label: "Planar UV Projection (\(axis.rawValue.uppercased()))") { $0.uvProjectPlanar(faceIDs: faces, axis: axis, scale: 1.0) }
        refreshUVAnalysis()
    }

    public func projectUVCylindrical(axis: Axis3D) {
        let faces: [UInt64]? = selection.selectedFaceIDs.isEmpty ? nil : Array(selection.selectedFaceIDs).sorted()
        runDirectMeshOp(label: "Cylindrical UV Projection") { $0.uvProjectCylindrical(faceIDs: faces, axis: axis, scale: 1.0) }
        refreshUVAnalysis()
    }

    public func packUVIslands() {
        runDirectMeshOp(label: "Pack UV Islands") {
            $0.uvPackIslands(textureSize: uvOptions.packTextureSize, paddingPixels: uvOptions.packPaddingPixels)
        }
        refreshUVAnalysis()
    }

    public func equalizeUVTexelDensity() {
        runDirectMeshOp(label: "Equalize Texel Density") {
            $0.uvEqualizeTexelDensity(targetTexelsPerMeter: uvOptions.targetTexelsPerMeter, textureSize: uvOptions.packTextureSize)
        }
        refreshUVAnalysis()
    }

    public func setUVPins(pinned: Bool) {
        guard let mesh = activeMeshHandle else { return }
        var cornerIDs = Array(selection.selectedCornerIDs)
        if cornerIDs.isEmpty && !selection.selectedFaceIDs.isEmpty {
            let corners = mesh.corners
            for f in mesh.faces where selection.selectedFaceIDs.contains(f.id) {
                let start = Int(f.cornerStart)
                let end = min(start + Int(f.cornerCount), corners.count)
                for i in start..<end {
                    cornerIDs.append(corners[i].id)
                }
            }
        }
        guard !cornerIDs.isEmpty else {
            reportTransientError("Select faces or UV corners to pin or unpin.")
            return
        }
        runDirectMeshOp(label: pinned ? "Pin UV Corners" : "Unpin UV Corners") {
            $0.uvSetPins(cornerIDs: cornerIDs, pinned: pinned)
        }
    }

    // MARK: - V1.3 Advanced Modeling, Curves, 3D Text, Remeshing, Decimation & Baking

    public func add3DText(
        text: String,
        fontName: String = "Helvetica Neue Bold",
        heightMeters: Double = 1.0,
        depth: Double = 0.2,
        bevelSize: Double = 0.02
    ) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        let meshID = MeshID()
        switch Text3DGenerator.generateMesh(
            id: meshID,
            text: text,
            fontName: fontName,
            heightMeters: heightMeters,
            depth: depth,
            bevelSize: bevelSize
        ) {
        case .success(let mesh):
            let defaultMat = snapshot.materials.keys.sorted().first
            let cleanLabel = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let baseName = cleanLabel.isEmpty ? "3D Text" : "Text \(cleanLabel.prefix(16))"
            let objName = makeUniqueName(baseName)
            let obj = SceneObject(
                name: objName,
                collectionID: snapshot.rootCollectionID,
                kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [defaultMat]))
            )
            _ = commit(.addObject(object: obj, mesh: mesh, meshName: objName))
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    public func addDefaultCurveSweep() {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        let path: [SIMD3<Double>] = [
            SIMD3<Double>(-1.2, 0.0, 0.0),
            SIMD3<Double>(-0.8, 0.7, 0.25),
            SIMD3<Double>(0.0, 0.95, 0.0),
            SIMD3<Double>(0.8, 0.7, -0.25),
            SIMD3<Double>(1.2, 0.0, 0.0)
        ]
        let meshID = MeshID()
        let mesh = MeshHandle.curveSweep(
            id: meshID,
            pathPoints: path,
            closedPath: false,
            profilePoints: nil,
            defaultRadius: 0.12,
            defaultProfileSegments: 20,
            capEnds: true
        )
        guard mesh.faceCount > 0 else {
            reportTransientError("Curve Sweep generated empty geometry.")
            return
        }
        let defaultMat = snapshot.materials.keys.sorted().first
        let objName = makeUniqueName("Curve Pipe")
        let obj = SceneObject(
            name: objName,
            collectionID: snapshot.rootCollectionID,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [defaultMat]))
        )
        _ = commit(.addObject(object: obj, mesh: mesh, meshName: objName))
    }

    public func addDefaultLatheVase() {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        let profile: [SIMD2<Float>] = [
            SIMD2<Float>(0.0, 0.0),
            SIMD2<Float>(0.42, 0.0),
            SIMD2<Float>(0.48, 0.12),
            SIMD2<Float>(0.68, 0.55),
            SIMD2<Float>(0.64, 0.95),
            SIMD2<Float>(0.34, 1.35),
            SIMD2<Float>(0.30, 1.65),
            SIMD2<Float>(0.42, 1.95),
            SIMD2<Float>(0.36, 1.98),
            SIMD2<Float>(0.24, 1.65),
            SIMD2<Float>(0.24, 0.15),
            SIMD2<Float>(0.0, 0.12)
        ]
        let meshID = MeshID()
        let mesh = MeshHandle.lathe(
            id: meshID,
            profileRY: profile,
            radialSegments: 36,
            sweepRadians: 2.0 * .pi,
            capEnds: true
        )
        guard mesh.faceCount > 0 else {
            reportTransientError("Lathe Vase generated empty geometry.")
            return
        }
        let defaultMat = snapshot.materials.keys.sorted().first
        let objName = makeUniqueName("Lathe Vase")
        let obj = SceneObject(
            name: objName,
            collectionID: snapshot.rootCollectionID,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [defaultMat]))
        )
        _ = commit(.addObject(object: obj, mesh: mesh, meshName: objName))
    }

    public func applyBoolean(
        secondaryObjectID: ObjectID,
        operation: BooleanOperation,
        deleteSecondary: Bool = false
    ) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard let activeID = selection.activeObjectID,
              activeID != secondaryObjectID,
              let objA = snapshot.objects[activeID],
              case .mesh(let mDataA) = objA.kind,
              let meshA = snapshot.meshes[mDataA.meshID],
              let objB = snapshot.objects[secondaryObjectID],
              case .mesh(let mDataB) = objB.kind,
              let meshB = snapshot.meshes[mDataB.meshID] else {
            reportTransientError("Select a primary mesh and choose a different secondary mesh for Boolean.")
            return
        }

        let bToA = snapshot.worldMatrix(objectID: activeID).inverse * snapshot.worldMatrix(objectID: secondaryObjectID)
        switch meshA.boolean(with: meshB, otherToSelf: bToA, op: operation) {
        case .success(let resultMesh):
            if commit(.replaceMesh(meshID: mDataA.meshID, newMesh: resultMesh, label: "Boolean \(operation.displayName)")) {
                if deleteSecondary {
                    _ = commit(.deleteObjects(objectIDs: [secondaryObjectID], keepChildren: false))
                }
                statusBannerMessage = "Boolean \(operation.displayName) complete (\(resultMesh.faceCount) faces)."
            }
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    public func applyBisect(
        axis: Axis3D,
        clearInner: Bool,
        clearOuter: Bool,
        fillCap: Bool
    ) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh(let mData) = obj.kind,
              let mesh = snapshot.meshes[mData.meshID] else {
            reportTransientError("Select a mesh object to bisect.")
            return
        }
        let origin = mesh.bounds.isValid ? mesh.bounds.center : .zero
        let normal = axis.unitVector
        switch mesh.bisect(
            planeOrigin: origin,
            planeNormal: normal,
            clearInner: clearInner,
            clearOuter: clearOuter,
            fillCap: fillCap
        ) {
        case .success(let resultMesh):
            if commit(.replaceMesh(meshID: mData.meshID, newMesh: resultMesh, label: "Plane Bisect (\(axis.rawValue.uppercased()))")) {
                statusBannerMessage = "Bisect complete (\(resultMesh.faceCount) faces)."
            }
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    public func applyVoxelRemesh(voxelSize: Double, maxResolution: UInt32 = 128) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh(let mData) = obj.kind,
              let mesh = snapshot.meshes[mData.meshID] else {
            reportTransientError("Select a mesh object to voxel remesh.")
            return
        }
        switch mesh.voxelRemesh(voxelSize: voxelSize, maxResolution: maxResolution) {
        case .success(let resultMesh):
            if commit(.replaceMesh(meshID: mData.meshID, newMesh: resultMesh, label: "Voxel Remesh")) {
                statusBannerMessage = "Voxel Remesh complete (\(resultMesh.vertexCount) verts, \(resultMesh.faceCount) faces)."
            }
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    public func applyDecimateQEM(targetRatio: Double, preserveBoundaries: Bool = true) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh(let mData) = obj.kind,
              let mesh = snapshot.meshes[mData.meshID] else {
            reportTransientError("Select a mesh object to decimate.")
            return
        }
        switch mesh.decimateQEM(targetRatio: targetRatio, preserveBoundaries: preserveBoundaries) {
        case .success(let resultMesh):
            if commit(.replaceMesh(meshID: mData.meshID, newMesh: resultMesh, label: "QEM Decimate")) {
                statusBannerMessage = "Decimate complete (\(resultMesh.faceCount) faces)."
            }
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    public func bakeHighToLowAndAssign(
        highPolyObjectID: ObjectID,
        mapType: BakeMapType,
        resolution: Int = 1024,
        cageDistance: Double = 0.15,
        aoSamples: Int = 32
    ) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard let lowID = selection.activeObjectID,
              let lowObj = snapshot.objects[lowID],
              case .mesh(let lowData) = lowObj.kind,
              let lowMesh = snapshot.meshes[lowData.meshID],
              let highObj = snapshot.objects[highPolyObjectID],
              case .mesh(let highData) = highObj.kind,
              let highMesh = snapshot.meshes[highData.meshID] else {
            reportTransientError("Select a low-poly target mesh and pick a high-poly source mesh to bake.")
            return
        }

        let highToLow = snapshot.worldMatrix(objectID: lowID).inverse * snapshot.worldMatrix(objectID: highPolyObjectID)
        switch lowMesh.bakeMapPNG(
            from: highMesh,
            highToLow: highToLow,
            mapType: mapType,
            width: resolution,
            height: resolution,
            cageDistance: cageDistance,
            aoSamples: aoSamples,
            marginPixels: 8
        ) {
        case .success(let pngData):
            let slot: TextureMapSlot
            switch mapType {
            case .tangentNormal: slot = .normal
            case .ambientOcclusion: slot = .occlusion
            case .curvature, .height: slot = .baseColor
            }
            let image = PolyCore.ImageResource(
                name: "\(lowObj.name)_\(mapType.displayName.replacingOccurrences(of: " ", with: "")).png",
                format: .png,
                width: resolution,
                height: resolution,
                encodedBytes: pngData
            )
            if commit(.applyMaterialTexture(
                objectID: lowID,
                slotIndex: 0,
                channel: slot,
                image: image,
                label: "Bake \(mapType.displayName) Map"
            )) {
                if shadingMode == .solid || shadingMode == .wireframe {
                    shadingMode = .materialPreview
                    reevaluateScene()
                }
                statusBannerMessage = "Baked \(resolution)×\(resolution) \(mapType.displayName) map and assigned to material."
            }
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        }
    }

    // MARK: - V1.3 3D Texture Paint Stroke Lifecycle

    public func setTexturePaintMode(_ enabled: Bool) {
        if !enabled {
            cancelTexturePaintStroke()
        }
        isTexturePaintModeEnabled = enabled
        if enabled && (shadingMode == .solid || shadingMode == .wireframe) {
            shadingMode = .materialPreview
            reevaluateScene()
        }
    }

    @discardableResult
    public func beginTexturePaintStroke(
        rayOriginWorld: SIMD3<Double>,
        rayDirectionWorld: SIMD3<Double>
    ) -> Bool {
        guard isTexturePaintModeEnabled,
              isMetalAvailable,
              !hasActivePreview,
              let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh(let mData) = obj.kind,
              let mesh = snapshot.meshes[mData.meshID] else {
            return false
        }

        // Resolve or initialize the RGBA8 texture canvas from slot 0 baseColor image
        var canvas: TexturePaintCanvas
        let targetImageID: ImageID
        let targetImageName: String

        if let matID = mData.materialSlots.first ?? nil,
           let mat = snapshot.materials[matID],
           let binding = mat.baseColorTexture,
           let existingImage = snapshot.images[binding.imageID],
           let decoded = try? TexturePaintCanvas(decoding: existingImage) {
            canvas = decoded
            targetImageID = existingImage.id
            targetImageName = existingImage.name
        } else {
            var baseFill = SIMD4<Float>(0.78, 0.78, 0.78, 1.0)
            if let matID = mData.materialSlots.first ?? nil,
               let mat = snapshot.materials[matID] {
                baseFill = SIMD4<Float>(
                    Float(min(1.0, max(0.0, pow(mat.baseColorFactor.x, 1.0 / 2.2)))),
                    Float(min(1.0, max(0.0, pow(mat.baseColorFactor.y, 1.0 / 2.2)))),
                    Float(min(1.0, max(0.0, pow(mat.baseColorFactor.z, 1.0 / 2.2)))),
                    1.0
                )
            }
            canvas = TexturePaintCanvas(width: 1024, height: 1024, fillColor: baseFill)
            targetImageID = ImageID()
            targetImageName = "\(obj.name)_BaseColor.png"
        }

        guard let invWorld = currentPacket?.worldMatrices[activeID]?.inverse else { return false }
        let localOrigin = invWorld.transformPoint(rayOriginWorld)
        guard let localDir = invWorld.transformDirection(rayDirectionWorld).normalized() else {
            return false
        }

        guard let hit = canvas.paintRay(
            mesh: mesh,
            localOrigin: localOrigin,
            localDirection: localDir,
            settings: paintBrushSettings,
            previousUV: nil
        ) else {
            return false
        }

        activePaintCanvas = canvas
        activePaintObjectID = activeID
        activePaintImageID = targetImageID
        activePaintImageName = targetImageName
        activePaintMesh = mesh
        lastPaintUV = hit.uv
        paintDidModifyCanvas = true
        lastPaintPreviewRefreshTime = 0.0
        refreshTexturePaintPreview(force: true)
        return true
    }

    public func continueTexturePaintStroke(
        rayOriginWorld: SIMD3<Double>,
        rayDirectionWorld: SIMD3<Double>
    ) {
        guard var canvas = activePaintCanvas,
              let oid = activePaintObjectID,
              let mesh = activePaintMesh else { return }

        guard let invWorld = currentPacket?.worldMatrices[oid]?.inverse else { return }
        let localOrigin = invWorld.transformPoint(rayOriginWorld)
        guard let localDir = invWorld.transformDirection(rayDirectionWorld).normalized() else { return }

        if let hit = canvas.paintRay(
            mesh: mesh,
            localOrigin: localOrigin,
            localDirection: localDir,
            settings: paintBrushSettings,
            previousUV: lastPaintUV
        ) {
            activePaintCanvas = canvas
            lastPaintUV = hit.uv
            paintDidModifyCanvas = true
            refreshTexturePaintPreview(force: false)
        } else {
            lastPaintUV = nil
        }
    }

    public func endTexturePaintStroke() {
        guard var canvas = activePaintCanvas,
              let oid = activePaintObjectID,
              let imageID = activePaintImageID,
              let mesh = activePaintMesh else {
            cancelTexturePaintStroke()
            return
        }
        let imageName = activePaintImageName
        let didModify = paintDidModifyCanvas

        activePaintCanvas = nil
        activePaintObjectID = nil
        activePaintImageID = nil
        activePaintMesh = nil
        lastPaintUV = nil
        paintDidModifyCanvas = false
        paintPreviewImageOverride = nil

        guard didModify else {
            reevaluateScene()
            return
        }

        canvas.applyUVSeamBleed(for: mesh, marginPixels: 2)
        switch canvas.makeImageResource(id: imageID, name: imageName, isSRGB: true) {
        case .success(let imgResource):
            _ = commit(.applyMaterialTexture(
                objectID: oid,
                slotIndex: 0,
                channel: .baseColor,
                image: imgResource,
                label: "Paint Texture"
            ))
        case .failure(let err):
            reportTransientError(err.localizedDescription)
            reevaluateScene()
        }
    }

    public func cancelTexturePaintStroke() {
        let hadPreview = (paintPreviewImageOverride != nil)
        activePaintCanvas = nil
        activePaintObjectID = nil
        activePaintImageID = nil
        activePaintMesh = nil
        lastPaintUV = nil
        paintDidModifyCanvas = false
        paintPreviewImageOverride = nil
        if hadPreview {
            reevaluateScene()
        }
    }

    private func refreshTexturePaintPreview(force: Bool) {
        guard let canvas = activePaintCanvas,
              let oid = activePaintObjectID,
              let imageID = activePaintImageID else { return }
        let now = CFAbsoluteTimeGetCurrent()
        if !force && (now - lastPaintPreviewRefreshTime) < 0.033 {
            return
        }
        lastPaintPreviewRefreshTime = now
        if case .success(let previewImg) = canvas.makeImageResource(id: imageID, name: activePaintImageName, isSRGB: true) {
            paintPreviewImageOverride = (oid, previewImg)
            reevaluateScene()
        }
    }

    // MARK: - V1.5 Character Rigging, Skinning, IK & Shape Keys

    public func makeUniqueSkeletonName(_ base: String) -> String {
        let existing = Set(snapshot.skeletons.values.map(\.name))
        if !existing.contains(base) { return base }
        var i = 1
        while true {
            let cand = String(format: "%@.%03d", base, i)
            if !existing.contains(cand) { return cand }
            i += 1
        }
    }

    @discardableResult
    public func createTwoBoneArmature(
        origin: SIMD3<Double> = .zero,
        upperLength: Double = 1.0,
        lowerLength: Double = 1.0
    ) -> SkeletonID? {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return nil
        }
        let name = makeUniqueSkeletonName("ArmRig")
        let skel = SkeletonResource.makeTwoBoneRig(
            name: name,
            origin: origin,
            upperLength: upperLength,
            lowerLength: lowerLength
        )
        if commit(.createSkeleton(skeleton: skel)) {
            statusBannerMessage = "Created 2-bone armature '\(skel.name)'."
            return skel.id
        }
        return nil
    }

    public func deleteSkeleton(_ skeletonID: SkeletonID) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        if commit(.deleteSkeleton(skeletonID: skeletonID)) {
            statusBannerMessage = "Deleted armature."
        }
    }

    public func bindActiveMeshToSkeleton(_ skeletonID: SkeletonID, useDualQuaternion: Bool = false) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh(let mData) = obj.kind,
              let mesh = snapshot.meshes[mData.meshID],
              let skeleton = snapshot.skeletons[skeletonID] else {
            reportTransientError("Select a mesh object and choose a valid skeleton to bind.")
            return
        }
        guard let worldMat = currentPacket?.worldMatrices[activeID] else { return }
        let binding = MeshSkinBinding.computeAutomaticWeights(
            mesh: mesh,
            meshWorldMatrix: worldMat,
            skeleton: skeleton,
            useDualQuaternion: useDualQuaternion
        )
        if commit(.bindMeshToSkeleton(objectID: activeID, binding: binding)) {
            let modeLabel = useDualQuaternion ? "DQS" : "LBS"
            statusBannerMessage = "Bound '\(obj.name)' to '\(skeleton.name)' (\(binding.vertexWeights.count) verts, \(modeLabel))."
        }
    }

    public func setActiveMeshSkinDualQuaternion(_ useDualQuaternion: Bool) {
        guard !hasActivePreview,
              let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh(let mData) = obj.kind,
              var binding = mData.skinBinding else { return }
        binding.useDualQuaternion = useDualQuaternion
        _ = commit(.bindMeshToSkeleton(objectID: activeID, binding: binding))
    }

    public func unbindActiveMeshSkeleton() {
        guard !hasActivePreview,
              let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh = obj.kind else { return }
        if commit(.bindMeshToSkeleton(objectID: activeID, binding: nil)) {
            statusBannerMessage = "Unbound '\(obj.name)' from armature."
        }
    }

    public func poseJointEulerDegrees(
        skeletonID: SkeletonID,
        jointID: JointID,
        eulerDegrees: SIMD3<Double>
    ) {
        guard !hasActivePreview,
              let skeleton = snapshot.skeletons[skeletonID],
              let joint = skeleton.joints.first(where: { $0.id == jointID }) else { return }
        var transform = skeleton.poseOverrides[jointID] ?? joint.restLocalTransform
        transform.rotation = Quatd.fromEulerXYZDegrees(eulerDegrees)
        _ = commit(.poseJoint(skeletonID: skeletonID, jointID: jointID, transform: transform))
    }

    public func resetSkeletonPose(skeletonID: SkeletonID) {
        guard !hasActivePreview,
              var skeleton = snapshot.skeletons[skeletonID] else { return }
        skeleton.poseOverrides.removeAll()
        if commit(.updateSkeleton(skeleton: skeleton)) {
            statusBannerMessage = "Reset pose for '\(skeleton.name)'."
        }
    }

    public func addTwoBoneIKTarget(skeletonID: SkeletonID) {
        guard !hasActivePreview,
              let skeleton = snapshot.skeletons[skeletonID],
              let endJoint = skeleton.joints.last else {
            reportTransientError("Skeleton has no joints for IK.")
            return
        }
        let restMats = skeleton.restWorldMatrices()
        let endPos: SIMD3<Double>
        if let m = restMats[endJoint.id] {
            endPos = SIMD3<Double>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        } else {
            endPos = SIMD3<Double>(0, 2, 0)
        }
        let chainLen = min(2, max(1, skeleton.joints.count - 1))
        let existing = skeleton.ikConstraints.first(where: { $0.endEffectorJointID == endJoint.id })
        let constraint = IKConstraint(
            id: existing?.id ?? UUID(),
            name: existing?.name ?? "2-Bone IK (\(endJoint.name))",
            endEffectorJointID: endJoint.id,
            chainLength: chainLen,
            targetObjectID: nil,
            targetWorldPosition: endPos,
            poleTargetPosition: existing?.poleTargetPosition ?? (endPos + SIMD3<Double>(0, 0, 1.0)),
            weight: 1.0
        )
        if commit(.setIKConstraint(skeletonID: skeletonID, constraint: constraint)) {
            statusBannerMessage = "Added 2-bone IK target on '\(endJoint.name)'."
        }
    }

    public func updateIKConstraint(skeletonID: SkeletonID, constraint: IKConstraint) {
        guard !hasActivePreview else { return }
        _ = commit(.setIKConstraint(skeletonID: skeletonID, constraint: constraint))
    }

    public func removeIKConstraint(skeletonID: SkeletonID, constraintID: UUID) {
        guard !hasActivePreview else { return }
        _ = commit(.removeIKConstraint(skeletonID: skeletonID, constraintID: constraintID))
    }

    private func makeUniqueShapeKeyName(_ base: String, in existing: [ShapeKey]) -> String {
        let names = Set(existing.map(\.name))
        if !names.contains(base) { return base }
        var idx = 2
        while names.contains("\(base) \(idx)") {
            idx += 1
        }
        return "\(base) \(idx)"
    }

    public func addInflateShapeKeyToActiveMesh(amount: Double = 0.2) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh(let mData) = obj.kind,
              let mesh = snapshot.meshes[mData.meshID] else {
            reportTransientError("Select a mesh object to add a shape key.")
            return
        }

        let verts = mesh.vertices
        let corners = mesh.corners
        var smoothNormals: [UInt64: SIMD3<Double>] = [:]
        for face in mesh.faces {
            let n = mesh.faceNormal(faceID: face.id)
            let start = Int(face.cornerStart)
            let end = min(start + Int(face.cornerCount), corners.count)
            guard start >= 0 && start < end else { continue }
            for ci in start..<end {
                smoothNormals[corners[ci].vertexID, default: .zero] += n
            }
        }

        let center = mesh.bounds.isValid ? mesh.bounds.center : .zero
        var deltas: [UInt64: SIMD3<Double>] = [:]
        deltas.reserveCapacity(verts.count)
        for i in 0..<verts.count {
            let v = verts[i]
            let p = SIMD3<Double>(pgVec3d: v.position)
            let rawN = smoothNormals[v.id] ?? (p - center)
            let dir = rawN.normalized() ?? SIMD3<Double>(0, 1, 0)
            deltas[v.id] = dir * amount
        }

        let keyName = makeUniqueShapeKeyName("Inflate", in: mData.shapeKeys)
        let shapeKey = ShapeKey(name: keyName, weight: 0.0, vertexDeltas: deltas)
        if commit(.addShapeKey(objectID: activeID, shapeKey: shapeKey)) {
            statusBannerMessage = "Added '\(keyName)' morph target to '\(obj.name)'."
        }
    }

    public func addTaperShapeKeyToActiveMesh(amount: Double = 0.5) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh(let mData) = obj.kind,
              let mesh = snapshot.meshes[mData.meshID] else {
            reportTransientError("Select a mesh object to add a shape key.")
            return
        }

        let verts = mesh.vertices
        let bounds = mesh.bounds
        let center = bounds.isValid ? bounds.center : .zero
        let minY = bounds.isValid ? bounds.min.y : 0.0
        let height = bounds.isValid ? max(bounds.max.y - bounds.min.y, 1e-6) : 1.0

        var deltas: [UInt64: SIMD3<Double>] = [:]
        deltas.reserveCapacity(verts.count)
        for i in 0..<verts.count {
            let v = verts[i]
            let p = SIMD3<Double>(pgVec3d: v.position)
            let t = max(0.0, min(1.0, (p.y - minY) / height))
            let factor = -amount * t
            let d = SIMD3<Double>((p.x - center.x) * factor, 0.0, (p.z - center.z) * factor)
            if simd_length_squared(d) > 1e-18 {
                deltas[v.id] = d
            }
        }

        let keyName = makeUniqueShapeKeyName("Taper", in: mData.shapeKeys)
        let shapeKey = ShapeKey(name: keyName, weight: 0.0, vertexDeltas: deltas)
        if commit(.addShapeKey(objectID: activeID, shapeKey: shapeKey)) {
            statusBannerMessage = "Added '\(keyName)' morph target to '\(obj.name)'."
        }
    }

    public func setShapeKeyWeight(objectID: ObjectID, shapeKeyID: ShapeKeyID, weight: Double) {
        guard !hasActivePreview else { return }
        _ = commit(.setShapeKeyWeight(objectID: objectID, shapeKeyID: shapeKeyID, weight: max(0.0, min(1.0, weight))))
    }

    public func removeShapeKey(objectID: ObjectID, shapeKeyID: ShapeKeyID) {
        guard !hasActivePreview else { return }
        _ = commit(.removeShapeKey(objectID: objectID, shapeKeyID: shapeKeyID))
    }

    public func insertShapeKeyKeyframe(objectID: ObjectID, shapeKeyID: ShapeKeyID, weight: Double) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        let clip: AnimationClip
        if let existing = activeClip {
            clip = existing
        } else {
            let newClip = AnimationClip(name: "Main", fps: 24, startFrame: 0, endFrame: 47, terminalKeyFrame: 48)
            guard commit(.createClip(clip: newClip)) else { return }
            clip = newClip
        }
        let tick = TimeClock.frameToTicks(frame: currentFrame, fps: clip.fps)
        let clamped = max(0.0, min(1.0, weight))
        if commit(.insertKeyframe(
            clipID: clip.id,
            target: .shapeKeyWeight(objectID, shapeKeyID),
            keyframe: Keyframe(tick: tick, value: .scalar(clamped), interpolation: .linear),
            replaceExisting: true
        )) {
            statusBannerMessage = "Keyframed shape key (\(Int((clamped * 100).rounded()))%) at frame \(currentFrame)."
        }
    }

    public func hasShapeKeyKeyframeAtCurrentFrame(objectID: ObjectID, shapeKeyID: ShapeKeyID) -> Bool {
        guard let clip = activeClip else { return false }
        let tick = TimeClock.frameToTicks(frame: currentFrame, fps: clip.fps)
        let target: TrackTarget = .shapeKeyWeight(objectID, shapeKeyID)
        return clip.tracks.contains { track in
            track.target == target && track.keyframes.contains(where: { $0.tick == tick })
        }
    }

    // MARK: - Procedural Geometry & Shader Node Graphs (V1.6 / Track C)

    public var activeShaderMaterial: MaterialResource? {
        if let explicitID = activeNodeShaderMaterialID, let mat = snapshot.materials[explicitID] {
            return mat
        }
        if let slotMatID = activeMeshObjectData?.materialSlots.first ?? nil,
           let mat = snapshot.materials[slotMatID] {
            return mat
        }
        return snapshot.materials.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }.first
    }

    public func openNodeEditor(mode: NodeEditorMode, materialID: MaterialID? = nil) {
        self.nodeEditorMode = mode
        if let materialID {
            self.activeNodeShaderMaterialID = materialID
        }
        if viewportOnly {
            viewportOnly = false
        }
        self.isNodeEditorOpen = true
    }

    public func setGeometryGraph(_ graph: GeometryNodeGraph?, for objectID: ObjectID) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        _ = commit(.setGeometryGraph(objectID: objectID, graph: graph))
    }

    public func setShaderGraph(_ graph: ShaderNodeGraph?, for materialID: MaterialID) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        _ = commit(.setShaderGraph(materialID: materialID, graph: graph))
    }

    public func applyGeometryNodePreset(_ preset: GeometryNodeGraph) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              obj.kind.meshData != nil else {
            reportTransientError("Select a mesh object to apply geometry nodes.")
            return
        }
        if commit(.setGeometryGraph(objectID: activeID, graph: preset)) {
            statusBannerMessage = "Applied '\(preset.name)' geometry node graph to '\(obj.name)'."
        }
    }

    public func applyShaderNodePreset(_ presetName: String, bakeToMaterial: Bool) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }

        let um = undoManager
        let openedGroup = (um != nil && um?.groupingLevel == 0)
        if openedGroup { um?.beginUndoGrouping() }
        defer {
            if openedGroup {
                um?.setActionName("Apply Procedural Shader Preset")
                um?.endUndoGrouping()
            }
        }

        let targetMaterialID: MaterialID
        if let existing = activeShaderMaterial {
            targetMaterialID = existing.id
        } else {
            let created = MaterialResource(name: "Procedural \(presetName.capitalized)")
            guard commit(.createMaterial(material: created)) else { return }
            targetMaterialID = created.id
            if let activeID = selection.activeObjectID,
               snapshot.objects[activeID]?.kind.meshData != nil {
                _ = commit(.assignMaterial(objectID: activeID, slotIndex: 0, materialID: targetMaterialID))
            }
        }

        activeNodeShaderMaterialID = targetMaterialID
        let presetGraph = ShaderNodeGraph.makePreset(presetName)

        if bakeToMaterial {
            guard commit(.setShaderGraph(materialID: targetMaterialID, graph: presetGraph)) else { return }
            bakeShaderGraphToActiveMaterial(resolution: 256)
        } else {
            if commit(.setShaderGraph(materialID: targetMaterialID, graph: presetGraph)) {
                let matName = snapshot.materials[targetMaterialID]?.name ?? "Material"
                statusBannerMessage = "Applied '\(presetGraph.name)' shader graph to '\(matName)'."
            }
        }
    }

    public func bakeShaderGraphToActiveMaterial(resolution: Int = 256) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard let material = activeShaderMaterial else {
            reportTransientError("Select or create a material to bake procedural shader maps.")
            return
        }
        guard let graph = material.shaderGraph else {
            reportTransientError("Material '\(material.name)' has no shader node graph to bake.")
            return
        }
        if case .failure(let cyc) = graph.topologicalOrder() {
            reportTransientError(cyc.message)
            return
        }

        let clampedRes = max(32, min(2048, resolution))
        switch ShaderGraphCompiler.bakeProceduralMaps(graph: graph, width: clampedRes, height: clampedRes) {
        case .failure(let err):
            reportTransientError(err.localizedDescription)
        case .success(let baked):
            let sanitizedMatName = material.name
                .replacingOccurrences(of: " ", with: "_")
                .replacingOccurrences(of: "/", with: "_")

            let baseColorImage = PolyCore.ImageResource(
                name: "\(sanitizedMatName)_Procedural_BaseColor.png",
                format: .png,
                width: clampedRes,
                height: clampedRes,
                encodedBytes: baked.baseColorPNG
            )
            let hasMRMap = !baked.metallicRoughnessPNG.isEmpty
            let mrImage = PolyCore.ImageResource(
                name: "\(sanitizedMatName)_Procedural_ORM.png",
                format: .png,
                width: clampedRes,
                height: clampedRes,
                encodedBytes: baked.metallicRoughnessPNG
            )

            let um = undoManager
            let openedGroup = (um != nil && um?.groupingLevel == 0)
            if openedGroup { um?.beginUndoGrouping() }
            defer {
                if openedGroup {
                    um?.setActionName("Bake Procedural Shader Maps")
                    um?.endUndoGrouping()
                }
            }

            guard commit(.addImage(image: baseColorImage)) else { return }
            if hasMRMap {
                guard commit(.addImage(image: mrImage)) else { return }
            }

            var updatedMaterial = snapshot.materials[material.id] ?? material
            updatedMaterial.baseColorFactor = SIMD4<Double>(1.0, 1.0, 1.0, 1.0)
            updatedMaterial.baseColorTexture = TextureBinding(imageID: baseColorImage.id)

            if hasMRMap {
                updatedMaterial.metallicRoughnessTexture = TextureBinding(imageID: mrImage.id)
                let hasMetallicLink = graph.links.contains { $0.toSocket.lowercased() == "metallic" }
                updatedMaterial.metallicFactor = (baked.defaultMetallic > 0.001 || hasMetallicLink) ? 1.0 : 0.0
                updatedMaterial.roughnessFactor = 1.0
            } else {
                updatedMaterial.metallicFactor = max(0.0, min(1.0, baked.defaultMetallic))
                updatedMaterial.roughnessFactor = max(0.0, min(1.0, baked.defaultRoughness))
            }

            if commit(.updateMaterial(material: updatedMaterial)) {
                if shadingMode == .solid || shadingMode == .wireframe {
                    shadingMode = .materialPreview
                    reevaluateScene()
                }
                statusBannerMessage = "Baked \(clampedRes)×\(clampedRes) procedural maps onto '\(updatedMaterial.name)'."
            }
        }
    }

    // MARK: - Animation Playback & Keyframing (ANIM-02)

    public func togglePlayback() {
        if isPlaying {
            stopPlayback()
        } else {
            startPlayback()
        }
    }

    public func startPlayback() {
        guard !isPlaying else { return }
        isPlaying = true
        playbackStartTime = CFAbsoluteTimeGetCurrent()
        playbackStartFrame = currentFrame
        playbackFrameCounter = 0
        playbackFPSWindowStart = playbackStartTime

        playbackTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isPlaying else { break }
                let now = CFAbsoluteTimeGetCurrent()
                let clip = self.activeClip
                let fps = clip?.fps ?? 24
                let elapsed = now - self.playbackStartTime

                let nextFrame: Int
                if let clip {
                    let startOffsetSec = Double(self.playbackStartFrame - clip.startFrame) / Double(clip.fps)
                    let tick = AnimationEvaluator.playbackTick(forElapsedSeconds: startOffsetSec + elapsed, clip: clip)
                    nextFrame = TimeClock.nearestFrame(forTicks: tick, fps: clip.fps)
                } else {
                    let totalFrames = 48
                    let raw = self.playbackStartFrame + Int(floor(elapsed * Double(fps)))
                    nextFrame = ((raw % totalFrames) + totalFrames) % totalFrames
                }

                // At most one in-flight sample. Skip obsolete frames on the next clock tick.
                if nextFrame != self.currentFrame && self.playbackEvaluation == nil {
                    self.currentFrame = nextFrame
                }
                let fpsElapsed = now - self.playbackFPSWindowStart
                if fpsElapsed >= 0.5 {
                    self.actualFPS = Double(self.playbackFrameCounter) / fpsElapsed
                    self.playbackFrameCounter = 0
                    self.playbackFPSWindowStart = now
                }

                let sleepNs = UInt64(max(4_000_000, Int(1_000_000_000.0 / Double(max(fps, 1)) * 0.5)))
                try? await Task.sleep(nanoseconds: sleepNs)
            }
        }
    }

    public func stopPlayback() {
        let settle = playbackEvaluation != nil
        isPlaying = false
        playbackTask?.cancel()
        playbackTask = nil
        actualFPS = 0.0
        if settle { reevaluateScene() }
    }

    public func stepFrame(by delta: Int) {
        stopPlayback()
        let minF = activeClip?.startFrame ?? 0
        let maxF = activeClip?.endFrame ?? 240
        currentFrame = min(max(currentFrame + delta, minF), maxF)
    }

    public func insertKeyframeForActiveSelection() {
        guard !selection.selectedObjectIDs.isEmpty else {
            reportTransientError("Select an object to insert a keyframe.")
            return
        }
        let clip: AnimationClip
        if let existing = activeClip {
            clip = existing
        } else {
            let newClip = AnimationClip(name: "Main", fps: 24, startFrame: 0, endFrame: 47, terminalKeyFrame: 48)
            guard commit(.createClip(clip: newClip)) else { return }
            clip = newClip
        }

        let tick = TimeClock.frameToTicks(frame: currentFrame, fps: clip.fps)
        for oid in selection.selectedObjectIDs {
            guard let obj = snapshot.objects[oid] else { continue }
            let pose = currentPacket?.evaluatedPose
            let t = pose?.objectTransforms[oid] ?? obj.transform
            _ = commit(.insertKeyframe(clipID: clip.id, target: .objectTranslation(oid), keyframe: Keyframe(tick: tick, value: .vec3(t.translation), interpolation: .linear), replaceExisting: true))
            _ = commit(.insertKeyframe(clipID: clip.id, target: .objectRotation(oid), keyframe: Keyframe(tick: tick, value: .quat(t.rotation), interpolation: .linear), replaceExisting: true))
            _ = commit(.insertKeyframe(clipID: clip.id, target: .objectScale(oid), keyframe: Keyframe(tick: tick, value: .vec3(t.scale), interpolation: .linear), replaceExisting: true))
        }
        pendingTemporaryPoseWarning = nil
    }

    // MARK: - Command Dispatch (Command Palette & Shortcuts, UI-02)

    public func executeCommand(id: String) {
        let availability = preferences.commandRegistry.evaluateAvailability(commandID: id, context: currentCommandContext)
        if case .disabled(let reason) = availability {
            reportTransientError(reason)
            return
        }
        switch id {
        case "app.commandPalette": isCommandPalettePresented.toggle()
        case "edit.undo": performUndo()
        case "edit.redo": performRedo()
        case "viewport.frameSelection": frameSelection()
        case "viewport.frameScene": frameVisibleScene()
        case "mode.toggleEdit": toggleEditMode()
        case "edit.domain.vertex": setComponentDomain(.vertex)
        case "edit.domain.edge": setComponentDomain(.edge)
        case "edit.domain.face": setComponentDomain(.face)
        case "transform.move": beginModalTransform(.move)
        case "transform.rotate": beginModalTransform(.rotate)
        case "transform.scale": beginModalTransform(.scale)
        case "model.extrude": beginExtrudePreview()
        case "model.inset": beginInsetPreview()
        case "model.bevel": beginBevelPreview()
        case "animate.playPause": togglePlayback()
        case "animate.insertKey": insertKeyframeForActiveSelection()
        case "render.currentFrame": setWorkspace(.render)
        default: break
        }
    }

    // MARK: - Diagnostic Reveal (UI-04)

    public func revealDiagnostic(_ item: DiagnosticItem) {
        selectedDiagnostic = item
        guard let target = item.targetEntity else { return }

        if let oid = ObjectID(uuidString: target), snapshot.objects[oid] != nil {
            updateSelection { sel in
                sel.mode = .object
                sel.selectSingleObject(oid)
            }
            frameSelection()
            return
        }
        if let modID = ModifierID(uuidString: target) {
            for obj in snapshot.objects.values {
                if case .mesh(let mData) = obj.kind, mData.modifiers.contains(where: { $0.id == modID }) {
                    updateSelection { sel in
                        sel.mode = .object
                        sel.selectSingleObject(obj.id)
                    }
                    highlightedModifierID = modID
                    workspace = .model
                    showInspector = true
                    return
                }
            }
        }
        if let imgID = ImageID(uuidString: target), snapshot.images[imgID] != nil {
            workspace = .uvMaterials
            return
        }
    }

    public func copyRawDiagnosticsToPasteboard() {
        let lines = diagnostics.map { d in
            "[\(d.severity.rawValue.uppercased())] \(d.code): \(d.message) | entity=\(d.targetEntity ?? "-") | details=\(d.rawDetails ?? "-")"
        }
        let payload = lines.isEmpty ? "No active diagnostics." : lines.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(payload, forType: .string)
        statusBannerMessage = "Copied diagnostics to clipboard."
    }

    // MARK: - Helpers

    public func reportTransientError(_ message: String) {
        statusBannerMessage = message
        NSSound.beep()
    }

    public func makeUniqueName(_ base: String) -> String {
        let existing = Set(snapshot.objects.values.map(\.name))
        if !existing.contains(base) { return base }
        var i = 1
        while true {
            let cand = String(format: "%@.%03d", base, i)
            if !existing.contains(cand) { return cand }
            i += 1
        }
    }

    public func computeCurrentPivotWorld() -> SIMD3<Double>? {
        if pivotMode == .cursor3D {
            return selection.cursor3D
        }
        if selection.mode == .edit, let activeID = selection.activeObjectID, let mesh = activeMeshHandle {
            guard let wm = currentPacket?.worldMatrices[activeID] else { return nil }
            let vIDs = selectedVerticesForCurrentDomain(in: mesh)
            guard !vIDs.isEmpty else { return nil }
            var sum = SIMD3<Double>.zero
            var count = 0
            for vid in vIDs {
                if let v = mesh.findVertex(id: vid) {
                    sum += wm.transformPoint(SIMD3<Double>(pgVec3d: v.position))
                    count += 1
                }
            }
            return count > 0 ? sum / Double(count) : nil
        }
        guard !selection.selectedObjectIDs.isEmpty else { return nil }
        if pivotMode == .activeElement, let activeID = selection.activeObjectID {
            return currentPacket?.worldMatrices[activeID]?.transformPoint(.zero)
        }
        var sum = SIMD3<Double>.zero
        var count = 0
        for oid in selection.selectedObjectIDs {
            guard let wm = currentPacket?.worldMatrices[oid] else { return nil }
            sum += wm.transformPoint(.zero)
            count += 1
        }
        return count > 0 ? sum / Double(count) : nil
    }

    public func constraintBasisMatrix() -> simd_double3x3 {
        if transformSpace == .local, let activeID = selection.activeObjectID,
           let m = currentPacket?.worldMatrices[activeID]?.upperLeft3x3 {
            let c0 = m.columns.0.normalized() ?? SIMD3<Double>(1, 0, 0)
            let c1 = m.columns.1.normalized() ?? SIMD3<Double>(0, 1, 0)
            let c2 = m.columns.2.normalized() ?? SIMD3<Double>(0, 0, 1)
            return simd_double3x3(columns: (c0, c1, c2))
        }
        return matrix_identity_double3x3
    }

    public func selectedVerticesForCurrentDomain(in mesh: MeshHandle) -> [UInt64] {
        switch selection.domain {
        case .vertex:
            return Array(selection.selectedVertexIDs).sorted()
        case .edge:
            let edges = Array(selection.selectedEdgeIDs).sorted()
            guard !edges.isEmpty else { return [] }
            if case .success(let vIDs) = mesh.convertSelection(from: .edge, ids: edges, to: .vertex) {
                return vIDs
            }
            return []
        case .face:
            let faces = Array(selection.selectedFaceIDs).sorted()
            guard !faces.isEmpty else { return [] }
            if case .success(let vIDs) = mesh.convertSelection(from: .face, ids: faces, to: .vertex) {
                return vIDs
            }
            return []
        }
    }

    private func toolForTransformKind(_ kind: ModalTransformKind) -> StudioTool {
        switch kind {
        case .move: return .move
        case .rotate: return .rotate
        case .scale: return .scale
        }
    }

    // MARK: - V2.2 Parametric Hard-Surface Generators & Auto Studio Stage

    public func addRoundedBox(
        width: Double = 2.0,
        height: Double = 1.2,
        depth: Double = 1.6,
        bevelRadius: Double = 0.22,
        segments: Int = 3
    ) {
        do {
            let meshID = MeshID()
            let mesh = try ParametricMeshGenerators.roundedBox(
                id: meshID,
                width: width,
                height: height,
                depth: depth,
                bevelRadius: bevelRadius,
                segments: segments
            )
            let name = makeUniqueName("RoundedBox")
            let obj = SceneObject(
                name: name,
                collectionID: snapshot.rootCollectionID,
                transform: Transform(translation: SIMD3<Double>(0, height * 0.5, 0)),
                kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [nil]))
            )
            _ = commit(.addObject(object: obj, mesh: mesh, meshName: "\(name)Mesh"))
        } catch {
            reportTransientError("Rounded Box failed: \(error.localizedDescription)")
        }
    }

    public func addMechanicalGear(
        teeth: Int = 16,
        outerRadius: Double = 1.0,
        innerRadius: Double = 0.78,
        thickness: Double = 0.28,
        boreRadius: Double = 0.25
    ) {
        do {
            let meshID = MeshID()
            let mesh = try ParametricMeshGenerators.mechanicalGear(
                id: meshID,
                teeth: teeth,
                outerRadius: outerRadius,
                innerRadius: innerRadius,
                thickness: thickness,
                boreRadius: boreRadius
            )
            let name = makeUniqueName("Gear")
            let obj = SceneObject(
                name: name,
                collectionID: snapshot.rootCollectionID,
                transform: Transform(translation: SIMD3<Double>(0, thickness * 0.5, 0)),
                kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [nil]))
            )
            _ = commit(.addObject(object: obj, mesh: mesh, meshName: "\(name)Mesh"))
        } catch {
            reportTransientError("Mechanical Gear failed: \(error.localizedDescription)")
        }
    }

    public func addHelixSpring(
        radius: Double = 0.65,
        pitch: Double = 0.45,
        turns: Double = 4.0,
        wireRadius: Double = 0.08
    ) {
        do {
            let meshID = MeshID()
            let mesh = try ParametricMeshGenerators.helixSpring(
                id: meshID,
                radius: radius,
                pitch: pitch,
                turns: turns,
                wireRadius: wireRadius
            )
            let name = makeUniqueName("HelixSpring")
            let obj = SceneObject(
                name: name,
                collectionID: snapshot.rootCollectionID,
                kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [nil]))
            )
            _ = commit(.addObject(object: obj, mesh: mesh, meshName: "\(name)Mesh"))
        } catch {
            reportTransientError("Helix Spring failed: \(error.localizedDescription)")
        }
    }

    public func applyAutoStudioStage(style: StudioStageStyle = .brightProduct, includeCyclorama: Bool = true) {
        do {
            let (cmd, plan) = try StudioStageBuilder.makeAtomicCommand(
                for: snapshot,
                style: style,
                includeCyclorama: includeCyclorama
            )
            if commit(cmd) {
                shadingMode = .sceneLit
                pathTracerSettings.focusDistance = plan.focusDistance
                statusBannerMessage = String(format: "Auto Studio Stage (%@) ready — 3-point Softboxes + 50mm Hero Camera (focus %.2fm)", style.rawValue, plan.focusDistance)
                reevaluateScene()
            }
        } catch {
            reportTransientError("Auto Studio Stage failed: \(error.localizedDescription)")
        }
    }

    public func createTurntableAnimation(mode: TurntableMode = .orbitCamera, frameCount: Int = 72, fps: Int = 24) {
        do {
            let (cmd, plan) = try TurntableGenerator.makeAtomicCommand(
                for: snapshot,
                mode: mode,
                targetObjectID: selection.activeObjectID,
                frameCount: frameCount,
                fps: fps
            )
            if commit(cmd) {
                showTimeline = true
                currentFrame = 0
                statusBannerMessage = "Created 360° Turntable '\(plan.clip.name)' (\(frameCount) frames @ \(fps) fps)"
                reevaluateScene()
            }
        } catch {
            reportTransientError("Turntable creation failed: \(error.localizedDescription)")
        }
    }

    public func smartUnwrapActiveMesh(angleThresholdDegrees: Double = 45.0, textureSize: UInt32 = 2048) {
        guard let oid = selection.activeObjectID,
              let obj = snapshot.objects[oid],
              case .mesh(let mData) = obj.kind,
              let baseMesh = snapshot.meshes[mData.meshID] else {
            reportTransientError("Select a mesh object to run Smart UV Auto-Seam & Unwrap.")
            return
        }
        switch baseMesh.uvSmartUnwrap(
            angleThresholdDegrees: angleThresholdDegrees,
            textureSize: textureSize,
            paddingPixels: 4,
            equalizeTexelDensity: true,
            targetTexelsPerMeter: 512.0,
            clearExistingSeams: true
        ) {
        case .success(let out):
            if commit(.replaceMesh(meshID: mData.meshID, newMesh: out.mesh, label: "Smart UV Unwrap & Equalize")) {
                statusBannerMessage = String(
                    format: "Smart UV Unwrap: %d seams, %d islands, %.0f%% UV coverage",
                    out.report.autoSeamEdgeCount,
                    out.report.islandCount,
                    out.report.uvCoverageFraction * 100.0
                )
            }
        case .failure(let err):
            reportTransientError("Smart UV Unwrap failed: \(err.localizedDescription)")
        }
    }

    // MARK: - V2.5 Architectural & Organic Procedural Generators

    public func addFlutedColumn() {
        do {
            let meshID = MeshID()
            let mesh = try ArchitecturalGenerators.flutedColumn(id: meshID)
            let name = makeUniqueName("FlutedColumn")
            let obj = SceneObject(
                name: name,
                collectionID: snapshot.rootCollectionID,
                kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [nil]))
            )
            _ = commit(.addObject(object: obj, mesh: mesh, meshName: "\(name)Mesh"))
        } catch {
            reportTransientError("Fluted Column failed: \(error.localizedDescription)")
        }
    }

    public func addSpiralStaircase() {
        do {
            let meshID = MeshID()
            let mesh = try ArchitecturalGenerators.spiralStaircase(id: meshID)
            let name = makeUniqueName("SpiralStaircase")
            let obj = SceneObject(
                name: name,
                collectionID: snapshot.rootCollectionID,
                kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [nil]))
            )
            _ = commit(.addObject(object: obj, mesh: mesh, meshName: "\(name)Mesh"))
        } catch {
            reportTransientError("Spiral Staircase failed: \(error.localizedDescription)")
        }
    }

    public func addProceduralTree(seed: UInt32 = 421) {
        do {
            let meshID = MeshID()
            let mesh = try ArchitecturalGenerators.proceduralTree(id: meshID, seed: seed)
            let barkMat = MaterialResource(name: "TreeBark", baseColorFactor: SIMD4<Double>(0.26, 0.16, 0.09, 1.0), metallicFactor: 0.0, roughnessFactor: 0.85)
            let leafMat = MaterialResource(name: "TreeFoliage", baseColorFactor: SIMD4<Double>(0.14, 0.42, 0.18, 1.0), metallicFactor: 0.0, roughnessFactor: 0.72)
            let name = makeUniqueName("ProceduralTree")
            let obj = SceneObject(
                name: name,
                collectionID: snapshot.rootCollectionID,
                kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [barkMat.id, leafMat.id]))
            )
            _ = commit(.batch(commands: [
                .createMaterial(material: barkMat),
                .createMaterial(material: leafMat),
                .addObject(object: obj, mesh: mesh, meshName: "\(name)Mesh")
            ], label: "Add Procedural Tree"))
        } catch {
            reportTransientError("Procedural Tree failed: \(error.localizedDescription)")
        }
    }

    // MARK: - V2.6 Procedural Multi-Biome Terrain & Articulated IK Character Rig

    public func addProceduralTerrain(style: TerrainStyle = .alpinePeaks, seed: UInt32 = 421) {
        do {
            let meshID = MeshID()
            let mesh = try TerrainGenerator.generate(id: meshID, style: style, seed: seed)
            let valleyMat = MaterialResource(name: "AlpineMeadow", baseColorFactor: SIMD4<Double>(0.18, 0.36, 0.16, 1.0), metallicFactor: 0.0, roughnessFactor: 0.85)
            let rockMat = MaterialResource(name: "GraniteCliff", baseColorFactor: SIMD4<Double>(0.34, 0.33, 0.35, 1.0), metallicFactor: 0.02, roughnessFactor: 0.78)
            let snowMat = MaterialResource(name: "SummitSnow", baseColorFactor: SIMD4<Double>(0.92, 0.94, 0.98, 1.0), metallicFactor: 0.0, roughnessFactor: 0.42)
            let name = makeUniqueName("Terrain_\(style.rawValue)")
            let obj = SceneObject(
                name: name,
                collectionID: snapshot.rootCollectionID,
                kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [valleyMat.id, rockMat.id, snowMat.id]))
            )
            _ = commit(.batch(commands: [
                .createMaterial(material: valleyMat),
                .createMaterial(material: rockMat),
                .createMaterial(material: snowMat),
                .addObject(object: obj, mesh: mesh, meshName: "\(name)Mesh")
            ], label: "Add Procedural Terrain (\(style.displayName))"))
        } catch {
            reportTransientError("Procedural Terrain failed: \(error.localizedDescription)")
        }
    }

    public func addArticulatedCharacter(pose: CharacterPosePreset = .heroWave) {
        do {
            let (cmd, plan) = try CharacterRigBuilder.makeAtomicCommand(
                for: snapshot,
                name: makeUniqueName("StudioRobot"),
                pose: pose
            )
            if commit(cmd) {
                statusBannerMessage = "Added Articulated IK Robot '\(plan.meshObject.name)' (\(plan.skeleton.joints.count) joints, \(plan.skeleton.ikConstraints.count) IK)"
                reevaluateScene()
            }
        } catch {
            reportTransientError("Articulated Character failed: \(error.localizedDescription)")
        }
    }
}
