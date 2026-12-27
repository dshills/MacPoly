import Foundation
import Synchronization
import simd
import zlib
import PolyCore
import PolyEvaluation
import PolyGeometry

// MARK: - Native Pixar USD (.usda) & Apple Quick Look / RealityKit (.usdz) Exporter (V1.7 / Track G)

public struct USDExportOptions: Sendable {
    public var selectedObjectIDs: Set<ObjectID>?
    public var includeAnimation: Bool
    /// Freeze a single evaluated pose, including constraints and deformed geometry.
    public var currentPoseFrame: Int?
    public var clipID: ClipID?
    public var approvedLosses: Set<ExchangeLossCode>
    public var evaluator: SceneEvaluator?
    /// What a selected character holds comes along.
    public var takesHeldObjects = true

    public init(
        selectedObjectIDs: Set<ObjectID>? = nil,
        includeAnimation: Bool = true,
        currentPoseFrame: Int? = nil,
        clipID: ClipID? = nil,
        approvedLosses: Set<ExchangeLossCode> = [],
        evaluator: SceneEvaluator? = nil
    ) {
        self.selectedObjectIDs = selectedObjectIDs
        self.includeAnimation = includeAnimation
        self.currentPoseFrame = currentPoseFrame
        self.clipID = clipID
        self.approvedLosses = approvedLosses
        self.evaluator = evaluator
    }
}

public enum USDExporter {

    public static func preflightUSDExport(
        snapshot: DocumentSnapshot,
        options: USDExportOptions = USDExportOptions()
    ) -> ExchangeConversionReport {
        prepare(snapshot: snapshot, options: options, writing: false).report
    }

    private typealias MotionSample = ConstrainedMotion.Sample
    private struct ExportPlan {
        let packet: RenderPacket
        let pose: EvaluatedPose
        let clip: AnimationClip?
        let includedIDs: Set<ObjectID>
        let payloadIDs: Set<ObjectID>
        let motion: [ObjectID: [MotionSample]]
        let areaScales: [ObjectID: SIMD3<Double>]
        let shapes: [ObjectID: MeshMotionExport.Samples]
        let materials: [MaterialID: MaterialResource]
        let particles: [ParticleExport.Track]
        let characters: USDCharacters
    }

    // SceneEvaluator normalizes each world axis separately. Cancel only its length on the
    // light prim so reflections, the object's origin and all other children stay intact.
    private static func areaScale(world: simd_double4x4, width: Double, height: Double, ellipse: Bool) -> SIMD3<Double>? {
        let axes = world.upperLeft3x3
        let lengths = SIMD3(simd_length(axes[0]), simd_length(axes[1]), simd_length(axes[2]))
        guard world.isFinite, lengths.isFinite, simd_reduce_min(lengths) > 1e-15,
              width.isFinite, height.isFinite, width >= 1e-4, height >= 1e-4,
              Float(ellipse ? width / 2 : width).isFinite, ellipse || Float(height).isFinite else { return nil }
        let basis = simd_double3x3(columns: (axes[0] / lengths.x, axes[1] / lengths.y, axes[2] / lengths.z))
        let scale = SIMD3(1, ellipse ? height / width : 1, 1) / lengths
        // fmt rounds magnitudes below 1e-12 to zero.
        guard abs(basis.determinant) > 1e-12, scale.isFinite, simd_reduce_min(scale) >= 1e-12 else { return nil }
        return scale
    }

    private static func areaLightScales(_ snapshot: DocumentSnapshot, ids: Set<ObjectID>, packet: RenderPacket,
                                        motion: [ObjectID: [MotionSample]], errors: inout [DiagnosticItem]) -> [ObjectID: SIMD3<Double>] {
        let lights = ids.filter { id in
            if case .light(let light)? = snapshot.objects[id]?.kind, case .area = light.kind { return true }
            return false
        }
        guard !lights.isEmpty else { return [:] }
        // A linearly interpolated reciprocal drifts between samples. Check the whole
        // emitted chain, including animated ancestors of otherwise static lamps.
        var scaling = Set<ObjectID>(), rotating = Set<ObjectID>()
        for (id, samples) in motion {
            guard let first = samples.first?.transform else { continue }
            for (_, tr) in samples.dropFirst() {
                if tr.scale != first.scale { scaling.insert(id) }
                if tr.rotation != first.rotation && tr.rotation != first.rotation.negated { rotating.insert(id) }
            }
        }
        func needsVaryingScale(_ id: ObjectID) -> Bool {
            var next: ObjectID? = id, turnsBelow = false
            var seen = Set<ObjectID>()
            while let current = next, let object = snapshot.objects[current] {
                guard seen.insert(current).inserted, !scaling.contains(current) else { return true }
                let s = simd_abs(motion[current]?.first?.transform.scale ?? object.transform.scale)
                if turnsBelow && (s.x != s.y || s.y != s.z) { return true }
                turnsBelow = turnsBelow || rotating.contains(current)
                next = object.parentID
            }
            return false
        }
        var result = [ObjectID: SIMD3<Double>]()
        for id in lights.sorted() {
            guard let obj = snapshot.objects[id], case .light(let light) = obj.kind,
                  case .area(let width, let height) = light.kind else { continue }
            guard let world = packet.worldMatrices[id],
                  let scale = areaScale(world: world, width: width, height: height, ellipse: light.shaping.outline == .ellipse) else {
                errors.append(.init(code: "exchange.usd.areaScale", severity: .error,
                    message: "USD cannot preserve the size of ‘\(obj.name)’. Check the light dimensions and the scale of the light and its parents.",
                    targetEntity: id.uuidString))
                continue
            }
            if needsVaryingScale(id) {
                errors.append(.init(code: "exchange.usd.areaMotion", severity: .error,
                    message: "USD cannot guarantee the size of ‘\(obj.name)’ during scale changes or rotation under uneven scale. Export a single pose or remove the changing scale.",
                    targetEntity: id.uuidString))
                continue
            }
            result[id] = scale
        }
        return result
    }

    // Preflight and writing use the same plan. A failed sample can never fall back to authored TRS.
    private static func prepare(
        snapshot source: DocumentSnapshot, options: USDExportOptions, writing: Bool
    ) -> (report: ExchangeConversionReport, plan: ExportPlan?) {
        let snapshot = source.withoutVisualNodes().usingOnlyBoundMap()
        var losses: [ExchangeLossItem] = []
        var notes: [String] = []
        var warnings: [DiagnosticItem] = []
        var errors = snapshot.repairIssues

        let clipID = options.clipID ?? snapshot.renderSettings.activeClipID ?? snapshot.clips.keys.min()
        let clip = clipID.flatMap { snapshot.clips[$0] }
        if let id = clipID, clip == nil {
            errors.append(DiagnosticItem(code: "exchange.usd.clip", severity: .error,
                message: "USD export clip is missing.", targetEntity: id.uuidString))
        }
        let frame = options.currentPoseFrame ?? (options.includeAnimation ? nil : clip?.startFrame ?? 0)
        let activeClip = frame == nil ? clip : nil
        var payloadIDs = options.selectedObjectIDs.map { options.takesHeldObjects ? $0.union(snapshot.heldBy($0)) : $0 } ?? Set(snapshot.objectOrder.filter {
            snapshot.effectiveRenderVisible(objectID: $0)
        })
        let evaluator = options.evaluator ?? SceneEvaluator()
        var characters = USDCharacters()
        /// Moving meshes that no skeleton can carry. Their finished shape is written for each frame.
        var unrigged = [ObjectID: USDCharacters.Obstacle]()
        if frame == nil {
            // Solved cloth and soft bodies go out as moving points, with their bones already in them.
            let cloth = MeshMotionExport.moving(snapshot, ids: payloadIDs, clipID: clip?.id)
            var figures = USDCharacters.members(of: snapshot, in: payloadIDs).subtracting(cloth)
            errors.append(contentsOf: ConstrainedMotion.unsupportedMotion(snapshot, ids: payloadIDs.subtracting(figures)))
            // Without a clip only the shape of this moment counts, so just what runs with the time stands in the way.
            if activeClip == nil { errors.append(contentsOf: ConstrainedMotion.unsupportedMotion(snapshot, ids: figures, sampledJoints: true)) }
            for (id, reason) in ConstrainedMotion.obstacles(snapshot, ids: figures, sampledJoints: true, basePose: true) {
                unrigged[id] = .init(cause: "a skeleton cannot carry \(reason)".trimmingCharacters(in: .punctuationCharacters), remedy: "apply that first")
            }
            figures.subtract(unrigged.keys)
            do {
                let faces = activeClip == nil ? [] : USDCharacters.faces(of: snapshot, in: payloadIDs.subtracting(cloth))
                characters = try USDCharacters(snapshot, ids: figures, faces: faces, clip: activeClip, evaluator: evaluator)
            } catch is CancellationError { return (ExchangeConversionReport(errors: errors), nil) } catch {
                errors.append(DiagnosticItem(code: "exchange.usd.character", severity: .error, message: "Unable to write the characters. \(error.localizedDescription)"))
            }
            errors += characters.errors
            losses += characters.losses
            notes += characters.notes
            unrigged.merge(characters.refused) { first, _ in first }
            // One pose needs no samples. It is written as plain geometry, and the report says that the skeleton is missing.
            if activeClip == nil { unrigged = [:] }
        }
        let frozenSkins = payloadIDs.compactMap { id -> String? in
            guard characters.figures[id] == nil, unrigged[id] == nil else { return nil }
            guard let obj = snapshot.objects[id], let mesh = obj.kind.meshData,
                  mesh.skinBinding != nil || !mesh.shapeKeys.isEmpty else { return nil }
            return obj.name
        }.sorted()
        if !frozenSkins.isEmpty {
            losses.append(.init(code: .animation,
                message: "USD writes evaluated geometry. Skin weights, armatures and shape targets are omitted. Use GLB to retain the animated skin.",
                affectedEntities: frozenSkins))
        }
        // Keep ancestor transforms even if their own geometry is hidden or outside the selection.
        var includedIDs = Set<ObjectID>()
        for id in payloadIDs {
            var next: ObjectID? = id
            while let current = next, includedIDs.insert(current).inserted {
                next = snapshot.objects[current]?.parentID
            }
        }
        notes.append(contentsOf: ConstrainedMotion.constraintNotes(snapshot: snapshot, ids: includedIDs, frame: frame))
        var subjects = frame == nil ? Set<ObjectID>() : includedIDs
        for id in includedIDs {
            if ConstrainedMotion.requiresEvaluatedLocal(id, in: snapshot) {
                subjects.insert(id)
            }
        }
        let targets = activeClip?.actionTargets(in: snapshot) ?? []
        for target in targets where target.isTransformChannel && includedIDs.contains(target.objectID) {
            subjects.insert(target.objectID)
        }
        if let properties = snapshot.propertyAnimation, !properties.isEmpty, frame == nil {
            let paths = properties.curves.map(\.target) + properties.drivers.map(\.target)
            if paths.contains(where: { [.locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ, .constraintInfluence].contains($0.channel) }) {
                subjects.formUnion(includedIDs)
            }
            losses.append(ExchangeLossItem(code: .animation,
                message: "USD samples driven transforms but freezes non-transform properties at clip start. Driver expressions and custom properties are omitted.",
                affectedEntities: paths.map(\.description).sorted()))
        }
        if let activeClip, activeClip.requiresActionBake {
            losses.append(ExchangeLossItem(code: .animation,
                message: "USD bakes layer timing, weighted curves and strip contributions into transforms. Editable action controls are omitted.",
                affectedEntities: [activeClip.name]))
        }
        if errors.contains(where: { $0.severity == .error }) {
            return (ExchangeConversionReport(errors: errors), nil)
        }
        let motion: [ObjectID: [MotionSample]]
        do {
            motion = try ConstrainedMotion.sample(snapshot: snapshot, clip: clip, objectIDs: subjects, frame: frame)
            for id in subjects.sorted() where motion[id]?.isEmpty != false {
                errors.append(DiagnosticItem(code: "exchange.usd.motion", severity: .error,
                    message: "No evaluated USD transform for \(snapshot.objects[id]?.name ?? id.uuidString).",
                    targetEntity: id.uuidString))
            }
        } catch {
            errors.append(DiagnosticItem(code: "exchange.usd.motion", severity: .error,
                message: "Unable to bake USD motion. \(error.localizedDescription)"))
            return (ExchangeConversionReport(errors: errors), nil)
        }
        let solved = MeshMotionExport.moving(snapshot, ids: payloadIDs, clipID: clip?.id)
        var packet: RenderPacket
        var shapes = [ObjectID: MeshMotionExport.Samples]()
        var particles = [ParticleExport.Track]()
        do {
            let posed = try clip.map { try MeshMotionExport.posed(snapshot, solved, clip: $0, frame: frame ?? $0.startFrame) } ?? snapshot
            packet = evaluator.evaluate(snapshot: posed, clipID: clipID, frame: frame ?? clip?.startFrame ?? 0, quality: .full)
            warnings += packet.missingTargetWarnings
            if packet.hasBlockingErrors {
                errors.append(contentsOf: packet.diagnostics.filter { $0.severity == .error })
            } else if let activeClip {
                let tracks = try MeshMotionExport.sample(snapshot, solved + unrigged.keys.sorted(), everyFrame: Set(unrigged.keys), clip: activeClip, first: packet, evaluator: evaluator, writing: writing)
                shapes = tracks.samples
                errors += tracks.diagnostics
                // A split cage that fails sampling must block even a mixed scene. Otherwise
                // approving losses could silently freeze the cache or omit the moving mesh.
                let unsafe = tracks.frozen.compactMap { id -> DiagnosticItem? in
                    guard let object = snapshot.objects[id], let data = object.kind.meshData,
                          data.hasRenderSubdivision, snapshot.meshes[data.meshID]?.hasQuadSplits == true else { return nil }
                    return .init(code: "EXCHANGE_UNBAKED_MOTION", severity: .error,
                        message: "USD cannot verify a fixed set of faces for ‘\(object.name)’. Subdivision can restore split quads differently across frames.",
                        targetEntity: id.uuidString,
                        suggestedAction: "Export a single pose or use Alembic for changing faces.")
                }
                if !unsafe.isEmpty {
                    return (ExchangeConversionReport(losses: losses, informationalNotes: notes, warnings: warnings, errors: errors + unsafe), nil)
                }
                let still = Set(tracks.frozen), stillSolved = solved.filter(still.contains), names = MeshMotionExport.names(solved.filter { !still.contains($0) }, snapshot)
                if !names.isEmpty { notes.append("The motion of cloth, soft bodies and motion caches is written as point samples for \(names.joined(separator: ", ")).") }
                if !stillSolved.isEmpty {
                    losses.append(.init(code: .animation, message: "USD keeps only the first frame of this solved motion. It is too large, drawn as placements, or its number of points changes. Shorten the clip or export one frame at a time.",
                                        affectedEntities: MeshMotionExport.names(stillSolved, snapshot)))
                }
                let lost = unrigged.filter { still.contains($0.key) }
                // One character that cannot be written does not hold back the others. Alone, it stops the export.
                let isAlone = payloadIDs.allSatisfy { snapshot.objects[$0]?.kind.meshData == nil || lost[$0] != nil }
                for (id, obstacle) in unrigged.sorted(by: { $0.key < $1.key }) where tracks.diagnostics.isEmpty {
                    guard let name = snapshot.objects[id]?.name else { continue }
                    let hasBones = snapshot.objects[id]?.kind.meshData?.skinBinding != nil
                    if lost[id] == nil {
                        losses.append(.init(code: .animation, message: hasBones
                            ? "‘\(name)’ moves correctly, but without its skeleton: its finished shape is written for each frame, because \(obstacle.cause). To keep the skeleton, \(obstacle.remedy)."
                            : "‘\(name)’ moves correctly, but without its shape keys: its finished shape is written for each frame, because \(obstacle.cause). To keep the shape keys, \(obstacle.remedy).",
                            affectedEntities: [name]))
                        continue
                    }
                    let reason = "\(obstacle.cause), and its finished shape has too many points for this clip, or a changing number of them. Shorten the clip, \(obstacle.remedy), or export a single pose."
                    if isAlone {
                        errors.append(DiagnosticItem(code: "EXCHANGE_UNBAKED_MOTION", severity: .error, message: "‘\(name)’ cannot be written, because \(reason)",
                                                     targetEntity: id.uuidString, suggestedAction: "Export a single evaluated pose."))
                    } else {
                        losses.append(.init(code: .hierarchy, message: "‘\(name)’ is left out, because \(reason)", affectedEntities: [name]))
                    }
                }
                // Its place stays in the file, without a shape.
                payloadIDs.subtract(lost.keys)
                let flying = try ParticleExport.sample(snapshot, ids: payloadIDs, clip: activeClip, packet: packet, writing: writing)
                particles = flying.tracks
                packet = packet.withoutPlacements(of: Set(particles.map(\.emitter)))
                if !particles.isEmpty { notes.append("Particles are written as point instancers with samples for \(particles.map(\.name).sorted().joined(separator: ", ")).") }
                if !flying.frozen.isEmpty {
                    losses.append(.init(code: .animation, message: "USD keeps only the first frame of these particles. More than 10,000 are alive at once, or the clip is too long. Lower the rate or export one frame at a time.",
                                        affectedEntities: flying.frozen.sorted()))
                }
            }
            packet = packet.hangingParticlesOnEmitters(in: snapshot)
        } catch {
            errors.append(DiagnosticItem(code: "exchange.usd.motion", severity: .error,
                message: "Unable to write solved motion. \(error.localizedDescription)"))
            return (ExchangeConversionReport(errors: errors), nil)
        }

        errors.append(contentsOf: PlacementExport.preflight(
            .usd, snapshot: snapshot, packet: packet, ids: payloadIDs, frame: frame, notes: &notes))

        // Check if any objects have modifier stacks or geometry nodes (informational conversion)
        let hasStacks = snapshot.objects.values.contains { obj in
            if case .mesh(let m) = obj.kind {
                return !m.modifiers.isEmpty || m.geometryGraph != nil
            }
            return false
        }
        if hasStacks {
            notes.append("Modifier stacks and procedural geometry graphs are evaluated at full quality for USD export.")
        }

        if frame == nil, let activeClip { losses.append(contentsOf: CameraCutLoss.items(snapshot, clips: [activeClip], exporting: payloadIDs)) }

        // Check for animated optics (focal length / light intensity) — reported as `optics` loss
        var animatedOptics: [String] = []
        if activeClip != nil {
            for target in targets where payloadIDs.contains(target.objectID) {
                switch target {
                case .cameraFocalLength(let id), .lightIntensity(let id):
                    animatedOptics.append(snapshot.objects[id]?.name ?? id.uuidString)
                default:
                    break
                }
            }
        }
        if !animatedOptics.isEmpty {
            losses.append(ExchangeLossItem(
                code: .optics,
                message: "Animated camera focal length and light intensity tracks are frozen at the clip start in USD export.",
                affectedEntities: animatedOptics.sorted()
            ))
        }

        losses += LightExportLoss.items(snapshot, ids: payloadIDs)
        let areaScales = areaLightScales(snapshot, ids: payloadIDs, packet: packet, motion: motion, errors: &errors)

        if let clip = activeClip, targets.contains(where: { target in
            switch target {
            case .jointTranslation(let rig, _), .jointRotation(let rig, _), .jointScale(let rig, _):
                return characters.rigs[rig] == nil && !unrigged.keys.contains { snapshot.objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig }
            case .shapeKeyWeight(let id, _): return characters.figures[id] == nil && unrigged[id] == nil
            default: return false
            }
        }) {
            losses.append(ExchangeLossItem(code: .animation,
                message: "USD freezes animated joints and shape keys at clip start.", affectedEntities: [clip.name]))
        }
        if let activeClip, options.clipID == nil, snapshot.clips.count > 1 {
            let omitted = snapshot.clips.values.filter { $0.id != activeClip.id }.map(\.name).sorted()
            losses.append(ExchangeLossItem(code: .animation,
                message: "USD exports one active clip. Choose a clip explicitly or approve omission of the other clips.",
                affectedEntities: omitted))
        }
        if frame != nil, !snapshot.clips.isEmpty {
            losses.append(ExchangeLossItem(
                code: .animation,
                message: "Animation clips omitted for a single evaluated USD pose.",
                affectedEntities: snapshot.clips.values.map(\.name).sorted()
            ))
        }

        // Resolve graphs only on the export copy. Preview Surface supports a
        // single UV domain here, with optional connected coverage and packed ORM.
        let pose = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: clipID, tick: packet.evaluatedTick)
        var materials = pose.projectedSnapshot(from: snapshot).materials
        var checked = Set<MaterialID>()
        for host in packet.instances + packet.instanceBatches.map(\.prototype) where payloadIDs.contains(host.objectID) {
            for id in host.materialSlots.compactMap({ $0 }) {
                guard var mat = materials[id] else { continue }
                if checked.insert(id).inserted {
                    var conversion: [String] = []
                    if mat.shaderGraph?.formatVersion == 2 {
                        do {
                            let ir = try MaterialIR.compile(material: mat)
                            mat = ir.resolvedMaterial(from: mat)
                            materials[id] = mat
                            conversion = ir.approximations
                        } catch {
                            errors.append(.init(code: "exchange.usd.graph", severity: .error,
                                                message: error.localizedDescription, targetEntity: id.uuidString))
                        }
                    }
                    if mat.anisotropy > 0 || (mat.subsurfaceFactor > 0 && mat.skinProfile == nil) || mat.transmissionFactor > 0 ||
                        mat.volumeDensity > 0 || mat.hairRoughness > 0 {
                        conversion.append("Preview Surface approximates directional, scattering or transmissive lobes.")
                    }
                    if snapshot.paintStacks[id]?.maps[.normal] != nil {
                        conversion.append("Painted bumps are left out. Color, roughness and metalness are delivered.")
                    }
                    if !conversion.isEmpty {
                        losses.append(.init(code: .materials, message: conversion.joined(separator: " "), affectedEntities: [mat.name]))
                    }
                }
                let renderLayer = packet.meshes[host.contentKey]?.meshHandle.renderUVLayerID
                let bindings = [mat.baseColorTexture, mat.normalTexture, mat.metallicRoughnessTexture,
                                mat.emissiveTexture, mat.occlusionTexture].compactMap { $0 }
                if bindings.contains(where: { $0.udimTiles != nil || ($0.uvLayerID != nil && $0.uvLayerID != renderLayer) }) {
                    errors.append(.init(code: "exchange.usd.map", severity: .error,
                        message: "Material '\(mat.name)' needs more than the single render UV map supported by this USD profile.",
                        targetEntity: id.uuidString, suggestedAction: "Bake or atlas the maps on a separate export copy."))
                }
            }
        }

        if let loss = PlacementExport.skinProfileLoss(source, packet: packet, ids: payloadIDs) { losses.append(loss) }
        notes += source.visualNodeNotes(checked)

        // Referenced ancestors provide transforms, never their materials or textures.
        if options.selectedObjectIDs != nil { materials = materials.filter { checked.contains($0.key) } }
        let referenced = options.selectedObjectIDs == nil ? snapshot.referencedImages() :
            Set(materials.values.flatMap(\.referencedImageIDs))
        for imgID in referenced.sorted() {
            if let img = snapshot.images[imgID], img.isMissingOrCorrupt {
                errors.append(DiagnosticItem(
                    code: "exchange.usd.corrupt_image",
                    severity: .error,
                    message: "Referenced image '\(img.name)' is missing or corrupt; relink or replace before USD export.",
                    targetEntity: img.id.uuidString
                ))
            }
        }

        // Warn on hidden-but-render-enabled objects
        for obj in snapshot.objects.values where payloadIDs.contains(obj.id) {
            if !snapshot.viewportVisibleIgnoringIsolation(objectID: obj.id) && snapshot.effectiveRenderVisible(objectID: obj.id) {
                warnings.append(DiagnosticItem(
                    code: "exchange.usd.hidden_render_enabled",
                    severity: .warning,
                    message: "Object '\(obj.name)' is hidden in the viewport but enabled for render and will be included in USD export.",
                    targetEntity: obj.id.uuidString
                ))
            }
        }

        ExchangeRegistry.appendAuthoringLosses(snapshot, to: &losses)
        let report = ExchangeConversionReport(losses: losses, informationalNotes: notes,
            warnings: warnings, errors: errors)
        return (report, ExportPlan(packet: packet, pose: pose, clip: activeClip, includedIDs: includedIDs,
                                  payloadIDs: payloadIDs, motion: motion, areaScales: areaScales, shapes: shapes, materials: materials, particles: particles, characters: characters))
    }

    public static func exportUSDA(
        snapshot: DocumentSnapshot,
        options: USDExportOptions = USDExportOptions()
    ) throws -> (usdaString: String, textures: [String: Data], report: ExchangeConversionReport) {
        var (report, prepared) = prepare(snapshot: snapshot, options: options, writing: true)
        try Task.checkCancellation()
        guard !report.isBlocked, let plan = prepared else {
            throw ExchangeError.blocked(report)
        }
        let unapproved = report.requiredLossCodes.subtracting(options.approvedLosses)
        if !unapproved.isEmpty {
            throw ExchangeError.unapprovedLosses(unapproved, report)
        }

        var snapshot = plan.pose.projectedSnapshot(from: snapshot)
        snapshot.materials = plan.materials
        let restPacket = plan.packet
        let includedObjectIDs = plan.includedIDs

        // A small local turn anywhere on the path to a lamp can be magnified by
        // a nonuniform ancestor. Include transform-only parents of selected lights.
        var areaTransforms = Set<ObjectID>()
        for light in plan.areaScales.keys {
            var next: ObjectID? = light
            while let id = next, areaTransforms.insert(id).inserted {
                next = snapshot.objects[id]?.parentID
            }
        }

        // Collect unique textures & assign USD material names
        var textures: [String: Data] = [:]
        var materialPrimNames: [MaterialID: String] = [:]
        var usedMatNames = Set<String>()
        for matID in snapshot.materials.keys.sorted() {
            guard let mat = snapshot.materials[matID] else { continue }
            let primName = uniqueUSDIdentifier(mat.name, used: &usedMatNames, fallback: "Material")
            materialPrimNames[matID] = primName
        }

        // Instance lookup by ObjectID
        let instanceByID: [ObjectID: RenderInstance] = Dictionary(
            uniqueKeysWithValues: restPacket.instances.map { ($0.objectID, $0) }
        )

        var lines: [String] = []
        lines.reserveCapacity(1024)
        lines.append("#usda 1.0")
        lines.append("(")
        lines.append("    defaultPrim = \"Scene\"")
        lines.append("    metersPerUnit = 1")
        lines.append("    upAxis = \"Y\"")
        if let clip = plan.clip, !plan.motion.isEmpty || !plan.shapes.isEmpty || !plan.particles.isEmpty || !plan.characters.figures.isEmpty {
            let lastFrame = max(clip.endFrame, clip.terminalKeyFrame ?? clip.endFrame)
            let rate = clip.action?.frameRate.map { String($0.value) } ?? String(clip.fps)
            lines.append("    framesPerSecond = \(rate)")
            lines.append("    timeCodesPerSecond = \(rate)")
            lines.append("    startTimeCode = \(clip.startFrame)")
            lines.append("    endTimeCode = \(lastFrame)")
        }
        lines.append("    doc = \"Exported by MacPoly \(PolyExchangeModule.version)\"")
        lines.append(")")
        lines.append("")
        // Keep the source mesh outside the visible Scene. Each concrete Xform
        // references its abstract prototype and inherits motion from the host.
        struct PrototypeKey: Hashable {
            let contentKey: String
            let doubleSided: Bool
        }
        struct PlacementGroup {
            let prototypeName: String
            let material: MaterialID?
            let placements: [RenderPlacement]
        }
        var prototypes: [PrototypeKey: String] = [:]
        var groups: [ObjectID: [PlacementGroup]] = [:]
        var tintNames: [PlacementExport.Tint: String] = [:]
        var tinted: [(String, MaterialResource)] = []
        for batch in restPacket.instanceBatches where !batch.placements.isEmpty {
            let host = batch.prototype
            guard plan.payloadIDs.contains(host.objectID), let mesh = restPacket.meshes[host.contentKey] else { continue }
            let id = PlacementExport.material(host, slot: PlacementExport.slots(mesh)[0])
            let base = id.flatMap { snapshot.materials[$0] }
            let key = PrototypeKey(contentKey: host.contentKey, doubleSided: base?.doubleSided ?? false)
            let name: String
            if let existing = prototypes[key] {
                name = existing
            } else {
                name = "MacPolyPrototype_\(prototypes.count)"
                prototypes[key] = name
                lines.append("class Xform \"\(name)\"")
                lines.append("{")
                emitMeshGeometry(displayMesh: mesh.displayMesh, materialSlots: [], materialPrimNames: [:],
                                 doubleSided: key.doubleSided, indent: "    ", into: &lines)
                lines.append("}")
            }
            groups[host.objectID, default: []].append(
                PlacementGroup(prototypeName: name, material: id, placements: batch.placements))
            for p in batch.placements {
                let tint = PlacementExport.Tint(material: id, color: p.color)
                guard tintNames[tint] == nil else { continue }
                if p.color == .one, let id, let existing = materialPrimNames[id] {
                    tintNames[tint] = existing
                    continue
                }
                let tintName = uniqueUSDIdentifier("Tint_\(tinted.count)", used: &usedMatNames, fallback: "Tint")
                var material = base ?? MaterialResource(baseColorFactor: .one)
                material.baseColorFactor *= SIMD4<Double>(p.color)
                if p.color.w < 1 && material.alphaMode.isOpaque { material.alphaMode = .blend }
                tintNames[tint] = tintName
                tinted.append((tintName, material))
            }
        }
        var instancers = [[(geometry: String, material: String?)]]()
        for track in plan.particles {
            var items = [(geometry: String, material: String?)]()
            for look in track.prototypes {
                guard let shape = track.shapes[look.source] else { continue }
                let id = shape.slots.first ?? nil, base = id.flatMap { snapshot.materials[$0] }
                let key = PrototypeKey(contentKey: shape.key, doubleSided: base?.doubleSided ?? false)
                if prototypes[key] == nil {
                    let name = "MacPolyPrototype_\(prototypes.count)"
                    prototypes[key] = name
                    lines.append("class Xform \"\(name)\"")
                    lines.append("{")
                    emitMeshGeometry(displayMesh: try shape.mesh.triangulateDisplay().get().displayMesh, materialSlots: [], materialPrimNames: [:],
                                     doubleSided: key.doubleSided, indent: "    ", into: &lines)
                    lines.append("}")
                }
                let tint = PlacementExport.Tint(material: id, color: look.color)
                if tintNames[tint] == nil {
                    if look.color == .one, let id, let existing = materialPrimNames[id] { tintNames[tint] = existing } else if look.color != .one || id != nil {
                        let name = uniqueUSDIdentifier("Tint_\(tinted.count)", used: &usedMatNames, fallback: "Tint")
                        var material = base ?? MaterialResource(baseColorFactor: .one)
                        material.baseColorFactor *= SIMD4<Double>(look.color)
                        if look.color.w < 1, material.alphaMode.isOpaque { material.alphaMode = .blend }
                        tintNames[tint] = name
                        tinted.append((name, material))
                    }
                }
                items.append((prototypes[key]!, tintNames[tint]))
            }
            instancers.append(items)
        }
        lines.append("def Xform \"Scene\"")
        lines.append("{")

        // 1. Emit Materials Scope
        if !snapshot.materials.isEmpty || !tinted.isEmpty {
            lines.append("    def Scope \"Materials\"")
            lines.append("    {")
            // MacPoly's green points down a relief picture and USD's points up. Some programs ignore a scale that says so, thus the pictures are turned.
            var relief: [ImageID: ImageResource] = [:], turner = ReliefExport()
            for id in Set(snapshot.materials.values.compactMap(\.normalTexture?.imageID)) {
                if let image = snapshot.images[id], !image.isMissingOrCorrupt, !image.encodedBytes.isEmpty { relief[id] = turner.turned(image) ?? image }
            }
            report.warnings += turner.warnings
            for matID in snapshot.materials.keys.sorted() {
                guard let mat = snapshot.materials[matID],
                      let primName = materialPrimNames[matID] else { continue }
                emitMaterial(
                    mat,
                    primName: primName,
                    images: snapshot.images,
                    relief: relief,
                    texturesOut: &textures,
                    into: &lines
                )
            }
            for (name, material) in tinted {
                emitMaterial(material, primName: name, images: snapshot.images, relief: relief,
                             texturesOut: &textures, into: &lines)
            }
            lines.append("    }")
            lines.append("")
        }

        // 2. Emit Object Hierarchy recursively
        var childrenByParent: [ObjectID?: [ObjectID]] = [:]
        for oid in snapshot.objectOrder where includedObjectIDs.contains(oid) {
            guard let obj = snapshot.objects[oid] else { continue }
            let effectiveParent: ObjectID? = (obj.parentID != nil && includedObjectIDs.contains(obj.parentID!)) ? obj.parentID : nil
            childrenByParent[effectiveParent, default: []].append(oid)
        }

        var reserved: Set<String> = ["Materials"]
        let instancerNames = plan.particles.map { uniqueUSDIdentifier($0.name + "_Particles", used: &reserved, fallback: "Particles") }
        let rigGroups = plan.characters.groups(top: childrenByParent[nil] ?? []) { id in
            snapshot.objects[id]?.parentID.flatMap { includedObjectIDs.contains($0) ? $0 : nil }
        }
        let grouped = Dictionary(uniqueKeysWithValues: rigGroups.enumerated().flatMap { index, group in group.members.map { ($0, index) } })
        var rigPaths: [SkeletonID: String] = [:]
        func emitGroup(_ group: USDCharacters.Group, name: String, indent: String, into outLines: inout [String]) {
            let path = "/Scene/" + name, inner = indent + "    "
            outLines.append("\(indent)def SkelRoot \"\(name)\"")
            outLines.append("\(indent){")
            var usedNames = Set<String>()
            for rig in group.rigs {
                let prim = uniqueUSDIdentifier("Skeleton", used: &usedNames, fallback: "Skeleton")
                rigPaths[rig] = "\(path)/\(prim)"
                plan.characters.write(rig, prim: prim, path: "\(path)/\(prim)", indent: inner, into: &outLines)
            }
            for id in group.members { emitObject(id, used: &usedNames, path: path, isInRoot: true, indent: inner, into: &outLines) }
            outLines.append("\(indent)}")
        }
        func emitObject(_ oid: ObjectID, used usedNames: inout Set<String>, path: String, isInRoot: Bool, indent: String, into outLines: inout [String]) {
            guard var obj = snapshot.objects[oid] else { return }
            if !plan.payloadIDs.contains(oid) { obj.kind = .empty }
            let primName = uniqueUSDIdentifier(obj.name, used: &usedNames, fallback: "Object"), own = "\(path)/\(primName)"
            let figure = plan.characters.figures[oid], isStandIn = figure.flatMap { plan.characters.rigs[$0.rig]?.isStandIn } ?? false
            emitObjectPrim(
                obj: obj,
                primName: primName,
                primType: isStandIn && !isInRoot ? "SkelRoot" : "Xform",
                indent: indent,
                snapshot: snapshot,
                restPacket: restPacket,
                instance: figure == nil ? instanceByID[oid] : nil,
                materialPrimNames: materialPrimNames,
                pose: plan.pose,
                clip: plan.clip,
                samples: plan.motion[oid] ?? [],
                affectsAreaLight: areaTransforms.contains(oid),
                areaScale: plan.areaScales[oid],
                shape: plan.shapes[oid],
                emitChildren: { childIndent, childOut in
                    if let figure, isStandIn {
                        rigPaths[figure.rig] = "\(own)/Skeleton"
                        plan.characters.write(figure.rig, prim: "Skeleton", path: "\(own)/Skeleton", indent: childIndent, into: &childOut)
                    }
                    if let figure, let skeleton = rigPaths[figure.rig] {
                        plan.characters.write(oid, path: "\(own)/Mesh", skeleton: skeleton, materials: materialPrimNames, indent: childIndent, into: &childOut)
                    }
                    emitSubtree(parentID: oid, path: own, isInRoot: isInRoot || isStandIn, indent: childIndent, into: &childOut)
                },
                into: &outLines
            )
        }
        func emitSubtree(parentID: ObjectID?, path: String, isInRoot: Bool, indent: String, into outLines: inout [String]) {
            let children = childrenByParent[parentID] ?? []
            var usedNames: Set<String> = parentID == nil ? Set(["Materials"] + instancerNames) : ["Mesh", "Camera", "Light"]
            if let parentID, let rig = plan.characters.figures[parentID]?.rig, plan.characters.rigs[rig]?.isStandIn == true { usedNames.insert("Skeleton") }
            if let parentID, let batches = groups[parentID] {
                for group in batches {
                    for p in group.placements {
                        let tint = PlacementExport.Tint(material: group.material, color: p.color)
                        if let material = tintNames[tint] {
                            usedNames.insert("Placement_\(p.stableID)")
                            emitPlacement(p, prototype: group.prototypeName, material: material,
                                          indent: indent, into: &outLines)
                        }
                    }
                }
            }
            for oid in children {
                guard parentID == nil, let index = grouped[oid] else {
                    emitObject(oid, used: &usedNames, path: path, isInRoot: isInRoot, indent: indent, into: &outLines)
                    continue
                }
                // The first member of a group brings the others along.
                guard rigGroups[index].members.first == oid else { continue }
                emitGroup(rigGroups[index], name: uniqueUSDIdentifier(rigGroups[index].name, used: &usedNames, fallback: "Armature"), indent: indent, into: &outLines)
            }
        }

        emitSubtree(parentID: nil, path: "/Scene", isInRoot: false, indent: "    ", into: &lines)
        // Beside the objects, because particles move in the world.
        for (index, track) in plan.particles.enumerated() {
            ParticleExport.write(track, prim: instancerNames[index], prototypes: instancers[index], indent: "    ", into: &lines)
        }

        lines.append("}")
        lines.append("")
        return (lines.joined(separator: "\n"), textures, report)
    }

    public static func exportUSDZ(
        snapshot: DocumentSnapshot,
        options: USDExportOptions = USDExportOptions()
    ) throws -> (data: Data, report: ExchangeConversionReport) {
        let (usdaString, textures, report) = try exportUSDA(snapshot: snapshot, options: options)
        var entries: [(name: String, data: Data)] = []
        entries.append((name: "scene.usda", data: Data(usdaString.utf8)))
        for key in textures.keys.sorted() {
            if let blob = textures[key] {
                entries.append((name: key, data: blob))
            }
        }
        let archiveData = USDZArchiveWriter.buildArchive(entries: entries)
        return (archiveData, report)
    }

    // MARK: - Material Emission (UsdPreviewSurface + UsdUVTexture)

    private static func emitPlacement(_ p: RenderPlacement, prototype: String, material: String,
                                      indent i: String, into lines: inout [String]) {
        // USD transforms use row vectors. Each SIMD column becomes one USD row.
        let rows = (0..<4).map { column in
            let v = p.localMatrix[column]
            return "(\(v.x), \(v.y), \(v.z), \(v.w))"
        }
        lines.append("\(i)def Xform \"Placement_\(p.stableID)\" (")
        lines.append("\(i)    instanceable = true")
        lines.append("\(i)    prepend references = </\(prototype)>")
        lines.append("\(i)    prepend apiSchemas = [\"MaterialBindingAPI\"]")
        lines.append("\(i))")
        lines.append("\(i){")
        lines.append("\(i)    matrix4d xformOp:transform = (\(rows.joined(separator: ", ")))")
        lines.append("\(i)    uniform token[] xformOpOrder = [\"xformOp:transform\"]")
        lines.append("\(i)    rel material:binding = </Scene/Materials/\(material)>")
        lines.append("\(i)    color3f[] primvars:displayColor = [(\(p.color.x), \(p.color.y), \(p.color.z))]")
        lines.append("\(i)    float[] primvars:displayOpacity = [\(p.color.w)]")
        lines.append("\(i)    custom string macpoly:stableID = \"\(p.stableID)\"")
        lines.append("\(i)}")
    }

    private static func emitMaterial(
        _ mat: MaterialResource,
        primName: String,
        images: [ImageID: ImageResource],
        relief: [ImageID: ImageResource],
        texturesOut: inout [String: Data],
        into lines: inout [String]
    ) {
        let basePath = "/Scene/Materials/\(primName)"
        lines.append("        def Material \"\(primName)\"")
        lines.append("        {")
        lines.append("            token outputs:surface.connect = <\(basePath)/PreviewSurface.outputs:surface>")

        var hasBaseColorTex = false
        var baseColorTexPath = ""
        if let tex = mat.baseColorTexture,
           let img = images[tex.imageID],
           !img.isMissingOrCorrupt,
           !img.encodedBytes.isEmpty {
            let ext = img.format == .jpeg ? "jpg" : "png"
            let rel = "textures/\(img.sha256).\(ext)"
            texturesOut[rel] = img.encodedBytes
            baseColorTexPath = rel
            hasBaseColorTex = true
        }

        var packedPath: String?
        if let texture = mat.metallicRoughnessTexture, let image = images[texture.imageID],
           !image.isMissingOrCorrupt, !image.encodedBytes.isEmpty {
            let path = "textures/\(image.sha256).\(image.format.fileExtension)"
            texturesOut[path] = image.encodedBytes
            packedPath = path
        }
        func picture(_ binding: TextureBinding?, from images: [ImageID: ImageResource]) -> (path: String, binding: TextureBinding)? {
            guard let binding, let image = images[binding.imageID], !image.isMissingOrCorrupt, !image.encodedBytes.isEmpty else { return nil }
            let path = "textures/\(image.sha256).\(image.format.fileExtension)"
            texturesOut[path] = image.encodedBytes
            return (path, binding)
        }
        let normal = picture(mat.normalTexture, from: relief), glow = picture(mat.emissiveTexture, from: images)
        if hasBaseColorTex || packedPath != nil || normal != nil || glow != nil {
            lines.append("            def Shader \"STReader\"")
            lines.append("            {")
            lines.append("                uniform token info:id = \"UsdPrimvarReader_float2\"")
            lines.append("                string inputs:varname = \"st\"")
            lines.append("                float2 outputs:result")
            lines.append("            }")
        }
        if let path = packedPath {
            lines.append("            def Shader \"PackedTexture\"")
            lines.append("            {")
            lines.append("                uniform token info:id = \"UsdUVTexture\"")
            lines.append("                asset inputs:file = @\(path)@")
            lines.append("                float2 inputs:st.connect = <\(basePath)/STReader.outputs:result>")
            lines.append("                token inputs:sourceColorSpace = \"raw\"")
            lines.append("                float4 inputs:scale = (1, \(fmt(mat.roughnessFactor)), \(fmt(mat.metallicFactor)), 1)")
            lines.append("                float outputs:g")
            lines.append("                float outputs:b")
            lines.append("            }")
        }
        if hasBaseColorTex {
            lines.append("            def Shader \"DiffuseTexture\"")
            lines.append("            {")
            lines.append("                uniform token info:id = \"UsdUVTexture\"")
            lines.append("                asset inputs:file = @\(baseColorTexPath)@")
            let factor = mat.baseColorFactor
            lines.append("                float4 inputs:scale = (\(fmt(factor.x)), \(fmt(factor.y)), \(fmt(factor.z)), \(fmt(factor.w * (1 - mat.transmissionFactor))))")
            lines.append("                float2 inputs:st.connect = <\(basePath)/STReader.outputs:result>")
            lines.append("                token inputs:sourceColorSpace = \"sRGB\"")
            lines.append("                token inputs:wrapS = \"repeat\"")
            lines.append("                token inputs:wrapT = \"repeat\"")
            lines.append("                float3 outputs:rgb")
            lines.append("                float outputs:a")
            lines.append("            }")
        }

        func emit(_ name: String, _ item: (path: String, binding: TextureBinding), space: String, values: [String]) {
            func wrap(_ mode: SamplerWrap) -> String {
                switch mode {
                case .repeat: "repeat"
                case .clampToEdge: "clamp"
                case .mirroredRepeat: "mirror"
                }
            }
            lines.append("            def Shader \"\(name)\"")
            lines.append("            {")
            lines.append("                uniform token info:id = \"UsdUVTexture\"")
            lines.append("                asset inputs:file = @\(item.path)@")
            lines.append("                float2 inputs:st.connect = <\(basePath)/STReader.outputs:result>")
            lines.append("                token inputs:sourceColorSpace = \"\(space)\"")
            lines.append("                token inputs:wrapS = \"\(wrap(item.binding.wrapS))\"")
            lines.append("                token inputs:wrapT = \"\(wrap(item.binding.wrapT))\"")
            lines += values.map { "                " + $0 }
            lines.append("                float3 outputs:rgb")
            lines.append("            }")
        }
        if let normal {
            let neg = fmt(-mat.normalScale), twice = fmt(2 * mat.normalScale)
            emit("NormalTexture", normal, space: "raw", values: ["float4 inputs:scale = (\(twice), \(twice), 2, 1)", "float4 inputs:bias = (\(neg), \(neg), -1, 0)"])
        }
        if let glow {
            let e = mat.emissiveFactor
            emit("GlowTexture", glow, space: "sRGB", values: ["float4 inputs:scale = (\(fmt(e.x)), \(fmt(e.y)), \(fmt(e.z)), 1)"])
        }

        lines.append("            def Shader \"PreviewSurface\"")
        lines.append("            {")
        lines.append("                uniform token info:id = \"UsdPreviewSurface\"")
        if hasBaseColorTex {
            lines.append("                color3f inputs:diffuseColor.connect = <\(basePath)/DiffuseTexture.outputs:rgb>")
        } else {
            lines.append("                color3f inputs:diffuseColor = (\(fmt(mat.baseColorFactor.x)), \(fmt(mat.baseColorFactor.y)), \(fmt(mat.baseColorFactor.z)))")
        }
        if packedPath != nil {
            lines.append("                float inputs:metallic.connect = <\(basePath)/PackedTexture.outputs:b>")
            lines.append("                float inputs:roughness.connect = <\(basePath)/PackedTexture.outputs:g>")
        } else {
            lines.append("                float inputs:metallic = \(fmt(mat.metallicFactor))")
            lines.append("                float inputs:roughness = \(fmt(mat.roughnessFactor))")
        }
        if mat.clearcoatFactor > 1e-6 {
            lines.append("                float inputs:clearcoat = \(fmt(mat.clearcoatFactor))")
            lines.append("                float inputs:clearcoatRoughness = \(fmt(mat.clearcoatRoughness))")
        }
        if normal != nil { lines.append("                normal3f inputs:normal.connect = <\(basePath)/NormalTexture.outputs:rgb>") }
        if glow != nil {
            lines.append("                color3f inputs:emissiveColor.connect = <\(basePath)/GlowTexture.outputs:rgb>")
        } else if mat.emissiveFactor.x > 1e-6 || mat.emissiveFactor.y > 1e-6 || mat.emissiveFactor.z > 1e-6 {
            lines.append("                color3f inputs:emissiveColor = (\(fmt(mat.emissiveFactor.x)), \(fmt(mat.emissiveFactor.y)), \(fmt(mat.emissiveFactor.z)))")
        }
        let opacity = max(0.0, min(1.0, mat.baseColorFactor.w * (1.0 - mat.transmissionFactor)))
        if hasBaseColorTex && !mat.alphaMode.isOpaque {
            lines.append("                float inputs:opacity.connect = <\(basePath)/DiffuseTexture.outputs:a>")
        } else {
            lines.append("                float inputs:opacity = \(fmt(opacity))")
        }
        if case .mask(let cutoff) = mat.alphaMode {
            lines.append("                float inputs:opacityThreshold = \(fmt(cutoff))")
        }
        lines.append("                float inputs:ior = \(fmt(mat.ior))")
        lines.append("                token outputs:surface")
        lines.append("            }")
        lines.append("        }")
    }

    // MARK: - Object Prim Emission

    /// The motion sampler shares a tick grid across all animated objects.
    /// OpenUSD's near-parallel quaternion interpolation can return a non-unit
    /// result on very short arcs. This shifts a distant child when the reader
    /// converts the interpolated quaternion to axis-angle. Omit a frame's
    /// extra orientation keys only if each lies on the same timed arc.
    private static func redundantOrientations(_ samples: [MotionSample], clip: AnimationClip) -> IndexSet {
        var omit = IndexSet()
        var start: Int?
        for (end, sample) in samples.enumerated() {
            let frame = clip.nearestFrame(atTick: sample.tick)
            guard clip.tick(atFrame: frame) == sample.tick else { continue }
            defer { start = end }
            guard let start, end > start + 1,
                  let a = samples[start].transform.rotation.normalized(),
                  let b = sample.transform.rotation.normalized(),
                  abs(Quatd.dot(a, b)) > 0.95 else { continue }
            let span = Double(sample.tick - samples[start].tick)
            let interior = (start + 1)..<end
            let linear = interior.allSatisfy { i in
                let t = Double(samples[i].tick - samples[start].tick) / span
                let expected = Quatd.slerp(a, b, t: t)
                let q = samples[i].transform.rotation.ensuredSignContinuity(relativeTo: expected)
                return abs(expected.x - q.x) < 1e-12 && abs(expected.y - q.y) < 1e-12
                    && abs(expected.z - q.z) < 1e-12 && abs(expected.w - q.w) < 1e-12
            }
            if linear { omit.insert(integersIn: interior) }
        }
        return omit
    }

    private static func emitObjectPrim(
        obj: SceneObject,
        primName: String,
        primType: String = "Xform",
        indent: String,
        snapshot: DocumentSnapshot,
        restPacket: RenderPacket,
        instance: RenderInstance?,
        materialPrimNames: [MaterialID: String],
        pose: EvaluatedPose,
        clip: AnimationClip?,
        samples: [MotionSample],
        affectsAreaLight: Bool,
        areaScale: SIMD3<Double>?,
        shape: MeshMotionExport.Samples?,
        emitChildren: (String, inout [String]) -> Void,
        into lines: inout [String]
    ) {
        let childIndent = indent + "    "
        lines.append("\(indent)def \(primType) \"\(primName)\"")
        lines.append("\(indent){")

        // A reader at USD default time sees the first evaluated pose even when animation is present.
        let tr = samples.first?.transform ?? obj.transform
        let q = tr.rotation.normalized() ?? .identity
        lines.append("\(childIndent)double3 xformOp:translate = (\(fmt(tr.translation.x)), \(fmt(tr.translation.y)), \(fmt(tr.translation.z)))")
        // OpenUSD uses acos(w). Near ±1, computing 1 - |w| loses at least half
        // the significant bits and may yield zero even for a nonzero turn.
        // XYZ is well conditioned here. Bypass fmt's zero cutoff for tiny angles
        // and keep time-sampled rotations as quaternions for interpolation.
        let rotationOp: String
        if affectsAreaLight, clip == nil || samples.isEmpty,
           1 - abs(q.w) < Double.ulpOfOne.squareRoot(), q.x != 0 || q.y != 0 || q.z != 0 {
            let degrees = q.toEulerXYZDegrees()
            rotationOp = "xformOp:rotateXYZ"
            lines.append("\(childIndent)double3 \(rotationOp) = (\(degrees.x), \(degrees.y), \(degrees.z))")
        } else {
            rotationOp = "xformOp:orient"
            lines.append("\(childIndent)quatd \(rotationOp) = (\(fmt(q.w)), \(fmt(q.x)), \(fmt(q.y)), \(fmt(q.z)))")
        }
        lines.append("\(childIndent)double3 xformOp:scale = (\(fmt(tr.scale.x)), \(fmt(tr.scale.y)), \(fmt(tr.scale.z)))")
        if let clip, !samples.isEmpty {
            var tSamples: [String] = []
            var rSamples: [String] = []
            var sSamples: [String] = []
            let omit = redundantOrientations(samples, clip: clip)
            for (i, sample) in samples.enumerated() {
                let (tick, tr) = sample
                // Keep one-tick hold boundaries distinct, even near the end of long clips.
                let nearest = clip.nearestFrame(atTick: tick)
                let frame = clip.tick(atFrame: nearest) == tick
                    ? String(nearest) : String(clip.frame(atTick: tick))
                let q = tr.rotation.normalized() ?? .identity
                tSamples.append("\(frame): (\(fmt(tr.translation.x)), \(fmt(tr.translation.y)), \(fmt(tr.translation.z)))")
                // USD quatd is (w, x, y, z)
                if !omit.contains(i) {
                    rSamples.append("\(frame): (\(fmt(q.w)), \(fmt(q.x)), \(fmt(q.y)), \(fmt(q.z)))")
                }
                sSamples.append("\(frame): (\(fmt(tr.scale.x)), \(fmt(tr.scale.y)), \(fmt(tr.scale.z)))")
            }
            lines.append("\(childIndent)double3 xformOp:translate.timeSamples = { \(tSamples.joined(separator: ", ")) }")
            lines.append("\(childIndent)quatd xformOp:orient.timeSamples = { \(rSamples.joined(separator: ", ")) }")
            lines.append("\(childIndent)double3 xformOp:scale.timeSamples = { \(sSamples.joined(separator: ", ")) }")
        }
        lines.append("\(childIndent)uniform token[] xformOpOrder = [\"xformOp:translate\", \"\(rotationOp)\", \"xformOp:scale\"]")

        switch obj.kind {
        case .mesh:
            if let inst = instance, let evalMesh = restPacket.meshes[inst.contentKey] {
                emitMeshGeometry(
                    displayMesh: evalMesh.displayMesh,
                    materialSlots: inst.materialSlots,
                    materialPrimNames: materialPrimNames,
                    doubleSided: inst.materialSlots.first.flatMap { $0 }.flatMap { snapshot.materials[$0]?.doubleSided } ?? false,
                    shape: shape,
                    indent: childIndent,
                    into: &lines
                )
            }

        case .camera(let cam):
            lines.append("\(childIndent)def Camera \"Camera\"")
            lines.append("\(childIndent){")
            let ci = childIndent + "    "
            let aspect = snapshot.renderSettings.aspectRatio
            let optics = CameraOptics.evaluated(cam.optics, of: obj.id, pose: pose, worldMatrices: restPacket.worldMatrices)
            let span: Double
            switch cam.projection {
            case .perspective(let fl):
                span = optics.horizontalSpanMM(aspectRatio: aspect)
                lines.append("\(ci)token projection = \"perspective\"")
                lines.append("\(ci)float focalLength = \(fmt(pose.cameraFocalLengths[obj.id] ?? fl))")
                lines.append("\(ci)float horizontalAperture = \(fmt(span))")
                lines.append("\(ci)float verticalAperture = \(fmt(span / aspect))")
            case .orthographic(let w):
                span = w * 10.0
                lines.append("\(ci)token projection = \"orthographic\"")
                lines.append("\(ci)float horizontalAperture = \(fmt(w * 10.0))")
                lines.append("\(ci)float verticalAperture = \(fmt((w / snapshot.renderSettings.aspectRatio) * 10.0))")
            }
            if optics != .standard {
                let shift = optics.pictureShift(aspectRatio: aspect)
                lines.append("\(ci)float horizontalApertureOffset = \(fmt(shift.x * span))")
                lines.append("\(ci)float verticalApertureOffset = \(fmt(shift.y * span / aspect))")
                lines.append("\(ci)custom token macpoly:sensorFit = \"\(optics.fit.rawValue)\"")
                lines.append("\(ci)custom float2 macpoly:sensor = (\(fmt(optics.sensorWidthMM)), \(fmt(optics.sensorHeightMM)))")
                if optics.squeeze != 1 { lines.append("\(ci)custom float macpoly:squeeze = \(fmt(optics.squeeze))") }
                if let focus = optics.focus {
                    lines.append("\(ci)float focusDistance = \(fmt(focus.distance))")
                    lines.append("\(ci)float fStop = \(fmt(focus.isEnabled ? focus.fStop : 0))")
                }
            }
            lines.append("\(ci)float2 clippingRange = (\(fmt(cam.nearClip)), \(fmt(cam.farClip)))")
            lines.append("\(childIndent)}")

        case .light(let light):
            let lightPrimType: String
            switch light.kind {
            case .directional: lightPrimType = "DistantLight"
            case .area: lightPrimType = light.shaping.outline == .ellipse ? "DiskLight" : "RectLight"
            case .point, .spot: lightPrimType = "SphereLight"
            }
            lines.append("\(childIndent)def \(lightPrimType) \"Light\"")
            lines.append("\(childIndent){")
            let li = childIndent + "    "
            let color = light.effectiveColor
            lines.append("\(li)color3f inputs:color = (\(fmt(color.x)), \(fmt(color.y)), \(fmt(color.z)))")
            let authored = pose.lightIntensities[obj.id] ?? light.intensity
            lines.append("\(li)float inputs:intensity = \(fmt(light.shaping.exposureStops == 0 ? authored : authored * light.shaping.gain))")
            switch light.kind {
            case .directional where light.shaping.sunAngleDegrees > 0:
                lines.append("\(li)float inputs:angle = \(fmt(light.shaping.sunAngleDegrees))")
            case .point where light.shaping.sourceRadius > 0, .spot where light.shaping.sourceRadius > 0:
                lines.append("\(li)float inputs:radius = \(fmt(light.shaping.sourceRadius))")
            default: break
            }
            if case .area(let width, let height) = light.kind {
                if light.shaping.outline == .ellipse {
                    lines.append("\(li)float inputs:radius = \(fmt(width / 2))")
                } else {
                    lines.append("\(li)float inputs:width = \(fmt(width))")
                    lines.append("\(li)float inputs:height = \(fmt(height))")
                }
                if let scale = areaScale, scale != .one {
                    lines.append("\(li)double3 xformOp:scale = (\(fmt(scale.x)), \(fmt(scale.y)), \(fmt(scale.z)))")
                    lines.append("\(li)uniform token[] xformOpOrder = [\"xformOp:scale\"]")
                }
            }
            lines.append("\(childIndent)}")

        case .empty:
            break
        }

        emitChildren(childIndent, &lines)
        lines.append("\(indent)}")
    }

    private static func emitMeshGeometry(
        displayMesh: DisplayMeshHandle,
        materialSlots: [MaterialID?],
        materialPrimNames: [MaterialID: String],
        doubleSided: Bool,
        shape: MeshMotionExport.Samples? = nil,
        indent: String,
        into lines: inout [String]
    ) {
        let verts = displayMesh.vertices
        let indices = displayMesh.indices
        let submeshes = displayMesh.submeshes
        guard !verts.isEmpty, indices.count >= 3 else { return }

        let triCount = indices.count / 3
        let mi = indent + "    "

        lines.append("\(indent)def Mesh \"Mesh\" (")
        lines.append("\(mi)prepend apiSchemas = [\"MaterialBindingAPI\"]")
        lines.append("\(indent))")
        lines.append("\(indent){")
        lines.append("\(mi)uniform token subdivisionScheme = \"none\"")
        lines.append("\(mi)uniform bool doubleSided = \(doubleSided ? "1" : "0")")

        // The buffers belong to the display mesh, which outlives these synchronous workers.
        nonisolated(unsafe) let points = verts
        nonisolated(unsafe) let corners = indices
        let ptsStr = USDText.list(count: points.count) { i, text in
            let p = points[i].position
            text.tuple(p.x, p.y, p.z)
        }
        let nrmStr = USDText.list(count: points.count) { i, text in
            let n = points[i].normal
            text.tuple(n.x, n.y, n.z)
        }
        let uvStr = USDText.list(count: points.count) { i, text in
            // Flip V from MacPoly top-left (0,0) to USD bottom-left (0,0)
            let uv = points[i].uv
            text.tuple(uv.x, 1.0 - uv.y)
        }
        let countsStr = USDText.list(count: triCount) { _, text in text.integer(3) }
        let idxStr = USDText.list(count: corners.count) { i, text in text.integer(Int(corners[i])) }

        lines.append("\(mi)int[] faceVertexCounts = [\(countsStr)]")
        lines.append("\(mi)int[] faceVertexIndices = [\(idxStr)]")
        lines.append("\(mi)point3f[] points = [\(ptsStr)]")
        lines.append("\(mi)normal3f[] normals = [\(nrmStr)] (")
        lines.append("\(mi)    interpolation = \"vertex\"")
        lines.append("\(mi))")
        if let shape {
            lines.append("\(mi)point3f[] points.timeSamples = { \(shape.points.joined(separator: ", ")) }")
            lines.append("\(mi)normal3f[] normals.timeSamples = { \(shape.normals.joined(separator: ", ")) }")
        }
        lines.append("\(mi)texCoord2f[] primvars:st = [\(uvStr)] (")
        lines.append("\(mi)    interpolation = \"vertex\"")
        lines.append("\(mi))")

        // Material bindings
        if submeshes.count <= 1 {
            let slotIdx = Int(submeshes.first?.materialSlot ?? 0)
            if slotIdx < materialSlots.count,
               let matID = materialSlots[slotIdx],
               let matPrim = materialPrimNames[matID] {
                lines.append("\(mi)rel material:binding = </Scene/Materials/\(matPrim)>")
            }
        } else {
            // Every triangle has one material at most.
            lines.append("\(mi)uniform token subsetFamily:materialBind:familyType = \"nonOverlapping\"")
            for (sIdx, sub) in submeshes.enumerated() {
                let slotIdx = Int(sub.materialSlot)
                let startTri = Int(sub.indexOffset) / 3
                let subTriCount = Int(sub.indexCount) / 3
                guard subTriCount > 0 else { continue }
                let faceIndices = USDText.list(count: subTriCount) { i, text in text.integer(startTri + i) }
                lines.append("\(mi)def GeomSubset \"Subset_\(sIdx)\" (")
                lines.append("\(mi)    prepend apiSchemas = [\"MaterialBindingAPI\"]")
                lines.append("\(mi))")
                lines.append("\(mi){")
                lines.append("\(mi)    uniform token elementType = \"face\"")
                lines.append("\(mi)    uniform token familyName = \"materialBind\"")
                lines.append("\(mi)    int[] indices = [\(faceIndices)]")
                if slotIdx < materialSlots.count,
                   let matID = materialSlots[slotIdx],
                   let matPrim = materialPrimNames[matID] {
                    lines.append("\(mi)    rel material:binding = </Scene/Materials/\(matPrim)>")
                }
                lines.append("\(mi)}")
            }
        }

        lines.append("\(indent)}")
    }

    // MARK: - Formatting Helpers

    static func uniqueUSDIdentifier(_ raw: String, used: inout Set<String>, fallback: String) -> String {
        var cleaned = ""
        for ch in raw {
            if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_") {
                cleaned.append(ch)
            } else {
                cleaned.append("_")
            }
        }
        if cleaned.isEmpty { cleaned = fallback }
        if let first = cleaned.first, first.isNumber {
            cleaned = "_" + cleaned
        }
        var candidate = cleaned
        var suffix = 1
        while !used.insert(candidate).inserted {
            candidate = "\(cleaned)_\(suffix)"
            suffix += 1
        }
        return candidate
    }

    static func fmt(_ v: Double) -> String {
        if !v.isFinite || abs(v) < 1e-12 { return "0" }
        var text = USDText()
        text.general(v, precision: 15)
        return text.string
    }
}

/// Number text for USD arrays. Large scenes hold tens of millions of numbers, so
/// digits go straight into byte buffers and long lists are written in parallel.
struct USDText {
    private(set) var bytes: [UInt8] = []

    var string: String { String(decoding: bytes, as: UTF8.self) }

    mutating func general(_ value: Double, precision: Int32) {
        withUnsafeTemporaryAllocation(of: CChar.self, capacity: 64) { digits in
            let count = pg_format_general(value, precision, digits.baseAddress!, digits.count)
            bytes.append(contentsOf: UnsafeRawBufferPointer(rebasing: UnsafeRawBufferPointer(digits)[..<count]))
        }
    }

    mutating func integer(_ value: Int) {
        if value < 0 {
            bytes.append(45)
            appendUnsigned(UInt64(bitPattern: Int64(0 &- value)))
        } else {
            appendUnsigned(UInt64(value))
        }
    }

    private mutating func appendUnsigned(_ value: UInt64) {
        if value < 10 {
            bytes.append(48 &+ UInt8(value))
            return
        }
        var buf: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                  UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) =
            (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
        var v = value
        var n = 0
        withUnsafeMutableBytes(of: &buf) { raw in
            let ptr = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
            while v > 0 {
                let q = v / 10
                ptr[n] = 48 &+ UInt8(v &- q &* 10)
                v = q
                n &+= 1
            }
            var k = n &- 1
            while k >= 0 {
                bytes.append(ptr[k])
                k &-= 1
            }
        }
    }

    private mutating func appendComponent(_ value: Float) {
        if !value.isFinite || abs(value) < 1e-7 { bytes.append(48) } else { general(Double(value), precision: 6) }
    }

    mutating func tuple(_ a: Float, _ b: Float) {
        bytes.append(40)
        appendComponent(a); separator(); appendComponent(b)
        bytes.append(41)
    }

    mutating func tuple(_ a: Float, _ b: Float, _ c: Float) {
        bytes.append(40)
        appendComponent(a); separator(); appendComponent(b); separator(); appendComponent(c)
        bytes.append(41)
    }

    mutating func tuple(_ values: Float...) {
        bytes.append(40)
        for (i, value) in values.enumerated() {
            if i > 0 { separator() }
            appendComponent(value)
        }
        bytes.append(41)
    }

    private mutating func separator() { bytes.append(44); bytes.append(32) }

    /// Items joined by a comma and a space. Block limits are fixed, so the text never depends on scheduling.
    static func list(count: Int, _ item: @Sendable (Int, inout USDText) -> Void) -> String {
        let size = 8192
        let blocks = (count + size - 1) / size
        let parts = Mutex([[UInt8]](repeating: [], count: blocks))
        DispatchQueue.concurrentPerform(iterations: blocks) { block in
            var text = USDText()
            text.bytes.reserveCapacity(size * 24)
            for i in (block * size)..<min(count, (block + 1) * size) {
                if i > 0 { text.separator() }
                item(i, &text)
            }
            parts.withLock { [bytes = text.bytes] in $0[block] = bytes }
        }
        return parts.withLock { String(decoding: $0.joined(), as: UTF8.self) }
    }
}

// MARK: - Spec-Compliant 64-Byte Aligned Uncompressed ZIP Writer (.usdz)

public enum USDZArchiveWriter {

    private struct CentralRecord {
        let nameData: Data
        let crc32: UInt32
        let size: UInt32
        let localHeaderOffset: UInt32
    }

    /// Builds an uncompressed ZIP archive where every entry's payload starts at an exact 64-byte boundary,
    /// per the Pixar / Apple USDZ specification.
    public static func buildArchive(entries: [(name: String, data: Data)]) -> Data {
        var out = Data()
        var centralRecords: [CentralRecord] = []
        centralRecords.reserveCapacity(entries.count)

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let payload = entry.data
            let crc = computeCRC32(payload)
            let localOffset = UInt32(out.count)

            // Base local header size is 30 + nameData.count bytes.
            // Add extra field padding so (localOffset + 30 + nameData.count + extraLen) % 64 == 0.
            let baseEnd = out.count + 30 + nameData.count
            var extraLen = (64 - (baseEnd % 64)) % 64
            // USDZ standard extra field (header ID 0x1986, 4-byte header) requires extraLen == 0 or >= 4
            if extraLen > 0 && extraLen < 4 {
                extraLen += 64
            }

            var extraField = Data()
            if extraLen >= 4 {
                appendLE16(&extraField, 0x1986) // USDZ alignment extra field tag
                appendLE16(&extraField, UInt16(extraLen - 4))
                extraField.append(Data(repeating: 0, count: extraLen - 4))
            }

            // Local File Header (30 bytes)
            appendLE32(&out, 0x04034b50)             // signature
            appendLE16(&out, 20)                     // version needed (2.0)
            appendLE16(&out, 0)                      // flags
            appendLE16(&out, 0)                      // compression method = 0 (stored)
            appendLE16(&out, 0)                      // mod time
            appendLE16(&out, 0)                      // mod date
            appendLE32(&out, crc)                    // CRC-32
            appendLE32(&out, UInt32(payload.count))  // compressed size
            appendLE32(&out, UInt32(payload.count))  // uncompressed size
            appendLE16(&out, UInt16(nameData.count)) // file name length
            appendLE16(&out, UInt16(extraField.count)) // extra field length
            out.append(nameData)
            out.append(extraField)
            // Payload is now guaranteed 64-byte aligned!
            out.append(payload)

            centralRecords.append(CentralRecord(
                nameData: nameData,
                crc32: crc,
                size: UInt32(payload.count),
                localHeaderOffset: localOffset
            ))
        }

        let centralDirOffset = UInt32(out.count)
        for rec in centralRecords {
            appendLE32(&out, 0x02014b50) // central dir signature
            appendLE16(&out, 20)         // version made by
            appendLE16(&out, 20)         // version needed
            appendLE16(&out, 0)          // flags
            appendLE16(&out, 0)          // compression method = 0
            appendLE16(&out, 0)          // mod time
            appendLE16(&out, 0)          // mod date
            appendLE32(&out, rec.crc32)
            appendLE32(&out, rec.size)
            appendLE32(&out, rec.size)
            appendLE16(&out, UInt16(rec.nameData.count))
            appendLE16(&out, 0)          // extra length
            appendLE16(&out, 0)          // comment length
            appendLE16(&out, 0)          // disk number
            appendLE16(&out, 0)          // internal attrs
            appendLE32(&out, 0)          // external attrs
            appendLE32(&out, rec.localHeaderOffset)
            out.append(rec.nameData)
        }
        let centralDirSize = UInt32(out.count) - centralDirOffset

        // End of Central Directory Record (22 bytes)
        appendLE32(&out, 0x06054b50)
        appendLE16(&out, 0)
        appendLE16(&out, 0)
        appendLE16(&out, UInt16(centralRecords.count))
        appendLE16(&out, UInt16(centralRecords.count))
        appendLE32(&out, centralDirSize)
        appendLE32(&out, centralDirOffset)
        appendLE16(&out, 0)

        return out
    }

    public static func computeCRC32(_ data: Data) -> UInt32 {
        var checksum = crc32(0, nil, 0)
        for region in data.regions {
            region.withUnsafeBytes { raw in
                // zlib counts in 32 bits. Feed larger archives in pieces.
                for start in stride(from: 0, to: raw.count, by: 1 << 30) {
                    let count = min(1 << 30, raw.count - start)
                    checksum = crc32(checksum, raw.baseAddress!.advanced(by: start).assumingMemoryBound(to: UInt8.self), UInt32(count))
                }
            }
        }
        return UInt32(checksum)
    }

    private static func appendLE16(_ data: inout Data, _ value: UInt16) {
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }

    private static func appendLE32(_ data: inout Data, _ value: UInt32) {
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }
}
