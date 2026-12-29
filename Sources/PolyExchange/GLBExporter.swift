import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyGeometry

// MARK: - Top-Level Forwarding Helpers

public func preflightGLBExport(
    snapshot: DocumentSnapshot,
    options: GLBExportOptions = GLBExportOptions()
) -> ExchangeConversionReport {
    GLBExporter.preflightGLBExport(snapshot: snapshot, options: options)
}

public func exportGLB(
    snapshot: DocumentSnapshot,
    options: GLBExportOptions = GLBExportOptions()
) throws -> (data: Data, report: ExchangeConversionReport) {
    try GLBExporter.exportGLB(snapshot: snapshot, options: options)
}

public func exportGLB(
    snapshot: DocumentSnapshot,
    to url: URL,
    options: GLBExportOptions = GLBExportOptions()
) throws -> ExchangeConversionReport {
    try GLBExporter.exportGLB(snapshot: snapshot, to: url, options: options)
}

// MARK: - GLBExporter (IO-01)

public enum GLBExporter {
    public static let glbMagic: UInt32 = 0x46546C67        // "glTF"
    public static let glbVersion: UInt32 = 2
    public static let chunkTypeJSON: UInt32 = 0x4E4F534A   // "JSON"
    public static let chunkTypeBIN: UInt32 = 0x004E4942    // "BIN\0"

    private static let translationBakeTolerance: Double = 0.0001 // 0.1 mm
    private static let rotationBakeToleranceDegrees: Double = 0.1
    private static let scaleBakeTolerance: Double = 0.0001
    private static let weightBakeTolerance: Double = 0.0001
    private static let maxBakeRecursionDepth: Int = 12

    // MARK: - Public Entry Points

    public static func preflightGLBExport(
        snapshot: DocumentSnapshot,
        options: GLBExportOptions = GLBExportOptions()
    ) -> ExchangeConversionReport {
        prepareExportPlan(snapshot: snapshot, options: options).report
    }

    public static func exportGLB(
        snapshot: DocumentSnapshot,
        options: GLBExportOptions = GLBExportOptions()
    ) throws -> (data: Data, report: ExchangeConversionReport) {
        try write(prepareExportPlan(snapshot: snapshot, options: options))
    }

    /// Keep the exact bind surfaces used for this conversion. A fitted coat or
    /// glove can hide entire material slots and the skin underneath them.
    static func studioExport(_ snapshot: DocumentSnapshot, options: GLBExportOptions) throws
        -> (data: Data, report: ExchangeConversionReport, surfaces: [ObjectID: MeshHandle]) {
        let plan = prepareExportPlan(snapshot: snapshot, options: options, preservePlayback: true)
        let result = try write(plan)
        let surfaces = plan.nodes.compactMapValues { node in
            node.meshContentKey.flatMap { plan.packet.meshes[$0]?.meshHandle }
        }
        return (result.data, result.report, surfaces)
    }

    private static func write(_ plan: ExportPlan) throws -> (data: Data, report: ExchangeConversionReport) {
        var report = plan.report

        if report.isBlocked {
            throw ExchangeError.blocked(report)
        }
        let unapproved = report.requiredLossCodes.subtracting(plan.options.approvedLosses)
        if !unapproved.isEmpty {
            throw ExchangeError.unapprovedLosses(unapproved, report)
        }

        let (data, warnings) = try encodeGLB(plan: plan)
        report.warnings += warnings
        return (data: data, report: report)
    }

    public static func exportGLB(
        snapshot: DocumentSnapshot,
        to url: URL,
        options: GLBExportOptions = GLBExportOptions()
    ) throws -> ExchangeConversionReport {
        let (data, report) = try exportGLB(snapshot: snapshot, options: options)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw ExchangeError.ioFailure("Failed to write GLB to '\(url.path)': \(error.localizedDescription)")
        }
        return report
    }

    // MARK: - Export Planning & Preflight

    private struct ExportNodePlan {
        let objectID: ObjectID
        let uniqueName: String
        let parentID: ObjectID?
        let childIDs: [ObjectID]
        let localTransform: Transform
        let isAncestorOnlyEmpty: Bool
        let meshContentKey: String?
        let materialSlots: [MaterialID?]
        let cameraData: CameraData?
        let evaluatedFocalLengthMM: Double?
        let light: PunctualLight?
        /// Name of the most detailed mesh when lower levels exist.
        let detailName: String?
        let skinBinding: MeshSkinBinding?
        let shapeKeys: [ShapeKey]
        /// The bone that carries this node instead of a parent.
        let bone: JointKey?
    }

    private typealias JointKey = AttachmentExport.Holder

    private enum ExportAnimationTarget: Hashable {
        case object(ObjectID)
        case pivot(ObjectID)
        case joint(SkeletonID, JointID)
    }

    private enum BakedTrackValues {
        case vec3([SIMD3<Float>])
        case quat([SIMD4<Float>])
        case weights([Float])
    }

    private struct BakedTrackPlan {
        let target: ExportAnimationTarget
        let path: String // "translation" | "rotation" | "scale" | "weights"
        let interpolation: String // "STEP" | "LINEAR"
        let times: [Float]
        let values: BakedTrackValues
    }

    private struct BakedClipPlan {
        let name: String
        let tracks: [BakedTrackPlan]
        let extras: [String: Any]
    }

    private struct PivotNode {
        let name: String
        let origin: SIMD3<Double>
    }

    private struct ExportPlan {
        let preservePlayback: Bool
        let snapshot: DocumentSnapshot
        let options: GLBExportOptions
        let packet: RenderPacket
        let orderedNodeIDs: [ObjectID]
        let nodes: [ObjectID: ExportNodePlan]
        let rootNodeIDs: [ObjectID]
        let referencedSkeletonIDs: [SkeletonID]
        let clips: [BakedClipPlan]
        let pivots: [ObjectID: PivotNode]
        let report: ExchangeConversionReport
        let quantizers: [String: DracoMesh.Quantizer]
        let gameAssets: GameAssetRealization?
        let convention: GameAssetConvention

        /// Set when the object is written as a physics record instead of a visible mesh.
        func collisionRecord(_ id: ObjectID) -> CollisionShape? {
            guard convention == .gltf, case .some(.collision(let owner, let index)) = gameAssets?.roles[id] else { return nil }
            return gameAssets?.assets[owner]?.collisions[index].shape
        }
    }

    /// Selected objects with their subtrees and what their bones hold, or the whole scene.
    private static func scope(_ snapshot: DocumentSnapshot, _ options: GLBExportOptions) -> Set<ObjectID> {
        guard let selected = options.selectedObjectIDs else { return Set(orderedObjectIDs(in: snapshot)) }
        return snapshot.exportScope(selected, expands: options.expandObjectSelection)
    }

    private static func prepareExportPlan(
        snapshot: DocumentSnapshot,
        options: GLBExportOptions,
        preservePlayback: Bool = false
    ) -> ExportPlan {
        // Evaluating needs most of a worker's stack in debug builds, so it
        // returns before the large frame that plans the file is entered.
        plan(from: evaluatedScene(snapshot: snapshot, options: options), preservePlayback: preservePlayback)
    }

    private struct EvaluatedScene {
        let losses: [ExchangeLossItem]
        let warnings: [DiagnosticItem]
        let errors: [DiagnosticItem]
        let source: DocumentSnapshot
        let snapshot: DocumentSnapshot
        let options: GLBExportOptions
        let convention: GameAssetConvention
        let scopeIDs: Set<ObjectID>
        let gameAssets: GameAssetRealization?
        let prepared: DocumentSnapshot
        let packet: RenderPacket
    }

    private static func evaluatedScene(snapshot: DocumentSnapshot, options: GLBExportOptions) -> EvaluatedScene {
        var losses: [ExchangeLossItem] = []
        var warnings: [DiagnosticItem] = []
        var errors: [DiagnosticItem] = []

        // 0. Replace detail levels and collision with ordinary objects on a copy.
        let source = snapshot
        var snapshot = snapshot.withoutVisualNodes().deliveringShapeKeys().bakingRiggedSculpts()
        if options.currentPoseFrame == nil { snapshot = snapshot.withoutCompanions() }
        do { snapshot = try snapshot.settlingRigs() } catch {
            errors.append(DiagnosticItem(code: "GLB_RIG_PLACE", severity: .error, message: error.localizedDescription))
        }
        let evaluator = options.evaluator ?? SceneEvaluator()
        let convention = options.gameAssets ?? .gltf
        var scopeIDs = scope(snapshot, options)
        if options.currentPoseFrame == nil {
            do {
                let baked = try SmoothMotion.prepare(snapshot, ids: scopeIDs)
                snapshot = baked.scene
                if !baked.names.isEmpty {
                    losses.append(.init(code: .animation, message: SmoothMotion.loss, affectedEntities: baked.names))
                }
            } catch {
                errors.append(.init(code: "GLB_SMOOTH_MOTION", severity: .error, message: error.localizedDescription))
            }
        }
        let owners = scopeIDs.filter { snapshot.objects[$0]?.gameAsset?.hasParts == true && snapshot.effectiveRenderVisible(objectID: $0) }
        let gameAssets = owners.isEmpty ? nil : GameAssetRealization(
            snapshot, owners: owners, collisionBesideOwner: convention.placesCollisionBesideOwner, evaluator: evaluator)
        if let gameAssets {
            snapshot = gameAssets.snapshot
            errors += gameAssets.errors
            warnings += gameAssets.warnings + convention.warnings(gameAssets, format: .glb)
            scopeIDs.subtract(gameAssets.consumed)
            scopeIDs.formUnion(gameAssets.roles.keys)
        }

        // Resolve material programs into a temporary export snapshot. Leave
        // editable graphs and source bindings untouched in the document.
        let prepared = snapshot

        // 1. Evaluate scene at full quality (GEO-03: never use reduced viewport levels for export).
        // When exporting rest geometry + skins/morphs/animations (currentPoseFrame == nil), strip skinBinding/shapeKeys
        // and activeClipID from the evaluation snapshot so base POSITION attributes are exact undeformed bind-pose geometry.
        let evalSnapshot: DocumentSnapshot
        let evalClipID: ClipID?
        let evalFrame: Int
        if let frame = options.currentPoseFrame {
            snapshot = ParticleExport.source(snapshot, clipID: options.clipID ?? snapshot.renderSettings.activeClipID, frame: frame)
            evalSnapshot = snapshot
            evalClipID = options.clipID ?? snapshot.renderSettings.activeClipID
            evalFrame = frame
        } else {
            snapshot = ParticleExport.source(snapshot, clipID: nil, frame: nil)
            var restSnap = snapshot
            restSnap.renderSettings.activeClipID = nil
            // A shape driver cannot run after its target is removed. Validate
            // the original graph here, and bake from the intact source below.
            if let program = snapshot.propertyAnimation {
                let checked = AnimationEvaluator.evaluateWithDiagnostics(snapshot: snapshot,
                    clipID: snapshot.renderSettings.activeClipID, frame: 0)
                errors.append(contentsOf: checked.diagnostics.filter { $0.severity == .error })
                if !program.isEmpty { restSnap.propertyAnimation = nil }
            }
            for (oid, var obj) in restSnap.objects {
                if case .mesh(var md) = obj.kind, (md.skinBinding != nil || !md.shapeKeys.isEmpty) {
                    md.skinBinding = nil
                    md.shapeKeys = []
                    obj.kind = .mesh(md)
                    restSnap.objects[oid] = obj
                }
            }
            evalSnapshot = restSnap
            evalClipID = nil
            evalFrame = 0
        }

        let packet = evaluator.evaluate(
            snapshot: evalSnapshot,
            clipID: evalClipID,
            frame: evalFrame,
            quality: .full
        ).hangingParticlesOnEmitters(in: evalSnapshot)

        warnings += packet.missingTargetWarnings
        if packet.hasBlockingErrors {
            errors.append(contentsOf: packet.diagnostics.filter { $0.severity == .error })
        }
        return EvaluatedScene(losses: losses, warnings: warnings, errors: errors, source: source,
                              snapshot: snapshot, options: options, convention: convention, scopeIDs: scopeIDs,
                              gameAssets: gameAssets, prepared: prepared, packet: packet)
    }

    /// glTF adds targets to the exported rest surface. MacPoly applies them to
    /// the cage first. For fixed topology, subdivision and disjoint copies are
    /// affine in point positions, so F(cage + delta) - F(cage) gives one target
    /// for every weight and for mixtures of independently animated keys.
    private static func exportShapes(
        _ data: MeshObjectData, cage: MeshHandle, rest: MeshHandle, object: SceneObject,
        errors: inout [DiagnosticItem]
    ) -> [ShapeKey] {
        guard !data.shapeKeys.isEmpty else { return [] }
        let stack = data.modifiers.filter { $0.enabled && $0.hiddenIn?.contains(.finalRender) != true }
        let subdivides = stack.contains {
            if case .subdivide(let levels, _, _, _) = $0.kind { return levels > 0 }
            return false
        }
        // Validate against the authored domain before generating any new IDs.
        let ids = Set((subdivides ? cage : rest).vertices.map(\.id))
        var invalid = false
        for shape in data.shapeKeys where !shape.vertexDeltas.allSatisfy({
            ids.contains($0.key) && $0.value.isFinite && simd_reduce_max(simd_abs($0.value)) <= Double(Float.greatestFiniteMagnitude)
        }) {
            errors.append(.init(code: "GLB_INVALID_SHAPE", severity: .error,
                                message: "Repair stale or invalid shape offsets in '\(shape.name)'.", targetEntity: object.id.uuidString))
            invalid = true
        }
        guard subdivides, !invalid else { return data.shapeKeys }

        func refuse(_ reason: String, disable modifier: String = "the incompatible modifier") -> [ShapeKey] {
            errors.append(.init(code: "GLB_SUBDIVIDED_SHAPE", severity: .error,
                                message: "Cannot keep editable shape keys on '\(object.name)'. \(reason)",
                                targetEntity: object.id.uuidString,
                                suggestedAction: "Disable \(modifier) or export Current Pose for a single frame."))
            return []
        }
        // A split quad may be restored at both endpoints but not between them.
        // Even a fold elsewhere on the cage can suppress restoration for every pair.
        if cage.hasQuadSplits && data.shapeKeys.contains(where: { $0.vertexDeltas.values.contains { $0 != .zero } }) {
            return refuse("Subdivision can change the face count of split quads as shape keys blend.", disable: "Subdivide")
        }
        guard data.skinBinding == nil, data.geometryGraph == nil else {
            return refuse("Subdivision combined with skinning or geometry nodes requires a separate bake.")
        }
        for modifier in stack {
            if modifier.reach == nil {
                switch modifier.kind {
                case .subdivide, .mirror(_, false, _, false): continue
                // Relative spacing depends on which points define the bounds as keys mix.
                case .array(let count, _, _, _, let relative) where count == 1 || relative == nil || relative == .zero: continue
                default: break
                }
            }
            return refuse("'\(modifier.name)' cannot be combined with subdivision for editable morphs.")
        }

        var keys = data.shapeKeys
        for i in keys.indices where !keys[i].vertexDeltas.isEmpty {
            guard let offsets = subdividedOffsets(keys[i], cage: cage, rest: rest, stack: stack) else {
                return refuse("'\(keys[i].name)' could not be evaluated on the same faces and points as the rest mesh.")
            }
            keys[i].vertexDeltas = offsets
        }
        return keys
    }

    private static func subdividedOffsets(
        _ shape: ShapeKey, cage: MeshHandle, rest: MeshHandle, stack: [ModifierSpec]
    ) -> [UInt64: SIMD3<Double>]? {
        defer { withExtendedLifetime((cage, rest)) {} }
        let positions = cage.vertices.map { SIMD3<Double>(pgVec3d: $0.position) + (shape.vertexDeltas[$0.id] ?? .zero) }
        guard let moved = cage.deformedKeepingFolds(to: positions) else { return nil }
        let result = ModifierStackEvaluator.evaluate(baseMesh: moved, modifiers: stack, quality: .full)
        let target = result.mesh
        defer { withExtendedLifetime(target) {} }
        guard result.isValid, target.vertexCount == rest.vertexCount,
              target.faces.elementsEqual(rest.faces, by: {
                  $0.id == $1.id && $0.cornerCount == $1.cornerCount && $0.materialSlot == $1.materialSlot
              }),
              target.corners.elementsEqual(rest.corners, by: { $0.vertexID == $1.vertexID }) else { return nil }
        var offsets = [UInt64: SIMD3<Double>]()
        for (p, q) in zip(rest.vertices, target.vertices) {
            guard p.id == q.id else { return nil }
            let delta = SIMD3<Double>(pgVec3d: q.position) - SIMD3<Double>(pgVec3d: p.position)
            guard delta.isFinite, simd_reduce_max(simd_abs(delta)) <= Double(Float.greatestFiniteMagnitude) else { return nil }
            if delta != .zero { offsets[p.id] = delta }
        }
        return offsets
    }

    private static func plan(from scene: EvaluatedScene, preservePlayback: Bool) -> ExportPlan {
        var lensCameras: [String] = []
        var informationalNotes: [String] = []
        var losses = scene.losses
        var warnings = scene.warnings
        var errors = scene.errors
        let source = scene.source
        var snapshot = scene.snapshot
        let options = scene.options
        let convention = scene.convention
        let scopeIDs = scene.scopeIDs
        let gameAssets = scene.gameAssets
        var prepared = scene.prepared
        var packet = scene.packet

        // 2. Determine exportable object scope in deterministic scene order
        let allOrderedIDs = orderedObjectIDs(in: snapshot)
        // Partition into actively exported objects, lights without a punctual form, and hidden warnings
        var activeExportIDs = Set<ObjectID>()
        var omittedLightNames: [String] = []
        var hiddenIncludedNames: [String] = []
        var hiddenSkippedNames: [String] = []

        for oid in allOrderedIDs where scopeIDs.contains(oid) {
            guard let obj = snapshot.objects[oid] else { continue }
            let renderVis = snapshot.effectiveRenderVisible(objectID: oid)
            let viewportVis = snapshot.viewportVisibleIgnoringIsolation(objectID: oid)

            if case .light(let light) = obj.kind,
               PunctualLight(light, intensity: light.intensity, calibrated: snapshot.calibratedLighting == true) == nil {
                if renderVis {
                    omittedLightNames.append(obj.name)
                }
                continue
            }

            guard renderVis else { continue }

            if !viewportVis, gameAssets?.roles[oid] == nil {
                if options.includeHiddenRenderEnabled {
                    hiddenIncludedNames.append(obj.name)
                    warnings.append(DiagnosticItem(
                        code: "GLB_HIDDEN_RENDER_INCLUDED",
                        severity: .warning,
                        message: "Object '\(obj.name)' is hidden in the viewport but render-enabled; it will be included in the GLB export.",
                        targetEntity: oid.uuidString,
                        suggestedAction: "Disable render visibility or uncheck Include Hidden Render-Enabled Objects if it should be excluded."
                    ))
                } else {
                    hiddenSkippedNames.append(obj.name)
                    continue
                }
            }

            activeExportIDs.insert(oid)
        }

        if !hiddenSkippedNames.isEmpty {
            informationalNotes.append(
                "Excluded \(hiddenSkippedNames.count) viewport-hidden object(s): \(hiddenSkippedNames.joined(separator: ", "))."
            )
        }

        var materialJoin: MaterialJoinReport?
        do {
            let drawn = activeExportIDs.filter { id in if case .collision? = gameAssets?.roles[id] { false } else { true } }
            if let loss = PlacementExport.skinProfileLoss(source, packet: packet, ids: drawn) { losses.append(loss) }
            let join = try MaterialJoin(packet, ids: drawn, in: snapshot, surfacePicture: true, applies: options.joinsColors)
            packet = join.packet
            materialJoin = join.report
            join.add(to: &snapshot)
            join.add(to: &prepared)
        } catch {
            errors.append(DiagnosticItem(code: "GLB_JOIN_COLORS", severity: .error, message: error.localizedDescription))
        }
        let instancesByID: [ObjectID: RenderInstance] = Dictionary(
            uniqueKeysWithValues: packet.instances.map { ($0.objectID, $0) }
        )

        // Pull in required transform ancestors as empty nodes
        errors.append(contentsOf: PlacementExport.preflight(
            .glb, snapshot: snapshot, packet: packet, ids: activeExportIDs,
            frame: options.currentPoseFrame, notes: &informationalNotes))
        let prototypesByID = Dictionary(packet.instanceBatches.map { ($0.prototype.objectID, $0.prototype) },
                                        uniquingKeysWith: { first, _ in first })
        var includedIDs = activeExportIDs
        var ancestorOnlyIDs = Set<ObjectID>()
        for oid in activeExportIDs {
            var currentParent = snapshot.objects[oid]?.parentID
            var visited = Set<ObjectID>([oid])
            while let pid = currentParent, visited.insert(pid).inserted, let parentObj = snapshot.objects[pid] {
                if !includedIDs.contains(pid) {
                    includedIDs.insert(pid)
                    ancestorOnlyIDs.insert(pid)
                }
                currentParent = parentObj.parentID
            }
        }

        // 3. Check lighting loss (area lights or studio/ambient environment)
        let hasEnvironmentLighting = snapshot.environment.studioPreviewOverride
            || (snapshot.environment.preset != .transparent && snapshot.environment.ambientIntensity > 0.0)
            || abs(snapshot.environment.exposureStops) > 1e-9

        if !omittedLightNames.isEmpty || hasEnvironmentLighting {
            var affected = omittedLightNames
            if hasEnvironmentLighting {
                affected.append("Environment (\(snapshot.environment.preset.rawValue))")
            }
            let detail: String
            if !omittedLightNames.isEmpty && hasEnvironmentLighting {
                detail = "glTF has no rectangular area light. This export omits \(omittedLightNames.count) area light(s) and the \(snapshot.environment.preset.rawValue) environment."
            } else if !omittedLightNames.isEmpty {
                detail = "glTF has no rectangular area light. This export omits \(omittedLightNames.count) area light(s). Use a point or spot light instead."
            } else {
                detail = "glTF 2.0 core export omits the \(snapshot.environment.preset.rawValue) environment lighting."
            }
            losses.append(ExchangeLossItem(
                code: .lighting,
                message: detail,
                affectedEntities: affected
            ))
        }

        // 4. Validate exported objects, meshes, modifiers, materials, images, transforms, and UVs
        var orderedExportIDs: [ObjectID] = []
        var nodes: [ObjectID: ExportNodePlan] = [:]
        var rootNodeIDs: [ObjectID] = []

        var objectsWithEvaluatedModifiers: [String] = []
        var meshesWithUVPins: [String] = []
        var checkedMaterialIDs = Set<MaterialID>()
        var unsupportedMaterialEntities: [String] = []
        var portals: [String] = []
        var shadowlessLights: [String] = []
        var shapedLights: [String] = []
        /// How many points of an object follow more than four bones.
        var crowdedPoints = [String: Int]()
        var projectedMaterials: [String] = []
        var checkedMeshPinIDs = Set<String>()
        var referencedSkeletonIDs: [SkeletonID] = []
        var seenSkeletonIDs = Set<SkeletonID>()

        // Preserve deterministic scene order
        for oid in allOrderedIDs where includedIDs.contains(oid) {
            orderedExportIDs.append(oid)
        }

        // A frozen pose has no skeleton, so nothing can hang on one.
        let attachments = options.currentPoseFrame == nil
            ? AttachmentExport(snapshot, ids: activeExportIDs, drawn: activeExportIDs) : nil
        informationalNotes += attachments?.notes ?? []
        let held = attachments?.held ?? [:]
        let constrained = Set(orderedExportIDs.filter {
            held[$0] == nil && ConstrainedMotion.requiresEvaluatedLocal($0, in: snapshot)
        })
        informationalNotes.append(contentsOf: ConstrainedMotion.constraintNotes(
            snapshot: snapshot, ids: constrained, frame: options.currentPoseFrame))
        let moving = constrained.compactMap { snapshot.objects[$0] }.filter(ConstrainedMotion.timeDriven)
        if options.currentPoseFrame == nil {
            // The sampled action captures IK and bone relations as local joint channels. Keep all other
            // time-dependent geometry checks, including the no-clip IK diagnostic.
            errors.append(contentsOf: ConstrainedMotion.unsupportedMotion(
                snapshot, ids: includedIDs, sampledJoints: !snapshot.clips.isEmpty, basePose: true))
            if !moving.isEmpty && !snapshot.clips.isEmpty && !options.useMotionPivots {
                informationalNotes.append("Constrained motion is baked. Coarse import resampling can change the path. For the Windmill orbit use 240 fps in Godot and verify other assets separately.")
            }
            if snapshot.clips.isEmpty {
                for obj in moving {
                    errors.append(DiagnosticItem(code: "GLB_MOTION_NO_RANGE", severity: .error,
                        message: "Add a clip for '\(obj.name)' or export a single pose.", targetEntity: obj.id.uuidString))
                }
            }
        }

        // Compute children lists preserving authored sibling order
        var childrenMap: [ObjectID: [ObjectID]] = [:]
        for oid in orderedExportIDs {
            guard let obj = snapshot.objects[oid] else { continue }
            // Lower levels hang from the MSFT_lod record alone.
            if case .some(.level) = gameAssets?.roles[oid] { continue }
            if held[oid] != nil { continue }
            if let pid = obj.parentID, includedIDs.contains(pid) {
                childrenMap[pid, default: []].append(oid)
            } else {
                rootNodeIDs.append(oid)
            }
        }
        // Sort children by childOrder then scene order for strict determinism
        let sceneIndexByID = Dictionary(uniqueKeysWithValues: orderedExportIDs.enumerated().map { ($0.element, $0.offset) })
        for (pid, kids) in childrenMap {
            childrenMap[pid] = kids.sorted { a, b in
                let oa = snapshot.objects[a]?.childOrder ?? 0
                let ob = snapshot.objects[b]?.childOrder ?? 0
                if oa != ob { return oa < ob }
                return (sceneIndexByID[a] ?? 0) < (sceneIndexByID[b] ?? 0)
            }
        }

        var boneNames = BoneNames(snapshot, rigs: options.currentPoseFrame != nil ? [] : orderedExportIDs.compactMap {
            activeExportIDs.contains($0) ? snapshot.objects[$0]?.kind.meshData?.skinBinding?.skeletonID : nil
        })
        var nameAllocator = UniqueNameAllocator(reserving: boneNames.taken)
        for oid in orderedExportIDs {
            guard let obj = snapshot.objects[oid] else { continue }
            let role = gameAssets?.roles[oid]
            var collision: CollisionShape?
            var desiredName = obj.name
            if let role, let ownerPlan = nodes[role.owner], let asset = gameAssets?.assets[role.owner] {
                switch role {
                case .level(_, let index): desiredName = "\(ownerPlan.uniqueName)_LOD\(index)"
                case .collision(_, let index):
                    let shape = asset.collisions[index].shape
                    collision = shape
                    desiredName = convention.collisionName(render: ownerPlan.detailName ?? ownerPlan.uniqueName,
                                                           index: index, geometry: shape.geometry)
                }
            }
            let hasLevels = gameAssets?.assets[oid]?.levels.isEmpty == false
            if hasLevels, desiredName.lowercased().hasSuffix("_lod0"), desiredName.count > 5 { desiredName.removeLast(5) }
            let uniqueName = nameAllocator.allocate(desiredName, fallback: "Node")
            boneNames.gave(desiredName, uniqueName)
            // Node transforms never move a skinned mesh, and glTF wants it at the scene root.
            let detailName = hasLevels && obj.kind.meshData?.skinBinding == nil ? nameAllocator.allocate("\(uniqueName)_LOD0", fallback: "LOD0") : nil
            let isAncestorEmpty = ancestorOnlyIDs.contains(oid)
            let localTransform: Transform
            if convention == .gltf, let collision, OMIPhysics.primitive(collision.geometry) != nil {
                // The record carries the size, so the node places the shape.
                localTransform = collision.transform
            } else if let place = held[oid]?.transform {
                localTransform = place
            } else if constrained.contains(oid), let world = packet.worldMatrices[oid] {
                do {
                    localTransform = try Transform.reparent(worldMatrix: world,
                        newParentWorld: obj.parentID.flatMap { packet.worldMatrices[$0] } ?? matrix_identity_double4x4)
                } catch {
                    errors.append(DiagnosticItem(code: "GLB_INVALID_CONSTRAINED_TRANSFORM", severity: .error,
                        message: "Cannot represent '\(obj.name)' as local TRS: \(error.localizedDescription)",
                        targetEntity: oid.uuidString))
                    continue
                }
            } else if options.currentPoseFrame != nil {
                localTransform = packet.evaluatedPose.objectTransforms[oid] ?? obj.transform
            } else {
                localTransform = obj.transform
            }

            do {
                try localTransform.validate()
            } catch {
                errors.append(DiagnosticItem(
                    code: "GLB_INVALID_TRANSFORM",
                    severity: .error,
                    message: "Object '\(obj.name)' has an invalid local transform: \(error.localizedDescription)",
                    targetEntity: oid.uuidString,
                    suggestedAction: "Fix non-finite or degenerate scale values before exporting."
                ))
            }

            var meshContentKey: String? = nil
            var materialSlots: [MaterialID?] = []
            var cameraData: CameraData? = nil
            var evaluatedFocalLength: Double? = nil
            var light: PunctualLight? = nil
            var skinBinding: MeshSkinBinding? = nil
            var shapeKeys: [ShapeKey] = []

            if !isAncestorEmpty {
                switch obj.kind {
                case .empty:
                    break

                case .light(let data):
                    let intensity = options.currentPoseFrame == nil ? data.intensity
                        : packet.evaluatedPose.lightIntensities[oid] ?? data.intensity
                    light = PunctualLight(data, intensity: intensity, calibrated: snapshot.calibratedLighting == true)
                    if !data.castsShadows { shadowlessLights.append(obj.name) }
                    if data.shaping.losesDetailAsPoint { shapedLights.append(obj.name) }

                case .camera(let cam):
                    var lens = cam
                    lens.optics = CameraOptics.evaluated(cam.optics, of: oid, pose: packet.evaluatedPose, worldMatrices: packet.worldMatrices)
                    cameraData = lens
                    if lens.optics.shiftX != 0 || lens.optics.shiftY != 0 || lens.optics.focus?.isEnabled == true { lensCameras.append(obj.name) }
                    if case .perspective(let restFL) = cam.projection {
                        if options.currentPoseFrame != nil {
                            evaluatedFocalLength = packet.evaluatedPose.cameraFocalLengths[oid] ?? restFL
                        } else {
                            evaluatedFocalLength = restFL
                        }
                    }

                case .mesh(let meshData):
                    materialSlots = meshData.materialSlots

                    guard let baseMesh = snapshot.meshes[meshData.meshID] else {
                        errors.append(DiagnosticItem(
                            code: "GLB_MISSING_MESH",
                            severity: .error,
                            message: "Object '\(obj.name)' references missing mesh \(meshData.meshID.uuidString).",
                            targetEntity: oid.uuidString,
                            suggestedAction: "Reassign a valid mesh before exporting."
                        ))
                        break
                    }

                    if baseMesh.isReadOnlyPreview {
                        errors.append(DiagnosticItem(
                            code: "GLB_READ_ONLY_MESH",
                            severity: .error,
                            message: "Object '\(obj.name)' uses an unvalidated read-only preview mesh and cannot be exported.",
                            targetEntity: oid.uuidString,
                            suggestedAction: "Repair the mesh so it passes manifold validation before exporting."
                        ))
                        break
                    }

                    guard let instance = instancesByID[oid] ?? prototypesByID[oid] else {
                        errors.append(DiagnosticItem(
                            code: "GLB_EVALUATION_MISSING",
                            severity: .error,
                            message: "Object '\(obj.name)' failed display evaluation or triangulation.",
                            targetEntity: oid.uuidString,
                            suggestedAction: "Inspect geometry and modifier diagnostics for '\(obj.name)'."
                        ))
                        break
                    }

                    // Geometry nodes can bring materials along with other objects.
                    materialSlots = instance.materialSlots
                    if instance.hasInvalidModifier {
                        let failModName = instance.firstFailingModifierID
                            .flatMap { mid in meshData.modifiers.first(where: { $0.id == mid })?.name }
                            ?? "modifier"
                        errors.append(DiagnosticItem(
                            code: "GLB_INVALID_MODIFIER_STACK",
                            severity: .error,
                            message: "Modifier '\(failModName)' on '\(obj.name)' failed evaluation. Export is blocked to avoid exporting stale geometry.",
                            targetEntity: (instance.firstFailingModifierID?.uuidString) ?? oid.uuidString,
                            suggestedAction: "Fix or disable the failing modifier on '\(obj.name)' before exporting."
                        ))
                        break
                    }

                    guard let evalMesh = packet.meshes[instance.contentKey] else {
                        errors.append(DiagnosticItem(
                            code: "GLB_MISSING_EVALUATED_MESH",
                            severity: .error,
                            message: "Evaluated mesh data unavailable for '\(obj.name)'.",
                            targetEntity: oid.uuidString
                        ))
                        break
                    }

                    if instance.hasNegativeScale {
                        warnings.append(DiagnosticItem(
                            code: "GLB_NEGATIVE_SCALE_INSTANCE",
                            severity: .warning,
                            message: "Object '\(obj.name)' has a negative-determinant world transform; winding parity relies on glTF 2.0 consumer handling.",
                            targetEntity: oid.uuidString,
                            suggestedAction: "Apply Scale to '\(obj.name)' if strict positive-determinant nodes are desired."
                        ))
                    }

                    if meshData.modifiers.contains(where: \.enabled) {
                        objectsWithEvaluatedModifiers.append(obj.name)
                    }

                    if checkedMeshPinIDs.insert(evalMesh.contentKey).inserted {
                        let pinFlag = UInt32(PG_CORNER_UV_PINNED.rawValue)
                        let hasPins = evalMesh.meshHandle.corners.contains { ($0.flags & pinFlag) != 0 }
                        if hasPins {
                            meshesWithUVPins.append(obj.name)
                        }
                    }

                    if evalMesh.displayMesh.indexCount > 0 {
                        meshContentKey = instancesByID[oid]?.contentKey
                        if options.currentPoseFrame == nil {
                            let meshData = meshData.leavingOutHiddenPoints(of: baseMesh, shown: evalMesh.meshHandle)
                            // Playback replaces both deformers. The cached surface is not a bind pose.
                            if let cache = snapshot.meshCaches[oid], cache.isPlaying,
                               meshData.skinBinding != nil || !meshData.shapeKeys.isEmpty,
                               snapshot.sculpts[meshData.meshID] == nil, cache.motion.matches(baseMesh) {
                                errors.append(.init(code: "GLB_CACHED_DEFORMATION", severity: .error,
                                    message: "The playing motion cache on '\(obj.name)' replaces its shape keys or skinning. An editable GLB would deform the cached points again.",
                                    targetEntity: oid.uuidString,
                                    suggestedAction: "Stop the motion cache to export editable controls or export Current Pose for a single frame."))
                                break
                            }
                            if let sb = meshData.skinBinding,
                               let skel = snapshot.skeletons[sb.skeletonID],
                               !skel.joints.isEmpty {
                                let weights = sb.weightReport(mesh: evalMesh.meshHandle, skeleton: skel)
                                if !weights.isValid {
                                    errors.append(DiagnosticItem(code: "GLB_INVALID_SKIN", severity: .error,
                                        message: "Repair skin weights for '\(obj.name)' before export. Unbound vertices \(weights.unbound), stale vertices \(weights.stale), invalid weights \(weights.invalid), maximum sum error \(weights.maxNormalizationError).",
                                        targetEntity: oid.uuidString))
                                }
                                if sb.useDualQuaternion {
                                    losses.append(ExchangeLossItem(code: .animation,
                                        message: "glTF skinning uses linear blending. Dual-quaternion twisting may differ.",
                                        affectedEntities: [obj.name]))
                                }
                                let crowded = sb.pointsWithMoreBones
                                if crowded > 0 { crowdedPoints[obj.name, default: 0] += crowded }
                                skinBinding = sb
                                if seenSkeletonIDs.insert(sb.skeletonID).inserted {
                                    referencedSkeletonIDs.append(sb.skeletonID)
                                    do { try skel.validateRig() } catch {
                                        errors.append(DiagnosticItem(code: "GLB_INVALID_ARMATURE", severity: .error,
                                            message: error.localizedDescription, targetEntity: skel.id.uuidString))
                                    }
                                    for joint in skel.joints {
                                        do {
                                            try joint.restLocalTransform.validate()
                                        } catch {
                                            errors.append(DiagnosticItem(
                                                code: "GLB_INVALID_JOINT_TRANSFORM",
                                                severity: .error,
                                                message: "Joint '\(joint.name)' in skeleton '\(skel.name)' has an invalid rest transform: \(error.localizedDescription)",
                                                targetEntity: joint.id.uuidString,
                                                suggestedAction: "Fix non-finite or degenerate scale values on the joint before exporting."
                                            ))
                                        }
                                    }
                                }
                            }
                            if meshData.skinBinding != nil && skinBinding == nil {
                                errors.append(DiagnosticItem(code: "GLB_MISSING_ARMATURE", severity: .error,
                                    message: "Missing or empty armature for '\(obj.name)'.", targetEntity: oid.uuidString))
                            }
                            shapeKeys = exportShapes(meshData, cage: baseMesh, rest: evalMesh.meshHandle,
                                                     object: obj, errors: &errors)
                        }
                    } else {
                        warnings.append(DiagnosticItem(
                            code: "GLB_EMPTY_MESH_OMITTED",
                            severity: .warning,
                            message: "Mesh on '\(obj.name)' has zero triangles; exported as an empty transform node.",
                            targetEntity: oid.uuidString
                        ))
                    }

                    // Validate materials & embedded images referenced by this object
                    for slot in materialSlots {
                        guard let matID = slot else { continue }
                        guard let mat = snapshot.materials[matID] else {
                            errors.append(DiagnosticItem(
                                code: "GLB_MISSING_MATERIAL",
                                severity: .error,
                                message: "Object '\(obj.name)' references missing material \(matID.uuidString).",
                                targetEntity: oid.uuidString,
                                suggestedAction: "Reassign or clear the missing material slot."
                            ))
                            continue
                        }

                        for binding in mat.allTextureBindings {
                            if let id = binding.uvLayerID, !evalMesh.meshHandle.uvLayers.contains(where: { $0.id == id }) {
                                errors.append(DiagnosticItem(code: "GLB_MISSING_TEXCOORD", severity: .error,
                                    message: "Material '\(mat.name)' references missing UV map \(id) on '\(obj.name)'.",
                                    targetEntity: oid.uuidString, suggestedAction: "Select an available UV map on the material."))
                            }
                        }
                        guard checkedMaterialIDs.insert(matID).inserted else { continue }
                        if mat.allTextureBindings.contains(where: { $0.udimTiles != nil }) {
                            errors.append(DiagnosticItem(code: "GLB_UDIM_UNSUPPORTED", severity: .error,
                                message: "Material '\(mat.name)' uses UDIM tiles. Core glTF has no UDIM binding.",
                                targetEntity: matID.uuidString, suggestedAction: "Bake or atlas the tiles on a separate export copy."))
                        }
                        if mat.shaderGraph?.formatVersion == 2 {
                            do {
                                let ir = try MaterialIR.compile(material: mat)
                                let projected = ir.resolvedMaterial(from: mat)
                                prepared.materials[matID] = projected
                                if ir.rayPortal != nil {
                                    portals.append(mat.name)
                                } else if !ir.approximations.isEmpty || projected.anisotropy != 0 || projected.volumeDensity != 0
                                    || projected.hairRoughness != 0 || projected.subsurfaceFactor != 0 {
                                    projectedMaterials.append(mat.name)
                                }
                                warnings.append(DiagnosticItem(code: "GLB_MATERIAL_PROJECTION", severity: .warning,
                                    message: "Material '\(mat.name)' is projected to glTF PBR. Its editable shader graph remains in the native document.",
                                    targetEntity: matID.uuidString))
                            } catch {
                                errors.append(DiagnosticItem(code: "GLB_INVALID_MATERIAL_GRAPH", severity: .error,
                                    message: error.localizedDescription, targetEntity: matID.uuidString))
                            }
                        }

                        // Check unsupported material factor states (out of [0, 1] range or non-finite)
                        let baseOutOfRange = !mat.baseColorFactor.isFinite
                            || mat.baseColorFactor.x < 0 || mat.baseColorFactor.x > 1
                            || mat.baseColorFactor.y < 0 || mat.baseColorFactor.y > 1
                            || mat.baseColorFactor.z < 0 || mat.baseColorFactor.z > 1
                            || mat.baseColorFactor.w < 0 || mat.baseColorFactor.w > 1
                        let emissiveOutOfRange = !mat.emissiveFactor.isFinite
                            || mat.emissiveFactor.min() < 0
                        let pbrOutOfRange = !mat.metallicFactor.isFinite || mat.metallicFactor < 0 || mat.metallicFactor > 1
                            || !mat.roughnessFactor.isFinite || mat.roughnessFactor < 0 || mat.roughnessFactor > 1
                            || !mat.normalScale.isFinite
                            || !mat.occlusionStrength.isFinite || mat.occlusionStrength < 0 || mat.occlusionStrength > 1
                        let alphaOutOfRange: Bool = {
                            if case .mask(let c) = mat.alphaMode {
                                return !c.isFinite || c < 0 || c > 1
                            }
                            return false
                        }()

                        if baseOutOfRange || emissiveOutOfRange || pbrOutOfRange || alphaOutOfRange {
                            unsupportedMaterialEntities.append(mat.name)
                        }

                        for imgID in mat.referencedImageIDs.sorted() {
                            guard let img = snapshot.images[imgID] else {
                                errors.append(DiagnosticItem(
                                    code: "GLB_MISSING_IMAGE",
                                    severity: .error,
                                    message: "Material '\(mat.name)' references missing image \(imgID.uuidString).",
                                    targetEntity: imgID.uuidString,
                                    suggestedAction: "Relink or remove the missing texture before exporting."
                                ))
                                continue
                            }
                            if img.isMissingOrCorrupt || img.encodedBytes.isEmpty {
                                errors.append(DiagnosticItem(
                                    code: "GLB_CORRUPT_IMAGE",
                                    severity: .error,
                                    message: "Material '\(mat.name)' uses missing or corrupt image '\(img.name)'.",
                                    targetEntity: imgID.uuidString,
                                    suggestedAction: "Relink or replace the corrupt image resource before exporting."
                                ))
                                continue
                            }
                            do {
                                _ = try ExchangeImageValidator.validateImageHeader(
                                    data: img.encodedBytes,
                                    expectedFormat: img.format
                                )
                            } catch {
                                errors.append(DiagnosticItem(
                                    code: "GLB_INVALID_IMAGE_BYTES",
                                    severity: .error,
                                    message: "Image '\(img.name)' in material '\(mat.name)' failed validation: \(error.localizedDescription)",
                                    targetEntity: imgID.uuidString,
                                    suggestedAction: "Replace the image with a valid PNG or JPEG (<= 8192 px per side)."
                                ))
                            }
                        }
                    }
                }
            }

            nodes[oid] = ExportNodePlan(
                objectID: oid,
                uniqueName: uniqueName,
                parentID: (held[oid] == nil && obj.parentID != nil && includedIDs.contains(obj.parentID!)) ? obj.parentID : nil,
                childIDs: childrenMap[oid] ?? [],
                localTransform: localTransform,
                isAncestorOnlyEmpty: isAncestorEmpty,
                meshContentKey: meshContentKey,
                materialSlots: materialSlots,
                cameraData: cameraData,
                evaluatedFocalLengthMM: evaluatedFocalLength,
                light: light,
                detailName: detailName,
                skinBinding: skinBinding,
                shapeKeys: shapeKeys,
                bone: held[oid]?.bone
            )
        }

        if nodes.values.contains(where: { $0.light != nil }), snapshot.calibratedLighting == true {
            informationalNotes.append("Converted calibrated light power to lux and candela at 683 lm/W for KHR_lights_punctual.")
        }
        if !shadowlessLights.isEmpty {
            informationalNotes.append("KHR_lights_punctual has no shadow switch. Turn shadows off again in the engine for \(shadowlessLights.joined(separator: ", ")).")
        }
        if !shapedLights.isEmpty {
            informationalNotes.append("KHR_lights_punctual keeps color temperature and exposure, but not the size, outline or chosen objects of a light. Set these again in the engine for \(shapedLights.joined(separator: ", ")).")
        }
        informationalNotes += source.visualNodeNotes(checkedMaterialIDs)
        if checkedMaterialIDs.contains(where: { source.materials[$0]?.bakedLight != nil }) {
            informationalNotes.append("For baked light, each material’s \(bakedLightExtension) extension references the image and selects its UV set with texCoord (default 0). In engines without this extension, assign the image and UV set manually.")
        }
        if let note = snapshot.pointLightNote(scopeIDs, unlit: options.unlit) { informationalNotes.append(note) }
        // Texture Set clears surfacePattern after baking. A live pattern has no glTF equivalent.
        let patterned = checkedMaterialIDs.compactMap { source.materials[$0] }.filter { $0.surfacePattern != .none }
        if !patterned.isEmpty {
            losses.append(ExchangeLossItem(code: .materials,
                message: "GLB omits procedural surface patterns. Bake the patterns into a texture set first to keep them.",
                affectedEntities: patterned.map(\.name).sorted()))
        }
        let softened = checkedMaterialIDs.filter { (source.materials[$0]?.softEdges ?? 0) > 0 }
        if !softened.isEmpty {
            losses.append(ExchangeLossItem(code: .materials,
                message: "Soft edges stay in MacPoly. Make a texture set with a normal map first, and the file carries them in it.",
                affectedEntities: softened.compactMap { source.materials[$0]?.name }.sorted()))
        }
        let drawn = checkedMaterialIDs.filter { source.materials[$0]?.anime != nil }
        if !drawn.isEmpty {
            losses.append(ExchangeLossItem(code: .materials,
                message: "The anime look stays in MacPoly. The file has the plain material, so set up clean tones and ink lines in the game engine.",
                affectedEntities: drawn.compactMap { source.materials[$0]?.name }.sorted()))
        }
        let varied = checkedMaterialIDs.filter { source.materials[$0]?.copyVariety?.isVisible == true }
        if !varied.isEmpty {
            losses.append(ExchangeLossItem(code: .materials,
                message: "The small differences between copies stay in MacPoly. In the file all copies share one look, so they also keep sharing one mesh and material.",
                affectedEntities: varied.compactMap { source.materials[$0]?.name }.sorted()))
        }
        if !portals.isEmpty {
            losses.append(ExchangeLossItem(code: .materials,
                message: "glTF PBR shows the portal tint. Ray redirection requires native path tracing.",
                affectedEntities: portals))
        }
        if !projectedMaterials.isEmpty {
            losses.append(ExchangeLossItem(code: .materials,
                message: "glTF PBR approximates unbaked spatial inputs and unsupported shader closures. Bake maps for spatial variation.",
                affectedEntities: projectedMaterials))
        }
        if !unsupportedMaterialEntities.isEmpty {
            losses.append(ExchangeLossItem(
                code: .materials,
                message: "Core glTF 2.0 requires clamping out-of-range material factors (e.g., base color above 1, negative glow or scalar parameters outside [0, 1]).",
                affectedEntities: unsupportedMaterialEntities
            ))
        }

        if !objectsWithEvaluatedModifiers.isEmpty {
            informationalNotes.append(
                "Evaluated modifier stacks at full quality for \(objectsWithEvaluatedModifiers.joined(separator: ", ")); base edit cages remain in the native project."
            )
        }

        if !meshesWithUVPins.isEmpty {
            informationalNotes.append(
                "Removed native UV pin flags during export for \(meshesWithUVPins.joined(separator: ", ")); UV pins remain in the native project."
            )
        }

        informationalNotes += boneNames.notes
        // A scene with nothing but skeletons and their moves is a motion file.
        if nodes.isEmpty, options.currentPoseFrame == nil, !snapshot.clips.isEmpty, !snapshot.objects.values.contains(where: { $0.kind.meshData != nil }) {
            for skeleton in snapshot.skeletons.values.sorted(by: { ($0.name, $0.id) < ($1.name, $1.id) }) where !skeleton.joints.isEmpty && seenSkeletonIDs.insert(skeleton.id).inserted {
                do { try skeleton.validateRig() } catch {
                    errors.append(DiagnosticItem(code: "GLB_INVALID_ARMATURE", severity: .error, message: error.localizedDescription, targetEntity: skeleton.id.uuidString))
                    continue
                }
                referencedSkeletonIDs.append(skeleton.id)
            }
            if !referencedSkeletonIDs.isEmpty { informationalNotes.append("The scene has no mesh, so the file holds only bones and their moves.") }
        }

        // 5. Inspect & bake animations (IO-01 / ANIM-01)
        // Keep the full snapshot for linked actions, drivers and rig evaluation.
        // Filter the animations we bake, never the data they can reference.
        if let requested = options.clipID, snapshot.clips[requested] == nil {
            errors.append(.init(code: "GLB_UNKNOWN_CLIP", severity: .error,
                message: "The chosen clip no longer exists. Choose another clip.", targetEntity: requested.uuidString))
        }
        let sortedClips = snapshot.clips.values.filter { clip in
            options.currentPoseFrame != nil || options.clipID == nil || clip.id == options.clipID
        }.sorted { a, b in
            if a.id == b.id { return false }
            if a.id == snapshot.renderSettings.activeClipID { return true }
            if b.id == snapshot.renderSettings.activeClipID { return false }
            if a.name != b.name { return a.name < b.name }
            return a.id < b.id
        }

        var opticsTrackEntities: [String] = []
        var animatedClipNames: [String] = []
        var pivots = [ObjectID: PivotNode]()
        if options.useMotionPivots && (options.currentPoseFrame != nil || moving.isEmpty || sortedClips.count != 1) {
            errors.append(DiagnosticItem(code: "GLB_PIVOT_SCOPE", severity: .error,
                message: "Motion pivots require a moving root constraint, one clip and animated GLB export. Disable pivots for ordinary animation or a single pose."))
        }
        var bakedClips: [BakedClipPlan] = []
        var clipNameAllocator = UniqueNameAllocator()

        for id in referencedSkeletonIDs {
            if let rig = snapshot.skeletons[id], let connected = rig.rigAuthoring?.connectedJoints {
                informationalNotes.append("‘\(rig.name)’ exports \(connected.count) connected heads as fixed local offsets. Edit connections and inactive head translation keys stay in the native rig.")
            }
        }
        let controlled = referencedSkeletonIDs.compactMap { snapshot.skeletons[$0] }.filter { skeleton in
            skeleton.carrier != nil || skeleton.ikConstraints.contains(where: { $0.weight > 0 }) || !skeleton.poseOverrides.isEmpty ||
                skeleton.rigAuthoring?.constraints.isEmpty == false || skeleton.relations.contains(where: \.isActive) || skeleton.rigAuthoring?.correctives.isEmpty == false
        }
        // Blinking follows from the time, so the file needs samples of it.
        let driven = snapshot.propertyAnimation?.isEmpty == false || includedIDs.contains { snapshot.objects[$0]?.kind.meshData?.blinking != nil }
        if options.currentPoseFrame == nil {
            if (!controlled.isEmpty || driven) && sortedClips.isEmpty {
                losses.append(ExchangeLossItem(code: .animation,
                    message: "Without an animation range only the rest rig and default shape weights are exported.",
                    affectedEntities: controlled.map(\.name)))
            } else if !controlled.isEmpty || driven || sortedClips.contains(where: \.requiresActionBake) {
                losses.append(ExchangeLossItem(code: .animation,
                    message: ExchangeLossItem.sampledForGLTF,
                    affectedEntities: controlled.map(\.name)))
            }
        }
        if options.currentPoseFrame == nil { losses.append(contentsOf: CameraCutLoss.items(snapshot, clips: sortedClips, exporting: includedIDs)) }
        for original in sortedClips {
            let bake = options.currentPoseFrame == nil && (!controlled.isEmpty || driven || original.requiresActionBake)
            var clip: AnimationClip
            if bake && options.useMotionPivots {
                errors.append(DiagnosticItem(code: "GLB_PIVOT_BAKE", severity: .error,
                    message: "Disable motion pivots for actions, drivers or a controlled rig requiring a separate bake."))
                continue
            }
            if bake {
                do {
                    let dynamics = seenSkeletonIDs.contains { snapshot.skeletons[$0]?.bodyDynamics != nil }
                    var sample = try AnimationEvaluator.bakedAction(snapshot: snapshot, clipID: original.id, inWorld: true,
                                                                    includeHalfFrames: dynamics)
                    sample.name = original.name
                    clip = sample
                } catch {
                    errors.append(DiagnosticItem(code: "GLB_ACTION_BAKE_FAILED", severity: .error,
                        message: "Cannot sample '\(original.name)': \(error.localizedDescription)", targetEntity: original.id.uuidString))
                    continue
                }
            } else {
                clip = original
            }
            if let gameAssets { clip = gameAssets.mirroringShapeChannels(clip) }
            // The bones already travel with the object that carries them. A skin whose node travels too would go twice as far
            // in programs that read both. Only parts that hang on the node still need its way.
            clip.tracks.removeAll { track in
                guard track.target.isTransformChannel else { return false }
                let id = track.target.objectID
                return controlled.contains { $0.carrier?.objectID == id } && nodes[id]?.skinBinding != nil && !includedIDs.contains { snapshot.objects[$0]?.parentID == id }
            }
            // Already sampled object locals must not pass through constraints twice.
            let motionIDs: Set<ObjectID> = bake ? [] : constrained
            let hasAnyNonEmptyTrack = clip.tracks.contains { !$0.keyframes.isEmpty }
            if hasAnyNonEmptyTrack || !moving.isEmpty {
                animatedClipNames.append(clip.name)
            }

            for track in clip.tracks where !track.keyframes.isEmpty {
                switch track.target {
                case .cameraFocalLength(let oid), .lightIntensity(let oid):
                    let entityName = snapshot.objects[oid]?.name ?? oid.uuidString
                    opticsTrackEntities.append("\(clip.name):\(entityName)")
                case .objectTranslation, .objectRotation, .objectScale,
                     .jointTranslation, .jointRotation, .jointScale, .shapeKeyWeight:
                    break
                }
            }

            if options.currentPoseFrame == nil {
                // Validate clip tracks targeting exported objects, joints, and morph targets
                var bakedTracks: [BakedTrackPlan] = []
                let originTick = clipOriginTick(
                    for: clip,
                    includedIDs: includedIDs,
                    referencedSkeletonIDs: seenSkeletonIDs
                )

                do {
                    let motion = try ConstrainedMotion.sample(snapshot: snapshot, clip: clip, objectIDs: motionIDs)
                    for id in motionIDs.sorted() {
                        guard let samples = motion[id], !samples.isEmpty else {
                            throw ExchangeError.invalidInput("Missing samples for \(id.uuidString).")
                        }
                        var times = samples.map { Float(TimeClock.ticksToSeconds($0.tick - originTick)) }
                        for i in times.indices.dropFirst() {
                            // A one-tick guard just before a hold may round to the same Float.
                            if samples[i].tick - samples[i-1].tick == 1 && times[i-1] == times[i] {
                                times[i-1] = times[i].nextDown
                            }
                            guard times[i] > times[i-1], times[i-1] >= 0,
                                  i == 1 || times[i-1] > times[i-2] else {
                                throw ExchangeError.invalidInput("Insufficient timestamp precision for \(id.uuidString).")
                            }
                        }
                        let target = ExportAnimationTarget.object(id)
                        let translations: [SIMD3<Float>]
                        let rotations: [SIMD4<Float>]
                        if options.useMotionPivots, let obj = snapshot.objects[id], ConstrainedMotion.timeDriven(obj) {
                            guard sortedClips.count == 1, nodes[id]?.skinBinding == nil,
                                  !clip.tracks.contains(where: { $0.target.objectID == id && $0.target.isTransformChannel }) else {
                                throw ExchangeError.invalidInput("Motion pivots require one clip and a rigid object without keyed transforms.")
                            }
                            let name = nameAllocator.allocate(obj.name + "_MotionPivot", fallback: "MotionPivot")
                            let pivot = try RigidMotionPivot(object: obj, samples: samples)
                            pivots[id] = PivotNode(name: name, origin: pivot.parent[0].translation)
                            translations = pivot.child.map { SIMD3<Float>($0.translation) }
                            rotations = pivot.child.map { normalizedFloatQuat($0.rotation) }
                            bakedTracks.append(BakedTrackPlan(target: .pivot(id), path: "translation", interpolation: "LINEAR",
                                times: times, values: .vec3(pivot.parent.map { SIMD3<Float>($0.translation) })))
                            bakedTracks.append(BakedTrackPlan(target: .pivot(id), path: "rotation", interpolation: "LINEAR",
                                times: times, values: .quat(pivot.parent.map { normalizedFloatQuat($0.rotation) })))
                            informationalNotes.append("Added rigid parent ‘\(name)’ above ‘\(obj.name)’ for 30 Hz resampling. Node paths and local transforms change in the exported copy. Verify motion in the receiving application.")
                        } else {
                            translations = samples.map { SIMD3<Float>($0.transform.translation) }
                            rotations = samples.map { normalizedFloatQuat($0.transform.rotation) }
                        }
                        bakedTracks.append(BakedTrackPlan(target: target, path: "translation", interpolation: "LINEAR",
                            times: times, values: .vec3(translations)))
                        bakedTracks.append(BakedTrackPlan(target: target, path: "rotation", interpolation: "LINEAR",
                            times: times, values: .quat(rotations)))
                        bakedTracks.append(BakedTrackPlan(target: target, path: "scale", interpolation: "LINEAR",
                            times: times, values: .vec3(samples.map { SIMD3<Float>($0.transform.scale) })))
                    }
                } catch {
                    errors.append(DiagnosticItem(code: "GLB_MOTION_BAKE_FAILED", severity: .error,
                        message: snapshot.heldElsewhereAdvice(scopeIDs) ?? "Cannot bake '\(clip.name)': \(error.localizedDescription)", targetEntity: clip.id.uuidString))
                }

                var shapeKeyTracksByObject: [ObjectID: [ShapeKeyID: AnimationTrack]] = [:]

                for track in clip.tracks where !track.keyframes.isEmpty {
                    switch track.target {
                    case .objectTranslation(let oid), .objectRotation(let oid), .objectScale(let oid):
                        guard includedIDs.contains(oid), !motionIDs.contains(oid), held[oid] == nil else { continue }

                        if case .objectScale = track.target {
                            let scaleErrors = AnimationEvaluator.validateScaleTrack(track)
                            if !scaleErrors.isEmpty {
                                errors.append(contentsOf: scaleErrors)
                                continue
                            }
                        }

                        if case .objectRotation = track.target {
                            for key in track.keyframes where key.interpolation == .cubicHermite {
                                errors.append(DiagnosticItem(
                                    code: "GLB_UNSUPPORTED_QUAT_CUBIC",
                                    severity: .error,
                                    message: "Clip '\(clip.name)' has unsupported cubic Hermite quaternion rotation on '\(snapshot.objects[oid]?.name ?? oid.uuidString)'.",
                                    targetEntity: track.id.uuidString,
                                    suggestedAction: "Switch rotation keys to Linear or Step interpolation."
                                ))
                            }
                        }

                        do {
                            let baked = try bakeOrExtractTrack(
                                track: track,
                                clip: clip,
                                originTick: originTick,
                                warnings: &warnings
                            )
                            bakedTracks.append(baked)
                        } catch {
                            errors.append(DiagnosticItem(
                                code: "GLB_ANIM_BAKE_FAILED",
                                severity: .error,
                                message: "Failed to bake animation track in clip '\(clip.name)': \(error.localizedDescription)",
                                targetEntity: track.id.uuidString,
                                suggestedAction: "Simplify extreme cubic tangent slopes or insert intermediate keyframes."
                            ))
                        }

                    case .jointTranslation(let skelID, let jointID), .jointRotation(let skelID, let jointID), .jointScale(let skelID, let jointID):
                        guard seenSkeletonIDs.contains(skelID),
                              let skel = snapshot.skeletons[skelID],
                              let joint = skel.joints.first(where: { $0.id == jointID }) else { continue }

                        // The rest node already stores the fixed offset. Passing
                        // through inactive translations would detach the head.
                        if case .jointTranslation = track.target, skel.isConnected(jointID), !skel.headsMovedByRelations.contains(jointID) { continue }
                        if case .jointRotation = track.target {
                            for key in track.keyframes where key.interpolation == .cubicHermite {
                                errors.append(DiagnosticItem(
                                    code: "GLB_UNSUPPORTED_QUAT_CUBIC",
                                    severity: .error,
                                    message: "Clip '\(clip.name)' has unsupported cubic Hermite quaternion rotation on joint '\(joint.name)'.",
                                    targetEntity: track.id.uuidString,
                                    suggestedAction: "Switch rotation keys to Linear or Step interpolation."
                                ))
                            }
                        }

                        do {
                            let baked = try bakeOrExtractTrack(
                                track: track,
                                clip: clip,
                                originTick: originTick,
                                warnings: &warnings
                            )
                            bakedTracks.append(baked)
                        } catch {
                            errors.append(DiagnosticItem(
                                code: "GLB_ANIM_BAKE_FAILED",
                                severity: .error,
                                message: "Failed to bake joint animation track in clip '\(clip.name)': \(error.localizedDescription)",
                                targetEntity: track.id.uuidString,
                                suggestedAction: "Simplify extreme cubic tangent slopes or insert intermediate keyframes."
                            ))
                        }

                    case .shapeKeyWeight(let oid, let shapeKeyID):
                        guard includedIDs.contains(oid),
                              let nodePlan = nodes[oid],
                              nodePlan.shapeKeys.contains(where: { $0.id == shapeKeyID }) else { continue }
                        shapeKeyTracksByObject[oid, default: [:]][shapeKeyID] = track

                    case .lightIntensity, .cameraFocalLength:
                        continue
                    }
                }

                // Pack morph target weight animations per object in deterministic scene order
                for oid in orderedExportIDs {
                    guard let tracksBySK = shapeKeyTracksByObject[oid], !tracksBySK.isEmpty,
                          let nodePlan = nodes[oid], !nodePlan.shapeKeys.isEmpty else { continue }
                    do {
                        let baked = try bakeOrExtractShapeKeyWeightsTrack(
                            objectID: oid,
                            shapeKeys: nodePlan.shapeKeys,
                            tracksByShapeKeyID: tracksBySK,
                            clip: clip,
                            originTick: originTick,
                            warnings: &warnings
                        )
                        bakedTracks.append(baked)
                    } catch {
                        errors.append(DiagnosticItem(
                            code: "GLB_ANIM_BAKE_FAILED",
                            severity: .error,
                            message: "Failed to bake shape key weight animation on '\(nodePlan.uniqueName)' in clip '\(clip.name)': \(error.localizedDescription)",
                            targetEntity: oid.uuidString,
                            suggestedAction: "Simplify extreme cubic tangent slopes or insert intermediate keyframes."
                        ))
                    }
                }

                if !bakedTracks.isEmpty {
                    let uniqueClipName = clipNameAllocator.allocate(clip.name, fallback: "Clip")
                    let extras = GLBFrameRate.extras(clip, preservePlayback: preservePlayback)
                    bakedClips.append(BakedClipPlan(name: uniqueClipName, tracks: bakedTracks, extras: extras))
                }
            }
        }

        if !lensCameras.isEmpty {
            losses.append(ExchangeLossItem(code: .optics,
                message: "glTF has no lens shift or depth of field. MacPoly reads them back from this file, but other apps show the picture without them.",
                affectedEntities: lensCameras.sorted()))
        }
        if !opticsTrackEntities.isEmpty {
            losses.append(ExchangeLossItem(
                code: .optics,
                message: "glTF 2.0 core export omits animated camera focal length and light intensity curves.",
                affectedEntities: opticsTrackEntities
            ))
        }

        if options.currentPoseFrame != nil && !animatedClipNames.isEmpty {
            losses.append(ExchangeLossItem(
                code: .animation,
                message: "Current Pose export freezes frame \(options.currentPoseFrame!) and omits \(animatedClipNames.count) animation clip(s).",
                affectedEntities: animatedClipNames
            ))
        }

        var quantizers = [String: DracoMesh.Quantizer]()
        if let bits = options.dracoBits {
            var keys = Set(nodes.values.compactMap(\.meshContentKey))
            for batch in packet.instanceBatches where !batch.placements.isEmpty &&
                nodes[batch.prototype.objectID]?.isAncestorOnlyEmpty == false {
                keys.insert(batch.prototype.contentKey)
            }
            if keys.isEmpty {
                errors.append(.init(code: "GLB_DRACO_EMPTY", severity: .error, message: "Draco requires a triangle mesh."))
            }
            for key in keys.sorted() {
                guard let mesh = packet.meshes[key] else { continue }
                do {
                    let quantizer = try DracoMesh.Quantizer(mesh: mesh.displayMesh, bits: bits)
                    try quantizer.validateTriangles(mesh.displayMesh)
                    quantizers[key] = quantizer
                } catch {
                    errors.append(.init(code: "GLB_DRACO_INVALID", severity: .error, message: error.localizedDescription))
                }
            }
            if !quantizers.isEmpty {
                let position = quantizers.values.map(\.positionStep).max() ?? 0
                let uv = quantizers.values.map(\.textureStep).max() ?? 0
                warnings.append(.init(code: "GLB_DRACO_QUANTIZATION", severity: .warning,
                    message: "Lossy \(bits)-bit Draco. Largest grid steps are \(position) local metres and \(uv) in UV0. A Draco decoder is required."))
            }
        }

        MeshMotionExport.appendLoss(snapshot, ids: includedIDs, format: "glTF", frame: options.currentPoseFrame, to: &losses)
        ParticleExport.appendLoss(source, ids: includedIDs, format: "glTF", frame: options.currentPoseFrame, to: &losses)
        ExchangeRegistry.appendAuthoringLosses(snapshot, to: &losses, carriesGameAssets: true)
        var report = ExchangeConversionReport(
            losses: losses,
            informationalNotes: informationalNotes,
            warnings: warnings,
            errors: errors
        )
        report.exportedClipNames = bakedClips.map(\.name)
        report.materialJoin = materialJoin
        report.noteBones(crowdedPoints, eight: options.eightBones, format: "glTF")
        if !pivots.isEmpty && !report.isBlocked {
            // RigidMotionPivot accepts only roots. Use the actual allocated
            // names so collisions match both ordinary and pivot GLB files.
            report.motionPathChanges = orderedExportIDs.compactMap { id in
                guard let parent = pivots[id], let child = nodes[id] else { return nil }
                return GLBMotionPathChange(objectID: id, originalPath: [child.uniqueName],
                                           exportedPath: [parent.name, child.uniqueName])
            }
        }

        return ExportPlan(
            preservePlayback: preservePlayback,
            snapshot: prepared,
            options: options,
            packet: packet,
            orderedNodeIDs: orderedExportIDs,
            nodes: nodes,
            rootNodeIDs: rootNodeIDs,
            referencedSkeletonIDs: referencedSkeletonIDs,
            clips: bakedClips,
            pivots: pivots,
            report: report, quantizers: quantizers,
            gameAssets: gameAssets, convention: convention
        )
    }

    // MARK: - Animation Extraction & Bounded Linear Baking (IO-01 / ANIM-01)

    private static func clipOriginTick(
        for clip: AnimationClip,
        includedIDs: Set<ObjectID>,
        referencedSkeletonIDs: Set<SkeletonID>
    ) -> Int64 {
        var origin = clip.startTick
        for track in clip.tracks {
            let relevant: Bool
            switch track.target {
            case .objectTranslation(let oid), .objectRotation(let oid), .objectScale(let oid),
                 .shapeKeyWeight(let oid, _):
                relevant = includedIDs.contains(oid)
            case .jointTranslation(let skelID, _), .jointRotation(let skelID, _), .jointScale(let skelID, _):
                relevant = referencedSkeletonIDs.contains(skelID)
            case .lightIntensity, .cameraFocalLength:
                relevant = false
            }
            guard relevant else { continue }
            if let first = track.keyframes.min(by: { $0.tick < $1.tick }), first.tick < origin {
                origin = first.tick
            }
        }
        return origin
    }

    private static func animationTarget(for trackTarget: TrackTarget) throws -> (ExportAnimationTarget, String) {
        switch trackTarget {
        case .objectTranslation(let oid): return (.object(oid), "translation")
        case .objectRotation(let oid): return (.object(oid), "rotation")
        case .objectScale(let oid): return (.object(oid), "scale")
        case .jointTranslation(let skelID, let jointID): return (.joint(skelID, jointID), "translation")
        case .jointRotation(let skelID, let jointID): return (.joint(skelID, jointID), "rotation")
        case .jointScale(let skelID, let jointID): return (.joint(skelID, jointID), "scale")
        case .shapeKeyWeight(let oid, _): return (.object(oid), "weights")
        case .lightIntensity, .cameraFocalLength:
            throw ExchangeError.unsupportedFeature("Non-transform track cannot be exported to glTF.")
        }
    }

    private static func bakeOrExtractTrack(
        track: AnimationTrack,
        clip: AnimationClip,
        originTick: Int64,
        warnings: inout [DiagnosticItem]
    ) throws -> BakedTrackPlan {
        let keys = track.keyframes.sorted { $0.tick < $1.tick }
        guard !keys.isEmpty else {
            throw ExchangeError.invalidInput("Track has no keyframes.")
        }

        let (animTarget, path) = try animationTarget(for: track.target)

        // Validate keyframe values are finite
        for k in keys {
            guard k.value.isFinite else {
                throw ExchangeError.invalidInput("Non-finite keyframe value at tick \(k.tick).")
            }
        }

        // Check if pure STEP or pure LINEAR (ignoring the last key's outgoing interpolation since it has no following segment)
        let segmentKeys = keys.count > 1 ? Array(keys.dropLast()) : keys
        let allStep = segmentKeys.allSatisfy { $0.interpolation == .step }
        let allLinear = segmentKeys.allSatisfy { $0.interpolation == .linear }

        if keys.count == 1 || allStep || allLinear {
            let mode = (keys.count == 1) ? "LINEAR" : (allStep ? "STEP" : "LINEAR")
            var times: [Float] = []
            times.reserveCapacity(keys.count)
            for k in keys {
                let t = Float(max(0.0, TimeClock.ticksToSeconds(k.tick - originTick)))
                if let prev = times.last, t <= prev {
                    throw ExchangeError.invalidInput("Non-increasing keyframe timestamps in track \(track.id.uuidString).")
                }
                times.append(t)
            }

            switch track.target {
            case .objectTranslation, .objectScale, .jointTranslation, .jointScale:
                var vals: [SIMD3<Float>] = []
                vals.reserveCapacity(keys.count)
                for k in keys {
                    guard case .vec3(let v) = k.value else {
                        throw ExchangeError.invalidInput("Mismatched keyframe value type for \(path) track.")
                    }
                    vals.append(SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z)))
                }
                return BakedTrackPlan(
                    target: animTarget,
                    path: path,
                    interpolation: mode,
                    times: times,
                    values: .vec3(vals)
                )

            case .objectRotation, .jointRotation:
                var vals: [SIMD4<Float>] = []
                vals.reserveCapacity(keys.count)
                var prevQuat: Quatd? = nil
                var denseTimes: [Float] = []
                for (i, k) in keys.enumerated() {
                    guard case .quat(let rawQ) = k.value, var q = rawQ.normalized() else {
                        throw ExchangeError.invalidInput("Invalid quaternion keyframe in rotation track.")
                    }
                    if let prev = prevQuat {
                        q = q.ensuredSignContinuity(relativeTo: prev)
                        // Bound normalized-linear consumer drift while preserving authored keys.
                        if allLinear {
                            let steps = max(1, Int(ceil(prev.angularDistanceDegrees(to: q) / 4)))
                            for step in 1..<steps {
                                let t = Double(step) / Double(steps)
                                let time = times[i-1] + Float(t) * (times[i] - times[i-1])
                                guard time > denseTimes.last!, time < times[i] else {
                                    throw ExchangeError.invalidInput("Insufficient timestamp precision for rotation.")
                                }
                                denseTimes.append(time)
                                vals.append(normalizedFloatQuat(Quatd.slerp(prev, q, t: t)))
                            }
                        }
                    }
                    denseTimes.append(times[i])
                    prevQuat = q
                    vals.append(normalizedFloatQuat(q))
                }
                return BakedTrackPlan(
                    target: animTarget,
                    path: path,
                    interpolation: mode,
                    times: denseTimes,
                    values: .quat(vals)
                )

            default:
                throw ExchangeError.unsupportedFeature("Unsupported track target.")
            }
        }

        // Mixed or cubicHermite track: bounded linear baking per IO-01!
        return try bakeBoundedLinearTrack(
            track: track,
            animTarget: animTarget,
            sortedKeys: keys,
            clip: clip,
            originTick: originTick,
            path: path,
            warnings: &warnings
        )
    }

    private static func bakeBoundedLinearTrack(
        track: AnimationTrack,
        animTarget: ExportAnimationTarget,
        sortedKeys: [Keyframe],
        clip: AnimationClip,
        originTick: Int64,
        path: String,
        warnings: inout [DiagnosticItem]
    ) throws -> BakedTrackPlan {
        let firstTick = sortedKeys.first!.tick
        let lastTick = sortedKeys.last!.tick
        let firstSec = max(0.0, TimeClock.ticksToSeconds(firstTick - originTick))
        let lastSec = max(firstSec, TimeClock.ticksToSeconds(lastTick - originTick))

        let endFrame = max(clip.endFrame, clip.terminalKeyFrame ?? clip.endFrame)

        // Collect all source frames and keyframe times within [firstTick, lastTick]
        var seedTimes: [Double] = []
        for k in sortedKeys {
            seedTimes.append(max(0.0, TimeClock.ticksToSeconds(k.tick - originTick)))
        }
        if endFrame >= clip.startFrame {
            for f in clip.startFrame...endFrame {
                let ft = clip.tick(atFrame: f)
                if ft >= firstTick && ft <= lastTick {
                    seedTimes.append(max(0.0, TimeClock.ticksToSeconds(ft - originTick)))
                }
            }
        }
        seedTimes.sort()

        // Deduplicate near-identical seed timestamps
        var uniqueSeeds: [Double] = []
        for t in seedTimes {
            if let last = uniqueSeeds.last, abs(t - last) < 1e-12 { continue }
            uniqueSeeds.append(t)
        }
        if uniqueSeeds.isEmpty {
            uniqueSeeds = [firstSec, lastSec]
        }

        // Convert keyframe ticks to clip-local seconds for double-precision Hermite evaluation
        let keyTimes = sortedKeys.map { max(0.0, TimeClock.ticksToSeconds($0.tick - originTick)) }

        // Flag any STEP discontinuities inside mixed tracks
        var stepJumpKeyIndices = Set<Int>()
        for i in 0..<(sortedKeys.count - 1) {
            if sortedKeys[i].interpolation == .step && sortedKeys[i].value != sortedKeys[i + 1].value {
                stepJumpKeyIndices.insert(i)
            }
        }
        if !stepJumpKeyIndices.isEmpty {
            warnings.append(DiagnosticItem(
                code: "GLB_STEP_DISCONTINUITY_BAKED",
                severity: .warning,
                message: "Mixed track '\(path)' in clip '\(clip.name)' contains step discontinuities that were approximated during linear baking.",
                targetEntity: track.id.uuidString,
                suggestedAction: "Use uniform STEP or LINEAR interpolation on a track for exact discontinuity representation."
            ))
        }

        switch track.target {
        case .objectTranslation, .objectScale, .jointTranslation, .jointScale:
            let isTranslation = (path == "translation")
            let tolerance = isTranslation ? translationBakeTolerance : scaleBakeTolerance

            func evalVec3At(_ t: Double, preferLeftAtStep: Bool = false) -> SIMD3<Double> {
                evaluateVec3Track(sortedKeys: sortedKeys, keyTimes: keyTimes, at: t, preferLeftAtStep: preferLeftAtStep)
            }

            func subdivideVec3(
                t0: Double, v0: SIMD3<Double>,
                t1: Double, v1: SIMD3<Double>,
                depth: Int,
                outSamples: inout [(Double, SIMD3<Double>)]
            ) throws {
                let dt = t1 - t0
                if dt <= 1e-12 { return }

                let t25 = t0 + 0.25 * dt
                let t50 = t0 + 0.50 * dt
                let t75 = t0 + 0.75 * dt

                let e25 = evalVec3At(t25)
                let e50 = evalVec3At(t50)
                let e75 = evalVec3At(t75)

                let a25 = v0 + (v1 - v0) * 0.25
                let a50 = v0 + (v1 - v0) * 0.50
                let a75 = v0 + (v1 - v0) * 0.75

                let ok: Bool
                if isTranslation {
                    ok = simd_length(e25 - a25) <= tolerance
                        && simd_length(e50 - a50) <= tolerance
                        && simd_length(e75 - a75) <= tolerance
                } else {
                    func maxAbsComp(_ d: SIMD3<Double>) -> Double {
                        max(abs(d.x), max(abs(d.y), abs(d.z)))
                    }
                    ok = maxAbsComp(e25 - a25) <= tolerance
                        && maxAbsComp(e50 - a50) <= tolerance
                        && maxAbsComp(e75 - a75) <= tolerance
                }

                if ok {
                    outSamples.append((t1, v1))
                    return
                }

                if depth >= maxBakeRecursionDepth {
                    throw ExchangeError.invalidInput(
                        "Bounded linear baking exceeded maximum recursion depth (\(maxBakeRecursionDepth)) on \(path) interval [\(t0), \(t1)]."
                    )
                }

                try subdivideVec3(t0: t0, v0: v0, t1: t50, v1: e50, depth: depth + 1, outSamples: &outSamples)
                try subdivideVec3(t0: t50, v0: e50, t1: t1, v1: v1, depth: depth + 1, outSamples: &outSamples)
            }

            var baked: [(Double, SIMD3<Double>)] = [(uniqueSeeds[0], evalVec3At(uniqueSeeds[0]))]
            for i in 0..<(uniqueSeeds.count - 1) {
                let t0 = uniqueSeeds[i]
                let t1 = uniqueSeeds[i + 1]
                let segIdx = findSegment(keyTimes: keyTimes, at: 0.5 * (t0 + t1))
                let isStepSeg = sortedKeys[segIdx].interpolation == .step

                if isStepSeg {
                    let holdVal = evalVec3At(t0)
                    let endVal = evalVec3At(t1)
                    if simd_length(endVal - holdVal) > 1e-12 {
                        // Insert a pre-jump hold sample strictly before t1 in Float32 space
                        let t1Float = Float(t1)
                        let preJumpFloat = t1Float.nextDown
                        let t0Float = Float(t0)
                        if preJumpFloat > t0Float {
                            baked.append((Double(preJumpFloat), holdVal))
                        }
                    }
                    baked.append((t1, endVal))
                } else {
                    let v0 = evalVec3At(t0)
                    let v1 = evalVec3At(t1)
                    try subdivideVec3(t0: t0, v0: v0, t1: t1, v1: v1, depth: 0, outSamples: &baked)
                }
            }

            // Ensure strictly increasing Float32 timestamps
            var times: [Float] = []
            var vals: [SIMD3<Float>] = []
            times.reserveCapacity(baked.count)
            vals.reserveCapacity(baked.count)
            for (t, v) in baked {
                let tf = Float(t)
                if let prev = times.last, tf <= prev {
                    continue
                }
                times.append(tf)
                vals.append(SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z)))
            }
            return BakedTrackPlan(
                target: animTarget,
                path: path,
                interpolation: "LINEAR",
                times: times,
                values: .vec3(vals)
            )

        case .objectRotation, .jointRotation:
            func evalQuatAt(_ t: Double) -> Quatd {
                evaluateQuatTrack(sortedKeys: sortedKeys, keyTimes: keyTimes, at: t)
            }

            func subdivideQuat(
                t0: Double, q0: Quatd,
                t1: Double, q1: Quatd,
                depth: Int,
                outSamples: inout [(Double, Quatd)]
            ) throws {
                let dt = t1 - t0
                if dt <= 1e-12 { return }
                let t25 = t0 + 0.25 * dt
                let t50 = t0 + 0.50 * dt
                let t75 = t0 + 0.75 * dt

                let e25 = evalQuatAt(t25)
                let e50 = evalQuatAt(t50)
                let e75 = evalQuatAt(t75)

                let a25 = Quatd.slerp(q0, q1, t: 0.25)
                let a50 = Quatd.slerp(q0, q1, t: 0.50)
                let a75 = Quatd.slerp(q0, q1, t: 0.75)

                if e25.angularDistanceDegrees(to: a25) <= rotationBakeToleranceDegrees
                    && e50.angularDistanceDegrees(to: a50) <= rotationBakeToleranceDegrees
                    && e75.angularDistanceDegrees(to: a75) <= rotationBakeToleranceDegrees {
                    outSamples.append((t1, q1))
                    return
                }

                if depth >= maxBakeRecursionDepth {
                    throw ExchangeError.invalidInput(
                        "Bounded linear baking exceeded maximum recursion depth (\(maxBakeRecursionDepth)) on rotation interval [\(t0), \(t1)]."
                    )
                }

                try subdivideQuat(t0: t0, q0: q0, t1: t50, q1: e50, depth: depth + 1, outSamples: &outSamples)
                try subdivideQuat(t0: t50, q0: e50, t1: t1, q1: q1, depth: depth + 1, outSamples: &outSamples)
            }

            var baked: [(Double, Quatd)] = [(uniqueSeeds[0], evalQuatAt(uniqueSeeds[0]))]
            for i in 0..<(uniqueSeeds.count - 1) {
                let t0 = uniqueSeeds[i]
                let t1 = uniqueSeeds[i + 1]
                let segIdx = findSegment(keyTimes: keyTimes, at: 0.5 * (t0 + t1))
                let isStepSeg = sortedKeys[segIdx].interpolation == .step

                if isStepSeg {
                    let holdVal = evalQuatAt(t0)
                    let endVal = evalQuatAt(t1)
                    if holdVal.angularDistanceDegrees(to: endVal) > 1e-6 {
                        let t1Float = Float(t1)
                        let preJumpFloat = t1Float.nextDown
                        let t0Float = Float(t0)
                        if preJumpFloat > t0Float {
                            baked.append((Double(preJumpFloat), holdVal))
                        }
                    }
                    baked.append((t1, endVal))
                } else {
                    let q0 = evalQuatAt(t0)
                    let q1 = evalQuatAt(t1)
                    try subdivideQuat(t0: t0, q0: q0, t1: t1, q1: q1, depth: 0, outSamples: &baked)
                }
            }

            var times: [Float] = []
            var vals: [SIMD4<Float>] = []
            times.reserveCapacity(baked.count)
            vals.reserveCapacity(baked.count)
            var prevQ: Quatd? = nil
            for (t, rawQ) in baked {
                let tf = Float(t)
                if let prev = times.last, tf <= prev { continue }
                var q = rawQ.normalized() ?? .identity
                if let pq = prevQ {
                    q = q.ensuredSignContinuity(relativeTo: pq)
                }
                prevQ = q
                times.append(tf)
                vals.append(normalizedFloatQuat(q))
            }
            return BakedTrackPlan(
                target: animTarget,
                path: path,
                interpolation: "LINEAR",
                times: times,
                values: .quat(vals)
            )

        default:
            throw ExchangeError.unsupportedFeature("Unsupported track target for baking.")
        }
    }

    private static func bakeOrExtractShapeKeyWeightsTrack(
        objectID: ObjectID,
        shapeKeys: [ShapeKey],
        tracksByShapeKeyID: [ShapeKeyID: AnimationTrack],
        clip: AnimationClip,
        originTick: Int64,
        warnings: inout [DiagnosticItem]
    ) throws -> BakedTrackPlan {
        let targetCount = shapeKeys.count
        var sortedTracks: [(index: Int, keys: [Keyframe], keyTimes: [Double])] = []
        var allTicksSet = Set<Int64>()
        var allStep = true
        var allLinear = true
        var anyStepJump = false
        var minTick = Int64.max
        var maxTick = Int64.min

        for (idx, sk) in shapeKeys.enumerated() {
            guard let track = tracksByShapeKeyID[sk.id], !track.keyframes.isEmpty else { continue }
            let keys = track.keyframes.sorted { $0.tick < $1.tick }
            for k in keys {
                guard k.value.isFinite else {
                    throw ExchangeError.invalidInput("Non-finite shape key weight at tick \(k.tick).")
                }
                guard case .scalar = k.value else {
                    throw ExchangeError.invalidInput("Mismatched keyframe value type for shape key weight track.")
                }
                allTicksSet.insert(k.tick)
                if k.tick < minTick { minTick = k.tick }
                if k.tick > maxTick { maxTick = k.tick }
            }
            let segKeys = keys.count > 1 ? Array(keys.dropLast()) : keys
            if !segKeys.allSatisfy({ $0.interpolation == .step }) { allStep = false }
            if !segKeys.allSatisfy({ $0.interpolation == .linear }) { allLinear = false }
            if keys.count > 1 {
                for i in 0..<(keys.count - 1) {
                    if keys[i].interpolation == .step && keys[i].value != keys[i + 1].value {
                        anyStepJump = true
                    }
                }
            }
            let kTimes = keys.map { max(0.0, TimeClock.ticksToSeconds($0.tick - originTick)) }
            sortedTracks.append((index: idx, keys: keys, keyTimes: kTimes))
        }

        guard !sortedTracks.isEmpty else {
            throw ExchangeError.invalidInput("No keyframes found for shape key weight tracks.")
        }

        let trackByIndex = Dictionary(uniqueKeysWithValues: sortedTracks.map { ($0.index, ($0.keys, $0.keyTimes)) })

        func evalWeightsAt(_ t: Double, preferLeftAtStep: Bool = false) -> [Double] {
            var out = [Double](repeating: 0.0, count: targetCount)
            for idx in 0..<targetCount {
                if let (keys, kTimes) = trackByIndex[idx] {
                    out[idx] = shapeKeys[idx].limited(evaluateScalarTrack(
                        sortedKeys: keys,
                        keyTimes: kTimes,
                        at: t,
                        preferLeftAtStep: preferLeftAtStep
                    ))
                } else {
                    out[idx] = shapeKeys[idx].weight
                }
            }
            return out
        }

        let sortedTicks = allTicksSet.sorted()
        if sortedTicks.count == 1 || allStep || allLinear {
            let mode = (sortedTicks.count == 1) ? "LINEAR" : (allStep ? "STEP" : "LINEAR")
            var times: [Float] = []
            var packed: [Float] = []
            times.reserveCapacity(sortedTicks.count)
            packed.reserveCapacity(sortedTicks.count * targetCount)
            for tick in sortedTicks {
                let tSec = max(0.0, TimeClock.ticksToSeconds(tick - originTick))
                let tf = Float(tSec)
                if let prev = times.last, tf <= prev {
                    throw ExchangeError.invalidInput("Non-increasing timestamps in shape key weight tracks.")
                }
                times.append(tf)
                let w = evalWeightsAt(tSec)
                for val in w { packed.append(Float(val)) }
            }
            return BakedTrackPlan(
                target: .object(objectID),
                path: "weights",
                interpolation: mode,
                times: times,
                values: .weights(packed)
            )
        }

        // Mixed or cubicHermite shape key tracks: bounded linear baking
        if anyStepJump {
            warnings.append(DiagnosticItem(
                code: "GLB_STEP_DISCONTINUITY_BAKED",
                severity: .warning,
                message: "Mixed morph weight tracks in clip '\(clip.name)' contain step discontinuities that were approximated during linear baking.",
                targetEntity: objectID.uuidString,
                suggestedAction: "Use uniform STEP or LINEAR interpolation for exact step discontinuities."
            ))
        }

        var seedTimes: [Double] = sortedTicks.map { max(0.0, TimeClock.ticksToSeconds($0 - originTick)) }
        let endFrame = max(clip.endFrame, clip.terminalKeyFrame ?? clip.endFrame)
        if endFrame >= clip.startFrame {
            for f in clip.startFrame...endFrame {
                let ft = clip.tick(atFrame: f)
                if ft >= minTick && ft <= maxTick {
                    seedTimes.append(max(0.0, TimeClock.ticksToSeconds(ft - originTick)))
                }
            }
        }
        seedTimes.sort()
        var uniqueSeeds: [Double] = []
        for t in seedTimes {
            if let last = uniqueSeeds.last, abs(t - last) < 1e-12 { continue }
            uniqueSeeds.append(t)
        }

        func maxWeightDiff(_ a: [Double], _ b: [Double]) -> Double {
            var m = 0.0
            for i in 0..<a.count {
                let d = abs(a[i] - b[i])
                if d > m { m = d }
            }
            return m
        }

        func lerpWeights(_ a: [Double], _ b: [Double], u: Double) -> [Double] {
            var out = [Double](repeating: 0.0, count: a.count)
            for i in 0..<a.count {
                out[i] = a[i] + (b[i] - a[i]) * u
            }
            return out
        }

        func subdivideWeights(
            t0: Double, v0: [Double],
            t1: Double, v1: [Double],
            depth: Int,
            outSamples: inout [(Double, [Double])]
        ) throws {
            let dt = t1 - t0
            if dt <= 1e-12 { return }
            let t25 = t0 + 0.25 * dt
            let t50 = t0 + 0.50 * dt
            let t75 = t0 + 0.75 * dt

            let e25 = evalWeightsAt(t25)
            let e50 = evalWeightsAt(t50)
            let e75 = evalWeightsAt(t75)

            let ok = maxWeightDiff(e25, lerpWeights(v0, v1, u: 0.25)) <= weightBakeTolerance
                && maxWeightDiff(e50, lerpWeights(v0, v1, u: 0.50)) <= weightBakeTolerance
                && maxWeightDiff(e75, lerpWeights(v0, v1, u: 0.75)) <= weightBakeTolerance

            if ok {
                outSamples.append((t1, v1))
                return
            }
            if depth >= maxBakeRecursionDepth {
                throw ExchangeError.invalidInput(
                    "Bounded linear baking exceeded maximum recursion depth (\(maxBakeRecursionDepth)) on weights interval [\(t0), \(t1)]."
                )
            }
            try subdivideWeights(t0: t0, v0: v0, t1: t50, v1: e50, depth: depth + 1, outSamples: &outSamples)
            try subdivideWeights(t0: t50, v0: e50, t1: t1, v1: v1, depth: depth + 1, outSamples: &outSamples)
        }

        var baked: [(Double, [Double])] = [(uniqueSeeds[0], evalWeightsAt(uniqueSeeds[0]))]
        for i in 0..<(uniqueSeeds.count - 1) {
            let t0 = uniqueSeeds[i]
            let t1 = uniqueSeeds[i + 1]
            let mid = 0.5 * (t0 + t1)
            let hasStepSeg = sortedTracks.contains { entry in
                guard entry.keys.count > 1 else { return false }
                let segIdx = findSegment(keyTimes: entry.keyTimes, at: mid)
                return entry.keys[segIdx].interpolation == .step
            }
            let v0 = evalWeightsAt(t0)
            let v1 = evalWeightsAt(t1)
            if hasStepSeg {
                let leftAtEnd = evalWeightsAt(t1, preferLeftAtStep: true)
                if maxWeightDiff(leftAtEnd, v1) > 1e-9 {
                    let t1Float = Float(t1)
                    let preJumpFloat = t1Float.nextDown
                    if preJumpFloat > Float(t0) {
                        baked.append((Double(preJumpFloat), leftAtEnd))
                    }
                }
                baked.append((t1, v1))
            } else {
                try subdivideWeights(t0: t0, v0: v0, t1: t1, v1: v1, depth: 0, outSamples: &baked)
            }
        }

        var times: [Float] = []
        var packed: [Float] = []
        times.reserveCapacity(baked.count)
        packed.reserveCapacity(baked.count * targetCount)
        for (t, w) in baked {
            let tf = Float(t)
            if let prev = times.last, tf <= prev { continue }
            times.append(tf)
            for val in w { packed.append(Float(val)) }
        }
        return BakedTrackPlan(
            target: .object(objectID),
            path: "weights",
            interpolation: "LINEAR",
            times: times,
            values: .weights(packed)
        )
    }

    private static func evaluateScalarTrack(
        sortedKeys: [Keyframe],
        keyTimes: [Double],
        at t: Double,
        preferLeftAtStep: Bool
    ) -> Double {
        if t <= keyTimes.first! {
            if case .scalar(let v) = sortedKeys.first!.value { return v }
            return 0.0
        }
        if t >= keyTimes.last! {
            if case .scalar(let v) = sortedKeys.last!.value { return v }
            return 0.0
        }
        let idx = findSegment(keyTimes: keyTimes, at: t)
        let k0 = sortedKeys[idx]
        let k1 = sortedKeys[idx + 1]
        guard case .scalar(let v0) = k0.value, case .scalar(let v1) = k1.value else {
            return 0.0
        }
        let t0 = keyTimes[idx]
        let t1 = keyTimes[idx + 1]
        let dt = t1 - t0
        if dt <= 1e-15 || t <= t0 { return v0 }
        if t >= t1 { return preferLeftAtStep && k0.interpolation == .step ? v0 : v1 }
        let u = (t - t0) / dt
        switch k0.interpolation {
        case .step:
            return v0
        case .linear:
            return v0 + (v1 - v0) * u
        case .cubicHermite:
            let u2 = u * u
            let u3 = u2 * u
            let h00 = 2.0 * u3 - 3.0 * u2 + 1.0
            let h10 = (u3 - 2.0 * u2 + u) * dt
            let h01 = -2.0 * u3 + 3.0 * u2
            let h11 = (u3 - u2) * dt
            let m0 = k0.outTangent?.first ?? 0.0
            let m1 = k1.inTangent?.first ?? 0.0
            return h00 * v0 + h10 * m0 + h01 * v1 + h11 * m1
        }
    }

    private static func findSegment(keyTimes: [Double], at t: Double) -> Int {
        var lo = 0
        var hi = keyTimes.count - 2
        while lo <= hi {
            let mid = lo + (hi - lo) / 2
            if keyTimes[mid] <= t {
                if t < keyTimes[mid + 1] {
                    return mid
                }
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return max(0, min(keyTimes.count - 2, lo))
    }

    private static func evaluateVec3Track(
        sortedKeys: [Keyframe],
        keyTimes: [Double],
        at t: Double,
        preferLeftAtStep: Bool
    ) -> SIMD3<Double> {
        if t <= keyTimes.first! {
            if case .vec3(let v) = sortedKeys.first!.value { return v }
            return .zero
        }
        if t >= keyTimes.last! {
            if case .vec3(let v) = sortedKeys.last!.value { return v }
            return .zero
        }
        let idx = findSegment(keyTimes: keyTimes, at: t)
        let k0 = sortedKeys[idx]
        let k1 = sortedKeys[idx + 1]
        guard case .vec3(let v0) = k0.value, case .vec3(let v1) = k1.value else {
            return .zero
        }
        let t0 = keyTimes[idx]
        let t1 = keyTimes[idx + 1]
        let dt = t1 - t0
        if dt <= 1e-15 || t <= t0 { return v0 }
        if t >= t1 { return preferLeftAtStep && k0.interpolation == .step ? v0 : v1 }
        let u = (t - t0) / dt
        switch k0.interpolation {
        case .step:
            return v0
        case .linear:
            return v0 + (v1 - v0) * u
        case .cubicHermite:
            let u2 = u * u
            let u3 = u2 * u
            let h00 = 2.0 * u3 - 3.0 * u2 + 1.0
            let h10 = (u3 - 2.0 * u2 + u) * dt
            let h01 = -2.0 * u3 + 3.0 * u2
            let h11 = (u3 - u2) * dt

            let m0x = (k0.outTangent?.count ?? 0) > 0 ? k0.outTangent![0] : 0.0
            let m0y = (k0.outTangent?.count ?? 0) > 1 ? k0.outTangent![1] : 0.0
            let m0z = (k0.outTangent?.count ?? 0) > 2 ? k0.outTangent![2] : 0.0
            let m1x = (k1.inTangent?.count ?? 0) > 0 ? k1.inTangent![0] : 0.0
            let m1y = (k1.inTangent?.count ?? 0) > 1 ? k1.inTangent![1] : 0.0
            let m1z = (k1.inTangent?.count ?? 0) > 2 ? k1.inTangent![2] : 0.0

            return SIMD3<Double>(
                h00 * v0.x + h10 * m0x + h01 * v1.x + h11 * m1x,
                h00 * v0.y + h10 * m0y + h01 * v1.y + h11 * m1y,
                h00 * v0.z + h10 * m0z + h01 * v1.z + h11 * m1z
            )
        }
    }

    private static func evaluateQuatTrack(
        sortedKeys: [Keyframe],
        keyTimes: [Double],
        at t: Double
    ) -> Quatd {
        if t <= keyTimes.first! {
            if case .quat(let q) = sortedKeys.first!.value { return q.normalized() ?? .identity }
            return .identity
        }
        if t >= keyTimes.last! {
            if case .quat(let q) = sortedKeys.last!.value { return q.normalized() ?? .identity }
            return .identity
        }
        let idx = findSegment(keyTimes: keyTimes, at: t)
        let k0 = sortedKeys[idx]
        let k1 = sortedKeys[idx + 1]
        guard case .quat(let rawQ0) = k0.value, case .quat(let rawQ1) = k1.value else {
            return .identity
        }
        let q0 = rawQ0.normalized() ?? .identity
        let q1 = rawQ1.normalized() ?? .identity
        let t0 = keyTimes[idx]
        let t1 = keyTimes[idx + 1]
        let dt = t1 - t0
        if dt <= 1e-15 || t <= t0 { return q0 }
        if t >= t1 { return q1 }
        let u = (t - t0) / dt
        switch k0.interpolation {
        case .step:
            return q0
        case .linear, .cubicHermite:
            return Quatd.slerp(q0, q1.ensuredSignContinuity(relativeTo: q0), t: u)
        }
    }

    // MARK: - GLB Binary Encoding (Khronos glTF 2.0)

    private struct BufferBuilder {
        var binData = Data()
        var bufferViews: [[String: Any]] = []
        var dracoExpansion = 0
        var accessors: [[String: Any]] = []

        mutating func padTo4() {
            let rem = binData.count % 4
            if rem != 0 {
                binData.append(contentsOf: [UInt8](repeating: 0, count: 4 - rem))
            }
        }

        mutating func appendBufferView(bytes: Data, target: Int? = nil) -> Int {
            padTo4()
            let offset = binData.count
            binData.append(bytes)
            var bv: [String: Any] = [
                "buffer": 0,
                "byteOffset": offset,
                "byteLength": bytes.count
            ]
            if let target {
                bv["target"] = target
            }
            let idx = bufferViews.count
            bufferViews.append(bv)
            return idx
        }

        mutating func appendFloatScalarAccessor(_ values: [Float], includeMinMax: Bool) -> Int {
            var bytes = Data(capacity: values.count * 4)
            var minVal: Float = .greatestFiniteMagnitude
            var maxVal: Float = -.greatestFiniteMagnitude
            for v in values {
                let clean: Float = (v == 0.0) ? 0.0 : v
                if clean < minVal { minVal = clean }
                if clean > maxVal { maxVal = clean }
                var bits = clean.bitPattern.littleEndian
                withUnsafeBytes(of: &bits) { bytes.append(contentsOf: $0) }
            }
            let bvIdx = appendBufferView(bytes: bytes, target: nil)
            var acc: [String: Any] = [
                "bufferView": bvIdx,
                "byteOffset": 0,
                "componentType": 5126, // FLOAT
                "count": values.count,
                "type": "SCALAR"
            ]
            if includeMinMax && !values.isEmpty {
                acc["min"] = [Double(minVal)]
                acc["max"] = [Double(maxVal)]
            }
            let idx = accessors.count
            accessors.append(acc)
            return idx
        }

        mutating func appendVec2Accessor(_ values: [SIMD2<Float>], target: Int?) -> Int {
            var bytes = Data(capacity: values.count * 8)
            for v in values {
                appendFloatLE(v.x, to: &bytes)
                appendFloatLE(v.y, to: &bytes)
            }
            let bvIdx = appendBufferView(bytes: bytes, target: target)
            let acc: [String: Any] = [
                "bufferView": bvIdx,
                "byteOffset": 0,
                "componentType": 5126,
                "count": values.count,
                "type": "VEC2"
            ]
            let idx = accessors.count
            accessors.append(acc)
            return idx
        }

        mutating func appendVec3Accessor(_ values: [SIMD3<Float>], target: Int?, includeMinMax: Bool) -> Int {
            var bytes = Data(capacity: values.count * 12)
            var minV = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
            var maxV = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
            for v in values {
                let cx: Float = (v.x == 0.0) ? 0.0 : v.x
                let cy: Float = (v.y == 0.0) ? 0.0 : v.y
                let cz: Float = (v.z == 0.0) ? 0.0 : v.z
                let clean = SIMD3<Float>(cx, cy, cz)
                minV = simd_min(minV, clean)
                maxV = simd_max(maxV, clean)
                appendFloatLE(cx, to: &bytes)
                appendFloatLE(cy, to: &bytes)
                appendFloatLE(cz, to: &bytes)
            }
            let bvIdx = appendBufferView(bytes: bytes, target: target)
            var acc: [String: Any] = [
                "bufferView": bvIdx,
                "byteOffset": 0,
                "componentType": 5126,
                "count": values.count,
                "type": "VEC3"
            ]
            if includeMinMax && !values.isEmpty {
                acc["min"] = [Double(minV.x), Double(minV.y), Double(minV.z)]
                acc["max"] = [Double(maxV.x), Double(maxV.y), Double(maxV.z)]
            }
            let idx = accessors.count
            accessors.append(acc)
            return idx
        }

        /// Lists of a shape that moves nothing, by their length.
        private var restingShapes = [Int: Int]()

        /// The changes of a shape. Where most points rest, such as the body of a figure that smiles, only those that move are written.
        mutating func appendShapeAccessor(_ values: [SIMD3<Float>]) -> Int {
            // One entry at least, because some readers want a list that is not empty.
            var moving = values.indices.filter { values[$0] != .zero }
            let rests = moving.isEmpty
            // Parts that rest in several shapes, such as shoes in a smile, share one list.
            if rests, let known = restingShapes[values.count] { return known }
            if rests, !values.isEmpty { moving = [0] }
            let wide = values.count > 65_535, small = moving.count * (12 + (wide ? 4 : 2))
            // The description of a short list takes about 400 bytes.
            guard small + 400 < values.count * 12 else {
                let whole = appendVec3Accessor(values, target: 34962, includeMinMax: true)
                if rests { restingShapes[values.count] = whole }
                return whole
            }
            var places = Data(capacity: moving.count * 4), changes = Data(capacity: moving.count * 12)
            var low = SIMD3<Float>.zero, high = SIMD3<Float>.zero
            for i in moving {
                if wide { withUnsafeBytes(of: UInt32(i).littleEndian) { places.append(contentsOf: $0) } } else { withUnsafeBytes(of: UInt16(i).littleEndian) { places.append(contentsOf: $0) } }
                for k in 0..<3 { appendFloatLE(values[i][k] == 0 ? 0 : values[i][k], to: &changes) }
                low = simd_min(low, values[i])
                high = simd_max(high, values[i])
            }
            let indexView = appendBufferView(bytes: places), valueView = appendBufferView(bytes: changes)
            accessors.append(["componentType": 5126, "type": "VEC3", "count": values.count,
                              "min": (0..<3).map { Double(low[$0]) }, "max": (0..<3).map { Double(high[$0]) },
                              "sparse": ["count": moving.count, "indices": ["bufferView": indexView, "componentType": wide ? 5125 : 5123],
                                         "values": ["bufferView": valueView]] as [String: Any]])
            if rests { restingShapes[values.count] = accessors.count - 1 }
            return accessors.count - 1
        }

        mutating func appendVec4Accessor(_ values: [SIMD4<Float>], target: Int?) -> Int {
            var bytes = Data(capacity: values.count * 16)
            for v in values {
                appendFloatLE(v.x, to: &bytes)
                appendFloatLE(v.y, to: &bytes)
                appendFloatLE(v.z, to: &bytes)
                appendFloatLE(v.w, to: &bytes)
            }
            let bvIdx = appendBufferView(bytes: bytes, target: target)
            let acc: [String: Any] = [
                "bufferView": bvIdx,
                "byteOffset": 0,
                "componentType": 5126,
                "count": values.count,
                "type": "VEC4"
            ]
            let idx = accessors.count
            accessors.append(acc)
            return idx
        }

        mutating func appendVec4UInt16Accessor(_ values: [SIMD4<UInt16>], target: Int?) -> Int {
            var bytes = Data(capacity: values.count * 8)
            for v in values {
                for comp in [v.x, v.y, v.z, v.w] {
                    var le = comp.littleEndian
                    withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) }
                }
            }
            let bvIdx = appendBufferView(bytes: bytes, target: target)
            let acc: [String: Any] = [
                "bufferView": bvIdx,
                "byteOffset": 0,
                "componentType": 5123, // UNSIGNED_SHORT
                "count": values.count,
                "type": "VEC4"
            ]
            let idx = accessors.count
            accessors.append(acc)
            return idx
        }

        mutating func appendMat4Accessor(_ matrices: [simd_double4x4]) -> Int {
            var bytes = Data(capacity: matrices.count * 64)
            for m in matrices {
                let cols = [m.columns.0, m.columns.1, m.columns.2, m.columns.3]
                for c in cols {
                    appendFloatLE(Float(c.x), to: &bytes)
                    appendFloatLE(Float(c.y), to: &bytes)
                    appendFloatLE(Float(c.z), to: &bytes)
                    appendFloatLE(Float(c.w), to: &bytes)
                }
            }
            let bvIdx = appendBufferView(bytes: bytes, target: nil)
            let acc: [String: Any] = [
                "bufferView": bvIdx,
                "byteOffset": 0,
                "componentType": 5126, // FLOAT
                "count": matrices.count,
                "type": "MAT4"
            ]
            let idx = accessors.count
            accessors.append(acc)
            return idx
        }

        mutating func appendIndexAccessor(_ indices: [UInt32], vertexCount: Int) -> Int {
            // Use UNSIGNED_SHORT when vertexCount <= 65534 (avoiding 65535 restart sentinel per glTF 2.0 spec)
            let useUInt16 = vertexCount <= 65534
            var bytes = Data(capacity: indices.count * (useUInt16 ? 2 : 4))
            if useUInt16 {
                for idx in indices {
                    var le = UInt16(idx).littleEndian
                    withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) }
                }
            } else {
                for idx in indices {
                    var le = idx.littleEndian
                    withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) }
                }
            }
            let bvIdx = appendBufferView(bytes: bytes, target: 34963) // ELEMENT_ARRAY_BUFFER
            let acc: [String: Any] = [
                "bufferView": bvIdx,
                "byteOffset": 0,
                "componentType": useUInt16 ? 5123 : 5125, // UNSIGNED_SHORT / UNSIGNED_INT
                "count": indices.count,
                "type": "SCALAR"
            ]
            let idx = accessors.count
            accessors.append(acc)
            return idx
        }

        private func appendFloatLE(_ value: Float, to data: inout Data) {
            let clean: Float = (value == 0.0) ? 0.0 : value
            var bits = clean.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        }
    }

    private struct SamplerKey: Hashable {
        let magFilter: Int
        let minFilter: Int
        let wrapS: Int
        let wrapT: Int
    }

    private struct TextureKey: Hashable {
        let imageIndex: Int
        let samplerIndex: Int
    }

    private struct MeshShareKey: Hashable {
        let contentKey: String
        let materialIndices: [Int?]
        let uniqueOwnerObjectID: ObjectID?
    }

    private static func encodeGLB(plan: ExportPlan) throws -> (data: Data, warnings: [DiagnosticItem]) {
        var builder = BufferBuilder()
        let lightScale = Float(1 / plan.snapshot.pointLightPeak)

        var imagesJSON: [[String: Any]] = []
        var imageIndexBySHA: [String: Int] = [:]

        var samplersJSON: [[String: Any]] = []
        var samplerIndexByKey: [SamplerKey: Int] = [:]

        var texturesJSON: [[String: Any]] = []
        var textureIndexByKey: [TextureKey: Int] = [:]

        var materialsJSON: [[String: Any]] = []
        struct MaterialKey: Hashable {
            let id: MaterialID?
            let maps: [UInt32]
            let tint: SIMD4<Float>
            var unlit = false
        }
        var materialIndexByID: [MaterialKey: Int] = [:]
        var materialNameAllocator = UniqueNameAllocator()
        var extensionsUsed = Set<String>()
        let lightMaps = plan.snapshot.bakedLightMaps

        var relief = ReliefExport()

        func ensureTexture(_ binding: TextureBinding?, isRelief: Bool = false) throws -> Int? {
            guard let binding, var img = plan.snapshot.images[binding.imageID] else { return nil }
            if isRelief {
                // Our green points down the picture and that of glTF points up.
                img = relief.turned(img) ?? img
            }
            let imageIdx: Int
            if let existing = imageIndexBySHA[img.sha256] {
                imageIdx = existing
            } else {
                let bvIdx = builder.appendBufferView(bytes: img.encodedBytes, target: nil)
                let imgObj: [String: Any] = [
                    "bufferView": bvIdx,
                    "mimeType": img.format.mimeType,
                    "name": img.name
                ]
                imageIdx = imagesJSON.count
                imagesJSON.append(imgObj)
                imageIndexBySHA[img.sha256] = imageIdx
            }

            let sKey = SamplerKey(
                magFilter: gltfFilter(binding.magFilter),
                minFilter: gltfFilter(binding.minFilter),
                wrapS: gltfWrap(binding.wrapS),
                wrapT: gltfWrap(binding.wrapT)
            )
            let samplerIdx: Int
            if let existing = samplerIndexByKey[sKey] {
                samplerIdx = existing
            } else {
                let samplerObj: [String: Any] = [
                    "magFilter": sKey.magFilter,
                    "minFilter": sKey.minFilter,
                    "wrapS": sKey.wrapS,
                    "wrapT": sKey.wrapT
                ]
                samplerIdx = samplersJSON.count
                samplersJSON.append(samplerObj)
                samplerIndexByKey[sKey] = samplerIdx
            }

            let tKey = TextureKey(imageIndex: imageIdx, samplerIndex: samplerIdx)
            if let existing = textureIndexByKey[tKey] {
                return existing
            }
            let texObj: [String: Any] = [
                "sampler": samplerIdx,
                "source": imageIdx
            ]
            let texIdx = texturesJSON.count
            texturesJSON.append(texObj)
            textureIndexByKey[tKey] = texIdx
            return texIdx
        }

        func ensureMaterial(_ matID: MaterialID?, maps: [UInt32], unlit asked: Bool = false) throws -> Int? {
            let own = matID.flatMap { plan.snapshot.materials[$0] }
            guard var mat = own ?? (asked ? MaterialResource(name: "Unlit", baseColorFactor: [1, 1, 1, 1]) : nil) else { return nil }
            let unlit = asked && !mat.needsEngineLight
            let key = MaterialKey(id: own == nil ? nil : matID, maps: maps, tint: .one, unlit: unlit)
            if let existing = materialIndexByID[key] { return existing }
            func info(_ index: Int, _ binding: TextureBinding?) -> [String: Any] {
                var result: [String: Any] = ["index": index]
                if let id = binding?.uvLayerID, let set = maps.firstIndex(of: id) { result["texCoord"] = set }
                return result
            }

            if unlit {
                // Only the color counts. The roughness is for readers that do not know the extension.
                (mat.metallicFactor, mat.roughnessFactor, mat.clearcoatFactor, mat.ior) = (0, 0.9, 0, 1.5)
                (mat.metallicRoughnessTexture, mat.normalTexture, mat.occlusionTexture, mat.emissiveTexture, mat.bakedLight) = (nil, nil, nil, nil, nil)
            }

            let matName = materialNameAllocator.allocate(mat.name, fallback: "Material")
            var pbr: [String: Any] = [
                "baseColorFactor": [
                    clamp01(mat.baseColorFactor.x),
                    clamp01(mat.baseColorFactor.y),
                    clamp01(mat.baseColorFactor.z),
                    clamp01(mat.baseColorFactor.w)
                ],
                "metallicFactor": clamp01(mat.metallicFactor),
                "roughnessFactor": clamp01(mat.roughnessFactor)
            ]
            if let bcTex = try ensureTexture(mat.baseColorTexture) {
                pbr["baseColorTexture"] = info(bcTex, mat.baseColorTexture)
            }
            if let mrTex = try ensureTexture(mat.metallicRoughnessTexture) {
                pbr["metallicRoughnessTexture"] = info(mrTex, mat.metallicRoughnessTexture)
            }

            var matObj: [String: Any] = [
                "name": matName,
                "pbrMetallicRoughness": pbr
            ]

            if let nTex = try ensureTexture(mat.normalTexture, isRelief: true) {
                var normalInfo: [String: Any] = info(nTex, mat.normalTexture)
                if mat.normalScale.isFinite && abs(mat.normalScale - 1.0) > 1e-9 {
                    normalInfo["scale"] = mat.normalScale
                }
                matObj["normalTexture"] = normalInfo
            }

            if let occTex = try ensureTexture(mat.occlusionTexture) {
                var occInfo: [String: Any] = info(occTex, mat.occlusionTexture)
                let clampedStrength = clamp01(mat.occlusionStrength)
                if abs(clampedStrength - 1.0) > 1e-9 {
                    occInfo["strength"] = clampedStrength
                }
                matObj["occlusionTexture"] = occInfo
            }

            // A glow brighter than white keeps its color, and an extension carries how bright it is.
            let glow = mat.emissiveFactor.isFinite ? mat.emissiveFactor.max() : 0, strength = max(1, glow)
            let em = SIMD3<Double>(
                clamp01(mat.emissiveFactor.x / strength),
                clamp01(mat.emissiveFactor.y / strength),
                clamp01(mat.emissiveFactor.z / strength)
            )
            if let emTex = try ensureTexture(mat.emissiveTexture) {
                matObj["emissiveTexture"] = info(emTex, mat.emissiveTexture)
                matObj["emissiveFactor"] = [em.x, em.y, em.z]
            } else if em.x > 0 || em.y > 0 || em.z > 0 {
                matObj["emissiveFactor"] = [em.x, em.y, em.z]
            }

            if mat.doubleSided {
                matObj["doubleSided"] = true
            }

            switch mat.alphaMode {
            case .opaque:
                matObj["alphaMode"] = "OPAQUE"
            case .blend:
                matObj["alphaMode"] = "BLEND"
            case .mask(let cutoff):
                matObj["alphaMode"] = "MASK"
                matObj["alphaCutoff"] = clamp01(cutoff)
            }

            // glTF 2.0 Extended PBR: emit extensions ONLY when non-default so v1.0 core scenes emit zero extensions.
            var matExtensions: [String: Any] = [:]
            if mat.clearcoatFactor.isFinite && mat.clearcoatFactor > 0.0 {
                var clearcoatExt: [String: Any] = [
                    "clearcoatFactor": clamp01(mat.clearcoatFactor)
                ]
                let ccRough = clamp01(mat.clearcoatRoughness)
                if ccRough > 0.0 {
                    clearcoatExt["clearcoatRoughnessFactor"] = ccRough
                }
                matExtensions["KHR_materials_clearcoat"] = clearcoatExt
                extensionsUsed.insert("KHR_materials_clearcoat")
            }
            if strength > 1 {
                matExtensions["KHR_materials_emissive_strength"] = ["emissiveStrength": strength]
                extensionsUsed.insert("KHR_materials_emissive_strength")
            }
            if mat.transmissionFactor.isFinite && mat.transmissionFactor > 0.0 {
                matExtensions["KHR_materials_transmission"] = [
                    "transmissionFactor": clamp01(mat.transmissionFactor)
                ]
                extensionsUsed.insert("KHR_materials_transmission")
            }
            if mat.tintDepth.isFinite && mat.tintDepth > 0, mat.transmissionFactor > 0 {
                // The color then belongs to the inside, so the surface itself stays white.
                matExtensions["KHR_materials_volume"] = [
                    "thicknessFactor": mat.tintDepth, "attenuationDistance": mat.tintDepth,
                    "attenuationColor": [clamp01(mat.baseColorFactor.x), clamp01(mat.baseColorFactor.y), clamp01(mat.baseColorFactor.z)]
                ]
                extensionsUsed.insert("KHR_materials_volume")
                if var surface = matObj["pbrMetallicRoughness"] as? [String: Any] {
                    surface["baseColorFactor"] = [1, 1, 1, clamp01(mat.baseColorFactor.w)]
                    matObj["pbrMetallicRoughness"] = surface
                }
            }
            if mat.ior.isFinite && abs(mat.ior - 1.5) > 1e-6 {
                let safeIOR = mat.ior <= 0.0 ? 0.0 : max(1.0, mat.ior)
                matExtensions["KHR_materials_ior"] = [
                    "ior": safeIOR
                ]
                extensionsUsed.insert("KHR_materials_ior")
            }
            // Core glTF has no place for baked light. This extension is the usual one, and readers that do not know it skip it.
            if let light = mat.bakedLight, let texture = try ensureTexture(light.texture) {
                var lightInfo = info(texture, light.texture)
                lightInfo["intensity"] = light.strength
                matExtensions[Self.bakedLightExtension] = lightInfo
                extensionsUsed.insert(Self.bakedLightExtension)
            }
            if unlit {
                matExtensions["KHR_materials_unlit"] = [String: Any]()
                extensionsUsed.insert("KHR_materials_unlit")
            }
            if !matExtensions.isEmpty {
                matObj["extensions"] = matExtensions
            }

            let matIdx = materialsJSON.count
            materialsJSON.append(matObj)
            materialIndexByID[key] = matIdx
            return matIdx
        }

        // Meshes (with compatible mesh sharing across linked instances)
        var meshesJSON: [[String: Any]] = []
        var meshIndexByShareKey: [MeshShareKey: Int] = [:]
        var meshNameAllocator = UniqueNameAllocator()

        // Cameras
        var camerasJSON: [[String: Any]] = []
        var cameraNameAllocator = UniqueNameAllocator()

        var lightsJSON: [[String: Any]] = []
        var shapesJSON: [[String: Any]] = []
        var detailNodes: [(owner: ObjectID, node: [String: Any])] = []
        var rootExtensions: [String: Any] = [:]

        // Skins & joint node tracking (V1.5: emitted only when referenced skeletons exist)
        // Different objects sharing a skeleton can have distinct bind transforms.
        let skinnedObjects = plan.orderedNodeIDs.filter { plan.nodes[$0]?.skinBinding != nil }
        let skinIndexByObject = Dictionary(uniqueKeysWithValues: skinnedObjects.enumerated().map { ($0.element,$0.offset) })

        // Nodes
        let nodeIndexByObjectID: [ObjectID: Int] = Dictionary(
            uniqueKeysWithValues: plan.orderedNodeIDs.enumerated().map { ($0.element, $0.offset) }
        )
        var nodesJSON: [[String: Any]] = []
        nodesJSON.reserveCapacity(plan.orderedNodeIDs.count)

        let renderAspect = plan.snapshot.renderSettings.aspectRatio

        for oid in plan.orderedNodeIDs {
            guard let nodePlan = plan.nodes[oid] else { continue }
            var nodeObj: [String: Any] = [
                "name": nodePlan.uniqueName
            ]

            if !nodePlan.childIDs.isEmpty {
                nodeObj["children"] = nodePlan.childIDs.compactMap { nodeIndexByObjectID[$0] }
            }

            // Local TRS (always TRS so animated nodes are valid per glTF 2.0 spec)
            let t = nodePlan.localTransform.translation
            let q = nodePlan.localTransform.rotation.normalized() ?? .identity
            let s = nodePlan.localTransform.scale

            if abs(t.x) > 1e-12 || abs(t.y) > 1e-12 || abs(t.z) > 1e-12 {
                nodeObj["translation"] = [cleanZero(t.x), cleanZero(t.y), cleanZero(t.z)]
            }
            if abs(q.x) > 1e-12 || abs(q.y) > 1e-12 || abs(q.z) > 1e-12 || abs(q.w - 1.0) > 1e-12 {
                let fq = normalizedFloatQuat(q)
                nodeObj["rotation"] = [Double(fq.x), Double(fq.y), Double(fq.z), Double(fq.w)]
            }
            if abs(s.x - 1.0) > 1e-12 || abs(s.y - 1.0) > 1e-12 || abs(s.z - 1.0) > 1e-12 {
                nodeObj["scale"] = [cleanZero(s.x), cleanZero(s.y), cleanZero(s.z)]
            }

            // Mesh attachment
            if let solid = plan.collisionRecord(oid).flatMap({ OMIPhysics.primitive($0.geometry) }) {
                // A box or a sphere is described by its size, so its mesh would only lie around in the file.
                nodeObj["extensions"] = OMIPhysics.body(shape: shapesJSON.count)
                shapesJSON.append(solid)
            } else if let contentKey = nodePlan.meshContentKey,
               let evalMesh = plan.packet.meshes[contentKey] {
                let maps = mapOrder(evalMesh.meshHandle, lights: lightMaps)
                let unlit = plan.options.unlit && evalMesh.meshHandle.hasPointLight
                let slotIDs = unlit && nodePlan.materialSlots.isEmpty ? [nil] : nodePlan.materialSlots
                let resolvedSlotMaterials: [Int?] = try slotIDs.map { try ensureMaterial($0, maps: maps, unlit: unlit) }
                let hasSkinOrMorph = (nodePlan.skinBinding != nil) || !nodePlan.shapeKeys.isEmpty
                let shareKey = MeshShareKey(
                    contentKey: contentKey,
                    materialIndices: resolvedSlotMaterials,
                    uniqueOwnerObjectID: hasSkinOrMorph ? oid : nil
                )

                let boundSkeleton = nodePlan.skinBinding.flatMap { plan.snapshot.skeletons[$0.skeletonID] }
                let jointCount = boundSkeleton?.joints.count ?? 0

                let gltfMeshIdx: Int
                if let existing = meshIndexByShareKey[shareKey] {
                    gltfMeshIdx = existing
                } else {
                    let primitives = try buildPrimitives(
                        mesh: evalMesh.meshHandle, displayMesh: evalMesh.displayMesh,
                        maps: maps,
                        normalMaps: nodePlan.materialSlots.map { $0.flatMap { plan.snapshot.materials[$0]?.normalTexture?.uvLayerID } },
                        resolvedMaterials: resolvedSlotMaterials,
                        skinBinding: nodePlan.skinBinding, shareSkinVertices: plan.preservePlayback,
                        jointCount: jointCount, eightBones: plan.options.eightBones,
                        shapeKeys: nodePlan.shapeKeys, quantizer: plan.quantizers[contentKey], lightScale: lightScale,
                        builder: &builder
                    )
                    if primitives.isEmpty {
                        gltfMeshIdx = -1
                    } else {
                        let baseMeshName: String = {
                            if let obj = plan.snapshot.objects[oid],
                               case .mesh(let md) = obj.kind,
                               let mName = plan.snapshot.meshNames[md.meshID] {
                                return mName
                            }
                            return nodePlan.uniqueName
                        }()
                        let meshName = meshNameAllocator.allocate(baseMeshName, fallback: "Mesh")
                        var meshObj: [String: Any] = [
                            "name": meshName,
                            "primitives": primitives
                        ]
                        if !nodePlan.shapeKeys.isEmpty {
                            meshObj["weights"] = nodePlan.shapeKeys.map(\.weight)
                            meshObj["extras"] = ["targetNames": nodePlan.shapeKeys.map(\.name)]
                        }
                        gltfMeshIdx = meshesJSON.count
                        meshesJSON.append(meshObj)
                        meshIndexByShareKey[shareKey] = gltfMeshIdx
                    }
                }

                if gltfMeshIdx >= 0, let shape = plan.collisionRecord(oid) {
                    nodeObj["extensions"] = OMIPhysics.body(shape: shapesJSON.count)
                    shapesJSON.append(OMIPhysics.mesh(shape.geometry, index: gltfMeshIdx))
                } else if gltfMeshIdx >= 0, let asset = plan.gameAssets?.assets[oid], !asset.levels.isEmpty {
                    extensionsUsed.insert("MSFT_lod")
                    let detail: [String: Any] = ["MSFT_lod": ["ids": asset.levels.compactMap { nodeIndexByObjectID[$0.objectID] }]]
                    let extras: [String: Any] = ["MSFT_screencoverage": asset.levels.map(\.screenCoverage) + [asset.cullCoverage]]
                    // The mesh moves below its transform node. Lower levels then line up
                    // whether a reader treats them as siblings (Babylon) or children (UnityGLTF).
                    if let detailName = nodePlan.detailName {
                        detailNodes.append((oid, ["name": detailName, "mesh": gltfMeshIdx, "extensions": detail, "extras": extras]))
                    } else {
                        nodeObj["mesh"] = gltfMeshIdx
                        nodeObj["skin"] = skinIndexByObject[oid]
                        nodeObj["extensions"] = detail
                        nodeObj["extras"] = extras
                    }
                } else if gltfMeshIdx >= 0 {
                    nodeObj["mesh"] = gltfMeshIdx
                    if let skinIdx = skinIndexByObject[nodePlan.objectID] {
                        nodeObj["skin"] = skinIdx
                    }
                }
            }

            // Camera attachment
            if let camData = nodePlan.cameraData {
                let camName = cameraNameAllocator.allocate(nodePlan.uniqueName, fallback: "Camera")
                let znear = max(camData.nearClip, 1e-5)
                let zfar = max(camData.farClip, znear + 1e-3)
                var camObj: [String: Any] = ["name": camName]

                switch camData.projection {
                case .perspective(let restFL):
                    let fl = nodePlan.evaluatedFocalLengthMM ?? restFL
                    let yfov = CameraMath.verticalFOVRadians(
                        focalLengthMM: camData.optics.fullFrameFocalLengthMM(fl, aspectRatio: renderAspect), aspectRatio: renderAspect)
                    camObj["type"] = "perspective"
                    camObj["perspective"] = [
                        "aspectRatio": renderAspect,
                        "yfov": yfov,
                        "znear": znear,
                        "zfar": zfar
                    ]
                case .orthographic(let width):
                    let xmag = max(width * 0.5, 1e-5)
                    let ymag = max(xmag / max(renderAspect, 1e-6), 1e-5)
                    camObj["type"] = "orthographic"
                    camObj["orthographic"] = [
                        "xmag": xmag,
                        "ymag": ymag,
                        "znear": znear,
                        "zfar": zfar
                    ]
                }

                if let extras = GLBCameraLens.extras(camData.optics) { camObj["extras"] = extras }

                let camIdx = camerasJSON.count
                camerasJSON.append(camObj)
                nodeObj["camera"] = camIdx
            }

            if let light = nodePlan.light {
                nodeObj["extensions"] = [PunctualLight.extensionName: ["light": lightsJSON.count]]
                lightsJSON.append(light.json(name: nodePlan.uniqueName))
            }

            nodesJSON.append(nodeObj)
        }

        var detailIndex: [ObjectID: Int] = [:]
        for (owner, node) in detailNodes {
            guard let parent = nodeIndexByObjectID[owner] else { continue }
            detailIndex[owner] = nodesJSON.count
            nodesJSON[parent]["children"] = [nodesJSON.count] + (nodesJSON[parent]["children"] as? [Int] ?? [])
            nodesJSON.append(node)
        }

        // A glTF mesh owns its primitive materials. Keep one set of vertex/index
        // accessors per prototype and vary only the lightweight mesh declarations.
        var tintMaterials: [MaterialKey: Int] = [:]
        func tintedMaterial(_ id: MaterialID?, color: SIMD4<Float>, maps: [UInt32], unlit: Bool) throws -> Int? {
            let key = MaterialKey(id: id, maps: maps, tint: color, unlit: unlit)
            if let cached = tintMaterials[key] { return cached }
            let original = try ensureMaterial(id, maps: maps, unlit: unlit)
            if color == .one { return original }
            var mat = original.map { materialsJSON[$0] } ?? [:]
            var pbr = mat["pbrMetallicRoughness"] as? [String: Any] ?? [
                "roughnessFactor": 0.5, "metallicFactor": 0.0
            ]
            let base = pbr["baseColorFactor"] as? [Double] ?? [1, 1, 1, 1]
            pbr["baseColorFactor"] = (0..<4).map { base[$0] * Double(color[$0]) }
            mat["pbrMetallicRoughness"] = pbr
            mat["name"] = materialNameAllocator.allocate("Tint_\(materialsJSON.count)", fallback: "Tint")
            if color.w < 1 && mat["alphaMode"] as? String != "MASK" { mat["alphaMode"] = "BLEND" }
            let index = materialsJSON.count
            tintMaterials[key] = index
            materialsJSON.append(mat)
            return index
        }
        var prototypes: [String: [[String: Any]]] = [:]
        for batch in plan.packet.instanceBatches where !batch.placements.isEmpty {
            let host = batch.prototype
            guard let parent = nodeIndexByObjectID[host.objectID],
                  plan.nodes[host.objectID]?.isAncestorOnlyEmpty == false,
                  let mesh = plan.packet.meshes[host.contentKey] else { continue }
            let slots = PlacementExport.slots(mesh)
            let maps = mapOrder(mesh.meshHandle, lights: lightMaps)
            let normalMaps = host.materialSlots.map { $0.flatMap { plan.snapshot.materials[$0]?.normalTexture?.uvLayerID } }
            let layout = host.contentKey + String(describing: normalMaps)
            if prototypes[layout] == nil {
                prototypes[layout] = try buildPrimitives(
                    mesh: mesh.meshHandle, displayMesh: mesh.displayMesh, maps: maps, normalMaps: normalMaps, resolvedMaterials: [], skinBinding: nil,
                    jointCount: 0, eightBones: false, shapeKeys: [], quantizer: plan.quantizers[host.contentKey], lightScale: lightScale, builder: &builder)
            }
            guard let primitives = prototypes[layout], primitives.count == slots.count else {
                throw ExchangeError.invalidInput("Cannot attach all prototype materials on '\(host.name)'.")
            }
            var children = nodesJSON[parent]["children"] as? [Int] ?? []
            var variants: [SIMD4<Float>: Int] = [:]
            for p in batch.placements {
                let variant: Int
                if let existing = variants[p.color] {
                    variant = existing
                } else {
                    var parts = primitives
                    for i in slots.indices {
                        let material = PlacementExport.material(host, slot: slots[i])
                        if let index = try tintedMaterial(material, color: p.color, maps: maps, unlit: plan.options.unlit && mesh.meshHandle.hasPointLight) {
                            parts[i]["material"] = index
                        }
                    }
                    variant = meshesJSON.count
                    let name = meshNameAllocator.allocate("Prototype_\(variant)", fallback: "Prototype")
                    meshesJSON.append(["name": name, "primitives": parts])
                    variants[p.color] = variant
                }
                let matrix = (0..<4).flatMap { column in (0..<4).map { p.localMatrix[column][$0] } }
                let extras: [String: Any] = [
                    "macpolyStableID": String(p.stableID),
                    "macpolyColor": [p.color.x, p.color.y, p.color.z, p.color.w]
                ]
                children.append(nodesJSON.count)
                nodesJSON.append(["name": "Placement_\(p.stableID)", "mesh": variant,
                                  "matrix": matrix, "extras": extras])
            }
            nodesJSON[parent]["children"] = children
        }

        // Emit skeleton joint nodes & skins (V1.5: zero emitted when no referenced skeletons exist)
        var skinsJSON: [[String: Any]] = []
        var jointNodeIndexByKey: [JointKey: Int] = [:]
        var extraRootJointNodes: [Int] = []

        var jointLists = [SkeletonID: [Int]]()
        var rootLists = [SkeletonID: [Int]]()
        for skelID in plan.referencedSkeletonIDs {
            guard let skel = plan.snapshot.skeletons[skelID], !skel.joints.isEmpty else { continue }
            let baseNodeIdx = nodesJSON.count
            var jointNodeIndices: [Int] = []
            jointNodeIndices.reserveCapacity(skel.joints.count)
            var localJointIdxByID: [JointID: Int] = [:]

            for (jOffset, joint) in skel.joints.enumerated() {
                let nodeIdx = baseNodeIdx + jOffset
                jointNodeIndices.append(nodeIdx)
                localJointIdxByID[joint.id] = nodeIdx
                jointNodeIndexByKey[JointKey(skeletonID: skelID, jointID: joint.id)] = nodeIdx
            }

            var childJointNodesByParent: [JointID: [Int]] = [:]
            var skeletonRoots: [Int] = []
            for (jOffset, joint) in skel.joints.enumerated() {
                let nodeIdx = baseNodeIdx + jOffset
                if let pid = joint.parentJointID, localJointIdxByID[pid] != nil {
                    childJointNodesByParent[pid, default: []].append(nodeIdx)
                } else {
                    skeletonRoots.append(nodeIdx)
                }
            }

            for (jOffset, joint) in skel.joints.enumerated() {
                let jointName = joint.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Joint_\(jOffset)"
                    : joint.name
                var jNodeObj: [String: Any] = [
                    "name": jointName
                ]
                if let kids = childJointNodesByParent[joint.id], !kids.isEmpty {
                    jNodeObj["children"] = kids
                }

                let jt = joint.restLocalTransform.translation
                let jq = joint.restLocalTransform.rotation.normalized() ?? .identity
                let js = joint.restLocalTransform.scale

                if abs(jt.x) > 1e-12 || abs(jt.y) > 1e-12 || abs(jt.z) > 1e-12 {
                    jNodeObj["translation"] = [cleanZero(jt.x), cleanZero(jt.y), cleanZero(jt.z)]
                }
                if abs(jq.x) > 1e-12 || abs(jq.y) > 1e-12 || abs(jq.z) > 1e-12 || abs(jq.w - 1.0) > 1e-12 {
                    let fq = normalizedFloatQuat(jq)
                    jNodeObj["rotation"] = [Double(fq.x), Double(fq.y), Double(fq.z), Double(fq.w)]
                }
                if abs(js.x - 1.0) > 1e-12 || abs(js.y - 1.0) > 1e-12 || abs(js.z - 1.0) > 1e-12 {
                    jNodeObj["scale"] = [cleanZero(js.x), cleanZero(js.y), cleanZero(js.z)]
                }

                nodesJSON.append(jNodeObj)
            }

            extraRootJointNodes.append(contentsOf: skeletonRoots)

            jointLists[skelID] = jointNodeIndices
            rootLists[skelID] = skeletonRoots
        }
        // Held objects are children of their bone, and no part of the skin.
        for oid in plan.orderedNodeIDs {
            guard let bone = plan.nodes[oid]?.bone, let index = nodeIndexByObjectID[oid] else { continue }
            guard let joint = jointNodeIndexByKey[bone] else { throw ExchangeError.invalidInput("The bone of ‘\(plan.nodes[oid]?.uniqueName ?? "an object")’ is missing in the file.") }
            nodesJSON[joint]["children"] = (nodesJSON[joint]["children"] as? [Int] ?? []) + [index]
        }
        for id in skinnedObjects {
            guard let skelID = plan.nodes[id]?.skinBinding?.skeletonID,
                  let skel = plan.snapshot.skeletons[skelID], let jointNodeIndices = jointLists[skelID],
                  let skeletonRoots = rootLists[skelID], let meshWorld = plan.packet.worldMatrices[id] else {
                throw ExchangeError.invalidInput("Missing skin bind data.")
            }
            let ibmAccIdx = builder.appendMat4Accessor(skel.joints.map { $0.inverseBindMatrix * meshWorld })
            var skinObj: [String: Any] = [
                "name": skel.name.isEmpty ? "Skeleton" : skel.name,
                "joints": jointNodeIndices,
                "inverseBindMatrices": ibmAccIdx
            ]
            if skeletonRoots.count == 1, let rootJointIdx = skeletonRoots.first {
                skinObj["skeleton"] = rootJointIdx
            }
            skinsJSON.append(skinObj)
        }

        // Insert rigid helpers only above roots. Preserve rest placement even
        // for readers that initially display the hierarchy without a clip.
        var pivotIndex = [ObjectID: Int]()
        for oid in plan.rootNodeIDs {
            guard let pivot = plan.pivots[oid],
                  let index = nodeIndexByObjectID[oid], let node = plan.nodes[oid] else { continue }
            let origin = pivot.origin
            let offset = node.localTransform.translation - origin
            nodesJSON[index]["translation"] = [offset.x, offset.y, offset.z]
            pivotIndex[oid] = nodesJSON.count
            nodesJSON.append(["name": pivot.name, "children": [index], "translation": [origin.x, origin.y, origin.z]])
        }

        // Animations
        var animationsJSON: [[String: Any]] = []
        for clipPlan in plan.clips {
            var channelsJSON: [[String: Any]] = []
            var samplersAnimJSON: [[String: Any]] = []

            for track in clipPlan.tracks {
                let nodeIdx: Int
                switch track.target {
                case .pivot(let oid):
                    guard let idx = pivotIndex[oid] else { throw ExchangeError.invalidInput("Missing motion pivot.") }
                    nodeIdx = idx
                case .object(let oid):
                    guard let idx = (track.path == "weights" ? detailIndex[oid] : nil) ?? nodeIndexByObjectID[oid] else { continue }
                    nodeIdx = idx
                case .joint(let skelID, let jointID):
                    guard let idx = jointNodeIndexByKey[JointKey(skeletonID: skelID, jointID: jointID)] else { continue }
                    nodeIdx = idx
                }
                guard !track.times.isEmpty else { continue }

                let inputAccIdx = builder.appendFloatScalarAccessor(track.times, includeMinMax: true)
                let outputAccIdx: Int
                switch track.values {
                case .vec3(let vecs):
                    outputAccIdx = builder.appendVec3Accessor(vecs, target: nil, includeMinMax: false)
                case .quat(let quats):
                    outputAccIdx = builder.appendVec4Accessor(quats, target: nil)
                case .weights(let scalars):
                    outputAccIdx = builder.appendFloatScalarAccessor(scalars, includeMinMax: false)
                }

                let samplerIdx = samplersAnimJSON.count
                samplersAnimJSON.append([
                    "input": inputAccIdx,
                    "interpolation": track.interpolation,
                    "output": outputAccIdx
                ])

                channelsJSON.append([
                    "sampler": samplerIdx,
                    "target": [
                        "node": nodeIdx,
                        "path": track.path
                    ]
                ])
            }

            if !channelsJSON.isEmpty {
                animationsJSON.append([
                    "name": clipPlan.name,
                    "channels": channelsJSON,
                    "samplers": samplersAnimJSON,
                    "extras": clipPlan.extras
                ])
            }
        }

        // Pad binary buffer to 4-byte boundary
        builder.padTo4()

        // Assemble glTF 2.0 root JSON
        var rootNodes = plan.rootNodeIDs.compactMap { pivotIndex[$0] ?? nodeIndexByObjectID[$0] }
        if !extraRootJointNodes.isEmpty {
            rootNodes.append(contentsOf: extraRootJointNodes)
        }
        var gltfRoot: [String: Any] = [
            "asset": [
                "version": "2.0",
                "generator": "MacPoly PolyExchange \(PolyExchangeModule.version)"
            ],
            "scene": 0,
            "scenes": [
                [
                    "name": plan.snapshot.name.isEmpty ? "Scene" : plan.snapshot.name,
                    "nodes": rootNodes
                ]
            ]
        ]

        if plan.options.dracoBits != nil {
            guard builder.dracoExpansion > 0, builder.binData.count <= GLTFExchange.maxBytes - builder.dracoExpansion else {
                throw ExchangeError.invalidInput("Draco needs geometry and a combined compressed and decoded budget of 512 MiB.")
            }
            extensionsUsed.insert(DracoMesh.name)
            gltfRoot["extensionsRequired"] = [DracoMesh.name]
        }
        if !lightsJSON.isEmpty {
            extensionsUsed.insert(PunctualLight.extensionName)
            rootExtensions[PunctualLight.extensionName] = ["lights": lightsJSON]
        }
        if !shapesJSON.isEmpty {
            extensionsUsed.formUnion([OMIPhysics.shapeExtension, OMIPhysics.bodyExtension])
            rootExtensions[OMIPhysics.shapeExtension] = ["shapes": shapesJSON]
        }
        if !rootExtensions.isEmpty { gltfRoot["extensions"] = rootExtensions }
        if !extensionsUsed.isEmpty { gltfRoot["extensionsUsed"] = extensionsUsed.sorted() }
        if !nodesJSON.isEmpty { gltfRoot["nodes"] = nodesJSON }
        if !meshesJSON.isEmpty { gltfRoot["meshes"] = meshesJSON }
        if !skinsJSON.isEmpty { gltfRoot["skins"] = skinsJSON }
        if !camerasJSON.isEmpty { gltfRoot["cameras"] = camerasJSON }
        if !materialsJSON.isEmpty { gltfRoot["materials"] = materialsJSON }
        if !texturesJSON.isEmpty { gltfRoot["textures"] = texturesJSON }
        if !imagesJSON.isEmpty { gltfRoot["images"] = imagesJSON }
        if !samplersJSON.isEmpty { gltfRoot["samplers"] = samplersJSON }
        if !animationsJSON.isEmpty { gltfRoot["animations"] = animationsJSON }
        if !builder.accessors.isEmpty { gltfRoot["accessors"] = builder.accessors }
        if !builder.bufferViews.isEmpty { gltfRoot["bufferViews"] = builder.bufferViews }
        if !builder.binData.isEmpty {
            gltfRoot["buffers"] = [
                ["byteLength": builder.binData.count]
            ]
        }

        // Serialize JSON deterministically
        let rawJSON: Data
        do {
            rawJSON = try JSONSerialization.data(withJSONObject: gltfRoot, options: [.sortedKeys])
        } catch {
            throw ExchangeError.ioFailure("Failed to serialize glTF JSON: \(error.localizedDescription)")
        }

        var paddedJSON = rawJSON
        let jsonPad = (4 - (paddedJSON.count % 4)) % 4
        if jsonPad > 0 {
            paddedJSON.append(contentsOf: [UInt8](repeating: 0x20, count: jsonPad)) // space padding per glTF 2.0
        }

        let hasBin = !builder.binData.isEmpty
        let totalLength = 12 + 8 + paddedJSON.count + (hasBin ? (8 + builder.binData.count) : 0)

        var glb = Data(capacity: totalLength)
        appendUInt32LE(glbMagic, to: &glb)
        appendUInt32LE(glbVersion, to: &glb)
        appendUInt32LE(UInt32(totalLength), to: &glb)

        // JSON chunk
        appendUInt32LE(UInt32(paddedJSON.count), to: &glb)
        appendUInt32LE(chunkTypeJSON, to: &glb)
        glb.append(paddedJSON)

        // BIN chunk
        if hasBin {
            appendUInt32LE(UInt32(builder.binData.count), to: &glb)
            appendUInt32LE(chunkTypeBIN, to: &glb)
            glb.append(builder.binData)
        }

        return (glb, relief.warnings)
    }

    static let bakedLightExtension = "MOZ_lightmap"

    /// Put the render map first, followed by all UV sets used for baked light.
    private static func mapOrder(_ mesh: MeshHandle, lights: Set<UInt32>) -> [UInt32] {
        let first = mesh.renderUVLayerID, others = mesh.uvLayers.map(\.id).filter { $0 != first }.sorted()
        return [first] + others.filter(lights.contains) + others.filter { !lights.contains($0) }
    }

    // A display vertex is a face corner. Keeping each one as a separate skin
    // point makes adjacent faces rotate identical normals independently when
    // posed. Share only within a primitive and a single original vertex ID,
    // which also identifies its position, joint weights and all morph deltas.
    private struct SkinCorner: Hashable {
        let vertexID: UInt64
        let normal: SIMD3<Float>
        let tangent: SIMD4<Float>
        let uv: SIMD2<Float>
        let extraUVs: [SIMD2<Float>]
        let colors: [SIMD4<Float>]
    }

    private static func buildPrimitives(
        mesh: MeshHandle, displayMesh: DisplayMeshHandle, maps: [UInt32],
        normalMaps: [UInt32?],
        resolvedMaterials: [Int?],
        skinBinding: MeshSkinBinding?,
        shareSkinVertices: Bool = false,
        jointCount: Int,
        eightBones: Bool,
        shapeKeys: [ShapeKey],
        quantizer: DracoMesh.Quantizer?, lightScale: Float,
        builder: inout BufferBuilder
    ) throws -> [[String: Any]] {
        let extraUVs = maps.dropFirst().compactMap { mesh.uvCoordinates(layerID: $0) }
        guard extraUVs.count == maps.count - 1, let colors = mesh.deliveredColors(lightScale: lightScale)?.map(\.values),
              displayMesh.vertexCount == mesh.cornerCount else {
            throw ExchangeError.invalidInput("The evaluated mesh has incomplete UV or color layers.")
        }
        let vertices = displayMesh.vertices
        let indices = displayMesh.indices
        let submeshes = displayMesh.submeshes

        guard !vertices.isEmpty && !indices.isEmpty else { return [] }

        let emitSkin = (skinBinding != nil && jointCount > 0)
        /// The second set of bones, for a mesh that has points with more than four.
        let emitMore = emitSkin && eightBones && skinBinding?.usesMoreBones == true
        let emitMorphs = !shapeKeys.isEmpty

        var submeshSpecs: [(materialSlot: Int, offset: Int, count: Int)] = []
        if submeshes.isEmpty {
            submeshSpecs.append((materialSlot: 0, offset: 0, count: indices.count))
        } else {
            for sm in submeshes where sm.indexCount > 0 {
                let offset = Int(sm.indexOffset)
                let count = Int(sm.indexCount)
                guard offset >= 0 && offset + count <= indices.count else { continue }
                submeshSpecs.append((materialSlot: Int(sm.materialSlot), offset: offset, count: count))
            }
        }

        var primitivesJSON: [[String: Any]] = []

        for spec in submeshSpecs {
            let triCount = spec.count / 3
            guard triCount > 0 else { continue }

            // Compact vertices referenced by this primitive so every vertex is used and POSITION min/max is tight
            var remap: [UInt32: UInt32] = [:]
            remap.reserveCapacity(spec.count)
            var shared: [SkinCorner: UInt32] = [:]

            var primPositions: [SIMD3<Float>] = []
            var primNormals: [SIMD3<Float>] = []
            var primTangents: [SIMD4<Float>] = []
            var primUVs: [SIMD2<Float>] = []
            var sourceIndices: [Int] = []
            var tangentDisplay: DisplayMeshHandle?
            if normalMaps.indices.contains(spec.materialSlot), let id = normalMaps[spec.materialSlot], id != maps.first {
                tangentDisplay = try mesh.settingRenderUVLayer(id).triangulateDisplay().get().displayMesh
            }
            var primJoints: [SIMD4<UInt16>] = []
            var primWeights: [SIMD4<Float>] = []
            var moreJoints: [SIMD4<UInt16>] = [], moreWeights: [SIMD4<Float>] = []
            var primTargetDeltas: [[SIMD3<Float>]] = emitMorphs
                ? Array(repeating: [], count: shapeKeys.count)
                : []
            var primIndices: [UInt32] = []
            primIndices.reserveCapacity(triCount * 3)

            for i in 0..<(triCount * 3) {
                let srcIdx = indices[spec.offset + i]
                let dstIdx: UInt32
                if let existing = remap[srcIdx] {
                    dstIdx = existing
                } else {
                    let v = vertices[Int(srcIdx)]
                    let pos = SIMD3<Float>(
                        v.position.x.isFinite ? v.position.x : 0,
                        v.position.y.isFinite ? v.position.y : 0,
                        v.position.z.isFinite ? v.position.z : 0
                    )
                    let norm = normalizeFloat3(
                        SIMD3<Float>(v.normal.x, v.normal.y, v.normal.z),
                        fallback: SIMD3<Float>(0, 1, 0)
                    )
                    let t = tangentDisplay?.vertices[Int(srcIdx)].tangent ?? v.tangent
                    // The second direction of glTF runs up the picture, and ours runs down.
                    let tan = sanitizeTangent(
                        SIMD4<Float>(t.x, t.y, t.z, t.w < 0 ? 1 : -1),
                        normal: norm
                    )
                    let uv = SIMD2<Float>(
                        v.uv.x.isFinite ? v.uv.x : 0,
                        v.uv.y.isFinite ? v.uv.y : 0
                    )
                    if shareSkinVertices && emitSkin {
                        let corner = SkinCorner(vertexID: v.vertexID, normal: norm, tangent: tan, uv: uv,
                                                extraUVs: extraUVs.map { $0[Int(srcIdx)] },
                                                colors: colors.map { $0[Int(srcIdx)] })
                        if let existing = shared[corner] {
                            remap[srcIdx] = existing
                            primIndices.append(existing)
                            continue
                        }
                        shared[corner] = UInt32(primPositions.count)
                    }
                    dstIdx = UInt32(primPositions.count)
                    remap[srcIdx] = dstIdx
                    primPositions.append(pos)
                    primNormals.append(norm)
                    primTangents.append(tan)
                    primUVs.append(uv)
                    if !extraUVs.isEmpty || !colors.isEmpty { sourceIndices.append(Int(srcIdx)) }

                    if emitSkin, let sb = skinBinding {
                        let influence = sb.vertexWeights[v.vertexID]
                        // Shares of bones that are not there go before the second half is split off.
                        let more = emitMore ? influence.flatMap { $0.usesMore ? VertexSkinInfluence(shares: $0.shares.filter { $0.bone < jointCount }, limit: VertexSkinInfluence.most) : nil } : nil
                        if let more, more.usesMore {
                            primJoints.append(more.jointIndices)
                            primWeights.append(more.weights)
                        } else {
                            let (jIdx, jW) = sanitizeSkinInfluence((more ?? influence)?.four, jointCount: jointCount)
                            primJoints.append(jIdx)
                            primWeights.append(jW)
                        }
                        if emitMore {
                            moreJoints.append(more?.moreJoints ?? .zero)
                            moreWeights.append(more?.moreWeights ?? .zero)
                        }
                    }

                    if emitMorphs {
                        for skIdx in 0..<shapeKeys.count {
                            let d = shapeKeys[skIdx].vertexDeltas[v.vertexID] ?? .zero
                            let df = SIMD3<Float>(
                                d.x.isFinite ? Float(d.x) : 0,
                                d.y.isFinite ? Float(d.y) : 0,
                                d.z.isFinite ? Float(d.z) : 0
                            )
                            primTargetDeltas[skIdx].append(df)
                        }
                    }
                }
                primIndices.append(dstIdx)
            }

            let posAcc, normAcc, tanAcc, uvAcc, idxAcc: Int
            var compressedView: Int?
            if let quantizer {
                let count = primPositions.count
                let indexType = count <= 65534 ? 5123 : 5125
                let stream = try quantizer.encode(primPositions, primUVs, primIndices)
                compressedView = builder.appendBufferView(bytes: stream.bytes)
                builder.dracoExpansion += count * 20 + primIndices.count * (indexType == 5123 ? 2 : 4) + 9
                posAcc = builder.accessors.count
                builder.accessors.append(["componentType": 5126, "type": "VEC3", "count": count,
                                          "min": stream.minimum, "max": stream.maximum])
                uvAcc = builder.accessors.count
                builder.accessors.append(["componentType": 5126, "type": "VEC2", "count": count])
                idxAcc = builder.accessors.count
                builder.accessors.append(["componentType": indexType, "type": "SCALAR", "count": primIndices.count])
                normAcc = builder.appendVec3Accessor(primNormals, target: 34962, includeMinMax: false)
                tanAcc = builder.appendVec4Accessor(primTangents, target: 34962)
            } else {
                posAcc = builder.appendVec3Accessor(primPositions, target: 34962, includeMinMax: true)
                normAcc = builder.appendVec3Accessor(primNormals, target: 34962, includeMinMax: false)
                tanAcc = builder.appendVec4Accessor(primTangents, target: 34962)
                uvAcc = builder.appendVec2Accessor(primUVs, target: 34962)
                idxAcc = builder.appendIndexAccessor(primIndices, vertexCount: primPositions.count)
            }

            var attributes: [String: Int] = [
                "POSITION": posAcc,
                "NORMAL": normAcc,
                "TANGENT": tanAcc,
                "TEXCOORD_0": uvAcc
            ]
            for (index, layer) in extraUVs.enumerated() {
                attributes["TEXCOORD_\(index+1)"] = builder.appendVec2Accessor(sourceIndices.map { layer[$0] }, target: 34962)
            }
            for (index, layer) in colors.enumerated() {
                let values = sourceIndices.map { simd_clamp(layer[$0], .zero, .one) }
                attributes["COLOR_\(index)"] = builder.appendVec4Accessor(values, target: 34962)
            }
            if emitSkin {
                attributes["JOINTS_0"] = builder.appendVec4UInt16Accessor(primJoints, target: 34962)
                attributes["WEIGHTS_0"] = builder.appendVec4Accessor(primWeights, target: 34962)
                if emitMore {
                    attributes["JOINTS_1"] = builder.appendVec4UInt16Accessor(moreJoints, target: 34962)
                    attributes["WEIGHTS_1"] = builder.appendVec4Accessor(moreWeights, target: 34962)
                }
            }

            var prim: [String: Any] = [
                "mode": 4, // TRIANGLES
                "attributes": attributes,
                "indices": idxAcc
            ]

            if let compressedView {
                let info: [String: Any] = ["bufferView": compressedView, "attributes": ["POSITION": 0, "TEXCOORD_0": 1]]
                prim["extensions"] = [DracoMesh.name: info]
            }

            if emitMorphs {
                var targetsJSON: [[String: Int]] = []
                targetsJSON.reserveCapacity(shapeKeys.count)
                for skIdx in 0..<shapeKeys.count {
                    let deltaAcc = builder.appendShapeAccessor(primTargetDeltas[skIdx])
                    targetsJSON.append(["POSITION": deltaAcc])
                }
                prim["targets"] = targetsJSON
            }

            if spec.materialSlot >= 0 && spec.materialSlot < resolvedMaterials.count,
               let matIdx = resolvedMaterials[spec.materialSlot] {
                prim["material"] = matIdx
            }

            primitivesJSON.append(prim)
        }

        return primitivesJSON
    }

    private static func sanitizeSkinInfluence(
        _ influence: VertexSkinInfluence?,
        jointCount: Int
    ) -> (SIMD4<UInt16>, SIMD4<Float>) {
        guard let inf = influence, jointCount > 0 else {
            return (SIMD4<UInt16>(0, 0, 0, 0), SIMD4<Float>(1, 0, 0, 0))
        }
        let maxJoint = UInt16(min(jointCount - 1, Int(UInt16.max)))
        var j = inf.jointIndices
        var w = inf.weights
        for c in 0..<4 {
            if !w[c].isFinite || w[c] <= 0.0 || j[c] > maxJoint {
                w[c] = 0.0
                j[c] = 0
            }
        }
        let sum = w.x + w.y + w.z + w.w
        if sum > 1e-6 && sum.isFinite {
            w /= sum
        } else {
            j = SIMD4<UInt16>(0, 0, 0, 0)
            w = SIMD4<Float>(1, 0, 0, 0)
        }
        return (j, w)
    }

    // MARK: - Math & Format Helpers

    private static func orderedObjectIDs(in snapshot: DocumentSnapshot) -> [ObjectID] {
        var result: [ObjectID] = []
        result.reserveCapacity(snapshot.objects.count)
        var seen = Set<ObjectID>()
        for oid in snapshot.objectOrder where snapshot.objects[oid] != nil {
            if seen.insert(oid).inserted { result.append(oid) }
        }
        if result.count < snapshot.objects.count {
            for oid in snapshot.objects.keys.sorted() {
                if seen.insert(oid).inserted { result.append(oid) }
            }
        }
        return result
    }

    private static func gltfFilter(_ f: SamplerFilter) -> Int {
        switch f {
        case .nearest: return 9728
        case .linear: return 9729
        }
    }

    private static func gltfWrap(_ w: SamplerWrap) -> Int {
        switch w {
        case .repeat: return 10497
        case .clampToEdge: return 33071
        case .mirroredRepeat: return 33648
        }
    }

    private static func clamp01(_ v: Double) -> Double {
        guard v.isFinite else { return 0.0 }
        return min(max(v, 0.0), 1.0)
    }

    private static func cleanZero(_ v: Double) -> Double {
        abs(v) < 1e-15 ? 0.0 : v
    }

    private static func normalizedFloatQuat(_ q: Quatd) -> SIMD4<Float> {
        let u = q.normalized() ?? .identity
        var v = SIMD4<Float>(Float(u.x), Float(u.y), Float(u.z), Float(u.w))
        let len = simd_length(v)
        if len.isFinite && len > 1e-6 {
            v /= len
        } else {
            v = SIMD4<Float>(0, 0, 0, 1)
        }
        return SIMD4<Float>(
            v.x == 0 ? 0 : v.x,
            v.y == 0 ? 0 : v.y,
            v.z == 0 ? 0 : v.z,
            v.w == 0 ? 0 : v.w
        )
    }

    private static func normalizeFloat3(_ v: SIMD3<Float>, fallback: SIMD3<Float>) -> SIMD3<Float> {
        guard v.x.isFinite && v.y.isFinite && v.z.isFinite else { return fallback }
        let len = simd_length(v)
        guard len.isFinite && len > 1e-6 else { return fallback }
        return v / len
    }

    private static func sanitizeTangent(_ t: SIMD4<Float>, normal: SIMD3<Float>) -> SIMD4<Float> {
        let sign: Float = (t.w.isFinite && t.w < 0.0) ? -1.0 : 1.0
        var xyz = SIMD3<Float>(t.x, t.y, t.z)
        if !xyz.x.isFinite || !xyz.y.isFinite || !xyz.z.isFinite {
            xyz = .zero
        }
        // Gram-Schmidt orthogonalize tangent against unit normal so glTF validator guarantees dot(N, T) == 0 and |T| == 1
        xyz = xyz - normal * simd_dot(normal, xyz)
        let len = simd_length(xyz)
        if len.isFinite && len > 1e-5 {
            xyz /= len
        } else {
            // Synthesize deterministic orthogonal tangent basis vector
            let ref = abs(normal.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
            let ortho = simd_cross(ref, normal)
            let oLen = simd_length(ortho)
            xyz = (oLen > 1e-6) ? (ortho / oLen) : SIMD3<Float>(1, 0, 0)
        }
        return SIMD4<Float>(xyz.x, xyz.y, xyz.z, sign)
    }

    private static func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}
