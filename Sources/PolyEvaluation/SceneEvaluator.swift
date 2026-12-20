import Foundation
import os
import simd
import PolyCore
import PolyGeometry

// MARK: - Scene Evaluator & Content-Addressed Evaluation Cache (ARCH-02 / ARCH-03)

/// Thread-safe dependency-aware scene evaluator with content-addressed LRU caches for
/// modifier stack outputs and triangulated display meshes.
///
/// Invalidation guarantees (`ARCH-03`):
/// - Evaluated stacks are keyed by `(baseMeshHash, enabledModifierKey, quality, evaluatorVersion)`.
/// - Display meshes are keyed by `(evaluatedMeshHash)`.
/// - Transform-only, light, camera, and material edits incur ZERO mesh evaluations and ZERO display triangulations.
public final class SceneEvaluator: Sendable {
    public static let defaultMaxCacheBytes: Int = 512 * 1024 * 1024 // 512 MiB

    private struct StackCacheEntry: Sendable {
        let result: EvaluatedStackResult
        let evaluatedMeshHash: String
        let localBounds: BoundingBox3d
        let estimatedBytes: Int
        var lastAccess: UInt64
    }

    private struct DisplayCacheEntry: Sendable {
        let displayMesh: DisplayMeshHandle
        let triangleCount: Int
        let estimatedBytes: Int
        var lastAccess: UInt64
    }

    private struct CacheState: Sendable {
        var maxCacheBytes: Int
        var packetSerial: UInt64 = 0
        var accessClock: UInt64 = 0
        var stackCache: [String: StackCacheEntry] = [:]
        var displayCache: [String: DisplayCacheEntry] = [:]

        var estimatedTotalBytes: Int {
            let stackBytes = stackCache.values.reduce(0) { $0 + $1.estimatedBytes }
            let displayBytes = displayCache.values.reduce(0) { $0 + $1.estimatedBytes }
            return stackBytes + displayBytes
        }
    }

    private let state: OSAllocatedUnfairLock<CacheState>

    public init(maxCacheBytes: Int = defaultMaxCacheBytes) {
        self.state = OSAllocatedUnfairLock(initialState: CacheState(maxCacheBytes: max(0, maxCacheBytes)))
    }

    /// Current cache memory budget in bytes. Setting a smaller budget immediately evicts unreferenced LRU entries.
    public var maxCacheBytes: Int {
        get { state.withLock { $0.maxCacheBytes } }
        set {
            state.withLock { s in
                s.maxCacheBytes = max(0, newValue)
                Self.evictUnreferencedLRU(state: &s, protectedStackKeys: [], protectedDisplayKeys: [])
            }
        }
    }

    /// Clears all derived stack and display mesh caches.
    public func clearCaches() {
        state.withLock { s in
            s.stackCache.removeAll()
            s.displayCache.removeAll()
        }
    }

    /// Current cache residency snapshot.
    public func cacheSummary() -> (cachedStackCount: Int, cachedDisplayCount: Int, estimatedCacheBytes: Int) {
        state.withLock { s in
            (s.stackCache.count, s.displayCache.count, s.estimatedTotalBytes)
        }
    }

    // MARK: - Scene Evaluation Entry Points

    /// Evaluates a document snapshot at a specific integer `frame` (using clip FPS or 24 fps default).
    public func evaluate(
        snapshot: DocumentSnapshot,
        clipID: ClipID? = nil,
        frame: Int,
        quality: EvaluationQuality = .viewport,
        selection: SelectionState = SelectionState(),
        cameraOverride: CameraOverride? = nil,
        cameraObjectID: ObjectID? = nil,
        aspectRatio: Double? = nil,
        maxTriangles: Int = ModifierStackEvaluator.defaultMaxTriangles
    ) -> RenderPacket {
        let effectiveClipID = clipID ?? snapshot.renderSettings.activeClipID
        let fps = effectiveClipID.flatMap { snapshot.clips[$0]?.fps } ?? 24
        let tick = TimeClock.frameToTicks(frame: frame, fps: fps)
        return evaluate(
            snapshot: snapshot,
            clipID: effectiveClipID,
            tick: tick,
            quality: quality,
            selection: selection,
            cameraOverride: cameraOverride,
            cameraObjectID: cameraObjectID,
            aspectRatio: aspectRatio,
            maxTriangles: maxTriangles
        )
    }

    /// Evaluates an immutable `DocumentSnapshot` at `tick` into an immutable `RenderPacket`.
    /// Never holds the cache lock while running geometry evaluation or display triangulation.
    public func evaluate(
        snapshot: DocumentSnapshot,
        clipID: ClipID? = nil,
        tick: Int64 = 0,
        quality: EvaluationQuality = .viewport,
        selection: SelectionState = SelectionState(),
        cameraOverride: CameraOverride? = nil,
        cameraObjectID: ObjectID? = nil,
        aspectRatio: Double? = nil,
        maxTriangles: Int = ModifierStackEvaluator.defaultMaxTriangles
    ) -> RenderPacket {
        let startTime = CFAbsoluteTimeGetCurrent()

        let serial = state.withLock { s -> UInt64 in
            s.packetSerial &+= 1
            return s.packetSerial
        }

        // 1. Stateless functional pose & world hierarchy evaluation
        let animResult = AnimationEvaluator.evaluateWithDiagnostics(
            snapshot: snapshot,
            clipID: clipID,
            tick: tick
        )
        let pose = animResult.pose
        let worldMatrices: [ObjectID: simd_double4x4]
        let timeSeconds = TimeClock.ticksToSeconds(tick)
        var diagnostics = animResult.diagnostics
        let effectiveAspect = aspectRatio ?? snapshot.renderSettings.aspectRatio
        var evaluatedSkeletons: [EvaluatedSkeleton] = []
        var evaluatedSkeletonsByID: [SkeletonID: EvaluatedSkeleton] = [:]
        do {
            worldMatrices = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: snapshot, pose: pose)
            // Object targets must be final before FK and IK solve. Never expose a partially solved rig.
            for id in snapshot.skeletons.keys.sorted() {
                guard let skeleton = snapshot.skeletons[id] else { continue }
                let result = try SkinningEvaluator.checkedSkeleton(
                    skeleton, pose: pose, objectWorldMatrices: worldMatrices)
                evaluatedSkeletons.append(result)
                evaluatedSkeletonsByID[id] = result
            }
        } catch {
            let diagnostic = (error as? WorldEvaluationError)?.diagnostic ?? DiagnosticItem(
                code: "EVAL_INVALID_CONSTRAINT", severity: .error, message: error.localizedDescription)
            diagnostics.append(diagnostic)
            let camera = Self.resolveActiveCamera(snapshot: snapshot, pose: pose, worldMatrices: [:],
                cameraOverride: cameraOverride, cameraObjectID: nil, aspectRatio: effectiveAspect)
            return RenderPacket(
                documentID: snapshot.documentID, documentRevision: snapshot.revision, packetSerial: serial,
                evaluatedTick: tick, clipID: clipID, quality: quality, cameraPositionWorld: camera.position,
                activeCamera: camera, lights: [], environment: snapshot.environment, meshes: [:],
                instances: [], pickIDToObjectID: [:], materials: snapshot.materials, images: snapshot.images,
                sceneBounds: .empty, hasBlockingErrors: true, diagnostics: diagnostics,
                stats: EvaluationStats(lastEvaluationMilliseconds: (CFAbsoluteTimeGetCurrent() - startTime) * 1000),
                evaluatedPose: pose, worldMatrices: [:])
        }

        var hasBlockingErrors = animResult.hasErrors

        // 2. Resolve active camera (editor override, explicit cameraObjectID, renderSettings active camera, or fallback)
        let activeCamera = Self.resolveActiveCamera(
            snapshot: snapshot,
            pose: pose,
            worldMatrices: worldMatrices,
            cameraOverride: cameraOverride,
            cameraObjectID: cameraObjectID,
            aspectRatio: effectiveAspect
        )
        let cameraPosWorld = activeCamera.position

        // 3. Evaluate lights
        let lights = Self.evaluateLights(
            snapshot: snapshot,
            pose: pose,
            worldMatrices: worldMatrices,
            cameraPositionWorld: cameraPosWorld
        )

        // 4. Evaluate mesh instances using content-addressed stack & display caches
        var meshEvaluations = 0
        var meshCacheHits = 0
        var displayTriangulations = 0
        var displayCacheHits = 0
        var visibleTriangleCount = 0

        var packetMeshes: [String: EvaluatedRenderMesh] = [:]
        var instances: [RenderInstance] = []
        var pickIDToObjectID: [UInt32: ObjectID] = [:]
        var sceneBounds = BoundingBox3d.empty

        var protectedStackKeys = Set<String>()
        var protectedDisplayKeys = Set<String>()

        let selectedSet = Set(selection.selectedObjectIDs)
        var nextPickID: UInt32 = 1

        // Preserve authored object order for deterministic instance and pick ID ordering.
        let orderedObjectIDs = Self.orderedObjects(in: snapshot)

        for oid in orderedObjectIDs {
            guard let obj = snapshot.objects[oid] else { continue }
            guard case .mesh(let meshData) = obj.kind, let worldMatrix = worldMatrices[oid] else { continue }

            let viewportVisible = snapshot.effectiveViewportVisible(objectID: oid)
            let renderVisible = snapshot.effectiveRenderVisible(objectID: oid)
            let locked = snapshot.effectiveLocked(objectID: oid)
            let isSelected = selectedSet.contains(oid)
            let isActive = (selection.activeObjectID == oid)
            let relevantForOutput = (quality == .full) ? renderVisible : (viewportVisible || renderVisible)

            guard let baseMesh = snapshot.meshes[meshData.meshID] else {
                let diag = DiagnosticItem(
                    code: "EVAL_MISSING_MESH",
                    severity: .error,
                    message: "Object '\(obj.name)' references missing mesh \(meshData.meshID.uuidString).",
                    targetEntity: oid.uuidString,
                    suggestedAction: "Reassign a valid mesh or remove the broken object."
                )
                diagnostics.append(diag)
                if relevantForOutput {
                    hasBlockingErrors = true
                }
                continue
            }

            // 4.0 Apply shape keys and skeletal skinning before modifier stack evaluation
            let evalSkeleton = meshData.skinBinding.flatMap { evaluatedSkeletonsByID[$0.skeletonID] }
            let sourceSkeleton = meshData.skinBinding.flatMap { snapshot.skeletons[$0.skeletonID] }
            let hasActiveShapeKeys = meshData.shapeKeys.contains { key in
                let w = pose.shapeKeyWeights[key.id] ?? key.weight
                return w.isFinite && abs(w) > 1e-9 && !key.vertexDeltas.isEmpty
            }
            let hasActiveSkinning = (meshData.skinBinding != nil && evalSkeleton != nil && !(meshData.skinBinding?.vertexWeights.isEmpty ?? true))
            let effectiveBaseMesh: MeshHandle
            if hasActiveShapeKeys || hasActiveSkinning {
                effectiveBaseMesh = SkinningEvaluator.deformMesh(
                    baseMesh: baseMesh,
                    meshWorldMatrix: worldMatrix,
                    shapeKeys: meshData.shapeKeys,
                    skinBinding: meshData.skinBinding,
                    evaluatedSkeleton: evalSkeleton,
                    pose: pose,
                    skeleton: sourceSkeleton
                )
            } else {
                effectiveBaseMesh = baseMesh
            }

            // 4a. Evaluate or retrieve procedural geometry graph + modifier stack from content-addressed cache
            let baseMeshHash = effectiveBaseMesh.contentHashHex
            let stackKeyBaseHash: String
            if let geoGraph = meshData.geometryGraph {
                let graphHash = GeometryNodeEvaluator.graphContentHash(geoGraph)
                stackKeyBaseHash = "\(baseMeshHash):geograph:\(graphHash)"
            } else {
                stackKeyBaseHash = baseMeshHash
            }
            // V9.0/V9.3 Build live ModifierSceneContext if any enabled Boolean or ParticleEmitter modifier needs live targets/time
            let modSceneCtx: ModifierSceneContext? = {
                var neededIDs: [ObjectID] = []
                var needsTime = false
                for mod in meshData.modifiers where mod.enabled {
                    switch mod.kind {
                    case .boolean(_, let tid):
                        if let tid, tid != oid { neededIDs.append(tid) }
                    case .particleEmitter:
                        needsTime = true
                    default:
                        break
                    }
                }
                guard !neededIDs.isEmpty || needsTime else { return nil }
                var targets: [ObjectID: ModifierTargetMeshInfo] = [:]
                for tid in neededIDs {
                    if let targetObj = snapshot.objects[tid],
                       case .mesh(let tMeshData) = targetObj.kind,
                       let tMesh = snapshot.meshes[tMeshData.meshID],
                       let tWorld = worldMatrices[tid] {
                        targets[tid] = ModifierTargetMeshInfo(
                            mesh: tMesh,
                            worldMatrix: tWorld,
                            meshHash: tMesh.contentHashHex
                        )
                    }
                }
                return ModifierSceneContext(hostWorldMatrix: worldMatrix, targets: targets, timeSeconds: timeSeconds)
            }()

            let stackKey = ModifierStackEvaluator.contentKey(
                baseMeshHash: stackKeyBaseHash,
                modifiers: meshData.modifiers,
                quality: quality,
                sceneContext: modSceneCtx
            )
            protectedStackKeys.insert(stackKey)

            let stackLookup = lookupStackCache(key: stackKey)
            let stackResult: EvaluatedStackResult
            let evaluatedMeshHash: String
            let localBounds: BoundingBox3d

            if let hit = stackLookup {
                meshCacheHits += 1
                stackResult = hit.result.remapped(for: meshData.modifiers)
                evaluatedMeshHash = hit.evaluatedMeshHash
                localBounds = hit.localBounds
            } else {
                meshEvaluations += 1
                let evaluated: EvaluatedStackResult
                if let geoGraph = meshData.geometryGraph {
                    switch GeometryNodeEvaluator.evaluate(
                        graph: geoGraph,
                        inputMesh: effectiveBaseMesh,
                        maxTriangles: maxTriangles
                    ) {
                    case .success(let geoResult):
                        let modResult = ModifierStackEvaluator.evaluate(
                            baseMesh: geoResult.mesh,
                            modifiers: meshData.modifiers,
                            quality: quality,
                            maxTriangles: maxTriangles,
                            sceneContext: modSceneCtx
                        )
                        if geoResult.diagnostics.isEmpty && modResult.contentKey == stackKey {
                            evaluated = modResult
                        } else {
                            var combinedDiags = geoResult.diagnostics
                            combinedDiags.append(contentsOf: modResult.allDiagnostics)
                            evaluated = EvaluatedStackResult(
                                mesh: modResult.mesh,
                                baseCage: effectiveBaseMesh,
                                isValid: modResult.isValid,
                                firstFailingModifierID: modResult.firstFailingModifierID,
                                failingEnabledStageIndex: modResult.failingEnabledStageIndex,
                                stageDiagnostics: modResult.stageDiagnostics,
                                allDiagnostics: combinedDiags,
                                usedViewportReducedLevel: modResult.usedViewportReducedLevel,
                                triangleCount: modResult.triangleCount,
                                contentKey: stackKey
                            )
                        }
                    case .failure(let geoErr):
                        let failDiag = DiagnosticItem(
                            code: "GEONODE_EVAL_FAILED",
                            severity: .error,
                            message: "Geometry node graph '\(geoGraph.name)' on '\(obj.name)' failed: \(geoErr.localizedDescription)",
                            targetEntity: oid.uuidString,
                            suggestedAction: "Inspect geometry node links and parameters to resolve cycles or invalid inputs."
                        )
                        evaluated = EvaluatedStackResult(
                            mesh: effectiveBaseMesh,
                            baseCage: effectiveBaseMesh,
                            isValid: false,
                            allDiagnostics: [failDiag],
                            triangleCount: ModifierStackEvaluator.derivedTriangleCount(of: effectiveBaseMesh),
                            contentKey: stackKey
                        )
                    }
                } else {
                    evaluated = ModifierStackEvaluator.evaluate(
                        baseMesh: effectiveBaseMesh,
                        modifiers: meshData.modifiers,
                        quality: quality,
                        maxTriangles: maxTriangles,
                        sceneContext: modSceneCtx
                    )
                }
                let evalHash = evaluated.mesh.contentHashHex
                let bounds = evaluated.mesh.bounds
                storeStackCache(
                    key: stackKey,
                    result: evaluated,
                    evaluatedMeshHash: evalHash,
                    localBounds: bounds
                )
                stackResult = evaluated
                evaluatedMeshHash = evalHash
                localBounds = bounds
            }

            if !stackResult.allDiagnostics.isEmpty {
                diagnostics.append(contentsOf: stackResult.allDiagnostics)
            }
            if !stackResult.isValid && relevantForOutput {
                hasBlockingErrors = true
            }

            // 4b. Retrieve or build DisplayMeshHandle keyed by evaluatedMeshHash
            protectedDisplayKeys.insert(evaluatedMeshHash)
            let renderMesh: EvaluatedRenderMesh
            if let existing = packetMeshes[stackKey] {
                // Linked instance within the same packet: hits display cache too!
                if touchDisplayCache(meshHash: evaluatedMeshHash) {
                    displayCacheHits += 1
                }
                renderMesh = existing
            } else {
                guard let displayOutcome = resolveDisplayMesh(
                    mesh: stackResult.mesh,
                    meshHash: evaluatedMeshHash,
                    displayTriangulations: &displayTriangulations,
                    displayCacheHits: &displayCacheHits,
                    diagnostics: &diagnostics
                ) else {
                    if relevantForOutput {
                        hasBlockingErrors = true
                    }
                    continue
                }

                let built = EvaluatedRenderMesh(
                    contentKey: stackKey,
                    evaluatedMeshHash: evaluatedMeshHash,
                    meshHandle: stackResult.mesh,
                    displayMesh: displayOutcome.displayMesh,
                    localBounds: localBounds,
                    triangleCount: displayOutcome.triangleCount,
                    vertexCount: stackResult.mesh.vertexCount,
                    isReadOnlyPreview: stackResult.mesh.isReadOnlyPreview
                )
                packetMeshes[stackKey] = built
                renderMesh = built
            }

            // 4c. Optional base edit cage in viewport mode when modifiers are active or failing
            let hasEnabledModifiers = meshData.modifiers.contains(where: \.enabled)
            var editCageKey: String? = nil
            if quality == .viewport && hasEnabledModifiers && ((isActive && selection.mode == .edit) || !stackResult.isValid) {
                let rawBaseMeshHash = baseMesh.contentHashHex
                let cageKey = ModifierStackEvaluator.contentKey(
                    baseMeshHash: rawBaseMeshHash,
                    modifiers: [],
                    quality: .viewport
                )
                protectedDisplayKeys.insert(rawBaseMeshHash)
                if packetMeshes[cageKey] == nil {
                    if let cageDisplay = resolveDisplayMesh(
                        mesh: baseMesh,
                        meshHash: rawBaseMeshHash,
                        displayTriangulations: &displayTriangulations,
                        displayCacheHits: &displayCacheHits,
                        diagnostics: &diagnostics
                    ) {
                        packetMeshes[cageKey] = EvaluatedRenderMesh(
                            contentKey: cageKey,
                            evaluatedMeshHash: rawBaseMeshHash,
                            meshHandle: baseMesh,
                            displayMesh: cageDisplay.displayMesh,
                            localBounds: baseMesh.bounds,
                            triangleCount: cageDisplay.triangleCount,
                            vertexCount: baseMesh.vertexCount,
                            isReadOnlyPreview: baseMesh.isReadOnlyPreview
                        )
                    }
                }
                if packetMeshes[cageKey] != nil {
                    editCageKey = cageKey
                }
            }

            // 4d. Check material & texture resource health for relevant instances
            for slot in meshData.materialSlots {
                guard let matID = slot else { continue }
                guard let mat = snapshot.materials[matID] else {
                    let diag = DiagnosticItem(
                        code: "EVAL_MISSING_MATERIAL",
                        severity: quality == .full ? .error : .warning,
                        message: "Object '\(obj.name)' references missing material \(matID.uuidString).",
                        targetEntity: oid.uuidString,
                        suggestedAction: "Assign a valid material to the material slot."
                    )
                    diagnostics.append(diag)
                    if quality == .full && renderVisible {
                        hasBlockingErrors = true
                    }
                    continue
                }
                for imgID in mat.referencedImageIDs.sorted() {
                    if let img = snapshot.images[imgID] {
                        if img.isMissingOrCorrupt {
                            let diag = DiagnosticItem(
                                code: "EVAL_CORRUPT_IMAGE",
                                severity: quality == .full ? .error : .warning,
                                message: "Material '\(mat.name)' on '\(obj.name)' uses missing or corrupt image '\(img.name)'.",
                                targetEntity: imgID.uuidString,
                                suggestedAction: "Relink or replace the missing image resource before final output."
                            )
                            diagnostics.append(diag)
                            if quality == .full && renderVisible {
                                hasBlockingErrors = true
                            }
                        }
                    } else {
                        let diag = DiagnosticItem(
                            code: "EVAL_MISSING_IMAGE",
                            severity: quality == .full ? .error : .warning,
                            message: "Material '\(mat.name)' on '\(obj.name)' references missing image \(imgID.uuidString).",
                            targetEntity: imgID.uuidString,
                            suggestedAction: "Relink or remove the missing texture binding."
                        )
                        diagnostics.append(diag)
                        if quality == .full && renderVisible {
                            hasBlockingErrors = true
                        }
                    }
                }
            }

            // 4e. Build instance transform data (Double world + Float camera-relative + inverse-transpose normal)
            let cameraRelModel = RenderMathHelpers.cameraRelativeModelMatrix(
                worldMatrix: worldMatrix,
                cameraPositionWorld: cameraPosWorld
            )
            let normalMat = RenderMathHelpers.normalMatrix(worldMatrix: worldMatrix)
            let det = simd_determinant(worldMatrix.upperLeft3x3)
            let hasNegativeScale = det.isFinite && det < 0.0
            let worldBounds = localBounds.transformed(by: worldMatrix)

            let visibleInMode = (quality == .full) ? renderVisible : viewportVisible
            if visibleInMode {
                visibleTriangleCount += renderMesh.triangleCount
                if worldBounds.isValid {
                    sceneBounds = sceneBounds.union(worldBounds)
                }
            }

            let pickID = nextPickID
            nextPickID &+= 1
            pickIDToObjectID[pickID] = oid

            instances.append(RenderInstance(
                objectID: oid,
                pickID: pickID,
                name: obj.name,
                contentKey: stackKey,
                worldMatrix: worldMatrix,
                cameraRelativeModelMatrix: cameraRelModel,
                normalMatrix: normalMat,
                hasNegativeScale: hasNegativeScale,
                worldBounds: worldBounds,
                materialSlots: meshData.materialSlots,
                viewportVisible: viewportVisible,
                renderVisible: renderVisible,
                locked: locked,
                isSelected: isSelected,
                isActive: isActive,
                hasInvalidModifier: !stackResult.isValid,
                firstFailingModifierID: stackResult.firstFailingModifierID,
                usedReducedViewportLevel: stackResult.usedViewportReducedLevel,
                editCageContentKey: editCageKey
            ))
        }

        // 5. Evict unreferenced derived cache entries if budget exceeded and snapshot residency stats
        let finalProtectedStackKeys = protectedStackKeys
        let finalProtectedDisplayKeys = protectedDisplayKeys
        let (cachedMeshCount, estimatedCacheBytes) = state.withLock { s -> (Int, Int) in
            Self.evictUnreferencedLRU(
                state: &s,
                protectedStackKeys: finalProtectedStackKeys,
                protectedDisplayKeys: finalProtectedDisplayKeys
            )
            return (s.stackCache.count, s.estimatedTotalBytes)
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
        let stats = EvaluationStats(
            meshEvaluations: meshEvaluations,
            meshCacheHits: meshCacheHits,
            displayTriangulations: displayTriangulations,
            displayCacheHits: displayCacheHits,
            lastEvaluationMilliseconds: elapsedMs,
            visibleTriangleCount: visibleTriangleCount,
            cachedMeshCount: cachedMeshCount,
            estimatedCacheBytes: estimatedCacheBytes
        )

        return RenderPacket(
            documentID: snapshot.documentID,
            documentRevision: snapshot.revision,
            packetSerial: serial,
            evaluatedTick: tick,
            clipID: clipID,
            quality: quality,
            cameraPositionWorld: cameraPosWorld,
            activeCamera: activeCamera,
            lights: lights,
            environment: snapshot.environment,
            meshes: packetMeshes,
            instances: instances,
            pickIDToObjectID: pickIDToObjectID,
            materials: snapshot.materials,
            images: snapshot.images,
            sceneBounds: sceneBounds,
            hasBlockingErrors: hasBlockingErrors,
            diagnostics: diagnostics,
            stats: stats,
            evaluatedPose: pose,
            worldMatrices: worldMatrices,
            skeletons: evaluatedSkeletons
        )
    }

    // MARK: - Frustum Culling (REND-01, Metal NDC z in [0, 1])

    /// Returns instances visible for `forRender` (render visibility vs viewport visibility) whose
    /// world-space AABB intersects the frustum defined by `viewProj` (Metal NDC: `x,y in [-1,1], z in [0,1]`).
    public func frustumCulledInstances(
        in packet: RenderPacket,
        viewProj: simd_double4x4,
        forRender: Bool = false
    ) -> [RenderInstance] {
        Self.frustumCulledInstances(in: packet, viewProj: viewProj, forRender: forRender)
    }

    public static func frustumCulledInstances(
        in packet: RenderPacket,
        viewProj: simd_double4x4,
        forRender: Bool = false
    ) -> [RenderInstance] {
        guard viewProj.isFinite else {
            return packet.instances.filter { forRender ? $0.renderVisible : $0.viewportVisible }
        }

        // Extract rows of column-major matrix `viewProj`.
        let r0 = SIMD4<Double>(viewProj.columns.0.x, viewProj.columns.1.x, viewProj.columns.2.x, viewProj.columns.3.x)
        let r1 = SIMD4<Double>(viewProj.columns.0.y, viewProj.columns.1.y, viewProj.columns.2.y, viewProj.columns.3.y)
        let r2 = SIMD4<Double>(viewProj.columns.0.z, viewProj.columns.1.z, viewProj.columns.2.z, viewProj.columns.3.z)
        let r3 = SIMD4<Double>(viewProj.columns.0.w, viewProj.columns.1.w, viewProj.columns.2.w, viewProj.columns.3.w)

        // Inward-pointing frustum half-spaces for Metal clip space:
        // -w <= x <= w, -w <= y <= w, 0 <= z <= w
        let planes: [SIMD4<Double>] = [
            r3 + r0, // Left:   x + w >= 0
            r3 - r0, // Right:  w - x >= 0
            r3 + r1, // Bottom: y + w >= 0
            r3 - r1, // Top:    w - y >= 0
            r2,      // Near:   z >= 0 (Metal NDC)
            r3 - r2  // Far:    w - z >= 0
        ]

        return packet.instances.filter { instance in
            let isVisible = forRender ? instance.renderVisible : instance.viewportVisible
            guard isVisible else { return false }
            let bounds = instance.worldBounds
            guard bounds.isValid else { return false }

            for plane in planes {
                // Positive vertex (corner most aligned with inward plane normal)
                let px = plane.x >= 0.0 ? bounds.max.x : bounds.min.x
                let py = plane.y >= 0.0 ? bounds.max.y : bounds.min.y
                let pz = plane.z >= 0.0 ? bounds.max.z : bounds.min.z
                if plane.x * px + plane.y * py + plane.z * pz + plane.w < 0.0 {
                    return false
                }
            }
            return true
        }
    }

    // MARK: - Internal Cache Operations

    private func lookupStackCache(key: String) -> (result: EvaluatedStackResult, evaluatedMeshHash: String, localBounds: BoundingBox3d)? {
        state.withLock { s in
            guard var entry = s.stackCache[key] else { return nil }
            s.accessClock &+= 1
            entry.lastAccess = s.accessClock
            s.stackCache[key] = entry
            return (entry.result, entry.evaluatedMeshHash, entry.localBounds)
        }
    }

    private func storeStackCache(
        key: String,
        result: EvaluatedStackResult,
        evaluatedMeshHash: String,
        localBounds: BoundingBox3d
    ) {
        let bytes = max(64, result.mesh.estimatedMemoryBytes)
        state.withLock { s in
            s.accessClock &+= 1
            s.stackCache[key] = StackCacheEntry(
                result: result,
                evaluatedMeshHash: evaluatedMeshHash,
                localBounds: localBounds,
                estimatedBytes: bytes,
                lastAccess: s.accessClock
            )
        }
    }

    private func touchDisplayCache(meshHash: String) -> Bool {
        state.withLock { s in
            guard var entry = s.displayCache[meshHash] else { return false }
            s.accessClock &+= 1
            entry.lastAccess = s.accessClock
            s.displayCache[meshHash] = entry
            return true
        }
    }

    private func resolveDisplayMesh(
        mesh: MeshHandle,
        meshHash: String,
        displayTriangulations: inout Int,
        displayCacheHits: inout Int,
        diagnostics: inout [DiagnosticItem]
    ) -> (displayMesh: DisplayMeshHandle, triangleCount: Int)? {
        let cached: (DisplayMeshHandle, Int)? = state.withLock { s in
            guard var entry = s.displayCache[meshHash] else { return nil }
            s.accessClock &+= 1
            entry.lastAccess = s.accessClock
            s.displayCache[meshHash] = entry
            return (entry.displayMesh, entry.triangleCount)
        }
        if let hit = cached {
            displayCacheHits += 1
            return hit
        }

        // Cache miss: triangulate outside the lock!
        displayTriangulations += 1
        switch mesh.triangulateDisplay() {
        case .success(let output):
            if !output.diagnostics.isEmpty {
                diagnostics.append(contentsOf: output.diagnostics)
            }
            let dm = output.displayMesh
            let triCount = dm.indexCount / 3
            let bytes = Self.estimateDisplayBytes(dm)
            state.withLock { s in
                s.accessClock &+= 1
                s.displayCache[meshHash] = DisplayCacheEntry(
                    displayMesh: dm,
                    triangleCount: triCount,
                    estimatedBytes: bytes,
                    lastAccess: s.accessClock
                )
            }
            return (dm, triCount)

        case .failure(let err):
            diagnostics.append(DiagnosticItem(
                code: "EVAL_TRIANGULATION_FAILED",
                severity: .error,
                message: "Display triangulation failed: \(err.localizedDescription)",
                suggestedAction: "Inspect and repair degenerate or non-manifold mesh faces."
            ))
            return nil
        }
    }

    private static func estimateDisplayBytes(_ dm: DisplayMeshHandle) -> Int {
        let vBytes = dm.vertexCount * MemoryLayout<PGDisplayVertex>.stride
        let iBytes = (dm.indexCount + dm.wireIndexCount) * MemoryLayout<UInt32>.stride
        let sBytes = dm.submeshCount * MemoryLayout<PGDisplaySubmesh>.stride
        return max(64, vBytes + iBytes + sBytes)
    }

    /// Evicts least-recently-used unreferenced entries until `estimatedTotalBytes <= maxCacheBytes`.
    private static func evictUnreferencedLRU(
        state: inout CacheState,
        protectedStackKeys: Set<String>,
        protectedDisplayKeys: Set<String>
    ) {
        var totalBytes = state.estimatedTotalBytes
        guard totalBytes > state.maxCacheBytes else { return }

        enum CandidateKind {
            case stack(String)
            case display(String)
        }

        var candidates: [(kind: CandidateKind, lastAccess: UInt64, bytes: Int)] = []
        for (key, entry) in state.stackCache where !protectedStackKeys.contains(key) {
            candidates.append((.stack(key), entry.lastAccess, entry.estimatedBytes))
        }
        for (key, entry) in state.displayCache where !protectedDisplayKeys.contains(key) {
            candidates.append((.display(key), entry.lastAccess, entry.estimatedBytes))
        }

        // Oldest accesses evicted first.
        candidates.sort { $0.lastAccess < $1.lastAccess }

        for candidate in candidates {
            guard totalBytes > state.maxCacheBytes else { break }
            switch candidate.kind {
            case .stack(let key):
                if let removed = state.stackCache.removeValue(forKey: key) {
                    totalBytes -= removed.estimatedBytes
                }
            case .display(let key):
                if let removed = state.displayCache.removeValue(forKey: key) {
                    totalBytes -= removed.estimatedBytes
                }
            }
        }
    }

    // MARK: - Scene Camera & Light Extraction

    private static func orderedObjects(in snapshot: DocumentSnapshot) -> [ObjectID] {
        var result: [ObjectID] = []
        result.reserveCapacity(snapshot.objects.count)
        var seen = Set<ObjectID>()
        seen.reserveCapacity(snapshot.objects.count)

        for oid in snapshot.objectOrder where snapshot.objects[oid] != nil {
            if seen.insert(oid).inserted {
                result.append(oid)
            }
        }
        if result.count < snapshot.objects.count {
            for oid in snapshot.objects.keys.sorted() {
                if seen.insert(oid).inserted {
                    result.append(oid)
                }
            }
        }
        return result
    }

    private static func resolveActiveCamera(
        snapshot: DocumentSnapshot,
        pose: EvaluatedPose,
        worldMatrices: [ObjectID: simd_double4x4],
        cameraOverride: CameraOverride?,
        cameraObjectID: ObjectID?,
        aspectRatio: Double
    ) -> EvaluatedCamera {
        let safeAspect = max(aspectRatio, 1e-6)

        if let override = cameraOverride {
            let v = override.viewMatrix
            let up = SIMD3<Double>(v.columns.0.y, v.columns.1.y, v.columns.2.y).normalized() ?? SIMD3<Double>(0, 1, 0)
            let forward = SIMD3<Double>(-v.columns.0.z, -v.columns.1.z, -v.columns.2.z).normalized() ?? SIMD3<Double>(0, 0, -1)
            let projMatrix: simd_double4x4
            switch override.projection {
            case .perspective(let fl):
                projMatrix = CameraMath.perspective(focalLengthMM: fl, aspectRatio: override.aspectRatio, near: override.near, far: override.far)
            case .orthographic(let width):
                projMatrix = CameraMath.orthographic(width: width, aspectRatio: override.aspectRatio, near: override.near, far: override.far)
            }
            return EvaluatedCamera(
                objectID: nil,
                name: override.name,
                position: override.position,
                forward: forward,
                up: up,
                viewMatrix: v,
                projMatrix: projMatrix,
                projection: override.projection,
                near: override.near,
                far: override.far,
                aspectRatio: override.aspectRatio,
                showSafeFrame: override.showSafeFrame
            )
        }

        // Resolve scene camera object
        let resolvedCameraID: ObjectID? = {
            if let explicit = cameraObjectID, snapshot.objects[explicit]?.kind.cameraData != nil {
                return explicit
            }
            if let active = snapshot.renderSettings.activeCameraID, snapshot.objects[active]?.kind.cameraData != nil {
                return active
            }
            return orderedObjects(in: snapshot).first { snapshot.objects[$0]?.kind.cameraData != nil }
        }()

        if let camID = resolvedCameraID,
           let camObj = snapshot.objects[camID],
           let worldMat = worldMatrices[camID],
           case .camera(let camData) = camObj.kind {
            let pos = SIMD3<Double>(worldMat.columns.3.x, worldMat.columns.3.y, worldMat.columns.3.z)

            let rawRight = SIMD3<Double>(worldMat.columns.0.x, worldMat.columns.0.y, worldMat.columns.0.z).normalized() ?? SIMD3<Double>(1, 0, 0)
            let rawUp = SIMD3<Double>(worldMat.columns.1.x, worldMat.columns.1.y, worldMat.columns.1.z).normalized() ?? SIMD3<Double>(0, 1, 0)
            let back = SIMD3<Double>(worldMat.columns.2.x, worldMat.columns.2.y, worldMat.columns.2.z).normalized() ?? SIMD3<Double>(0, 0, 1)

            let xAxis = simd_cross(rawUp, back).normalized() ?? rawRight
            let yAxis = simd_cross(back, xAxis).normalized() ?? rawUp
            let forward = -back

            let viewMatrix = simd_double4x4(columns: (
                SIMD4<Double>(xAxis.x, yAxis.x, back.x, 0.0),
                SIMD4<Double>(xAxis.y, yAxis.y, back.y, 0.0),
                SIMD4<Double>(xAxis.z, yAxis.z, back.z, 0.0),
                SIMD4<Double>(-simd_dot(xAxis, pos), -simd_dot(yAxis, pos), -simd_dot(back, pos), 1.0)
            ))

            let evaluatedProjection: CameraProjection
            switch camData.projection {
            case .perspective(let restFL):
                let animatedFL = pose.cameraFocalLengths[camID] ?? restFL
                evaluatedProjection = .perspective(focalLengthMM: animatedFL)
            case .orthographic(let width):
                evaluatedProjection = .orthographic(width: width)
            }

            let projMatrix: simd_double4x4
            switch evaluatedProjection {
            case .perspective(let fl):
                projMatrix = CameraMath.perspective(focalLengthMM: fl, aspectRatio: safeAspect, near: camData.nearClip, far: camData.farClip)
            case .orthographic(let width):
                projMatrix = CameraMath.orthographic(width: width, aspectRatio: safeAspect, near: camData.nearClip, far: camData.farClip)
            }

            return EvaluatedCamera(
                objectID: camID,
                name: camObj.name,
                position: pos,
                forward: forward,
                up: yAxis,
                viewMatrix: viewMatrix,
                projMatrix: projMatrix,
                projection: evaluatedProjection,
                near: camData.nearClip,
                far: camData.farClip,
                aspectRatio: safeAspect,
                showSafeFrame: camData.showSafeFrame
            )
        }

        // Fallback default perspective camera when the scene contains no camera object.
        let eye = SIMD3<Double>(4.0, 3.0, 6.0)
        let target = SIMD3<Double>.zero
        let viewMatrix = CameraMath.lookAt(eye: eye, target: target)
        let projMatrix = CameraMath.perspective(focalLengthMM: 36.0, aspectRatio: safeAspect, near: 0.05, far: 1000.0)
        let forward = (target - eye).normalized() ?? SIMD3<Double>(0, 0, -1)
        let up = SIMD3<Double>(viewMatrix.columns.0.y, viewMatrix.columns.1.y, viewMatrix.columns.2.y).normalized() ?? SIMD3<Double>(0, 1, 0)
        return EvaluatedCamera(
            objectID: nil,
            name: "Default Camera",
            position: eye,
            forward: forward,
            up: up,
            viewMatrix: viewMatrix,
            projMatrix: projMatrix,
            projection: .perspective(focalLengthMM: 36.0),
            near: 0.05,
            far: 1000.0,
            aspectRatio: safeAspect,
            showSafeFrame: false
        )
    }

    private static func evaluateLights(
        snapshot: DocumentSnapshot,
        pose: EvaluatedPose,
        worldMatrices: [ObjectID: simd_double4x4],
        cameraPositionWorld: SIMD3<Double>
    ) -> [EvaluatedLight] {
        var result: [EvaluatedLight] = []
        for oid in orderedObjects(in: snapshot) {
            guard let obj = snapshot.objects[oid],
                  case .light(let lightData) = obj.kind,
                  let worldMat = worldMatrices[oid] else { continue }

            let worldPos = SIMD3<Double>(worldMat.columns.3.x, worldMat.columns.3.y, worldMat.columns.3.z)
            let relPos = SIMD3<Float>(
                Float(worldPos.x - cameraPositionWorld.x),
                Float(worldPos.y - cameraPositionWorld.y),
                Float(worldPos.z - cameraPositionWorld.z)
            )
            // Lights shine along local -Z (matching cameras and glTF KHR_lights_punctual).
            let worldDir = worldMat.transformDirection(SIMD3<Double>(0, 0, -1)).normalized() ?? SIMD3<Double>(0, -1, 0)
            let worldRight = worldMat.transformDirection(SIMD3<Double>(1, 0, 0)).normalized() ?? SIMD3<Double>(1, 0, 0)
            let worldUp = worldMat.transformDirection(SIMD3<Double>(0, 1, 0)).normalized() ?? SIMD3<Double>(0, 1, 0)
            let intensity = pose.lightIntensities[oid] ?? lightData.intensity

            let innerCos: Double
            let outerCos: Double
            var areaW: Double = 0.0
            var areaH: Double = 0.0
            switch lightData.kind {
            case .directional, .point:
                innerCos = 1.0
                outerCos = 0.0
            case .spot(let innerDeg, let outerDeg):
                let clampedInner = min(max(innerDeg, 0.0), 180.0)
                let clampedOuter = min(max(max(outerDeg, clampedInner), 0.0), 180.0)
                innerCos = cos(clampedInner * .pi / 180.0)
                outerCos = cos(clampedOuter * .pi / 180.0)
            case .area(let width, let height):
                innerCos = 1.0
                outerCos = 0.0
                areaW = max(1e-4, width)
                areaH = max(1e-4, height)
            }

            result.append(EvaluatedLight(
                objectID: oid,
                name: obj.name,
                kind: lightData.kind,
                worldPosition: worldPos,
                cameraRelativePosition: relPos,
                worldDirection: worldDir,
                worldRight: worldRight,
                worldUp: worldUp,
                linearColor: lightData.color,
                intensity: intensity,
                range: lightData.range,
                innerCosine: innerCos,
                outerCosine: outerCos,
                areaWidth: areaW,
                areaHeight: areaH,
                castsShadows: lightData.castsShadows,
                viewportVisible: snapshot.effectiveViewportVisible(objectID: oid),
                renderVisible: snapshot.effectiveRenderVisible(objectID: oid)
            ))
        }
        return result
    }
}
