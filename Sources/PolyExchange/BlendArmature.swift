import Foundation
import PolyCore
import simd

/// Coordinate rules shared by both directions. Blender (x,y,z) is MacPoly
/// (x,z,-y). Bones, cameras and lamps keep their own local axes.
enum BlendAxes {
    /// Blender world to MacPoly world.
    static let basis = simd_double4x4(columns:(SIMD4(1,0,0,0),SIMD4(0,0,-1,0),SIMD4(0,1,0,0),SIMD4(0,0,0,1)))

    static func point(_ p: SIMD3<Double>) -> [Double] { [p.x,-p.z,p.y] }

    static func columns(_ m: simd_double4x4) -> [Double] { (0..<16).map { m[$0/4][$0%4] } }

    /// Blender escapes quotes and backslashes inside animation paths.
    static func quoted(_ name: String) -> String {
        "\"" + name.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"") + "\""
    }

    /// Split `prefix["name"].property` into its name and property.
    static func element(_ path: String, _ prefix: String) -> (name: String, property: String)? {
        guard path.hasPrefix(prefix+"[\"") else { return nil }
        var name = "", rest = path.dropFirst(prefix.count+2), escaped = false
        while let c = rest.first {
            rest = rest.dropFirst()
            if escaped { name.append(c); escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { break } else { name.append(c) }
        }
        guard rest.first == "]" else { return nil }
        return (name,String(rest.dropFirst().drop { $0 == "." }))
    }

    /// Clip a name to a DNA field and keep it unique.
    static func unique(_ name: String, _ used: inout Set<String>, limit: Int = 63) -> String {
        var stem = name.replacingOccurrences(of:"\0",with:"")
        while stem.utf8.count > limit { stem.removeLast() }
        if stem.isEmpty { stem = "Item" }
        var result = stem, i = 1
        while !used.insert(result).inserted {
            let suffix = String(format:".%03d",i)
            var head = stem
            while head.utf8.count + suffix.utf8.count > limit { head.removeLast() }
            result = head+suffix
            i += 1
        }
        return result
    }
}

/// A skeleton as Blender bones. MacPoly skins with inverse bind matrices, and
/// Blender with rest matrices, so each bone rests at the bind pose. A uniform
/// bind scale moves into the pose, which keeps every skin matrix unchanged.
struct BlendArmature {
    /// Bone.flag bit that Blender 5.3 writes for "Connected" (BONE_CONNECTED,
    /// 1 << 4). Checked with three touching bones of which one was connected.
    static let connectedFlag = 1 << 4

    struct Bone {
        let id: JointID
        let name: String
        let parent: Int?
        /// Rigid armature-space rest matrix in Blender coordinates.
        let rest: simd_double4x4
        let restRotation: Quatd
        let restTranslation: SIMD3<Double>
        let scale: Double
        let length: Double
        let connected: Bool
        let locked: Bool
    }

    let skeleton: SkeletonResource
    let dataName: String
    let objectName: String
    let bones: [Bone]
    let order: [Int]
    private(set) var losses = Set<String>()
    /// False when a bind matrix has no Blender counterpart.
    private(set) var exact = true

    init(_ skeleton: SkeletonResource, dataName: String, objectName: String) throws {
        try skeleton.validateRig()
        order = try skeleton.jointOrder()
        try BlendLimits.check((1...4096).contains(skeleton.joints.count),"Use 1–4,096 bones in \(skeleton.name).")
        self.skeleton = skeleton
        self.dataName = dataName
        self.objectName = objectName
        let label = "Armature \(skeleton.name)"
        var lost = Set<String>()
        let restWorlds = skeleton.restWorldMatrices()
        let lookup = Dictionary(uniqueKeysWithValues:skeleton.joints.enumerated().map { ($1.id,$0) })
        let connected = Set(skeleton.rigAuthoring?.connectedJoints ?? []), locked = Set(skeleton.rigAuthoring?.lockedJoints ?? [])
        // Spline IK can lift a connected head. Blender would pin it, so the bone is saved unconnected.
        let freed = skeleton.headsMovedByRelations.intersection(connected)
        if !freed.isEmpty {
            lost.insert("\(label): \(skeleton.joints.filter { freed.contains($0.id) }.map(\.name).joined(separator:", ")) are saved unconnected, because Spline IK places their heads.")
        }
        var used = Set<String>(), names = [String](), worlds = [simd_double4x4](), scales = [Double]()
        var moved = false, scaled = false
        for joint in skeleton.joints {
            let name = BlendAxes.unique(joint.name,&used)
            if name != joint.name { lost.insert("\(label): bone \(joint.name) is named \(name).") }
            names.append(name)
            let rest = restWorlds[joint.id] ?? matrix_identity_double4x4
            var bind = rest
            if joint.inverseBindMatrix.determinant.magnitude > 1e-18, joint.inverseBindMatrix.inverse.isFinite {
                bind = joint.inverseBindMatrix.inverse
            } else { exact = false; lost.insert("\(label): bone \(joint.name) has a singular bind matrix. Its rest pose is used.") }
            if (0..<4).contains(where: { simd_distance(bind[$0],rest[$0]) > 1e-5*max(1,simd_length(rest[$0])) }) { moved = true }
            var t: Transform
            if let value = try? Transform.decompose(matrix:bind) { t = value } else {
                exact = false
                lost.insert("\(label): the sheared bind matrix of bone \(joint.name) is not saved. Deformation can differ.")
                t = try Transform.decompose(matrix:rest)
            }
            let k = t.scale.x
            if k <= 0 || abs(t.scale-SIMD3(repeating:k)).max() > 1e-5*abs(k) {
                exact = false
                lost.insert("\(label): bone \(joint.name) has a non-uniform or mirrored bind scale. Deformation can differ.")
            }
            let size = k > 1e-9 ? k : 1
            if abs(size-1) > 1e-5 { scaled = true }
            scales.append(size)
            worlds.append(Transform(translation:t.translation,rotation:t.rotation,scale:SIMD3(repeating:1)).matrix)
        }
        if moved { lost.insert("\(label): the bind pose becomes the Blender rest pose. The current rest pose is stored as the pose.") }
        if scaled { lost.insert("\(label): rest scale moves into the pose, because Blender bones have no rest scale.") }
        var built = [Bone]()
        for (i,joint) in skeleton.joints.enumerated() {
            let parent = joint.parentJointID.flatMap { lookup[$0] }
            let local = try Transform.decompose(matrix:(parent.map { worlds[$0].inverse } ?? matrix_identity_double4x4)*worlds[i])
            let reach = parent.map { skeleton.joints[$0].boneLength*scales[$0] } ?? 0
            let joins = connected.contains(joint.id) && !freed.contains(joint.id) && parent != nil &&
                simd_distance(local.translation,[0,reach,0]) <= 1e-5*max(1,reach)
            built.append(.init(id:joint.id,name:names[i],parent:parent,rest:BlendAxes.basis.inverse*worlds[i],
                               restRotation:local.rotation,restTranslation:local.translation,scale:scales[i],
                               length:joint.boneLength*scales[i],connected:joins,locked:locked.contains(joint.id)))
        }
        bones = built
        if let rig = skeleton.rigAuthoring {
            if !rig.poses.isEmpty { lost.insert("\(label): the pose library (\(rig.poses.map(\.name).sorted().joined(separator:", "))) stays in MacPoly.") }
        }
        losses = lost
    }

    func index(_ id: JointID) -> Int? { bones.firstIndex { $0.id == id } }

    /// Express an absolute local joint transform as Blender's pose channel.
    func channel(_ i: Int, _ local: Transform) -> Transform {
        let bone = bones[i], outer = bone.parent.map { bones[$0].scale } ?? 1
        return .init(translation:bone.restRotation.inverse.rotate(outer*local.translation-bone.restTranslation),
                     rotation:rotation(i,local.rotation),scale:local.scale*(outer/bone.scale))
    }

    func rotation(_ i: Int, _ q: Quatd) -> Quatd {
        let r = bones[i].restRotation.inverse*q
        return r.normalized() ?? r
    }

    /// Tangents follow the linear part of the same map.
    func tangent(_ i: Int, _ v: SIMD3<Double>) -> SIMD3<Double> {
        bones[i].restRotation.inverse.rotate((bones[i].parent.map { bones[$0].scale } ?? 1)*v)
    }

    /// The local transform of a joint before animation.
    func rest(_ i: Int, _ skeleton: SkeletonResource) -> Transform {
        var local = skeleton.poseOverrides[bones[i].id] ?? self.skeleton.joints[i].restLocalTransform
        if self.skeleton.isConnected(bones[i].id), !self.skeleton.headsMovedByRelations.contains(bones[i].id) {
            local.translation = self.skeleton.joints[i].restLocalTransform.translation
        }
        return local
    }

    /// Blender's roll of a bone matrix about its own direction.
    static func roll(_ m: simd_double3x3) -> Double {
        let v = simd_normalize(m[1]), alt = v.x*v.x+v.z*v.z
        var theta = 1+v.y
        var base = matrix_identity_double3x3
        if theta > 6.1e-3 || alt > 6.25e-8 {
            if theta <= 6.1e-3 { theta = alt*0.5+alt*alt*0.125 }
            base = simd_double3x3(columns:(SIMD3(1-v.x*v.x/theta,-v.x,-v.x*v.z/theta),v,
                                           SIMD3(-v.x*v.z/theta,-v.z,1-v.z*v.z/theta)))
        } else { base = simd_double3x3(diagonal:[-1,-1,1]) }
        let r = base.inverse*m
        return atan2(r[2][0],r[2][2])
    }
}
