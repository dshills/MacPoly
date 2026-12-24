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
            character = world
        }
        let result = matrix(joint: joint, inverseBind: inverseBind, character: character)
        guard result.isFinite else { throw PolyCoreError.invalidOperation("The bone has no finite place.") }
        return result
    }

    /// What carries the object for each of its bones. A bone takes the place of the parent, so that is taken out again.
    static func replacing(_ parent: simd_double4x4?, with bones: [simd_double4x4], of object: SceneObject) -> [simd_double4x4] {
        let undo = parent.map(\.inverse)
        let offsets = object.constraints.filter { $0.enabled && $0.influence > 0 }.compactMap(\.kind.attachment?.offset.matrix)
        return zip(bones, offsets).map { bone, offset in undo.map { bone * offset * $0 } ?? bone * offset }
    }

    /// The bones of the attachments that act now, in stack order. Empty, and free, for everything else.
    static func active(of object: SceneObject, in plan: TransformPlan) throws -> [simd_double4x4] {
        var result = [simd_double4x4]()
        for constraint in object.constraints where constraint.enabled && constraint.influence > 0 {
            guard let attachment = constraint.kind.attachment else { continue }
            do { result.append(try matrix(attachment.bone, skeletons: plan.skeletons, objects: plan.matrices)) } catch {
                throw WorldEvaluationError("EVAL_MISSING_DEPENDENCY", object.id, "‘\(object.name)’ cannot follow its bone. \(error.localizedDescription)")
            }
        }
        return result
    }
}
