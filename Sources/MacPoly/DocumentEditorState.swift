import AppKit
import Combine
import Foundation
import Observation
import UniformTypeIdentifiers
import simd
import PolyCore
import PolyAutomation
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
    case extrudeEdges = "Extrude Boundary Edges"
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
    case extrude(objectID: ObjectID, faceIDs: [UInt64], distance: Double, individual: Bool = false)
    case inset(objectID: ObjectID, faceIDs: [UInt64], thickness: Double, depth: Double, individual: Bool = false)
    case bevel(objectID: ObjectID, edgeIDs: [UInt64], width: Double, segments: Int)
    case loopCut(objectID: ObjectID, startEdgeID: UInt64, cutCount: Int, slide: Double)
    case knife(first: Double, active: Double)
    case slide(factor: Double)
    case vertexSlide(factor: Double, neighbor: Int, count: Int)
    /// `field` counts through the values that dragging and typing change.
    case tool(MeshTool, values: MeshToolValues, field: Int)
    case budget(TriangleBudgetSession)
    case volumeMesh(VolumeMeshSession)

    public var title: String {
        switch self {
        case .transform(let kind, _, _, _, _, _, _, _, _, _): return kind.rawValue
        case .extrude(_, _, _, let individual): return individual ? "Extrude Individual Faces" : "Extrude Region"
        case .inset: return "Inset Faces"
        case .bevel: return "Bevel Edges"
        case .loopCut: return "Loop Cut & Slide"
        case .knife: return "Knife Between Edges"
        case .slide: return "Edge Slide"
        case .vertexSlide: return "Vertex Slide"
        case .tool(let tool, _, _): return tool.title
        case .budget: return "Triangle Budget"
        case .volumeMesh(let session): return session.title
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
    /// Stamp, automatic protection and the settings of single brushes.
    public var options = SculptBrushOptions()
    /// A picture of the artist's own in place of the stamp's pattern.
    public var stampPicture: StampPicture?
    /// The set that the Face Set brush paints. Without one, every stroke makes a new set.
    public var faceSet: UInt32?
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
    public let sessionReports: SessionReportLog
    public var showInfoReports = false
    public var vertexPathRequest: VertexPathRequest?
    var similarityRequest: VertexPathRequest?
    var checkerRequest: VertexPathRequest?
    var linkedFlatRequest: VertexPathRequest?
    var axisSelectionRequest: AxisSelectionRequest?
    var meshJoinRequest: MeshJoinRequest?
    public var faceMergeRequest: FaceMergeMode?
    var quadRemeshRequest: QuadRemeshRequest?
    @ObservationIgnored var previewJob: Task<Void, Never>?
    /// The scene as it was when a mesh began to turn into fog.
    @ObservationIgnored var fogSource: RenderPacket?
    public var workspaceSplit = WorkspaceSplit()
    public let evaluator: SceneEvaluator
    @ObservationIgnored private lazy var previews = ScenePreviewSession(evaluator: evaluator)
    @ObservationIgnored private var particleUpdates: AnyCancellable?
    @ObservationIgnored private var playbackEvaluation: Task<Void, Never>?
    public let preferences: UserPreferences
    public weak var undoManager: UndoManager?

    // Published snapshot & evaluated render packet (driven by mutation revision)
    public private(set) var snapshot: DocumentSnapshot
    public private(set) var selection: SelectionState
    public private(set) var currentPacket: RenderPacket?
    /// The newest packet whose scene changed. Turning the view replaces `currentPacket` with every step, but not this one, so
    /// the interface around the canvas reads its objects, face counts and problems here and is not laid out again for each step.
    public private(set) var scenePacket: RenderPacket?
    @ObservationIgnored private var navigationSource: (request: HistoryRequest, frame: Int)?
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
    public var shadingMode: ShadingMode = .solid {
        didSet { if shadingMode == .pathTraced, oldValue == .pathTraced, tracingStopped { onRetryTracing?() } }
    }
    @ObservationIgnored var viewSwitch = ViewSwitch()
    /// Whether the scene stood on the stage when it was last shown. Nil before the first time.
    @ObservationIgnored var stoodOnStage: Bool?
    /// The view left the stage because of the scene's light, not because somebody chose another view.
    @ObservationIgnored var leftStage = false
    // Render Studio has its own lighting choice. The modeling view remains intact.
    /// Shows materials without lights or ray tracing in the Render stage, which is quicker on large scenes.
    var usesDraftRenderPreview = false
    /// The Render stage shows what the chosen quality will produce.
    public var renderPreviewShading: ShadingMode {
        if usesDraftRenderPreview { return .materialPreview }
        return renderEngine == .pathTracer ? .pathTraced : .sceneLit
    }
    public var displayedShading: ShadingMode {
        workspace == .render ? renderPreviewShading : shadingMode
    }
    public var pathTraceSampleCount: Int = 0
    /// The view shows its normal picture because ray tracing failed again and again.
    public var tracingStopped = false
    /// It stopped because the graphics chip was reset again and again.
    var tracingStoppedByResets = false
    let tracingReset = GraphicsResetNotice(GraphicsResetNotice.liveView, isLive: true)
    // Keep the export default independent of the automatic preview choice.
    private(set) var chosenRenderEngine: RenderEngineKind?
    public var renderEngine: RenderEngineKind {
        get { chosenRenderEngine ?? .raster }
        set {
            let isAgain = chosenRenderEngine == newValue
            chosenRenderEngine = newValue
            if isAgain, newValue == .pathTracer, tracingStopped { onRetryTracing?() }
        }
    }
    var hasTransientRenderChanges: Bool {
        hasActivePreview || sculptPreviewMeshOverride != nil || activePaintStroke != nil
    }
    /// Saved with the project. A change is one undo step.
    public var pathTracerSettings: PathTracerSettings {
        get { snapshot.renderSettings.pathTracing() }
        set {
            var newValue = newValue
            // The noise filter removes stray bright dots by itself, and its panel does not show the limit.
            if newValue.enableDenoiser { newValue.bounceLimit = 0 }
            guard newValue != pathTracerSettings else { return }
            var settings = snapshot.renderSettings
            settings.realistic = newValue
            _ = commit(.updateRenderSettings(settings))
        }
    }
    public var xRayEnabled: Bool = false
    public var overlayOptions: OverlayOptions = OverlayOptions()
    /// Shows baked light instead of the lamps, in the view with scene light.
    var showsBakedLight = false
    /// Nothing is drawn over the work while an agent builds and the person watches.
    var shownOverlays: OverlayOptions {
        if agent?.isQuiet == true { return .none }
        let showsTriangles: Bool
        switch modalSession {
        case .budget(let session): showsTriangles = session.showsTriangles
        case .volumeMesh(let session): showsTriangles = session.showsTriangles
        default: return overlayOptions
        }
        // The shape is what counts here, so bones and handles make room for the triangles.
        var options = overlayOptions
        options.showIcons = false
        options.showOutlines = false
        options.showGizmos = false
        options.showWireframeOverlay = showsTriangles
        return options
    }
    public var snapSettings: SnapSettings = SnapSettings() {
        didSet { if oldValue != snapSettings { preferences.snapSettings = snapSettings } }
    }
    public var transformSpace: TransformSpace = .world
    private(set) var customBasis: simd_double3x3?
    /// The next click on the canvas places the anchor.
    var isPlacingAnchor = false
    public var hasCustomOrientation: Bool { customBasis != nil }
    public var pivotMode: PivotMode = .median
    public var editorCamera: EditorCameraState {
        didSet {
            if viewedCameraID != editorCamera.activeSceneCameraID { viewedCameraID = editorCamera.activeSceneCameraID }
            if isParallelView != editorCamera.isOrthographic { isParallelView = editorCamera.isOrthographic }
        }
    }
    /// What the interface asks about the view. Apart from `editorCamera`, so that turning does not refresh everything that asks.
    private(set) var viewedCameraID: ObjectID?
    private(set) var isParallelView = false
    /// The camera that the shot view shows, while it follows the camera markers.
    @ObservationIgnored private var followedShotCamera: ObjectID?
    public var viewportAspectRatio: Double = 16.0 / 9.0
    public var viewportSizePoints: CGSize = CGSize(width: 800, height: 600)
    public var viewportOnly: Bool = false
    /// The agent at work in this project, if any.
    var agent: LiveAgent?
    @ObservationIgnored private var detailRecovery: Task<Void, Never>?
    public var viewportDetailMode: ViewportDetailMode = .adaptive {
        didSet {
            if oldValue != viewportDetailMode { reevaluateScene() }
        }
    }
    public var isNavigatingAtReducedDetail: Bool { scenePacket?.quality == .interactive }
    public var showLeftSidebar: Bool
    public var showInspector: Bool
    public var showTimeline: Bool
    public var showDiagnosticsPanel: Bool

    // Gizmo drag preview capture
    private var gizmoBaseTransforms: [ObjectID: Transform] = [:]
    /// Where the objects of the current move started.
    @ObservationIgnored private var moveStart: DocumentSnapshot?
    /// Recording adds this clip to a scene without one. It stays the same while a drag is previewed.
    var firstClip: AnimationClip { committedSnapshot.newClip(id: firstClipID) }
    @ObservationIgnored private let firstClipID = ClipID()
    private var turntableTask: Task<Void, Never>?

    // Modal live preview & sculpt
    /// The value being typed, for a bevel or a mesh tool.
    public internal(set) var bevelInput = ""
    /// The shape of the last bevel, kept for the next one.
    public private(set) var bevelProfile = 0.5
    public private(set) var bevelCorner = MeshBevelCorner.smooth
    public internal(set) var modalSession: ModalToolSession? {
        didSet {
            // The field that was typed in goes away with its tool, and would take the keyboard along.
            if (oldValue == nil) != (modalSession == nil) { workspaceSplit.focusViewport() }
        }
    }
    /// Where the pointer drags the active tool, for the value that follows it.
    var toolPointer: CGPoint?
    @ObservationIgnored var hoverPoint: CGPoint?
    @ObservationIgnored var ripSides: [RipSide] = []
    /// The side a rip was on when typing began.
    @ObservationIgnored var typingSide = 1.0
    public var sculptSettings: SculptBrushSettings = SculptBrushSettings()
    public var uvOptions: UVOverlayOptions = UVOverlayOptions()
    @ObservationIgnored private var shadingBeforeMaterials: ShadingMode?
    public private(set) var uvAnalysis: UVAnalysisReport?
    public private(set) var activeSnapMarker: SnapMarkerOverlayState?
    @ObservationIgnored private var snapScene: SnapScene?
    @ObservationIgnored private var snapNormal: SIMD3<Double>?
    @ObservationIgnored var editPreviewError: String?
    /// Where the slider of a running Inset ends. Nil if these faces cannot be inset.
    @ObservationIgnored private(set) var insetWidest: Double?
    public private(set) var activeBrushCursor: BrushCursorOverlayState?

    private(set) var sculptStroke: SculptStroke?
    private var sculptAnchor: (point: SIMD3<Double>, normal: SIMD3<Double>)?
    private var hasPlacedStamp = false
    private var sculptSourceRevision: UInt64?
    var dynamicSculptID: MeshID?
    var dynamicEdgeLength = 0.05
    private var activeSculptObjectID: ObjectID?
    private var activeSculptMeshID: MeshID?
    private var lastSculptWorldPos: SIMD3<Double>?
    private var sculptPreviewMeshOverride: (meshID: MeshID, mesh: MeshHandle)?

    // V1.3 3D Texture Paint state
    let groomTool = GroomTool()
    let quadDraw = QuadDrawTool()
    let references = ReferenceTool()
    let cameraView = CameraViewTool()
    let sharing = SharedEditing()
    let sceneDrag = SceneListDrag()
    /// The view before isolating, and the one that isolating chose.
    @ObservationIgnored var isolatedView: (before: EditorCameraState, chosen: EditorCameraState)?
    let knife = KnifeTool()
    let uv = UVTool()
    let sculptTool = SculptTool()
    let select = SelectTool()
    let lastAction = LastActionTool()
    let rig = RigTool()
    let shapes = ShapeKeyTool()
    @ObservationIgnored private var showedShapeStage = false
    let boneAttach = BoneAttachTool()
    let hairDraw = HairDrawTool(), hairShape = HairShapeTool()
    let areas = ModifierAreas()
    let curve = CurveTool()
    let curves = CurveDesk()
    let lattice = LatticeTool()
    let paint = PaintTool()
    let colorPaint = ColorPaintTool()
    let keys = KeyEditSession()
    @ObservationIgnored var keyStamp: KeyStamp?
    public var isTexturePaintModeEnabled: Bool { paint.isOn || colorPaint.isOn }
    var activePaintStroke: (any PaintPreviewSource)? { paint.activeStroke }
    let physicsCanvas = PhysicsCanvas()
    let effectsCanvas = EffectsCanvas()
    let volumeCanvas = VolumeCanvas()
    /// The joint that the canvas handles and Delete act on, with its settings open in the inspector. Choosing objects lets go of it.
    public var selectedPhysicsJointID: UUID? {
        didSet { if oldValue != selectedPhysicsJointID { onRequestViewportRedraw?() } }
    }
    // V1.9 Weight Heatmap overlay state
    public var showWeightHeatmap: Bool = false
    public var weightHeatmapJointIndex: Int = 0
    private var mapBake: Task<TileBakeBatch, any Error>?
    private var bakeSerial: UInt64 = 0
    let wear = SurfaceWearSession()
    let realistic = RealisticSession()
    let textureSets = TextureSetSession()
    let lightBakes = LightBakeSession()
    @ObservationIgnored private var showedPaint = false
    /// The copy an agent's script is working on. The canvas shows it, and the project stays as it is.
    @ObservationIgnored var scriptDraft: DocumentSnapshot? {
        didSet {
            navigationSource = nil
            reevaluateScene()
        }
    }
    let physics = PhysicsController()
    let effects = EffectsController()
    let volumes = VolumeController()
    let motionCache = MotionCacheController()
    let materialNodes = MaterialNodeSession()
    let compositing = CompositeSession(usesMetal: ProcessInfo.processInfo.environment["MACPOLY_SIMULATE_NO_METAL"] != "1")
    /// The part of the picture that stills and the preview render, from 0 to 1 across and down. Nil renders all of it.
    var renderRegion: CGRect?

    // Animation & timeline state (Auto Key starts OFF per ANIM-02!)
    public var currentFrame: Int = 0 {
        didSet {
            if currentFrame != oldValue {
                if !unkeyedMoves.places.isEmpty {
                    unkeyedMoves.places = [:]
                    pendingTemporaryPoseWarning = nil
                }
                refreshScene(deferred: isPlaying && !history.hasActivePreview)
            }
        }
    }
    public private(set) var isPlaying: Bool = false
    public private(set) var actualFPS: Double = 0.0
    public var autoKeyEnabled: Bool = false
    public var pendingTemporaryPoseWarning: String? {
        didSet {
            // Without the question, the objects go back to their keys.
            guard pendingTemporaryPoseWarning == nil, !unkeyedMoves.places.isEmpty else { return }
            unkeyedMoves.places = [:]
            reevaluateScene()
        }
    }
    public var isTextFieldFocused: Bool = false

    private var playbackTask: Task<Void, Never>?
    private var playbackStartTime: CFAbsoluteTime = 0.0
    private var playbackStartFrame: Int = 0
    private var playbackFrameCounter: Int = 0
    /// Ticks of the rounds that the clip on show has finished since Play was pressed.
    private var playbackPassed: Int64 = 0
    private var playbackFPSWindowStart: CFAbsoluteTime = 0.0

    // Health, repair, migration, Metal & recovery banners
    public var isMetalAvailable: Bool = true
    public var metalFailureMessage: String?
    /// The canvas has no picture yet, because macOS still prepares the shaders of a new version.
    public var viewIsGettingReady = false
    public var wasMigratedFromVersion: String?
    public var recoveryProtectionWarning: String?
    public private(set) var diagnostics: [DiagnosticItem] = []
    public var selectedDiagnostic: DiagnosticItem?
    public var statusBannerMessage: String?
    /// A button beside one message. It goes when another message takes its place.
    var statusBannerOffer: StatusOffer?
    public var highlightedModifierID: ModifierID?

    // Sheets / overlays driven by document state
    var deletionReview: ObjectDeletion?
    var motionKeys: MotionKeysRequest?
    var figureReference: FigureReferenceSession?
    var showGameSet = false
    var collectionMove: CollectionMove?
    var arrangeSelection: ArrangeSelection?
    var renameSelection: RenameSelection?
    /// The object, collection or material whose library entry is being edited.
    var assetEditing: AssetEditing?
    /// Opens the Library on the artist's own assets. The window sets it.
    @ObservationIgnored var onBrowseAssets: (@MainActor () -> Void)?
    @ObservationIgnored var onShowCompositing: (@MainActor () -> Void)?
    public var isCommandPalettePresented: Bool = false
    public var isShortcutOverlayPresented: Bool = false
    // This session is local to the open shot. It grants no persistent access.
    public var activeProject: ProjectFile?
    public var showProjectSettings = false

    public var showImageLinks = false

    // V1.6 Procedural Geometry & Shader Node Graph Editor state
    public var isNodeEditorOpen: Bool = false
    public var nodeEditorMode: NodeEditorMode = .geometry
    public var activeNodeShaderMaterialID: MaterialID? = nil

    // Document callbacks wired by MacPolyDocument
    public var onCommittedRevisionChanged: ((DocumentSnapshot) -> Void)?
    public var onRequestSaveCopy: (() -> Bool)?
    @ObservationIgnored var mediaDirectory: (() -> URL?)?
    public var onDirtyStateChanged: ((Bool) -> Void)?
    public var onRequestViewportRedraw: (() -> Void)?
    public var onRetryTracing: (() -> Void)?

    // Measurement two-point tool state
    public var measurePointA: SIMD3<Double>?
    public var measurePointB: SIMD3<Double>?

    // V9.1 Proportional Editing (Soft Selection) state for Edit Mode (O hotkey + Falloff + Radius)
    public var proportionalEditingEnabled: Bool = false
    public var proportionalRadius: Double = 0.75
    public var proportionalFalloff: FalloffMode = .smooth

    // Internal guard against re-entrant NSUndoManager callbacks
    private var isPerformingUndoRedo: Bool = false
    @ObservationIgnored private var isRebuildingUndoMenu = false

    public enum ExchangeSheetKind: Identifiable, Sendable {
        case exportGLB(currentPose: Bool)
        case exportUSDZ(currentPose: Bool)
        case importGLB
        case exportOBJ
        case importOBJ
        case importFBX
        case importUSD
        /// Files of any kind.
        case importScene

        public var id: String {
            switch self {
            case .exportGLB(let pose): return pose ? "exportGLBPose" : "exportGLB"
            case .exportUSDZ(let pose): return pose ? "exportUSDZPose" : "exportUSDZ"
            case .importGLB: return "importGLB"
            case .exportOBJ: return "exportOBJ"
            case .importOBJ: return "importOBJ"
            case .importFBX: return "importFBX"
            case .importUSD: return "importUSD"
            case .importScene: return "importScene"
            }
        }
    }

    /// Set by the window that shows this document. Call the beginImport functions instead.
    @ObservationIgnored var presentImport: ((ExchangeSheetKind, [URL]) -> Void)?

    // MARK: - Initialization

    public init(
        initialSnapshot: DocumentSnapshot,
        preferences: UserPreferences = .shared
    ) {
        self.preferences = preferences
        let history = TransactionHistory(initialSnapshot: initialSnapshot)
        self.history = history
        self.sessionReports = history.enableReports()
        // The canvas never waits for particles. Renders and exports have evaluators of their own, which do.
        self.evaluator = SceneEvaluator(particles: .nearest)
        self.snapshot = initialSnapshot
        self.selection = initialSnapshot.defaultInitialSelection
        let view = EditorCameraState(persisted: preferences.lastEditorCamera)
        self.editorCamera = view
        self.viewedCameraID = view.activeSceneCameraID
        self.isParallelView = view.isOrthographic
        self.showLeftSidebar = preferences.showLeftSidebar
        self.showInspector = preferences.showInspector
        self.showTimeline = preferences.showTimeline
        self.showDiagnosticsPanel = preferences.showDiagnosticsPanel
        self.snapSettings = preferences.snapSettings
        self.snapSettings.targetObjectID = nil

        // Detect simulated Metal unavailability for PLAT-01 testing
        if ProcessInfo.processInfo.environment["MACPOLY_SIMULATE_NO_METAL"] == "1" {
            self.isMetalAvailable = false
            self.metalFailureMessage = PolyMetalError.noMetalDevice.localizedDescription
        }

        materialNodes.editor = self
        compositing.host = self
        particleUpdates = NotificationCenter.default.publisher(for: ParticleStore.didChange).sink { [weak self] _ in
            // Always posted on the main queue.
            MainActor.assumeIsolated { self?.showSolvedParticles() }
        }
        reevaluateScene()
    }

    // MARK: - Computed Properties

    public var isDirty: Bool { history.isDirty }
    public var canUndo: Bool { (history.canUndo || materialNodes.hasDrafts || compositing.hasDraft) && !hasActivePreview }
    public var canRedo: Bool { history.canRedo && !hasActivePreview }
    public var undoLabel: String? { history.undoLabel }
    public var redoLabel: String? { history.redoLabel }
    @ObservationIgnored private var draggedGraphObject: ObjectID?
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
        scenePacket?.instances.contains(where: \.usedReducedViewportLevel) ?? false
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
        if selection.mode == .sculpt, let sculpt = snapshot.sculpts[mData.meshID] { return sculpt.activeMesh }
        return snapshot.meshes[mData.meshID]
    }

    private(set) var paintMoveQuestion: PaintMoveQuestion?
    /// Paint that the artist agreed to move, so that nothing asks twice.
    @ObservationIgnored private var movablePaint = Set<PaintedMap>()

    public var activeMeshSharedCount: Int {
        guard let mData = activeMeshObjectData else { return 0 }
        return snapshot.meshInstanceCount(meshID: mData.meshID)
    }

    public var activeClip: AnimationClip? { snapshot.shownClip }

    public var activeMeshNeedsTriangulationForSculpt: Bool {
        if let id = activeMeshObjectData?.meshID, snapshot.sculpts[id] != nil || dynamicSculptID == id { return false }
        guard let mesh = activeMeshHandle else { return false }
        for face in mesh.faces {
            if face.cornerCount != 3 { return true }
        }
        return false
    }

    public var currentCommandContext: CommandContext {
        var context = CommandContext(
            workspace: workspace,
            mode: selection.mode,
            domain: selection.domain,
            selection: selection,
            hasActivePreview: hasActivePreview,
            isReadOnly: snapshot.isReadOnly,
            canUndo: history.canUndo,
            canRedo: history.canRedo,
            hasMetalDevice: isMetalAvailable,
            isTextFieldFocused: isTextFieldFocused,
            curve: curves.situation(self)
        )
        if case .own = keyChoice { context.keysWithoutSelection = true }
        return context
    }

    public var selectionSummaryText: String {
        if lattice.owns(self) { return lattice.summary(in: self) }
        switch selection.mode {
        case .object:
            let count = selection.selectedObjectIDs.count
            if let picture = references.selected(in: self) { return "Picture: \(picture.name)" }
            if let joint = physicsCanvas.selected(in: self) { return "Joint: \(joint.name)" }
            if count == 0 { return "Nothing selected" }
            if count == 1, let name = activeObject?.name {
                return "Object: \(name)"
            }
            return "\(count) objects selected"
        case .edit:
            if curve.owns(self) { return curve.summary(in: self) }
            let domainName: String
            let count = selection.totalComponentCount
            switch selection.domain {
            case .vertex: domainName = count == 1 ? "vertex" : "vertices"
            case .edge: domainName = count == 1 ? "edge" : "edges"
            case .face: domainName = count == 1 ? "face" : "faces"
            }
            let objName = selection.selectedObjectIDs.count > 1
                ? "\(selection.selectedObjectIDs.count) meshes" : (activeObject?.name ?? "Mesh")
            return "\(objName): \(count) \(domainName) selected"
        case .sculpt:
            let objName = activeObject?.name ?? "Mesh"
            return "\(objName): \(sculptSettings.brush.displayName) brush"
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
        let reduced = viewportDetailMode == .adaptive && !isPlaying && !hasActivePreview &&
            selection.mode == .object && (isNavigatingAtReducedDetail || (overBudget && canReduceSubdivision))
        refreshScene(deferred: false, navigating: true, reduced: reduced)
        guard reduced else { return }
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

    /// Only the interface checks change this, to follow a small body the way a dense one is followed.
    @ObservationIgnored var followedTriangles = 40_000

    /// The size counts as well as the last time, because the still view before a change comes from the cache.
    private var isSlowToEvaluate: Bool {
        lastEvaluationStats.visibleTriangleCount >= followedTriangles || lastEvaluationStats.lastEvaluationMilliseconds > 8
    }

    public func closeEvaluation() {
        stopTurntable()
        previewJob?.cancel()
        previewJob = nil
        detailRecovery?.cancel()
        detailRecovery = nil
        playbackTask?.cancel()
        playbackTask = nil
        isPlaying = false
        cancelMapBake()
        wear.cancel()
        textureSets.cancel()
        lightBakes.cancel()
        physics.close()
        effects.close()
        volumes.close()
        materialNodes.close()
        compositing.close()
        rig.close()
        paint.close()
        colorPaint.release()
        previews.close()
        playbackEvaluation?.cancel()
        playbackEvaluation = nil
        particleUpdates = nil
        ParticleStore.shared.forget(history.committedSnapshot.documentID)
        evaluator.clearCaches()
    }

    /// Particles are solved in the background, and more of them are ready now.
    private func showSolvedParticles() {
        // Playback asks for its next frame anyway, and a paint stroke is not interrupted: its end draws the scene again.
        guard !isPlaying, activePaintStroke == nil, currentPacket?.awaitsParticles == true else { return }
        refreshScene(deferred: true)
    }

    @ObservationIgnored private let visibleParts = VisiblePartCache()

    /// During a Live Link drag, keep the newest sample queued behind the one in progress.
    /// Apply and cancel use the ordinary synchronous refresh, which discards queued samples.
    func previewCADChange() {
        refreshScene(deferred: false, trackingCAD: true)
    }

    private func refreshScene(deferred: Bool, navigating: Bool = false, reduced: Bool = false, trackingCAD: Bool = false,
                              checkPlacement: Bool = false) {
        detailRecovery?.cancel()
        detailRecovery = nil
        let shot = workspace == .render
        let quality: EvaluationQuality = shot ? .full :
            (viewportDetailMode == .lockedFull ? .viewportFull : (reduced ? .interactive : .viewport))
        let follows = !shot && !deferred && !navigating && (trackingCAD || rig.isChangingPose || keys.isDragging || colorPaint.isPainting) && isSlowToEvaluate
        if !follows { previews.cancel() }
        playbackEvaluation?.cancel()
        playbackEvaluation = nil
        // The history request changes on selection, edits and undo, including
        // when an undo restores an earlier revision. Transient mesh and paint
        // overrides live outside history, so exclude them at BOTH ends of reuse.
        let source = navigationSource
        navigationSource = nil
        let canReuse = !shot && !deferred && !isPlaying && !hasActivePreview &&
            sculptPreviewMeshOverride == nil && activePaintStroke == nil &&
            evaluator.resourceBroker.snapshot.pressure != .critical
        if navigating, canReuse, let source, history.accepts(source.request), source.frame == currentFrame,
           snapshot.generation == history.currentSnapshot.generation,
           let packet = currentPacket, packet.quality == quality, !packet.hasBlockingErrors,
           editorCamera.activeSceneCameraID == nil {
            let camera = editorCamera.cameraOverride(aspectRatio: viewportAspectRatio)
            navigationSource = source
            publishScene(evaluator.reproject(packet, cameraOverride: camera), repairIssues: snapshot.repairIssues, onlyTurned: true)
            return
        }
        if navigating, cameraView.isMoving, let packet = currentPacket, packet.documentRevision == snapshot.revision {
            navigationSource = source
            publishScene(packet, repairIssues: snapshot.repairIssues)
            return
        }
        var evalSnapshot = history.effectiveSnapshot
        let staged = shapes.stage(evalSnapshot, selection: history.effectiveSelection, workspace: workspace)
        if let staged { evalSnapshot = staged }
        if let sculptOverride = sculptPreviewMeshOverride {
            evalSnapshot.sculpts[sculptOverride.meshID] = nil
            evalSnapshot.meshes[sculptOverride.meshID] = sculptOverride.mesh
        }
        self.snapshot = evalSnapshot
        self.selection = history.effectiveSelection
        if staged != nil, let stage = shapes.stage { evalSnapshot = stage.picturing(evalSnapshot) }
        // The camera may be gone after an undo.
        if let id = editorCamera.activeSceneCameraID, snapshot.objects[id]?.kind.cameraData == nil { editorCamera.activeSceneCameraID = nil }
        materialNodes.show(in: &evalSnapshot)
        // Paint that is not in the document yet shows on the canvas only.
        let painted = shot ? nil : paint.shown(evalSnapshot)
        if let painted { evalSnapshot = painted }
        // Parts hidden while sculpting leave the picture only.
        if !shot, selection.mode == .sculpt, let id = activeMeshObjectData?.meshID, evalSnapshot.sculpts[id] == nil,
           let mesh = evalSnapshot.meshes[id], let visible = sculptTool.hidingFaces(mesh, inStroke: isSculpting) {
            evalSnapshot.meshes[id] = visible
        }
        if !shot { visibleParts.hideParts(in: &evalSnapshot, selection: selection) }

        followCameraCuts(in: evalSnapshot)
        // A keyed object follows the pointer, and stays there until the move is keyed or the playhead goes on.
        if !shot { evalSnapshot = evalSnapshot.showingMoves(of: movesWithoutKeys) }
        // Only while playing. At rest a frame always shows the same pose, as in a finished picture.
        if !shot, isPlaying { evalSnapshot = evalSnapshot.goingOn(for: playbackPassed) }

        let drafted = shot ? nil : scriptDraft
        if let drafted { evalSnapshot = drafted }

        // Resolve the camera and rest pose exactly as an output request would.
        let clipID = shot ? evalSnapshot.renderSettings.activeClipID : activeClip?.id
        let aspect = shot ? evalSnapshot.renderSettings.aspectRatio : viewportAspectRatio
        let visibleSelection = shot ? SelectionState() : selection
        let camOverride: CameraOverride?
        let camObjectID: ObjectID?
        if shot {
            camOverride = nil
            camObjectID = nil // the shot camera of this frame
        } else if let sceneCamID = editorCamera.activeSceneCameraID,
           evalSnapshot.objects[sceneCamID]?.kind.cameraData != nil {
            camOverride = nil
            camObjectID = sceneCamID
        } else {
            camOverride = editorCamera.cameraOverride(aspectRatio: aspect)
            camObjectID = nil
        }

        if deferred {
            playbackEvaluation = previews.submit(snapshot: evalSnapshot, clipID: clipID, frame: currentFrame,
                selection: visibleSelection, cameraOverride: camOverride, cameraObjectID: camObjectID,
                aspectRatio: aspect, history: history, quality: quality) { [weak self] packet in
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
        // A dense body takes longer than one step of the pointer. The canvas follows with the newest pose, and the
        // end of the change comes back here without `follows`, so what stays is always the exact pose.
        if follows, previews.follow(snapshot: evalSnapshot, clipID: clipID, frame: currentFrame, selection: visibleSelection,
                                    cameraOverride: camOverride, cameraObjectID: camObjectID, aspectRatio: aspect, quality: quality,
                                    meshPreview: history.hasMeshPreview,
                                    publish: { [weak self] in self?.publishScene($0, repairIssues: evalSnapshot.repairIssues) }) { return }
        let request = history.request
        let packet = evaluator.evaluate(
            snapshot: evalSnapshot,
            clipID: clipID,
            frame: currentFrame,
            quality: quality,
            selection: visibleSelection,
            cameraOverride: camOverride,
            cameraObjectID: camObjectID,
            aspectRatio: aspect,
            changes: painted != nil || drafted != nil || showedPaint || staged != nil || showedShapeStage ? nil :
                history.hasActivePreview ? history.previewSession?.latestOutcome?.changes : history.lastChanges,
            meshPreview: history.hasMeshPreview
        )
        showedPaint = painted != nil || drafted != nil
        showedShapeStage = staged != nil
        // Rebuild overlays before publishing if a committed edit removed the selected copy.
        if checkPlacement, !hasActivePreview, !isPlaying, scriptDraft == nil, !packet.hasBlockingErrors,
           let id = selection.activePlacementID, let host = selection.activeObjectID,
           placementWasRemoved(id, on: host, in: packet) {
            var selected = selection
            selected.activePlacementID = nil
            history.updateSelection(selected)
            reevaluateScene()
            return
        }
        if canReuse { navigationSource = (request, currentFrame) }
        publishScene(packet, repairIssues: evalSnapshot.repairIssues)
    }

    private func placementWasRemoved(_ id: UInt64, on host: ObjectID, in packet: RenderPacket) -> Bool {
        let scene = committedSnapshot
        guard scene.effectiveViewportVisible(objectID: host) else { return false }
        // A referenced graph can change which copy became mesh even
        // when the host itself did not change. Prefer a surviving ID.
        let batches = packet.instanceBatches.filter { $0.prototype.objectID == host }
        if batches.contains(where: { $0.placements.contains { $0.stableID == id } }) { return false }
        if packet.realizedSources[host]?.contains(where: { $0.stableID == id }) == true { return true }

        // Inferring a deletion from a missing row needs a host edit or reveal.
        guard let changes = history.lastChanges, changes.toRevision == scene.revision,
              let object = scene.objects[host], let mesh = object.kind.meshData else { return false }
        let graphEdit = PropertyReference(documentID: scene.documentID, kind: .object, entityID: host.rawValue, property: .modifiers)
        guard changes.properties.contains(graphEdit) || changes.revealedObjects.contains(host) ||
              changes.revealedCollections.contains(where: { scene.isCollection(object.collectionID, inside: $0) })
        else { return false }

        guard let graph = mesh.geometryGraph else {
            return packet.instances.contains { $0.objectID == host && $0.viewportVisible }
        }

        // A selection field can only omit points here. When the single
        // visible batch accounts for every authored point, none are hidden.
        // Branches and nested emitters can still have selectable spreadsheet rows.
        let emitters = graph.nodes.filter { [.instanceOnPoints, .objectInfo, .collectionInfo, .group].contains($0.kind) }
        guard emitters.count == 1, let emitter = emitters.first, emitter.kind == .instanceOnPoints,
              !emitter.muted,
              batches.count == 1, let batch = batches.first, batch.prototype.viewportVisible,
              let output = graph.nodes.first(where: { $0.kind == .groupOutput }) else { return false }
        return authoredPlacementCount(through: emitter.id, to: output.id, in: graph) == batch.placements.count
    }

    private func authoredPlacementCount(through emitter: NodeID, to output: NodeID, in graph: GeometryNodeGraph) -> Int? {
        var upstream: [NodeID: NodeID] = [:]
        for link in graph.links where link.fromSocket == link.toSocket &&
            (link.toSocket == "Geometry" || link.toSocket == "Points" || link.toSocket == "Curve") {
            guard upstream.updateValue(link.fromNodeID, forKey: link.toNodeID) == nil else { return nil }
        }
        var kinds = Dictionary(graph.nodes.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })

        // Transforms and stored values leave placement IDs and counts intact.
        // A store selection limits writes and passes every row through.
        var current = output
        while upstream[current] != emitter {
            guard let source = upstream[current], let kind = kinds.removeValue(forKey: source),
                  [.transform, .translateInstances, .rotateInstances, .scaleInstances, .storeValue].contains(kind)
            else { return nil }
            current = source
        }
        current = emitter
        while let source = upstream[current], kinds[source] == .storeOnPoints {
            kinds.removeValue(forKey: source)
            current = source
        }
        guard let sampler = upstream[current], kinds[sampler] == .curveToPoints,
              let points = graph.nodes.first(where: { $0.id == sampler }),
              !points.muted, points.setting("mode") == .string("count"),
              // A keyed input can hide a row just for this frame.
              !graph.inputs.contains(where: { $0.targets.contains(.init(sampler, key: "count")) }),
              case .int(let count) = points.setting("count"), count > 0 else { return nil }

        // Count applies per spline. Mesh Edges to Curve can temporarily produce
        // only one spline when a field hides the edges of the others.
        current = sampler
        while let source = upstream[current], let kind = kinds.removeValue(forKey: source) {
            switch kind {
            case .curveLine, .curveCircle, .objectCurve: return count
            case .trimCurve, .resampleCurve, .setCurveRadius, .storeOnCurve: current = source
            default: return nil
            }
        }
        return nil
    }

    private func publishScene(_ packet: RenderPacket, repairIssues: [DiagnosticItem], onlyTurned: Bool = false) {
        let framed = cameraView.framing(packet, in: self)
        self.currentPacket = framed
        if !onlyTurned || scenePacket == nil { self.scenePacket = framed }
        followLight()
        self.lastEvaluationStats = packet.stats

        // Merge document repair diagnostics + evaluation diagnostics
        var mergedDiags = repairIssues
        mergedDiags.append(contentsOf: packet.diagnostics.filter(FollowTarget.isProblem))
        if let recoveryWarn = recoveryProtectionWarning {
            mergedDiags.append(DiagnosticItem(
                code: "DOC_RECOVERY_UNPROTECTED",
                severity: .warning,
                message: recoveryWarn,
                suggestedAction: "Verify disk space and permissions for Application Support/MacPoly/Recovery."
            ))
        }
        if diagnostics != mergedDiags { self.diagnostics = mergedDiags }
        if !hasActivePreview {
            sessionReports.observeDiagnostics(mergedDiags, scene: history.committedSnapshot)
        }

        paint.sceneChanged()
        onRequestViewportRedraw?()
    }

    public func buildOverlayContext() -> ViewportOverlayContext {
        if workspace == .render {
            return ViewportOverlayContext(options: .none, show3DCursor: false)
        }
        var icons: [SceneIconOverlayItem] = []
        let selectedSet = Set(selection.selectedObjectIDs)
        let pose = currentPacket?.evaluatedPose
        let quiet = rig.isPosing(self) ? [:] : snapshot.quietHelpers

        let shot = cameraView.active(in: self)
        for oid in snapshot.objectOrder where oid != shot {
            guard let obj = snapshot.objects[oid] else { continue }
            if case .mesh = obj.kind { continue }
            guard snapshot.effectiveViewportVisible(objectID: oid),
                  let worldMat = currentPacket?.worldMatrices[oid] else { continue }
            let isSel = selectedSet.contains(oid)
            if quiet[oid] != nil, !isSel { continue }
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
            case .empty where obj.forceField != nil && overlayOptions.showPhysics:
                break // Its own symbol is drawn with the physics shapes.
            // The outline of its box stands for smoke, fire and fog.
            case .empty where obj.volume != nil && showsVolumeBoxes: break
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
        if shownOverlays.showGizmos && selection.mode != .sculpt && !isTexturePaintModeEnabled && !curve.isDrawing && !boneAttach.owns(self) && !hairDraw.owns(self) && !hairShape.owns(self) && !volumeCanvas.isDragging && volumeCanvas.picking == nil {
            let effectiveTool: GizmoToolKind
            if case .transform(let kind, _, _, _, _, _, _, _, _, _) = modalSession {
                switch kind {
                case .move, .extrudeEdges: effectiveTool = .translate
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

        // Lines over the surface would hide the paint. The camera view shows the picture, without lines across it.
        var options = shownOverlays
        if isTexturePaintModeEnabled { options.showOutlines = false; options.showOrigin = false }
        if shot != nil { options.showGrid = false; options.showAxes = false }
        var context = ViewportOverlayContext(
            options: options,
            selection: selection,
            gizmo: gizmo,
            brushCursor: selection.mode == .sculpt ? activeBrushCursor : colorPaint.cursor ?? rig.brushCursor(in: self),
            snapMarker: activeSnapMarker,
            sceneIcons: icons,
            weightHeatmapPoints: heatmapPoints,
            show3DCursor: options.showOrigin,
            highContrast: preferences.effectiveHighContrast
        )
        context.sculptTint = sculptTool.tint(in: self)
        context.hidesSelectionWire = !shapes.shown(self).isEmpty
        // Bones without a figure are all there is to see. The others wait until somebody works on them.
        if !rig.isWorking(self) { context.quietSkeletons = Set(snapshot.objects.values.compactMap { $0.kind.meshData?.skinBinding?.skeletonID }) }
        for skeleton in snapshot.skeletons.values where skeleton.rigAuthoring?.collections.isEmpty == false {
            context.hiddenBones.formUnion(skeleton.hiddenBones)
            // While weights are painted, their colors are what counts.
            if !context.quietSkeletons.contains(skeleton.id), rig.stage != .weights { context.boneColors.merge(skeleton.boneColors) { a, _ in a } }
        }
        context.selectedBones = rig.owns(self) ? rig.bones : []
        context.sketch = quadDraw.overlay(editor: self) ?? knife.overlay(editor: self) ?? sculptTool.overlay(editor: self)
            ?? hairDraw.marks(editor: self) ?? boneAttach.overlay(editor: self) ?? rig.overlay(editor: self) ?? curve.overlay(editor: self) ?? lattice.overlay(editor: self) ?? references.marks(in: self) ?? volumeOverlay()
        context.hidesEditCage = curve.owns(self)
        context.hidesFaceDots = modalSession != nil
        rig.trails.add(to: &context.sketch, editor: self)
        boneAttach.addLinks(to: &context.sketch, editor: self)
        context.weights = colorPaint.surface(in: self) ?? rig.weights.surface(in: self) ?? areas.surface(in: self)
        context.references = references.overlays(in: self) + cameraView.overlays(in: self)
        context.showsCameraBlur = cameraView.showsBlur && cameraView.active(in: self) != nil && !xRayEnabled &&
            (shadingMode == .materialPreview || shadingMode == .sceneLit)
        return context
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

    // MARK: - Single Undo Authority & Committed Mutations (EDIT-01 / PLAT-02)

    /// False while an agent builds and the person watches. Says how to step in.
    func personMayEdit() -> Bool {
        guard let agent, !agent.personMayEdit else { return true }
        reportTransientError("\(agent.runsScript ? "\(agent.session.name)\u{2019}s script" : agent.session.name) is building. Choose Take Over to edit by hand.")
        return false
    }

    /// The look that shows materials and light, so a watched build is never plain gray.
    func showLitLook() {
        if shadingMode == .solid || shadingMode == .wireframe { shadingMode = .sceneLit }
    }

    /// The frame a person looks at, for everything that keeps an attached object where it is seen.
    var attachmentMoment: BoneAttachmentMotion.Moment { .init(clipID: activeClip?.id, frame: currentFrame) }

    func releasing(_ command: DocumentCommand) -> DocumentCommand {
        BoneAttachmentMotion.releasing(command, in: committedSnapshot, at: attachmentMoment)
    }

    @discardableResult
    public func commit(_ command: DocumentCommand, policy: OversizedEditPolicy = .warn) -> Bool {
        guard personMayEdit() else { return false }
        paint.finish()
        if hasActivePreview {
            reportTransientError("Apply (Return) or Cancel (Escape) the active '\(modalSession?.title ?? "Preview")' preview first.")
            return false
        }
        if !isMetalAvailable && isGeometryEditingCommand(command) {
            reportTransientError("This Mac’s graphics chip is not available, so shapes can’t be changed right now.")
            return false
        }

        let settled = HairMotion.settling(releasing(command), in: committedSnapshot)
        guard let command = redirectingToShape(settled) else { return false }
        let result = history.commit(command: command, policy: policy)
        guard handleHistoryCommitResult(result, retryCommand: command) else { return false }
        lastAction.remember(LastAction(command), step: history.newestStep)
        return true
    }

    /// While a shape key is edited, what the tools do to the mesh on the canvas goes into that key.
    private func redirectingToShape(_ command: DocumentCommand) -> DocumentCommand? {
        guard let stage = shapes.stage else { return command }
        do { return try stage.redirecting(command, in: history.committedSnapshot) } catch {
            reportTransientError(error.localizedDescription)
            return nil
        }
    }

    /// Executes a `DocumentCommand` synchronously on the main actor for programmatic/MCP callers,
    /// integrating directly with `NSUndoManager` and refreshing the live Metal viewport.
    @discardableResult
    public func executeCommand(
        _ command: DocumentCommand,
        label: String? = nil,
        author: String? = nil,
        joiningPrevious: Bool = false
    ) throws -> (snapshot: DocumentSnapshot, selection: SelectionState, diagnostics: [DiagnosticItem]) {
        try execute(label: label, author: author, joiningPrevious: joiningPrevious, action: LastAction(command),
                    shapesMeshes: isGeometryEditingCommand(command)) {
            history.commit(command: HairMotion.settling(releasing(command), in: history.committedSnapshot), policy: .warn)
        }
    }

    /// Makes the changes of a finished script, as one undo step.
    func execute(_ outcome: ScriptOutcome, author: String? = nil, label: String? = nil) throws {
        try execute(label: label, author: author, shapesMeshes: outcome.scene != nil || outcome.command.map(isGeometryEditingCommand) == true) {
            outcome.apply(to: history) ?? .failed(.invalidOperation("The script changed nothing."))
        }
    }

    @discardableResult
    private func execute(
        label: String? = nil, author: String? = nil, joiningPrevious: Bool = false, action: LastAction? = nil, shapesMeshes: Bool,
        _ commit: () -> HistoryCommitResult
    ) throws -> (snapshot: DocumentSnapshot, selection: SelectionState, diagnostics: [DiagnosticItem]) {
        // Only an agent's own calls name an author. Everything else here is the person's.
        if author == nil, let agent, !agent.personMayEdit {
            throw PolyCoreError.invalidOperation("\(agent.session.name) is building. Choose Take Over to edit by hand.")
        }
        paint.finish()
        if hasActivePreview {
            throw PolyCoreError.invalidPreviewState(
                "Apply or cancel the active '\(modalSession?.title ?? "Preview")' preview before running an automated command."
            )
        }
        if !isMetalAvailable && shapesMeshes {
            throw PolyCoreError.invalidOperation(
                "This Mac’s graphics chip is not available, so shapes can’t be changed right now."
            )
        }

        switch commit() {
        case .committed(_, _, let outcome):
            let effectiveLabel = (label?.isEmpty == false) ? label! : outcome.label
            if let author { history.creditLastStep(to: author, label: effectiveLabel, joiningPrevious: joiningPrevious) }
            // A joined edit belongs to the step that is registered already.
            if author != nil, !joiningPrevious {
                registerStepOfItsOwn(label: effectiveLabel)
            } else if let um = undoManager, !isPerformingUndoRedo, !joiningPrevious {
                let openedGroup = (um.groupingLevel == 0)
                if openedGroup { um.beginUndoGrouping() }
                registerNSUndoStep(label: effectiveLabel)
                if openedGroup { um.endUndoGrouping() }
            }
            if !outcome.diagnostics.isEmpty {
                statusBannerMessage = Self.note(outcome.diagnostics)
            } else {
                statusBannerMessage = nil
            }
            // Several edits in one step cannot be corrected through the values of the last one.
            lastAction.remember(joiningPrevious ? nil : action, step: history.newestStep)
            // An agent's step does not open the card in front of the person. The key for the card still does.
            if author != nil { lastAction.closedStep = history.newestStep }
            showCommittedScene()
            return (
                snapshot: history.committedSnapshot,
                selection: history.currentSelection,
                diagnostics: outcome.diagnostics
            )

        case .requiresConfirmation(let warning):
            throw PolyCoreError.invalidOperation(warning.message)

        case .failed(let error):
            displayError(error.localizedDescription)
            throw error
        }
    }

    /// One deletion can let go of a sword and change links as well. Both are told. Otherwise the first remark is enough.
    private static func note(_ remarks: [DiagnosticItem]) -> String? {
        let told = remarks.filter { $0.code == LostObjectLink.code || $0.code == "BONE_ATTACHMENT" }
        return told.isEmpty ? remarks.first?.message : told.map(\.message).joined(separator: " ")
    }

    func handleHistoryCommitResult(
        _ result: HistoryCommitResult,
        retryCommand: DocumentCommand?
    ) -> Bool {
        switch result {
        case .committed(_, _, let outcome):
            // A step that was too large to keep has nothing to go back to.
            if history.canUndo { registerNSUndoStep(label: outcome.label) }
            if !outcome.diagnostics.isEmpty {
                statusBannerMessage = Self.note(outcome.diagnostics)
            } else {
                statusBannerMessage = nil
            }
            showCommittedScene()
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
            displayError(error.localizedDescription)
            return false
        }
    }

    private func presentOversizedEditConfirmation(warning: OversizedEditWarning) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "This Step Is Too Large to Undo"
        alert.informativeText = "“\(warning.label)” would need \(OversizedEditWarning.size(warning.estimatedBytes)) to undo, and MacPoly keeps up to \(OversizedEditWarning.size(warning.budgetBytes)) for that. If you go on, this step and the ones before it cannot be undone. A copy keeps the project as it is now."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Save Copy and Continue")
        alert.addButton(withTitle: "Continue Without Undo")
        switch alert.runModal() {
        case .alertSecondButtonReturn:
            if let saveCopy = onRequestSaveCopy, !saveCopy() { return false }
        case .alertThirdButtonReturn: break
        default: return false
        }
        undoManager?.removeAllActions()
        return true
    }

    func showCommittedScene() {
        // Revealing a host can expose a deletion made while it was hidden.
        let checkPlacement = history.lastChanges?.domains.isDisjoint(with: [.modifiers, .visibility]) == false
        refreshScene(deferred: false, checkPlacement: checkPlacement)
        onCommittedRevisionChanged?(history.committedSnapshot)
        onDirtyStateChanged?(history.isDirty)
    }

    private func registerNSUndoStep(label: String) {
        guard let um = undoManager, !isPerformingUndoRedo else { return }
        um.registerUndo(withTarget: self) { target in
            target.performUndoFromNSUndoManager()
        }
        um.setActionName(label)
    }

    /// macOS puts everything up to the next key or click into one undo step. An agent works without either, so its steps
    /// close the one that is open and stay out of the next.
    private func registerStepOfItsOwn(label: String) {
        guard let um = undoManager, !isPerformingUndoRedo else { return }
        while um.groupingLevel > 0 { um.endUndoGrouping() }
        let byEvent = um.groupsByEvent
        um.groupsByEvent = false
        defer { um.groupsByEvent = byEvent }
        um.beginUndoGrouping()
        registerNSUndoStep(label: label)
        um.endUndoGrouping()
    }

    /// Makes the undo menu match the history again after a jump. The menu can hold several edits of one moment as one step,
    /// so going through it could overshoot.
    func rebuildUndoMenu() {
        guard let um = undoManager else { return }
        while um.groupingLevel > 0 { um.endUndoGrouping() }
        um.removeAllActions()
        let steps = history.stepLabels
        for label in steps.undo + steps.redo { registerStepOfItsOwn(label: label) }
        // The later steps move over to Redo without changing the project.
        isRebuildingUndoMenu = true
        defer { isRebuildingUndoMenu = false }
        for _ in steps.redo { um.undo() }
    }

    private func performUndoFromNSUndoManager() {
        guard !isPerformingUndoRedo else { return }
        if isRebuildingUndoMenu {
            let label = undoManager?.undoActionName ?? "Edit"
            undoManager?.registerUndo(withTarget: self) { $0.performRedoFromNSUndoManager() }
            undoManager?.setActionName(label)
            return
        }
        paint.finish()
        isPerformingUndoRedo = true
        defer { isPerformingUndoRedo = false }
        let label = history.undoLabel ?? "Edit"
        if case .success = history.undo() {
            undoManager?.registerUndo(withTarget: self) { target in
                target.performRedoFromNSUndoManager()
            }
            undoManager?.setActionName(label)
            // The message told about a step that may just have gone.
            statusBannerMessage = nil
            showCommittedScene()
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
            // The message told about a step that may just have gone.
            statusBannerMessage = nil
            showCommittedScene()
        }
    }

    public func performUndo() {
        guard personMayEdit() else { return }
        paint.finish()
        if curve.pieces.drop(editor: self) || curve.draw.removeLast(editor: self) { return }
        if hasActivePreview {
            reportTransientError("Apply or cancel the active preview before undoing.")
            return
        }
        if materialNodes.stepBack() || compositing.stepBack() { return }
        if let um = undoManager, um.canUndo {
            um.undo()
            return
        }
        if case .success = history.undo() {
            // The message told about a step that may just have gone.
            statusBannerMessage = nil
            showCommittedScene()
        }
    }

    public func performRedo() {
        guard personMayEdit() else { return }
        if hasActivePreview {
            reportTransientError("Apply or cancel the active preview before redoing.")
            return
        }
        if let um = undoManager, um.canRedo {
            um.redo()
            return
        }
        if case .success = history.redo() {
            // The message told about a step that may just have gone.
            statusBannerMessage = nil
            showCommittedScene()
        }
    }

    /// Undoes the last committed edit, throwing if no undo step is available or a live preview is active.
    public func performUndoThrowing() throws -> (snapshot: DocumentSnapshot, selection: SelectionState) {
        paint.finish()
        if hasActivePreview {
            throw PolyCoreError.invalidPreviewState("Apply or cancel the active preview before undoing.")
        }
        if materialNodes.stepBack() || compositing.stepBack() { return (snapshot: history.committedSnapshot, selection: history.currentSelection) }
        guard history.canUndo else {
            throw PolyCoreError.invalidOperation("Nothing to undo.")
        }
        if let um = undoManager, um.canUndo {
            um.undo()
            return (snapshot: history.committedSnapshot, selection: history.currentSelection)
        }
        switch history.undo() {
        case .success:
            showCommittedScene()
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
            showCommittedScene()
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
        // A live agent can restore the user's selection from before a graph edit.
        history.updateSelection(newSelection)
        refreshScene(deferred: false, checkPlacement: true)
    }

    private func isGeometryEditingCommand(_ command: DocumentCommand) -> Bool {
        switch command {
        case .batch(let commands, _):
            return commands.contains { isGeometryEditingCommand($0) }
        case .setMultires, .replaceMesh, .addPrimitive, .applyModifiersThrough, .applyObjectTransform,
             .addGeometry, .reviseGeometry, .convertGeometry:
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
        if !next.selectedObjectIDs.isEmpty { references.deselect() }
        selectedPhysicsJointID = nil
        volumeCanvas.stopPicking()
        history.updateSelection(next)
        reevaluateScene()
    }

    public func setWorkspace(_ newWorkspace: WorkspaceKind) {
        if newWorkspace == .render {
            guard !hasActivePreview else {
                reportTransientError("Apply or cancel the change you are making before you open Render.")
                return
            }
            stopTurntable()
            stopPlayback()
            closePieMenu()
        }
        // Color and finish only show with materials on, so this stage turns them on and the next one puts the old view back.
        if newWorkspace == .uvMaterials, workspace != .uvMaterials, shadingMode == .solid || shadingMode == .wireframe {
            shadingBeforeMaterials = shadingMode
            shadingMode = .materialPreview
        } else if newWorkspace != .uvMaterials, workspace == .uvMaterials {
            if let old = shadingBeforeMaterials, shadingMode == .materialPreview { shadingMode = old }
            shadingBeforeMaterials = nil
            if isTexturePaintModeEnabled { setTexturePaintMode(false) }
        }
        workspace = newWorkspace
        switch newWorkspace {
        case .sculpt:
            if selection.mode != .sculpt, activeMeshHandle != nil {
                setInteractionMode(.sculpt)
            }
        case .animate:
            showTimeline = true
            // Animating moves whole objects. The brush has no panel here, and it would hide the arrows.
            if selection.mode == .sculpt { setInteractionMode(.object) }
        case .render:
            break
        case .model, .uvMaterials:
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
        if next.mode == .edit, newMode != .edit { paint.keepFaces(of: next) }
        if newMode == .edit {
            guard next.mode != .edit else { return }
            do { try curve.objectID(in: self) != nil ? next.beginCurveEditing(in: snapshot) : next.beginMeshEditing(in: snapshot) }
            catch { reportTransientError(error.localizedDescription); return }
        } else {
            next.mode = newMode
            next.clearComponentSelection()
        }
        history.updateSelection(next)
        curve.stopDrawing(editor: self)
        lattice.stop(editor: self)
        if newMode != .edit { knife.stop(editor: self) }
        if newMode != .sculpt { sculptTool.stop(editor: self) }
        if newMode != .object { rig.stop(editor: self) }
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
        if curve.owns(self) { return } // Curves have one kind of point.
        guard selection.mode == .edit else {
            reportTransientError("Enter Edit mode (Tab) to switch component domains.")
            return
        }
        var next = history.currentSelection
        guard next.domain != domain else { return }
        for id in next.selectedObjectIDs {
            guard let meshID = snapshot.objects[id]?.kind.meshData?.meshID, let mesh = snapshot.meshes[meshID] else { return }
            let ids = next.components(for: id)[next.domain].sorted()
            var converted = MeshComponentSelection()
            if !ids.isEmpty {
                do {
                    let result = try mesh.convertSelection(from: MeshDomain(componentDomain: next.domain),
                        ids: ids, to: MeshDomain(componentDomain: domain)).get()
                    converted[domain] = Set(result)
                    converted.active = result.min()
                } catch { reportTransientError(error.localizedDescription); return }
            }
            next.setComponents(converted, for: id)
        }
        next.domain = domain
        history.updateSelection(next)
        reevaluateScene()
    }

    public func selectAll() {
        if rig.isPosing(self) { rig.selectAll(editor: self); return }
        if let tool = pointTool { tool.selectAll(self); return }
        updateSelection { sel in
            switch sel.mode {
            case .object:
                let selectable = snapshot.selectableObjects
                sel.selectedObjectIDs = selectable
                sel.activeObjectID = selectable.last
            case .edit:
                sel.selectAllComponents(in: snapshot)
            case .sculpt:
                break
            }
        }
    }

    public func invertSelection() {
        if let tool = pointTool { tool.invert(self); return }
        updateSelection { sel in
            switch sel.mode {
            case .object:
                let all = snapshot.selectableObjects
                let current = Set(sel.selectedObjectIDs)
                let inverted = all.filter { !current.contains($0) }
                sel.selectedObjectIDs = inverted
                sel.activeObjectID = inverted.last
            case .edit:
                sel.selectAllComponents(in: snapshot, invert: true)
            case .sculpt:
                break
            }
        }
    }

    public func clearSelection() {
        if let tool = pointTool { tool.clear(self); return }
        if !hasActivePreview { references.deselect() }
        updateSelection { sel in
            if sel.mode == .object {
                sel.selectedObjectIDs.removeAll()
                sel.activeObjectID = nil
            } else {
                sel.clearComponentSelection()
            }
        }
    }

    public func selectEdgeLoop(startEdgeID: UInt64, additive: Bool, owner: ObjectID? = nil) {
        guard let id = owner ?? selection.activeObjectID, selection.selectedObjectIDs.contains(id),
              let meshID = snapshot.objects[id]?.kind.meshData?.meshID,
              let mesh = snapshot.meshes[meshID] else { return }
        switch mesh.selectLoop(startEdgeID: startEdgeID) {
        case .success(let loopIDs):
            updateSelection { sel in
                if !additive { sel.clearComponentSelection() }
                sel.focusComponents(on: id)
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
        extendSelection { mesh, domain, ids in
            try (grow ? mesh.selectGrow(domain: domain, ids: ids) : mesh.selectShrink(domain: domain, ids: ids)).get()
        }
    }

    public func selectConnectedComponents() {
        extendSelection { try $0.selectConnected(domain: $1, ids: $2).get() }
    }

    private func extendSelection(_ transform: (MeshHandle, MeshDomain, [UInt64]) throws -> [UInt64]) {
        guard selection.mode == .edit else { return }
        var next = selection
        do {
            for object in selection.selectedObjectIDs {
                guard let meshID = snapshot.objects[object]?.kind.meshData?.meshID,
                      let mesh = snapshot.meshes[meshID] else { continue }
                var components = selection.components(for: object)
                let ids = components[selection.domain].sorted()
                guard !ids.isEmpty else { continue }
                // Hidden faces are a border for growing and linking.
                let result = try transform(mesh.hidingSculptedFaces(), MeshDomain(componentDomain: selection.domain), ids)
                components[selection.domain] = Set(result)
                components.active = result.min()
                next.setComponents(components, for: object)
            }
            updateSelection { $0 = next }
        } catch { reportTransientError(error.localizedDescription) }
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
        for volume in packet.volumes where selected.contains(volume.objectID) {
            for corner in VolumeBox(world: volume.world, size: volume.volume.size).corners { bounds = bounds.expanded(by: corner) }
            found.insert(volume.objectID)
        }
        for oid in selected.subtracting(found) {
            if let world = packet.worldMatrices[oid] { bounds = bounds.expanded(by: world.transformPoint(.zero)) }
        }
        return bounds
    }

    public func frameSelection() {
        var bounds = pointTool?.bounds(self) ?? .empty
        if selection.mode == .edit, pointTool == nil {
            for id in selection.selectedObjectIDs {
                let ids = selection.components(for: id)[selection.domain].sorted()
                guard !ids.isEmpty, let world = currentPacket?.worldMatrices[id],
                      let meshID = snapshot.objects[id]?.kind.meshData?.meshID,
                      let mesh = snapshot.meshes[meshID],
                      let vertices = try? mesh.componentVertices(selection.domain, ids: ids) else { continue }
                for vid in vertices {
                    if let v = mesh.findVertex(id: vid) {
                        bounds = bounds.expanded(by: world.transformPoint(SIMD3<Double>(pgVec3d: v.position)))
                    }
                }
            }
        }
        if !bounds.isValid && !selection.selectedObjectIDs.isEmpty {
            bounds = boundsInMotion(selection.selectedObjectIDs)
        }
        if let picture = references.selected(in: self) { bounds = BoundingBox3d(points: picture.corners) }
        if !bounds.isValid {
            bounds = currentPacket?.sceneBounds ?? .empty
        }
        editorCamera.frame(bounds: bounds, marginFraction: 0.10, aspectRatio: viewportAspectRatio, covered: coveredByPoseBar)
        persistEditorCamera()
        reevaluateScene()
    }

    public func frameVisibleScene() {
        let visibleIDs = snapshot.objectOrder.filter { snapshot.effectiveViewportVisible(objectID: $0) }
        // What a picture shows comes first. Cameras, lights and helpers may stand far away.
        var bounds = boundsInMotion(visibleIDs.filter {
            switch snapshot.objects[$0]?.kind {
            case .camera, .light, .empty: false
            default: true
            }
        })
        if !bounds.isValid { bounds = evaluatedBounds(visibleIDs) }
        if !bounds.isValid, let packetBounds = currentPacket?.sceneBounds, packetBounds.isValid {
            bounds = packetBounds
        }
        editorCamera.frame(bounds: bounds, marginFraction: 0.10, aspectRatio: viewportAspectRatio, covered: coveredByPoseBar)
        persistEditorCamera()
        reevaluateScene()
    }

    private var openingSubject: SIMD3<Double> {
        let chosen = evaluatedBounds(selection.selectedObjectIDs)
        if chosen.isValid { return chosen.center }
        return currentPacket.flatMap { $0.sceneBounds.isValid ? $0.sceneBounds.center : nil } ?? .zero
    }

    /// Opens a project where it was last looked at from, or on its own shot when nothing can be seen from there.
    func resume(_ view: EditorCameraState) {
        guard let packet = currentPacket else { editorCamera = view; return reevaluateScene() }
        guard let view = view.resumed(in: packet) else { return adoptOpeningView() }
        editorCamera = view
        reevaluateScene()
    }

    /// Opens a saved project on its own shot, or on everything when it has none, instead of on
    /// wherever another project was last viewed from. The view stays free to move.
    func adoptOpeningView() {
        let shot = snapshot.renderSettings.activeCameraID.flatMap { snapshot.objects[$0] }
        if let shot, let camera = shot.kind.cameraData,
           let view = EditorCameraState(from: snapshot.worldMatrix(objectID: shot.id), camera: camera, subject: openingSubject,
                                        focus: camera.optics.focus?.isEnabled == true ? cameraView.liveDistance(shot.id, in: self) : nil, in: currentPacket) {
            editorCamera = view
        } else if let bounds = currentPacket?.sceneBounds, bounds.isValid {
            editorCamera.frame(bounds: bounds, marginFraction: 0.10, aspectRatio: viewportAspectRatio)
        }
        reevaluateScene()
    }

    /// A new scene keeps the angle the artist last worked from, at a distance where the first shape is easy to see.
    func frameNewScene(margin: Double = 0.35) {
        guard let bounds = currentPacket?.sceneBounds, bounds.isValid else { return }
        editorCamera.frame(bounds: bounds, marginFraction: margin, aspectRatio: viewportAspectRatio)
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

        // Posing owns the canvas, and a joint counts as chosen only while nothing else does.
        let poses = rig.isPosing(self), holdsJoint = !poses && physicsCanvas.selected(in: self) != nil
        if poses || holdsJoint || references.selected(in: self) != nil {
            guard poses ? rig.beginDrag(session, in: self) : holdsJoint ? physicsCanvas.beginDrag(in: self) : references.beginDrag(in: self) else { return false }
            activeGizmoDrag = session
            activeGizmoReadout = nil
            hoveredGizmoHandle = session.handle
            onRequestViewportRedraw?()
            return true
        }
        if selection.mode == .object, pointTool == nil {
            guard !selection.selectedObjectIDs.isEmpty else { return false }
            for oid in selection.selectedObjectIDs {
                if snapshot.effectiveLocked(objectID: oid) {
                    reportTransientError("Cannot transform locked object '\(snapshot.objects[oid]?.name ?? oid.uuidString)'.")
                    return false
                }
            }
            var captured: [ObjectID: Transform] = [:]
            let start = sceneToMove
            for oid in selection.selectedObjectIDs {
                if let obj = start.objects[oid] {
                    captured[oid] = obj.transform
                }
            }
            guard !captured.isEmpty else { return false }
            guard personMayEdit(), case .success = history.beginPreview(label: label) else { return false }

            gizmoBaseTransforms = captured
            moveStart = start
            activeGizmoDrag = session
            activeGizmoReadout = nil
            hoveredGizmoHandle = session.handle
            onRequestViewportRedraw?()
            return true
        } else if selection.mode == .edit || pointTool != nil {
            guard pointTool?.hasSelection(self) ?? (selection.totalComponentCount > 0) else { return false }
            guard personMayEdit(), case .success = history.beginPreview(label: "\(label) Components") else { return false }

            gizmoBaseTransforms = [:]
            activeGizmoDrag = session
            activeGizmoReadout = nil
            hoveredGizmoHandle = session.handle
            onRequestViewportRedraw?()
            return true
        }

        return false
    }

    public func updateGizmoPreview(delta requested: GizmoDragDelta, cursor: SIMD2<Double>? = nil,
                                   viewport: SIMD2<Double>? = nil) {
        guard let session = activeGizmoDrag else { return }
        var delta = requested
        if session.tool == .translate, let cursor, let viewport {
            let constraint: SnapAxisConstraint
            switch session.handle {
            case .xAxis: constraint = .axis(.x)
            case .yAxis: constraint = .axis(.y)
            case .zAxis: constraint = .axis(.z)
            case .xyPlane: constraint = .plane(normalAxis: .z)
            case .xzPlane: constraint = .plane(normalAxis: .y)
            case .yzPlane: constraint = .plane(normalAxis: .x)
            case .uniform: constraint = .none
            }
            guard let snapped = translation(delta: delta.translationDelta, pivot: session.pivotWorld,
                                            cursor: cursor, viewport: viewport, constraint: constraint,
                                            basis: session.axisFrame) else { return }
            delta.translationDelta = snapped
            delta.readoutLabel = GizmoController.moveReadout(session.handle, delta: snapped, frame: session.axisFrame)
        }
        activeGizmoReadout = delta.readoutLabel
        if rig.isDragging {
            rig.drag(delta, session: session, in: self)
            return
        }
        if references.isDragging {
            references.drag(delta, session: session, in: self)
            return
        }
        if physicsCanvas.isDragging {
            physicsCanvas.drag(delta, session: session, in: self)
            return
        }
        let label = gizmoActionLabel(for: session.tool)

        let motion: MeshEditTransform.Motion
        switch session.tool {
        case .translate: motion = .move(delta.translationDelta)
        case .rotate: motion = .rotate(degrees: delta.rotationAngleRadians * 180 / .pi, axis: delta.rotationAxis)
        case .scale: motion = .scale(delta.scaleFactor)
        case .select: return
        }
        let isObject = selection.mode == .object && pointTool == nil
        previewTransform(.init(motion, pivot: session.pivotWorld, individualOrigins: pivotMode == .individualOrigins, basis: session.axisFrame,
                               proportionalRadius: !isObject && proportionalEditingEnabled ? proportionalRadius : nil, falloff: proportionalFalloff),
                         label: label)
    }

    /// Moves, turns or resizes the selected objects or mesh parts, from where they were when the drag began.
    private func previewTransform(_ request: MeshEditTransform, label: String) {
        guard selection.mode == .object, pointTool == nil else {
            if selection.mode == .edit || pointTool != nil { previewMeshEdit(.transform(request)) }
            return
        }
        let base = moveStart ?? history.committedSnapshot, ids = selection.selectedObjectIDs
        do {
            let frames = boneAttach.frames(of: ids, self)
            var next = try request.objectTransforms(ids, in: base, frames: frames)
            if snapNormal != nil {
                for (id, transform) in next {
                    next[id]?.rotation = alignedRotation(base: transform, parentInverse: frames[id]?.inverse ?? base.objects[id]?.parentID.map { base.worldMatrix(objectID: $0).inverse })
                }
            }
            previewObjectTransforms(next, label: label)
            // A tilt that came from a surface cannot be made again from numbers, and a recorded move also has its keys.
            lastAction.objectPreview = snapNormal == nil && !autoKeyEnabled ? (request, ids) : nil
        } catch {
            editPreviewError = error.localizedDescription
            statusBannerMessage = editPreviewError
        }
    }

    // MARK: - Dragging a light on the canvas

    func beginLightPreview() -> Bool {
        guard !hasActivePreview, case .success = history.beginPreview(label: "Shape Light") else { return false }
        return true
    }

    func updateLightPreview(_ id: ObjectID, _ light: LightData) {
        guard history.hasActivePreview, case .success = history.updatePreview(command: .updateLight(objectID: id, light: light)) else { return }
        reevaluateScene()
    }

    func endLightPreview() {
        let result = history.commitPreview(policy: .warn)
        if case .failed = result {
            history.cancelPreview()
            reevaluateScene()
        } else {
            _ = handleHistoryCommitResult(result, retryCommand: nil)
        }
    }

    @discardableResult
    public func commitGizmoPreview() -> Bool {
        guard activeGizmoDrag != nil else { return false }
        if let editPreviewError {
            cancelGizmoPreview()
            reportTransientError(editPreviewError)
            return false
        }
        do { try pointTool?.settle(self) } catch {
            cancelGizmoPreview()
            reportTransientError(error.localizedDescription)
            return false
        }
        let transformedObjectIDs = Array(gizmoBaseTransforms.keys)
        clearGizmoDragState()
        if rig.isDragging { return rig.endDrag(in: self) }
        if references.isDragging { return references.endDrag(in: self) }
        if physicsCanvas.isDragging { return physicsCanvas.endDrag(in: self) }

        let result = history.commitPreview(policy: .warn)
        let committed: Bool
        if result.isCommitted {
            committed = handleHistoryCommitResult(result, retryCommand: nil)
            rememberPreview()
        } else if case .requiresConfirmation = result {
            committed = handleHistoryCommitResult(result, retryCommand: nil)
        } else {
            history.cancelPreview()
            reevaluateScene()
            committed = false
        }

        if committed && !transformedObjectIDs.isEmpty {
            noteMove(of: transformedObjectIDs)
        }
        return committed
    }

    public func cancelGizmoPreview() {
        guard activeGizmoDrag != nil || !gizmoBaseTransforms.isEmpty else { return }
        clearGizmoDragState()
        references.cancelDrag()
        rig.cancelDrag()
        physicsCanvas.cancelDrag()
        history.cancelPreview()
        statusBannerMessage = nil
        reevaluateScene()
    }

    private func clearGizmoDragState() {
        resetEditInput()
        activeGizmoDrag = nil
        activeGizmoReadout = nil
        activeSnapMarker = nil
        gizmoBaseTransforms = [:]
        moveStart = nil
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
                    self.reevaluateNavigation(lastPresentation: nil)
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
            if commit(snapshot.commandToUse(picture: resource)) {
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
        } else if let activeCam = snapshot.shotCamera(clipID: activeClip?.id, frame: currentFrame),
                  snapshot.objects[activeCam]?.kind.cameraData != nil {
            editorCamera.activeSceneCameraID = activeCam
            followedShotCamera = activeCam
        } else if let firstCam = snapshot.objectOrder.first(where: { snapshot.objects[$0]?.kind.cameraData != nil }) {
            editorCamera.activeSceneCameraID = firstCam
        } else {
            reportTransientError("Scene has no camera object. Add one from Add → Camera or Create Camera from View.")
            return
        }
        reevaluateScene()
    }

    /// The shot view changes camera where the clip's markers do. A camera that was picked by itself stays.
    private func followCameraCuts(in scene: DocumentSnapshot) {
        guard let followed = followedShotCamera else { return }
        guard editorCamera.activeSceneCameraID == followed else { followedShotCamera = nil; return }
        let clip = activeClip?.id
        guard !scene.cameraCuts(clipID: clip).isEmpty, let next = scene.shotCamera(clipID: clip, frame: currentFrame),
              next != followed, scene.objects[next]?.kind.cameraData != nil else { return }
        followedShotCamera = next
        editorCamera.activeSceneCameraID = next
    }

    public func syncLockedCameraIfNeeded() {
        cameraView.endMove(in: self)
    }

    // MARK: - Modal Live Preview Tools (G/R/S, Extrude, Inset, Bevel, Loop Cut)

    private func resetEditInput() {
        moveStart = nil
        bevelInput = ""
        editPreviewError = nil
        snapScene = nil
        snapNormal = nil
        activeSnapMarker = nil
        curve.previewEnded()
        lattice.previewEnded()
    }

    // MARK: Smoke, fire and fog. A drag shows through the same preview as every other tool.

    func beginVolumePreview(label: String) -> Bool {
        guard case .success = history.beginPreview(label: label) else { return false }
        onRequestViewportRedraw?()
        return true
    }

    func updateVolumePreview(_ command: DocumentCommand) -> String? {
        defer { reevaluateScene() }
        guard case .failure(let error) = history.updatePreview(command: command) else { return nil }
        return error.localizedDescription
    }

    func commitVolumePreview() -> Bool {
        let result = history.commitPreview(policy: .warn)
        if case .failed = result {
            history.cancelPreview()
            reevaluateScene()
            return false
        }
        return handleHistoryCommitResult(result, retryCommand: nil)
    }

    func cancelVolumePreview() {
        history.cancelPreview()
        reevaluateScene()
    }

    private func previewObjectTransforms(_ transforms: [ObjectID: Transform], label: String) {
        guard !transforms.isEmpty else { return }
        do {
            _ = try history.updatePreview(command: moveCommand(transforms, label: label)).get()
            editPreviewError = nil
            statusBannerMessage = nil
        } catch {
            editPreviewError = error.localizedDescription
            statusBannerMessage = editPreviewError
        }
        reevaluateScene()
    }

    /// Refuses a tool that makes new faces before it opens, when sculpted detail depends on the faces there are.
    func mayChangeFaces() -> Bool {
        let shapes = selection.selectedObjectIDs.filter { !selection.components(for: $0)[selection.domain].isEmpty }.compactMap { snapshot.objects[$0]?.kind.meshData?.meshID }
        guard shapes.contains(where: { snapshot.sculpts[$0] != nil }) else { return true }
        reportTransientError(MultiresSculpt.keepsFaces)
        return false
    }

    func previewMeshEdit(_ operation: MeshEditOperation) {
        if let tool = pointTool {
            guard case .transform(let request) = operation else { return }
            lastAction.preview = nil // Points of a curve have no values to correct afterwards.
            do {
                statusBannerMessage = try tool.preview(request, editor: self)
                editPreviewError = nil
            } catch {
                editPreviewError = error.localizedDescription
                statusBannerMessage = editPreviewError
            }
            reevaluateScene()
            return
        }
        do {
            let output = try operation.preview(in: history, worldMatrices: currentPacket?.worldMatrices ?? [:], stage: shapes.stage)
            lastAction.preview = operation
            editPreviewError = nil
            statusBannerMessage = output.notes.first ?? (output.remaps.values.contains(where: \.discardedSplitNormals)
                ? "The custom shading of the edited faces was cleared." : nil)
            reevaluateScene()
        } catch {
            lastAction.preview = nil
            editPreviewError = error.localizedDescription
            statusBannerMessage = editPreviewError
            reevaluateScene()
        }
    }

    private func translation(delta: SIMD3<Double>, pivot: SIMD3<Double>, cursor: SIMD2<Double>?,
                             viewport: SIMD2<Double>, constraint: SnapAxisConstraint,
                             basis: simd_double3x3) -> SIMD3<Double>? {
        snapNormal = nil
        activeSnapMarker = nil
        editPreviewError = nil
        let constrained = SnapEngine.projectOntoConstraint(target: pivot + delta, origin: pivot,
                                                          constraint: constraint, basis: basis)
        guard snapSettings.enabled else { return constrained - pivot }
        var result: SnapResult?
        if let cursor, let packet = currentPacket, !snapSettings.targets.subtracting([.grid]).isEmpty {
            if snapScene?.settings != snapSettings {
                do {
                    var moving: [ObjectID: Set<UInt64>] = [:]
                    if selection.mode == .edit, !proportionalEditingEnabled, !physicsCanvas.isDragging {
                        let scene = history.committedSnapshot
                        for id in selection.selectedObjectIDs {
                            guard let key = scene.objects[id]?.kind.meshData?.meshID, let mesh = scene.meshes[key] else { continue }
                            moving[id] = Set(try mesh.componentVertices(selection.domain, ids: selection.components(for: id)[selection.domain].sorted()))
                        }
                    }
                    snapScene = try SnapScene(snapshot: history.committedSnapshot, evaluated: snapTargets(packet),
                                              excluding: physicsCanvas.isDragging ? [] : Set(selection.selectedObjectIDs), moving: moving, settings: snapSettings)
                } catch {
                    editPreviewError = error.localizedDescription
                    statusBannerMessage = editPreviewError
                    return nil
                }
            }
            result = snapScene?.snap(raw: constrained, pivot: pivot, cursor: cursor,
                                     viewProjection: packet.activeCamera.viewProjMatrix, viewport: viewport,
                                     constraint: constraint, basis: basis)
        } else {
            result = SnapEngine.findBestSnap(rawWorldPosition: constrained, referenceOrigin: pivot,
                candidates: [], settings: snapSettings, constraint: constraint, constraintBasis: basis)
        }
        guard let result else { return constrained - pivot }
        activeSnapMarker = SnapMarkerOverlayState(worldPosition: result.snappedPosition)
        if snapSettings.alignToSurfaceNormal { snapNormal = result.snappedNormal }
        return result.snappedPosition - pivot
    }

    func snapTargets(_ packet: RenderPacket) -> [SnapScene.Target] {
        packet.instances.compactMap { instance in
            guard instance.viewportVisible, let mesh = packet.meshes[instance.contentKey]?.meshHandle else { return nil }
            return SnapScene.Target(id: instance.objectID, mesh: mesh, world: instance.worldMatrix)
        }
    }

    private func alignedRotation(base: Transform, parentInverse: simd_double4x4?) -> Quatd {
        guard let snapNormal else { return base.rotation }
        let local = parentInverse?.transformDirection(snapNormal) ?? snapNormal
        let axis = base.rotation.rotate(SIMD3(0, base.scale.y < 0 ? -1 : 1, 0))
        return (SnapEngine.alignRotation(fromAxis: axis, toNormal: local) * base.rotation).normalized() ?? base.rotation
    }

    public func beginModalTransform(_ kind: ModalTransformKind) {
        // While a rig is posed, these keys pick the tool that turns the bones. They must never move the object behind it.
        if rig.owns(self) {
            if rig.isPosing(self), kind != .extrudeEdges { setActiveGizmoTool(kind == .move ? .translate : kind == .rotate ? .rotate : .scale) }
            if rig.isPosing(self), !rig.bones.isEmpty, !hasActivePreview {
                statusBannerMessage = kind == .move ? "Drag an arrow to move the bone." : kind == .rotate ? "Drag a ring to turn the bone." : "Drag a handle to scale the bone."
            }
            onRequestViewportRedraw?()
            return
        }
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard isMetalAvailable else {
            reportTransientError("Editing is disabled until a valid Metal device is available.")
            return
        }
        if let joint = physicsCanvas.selected(in: self) {
            // The keys that move objects bring up the handles instead, so that they never move the object behind a joint.
            switch kind {
            case .move: setActiveGizmoTool(.translate)
            case .rotate where joint.hasTwoEnds: reportTransientError("Move the two ends of this joint to change its direction.")
            case .rotate: setActiveGizmoTool(.rotate)
            default: reportTransientError("A joint has no size. Move or turn it.")
            }
            return
        }
        if kind == .extrudeEdges {
            if curve.owns(self) { curve.extrude(editor: self); return }
            guard selection.mode == .edit, selection.domain == .edge,
                  selection.componentCount(in: .edge) > 0 else {
                reportTransientError("Select boundary edges in Edit mode.")
                return
            }
            do {
                for id in selection.selectedObjectIDs {
                    let ids = selection.components(for: id).edges
                    guard !ids.isEmpty, let key = snapshot.objects[id]?.kind.meshData?.meshID,
                          let mesh = snapshot.meshes[key] else { continue }
                    try mesh.requireBoundaryEdges(ids)
                }
            } catch {
                reportTransientError(error.localizedDescription)
                return
            }
        }
        if selection.mode == .object, pointTool == nil {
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
            let start = sceneToMove
            for oid in selection.selectedObjectIDs {
                if let obj = start.objects[oid] {
                    baseTransforms[oid] = obj.transform
                }
            }
            let pivot = computeCurrentPivotWorld() ?? .zero
            guard personMayEdit(), case .success = history.beginPreview(label: kind.rawValue) else { return }
            moveStart = start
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
        } else if selection.mode == .edit || pointTool != nil {
            guard let mesh = activeMeshHandle else { return }
            let vertIDs = pointTool == nil ? selectedVerticesForCurrentDomain(in: mesh) : []
            guard pointTool?.hasSelection(self) ?? (selection.totalComponentCount > 0) else {
                reportTransientError("Select at least one \(pointTool == nil ? "vertex, edge, or face" : "point") to \(kind.rawValue.lowercased()).")
                return
            }
            let pivot = computeCurrentPivotWorld() ?? .zero
            let label = kind == .extrudeEdges ? kind.rawValue : "\(kind.rawValue) Components"
            guard personMayEdit(), case .success = history.beginPreview(label: label) else { return }
            if kind == .extrudeEdges { editPreviewError = "Move the boundary edges before applying." }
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
        let vector = text.isEmpty ? vec : vectorForModalValue(val, kind: kind, axis: constraint)
        applyModalTransformPreview(deltaValue: val, deltaVector: vector)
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
        if kind == .move || kind == .extrudeEdges {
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
        snapNormal = nil
        activeSnapMarker = nil
        if let valid = parsed, valid.isFinite {
            editPreviewError = nil
            applyModalTransformPreview(deltaValue: valid, deltaVector: vectorForModalValue(valid, kind: kind, axis: axis))
        } else {
            editPreviewError = "Enter a complete numeric value or resume dragging."
        }
    }

    public func updateModalTransformFromDrag(worldDelta: SIMD3<Double>, scalarDelta: Double, cursorScreen: SIMD2<Double>?, viewportSize: CGSize) {
        guard case .transform(let kind, let axis, let text, _, _, let baseT, let baseV, let pivot, let prop, let propR) = modalSession else {
            return
        }
        guard text.isEmpty else { return } // Typed numeric input overrides pointer drag
        editPreviewError = nil

        var effectiveVec = worldDelta
        var effectiveScalar = scalarDelta
        activeSnapMarker = nil

        if kind == .move || kind == .extrudeEdges {
            guard let delta = translation(delta: worldDelta, pivot: pivot, cursor: cursorScreen,
                                          viewport: SIMD2(Double(viewportSize.width), Double(viewportSize.height)),
                                          constraint: axis, basis: constraintBasisMatrix()) else { return }
            effectiveVec = delta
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
            return basis * ((SIMD3<Double>(repeating: 1) - n.unitVector) * value)
        case .none:
            if kind == .scale {
                return SIMD3<Double>(repeating: value)
            }
            return basis.columns.0 * value
        }
    }

    private func applyModalTransformPreview(deltaValue: Double, deltaVector: SIMD3<Double>) {
        guard case .transform(let kind, let axis, let text, _, _, _, _, let pivotWorld, let prop, let propR) = modalSession else {
            return
        }
        if !text.isEmpty {
            let parsed = (kind == .move || kind == .extrudeEdges) ? LengthUnit.parse(text, defaultUnit: snapshot.displayUnit) : Double(text)
            guard let parsed, parsed.isFinite else {
                editPreviewError = "Enter a complete numeric value."
                return
            }
        }

        let motion: MeshEditTransform.Motion
        switch kind {
        case .extrudeEdges:
            guard selection.mode == .edit else { return }
            let requested = text.isEmpty ? deltaVector : vectorForModalValue(deltaValue, kind: kind, axis: axis)
            let offset = SnapEngine.projectOntoConstraint(target: requested, origin: .zero,
                                                         constraint: axis, basis: constraintBasisMatrix())
            previewMeshEdit(.extrudeEdges(worldDelta: offset))
            return
        case .move: motion = .move(deltaVector)
        case .rotate: motion = .rotate(degrees: deltaValue, axis: editorCamera.forwardVector)
        case .scale: motion = .scale(SIMD3(repeating: deltaValue))
        }
        let isObject = selection.mode == .object && pointTool == nil, radius = proportionalEditingEnabled ? proportionalRadius : propR
        // A resize of nothing is not possible, so an unfinished number leaves the size as it is.
        let typed: Double? = text.isEmpty ? nil : isObject && kind == .scale && abs(deltaValue) < 1e-6 ? 1 : deltaValue
        previewTransform(.init(motion, pivot: pivotWorld, individualOrigins: pivotMode == .individualOrigins,
                               basis: constraintBasisMatrix(), constraint: axis, numericOverride: typed,
                               proportionalRadius: !isObject && (prop || proportionalEditingEnabled) ? radius : nil, falloff: proportionalFalloff),
                         label: kind.rawValue)
    }

    // MARK: - Modeling Live Preview Sessions (Extrude, Inset, Bevel, Loop Cut)

    public func beginExtrudePreview(initialDistance: Double = 0.25, individual: Bool = false) {
        if curve.owns(self) { curve.extrude(editor: self); return }
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard selection.mode == .edit, let activeID = selection.activeObjectID else {
            reportTransientError("Enter Edit mode (Tab) and select faces to extrude.")
            return
        }
        let faces = Array(selection.selectedFaceIDs).sorted()
        guard selection.componentCount(in: .face) > 0 else {
            reportTransientError("Select at least one face before running Extrude.")
            return
        }
        let label = individual ? "Extrude Individual Faces" : "Extrude Region"
        guard personMayEdit(), mayChangeFaces(), case .success = history.beginPreview(label: label) else { return }
        activeTool = .extrude
        modalSession = .extrude(objectID: activeID, faceIDs: faces, distance: initialDistance, individual: individual)
        updateExtrudePreview(distance: initialDistance)
    }

    public func updateExtrudePreview(distance: Double) {
        guard case .extrude(let oid, let faceIDs, _, let individual) = modalSession else { return }
        modalSession = .extrude(objectID: oid, faceIDs: faceIDs, distance: distance, individual: individual)
        previewMeshEdit(.extrude(distance: distance, individual: individual))
    }

    public func beginInsetPreview(initialThickness: Double = 0.12, depth: Double = 0.0) {
        if curve.refusesMeshTools(self) { return }
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard selection.mode == .edit, let activeID = selection.activeObjectID else {
            reportTransientError("Enter Edit mode (Tab) and select faces to inset.")
            return
        }
        let faces = Array(selection.selectedFaceIDs).sorted()
        guard selection.componentCount(in: .face) > 0 else {
            reportTransientError("Select at least one face before running Inset.")
            return
        }
        guard personMayEdit(), mayChangeFaces(), case .success = history.beginPreview(label: "Inset Faces") else { return }
        activeTool = .inset
        func start(individual: Bool) {
            insetWidest = widestInset(individual: individual)
            // A small face starts with a border that suits it.
            let thickness = min(initialThickness, insetWidest.map { $0 * 0.3 } ?? initialThickness)
            modalSession = .inset(objectID: activeID, faceIDs: faces, thickness: thickness, depth: depth, individual: individual)
            updateInsetPreview(thickness: thickness, depth: depth)
        }
        start(individual: false)
        // Faces around a corner have no common border, but each can have its own.
        if editPreviewError != nil, selection.componentCount(in: .face) > 1 {
            start(individual: true)
            if editPreviewError != nil { start(individual: false) }
        }
    }

    /// The largest inset that fits the selected faces of every edited shape.
    private func widestInset(individual: Bool) -> Double? {
        let scene = history.committedSnapshot
        var widest = Double.infinity
        for id in selection.selectedObjectIDs {
            let faces = selection.components(for: id).faces
            guard !faces.isEmpty, let key = scene.objects[id]?.kind.meshData?.meshID, let mesh = scene.meshes[key] else { continue }
            guard let fits = mesh.widestInset(faceIDs: faces.sorted(), individual: individual) else { return nil }
            widest = min(widest, fits)
        }
        return widest.isFinite ? widest : nil
    }

    public func updateInsetPreview(thickness: Double, depth: Double, individual: Bool? = nil) {
        guard case .inset(let oid, let faceIDs, _, _, let before) = modalSession else { return }
        let each = individual ?? before
        var thickness = thickness
        if each != before {
            insetWidest = widestInset(individual: each)
            if let insetWidest { thickness = min(thickness, insetWidest) }
        }
        modalSession = .inset(objectID: oid, faceIDs: faceIDs, thickness: thickness, depth: depth, individual: each)
        previewMeshEdit(.inset(thickness: thickness, depth: depth, individual: each))
    }

    public func beginBevelPreview(initialWidth: Double = 0.08, segments: Int = 2) {
        if curve.refusesMeshTools(self) { return }
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard selection.mode == .edit, let activeID = selection.activeObjectID else {
            reportTransientError("Enter Edit mode (Tab) and select edges to bevel.")
            return
        }
        let edges = Array(selection.selectedEdgeIDs).sorted()
        guard selection.componentCount(in: .edge) > 0 else {
            reportTransientError("Select at least one edge before running Bevel.")
            return
        }
        guard personMayEdit(), mayChangeFaces(), case .success = history.beginPreview(label: "Bevel Edges") else { return }
        activeTool = .bevel
        modalSession = .bevel(objectID: activeID, edgeIDs: edges, width: initialWidth, segments: segments)
        updateBevelPreview(width: initialWidth, segments: segments)
    }

    public func typeBevelWidth(_ character: Character) {
        guard case .bevel(_, _, _, let segments) = modalSession else { return }
        var text = bevelInput
        if character == "\u{7F}" {
            if !text.isEmpty { text.removeLast() }
        } else if text.count < 32 {
            text.append(character)
        }
        guard let width = LengthUnit.parse(text, defaultUnit: snapshot.displayUnit), width > 1e-9 else {
            bevelInput = text
            editPreviewError = "Enter a positive bevel width or drag to adjust it."
            statusBannerMessage = editPreviewError
            history.invalidatePreviewResult(for: history.request)
            reevaluateScene()
            return
        }
        updateBevelPreview(width: width, segments: segments)
        bevelInput = text
    }

    public func updateBevelPreview(width: Double, segments: Int) {
        bevelInput = ""
        guard case .bevel(let oid, let edgeIDs, _, _) = modalSession else { return }
        let clampedSegs = min(max(segments, 1), 32)
        modalSession = .bevel(objectID: oid, edgeIDs: edgeIDs, width: width, segments: clampedSegs)
        previewMeshEdit(.bevel(width: width, segments: UInt32(clampedSegs), profile: bevelProfile, corner: bevelCorner))
    }

    public func updateBevelShape(profile: Double? = nil, corner: MeshBevelCorner? = nil) {
        guard case .bevel(_, _, let width, let segments) = modalSession else { return }
        if let profile, profile.isFinite { bevelProfile = min(1, max(0, profile)) }
        if let corner { bevelCorner = corner }
        updateBevelPreview(width: width, segments: segments)
    }

    public func beginKnifePreview() {
        if curve.refusesMeshTools(self) { return }
        guard !hasActivePreview, selection.mode == .edit, selection.domain == .edge,
              selection.componentCount(in: .edge) > 0,
              selection.selectedObjectIDs.allSatisfy({ [0, 2].contains(selection.components(for: $0).edges.count) }) else {
            reportTransientError("Select two edges on each mesh with a unique route across the surface.")
            return
        }
        guard personMayEdit(), mayChangeFaces(), case .success = history.beginPreview(label: "Knife Between Edges") else { return }
        modalSession = .knife(first: 0.5, active: 0.5)
        updateKnifePreview(first: 0.5, active: 0.5)
    }

    public func updateKnifePreview(first: Double, active: Double) {
        guard case .knife = modalSession else { return }
        modalSession = .knife(first: first, active: active)
        previewMeshEdit(.knife(firstFraction: first, secondFraction: active))
    }

    public func beginVertexSlidePreview() {
        if curve.refusesMeshTools(self) { return }
        guard !hasActivePreview, selection.mode == .edit, selection.domain == .vertex,
              selection.componentCount(in: .vertex) > 0 else {
            reportTransientError("Select vertices in Edit mode.")
            return
        }
        var choices = Int.max
        for id in selection.selectedObjectIDs {
            let selected = selection.components(for: id).vertices
            guard !selected.isEmpty, let key = snapshot.objects[id]?.kind.meshData?.meshID,
                  let mesh = snapshot.meshes[key] else { continue }
            choices = min(choices, mesh.slideNeighborCount(vertexIDs: selected))
        }
        guard choices > 0 && choices < Int.max else {
            reportTransientError("Leave at least one adjacent vertex unselected for each moving vertex.")
            return
        }
        guard personMayEdit(), case .success = history.beginPreview(label: "Vertex Slide") else { return }
        modalSession = .vertexSlide(factor: 0.25, neighbor: 0, count: choices)
        updateVertexSlidePreview(factor: 0.25, neighbor: 0)
    }

    public func updateVertexSlidePreview(factor: Double, neighbor: Int) {
        guard case .vertexSlide(_, _, let count) = modalSession else { return }
        let index = min(count - 1, max(0, neighbor))
        modalSession = .vertexSlide(factor: factor, neighbor: index, count: count)
        previewMeshEdit(.vertexSlide(factor: factor, neighborIndex: index))
    }

    public func beginEdgeSlidePreview() {
        if curve.refusesMeshTools(self) { return }
        guard !hasActivePreview, selection.mode == .edit, selection.domain == .edge,
              selection.componentCount(in: .edge) > 0 else {
            reportTransientError("Select one or more unbranched edge strips first.")
            return
        }
        guard personMayEdit(), case .success = history.beginPreview(label: "Edge Slide") else { return }
        modalSession = .slide(factor: 0.25)
        updateEdgeSlidePreview(factor: 0.25)
    }

    public func updateEdgeSlidePreview(factor: Double) {
        guard case .slide = modalSession else { return }
        modalSession = .slide(factor: factor)
        previewMeshEdit(.slide(factor: factor))
    }

    public func beginLoopCutPreview(cuts: Int = 1, slide: Double = 0.0) {
        if curve.refusesMeshTools(self) { return }
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        guard selection.mode == .edit, let activeID = selection.activeObjectID else {
            reportTransientError("Enter Edit mode (Tab) and select an edge for Loop Cut.")
            return
        }
        let activeEdge = selection.activeElementID.flatMap { selection.selectedEdgeIDs.contains($0) ? $0 : nil }
        guard let edgeID = activeEdge ?? selection.selectedObjectIDs.compactMap({ selection.components(for: $0).edges.min() }).first else {
            reportTransientError("Select a starting edge on a quad strip for Loop Cut.")
            return
        }
        guard personMayEdit(), mayChangeFaces(), case .success = history.beginPreview(label: "Loop Cut") else { return }
        activeTool = .loopCut
        modalSession = .loopCut(objectID: activeID, startEdgeID: edgeID, cutCount: cuts, slide: slide)
        updateLoopCutPreview(cutCount: cuts, slide: slide)
    }

    public func updateLoopCutPreview(cutCount: Int, slide: Double) {
        guard case .loopCut(let oid, let startEdgeID, _, _) = modalSession else { return }
        let clampedCuts = min(max(cutCount, 1), 32)
        let clampedSlide = min(max(slide, -0.95), 0.95)
        modalSession = .loopCut(objectID: oid, startEdgeID: startEdgeID, cutCount: clampedCuts, slide: clampedSlide)
        previewMeshEdit(.loopCut(count: UInt32(clampedCuts), slide: clampedSlide))
    }

    @discardableResult
    public func commitModalSession() -> Bool {
        if curve.isAdjusting { return curve.finishAdjusting(editor: self) }
        guard modalSession != nil else { return false }
        if holdsTriangleBudget() || holdsVolumeMesh() { return false }
        if let editPreviewError {
            reportTransientError(editPreviewError)
            return false
        }
        do { try pointTool?.settle(self) } catch {
            reportTransientError(error.localizedDescription)
            return false
        }
        var moved = [ObjectID]()
        if case .transform(_, _, _, _, _, let base, _, _, _, _) = modalSession { moved = Array(base.keys) }
        resetEditInput()
        let result = history.commitPreview(policy: .warn)
        if result.isCommitted {
            modalSession = nil
            fogSource = nil
            defer { rememberPreview() }
            let ok = handleHistoryCommitResult(result, retryCommand: nil)
            if ok, !moved.isEmpty { noteMove(of: moved) }
            return ok
        } else if case .requiresConfirmation = result {
            let ok = handleHistoryCommitResult(result, retryCommand: nil)
            if ok { modalSession = nil }
            if ok, !moved.isEmpty { noteMove(of: moved) }
            return ok
        } else {
            // No change or invalid preview — restore cleanly
            cancelModalSession()
            return false
        }
    }

    private func rememberPreview() {
        defer { lastAction.preview = nil; lastAction.objectPreview = nil }
        guard let label = history.undoLabel else { return }
        if let (request, ids) = lastAction.objectPreview {
            lastAction.remember(try? LastAction(request, objects: ids, label: label), step: history.newestStep)
        } else if let operation = lastAction.preview {
            lastAction.remember(try? LastAction(operation, label: label, worldMatrices: currentPacket?.worldMatrices ?? [:]), step: history.newestStep)
        }
    }

    /// Where a repeated turn or resize pivots now.
    var repeatPivot: SIMD3<Double>? { computeCurrentPivotWorld() }

    public func cancelModalSession() {
        if activeGizmoDrag != nil {
            cancelGizmoPreview()
            return
        }
        guard modalSession != nil || history.hasActivePreview else { return }
        previewJob?.cancel()
        fogSource = nil
        resetEditInput()
        modalSession = nil
        lastAction.preview = nil
        lastAction.objectPreview = nil
        history.cancelPreview()
        statusBannerMessage = nil
        reevaluateScene()
    }

    // MARK: - Direct Edit-Mode & Object-Mode Modeling Actions (GEO-02 / SCN-03)

    func showGridFill() {
        if curve.refusesMeshTools(self) { return }
        guard selection.mode == .edit, selection.domain == .edge, selection.componentCount(in: .edge) >= 4 else {
            reportTransientError("Select an even boundary loop in Edge mode.")
            return
        }
        let rims = selection.selectedObjectIDs.map { selection.components(for:$0).edges.count }.filter { $0 > 0 }
        guard !rims.isEmpty, rims.allSatisfy({ (4...8192).contains($0) && $0.isMultiple(of:2) }) else {
            reportTransientError("Select one even loop of 4–8192 edges on each mesh.")
            return
        }
        let alert = NSAlert()
        alert.messageText = "Grid Fill"
        alert.informativeText = "Span sets the columns. Choose 0 to fit the corners. Offset turns the grid by edges. Choose Smooth Boundary Blend to follow a curved rim."
        let options = GridFillOptions(rims:rims,fill:alert.addButton(withTitle:"Fill"))
        alert.addButton(withTitle:"Cancel")
        alert.accessoryView = options.view
        alert.window.initialFirstResponder = options.span
        guard alert.runModal() == .alertFirstButtonReturn,
              let span = UInt32(options.span.stringValue),
              let offset = Int32(options.offset.stringValue) else { return }
        applyMeshOperation(.gridFill(span:span,offset:offset,simple:options.method.indexOfSelectedItem == 0),label:"Grid Fill")
    }

    /// Turns parts that are inside out, with the objects' levels of detail, as one undo step.
    func turnRightSideOut(_ ids: [ObjectID]) {
        do {
            if let command = try InsideOutCheck.command(for: ids, in: snapshot) { _ = commit(command) }
        } catch { reportTransientError(error.localizedDescription) }
    }

    public func applyMeshOperation(_ operation: MeshEditOperation, label: String) {
        if curve.refusesMeshTools(self) { return }
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        do {
            let result = try operation.prepare(label: label, snapshot: snapshot, selection: selection,
                                               worldMatrices: currentPacket?.worldMatrices ?? [:])
            let matrices = currentPacket?.worldMatrices ?? [:]
            if commit(result.command) {
                lastAction.remember(try LastAction(operation, label: label, worldMatrices: matrices), step: history.newestStep)
                let merged = result.remaps.values.reduce(0) { $0 + $1.mergedCount }
                if case .dissolveVertices = operation {
                    let count = result.remaps.values.reduce(0) { $0 + $1.deletedVertices.count }
                    statusBannerMessage = count == 1 ? "Dissolved 1 vertex." : "Dissolved \(count) vertices."
                } else if case .mergeFaces = operation {
                    let regions = result.remaps.values.reduce(0) { $0 + $1.createdFaces.count }
                    statusBannerMessage = "Joined \(merged + regions) faces into \(regions)."
                } else if merged > 0 { statusBannerMessage = "Merged \(merged) vertices." }
            }
        } catch { reportTransientError(error.localizedDescription) }
    }

    public func runDirectMeshEdit(label: String, transform: (MeshHandle) -> Result<MeshEditResult, PolyCoreError>) {
        if curve.refusesMeshTools(self) { return }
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
        if curve.refusesMeshTools(self) { return }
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
        if selection.mode == .edit { applyMeshOperation(.poke(offset: offset), label: "Poke Faces") }
        else { applyToWholeObject(.poke(offset: offset), label: "Poke Faces") }
    }

    public func shrinkFattenSelectedVertices(distance: Double = 0.08) {
        let label = distance >= 0 ? "Fatten Along Normals" : "Shrink Along Normals"
        if selection.mode == .edit { applyMeshOperation(.shrinkFatten(distance: distance), label: label) }
        else { applyToWholeObject(.shrinkFatten(distance: distance), label: label) }
    }

    public func smoothSelectedVertices(factor: Double = 0.5, iterations: Int = 3) {
        if selection.mode == .edit {
            applyMeshOperation(.smooth(factor: factor, iterations: iterations), label: "Smooth Vertices")
        } else {
            applyToWholeObject(.smooth(factor: factor, iterations: iterations), label: "Smooth Vertices")
        }
    }

    public func toSphereSelectedVertices(factor: Double = 1.0) {
        if selection.mode == .edit { applyMeshOperation(.sphere(factor: factor), label: "To Sphere") }
        else { applyToWholeObject(.sphere(factor: factor), label: "To Sphere") }
    }

    public func symmetrizeActiveMesh(axis: Axis3D = .x, positiveToNegative: Bool = true) {
        runSimpleMeshTransform(label: "Symmetrize \(positiveToNegative ? "+" : "-")\(axis.rawValue.uppercased())") {
            $0.symmetrize(axis: axis, positiveToNegative: positiveToNegative)
        }
    }

    public func subdivideSelectedFaces(cuts: Int = 1) {
        if selection.mode == .edit { applyMeshOperation(.subdivide(cuts: cuts), label: "Subdivide Faces") }
        else { applyToWholeObject(.subdivide(cuts: cuts), label: "Subdivide Faces") }
    }

    func spinSelectedProfile() {
        guard !curve.refusesMeshTools(self), !hasActivePreview else { return }
        guard selection.mode == .edit, selection.domain == .edge, selection.selectedObjectIDs.count == 1,
              selection.componentCount(in: .edge) > 0 else {
            reportTransientError("In Edge mode select one open chain on a single mesh.")
            return
        }
        let alert = NSAlert()
        alert.messageText = "Spin Profile"
        alert.informativeText = "Sweep the selected edges around the object’s local origin. A full turn joins the seam. The result is a new mesh with its own UVs, leaving the source intact."
        let axis = NSSegmentedControl(labels: ["X", "Y", "Z"], trackingMode: .selectOne, target: nil, action: nil)
        axis.selectedSegment = 1
        axis.setAccessibilityLabel("Spin axis")
        let degrees = NSTextField(string: "360")
        let steps = NSTextField(string: "48")
        degrees.setAccessibilityLabel("Angle in degrees")
        steps.setAccessibilityLabel("Spin steps")
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Local axis"), axis],
            [NSTextField(labelWithString: "Angle (°)"), degrees],
            [NSTextField(labelWithString: "Steps"), steps]
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.frame = NSRect(x: 0, y: 0, width: 270, height: 95)
        alert.accessoryView = grid
        alert.window.initialFirstResponder = degrees
        alert.addButton(withTitle: "Create Mesh")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let angle = Double(degrees.stringValue), let count = Int(steps.stringValue),
              (0...2).contains(axis.selectedSegment) else {
            reportTransientError("Enter an angle in degrees and a whole number of steps.")
            return
        }
        do {
            _ = commit(try MeshEditOperation.spinProfile(snapshot: snapshot, selection: selection,
                axis: [Axis3D.x, .y, .z][axis.selectedSegment], degrees: angle, steps: count))
        } catch { reportTransientError(error.localizedDescription) }
    }

    public func spinSelectedFaces(axis: Axis3D = .y, angleDegrees: Double = 360.0, steps: Int = 8) {
        if selection.mode == .edit {
            applyMeshOperation(.spin(axis: axis, degrees: angleDegrees, steps: steps), label: "Spin Faces")
        } else {
            applyToWholeObject(.spin(axis: axis, degrees: angleDegrees, steps: steps), label: "Spin Faces")
        }
    }

    public func runDirectMeshOp(label: String, transform: (MeshHandle) -> Result<(mesh: MeshHandle, diagnostics: [DiagnosticItem]), PolyCoreError>) {
        if curve.refusesMeshTools(self) { return }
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
        // Delete acts on the cage part under the pointer, never on a whole object.
        if quadDraw.owns(self) { quadDraw.deleteHovered(editor: self); return }
        if knife.owns(self) { knife.removeLast(editor: self); return }
        if boneAttach.owns(self) { boneAttach.cancel(editor: self); return }
        if rig.owns(self) { reportTransientError("Finish working on the rig before deleting objects."); return }
        if curve.draw.isActive { _ = curve.draw.removeLast(editor: self); return }
        if curve.owns(self) { curve.deletePoints(editor: self); return }
        if lattice.owns(self) { lattice.reset(editor: self); return }
        if let picture = references.selected(in: self) { references.remove(picture.id, in: self); return }
        if let joint = physicsCanvas.selected(in: self) { physicsCanvas.remove(joint.id, in: self); return }
        if selection.mode == .edit {
            applyMeshOperation(.delete, label: "Delete Components")
        } else {
            guard !selection.selectedObjectIDs.isEmpty else { return }
            requestObjectDeletion(selection.selectedObjectIDs)
        }
    }

    public func separateSelectedFaces() {
        if curve.refusesMeshTools(self) { return }
        guard !hasActivePreview else { return }
        do { _ = commit(try MeshEditOperation.separate(snapshot: snapshot, selection: selection)) }
        catch { reportTransientError(error.localizedDescription) }
    }

    public func joinSelectedObjects() {
        guard !hasActivePreview else { return }
        do { _ = commit(try MeshEditOperation.join(snapshot: snapshot, selection: selection)) }
        catch { reportTransientError(error.localizedDescription) }
    }

    public func applyModifiersThrough(_ modifierID: ModifierID) {
        guard let activeID = selection.activeObjectID else { return }
        do {
            let applied = try ModifierStackEvaluator.applyThrough(modifierID: modifierID, on: activeID,
                snapshot: committedSnapshot, clipID: activeClip?.id, frame: currentFrame)
            _ = commit(.applyModifiersThrough(objectID: activeID, modifierID: modifierID, evaluatedMesh: applied.mesh))
        } catch {
            reportTransientError(error.localizedDescription)
        }
    }

    // MARK: - Sculpt Stroke Lifecycle (GEO-04)

    public func triangulateActiveForSculpt() {
        if selection.mode == .edit { applyMeshOperation(.triangulate, label: "Triangulate Base Mesh") }
        else { runDirectMeshEdit(label: "Triangulate Base Mesh") { $0.commitTriangulate() } }
    }

    var isSculpting: Bool { sculptStroke != nil }

    public func beginSculptStroke(worldPoint: SIMD3<Double>, worldNormal: SIMD3<Double>, pressure: Double, tilt: SIMD2<Double> = .zero) {
        guard selection.mode == .sculpt,
              isMetalAvailable, !sculptTool.isBusy, sculptStroke == nil,
              let activeID = selection.activeObjectID,
              let obj = snapshot.objects[activeID],
              case .mesh(let mData) = obj.kind,
              let baseMesh = snapshot.meshes[mData.meshID],
              let invWorld = currentPacket?.worldMatrices[activeID]?.inverse else { return }
        let surface: SculptStroke.Surface
        if let sculpt = snapshot.sculpts[mData.meshID] {
            surface = .levels(sculpt, cage: baseMesh)
        } else if dynamicSculptID == mData.meshID, shapes.stage == nil {
            surface = .dynamic(baseMesh, edgeLength: dynamicEdgeLength)
        } else if activeMeshNeedsTriangulationForSculpt {
            reportTransientError("Sculpting requires a triangulated base mesh. Click 'Triangulate Base Mesh' in the Sculpt panel.")
            return
        } else {
            surface = .mesh(baseMesh)
        }
        do {
            let settings = sculptSettings
            sculptStroke = try SculptStroke(surface, brush: currentSculptBrush, radialCount: max(1, min(16, settings.radialSymmetryCount)),
                                            radialAxis: settings.radialSymmetryAxis.unitVector, picture: settings.stampPicture,
                                            faceSet: settings.brush == .faceSet ? settings.faceSet : nil,
                                            up: invWorld.transformDirection(editorCamera.upVector), seed: .random(in: 1 ... .max),
                                            documentID: snapshot.documentID)
        } catch {
            reportTransientError(error.localizedDescription)
            return
        }
        sculptSourceRevision = snapshot.revision
        activeSculptObjectID = activeID
        activeSculptMeshID = mData.meshID
        lastSculptWorldPos = worldPoint
        sculptAnchor = (worldPoint, worldNormal)
        if !placesStampByDragging { applySculptDab(worldPoint: worldPoint, worldNormal: worldNormal, pressure: pressure, tilt: tilt) }
    }

    private var placesStampByDragging: Bool { sculptStroke?.brush.options?.stamp?.placement == .drag }

    /// Where a drag points when it does not follow the surface: on the plane through the start of the stroke that faces the viewer.
    func sculptDragPoint(origin: SIMD3<Double>, direction: SIMD3<Double>) -> SIMD3<Double>? {
        guard let sculptStroke, sculptStroke.brush.kind == .pose || placesStampByDragging, let anchor = sculptAnchor?.point else { return nil }
        let facing = editorCamera.forwardVector, along = simd_dot(direction, facing)
        guard along > 1e-6 else { return nil }
        return origin + direction * (simd_dot(anchor - origin, facing) / along)
    }

    public func continueSculptStroke(worldPoint: SIMD3<Double>, worldNormal: SIMD3<Double>, pressure: Double, tilt: SIMD2<Double> = .zero) {
        guard let sculptStroke else { return }
        if placesStampByDragging { placeStamp(to: worldPoint, pressure: pressure); return }
        let normal = sculptStroke.brush.kind == .pose ? sculptAnchor?.normal ?? worldNormal : worldNormal
        if let spacing = sculptStroke.brush.options?.spacing, let prev = lastSculptWorldPos {
            // Prints keep their distance. A shorter move waits for the next one.
            let points = SculptStroke.steps(from: prev, to: worldPoint, spacing: sculptStroke.brush.radius * spacing)
            for p in points where isSculpting {
                applySculptDab(worldPoint: p, worldNormal: normal, pressure: pressure, tilt: tilt, publish: p == points.last)
            }
            return
        }
        let stepSpacing = max(sculptSettings.radiusMeters * 0.25, 0.005)
        if let prev = lastSculptWorldPos {
            let dist = simd_distance(prev, worldPoint)
            if dist > stepSpacing {
                let steps = min(32, Int(ceil(dist / stepSpacing)))
                for i in 1...steps where isSculpting {
                    let t = Double(i) / Double(steps)
                    let p = prev + (worldPoint - prev) * t
                    applySculptDab(worldPoint: p, worldNormal: normal, pressure: pressure, tilt: tilt, publish: i == steps)
                }
                return
            }
        }
        applySculptDab(worldPoint: worldPoint, worldNormal: normal, pressure: pressure, tilt: tilt)
    }

    private func applySculptDab(worldPoint: SIMD3<Double>, worldNormal: SIMD3<Double>, pressure: Double, tilt: SIMD2<Double> = .zero,
                                publish: Bool = true) {
        guard let sculptStroke, let oid = activeSculptObjectID,
              let invWorld = currentPacket?.worldMatrices[oid]?.inverse else { return }
        let position = invWorld.transformPoint(worldPoint)
        let sample = SculptSample(position: position, normal: invWorld.transformNormal(worldNormal), pressure: sculptPressure(pressure), tilt: tilt,
                                  delta: position - invWorld.transformPoint(lastSculptWorldPos ?? worldPoint))
        let view = invWorld.transformDirection(editorCamera.forwardVector).normalized() ?? SIMD3<Double>(0, 0, -1)
        do {
            try sculptStroke.dab(sample, view: view)
            lastSculptWorldPos = worldPoint
            if publish { try publishSculptPreview() }
        } catch {
            cancelSculptStroke()
            reportTransientError(error.localizedDescription)
        }
    }

    private func placeStamp(to worldPoint: SIMD3<Double>, pressure: Double) {
        guard let sculptStroke, let anchor = sculptAnchor, let oid = activeSculptObjectID,
              let invWorld = currentPacket?.worldMatrices[oid]?.inverse else { return }
        let start = invWorld.transformPoint(anchor.point), drag = invWorld.transformPoint(worldPoint) - start
        guard simd_distance(anchor.point, worldPoint) > editorCamera.distance * 0.002 else { return }
        do {
            try sculptStroke.place(SculptSample(position: start, normal: invWorld.transformNormal(anchor.normal), pressure: sculptPressure(pressure)),
                                   radius: simd_length(drag), up: drag,
                                   view: invWorld.transformDirection(editorCamera.forwardVector).normalized() ?? SIMD3(0, 0, -1))
            hasPlacedStamp = true
            try publishSculptPreview()
        } catch {
            cancelSculptStroke()
            reportTransientError(error.localizedDescription)
        }
    }

    private func sculptPressure(_ pressure: Double) -> Double { sculptSettings.pressureSensitivity ? max(0.05, min(1.0, pressure)) : 1.0 }

    private func publishSculptPreview() throws {
        guard let sculptStroke, let meshID = activeSculptMeshID else { return }
        sculptPreviewMeshOverride = (meshID, try sculptStroke.snapshot())
        reevaluateScene()
    }

    public func applySculptMeshFilter(_ kind: SculptMeshFilterKind, strength: Double = 0.22, iterations: Int = 2) {
        guard !hasActivePreview,
              let obj = activeObject,
              case .mesh(let mData) = obj.kind,
              let mesh = snapshot.sculpts[mData.meshID]?.activeMesh ?? snapshot.meshes[mData.meshID] else { return }
        switch mesh.applySculptFilter(kind: kind, strength: strength, iterations: iterations) {
        case .success(let updated):
            commitSculptSurface(updated, id: mData.meshID, label: "Sculpt \(kind.displayName)")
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
        guard let meshID = activeSculptMeshID, let stroke = sculptStroke else { return }
        guard sculptSourceRevision == snapshot.revision else {
            cancelSculptStroke()
            reportTransientError("The sculpt source changed. The stroke was discarded.")
            return
        }
        if placesStampByDragging && !hasPlacedStamp {
            cancelSculptStroke()
            statusBannerMessage = "Press where the stamp belongs and drag outward to set its size."
            return
        }
        let isDynamic = stroke.dynamic != nil
        clearSculptStroke()
        do {
            switch try stroke.finish() {
            case .levels(let sculpt):
                if !commit(.setMultires(meshID: meshID, sculpt: sculpt)) { reevaluateScene() }
            case .mesh(let mesh):
                let label = isDynamic ? "Dynamic sculpt" : "Sculpt \(stroke.brush.kind.isOriginal ? stroke.brush.kind.rawValue.capitalized : stroke.brush.kind.displayName)"
                if !commit(.replaceMesh(meshID: meshID, newMesh: mesh, label: label)) { reevaluateScene() }
            }
        } catch {
            reportTransientError(error.localizedDescription)
            reevaluateScene()
        }
    }

    private func clearSculptStroke() {
        sculptStroke = nil
        sculptSourceRevision = nil
        activeSculptObjectID = nil
        activeSculptMeshID = nil
        lastSculptWorldPos = nil
        sculptAnchor = nil
        hasPlacedStamp = false
        sculptPreviewMeshOverride = nil
    }

    public func cancelSculptStroke() {
        sculptStroke?.cancel()
        clearSculptStroke()
        reevaluateScene()
    }

    public func updateBrushCursor(worldPoint: SIMD3<Double>?, worldNormal: SIMD3<Double>?) {
        let next: BrushCursorOverlayState?
        if let pt = worldPoint, let n = worldNormal {
            next = BrushCursorOverlayState(
                worldPosition: pt,
                worldNormal: n,
                radiusMeters: sculptSettings.radiusMeters
            )
        } else {
            next = nil
        }
        guard activeBrushCursor != next else { return }
        activeBrushCursor = next
        onRequestViewportRedraw?()
    }

    // MARK: - UV Authoring Helpers (SURF-01)

    /// Asks before the first change of a UV map that holds paint.
    struct PaintMoveQuestion {
        let text: String
        let maps: Set<PaintedMap>
        let objectID: ObjectID?
        /// Does what the artist asked for. Nil for a drag, which the artist starts again.
        let change: (@MainActor () -> Void)?
    }

    /// The question for the selected object, if one is open.
    var openPaintMoveQuestion: PaintMoveQuestion? {
        paintMoveQuestion.flatMap { $0.objectID == selection.activeObjectID ? $0 : nil }
    }

    /// True when the UV maps of these meshes hold no paint, or the artist already agreed to move it. Otherwise asks.
    func mayMovePaint(on meshIDs: [MeshID], change: (@MainActor () -> Void)? = nil) -> Bool {
        let maps = meshIDs.reduce(into: Set<PaintedMap>()) { $0.formUnion(committedSnapshot.paintedMaps(on: $1)) }.subtracting(movablePaint)
        guard !maps.isEmpty else { paintMoveQuestion = nil; return true }
        paintMoveQuestion = .init(text: "The paint of \(committedSnapshot.paintedNames(maps)) lies on this map and moves with it.",
                                  maps: maps, objectID: selection.activeObjectID, change: change)
        return false
    }

    func answerPaintMove(_ agrees: Bool) {
        guard let question = paintMoveQuestion else { return }
        paintMoveQuestion = nil
        guard agrees else { return }
        movablePaint.formUnion(question.maps)
        if let change = question.change { change() } else { statusBannerMessage = "The paint moves along now. Drag again." }
    }

    private func mayMoveActivePaint(_ change: @escaping @MainActor () -> Void) -> Bool {
        guard !hasActivePreview, let id = activeMeshObjectData?.meshID else { return true }
        return mayMovePaint(on: [id], change: change)
    }

    /// Shows UVs on the 3D canvas while they are dragged. The document does not change. Nil ends the preview, and the caller
    /// then commits or evaluates the scene again.
    func previewUVs(_ mesh: MeshHandle?) {
        sculptPreviewMeshOverride = mesh.map { ($0.meshID, $0) }
        if mesh != nil { refreshScene(deferred: true) }
    }

    /// The same check away from the main thread. A newer change makes the result of an older one void.
    func refreshUVAnalysisLater() async {
        guard let mesh = activeMeshHandle else { uvAnalysis = nil; return }
        let result = await Task.detached(priority: .userInitiated) { mesh.uvAnalyze() }.value
        if !Task.isCancelled, activeMeshHandle === mesh, case .success(let report) = result { uvAnalysis = report }
    }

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
        let flag = UInt32(PG_EDGE_CREASE.rawValue)
        applyMeshOperation(.edgeFlags(set: mark ? flag : 0, clear: mark ? 0 : flag),
                           label: mark ? "Crease Edges" : "Clear Creases")
    }

    public func markSelectedEdgesSeam(_ mark: Bool) {
        let flag = UInt32(PG_EDGE_SEAM.rawValue)
        applyMeshOperation(.edgeFlags(set: mark ? flag : 0, clear: mark ? 0 : flag),
                           label: mark ? "Mark UV Seams" : "Clear UV Seams")
    }

    public func unwrapUVLSCM() {
        guard mayMoveActivePaint({ [weak self] in self?.unwrapUVLSCM() }) else { return }
        let faces: [UInt64]? = selection.selectedFaceIDs.isEmpty ? nil : Array(selection.selectedFaceIDs).sorted()
        runDirectMeshOp(label: "UV Unwrap (LSCM)") { mesh in
            let result = mesh.uvUnwrapLSCM(faceIDs: faces)
            // The panel has its own words for this.
            guard case .failure(.geometryFailure(status: .closedChart, _, _)) = result else { return result }
            return .failure(.invalidOperation("Mark a cut first, or choose Quick Ways."))
        }
        refreshUVAnalysis()
    }

    public func projectUVBox() {
        guard mayMoveActivePaint({ [weak self] in self?.projectUVBox() }) else { return }
        let faces: [UInt64]? = selection.selectedFaceIDs.isEmpty ? nil : Array(selection.selectedFaceIDs).sorted()
        runDirectMeshOp(label: "Box UV Projection") { $0.uvProjectBox(faceIDs: faces, scale: 1.0) }
        refreshUVAnalysis()
    }

    public func projectUVPlanar(axis: Axis3D) {
        guard mayMoveActivePaint({ [weak self] in self?.projectUVPlanar(axis: axis) }) else { return }
        let faces: [UInt64]? = selection.selectedFaceIDs.isEmpty ? nil : Array(selection.selectedFaceIDs).sorted()
        runDirectMeshOp(label: "Planar UV Projection (\(axis.rawValue.uppercased()))") { $0.uvProjectPlanar(faceIDs: faces, axis: axis, scale: 1.0) }
        refreshUVAnalysis()
    }

    public func projectUVCylindrical(axis: Axis3D) {
        guard mayMoveActivePaint({ [weak self] in self?.projectUVCylindrical(axis: axis) }) else { return }
        let faces: [UInt64]? = selection.selectedFaceIDs.isEmpty ? nil : Array(selection.selectedFaceIDs).sorted()
        runDirectMeshOp(label: "Cylindrical UV Projection") { $0.uvProjectCylindrical(faceIDs: faces, axis: axis, scale: 1.0) }
        refreshUVAnalysis()
    }

    public func packUVIslands() {
        guard mayMoveActivePaint({ [weak self] in self?.packUVIslands() }) else { return }
        runDirectMeshOp(label: "Pack UV Islands") {
            $0.uvPackIslands(textureSize: uvOptions.packTextureSize, paddingPixels: uvOptions.packPaddingPixels)
        }
        refreshUVAnalysis()
    }

    public func equalizeUVTexelDensity() {
        guard mayMoveActivePaint({ [weak self] in self?.equalizeUVTexelDensity() }) else { return }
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
        let source = TextSource(text: text, fontName: fontName, heightMeters: heightMeters,
                                depth: depth, bevelSize: bevelSize)
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        addGeometry(.text(source), name: title.isEmpty ? "3D Text" : "Text \(title.prefix(16))")
    }

    func addGeometry(_ source: GeometrySource, name: String) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        let data = MeshObjectData(meshID: MeshID(), materialSlots: [snapshot.materials.keys.sorted().first])
        let collection = snapshot.sceneLayout?.activeScene?.placements.keys.sorted().first ?? snapshot.rootCollectionID
        let object = SceneObject(name: makeUniqueName(name), collectionID: collection, kind: .mesh(data))
        _ = commit(.addGeometry(object: object, source: source))
    }

    public func addDefaultCurveSweep() {
        let path: [SIMD3<Double>] = [
            SIMD3<Double>(-1.2, 0.0, 0.0),
            SIMD3<Double>(-0.8, 0.7, 0.25),
            SIMD3<Double>(0.0, 0.95, 0.0),
            SIMD3<Double>(0.8, 0.7, -0.25),
            SIMD3<Double>(1.2, 0.0, 0.0)
        ]
        let curve = CurveSource(points: path.map { CurvePoint($0) }, bevelRadius: 0.12, profileSides: 20)
        addGeometry(.curve(curve), name: "Curve Pipe")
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
            let label = "Boolean \(operation.displayName)"
            let replace = DocumentCommand.replaceMesh(meshID: mDataA.meshID, newMesh: resultMesh, label: label)
            let command: DocumentCommand = deleteSecondary
                ? .batch(commands: [replace, .deleteObjects(objectIDs: [secondaryObjectID], keepChildren: true)], label: label)
                : replace
            if commit(command) {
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

    public func bakeHighToLowAndAssign(
        highPolyObjectID: ObjectID,
        mapType: BakeMapType,
        resolution: Int = 1024,
        cageDistance: Double = 0.15,
        aoSamples: Int = 32,
        cageID: ObjectID? = nil, margin: Int = 4, tiles: [Int] = [1001]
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
        let token = history.request
        let cage: MeshHandle?
        do {
            if let cageID {
                guard let data = snapshot.objects[cageID]?.kind.meshData, let mesh = snapshot.meshes[data.meshID] else {
                    throw PolyCoreError.invalidOperation("The selected cage is missing.")
                }
                let transform = snapshot.worldMatrix(objectID: lowID).inverse * snapshot.worldMatrix(objectID: cageID)
                cage = try mesh.applyTransform(transform).get().mesh
            } else { cage = nil }
        } catch { reportTransientError(error.localizedDescription); return }
        cancelMapBake()
        let job = Task.detached(priority: .userInitiated) {
            try TileBakeBatch(target: lowMesh, source: highMesh, highToLow: highToLow, name: lowObj.name,
                              map: mapType, resolution: resolution, cage: cage, cageDistance: cageDistance,
                              aoSamples: aoSamples, margin: margin, tiles: tiles)
        }
        mapBake = job
        bakeSerial &+= 1
        let serial = bakeSerial
        statusBannerMessage = "Baking \(tiles.count) tile(s) on the active UV map…"
        Task { [weak self] in
            let result = await job.result
            guard let self, self.bakeSerial == serial else { return }
            self.mapBake = nil
            guard self.history.accepts(token), !self.hasActivePreview, self.activePaintStroke == nil else {
                self.reportTransientError("Document changed during baking. Map assignment cancelled.")
                return
            }
            do {
                let batch = try result.get()
                let summary = "\(batch.covered) pixels, \(batch.misses) misses, \(batch.overlaps) overlaps, \(batch.degenerateTriangles) collapsed UV triangles"
                guard batch.misses == 0, batch.overlaps == 0, batch.degenerateTriangles == 0 else {
                    self.reportTransientError("Map unassigned. \(summary). Check UVs and cage distance.")
                    return
                }
                let slot: TextureMapSlot
                switch mapType {
                case .tangentNormal: slot = .normal
                case .ambientOcclusion: slot = .occlusion
                case .curvature, .height:
                    // Data for other tools. As a color it would replace the look of the material.
                    let images = [batch.base] + (batch.additionalTiles ?? [:]).sorted { $0.key < $1.key }.map(\.value)
                    if self.commit(.batch(commands: images.map { .addImage(image: $0) }, label: "Bake \(mapType.displayName) Map")) {
                        self.statusBannerMessage = "Added ‘\(batch.base.name)’ to the project's images. The material stays as it is."
                    }
                    return
                }
                if self.commit(.applyMaterialTexture(objectID: lowID, channel: slot, image: batch.base,
                                                     uvLayerID: lowMesh.activeUVLayerID, additionalTiles: batch.additionalTiles,
                                                     label: "Bake \(mapType.displayName) Map")) {
                    if self.shadingMode == .solid || self.shadingMode == .wireframe {
                        self.shadingMode = .materialPreview
                        self.reevaluateScene()
                    }
                    self.statusBannerMessage = "Baked \(tiles.count) × \(resolution)². \(summary)."
                }
            } catch { self.reportTransientError(error.localizedDescription) }
        }
    }

    public var isBakingMap: Bool { mapBake != nil }
    public func cancelMapBake() {
        bakeSerial &+= 1
        mapBake?.cancel()
        mapBake = nil
        statusBannerMessage = nil
    }

    // MARK: - Painting

    public func setTexturePaintMode(_ enabled: Bool) {
        // Both work in Object mode and would take the same clicks. Starting a rig tool turns painting off in turn.
        if enabled { rig.stop(editor: self) }
        paint.setOn(enabled && !colorPaint.isChosen, in: self)
        colorPaint.setOn(enabled && colorPaint.isChosen, in: self)
        if enabled && (shadingMode == .solid || shadingMode == .wireframe) {
            shadingMode = .materialPreview
            reevaluateScene()
        }
        onRequestViewportRedraw?()
    }

    /// Plain gray would hide the first colors that somebody paints. After them the view stays as the person has it.
    func showFirstColors() {
        if workspace == .uvMaterials { if shadingBeforeMaterials == .solid { shadingBeforeMaterials = nil } }
        else if shadingMode == .solid { shadingMode = .materialPreview; reevaluateScene() }
    }

    /// A stroke shows maps that are not in the document yet, or takes them away again.
    func paintSceneChanged() {
        navigationSource = nil
        reevaluateScene()
    }

    public func cancelTexturePaintStroke() { paint.cancelStroke() }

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
            meshWorldMatrix: snapshot.matrix(of: activeID, asSeenBy: skeleton, objects: [activeID: worldMat].merging(currentPacket?.worldMatrices ?? [:]) { a, _ in a }),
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
        if let reason = committedSnapshot.portraitWeightRestriction(shapeKeyID, on: objectID) {
            return reportTransientError(reason)
        }
        _ = commit(.setShapeKeyWeight(objectID: objectID, shapeKeyID: shapeKeyID, weight: weight))
    }

    public func removeShapeKey(objectID: ObjectID, shapeKeyID: ShapeKeyID) {
        guard !hasActivePreview else { return }
        if let reason = committedSnapshot.portraitWeightRestriction(shapeKeyID, on: objectID) {
            return reportTransientError(reason)
        }
        _ = commit(.removeShapeKey(objectID: objectID, shapeKeyID: shapeKeyID))
    }

    public func insertShapeKeyKeyframe(objectID: ObjectID, shapeKeyID: ShapeKeyID, weight: Double) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        if let reason = committedSnapshot.portraitWeightRestriction(shapeKeyID, on: objectID) {
            return reportTransientError(reason)
        }
        let clip: AnimationClip
        if let existing = activeClip {
            clip = existing
        } else {
            let newClip = committedSnapshot.newClip()
            guard commit(.createClip(clip: newClip)) else { return }
            clip = newClip
        }
        let tick = clip.tick(atFrame: currentFrame)
        let clamped = committedSnapshot.objects[objectID]?.kind.meshData?.shapeKeys.key(shapeKeyID)?.limited(weight) ?? weight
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
        let tick = clip.tick(atFrame: currentFrame)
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
        commitGeometryGraphs([(objectID, graph)], label: graph == nil ? "Remove Geometry Nodes" : "Edit Geometry Nodes")
    }

    /// Asks before an edit that would leave keys or drivers without a value to move.
    @discardableResult
    func commitGeometryGraphs(_ graphs: [(id: ObjectID, graph: GeometryNodeGraph?)], label: String) -> Bool {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return false
        }
        guard !graphs.isEmpty else { return false }
        let lost = snapshot.geometryKeysLost(to: snapshot.followingGroupEdits(graphs))
        if let lost, !confirmRemovingKeys(lost.names) { return false }
        let before = snapshot
        guard commit(snapshot.settingGeometryGraphs(graphs, label: label, removingKeys: lost != nil)) else { return false }
        if let name = before.libraryGroupLeftBehind(by: graphs) {
            statusBannerMessage = "This object has its own version of “\(name)”. The one in the library stays as it was."
        }
        return true
    }

    private func confirmRemovingKeys(_ names: [String]) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Remove the keys and drivers as well?"
        alert.informativeText = "This change takes away values that are keyed or driven: \(names.prefix(6).joined(separator: ", "))\(names.count > 6 ? " and \(names.count - 6) more" : ""). One undo brings everything back."
        alert.addButton(withTitle: "Remove Keys and Continue")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Shows each step of a slider at once and makes the whole drag one undo step.
    func changeGeometryGraph(_ graph: GeometryNodeGraph, for objectID: ObjectID, moving: Bool) {
        let command = DocumentCommand.setGeometryGraph(objectID: objectID, graph: graph)
        if draggedGraphObject == nil {
            guard moving else { return setGeometryGraph(graph, for: objectID) }
            guard !hasActivePreview, personMayEdit(), case .success = history.beginPreview(label: "Change Geometry Nodes") else { return }
            draggedGraphObject = objectID
        }
        let problem: String? = if case .failure(let error) = history.updatePreview(command: command) { error.localizedDescription } else { nil }
        if !moving {
            draggedGraphObject = nil
            let result: HistoryCommitResult? = problem == nil ? history.commitPreview(policy: .warn) : nil
            if let result, result.isCommitted { _ = handleHistoryCommitResult(result, retryCommand: nil); return }
            history.cancelPreview()
        }
        if let problem { reportTransientError(problem) }
        reevaluateScene()
    }

    /// The building stands by itself, so without a selection it becomes an object of its own.
    func applyGeometryStarter(_ starter: GeometryStarter) {
        // A building is not made from the selected shape. A new project starts with the cube selected, which must stay as it is.
        if starter == .building {
            guard !hasActivePreview else { return reportTransientError("Apply or cancel the active preview first.") }
            do { if commit(try snapshot.addingBuilding().command) { frameSelection() } } catch { reportTransientError(error.localizedDescription) }
            return
        }
        guard let id = selection.activeObjectID else { return reportTransientError("Select an object with geometry first.") }
        do {
            applyGeometryNodePreset(try snapshot.geometryStarter(starter, for: id, selected: Set(selection.selectedObjectIDs)))
        }
        catch { reportTransientError(error.localizedDescription) }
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
        if commitGeometryGraphs([(activeID, preset)], label: "Edit Geometry Nodes") {
            statusBannerMessage = "Applied '\(preset.name)' geometry node graph to '\(obj.name)'."
        }
    }

    /// Puts one of the older ready graphs on the active material, or on a new one, in one undo step.
    public func applyShaderNodePreset(_ presetName: String) {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return
        }
        let graph = ShaderNodeGraph.makePreset(presetName)
        materialNodes.put(graph, on: activeShaderMaterial?.id, name: graph.name, label: "Apply \(graph.name)")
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

        guard graph.program != nil else { return materialNodes.refresh(material.id) }
        let clampedRes = max(32, min(2048, resolution))
        do {
            let images = snapshot.images.filter { material.referencedImageIDs.contains($0.key) }
            statusBannerMessage = "Baking \(material.name)…"
            Task { [weak self] in
                do {
                    let baked = try await Task.detached(priority: .userInitiated) {
                        try ShaderGraphCompiler.bakeMaterial(material, images: images, width: clampedRes, height: clampedRes)
                    }.value
                    guard let self else { return }
                    guard !self.hasActivePreview, self.snapshot.materials[material.id] == material,
                          images.allSatisfy({ self.snapshot.images[$0.key] == $0.value }) else {
                        self.reportTransientError("Material or input images changed during baking. Bake again.")
                        return
                    }
                    let base = PolyCore.ImageResource(name: "\(material.name)_BaseColor.png", format: .png,
                        width: clampedRes, height: clampedRes, encodedBytes: baked.baseColorPNG)
                    let orm = PolyCore.ImageResource(name: "\(material.name)_ORM.png", format: .png,
                        width: clampedRes, height: clampedRes, encodedBytes: baked.metallicRoughnessPNG)
                    var updated = material
                    updated.shaderGraph?.program?.baked = true
                    updated.baseColorTexture = TextureBinding(imageID: base.id)
                    updated.metallicRoughnessTexture = TextureBinding(imageID: orm.id)
                    updated.baseColorFactor = .one
                    updated.metallicFactor = 1
                    updated.roughnessFactor = 1
                    if self.commit(.batch(commands: [.addImage(image: base), .addImage(image: orm),
                                                    .updateMaterial(material: updated)], label: "Bake surface maps")) {
                        self.statusBannerMessage = "Connected \(clampedRes)×\(clampedRes) surface maps to \(material.name)."
                    }
                } catch { self?.reportTransientError(error.localizedDescription) }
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

    /// The Frame field also writes back what it shows while the animation plays. Only another frame is a wish to go there.
    public func goToTypedFrame(_ frame: Int) {
        guard let frame = TimelineAxis.typedFrame(frame, shown: currentFrame) else { return }
        stopPlayback()
        currentFrame = frame
    }

    public func startPlayback() {
        guard !isPlaying else { return }
        // A field that is still being edited takes its value first. Later it would stop the playback again.
        if let window = NSApp?.keyWindow, window.firstResponder is NSText {
            window.makeFirstResponder(nil)
            workspaceSplit.focusViewport()
        }
        isPlaying = true
        playbackStartTime = CFAbsoluteTimeGetCurrent()
        playbackStartFrame = currentFrame
        playbackFrameCounter = 0
        playbackPassed = 0
        playbackFPSWindowStart = playbackStartTime

        playbackTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isPlaying else { break }
                let now = CFAbsoluteTimeGetCurrent()
                let clip = self.activeClip
                let fps = clip?.fps ?? 24
                let elapsed = now - self.playbackStartTime

                let nextFrame: Int
                var passed: Int64 = 0
                if let clip {
                    let startOffsetSec = Double(self.playbackStartFrame - clip.startFrame) / clip.preciseFPS
                    let place = AnimationEvaluator.playback(forElapsedSeconds: startOffsetSec + elapsed, clip: clip)
                    nextFrame = clip.nearestFrame(atTick: place.tick)
                    passed = place.passed
                } else {
                    nextFrame = self.snapshot.frameWithoutClip(Int(floor(elapsed * Double(fps))), from: self.playbackStartFrame)
                }

                // At most one in-flight sample. Skip obsolete frames on the next clock tick.
                if nextFrame != self.currentFrame && self.playbackEvaluation == nil {
                    self.playbackPassed = passed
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
        let shown = snapshot.shownFrames
        currentFrame = min(max(currentFrame + delta, shown.lowerBound), shown.upperBound)
    }

    /// What Insert Keyframe records, as picked beside Add Key.
    var pickedKeyChoice = KeyChoice.standard

    public func insertKeyframeForActiveSelection(as wanted: KeyChoice? = nil) {
        let choice = wanted ?? keyChoice
        guard choice == .standard else { insertKeys(choice); return }
        if rig.isPosing(self) { rig.addKeys(editor: self); return }
        guard !selection.selectedObjectIDs.isEmpty else {
            reportTransientError("Select an object to insert a keyframe.")
            return
        }
        let pose = currentPacket?.evaluatedPose
        var transforms: [ObjectID: Transform] = [:]
        for id in selection.selectedObjectIDs {
            // A move that has no keys yet is what the artist wants to keep, not the pose that the old keys give.
            if let object = snapshot.objects[id] { transforms[id] = isUnkeyedMove(id) ? object.transform : pose?.objectTransforms[id] ?? object.transform }
        }
        do {
            let keys = try snapshot.keyCommands(transforms, frame: currentFrame, newClip: firstClip)
            guard !keys.isEmpty, commit(.batch(commands: keys, label: "Insert Keyframe")) else { return }
        } catch {
            reportTransientError(error.localizedDescription)
            return
        }
        pendingTemporaryPoseWarning = nil
    }

    // MARK: - Recording

    /// Moves of keyed objects that no key remembers yet, and the frame they were made at.
    @ObservationIgnored private var unkeyedMoves: (frame: Int, places: [ObjectID: Transform]) = (0, [:])

    /// Whether the object was moved at this frame and still waits for a key. The question about it goes with the warning, an undo and the playhead.
    func isUnkeyedMove(_ id: ObjectID) -> Bool {
        guard pendingTemporaryPoseWarning != nil, unkeyedMoves.frame == currentFrame, let place = unkeyedMoves.places[id] else { return false }
        return history.committedSnapshot.objects[id]?.transform == place
    }

    /// Call after a move is stored. A keyed object goes back to its old keys unless the move is keyed too, so this offers that.
    func noteMove(of ids: [ObjectID]) {
        let scene = history.committedSnapshot, keyed = autoKeyEnabled ? [] : ids.filter { scene.hasTransformAnimationTracks(for: $0) }
        guard !keyed.isEmpty else {
            if autoKeyEnabled { pendingTemporaryPoseWarning = nil; noteMoveOutsideKeySet(ids) } // the move has its keys
            return
        }
        var places = unkeyedMoves.places.filter { isUnkeyedMove($0.key) }
        for id in keyed { places[id] = scene.objects[id]?.transform }
        unkeyedMoves = (currentFrame, places)
        let name = keyed.count == 1 ? scene.objects[keyed[0]]?.name ?? "This object" : "\(keyed.count) objects"
        pendingTemporaryPoseWarning = "\(name) moved, but Record is off. Add a key to keep the move."
        reevaluateScene()
    }

    /// Keyed objects that are being moved, or were moved at this frame, without a key.
    private var movesWithoutKeys: Set<ObjectID> {
        var ids = Set(unkeyedMoves.places.keys.filter(isUnkeyedMove))
        guard !autoKeyEnabled else { return ids }
        var held = activeGizmoDrag == nil ? [] : Array(gizmoBaseTransforms.keys)
        if case .transform(_, _, _, _, _, let base, _, _, _, _) = modalSession { held += base.keys }
        let before = history.committedSnapshot, now = history.effectiveSnapshot
        // Until the pointer moves, the stored place is not where the object stands.
        ids.formUnion(held.filter { before.objects[$0]?.transform != now.objects[$0]?.transform && before.hasTransformAnimationTracks(for: $0) })
        return ids
    }

    /// The scene that a move starts from. Keyed objects are where the playhead puts them, because that is what the canvas
    /// shows and what the new keys have to continue. While recording, that goes for every object.
    var sceneToMove: DocumentSnapshot {
        var scene = history.committedSnapshot
        guard let clip = scene.playingClip else { return scene }
        let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, frame: currentFrame).pose
        for (id, transform) in pose.objectTransforms where scene.objects[id]?.transform != transform {
            if !isUnkeyedMove(id), autoKeyEnabled || scene.hasTransformAnimationTracks(for: id) { scene.objects[id]?.transform = transform }
        }
        return scene
    }

    /// Moves objects, and keys them at the playhead while recording. Both are one step.
    func moveCommand(_ transforms: [ObjectID: Transform], label: String) throws -> DocumentCommand {
        guard autoKeyEnabled else { return .transformObjects(transforms: transforms, label: label) }
        return try recordedMove(transforms, label: label)
    }

    // MARK: - Command Dispatch (Command Palette & Shortcuts, UI-02)

    public func executeCommand(id: String) {
        if id == "model.extrude" || id == "model.extrudeEdges", curve.owns(self) { curve.extrude(editor: self); return }
        if id.hasPrefix("model."), id != "model.quadDraw", curve.refusesMeshTools(self) { return }
        let availability = preferences.commandRegistry.evaluateAvailability(commandID: id, context: currentCommandContext)
        if case .disabled(let reason) = availability, !(id == "model.quadDraw" && quadDraw.isActive) {
            reportTransientError(reason)
            return
        }
        if let route = MeshEdgeRoute(rawValue: id) {
            if route == .connectPath, selection.selectedObjectIDs.contains(where: {
                selection.components(for: $0).vertices.count > 2
            }) {
                let request = VertexPathRequest(stamp: history.request, selection: selection)
                Task { @MainActor [weak self] in
                    await Task.yield()
                    self?.vertexPathRequest = request
                }
            } else {
                applyMeshOperation(.edgeRoute(route), label: route.title)
            }
            return
        }
        if let tool = MeshTool(commandID: id) {
            beginMeshTool(tool)
            return
        }
        if let mode = FaceMergeMode(rawValue: id) {
            Task { @MainActor [weak self] in
                await Task.yield() // Let the command palette finish dismissing.
                self?.faceMergeRequest = mode
            }
            return
        }
        if let action = VisibilityAction(rawValue: id) { changeVisibility(action); return }
        if let action = PrecisionAction(rawValue: id) { perform(action); return }
        switch id {
        case "edit.copyObjects": copySelectedObjects(); return
        case "edit.cutObjects": cutSelectedObjects(); return
        case "edit.pasteObjects": pasteObjects(); return
        case "edit.pasteObjectsInPlace": pasteObjects(inPlace: true); return
        case "edit.repeatLast": repeatLastAction(); return
        case "edit.adjustLast": toggleAdjustCard(); return
        case "edit.history": showHistory(); return
        default: break
        }
        if let shape = SelectionShape(commandID: id) { select.choose(shape, editor: self); return }
        if let shading = MeshShadingAction(rawValue: id) {
            applyMeshOperation(.shading(shading), label: shading.title)
            return
        }
        switch id {
        case "edit.moveToCollection":
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.beginCollectionMove()
            }
        case "edit.arrangeObjects":
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.beginArrangeObjects()
            }
        case "asset.add":
            if let id = selection.activeObjectID ?? selection.selectedObjectIDs.first { editAsset(.object(id)) }
        case "asset.addPose": addPoseAsset()
        case "asset.addNodes": addNodesAsset()
        case "asset.addGroup": addGroupAsset()
        case "asset.browse": onBrowseAssets?()
        case "edit.batchRename":
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.beginBatchRename()
            }
        case "app.commandPalette": isCommandPalettePresented.toggle()
        case "view.splitRight", "view.splitBelow":
            viewportOnly = false
            workspaceSplit.split(id == "view.splitRight" ? .right : .below)
        case "view.joinArea":
            workspaceSplit.join()
        case "file.import":
            Task { @MainActor [weak self] in
                await Task.yield() // Let the command palette finish dismissing.
                self?.beginImport()
            }
        case "view.infoReports":
            // Allow the palette sheet to finish dismissal before presenting another sheet.
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.showInfoReports = true
            }
        case "edit.undo": performUndo()
        case "edit.redo": performRedo()
        case "viewport.frameSelection": frameSelection()
        case "viewport.frameScene": frameVisibleScene()
        case "mode.toggleEdit": toggleEditMode()
        case "edit.selectAll": if selection.mode == .edit { selectAll() }
        case "edit.domain.vertex": setComponentDomain(.vertex)
        case "edit.domain.edge": setComponentDomain(.edge)
        case "edit.domain.face": setComponentDomain(.face)
        case "transform.move": beginModalTransform(.move)
        case "transform.rotate": beginModalTransform(.rotate)
        case "transform.scale": beginModalTransform(.scale)
        case "model.extrude": beginExtrudePreview()
        case "model.extrudeEdges": beginModalTransform(.extrudeEdges)
        case "model.extrudeIndividual": beginExtrudePreview(individual: true)
        case "model.inset": beginInsetPreview()
        case "model.bevel": beginBevelPreview()
        case "model.loopCut": beginLoopCutPreview()
        case "model.connect": applyMeshOperation(.connect, label: "Connect Vertices")
        case "model.knife": beginKnifePreview()
        case "model.knifePath": knife.toggle(editor: self)
        case "model.slide": beginEdgeSlidePreview()
        case "model.vertexSlide": beginVertexSlidePreview()
        case "model.quadRemesh":
            guard let id = selection.activeObjectID else { return }
            do { try QuadRemeshDestination.newObject.check(id, in: snapshot) }
            catch { reportTransientError(error.localizedDescription); return }
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.quadRemeshRequest = QuadRemeshRequest(id: id)
            }
        case "model.triangleBudget": beginTriangleBudget()
        case "model.quadDraw": quadDraw.toggle(editor: self)
        case "model.fill": applyMeshOperation(.fill, label: "Fill Boundary Loop")
        case "model.gridFill": showGridFill()
        case "model.mergeCenter": applyMeshOperation(.merge(toActive: false), label: "Merge Vertices to Center")
        case "model.mergeActive": applyMeshOperation(.merge(toActive: true), label: "Merge Vertices to Active")
        case "select.boundary", "select.smallerRegion", "select.largerRegion":
            guard !hasActivePreview else { reportTransientError("Finish the active preview first."); return }
            let seeds = selection, base = committedSnapshot, stamp = history.request
            Task { [weak self] in
                do {
                    let next = try await Task.detached(priority: .userInitiated) {
                        var result = seeds
                        if id == "select.boundary" { try result.selectBoundaryLoop(in: base) }
                        else { try result.selectLoopRegion(in: base, larger: id == "select.largerRegion") }
                        return result
                    }.value
                    guard let self, history.accepts(stamp), selection == seeds, !hasActivePreview else { return }
                    updateSelection { $0 = next }
                } catch {
                    if let self, history.accepts(stamp), selection == seeds { reportTransientError(error.localizedDescription) }
                }
            }
        case "select.mirror", "select.sideOfActive":
            guard !hasActivePreview else { reportTransientError("Finish the active preview first."); return }
            let request = AxisSelectionRequest(mirror: id == "select.mirror", stamp: history.request, selection: selection)
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.axisSelectionRequest = request
            }
        case "select.linkedFlat":
            guard !hasActivePreview else { reportTransientError("Finish the active preview first."); return }
            let request = VertexPathRequest(stamp: history.request, selection: selection)
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.linkedFlatRequest = request
            }
        case "select.checkerDeselect":
            guard !hasActivePreview else { reportTransientError("Finish the active preview first."); return }
            let request = VertexPathRequest(stamp: history.request, selection: selection)
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.checkerRequest = request
            }
        case "select.similar":
            let request = VertexPathRequest(stamp: history.request, selection: selection)
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.similarityRequest = request
            }
        case "model.weld", "model.bridge":
            let request = MeshJoinRequest(bridge: id == "model.bridge", stamp: history.request, selection: selection)
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.meshJoinRequest = request
            }
        case "model.split": applyMeshOperation(.split, label: "Split Edges")
        case "model.dissolveVertices": applyMeshOperation(.dissolveVertices, label: "Dissolve Vertices")
        case "model.dissolve": applyMeshOperation(.dissolve, label: "Dissolve Edges")
        case "animate.playPause": togglePlayback()
        case "animate.insertKey": insertKeyframeForActiveSelection()
        case let id where Self.keyCommands[id] != nil: insertKeyframeForActiveSelection(as: Self.keyCommands[id])
        case let id where ModifierAreas.commands.contains(id): areas.run(id, editor: self)
        case let id where RigTool.commands.contains(id): rig.run(id, editor: self)
        case let id where ShapeKeyTool.commands.contains(id): shapes.run(id, editor: self)
        case let id where BoneAttachTool.commands.contains(id): boneAttach.run(id, editor: self)
        case "object.motionToKeys": beginMotionKeys()
        case "add.gameSet": beginGameSet()
        case let id where CurveTool.commands.contains(id): curve.run(id, editor: self)
        case let id where CurveCommand(rawValue: id) != nil: curves.run(CurveCommand(rawValue: id)!, self)
        case "render.currentFrame": setWorkspace(.render)
        case "render.compositing":
            setWorkspace(.render)
            if workspace == .render { onShowCompositing?() }
        case _ where id.hasPrefix("camera."): runCameraCommand(String(id.dropFirst(7)))
        case _ where id.hasPrefix("colors."): colorPaint.run(String(id.dropFirst(7)), editor: self)
        case _ where id.hasPrefix("palette."): PaletteActions.command(String(id.dropFirst(8)), self)
        case _ where id.hasPrefix("motion."): runMotionCommand(String(id.dropFirst(7)))
        case _ where id.hasPrefix("physics."): runPhysicsCommand(String(id.dropFirst(8)))
        case _ where id.hasPrefix("effects."): runEffectCommand(String(id.dropFirst(8)))
        case _ where id.hasPrefix("volume."): runVolumeCommand(String(id.dropFirst(7)))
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
        // A bone goal is reported on its rig. Show the first object that the rig moves.
        if let rig = SkeletonID(uuidString: target), snapshot.skeletons[rig] != nil,
           let oid = snapshot.objectOrder.first(where: { snapshot.objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig }) {
            updateSelection { sel in
                sel.mode = .object
                sel.selectSingleObject(oid)
            }
            showInspector = true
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
        sessionReports.editorRejected(revision: history.committedSnapshot.revision)
        displayError(message)
    }

    private func displayError(_ message: String) {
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
        if rig.owns(self) { return rig.pivot(in: self) }
        if let tool = pointTool { return tool.pivot(in: self) }
        if let picture = references.selected(in: self) { return references.pivot(of: picture) }
        if physicsCanvas.selected(in: self) != nil { return physicsCanvas.pivot(in: self) }
        return snapshot.transformPivot(pivotMode, selection: selection, worldMatrices: currentPacket?.worldMatrices ?? [:])
    }

    /// Remembers the directions of the selected surface, or of the active object.
    public func captureOrientation() {
        guard !hasActivePreview, computeCurrentPivotWorld() != nil else {
            reportTransientError("Select something to take the directions from.")
            return
        }
        customBasis = axes(.normal)
        transformSpace = .custom
    }

    public func constraintBasisMatrix() -> simd_double3x3 {
        if rig.isPosing(self) { return rig.basis(in: self) }
        if let picture = references.selected(in: self), transformSpace == .local || activeGizmoTool == .scale {
            return picture.frame
        }
        if transformSpace == .local, let pose = physicsCanvas.pose(in: self) { return pose.rotation.toMatrix3x3() }
        return axes(transformSpace)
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
        case .extrudeEdges: return .extrude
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
        addShape(.roundedBox(width: width, height: height, depth: depth, bevel: bevelRadius, segments: segments), name: "RoundedBox", title: "Rounded Box")
    }

    public func addMechanicalGear(
        teeth: Int = 16,
        outerRadius: Double = 1.0,
        innerRadius: Double = 0.78,
        thickness: Double = 0.28,
        boreRadius: Double = 0.25
    ) {
        addShape(.gear(teeth: teeth, outer: outerRadius, inner: innerRadius, thickness: thickness, bore: boreRadius), name: "Gear", title: "Mechanical Gear")
    }

    public func addHelixSpring(
        radius: Double = 0.65,
        pitch: Double = 0.45,
        turns: Double = 4.0,
        wireRadius: Double = 0.08
    ) {
        addShape(.spring(radius: radius, pitch: pitch, turns: turns, wire: wireRadius), name: "HelixSpring", title: "Helix Spring")
    }

    @discardableResult
    public func applyPortraitStage(subject: ObjectID, leftEye: ObjectID, rightEye: ObjectID, view: PortraitView,
                                   rimLit: Bool, muteOtherLights: Bool) -> Bool {
        do {
            let plan = try StudioStageBuilder.portrait(
                for: snapshot, subject: subject, leftEye: leftEye, rightEye: rightEye, view: view,
                rimLit: rimLit, muteOtherLights: muteOtherLights) { base, modifiers in
                    let result = ModifierStackEvaluator.evaluate(baseMesh: base, modifiers: modifiers, quality: .full)
                    guard result.isValid, result.instanceSets.isEmpty else {
                        throw PolyCoreError.invalidOperation("Apply or fix the head modifiers before framing this portrait.")
                    }
                    return result.mesh
                }
            guard commit(plan.command) else { return false }
            shadingMode = .sceneLit
            let eye = snapshot.objects[plan.focusTarget]?.name ?? "near eye"
            statusBannerMessage = "Portrait camera focused on \(eye) at \(Int((plan.distance * 1000).rounded())) mm. " + PortraitStagePlan.lensNote
            reevaluateScene()
            return true
        } catch {
            reportTransientError("Could not set up the portrait. \(error.localizedDescription)")
            return false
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
                statusBannerMessage = "The photo studio is ready, with three soft lights and a camera focused on your scene."
                reevaluateScene()
            }
        } catch {
            reportTransientError("The photo studio could not be set up: \(error.localizedDescription)")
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
                statusBannerMessage = "Made a full turn of \(frameCount) frames, called “\(plan.clip.name)”. Press Space to play it."
                reevaluateScene()
            }
        } catch {
            reportTransientError("The full turn could not be made: \(error.localizedDescription)")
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
        guard mayMoveActivePaint({ [weak self] in self?.smartUnwrapActiveMesh(angleThresholdDegrees: angleThresholdDegrees, textureSize: textureSize) }) else { return }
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
        addShape(.column(), name: "FlutedColumn", title: "Fluted Column")
    }

    public func addSpiralStaircase() {
        addShape(.staircase(), name: "SpiralStaircase", title: "Spiral Staircase")
    }

    public func addProceduralTree(seed: UInt32 = 421) {
        let barkMat = MaterialResource(name: "TreeBark", baseColorFactor: SIMD4<Double>(0.26, 0.16, 0.09, 1.0), metallicFactor: 0.0, roughnessFactor: 0.85)
        let leafMat = MaterialResource(name: "TreeFoliage", baseColorFactor: SIMD4<Double>(0.14, 0.42, 0.18, 1.0), metallicFactor: 0.0, roughnessFactor: 0.72)
        addShape(.tree(seed: seed), name: "ProceduralTree", title: "Procedural Tree", materials: [barkMat, leafMat])
    }

    // MARK: - V2.6 Procedural Multi-Biome Terrain & Articulated IK Character Rig

    public func addProceduralTerrain(style: TerrainStyle = .alpinePeaks, seed: UInt32 = 421) {
        let valleyMat = MaterialResource(name: "AlpineMeadow", baseColorFactor: SIMD4<Double>(0.18, 0.36, 0.16, 1.0), metallicFactor: 0.0, roughnessFactor: 0.85)
        let rockMat = MaterialResource(name: "GraniteCliff", baseColorFactor: SIMD4<Double>(0.34, 0.33, 0.35, 1.0), metallicFactor: 0.02, roughnessFactor: 0.78)
        let snowMat = MaterialResource(name: "SummitSnow", baseColorFactor: SIMD4<Double>(0.92, 0.94, 0.98, 1.0), metallicFactor: 0.0, roughnessFactor: 0.42)
        addShape(.terrain(style: style, seed: seed), name: "Terrain_\(style.rawValue)", title: "Procedural Terrain", materials: [valleyMat, rockMat, snowMat],
                 label: "Add Procedural Terrain (\(style.displayName))")
    }

    public func addArticulatedCharacter(pose: CharacterPosePreset = .heroWave) {
        do {
            let (cmd, plan) = try CharacterRigBuilder.makeAtomicCommand(
                for: snapshot,
                name: makeUniqueName("StudioRobot"),
                pose: pose
            )
            if commit(cmd) {
                statusBannerMessage = "Added the robot “\(plan.meshObject.name)”. It has \(plan.skeleton.joints.count) joints you can pose."
                reevaluateScene()
            }
        } catch {
            reportTransientError("The robot could not be added: \(error.localizedDescription)")
        }
    }
}

/// Show the resulting grid size as the artist changes the column count.
/// The mesh operation still validates the loops and cell orientation.
@MainActor
private final class GridFillOptions: NSObject, NSTextFieldDelegate {
    let view = NSStackView()
    let span = NSTextField(string:"0")
    let offset = NSTextField(string:"0")
    let method = NSPopUpButton()
    private let stepper = NSStepper()
    private let hint = NSTextField(labelWithString:"")
    private let rims: [Int]
    private let fill: NSButton

    init(rims: [Int], fill: NSButton) {
        self.rims = rims
        self.fill = fill
        super.init()
        stepper.minValue = 0
        stepper.maxValue = Double((rims.min() ?? 4)/2 - 1)
        stepper.valueWraps = false
        stepper.setAccessibilityLabel("Grid columns")
        stepper.target = self
        stepper.action = #selector(changeSpan)
        view.orientation = .vertical
        view.alignment = .leading
        for (title,field) in [("Span",span),("Offset",offset)] {
            field.setAccessibilityLabel(title)
            field.delegate = self
            field.widthAnchor.constraint(equalToConstant:90).isActive = true
            let label = NSTextField(labelWithString:title)
            label.widthAnchor.constraint(equalToConstant:55).isActive = true
            let row = NSStackView(views:[label,field])
            if field === span { row.addArrangedSubview(stepper) }
            view.addArrangedSubview(row)
        }
        method.addItems(withTitles:["Simple Interpolation","Smooth Boundary Blend"])
        method.setAccessibilityLabel("Grid interpolation")
        method.item(at:0)?.toolTip = "Blend straight rows and columns between opposite edges."
        method.item(at:1)?.toolTip = "Carry the rim’s curves across the grid."
        view.addArrangedSubview(method)
        hint.font = .monospacedDigitSystemFont(ofSize:NSFont.smallSystemFontSize,weight:.medium)
        view.addArrangedSubview(hint)
        updateHint()
        view.frame = NSRect(x:0,y:0,width:300,height:view.fittingSize.height)
    }

    @objc private func changeSpan() {
        span.stringValue = String(stepper.integerValue)
        updateHint()
    }

    func controlTextDidChange(_ notification: Notification) { updateHint() }

    private func updateHint() {
        fill.isEnabled = false
        hint.textColor = .systemRed
        let limit = Int(stepper.maxValue)
        guard let columns = UInt32(span.stringValue).map(Int.init), columns <= limit else {
            hint.stringValue = "Choose a span from 0 to \(limit)."
            return
        }
        stepper.integerValue = columns
        guard Int32(offset.stringValue) != nil else {
            hint.stringValue = "Enter a whole number for Offset."
            return
        }
        fill.isEnabled = true
        hint.textColor = .secondaryLabelColor
        if columns == 0 {
            let selection = rims.count == 1 ? "\(rims[0]) edges" : "\(rims.count) openings"
            hint.stringValue = "\(selection)  ·  Automatic  ·  Span 0–\(limit)"
        } else if rims.count == 1 {
            let rows = rims[0]/2 - columns
            hint.stringValue = "\(columns) × \(rows)  ·  \(columns * rows) quads"
        } else {
            let count = rims.reduce(0) { $0 + columns * ($1/2 - columns) }
            hint.stringValue = "\(rims.count) openings  ·  \(count) quads"
        }
    }
}
