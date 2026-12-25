import Foundation
import PolyCore
import simd

/// The side of a figure's own waist, with the clothes on it, where a hand can rest.
struct HandResting {
    typealias V = SIMD3<Double>
    typealias Triangle = HandObstacle.Triangle

    /// One mesh that follows the trunk: its places at rest, or in the space of what carries it.
    private struct Layer {
        var points: [V], pulls: [VertexSkinInfluence], faces: [SIMD3<Int>], carried: ObjectID?, isSkin: Bool
    }

    private let rig: SkeletonResource, body: HumanBones, unbind: [simd_double4x4]
    private var layers = [Layer]()

    init?(_ rig: SkeletonResource, in scene: DocumentSnapshot) throws {
        self.rig = rig
        body = try HumanBones(rig)
        let rest = rig.restWorldMatrices(), index = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($1.id, $0) })
        unbind = rig.joints.map { (rest[$0.id] ?? matrix_identity_double4x4).inverse }
        // The hand looks for the trunk, so the arms and what they wear are left out.
        var arms = Set([body.left.upperArm, body.right.upperArm, body.left.shoulder, body.right.shoulder].compactMap { $0 })
        for joint in rig.joints { if let parent = joint.parentJointID, arms.contains(parent) { arms.insert(joint.id) } }
        let isArm = rig.joints.map { arms.contains($0.id) }
        guard let hips = rest[body.hips]?.transformPoint(.zero), let chest = rest[body.chest]?.transformPoint(.zero) else { return nil }
        let long = simd_distance(hips, chest), wearer = scene.character(of: rig.id)
        for id in scene.objectOrder {
            guard let object = scene.objects[id], object.hair == nil, id == wearer || object.viewportVisible, let data = object.kind.meshData, let mesh = scene.meshes[data.meshID] else { continue }
            var layer = Layer(points: [], pulls: [], faces: [], carried: nil, isSkin: id == wearer)
            if let skin = data.skinBinding {
                guard skin.skeletonID == rig.id else { continue }
                let place = scene.matrix(of: id, asSeenBy: rig)
                var at = [UInt64: Int]()
                for vertex in mesh.vertices {
                    guard let pull = skin.vertexWeights[vertex.id] else { continue }
                    let p = place.transformPoint(V(pgVec3d: vertex.position)), up = simd_dot(p - hips, body.up)
                    guard up > -1.6 * long, up < 1.6 * long, (0..<4).reduce(0, { $0 + (isArm[Int(pull.jointIndices[$1])] ? Double(pull.weights[$1]) : 0) }) < 0.3 else { continue }
                    at[vertex.id] = layer.points.count
                    layer.points.append(p)
                    layer.pulls.append(pull)
                }
                layer.faces = Self.faces(of: mesh, at)
            } else {
                // A belt or a bodice that hangs on a bone of the trunk.
                guard let bone = Self.bone(carrying: id, in: scene), bone.skeletonID == rig.id, index[bone.jointID] != nil, !arms.contains(bone.jointID) else { continue }
                layer.carried = id
                layer.points = mesh.vertices.map { V(pgVec3d: $0.position) }
                layer.faces = Self.faces(of: mesh, Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) }))
            }
            if !layer.faces.isEmpty { layers.append(layer) }
        }
        guard layers.contains(where: \.isSkin) else { return nil }
    }

    private static func faces(of mesh: MeshHandle, _ at: [UInt64: Int]) -> [SIMD3<Int>] {
        let corners = mesh.corners
        return mesh.faces.flatMap { face -> [SIMD3<Int>] in
            let ring = (0..<Int(face.cornerCount)).compactMap { at[corners[Int(face.cornerStart) + $0].vertexID] }
            guard ring.count == Int(face.cornerCount), ring.count > 2 else { return [] }
            return (1..<(ring.count - 1)).map { SIMD3(ring[0], ring[$0], ring[$0 + 1]) }
        }
    }

    private static func bone(carrying id: ObjectID, in scene: DocumentSnapshot) -> BoneLink? {
        var now: ObjectID? = id
        for _ in 0..<64 {
            guard let object = now.flatMap({ scene.objects[$0] }) else { return nil }
            if let found = object.constraints.last(where: { $0.enabled && $0.influence > 0 && $0.kind.attachment != nil }) { return found.kind.attachment!.bone }
            now = object.parentID
        }
        return nil
    }

    /// Where the hand goes in one moment, in the armature's own space.
    struct Spot {
        /// The space of the hand as a matrix, and where the elbow points.
        var hand: simd_double4x4, elbow: V
        /// The surface around it, for the fingers.
        var surface: [Triangle]
    }

    /// The palm lies on the side of the waist, just above the hip bone. The fingers point forward and a little down, the thumb goes up and to the back.
    func spot(for hand: HandBones, _ shown: BoneAttachmentMotion.Shown) throws -> Spot? {
        let solved = try shown.skeleton(rig.id), own = rig.place(in: shown.plan.matrices)?.inverse
        func world(_ id: JointID) -> simd_double4x4 { let m = solved.jointWorldMatrices[id] ?? matrix_identity_double4x4; return own.map { $0 * m } ?? m }
        let bones = zip(rig.joints, unbind).map { world($0.id) * $1 }
        let sheets = layers.map { layer -> (isSkin: Bool, triangles: [Triangle]) in
            let points: [V]
            if let id = layer.carried, let place = shown.plan.matrices[id] {
                let m = own.map { $0 * place } ?? place
                points = layer.points.map(m.transformPoint)
            } else {
                points = zip(layer.points, layer.pulls).map { p, pull in
                    (0..<4).reduce(V.zero) { sum, k in pull.weights[k] > 0 ? sum + bones[Int(pull.jointIndices[k])].transformPoint(p) * Double(pull.weights[k]) : sum }
                }
            }
            return (layer.isSkin, layer.faces.map { (points[$0.x], points[$0.y], points[$0.z]) })
        }
        let hips = world(body.hips).transformPoint(.zero), chest = world(body.chest).transformPoint(.zero), long = simd_distance(hips, chest)
        guard let up = (chest - hips).normalized() else { return nil }
        let hipTurn = world(body.hips) * (rig.restWorldMatrices()[body.hips] ?? matrix_identity_double4x4).inverse
        let front = hipTurn.transformDirection(body.forward)
        guard let forward = (front - up * simd_dot(front, up)).normalized() else { return nil }
        let out = simd_cross(up, forward) * (simd_dot(simd_cross(body.up, body.forward), body.side) < 0 ? -1 : 1) * (hand.isLeft ? 1 : -1)
        let reach = long * 1.6, loose = hand.unit * 0.9
        /// The skin, or what lies close on it. A wide skirt or a cape gives way to a hand.
        func outside(_ height: Double, _ turn: Double) -> V? {
            let from = hips + up * height, way = out * cos(turn) + forward * sin(turn)
            func far(_ list: [Triangle]) -> [Double] { list.compactMap { Self.hit($0, from, way) }.filter { $0 < reach } }
            guard let skin = sheets.filter(\.isSkin).flatMap({ far($0.triangles) }).max() else { return nil }
            let cloth = sheets.filter { !$0.isSkin }.flatMap { far($0.triangles) }.filter { $0 > skin && $0 < skin + loose }.max()
            return from + way * (cloth ?? skin)
        }
        let height = long * Self.height, turn = Self.turn, wide = hand.unit * 0.75
        guard let middle = outside(height, turn) else { return nil }
        let step = min(0.6, wide / max(simd_distance(middle, hips + up * height), 1e-9))
        guard let a = outside(height + wide, turn), let b = outside(height - wide, turn), let c = outside(height, turn + step), let d = outside(height, turn - step), let normal = simd_cross(a - b, c - d).normalized() else { return nil }
        let away = simd_dot(normal, out) < 0 ? -normal : normal
        // Only half of a hollow is filled: flesh and leather give.
        let lift = max(0, [a, b, c, d].map { simd_dot($0 - middle, away) }.max()!) * 0.5
        let down = Self.down * .pi / 180, aim = forward * cos(down) - up * sin(down)
        guard let along = (aim - away * simd_dot(aim, away)).normalized() else { return nil }
        // The heel of the hand stands off a little, so the wrist does not press into the side.
        let tip = Quatd(axis: simd_cross(along, away).normalized() ?? up, angleRadians: -Self.heel * .pi / 180), x = tip.rotate(along), y = tip.rotate(away)
        let across = simd_cross(x, y), z = simd_dot(across, up) > 0 ? across : -across, u = hand.unit
        guard (simd_determinant(simd_double3x3(x, y, z)) > 0) == (simd_determinant(hand.axes) > 0) else { return nil }
        let palm = V(1.25, -0.40, 0) * hand.model.look.size, origin = middle + away * lift - (x * palm.x + y * palm.y) * u
        let place = simd_double4x4(columns: (SIMD4(x * u, 0), SIMD4(y * u, 0), SIMD4(z * u, 0), SIMD4(origin, 1)))
        let near = sheets.flatMap(\.triangles).filter { simd_distance($0.0, middle) < u * 7 }
        return Spot(hand: place, elbow: (out - forward * 0.45 - up * 0.1).normalized() ?? out, surface: near)
    }

    /// How high above the hips the palm lies, as a share of the way to the chest, how far to the front, in radians, and how far the fingers point down and the
    /// heel of the hand stands off, in degrees.
    static let height = 0.42, turn = -0.05, down = 9.0, heel = 8.0

    private static func hit(_ t: Triangle, _ from: V, _ way: V) -> Double? {
        let e = t.1 - t.0, f = t.2 - t.0, p = simd_cross(way, f), d = simd_dot(e, p)
        guard abs(d) > 1e-18 else { return nil }
        let q = from - t.0, u = simd_dot(q, p) / d
        guard u >= 0, u <= 1 else { return nil }
        let r = simd_cross(q, e), v = simd_dot(way, r) / d
        guard v >= 0, u + v <= 1 else { return nil }
        let s = simd_dot(f, r) / d
        return s > 0 ? s : nil
    }
}
