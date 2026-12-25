import Foundation
import simd

public extension DocumentSnapshot {
    /// The straps and lacings that follow the same armature as this figure.
    func straps(on id: ObjectID) -> [ObjectID] {
        guard let rig = objects[id]?.kind.meshData?.skinBinding?.skeletonID else { return [] }
        return objectOrder.filter { objects[$0]?.strap != nil && objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig }
    }

    /// The figure that wears this strap.
    func wearer(ofStrap id: ObjectID) -> ObjectID? {
        guard objects[id]?.strap != nil, let rig = objects[id]?.kind.meshData?.skinBinding?.skeletonID else { return nil }
        return wearer(following: rig)
    }

    /// The body and everything that lies under a strap: clothes and other shapes that follow the same armature, but no hair and no other straps, except of the forms that are named. A gathered skirt, collar or sleeve hangs loose, so it counts only with `overSkirt`, and then only the skirt.
    internal func strapSurface(of wearer: ObjectID, over forms: Set<Strap.Form> = [], overSkirt: Bool = false, beneath upper: Strap? = nil, ground: StrapGround? = nil) throws -> StrapSurface {
        guard let figure = objects[wearer], let data = figure.kind.meshData, let mesh = meshes[data.meshID] else { throw PolyCoreError.invalidOperation("Choose a character to put a strap on.") }
        guard let binding = data.skinBinding, let rig = skeletons[binding.skeletonID] else {
            throw PolyCoreError.invalidOperation("“\(figure.name)” follows no armature. A strap needs a character with bones.")
        }
        let world = matrix(of: wearer, asSeenBy: rig), back = world.inverse, body = try ground?.body(of: figure, mesh, rig) ?? FittingBody(mesh, binding: binding, rig: rig, world: world)
        ground?.keep(body, of: figure, mesh, rig)
        var layers = [StrapSurface.Layer]()
        for id in objectOrder {
            guard let object = objects[id], object.hair == nil, object.ruffle.map({ overSkirt && $0.place == .waist }) ?? true, object.strap.map({ forms.contains($0.form) || upper?.goesOver($0) == true }) ?? true, let data = object.kind.meshData, let mesh = meshes[data.meshID], mesh.faceCount > 0,
                  id == wearer || object.viewportVisible else { continue }
            if let known = ground?.layer(of: object, mesh) {
                if let layer = known.layer { layers.append(layer) }
                continue
            }
            let vertices = mesh.vertices, corners = mesh.corners, place: simd_double4x4, weights: [UInt64: VertexSkinInfluence]
            if let skin = data.skinBinding, skin.skeletonID == rig.id {
                (place, weights) = (back * matrix(of: id, asSeenBy: rig), skin.vertexWeights)
            } else if data.skinBinding == nil, let held = try worn(id, by: rig, back: back, body: body) {
                place = held.place
                let whole = VertexSkinInfluence(jointIndices: [UInt16(held.bone), 0, 0, 0])
                weights = Dictionary(uniqueKeysWithValues: vertices.map { ($0.id, whole) })
            } else {
                ground?.keep(nil, of: object, mesh)
                continue
            }
            // A hat, a bow or long hair moves with the head and not with what a strap lies on.
            let head = vertices.map { vertex in weights[vertex.id].map { pull in (0..<4).reduce(0.0) { body.headBones.contains(Int(pull.jointIndices[$1])) ? $0 + Double(pull.weights[$1]) : $0 } } ?? 0 }
            guard id == wearer || head.reduce(0, +) < 0.5 * Double(max(1, head.count)) else {
                ground?.keep(nil, of: object, mesh)
                continue
            }
            let index = Dictionary(uniqueKeysWithValues: vertices.enumerated().map { ($1.id, $0) })
            let layer = StrapSurface.Layer(points: vertices.map { place.transformPoint(SIMD3(pgVec3d: $0.position)) },
                                faces: mesh.faces.map { face in (0..<Int(face.cornerCount)).map { index[corners[Int(face.cornerStart) + $0].vertexID]! } },
                                arm: vertices.map { weights[$0.id].map { body.shares($0).arm } ?? 0 }, leg: vertices.map { weights[$0.id].map { body.shares($0).leg } ?? 0 }, head: head, isSkirt: object.ruffle != nil, index: try mesh.makeSurfaceIndex(targetToSource: place.inverse).get(),
                                pulls: Dictionary(uniqueKeysWithValues: corners.compactMap { corner in weights[corner.vertexID].map { (corner.id, $0) } }))
            ground?.keep(layer, of: object, mesh)
            layers.append(layer)
        }
        let size = simd_length(world.transformDirection(body.up))
        return StrapSurface(body: body, layers: layers, meter: size > 0 ? 1 / size : 1, corset: straps(on: wearer).lazy.compactMap { objects[$0]?.strap }.first { $0.form == .corset })
    }

    /// Lays the straps of a figure again on what it wears after these commands. Lacing and a corset come first, because straps go over them.
    /// With `onlyHips`, only those that lie on a skirt.
    internal func layingStraps(on wearer: ObjectID, after commands: [DocumentCommand], onlyHips: Bool = false) throws -> [DocumentCommand] {
        let worn = straps(on: wearer).filter { !onlyHips || objects[$0]?.strap?.route.part == .hips && objects[$0]?.strap?.form == .strap }
        guard !worn.isEmpty else { return [] }
        var scene = try DocumentReducer.apply(command: .batch(commands: commands, label: "Dress"), to: self, selection: .init()).get().snapshot, laid = [DocumentCommand]()
        // Boots with a block heel bring a sole of their own, and a toe cap that stays free of laces.
        let isHeeled = scene.wardrobe(on: wearer).contains(where: \.isHeeled)
        if isHeeled, case let soles = worn.filter({ objects[$0]?.strap?.form == .sole }), !soles.isEmpty {
            laid.append(scene.strapRemovalCommand(soles))
            scene = try DocumentReducer.apply(command: laid[0], to: scene, selection: .init()).get().snapshot
        }
        let ground = StrapGround()
        for form in [Strap.Form.corset, .lacing, .sole, .strap] {
            for id in worn.sorted(by: { (objects[$0]?.strap?.width ?? 0) > (objects[$1]?.strap?.width ?? 0) }) {
                // A strap that finds no place any more stays as it is, so that nothing gets lost.
                guard let strap = scene.objects[id]?.strap, strap.form == form, let again = try? scene.strapCommand(isHeeled ? StrapSet.shortened(strap) : strap, on: wearer, replacing: id, ground: ground) else { continue }
                scene = try DocumentReducer.apply(command: again.command, to: scene, selection: .init()).get().snapshot
                laid.append(again.command)
            }
        }
        return laid
    }

    /// Where something that hangs on a bone is at rest, if it is worn: it goes around the bone, as a blouse or a boot does. What a hand holds is not worn, nor is a bag at the side.
    private func worn(_ id: ObjectID, by rig: SkeletonResource, back: simd_double4x4, body: FittingBody) throws -> (place: simd_double4x4, bone: Int)? {
        // It may be part of a group that hangs on the bone.
        var local = matrix_identity_double4x4, next: ObjectID? = id, found: BoneAttachment?
        for _ in 0..<32 {
            guard let now = next, let object = objects[now] else { return nil }
            local = object.transform.matrix * local
            found = object.constraints.first { $0.enabled && $0.influence > 0 && $0.kind.attachment != nil }?.kind.attachment
            if found != nil { break }
            next = object.parentID
        }
        guard let found, found.bone.skeletonID == rig.id, let bone = rig.joints.firstIndex(where: { $0.id == found.bone.jointID }),
              let data = objects[id]?.kind.meshData, let mesh = meshes[data.meshID] else { return nil }
        let human = try HumanBones(rig), joint = rig.joints[bone]
        guard ![human.left, human.right].contains(where: { side in side.hand == joint.id || side.fingers.contains { $0.0 == joint.id } }) else { return nil }
        let place = back * joint.inverseBindMatrix.inverse * found.offset.matrix * local
        let index = try mesh.makeSurfaceIndex(targetToSource: place.inverse).get(), start = back.transformPoint(joint.inverseBindMatrix.inverse.transformPoint(.zero))
        let ends = rig.joints.filter { $0.parentJointID == joint.id }.map { back.transformPoint($0.inverseBindMatrix.inverse.transformPoint(.zero)) }
        for end in ends + [start + body.up * body.height * 0.05] {
            guard let way = (end - start).normalized(), let side = simd_cross(way, abs(simd_dot(way, body.forward)) < 0.8 ? body.forward : body.across).normalized() else { continue }
            let other = simd_cross(way, side)
            for share in [0.1, 0.5, 0.9] {
                let middle = start + (end - start) * share
                let hits = (0..<8).filter { i in
                    let a = Double(i) / 4 * .pi
                    return index.raycast(origin: middle, direction: side * cos(a) + other * sin(a), maxDistance: body.height * 0.3) != nil
                }
                if hits.count >= 7 { return (place, bone) }
            }
        }
        return nil
    }

    /// Puts a strap or a lacing on a figure, or changes one, in one undo step. The leather, metal and thread of other straps in the same color are shared.
    func strapCommand(_ strap: Strap, on wearer: ObjectID, replacing old: ObjectID? = nil, objectID: ObjectID = ObjectID(), name: String? = nil) throws -> (command: DocumentCommand, objectID: ObjectID, triangles: Int) {
        try strapCommand(strap, on: wearer, replacing: old, objectID: objectID, name: name, ground: nil)
    }

    /// The same, with a ground that several straps in a row share.
    internal func strapCommand(_ strap: Strap, on wearer: ObjectID, replacing old: ObjectID? = nil, objectID: ObjectID = ObjectID(), name: String? = nil, ground: StrapGround?) throws -> (command: DocumentCommand, objectID: ObjectID, triangles: Int) {
        let surface = try strapSurface(of: wearer, over: strap.form == .strap ? [.lacing, .corset] : strap.form == .lacing ? [.corset] : [], overSkirt: strap.form == .strap && strap.route.part == .hips, beneath: strap, ground: ground), made = try StrapMesh(strap, on: surface)
        guard let figure = objects[wearer], let binding = figure.kind.meshData?.skinBinding, let rig = skeletons[binding.skeletonID] else { throw PolyCoreError.objectNotFound(wearer) }
        let before = old.flatMap { objects[$0] }, id = old ?? objectID
        if let old, before?.strap == nil || before?.kind.meshData == nil { throw PolyCoreError.invalidOperation("“\(objects[old]?.name ?? "This object")” is not a strap with settings.") }
        let owner = before?.name ?? name ?? figure.name, swings = made.swings(over: surface), hung = try hookBones(made.hooks, swings: swings, of: before, title: owner, on: wearer, in: rig)
        var strapMesh = made
        strapMesh.hang(on: hung.indices, with: swings)
        let (mesh, pulls) = try strapMesh.mesh(id: before?.kind.meshData?.meshID ?? MeshID())
        var commands = [DocumentCommand](), slots = [MaterialID](), taken = Set(materials.values.map { $0.name.lowercased() })
        // Each name is there once, so that a material can be found by it.
        func free(_ look: String) -> String {
            let kind = strap.form == .strap ? "" : strap.form.title + " ", names = ["\(figure.name) \(kind)\(look)", "\(owner) \(look)"]
            let name = names.first { !taken.contains($0.lowercased()) } ?? (2...).lazy.map { "\(names[1]) \($0)" }.first { !taken.contains($0.lowercased()) } ?? names[1]
            taken.insert(name.lowercased())
            return name
        }
        let known = straps(on: wearer).flatMap { objects[$0]?.kind.meshData?.materialSlots ?? [] }.compactMap { $0.flatMap { materials[$0] } }
        // A material that somebody has made nicer stays, as long as the strap asks for the same colors as before.
        let present = before?.kind.meshData?.materialSlots ?? [], keeps = before?.strap.map { ($0.leather, $0.metal, $0.thread) == (strap.leather, strap.metal, strap.thread) } == true && present.count == made.used.count
        for (i, stuff) in made.used.enumerated() {
            if keeps, let own = present[i], materials[own] != nil { slots.append(own); continue }
            let look = stuff.look(strap), tint = SIMD4(look.color, 1)
            if let same = known.first(where: { $0.baseColorFactor == tint && $0.metallicFactor == look.metal && $0.roughnessFactor == look.rough }) { slots.append(same.id); continue }
            let new = MaterialResource(name: free(look.name), baseColorFactor: tint, metallicFactor: look.metal, roughnessFactor: look.rough, transmissionFactor: stuff == .clear ? 0.9 : stuff == .glass ? 0.25 : 0)
            commands.append(.createMaterial(material: new))
            slots.append(new.id)
        }
        if let before, let meshID = before.kind.meshData?.meshID {
            commands.append(.replaceMesh(meshID: meshID, newMesh: mesh, label: "Edit Strap"))
            for (i, slot) in slots.enumerated() where before.kind.meshData?.materialSlots.indices.contains(i) != true || before.kind.meshData?.materialSlots[i] != slot {
                commands.append(.assignMaterial(objectID: id, slotIndex: i, materialID: slot))
            }
        } else {
            guard objects[id] == nil else { throw PolyCoreError.invalidOperation("This ID is already in use.") }
            let title = name ?? "\(figure.name) \(strap.form != .strap ? strap.form.title : strap.route.part.map { "\($0.title) Strap" } ?? "Strap")", names = Set(objects.values.map { $0.name.lowercased() })
            let free = names.contains(title.lowercased()) ? (2...).lazy.map { "\(title) \($0)" }.first { !names.contains($0.lowercased()) } ?? title : title
            // It hangs from the figure, so that it goes along when the figure is moved, copied or deleted.
            commands.append(.addObject(object: SceneObject(id: id, name: free, collectionID: figure.collectionID, parentID: wearer, childOrder: objectOrder.count, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: slots))), mesh: mesh, meshName: free))
        }
        if hung.rig != rig { commands.append(.updateSkeleton(skeleton: hung.rig)) }
        commands += [.bindMeshToSkeleton(objectID: id, binding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: pulls, useDualQuaternion: binding.useDualQuaternion)), .setStrap(objectID: id, strap)]
        return (.batch(commands: commands, label: before == nil ? "Add \(strap.form.title)" : "Edit \(strap.form.title)"), id, made.triangleCount)
    }
}

extension Strap {
    /// A narrow strap goes over a much wider one around the same part, as on a bracer.
    func goesOver(_ other: Strap) -> Bool {
        form == .strap && other.form == .strap && route.part != nil && route.part == other.route.part && route.isClosed && other.route.isClosed && other.width >= width * 1.8
    }
}

extension StrapMesh.Stuff {
    func look(_ strap: Strap) -> (name: String, color: SIMD3<Double>, metal: Double, rough: Double) {
        switch self {
        case .leather: ("Leather", strap.leather, 0, 0.55)
        case .edge: ("Leather Edge", strap.leather * 0.38, 0, 0.7)
        case .metal: ("Metal", strap.metal, 1, 0.3)
        case .thread: ("Thread", strap.thread, 0, 0.85)
        case .glass: ("Vial", [0.42, 0.012, 0.02], 0, 0.08)
        case .dial: ("Watch Face", [0.80, 0.74, 0.60], 0, 0.4)
        case .clear: ("Glass", [0.80, 0.86, 0.88], 0, 0.04)
        }
    }
}

/// What straps lie on, measured once for several straps that are laid one after another. Anything that has changed in between is measured again.
final class StrapGround {
    private var figure: (object: SceneObject, mesh: MeshHandle, rig: SkeletonResource, body: FittingBody)?
    private var layers = [ObjectID: (object: SceneObject, mesh: MeshHandle, layer: StrapSurface.Layer?)]()

    /// The body, unless the figure or a bone is different now. Then nothing that was measured on it counts any more.
    func body(of object: SceneObject, _ mesh: MeshHandle, _ rig: SkeletonResource) -> FittingBody? {
        if let figure, figure.mesh === mesh, figure.object == object, figure.rig == rig { return figure.body }
        (figure, layers) = (nil, [:])
        return nil
    }

    func keep(_ body: FittingBody, of object: SceneObject, _ mesh: MeshHandle, _ rig: SkeletonResource) { if figure == nil { figure = (object, mesh, rig, body) } }

    /// A layer that is nil inside is known to lie under no strap.
    func layer(of object: SceneObject, _ mesh: MeshHandle) -> (layer: StrapSurface.Layer?, Void)? {
        guard let known = layers[object.id], known.mesh === mesh, known.object == object else { return nil }
        return (known.layer, ())
    }

    func keep(_ layer: StrapSurface.Layer?, of object: SceneObject, _ mesh: MeshHandle) { layers[object.id] = (object, mesh, layer) }
}
