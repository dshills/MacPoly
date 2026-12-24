import PolyCore
import PolyEvaluation

/// What the inspector offers for constraints that follow another object.
enum FollowTarget {
    /// Aims at the first other object. In a scene without one, the constraint waits until an object is chosen.
    static func trackTo(for id: ObjectID, in snapshot: DocumentSnapshot) -> ObjectConstraint {
        let target = snapshot.objectOrder.first { $0 != id && snapshot.objects[$0] != nil }
        return ObjectConstraint(kind: .trackTo(targetObjectID: target, trackAxis: .negZ, upAxis: .y))
    }

    static func invitation(_ constraint: ObjectConstraint) -> String? {
        constraint.awaitsTarget ? "Choose the object to follow." : nil
    }

    /// What is wrong with a constraint whose object is gone. It has no effect until someone picks another one or removes it.
    static func problem(_ constraint: ObjectConstraint, in snapshot: DocumentSnapshot) -> String? {
        if let bone = constraint.bone {
            let way = constraint.kind.attachment == nil ? "Choose another target, or remove this." : "Attach it to another bone, or remove this."
            if snapshot.skeletons[bone.skeletonID] == nil || bone.characterID.map({ snapshot.objects[$0] == nil }) == true { return "The character it follows was deleted. \(way)" }
            return snapshot.bone(bone) == nil ? "The bone it follows was deleted. \(way)" : nil
        }
        guard let id = constraint.kind.dependency, snapshot.objects[id] == nil else { return nil }
        if case .followCurve = constraint.kind { return "The curve it follows was deleted. Remove this, and follow another curve." }
        return "The object it follows was deleted. Choose another one, or remove this."
    }

    /// The cards of these modifiers show the evaluator's words already.
    static func namesItsProblem(_ kind: ModifierKind) -> Bool {
        switch kind {
        case .surface(.curve), .surface(.curveArray), .surface(.shape): true
        default: false
        }
    }

    /// The same for a modifier, also when the object only marks its area.
    static func problem(_ modifier: ModifierSpec, in snapshot: DocumentSnapshot) -> String? {
        if modifier.kind.targetObjectIDs.contains(where: { snapshot.objects[$0] == nil }) {
            return "The object it uses was deleted. Choose another one, or remove this."
        }
        if case .near(let area)? = modifier.reach?.source, snapshot.objects[area.object] == nil {
            return "The object that marks its area was deleted. Choose another one under Where, or let it work on the whole mesh."
        }
        return nil
    }

    /// Bone goals bend toward a fixed point when only the object for the elbow or knee is gone.
    static func problem(_ goal: IKConstraint, in snapshot: DocumentSnapshot) -> String? {
        if let id = goal.targetObjectID, snapshot.objects[id] == nil { return "The object it reaches for was deleted, so it has no effect. Remove it, or add it again." }
        if let id = goal.poleObjectID, snapshot.objects[id] == nil { return "The object for the elbow or knee was deleted. It bends toward its fixed point." }
        return nil
    }

    /// Remarks that the inspector already shows at the right place are no problems to check before delivery.
    static func isProblem(_ item: DiagnosticItem) -> Bool {
        item.code != ModifierStackEvaluator.bevelNoteCode && item.code != RenderPacket.targetChoiceCode
    }
}
