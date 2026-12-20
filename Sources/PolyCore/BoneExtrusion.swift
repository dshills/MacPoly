import Foundation
import simd

public enum BoneEndpoint: String, Codable, Sendable, CaseIterable { case head, tail }

public struct BoneExtrusion: Sendable {
    public let command: DocumentCommand
    public let joint: JointNode
    public let connected: Bool
    public let head: SIMD3<Double>
    public let tail: SIMD3<Double>
}

public extension DocumentSnapshot {
    /// Offsets are in armature rest space. A single guarded transaction appends
    /// to the skin index table and never rewrites another joint's inverse bind.
    func extrudeBone(skeletonID: SkeletonID, from sourceID: JointID, endpoint: BoneEndpoint,
                     delta: SIMD3<Double>, name: String? = nil, rollDegrees: Double = 0) throws -> BoneExtrusion {
        guard var rig = skeletons[skeletonID] else { throw PolyCoreError.invalidOperation("Select a live armature.") }
        let bone = try rig.extrudeBone(from: sourceID, endpoint: endpoint, delta: delta, name: name, rollDegrees: rollDegrees)
        guard let world = rig.restWorldMatrices()[bone.id] else { throw PolyCoreError.invalidOperation("Missing extruded bone.") }
        let command = DocumentCommand.batch(commands: [
            .requireRevision(documentID: documentID, revision: revision),
            .updateSkeleton(skeleton: rig)
        ], label: "Extrude Bone " + bone.name)
        return BoneExtrusion(command: command, joint: bone, connected: rig.isConnected(bone.id),
                             head: world.transformPoint(.zero), tail: world.transformPoint([0, bone.boneLength, 0]))
    }
}

public extension SkeletonResource {
    /// Keep legacy first-child display for imported rigs. A pinned head is
    /// authoritative when an offset child precedes it in skin index order.
    func boneTailJoints() -> [JointID: JointID] {
        let connected = Set(rigAuthoring?.connectedJoints ?? [])
        var result = [JointID: JointID]()
        for bone in joints {
            if let parent = bone.parentJointID, result[parent] == nil || connected.contains(bone.id) {
                result[parent] = bone.id
            }
        }
        return result
    }

    func isConnected(_ id: JointID) -> Bool { rigAuthoring?.connectedJoints?.contains(id) == true }

    /// The local offset stays put when a head is released.
    mutating func disconnectBone(_ id: JointID) throws {
        guard var settings = rigAuthoring, var connected = settings.connectedJoints,
              let index = connected.firstIndex(of: id) else {
            throw PolyCoreError.invalidOperation("Choose a connected bone.")
        }
        connected.remove(at: index)
        settings.connectedJoints = connected.isEmpty ? nil : connected
        rigAuthoring = settings
    }

    @discardableResult
    mutating func extrudeBone(from sourceID: JointID, endpoint: BoneEndpoint,
                              delta: SIMD3<Double>, name: String? = nil, rollDegrees: Double = 0) throws -> JointNode {
        try validateRig()
        guard let source = joints.first(where: { $0.id == sourceID }), joints.count < 65_536 else {
            throw PolyCoreError.invalidOperation("Choose a source bone in a rig with fewer than 65,536 joints.")
        }
        guard delta.isFinite, delta.length.isFinite, delta.length >= 0.01, rollDegrees.isFinite else {
            throw PolyCoreError.invalidOperation("Choose a finite roll and an offset of at least 0.01 m.")
        }
        let parent = endpoint == .tail ? source.id : source.parentJointID
        let head: SIMD3<Double> = endpoint == .tail ? [0, source.boneLength, 0] : source.restLocalTransform.translation
        let attached = endpoint == .tail || isConnected(sourceID)
        let worlds = restWorldMatrices()
        let frame = parent.flatMap { worlds[$0] } ?? matrix_identity_double4x4
        let local = frame.inverse.transformDirection(delta)
        guard let aim = local.normalized(), local.length >= 0.01, local.length.isFinite else {
            throw PolyCoreError.invalidOperation("Offset is shorter than 0.01 m in parent space. Check the parent scale.")
        }
        let orientation = Self.extrudedOrientation(aim: aim, parent: parent == nil ? nil : frame)
        let twist = Quatd(axis: [0,1,0], angleDegrees: rollDegrees.truncatingRemainder(dividingBy: 360))
        let rest = try Transform(translation: head, rotation: orientation * twist).normalized()
        let world = frame * rest.matrix
        let inverse = world.inverse
        guard world.isFinite, inverse.isFinite else { throw PolyCoreError.invalidOperation("Cannot invert the new bone bind.") }
        let names = Set(joints.map(\.name))
        let label = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? Self.extrudedName(source.name, used: names)
        guard !label.isEmpty, !names.contains(label), label.utf8.count <= 256 else {
            throw PolyCoreError.invalidOperation("Choose an unused bone name up to 256 UTF-8 bytes.")
        }
        let new = JointNode(name: label, parentJointID: parent, restLocalTransform: rest,
                            inverseBindMatrix: inverse, boneLength: local.length)
        var updated = self
        updated.joints.append(new)
        var settings = rigAuthoring ?? RigAuthoring()
        guard settings.bindRevision < UInt64.max else { throw PolyCoreError.invalidOperation("Bind revision overflow.") }
        settings.bindRevision += 1
        if attached { settings.connectedJoints = (settings.connectedJoints ?? []) + [new.id] }
        for index in settings.collections.indices where settings.collections[index].joints.contains(sourceID) {
            settings.collections[index].joints.append(new.id)
        }
        updated.rigAuthoring = settings
        try updated.validateRig()
        self = updated
        return new
    }

    private static func extrudedName(_ source: String, used: Set<String>) -> String {
        let parts = source.split(separator: ".", omittingEmptySubsequences: false)
        let numbered = parts.count > 1 && parts.last?.count == 3 && parts.last?.allSatisfy(\.isNumber) == true
        let base = numbered ? String(source.dropLast(4)) : source
        var index = 1
        while true {
            let proposed = base + String(format: ".%03d", index)
            if !used.contains(proposed) { return proposed }
            index += 1
        }
    }

    private static func extrudedOrientation(aim: SIMD3<Double>, parent: simd_double4x4?) -> Quatd {
        guard let parent else {
            // A new root has no roll to inherit. Project armature +Z into
            // its normal plane, using +X for a vertical aim.
            let x = simd_cross(aim, [0,0,1]).normalized() ?? SIMD3<Double>(1,0,0)
            return .fromRotationMatrix(.init(columns: (x, aim, simd_cross(x, aim))))
        }
        // Shortest-arc rotation in the parent's rolled frame transports its
        // transverse axes without introducing an arbitrary twist.
        let cross = simd_cross(SIMD3<Double>(0,1,0), aim)
        if let axis = cross.normalized() { return Quatd(axis: axis, angleRadians: atan2(cross.length, aim.y)) }
        if aim.y > 0 { return .identity }
        // For a half turn choose an orthogonal axis in armature space.
        let y = parent.transformDirection([0,1,0])
        let perpendicular: SIMD3<Double>
        if abs(y.x) > abs(y.y) && abs(y.x) > abs(y.z) { perpendicular = [-y.y-y.z, y.x, y.x] }
        else if abs(y.y) > abs(y.z) { perpendicular = [y.y, -y.x-y.z, y.y] }
        else { perpendicular = [y.z, y.z, -y.x-y.y] }
        let local = parent.inverse.transformDirection(perpendicular)
        return Quatd(axis: [local.x,0,local.z], angleRadians: .pi)
    }
}
