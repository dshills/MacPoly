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

    /// Remarks that the inspector already shows at the right place are no problems to check before delivery.
    static func isProblem(_ item: DiagnosticItem) -> Bool {
        item.code != ModifierStackEvaluator.bevelNoteCode && item.code != RenderPacket.targetChoiceCode
    }
}
