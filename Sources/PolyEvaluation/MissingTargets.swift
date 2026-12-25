import Foundation
import PolyCore
import simd

/// Links to objects that were deleted. Such a link has no effect and is reported on the object
/// that holds it, so that it never takes the rest of the scene out of the picture.
enum MissingTargets {
    static let code = "EVAL_MISSING_DEPENDENCY"
    static let choiceCode = "EVAL_CHOOSE_TARGET"

    static func note(_ message: String, on entity: some EntityID, advice: String) -> DiagnosticItem {
        DiagnosticItem(code: code, severity: .warning, message: message, targetEntity: entity.uuidString, suggestedAction: advice)
    }

    static func parent(of object: SceneObject) -> DiagnosticItem {
        note("‘\(object.name)’ stands on its own, because its parent was deleted.", on: object.id,
             advice: "Choose another parent, or clear the parent.")
    }

    static func constraint(_ constraint: ObjectConstraint, on object: SceneObject, problem: String) -> DiagnosticItem {
        note("‘\(constraint.shownName)’ on ‘\(object.name)’ has no effect, because \(problem).", on: object.id,
             advice: "Choose another object for ‘\(constraint.shownName)’, or remove it.")
    }

    static func choice(_ constraint: ObjectConstraint, on object: SceneObject) -> DiagnosticItem {
        DiagnosticItem(code: choiceCode, severity: .info, message: "Choose the object to follow for ‘\(constraint.shownName)’ on ‘\(object.name)’.",
                       targetEntity: object.id.uuidString)
    }
}

public extension ObjectConstraint {
    /// True until someone chooses the object to follow. The constraint waits without any effect.
    var awaitsTarget: Bool {
        guard targetBone == nil else { return false }
        switch kind {
        case .trackTo(nil, _, _), .copyLocation(nil, _, _, _, _), .copyRotation(nil, _, _, _), .copyScale(nil, _, _, _): return true
        case .rule(let rule): return rule.waits
        default: return false
        }
    }
}

extension ObjectConstraint {
    /// What to say when the object is gone, or nil. An object of the wrong kind stays an error.
    func missingTarget(in snapshot: DocumentSnapshot, hasBone: (BoneLink) -> Bool) -> String? {
        func check(_ id: ObjectID?) -> String? {
            guard let id else { return nil }
            return snapshot.objects[id] == nil ? "the object it follows was deleted" : nil
        }
        if case .rule(.mix(let members)) = kind {
            // Parts that are gone are left out. See `withoutMissingMembers`.
            return !members.isEmpty && withoutMissingMembers(in: snapshot, hasBone: hasBone) == nil ? "everything it follows was deleted" : nil
        }
        if let bone {
            guard snapshot.skeletons[bone.skeletonID] != nil, check(bone.characterID) == nil else { return "the object it follows was deleted" }
            return hasBone(bone) ? nil : "the bone it follows was deleted"
        }
        switch kind {
        case .trackTo(let id, _, _), .copyLocation(let id, _, _, _, _), .copyRotation(let id, _, _, _), .copyScale(let id, _, _, _):
            return check(id)
        case .childOf(let id, _), .followCurve(let id, _, _, _):
            return check(id)
        case .orbitAround(let id, _, _, _, _):
            // Without an object it circles the middle of the world.
            return check(id)
        case .rule(let rule):
            return check(rule.target)
        case .followPath, .limitLocation, .limitRotation, .attachToBone:
            return nil
        }
    }
}

extension ObjectConstraint {
    func withoutMissingMembers(in snapshot: DocumentSnapshot, hasBone: (BoneLink) -> Bool) -> ObjectConstraint? {
        keepingMembers { member in
            if let bone = member.bone { return snapshot.skeletons[bone.skeletonID] != nil && hasBone(bone) && bone.characterID.map { snapshot.objects[$0] != nil } ?? true }
            return member.objectID.map { snapshot.objects[$0] != nil } ?? false
        }
    }
}

extension ModifierSpec {
    /// Whether the modifier cannot work, because an object it uses or that marks its area is gone.
    func isMissingTarget(in snapshot: DocumentSnapshot) -> Bool {
        enabled && isUseless { snapshot.objects[$0] == nil }
    }

    func missingTargetNote(on object: SceneObject, in snapshot: DocumentSnapshot) -> DiagnosticItem? {
        guard enabled, targetObjectIDs.contains(where: { snapshot.objects[$0] == nil }) else { return nil }
        let what: String
        if !isMissingTarget(in: snapshot) {
            what = "spreads from the middle of the object, because the object at its center was deleted."
        } else if kind.targetObjectIDs.contains(where: { snapshot.objects[$0] == nil }) {
            what = "has no effect, because the object it uses was deleted."
        } else {
            what = "has no effect, because the object that marks its area was deleted."
        }
        return MissingTargets.note("‘\(name)’ on ‘\(object.name)’ \(what)", on: id, advice: "Choose another object for ‘\(name)’, or remove it.")
    }
}

extension MeshObjectData {
    /// The stack without the modifiers whose object was deleted.
    func skippingMissingTargets(in snapshot: DocumentSnapshot) -> MeshObjectData {
        guard modifiers.contains(where: { $0.isMissingTarget(in: snapshot) }) else { return self }
        var result = self
        result.modifiers.removeAll { $0.isMissingTarget(in: snapshot) }
        return result
    }

    func missingTargetNotes(on object: SceneObject, in snapshot: DocumentSnapshot) -> [DiagnosticItem] {
        modifiers.compactMap { $0.missingTargetNote(on: object, in: snapshot) }
    }
}

extension GeometryNodeGraph {
    func readsMissingSource(in snapshot: DocumentSnapshot) -> Bool {
        references.contains { reference in
            switch reference.source {
            case .geometry(let id), .curve(let id): snapshot.objects[id] == nil
            case .collection(let id): snapshot.collections[id] == nil
            }
        }
    }

    /// Whether a node still waits for its object, as after that object was deleted. A curve node without one reads its own object.
    var awaitsSource: Bool {
        unfolded().nodes.contains { node in
            guard !node.muted else { return false }
            if node.kind == .objectInfo, node.setting("object").stringValue.flatMap(ObjectID.init(uuidString:)) == nil { return true }
            return (node.fields.map { $0.nodes + $0.groups.flatMap(\.nodes) } ?? []).contains { $0.op.looksUpObject && $0.key == nil }
        }
    }
}

extension SkeletonResource {
    /// The rig without goals and bone constraints whose object is gone, and what to say about them.
    func skippingMissingTargets(objects: [ObjectID: simd_double4x4]) -> (rig: SkeletonResource, notes: [DiagnosticItem]) {
        func isMissing(_ relation: BoneRelation) -> Bool {
            guard relation.isActive, let id = relation.kind.objectID else { return false }
            return objects[id] == nil
        }
        func isMissing(_ goal: IKConstraint) -> Bool {
            goal.weight != 0 && goal.targetObjectID.map { objects[$0] == nil } == true
        }
        func note(_ item: String, _ rest: String) -> DiagnosticItem {
            MissingTargets.note("‘\(item)’ on ‘\(name)’ \(rest)", on: id, advice: "Choose another object for ‘\(item)’, or remove it.")
        }
        var notes = ikConstraints.filter { isMissing($0) }.map { note($0.name, "has no effect, because the object it reaches for was deleted.") }
        notes += ikConstraints.filter { goal in
            goal.weight != 0 && !isMissing(goal) && goal.poleObjectID.map { objects[$0] == nil } == true
        }.map { note($0.name, "bends toward its fixed point, because the object for the elbow or knee was deleted.") }
        notes += relations.filter { isMissing($0) }.map { note($0.shownName, "has no effect, because the object it follows was deleted.") }
        guard !notes.isEmpty else { return (self, []) }
        var rig = self
        rig.ikConstraints.removeAll { isMissing($0) }
        rig.rigAuthoring?.relations = relations.filter { !isMissing($0) }
        return (rig, notes)
    }
}

public extension RenderPacket {
    /// Constraints that wait for an object to follow. The inspector invites to choose one, so they are no problem to list.
    static var targetChoiceCode: String { MissingTargets.choiceCode }

    /// Links to deleted objects that had no effect. The picture was made without them, so say so wherever it is delivered.
    var missingTargetWarnings: [DiagnosticItem] {
        diagnostics.filter { $0.code == MissingTargets.code && $0.severity == .warning }
    }
}
