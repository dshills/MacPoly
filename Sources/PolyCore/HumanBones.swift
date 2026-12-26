import Foundation
import simd

/// The bones of a human armature by the part they play, and what a move has to know about the body around them.
public struct HumanBones: Sendable {
    public struct Side: Sendable {
        public var thigh, shin, foot, upperArm, forearm, hand: JointID
        public var toes, shoulder: JointID?
        /// Finger bones, and how much of a full bend each takes when the hand closes.
        public var fingers: [(JointID, Double)] = []
        /// Where every finger has bones of its own.
        public var fullHand: HandBones?
    }

    public let skeleton: SkeletonResource
    public let hips, chest, head: JointID
    public let spine, neck: JointID?
    public let left, right: Side
    /// The body's own axes in the world. `side` points to its left.
    public let side, up, forward: SIMD3<Double>

    /// Finds the parts by name: the names of Add Human Rig, and those that common character tools give.
    public init(_ rig: SkeletonResource) throws {
        var table = [String: JointID]()
        for bone in rig.joints { for key in Self.keys(bone.name) where table[key] == nil { table[key] = bone.id } }
        func find(_ part: String, _ names: [String], _ side: String = "") throws -> JointID {
            for name in names { if let id = table[side + name] { return id } }
            let title = side.isEmpty ? part : "\(side == "l" ? "left" : "right") \(part)"
            throw PolyCoreError.invalidOperation("“\(rig.name)” has no \(title) bone, so ready moves do not fit it. Use Add Human Rig, or name its bones Hips, Chest, Head, Thigh.L, Shin.L, Foot.L, Upper Arm.L, Forearm.L and Hand.L, and the same with .R.")
        }
        func body(_ s: String) throws -> Side {
            Side(thigh: try find("thigh", ["thigh", "upleg", "upperleg"], s), shin: try find("shin", ["shin", "calf", "lowerleg", "leg"], s),
                 foot: try find("foot", ["foot", "ankle"], s), upperArm: try find("upper arm", ["upperarm", "arm"], s),
                 forearm: try find("forearm", ["forearm", "lowerarm"], s), hand: try find("hand", ["hand", "wrist"], s),
                 toes: try? find("toes", ["toes", "toebase", "toe", "ball"], s), shoulder: try? find("shoulder", ["shoulder", "clavicle", "collar"], s))
        }
        skeleton = rig
        hips = try find("hips", ["hips", "pelvis", "hip"])
        chest = try find("chest", ["chest", "spine2", "upperchest", "spine03", "spine1", "spine"])
        head = try find("head", ["head"])
        let back = try? find("spine", ["spine", "spine01", "spine1"])
        spine = back == chest ? nil : back
        neck = try? find("neck", ["neck", "neck01"])
        var both = [try body("l"), try body("r")]
        // Everything below the hand is a finger. A thumb closes over the others and bends less.
        for i in 0..<2 {
            var under = Set([both[i].hand])
            for _ in 0..<6 { for bone in rig.joints { if let parent = bone.parentJointID, under.contains(parent) { under.insert(bone.id) } } }
            under.remove(both[i].hand)
            both[i].fingers = rig.joints.filter { under.contains($0.id) }.map { ($0.id, $0.name.lowercased().contains("thumb") ? 0.45 : 1) }
            both[i].fullHand = HandBones(rig, hand: both[i].hand, isLeft: i == 0)
        }
        left = both[0]
        right = both[1]

        let worlds = rig.restWorldMatrices()
        func place(_ id: JointID) -> SIMD3<Double> { worlds[id]?.transformPoint(.zero) ?? .zero }
        up = [0, 1, 0]
        var across = place(left.thigh) - place(right.thigh)
        across.y = 0
        guard let x = across.normalized(), place(head).y > place(hips).y, place(hips).y > place(left.foot).y else {
            throw PolyCoreError.invalidOperation("“\(rig.name)” does not stand upright at rest, so ready moves do not fit it.")
        }
        // A rig that is straight but for rounding keeps clean axes.
        side = abs(x.x) > 0.999999 ? [x.x < 0 ? -1 : 1, 0, 0] : x
        forward = simd_cross(side, up)
    }

    public func side(isLeft: Bool) -> Side { isLeft ? left : right }

    /// “mixamorig:LeftUpLeg”, “upperarm_l” and “Upper Arm.L” become a side and a plain word.
    private static func keys(_ name: String) -> [String] {
        let bare = name.split(separator: ":").last.map(String.init) ?? name
        var word = bare.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." || $0 == " " }
        var side = ""
        for (ending, mark) in [("_l", "l"), (".l", "l"), (" l", "l"), ("_r", "r"), (".r", "r"), (" r", "r")] where word.hasSuffix(ending) {
            side = mark
            word.removeLast(2)
        }
        for (start, mark) in [("left", "l"), ("right", "r")] where side.isEmpty && word.hasPrefix(start) {
            side = mark
            word.removeFirst(start.count)
        }
        return [side + word.filter { $0.isLetter || $0.isNumber }]
    }
}

/// The sizes of one body, from its bones and from the meshes that follow them. Every move is built from these.
public struct BodyMeasure: Sendable, Equatable {
    /// Hip joint to ankle along the bones, and shoulder joint to wrist.
    public var leg, arm: Double
    /// Height of the floor the body stands on at rest.
    public var floor: Double
    /// How far the shoe reaches behind the ankle, and in front of it.
    public var heel, toe: Double
    /// How far the wrist has to stay outside the shoulder joint, so that a hanging hand clears the body.
    public var clearance: Double
    /// Space for a swinging hand beside layered skirts. Standing poses use clearance alone.
    var strideClearance = 0.0
    /// Wrist to fingertips.
    public var hand: Double
    /// From the middle of a thigh to its front and to its back. Hands lie on the one when a figure sits, and the seat touches the other.
    public var thighFront, thighBack: Double
    /// How far the head reaches to the side of its middle, and how far a shoulder joint is from there.
    public var headSide, shoulderSide: Double

    public init(_ body: HumanBones, in scene: DocumentSnapshot? = nil) {
        let rig = body.skeleton, worlds = rig.restWorldMatrices()
        func place(_ id: JointID) -> SIMD3<Double> { worlds[id]?.transformPoint(.zero) ?? .zero }
        let l = body.left, hip = place(l.thigh), knee = place(l.shin), ankle = place(l.foot)
        let shoulder = place(l.upperArm), elbow = place(l.forearm), wrist = place(l.hand)
        leg = simd_distance(hip, knee) + simd_distance(knee, ankle)
        arm = simd_distance(shoulder, elbow) + simd_distance(elbow, wrist)
        // Without a mesh, a foot like that of Add Human Rig.
        let length = rig.joints.first { $0.id == l.foot }?.boneLength ?? leg * 0.12
        floor = ankle.y - leg * 0.1
        heel = length * 0.55
        toe = length * 1.6
        clearance = arm * 0.10
        self.hand = arm * 0.33
        thighFront = leg * 0.10
        thighBack = leg * 0.10
        headSide = arm * 0.18
        shoulderSide = abs(simd_dot(shoulder - place(body.head), body.side))

        var soles = [SIMD3<Double>](), sides = [(width: Double, height: Double)](), hand = 0.0, reach = 0.0, thigh = (front: 0.0, back: 0.0), face = 0.0
        let index = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($0.element.id, $0.offset) })
        let held = Set(([l.hand] + l.fingers.map(\.0)).compactMap { index[$0] }), along = (wrist - elbow).normalized() ?? body.side
        let feet = Set([l.foot, l.toes].compactMap { $0.flatMap { index[$0] } }), hands = index[l.hand]
        let upper = knee - hip, legs = index[l.thigh], skull = index[body.head]
        let trunk = Set([body.hips, body.spine, body.chest, l.thigh, body.right.thigh].compactMap { $0.flatMap { index[$0] } })
        let centre = place(body.hips)
        let shoulderWidth = abs(simd_dot(shoulder - centre, body.side))
        var layers = 0, skirtWidth = 0.0
        for object in scene?.objects.values.sorted(by: { $0.id < $1.id }) ?? [] {
            guard object.hair == nil, object.garment == nil, object.strap == nil, let data = object.kind.meshData, let skin = data.skinBinding, skin.skeletonID == rig.id, let mesh = scene?.meshes[data.meshID] else { continue }
            let world = scene?.matrix(of: object.id, asSeenBy: rig) ?? matrix_identity_double4x4
            if let cloth = object.ruffle {
                guard cloth.place == .waist else { continue }
                // The fingers hang below the wrist. Only measure the portion
                // they can reach so a wide hem does not force a T-pose.
                var edge = 0.0
                for vertex in mesh.vertices {
                    let p = world.transformPoint(SIMD3(pgVec3d: vertex.position))
                    let drop = simd_dot(shoulder - p, body.up)
                    if drop >= arm*0.45 && drop <= arm*1.22 {
                        edge = max(edge, abs(simd_dot(p - centre, body.side)))
                    }
                }
                if edge > 0 {
                    layers += 1
                    skirtWidth = max(skirtWidth, min(arm*0.55, edge - shoulderWidth + arm*0.08))
                    clearance = max(clearance, skirtWidth)
                }
                continue
            }
            for vertex in mesh.vertices {
                guard let pull = skin.vertexWeights[vertex.id] else { continue }
                let strongest = (0..<4).max { pull.weights[$0] < pull.weights[$1] } ?? 0, owner = Int(pull.jointIndices[strongest])
                let p = world.transformPoint(SIMD3(pgVec3d: vertex.position))
                if feet.contains(owner) { soles.append(p) }
                if held.contains(owner), simd_distance(p, wrist) < arm * 0.6 { reach = max(reach, simd_dot(p - wrist, along)) }
                if owner == hands { hand = max(hand, abs(simd_dot(p - wrist, body.up)), abs(simd_dot(p - wrist, body.forward))) }
                if owner == skull { face = max(face, abs(simd_dot(p - place(body.head), body.side))) }
                if owner == legs {
                    let share = simd_dot(p - hip, upper) / simd_length_squared(upper), depth = simd_dot(p - hip - upper * share, body.forward)
                    if (0.3...0.8).contains(share) { thigh = (max(thigh.front, depth), max(thigh.back, -depth)) }
                }
                if trunk.contains(owner) { sides.append((abs(simd_dot(p - shoulder, body.side) + simd_dot(shoulder - place(body.hips), body.side)), p.y)) }
            }
        }
        if reach > arm * 0.05 { self.hand = reach }
        if layers > 1 {
            // The train can pass the fingertips as the hips and shoulders turn
            // opposite ways. Scale the margin down for narrow skirts and short hands.
            strideClearance = skirtWidth + min(skirtWidth * 0.14, self.hand * 0.27)
        }
        if face > 0 { headSide = face }
        if thigh.front > leg * 0.02 { thighFront = thigh.front }
        if thigh.back > leg * 0.02 { thighBack = thigh.back }
        if let low = soles.map(\.y).min() {
            floor = low
            let flat = soles.filter { $0.y < low + leg * 0.06 }.map { simd_dot($0 - ankle, body.forward) }
            heel = max(leg * 0.01, -(flat.min() ?? -heel))
            toe = max(leg * 0.02, flat.max() ?? toe)
        }
        // The widest part of the body between the elbow and the fingertips of a hanging arm.
        let wide = sides.filter { $0.height < shoulder.y - arm * 0.45 && $0.height > shoulder.y - arm * 1.25 }.map(\.width).max() ?? 0
        clearance = max(clearance, wide + hand * 0.8 - shoulderWidth)
    }
}
