import Foundation
import simd

public extension DocumentSnapshot {
    /// The clothes that follow the same armature as this figure, from the innermost to the outermost.
    func garments(on id: ObjectID) -> [ObjectID] {
        guard let rig = objects[id]?.kind.meshData?.skinBinding?.skeletonID else { return [] }
        return objectOrder.filter { objects[$0]?.garment != nil && objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig }
            .sorted { objects[$0]!.garment!.kind.layer < objects[$1]!.garment!.kind.layer }
    }

    /// The figure that wears this piece.
    func wearer(ofGarment id: ObjectID) -> ObjectID? {
        guard objects[id]?.garment != nil, let rig = objects[id]?.kind.meshData?.skinBinding?.skeletonID else { return nil }
        return wearer(following: rig)
    }

    /// Dresses a figure in exactly these pieces, in one undo step. A piece of a kind that it wears already takes the place of the old one,
    /// everything else comes off. The body under the clothes is left out, and comes back when they do.
    func dressCommand(_ pieces: [Garment], on wearer: ObjectID, label: String? = nil) throws -> (command: DocumentCommand, pieces: [(kind: Garment.Kind, id: ObjectID, triangles: Int)]) {
        guard let figure = objects[wearer], let data = figure.kind.meshData, let body = meshes[data.meshID] else { throw PolyCoreError.invalidOperation("Choose a character to dress.") }
        guard let binding = data.skinBinding, let rig = skeletons[binding.skeletonID] else {
            throw PolyCoreError.invalidOperation("“\(figure.name)” follows no armature. Clothes need a character with bones.")
        }
        guard Set(pieces.map(\.kind)).count == pieces.count else { throw PolyCoreError.invalidOperation("Choose each piece of clothing once.") }
        let world = matrix(of: wearer, asSeenBy: rig), locks = hair(on: wearer), hasHat = pieces.contains { $0.kind == .hat }
        // Hair as it lies in the space of the figure.
        let strands = !hasHat ? [] : locks.map { id -> [(id: UInt64, place: SIMD3<Double>)] in
            let into = world.inverse * matrix(of: id, asSeenBy: rig)
            return (objects[id]?.kind.meshData).flatMap { meshes[$0.meshID] }?.vertices.map { ($0.id, into.transformPoint(SIMD3(pgVec3d: $0.position))) } ?? []
        }
        let form = try FittingBody(body, binding: binding, rig: rig, world: world, skull: hasHat ? hairHead(of: wearer) : nil, hair: strands.flatMap { $0.map(\.place) })
        let old = Dictionary(garments(on: wearer).map { (objects[$0]!.garment!.kind, $0) }) { a, _ in a }
        var commands = [DocumentCommand](), result = [(kind: Garment.Kind, id: ObjectID, triangles: Int)](), worn = [FittedGarment]()
        let gone = garments(on: wearer).filter { id in !pieces.contains { old[$0.kind] == id } }
        if !gone.isEmpty { commands.append(.deleteObjects(objectIDs: gone, keepChildren: true)) }
        var names = Set(objects.values.filter { !gone.contains($0.id) }.map { $0.name.lowercased() })
        let pieces = pieces.sorted { $0.kind.layer < $1.kind.layer }
        for piece in pieces { worn.append(try piece.fitted(to: form, over: worn)) }
        let under = CoveredBody(form, slots: body.faces.map(\.materialSlot), pieces: pieces)
        for (order, piece) in pieces.enumerated() {
            let before = old[piece.kind].flatMap { objects[$0] }, id = before?.id ?? ObjectID(), title = "\(figure.name) \(piece.kind.title)"
            var fit = worn[order]
            fit.end(under: Array(pieces[(order + 1)...]), on: form, depth: form.height * (piece.kind == .shirt ? 0.005 : 0.010))
            // Skin that ends under the cloth keeps the materials of the body.
            let skin = under.skin[order], colors = Set(skin?.slots ?? []).sorted()
            if let skin {
                let base = fit.points.count
                fit.points += skin.points
                fit.pulls += skin.pulls
                fit.faces += skin.faces.map { $0.map { $0 + base } }
                fit.slots += skin.slots.map { UInt32(2 + colors.firstIndex(of: $0)!) }
            }
            fit.splitBentFaces()
            let mesh = try fit.mesh(id: before?.kind.meshData?.meshID ?? MeshID(), smooth: body.faceCount > 4000)
            var slots = before?.kind.meshData?.materialSlots ?? []
            for (i, color) in [piece.color, piece.trim].enumerated() {
                let tint = SIMD4(color.x, color.y, color.z, 1)
                if slots.indices.contains(i), var known = slots[i].flatMap({ materials[$0] }) {
                    guard known.baseColorFactor != tint else { continue }
                    known.baseColorFactor = tint
                    commands.append(.updateMaterial(material: known))
                } else {
                    let new = MaterialResource(name: i == 0 ? title : "\(title) Trim", baseColorFactor: tint, metallicFactor: 0, roughnessFactor: 0.85)
                    commands.append(.createMaterial(material: new))
                    if slots.indices.contains(i) { slots[i] = new.id } else { slots.append(new.id) }
                }
            }
            slots = slots.prefix(2) + colors.map { data.materialSlots.indices.contains(Int($0)) ? data.materialSlots[Int($0)] : nil }
            if before != nil {
                commands.append(.replaceMesh(meshID: mesh.meshID, newMesh: mesh, label: "Fit Clothes"))
                if slots != before?.kind.meshData?.materialSlots { for (i, slot) in slots.enumerated() { commands.append(.assignMaterial(objectID: id, slotIndex: i, materialID: slot)) } }
            } else {
                let name = names.contains(title.lowercased()) ? (2...).lazy.map { "\(title) \($0)" }.first { !names.contains($0.lowercased()) } ?? title : title
                names.insert(name.lowercased())
                // It hangs from the figure, so that it goes along when the figure is moved, copied or deleted.
                commands.append(.addObject(object: SceneObject(id: id, name: name, collectionID: figure.collectionID, parentID: wearer, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: slots))), mesh: mesh, meshName: name))
            }
            let pulls = Dictionary(uniqueKeysWithValues: zip(mesh.vertices.map(\.id), fit.pulls))
            commands += [.bindMeshToSkeleton(objectID: id, binding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: pulls, useDualQuaternion: binding.useDualQuaternion)), .setGarment(objectID: id, piece)]
            result.append((piece.kind, id, fit.faces.reduce(0) { $0 + $1.count - 2 }))
        }
        commands += hiding(under.points, on: wearer, data)
        // Hair inside a hat is left out as well.
        let line = hasHat ? form.skull.map(HatLine.init) : nil
        for (i, id) in locks.enumerated() {
            guard let data = objects[id]?.kind.meshData else { continue }
            var inside = Set(line.map { line in strands[i].filter { line.height($0.place) > form.height * 0.012 }.map(\.id) } ?? [])
            if let line, let hat = worn.last, let mesh = meshes[data.meshID] { inside.formUnion(line.looseEnds(strands[i], of: mesh, hidden: inside, below: hat)) }
            commands += hiding(inside, on: id, data)
        }
        return (.batch(commands: commands, label: label ?? (pieces.isEmpty ? "Take Off Clothes" : "Dress \(figure.name)")), result)
    }

    /// Leaves out the points that clothes cover, with a group and a Hide Part modifier of their own.
    private func hiding(_ points: Set<UInt64>, on id: ObjectID, _ data: MeshObjectData) -> [DocumentCommand] {
        let known = data.coveredBy, title = MeshObjectData.coveredTitle
        var groups = data.vertexGroups, group = VertexGroup(name: title)
        if let known, case .group(let at)? = known.reach?.source, let old = groups.first(where: { $0.id == at }) { group = old }
        group.weights = VertexWeights(Dictionary(uniqueKeysWithValues: points.map { ($0, Float(1)) }))
        groups.removeAll { $0.id == group.id }
        guard !points.isEmpty else {
            return known.map { [.removeModifier(objectID: id, modifierID: $0.id), .setVertexGroups(objectID: id, groups: groups)] } ?? []
        }
        let set = DocumentCommand.setVertexGroups(objectID: id, groups: groups + [group])
        return known != nil ? [set] : [set, .addModifier(objectID: id, modifier: ModifierSpec(name: title, kind: .shape(.hide), reach: .init(.group(group.id))), index: 0)]
    }
}
