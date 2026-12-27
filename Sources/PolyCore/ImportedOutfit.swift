import Foundation
import simd

extension DocumentSnapshot {
    /// The feet of a file are often flat while the figure here stands on its block heels. What the heels did to its bones, goals and moves comes off first then, so that
    /// the new body comes to a figure on the floor. `refitWorn` lets it stand on its heels again. Shapes are left alone: the body gets its new one, and clothes are fitted later.
    mutating func takingHeelsOff(_ rigs: [ImportedRig], before: DocumentSnapshot, for file: DocumentSnapshot, pairs: [ObjectID: ObjectID]) throws -> [ImportedRig] {
        var low = before
        let ready = try rigs.map { rig in
            guard rig.verdict == .take, let wearer = before.wearer(following: rig.mine.id), rig.members.contains(wearer), let part = pairs[wearer], let next = try? file.heelHeight(of: part), next.height == 0,
                  let down = low.heelsCommand(for: [], on: wearer) else { return rig }
            do { low = try low.fitted(down) } catch PolyCoreError.objectLocked(let id) {
                // A foot that stays up while its body goes down would be torn off its heel.
                throw PolyCoreError.invalidOperation("“\(before.objects[wearer]?.name ?? "")” stands on block heels, and “\(before.objects[id]?.name ?? "")” is locked. Unlock it first, so that the new body can stand on them.")
            }
            guard let bones = low.skeletons[rig.mine.id] else { return rig }
            var ready = try ImportedRig(mine: bones, theirs: rig.theirs, members: rig.members)
            (ready.verdict, ready.isEdited) = (rig.verdict, rig.isEdited)
            skeletons[bones.id] = bones
            return ready
        }
        clips = low.clips
        for (id, object) in low.objects where object.transform != before.objects[id]?.transform { objects[id]?.transform = object.transform }
        return ready
    }

    /// Raises a new body that `takingHeelsOff` put on the floor, as high for its size as the old one stood. Every shape that is not in `worn` goes along.
    private mutating func standOnHeels(_ wearer: ObjectID, _ rig: ImportedRig, before: DocumentSnapshot, worn: [ObjectID]) throws {
        let pieces = wardrobe(on: wearer)
        var barefoot = self
        for id in garments(on: wearer) { barefoot.objects[id]?.garment = nil }
        guard let up = barefoot.heelsCommand(for: pieces, on: wearer) else { return }
        var next = try fitted(up)
        func tall(_ rig: SkeletonResource) -> Double { let all = rig.restWorldMatrices().values.map { $0.transformPoint(.zero).y }; return (all.max() ?? 0) - (all.min() ?? 0) }
        // Somebody may have chosen another height since the boots went on.
        let now = try next.heelHeight(of: wearer), wanted = min(now.most, try before.heelHeight(of: wearer).height * tall(rig.merged) / tall(rig.mine))
        if wanted.isFinite, abs(wanted - now.height) > now.height * 1e-3 { next = try next.fitted(next.heelHeightCommand(wanted, on: wearer)) }
        for id in worn { if let mesh = objects[id]?.kind.meshData?.meshID { next.meshes[mesh] = meshes[mesh] } }
        self = next
    }

    /// Fits everything that a figure wears to its new body. Clothes and hair with settings are made again from those.
    /// Pieces that were shaped by hand, and other things on the same bones, are only moved along, because their shape is somebody's work.
    mutating func refitWorn(_ rig: ImportedRig, before: DocumentSnapshot, _ figure: inout ImportReplacement.Figure) throws {
        let members = Set(rig.members), worn = objectOrder.filter { !members.contains($0) && before.objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig.mine.id }
        guard !worn.isEmpty else { return }
        // The clothes were made for the bones as they stood before, on heels or not.
        let old = before.skeletons[rig.mine.id] ?? rig.mine, wasLowered = old != rig.mine
        if wasLowered, let wearer = before.wearer(following: old.id) { try standOnHeels(wearer, rig, before: before, worn: worn) }
        let carry = try RestCarry(from: old, to: wasLowered ? skeletons[old.id] ?? rig.merged : rig.merged)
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
            let pieces = before.garments(on: wearer), same = before.garmentsAsMade(on: wearer), laces = before.straps(on: wearer), laid = laces.isEmpty ? [] : before.strapsAsMade(on: wearer)
            // Dressing lays the straps too. With no clothes to remake, lay the
            // generated straps directly and use the same protection for edited ones.
            let fitting: DocumentCommand?
            if !same.isEmpty {
                fitting = try? dressCommand(wardrobe(on: wearer), on: wearer, refit: true).command
            } else if pieces.isEmpty, !laid.isEmpty, let commands = try? layingStraps(on: wearer, after: []), !commands.isEmpty {
                fitting = .batch(commands: commands, label: "Fit Straps")
            } else {
                fitting = nil
            }
            if let fitting, let next = try? fitted(fitting) {
                let old = self
                self = next
                made.formUnion(same)
                for id in pieces where !same.contains(id) {
                    // Made anew with the others, and now back to how somebody shaped it.
                    objects[id] = old.objects[id]
                    if let mesh = old.objects[id]?.kind.meshData?.meshID { meshes[mesh] = old.meshes[mesh] }
                }
                // Straps were laid on the new body with the clothes, and must not move a second time. One that found no place there still has the mesh that it had.
                func isNew(_ id: ObjectID) -> Bool { objects[id] != nil && old.objects[id]?.kind.meshData.flatMap { old.meshes[$0.meshID] } !== objects[id]?.kind.meshData.flatMap { meshes[$0.meshID] } }
                let fresh = laces.filter(isNew)
                made.formUnion(fresh.filter(laid.contains))
                try takeBack(fresh.filter { !laid.contains($0) }, from: old, on: rig.mine.id)
            }
        }
        for id in worn {
            guard let object = objects[id] else { continue }
            if made.contains(id) { figure.refitted.append(object.name); continue }
            guard carry.isNeeded else { continue }
            try moveAlong(id, carry, old)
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
    func garmentsAsMade(on wearer: ObjectID) -> Set<ObjectID> {
        let pieces = garments(on: wearer)
        guard !pieces.isEmpty, let again = try? fitted(dressCommand(wardrobe(on: wearer), on: wearer, refit: true).command) else { return [] }
        return Set(pieces.filter { id in
            guard let mesh = objects[id]?.kind.meshData.flatMap({ meshes[$0.meshID] }), let made = again.objects[id]?.kind.meshData.flatMap({ again.meshes[$0.meshID] }) else { return false }
            return mesh.importHash == made.importHash
        })
    }

    /// The straps that still are what their settings make.
    private func strapsAsMade(on wearer: ObjectID) -> Set<ObjectID> {
        guard let commands = try? layingStraps(on: wearer, after: []), let again = try? fitted(.batch(commands: commands, label: "Lay Straps")) else { return [] }
        return Set(straps(on: wearer).filter { id in
            guard let mesh = objects[id]?.kind.meshData.flatMap({ meshes[$0.meshID] }), let made = again.objects[id]?.kind.meshData.flatMap({ again.meshes[$0.meshID] }) else { return false }
            return mesh.importHash == made.importHash
        })
    }

    /// Straps that somebody shaped get their shape back, and the bones that their hooks alone hang on rest and swing as they did.
    private mutating func takeBack(_ straps: [ObjectID], from old: DocumentSnapshot, on id: SkeletonID) throws {
        guard !straps.isEmpty, var rig = skeletons[id], let was = old.skeletons[id] else { return }
        for id in straps {
            objects[id] = old.objects[id]
            if let mesh = old.objects[id]?.kind.meshData?.meshID { meshes[mesh] = old.meshes[mesh] }
        }
        func bones(_ ids: some Sequence<ObjectID>) -> Set<Int> {
            ids.reduce(into: []) { all, one in
                guard let skin = objects[one]?.kind.meshData?.skinBinding, skin.skeletonID == id else { return }
                for pull in skin.vertexWeights.values { for share in pull.shares { all.insert(Int(share.bone)) } }
            }
        }
        let own = bones(straps).subtracting(bones(objects.keys.filter { !straps.contains($0) })).filter { was.joints.indices.contains($0) && rig.joints[$0].name.hasPrefix(Self.hookPrefix) }
        guard own.contains(where: { rig.joints[$0] != was.joints[$0] }) || rig.relations != was.relations else { return }
        for i in own { rig.joints[i] = was.joints[i] }
        let hooks = Set(own.map { was.joints[$0].id })
        try rig.setRelations(rig.relations.filter { !hooks.contains($0.jointID) } + was.relations.filter { hooks.contains($0.jointID) })
        skeletons[id] = rig
    }

    /// Takes the points of a skin to where its bones rest now.
    private mutating func moveAlong(_ id: ObjectID, _ carry: RestCarry, _ rig: SkeletonResource) throws {
        guard var data = objects[id]?.kind.meshData, let mesh = meshes[data.meshID], let binding = data.skinBinding else { return }
        let into = matrix(of: id, asSeenBy: rig), back = into.inverse, joints = rig.joints
        func moved(_ point: SIMD3<Double>, _ pull: VertexSkinInfluence) -> SIMD3<Double> {
            let place = into.transformPoint(point)
            var sum = SIMD3<Double>.zero, whole = 0.0
            for (bone, share) in pull.shares where joints.indices.contains(Int(bone)) {
                sum += carry.point(place, on: joints[Int(bone)].id) * Double(share)
                whole += Double(share)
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
        if objectsUsingMesh(data.meshID).contains(where: { objects[$0]?.kind.meshData?.skinBinding?.skeletonID != rig.id }) {
            next = next.clone(withNewID: MeshID())
            meshNames[next.meshID] = meshNames[data.meshID]
        } else if next.meshID != data.meshID { next = next.clone(withNewID: data.meshID) }
        meshes[next.meshID] = next
        data.meshID = next.meshID
        objects[id]?.kind = .mesh(data)
    }
}
