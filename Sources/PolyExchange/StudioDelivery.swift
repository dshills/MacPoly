import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Character Studio only hands out bytes that MacPoly has opened and checked.
public enum StudioDelivery {
    public static func export(_ snapshot: DocumentSnapshot, bodyID: ObjectID) throws -> (data: Data, report: String) {
        try Task.checkCancellation()
        // This starts with every skin on the rig, including parts outside the
        // body's subtree, then adds children and things held by its bones.
        let ids = try snapshot.characterGLBSelection(bodyID)
        guard let id = snapshot.objects[bodyID]?.kind.meshData?.skinBinding?.skeletonID,
              let rig = snapshot.skeletons[id] else { throw failure("The character has no skeleton.") }
        var scene = scopedClips(snapshot, ids: ids, rig: rig)
        // glTF skins carry the fitted locks. Attached strand instances cannot
        // follow a skinned host in GLB. Keep all native grooms in the source.
        var usedFittedHair = false
        for host in scene.grooms.keys.sorted() where ids.contains(host) {
            guard let groom = scene.grooms[host], !groom.guides.isEmpty else { continue }
            guard let style = scene.objects[host]?.hair, style.finish == .locks, style.layers == nil,
                  var data = scene.objects[host]?.kind.meshData, data.skinBinding?.skeletonID == id,
                  data.materialSlots.count == 2, groom.materialSlot == 1,
                  let first = data.materialSlots[0], let emitter = scene.materials[first],
                  emitter.alphaMode == .mask(cutoff: 0.5), emitter.baseColorFactor.w == 0,
                  let fiberID = data.materialSlots[1], let fibers = scene.materials[fiberID],
                  fibers.hairRoughness != nil, fibers.alphaMode == .opaque,
                  let mesh = scene.meshes[data.meshID], mesh.faces.allSatisfy({ $0.materialSlot == 0 }) else {
                let name = scene.objects[host]?.name ?? host.uuidString
                throw failure("The groom on “\(name)” has no fitted hair mesh for GLB. Keep the native project or remove the groom from an export copy.")
            }
            scene.grooms[host] = nil
            usedFittedHair = true
            // The hidden strand emitter is the fitted, weighted haircut. Give
            // it the artist's fiber tint on the export copy so it stays visible.
            data.materialSlots = [fiberID]
            scene.objects[host]?.kind = .mesh(data)
        }
        var options = GLBExportOptions(selectedObjectIDs: ids)
        options.expandObjectSelection = false
        options.eightBones = true
        // This is an in-memory conversion. Return its losses with the bytes so
        // the caller can present them before saving. Bake the actions just once.
        options.approvedLosses = Set(ExchangeLossCode.allCases)
        let result = try GLBExporter.studioExport(scene, options: options)
        let imported = try GLBImporter.importGLB(data: result.data)
        guard !imported.isPartialPreview, !imported.report.isBlocked, imported.report.errors.isEmpty else {
            throw failure(imported.report.errors.first?.message ?? "Only a partial preview could be opened.")
        }
        // The general importer can repair a missing weight by assigning bone
        // zero. A normalized repair would otherwise pass the skin check.
        if let repair = imported.report.warnings.first(where: { $0.code == "GLB_LOOSE_VERTICES" || $0.code == "GLB_EXTRA_INFLUENCES" }) {
            throw failure(repair.message)
        }
        let summary = try audit(scene, ids: ids, rigID: id, reimported: imported.snapshot, surfaces: result.surfaces)
        var lines = [summary], seen = Set<String>()
        if usedFittedHair {
            lines.append("Attached strands and individual guide edits stay in MacPoly. GLB uses the fitted hair mesh with its tint and motion.")
        }
        if let parts = scene.objects[bodyID]?.kind.meshData?.materialSlots,
           parts.contains(where: { slot in
               guard let slot, let map = scene.materials[slot]?.normalTexture else { return false }
               return scene.images[map.imageID]?.name == "Corneal slope"
           }) {
            lines.append("Portrait textures travel with the character. Skin scattering and the exact wet-eye appearance depend on the renderer.")
        }
        if rig.bodyDynamics != nil && !scene.clips.isEmpty {
            lines.append("Body dynamics are baked into joint keys. Keep the native project for the controls. Motion was checked at every frame and half frame.")
        }
        if scene.propertyAnimation?.curves.contains(where: {
            $0.target.owner == bodyID.rawValue && ($0.target.channel == .faceControlX || $0.target.channel == .faceControlY)
        }) == true {
            lines.append("Facial animation is baked as morph weights at the clip frame rate. Keep the Studio recipe to edit the poses.")
        }
        let reportedSkin = result.report.losses.contains { $0.message == PlacementExport.skinProfileMessage }
        if !reportedSkin, result.surfaces.contains(where: { id, mesh in
            guard let data = scene.objects[id]?.kind.meshData else { return false }
            return usedMaterials(data, mesh, in: scene).contains { $0.subsurfaceFactor > 0 }
        }) {
            lines.append("Skin subsurface scattering stays in MacPoly. GLB carries base color and roughness.")
        }
        for report in [result.report, imported.report] {
            for loss in report.losses where seen.insert(loss.message).inserted {
                if loss.isSampledMotion && rig.bodyDynamics != nil { continue }
                lines.append(loss.isSampledMotion ? "Motion is sampled at the clip rate. Editable rig controls stay in MacPoly." : loss.message)
            }
            for warning in report.warnings where seen.insert(warning.message).inserted { lines.append(warning.message) }
        }
        if let count = result.report.pointsWithMoreBones { lines.append("\(count) vertices need a reader that supports eight skin weights.") }
        return (result.data, lines.joined(separator: "\n"))
    }

    // Baking a controlled rig produces joint keys even for another character's
    // clips. Decide which clips belong to this figure before that happens.
    private static func scopedClips(_ snapshot: DocumentSnapshot, ids: Set<ObjectID>, rig: SkeletonResource) -> DocumentSnapshot {
        var owners = ids.union(rig.ikConstraints.flatMap(\.objectIDs))
        owners.formUnion(rig.relations.compactMap(\.kind.objectID))
        if let carrier = rig.carrier { owners.insert(carrier.objectID) }
        for id in owners {
            var next = snapshot.objects[id]?.parentID
            while let parent = next, owners.insert(parent).inserted { next = snapshot.objects[parent]?.parentID }
        }
        // TrackTarget.objectID uses the armature's UUID for joint channels.
        owners.insert(ObjectID(rawValue: rig.id.rawValue))
        let curves = snapshot.propertyAnimation?.curves ?? []
        let driven = Set(curves.filter { owners.contains(ObjectID(rawValue: $0.target.owner)) && !$0.keys.isEmpty }.map(\.clipID))
        var scene = snapshot.withoutCompanions()
        scene.clips = snapshot.clips.filter { id, clip in
            driven.contains(id) || clip.actionTargets(in: snapshot).contains { owners.contains($0.objectID) }
        }
        let kept = Set(scene.clips.keys)
        scene.propertyAnimation?.curves.removeAll { !kept.contains($0.clipID) }
        if let active = scene.renderSettings.activeClipID, !kept.contains(active) { scene.renderSettings.activeClipID = nil }
        var names = UniqueNameAllocator()
        for id in kept.sorted() {
            if let clip = scene.clips[id] { scene.clips[id]?.name = names.allocate(clip.name, fallback: "Clip") }
        }
        return scene
    }

    private static func failure(_ reason: String) -> ExchangeError {
        .invalidInput("Character GLB verification failed. \(reason)")
    }

    static func audit(_ source: DocumentSnapshot, ids: Set<ObjectID>, rigID: SkeletonID,
                      reimported copy: DocumentSnapshot, surfaces: [ObjectID: MeshHandle] = [:]) throws -> String {
        let expected = try source.deliveringShapeKeys().settlingRigs()
        guard let rig = expected.skeletons[rigID], !rig.joints.isEmpty,
              copy.skeletons.count == 1, let other = copy.skeletons.values.first,
              rig.joints.count == other.joints.count else { throw failure("The skeleton or its joint count changed.") }
        try other.validateRig()
        // The native GLB reader keeps the first skin's joint order. IDs are new.
        let joints = Dictionary(uniqueKeysWithValues: zip(rig.joints, other.joints).map { ($0.id, $1.id) })
        var bones = UniqueNameAllocator()
        for (a, b) in zip(rig.joints, other.joints) {
            guard bones.allocate(a.name, fallback: "Joint") == b.name,
                  a.parentJointID.flatMap({ joints[$0] }) == b.parentJointID,
                  a.restLocalTransform.matrix.distance(to: b.restLocalTransform.matrix) < 1e-4,
                  a.inverseBindMatrix.distance(to: b.inverseBindMatrix) < 1e-4 else {
                throw failure("The hierarchy or bind pose changed at “\(a.name)”.")
            }
        }

        var names = UniqueNameAllocator(reserving: BoneNames(expected, rigs: [rigID]).taken)
        var parts = Dictionary(grouping: copy.objects.values.filter { $0.kind.meshData != nil }, by: \.name)
        var skins = 0, vertices = 0, morphs = 0, materials = Set<MaterialID>()
        var shapes = [(before: [ShapeKey], after: [ShapeKey])]()
        for id in expected.objectOrder where ids.contains(id) {
            try Task.checkCancellation()
            guard let object = expected.objects[id] else { continue }
            if !expected.effectiveRenderVisible(objectID: id) {
                if object.kind.meshData?.skinBinding != nil { throw failure("Enable rendering for “\(object.name)” to include its skin.") }
                continue
            }
            let name = names.allocate(object.name, fallback: "Node")
            guard let base = object.kind.meshData else { continue }
            guard let original = surfaces[id] ?? expected.meshes[base.meshID], let part = parts.removeValue(forKey: name)?.first,
                  let after = part.kind.meshData, let mesh = copy.meshes[after.meshID], mesh.vertexCount > 0,
                  mesh.faceCount > 0 else { throw failure("The mesh “\(name)” is missing.") }
            let before = base.leavingOutHiddenPoints(of: expected.meshes[base.meshID], shown: original)
            guard before.shapeKeys.map(\.name) == after.shapeKeys.map(\.name) else { throw failure("Morph targets changed on “\(name)”.") }
            if let originalSkin = before.skinBinding {
                guard let binding = after.skinBinding, binding.weightReport(mesh: mesh, skeleton: other).isValid else {
                    throw failure("“\(name)” lost its binding or normalized skin weights.")
                }
                try checkSkin(name, original, originalSkin, before.shapeKeys, mesh, binding, after.shapeKeys)
                skins += 1
                vertices += mesh.vertexCount
            } else if after.skinBinding != nil { throw failure("“\(name)” acquired an unexpected skin.") }

            if !before.shapeKeys.isEmpty { shapes.append((before.shapeKeys, after.shapeKeys)) }
            for (a, b) in zip(before.shapeKeys, after.shapeKeys) {
                // UV and material seams can split vertices. Compare movement
                // independently of vertex counts and newly allocated IDs.
                func reach(_ key: ShapeKey) -> Double { key.vertexDeltas.values.lazy.map { simd_length($0) }.max() ?? 0 }
                guard abs(a.weight - b.weight) <= 1e-4, abs(reach(a) - reach(b)) <= 1e-5 else {
                    throw failure("The weight or movement of “\(a.name)” changed on “\(name)”.")
                }
                morphs += 1
            }
            var found = usedMaterials(after, mesh, in: copy)
            for a in usedMaterials(before, original, in: expected) {
                let texture = a.baseColorTexture.flatMap { expected.images[$0.imageID]?.sha256 }
                guard let index = found.firstIndex(where: { b in
                    simd_distance(a.baseColorFactor, b.baseColorFactor) < 1e-5 &&
                    abs(a.metallicFactor - b.metallicFactor) < 1e-5 && abs(a.roughnessFactor - b.roughnessFactor) < 1e-5 &&
                    texture == b.baseColorTexture.flatMap { copy.images[$0.imageID]?.sha256 }
                }) else { throw failure("The material “\(a.name)” changed on “\(name)”.") }
                materials.insert(found.remove(at: index).id)
            }
            guard found.isEmpty else { throw failure("“\(name)” acquired unexpected materials.") }
        }
        guard skins > 0, parts.isEmpty else { throw failure("The set of character meshes changed.") }
        try checkMotion(expected, rig, copy, other, shapes)
        return "MacPoly GLB reimport verified\n1 skeleton · \(other.joints.count) joints · \(skins) skinned \(skins == 1 ? "mesh" : "meshes")" +
            "\n\(vertices) vertices with normalized weights · \(morphs) morphs · \(copy.clips.count) \(copy.clips.count == 1 ? "clip" : "clips") · \(materials.count) materials"
    }

    /// glTF stores positions in Float32 and may split a point at each UV,
    /// normal or material seam. Each copy must match a source point at that
    /// position, including its individual pulls and all of its shape offsets.
    private static func checkSkin(_ name: String, _ source: MeshHandle, _ skin: MeshSkinBinding, _ shapes: [ShapeKey],
                                  _ copy: MeshHandle, _ imported: MeshSkinBinding, _ keys: [ShapeKey]) throws {
        defer { withExtendedLifetime((source, copy)) {} }
        var points = [SIMD3<Float>: [UInt64]]()
        for vertex in source.vertices {
            let p = SIMD3<Float>(SIMD3<Double>(pgVec3d: vertex.position))
            points[p, default: []].append(vertex.id)
        }
        var unseen = Set(points.keys)
        func matches(_ a: VertexSkinInfluence, _ b: VertexSkinInfluence) -> Bool {
            for i in a.slots where a.share(i) > 0 {
                let bone = a.joint(i)
                if abs(a.total(of: bone) - b.total(of: bone)) > 1e-5 { return false }
            }
            return true
        }
        for (i, vertex) in copy.vertices.enumerated() {
            if i.isMultiple(of: 4096) { try Task.checkCancellation() }
            let p = SIMD3<Float>(SIMD3<Double>(pgVec3d: vertex.position))
            guard let pull = imported.vertexWeights[vertex.id], let candidates = points[p] else {
                throw failure("A bind position or skin weight is missing on “\(name)”.")
            }
            let found = candidates.contains { id in
                guard let original = skin.vertexWeights[id], matches(original, pull), matches(pull, original) else { return false }
                for index in shapes.indices {
                    let a = shapes[index].vertexDeltas[id] ?? .zero
                    let b = keys[index].vertexDeltas[vertex.id] ?? .zero
                    if simd_distance_squared(a, b) > 1e-10 { return false }
                }
                return true
            }
            guard found else { throw failure("Skin weights or morph offsets changed on “\(name)” at vertex \(vertex.id).") }
            unseen.remove(p)
        }
        guard unseen.isEmpty else { throw failure("“\(name)” lost bind positions.") }
    }

    private static func usedMaterials(_ data: MeshObjectData, _ mesh: MeshHandle, in scene: DocumentSnapshot) -> [MaterialResource] {
        let slots = Set(mesh.faces.lazy.map { Int($0.materialSlot) })
        let used = Set(data.materialSlots.indices.filter(slots.contains).compactMap { data.materialSlots[$0] })
        return used.compactMap { scene.materials[$0] }
    }

    private static func checkMotion(_ source: DocumentSnapshot, _ rig: SkeletonResource,
                                    _ copy: DocumentSnapshot, _ other: SkeletonResource,
                                    _ shapes: [(before: [ShapeKey], after: [ShapeKey])]) throws {
        guard source.clips.count == copy.clips.count else { throw failure("The number of animation clips changed.") }
        func pose(_ scene: DocumentSnapshot, _ rig: SkeletonResource, _ clip: AnimationClip, _ frame: Int, halfway: Bool) throws -> (EvaluatedPose, EvaluatedSkeleton) {
            let first = clip.tick(atFrame: frame)
            let tick = halfway ? first + (clip.tick(atFrame: frame + 1) - first) / 2 : first
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: tick)
            guard !result.hasErrors else { throw failure("Cannot play “\(clip.name)” at frame \(frame).") }
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: result.pose)
            return (result.pose, SkinningEvaluator.evaluateSkeleton(rig, pose: result.pose, objectWorldMatrices: worlds, curves: scene.rigCurves))
        }
        for clip in source.clips.values {
            try Task.checkCancellation()
            guard let found = copy.clips.values.first(where: { $0.name == clip.name }), found.fps == clip.fps,
                  found.tracks.contains(where: { !$0.keyframes.isEmpty }),
                  !clip.moves(rig.id, in: source) || found.moves(other.id, in: copy) else {
                throw failure("Animation is missing or the frame rate changed in “\(clip.name)”.")
            }
            let last = (clip.terminalKeyFrame ?? clip.endFrame) - clip.startFrame
            guard last >= 0, found.endFrame - found.startFrame == clip.endFrame - clip.startFrame,
                  (found.terminalKeyFrame ?? found.endFrame) - found.startFrame == last else {
                throw failure("The playback range changed in “\(clip.name)”.")
            }
            let stride = rig.bodyDynamics == nil ? 1 : 2
            guard last <= Int.max / stride else { throw failure("Motion range too long.") }
            for sample in 0...(last * stride) {
                try Task.checkCancellation()
                let offset = sample / stride, halfway = sample % stride != 0
                let at = halfway ? "\(offset).5" : String(offset)
                let (before, a) = try pose(source, rig, clip, clip.startFrame + offset, halfway: halfway)
                let (after, b) = try pose(copy, other, found, found.startFrame + offset, halfway: halfway)
                for (joint, twin) in zip(rig.joints, other.joints) {
                    guard let p = a.jointWorldMatrices[joint.id], let q = b.jointWorldMatrices[twin.id],
                          p.distance(to: q) < 1e-3 else {
                        throw failure("“\(joint.name)” moved differently in “\(clip.name)” at frame \(at).")
                    }
                }
                for pair in shapes {
                    let weights = SkinningEvaluator.correctedWeights(shapeKeys: pair.before, skeleton: rig, evaluated: a, pose: before)
                    for (weight, key) in zip(weights, pair.after) where abs(weight - (after.shapeKeyWeights[key.id] ?? key.weight)) > 1e-4 {
                        throw failure("“\(key.name)” changed in “\(clip.name)” at frame \(at).")
                    }
                }
            }
        }
    }
}
