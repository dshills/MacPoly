import Foundation
import PolyCore

/// What a character holds belongs to its file: a sword in the hand, a hat on the head.
extension DocumentSnapshot {
    /// The bones that hold an object, now or at some time in an animation.
    private func holders(of object: SceneObject) -> [BoneLink] {
        object.constraints.filter { constraint in
            constraint.enabled && (constraint.influence > 0 || propertyAnimation?.curves.contains { $0.target.channel == .constraintInfluence && $0.target.element == constraint.id } == true)
        }.compactMap(\.kind.attachment?.bone)
    }

    /// The selected objects. When the selection expands, their children and everything that their bones hold come along.
    func exportScope(_ selected: Set<ObjectID>, expands: Bool = true) -> Set<ObjectID> {
        var scope = selected.filter { objects[$0] != nil }
        guard expands else { return scope }
        var waiting = Array(scope)
        let held = objects.values.filter(\.isAttachedToBone).map { ($0.id, Set(holders(of: $0).map(\.skeletonID))) }
        while let id = waiting.popLast() {
            var more = descendantObjectIDs(of: id)
            if let rig = objects[id]?.kind.meshData?.skinBinding?.skeletonID { more += held.filter { $0.1.contains(rig) }.map(\.0) }
            for next in more where scope.insert(next).inserted { waiting.append(next) }
        }
        return scope
    }

    /// The visible objects that the characters of a selection hold, apart from what is selected already.
    func heldBy(_ selected: Set<ObjectID>) -> [ObjectID] {
        guard usesBoneAttachments else { return [] }
        let own = selected.reduce(into: selected) { $0.formUnion(descendantObjectIDs(of: $1)) }, scope = exportScope(selected)
        return objectOrder.filter { scope.contains($0) && !own.contains($0) && objects[$0]?.isAttachedToBone == true && effectiveRenderVisible(objectID: $0) }
    }

    /// Objects in the file whose character is not in it.
    func heldElsewhere(_ scope: Set<ObjectID>) -> [(object: ObjectID, character: ObjectID)] {
        let inside = Set(scope.compactMap { objects[$0]?.kind.meshData?.skinBinding?.skeletonID })
        return objectOrder.filter(scope.contains).compactMap { id in
            guard let object = objects[id], object.isAttachedToBone else { return nil }
            let bones = holders(of: object)
            guard !bones.contains(where: { inside.contains($0.skeletonID) }), let bone = bones.first, let character = bone.characterID ?? character(of: bone.skeletonID) else { return nil }
            return (id, character)
        }
    }

    /// What to do when an object cannot be written without the character that holds it.
    func heldElsewhereAdvice(_ scope: Set<ObjectID>) -> String? {
        let found = heldElsewhere(scope)
        guard let first = found.first else { return nil }
        let names = found.map { "“\(objects[$0.object]?.name ?? "")”" }.joined(separator: ", "), hero = "“\(objects[first.character]?.name ?? "")”"
        return "\(names) \(found.count == 1 ? "moves" : "move") with a bone of \(hero), which is not in this file. Export \(hero), and what it holds comes along. For a file without \(hero), detach \(names) first, or export a single pose."
    }

    /// The object on its own, for a file without the character that holds it: off the bone, upright, at the origin.
    public func asProp(_ id: ObjectID) -> DocumentSnapshot {
        guard var object = objects[id], object.isAttachedToBone else { return self }
        var result = self
        let gone = Set(object.constraints.filter { $0.kind.attachment != nil }.map(\.id))
        object.constraints.removeAll { gone.contains($0.id) }
        object.transform.translation = .zero
        object.transform.rotation = .identity
        result.objects[id] = object
        result.propertyAnimation?.curves.removeAll { $0.target.owner == id.rawValue && $0.target.element.map(gone.contains) == true }
        result.propertyAnimation?.drivers.removeAll { $0.target.owner == id.rawValue && $0.target.element.map(gone.contains) == true }
        return result
    }

    /// The character that holds this object, by name, when an export of the object alone would leave it out.
    public func holderName(of id: ObjectID) -> String? { heldElsewhere(exportScope([id])).first { $0.object == id }.flatMap { objects[$0.character]?.name } }
}

extension ExchangeConversionReport {
    /// Says what came along in the hands of a character, or what stays behind and how to include it.
    public func notingHeldObjects(in snapshot: DocumentSnapshot, selection: Set<ObjectID>?, expands: Bool = true) -> Self {
        guard let selection, !isBlocked else { return self }
        let names = snapshot.heldBy(selection).compactMap { snapshot.objects[$0].map { "“\($0.name)”" } }
        guard !names.isEmpty else { return self }
        let list = names.joined(separator: ", "), one = names.count == 1
        let note = expands ? "\(list) \(one ? "comes" : "come") along, because a character in this file holds \(one ? "it" : "them"). Hide what should stay out."
            : "\(list) \(one ? "is" : "are") held by a character in this file, but not included. Select \(one ? "it" : "them") as well."
        guard !informationalNotes.contains(note) else { return self }
        var result = self
        result.informationalNotes.append(note)
        return result
    }
}

// MARK: Character delivery

public extension DocumentSnapshot {
    /// Select any skinned part, including a skirt or a lock of hair. Collect
    /// the whole rig, its children and bone attachments, leaving other rigs out.
    func characterGLBSelection(_ selected: ObjectID) throws -> Set<ObjectID> {
        guard let rig = objects[selected]?.kind.meshData?.skinBinding?.skeletonID,
              skeletons[rig] != nil else {
            throw PolyCoreError.invalidOperation("Select a character’s body or a part bound to its skeleton.")
        }
        let parts = Set(objects.values.filter { $0.kind.meshData?.skinBinding?.skeletonID == rig }.map(\.id))
        let scope = exportScope(parts)
        for id in scope {
            if let other = objects[id]?.kind.meshData?.skinBinding?.skeletonID, other != rig {
                throw PolyCoreError.invalidOperation("The character has a second rig in its hierarchy. Use Export GLB to review the selection.")
            }
        }
        return scope
    }
}
