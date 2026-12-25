import Foundation
import PolyCore
import simd

/// Laying a sword, a tool or a bow in a fist, on any body and in any pose.
extension BoneAttachmentMotion {
    /// The scene as its characters were built: no animation, no pose, nothing that pulls on the bones.
    static func atRest(_ scene: DocumentSnapshot, _ rig: SkeletonID) -> DocumentSnapshot {
        var still = scene
        still.clips = [:]
        still.renderSettings.activeClipID = nil
        still.propertyAnimation = nil
        still.skeletons[rig]?.poseOverrides = [:]
        for i in still.skeletons[rig]?.ikConstraints.indices ?? 0..<0 { still.skeletons[rig]?.ikConstraints[i].weight = 0 }
        return still
    }

    /// Where the object goes so that the closed hand holds its handle, in the pose that shows now.
    ///
    /// The fist is measured at rest, because that is where its bones are known. The hand then takes the place along,
    /// so it does not matter which move or frame the character shows.
    static func placeInHand(_ link: BoneLink, _ shown: Shown, _ id: ObjectID, size world: simd_double4x4) throws -> (goal: simd_double4x4, note: String?) {
        let scene = shown.scene
        guard let rig = scene.skeletons[link.skeletonID], let body = try? HumanBones(rig), let hold = try? scene.fist(link) else {
            throw PolyCoreError.invalidOperation("“\(scene.boneName(link))” is not the hand of a figure with arms and legs. Choose a hand, or use the place bone.")
        }
        guard link.jointID == body.right.hand || link.jointID == body.left.hand else {
            throw PolyCoreError.invalidOperation("“\(scene.boneName(link))” is not a hand. Choose “\(name(body.right.hand, rig))” or “\(name(body.left.hand, rig))”.")
        }
        let rest = try Shown(atRest(scene, rig.id), clipID: nil, tick: 0).bone(link)
        guard abs(simd_determinant(rest)) > 1e-12 else { throw PolyCoreError.invalidOperation("The hand has no size here.") }

        let lengths = (0..<3).map { simd_length(SIMD3(world[$0].x, world[$0].y, world[$0].z)) }
        let handle = Handle(of: id, in: scene, size: SIMD3(lengths[0], lengths[1], lengths[2]))
        let along = hold.direction, across = (hold.fingers - along * simd_dot(hold.fingers, along)).normalized() ?? hold.palm
        // The longest side of the object goes along the blade, the next one toward the knuckles, like the edge of a sword.
        var axes = [SIMD3<Double>](repeating: .zero, count: 3)
        axes[handle.long] = along * handle.sign
        axes[handle.wide] = across
        let third = 3 - handle.long - handle.wide, next = (third + 1) % 3
        axes[third] = simd_cross(axes[next], axes[(third + 2) % 3])
        let isMirrored = simd_determinant(world.upperLeft3x3) < 0
        if isMirrored { axes[third] = -axes[third] }
        var goal = matrix_identity_double4x4
        for i in 0..<3 { goal[i] = SIMD4(axes[i] * lengths[i], 0) }
        let middle = goal.transformPoint(handle.place)
        goal[3] = SIMD4(hold.position - middle, 1)
        return (try shown.bone(link) * rest.inverse * goal, handle.note)
    }

    private static func name(_ id: JointID, _ rig: SkeletonResource) -> String { rig.joints.first { $0.id == id }?.name ?? "Hand" }

    /// Where the hand takes an object, in the object's own coordinates.
    struct Handle {
        /// The axis of the blade, and the next longest one.
        var long = 1, wide = 0
        /// Which way along `long` the blade points from the handle.
        var sign = 1.0
        /// The middle of the handle. Things to hold have their origin there.
        var place = SIMD3<Double>.zero
        var note: String?

        /// `scale` is the size that the object has in the scene, so that a stretched box counts as long as it looks.
        init(of id: ObjectID, in scene: DocumentSnapshot, size scale: SIMD3<Double>) {
            // Parts below the object count too, such as a blade and a guard under an empty.
            let root = scene.worldMatrix(objectID: id)
            guard abs(simd_determinant(root)) > 1e-18 else { return }
            var low = SIMD3<Double>(repeating: .infinity), high = SIMD3<Double>(repeating: -.infinity)
            for part in scene.objectSubtrees(rootedAt: [id]) {
                guard let mesh = scene.objects[part]?.kind.meshData.flatMap({ scene.meshes[$0.meshID] }) else { continue }
                let local = root.inverse * scene.worldMatrix(objectID: part)
                for vertex in mesh.vertices {
                    let p = local.transformPoint(SIMD3(Double(vertex.position.x), Double(vertex.position.y), Double(vertex.position.z)))
                    low = simd_min(low, p)
                    high = simd_max(high, p)
                }
            }
            guard low.x <= high.x else { return }
            let sides = (high - low) * scale, order = (0..<3).sorted { sides[$0] != sides[$1] ? sides[$0] > sides[$1] : $0 < $1 }
            (long, wide) = (order[0], order[1])
            let size = high[long] - low[long]
            guard size > 0 else { return }
            let up = high[long], down = -low[long]
            if up < 0 || down < 0 {
                // The origin lies outside the object, so it says nothing about the handle.
                let end = up < 0 ? high[long] - size * 0.12 : low[long] + size * 0.12
                place = (low + high) / 2
                place[long] = end
                sign = up < 0 ? -1 : 1
                note = "The origin of this object lies outside it, so the hand took it near the end closest to the origin. Move the origin to the middle of the handle for an exact hold."
            } else {
                sign = up >= down ? 1 : -1
                if abs(up - down) < size * 0.1 {
                    note = "The hand holds the middle of this object, where its origin is. Move the origin to the handle to hold it there."
                }
            }
        }
    }
}

extension DocumentSnapshot {
    /// The closed hand at rest, in world space. Only the hands of a figure have one.
    func fist(_ link: BoneLink) throws -> (position: SIMD3<Double>, direction: SIMD3<Double>, fingers: SIMD3<Double>, palm: SIMD3<Double>)? {
        guard let rig = skeletons[link.skeletonID] else { return nil }
        let isLeft = try HumanBones(rig).left.hand == link.jointID
        return try weaponGrip(skeletonID: rig.id, isBow: isLeft).map { ($0.position, $0.direction, $0.fingers, $0.palm) }
    }
}
