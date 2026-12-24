import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Attached objects that a file can hang below their bone, the way games expect a sword in a hand.
///
/// That needs an attachment that always holds, and a character object that stands still, because game engines let the
/// bones move a skin and ignore the object around it. Everything else is written as sampled motion.
struct AttachmentExport {
    struct Holder: Hashable {
        let skeletonID: SkeletonID
        let jointID: JointID
    }

    /// The bone and the constant place below it.
    private(set) var held = [ObjectID: (bone: Holder, transform: Transform)]()
    private(set) var notes = [String]()

    /// `drawn` are the objects whose skins the file really holds.
    init(_ snapshot: DocumentSnapshot, ids: Set<ObjectID>, drawn: Set<ObjectID>) {
        guard snapshot.usesBoneAttachments else { return }
        let rigs = Set(drawn.compactMap { snapshot.objects[$0]?.kind.meshData?.skinBinding?.skeletonID })
        let animated = Set(snapshot.clips.values.flatMap { $0.actionTargets(in: snapshot).filter(\.isTransformChannel).map(\.objectID) })
        let paths = Set((snapshot.propertyAnimation?.curves.map(\.target) ?? []) + (snapshot.propertyAnimation?.drivers.map(\.target) ?? []))
        let owners = Set(paths.filter { [.constraintInfluence, .locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ].contains($0.channel) }.map(\.owner))
        func isStill(_ id: ObjectID) -> Bool { !animated.contains(id) && !owners.contains(id.rawValue) }
        for id in snapshot.objectOrder where ids.contains(id) {
            guard let object = snapshot.objects[id], object.isAttachedToBone else { continue }
            let active = object.constraints.filter { constraint in
                constraint.enabled && (constraint.influence > 0 || paths.contains { $0.channel == .constraintInfluence && $0.element == constraint.id })
            }
            guard active.contains(where: { $0.kind.attachment != nil }) else { continue }
            guard active.count == 1, let attachment = active[0].kind.attachment, active[0].influence == 1, isStill(id) else {
                notes.append("“\(object.name)” is written with sampled motion, because its hold changes or something else moves it too.")
                continue
            }
            let bone = attachment.bone
            guard rigs.contains(bone.skeletonID), let joint = snapshot.bone(bone) else {
                notes.append("“\(object.name)” is written at its place without the bone “\(snapshot.boneName(bone))”, because its character is not in this file.")
                continue
            }
            // A skinned mesh is placed by its own bones.
            guard object.kind.meshData?.skinBinding == nil else { continue }
            var character = matrix_identity_double4x4, moves = false
            // Bones that their own character carries are written where it takes them, so what hangs on them comes along.
            let carrier = snapshot.skeletons[bone.skeletonID]?.carrier
            if let characterID = bone.characterID, characterID != carrier?.objectID {
                var next: ObjectID? = characterID
                while let current = next, let ancestor = snapshot.objects[current] {
                    if !isStill(current) || ancestor.constraints.contains(where: \.enabled) { moves = true }
                    next = ancestor.parentID
                }
                character = snapshot.worldMatrix(objectID: characterID)
                if let carrier {
                    character = character * carrier.inverse.matrix
                    if let place = snapshot.rigPlace(of: snapshot.skeletons[bone.skeletonID]!) { character = character * place.inverse }
                    if !isStill(carrier.objectID) { moves = true }
                }
            }
            let local = joint.inverseBindMatrix * character * joint.inverseBindMatrix.inverse * attachment.offset.matrix * object.transform.matrix
            guard !moves, local.isFinite, let transform = try? Transform.decompose(matrix: local, shearTolerance: 1e-7), (try? transform.validate()) != nil else {
                let reason = moves ? "its character moves as an object as well as with its bones" : "its character is scaled unevenly"
                notes.append("“\(object.name)” is written with sampled motion, because \(reason).")
                continue
            }
            held[id] = (Holder(skeletonID: bone.skeletonID, jointID: bone.jointID), transform)
            notes.append("“\(object.name)” hangs below the bone “\(joint.name)”, so it follows every animation of that skeleton.")
        }
    }
}
