import PolyEvaluation
import Foundation
import simd
import PolyCore

// MARK: - PolyMetal Errors

public enum PolyMetalError: Error, Sendable, Equatable, LocalizedError {
    case noMetalDevice
    case commandQueueCreationFailed
    case shaderLibraryCompilationFailed(String)
    case shaderFunctionNotFound(String)
    case pipelineCreationFailed(String)
    case invalidDimensions(width: Int, height: Int)
    case invalidSampleCount(Int)
    case textureAllocationFailed(width: Int, height: Int)
    case commandExecutionFailed(String)
    case imageEncodingFailed(String)
    case blockingSceneErrors([String])
    case unsupportedFeature(String)

    public var errorDescription: String? {
        switch self {
        case .noMetalDevice:
            return "No usable Metal GPU device is available. Menus and recovery remain active; save a copy or reopen on a supported Mac."
        case .commandQueueCreationFailed:
            return "Failed to create Metal command queue."
        case .shaderLibraryCompilationFailed(let detail):
            return "Failed to compile MacPoly Metal shader library: \(detail)"
        case .shaderFunctionNotFound(let name):
            return "Required Metal shader function '\(name)' was not found."
        case .pipelineCreationFailed(let detail):
            return "Failed to create Metal render pipeline: \(detail)"
        case .invalidDimensions(let w, let h):
            return "Render dimensions \(w)x\(h) are outside supported bounds (\(RenderSettings.minDimension)...\(RenderSettings.maxDimension))."
        case .invalidSampleCount(let s):
            return "Unsupported spatial sample count \(s); expected 1 or 4."
        case .textureAllocationFailed(let w, let h):
            return "Failed to allocate Metal texture of size \(w)x\(h)."
        case .commandExecutionFailed(let detail):
            return "Metal GPU command execution failed: \(detail)"
        case .imageEncodingFailed(let detail):
            return "Failed to encode sRGB PNG output: \(detail)"
        case .blockingSceneErrors(let messages):
            return "Scene contains blocking evaluation errors: \(messages.joined(separator: "; "))"
        case .unsupportedFeature(let detail):
            return "Unsupported GPU feature: \(detail)"
        }
    }
}

// MARK: - Diagnostic & Overlay Configuration

/// Unlit diagnostic rendering modes for color-management and shader verification (`T13`).
public enum DiagnosticRenderMode: UInt32, Sendable, Hashable, Codable {
    case none = 0
    /// Outputs exact linear base color (`baseColorFactor * sRGB_decoded(baseColorTex)`).
    case unlitBaseColor = 1
    /// Outputs exact linear data channels (`R = occlusion, G = roughness, B = metallic, A = 1`).
    case unlitLinearData = 2
    /// Outputs encoded world-space normal (`N * 0.5 + 0.5`).
    case worldNormals = 3
    /// Outputs texture coordinates `(u, v, 0, 1)`.
    case uvCoords = 4
}

/// Independent editor overlay visibility flags (`REND-01`). Never enabled in offscreen final renders.
public struct OverlayOptions: Sendable, Hashable, Codable {
    public var showGrid: Bool
    public var showAxes: Bool
    public var showNormals: Bool
    public var showOutlines: Bool
    public var showOrigin: Bool
    public var showGizmos: Bool
    public var showIcons: Bool
    public var showEditCage: Bool
    public var showSafeFrame: Bool
    /// V3.2 Wireframe-on-Shaded topology overlay toggle (displays crisp wireframe over shaded meshes).
    public var showWireframeOverlay: Bool
    /// Collision shapes, joints and pinned points.
    public var showPhysics: Bool

    public init(
        showGrid: Bool = true,
        showAxes: Bool = true,
        showNormals: Bool = false,
        showOutlines: Bool = true,
        showOrigin: Bool = true,
        showGizmos: Bool = true,
        showIcons: Bool = true,
        showEditCage: Bool = true,
        showSafeFrame: Bool = true,
        showWireframeOverlay: Bool = false,
        showPhysics: Bool = true
    ) {
        self.showGrid = showGrid
        self.showAxes = showAxes
        self.showNormals = showNormals
        self.showOutlines = showOutlines
        self.showOrigin = showOrigin
        self.showGizmos = showGizmos
        self.showIcons = showIcons
        self.showEditCage = showEditCage
        self.showSafeFrame = showSafeFrame
        self.showWireframeOverlay = showWireframeOverlay
        self.showPhysics = showPhysics
    }

    public static let none = OverlayOptions(
        showGrid: false,
        showAxes: false,
        showNormals: false,
        showOutlines: false,
        showOrigin: false,
        showGizmos: false,
        showIcons: false,
        showEditCage: false,
        showSafeFrame: false,
        showWireframeOverlay: false,
        showPhysics: false
    )
}

/// 3D transform gizmo kind shown in the viewport overlay.
public enum GizmoKind: Sendable, Hashable {
    case none
    case translate
    case rotate
    case scale
}

/// Active gizmo state for overlay drawing (supports both V1.0 and V1.1 interactive gizmo fields).
public struct GizmoOverlayState: Sendable, Hashable {
    public var kind: GizmoKind
    public var worldPosition: SIMD3<Double>
    public var worldOrientation: simd_double3x3
    public var scale: Double
    public var activeAxis: Axis3D?
    public var activeHandle: GizmoHandle?
    public var hoveredHandle: GizmoHandle?

    public var tool: GizmoToolKind {
        get { GizmoToolKind(gizmoKind: kind) }
        set { kind = newValue.gizmoKind }
    }

    public var axisFrame: simd_double3x3 {
        get { worldOrientation }
        set { worldOrientation = newValue }
    }

    public var worldScale: Double {
        get { scale }
        set { scale = newValue }
    }

    public init(
        kind: GizmoKind = .none,
        worldPosition: SIMD3<Double> = .zero,
        worldOrientation: simd_double3x3 = matrix_identity_double3x3,
        scale: Double = 1.0,
        activeAxis: Axis3D? = nil,
        activeHandle: GizmoHandle? = nil,
        hoveredHandle: GizmoHandle? = nil
    ) {
        self.kind = kind
        self.worldPosition = worldPosition
        self.worldOrientation = worldOrientation
        self.scale = scale
        self.activeAxis = activeAxis ?? activeHandle?.axis3D
        self.activeHandle = activeHandle ?? activeAxis.map { GizmoHandle(axis3D: $0) }
        self.hoveredHandle = hoveredHandle
    }

    public init(
        tool: GizmoToolKind,
        worldPosition: SIMD3<Double> = .zero,
        axisFrame: simd_double3x3 = matrix_identity_double3x3,
        worldScale: Double = 1.0,
        activeHandle: GizmoHandle? = nil,
        hoveredHandle: GizmoHandle? = nil
    ) {
        self.kind = tool.gizmoKind
        self.worldPosition = worldPosition
        self.worldOrientation = axisFrame
        self.scale = worldScale
        self.activeAxis = activeHandle?.axis3D
        self.activeHandle = activeHandle
        self.hoveredHandle = hoveredHandle
    }

    public static func == (lhs: GizmoOverlayState, rhs: GizmoOverlayState) -> Bool {
        lhs.kind == rhs.kind &&
        lhs.worldPosition == rhs.worldPosition &&
        lhs.scale == rhs.scale &&
        lhs.activeAxis == rhs.activeAxis &&
        lhs.activeHandle == rhs.activeHandle &&
        lhs.hoveredHandle == rhs.hoveredHandle &&
        lhs.worldOrientation.columns.0 == rhs.worldOrientation.columns.0 &&
        lhs.worldOrientation.columns.1 == rhs.worldOrientation.columns.1 &&
        lhs.worldOrientation.columns.2 == rhs.worldOrientation.columns.2
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(worldPosition)
        hasher.combine(scale)
        hasher.combine(activeAxis)
        hasher.combine(activeHandle)
        hasher.combine(hoveredHandle)
    }
}

/// Sculpt brush cursor ring projected onto the mesh surface (`GEO-04`).
public struct BrushCursorOverlayState: Sendable, Hashable {
    public var worldPosition: SIMD3<Double>
    public var worldNormal: SIMD3<Double>
    public var radiusMeters: Double
    public var color: SIMD4<Float>

    public init(
        worldPosition: SIMD3<Double>,
        worldNormal: SIMD3<Double>,
        radiusMeters: Double,
        color: SIMD4<Float> = SIMD4<Float>(0.25, 0.78, 1.0, 0.95)
    ) {
        self.worldPosition = worldPosition
        self.worldNormal = worldNormal
        self.radiusMeters = radiusMeters
        self.color = color
    }
}

/// Snap target diamond marker rendered before commit (`SCN-04`).
public struct SnapMarkerOverlayState: Sendable, Hashable {
    public var worldPosition: SIMD3<Double>
    public var sizeMeters: Double
    public var color: SIMD4<Float>

    public init(
        worldPosition: SIMD3<Double>,
        sizeMeters: Double = 0.08,
        color: SIMD4<Float> = SIMD4<Float>(1.0, 0.85, 0.15, 1.0)
    ) {
        self.worldPosition = worldPosition
        self.sizeMeters = sizeMeters
        self.color = color
    }
}

/// Non-mesh scene objects (cameras, lights, empties) passed for viewport wireframe icons (`REND-01`).
public struct SceneIconOverlayItem: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case camera(focalLengthMM: Double, aspectRatio: Double)
        case directionalLight
        case pointLight
        case spotLight(outerConeRadians: Double)
        case areaLight(width: Double, height: Double)
        case empty
    }

    public var objectID: ObjectID
    public var kind: Kind
    public var worldMatrix: simd_double4x4
    public var isSelected: Bool

    public init(objectID: ObjectID, kind: Kind, worldMatrix: simd_double4x4, isSelected: Bool = false) {
        self.objectID = objectID
        self.kind = kind
        self.worldMatrix = worldMatrix
        self.isSelected = isSelected
    }

    public static func == (lhs: SceneIconOverlayItem, rhs: SceneIconOverlayItem) -> Bool {
        lhs.objectID == rhs.objectID &&
        lhs.kind == rhs.kind &&
        lhs.isSelected == rhs.isSelected &&
        lhs.worldMatrix.columns.0 == rhs.worldMatrix.columns.0 &&
        lhs.worldMatrix.columns.1 == rhs.worldMatrix.columns.1 &&
        lhs.worldMatrix.columns.2 == rhs.worldMatrix.columns.2 &&
        lhs.worldMatrix.columns.3 == rhs.worldMatrix.columns.3
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(objectID)
        hasher.combine(kind)
        hasher.combine(isSelected)
    }
}

/// 3D vertex weight heatmap point rendered in the viewport during Weight Paint inspection (V1.9).
public struct WeightHeatmapPoint: Sendable, Hashable {
    public var worldPosition: SIMD3<Double>
    /// Normalized bone influence weight in [0, 1] (0 = blue, 0.5 = green, 1 = red).
    public var weight: Float

    public init(worldPosition: SIMD3<Double>, weight: Float) {
        self.worldPosition = worldPosition
        self.weight = min(max(weight, 0.0), 1.0)
    }
}

/// Depth-tested world-space marks of an interactive drawing tool.
public struct SketchOverlayState: Sendable {
    public struct Mark: Sendable {
        /// Pairs for lines, triples for triangles.
        public var positions: [SIMD3<Double>]
        public var color: SIMD4<Float>
        /// Diameter of points.
        public var size: Float

        public init(_ positions: [SIMD3<Double>], color: SIMD4<Float>, size: Float = 6) {
            self.positions = positions
            self.color = color
            self.size = size
        }
    }

    public var triangles: [Mark] = []
    public var lines: [Mark] = []
    public var points: [Mark] = []
    /// Drawn over everything, for marks that belong to no surface.
    public var isOnTop = false
    public init() {}
}

/// Complete transient overlay state supplied by the editor to `MetalViewportRenderer`.
public struct ViewportBackdrop: Sendable, Equatable {
    public var top: SIMD4<Float>
    public var bottom: SIMD4<Float>

    public init(top: SIMD3<Float>, bottom: SIMD3<Float>) {
        self.top = SIMD4(top, 1)
        self.bottom = SIMD4(bottom, 1)
    }

    public func dimmed(to share: Float) -> ViewportBackdrop {
        ViewportBackdrop(top: SIMD3(top.x, top.y, top.z) * share, bottom: SIMD3(bottom.x, bottom.y, bottom.z) * share)
    }

    /// Lines drawn on a light gradient have to be darker than it.
    var isLight: Bool { bottom.y > 0.2 }
    /// Neither usual set of gray lines shows on it.
    var isMiddle: Bool { !isLight && bottom.y > 0.08 }
}

public struct ViewportOverlayContext: Sendable {
    /// Linear colours of a gradient behind the scene while editing. Finished pictures never use it.
    public var backdrop: ViewportBackdrop? = nil
    /// Pictures to model against. Only the interactive viewport draws them.
    public var references: [ReferenceOverlay] = []
    /// Blurs what the camera has out of focus.
    public var showsCameraBlur = false
    /// Collision shapes, joints and pins. Nil in a scene without them.
    public var physics: PhysicsOverlayState?
    public var options: OverlayOptions
    public var selection: SelectionState
    public var gizmo: GizmoOverlayState?
    public var brushCursor: BrushCursorOverlayState?
    public var snapMarker: SnapMarkerOverlayState?
    public var sceneIcons: [SceneIconOverlayItem]
    public var weightHeatmapPoints: [WeightHeatmapPoint]
    public var sketch: SketchOverlayState?
    /// Opacity of mask and face sets on the active object while sculpting.
    public var sculptTint: SIMD2<Float>?
    /// Leaves the wire of the active mesh out, so that a face can be seen while its sliders move it.
    public var hidesSelectionWire = false
    /// The skin in weight colors while weights are painted.
    public var weights: WeightSurfaceOverlay?
    /// Edit mode works on curve points, so the tube shows no vertices or edges.
    public var hidesEditCage = false
    /// While a tool shows its result, dots on the faces would cover the corners being shaped.
    public var hidesFaceDots = false
    public var show3DCursor: Bool
    /// The stage hides bones until someone works on them.
    public var showsSkeletons = true
    /// Armatures that only hint at their bones, so that the figure around them is seen.
    public var quietSkeletons = Set<SkeletonID>()
    /// Colors of bone groups. Bones without one keep the usual look.
    public var boneColors = [JointID: BoneGroupColor]()
    /// Bones of hidden groups are not drawn.
    public var hiddenBones = Set<JointID>()
    /// Selected bones show their orange in place of a group color.
    public var selectedBones = Set<JointID>()
    public var highContrast: Bool

    public init(
        options: OverlayOptions = OverlayOptions(),
        selection: SelectionState = SelectionState(),
        gizmo: GizmoOverlayState? = nil,
        brushCursor: BrushCursorOverlayState? = nil,
        snapMarker: SnapMarkerOverlayState? = nil,
        sceneIcons: [SceneIconOverlayItem] = [],
        weightHeatmapPoints: [WeightHeatmapPoint] = [],
        show3DCursor: Bool = true,
        highContrast: Bool = false
    ) {
        self.options = options
        self.selection = selection
        self.gizmo = gizmo
        self.brushCursor = brushCursor
        self.snapMarker = snapMarker
        self.sceneIcons = sceneIcons
        self.weightHeatmapPoints = weightHeatmapPoints
        self.show3DCursor = show3DCursor
        self.highContrast = highContrast
    }
}

// MARK: - GPU Shared Uniform Structs (Exact MSL Alignment, 16-byte Multiples)

/// 80 bytes per affine placement. The homogeneous row is always (0,0,0,1)
/// and is reconstructed in MSL, leaving four lanes for a linear RGBA factor.
struct GPUPlacement {
    var matrix: simd_float4x4
    var pickID: UInt32
    var selected: UInt32
    /// See `CopyLooks.number`.
    var copy: UInt32
    var unused1: UInt32 = 0

    init(_ placement: RenderPlacement, of host: ObjectID? = nil) {
        copy = host.map { CopyLooks.number($0, piece: placement.stableID) } ?? 0
        matrix = placement.localMatrix
        matrix.columns.0.w = placement.color.x
        matrix.columns.1.w = placement.color.y
        matrix.columns.2.w = placement.color.z
        matrix.columns.3.w = placement.color.w
        pickID = placement.pickID
        selected = placement.isSelected ? 1 : 0
    }
}

public enum ShaderBufferIndex {
    public static let vertices: Int = 0
    public static let frameUniforms: Int = 1
    public static let instanceUniforms: Int = 2
    public static let materialUniforms: Int = 3
    public static let lights: Int = 4
    public static let placements: Int = 5
    public static let resolveUniforms: Int = 0
}

public enum ShaderTextureIndex {
    public static let baseColor: Int = 0
    public static let metallicRoughness: Int = 1
    public static let normal: Int = 2
    public static let occlusion: Int = 3
    public static let emissive: Int = 4
    public static let shadowMap: Int = 5
    public static let hdriEnv: Int = 6
    public static let skyLight: Int = 8 // Smoke's shadow is at 7.
    public static let bakedLight: Int = 9
    static let clearShadow = 14, clearShadowDepth = 15
    static let behindGlass = 10, behindGlassDepth = 11, glassExit = 12, glassExitDepth = 13
    static let mirrorFound = 16, mirrorDepth = 17
}

public enum ShaderConstants {
    public static let maxLights: Int = 16
    public static let shadowMapSize: Int = 2048
}

/// Frame-wide uniforms shared between vertex and fragment stages (400 bytes).
public struct FrameUniforms: Sendable {
    public var viewProjMatrix: simd_float4x4
    public var viewMatrix: simd_float4x4
    public var invViewProjMatrix: simd_float4x4
    public var lightViewProjMatrix: simd_float4x4
    /// rgb = linear background color, w = 1.0 when transparentBackground is active.
    public var backgroundColor: SIMD4<Float>
    /// rgb = environment sky zenith linear color, w = ambient intensity.
    public var envSkyColor: SIMD4<Float>
    /// rgb = environment ground nadir linear color, w = linear exposure multiplier (`exp2(exposureStops)`).
    public var envGroundColor: SIMD4<Float>
    /// x = width, y = height, z = jitterNdcX, w = jitterNdcY.
    public var viewportParams: SIMD4<Float>
    /// x = shadowEnabled (0/1), y = shadowTexelSize, z = depthBias, w = normalBias.
    public var shadowParams: SIMD4<Float>
    /// x = hdriRotationRadians, y = hdriBackgroundBlur, z = hdriVisibleInBackground (see `NightStars.visible`), w = ambientIntensity.
    public var hdriParams: SIMD4<Float>
    /// rgb = linear atmospheric fog color, w = extinction density in m⁻¹ (0 = disabled).
    public var fogColorAndDensity: SIMD4<Float>
    /// x = heightFalloff (m⁻¹), y = camera-relative baseHeight (m), z = startDistance (m), w = maxOpacity [0..1].
    public var fogHeightParams: SIMD4<Float>
    public var lightCount: UInt32
    /// 0 = wireframe, 1 = solid, 2 = materialPreview, 3 = sceneLit.
    public var shadingMode: UInt32
    public var diagnosticMode: UInt32
    /// bit0 = xRay, bit1 = studioPreviewOverride, bit2 = highContrast.
    public var flags: UInt32
    /// Sharper shadow pictures around what the camera sees: xy = corner in the first picture, z = how much sharper, or 0 for none,
    /// w = size of a pixel in meters. See `ShadowWindows`.
    var shadowWindow0 = SIMD4<Float>.zero, shadowWindow1 = SIMD4<Float>.zero
    /// x = shadow depth per meter, y = size of a pixel of the first picture in meters, z = 1 when some surfaces let light pass.
    var shadowUse = SIMD4<Float>.zero
    /// x, y = place of the camera in the world along x and z, z = seconds, w = strength of light patterns under water, 0 without water.
    var waterLight = SIMD4<Float>.zero

    /// Strength and seconds, or zero in a scene without water.
    static func waterLight(_ packet: RenderPacket) -> (strength: Float, seconds: Float) {
        let strength = packet.environment.waterLight
        guard strength > 0, packet.materials.values.contains(where: \.isWater) else { return (0, 0) }
        return (Float(min(strength, 1)), Float(TimeClock.ticksToSeconds(packet.evaluatedTick)))
    }

    public static let flagXRay: UInt32 = 1 << 0
    public static let flagStudioOverride: UInt32 = 1 << 1
    public static let flagHighContrast: UInt32 = 1 << 2
    public static let flagCalibrated: UInt32 = 1 << 3
    /// Surfaces with baked light show that instead of the lamps.
    public static let flagBakedLight: UInt32 = 1 << 4
    public static let flagSurfaceSky: UInt32 = 1 << 5

    public var hdriRotationRadians: Float {
        get { hdriParams.x }
        set { hdriParams.x = newValue }
    }
    public var hdriBackgroundBlur: Float {
        get { hdriParams.y }
        set { hdriParams.y = newValue }
    }
    public var hdriVisibleInBackground: Float {
        get { hdriParams.z }
        set { hdriParams.z = newValue }
    }
    public var ambientIntensity: Float {
        get { hdriParams.w }
        set {
            hdriParams.w = newValue
            envSkyColor.w = newValue
        }
    }

    public init(
        viewProjMatrix: simd_float4x4 = matrix_identity_float4x4,
        viewMatrix: simd_float4x4 = matrix_identity_float4x4,
        invViewProjMatrix: simd_float4x4 = matrix_identity_float4x4,
        lightViewProjMatrix: simd_float4x4 = matrix_identity_float4x4,
        backgroundColor: SIMD4<Float> = SIMD4<Float>(0.12, 0.125, 0.135, 0.0),
        envSkyColor: SIMD4<Float> = SIMD4<Float>(1.0, 0.97, 1.0, 0.35),
        envGroundColor: SIMD4<Float> = SIMD4<Float>(0.22, 0.21, 0.20, 1.0),
        viewportParams: SIMD4<Float> = SIMD4<Float>(1920, 1080, 0, 0),
        shadowParams: SIMD4<Float> = SIMD4<Float>(0, 1.0 / 2048.0, 0.0015, 0.01),
        hdriRotationRadians: Float = 0.0,
        hdriBackgroundBlur: Float = 0.15,
        hdriVisibleInBackground: Float = 0.0,
        ambientIntensity: Float? = nil,
        fogColorAndDensity: SIMD4<Float> = SIMD4<Float>(0.55, 0.65, 0.78, 0.0),
        fogHeightParams: SIMD4<Float> = SIMD4<Float>(0.30, 0.0, 0.5, 0.88),
        lightCount: UInt32 = 0,
        shadingMode: UInt32 = 3,
        diagnosticMode: UInt32 = 0,
        flags: UInt32 = 0
    ) {
        self.viewProjMatrix = viewProjMatrix
        self.viewMatrix = viewMatrix
        self.invViewProjMatrix = invViewProjMatrix
        self.lightViewProjMatrix = lightViewProjMatrix
        self.backgroundColor = backgroundColor
        let resolvedAmbient = ambientIntensity ?? envSkyColor.w
        self.envSkyColor = SIMD4<Float>(envSkyColor.x, envSkyColor.y, envSkyColor.z, resolvedAmbient)
        self.envGroundColor = envGroundColor
        self.viewportParams = viewportParams
        self.shadowParams = shadowParams
        self.hdriParams = SIMD4<Float>(hdriRotationRadians, hdriBackgroundBlur, hdriVisibleInBackground, resolvedAmbient)
        self.fogColorAndDensity = fogColorAndDensity
        self.fogHeightParams = fogHeightParams
        self.lightCount = lightCount
        self.shadingMode = shadingMode
        self.diagnosticMode = diagnosticMode
        self.flags = flags
    }
}

/// Per-instance draw uniforms (144 bytes).
public struct InstanceUniforms: Sendable {
    public var modelMatrix: simd_float4x4
    public var normalMatrixCol0: SIMD4<Float>
    public var normalMatrixCol1: SIMD4<Float>
    public var normalMatrixCol2: SIMD4<Float>
    /// rgb = selection or error tint, w = blend strength [0, 1].
    public var selectionTint: SIMD4<Float>
    public var pickID: UInt32
    /// bit0 = hasNegativeScale, bit1 = isSelected, bit2 = isActive, bit3 = hasInvalidModifier, bit4 = xRay.
    /// Bits 8 to 31 are taken: they hold the fixed number of the copy, see `CopyLooks.number`.
    public var flags: UInt32
    /// 0 = write pickID, 1 = write faceIDLo, 2 = write vertexIDLo.
    public var pickMode: UInt32
    public var pad0: UInt32

    public static let flagNegativeScale: UInt32 = 1 << 0
    public static let flagSelected: UInt32 = 1 << 1
    public static let flagActive: UInt32 = 1 << 2
    public static let flagInvalidModifier: UInt32 = 1 << 3
    public static let flagXRay: UInt32 = 1 << 4
    static let flagProcedural: UInt32 = 1 << 5
    static let flagSelectionTint: UInt32 = 1 << 6
    static let flagOutlineOnly: UInt32 = 1 << 7

    public init(
        modelMatrix: simd_float4x4 = matrix_identity_float4x4,
        normalMatrix: simd_float3x3 = matrix_identity_float3x3,
        selectionTint: SIMD4<Float> = .zero,
        pickID: UInt32 = 0,
        flags: UInt32 = 0,
        pickMode: UInt32 = 0
    ) {
        self.modelMatrix = modelMatrix
        self.normalMatrixCol0 = SIMD4<Float>(normalMatrix.columns.0, 0.0)
        self.normalMatrixCol1 = SIMD4<Float>(normalMatrix.columns.1, 0.0)
        self.normalMatrixCol2 = SIMD4<Float>(normalMatrix.columns.2, 0.0)
        self.selectionTint = selectionTint
        self.pickID = pickID
        self.flags = flags
        self.pickMode = pickMode
        self.pad0 = 0
    }
}

/// Per-material PBR 2.0 uniforms (128 bytes).
public struct MaterialUniforms: Sendable {
    public var baseColorFactor: SIMD4<Float>
    /// rgb = linear emissive factor, w = alphaCutoff.
    public var emissiveFactor: SIMD4<Float>
    /// x = metallicFactor, y = roughnessFactor, z = normalScale, w = occlusionStrength.
    public var pbrParams: SIMD4<Float>
    /// x = clearcoatFactor, y = clearcoatRoughness, z = transmissionFactor, w = ior.
    public var clearcoatTransmissionParams: SIMD4<Float>
    /// xyz = sheenColor, w = sheenRoughness.
    public var sheenColorAndRoughness: SIMD4<Float>
    /// V4.1 rgb = linear subsurface scatter tint, w = subsurfaceFactor in [0, 1].
    public var subsurfaceColorAndFactor: SIMD4<Float>
    public var flags: UInt32
    /// V3.4 physical thin-film iridescence strength in [0, 1].
    public var iridescenceFactor: Float
    /// V3.4 physical thin-film thickness in nanometers [100..1200].
    public var iridescenceThicknessNM: Float
    /// V3.8 procedural surface pattern spatial scale.
    public var patternScale: Float
    public var edgeTint: SIMD4<Float>

    public static let flagHasBaseColorTex: UInt32 = 1 << 0
    public static let flagHasMetallicRoughnessTex: UInt32 = 1 << 1
    public static let flagHasNormalTex: UInt32 = 1 << 2
    public static let flagHasOcclusionTex: UInt32 = 1 << 3
    public static let flagHasEmissiveTex: UInt32 = 1 << 4
    public static let flagAlphaModeMask: UInt32 = 1 << 5
    public static let flagDoubleSided: UInt32 = 1 << 6
    public static let flagHasMissingTexture: UInt32 = 1 << 7
    public static let flagHasBakedLight: UInt32 = 1 << 17

    public init(
        baseColorFactor: SIMD4<Float> = SIMD4<Float>(0.5, 0.5, 0.5, 1.0),
        emissiveFactor: SIMD3<Float> = .zero,
        alphaCutoff: Float = 0.5,
        metallicFactor: Float = 0.0,
        roughnessFactor: Float = 0.5,
        normalScale: Float = 1.0,
        occlusionStrength: Float = 1.0,
        clearcoatFactor: Float = 0.0,
        clearcoatRoughness: Float = 0.0,
        sheenColor: SIMD3<Float> = .zero,
        sheenRoughness: Float = 0.5,
        transmissionFactor: Float = 0.0,
        ior: Float = 1.5,
        iridescenceFactor: Float = 0.0,
        iridescenceThicknessNM: Float = 420.0,
        patternScale: Float = 2.5,
        edgeTint: SIMD4<Float> = .zero,
        subsurfaceColor: SIMD3<Float> = SIMD3<Float>(1.0, 0.42, 0.22),
        subsurfaceFactor: Float = 0.0,
        flags: UInt32 = 0
    ) {
        self.baseColorFactor = baseColorFactor
        self.emissiveFactor = SIMD4<Float>(emissiveFactor, alphaCutoff)
        self.pbrParams = SIMD4<Float>(metallicFactor, roughnessFactor, normalScale, occlusionStrength)
        self.clearcoatTransmissionParams = SIMD4<Float>(clearcoatFactor, clearcoatRoughness, transmissionFactor, ior)
        self.sheenColorAndRoughness = SIMD4<Float>(sheenColor, sheenRoughness)
        self.subsurfaceColorAndFactor = SIMD4<Float>(subsurfaceColor, subsurfaceFactor)
        self.flags = flags
        self.iridescenceFactor = iridescenceFactor
        self.iridescenceThicknessNM = iridescenceThicknessNM
        self.patternScale = patternScale
        self.edgeTint = edgeTint
    }
}

/// Light uniform entry (64 bytes, array up to 16).
public struct LightUniform: Sendable {
    /// xyz = camera-relative position, w = kind (0 = directional, 1 = point, 2 = spot).
    public var positionAndKind: SIMD4<Float>
    /// xyz = normalized world light travel direction, w = range (<= 0 means infinite).
    public var directionAndRange: SIMD4<Float>
    /// rgb = linear light color, w = intensity (lux for directional, candela for punctual).
    public var colorAndIntensity: SIMD4<Float>
    /// x = innerCos, y = outerCos, z = castsShadows (1.0/0.0), w = 0.
    public var spotParams: SIMD4<Float>

    public static func computeAreaRollRadians(direction: SIMD3<Float>, right: SIMD3<Float>) -> Float {
        let lenSq = simd_length_squared(direction)
        let dir = lenSq > 1e-10 ? simd_normalize(direction) : SIMD3<Float>(0, -1, 0)
        let upRef = abs(dir.y) < 0.99 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let tRaw = simd_cross(upRef, dir)
        let baseT = simd_length_squared(tRaw) > 1e-10 ? simd_normalize(tRaw) : SIMD3<Float>(1, 0, 0)
        let baseB = simd_cross(dir, baseT)
        let rLenSq = simd_length_squared(right)
        let r = rLenSq > 1e-10 ? simd_normalize(right) : baseT
        return atan2(simd_dot(r, baseB), simd_dot(r, baseT))
    }

    public init(
        position: SIMD3<Float> = .zero,
        kind: UInt32 = 0,
        direction: SIMD3<Float> = SIMD3<Float>(0, -1, 0),
        range: Float = 0.0,
        color: SIMD3<Float> = SIMD3<Float>(1, 1, 1),
        intensity: Float = 0.0,
        innerCos: Float = 1.0,
        outerCos: Float = 0.0,
        castsShadows: Bool = false,
        areaRollRadians: Float = 0.0
    ) {
        self.positionAndKind = SIMD4<Float>(position, Float(kind))
        self.directionAndRange = SIMD4<Float>(direction, range)
        self.colorAndIntensity = SIMD4<Float>(color, intensity)
        self.spotParams = SIMD4<Float>(innerCos, outerCos, castsShadows ? 1.0 : 0.0, areaRollRadians)
    }
}

/// Real-time post-processing compute uniforms (112 bytes, 16-byte aligned).
public struct PostProcessUniforms: Sendable {
    public var invProjMatrix: simd_float4x4
    /// x = ssaoIntensity, y = ssaoRadius, z = bloomThreshold, w = bloomIntensity
    public var params0: SIMD4<Float>
    /// x = vignetteIntensity, y = exposureLinear, z = blurDirectionX, w = blurDirectionY
    public var params1: SIMD4<Float>
    public var width: UInt32
    public var height: UInt32
    /// bit0 = ssaoEnabled, bit1 = bloomEnabled, bit2 = fxaaEnabled, bit3 = isOrtho, bit4 = fewer samples
    public var flags: UInt32
    public var pad0: UInt32

    public static let flagSSAO: UInt32 = 1 << 0
    public static let flagBloom: UInt32 = 1 << 1
    public static let flagFXAA: UInt32 = 1 << 2
    public static let flagOrtho: UInt32 = 1 << 3
    /// Half as many samples for darkened corners.
    public static let flagFewer: UInt32 = 1 << 4

    public init(
        invProjMatrix: simd_float4x4 = matrix_identity_float4x4,
        ssaoIntensity: Float = 0.65,
        ssaoRadius: Float = 0.45,
        bloomThreshold: Float = 1.0,
        bloomIntensity: Float = 0.28,
        vignetteIntensity: Float = 0.0,
        exposureLinear: Float = 1.0,
        blurDir: SIMD2<Float> = SIMD2<Float>(1, 0),
        width: UInt32 = 1,
        height: UInt32 = 1,
        flags: UInt32 = 0
    ) {
        self.invProjMatrix = invProjMatrix
        self.params0 = SIMD4<Float>(ssaoIntensity, ssaoRadius, bloomThreshold, bloomIntensity)
        self.params1 = SIMD4<Float>(vignetteIntensity, exposureLinear, blurDir.x, blurDir.y)
        self.width = width
        self.height = height
        self.flags = flags
        self.pad0 = 0
    }
}

/// Linear HDR -> sRGB resolve pass uniforms (16 bytes).
public struct ResolveUniforms: Sendable {
    public var exposureLinear: Float
    public var sampleWeight: Float
    /// bit0 = transparentBackground, bit1 = applyToneMap, bit2 = encodeSRGB.
    public var flags: UInt32
    public var pad0: UInt32

    public static let flagTransparentBackground: UInt32 = 1 << 0
    public static let flagApplyToneMap: UInt32 = 1 << 1
    public static let flagEncodeSRGB: UInt32 = 1 << 2
    /// In `pad0`, above the film grain: a map of the brightest pixels is bound.
    static let hasBrightTiles: UInt32 = 1 << 8
    /// For finished pictures, see FineDither.
    static let fineDither: UInt32 = 1 << 9

    public init(exposureLinear: Float = 1.0, sampleWeight: Float = 1.0, flags: UInt32 = 0, pad0: UInt32 = 0) {
        self.exposureLinear = exposureLinear
        self.sampleWeight = sampleWeight
        self.flags = flags
        self.pad0 = pad0
    }
}

/// Vertex structure for lines, grids, gizmos, icons, and edit-mode vertex points (32 bytes).
public struct OverlayVertex: Sendable {
    /// xyz = camera-relative position, w = point size (for point primitives).
    public var position: SIMD4<Float>
    public var color: SIMD4<Float>

    public init(position: SIMD3<Float>, color: SIMD4<Float>, pointSize: Float = 6.0) {
        self.position = SIMD4<Float>(position, pointSize)
        self.color = color
    }
}

extension MaterialResource {
    /// RGB is the grazing endpoint. The fourth component enables the blend.
    var liveEdgeTint: SIMD4<Float> {
        guard let finish = shaderGraph?.edgeFinish else { return .zero }
        let c = finish.tint
        return simd_clamp(SIMD4(Float(c.x), Float(c.y), Float(c.z), 1), .zero, .one)
    }
}
