import Foundation

public extension DocumentSnapshot {
    /// The points that hands, feet, elbows and knees follow, as ready moves and pose keys make them, and the figure each belongs to.
    /// The app keeps them out of sight until somebody poses. An object that a person made or renamed as a target is not among them.
    var quietHelpers: [ObjectID: ObjectID?] {
        guard !skeletons.isEmpty else { return [:] }
        var figures = [SkeletonID: ObjectID](), result = [ObjectID: ObjectID?]()
        for id in objectOrder { if let rig = objects[id]?.kind.meshData?.skinBinding?.skeletonID, figures[rig] == nil { figures[rig] = id } }
        for rig in skeletons.values {
            for goal in rig.ikConstraints {
                for (id, ending) in [(goal.targetObjectID, "Goal"), (goal.poleObjectID, "Pole")] {
                    guard let id, let object = objects[id], case .empty = object.kind, !object.renderVisible, object.parentID == nil || object.parentID == figures[rig.id],
                          object.name.hasPrefix("\(goal.name) \(ending)") else { continue }
                    result[id] = .some(figures[rig.id])
                }
            }
        }
        return result
    }

    /// What Select All takes: everything that is seen and not locked. The points that hands and feet follow belong to their figure.
    var selectableObjects: [ObjectID] {
        let quiet = quietHelpers
        return objectOrder.filter { quiet[$0] == nil && effectiveViewportVisible(objectID: $0) && !effectiveLocked(objectID: $0) }
    }

    /// How many objects a person sees in the project. A character counts as one thing.
    var countedObjects: Int { objects.count - quietHelpers.count }
}
