import Foundation
import simd

/// A four-legged animal from a few settings: one closed body from the nose to the paws, with bones and exact weights.
/// The dog, the horse and the deer are the same body with other numbers, so everything between them can be made too.
public struct AnimalBody: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, CaseIterable, Codable, Identifiable {
        case dog, horse, deer
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    public enum Part: String, Sendable, CaseIterable, Codable, CodingKeyRepresentable {
        case coat, belly, hair, feet, nose, eyes, earFur, horn
        public var title: String { self == .earFur ? "Ears" : self == .horn ? "Antlers" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        var roughness: Double { self == .eyes ? 0.18 : self == .nose ? 0.42 : self == .feet || self == .horn ? 0.6 : 0.85 }
    }

    /// Everything that can be set. Lengths are shares of the shoulder height.
    public struct Shape: Sendable, Hashable, Codable {
        /// From the hip joint to the shoulder joint.
        public var length: Double
        /// From the floor to the elbow, which is about where the chest ends.
        public var legs: Double
        public var neck: Double
        /// How steeply the neck stands, in degrees above level.
        public var neckAngle: Double
        public var head: Double
        /// How far the nose points down, in degrees.
        public var headAngle: Double
        /// The share of the head in front of the eyes.
        public var snout: Double
        public var ears: Double, tail: Double
        /// How thick the tail is. 1 is as a dog has it.
        public var tailWidth: Double
        /// How far the tail points down, in degrees.
        public var tailAngle: Double
        /// 1 is an ordinary build. Bigger is broader and thicker.
        public var width: Double
        /// How high the wrist of the front leg and the heel of the hind leg are, as a share of the leg.
        public var cannon: Double
        /// Zero gives broad paws, one gives slim hooves.
        public var hooves: Bool
        public var mane: Bool, antlers: Bool
    }

    public var kind: Kind
    /// Meters from the floor to the top of the shoulders.
    public var height: Double
    public var shape: Shape
    /// Linear colors.
    public var colors: [Part: SIMD3<Double>]

    public init(_ kind: Kind = .dog, height: Double? = nil, shape: Shape? = nil, colors: [Part: SIMD3<Double>] = [:]) {
        self.kind = kind
        self.height = height ?? [.dog: 0.6, .horse: 1.6, .deer: 1.05][kind]!
        self.shape = shape ?? Self.ordinaryShape(kind)
        self.colors = Self.ordinaryColors(kind).merging([.horn: Self.horn]) { $1 }.merging(colors) { $1 }
    }

    static let horn = SIMD3<Double>(0.42, 0.30, 0.18)

    public static func ordinaryShape(_ kind: Kind) -> Shape {
        switch kind {
        case .dog: Shape(length: 0.76, legs: 0.45, neck: 0.25, neckAngle: 54, head: 0.46, headAngle: 16, snout: 0.42, ears: 0.17, tail: 0.46, tailWidth: 1.25, tailAngle: -28, width: 1.16, cannon: 0.40, hooves: false, mane: false, antlers: false)
        case .horse: Shape(length: 0.76, legs: 0.545, neck: 0.50, neckAngle: 44, head: 0.40, headAngle: 48, snout: 0.60, ears: 0.10, tail: 0.52, tailWidth: 1.5, tailAngle: 72, width: 1.08, cannon: 0.54, hooves: true, mane: true, antlers: false)
        case .deer: Shape(length: 0.78, legs: 0.575, neck: 0.46, neckAngle: 58, head: 0.31, headAngle: 28, snout: 0.52, ears: 0.17, tail: 0.14, tailWidth: 1.1, tailAngle: 55, width: 0.86, cannon: 0.56, hooves: true, mane: false, antlers: true)
        }
    }

    public static func ordinaryColors(_ kind: Kind) -> [Part: SIMD3<Double>] {
        switch kind {
        case .dog: [.coat: [0.46, 0.20, 0.065], .belly: [0.72, 0.52, 0.32], .hair: [0.30, 0.12, 0.04], .feet: [0.66, 0.46, 0.28], .nose: [0.02, 0.018, 0.02], .eyes: [0.012, 0.010, 0.010], .earFur: [0.24, 0.095, 0.035]]
        case .horse: [.coat: [0.26, 0.085, 0.030], .belly: [0.24, 0.078, 0.028], .hair: [0.022, 0.014, 0.012], .feet: [0.045, 0.035, 0.030], .nose: [0.075, 0.035, 0.025], .eyes: [0.010, 0.008, 0.008], .earFur: [0.20, 0.065, 0.024]]
        case .deer: [.coat: [0.36, 0.155, 0.055], .belly: [0.62, 0.45, 0.30], .hair: [0.30, 0.13, 0.05], .feet: [0.040, 0.030, 0.026], .nose: [0.022, 0.018, 0.018], .eyes: [0.010, 0.008, 0.008], .earFur: [0.28, 0.12, 0.05]]
        }
    }

    /// What has to change before a body can be made, in words.
    public var problem: String? {
        let s = shape
        for (value, range, what) in [(height, 0.12...20, "The height goes from 0.12 to 20 meters."), (s.length, 0.5...1.4, "The length goes from 0.5 to 1.4 of the height."),
                                     (s.legs, 0.32...0.68, "The legs take 0.32 to 0.68 of the height."), (s.neck, 0.12...0.9, "The neck goes from 0.12 to 0.9 of the height."),
                                     (s.neckAngle, 0...80, "The neck stands 0 to 80 degrees above level."), (s.head, 0.18...0.6, "The head takes 0.18 to 0.6 of the height."),
                                     (s.headAngle, -20...75, "The nose points down by -20 to 75 degrees."), (s.snout, 0.25...0.7, "The snout takes 0.25 to 0.7 of the head."),
                                     (s.ears, 0.03...0.45, "The ears go from 0.03 to 0.45 of the height."), (s.tail, 0.05...1, "The tail goes from 0.05 to 1 of the height."),
                                     (s.tailWidth, 0.3...3, "The width of the tail goes from 0.3 to 3."), (s.tailAngle, -80...85, "The tail points down by -80 to 85 degrees."),
                                     (s.width, 0.6...1.8, "The width goes from 0.6 to 1.8."), (s.cannon, 0.3...0.65, "The cannon goes from 0.3 to 0.65 of the leg.")] where !range.contains(value) { return what }
        guard colors.values.allSatisfy({ $0.isFinite && $0.min() >= 0 && $0.max() <= 1 }) else { return "Color values go from 0 to 1." }
        return nil
    }

    public struct Made: Sendable {
        public let mesh: MeshHandle
        public let skeleton: SkeletonResource
        public let binding: MeshSkinBinding
        /// The part of the animal in each material slot.
        public let slots: [Part]
    }

    /// Where the joints rest, in meters. The animal stands on the floor at zero and looks along +Z. Limbs are the left ones.
    struct Joints {
        var hips, spine, chest, withers, neck, neckMiddle, head, nose: SIMD3<Double>
        var hip, knee, heel, hindBall, hindTip: SIMD3<Double>
        var shoulder, elbow, wrist, frontBall, frontTip: SIMD3<Double>
        var tail: [SIMD3<Double>]
    }

    func joints() -> Joints {
        let s = shape, h = height, half = s.length / 2, deep = 1 - s.legs
        func at(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Double> { [x * h, y * h, z * h] }
        let ball = s.hooves ? 0.075 : 0.035, tip = s.hooves ? 0.055 : 0.085
        let wide = s.width, frontX = 0.082 * wide, hindX = 0.088 * wide
        let turn = s.neckAngle * .pi / 180, neck = SIMD3(0, 0.84, half + 0.035), reach = SIMD3(0, sin(turn), cos(turn)) * s.neck
        let nod = s.headAngle * .pi / 180, head = neck + reach, nose = head + SIMD3(0, -sin(nod), cos(nod)) * s.head * 0.78
        let drop = s.tailAngle * .pi / 180, root = SIMD3(0, 0.91, -half - 0.12), way = SIMD3(0, -sin(drop), -cos(drop)) * s.tail
        return Joints(hips: at(0, 0.88, -half - 0.02), spine: at(0, 0.90, -half + s.length * 0.36), chest: at(0, 0.89, half - s.length * 0.32), withers: at(frontX * 0.55, 0.95, half - 0.07),
                      neck: neck * h, neckMiddle: (neck + reach * 0.5) * h, head: head * h, nose: nose * h,
                      hip: at(hindX * 0.8, s.legs + deep * 0.56, -half), knee: at(hindX * 1.05, s.legs * 0.99, -half + 0.085), heel: at(hindX, s.legs * (s.cannon + 0.07), -half - 0.105),
                      hindBall: at(hindX, ball, -half - 0.055), hindTip: at(hindX, 0, -half - 0.055 + tip),
                      shoulder: at(frontX, s.legs + deep * 0.36, half + 0.045), elbow: at(frontX, s.legs, half - 0.065), wrist: at(frontX, s.legs * s.cannon, half - 0.050),
                      frontBall: at(frontX, ball, half - 0.045), frontTip: at(frontX, 0, half - 0.045 + tip),
                      tail: (0...3).map { (root + way * Double($0) / 3) * h })
    }

    func skeleton(name: String, _ j: Joints) throws -> SkeletonResource {
        var joints = [JointNode](), worlds = [JointID: simd_double4x4]()
        /// Y runs along the bone, and X stays across the animal, so that every bone bends about its X.
        @discardableResult
        func bone(_ name: String, _ from: SIMD3<Double>, _ to: SIMD3<Double>, _ parent: JointID?) throws -> JointID {
            let y = simd_normalize(to - from), x = simd_normalize(SIMD3(1, 0, 0) - y * y.x)
            let world = Transform(translation: from, rotation: .fromRotationMatrix(simd_double3x3(columns: (x, y, simd_cross(x, y))))).matrix
            let above = parent.flatMap { worlds[$0] } ?? matrix_identity_double4x4
            var rest = try Transform.decompose(matrix: above.inverse * world)
            rest.scale = .one
            let node = JointNode(name: name, parentJointID: parent, restLocalTransform: rest, boneLength: simd_distance(from, to))
            joints.append(node)
            worlds[node.id] = above * rest.matrix
            return node.id
        }
        let hips = try bone("Hips", j.hips, j.spine, nil), spine = try bone("Spine", j.spine, j.chest, hips), chest = try bone("Chest", j.chest, j.neck, spine)
        let neck = try bone("Neck", j.neck, j.neckMiddle, chest), upper = try bone("Neck Top", j.neckMiddle, j.head, neck), head = try bone("Head", j.head, j.nose, upper)
        var tail = hips
        for i in 0..<3 { tail = try bone("Tail \(i + 1)", j.tail[i], j.tail[i + 1], tail) }
        let ear = ears(j)
        for (flip, side) in [(1.0, "L"), (-1.0, "R")] {
            func own(_ p: SIMD3<Double>) -> SIMD3<Double> { [p.x * flip, p.y, p.z] }
            func limb(_ parent: JointID, _ parts: [(String, SIMD3<Double>)], _ tip: SIMD3<Double>) throws {
                var above = parent
                for (i, part) in parts.enumerated() { above = try bone(part.0 + "." + side, own(part.1), own(i + 1 < parts.count ? parts[i + 1].1 : tip), above) }
            }
            try limb(hips, [("Hind Thigh", j.hip), ("Hind Shin", j.knee), ("Hind Foot", j.heel), ("Hind Toes", j.hindBall)], j.hindTip)
            try limb(chest, [("Shoulder Blade", j.withers), ("Front Upper Leg", j.shoulder), ("Front Lower Leg", j.elbow), ("Front Foot", j.wrist), ("Front Toes", j.frontBall)], j.frontTip)
            try bone("Ear." + side, own(ear.root), own(ear.tip), head)
        }
        var rig = SkeletonResource(name: name, joints: joints)
        rig.recomputeInverseBindMatrices()
        rig.rigAuthoring = RigAuthoring(mode: .pose)
        // The feet are held from the heel and the wrist, as the foot of a person is from the ankle.
        for (title, end, a, b, c, natural) in [("Hind Leg", "Hind Foot", j.hip, j.knee, j.heel, 1.0), ("Front Leg", "Front Foot", j.shoulder, j.elbow, j.wrist, -1.0)] {
            let straight = simd_normalize(c - a), out = (b - a) - straight * simd_dot(b - a, straight), toward = SIMD3(0, 0, natural)
            let way = simd_normalize(simd_length(out) > 1e-6 * height && simd_dot(out, toward) > 0 ? out : toward - straight * simd_dot(toward, straight))
            let pole = a + way * (simd_distance(a, b) + simd_distance(b, c)) * 5
            for (flip, side) in [(1.0, "L"), (-1.0, "R")] {
                guard let joint = joints.first(where: { $0.name == end + "." + side }) else { continue }
                rig.ikConstraints.append(IKConstraint(name: title + "." + side, endEffectorJointID: joint.id, chainLength: 2, targetWorldPosition: [c.x * flip, c.y, c.z], poleTargetPosition: [pole.x * flip, pole.y, pole.z]))
            }
        }
        return rig
    }

    /// The left ear.
    private func ears(_ j: Joints) -> (root: SIMD3<Double>, tip: SIMD3<Double>, front: SIMD3<Double>) {
        let along = simd_normalize(j.nose - j.head), up = simd_cross(along, SIMD3(1, 0, 0)), size = shape.head * height
        let root = j.head + up * size * 0.16 + along * size * 0.02 + SIMD3(size * 0.15, 0, 0)
        let lean: SIMD3<Double> = kind == .deer ? [0.75, 0.65, -0.25] : [0.22, 0.95, -0.05]
        return (root, root + simd_normalize(lean) * shape.ears * height, along)
    }

    public func make(name: String, meshID: MeshID = MeshID()) throws -> Made {
        if let problem { throw PolyCoreError.invalidOperation(problem) }
        let j = joints(), rig = try skeleton(name: name, j), h = height, s = shape, w = s.width, half = s.length / 2, deep = 1 - s.legs
        let number = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($0.element.name, $0.offset) })
        typealias Pull = [(String, Double)]
        var points = [SIMD3<Double>](), pulls = [Pull](), faces = [[Int]](), parts = [Part]()
        func add(_ p: SIMD3<Double>, _ pull: Pull) -> Int { points.append(p); pulls.append(pull); return points.count - 1 }
        func face(_ corners: [Int], _ part: Part) { faces.append(corners); parts.append(part) }
        func wall(_ a: [Int], _ b: [Int], skip: Set<Int> = [], _ part: (Int) -> Part) {
            for k in a.indices where !skip.contains(k) { let n = (k + 1) % a.count; face([a[k], a[n], b[n], b[k]], part(k)) }
        }

        // Rings of ten around the trunk, the neck and the head: the top first, then down the animal's left side.
        let ten = 10
        /// `tilt` leans the ring: 0 stands upright across the back, 90 lies flat.
        func ring(_ center: SIMD3<Double>, up: Double, down: Double, wide: Double, tilt: Double = 0, square: Double = 0, _ pull: (Int) -> Pull) -> [Int] {
            let t = tilt * .pi / 180, high = SIMD3(0, cos(t), -sin(t))
            return (0..<ten).map { k in
                let a = 2 * .pi * Double(k) / Double(ten), c = cos(a), box = 1 + square * abs(sin(2 * a))
                return add(center + high * (c > 0 ? up : down) * c * box + SIMD3(wide * sin(a) * box, 0, 0), pull(k))
            }
        }
        /// A ring of the trunk, by its top, its bottom and half its width, in shares of the height.
        func trunk(_ z: Double, _ top: Double, _ bottom: Double, _ wide: Double, _ pull: (Int) -> Pull) -> [Int] {
            let middle = bottom + (top - bottom) * 0.52
            return ring([0, middle * h, z * h], up: (top - middle) * h, down: (middle - bottom) * h, wide: wide * w * h, square: 0.05, pull)
        }
        func side(_ k: Int) -> String? { (2...4).contains(k) ? "L" : (6...8).contains(k) ? "R" : nil }
        /// The skin next to a leg goes along with it a little.
        func near(_ k: Int, _ bone: String, _ share: Double, _ rest: Pull) -> Pull {
            guard let side = side(k) else { return rest }
            let own = share * (k == 4 || k == 6 ? 1 : k == 3 || k == 7 ? 0.75 : 0.4)
            return rest.map { ($0.0, $0.1 * (1 - own)) } + [(bone + "." + side, own)]
        }
        let hipZ = -half, shoulderZ = half, tuck = s.hooves ? 0.16 : 0.24
        let rump = trunk(hipZ - 0.155, 0.885, s.legs + deep * 0.60, 0.050) { _ in [("Hips", 1)] }
        let r0 = trunk(hipZ - 0.120, 0.955, s.legs + deep * 0.40, 0.098) { near($0, "Hind Thigh", 0.25, [("Hips", 1)]) }
        let r1 = trunk(hipZ - 0.055, 0.985, s.legs + deep * 0.28, 0.132) { near($0, "Hind Thigh", 0.45, [("Hips", 1)]) }
        let r2 = trunk(hipZ + 0.120, 0.985, s.legs + deep * 0.24, 0.128) { near($0, "Hind Thigh", 0.35, [("Hips", 0.75), ("Spine", 0.25)]) }
        let r3 = trunk(-0.02 * s.length, 0.965, s.legs + deep * tuck * 0.72, 0.126) { _ in [("Hips", 0.15), ("Spine", 0.75), ("Chest", 0.10)] }
        let r4 = trunk(shoulderZ - 0.235, 0.975, s.legs + deep * 0.02, 0.142) { _ in [("Spine", 0.35), ("Chest", 0.65)] }
        let r5 = trunk(shoulderZ - 0.120, 1.0, s.legs - deep * 0.02, 0.136) { near($0, "Front Upper Leg", 0.35, near($0, "Shoulder Blade", 0.5, [("Chest", 1)])) }
        let r6 = trunk(shoulderZ + 0.050, 0.985, s.legs + deep * 0.07, 0.120) { near($0, "Front Upper Leg", 0.35, near($0, "Shoulder Blade", 0.5, [("Chest", 1)])) }
        let steep = s.neckAngle, along = simd_normalize(j.head - j.neck), thick = 0.5 + 0.5 * min(1, s.neck / 0.45), base = 0.128 * thick.squareRoot() * w.squareRoot() * h
        // The rings turn from upright to square with the neck.
        // A steep neck starts farther forward, so that its first ring stays clear of the chest.
        let lean = steep * 0.5, ahead = (shoulderZ + 0.066) * h + sin(lean * .pi / 180) * base * 1.10
        var start = j.neck + along * h * 0.045 + SIMD3(0, -0.035 * h, 0)
        start.z = max(start.z, ahead)
        let n0 = ring(start, up: base * 1.10, down: base * 1.42, wide: base * 0.80, tilt: lean) { _ in [("Chest", 0.6), ("Neck", 0.4)] }
        let n1 = ring(j.neck + (j.head - j.neck) * 0.50, up: base * 0.76, down: base * 0.80, wide: base * 0.54, tilt: steep * 0.95) { _ in [("Neck", 0.5), ("Neck Top", 0.5)] }
        // The head, square with its own line.
        let size = s.head * h, look = simd_normalize(j.nose - j.head), nod = -s.headAngle, eyeAt = 1 - s.snout
        func skull(_ t: Double, _ up: Double, _ down: Double, _ wide: Double, tilt: Double? = nil, square: Double = 0, _ pull: Pull = [("Head", 1)]) -> [Int] {
            ring(j.head + look * size * (t - 0.22), up: up * size, down: down * size, wide: wide * size, tilt: tilt ?? nod, square: square) { _ in pull }
        }
        let slim = s.hooves ? 0.84 : 1.0, jaw = s.hooves ? 1.0 : 1.22
        let n2 = ring(j.head - along * size * 0.16 - SIMD3(0, 0.02 * size, 0), up: size * 0.17, down: size * 0.20, wide: size * 0.155 * slim, tilt: steep * 0.62 + nod * 0.30) { _ in [("Neck Top", 0.65), ("Head", 0.35)] }
        let h0 = skull(0.20, 0.205, 0.215, 0.195 * slim, tilt: nod * 0.7 + steep * 0.12)
        let h1 = skull(eyeAt * 0.86, 0.200, 0.195, 0.200 * slim, square: 0.04)
        let h2 = skull(eyeAt + 0.09, 0.118, 0.185, 0.125 * slim * jaw, square: 0.08)
        let h3 = skull(0.93, 0.085 * jaw, 0.125 * jaw, 0.092 * slim * jaw, square: 0.10)
        let h4 = skull(1.0, 0.050 * jaw, 0.085 * jaw, 0.058 * slim * jaw, square: 0.08)
        let sleeves: Set = [2, 3, 6, 7], pale: Set = [4, 5]
        func coat(_ k: Int) -> Part { pale.contains(k) ? .belly : .coat }
        face(rump, .coat)
        wall(rump, r0) { _ in .coat }
        wall(r0, r1, coat)
        wall(r1, r2, skip: sleeves, coat)
        wall(r2, r3, coat)
        wall(r3, r4, coat)
        wall(r4, r5, coat)
        wall(r5, r6, skip: sleeves, coat)
        wall(r6, n0, coat)
        wall(n0, n1, coat)
        wall(n1, n2, coat)
        wall(n2, h0, coat)
        wall(h0, h1, coat)
        wall(h1, h2, coat)
        wall(h2, h3) { [3, 4, 5, 6].contains($0) ? .belly : .coat }
        wall(h3, h4) { _ in s.hooves ? .nose : .belly }
        face(h4, .nose)
        if !s.hooves {
            // A nose sits on the end of the snout.
            let tip = j.head + look * size * 0.785, up = simd_cross(look, SIMD3(1, 0, 0)), r = size * 0.042
            func square(_ out: Double, _ grow: Double) -> [Int] { [(-1.0, -0.7), (1, -0.7), (1, 0.9), (-1, 0.9)].map { add(tip + look * out * size + (SIMD3(1, 0, 0) * $0.0 + up * $0.1) * r * grow + up * size * 0.030, [("Head", 1)]) } }
            let a = square(-0.05, 1), b = square(0.022, 1), c = square(0.036, 0.6)
            face(a, .nose); wall(a, b) { _ in .nose }; wall(b, c) { _ in .nose }; face(c, .nose)
        }

        for (flip, name) in [(1.0, "L"), (-1.0, "R")] {
            func own(_ p: SIMD3<Double>) -> SIMD3<Double> { [p.x * flip, p.y, p.z] }
            /// Six corners around a leg: outside behind, behind, inside behind, inside in front, in front, outside in front.
            func cuff(_ c: SIMD3<Double>, _ rx: Double, _ rz: Double, tilt: Double = 0, _ pull: Pull) -> [Int] {
                [330.0, 270, 210, 150, 90, 30].map { d in
                    let a = d * .pi / 180, t = tilt * .pi / 180, z = sin(a) * rz * h
                    return add(own(c + [cos(a) * rx * h * 1.1, -z * sin(t), z * cos(t)]), pull.map { ($0.0 + "." + name, $0.1) })
                }
            }
            func mouth(_ a: [Int], _ b: [Int]) -> [Int] { flip > 0 ? [a[2], a[3], a[4], b[4], b[3], b[2]] : [a[8], a[7], a[6], b[6], b[7], b[8]] }
            func leg(_ rows: [([Int], Part)], from first: [Int], ball: SIMD3<Double>, tip: SIMD3<Double>, toes: String) {
                var last = first
                for (row, part) in rows { wall(last, row) { _ in part }; last = row }
                // The paw or the hoof. Everything that touches the floor follows the toes alone.
                let long = (tip.z - ball.z) / h, only: Pull = [(toes, 1)]
                func sole(_ y: Double, _ grow: Double, _ z: Double) -> [Int] {
                    cuff([ball.x, y * h, ball.z + (long * 0.25 + z) * h], (s.hooves ? 0.038 : 0.054) * grow * bulk, long * 0.75 * grow, only)
                }
                let top = sole(s.hooves ? 0.052 : 0.040, s.hooves ? 0.80 : 0.98, s.hooves ? -0.012 : -0.004), low = sole(0, 1, 0)
                wall(last, top) { _ in s.hooves ? .coat : .feet }
                wall(top, low) { _ in .feet }
                face([low[0], low[1], low[2], low[3]], .feet)
                face([low[0], low[3], low[4], low[5]], .feet)
            }
            func between(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ t: Double) -> SIMD3<Double> { a + (b - a) * t }
            let bulk = w.squareRoot(), bone = (s.hooves ? 0.88 : 1.22) * bulk
            leg([
                (cuff(between(j.hip, j.knee, 0.52) + [0.012 * h, 0, -0.018 * h], 0.062 * bulk, 0.108 * bulk, tilt: 12, [("Hind Thigh", 1)]), .coat),
                (cuff(j.knee + [0, -0.012 * h, -0.022 * h], 0.047 * bulk, 0.072 * bulk, tilt: 24, [("Hind Thigh", 0.5), ("Hind Shin", 0.5)]), .coat),
                (cuff(between(j.knee, j.heel, 0.52), 0.036 * bone, 0.046 * bone, tilt: 26, [("Hind Shin", 1)]), .coat),
                (cuff(j.heel + [0, 0.004 * h, 0.004 * h], 0.027 * bone, 0.038 * bone, tilt: -14, [("Hind Shin", 0.5), ("Hind Foot", 0.5)]), .coat),
                (cuff(between(j.heel, j.hindBall, 0.45), 0.024 * bone, 0.028 * bone, tilt: -8, [("Hind Foot", 1)]), .coat),
                (cuff(j.hindBall + [0, 0.014 * h, 0], 0.028 * bone, 0.032 * bone, [("Hind Foot", 0.6), ("Hind Toes", 0.4)]), s.hooves ? .coat : .feet)
            ], from: mouth(r1, r2), ball: j.hindBall, tip: j.hindTip, toes: "Hind Toes")
            leg([
                (cuff(j.elbow + [0.004 * h, -0.034 * h, 0.020 * h], 0.046 * bulk, 0.066 * bulk, tilt: -10, [("Front Upper Leg", 0.6), ("Front Lower Leg", 0.3), ("Shoulder Blade", 0.1)]), .coat),
                (cuff(j.elbow + [0, -0.092 * h, 0.012 * h], 0.037 * bulk, 0.047 * bulk, tilt: -6, [("Front Upper Leg", 0.1), ("Front Lower Leg", 0.9)]), .coat),
                (cuff(between(j.elbow, j.wrist, 0.64), 0.029 * bone, 0.034 * bone, [("Front Lower Leg", 1)]), .coat),
                (cuff(j.wrist, 0.027 * bone, 0.030 * bone, [("Front Lower Leg", 0.5), ("Front Foot", 0.5)]), .coat),
                (cuff(between(j.wrist, j.frontBall, 0.50), 0.023 * bone, 0.025 * bone, [("Front Foot", 1)]), .coat),
                (cuff(j.frontBall + [0, 0.014 * h, 0], 0.028 * bone, 0.031 * bone, [("Front Foot", 0.6), ("Front Toes", 0.4)]), s.hooves ? .coat : .feet)
            ], from: mouth(r5, r6), ball: j.frontBall, tip: j.frontTip, toes: "Front Toes")

            // An ear: a flat pyramid, a little open to the front.
            let ear = ears(j), up = simd_normalize(ear.tip - ear.root), out = simd_normalize(simd_cross(up, ear.front)), forth = simd_cross(out, up), broad = min(s.ears * 0.30, s.head * 0.15) * h
            func petal(_ t: Double, _ r: Double) -> [Int] {
                [(-1.0, 0.0), (0, 0.42), (1, 0), (0, -0.5)].map { add(own(ear.root + (ear.tip - ear.root) * t + (out * $0.0 + forth * $0.1) * broad * r), [("Ear." + name, 1)]) }
            }
            let foot = petal(-0.12, 0.8), middle = petal(0.42, 1), point = add(own(ear.tip), [("Ear." + name, 1)])
            face(foot, .earFur)
            wall(foot, middle) { _ in .earFur }
            for k in 0..<4 { face([middle[k], middle[(k + 1) % 4], point], .earFur) }

            // An eye on the side of the head.
            let upward = simd_cross(look, SIMD3(1, 0, 0)), spot = j.head + look * size * (eyeAt * 0.96 - 0.22) + upward * size * 0.075, r = size * 0.042, face0 = simd_normalize(SIMD3(0.86, 0, 0) + look * 0.42 + upward * 0.28)
            let e1 = simd_normalize(look - face0 * simd_dot(look, face0)), e2 = simd_cross(face0, e1), surface = spot + SIMD3(size * 0.168 * slim, 0, 0)
            func oval(_ deep: Double, _ grow: Double) -> [Int] { (0..<6).map { let a = Double($0) * .pi / 3; return add(own(surface + face0 * deep * size + (e1 * cos(a) + e2 * sin(a) * 1.05) * r * grow), [("Head", 1)]) } }
            let inside = oval(-0.05, 1), rim = oval(0.012, 1), front = oval(0.022, 0.55)
            face(inside, .eyes); wall(inside, rim) { _ in .eyes }; wall(rim, front) { _ in .eyes }; face(front, .eyes)
        }

        // The tail.
        let dir = simd_normalize(j.tail[3] - j.tail[0]), over = simd_cross(dir, SIMD3(-1, 0, 0)), hair: Part = s.mane ? .hair : .coat
        let widths = s.mane ? [0.30, 0.95, 1.10, 0.75] : [0.62, 0.85, 0.80, 0.45]
        func bushy(_ i: Int) -> [Int] {
            let c = j.tail[0] + (j.tail[3] - j.tail[0]) * (Double(i) / 3 - (i == 0 ? 0.12 : 0)), r = 0.038 * s.tailWidth * widths[i] * h
            let pull: Pull = i == 0 ? [("Hips", 0.5), ("Tail 1", 0.5)] : i == 3 ? [("Tail 3", 1)] : [("Tail \(i)", 0.5), ("Tail \(i + 1)", 0.5)]
            return (0..<6).map { let a = Double($0) * .pi / 3 + .pi / 6; return add(c + SIMD3(1, 0, 0) * cos(a) * r + over * sin(a) * r * 1.1, pull) }
        }
        let rows = (0...3).map(bushy), end = add(j.tail[3] + dir * 0.05 * h * min(1, s.tail / 0.3), [("Tail 3", 1)])
        face(rows[0], hair)
        for i in 0..<3 { wall(rows[i], rows[i + 1]) { _ in hair } }
        for k in 0..<6 { face([rows[3][k], rows[3][(k + 1) % 6], end], hair) }

        if s.mane {
            // A crest along the top of the neck, from between the ears to the shoulders.
            let stops: [(SIMD3<Double>, Pull, Double)] = [
                (points[h0[0]] + look * size * 0.10, [("Head", 1)], 0.35), (points[n2[0]], [("Neck Top", 0.65), ("Head", 0.35)], 1), (points[n1[0]], [("Neck", 0.5), ("Neck Top", 0.5)], 1.15),
                (points[n0[0]], [("Chest", 0.6), ("Neck", 0.4)], 0.95), (points[r6[0]] - SIMD3(0, 0, 0.02 * h), [("Chest", 1)], 0.2)]
            let back = simd_normalize(simd_cross(along, SIMD3(1, 0, 0)))
            let crest = stops.map { p, pull, high in
                [add(p - back * 0.035 * h + [0.022 * h, 0, 0], pull), add(p - back * 0.035 * h - [0.022 * h, 0, 0], pull), add(p + back * 0.055 * high * h - [0.012 * h, 0, 0], pull), add(p + back * 0.055 * high * h + [0.012 * h, 0, 0], pull)]
            }
            face(crest[0], .hair)
            for (a, b) in zip(crest, crest.dropFirst()) { wall(a, b) { _ in .hair } }
            face(crest[4], .hair)
        }
        if s.antlers {
            for flip in [1.0, -1.0] {
                let upward = simd_cross(look, SIMD3(1, 0, 0)), root = j.head + look * size * 0.02 + upward * size * 0.17 + SIMD3(flip * size * 0.075, 0, 0)
                /// A branch of three sides that ends in a point.
                func branch(_ path: [SIMD3<Double>], _ thick: Double) {
                    var last: [Int]?
                    for (i, p) in path.dropLast().enumerated() {
                        let way = simd_normalize(path[i + 1] - p), x = simd_normalize(simd_cross(way, [0.3, 0.2, 1])), y = simd_cross(way, x), r = thick * size * (1 - 0.55 * Double(i) / Double(path.count - 1))
                        let row = (0..<3).map { let a = Double($0) * 2 * .pi / 3; return add(p + (x * cos(a) + y * sin(a)) * r, [("Head", 1)]) }
                        if let last { wall(last, row) { _ in .horn } } else { face(row, .horn) }
                        last = row
                    }
                    let tip = add(path[path.count - 1], [("Head", 1)])
                    if let last { for k in 0..<3 { face([last[k], last[(k + 1) % 3], tip], .horn) } }
                }
                func out(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Double> { root + SIMD3(x * flip, y, z) * size }
                branch([out(0, -0.06, 0), out(0.20, 0.34, -0.16), out(0.42, 0.66, -0.10), out(0.40, 1.02, 0.08)], 0.034)
                branch([out(0.09, 0.14, -0.06), out(0.12, 0.30, 0.10), out(0.10, 0.46, 0.18)], 0.024)
                branch([out(0.30, 0.48, -0.13), out(0.32, 0.70, 0.02), out(0.27, 0.90, 0.10)], 0.022)
            }
        }

        faces = CharacterBody.facingOut(faces, points)
        let slots = Part.allCases.filter { parts.contains($0) }
        let mesh = try MeshHandle.buildFromRaw(id: meshID, positions: points, faceCornerCounts: faces.map { UInt32($0.count) }, faceVertexIndices: faces.flatMap { $0.map { UInt32($0) } },
                                               cornerUVs: nil, faceMaterialSlots: parts.map { UInt32(slots.firstIndex(of: $0) ?? 0) }).get().mesh
        var weights = [UInt64: VertexSkinInfluence]()
        for (vertex, pull) in zip(mesh.vertices, pulls) {
            var bones = SIMD4<UInt16>.zero, share = SIMD4<Float>.zero
            for (i, item) in pull.sorted(by: { $0.1 > $1.1 }).prefix(4).enumerated() {
                guard let bone = number[item.0] else { throw PolyCoreError.invalidOperation("The skeleton has no \(item.0).") }
                bones[i] = UInt16(bone)
                share[i] = Float(item.1)
            }
            weights[vertex.id] = VertexSkinInfluence(jointIndices: bones, weights: share / share.sum())
        }
        return Made(mesh: mesh, skeleton: rig, binding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: weights), slots: slots)
    }
}
