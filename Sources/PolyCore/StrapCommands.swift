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

    /// The body and everything that lies under a strap: clothes and other shapes that follow the same armature, but no hair and no other straps, except of the forms that are named.
    internal func strapSurface(of wearer: ObjectID, over forms: Set<Strap.Form> = []) throws -> StrapSurface {
        guard let figure = objects[wearer], let data = figure.kind.meshData, let mesh = meshes[data.meshID] else { throw PolyCoreError.invalidOperation("Choose a character to put a strap on.") }
        guard let binding = data.skinBinding, let rig = skeletons[binding.skeletonID] else {
            throw PolyCoreError.invalidOperation("“\(figure.name)” follows no armature. A strap needs a character with bones.")
        }
        let world = matrix(of: wearer, asSeenBy: rig), back = world.inverse, body = try FittingBody(mesh, binding: binding, rig: rig, world: world)
        var layers = [StrapSurface.Layer]()
        for id in objectOrder {
            guard let object = objects[id], object.hair == nil, object.strap.map({ forms.contains($0.form) }) ?? true, let data = object.kind.meshData, let skin = data.skinBinding, skin.skeletonID == rig.id, let mesh = meshes[data.meshID], mesh.faceCount > 0,
                  id == wearer || object.viewportVisible else { continue }
            let place = back * matrix(of: id, asSeenBy: rig), vertices = mesh.vertices, corners = mesh.corners
            let index = Dictionary(uniqueKeysWithValues: vertices.enumerated().map { ($1.id, $0) })
            layers.append(.init(points: vertices.map { place.transformPoint(SIMD3(pgVec3d: $0.position)) },
                                faces: mesh.faces.map { face in (0..<Int(face.cornerCount)).map { index[corners[Int(face.cornerStart) + $0].vertexID]! } },
                                arm: vertices.map { skin.vertexWeights[$0.id].map { body.shares($0).arm } ?? 0 }, leg: vertices.map { skin.vertexWeights[$0.id].map { body.shares($0).leg } ?? 0 }, index: try mesh.makeSurfaceIndex(targetToSource: place.inverse).get(),
                                pulls: Dictionary(uniqueKeysWithValues: corners.compactMap { corner in skin.vertexWeights[corner.vertexID].map { (corner.id, $0) } })))
        }
        let size = simd_length(world.transformDirection(body.up))
        return StrapSurface(body: body, layers: layers, meter: size > 0 ? 1 / size : 1)
    }

    /// Puts a strap or a lacing on a figure, or changes one, in one undo step. The leather, metal and thread of other straps in the same color are shared.
    func strapCommand(_ strap: Strap, on wearer: ObjectID, replacing old: ObjectID? = nil, objectID: ObjectID = ObjectID(), name: String? = nil) throws -> (command: DocumentCommand, objectID: ObjectID, triangles: Int) {
        let surface = try strapSurface(of: wearer, over: strap.form == .strap ? [.lacing, .corset] : strap.form == .lacing ? [.corset] : []), made = try StrapMesh(strap, on: surface)
        guard let figure = objects[wearer], let binding = figure.kind.meshData?.skinBinding, let rig = skeletons[binding.skeletonID] else { throw PolyCoreError.objectNotFound(wearer) }
        let before = old.flatMap { objects[$0] }, id = old ?? objectID
        if let old, before?.strap == nil || before?.kind.meshData == nil { throw PolyCoreError.invalidOperation("“\(objects[old]?.name ?? "This object")” is not a strap with settings.") }
        let owner = before?.name ?? name ?? figure.name, hung = hookBones(made.hooks, of: before, title: owner, on: wearer, in: rig)
        var strapMesh = made
        strapMesh.hang(on: hung.indices)
        let (mesh, pulls) = try strapMesh.mesh(id: before?.kind.meshData?.meshID ?? MeshID())
        var commands = [DocumentCommand](), slots = [MaterialID]()
        let known = straps(on: wearer).flatMap { objects[$0]?.kind.meshData?.materialSlots ?? [] }.compactMap { $0.flatMap { materials[$0] } }
        for stuff in made.used {
            let look = stuff.look(strap), tint = SIMD4(look.color, 1)
            if let same = known.first(where: { $0.baseColorFactor == tint && $0.metallicFactor == look.metal && $0.roughnessFactor == look.rough }) { slots.append(same.id); continue }
            let new = MaterialResource(name: "\(figure.name) \(look.name)", baseColorFactor: tint, metallicFactor: look.metal, roughnessFactor: look.rough)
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

extension StrapMesh.Stuff {
    func look(_ strap: Strap) -> (name: String, color: SIMD3<Double>, metal: Double, rough: Double) {
        switch self {
        case .leather: ("Leather", strap.leather, 0, 0.55)
        case .edge: ("Leather Edge", strap.leather * 0.38, 0, 0.7)
        case .metal: ("Metal", strap.metal, 1, 0.3)
        case .thread: ("Thread", strap.thread, 0, 0.85)
        case .glass: ("Vial", [0.42, 0.012, 0.02], 0, 0.08)
        case .dial: ("Watch Face", [0.80, 0.74, 0.60], 0, 0.4)
        }
    }
}
