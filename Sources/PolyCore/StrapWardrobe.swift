import Foundation

public extension DocumentSnapshot {
    /// The straps of a ready set that the figure wears. They are known by the names that the set gave them.
    func straps(of set: StrapSet, on wearer: ObjectID) -> [ObjectID] {
        let names = set.pieces.map { " \($0.name)" }
        return straps(on: wearer).filter { id in
            guard let name = objects[id]?.name else { return false }
            // A second set of the same kind has a number at the end.
            let plain = name.replacingOccurrences(of: #" \d+$"#, with: "", options: .regularExpression)
            return names.contains { name.hasSuffix($0) || plain.hasSuffix($0) }
        }
    }

    /// Takes straps off. The bones at their hooks stay, because other meshes count on the order of bones, but nothing turns them any more.
    func strapRemovalCommand(_ gone: [ObjectID]) -> DocumentCommand {
        var commands = [DocumentCommand.deleteObjects(objectIDs: gone, keepChildren: true)]
        func hooks(_ ids: [ObjectID], in rig: SkeletonResource) -> Set<JointID> {
            ids.reduce(into: []) { all, id in
                guard let skin = objects[id]?.kind.meshData?.skinBinding, skin.skeletonID == rig.id else { return }
                for pull in skin.vertexWeights.values { for k in 0..<4 where pull.weights[k] > 0 && rig.joints.indices.contains(Int(pull.jointIndices[k])) { all.insert(rig.joints[Int(pull.jointIndices[k])].id) } }
            }
        }
        for id in Set(gone.compactMap { objects[$0]?.kind.meshData?.skinBinding?.skeletonID }) {
            guard var rig = skeletons[id], !rig.relations.isEmpty else { continue }
            let named = Set(rig.joints.filter { $0.name.hasPrefix(Self.hookPrefix) }.map(\.id)), idle = hooks(gone, in: rig).intersection(named).subtracting(hooks(objects.keys.filter { !gone.contains($0) }, in: rig))
            let left = rig.relations.filter { !idle.contains($0.jointID) }
            if left.count < rig.relations.count, (try? rig.setRelations(left)) != nil { commands.append(.updateSkeleton(skeleton: rig)) }
        }
        return .batch(commands: commands, label: gone.count == 1 ? "Remove Strap" : "Remove Straps")
    }

    /// Changes one strap. Straps that lie on a corset are laid again when the corset changes.
    func strapEditCommand(_ strap: Strap, of id: ObjectID) throws -> DocumentCommand {
        guard let wearer = wearer(ofStrap: id) else { throw PolyCoreError.invalidOperation("Choose a strap that somebody wears.") }
        let made = try strapCommand(strap, on: wearer, replacing: id).command
        guard strap.form == .corset else { return made }
        return .batch(commands: [made] + (try layingStraps(on: wearer, after: [made])), label: made.undoLabel)
    }
}
