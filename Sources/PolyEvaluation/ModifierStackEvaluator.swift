import Foundation
import CryptoKit
import simd
import PolyCore
import PolyGeometry

// MARK: - Evaluation Quality (GEO-03)

/// Viewport modes preserve the edit cage. Offline rendering and file export use `.full`.
public enum EvaluationQuality: String, CaseIterable, Codable, Sendable, Hashable {
    case viewport
    case interactive
    case viewportFull
    case full

    var usesViewportLimits: Bool { self == .viewport || self == .interactive }

    /// Render jobs keep keys of full quality on disk, so those stay on the established fingerprint.
    func key(of mesh: MeshHandle) -> String { self == .full ? mesh.contentHashHex : mesh.liveKey }

    func subdivisionLevel(_ levels: Int, viewport: Int?) -> Int {
        guard usesViewportLimits else { return levels }
        let authored = min(levels, viewport ?? levels)
        return self == .interactive && authored > 0 ? authored - 1 : authored
    }
}

// MARK: - Evaluated Stack Result

/// Outcome of evaluating an object's modifier stack against its base mesh.
public struct EvaluatedStackResult: Sendable {
    /// Evaluated geometry, or the last valid prefix / base cage if a stage failed.
    public let mesh: MeshHandle
    /// Unmodified base cage mesh.
    public let baseCage: MeshHandle
    public internal(set) var instanceSets: [GeometryInstanceSet] = []
    public internal(set) var realizedSources: [RealizedGeometry.Source] = []
    /// Set when a graph brought in faces that use other objects' materials.
    /// Starts with the object's own slots.
    public internal(set) var materialSlots: [MaterialID?]?
    /// Areas that later stages still need, in the vertex order of `mesh`. Only prefixes keep them.
    var reachFields = ReachFields()
    var residentBytes: Int {
        instanceSets.reduce(mesh.estimatedMemoryBytes) { $0 + $1.placementBytes + $1.prototype.estimatedMemoryBytes }
    }
    /// False if any enabled modifier failed; final outputs depending on this mesh must be blocked.
    public let isValid: Bool
    /// ID of the first enabled modifier that failed, if any.
    public let firstFailingModifierID: ModifierID?
    /// Index among enabled modifiers where failure occurred (used internally for per-instance remapping).
    internal let failingEnabledStageIndex: Int?
    /// Actionable diagnostics keyed by the failing or warning modifier's ID.
    public let stageDiagnostics: [ModifierID: DiagnosticItem]
    /// Ordered diagnostics emitted across all evaluated stages.
    public let allDiagnostics: [DiagnosticItem]
    /// True when preview quality reduced a subdivision modifier below its full `levels` setting.
    public let usedViewportReducedLevel: Bool
    /// Derived triangle count of `mesh`.
    public let triangleCount: Int
    /// Content-addressed key combining base mesh identity, enabled modifier settings, quality, and evaluator version.
    public let contentKey: String

    public init(
        mesh: MeshHandle,
        baseCage: MeshHandle,
        isValid: Bool,
        firstFailingModifierID: ModifierID? = nil,
        failingEnabledStageIndex: Int? = nil,
        stageDiagnostics: [ModifierID: DiagnosticItem] = [:],
        allDiagnostics: [DiagnosticItem] = [],
        usedViewportReducedLevel: Bool = false,
        triangleCount: Int,
        contentKey: String
    ) {
        self.mesh = mesh
        self.baseCage = baseCage
        self.isValid = isValid
        self.firstFailingModifierID = firstFailingModifierID
        self.failingEnabledStageIndex = failingEnabledStageIndex
        self.stageDiagnostics = stageDiagnostics
        self.allDiagnostics = allDiagnostics
        self.usedViewportReducedLevel = usedViewportReducedLevel
        self.triangleCount = triangleCount
        self.contentKey = contentKey
    }

    /// The same result with one more remark and its own cache address.
    internal func noting(_ note: DiagnosticItem, contentKey: String) -> EvaluatedStackResult {
        EvaluatedStackResult(mesh: mesh, baseCage: baseCage, isValid: isValid, firstFailingModifierID: firstFailingModifierID,
                             failingEnabledStageIndex: failingEnabledStageIndex, stageDiagnostics: stageDiagnostics,
                             allDiagnostics: [note] + allDiagnostics, usedViewportReducedLevel: usedViewportReducedLevel,
                             triangleCount: triangleCount, contentKey: contentKey)
    }

    /// Remaps modifier-ID-specific failure metadata onto another object sharing the same cached stack content key.
    internal func remapped(for modifiers: [ModifierSpec]) -> EvaluatedStackResult {
        guard let failIdx = failingEnabledStageIndex else { return self }
        let enabled = modifiers.filter(\.enabled)
        guard failIdx < enabled.count else { return self }
        let targetMod = enabled[failIdx]
        if targetMod.id == firstFailingModifierID {
            return self
        }
        var remappedStageDiags: [ModifierID: DiagnosticItem] = [:]
        if let oldID = firstFailingModifierID, let existing = stageDiagnostics[oldID] {
            let updated = DiagnosticItem(
                code: existing.code,
                severity: existing.severity,
                message: existing.message,
                targetEntity: targetMod.id.uuidString,
                suggestedAction: existing.suggestedAction,
                rawDetails: existing.rawDetails
            )
            remappedStageDiags[targetMod.id] = updated
            let remappedAll = allDiagnostics.map { diag in
                diag.targetEntity == oldID.uuidString ? updated : diag
            }
            return EvaluatedStackResult(
                mesh: mesh,
                baseCage: baseCage,
                isValid: isValid,
                firstFailingModifierID: targetMod.id,
                failingEnabledStageIndex: failIdx,
                stageDiagnostics: remappedStageDiags,
                allDiagnostics: remappedAll,
                usedViewportReducedLevel: usedViewportReducedLevel,
                triangleCount: triangleCount,
                contentKey: contentKey
            )
        }
        return self
    }
}

/// Output of "Apply Through Here" (`GEO-03`): unique evaluated prefix mesh plus remaining suffix stack.
public struct ApplyThroughResult: Sendable {
    public let mesh: MeshHandle
    public let remainingModifiers: [ModifierSpec]
    public let appliedModifierIDs: [ModifierID]
    public let diagnostics: [DiagnosticItem]

    public init(
        mesh: MeshHandle,
        remainingModifiers: [ModifierSpec],
        appliedModifierIDs: [ModifierID],
        diagnostics: [DiagnosticItem]
    ) {
        self.mesh = mesh
        self.remainingModifiers = remainingModifiers
        self.appliedModifierIDs = appliedModifierIDs
        self.diagnostics = diagnostics
    }
}

// MARK: - Modifier Scene Context (V9.0 Live Cross-Object Modifiers e.g. Boolean)

public struct ModifierTargetMeshInfo: Sendable {
    public let mesh: MeshHandle
    public let worldMatrix: simd_double4x4
    public let meshHash: String
    /// The editable curve behind the mesh, for modifiers that follow it.
    public let curve: CurveSource?

    public init(mesh: MeshHandle, worldMatrix: simd_double4x4, meshHash: String, curve: CurveSource? = nil) {
        self.mesh = mesh
        self.worldMatrix = worldMatrix
        self.meshHash = meshHash
        self.curve = curve
    }
}

public struct ModifierSceneContext: Sendable {
    public let hostWorldMatrix: simd_double4x4
    public let targets: [ObjectID: ModifierTargetMeshInfo]
    public let timeSeconds: Double
    public let materialSlotCount: Int
    public var reach: ModifierReachScene?
    public var shaping: ShapingScene?

    public init(hostWorldMatrix: simd_double4x4, targets: [ObjectID: ModifierTargetMeshInfo], timeSeconds: Double = 0.0,
                materialSlotCount: Int = 0) {
        self.hostWorldMatrix = hostWorldMatrix
        self.targets = targets
        self.timeSeconds = timeSeconds
        self.materialSlotCount = materialSlotCount
    }
}

// MARK: - Modifier Stack Evaluator (GEO-03)

/// Evaluates an ordered local-space modifier stack with preflight growth checks and failure containment.
public struct ModifierStackEvaluator: Sendable {
    public static let defaultMaxTriangles = MeshBudget.triangles
    public static let maxArrayCopies = MeshBudget.arrayCopies
    public static let maxSubdivideLevels = MeshBudget.subdivisionLevels
    public static let evaluatorVersion: String = PolyEvaluationModule.version

    public init() {}

    // MARK: - Content Key Hashing (ARCH-03)

    /// Computes a deterministic content-addressed key for `(baseMeshHash, enabledModifiers, quality, evaluatorVersion)`.
    /// Independent of modifier UUIDs, modifier names, and disabled modifiers so linked instances share cached meshes.
    public static func contentKey(
        baseMesh: MeshHandle,
        modifiers: [ModifierSpec],
        quality: EvaluationQuality,
        sceneContext: ModifierSceneContext? = nil
    ) -> String {
        contentKey(baseMeshHash: quality.key(of: baseMesh), modifiers: modifiers, quality: quality, sceneContext: sceneContext)
    }

    public static func contentKey(
        baseMeshHash: String,
        modifiers: [ModifierSpec],
        quality: EvaluationQuality,
        sceneContext: ModifierSceneContext? = nil
    ) -> String {
        let enabledModifiers = modifiers.filter(\.enabled)
        if enabledModifiers.isEmpty {
            return "base:\(baseMeshHash):v\(evaluatorVersion)"
        }

        var hasher = SHA256()

        func feedTag(_ s: String) {
            hasher.update(data: Data(s.utf8))
            hasher.update(data: Data([0]))
        }

        func feedBool(_ b: Bool) {
            hasher.update(data: Data([b ? 1 : 0]))
        }

        func feedInt64(_ v: Int64) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { hasher.update(bufferPointer: $0) }
        }

        func feedDouble(_ d: Double) {
            let normalized = (d == 0.0) ? 0.0 : d
            var bits = normalized.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { hasher.update(bufferPointer: $0) }
        }

        func feedVec3(_ v: SIMD3<Double>) {
            feedDouble(v.x)
            feedDouble(v.y)
            feedDouble(v.z)
        }

        feedTag("macpoly.stack")
        feedTag(evaluatorVersion)
        feedTag(quality.rawValue)
        feedTag(baseMeshHash)
        feedInt64(Int64(enabledModifiers.count))

        for mod in enabledModifiers {
            if let reach = mod.reach {
                feedTag("reach")
                feedTag(reach.inverted ? "outside" : "inside")
                if reach.source.isMeasured { feedTag(reach.source.signature) } else { feedTag(sceneContext?.reach?.weights[reach.source]?.digest ?? "missing") }
            }
            if mod.kind.shaping != nil || mod.reach?.source.isMeasured == true {
                (sceneContext?.shaping ?? ShapingScene()).feed(mod, seconds: sceneContext?.timeSeconds ?? 0, tag: feedTag, number: feedDouble)
            }
            switch mod.kind {
            case .mirror(let axis, let weldCenter, let weldTolerance, let bisect):
                feedTag("mirror")
                feedTag(axis.rawValue)
                feedBool(weldCenter)
                feedDouble(weldTolerance)
                feedBool(bisect)

            case .array(let count, let offset, let rotationDegrees, let scale, let relative):
                feedTag("array")
                if let relative { feedTag("relative"); feedVec3(relative) }
                feedInt64(Int64(count))
                feedVec3(offset)
                feedVec3(rotationDegrees)
                feedVec3(scale)

            case .bevel(let width, let segments, let filter, let angleDegrees, let shape):
                feedTag("bevel")
                feedDouble(width)
                feedInt64(Int64(segments))
                feedTag(filter.rawValue)
                feedDouble(angleDegrees)
                if shape != .earlier {
                    feedTag("shape")
                    feedBool(shape.points)
                    feedDouble(shape.profile)
                    feedTag(shape.corner.rawValue)
                }

            case .solidify(let thickness, let offset, let createRim):
                feedTag("solidify")
                feedDouble(thickness)
                feedDouble(offset)
                feedBool(createRim)

            case .subdivide(let levels, let viewportLevels, let preserveBoundaries, let pin):
                feedTag("subdivide")
                let effectiveLevels = quality.subdivisionLevel(levels, viewport: viewportLevels)
                feedInt64(Int64(levels))
                feedInt64(Int64(effectiveLevels))
                feedBool(preserveBoundaries)
                feedBool(pin)

            case .simpleDeform(let mode, let axis, let angleDegrees, let factor):
                feedTag("simpleDeform")
                feedTag(mode.rawValue)
                feedTag(axis.rawValue)
                feedDouble(angleDegrees)
                feedDouble(factor)

            case .displace(let strength, let scale, let octaves, let seed):
                feedTag("displace")
                feedDouble(strength)
                feedDouble(scale)
                feedInt64(Int64(octaves))
                feedInt64(Int64(seed))

            case .surface(let op):
                feedTag("surface")
                feedTag(op.contentSignature)
                if case .transfer(let settings) = op, settings.channels.contains(.materialSlot) {
                    feedInt64(Int64(sceneContext?.materialSlotCount ?? 0))
                }
                if let target = op.target, let ctx = sceneContext, let info = ctx.targets[target] {
                    if mod.kind.isCurveModifier { feedTag(curveSignature(info.curve)) } else { feedTag(info.meshHash) }
                    let relative = ctx.hostWorldMatrix.inverse * info.worldMatrix
                    for c in 0..<4 { for r in 0..<4 { feedDouble(relative[c][r]) } }
                }
            case .boolean(let operation, let targetObjectID):
                feedTag("boolean")
                feedTag(operation.schemaName)
                if let tid = targetObjectID {
                    feedTag(tid.uuidString)
                    if let ctx = sceneContext, let info = ctx.targets[tid] {
                        feedTag(info.meshHash)
                        let rel = ctx.hostWorldMatrix.inverse * info.worldMatrix
                        for col in 0..<4 {
                            feedDouble(rel[col].x); feedDouble(rel[col].y); feedDouble(rel[col].z); feedDouble(rel[col].w)
                        }
                    }
                }

            case .remesh(let voxelSize, let maxResolution):
                feedTag("remesh")
                feedDouble(voxelSize)
                feedInt64(Int64(maxResolution))

            case .decimate(let ratio, let preserveBoundaries):
                feedTag("decimate")
                feedDouble(ratio)
                feedBool(preserveBoundaries)

            case .smooth(let factor, let iterations):
                feedTag("smooth")
                feedDouble(factor)
                feedInt64(Int64(iterations))

            case .wireframe(let thickness, let replaceOriginal):
                feedTag("wireframe")
                feedDouble(thickness)
                feedBool(replaceOriginal)

            case .screw(let angleDegrees, let steps, let screwOffset, let axis):
                feedTag("screw")
                feedDouble(angleDegrees)
                feedInt64(Int64(steps))
                feedDouble(screwOffset)
                feedTag(axis.rawValue)

            case .hairStrands(let count, let length, let rootR, let segs, let grav, let curl, let seed, let keep):
                feedTag("hairStrands")
                feedInt64(Int64(count)); feedDouble(length); feedDouble(rootR); feedInt64(Int64(segs))
                feedDouble(grav); feedDouble(curl); feedInt64(Int64(bitPattern: seed)); feedBool(keep)

            case .particleEmitter(let preset, let count, let speed, let spread, let grav, let pSize, let life, let seed, let keep):
                feedTag("particleEmitter")
                feedTag(preset.rawValue)
                feedInt64(Int64(count)); feedDouble(speed); feedDouble(spread); feedDouble(grav)
                feedDouble(pSize); feedDouble(life); feedInt64(Int64(bitPattern: seed)); feedBool(keep)
                feedDouble(sceneContext?.timeSeconds ?? 0.0)
            }
        }

        let digest = hasher.finalize()
        let hex = digest.hexText
        return "stack:\(hex)"
    }

    // MARK: - Stack Evaluation

    /// Evaluates `modifiers` in order against `baseMesh`.
    /// Preflights every enabled stage before allocation. On failure, returns the last valid prefix (or base cage)
    /// with `isValid == false`, `firstFailingModifierID` set, and actionable diagnostics.
    public static func evaluate(
        baseMesh: MeshHandle,
        modifiers: [ModifierSpec],
        quality: EvaluationQuality = .full,
        maxTriangles: Int = defaultMaxTriangles,
        sceneContext: ModifierSceneContext? = nil,
        resourceBroker: ResourceBroker = .shared,
        priority: ResourcePriority = .foreground,
        documentID: DocumentID? = nil
    ) -> EvaluatedStackResult {
        evaluateStages(baseMesh: baseMesh, modifiers: modifiers, quality: quality, maxTriangles: maxTriangles,
                       sceneContext: sceneContext, resourceBroker: resourceBroker, priority: priority,
                       documentID: documentID, prefixes: nil)
    }

    /// Keys form a chain over the base geometry and enabled operations. Each
    /// link includes its own context, so changing a late operand preserves
    /// earlier links. Prefixes share the evaluator's eviction and lease policy.
    struct PrefixCache {
        let lookup: (String) -> EvaluatedStackResult?
        let store: (String, EvaluatedStackResult) -> Void
        let reused: (Int) -> Void
    }

    /// Whole-mesh replicas preserve connectivity until the smoothing stage.
    /// Bisect, welding and partial influence require ordinary valid faces.
    private static func takesFolds(_ modifier: ModifierSpec) -> Bool {
        guard modifier.reach == nil else { return false }
        switch modifier.kind {
        case .subdivide, .array, .mirror(_, false, _, false): return true
        default: return false
        }
    }

    static func keepsFoldsUntilSubdivision(_ modifiers: [ModifierSpec], quality: EvaluationQuality) -> Bool {
        reachesSubdivision(modifiers, quality: quality, allowCurveArrays: false)
    }

    private static func reachesSubdivision(
        _ modifiers: [ModifierSpec], quality: EvaluationQuality, allowCurveArrays: Bool
    ) -> Bool {
        for modifier in modifiers where modifier.enabled {
            // Rigid curve placements preserve disjoint split pairs. The
            // placement API requires valid faces, so never pass folds to it.
            if allowCurveArrays, modifier.reach == nil, case .surface(.curveArray) = modifier.kind { continue }
            guard takesFolds(modifier) else { return false }
            guard case .subdivide(let levels, let viewport, _, _) = modifier.kind else { continue }
            // Without a level at this quality it passes the mesh on as it is.
            if quality.subdivisionLevel(levels, viewport: viewport) > 0 { return true }
        }
        return false
    }

    static func evaluateStages(
        baseMesh: MeshHandle, modifiers: [ModifierSpec], quality: EvaluationQuality, maxTriangles: Int,
        sceneContext: ModifierSceneContext?, resourceBroker: ResourceBroker, priority: ResourcePriority,
        documentID: DocumentID?, prefixes: PrefixCache?, baseMeshHash: String? = nil
    ) -> EvaluatedStackResult {
        let baseHash = baseMeshHash ?? quality.key(of: baseMesh)
        let key = contentKey(baseMeshHash: baseHash, modifiers: modifiers, quality: quality, sceneContext: sceneContext)
        let triLimit = UInt64(max(1, maxTriangles))

        var currentMesh = baseMesh
        var usedViewportReducedLevel = false
        var stageDiagnostics: [ModifierID: DiagnosticItem] = [:]
        var allDiagnostics: [DiagnosticItem] = []
        var firstFailingModifierID: ModifierID?
        var failingEnabledStageIndex: Int?
        var isValid = true
        var enabledStageIdx = 0

        let enabled = modifiers.filter(\.enabled)
        // Only whole disjoint replicas may precede restoration. A partial
        // modifier's whole-operation callback must keep the editable faces.
        let useSplitHistory = reachesSubdivision(enabled, quality: quality, allowCurveArrays: true)
        func sources(after index: Int) -> Set<ModifierReach.Source> { Set(enabled.dropFirst(index + 1).compactMap(\.reach?.source)) }
        var fields = ReachFields()
        var prefixKeys: [String] = []
        if let prefixes, enabled.count > 1 {
            var link = baseHash
            for stage in enabled.dropLast() {
                link = contentKey(baseMeshHash: link, modifiers: [stage], quality: quality, sceneContext: sceneContext)
                prefixKeys.append(link)
            }
            for index in prefixKeys.indices.reversed() {
                guard let hit = prefixes.lookup(prefixKeys[index]) else { continue }
                // A limited modifier added later needs areas that this result never carried.
                let needed = sources(after: index).filter { sceneContext?.reach?.weights[$0] != nil }
                guard needed.allSatisfy({ hit.reachFields.values[$0] != nil }) else { continue }
                fields = hit.reachFields
                enabledStageIdx = index + 1
                currentMesh = hit.mesh
                usedViewportReducedLevel = hit.usedViewportReducedLevel
                prefixes.reused(enabledStageIdx)
                break
            }
        }
        if enabledStageIdx == 0, sceneContext?.reach != nil {
            fields = (try? ReachFields(sceneContext?.reach, sources: sources(after: -1), on: baseMesh)) ?? fields
        }
        for modifier in enabled.dropFirst(enabledStageIdx) {
            if currentMesh.hasFolds, !Self.takesFolds(modifier) { currentMesh = currentMesh.withoutFolds }
            func run(_ mesh: MeshHandle) -> StageOutcome {
                evaluateSingleStage(
                    mesh: mesh,
                    modifier: modifier,
                    quality: quality,
                    maxTriangles: triLimit,
                    sceneContext: sceneContext,
                    resourceBroker: resourceBroker,
                    priority: priority,
                    documentID: documentID,
                    reach: modifier.reach.map { ($0, fields) },
                    useSplitHistory: useSplitHistory,
                    usedViewportReducedLevel: &usedViewportReducedLevel
                )
            }
            var stageResult = run(currentMesh)
            if case .success(let stageMesh, _) = stageResult {
                do {
                    fields = try fields.following(modifier.kind, from: currentMesh, to: stageMesh, keeping: sources(after: enabledStageIdx)) { marked in
                        guard case .success(let mesh, _) = run(marked) else { return nil }
                        return mesh
                    }
                } catch {
                    stageResult = .failure(makeErrorDiagnostic(modifier: modifier, error: .invalidOperation(error.localizedDescription)))
                }
            }

            switch stageResult {
            case .success(let stageMesh, let stageDiagnosticsOutput):
                if currentMesh.hasCustomLayers && !stageMesh.hasCustomLayers {
                    let diag = makeErrorDiagnostic(modifier: modifier, error: .invalidOperation(
                        "This modifier cannot preserve named UV or color layers."))
                    firstFailingModifierID = modifier.id
                    failingEnabledStageIndex = enabledStageIdx
                    stageDiagnostics[modifier.id] = diag
                    allDiagnostics.append(diag)
                    isValid = false
                    break
                }
                currentMesh = stageMesh
                if !stageDiagnosticsOutput.isEmpty {
                    allDiagnostics.append(contentsOf: stageDiagnosticsOutput)
                }
            case .failure(let diag):
                isValid = false
                firstFailingModifierID = modifier.id
                failingEnabledStageIndex = enabledStageIdx
                stageDiagnostics[modifier.id] = diag
                allDiagnostics.append(diag)
                // Stop at the first failing stage; preserve last valid prefix in `currentMesh`.
                break
            }

            if !isValid {
                break
            }
            if enabledStageIdx < prefixKeys.count && allDiagnostics.isEmpty {
                let prefixKey = prefixKeys[enabledStageIdx]
                var prefix = EvaluatedStackResult(
                    mesh: currentMesh, baseCage: baseMesh, isValid: true,
                    usedViewportReducedLevel: usedViewportReducedLevel,
                    triangleCount: derivedTriangleCount(of: currentMesh), contentKey: prefixKey)
                prefix.reachFields = fields
                prefixes?.store(prefixKey, prefix)
            }
            enabledStageIdx += 1
        }

        // Where Subdivide could not run, for example at the triangle limit, the plain body has no reason to keep folded faces.
        if !isValid || enabled.isEmpty { currentMesh = currentMesh.withoutFolds }
        let triangleCount = derivedTriangleCount(of: currentMesh)

        return EvaluatedStackResult(
            mesh: currentMesh,
            baseCage: baseMesh,
            isValid: isValid,
            firstFailingModifierID: firstFailingModifierID,
            failingEnabledStageIndex: failingEnabledStageIndex,
            stageDiagnostics: stageDiagnostics,
            allDiagnostics: allDiagnostics,
            usedViewportReducedLevel: usedViewportReducedLevel,
            triangleCount: triangleCount,
            contentKey: key
        )
    }

    // MARK: - Apply Through Here (GEO-03)

    /// Evaluates the modifier prefix up to and including `modifierID`, returning a unique cloned `MeshHandle`
    /// with a fresh `MeshID` alongside the remaining suffix `[ModifierSpec]`.
    /// Bake against the same solved transforms as the viewport. A pending
    /// preview can still be displaying an older revision or scene placement.
    public static func applyThrough(modifierID: ModifierID, on objectID: ObjectID,
                                    snapshot: DocumentSnapshot, clipID: ClipID?, frame: Int,
                                    maxTriangles: Int = defaultMaxTriangles) throws -> ApplyThroughResult {
        guard let data = snapshot.objects[objectID]?.kind.meshData, let mesh = snapshot.meshes[data.meshID] else {
            throw PolyCoreError.invalidOperation("Select an existing mesh before applying the stack.")
        }
        guard data.geometryGraph == nil, data.skinBinding == nil, data.shapeKeys.isEmpty else {
            throw PolyCoreError.invalidOperation("Bake the procedural or animated source on a separate mesh before applying modifiers.")
        }
        let pose = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: clipID, frame: frame)
        let matrices = try ConstraintEvaluator.resolve(snapshot: snapshot, pose: pose, previous: nil).matrices
        guard let world = matrices[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
        let fps = clipID.flatMap { snapshot.clips[$0]?.fps } ?? 24
        let seconds = TimeClock.ticksToSeconds(TimeClock.frameToTicks(frame: frame, fps: fps))
        // Keep what is on screen: keyed settings of this frame, and the pose of a mesh that is followed.
        let shown = pose.projectedSnapshot(from: snapshot)
        let live = shown.objects[objectID]?.kind.meshData ?? data
        for case .follow(let follow)? in live.modifiers.filter(\.enabled).map(\.kind.shaping) {
            guard let target = follow.target, snapshot.meshMotions[target] != nil else { continue }
            throw PolyCoreError.invalidOperation("\(snapshot.objects[target]?.name ?? "The followed object") is moved by a simulation. Clear its solved motion before applying Follow, or keep the modifier.")
        }
        var skeletons: [SkeletonID: EvaluatedSkeleton] = [:]
        if live.modifiers.contains(where: { $0.kind.shaping?.followTarget != nil }) {
            for (id, skeleton) in shown.skeletons {
                skeletons[id] = try SkinningEvaluator.checkedSkeleton(skeleton, pose: pose, objectWorldMatrices: matrices, curves: shown.rigCurves)
            }
        }
        let context = sceneContext(snapshot: shown, host: objectID, data: live, world: world, matrices: matrices, seconds: seconds,
            poses: PosedMeshes(rest: { _ in nil }, posed: { [skeletons] target in
                SceneEvaluator.posedMesh(target, snapshot: shown, pose: pose, quality: .full, matrices: matrices, skeletons: skeletons)
            }))
        return try applyThrough(modifierID: modifierID, in: live.modifiers, baseMesh: mesh, maxTriangles: maxTriangles,
                                sceneContext: context)
    }

    static func sceneContext(snapshot: DocumentSnapshot, host: ObjectID, data: MeshObjectData,
                             world: simd_double4x4, matrices: [ObjectID: simd_double4x4],
                             seconds: Double, poses: PosedMeshes? = nil) -> ModifierSceneContext? {
        var timeDependent = false
        var targets: [ObjectID: ModifierTargetMeshInfo] = [:]
        for modifier in data.modifiers where modifier.enabled {
            if case .particleEmitter = modifier.kind { timeDependent = true }
            if modifier.kind.shaping != nil { continue } // read by ShapingScene
            guard let id = modifier.kind.targetObjectID, id != host, targets[id] == nil,
                  let target = snapshot.objects[id]?.kind.meshData, let mesh = snapshot.meshes[target.meshID],
                  let matrix = matrices[id] else { continue }
            targets[id] = ModifierTargetMeshInfo(mesh: mesh, worldMatrix: matrix, meshHash: mesh.contentHashHex,
                                                 curve: snapshot.curveSource(for: id))
        }
        let reach = snapshot.meshes[data.meshID].flatMap { mesh in
            ModifierReachScene.make(data: data, mesh: snapshot.sculpts[data.meshID]?.surface ?? mesh,
                                    skeleton: data.skinBinding.flatMap { snapshot.skeletons[$0.skeletonID] })
        }
        let shaping = ShapingScene.make(modifiers: data.modifiers, host: host, snapshot: snapshot, world: world, matrices: matrices, seconds: seconds, poses: poses)
        guard !targets.isEmpty || timeDependent || reach != nil || shaping != nil else { return nil }
        var context = ModifierSceneContext(hostWorldMatrix: world, targets: targets, timeSeconds: seconds,
                                    materialSlotCount: data.materialSlots.count)
        context.reach = reach
        context.shaping = shaping
        return context
    }

    public static func applyThrough(
        modifierID: ModifierID,
        in modifiers: [ModifierSpec],
        baseMesh: MeshHandle,
        quality: EvaluationQuality = .full,
        maxTriangles: Int = defaultMaxTriangles,
        sceneContext: ModifierSceneContext? = nil
    ) throws -> ApplyThroughResult {
        guard let targetIndex = modifiers.firstIndex(where: { $0.id == modifierID }) else {
            throw PolyCoreError.modifierNotFound(modifierID)
        }

        let prefix = Array(modifiers[...targetIndex])
        let suffix = Array(modifiers[(targetIndex + 1)...])

        let result = evaluate(
            baseMesh: baseMesh,
            modifiers: prefix,
            quality: quality,
            maxTriangles: maxTriangles,
            sceneContext: sceneContext
        )

        guard result.isValid else {
            let message = result.firstFailingModifierID
                .flatMap { result.stageDiagnostics[$0]?.message }
                ?? result.allDiagnostics.first?.message
                ?? "Cannot apply modifier stack because a stage failed validation."
            throw PolyCoreError.geometryFailure(
                status: .invalidArgument,
                message: message,
                diagnostics: result.allDiagnostics
            )
        }

        // Always produce a unique MeshHandle with a new MeshID so linked siblings remain unaffected.
        let uniqueMesh = result.mesh.withoutFolds.clone(withNewID: MeshID())
        return ApplyThroughResult(
            mesh: uniqueMesh,
            remainingModifiers: suffix,
            appliedModifierIDs: prefix.map(\.id),
            diagnostics: result.allDiagnostics
        )
    }

    // MARK: - Triangle Count Helper

    /// Fast derived triangle count (`sum(max(0, cornerCount - 2))`) matching the geometry kernel.
    public static func derivedTriangleCount(of mesh: MeshHandle) -> Int {
        var total = 0
        for face in mesh.faces {
            if face.cornerCount >= 3 {
                total += Int(face.cornerCount - 2)
            }
        }
        return total
    }

    /// The public estimate doubles every face. Only revisit a triangle rejection when
    /// welding can remove caps or bisection can discard faces. Count without building
    /// a clipped mesh, keeping the original scratch estimate and the kernel's limit.
    private static func fitsClippedMirror(_ mesh: MeshHandle, axis: Axis3D, weld: Bool, tolerance: Double,
                                          bisect: Bool, limit: UInt64, estimate: MeshPreflightResult) -> Bool {
        guard weld || bisect, estimate.status == .limitExceeded, estimate.estimatedTriangles > limit,
              estimate.estimatedBytes != .max else { return false }
        let epsilon = weld ? max(tolerance, 1e-9) : 1e-9
        let corners = mesh.corners
        var remaining = limit / 2  // Each retained face has one reflection.
        for face in mesh.faces {
            let start = Int(face.cornerStart), end = start + Int(face.cornerCount)
            guard end <= corners.count else { return false }
            var count = 0, first = 0, previous = 0
            var offPlane = false
            for i in start..<end {
                guard let p = mesh.findVertex(id: corners[i].vertexID)?.position else { return false }
                let d = axis == .x ? p.x : (axis == .y ? p.y : p.z)
                let side = d > epsilon ? 1 : (d < -epsilon ? -1 : 0)
                if !bisect || side >= 0 {
                    count += 1
                    if side != 0 { offPlane = true }
                }
                // mirrorWithTopologyChange inserts a cut only between strictly
                // opposite sides. An endpoint on the plane is already counted.
                if i == start { first = side }
                if bisect && previous * side < 0 { count += 1 }
                previous = side
            }
            if bisect && previous * first < 0 { count += 1 }
            if count < 3 || (weld && !offPlane) { continue }
            let triangles = UInt64(count - 2)
            guard triangles <= remaining else { return false }
            remaining -= triangles
        }
        return true
    }

    // MARK: - Single Stage Evaluation with Preflight

    /// Corners of a Bevel modifier that differ from the choice, such as ones too tight to round.
    public static let bevelNoteCode = "MOD_BEVEL_CORNERS"

    private enum StageOutcome {
        case success(mesh: MeshHandle, diagnostics: [DiagnosticItem])
        case failure(DiagnosticItem)
    }

    /// The five kernel stages supply preflight byte estimates. For the other stages
    /// reserve working storage from the input size and each builder's expansion bounds.
    private static func scratchEstimate(mesh: MeshHandle, modifier: ModifierSpec,
                                        quality: EvaluationQuality, scene: ModifierSceneContext?) -> Int? {
        func product(_ values: Int...) -> Int {
            var n = 1
            for value in values {
                let (next, overflow) = n.multipliedReportingOverflow(by: value)
                guard !overflow else { return .max }
                n = next
            }
            return n
        }
        let base = mesh.estimatedMemoryBytes
        let extra: Int
        switch modifier.kind {
        case .surface(.weightedNormal), .surface(.weld): extra = product(3, base)
        case .mirror, .array, .bevel, .solidify, .subdivide, .surface: return nil
        case .simpleDeform, .displace, .smooth, .decimate: extra = base
        case .boolean(_, let id):
            guard let id, let target = scene?.targets[id] else { return nil }
            extra = product(4, max(base, target.mesh.estimatedMemoryBytes))
        case .remesh(_, let resolution):
            let side = max(16, min(quality.usesViewportLimits ? 96 : 160, resolution))
            extra = product(side, side, side, 128)
        case .wireframe: extra = product(mesh.edgeCount, 24, 512)
        case .screw: return nil // Profile sweeps and joined copies have different expansion bounds.
        case .hairStrands(let count, _, _, let segments, _, _, _, _):
            extra = product(max(4, min(2500, count)), max(2, min(8, segments)), 6, 512)
        case .particleEmitter(_, let count, _, _, _, _, _, _, _):
            extra = product(max(4, min(1200, count)), 8, 512)
        }
        let (bytes, overflow) = base.addingReportingOverflow(extra)
        return overflow ? .max : bytes
    }

    /// Runs a modifier on part of the mesh. `whole` gives its result on all of it.
    private static func evaluateLimited(mesh: MeshHandle, modifier: ModifierSpec, area: ModifierReach, fields: ReachFields,
                                        scene: ModifierSceneContext?, maxTriangles: UInt64, resourceBroker: ResourceBroker,
                                        priority: ResourcePriority, documentID: DocumentID?, whole: () -> StageOutcome) -> StageOutcome {
        let measured: [Float]?
        do {
            measured = area.source.isMeasured ? try (scene?.shaping ?? ShapingScene()).weights(area.source, on: mesh).map { area.inverted ? 1 - $0 : $0 } : nil
        } catch {
            return .failure(makeErrorDiagnostic(modifier: modifier, error: error as? PolyCoreError ?? .invalidOperation(error.localizedDescription)))
        }
        guard let weights = measured ?? fields.weights(area) else {
            return .failure(makeDiagnostic(modifier: modifier, code: "MOD_REACH_MISSING",
                message: "The area that '\(modifier.name)' works on is gone.",
                suggestedAction: "Choose another area under Where, or let it work on the whole mesh."))
        }
        guard let style = modifier.kind.reachStyle else {
            return .failure(makeDiagnostic(modifier: modifier, code: "MOD_REACH_UNSUPPORTED",
                message: "'\(modifier.name)' always changes the whole mesh.", suggestedAction: "Set Where to Whole mesh."))
        }
        // Solidify validates its settings even on an empty area. Its native
        // preflight decides whether any weight is large enough to act on.
        guard style == .solidify || weights.contains(where: { $0 > 0 }) else { return .success(mesh: mesh, diagnostics: []) }
        if style == .faces, let operation = modifier.kind.shaping {
            return applyShaping(operation, to: mesh, modifier: modifier, scene: scene, within: weights)
        }
        if weights.allSatisfy({ $0 == 1 }) || mesh.isReadOnlyPreview { return whole() }
        // Only position blending needs a whole-mesh result. A topology modifier
        // must plan and build the same selection, including on mask replays.
        switch modifier.kind {
        case .bevel(let width, let segments, let filter, let angle, let shape):
            // Invalid settings exit before preflight in the ordinary stage. Keep
            // its diagnostics and never narrow a bad segment count to UInt32.
            guard width.isFinite, width > 0, BevelShape.segmentRange.contains(segments), angle.isFinite else { return whole() }
            guard shape.isValid else {
                return .failure(makeDiagnostic(modifier: modifier, code: "MOD_BEVEL_INVALID_PROFILE",
                    message: "Bevel profile must be between 0 and 1.", suggestedAction: "Choose a finite profile from 0 to 1."))
            }
            return limitedTopology(mesh, modifier, maxTriangles, resourceBroker, priority, documentID, preflight: {
                mesh.preflightBevel(segments: UInt32(segments), filter: filter, angleDegrees: angle, shape: shape,
                                    within: weights, maxTriangles: maxTriangles)
            }, apply: { _ in
                mesh.applyBevel(width: width, segments: UInt32(segments), filter: filter, angleDegrees: angle, shape: shape, within: weights)
            })
        case .solidify(let thickness, let offset, let rim):
            guard thickness.isFinite, abs(thickness) >= 1e-9, offset.isFinite else { return whole() }
            return limitedTopology(mesh, modifier, maxTriangles, resourceBroker, priority, documentID, preflight: {
                mesh.preflightSolidify(createRim: rim, within: weights, maxTriangles: maxTriangles)
            }, apply: { reserve in
                mesh.applySolidify(thickness: thickness, offset: offset, createRim: rim, within: weights, reserveFoldScratch: reserve)
            })
        default:
            let full = whole()
            guard case .success(let moved, let diagnostics) = full, moved.vertexCount == mesh.vertexCount else { return full }
            defer { withExtendedLifetime(moved) {} }
            let positions = zip(zip(mesh.vertices, moved.vertices), weights).map { pair, w in
                simd_mix(SIMD3<Double>(pgVec3d: pair.0.position), SIMD3<Double>(pgVec3d: pair.1.position), SIMD3(repeating: Double(w)))
            }
            guard case .success(let result, let more) = deformed(mesh, positions: positions, modifier: modifier) else { return full }
            return .success(mesh: result, diagnostics: diagnostics + more)
        }
    }

    private static func limitedTopology(_ mesh: MeshHandle, _ modifier: ModifierSpec, _ maxTriangles: UInt64,
                                        _ broker: ResourceBroker, _ priority: ResourcePriority, _ documentID: DocumentID?,
                                        preflight: () -> MeshPreflightResult,
                                        apply: (_ reserveFoldScratch: (UInt64) -> Bool) -> MeshHandle.ReachResult) -> StageOutcome {
        // Only Bevel allocates while filtering, then repeats that filter during
        // expansion. Solidify counts in place and reserves its execution peak once.
        var bytes = 0
        var phase = "expansion"
        do {
            var planning: ResourceLease?
            if case .bevel = modifier.kind {
                bytes = mesh.estimatedMemoryBytes
                planning = try broker.acquire(.init(cpuScratchBytes: bytes), priority: priority, documentID: documentID)
            }
            defer { planning?.release() }
            let plan = preflight()
            let advice = "Reduce the selected area or simplify upstream geometry."
            guard plan.isAcceptable else {
                return .failure(makePreflightDiagnostic(modifier: modifier, preflight: plan, maxTriangles: maxTriangles,
                                                        suggestedAction: advice))
            }
            if case .solidify = modifier.kind, plan.estimatedBytes == 0 {
                return .success(mesh: mesh, diagnostics: [])
            }
            bytes = Int(clamping: plan.estimatedBytes)
            let expansion = try broker.acquire(.init(cpuScratchBytes: bytes), priority: priority, documentID: documentID)
            defer { expansion.release() }
            var folds: ResourceLease?
            defer { folds?.release() }
            var refusal: Error?
            let output = apply { extra in
                do {
                    folds = try broker.acquire(.init(cpuScratchBytes: Int(clamping: extra)), priority: priority, documentID: documentID)
                    return true
                } catch {
                    phase = "fold repair"
                    bytes = Int(clamping: plan.estimatedBytes + extra)
                    refusal = error
                    return false
                }
            }
            if let refusal { throw refusal }
            switch output {
            case .failure(let error): return .failure(makeErrorDiagnostic(modifier: modifier, error: error))
            case .success(let result):
                // A bevel junction can fall back to a different patch. Never
                // publish it or cache its prefix if it exceeds the actual cap.
                let triangles = result.mesh.triangleCount
                guard UInt64(triangles) <= maxTriangles else {
                    return .failure(makeDiagnostic(modifier: modifier, code: "MOD_PREFLIGHT_\(MeshStatus.limitExceeded.rawValue)",
                        message: "Selected '\(modifier.name)' produced \(triangles) triangles, limit \(maxTriangles).",
                        suggestedAction: advice, rawDetails: "triangles=\(triangles), limit=\(maxTriangles)"))
                }
                let diagnostics = result.diagnostics.map { item in
                    guard case .bevel = modifier.kind, item.severity == .info else { return item }
                    return DiagnosticItem(code: bevelNoteCode, severity: .info, message: item.message,
                                          targetEntity: modifier.id.uuidString, rawDetails: item.rawDetails)
                }
                return .success(mesh: result.mesh, diagnostics: diagnostics)
            }
        } catch {
            return .failure(makeDiagnostic(modifier: modifier, code: "MODIFIER_RESOURCE_LIMIT",
                message: "Modifier '\(modifier.name)' stopped before \(phase). \(error.localizedDescription)",
                suggestedAction: "Reduce upstream detail or modifier settings, or wait for pending jobs to finish.",
                rawDetails: "estimatedScratchBytes=\(bytes)"))
        }
    }

    private static func evaluateSingleStage(
        mesh: MeshHandle,
        modifier: ModifierSpec,
        quality: EvaluationQuality,
        maxTriangles: UInt64,
        sceneContext: ModifierSceneContext?,
        resourceBroker: ResourceBroker,
        priority: ResourcePriority,
        documentID: DocumentID?,
        reach: (ModifierReach, ReachFields)? = nil,
        useSplitHistory: Bool = false,
        usedViewportReducedLevel: inout Bool
    ) -> StageOutcome {
        if let (area, fields) = reach {
            return evaluateLimited(mesh: mesh, modifier: modifier, area: area, fields: fields, scene: sceneContext,
                                   maxTriangles: maxTriangles, resourceBroker: resourceBroker, priority: priority, documentID: documentID) {
                evaluateSingleStage(mesh: mesh, modifier: modifier, quality: quality, maxTriangles: maxTriangles, sceneContext: sceneContext,
                                    resourceBroker: resourceBroker, priority: priority, documentID: documentID,
                                    usedViewportReducedLevel: &usedViewportReducedLevel)
            }
        }
        if mesh.isReadOnlyPreview {
            return .failure(makeDiagnostic(
                modifier: modifier,
                code: "MOD_READ_ONLY_BASE",
                message: "Modifier '\(modifier.name)' cannot run on a read-only preview mesh.",
                suggestedAction: "Repair or replace the base mesh before enabling modifiers."
            ))
        }

        var scratch: ResourceLease?
        defer { scratch?.release() }
        func reserve(_ bytes: Int) -> StageOutcome? {
            do {
                scratch = try resourceBroker.acquire(ResourceRequest(cpuScratchBytes: bytes),
                                                     priority: priority, documentID: documentID)
                return nil
            } catch {
                return .failure(makeDiagnostic(
                    modifier: modifier, code: "MODIFIER_RESOURCE_LIMIT",
                    message: "Modifier '\(modifier.name)' stopped before expansion. \(error.localizedDescription)",
                    suggestedAction: "Reduce upstream detail or modifier settings, or wait for pending jobs to finish.",
                    rawDetails: "estimatedScratchBytes=\(bytes)"
                ))
            }
        }
        if let bytes = scratchEstimate(mesh: mesh, modifier: modifier, quality: quality, scene: sceneContext),
           let failure = reserve(bytes) { return failure }

        switch modifier.kind {
        case .mirror(let axis, let weldCenter, let weldTolerance, let bisect):
            guard weldTolerance.isFinite && weldTolerance >= 0.0 else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_MIRROR_INVALID_TOLERANCE",
                    message: "Mirror modifier '\(modifier.name)' has invalid weld tolerance (\(weldTolerance)).",
                    suggestedAction: "Set a non-negative finite weld tolerance."
                ))
            }
            let preflight = mesh.preflightMirror(axis: axis, weldCenter: weldCenter, maxTriangles: maxTriangles)
            guard preflight.isAcceptable || fitsClippedMirror(mesh, axis: axis, weld: weldCenter, tolerance: weldTolerance,
                                                            bisect: bisect, limit: maxTriangles, estimate: preflight) else {
                return .failure(makePreflightDiagnostic(
                    modifier: modifier,
                    preflight: preflight,
                    maxTriangles: maxTriangles,
                    suggestedAction: "Reduce base mesh detail or disable Mirror '\(modifier.name)' to stay within the \(maxTriangles)-triangle limit."
                ))
            }
            if let failure = reserve(Int(clamping: preflight.estimatedBytes)) { return failure }
            switch mesh.applyMirror(
                axis: axis,
                weldCenter: weldCenter,
                weldTolerance: weldTolerance,
                bisect: bisect,
                maxTriangles: maxTriangles
            ) {
            case .success(let output):
                return .success(mesh: output.mesh, diagnostics: output.diagnostics)
            case .failure(let err):
                return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
            }

        case .array(let count, let constant, let rotationDegrees, let scale, let relative):
            var offset = constant
            if let relative {
                let box = mesh.bounds
                if box.isValid { offset += relative * (box.max - box.min) }
            }
            guard count >= 1 else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_ARRAY_INVALID_COUNT",
                    message: "Array modifier '\(modifier.name)' count must be at least 1 (got \(count)).",
                    suggestedAction: "Set Array count between 1 and \(maxArrayCopies)."
                ))
            }
            guard count <= maxArrayCopies else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_ARRAY_LIMIT_EXCEEDED",
                    message: "Array modifier '\(modifier.name)' count \(count) exceeds the maximum allowed limit of \(maxArrayCopies) copies.",
                    suggestedAction: "Reduce Array count to \(maxArrayCopies) or fewer.",
                    rawDetails: "count=\(count), limit=\(maxArrayCopies)"
                ))
            }
            guard offset.isFinite && rotationDegrees.isFinite && scale.isFinite else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_ARRAY_NONFINITE",
                    message: "Array modifier '\(modifier.name)' contains non-finite transform parameters.",
                    suggestedAction: "Enter finite offset, rotation, and scale values."
                ))
            }
            let minScale = Transform.minScaleMagnitude
            if abs(scale.x) < minScale || abs(scale.y) < minScale || abs(scale.z) < minScale {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_ARRAY_DEGENERATE_SCALE",
                    message: "Array modifier '\(modifier.name)' scale magnitude must be at least \(minScale) on all axes.",
                    suggestedAction: "Set non-zero scale components on Array '\(modifier.name)'."
                ))
            }
            let preflight = mesh.preflightArray(count: UInt32(count), maxTriangles: maxTriangles)
            guard preflight.isAcceptable else {
                return .failure(makePreflightDiagnostic(
                    modifier: modifier,
                    preflight: preflight,
                    maxTriangles: maxTriangles,
                    suggestedAction: "Reduce Array count on '\(modifier.name)' or simplify upstream geometry."
                ))
            }
            if let failure = reserve(Int(clamping: preflight.estimatedBytes)) { return failure }
            switch mesh.applyArray(
                count: UInt32(count),
                offset: offset,
                rotationDegrees: rotationDegrees,
                scale: scale,
                maxTriangles: maxTriangles
            ) {
            case .success(let output):
                return .success(mesh: output.mesh, diagnostics: output.diagnostics)
            case .failure(let err):
                return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
            }

        case .bevel(let width, let segments, let filter, let angleDegrees, let shape):
            guard width.isFinite && width > 0.0 else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_BEVEL_INVALID_WIDTH",
                    message: "Bevel modifier '\(modifier.name)' width must be positive and finite (got \(width)).",
                    suggestedAction: "Set a positive bevel width smaller than the shortest adjacent edge."
                ))
            }
            guard BevelShape.segmentRange.contains(segments) else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_BEVEL_INVALID_SEGMENTS",
                    message: "Bevel modifier '\(modifier.name)' segments must be between 1 and 32 (got \(segments)).",
                    suggestedAction: "Choose a segment count between 1 and 32."
                ))
            }
            guard angleDegrees.isFinite else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_BEVEL_INVALID_ANGLE",
                    message: "Bevel modifier '\(modifier.name)' angle threshold must be finite.",
                    suggestedAction: "Set a finite angle threshold in degrees."
                ))
            }
            let preflight = mesh.preflightBevel(
                segments: UInt32(segments),
                filter: filter,
                angleDegrees: angleDegrees,
                shape: shape,
                maxTriangles: maxTriangles
            )
            guard preflight.isAcceptable else {
                return .failure(makePreflightDiagnostic(
                    modifier: modifier,
                    preflight: preflight,
                    maxTriangles: maxTriangles,
                    suggestedAction: "Lower bevel segments or raise the angle threshold on '\(modifier.name)'."
                ))
            }
            if let failure = reserve(Int(clamping: preflight.estimatedBytes)) { return failure }
            switch mesh.applyBevel(
                width: width,
                segments: UInt32(segments),
                filter: filter,
                angleDegrees: angleDegrees,
                shape: shape,
                maxTriangles: maxTriangles
            ) {
            case .success(let output):
                return .success(mesh: output.mesh, diagnostics: output.diagnostics.map {
                    $0.severity != .info ? $0 : DiagnosticItem(code: bevelNoteCode, severity: .info, message: $0.message,
                                                               targetEntity: modifier.id.uuidString, rawDetails: $0.rawDetails)
                })
            case .failure(let err):
                return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
            }

        case .solidify(let thickness, let offset, let createRim):
            guard thickness.isFinite && abs(thickness) >= 1e-9 else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_SOLIDIFY_INVALID_THICKNESS",
                    message: "Solidify modifier '\(modifier.name)' requires non-zero finite thickness (got \(thickness)).",
                    suggestedAction: "Set thickness magnitude >= 1e-9 m."
                ))
            }
            guard offset.isFinite else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_SOLIDIFY_INVALID_OFFSET",
                    message: "Solidify modifier '\(modifier.name)' offset must be finite.",
                    suggestedAction: "Enter a finite offset value (typically between -1 and 1)."
                ))
            }
            let preflight = mesh.preflightSolidify(createRim: createRim, maxTriangles: maxTriangles)
            guard preflight.isAcceptable else {
                return .failure(makePreflightDiagnostic(
                    modifier: modifier,
                    preflight: preflight,
                    maxTriangles: maxTriangles,
                    suggestedAction: "Simplify upstream geometry or disable Solidify '\(modifier.name)'."
                ))
            }
            if let failure = reserve(Int(clamping: preflight.estimatedBytes)) { return failure }
            switch mesh.applySolidify(
                thickness: thickness,
                offset: offset,
                createRim: createRim,
                maxTriangles: maxTriangles
            ) {
            case .success(let output):
                return .success(mesh: output.mesh, diagnostics: output.diagnostics)
            case .failure(let err):
                return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
            }

        case .subdivide(let levels, let viewportLevels, let preserveBoundaries, let pin):
            guard levels >= 0 && levels <= maxSubdivideLevels else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_SUBDIVIDE_INVALID_LEVELS",
                    message: "Subdivide modifier '\(modifier.name)' levels (\(levels)) must be in 0...\(maxSubdivideLevels).",
                    suggestedAction: "Set subdivision levels between 0 and \(maxSubdivideLevels)."
                ))
            }
            if let vp = viewportLevels, (vp < 0 || vp > maxSubdivideLevels) {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_SUBDIVIDE_INVALID_VIEWPORT_LEVELS",
                    message: "Subdivide modifier '\(modifier.name)' viewport levels (\(vp)) must be in 0...\(maxSubdivideLevels).",
                    suggestedAction: "Set viewport subdivision levels between 0 and \(maxSubdivideLevels)."
                ))
            }

            let effectiveLevels = quality.subdivisionLevel(levels, viewport: viewportLevels)
            if effectiveLevels < levels { usedViewportReducedLevel = true }

            let preflight = mesh.preflightSubdivide(
                levels: UInt32(effectiveLevels), maxTriangles: maxTriangles, useSplitHistory: useSplitHistory
            )
            guard preflight.isAcceptable else {
                return .failure(makePreflightDiagnostic(
                    modifier: modifier,
                    preflight: preflight,
                    maxTriangles: maxTriangles,
                    suggestedAction: "Lower subdivision levels on '\(modifier.name)' to stay within the \(maxTriangles)-triangle limit."
                ))
            }
            if effectiveLevels == 0 {
                return .success(mesh: mesh, diagnostics: [])
            }
            if let failure = reserve(Int(clamping: preflight.estimatedBytes)) { return failure }
            switch mesh.applySubdivide(
                levels: UInt32(effectiveLevels),
                preserveBoundaries: preserveBoundaries, pinBoundaryCorners: pin,
                maxTriangles: maxTriangles, keepsFolds: true, useSplitHistory: useSplitHistory
            ) {
            case .success(let output):
                return .success(mesh: output.mesh, diagnostics: output.diagnostics)
            case .failure(.geometryFailure(let status, _, let items)) where status == .degenerateGeometry:
                // Folded faces are no obstacle. What is left has no area, or more than four corners and a tangled outline.
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_STAGE_\(status.rawValue)",
                    message: "Modifier '\(modifier.name)' failed: some faces are squeezed flat or tangled, so they cannot be smoothed.",
                    suggestedAction: "Clean up the mesh, or move the corners of such faces apart. If this happens only in a pose, bend that joint a little less.",
                    rawDetails: items.first?.rawDetails
                ))
            case .failure(let err):
                return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
            }

        case .simpleDeform(let mode, let axis, let angleDegrees, let factor):
            guard angleDegrees.isFinite, factor.isFinite else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_DEFORM_INVALID_PARAMS",
                    message: "SimpleDeform modifier '\(modifier.name)' parameters must be finite.",
                    suggestedAction: "Use finite angle and factor values."
                ))
            }
            return applySimpleDeform(
                mesh: mesh,
                modifier: modifier,
                mode: mode,
                axis: axis,
                angleDegrees: angleDegrees,
                factor: factor
            )

        case .displace(let strength, let scale, let octaves, let seed):
            guard strength.isFinite, scale.isFinite, scale > 1e-4, (1...8).contains(octaves) else {
                return .failure(makeDiagnostic(
                    modifier: modifier,
                    code: "MOD_DISPLACE_INVALID_PARAMS",
                    message: "Displace modifier '\(modifier.name)' requires finite strength, scale > 1e-4, and octaves in 1...8.",
                    suggestedAction: "Adjust displacement strength, noise scale, or octaves."
                ))
            }
            return applyNoiseDisplace(
                mesh: mesh,
                modifier: modifier,
                strength: strength,
                scale: scale,
                octaves: octaves,
                seed: seed
            )

        case .surface(let op):
            do {
                try op.validate()
                if case .weightedNormal(let settings) = op {
                    let result = try mesh.weightedNormals(settings).get()
                    return .success(mesh: result.mesh, diagnostics: result.diagnostics)
                }
                if case .weld(let settings) = op {
                    let result = try mesh.weld(settings).get()
                    return .success(mesh: result.mesh, diagnostics: result.diagnostics)
                }
                if case .lattice(let s) = op {
                    let result = try mesh.applyLattice(s.source, latticeToSource: s.transform.matrix, strength: s.strength,
                        resourceBroker: resourceBroker, priority: priority, documentID: documentID).get()
                    return .success(mesh: result.mesh, diagnostics: result.diagnostics)
                }
                if modifier.kind.isCurveModifier {
                    let result = try evaluateCurve(op, mesh: mesh, context: sceneContext, maxTriangles: maxTriangles,
                                                   resourceBroker: resourceBroker, priority: priority, documentID: documentID)
                    return .success(mesh: result, diagnostics: [])
                }
                if case .shape(let operation) = op {
                    return applyShaping(operation, to: mesh, modifier: modifier, scene: sceneContext, within: nil)
                }
                guard let target = op.target, let context = sceneContext, let info = context.targets[target] else {
                    return .failure(makeDiagnostic(modifier: modifier, code: "MOD_SURFACE_TARGET",
                        message: "The target mesh is missing or is the edited object.",
                        suggestedAction: "Choose a different target mesh or disable the modifier."))
                }
                let index = try info.mesh.makeSurfaceIndex(targetToSource: context.hostWorldMatrix.inverse * info.worldMatrix,
                    resourceBroker: resourceBroker, priority: priority, documentID: documentID).get()
                let result: SurfaceProjectionResult
                switch op {
                case .shrinkwrap(let s):
                    result = try mesh.shrinkwrap(to: index, direction: s.direction, bidirectional: s.direction != nil && s.bidirectional,
                        offset: s.offset, maxDistance: s.maxDistance, strength: s.strength).get()
                case .transfer(let s):
                    result = try mesh.transferAttributes(from: index, channels: s.channels, maxDistance: s.maxDistance).get()
                    if s.channels.contains(.materialSlot) &&
                        result.mesh.faces.contains(where: { Int($0.materialSlot) >= context.materialSlotCount }) {
                        throw PolyCoreError.invalidOperation("Add material slots on the receiving object before copying slot indices.")
                    }
                case .lattice, .weightedNormal, .weld, .curve, .curveArray, .shape:
                    throw PolyCoreError.invalidOperation("This operation has no surface target.")
                }
                guard result.matchedCount > 0 else {
                    throw PolyCoreError.invalidOperation("No samples reached the target. Check projection direction and distance.")
                }
                return .success(mesh: result.mesh, diagnostics: result.diagnostics)
            } catch let error as PolyCoreError {
                return .failure(makeErrorDiagnostic(modifier: modifier, error: error))
            } catch {
                return .failure(makeErrorDiagnostic(modifier: modifier, error: .invalidOperation(error.localizedDescription)))
            }
        case .boolean(let operation, let targetObjectID):
            guard let tid = targetObjectID, let ctx = sceneContext, let targetInfo = ctx.targets[tid] else {
                // Unassigned target acts cleanly as a non-destructive pass-through (Blender parity).
                return .success(mesh: mesh, diagnostics: [])
            }
            let otherToSelf = ctx.hostWorldMatrix.inverse * targetInfo.worldMatrix
            switch mesh.boolean(with: targetInfo.mesh, otherToSelf: otherToSelf, op: operation) {
            case .success(let outMesh):
                return .success(mesh: outMesh, diagnostics: [])
            case .failure(let err):
                return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
            }

        case .remesh(let voxelSize, let maxResolution):
            let effRes = quality.usesViewportLimits ? min(maxResolution, 96) : maxResolution
            switch mesh.voxelRemesh(voxelSize: voxelSize, maxResolution: UInt32(max(16, effRes))) {
            case .success(let outMesh):
                return .success(mesh: outMesh, diagnostics: [])
            case .failure(let err):
                return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
            }

        case .decimate(let ratio, let preserveBoundaries):
            if ratio >= 0.999 {
                return .success(mesh: mesh, diagnostics: [])
            }
            switch mesh.decimateQEM(targetRatio: max(0.02, min(0.999, ratio)), preserveBoundaries: preserveBoundaries) {
            case .success(let outMesh):
                return .success(mesh: outMesh, diagnostics: [])
            case .failure(let err):
                return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
            }

        case .smooth(let factor, let iterations):
            return applyLaplacianSmooth(mesh: mesh, modifier: modifier, factor: factor, iterations: iterations)

        case .wireframe(let thickness, let replaceOriginal):
            return applyWireframeStruts(mesh: mesh, modifier: modifier, thickness: thickness, replaceOriginal: replaceOriginal, maxTriangles: maxTriangles)

        case .screw(let angleDegrees, let steps, let screwOffset, let axis):
            return applyScrewModifier(mesh: mesh, modifier: modifier, angleDegrees: angleDegrees, steps: steps,
                                      screwOffset: screwOffset, axis: axis, maxTriangles: maxTriangles, reserve: reserve)

        case .hairStrands(let count, let length, let rootRadius, let segments, let gravity, let curl, let seed, let keepBase):
            switch HairStrandBuilder.generateStrands(
                on: mesh,
                count: count,
                length: length,
                rootRadius: rootRadius,
                segments: segments,
                gravity: gravity,
                curl: curl,
                seed: seed,
                keepBaseMesh: keepBase
            ) {
            case .success(let out):
                return .success(mesh: out, diagnostics: [])
            case .failure(let err):
                return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
            }

        case .particleEmitter(let preset, let count, let speed, let spreadDegrees, let gravity, let particleSize, let lifetime, let seed, let keepBase):
            let tSec = sceneContext?.timeSeconds ?? 0.0
            switch ParticleEmitterBuilder.generateParticles(
                from: mesh,
                preset: preset,
                count: count,
                speed: speed,
                spreadDegrees: spreadDegrees,
                gravity: gravity,
                particleSize: particleSize,
                lifetime: lifetime,
                timeSeconds: tSec,
                seed: seed,
                keepBaseMesh: keepBase
            ) {
            case .success(let out):
                return .success(mesh: out, diagnostics: [])
            case .failure(let err):
                return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
            }
        }
    }

    // MARK: - V9.0 Blender-Parity Non-Destructive Modifier Evaluators (Smooth, Wireframe, Screw)

    private static func applyLaplacianSmooth(
        mesh: MeshHandle,
        modifier: ModifierSpec,
        factor: Double,
        iterations: Int
    ) -> StageOutcome {
        let verts = mesh.vertices
        let edges = mesh.edges
        guard !verts.isEmpty, !edges.isEmpty, factor > 1e-6, iterations >= 1 else {
            return .success(mesh: mesh, diagnostics: [])
        }
        var pos = verts.map { SIMD3<Double>(pgVec3d: $0.position) }
        // Neighbors of vertex i are neighbors[offsets[i]..<offsets[i + 1]], in edge order.
        let pairs = edges.compactMap { edge -> (Int, Int)? in
            guard let a = mesh.index(ofVertex: edge.v0), let b = mesh.index(ofVertex: edge.v1), a != b else { return nil }
            return (a, b)
        }
        var offsets = [Int](repeating: 0, count: verts.count + 1)
        for (a, b) in pairs { offsets[a + 1] += 1; offsets[b + 1] += 1 }
        for i in 0..<verts.count { offsets[i + 1] += offsets[i] }
        var next = offsets
        var neighbors = [Int](repeating: 0, count: pairs.count * 2)
        for (a, b) in pairs {
            neighbors[next[a]] = b; next[a] += 1
            neighbors[next[b]] = a; next[b] += 1
        }
        let lambda = max(0.0, min(1.0, factor))
        let iters = max(1, min(50, iterations))
        var nextPos = pos
        for _ in 0..<iters {
            for i in 0..<pos.count {
                let adjacent = offsets[i]..<offsets[i + 1]
                guard !adjacent.isEmpty else { continue }
                var sum = SIMD3<Double>.zero
                for k in adjacent { sum += pos[neighbors[k]] }
                let avg = sum / Double(adjacent.count)
                nextPos[i] = pos[i] + (avg - pos[i]) * lambda
            }
            pos = nextPos
        }
        return deformed(mesh, positions: pos, modifier: modifier)
    }

    private static func applyWireframeStruts(
        mesh: MeshHandle,
        modifier: ModifierSpec,
        thickness: Double,
        replaceOriginal: Bool,
        maxTriangles: UInt64
    ) -> StageOutcome {
        let edges = mesh.edges
        let verts = mesh.vertices
        guard !edges.isEmpty, !verts.isEmpty else {
            return .success(mesh: mesh, diagnostics: [])
        }
        let sides = 6
        let estStrutTris = UInt64(edges.count) * UInt64(sides * 4)
        let baseTris = replaceOriginal ? UInt64(0) : UInt64(derivedTriangleCount(of: mesh))
        if estStrutTris + baseTris > maxTriangles {
            return .failure(makeDiagnostic(
                modifier: modifier,
                code: "MOD_WIREFRAME_LIMIT",
                message: "Wireframe modifier '\(modifier.name)' would generate ~\(estStrutTris + baseTris) triangles, exceeding limit \(maxTriangles).",
                suggestedAction: "Decimate the base mesh first or lower subdivision levels."
            ))
        }
        var idToPos: [UInt64: SIMD3<Double>] = [:]
        idToPos.reserveCapacity(verts.count)
        for v in verts { idToPos[v.id] = SIMD3<Double>(v.position.x, v.position.y, v.position.z) }

        let radius = max(0.001, thickness * 0.5)
        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        positions.reserveCapacity(edges.count * (sides * 2 + 2))

        for e in edges {
            guard let p0 = idToPos[e.v0], let p1 = idToPos[e.v1] else { continue }
            let diff = p1 - p0
            let len = simd_length(diff)
            guard len > 1e-6 else { continue }
            let axis = diff / len
            let ref: SIMD3<Double> = abs(axis.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
            let u = simd_normalize(simd_cross(axis, ref))
            let v = simd_cross(axis, u)
            // Extend slightly past endpoints so strut corners join cleanly at vertices
            let a0 = p0 - axis * (radius * 0.45)
            let a1 = p1 + axis * (radius * 0.45)
            let base = UInt32(positions.count)
            for k in 0..<sides {
                let ang = Double(k) / Double(sides) * 2.0 * .pi
                let off = (u * cos(ang) + v * sin(ang)) * radius
                positions.append(a0 + off)
            }
            for k in 0..<sides {
                let ang = Double(k) / Double(sides) * 2.0 * .pi
                let off = (u * cos(ang) + v * sin(ang)) * radius
                positions.append(a1 + off)
            }
            let c0 = UInt32(positions.count); positions.append(a0)
            let c1 = UInt32(positions.count); positions.append(a1)
            let s = UInt32(sides)
            for k in UInt32(0)..<s {
                let next = (k + 1) % s
                // Side quad
                faceCounts.append(4)
                faceIndices.append(contentsOf: [base + k, base + next, base + s + next, base + s + k])
                cornerUVs.append(contentsOf: [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
                // Start cap
                faceCounts.append(3)
                faceIndices.append(contentsOf: [c0, base + next, base + k])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(1, 0), SIMD2(0, 0)])
                // End cap
                faceCounts.append(3)
                faceIndices.append(contentsOf: [c1, base + s + k, base + s + next])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(0, 1), SIMD2(1, 1)])
            }
        }
        guard !faceCounts.isEmpty else {
            return .success(mesh: mesh, diagnostics: [])
        }
        do {
            var strutMesh = try MeshHandle.buildFromRaw(
                id: mesh.meshID,
                positions: positions,
                faceCornerCounts: faceCounts,
                faceVertexIndices: faceIndices,
                cornerUVs: cornerUVs,
                allowReadOnlyFallback: false
            ).get().mesh
            strutMesh = try strutMesh.recalculateNormals(outward: true).get().mesh
            if !replaceOriginal {
                let joined = try mesh.join(secondary: strutMesh, secondaryToPrimary: matrix_identity_double4x4).get().mesh
                return .success(mesh: joined, diagnostics: [])
            }
            return .success(mesh: strutMesh, diagnostics: [])
        } catch let err as PolyCoreError {
            return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
        } catch {
            return .failure(makeDiagnostic(modifier: modifier, code: "MOD_WIREFRAME_ERR", message: error.localizedDescription, suggestedAction: "Adjust wireframe thickness."))
        }
    }

    private static func applyScrewModifier(
        mesh: MeshHandle,
        modifier: ModifierSpec,
        angleDegrees: Double,
        steps: Int,
        screwOffset: Double,
        axis: Axis3D,
        maxTriangles: UInt64,
        reserve: (Int) -> StageOutcome?
    ) -> StageOutcome {
        guard mesh.vertexCount > 0, mesh.edgeCount > 0 else {
            return .success(mesh: mesh, diagnostics: [])
        }
        guard angleDegrees.isFinite, abs(angleDegrees) <= 3600, screwOffset.isFinite, abs(screwOffset) <= 100,
              (3...128).contains(steps) else {
            return .failure(makeDiagnostic(modifier: modifier, code: "MOD_SCREW_INVALID",
                message: "Spin modifier '\(modifier.name)' has invalid settings.",
                suggestedAction: "Use 3–128 steps, an angle from -3600° to 3600° and an offset from -100 to 100."))
        }

        let isWire = mesh.faceCount == 0
        let copies = min(48, steps)
        let isClosedLoop = abs(abs(angleDegrees) - 360.0) < 0.01 && abs(screwOffset) < 1e-5
        let ringCount = isClosedLoop ? steps : steps + 1
        func overLimit(_ triangles: UInt64) -> StageOutcome {
            .failure(makeDiagnostic(modifier: modifier, code: "MOD_SCREW_LIMIT",
                message: "Spin modifier '\(modifier.name)' needs a budget of \(triangles) triangles, exceeding limit \(maxTriangles).",
                suggestedAction: "Lower the step count or simplify the input mesh."))
        }
        func overflow() -> StageOutcome {
            .failure(makeDiagnostic(modifier: modifier, code: "MOD_SCREW_OVERFLOW",
                message: "Spin modifier '\(modifier.name)' exceeds mesh capacity.",
                suggestedAction: "Lower the step count or simplify the input mesh."))
        }

        // Consult these only after the output domains have passed their UInt32 bounds.
        var recordsPerCopy: Int { mesh.vertexCount + mesh.edgeCount + mesh.faceCount + mesh.cornerCount }
        var hasJoinIDs: Bool { UInt64(recordsPerCopy) <= (UInt64.max - mesh.nextElementID) / UInt64(copies - 1) }

        let extra: Int
        if isWire {
            // A wire can emit one quad per edge per step. Both vertex indices and
            // corner offsets in the raw mesh must fit UInt32 before creating rings.
            guard mesh.vertexCount <= Int(UInt32.max) / ringCount,
                  mesh.edgeCount <= Int(UInt32.max) / (4 * steps) else { return overflow() }
            let triangles = mesh.edgeCount * steps * 2
            guard UInt64(triangles) <= maxTriangles else { return overLimit(UInt64(triangles)) }
            // Loose points also occupy every ring, even on a single-edge profile.
            extra = max(triangles * 512, mesh.vertexCount * ringCount * 256)
        } else {
            // Joining disjoint copies has Array's domain counts, even for open
            // surfaces with loose edges. Only the first copy keeps its original IDs.
            let plan = mesh.preflightArray(count: UInt32(copies), maxTriangles: maxTriangles)
            guard plan.isAcceptable else {
                if plan.status == .overflow { return overflow() }
                if plan.status == .limitExceeded && plan.estimatedTriangles > maxTriangles {
                    return overLimit(plan.estimatedTriangles)
                }
                return .failure(makePreflightDiagnostic(modifier: modifier, preflight: plan, maxTriangles: maxTriangles,
                    suggestedAction: "Lower the step count or simplify the input mesh."))
            }
            guard hasJoinIDs else { return overflow() }

            // Array bounds each output domain to UInt32. Include the inactive UV
            // and all color layers, including hidden ones, as in PGMeshLayers::withinBudget.
            let inactiveUVs = max(0, pg_mesh_layer_count(mesh.rawRef, false) - 1)
            let stride = 9 * inactiveUVs + 16 * pg_mesh_layer_count(mesh.rawRef, true)
            let layers = stride * mesh.cornerCount * copies
            guard layers <= (256 << 20) else {
                return .failure(makeDiagnostic(modifier: modifier, code: "MODIFIER_RESOURCE_LIMIT",
                    message: "Spin modifier '\(modifier.name)' exceeds the 256 MiB UV and color layer limit.",
                    suggestedAction: "Reduce the steps or remove unused layers."))
            }
            // Retain the per-edge allowance at the actual copy count and cover
            // the live accumulator, candidate and temporary topology/remaps.
            let remap = 128 * recordsPerCopy
            guard let output = Int(exactly: plan.estimatedBytes),
                  output <= (Int.max - remap) / 2 - layers else { return overflow() }
            extra = max(mesh.edgeCount * copies * 2 * 512, 2 * output + remap) + 2 * layers
        }
        let (bytes, tooLarge) = mesh.estimatedMemoryBytes.addingReportingOverflow(extra)
        guard !tooLarge else { return overflow() }
        if let failure = reserve(bytes) { return failure }

        let angleRad = angleDegrees * .pi / 180.0

        func rotateAndOffset(_ p: SIMD3<Double>, t: Double) -> SIMD3<Double> {
            let a = angleRad * t
            let c = cos(a), s = sin(a)
            let off = screwOffset * t
            switch axis {
            case .x:
                return SIMD3(p.x + off, p.y * c - p.z * s, p.y * s + p.z * c)
            case .y:
                return SIMD3(p.x * c + p.z * s, p.y + off, -p.x * s + p.z * c)
            case .z:
                return SIMD3(p.x * c - p.y * s, p.x * s + p.y * c, p.z + off)
            }
        }

        if isWire {
            let verts = mesh.vertices
            let edges = mesh.edges
            var idToIdx: [UInt64: Int] = [:]
            for (i, v) in verts.enumerated() { idToIdx[v.id] = i }
            var positions: [SIMD3<Double>] = []
            var faceCounts: [UInt32] = []
            var faceIndices: [UInt32] = []
            var cornerUVs: [SIMD2<Float>] = []
            let ringVerts = verts.count
            for s in 0..<ringCount {
                let t = Double(s) / Double(steps)
                for v in verts {
                    positions.append(rotateAndOffset(SIMD3<Double>(v.position.x, v.position.y, v.position.z), t: t))
                }
            }
            for s in 0..<steps {
                let r0 = s * ringVerts
                let r1 = ((s + 1) % ringCount) * ringVerts
                for e in edges {
                    guard let i0 = idToIdx[e.v0], let i1 = idToIdx[e.v1], i0 != i1 else { continue }
                    let p00 = positions[r0 + i0], p01 = positions[r0 + i1]
                    let p11 = positions[r1 + i1], p10 = positions[r1 + i0]
                    if simd_length_squared(p00 - p10) < 1e-10 && simd_length_squared(p01 - p11) < 1e-10 { continue }
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [UInt32(r0 + i0), UInt32(r0 + i1), UInt32(r1 + i1), UInt32(r1 + i0)])
                    let u0 = Float(s) / Float(steps), u1 = Float(s + 1) / Float(steps)
                    cornerUVs.append(contentsOf: [SIMD2(u0, 0), SIMD2(u0, 1), SIMD2(u1, 1), SIMD2(u1, 0)])
                }
            }
            if !faceCounts.isEmpty {
                do {
                    var swept = try MeshHandle.buildFromRaw(
                        id: mesh.meshID,
                        positions: positions,
                        faceCornerCounts: faceCounts,
                        faceVertexIndices: faceIndices,
                        cornerUVs: cornerUVs,
                        allowReadOnlyFallback: true
                    ).get().mesh
                    swept = try swept.recalculateNormals(outward: true).get().mesh
                    return .success(mesh: swept, diagnostics: [])
                } catch let err as PolyCoreError {
                    return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
                } catch {
                    return .failure(makeDiagnostic(modifier: modifier, code: "MOD_SCREW_ERR", message: error.localizedDescription, suggestedAction: "Adjust screw parameters."))
                }
            }
            // A stationary wire falls back to joining copies as well.
            guard hasJoinIDs else { return overflow() }
        }

        var accMesh: MeshHandle? = nil
        for s in 0..<copies {
            let t = Double(s) / Double(max(1, copies - (isClosedLoop ? 0 : 1)))
            let a = angleRad * t
            let off = screwOffset * t
            let rot: Quatd
            let tr: SIMD3<Double>
            switch axis {
            case .x:
                rot = Quatd(xyzw: SIMD4(sin(a * 0.5), 0, 0, cos(a * 0.5)))
                tr = SIMD3(off, 0, 0)
            case .y:
                rot = Quatd(xyzw: SIMD4(0, sin(a * 0.5), 0, cos(a * 0.5)))
                tr = SIMD3(0, off, 0)
            case .z:
                rot = Quatd(xyzw: SIMD4(0, 0, sin(a * 0.5), cos(a * 0.5)))
                tr = SIMD3(0, 0, off)
            }
            let xform = Transform(translation: tr, rotation: rot).matrix
            if let existing = accMesh {
                switch existing.join(secondary: mesh, secondaryToPrimary: xform) {
                case .success(let out): accMesh = out.mesh
                case .failure(let err): return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
                }
            } else {
                switch mesh.applyTransform(xform) {
                case .success(let out): accMesh = out.mesh
                case .failure(let err): return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
                }
            }
        }
        return .success(mesh: accMesh ?? mesh, diagnostics: [])
    }

    // MARK: - V2.3 Non-Destructive Deformer Evaluators

    private static func applySimpleDeform(
        mesh: MeshHandle,
        modifier: ModifierSpec,
        mode: SimpleDeformMode,
        axis: Axis3D,
        angleDegrees: Double,
        factor: Double
    ) -> StageOutcome {
        let verts = mesh.vertices
        guard !verts.isEmpty else { return .success(mesh: mesh, diagnostics: []) }
        let b = mesh.bounds
        guard b.isValid else { return .success(mesh: mesh, diagnostics: []) }

        let center = (b.min + b.max) * 0.5
        let extent = b.max - b.min

        // Map local coordinates into (u, v, w) where w is along the deform axis
        func toAxisFrame(_ p: SIMD3<Double>) -> SIMD3<Double> {
            switch axis {
            case .x: return SIMD3<Double>(p.y - center.y, p.z - center.z, p.x - center.x)
            case .y: return SIMD3<Double>(p.x - center.x, p.z - center.z, p.y - center.y)
            case .z: return SIMD3<Double>(p.x - center.x, p.y - center.y, p.z - center.z)
            }
        }
        func fromAxisFrame(_ q: SIMD3<Double>) -> SIMD3<Double> {
            switch axis {
            case .x: return SIMD3<Double>(q.z + center.x, q.x + center.y, q.y + center.z)
            case .y: return SIMD3<Double>(q.x + center.x, q.z + center.y, q.y + center.z)
            case .z: return SIMD3<Double>(q.x + center.x, q.y + center.y, q.z + center.z)
            }
        }

        let span: Double
        switch axis {
        case .x: span = max(1e-5, extent.x)
        case .y: span = max(1e-5, extent.y)
        case .z: span = max(1e-5, extent.z)
        }
        let angleRad = angleDegrees * .pi / 180.0

        var newPositions: [SIMD3<Double>] = []
        newPositions.reserveCapacity(verts.count)

        for v in verts {
            let p = SIMD3<Double>(v.position.x, v.position.y, v.position.z)
            let q = toAxisFrame(p) // q.z is in [-span/2, +span/2]
            let t = q.z / span     // normalized in [-0.5, +0.5]
            var dq = q

            switch mode {
            case .twist:
                let theta = t * angleRad
                let c = cos(theta), s = sin(theta)
                dq = SIMD3<Double>(q.x * c - q.y * s, q.x * s + q.y * c, q.z)

            case .bend:
                if abs(angleRad) > 1e-6 {
                    // Bend the axis (w) smoothly into a circular arc in the (u, w) plane
                    let bendRadius = span / angleRad
                    let theta = q.z / bendRadius
                    let r = bendRadius - q.x
                    let newU = bendRadius - r * cos(theta)
                    let newW = r * sin(theta)
                    dq = SIMD3<Double>(newU, q.y, newW)
                }

            case .taper:
                // Linear scale along u and v as a function of normalized height (t + 0.5) in [0, 1]
                let s = max(0.02, 1.0 + factor * (t + 0.5))
                dq = SIMD3<Double>(q.x * s, q.y * s, q.z)
            }
            newPositions.append(fromAxisFrame(dq))
        }

        return deformed(mesh, positions: newPositions, modifier: modifier)
    }

    private static func applyShaping(_ operation: ShapingModifier, to mesh: MeshHandle, modifier: ModifierSpec,
                                     scene: ModifierSceneContext?, within weights: [Float]?) -> StageOutcome {
        do {
            switch try (scene?.shaping ?? ShapingScene()).run(operation, on: mesh, seconds: scene?.timeSeconds ?? 0, within: weights) {
            case .unchanged: return .success(mesh: mesh, diagnostics: [])
            case .moved(let positions): return deformed(mesh, positions: positions, modifier: modifier)
            case .made(let result): return .success(mesh: result, diagnostics: [])
            }
        } catch {
            return .failure(makeErrorDiagnostic(modifier: modifier, error: error as? PolyCoreError ?? .invalidOperation(error.localizedDescription)))
        }
    }

    private static func applyNoiseDisplace(
        mesh: MeshHandle,
        modifier: ModifierSpec,
        strength: Double,
        scale: Double,
        octaves: Int,
        seed: UInt32
    ) -> StageOutcome {
        let verts = mesh.vertices
        guard !verts.isEmpty, abs(strength) > 1e-9 else { return .success(mesh: mesh, diagnostics: []) }
        let corners = mesh.corners
        let faces = mesh.faces

        // Accumulate smooth area-weighted vertex normals
        var normals = [SIMD3<Double>](repeating: .zero, count: verts.count)
        for f in faces {
            let start = Int(f.cornerStart), cnt = Int(f.cornerCount)
            guard cnt >= 3, start + cnt <= corners.count else { continue }
            guard let i0 = mesh.index(ofVertex: corners[start].vertexID),
                  let i1 = mesh.index(ofVertex: corners[start + 1].vertexID),
                  let i2 = mesh.index(ofVertex: corners[start + 2].vertexID) else { continue }
            let p0 = SIMD3<Double>(verts[i0].position.x, verts[i0].position.y, verts[i0].position.z)
            let p1 = SIMD3<Double>(verts[i1].position.x, verts[i1].position.y, verts[i1].position.z)
            let p2 = SIMD3<Double>(verts[i2].position.x, verts[i2].position.y, verts[i2].position.z)
            let fn = simd_cross(p1 - p0, p2 - p0)
            for k in 0..<cnt {
                if let vi = mesh.index(ofVertex: corners[start + k].vertexID) {
                    normals[vi] += fn
                }
            }
        }

        @Sendable func hash3(_ ix: Int, _ iy: Int, _ iz: Int, _ s: UInt32) -> Double {
            var h = UInt64(bitPattern: Int64(ix)) &* 374761393
            h &+= UInt64(bitPattern: Int64(iy)) &* 668265263
            h &+= UInt64(bitPattern: Int64(iz)) &* 2147483647
            h ^= UInt64(s) &* 1274126177
            h = (h ^ (h >> 13)) &* 1274126177
            h ^= (h >> 16)
            return Double(h & 0xFFFFFF) / Double(0xFFFFFF)
        }

        @Sendable func valueNoise3D(_ p: SIMD3<Double>, _ s: UInt32) -> Double {
            let fx = floor(p.x), fy = floor(p.y), fz = floor(p.z)
            // The lattice cannot be addressed at extreme coordinates, where the noise is constant.
            guard let ix = Int(exactly: fx), let iy = Int(exactly: fy), let iz = Int(exactly: fz) else { return 0 }
            let tx = p.x - fx, ty = p.y - fy, tz = p.z - fz
            let u = tx * tx * (3.0 - 2.0 * tx)
            let v = ty * ty * (3.0 - 2.0 * ty)
            let w = tz * tz * (3.0 - 2.0 * tz)

            let c000 = hash3(ix, iy, iz, s), c100 = hash3(ix &+ 1, iy, iz, s)
            let c010 = hash3(ix, iy &+ 1, iz, s), c110 = hash3(ix &+ 1, iy &+ 1, iz, s)
            let c001 = hash3(ix, iy, iz &+ 1, s), c101 = hash3(ix &+ 1, iy, iz &+ 1, s)
            let c011 = hash3(ix, iy &+ 1, iz &+ 1, s), c111 = hash3(ix &+ 1, iy &+ 1, iz &+ 1, s)

            let x00 = c000 + (c100 - c000) * u
            let x10 = c010 + (c110 - c010) * u
            let x01 = c001 + (c101 - c001) * u
            let x11 = c011 + (c111 - c011) * u
            let y0 = x00 + (x10 - x00) * v
            let y1 = x01 + (x11 - x01) * v
            return (y0 + (y1 - y0) * w) * 2.0 - 1.0
        }

        @Sendable func fbm(_ p: SIMD3<Double>) -> Double {
            var sum = 0.0, amp = 0.5, freq = scale, norm = 0.0
            for oct in 0..<octaves {
                sum += valueNoise3D(p * freq, seed &+ UInt32(oct * 1013)) * amp
                norm += amp
                freq *= 2.02
                amp *= 0.5
            }
            return norm > 0 ? sum / norm : 0.0
        }

        let positions = verts.map { SIMD3<Double>(pgVec3d: $0.position) }
        let chunk = 4096
        let chunks = ParallelWork.map(count: (positions.count + chunk - 1) / chunk) { [normals] block in
            (block * chunk..<min((block + 1) * chunk, positions.count)).map { i in
                let nLen = simd_length(normals[i])
                let n = nLen > 1e-9 ? (normals[i] / nLen) : SIMD3<Double>(0, 1, 0)
                return positions[i] + n * (fbm(positions[i]) * strength)
            }
        }
        let newPositions = Array(chunks.joined())
        return deformed(mesh, positions: newPositions, modifier: modifier)
    }

    /// Moves vertices in place where possible, which keeps IDs, edge marks, UV and color layers. Authored
    /// split normals need reconstruction, and quads or n-gons are triangulated so that no face can warp.
    private static func deformed(
        _ mesh: MeshHandle,
        positions: [SIMD3<Double>],
        modifier: ModifierSpec
    ) -> StageOutcome {
        if pg_mesh_supports_triangle_deform(mesh.rawRef) {
            if case .success(let result) = mesh.rebuildingWithPositions(positions) {
                return .success(mesh: result, diagnostics: [])
            }
        } else if mesh.hasCustomLayers || mesh.edges.contains(where: { $0.flags != 0 }), case .success(let split) = mesh.commitTriangulate(),
                  split.mesh.vertices.elementsEqual(mesh.vertices, by: { $0.id == $1.id }),
                  pg_mesh_supports_triangle_deform(split.mesh.rawRef),
                  case .success(let result) = split.mesh.rebuildingWithPositions(positions) {
            return .success(mesh: result, diagnostics: [])
        }
        return rebuildDeformedMesh(baseMesh: mesh, newPositions: positions, modifier: modifier)
    }

    private static func rebuildDeformedMesh(
        baseMesh: MeshHandle,
        newPositions: [SIMD3<Double>],
        modifier: ModifierSpec
    ) -> StageOutcome {
        let corners = baseMesh.corners
        let faces = baseMesh.faces
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var hasUV = false
        faceCounts.reserveCapacity(faces.count)
        faceIndices.reserveCapacity(corners.count)
        cornerUVs.reserveCapacity(corners.count)
        faceSlots.reserveCapacity(faces.count)

        var smoothTriIndices: [Int] = []
        // Emit triangles for faces that are quads/ngons so twisting/bending never fails planarity
        for f in faces {
            let start = Int(f.cornerStart), cnt = Int(f.cornerCount)
            guard cnt >= 3, start + cnt <= corners.count else { continue }
            let isSmooth = (f.flags & PG_FACE_SMOOTH.rawValue) != 0
            for k in 1..<(cnt - 1) {
                let c0 = corners[start]
                let c1 = corners[start + k]
                let c2 = corners[start + k + 1]
                if isSmooth { smoothTriIndices.append(faceCounts.count) }
                faceCounts.append(3)
                faceSlots.append(f.materialSlot)
                faceIndices.append(UInt32(baseMesh.index(ofVertex: c0.vertexID) ?? 0))
                faceIndices.append(UInt32(baseMesh.index(ofVertex: c1.vertexID) ?? 0))
                faceIndices.append(UInt32(baseMesh.index(ofVertex: c2.vertexID) ?? 0))
                cornerUVs.append(SIMD2<Float>(c0.uv.x, c0.uv.y))
                cornerUVs.append(SIMD2<Float>(c1.uv.x, c1.uv.y))
                cornerUVs.append(SIMD2<Float>(c2.uv.x, c2.uv.y))
                if (c0.flags & PG_CORNER_UNMAPPED_UV.rawValue) == 0 { hasUV = true }
            }
        }

        switch MeshHandle.buildFromRaw(
            id: baseMesh.meshID,
            positions: newPositions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: hasUV ? cornerUVs : nil,
            faceMaterialSlots: faceSlots,
            allowReadOnlyFallback: true
        ) {
        case .success(let built):
            if !smoothTriIndices.isEmpty, !built.mesh.isReadOnlyPreview {
                let rebuiltFaces = built.mesh.faces
                let smoothIDs = smoothTriIndices.compactMap { $0 < rebuiltFaces.count ? rebuiltFaces[$0].id : nil }
                if !smoothIDs.isEmpty, case .success(let smoothed) = built.mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true) {
                    return .success(mesh: smoothed.mesh, diagnostics: built.diagnostics)
                }
            }
            return .success(mesh: built.mesh, diagnostics: built.diagnostics)
        case .failure(let err):
            return .failure(makeErrorDiagnostic(modifier: modifier, error: err))
        }
    }

    private static func makeDiagnostic(
        modifier: ModifierSpec,
        code: String,
        message: String,
        suggestedAction: String,
        rawDetails: String? = nil
    ) -> DiagnosticItem {
        DiagnosticItem(
            code: code,
            severity: .error,
            message: message,
            targetEntity: modifier.id.uuidString,
            suggestedAction: suggestedAction,
            rawDetails: rawDetails
        )
    }

    private static func makePreflightDiagnostic(
        modifier: ModifierSpec,
        preflight: MeshPreflightResult,
        maxTriangles: UInt64,
        suggestedAction: String
    ) -> DiagnosticItem {
        let baseMessage = preflight.message.isEmpty ? preflight.status.description : preflight.message
        return DiagnosticItem(
            code: "MOD_PREFLIGHT_\(preflight.status.rawValue)",
            severity: .error,
            message: "Modifier '\(modifier.name)' rejected before allocation: \(baseMessage) (estimated \(preflight.estimatedBytes) bytes and \(preflight.estimatedTriangles) triangles, limit \(maxTriangles)).",
            targetEntity: modifier.id.uuidString,
            suggestedAction: suggestedAction,
            rawDetails: "status=\(preflight.status.description), estTriangles=\(preflight.estimatedTriangles), estVerts=\(preflight.estimatedVertices), estBytes=\(preflight.estimatedBytes), limit=\(maxTriangles)"
        )
    }

    private static func makeErrorDiagnostic(
        modifier: ModifierSpec,
        error: PolyCoreError
    ) -> DiagnosticItem {
        let message: String
        let rawDetails: String?
        let code: String
        switch error {
        case .geometryFailure(let status, let msg, let diags):
            code = "MOD_STAGE_\(status.rawValue)"
            message = "Modifier '\(modifier.name)' failed: \(msg)"
            rawDetails = diags.first?.rawDetails ?? "status=\(status.description)"
        default:
            code = "MOD_STAGE_ERROR"
            message = "Modifier '\(modifier.name)' failed: \(error.localizedDescription)"
            rawDetails = nil
        }
        return DiagnosticItem(
            code: code,
            severity: .error,
            message: message,
            targetEntity: modifier.id.uuidString,
            suggestedAction: "Adjust parameters on '\(modifier.name)' or disable it to let downstream modifiers evaluate.",
            rawDetails: rawDetails
        )
    }
}

extension MeshHandle {
    /// Position of a vertex in `vertices`, from the kernel's own index.
    func index(ofVertex id: UInt64) -> Int? {
        let index = pg_mesh_vertex_index(rawRef, id)
        return index == .max ? nil : Int(index)
    }
}
