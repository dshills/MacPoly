import Foundation
import simd

extension DocumentSnapshot {
    /// Fits everything that a figure wears to its new body. Clothes and hair with settings are made again from those.
    /// Pieces that were shaped by hand, and other things on the same bones, are only moved along, because their shape is somebody's work.
    mutating func refitWorn(_ rig: ImportedRig, before: DocumentSnapshot, _ figure: inout ImportReplacement.Figure) throws {
        let members = Set(rig.members), worn = objectOrder.filter { !members.contains($0) && before.objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig.mine.id }
        guard !worn.isEmpty else { return }
        let carry = try RestCarry(from: rig.mine, to: rig.merged)
        var made = Set<ObjectID>()
        if let wearer = before.wearer(following: rig.mine.id), members.contains(wearer) {
            for id in before.hair(on: wearer) {
                // Hair is laid on clothes only where it reaches them, so it was made on a head with or without.
                for isDressed in [false, true] {
                    try Task.checkCancellation()
                    guard let old = try? before.head(of: wearer, isDressed), let new = try? head(of: wearer, isDressed),
                          let commands = try? layingHair(id, from: old, to: new, isShort: true), !commands.isEmpty, let next = try? fitted(.batch(commands: commands, label: "Fit Hair")) else { continue }
                    self = next
                    made.insert(id)
                    break
                }
            }
            let pieces = before.garments(on: wearer), same = before.garmentsAsMade(on: wearer)
            if !same.isEmpty, let next = try? fitted(dressCommand(wardrobe(on: wearer), on: wearer).command) {
                let old = self
                self = next
                made.formUnion(same)
                for id in pieces where !same.contains(id) {
                    // Made anew with the others, and now back to how somebody shaped it.
                    objects[id] = old.objects[id]
                    if let mesh = old.objects[id]?.kind.meshData?.meshID { meshes[mesh] = old.meshes[mesh] }
                }
            }
        }
        for id in worn {
            guard let object = objects[id] else { continue }
            if made.contains(id) { figure.refitted.append(object.name); continue }
            guard carry.isNeeded else { continue }
            try moveAlong(id, carry, rig)
            figure.movedAlong.append(object.name)
        }
    }

    private func fitted(_ command: DocumentCommand) throws -> DocumentSnapshot {
        var next = try DocumentReducer.apply(command: command, to: self, selection: .init()).get().snapshot
        next.revision = revision
        return next
    }

    private func head(of wearer: ObjectID, _ isDressed: Bool) throws -> HairHead { isDressed ? try dressedHead(of: wearer) : try hairHead(of: wearer) }

    /// The clothes that still are what their settings make.
    private func garmentsAsMade(on wearer: ObjectID) -> Set<ObjectID> {
        let pieces = garments(on: wearer)
        guard !pieces.isEmpty, let again = try? fitted(dressCommand(wardrobe(on: wearer), on: wearer).command) else { return [] }
        return Set(pieces.filter { id in
            guard let mesh = objects[id]?.kind.meshData.flatMap({ meshes[$0.meshID] }), let made = again.objects[id]?.kind.meshData.flatMap({ again.meshes[$0.meshID] }) else { return false }
            return mesh.importHash == made.importHash
        })
    }

    /// Takes the points of a skin to where its bones rest now.
    private mutating func moveAlong(_ id: ObjectID, _ carry: RestCarry, _ rig: ImportedRig) throws {
        guard var data = objects[id]?.kind.meshData, let mesh = meshes[data.meshID], let binding = data.skinBinding else { return }
        let into = matrix(of: id, asSeenBy: rig.mine), back = into.inverse, joints = rig.mine.joints
        func moved(_ point: SIMD3<Double>, _ pull: VertexSkinInfluence) -> SIMD3<Double> {
            let place = into.transformPoint(point)
            var sum = SIMD3<Double>.zero, whole = 0.0
            for k in 0..<4 where pull.weights[k] > 0 && joints.indices.contains(Int(pull.jointIndices[k])) {
                sum += carry.point(place, on: joints[Int(pull.jointIndices[k])].id) * Double(pull.weights[k])
                whole += Double(pull.weights[k])
            }
            return whole > 0 ? back.transformPoint(sum / whole) : point
        }
        let old = Dictionary(mesh.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) }) { a, _ in a }
        var next = try mesh.rebuildingWithPositions(mesh.vertices.map { vertex in
            let point = SIMD3<Double>(pgVec3d: vertex.position)
            return binding.vertexWeights[vertex.id].map { moved(point, $0) } ?? point
        }).get()
        for i in data.shapeKeys.indices {
            for (vertex, way) in data.shapeKeys[i].vertexDeltas {
                guard let point = old[vertex], let pull = binding.vertexWeights[vertex] else { continue }
                data.shapeKeys[i].vertexDeltas[vertex] = moved(point + way, pull) - moved(point, pull)
            }
        }
        if objectsUsingMesh(data.meshID).contains(where: { objects[$0]?.kind.meshData?.skinBinding?.skeletonID != rig.mine.id }) {
            next = next.clone(withNewID: MeshID())
            meshNames[next.meshID] = meshNames[data.meshID]
        } else if next.meshID != data.meshID { next = next.clone(withNewID: data.meshID) }
        meshes[next.meshID] = next
        data.meshID = next.meshID
        objects[id]?.kind = .mesh(data)
    }
}
