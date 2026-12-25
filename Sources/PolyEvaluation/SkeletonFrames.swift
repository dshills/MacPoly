import Foundation
import PolyCore
import simd

/// Where a bone stands for the objects that follow it.
public enum BoneFrame {
    /// A skinned point is `joint * inverseBind * character * point`. So the bone's rest frame, carried along the same way,
    /// is the bone as the character's skin shows it. Moving a bone at rest moves what hangs on it.
    static func matrix(joint: simd_double4x4, inverseBind: simd_double4x4, character: simd_double4x4?) -> simd_double4x4 {
        guard let character, character != matrix_identity_double4x4 else { return joint }
        return joint * inverseBind * character * inverseBind.inverse
    }

    static func matrix(_ link: BoneLink, skeletons: [SkeletonID: EvaluatedSkeleton],
                       objects: [ObjectID: simd_double4x4]) throws -> simd_double4x4 {
        guard let rig = skeletons[link.skeletonID], let joint = rig.jointWorldMatrices[link.jointID],
              let inverseBind = rig.jointInverseBindMatrices[link.jointID] else {
            throw PolyCoreError.invalidOperation("The bone is missing. Choose another bone, or detach the object.")
        }
        var character: simd_double4x4?
        if let id = link.characterID {
            guard let world = objects[id] else { throw PolyCoreError.objectNotFound(id) }
            // An armature that its character carries already stands where the skin shows it. Another skin on the same bones,
            // such as a copy, shows them as far away as it stands from there.
            if let carrier = rig.carrier {
                let shown = world * carrier.inverse.matrix
                character = id == carrier.objectID ? nil : rig.place.map { shown * $0.inverse } ?? shown
            } else {
                character = world
            }
        }
        let result = matrix(joint: joint, inverseBind: inverseBind, character: character)
        guard result.isFinite else { throw PolyCoreError.invalidOperation("The bone has no finite place.") }
        return result
    }

    /// The bones that a constraint stack follows, sorted by what they do there.
    struct Roles {
        /// What carries the object for each bone that holds it, in stack order.
        var carriers: [simd_double4x4] = []
        /// The bones that constraints use in place of an object.
        var targets: [UUID: simd_double4x4] = [:]
        /// The bones of a mix, in the order of its parts.
        var mixes: [UUID: [simd_double4x4]] = [:]
    }

    /// `bones` come from `active`. A bone that holds the object takes the place of the parent, so that is taken out again.
    static func roles(_ bones: [simd_double4x4], of object: SceneObject, parent: simd_double4x4?) -> Roles {
        var result = Roles()
        let undo = parent.map(\.inverse)
        for (constraint, bone) in zip(object.constraints.filter { $0.enabled && $0.influence > 0 }.flatMap { rule in rule.links.map { _ in rule } }, bones) {
            if constraint.bone == nil { result.mixes[constraint.id, default: []].append(bone); continue }
            guard let attachment = constraint.kind.attachment else { result.targets[constraint.id] = bone; continue }
            let carrier = bone * attachment.offset.matrix
            result.carriers.append(undo.map { carrier * $0 } ?? carrier)
        }
        return result
    }

    /// The bones that a stack follows now, in stack order. Only asked for objects that follow one.
    static func active(of object: SceneObject, in plan: TransformPlan, rigs: [SkeletonID: SkeletonResource]) throws -> [simd_double4x4] {
        var result = [simd_double4x4]()
        for constraint in object.constraints where constraint.enabled && constraint.influence > 0 {
            for link in constraint.links {
                do {
                    if case .rule(.move) = constraint.kind, let rig = rigs[link.skeletonID], let solved = plan.skeletons[link.skeletonID] {
                        result.append(try ObjectRuleEvaluation.motion(of: link, in: rig, solved))
                    } else { result.append(try matrix(link, skeletons: plan.skeletons, objects: plan.matrices)) }
                } catch {
                    throw WorldEvaluationError("EVAL_MISSING_DEPENDENCY", object.id, "‘\(object.name)’ cannot follow its bone. \(error.localizedDescription)")
                }
            }
        }
        return result
    }
}
