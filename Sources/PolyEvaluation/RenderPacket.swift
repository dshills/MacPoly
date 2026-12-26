import Foundation
import simd
import PolyCore

// MARK: - Evaluation Statistics (ARCH-03)

/// Telemetry counters for a single scene evaluation and current cache residency.
public struct EvaluationStats: Sendable, Equatable {
    /// Optional authored transaction metadata. These fields never determine cache validity.
    public var changeDomains: Set<ChangeDomain> = []
    public var changedObjects = 0
    public var changedVertexSpan = 0
    public var transformEvaluations = 0
    public var deformationEvaluations = 0
    public var reusedModifierStages = 0
    public var deformationCacheHits = 0
    public var transformCacheHits = 0
    public var scheduledBranches = 0
    public var queueWaitMilliseconds = 0.0
    public var placementCount = 0
    public var placementBytes = 0
    public var prototypeBytes = 0
    public var allocatedMeshBytes = 0
    public var allocatedDisplayBytes = 0
    public var replayDifferences: [String] = []
    public var meshEvaluations: Int
    public var meshCacheHits: Int
    public var displayTriangulations: Int
    public var displayCacheHits: Int
    public var lastEvaluationMilliseconds: Double
    public var visibleTriangleCount: Int
    public var cachedMeshCount: Int
    public var estimatedCacheBytes: Int

    public init(
        meshEvaluations: Int = 0,
        meshCacheHits: Int = 0,
        displayTriangulations: Int = 0,
        displayCacheHits: Int = 0,
        lastEvaluationMilliseconds: Double = 0.0,
        visibleTriangleCount: Int = 0,
        cachedMeshCount: Int = 0,
        estimatedCacheBytes: Int = 0
    ) {
        self.meshEvaluations = meshEvaluations
        self.meshCacheHits = meshCacheHits
        self.displayTriangulations = displayTriangulations
        self.displayCacheHits = displayCacheHits
        self.lastEvaluationMilliseconds = lastEvaluationMilliseconds
        self.visibleTriangleCount = visibleTriangleCount
        self.cachedMeshCount = cachedMeshCount
        self.estimatedCacheBytes = estimatedCacheBytes
    }
}

// MARK: - Camera Override & Evaluated Camera (SURF-03 / SCN-01)

/// Independent editor viewport camera parameters that do not mutate authored scene cameras (`SURF-03`).
public struct CameraOverride: Sendable, Equatable {
    public var position: SIMD3<Double>
    public var viewMatrix: simd_double4x4
    public var projection: CameraProjection
    public var near: Double
    public var far: Double
    public var aspectRatio: Double
    public var showSafeFrame: Bool
    public var name: String

    public init(
        position: SIMD3<Double>,
        viewMatrix: simd_double4x4,
        projection: CameraProjection = .perspective(focalLengthMM: 36.0),
        near: Double = 0.05,
        far: Double = 1000.0,
        aspectRatio: Double = 16.0 / 9.0,
        showSafeFrame: Bool = false,
        name: String = "Editor Camera"
    ) {
        self.position = position
        self.viewMatrix = viewMatrix
        self.projection = projection
        self.near = near
        self.far = far
        self.aspectRatio = max(aspectRatio, 1e-6)
        self.showSafeFrame = showSafeFrame
        self.name = name
    }

    public static func lookAt(
        eye: SIMD3<Double>,
        target: SIMD3<Double>,
        up: SIMD3<Double> = SIMD3<Double>(0, 1, 0),
        projection: CameraProjection = .perspective(focalLengthMM: 36.0),
        near: Double = 0.05,
        far: Double = 1000.0,
        aspectRatio: Double = 16.0 / 9.0,
        showSafeFrame: Bool = false,
        name: String = "Editor Camera"
    ) -> CameraOverride {
        CameraOverride(
            position: eye,
            viewMatrix: CameraMath.lookAt(eye: eye, target: target, up: up),
            projection: projection,
            near: near,
            far: far,
            aspectRatio: aspectRatio,
            showSafeFrame: showSafeFrame,
            name: name
        )
    }
}

/// Immutable evaluated camera matrices and optics for viewport and offscreen rendering.
public struct EvaluatedCamera: Sendable, Equatable {
    public let objectID: ObjectID?
    public let name: String
    public let position: SIMD3<Double>
    public let forward: SIMD3<Double>
    public let up: SIMD3<Double>
    public let viewMatrix: simd_double4x4
    public let projMatrix: simd_double4x4
    public let viewProjMatrix: simd_double4x4
    /// Camera-relative Float32 view matrix (`V * T(+cameraPositionWorld)`), pairing with `RenderInstance.cameraRelativeModelMatrix`.
    public let cameraRelativeViewMatrix: simd_float4x4
    public let projMatrixFloat: simd_float4x4
    public let cameraRelativeViewProjMatrix: simd_float4x4
    public let projection: CameraProjection
    public let focalLengthMM: Double?
    public let orthoWidth: Double?
    /// Sensor, shift and focus at this frame. Focus distance already follows the focus object.
    public let optics: CameraOptics
    public let near: Double
    public let far: Double
    public let aspectRatio: Double
    public let showSafeFrame: Bool

    public init(
        objectID: ObjectID?,
        name: String,
        position: SIMD3<Double>,
        forward: SIMD3<Double>,
        up: SIMD3<Double>,
        viewMatrix: simd_double4x4,
        projMatrix: simd_double4x4,
        projection: CameraProjection,
        near: Double,
        far: Double,
        aspectRatio: Double,
        showSafeFrame: Bool,
        optics: CameraOptics = .standard
    ) {
        self.optics = optics
        self.objectID = objectID
        self.name = name
        self.position = position
        self.forward = forward
        self.up = up
        self.viewMatrix = viewMatrix
        self.projMatrix = projMatrix
        self.viewProjMatrix = projMatrix * viewMatrix

        var shiftToWorld = matrix_identity_double4x4
        shiftToWorld.columns.3 = SIMD4<Double>(position.x, position.y, position.z, 1.0)
        let crViewDouble = viewMatrix * shiftToWorld
        let crView = RenderMathHelpers.toFloat4x4(crViewDouble)
        let projF = RenderMathHelpers.toFloat4x4(projMatrix)

        self.cameraRelativeViewMatrix = crView
        self.projMatrixFloat = projF
        self.cameraRelativeViewProjMatrix = projF * crView

        self.projection = projection
        switch projection {
        case .perspective(let fl):
            self.focalLengthMM = fl
            self.orthoWidth = nil
        case .orthographic(let w):
            self.focalLengthMM = nil
            self.orthoWidth = w
        }
        self.near = near
        self.far = far
        self.aspectRatio = aspectRatio
        self.showSafeFrame = showSafeFrame
    }
}

// MARK: - Evaluated Light (SURF-03)

/// Immutable evaluated scene light in world and camera-relative coordinates.
public struct EvaluatedLight: Sendable, Equatable {
    public let objectID: ObjectID
    public let name: String
    public let kind: LightKind
    public let worldPosition: SIMD3<Double>
    public internal(set) var cameraRelativePosition: SIMD3<Float>
    public let worldDirection: SIMD3<Double>
    public let worldRight: SIMD3<Double>
    public let worldUp: SIMD3<Double>
    public let linearColor: SIMD3<Double>
    /// Intensity in lux (directional) or candela (point/spot/area), including animated intensity tracks.
    public let intensity: Double
    public let range: Double?
    public let innerCosine: Double
    public let outerCosine: Double
    public let areaWidth: Double
    public let areaHeight: Double
    public let castsShadows: Bool
    public let viewportVisible: Bool
    public let renderVisible: Bool
    /// The color and intensity above already include its temperature and exposure.
    public let shaping: LightShaping

    public init(
        objectID: ObjectID,
        name: String,
        kind: LightKind,
        worldPosition: SIMD3<Double>,
        cameraRelativePosition: SIMD3<Float>,
        worldDirection: SIMD3<Double>,
        worldRight: SIMD3<Double> = SIMD3<Double>(1, 0, 0),
        worldUp: SIMD3<Double> = SIMD3<Double>(0, 1, 0),
        linearColor: SIMD3<Double>,
        intensity: Double,
        range: Double?,
        innerCosine: Double,
        outerCosine: Double,
        areaWidth: Double = 0.0,
        areaHeight: Double = 0.0,
        castsShadows: Bool,
        viewportVisible: Bool,
        renderVisible: Bool,
        shaping: LightShaping = .standard
    ) {
        self.shaping = shaping
        self.objectID = objectID
        self.name = name
        self.kind = kind
        self.worldPosition = worldPosition
        self.cameraRelativePosition = cameraRelativePosition
        self.worldDirection = worldDirection
        self.worldRight = worldRight
        self.worldUp = worldUp
        self.linearColor = linearColor
        self.intensity = intensity
        self.range = range
        self.innerCosine = innerCosine
        self.outerCosine = outerCosine
        self.areaWidth = areaWidth
        self.areaHeight = areaHeight
        self.castsShadows = castsShadows
        self.viewportVisible = viewportVisible
        self.renderVisible = renderVisible
    }
}

// MARK: - Evaluated Render Mesh & Instance

/// Shared evaluated geometry and triangulated display buffers keyed by `contentKey`.
/// Linked instances sharing identical base geometry and enabled modifier settings reference one `EvaluatedRenderMesh`.
public struct EvaluatedRenderMesh: Sendable {
    public let contentKey: String
    /// Opaque, in-memory cache address. Never persist this value. Direct skins
    /// and deterministic replica stacks can defer the full mesh digest.
    public let renderCacheKey: String
    static let positionNamespace = "positions-v1:"
    static let stackNamespace = "replicas-v1:"
    public var evaluatedMeshHash: String {
        if renderCacheKey.hasPrefix(Self.positionNamespace) || renderCacheKey.hasPrefix(Self.stackNamespace)
            || renderCacheKey.hasPrefix(MeshHandle.liveNamespace) {
            return meshHandle.contentHashHex
        }
        return renderCacheKey
    }

    /// Preserve the established frame digest on disk, even when the live
    /// packet references its mesh by a transient position or mesh key.
    public var canonicalContentKey: String {
        guard renderCacheKey.hasPrefix(Self.positionNamespace) || renderCacheKey.hasPrefix(MeshHandle.liveNamespace) else { return contentKey }
        return contentKey.replacingOccurrences(of: renderCacheKey, with: evaluatedMeshHash)
    }
    public let meshHandle: MeshHandle
    public let displayMesh: DisplayMeshHandle
    /// The mesh before shape keys, bones or recorded motion moved it, when nothing else changed it. What does not depend on the pose can
    /// be worked out once on this one.
    public internal(set) var rest: MeshHandle?
    public let localBounds: BoundingBox3d
    public let triangleCount: Int
    public let vertexCount: Int
    public let isReadOnlyPreview: Bool

    public init(
        contentKey: String,
        evaluatedMeshHash: String,
        meshHandle: MeshHandle,
        displayMesh: DisplayMeshHandle,
        localBounds: BoundingBox3d,
        triangleCount: Int,
        vertexCount: Int,
        isReadOnlyPreview: Bool
    ) {
        self.contentKey = contentKey
        self.renderCacheKey = evaluatedMeshHash
        self.meshHandle = meshHandle
        self.displayMesh = displayMesh
        self.localBounds = localBounds
        self.triangleCount = triangleCount
        self.vertexCount = vertexCount
        self.isReadOnlyPreview = isReadOnlyPreview
    }
}

/// Drawable and exportable mesh instance referencing a shared entry in `RenderPacket.meshes`.
public struct RenderInstance: Sendable, Equatable {
    public let objectID: ObjectID
    /// Compact 1-based per-packet pick identifier (`0` reserved for background).
    public let pickID: UInt32
    public let name: String
    public let contentKey: String
    public let worldMatrix: simd_double4x4
    /// Camera-relative Float32 model matrix (`T(-cameraPositionWorld) * worldMatrix`) per `SCN-01`.
    public internal(set) var cameraRelativeModelMatrix: simd_float4x4
    /// Inverse-transpose upper-left 3x3 normal matrix (`SCN-01`).
    public let normalMatrix: simd_float3x3
    /// True when the world transform has negative determinant (reflected winding).
    public let hasNegativeScale: Bool
    public let worldBounds: BoundingBox3d
    public let materialSlots: [MaterialID?]
    public let viewportVisible: Bool
    public let renderVisible: Bool
    public let locked: Bool
    public let isSelected: Bool
    public let isActive: Bool
    public let hasInvalidModifier: Bool
    public let firstFailingModifierID: ModifierID?
    public let usedReducedViewportLevel: Bool
    /// Content key in `RenderPacket.meshes` for the base edit cage overlay, if applicable.
    public let editCageContentKey: String?
    /// How many faces in a row of the mesh on screen come from each face of the cage, or 1 when they do not correspond.
    public internal(set) var facesPerCageFace = 1

    public init(
        objectID: ObjectID,
        pickID: UInt32,
        name: String,
        contentKey: String,
        worldMatrix: simd_double4x4,
        cameraRelativeModelMatrix: simd_float4x4,
        normalMatrix: simd_float3x3,
        hasNegativeScale: Bool,
        worldBounds: BoundingBox3d,
        materialSlots: [MaterialID?],
        viewportVisible: Bool,
        renderVisible: Bool,
        locked: Bool,
        isSelected: Bool,
        isActive: Bool,
        hasInvalidModifier: Bool,
        firstFailingModifierID: ModifierID?,
        usedReducedViewportLevel: Bool,
        editCageContentKey: String?
    ) {
        self.objectID = objectID
        self.pickID = pickID
        self.name = name
        self.contentKey = contentKey
        self.worldMatrix = worldMatrix
        self.cameraRelativeModelMatrix = cameraRelativeModelMatrix
        self.normalMatrix = normalMatrix
        self.hasNegativeScale = hasNegativeScale
        self.worldBounds = worldBounds
        self.materialSlots = materialSlots
        self.viewportVisible = viewportVisible
        self.renderVisible = renderVisible
        self.locked = locked
        self.isSelected = isSelected
        self.isActive = isActive
        self.hasInvalidModifier = hasInvalidModifier
        self.firstFailingModifierID = firstFailingModifierID
        self.usedReducedViewportLevel = usedReducedViewportLevel
        self.editCageContentKey = editCageContentKey
    }
}

// MARK: - Evaluated Skeletons & Bone Segments (V1.5 / Track A)

public struct EvaluatedBoneSegment: Sendable, Hashable {
    public let jointID: JointID
    public let name: String
    public let headWorld: SIMD3<Double>
    public let tailWorld: SIMD3<Double>
    public let isEndEffector: Bool

    public init(
        jointID: JointID,
        name: String,
        headWorld: SIMD3<Double>,
        tailWorld: SIMD3<Double>,
        isEndEffector: Bool
    ) {
        self.jointID = jointID
        self.name = name
        self.headWorld = headWorld
        self.tailWorld = tailWorld
        self.isEndEffector = isEndEffector
    }
}

public struct EvaluatedSkeleton: Sendable, Hashable {
    public let id: SkeletonID
    public let name: String
    public let bones: [EvaluatedBoneSegment]
    public let jointWorldMatrices: [JointID: simd_double4x4]
    /// Failed solves contain no bones or matrices.
    public let failure: DiagnosticItem?
    internal let jointInverseBindMatrices: [JointID: simd_double4x4]
    /// From the armature's own space to the world, where they differ. The bind matrices above already lead there from the world.
    internal let place: simd_double4x4?
    /// The object that takes the armature along, also while it stands where it took it.
    internal let carrier: RigCarrier?
    /// Goals and bone constraints that were left out because their object was deleted.
    internal let missing: [DiagnosticItem]

    public init(
        id: SkeletonID,
        name: String,
        bones: [EvaluatedBoneSegment],
        jointWorldMatrices: [JointID: simd_double4x4]
    ) {
        self.id = id
        self.name = name
        self.bones = bones
        self.jointWorldMatrices = jointWorldMatrices
        self.jointInverseBindMatrices = [:]
        self.place = nil
        self.carrier = nil
        self.missing = []
        self.failure = nil
    }

    internal init(
        id: SkeletonID,
        name: String,
        bones: [EvaluatedBoneSegment],
        jointWorldMatrices: [JointID: simd_double4x4],
        jointInverseBindMatrices: [JointID: simd_double4x4],
        place: simd_double4x4? = nil,
        carrier: RigCarrier? = nil,
        failure: DiagnosticItem? = nil,
        missing: [DiagnosticItem] = []
    ) {
        self.id = id
        self.name = name
        self.bones = bones
        self.jointWorldMatrices = jointWorldMatrices
        self.jointInverseBindMatrices = jointInverseBindMatrices
        self.place = place
        self.carrier = carrier
        self.failure = failure
        self.missing = missing
    }

    public static func == (lhs: EvaluatedSkeleton, rhs: EvaluatedSkeleton) -> Bool {
        lhs.id == rhs.id &&
        lhs.name == rhs.name &&
        lhs.bones == rhs.bones &&
        lhs.failure == rhs.failure &&
        lhs.jointWorldMatrices == rhs.jointWorldMatrices &&
        lhs.place == rhs.place
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(name)
        hasher.combine(bones)
        hasher.combine(failure)
        hasher.combine(jointWorldMatrices.count)
        for jid in jointWorldMatrices.keys.sorted() {
            hasher.combine(jid)
            if let m = jointWorldMatrices[jid] {
                hasher.combine(m.columns.0)
                hasher.combine(m.columns.1)
                hasher.combine(m.columns.2)
                hasher.combine(m.columns.3)
            }
        }
    }
}

// MARK: - Immutable Render Packet (ARCH-02 / REND-01 / IO-01)

/// Immutable, thread-safe scene evaluation snapshot consumed identically by `PolyMetal` and `PolyExchange`.
public struct RenderPacket: Sendable {
    /// In-process identity. Serials can repeat across evaluators and undo branches.
    public let packetIdentity = UUID()
    /// Shared only by camera reprojections of this exact immutable scene.
    /// Screen-space resources and picks must still use packetIdentity.
    public internal(set) var sceneIdentity: UUID
    /// True while a nearby frame of some particles stands in for this one. `ParticleStore.didChange` tells when to evaluate again.
    public internal(set) var awaitsParticles = false
    public let documentID: DocumentID
    public let documentRevision: UInt64
    public let packetSerial: UInt64
    public let evaluatedTick: Int64
    public let clipID: ClipID?
    public let quality: EvaluationQuality
    public let cameraPositionWorld: SIMD3<Double>
    public let activeCamera: EvaluatedCamera
    public let lights: [EvaluatedLight]
    public let shaderAOVs: [ShaderAOV]
    public let filmColor: FilmColorConfiguration?
    public let calibratedLighting: Bool
    public let realisticSurfaces: Bool
    public let environment: EnvironmentSettings
    public let meshes: [String: EvaluatedRenderMesh]
    public let instances: [RenderInstance]
    /// Contiguous, nonoverlapping pick ranges in ascending emission order.
    public internal(set) var instanceBatches: [RenderInstanceBatch]
    public let realizedSources: [ObjectID: [RealizedGeometry.Source]]
    public let pickIDToObjectID: [UInt32: ObjectID]
    public let materials: [MaterialID: MaterialResource]
    public let images: [ImageID: ImageResource]
    public let sceneBounds: BoundingBox3d
    public let hasBlockingErrors: Bool
    public let diagnostics: [DiagnosticItem]
    public internal(set) var stats: EvaluationStats
    /// All objects after constraint evaluation, including non-renderable parents and targets.
    public let worldMatrices: [ObjectID: simd_double4x4]
    /// Sampled animation channels before world constraints and IK, for authoring.
    public let evaluatedPose: EvaluatedPose
    public let skeletons: [EvaluatedSkeleton]
    /// Smoke, fire and fog of the scene, in outliner order. Empty in most scenes.
    public let volumes: [EvaluatedVolume]

    public init(
        documentID: DocumentID,
        documentRevision: UInt64,
        packetSerial: UInt64,
        evaluatedTick: Int64,
        clipID: ClipID?,
        quality: EvaluationQuality,
        cameraPositionWorld: SIMD3<Double>,
        activeCamera: EvaluatedCamera,
        lights: [EvaluatedLight],
        environment: EnvironmentSettings,
        shaderAOVs: [ShaderAOV] = [],
        filmColor: FilmColorConfiguration? = nil,
        calibratedLighting: Bool = false,
        realisticSurfaces: Bool = false,
        meshes: [String: EvaluatedRenderMesh],
        instances: [RenderInstance],
        pickIDToObjectID: [UInt32: ObjectID],
        materials: [MaterialID: MaterialResource],
        images: [ImageID: ImageResource],
        sceneBounds: BoundingBox3d,
        hasBlockingErrors: Bool,
        diagnostics: [DiagnosticItem],
        stats: EvaluationStats,
        evaluatedPose: EvaluatedPose,
        worldMatrices: [ObjectID: simd_double4x4] = [:],
        skeletons: [EvaluatedSkeleton] = [],
        instanceBatches: [RenderInstanceBatch] = [],
        realizedSources: [ObjectID: [RealizedGeometry.Source]] = [:],
        volumes: [EvaluatedVolume] = []
    ) {
        self.volumes = volumes
        self.sceneIdentity = packetIdentity
        self.documentID = documentID
        self.documentRevision = documentRevision
        self.packetSerial = packetSerial
        self.evaluatedTick = evaluatedTick
        self.clipID = clipID
        self.quality = quality
        self.cameraPositionWorld = cameraPositionWorld
        self.activeCamera = activeCamera
        self.lights = lights
        self.environment = environment
        self.calibratedLighting = calibratedLighting
        self.realisticSurfaces = realisticSurfaces
        self.shaderAOVs = shaderAOVs
        self.filmColor = filmColor
        self.meshes = meshes
        self.instances = instances
        self.pickIDToObjectID = pickIDToObjectID
        self.materials = materials
        self.images = images
        self.sceneBounds = sceneBounds
        self.hasBlockingErrors = hasBlockingErrors
        self.diagnostics = diagnostics
        self.stats = stats
        self.evaluatedPose = evaluatedPose
        self.worldMatrices = worldMatrices
        self.skeletons = skeletons
        self.instanceBatches = instanceBatches
        self.realizedSources = realizedSources
    }

    public func objectID(forPickID pickID: UInt32) -> ObjectID? {
        pickIDToObjectID[pickID] ?? batch(forPickID: pickID)?.prototype.objectID
    }

    public func batch(forPickID id: UInt32) -> RenderInstanceBatch? {
        var low = 0, high = instanceBatches.count
        while low < high {
            let mid = low + (high - low) / 2
            let batch = instanceBatches[mid]
            guard let first = batch.placements.first else { return nil }
            if id < first.pickID { high = mid }
            else if Int(id - first.pickID) >= batch.placements.count { low = mid + 1 }
            else { return batch }
        }
        return nil
    }

    public func placement(forPickID id: UInt32) -> RenderPlacement? {
        guard let batch = batch(forPickID: id), let first = batch.placements.first else { return nil }
        return batch.placements[Int(id - first.pickID)]
    }

    /// Convenience frustum culling query using the packet's active camera view-projection matrix.
    public func frustumCulledInstances(forRender: Bool = false) -> [RenderInstance] {
        SceneEvaluator.frustumCulledInstances(
            in: self,
            viewProj: activeCamera.viewProjMatrix,
            forRender: forRender
        )
    }
}

// MARK: - Internal Precision Helpers

internal enum RenderMathHelpers {
    static func toFloat4x4(_ m: simd_double4x4) -> simd_float4x4 {
        simd_float4x4(columns: (
            SIMD4<Float>(Float(m.columns.0.x), Float(m.columns.0.y), Float(m.columns.0.z), Float(m.columns.0.w)),
            SIMD4<Float>(Float(m.columns.1.x), Float(m.columns.1.y), Float(m.columns.1.z), Float(m.columns.1.w)),
            SIMD4<Float>(Float(m.columns.2.x), Float(m.columns.2.y), Float(m.columns.2.z), Float(m.columns.2.w)),
            SIMD4<Float>(Float(m.columns.3.x), Float(m.columns.3.y), Float(m.columns.3.z), Float(m.columns.3.w))
        ))
    }

    static func toFloat3x3(_ m: simd_double3x3) -> simd_float3x3 {
        simd_float3x3(columns: (
            SIMD3<Float>(Float(m.columns.0.x), Float(m.columns.0.y), Float(m.columns.0.z)),
            SIMD3<Float>(Float(m.columns.1.x), Float(m.columns.1.y), Float(m.columns.1.z)),
            SIMD3<Float>(Float(m.columns.2.x), Float(m.columns.2.y), Float(m.columns.2.z))
        ))
    }

    static func cameraRelativeModelMatrix(
        worldMatrix: simd_double4x4,
        cameraPositionWorld: SIMD3<Double>
    ) -> simd_float4x4 {
        let tx = worldMatrix.columns.3.x - cameraPositionWorld.x
        let ty = worldMatrix.columns.3.y - cameraPositionWorld.y
        let tz = worldMatrix.columns.3.z - cameraPositionWorld.z
        return simd_float4x4(columns: (
            SIMD4<Float>(Float(worldMatrix.columns.0.x), Float(worldMatrix.columns.0.y), Float(worldMatrix.columns.0.z), 0.0),
            SIMD4<Float>(Float(worldMatrix.columns.1.x), Float(worldMatrix.columns.1.y), Float(worldMatrix.columns.1.z), 0.0),
            SIMD4<Float>(Float(worldMatrix.columns.2.x), Float(worldMatrix.columns.2.y), Float(worldMatrix.columns.2.z), 0.0),
            SIMD4<Float>(Float(tx), Float(ty), Float(tz), 1.0)
        ))
    }

    static func normalMatrix(worldMatrix: simd_double4x4) -> simd_float3x3 {
        let upper = worldMatrix.upperLeft3x3
        let det = simd_determinant(upper)
        guard det.isFinite && abs(det) > 1e-18 else {
            return matrix_identity_float3x3
        }
        let invT = upper.inverse.transpose
        let f = toFloat3x3(invT)
        let finite = f.columns.0.x.isFinite && f.columns.0.y.isFinite && f.columns.0.z.isFinite
            && f.columns.1.x.isFinite && f.columns.1.y.isFinite && f.columns.1.z.isFinite
            && f.columns.2.x.isFinite && f.columns.2.y.isFinite && f.columns.2.z.isFinite
        return finite ? f : matrix_identity_float3x3
    }
}
