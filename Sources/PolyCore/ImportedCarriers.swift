import Foundation
import simd

// Figures from a file take their skeleton along.
//
// A file says where the bones are and where the mesh is, but nothing in it ties the two together. Without a carrier the
// skeleton stays behind when the figure is moved, and every bent limb tears between the old place and the new one.
// Our own characters get their carrier when they are made. Those from files get it here.
public extension DocumentSnapshot {
    /// The same scene, where the mesh of every figure without a carrier takes the skeleton along. Nothing moves and nothing looks different.
    ///
    /// The other meshes on the same bones, such as a jacket or a head, hang below that mesh from now on, as our own clothes do.
    /// A figure is left as it is where that could change something: when keys, constraints or a lock hold one of its meshes,
    /// or when several meshes do not clearly belong together.
    /// - Parameters:
    ///   - fromFile: The whole scene comes from one file, so meshes that share a skeleton are one figure.
    ///   - known: Armatures that stay as they are.
    func carryingFigures(fromFile: Bool = false, except known: Set<SkeletonID> = []) -> DocumentSnapshot {
        guard !isReadOnly, skeletons.values.contains(where: { $0.carrier == nil && !known.contains($0.id) }) else { return self }
        var result = self, wearers = [SkeletonID: [ObjectID]]()
        for id in objectOrder {
            guard let binding = objects[id]?.kind.meshData?.skinBinding, !binding.vertexWeights.isEmpty else { continue }
            wearers[binding.skeletonID, default: []].append(id)
        }
        for rig in skeletons.values.filter({ $0.carrier == nil && !known.contains($0.id) }).sorted(by: { $0.id < $1.id }) {
            guard let skins = wearers[rig.id], let next = try? result.carrying(rig, by: skins, fromFile: fromFile) else { continue }
            result = next
        }
        return result
    }

    private func carrying(_ rig: SkeletonResource, by skins: [ObjectID], fromFile: Bool) throws -> DocumentSnapshot? {
        func above(_ id: ObjectID) -> [ObjectID] {
            var found = [ObjectID](), next = objects[id]?.parentID
            while let up = next, objects[up] != nil, found.count < 256 { found.append(up); next = objects[up]?.parentID }
            return found
        }
        let parents = Dictionary(uniqueKeysWithValues: skins.map { ($0, above($0)) })
        // Something else decides where these are.
        guard !Set(skins + parents.values.joined()).contains(where: { objects[$0]?.constraints.isEmpty == false || isPlacedByAnimation($0) || meshMotions[$0] != nil }),
              !skins.contains(where: { effectiveLocked(objectID: $0) }) else { return nil }
        func bones(_ id: ObjectID) -> Int {
            var found = Set<UInt16>()
            for pull in objects[id]?.kind.meshData?.skinBinding?.vertexWeights.values ?? [UInt64: VertexSkinInfluence]().values { for k in 0..<4 where pull.weights[k] > 0 { found.insert(pull.jointIndices[k]) } }
            return found.count
        }
        // The body bends with the most bones.
        let ranks = Dictionary(uniqueKeysWithValues: skins.map { ($0, bones($0)) })
        guard var main = skins.enumerated().max(by: { (ranks[$0.element]!, -$0.offset) < (ranks[$1.element]!, -$1.offset) })?.element else { return nil }
        main = parents[main]!.last(where: skins.contains) ?? main
        let others = skins.filter { $0 != main && !parents[$0]!.contains(main) }
        if !others.isEmpty, !fromFile {
            // Two copies of one mesh are two figures, even on one skeleton.
            let meshes = skins.compactMap { objects[$0]?.kind.meshData?.meshID }
            guard Set(meshes).count == meshes.count else { return nil }
            let all = [main] + others, files = Set(all.map { objects[$0]?.importSource?.file }), group = Set(all.map { objects[$0]?.parentID }), homes = Set(all.map { objects[$0]?.collectionID })
            guard files.count == 1 && files.first! != nil || group.count == 1 && group.first! != nil || homes.count == 1 && homes.first! != rootCollectionID else { return nil }
        }
        // What a bone follows cannot follow the bone.
        let followed = Set(rig.relations.compactMap(\.kind.objectID))
        guard !followed.contains(where: { id in skins.contains(id) || above(id).contains(where: skins.contains) }) else { return nil }

        var result = self
        let world = worldMatrix(objectID: main)
        for id in others {
            guard var object = result.objects[id] else { continue }
            let old = object.transform, own = worldMatrix(objectID: id)
            try object.rebase(to: own == world ? .identity : Transform.reparent(worldMatrix: own, newParentWorld: world))
            object.parentID = main
            object.childOrder = (result.objects.values.filter { $0.parentID == main }.map(\.childOrder).max() ?? -1) + 1
            // A newer version of the file is compared with the place that it had.
            let place = object.transform
            if object.importSource?.transform == old { object.importSource?.transform = place }
            result.objects[id] = object
        }
        result.skeletons[rig.id]?.carrier = RigCarrier(objectID: main, inverse: try ChildOfInverse(targetWorld: world))
        if !others.isEmpty { try result.validateBoneAttachments() }
        return result
    }
}

// MARK: - Linked figures

extension LibraryLink {
    private static func none() throws -> String { try LibraryCoding.digest(LibraryCoding.data(RigCarrier?.none)) }

    /// Armatures that this link brought in when figures did not carry them yet. Their library is compared as it is.
    /// The project repairs its own copy when it is opened, which may stand elsewhere by now.
    func figuresWithoutCarrier() throws -> Set<SkeletonID> {
        let none = try Self.none()
        return Set(records.filter { $0.kind == .rig && $0.fields["carrier"] == none }.map { SkeletonID($0.remoteID) })
    }

    /// The baselines, as they would be if the figures had carried their armatures from the start.
    ///
    /// Such a figure is repaired on both sides, here and in its library, each where it stands. Neither is a change that
    /// somebody made, so what is here stays. Where the parts of a figure were moved apart by hand, the usual question comes.
    func recordsKnowingCarriers(of source: DocumentSnapshot, in destination: DocumentSnapshot, through ns: LibraryNamespace) throws -> [LibraryRecord] {
        let old = try figuresWithoutCarrier().filter { source.skeletons[$0]?.carrier != nil && destination.skeletons[ns.map($0)] != nil }
        guard !old.isEmpty else { return records }
        func digest<T: Encodable>(_ value: T) throws -> String { try LibraryCoding.digest(LibraryCoding.data(value)) }
        func isNear(_ a: Transform, _ b: Transform) -> Bool {
            let a = a.matrix, b = b.matrix
            return (0..<4).allSatisfy { simd_reduce_max(simd_abs(a[$0] - b[$0])) <= 1e-6 * max(1, simd_reduce_max(simd_abs(b[$0]))) }
        }
        return try records.map { record in
            var fields = record.fields
            if record.kind == .rig, old.contains(SkeletonID(record.remoteID)), let rig = source.skeletons[SkeletonID(record.remoteID)] {
                fields["carrier"] = try digest(ns.remap(rig).carrier)
            } else if record.kind == .object, let there = source.objects[ObjectID(record.remoteID)], let here = destination.objects[ObjectID(record.localID)],
                      let rig = there.kind.meshData?.skinBinding?.skeletonID, old.contains(rig),
                      let main = source.skeletons[rig]?.carrier?.objectID, there.parentID == main {
                let next = try ns.remap(there), parent = try digest(next.parentID)
                guard fields["parent"] != parent else { return record }
                let isRepaired = here.parentID == next.parentID
                if !isRepaired || isNear(here.transform, next.transform) {
                    fields["translation"] = try digest(next.transform.translation)
                    fields["rotation"] = try digest(next.transform.rotation)
                    fields["scale"] = try digest(next.transform.scale)
                    var note = here.importSource
                    if let place = next.importSource?.transform { note?.transform = place }
                    if fields["imported file"] != nil, !isRepaired || note == next.importSource { fields["imported file"] = try next.importSource.map(digest) }
                }
                fields["parent"] = parent
                fields["order"] = try digest(next.childOrder)
            }
            return LibraryRecord(remoteID: record.remoteID, kind: record.kind, localID: record.localID, fields: fields)
        }
    }
}
