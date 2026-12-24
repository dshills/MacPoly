import Foundation
import simd

/// Places inside a body that decide where its bones go. The artist drags the
/// center and the left side. The right side is the mirror image.
public struct HumanRigMarkers: Sendable, Equatable {
    public enum Marker: String, Sendable, CaseIterable, Identifiable, Codable {
        case hips, spine, neck, shoulder, elbow, wrist, knee, ankle
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        public var isCentered: Bool { self == .hips || self == .spine || self == .neck }
    }

    /// World positions. Paired markers hold the +X side, which is the left of a body that faces +Z.
    public private(set) var points: [Marker: SIMD3<Double>]
    public var bounds: BoundingBox3d
    /// World X of the plane between left and right.
    public let center: Double

    /// `center` is the middle of the bounds when omitted.
    public init(points: [Marker: SIMD3<Double>], bounds: BoundingBox3d, center: Double? = nil) {
        self.points = [:]
        self.bounds = bounds
        self.center = center ?? bounds.center.x
        for (marker, point) in points { self[marker] = point }
    }

    public subscript(_ marker: Marker) -> SIMD3<Double> {
        get { points[marker] ?? .zero }
        set {
            var point = newValue
            // The body is symmetric about its own center. A paired marker may be dragged on either side.
            point.x = center + (marker.isCentered ? 0 : max(abs(point.x - center), bounds.extents.x * 0.002))
            points[marker] = point
        }
    }

    /// The same place on the other side of the body.
    public func opposite(_ point: SIMD3<Double>) -> SIMD3<Double> { [2 * center - point.x, point.y, point.z] }

    /// The place about which the outline matches its mirror image best. Something held in one hand moves the
    /// middle of the bounds but not the spine, so the world's and the object's own zero come first.
    private static func middle(of positions: [SIMD3<Double>], box: BoundingBox3d, origin: Double) -> Double {
        let reach = box.extents.y * 0.01, grid = PointGrid(positions, cell: box.extents.y / 64)
        let step = max(1, positions.count / 2000), sample = stride(from: 0, to: positions.count, by: step)
        func matches(_ x: Double) -> Int {
            sample.reduce(0) { $0 + (grid.nearest(to: [2 * x - positions[$1].x, positions[$1].y, positions[$1].z], limit: reach) == nil ? 0 : 1) }
        }
        var best = box.center.x, most = -1
        for x in [0, origin, box.center.x] where abs(x - box.center.x) <= box.extents.x * 0.25 {
            let found = matches(x)
            if Double(found) > Double(most) * 1.01 { best = x; most = found }
        }
        return best
    }

    /// A first guess from the outline of the mesh, close enough that most markers need a small nudge.
    public init(mesh: MeshHandle, world: simd_double4x4) throws {
        let positions = mesh.vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) }
        guard positions.allSatisfy(\.isFinite) else { throw PolyCoreError.invalidOperation("The mesh has a vertex without a valid position.") }
        let box = BoundingBox3d(points: positions)
        guard box.isValid, box.extents.y > 1e-6, box.extents.x > 1e-6 else {
            throw PolyCoreError.invalidOperation("Choose a mesh of a standing body. This one has no height.")
        }
        let h = box.extents.y, floor = box.min.y, center = Self.middle(of: positions, box: box, origin: world.columns.3.x)
        let half = max(abs(box.min.x - center), abs(box.max.x - center))
        /// The middle of the body's thickness near a place, or the middle of the box.
        func depth(_ x: Double, _ y: Double) -> Double {
            var low = Double.infinity, high = -Double.infinity
            for p in positions where abs(p.y - y) < h * 0.03 && abs(abs(p.x - center) - x) < h * 0.04 { low = min(low, p.z); high = max(high, p.z) }
            return low <= high ? (low + high) / 2 : box.center.z
        }
        // The hand is the part farthest from the center. Its height tells a T pose from hanging arms.
        let far = positions.filter { abs($0.x - center) > half * 0.94 }
        let handY = far.map(\.y).reduce(0, +) / Double(max(1, far.count))
        let shoulder = SIMD2(min(h * 0.105, half * 0.55), floor + h * 0.815)
        let tip = SIMD2(half, min(handY, floor + h * 0.9)), arm = tip - shoulder
        let wrist = shoulder + arm * 0.76, elbow = shoulder + arm * 0.40
        // Feet stand where the lowest part of the mesh is.
        let soles = positions.filter { $0.y < floor + h * 0.05 && abs($0.x - center) > h * 0.01 }.map { abs($0.x - center) }
        let foot = soles.isEmpty ? h * 0.055 : max(h * 0.02, (soles.min()! + soles.max()!) / 2)
        func point(_ x: Double, _ y: Double) -> SIMD3<Double> { [center + x, y, depth(x, y)] }
        self.init(points: [
            .hips: point(0, floor + h * 0.53), .spine: point(0, floor + h * 0.66), .neck: point(0, floor + h * 0.845),
            .shoulder: point(shoulder.x, shoulder.y), .elbow: point(elbow.x, elbow.y), .wrist: point(wrist.x, wrist.y),
            .knee: point(foot * 0.95, floor + h * 0.285), .ankle: point(foot, floor + h * 0.05)
        ], bounds: box, center: center)
    }

    /// What has to change before a rig can be made, in words for the artist.
    public var problem: String? {
        let h = bounds.extents.y
        guard h.isFinite, h > 1e-6, Marker.allCases.allSatisfy({ points[$0]?.isFinite == true }) else { return "Place all markers first." }
        let near = max(0.011, h * 0.01)
        let limbs: [(Marker, Marker)] = [(.hips, .spine), (.spine, .neck), (.shoulder, .elbow), (.elbow, .wrist), (.knee, .ankle)]
        for (a, b) in limbs where simd_distance(self[a], self[b]) < near { return "Move \(a.title) and \(b.title) farther apart." }
        if self[.neck].y <= self[.spine].y || self[.spine].y <= self[.hips].y { return "Hips, Spine and Neck have to follow each other upward." }
        if self[.hips].y <= self[.knee].y || self[.knee].y <= self[.ankle].y { return "Hips, Knee and Ankle have to follow each other downward." }
        if bounds.max.y <= self[.neck].y { return "Keep the Neck below the top of the head." }
        return nil
    }

    /// Bones, connected where a body is, with goals for hands and feet. The figure faces +Z.
    public func skeleton(name: String) throws -> SkeletonResource {
        if let problem { throw PolyCoreError.invalidOperation(problem) }
        let h = bounds.extents.y, smallest = 0.0101
        // The figure is built around zero and moved to its center at the end.
        func place(_ marker: Marker) -> SIMD3<Double> { self[marker] - [center, 0, 0] }
        let hips = place(.hips), spine = place(.spine), neck = place(.neck), shoulder = place(.shoulder), elbow = place(.elbow)
        let wrist = place(.wrist), knee = place(.knee), ankle = place(.ankle)
        let chest = spine + (neck - spine) * 0.45
        var joints = [JointNode](), connected = [JointID](), worlds = [JointID: simd_double4x4]()
        /// Y runs along the bone. X stays as close to `side` as it can, so knees and elbows bend about it.
        @discardableResult
        func bone(_ name: String, _ head: SIMD3<Double>, _ tail: SIMD3<Double>, parent: JointID?, side: SIMD3<Double>) throws -> JointID {
            guard let y = (tail - head).normalized() else { throw PolyCoreError.invalidOperation("Two markers are at the same place.") }
            let x = (side - y * simd_dot(side, y)).normalized() ?? simd_normalize(simd_cross(y, [0, 0, 1]))
            let world = Transform(translation: head, rotation: .fromRotationMatrix(simd_double3x3(columns: (x, y, simd_cross(x, y))))).matrix
            let above = parent.flatMap { worlds[$0] } ?? matrix_identity_double4x4
            var rest = try Transform.decompose(matrix: above.inverse * world)
            rest.scale = [1, 1, 1]
            if let parent, let owner = joints.first(where: { $0.id == parent }) {
                let end: SIMD3<Double> = [0, owner.boneLength, 0]
                if simd_distance(rest.translation, end) < 1e-9 * max(1, h) { rest.translation = end }
            }
            let node = JointNode(name: name, parentJointID: parent, restLocalTransform: rest, boneLength: max(smallest, simd_distance(head, tail)))
            if let owner = joints.first(where: { $0.id == parent }), rest.translation == [0, owner.boneLength, 0] { connected.append(node.id) }
            joints.append(node)
            worlds[node.id] = above * rest.matrix
            return node.id
        }
        let across: SIMD3<Double> = [1, 0, 0]
        let root = try bone("Hips", hips, spine, parent: nil, side: across)
        let back = try bone("Spine", spine, chest, parent: root, side: across)
        let upper = try bone("Chest", chest, neck, parent: back, side: across)
        let headBase = neck + (SIMD3(0, bounds.max.y, neck.z) - neck) * 0.3
        let throat = try bone("Neck", neck, headBase, parent: upper, side: across)
        try bone("Head", headBase, [0, bounds.max.y, neck.z], parent: throat, side: across)

        // Limbs bend in the plane of their three joints. A straight limb bends the natural way.
        func plane(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>, natural: SIMD3<Double>) -> SIMD3<Double> {
            let normal = simd_cross(b - a, c - b)
            return normal.length > 1e-3 * (b - a).length * (c - b).length ? simd_normalize(normal) : natural
        }
        let armSide = plane(shoulder, elbow, wrist, natural: simd_normalize(simd_cross(wrist - shoulder, [0, 0, 1])))
        let inner = neck + (shoulder - neck) * 0.25
        let collar = try bone("Shoulder.L", inner, shoulder, parent: upper, side: [0, 0, 1])
        let arm = try bone("Upper Arm.L", shoulder, elbow, parent: collar, side: armSide)
        let forearm = try bone("Forearm.L", elbow, wrist, parent: arm, side: armSide)
        let reach = simd_normalize(wrist - elbow) * max(smallest, h * 0.09)
        let hand = try bone("Hand.L", wrist, wrist + reach, parent: forearm, side: armSide)

        let thighHead = SIMD3(max(knee.x * 0.9, bounds.extents.x * 0.002), hips.y - h * 0.015, hips.z)
        let legSide = plane(thighHead, knee, ankle, natural: across)
        let thigh = try bone("Thigh.L", thighHead, knee, parent: root, side: legSide)
        let shin = try bone("Shin.L", knee, ankle, parent: thigh, side: legSide)
        let ball = SIMD3(ankle.x, bounds.min.y + (ankle.y - bounds.min.y) * 0.25, ankle.z + max(smallest, h * 0.06))
        let foot = try bone("Foot.L", ankle, ball, parent: shin, side: across)
        try bone("Toes.L", ball, ball + [0, 0, max(smallest, h * 0.035)], parent: foot, side: across)

        var rig = SkeletonResource(name: name, joints: joints)
        rig.recomputeInverseBindMatrices()
        var settings = RigAuthoring(mode: .pose)
        settings.connectedJoints = connected.isEmpty ? nil : connected
        rig.rigAuthoring = settings
        var pairs = try rig.mirrorBranch(collar)
        pairs.merge(try rig.mirrorBranch(thigh)) { a, _ in a }

        // The goals start exactly on the joints, and the poles where the limbs already bend.
        func goal(_ title: String, _ tip: JointID, _ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>, natural: SIMD3<Double>) {
            let straight = simd_normalize(c - a), out = (b - a) - straight * simd_dot(b - a, straight)
            // The pole stands far away, so that a limb keeps bending the natural way when it reaches for something near the pole.
            // It stays in the plane of the limb, so the rest pose does not move at all.
            let way = simd_normalize(out.length > 1e-6 * h ? out : natural - straight * simd_dot(natural, straight))
            let long = simd_distance(a, b) + simd_distance(b, c)
            let pole = a + way * long * 5
            func add(_ joint: JointID, _ name: String, _ flip: Double) {
                rig.ikConstraints.append(IKConstraint(name: name, endEffectorJointID: joint, chainLength: 2,
                    targetWorldPosition: [c.x * flip, c.y, c.z], poleTargetPosition: [pole.x * flip, pole.y, pole.z]))
            }
            add(tip, title + ".L", 1)
            if let other = pairs[tip] { add(other, title + ".R", -1) }
        }
        goal("Hand IK", hand, shoulder, elbow, wrist, natural: [0, 0, -1])
        goal("Foot IK", foot, thighHead, knee, ankle, natural: [0, 0, 1])
        if center != 0 {
            rig.joints[0].restLocalTransform.translation.x += center
            for i in rig.ikConstraints.indices {
                rig.ikConstraints[i].targetWorldPosition.x += center
                rig.ikConstraints[i].poleTargetPosition?.x += center
            }
            rig.recomputeInverseBindMatrices()
        }
        let head = rig.joints.filter { $0.name == "Head" }.map(\.id)
        let left = rig.joints.filter { $0.name.hasSuffix(".L") }.map(\.id), right = rig.joints.filter { $0.name.hasSuffix(".R") }.map(\.id)
        rig.rigAuthoring?.collections = [
            BoneCollection(name: "Body", joints: [root, back, upper, throat] + head),
            BoneCollection(name: "Left", joints: left),
            BoneCollection(name: "Right", joints: right)
        ]
        try rig.validateRig()
        return rig
    }
}

public extension DocumentSnapshot {
    /// Bones, goals and weights in one undo step. Heavy: call it away from the main thread.
    func humanRigCommand(objectID: ObjectID, markers: HumanRigMarkers, name: String? = nil, meshWorldMatrix: simd_double4x4? = nil, work: WeightWork? = nil,
                         progress: (@Sendable (Double) -> Void)? = nil) throws -> (command: DocumentCommand, skeletonID: SkeletonID, weights: ShapeWeights) {
        guard let object = objects[objectID], let data = object.kind.meshData, let mesh = meshes[data.meshID] else {
            throw PolyCoreError.invalidOperation("Select the mesh of a body first.")
        }
        guard data.skinBinding == nil else {
            throw PolyCoreError.invalidOperation("“\(object.name)” already follows an armature. Unbind it before adding a human rig.")
        }
        let taken = Set(skeletons.values.map(\.name)), base = name ?? "\(object.name) Rig"
        var title = base, number = 2
        while taken.contains(title) { title = "\(base) \(number)"; number += 1 }
        var rig = try markers.skeleton(name: title)
        let meshWorld = meshWorldMatrix ?? worldMatrix(objectID: objectID)
        let weights = try HeatWeights.solve(mesh: mesh, meshWorldMatrix: meshWorld, skeleton: rig, work: work, progress: progress)
        // From here on the body takes its bones along.
        rig.carrier = (try? ChildOfInverse(targetWorld: meshWorld)).map { RigCarrier(objectID: objectID, inverse: $0) }
        return (.batch(commands: [
            .requireRevision(documentID: documentID, revision: revision),
            .createSkeleton(skeleton: rig),
            .bindMeshToSkeleton(objectID: objectID, binding: weights.binding)
        ], label: "Add Human Rig"), rig.id, weights)
    }
}
