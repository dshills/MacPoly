import Foundation
import simd

/// Lets braids and long locks swing behind the motion of a head. The result is ordinary bones and keys, so games play it as they are.
///
/// How it joins the rest:
/// 1. `chains` gives the bones for the layers of a hairstyle. They go under the head bone of the figure's armature.
/// 2. `Chain.influence` gives the weights of every vertex of a braid or lock.
/// 3. `keys` gives the rotations of these bones for one clip, from the worlds of the body's bones at each of its frames.
/// Run step 3 for every clip of the figure when the hair or a setting changes, and for a clip when it is added or its motion changes.
public struct HairSwing: Sendable, Hashable, Codable {
    /// 0 keeps hair as fixed to the head as a helmet, 1 lets it swing freely.
    public var swing: Double
    /// 0 is loose and slow, 1 is springy and quick.
    public var stiffness: Double

    public init(swing: Double = 0.7, stiffness: Double = 0.35) { (self.swing, self.stiffness) = (swing, stiffness) }

    /// What has to change before hair can swing, in words.
    public var problem: String? { (0...1).contains(swing) && (0...1).contains(stiffness) ? nil : "Swing and stiffness go from 0 to 1." }

    // MARK: Bones

    /// Whether a bone has the name of one that hair or a skirt made.
    public static func isHairBone(_ name: String) -> Bool { name.hasPrefix("Hair ") || name.hasPrefix(clothName) }
    static let clothName = "Cloth "

    /// One bone that points along its own Y, as all bones do, and takes the shortest turn from its parent.
    static func bone(_ name: String, id: JointID, from a: SIMD3<Double>, to b: SIMD3<Double>, under parent: JointID, _ base: simd_double4x4) -> JointNode {
        let turn = turning(base), own = (arc(turn.act([0, 1, 0]), simd_normalize(b - a)) * turn).normalized
        let rest = Transform(translation: base.inverse.transformPoint(a), rotation: Quatd((turn.inverse * own).normalized), scale: [1, 1, 1]), world = base * rest.matrix
        return JointNode(id: id, name: name, parentJointID: parent, restLocalTransform: rest, inverseBindMatrix: world.inverse, boneLength: simd_distance(a, b) / max(simd_length(world.transformDirection([0, 1, 0])), 1e-9))
    }

    /// The bones along one braid or lock.
    public struct Chain: Sendable, Hashable {
        /// From the root to the tip, each the child of the one before. The first hangs on the head.
        /// After them come the loose ends of a braid, one bone each, all children of the last bone of the braid.
        public var bones: [JointNode]
        /// Where each bone begins at rest in the space of the armature, and where the last one ends.
        public var points: [SIMD3<Double>]
        /// The same places as shares of the guide's length. The loose end of a braid lies beyond 1.
        public var marks: [Double]
        public var layer: HairLayer.ID
        public var guide: Int
        public var isFlipped: Bool
        /// Half the thickness of the hair around its middle, in the space of the armature.
        public var room = 0.0
        /// How far it may lean, for cloth that hangs around a body.
        public var lean: Lean?

        public struct Lean: Sendable, Hashable {
            /// Away from the body at rest, in the space of the armature.
            public var out: SIMD3<Double>
            /// The greatest angles away from the body and to the sides, and toward the body.
            public var away: Double, toward: Double
        }
        /// The way in which each loose end leaves the others in the wind, in the space of its own bone.
        public var fans: [SIMD3<Double>] = []
        /// Which of a braid's loose ends have bones, by their numbers. Empty when all of them do.
        public var loose: [Int] = []
        /// Where the next point lies from each bone at rest, in the space of that bone. Empty when every bone points at it, as usual. After bones were taken away between two others, it does not.
        public var aims: [SIMD3<Double>] = []
        /// How many bones run along the braid or lock itself.
        public var line: Int { points.count - 1 }

        /// Who moves a place along the guide: bones by their number in `bones`, and nil for the head.
        /// `end` is the number of the loose end that the place belongs to.
        public func pulls(at share: Double, end: Int? = nil) -> [(bone: Int?, weight: Double)] {
            let own = along(share)
            guard let end = end.flatMap({ loose.isEmpty ? $0 : loose.firstIndex(of: $0) }), fans.indices.contains(end), let far = marks.last, far > 1 else { return own }
            // Below the ribbon the end takes over from the braid, all of it after a third of the way.
            let t = min(1, max(0, (share - 1) / ((far - 1) * 0.35))), more = t * t * (3 - 2 * t)
            return (more < 1 ? own.map { ($0.bone, $0.weight * (1 - more)) } : []) + (more > 0 ? [(line + end, more)] : [])
        }

        private func along(_ share: Double) -> [(bone: Int?, weight: Double)] {
            let last = line - 1
            guard last >= 0 else { return [(nil, 1)] }
            // Halfway along a bone it pulls alone. Toward its ends the neighbor takes over, and at the root the head.
            var bone = 0
            while bone < last, share > marks[bone + 1] { bone += 1 }
            let t = min(1, max(0, (share - marks[bone]) / max(marks[bone + 1] - marks[bone], 1e-9)))
            func ease(_ x: Double) -> Double { x * x * (3 - 2 * x) }
            if bone == 0, t < 0.5 {
                let own = share <= marks[0] ? 0 : ease(t * 2)
                return own >= 1 ? [(0, 1)] : own <= 0 ? [(nil, 1)] : [(nil, 1 - own), (0, own)]
            }
            if t < 0.5 { let own = 0.5 + 0.5 * ease(t * 2); return [(bone - 1, 1 - own), (bone, own)] }
            guard bone < last, t > 0.5 else { return [(bone, 1)] }
            let other = 0.5 * ease(t * 2 - 1)
            return [(bone, 1 - other), (bone + 1, other)]
        }

        /// The same as skin weights. `indices` are the places of the bones in the armature, and `head` that of the head.
        public func influence(at share: Double, end: Int? = nil, indices: [JointID: Int], head: Int) -> VertexSkinInfluence {
            var joints = SIMD4<UInt16>(repeating: UInt16(head)), weights = SIMD4<Float>.zero
            for (k, pull) in pulls(at: share, end: end).enumerated() {
                joints[k] = UInt16(pull.bone.flatMap { indices[bones[$0].id] } ?? head)
                weights[k] = Float(pull.weight)
            }
            return VertexSkinInfluence(jointIndices: joints, weights: weights)
        }

        /// The share of the guide next to a place at rest, for a vertex that does not know its own.
        public func share(near point: SIMD3<Double>) -> Double {
            var best = (Double.infinity, marks[0])
            for i in 0..<line {
                let a = points[i], b = points[i + 1], way = b - a, t = min(1, max(0, simd_dot(point - a, way) / max(simd_length_squared(way), 1e-18))), far = simd_distance(point, a + way * t)
                if far < best.0 { best = (far, marks[i] + (marks[i + 1] - marks[i]) * t) }
            }
            return best.1
        }
    }

    /// Bones for every braid and every lock that hangs down far enough. `place` leads from the measure of the head to the space of the armature.
    /// Bones of the same name that the armature already has keep their identity, so that clips made before still fit after a change of the hair.
    /// With `skull` they run where the hair lies on that head and its clothes. Their names and number stay the same whatever is worn.
    /// Of the braids and locks in `lighter` only the bones named there are made, each as long as it takes to reach the next one.
    public static func chains(for layers: [HairLayer], place: simd_double4x4, head: JointID, in rig: SkeletonResource, lying skull: HairHead? = nil, lighter: [ChainPlace: KeptBones] = [:]) -> [Chain] {
        guard let base = rig.restWorldMatrices()[head] else { return [] }
        let known = Dictionary(rig.joints.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
        var out: [Chain] = [], names = Set<String>()
        // Laying a guide over clothes takes a while, so all of them are laid at once.
        let guides = layers.flatMap { layer in (layer.isMirrored ? [1.0, -1] : [1]).flatMap { flip in layer.laid.filter { $0.count > 1 }.map { guide in (guide.map { SIMD3($0.x * flip, $0.y, $0.z) }, layer) } } }
        var over = [[SIMD3<Double>]](repeating: [], count: guides.count), next = 0
        if let skull, skull.isDressed {
            over.withUnsafeMutableBufferPointer { out in
                nonisolated(unsafe) let out = out
                DispatchQueue.concurrentPerform(iterations: guides.count) { i in
                    // Only hair that hangs below the ears gets bones.
                    if guides[i].0.contains(where: { $0.y < -0.08 }) { out[i] = skull.laying(guides[i].0, guides[i].1) }
                }
            }
        }
        for layer in layers {
            for flip in layer.isMirrored ? [1.0, -1] : [1] {
                for (number, guide) in layer.laid.enumerated() where guide.count > 1 {
                    let drawn = guide.map { SIMD3($0.x * flip, $0.y, $0.z) }, laid = over[next]
                    next += 1
                    var curve = HairCurve(drawn)
                    let isBraid = layer.kind == .braid
                    guard curve.length > 1e-6 else { continue }
                    // Hair that lies on the head does not swing. It starts where the rest of it stays below the ears.
                    var start = 1.0
                    for i in stride(from: 60, through: 0, by: -1) { if curve.at(Double(i) / 60).y < (isBraid ? 0.05 : -0.08) { start = Double(i) / 60 } else { break } }
                    let end = 1 + (isBraid ? layer.tuft * 0.85 / curve.length : 0), long = (end - start) * curve.length
                    guard long >= (isBraid ? 0.3 : 0.45) else { continue }
                    let count = isBraid ? min(4, max(3, Int((long / 0.45).rounded()))) : long < 1.2 ? 2 : 3
                    if laid.count > 1 { curve = HairCurve(laid) }
                    func at(_ share: Double) -> SIMD3<Double> { share <= 1 ? curve.at(share) : curve.at(1) + curve.way(1) * ((share - 1) * curve.length) }
                    let less = lighter[ChainPlace(layer: layer.id, guide: number, isFlipped: flip < 0)], stays = less?.line(of: count) ?? Array(0..<count)
                    let marks = (stays + [count]).map { start + (end - start) * Double($0) / Double(count) }, points = marks.map { place.transformPoint(at($0)) }
                    guard zip(points, points.dropFirst()).allSatisfy({ simd_distance($0, $1) > 1e-6 }) else { continue }

                    let middle = curve.at((start + 1) / 2).x, side = abs(middle) < 0.02 ? "" : middle > 0 ? ".L" : ".R"
                    var title = "Hair \(layer.name) \(number + 1)", again = 2
                    while !names.insert(title + side).inserted { title = "Hair \(layer.name) \(number + 1) (\(again))"; again += 1 }
                    var bones: [JointNode] = [], above = base, parent = head, turn = turning(base)
                    // Nothing is left of this one, so it follows the head.
                    guard !stays.isEmpty else { continue }
                    for i in stays.indices {
                        let way = simd_normalize(points[i + 1] - points[i]), name = "\(title) \(stays[i] + 1)\(side)", id = known[name] ?? JointID()
                        // The bone points along its own Y, as all bones do. The first takes the shortest turn from the head, the others from the bone before.
                        let own = (arc(turn.act([0, 1, 0]), way) * turn).normalized, local = (turn.inverse * own).normalized
                        let rest = Transform(translation: above.inverse.transformPoint(points[i]), rotation: Quatd(local), scale: [1, 1, 1])
                        let size = simd_length((above * rest.matrix).transformDirection([0, 1, 0]))
                        above = above * rest.matrix
                        bones.append(JointNode(id: id, name: name, parentJointID: parent, restLocalTransform: rest, inverseBindMatrix: above.inverse, boneLength: simd_distance(points[i], points[i + 1]) / max(size, 1e-9)))
                        (parent, turn) = (id, own)
                    }
                    var chain = Chain(bones: bones, points: points, marks: marks, layer: layer.id, guide: number, isFlipped: flip < 0,
                                      room: (isBraid ? layer.width * 0.5 : layer.thickness * 0.5) * simd_length(place.transformDirection([0, 1, 0])))
                    if isBraid, layer.tuft > 0.05 {
                        let from = place.transformPoint(at(1)), tip = points[stays.count], way = simd_normalize(tip - from), long = simd_distance(tip, from)
                        for (i, off) in HairLayerMesh.loose(at: curve.at(1), way: curve.way(1), turn: layer.twist * flip).enumerated() where less?.ends.contains(i) ?? true {
                            let name = "\(title) End \(i + 1)\(side)", id = known[name] ?? JointID()
                            let own = (arc(turn.act([0, 1, 0]), way) * turn).normalized, rest = Transform(translation: above.inverse.transformPoint(from), rotation: Quatd((turn.inverse * own).normalized), scale: [1, 1, 1])
                            let world = above * rest.matrix, scale = simd_length(world.transformDirection([0, 1, 0]))
                            chain.bones.append(JointNode(id: id, name: name, parentJointID: parent, restLocalTransform: rest, inverseBindMatrix: world.inverse, boneLength: long / max(scale, 1e-9)))
                            chain.fans.append(own.inverse.act(simd_normalize(place.transformDirection(off))))
                            if less != nil { chain.loose.append(i) }
                        }
                    }
                    out.append(chain)
                }
            }
        }
        return out
    }

    // MARK: Body

    /// A rounded part of the body that hair stays out of. It moves with its bone, and its ends are given at rest in the space of the armature.
    public struct Obstacle: Sendable, Hashable {
        public var bone: JointID
        public var a: SIMD3<Double>, b: SIMD3<Double>
        public var radius: Double
        /// An empty place that hair does not cross, such as the view of the face. Hair that rests in it moves freely.
        public var isOpen: Bool
        public init(bone: JointID, a: SIMD3<Double>, b: SIMD3<Double>, radius: Double, isOpen: Bool = false) { (self.bone, self.a, self.b, self.radius, self.isOpen) = (bone, a, b, radius, isOpen) }
    }

    /// Head, neck, trunk, shoulders and upper arms as simple round shapes, a little wider than the body, because a braid is thick itself.
    /// With `skin`, the points of the figure at rest, the shapes grow until they hold the body, so that wide and armored figures work too.
    public static func obstacles(_ body: HumanBones, place: simd_double4x4, skin: [SIMD3<Double>] = []) -> [Obstacle] {
        let worlds = body.skeleton.restWorldMatrices(), size = simd_length(place.transformDirection([0, 1, 0]))
        func at(_ id: JointID) -> SIMD3<Double> { worlds[id]?.transformPoint(.zero) ?? .zero }
        let left = at(body.left.upperArm), right = at(body.right.upperArm), top = (left + right) / 2, wide = simd_distance(left, right), chest = at(body.chest)
        var out = [Obstacle(bone: body.head, a: place.transformPoint([0, 0.08, -0.04]), b: place.transformPoint([0, -0.12, 0.02]), radius: size * 0.33),
                   Obstacle(bone: body.neck ?? body.chest, a: top, b: at(body.head), radius: size * 0.2),
                   Obstacle(bone: body.chest, a: top - body.up * wide * 0.12, b: chest, radius: wide * 0.40)]
        // The trunk is broader than deep, so it takes shapes side by side, down to the hips.
        let hips = at(body.hips), across = (left - right) * 0.22
        for side in [across, -across] {
            out.append(Obstacle(bone: body.chest, a: top - body.up * wide * 0.12 + side, b: chest + side, radius: wide * 0.36))
            out.append(Obstacle(bone: body.hips, a: chest + side, b: hips + side, radius: wide * 0.34))
        }
        for side in [body.left, body.right] {
            let joint = at(side.upperArm), inner = joint + (top - joint) * 0.7
            out.append(Obstacle(bone: body.chest, a: inner - body.up * size * 0.05, b: joint - body.up * size * 0.05, radius: size * 0.32))
            out.append(Obstacle(bone: side.upperArm, a: joint, b: at(side.forearm), radius: size * 0.28))
        }
        // Nothing swings across the face, seen from the front.
        let face = Obstacle(bone: body.head, a: place.transformPoint([0, 0, 0.3]), b: place.transformPoint([0, 0, 1.6]), radius: size * 0.24, isOpen: true)
        guard !skin.isEmpty else { return out + [face] }
        // Every point of the skin belongs to the shape it is nearest to. Arms stay as they are beyond the elbow.
        var far = [[Double]](repeating: [], count: out.count)
        for point in skin {
            var best = (Double.infinity, 0, 0.0)
            for (k, thing) in out.enumerated() {
                let way = thing.b - thing.a, t = simd_dot(point - thing.a, way) / max(simd_length_squared(way), 1e-18), gap = simd_distance(point, thing.a + way * min(1, max(0, t)))
                if gap - thing.radius < best.0 { best = (gap - thing.radius, k, t) ; if t < -0.3 || t > 1.3 { best.1 = -1 } }
            }
            if best.1 > 0 { far[best.1].append(simd_distance(point, Self.nearest(point, out[best.1]))) }
        }
        for k in out.indices.dropFirst() where far[k].count > 7 {
            let sorted = far[k].sorted(), reach = sorted[Int(Double(sorted.count - 1) * 0.97)]
            out[k].radius = min(max(out[k].radius, reach), out[k].radius * 1.7)
        }
        return out + [face]
    }

    // MARK: Motion

    /// A leg that cloth gives way to: places along it at rest, in the space of the armature, and how thick it is there.
    public struct Leg: Sendable, Hashable {
        public var bone: JointID
        public var stations: [Station]
        public struct Station: Sendable, Hashable { public var place: SIMD3<Double>, radius: Double }
    }

    /// The rotations of a chain's bones, one for each frame and bone.
    public struct Motion: Sendable, Equatable {
        /// Frame by frame, and in it bone by bone: the rotation of the bone against its parent, as clips store it.
        public var turns: [[Quatd]]
        /// Where the points of the chain are in the space of the frames, without its loose ends.
        public var points: [[SIMD3<Double>]]
    }

    /// Moves a chain behind a motion.
    ///
    /// `frames` holds the worlds of the bones, of the head at least, at every frame of the clip. When the clip loops, one more frame at its end is the start of the next round:
    /// the same pose as the first, or that pose further along when the figure travels. The result has as many frames, and its last one equals its first.
    public func motion(of chain: Chain, head: JointID, frames: [[JointID: simd_double4x4]], fps: Double, loops: Bool, rest: [JointID: simd_double4x4], obstacles: [Obstacle] = [], legs: [Leg] = []) -> Motion {
        let count = chain.line
        guard count > 0, let first = frames.first?[head], let base = rest[head], fps > 0 else { return Motion(turns: [], points: []) }
        let undo = base.inverse, own = chain.points.map(undo.transformPoint), size = simd_length(chain.points[count] - chain.points[0])
        let unit = zip(chain.points, chain.points.dropFirst()).map { simd_distance($0, $1) }
        /// The nearest a piece of hair may come to an obstacle. Hair that rests closer than its shape may stay as close as that.
        let near = obstacles.map { thing in
            let rests = (0..<count).map { Self.gap(chain.points[$0], chain.points[$0 + 1], thing.a, thing.b).far * 0.999 }, wide = thing.radius + chain.room
            return thing.isOpen && rests.contains { $0 < wide } ? rests.map { _ in 0 } : rests.map { min(wide, $0) }
        }
        let shapes = obstacles.map { thing -> (SIMD3<Double>, SIMD3<Double>) in let back = (rest[thing.bone] ?? base).inverse; return (back.transformPoint(thing.a), back.transformPoint(thing.b)) }

        let last = frames.count - 1, isRound = loops && last > 0
        let step = isRound ? (frames[last][head]?.transformPoint(.zero) ?? .zero) - first.transformPoint(.zero) : .zero
        let parts = max(4, Int((240 / fps).rounded(.up))), dt = 1 / (fps * Double(parts))
        // The size of the figure decides how fast its hair swings, as with every pendulum. One meter of hair is the measure.
        let speed = (5 + 17 * stiffness) * pow(max(size, 1e-4) / 0.35, -0.25), fall = SIMD3(0, -9.81, 0) * max(size, 1e-4) / 0.6

        // Cloth gives way to a leg that comes toward it. What a leg already asks for at rest does not count.
        let stations = legs.map { leg -> [(place: SIMD3<Double>, radius: Double)] in let back = (rest[leg.bone] ?? base).inverse; return leg.stations.map { (back.transformPoint($0.place), $0.radius) } }
        func asked(_ places: [[SIMD3<Double>]], from top: SIMD3<Double>, _ form: SIMD3<Double>, _ out: SIMD3<Double>, _ still: [[Double]]?, isLower: Bool = false) -> [[Double]] {
            let side = simd_cross(form, out), wide = size * 0.24
            return zip(legs.indices, places).map { k, places in
                // It lies on the leg and never rises steeper. A leg that points past this piece of cloth lets it hang.
                let along = simd_normalize((places.last ?? .zero) - (places.first ?? .zero) + form * 1e-9), aim = SIMD2(simd_dot(along, out), simd_dot(along, form)), most = atan2(aim.x, aim.y) + 0.1, share = min(1, simd_length(aim) * 1.25)
                return places.enumerated().map { j, place in
                    let way = place - top
                    // What a lower piece has left behind does not carry it.
                    if isLower, simd_dot(way, along) <= 0 { return 0 }
                    let x = simd_dot(way, out), y = simd_dot(way, form), z = abs(simd_dot(way, side)), r = stations[k][j].radius, far = hypot(x, y)
                    // The next pieces of cloth help to carry it, less and less to the sides.
                    let near = max(0, 1 - max(0, z - r - wide * 0.3) / (r + wide)), ease = near * near * (3 - 2 * near)
                    guard ease > 0, far > 1e-9 else { return 0 }
                    let angle = min(most, atan2(x, y) + asin(min(1, r / far)))
                    return still == nil ? angle : max(0, min(1.9, angle - max(0, still![k][j]))) * ease * share
                }
            }
        }
        var still: [[[Double]]] = []
        if let lean = chain.lean, !legs.isEmpty {
            still = (0..<count).map { i in
                let form = simd_normalize(chain.points[i + 1] - chain.points[i]), out = simd_normalize(lean.out - form * simd_dot(lean.out, form))
                return asked(legs.map { $0.stations.map(\.place) }, from: chain.points[i], form, out, nil, isLower: i > 0)
            }
        }

        struct Pose { var goal: [SIMD3<Double>], turn: simd_quatd, ends: [(SIMD3<Double>, SIMD3<Double>)], legs = [[SIMD3<Double>]]() }
        func pose(_ frame: Int, _ t: Double, travel: SIMD3<Double>) -> Pose {
            func world(_ id: JointID) -> simd_double4x4 {
                let a = frames[frame][id] ?? frames[frame][head] ?? base
                guard t > 0, frame < last else { var a = a; a.columns.3 += SIMD4(travel, 0); return a }
                return Self.between(a, frames[frame + 1][id] ?? frames[frame + 1][head] ?? base, t, moved: travel)
            }
            let top = world(head)
            var pose = Pose(goal: own.map(top.transformPoint), turn: (Self.turning(top) * Self.turning(base).inverse).normalized,
                        ends: zip(obstacles, shapes).map { thing, ends in let m = world(thing.bone); return (m.transformPoint(ends.0), m.transformPoint(ends.1)) })
            if chain.lean != nil { pose.legs = zip(legs, stations).map { leg, own in let m = world(leg.bone); return own.map { m.transformPoint($0.place) } } }
            return pose
        }
        // An in-place loop visits exactly the same body poses on every
        // settling pass. Keep only those inputs, never the simulated strand.
        // Bound storage per worker and stream long or traveling clips.
        let vectors = 10 + own.count + 2 * shapes.count + stations.reduce(0) { $0 + $1.count + 2 }
        let budget = min(2048, 65536 / vectors)
        let repeats = isRound && step == .zero && last <= budget / parts
        var cycle = [Pose]()
        if repeats { cycle.reserveCapacity(last * parts) }
        func sample(_ frame: Int, _ part: Int, of steps: Int, travel: SIMD3<Double>) -> Pose {
            if repeats, parts.isMultiple(of: steps) {
                // The loose ends use a coarser clock. Share a pose only if
                // the two substep grids coincide exactly.
                let index = frame * parts + part * (parts / steps) - 1
                if index < cycle.count { return cycle[index] }
                let input = pose(frame, Double(part) / Double(steps), travel: travel)
                cycle.append(input)
                return input
            }
            return pose(frame, Double(part) / Double(steps), travel: travel)
        }

        /// Keeps the length of each bone and stays out of the body.
        func fit(_ p: inout [SIMD3<Double>], _ now: Pose) {
            p[0] = now.goal[0]
            for i in 0..<count {
                func stretch() {
                    let way = p[i + 1] - p[i], long = simd_length(way)
                    p[i + 1] = p[i] + (long > 1e-12 ? way / long : simd_normalize(now.goal[i + 1] - now.goal[i])) * unit[i]
                }
                stretch()
                // Hair bends away from its form by 75 degrees at most, so that it never folds back over itself.
                let form = simd_normalize(now.goal[i + 1] - now.goal[i]), way = (p[i + 1] - p[i]) / unit[i], along = simd_dot(way, form)
                if along < Self.leastBend {
                    let aside = way - form * along, off = simd_length(aside) > 1e-9 ? simd_normalize(aside) : simd_normalize(simd_cross(form, abs(form.x) < 0.8 ? [1, 0, 0] : [0, 0, 1]))
                    p[i + 1] = p[i] + (form * Self.leastBend + off * (1 - Self.leastBend * Self.leastBend).squareRoot()) * unit[i]
                }
                if let lean = chain.lean {
                    // Cloth around a body leans in its own measure: away, to the sides, and a little toward the body.
                    let far = now.turn.act(lean.out), out = simd_normalize(far - form * simd_dot(far, form)), side = simd_cross(form, out), way = (p[i + 1] - p[i]) / unit[i]
                    let aside = SIMD2(atan2(simd_dot(way, out), simd_dot(way, form)), asin(max(-1, min(1, simd_dot(way, side)))))
                    let push = now.legs.isEmpty ? 0 : asked(now.legs, from: p[i], form, out, still[i], isLower: i > 0).joined().max() ?? 0
                    let held = SIMD2(max(push > 0 ? push : -lean.toward, min(max(lean.away, push), aside.x)), max(-lean.away, min(lean.away, aside.y)))
                    if held != aside { p[i + 1] = p[i] + ((form * cos(held.x) + out * sin(held.x)) * cos(held.y) + side * sin(held.y)) * unit[i] }
                }
                for _ in 0..<12 {
                    var isFree = true
                    for (k, ends) in now.ends.enumerated() {
                        let meet = Self.gap(p[i], p[i + 1], ends.0, ends.1), short = near[k][i] - meet.far
                        guard short > 1e-9 * size, meet.share > 1e-3 else { continue }
                        isFree = false
                        p[i + 1] += meet.out * (short * 1.02 / max(meet.share, 0.25))
                        stretch()
                    }
                    if isFree { break }
                }
            }
        }

        var now = pose(0, 0, travel: .zero), p = now.goal, v = [SIMD3<Double>](repeating: .zero, count: count + 1)
        fit(&p, now)
        func advance(to next: Pose) {
            let old = p
            // At rest, gravity and the form of the hair hold each other. Only a turn of the head sets it free.
            let pull = fall - next.turn.act(fall)
            for i in 1...count {
                let free = speed * (1 - 0.35 * Double(i - 1) / Double(count)), carried = (next.goal[i] - now.goal[i]) / dt
                v[i] += ((next.goal[i] - p[i]) * free * free - (v[i] - carried * 0.85) * (free * 0.9) + pull) * dt
                p[i] += v[i] * dt
            }
            fit(&p, next)
            for i in 1...count { v[i] = (p[i] - old[i]) / dt }
            now = next
        }
        /// What the settings leave of the swing, again outside the body.
        func shown() -> [SIMD3<Double>] {
            var out = zip(now.goal, p).map { $0 + ($1 - $0) * swing }
            fit(&out, now)
            return out
        }

        // Before the first frame, a figure that loops has always moved like this, and one that does not has stood still.
        var places: [[SIMD3<Double>]] = []
        if swing <= 0 {
            // Without swing every frame stands for itself.
            for frame in frames.indices {
                now = pose(frame, 0, travel: .zero)
                places.append(shown())
            }
            if isRound { places[last] = places[0].map { $0 + step } }
        } else if isRound {
            var trip = 0.0
            for round in 0..<60 {
                let begin = p.map { $0 - step * trip }
                if round > 0 { v[0] = .zero }
                places = [shown().map { $0 - step * trip }]
                for frame in 0..<last {
                    for part in 1...parts { advance(to: sample(frame, part, of: parts, travel: step * trip)) }
                    places.append(shown().map { $0 - step * trip })
                }
                trip += 1
                // The start of the next round is this frame again, so what is left between both is measured here.
                if zip(begin, p).allSatisfy({ simd_distance($0, $1 - step * trip) < 1e-6 * size }) { break }
            }
            // Hair that never quite repeats itself is led back to its start over the last third.
            let left = zip(places[0], places[last]).map { $0 + step - $1 }
            if left.contains(where: { simd_length($0) > 1e-5 * size }) {
                for frame in (last - last / 3)..<last {
                    let t = Double(frame - (last - last / 3)) / Double(max(1, last / 3)), ease = t * t * (3 - 2 * t)
                    places[frame] = zip(places[frame], left).map { $0 + $1 * ease }
                    fit(&places[frame], pose(frame, 0, travel: .zero))
                }
            }
            places[last] = places[0].map { $0 + step }
        } else {
            for _ in 0..<Int(4 / dt) {
                let before = p
                advance(to: now)
                if zip(before, p).allSatisfy({ simd_distance($0, $1) < 1e-8 * size }) { break }
            }
            v = v.map { _ in .zero }
            places = [shown()]
            for frame in 0..<last {
                for part in 1...parts { advance(to: pose(frame, Double(part) / Double(parts), travel: .zero)) }
                places.append(shown())
            }
        }

        // From places to rotations: each bone takes the shortest turn from where its parent carries it.
        var turns: [[Quatd]] = [], lasts: [simd_quatd] = []
        for (frame, place) in places.enumerated() {
            var above = Self.turning(frames[frame][head] ?? base), row: [Quatd] = []
            for (i, bone) in chain.bones.prefix(count).enumerated() {
                let local = simd_quatd(bone.restLocalTransform.rotation), carried = (above * local).normalized
                let turn = (Self.arc(carried.act(chain.aims.isEmpty ? [0, 1, 0] : chain.aims[i]), simd_normalize(place[i + 1] - place[i])) * carried).normalized
                let value = Quatd((above.inverse * turn).normalized)
                row.append(turns.last.map { value.ensuredSignContinuity(relativeTo: $0[i]) } ?? value)
                above = turn
            }
            turns.append(row)
            lasts.append(above)
        }
        guard !chain.fans.isEmpty, chain.bones.count == count + chain.fans.count else { return Motion(turns: turns, points: places) }

        // The loose ends hang on the last bone. Each has a pace of its own, and fast air drives them apart.
        let pace = [1.0, 0.8, 1.25]
        for (k, bone) in chain.bones.dropFirst(count).enumerated() {
            let local = simd_quatd(bone.restLocalTransform.rotation), rise = chain.bones[count - 1].boneLength > 0 ? bone.restLocalTransform.translation.y / chain.bones[count - 1].boneLength : 0
            // How the bone stands at rest, which tells how far it has turned since.
            let still = chain.bones.prefix(count).reduce(Self.turning(base)) { ($0 * simd_quatd($1.restLocalTransform.rotation)).normalized } * local
            let long = max(unit[count - 1] * (1 - rise), 1e-9), free = speed * 1.2 * pace[k % 3], weight = fall * (long / max(size, 1e-9))
            let form = still.act([0, 1, 0]), root = chain.points[count - 1] + (chain.points[count] - chain.points[count - 1]) * rise
            let room = obstacles.map { min($0.radius + chain.room, Self.gap(root, root + form * long, $0.a, $0.b).far * 0.999) }
            func carried(_ frame: Int, _ t: Double) -> (at: SIMD3<Double>, turn: simd_quatd) {
                func one(_ f: Int) -> (SIMD3<Double>, simd_quatd) { (places[f][count - 1] + (places[f][count] - places[f][count - 1]) * rise, (lasts[f] * local).normalized) }
                let a = one(frame)
                guard t > 0, frame < last else { return a }
                let b = one(frame + 1)
                return (a.0 + (b.0 - a.0) * t, simd_slerp(a.1, b.1, t))
            }
            /// Keeps the way of an end near its form and outside the body.
            func held(_ way: SIMD3<Double>, _ goal: SIMD3<Double>, at: SIMD3<Double>, _ ends: [(SIMD3<Double>, SIMD3<Double>)]) -> SIMD3<Double> {
                var way = simd_length(way) > 1e-9 ? simd_normalize(way) : goal
                let along = simd_dot(way, goal)
                if along < 0.8 {
                    let aside = way - goal * along, off = simd_length(aside) > 1e-9 ? simd_normalize(aside) : simd_normalize(simd_cross(goal, abs(goal.x) < 0.8 ? [1, 0, 0] : [0, 0, 1]))
                    way = goal * 0.8 + off * 0.6
                }
                for _ in 0..<6 {
                    var isFree = true
                    for (i, end) in ends.enumerated() {
                        let meet = Self.gap(at, at + way * long, end.0, end.1), short = room[i] - meet.far
                        guard short > 1e-9 * size, meet.share > 1e-3 else { continue }
                        isFree = false
                        way = simd_normalize(way * long + meet.out * (short * 1.02 / max(meet.share, 0.25)))
                    }
                    if isFree { break }
                }
                return way
            }
            let steps = max(3, parts / 2), dt = 1 / (fps * Double(steps))
            var here = carried(0, 0), goal = here.turn.act([0, 1, 0]), way = held(goal, goal, at: here.at, pose(0, 0, travel: .zero).ends), tip = here.at + way * long, v = SIMD3<Double>.zero, open = 0.0, spread = goal
            func advance(_ frame: Int, _ part: Int, _ travel: SIMD3<Double>) {
                let t = Double(part) / Double(steps)
                var next = carried(frame, t)
                next.at += travel
                let old = tip, moved = (next.at - here.at) / dt, fast = min(1, simd_length(moved) / (max(size, 1e-9) * 7))
                open += (fast * fast * (3 - 2 * fast) - open) * min(1, dt * 14)
                goal = next.turn.act([0, 1, 0])
                spread = simd_normalize(goal + next.turn.act(chain.fans[k]) * (0.5 * open))
                let aim = next.at + spread * long
                v += ((aim - tip) * free * free - (v - moved * 0.8) * (free * 0.8) + weight - (next.turn * still.inverse).act(weight)) * dt
                tip += v * dt
                let ends = part == 0 ? pose(frame, 0, travel: travel).ends : sample(frame, part, of: steps, travel: travel).ends
                way = held(tip - next.at, spread, at: next.at, ends)
                tip = next.at + way * long
                v = (tip - old) / dt
                here = next
            }
            func shown(_ frame: Int) -> SIMD3<Double> { held(goal + (way - goal) * swing, simd_normalize(goal + (spread - goal) * swing), at: here.at, pose(frame, 0, travel: here.at - carried(frame, 0).at).ends) }
            var ways: [SIMD3<Double>] = []
            if isRound {
                // A few rounds are enough for ends this short. What is left is led back like that of the braid.
                for round in 0..<4 {
                    let travel = step * Double(round)
                    ways = [shown(0)]
                    for frame in 0..<last {
                        for part in 1...steps { advance(frame, part, travel) }
                        ways.append(shown(frame + 1))
                    }
                }
                let left = ways[0] - ways[last]
                for frame in (last - last / 3)..<last {
                    let t = Double(frame - (last - last / 3)) / Double(max(1, last / 3))
                    ways[frame] = simd_normalize(ways[frame] + left * (t * t * (3 - 2 * t)))
                }
                ways[last] = ways[0]
            } else {
                for _ in 0..<Int(2 / dt) { advance(0, 0, .zero) }
                ways = [shown(0)]
                for frame in 0..<last {
                    for part in 1...steps { advance(frame, part, .zero) }
                    ways.append(shown(frame + 1))
                }
            }
            for frame in ways.indices {
                let rest = (lasts[frame] * local).normalized, turn = (Self.arc(rest.act([0, 1, 0]), ways[frame]) * rest).normalized, value = Quatd((lasts[frame].inverse * turn).normalized)
                turns[frame].append(frame > 0 ? value.ensuredSignContinuity(relativeTo: turns[frame - 1][count + k]) : value)
            }
        }
        return Motion(turns: turns, points: places)
    }

    /// Tracks for a clip. Keys that lie on an even turn between their neighbors are left out, up to `tolerance` degrees.
    public static func tracks(_ motion: Motion, of chain: Chain, skeleton: SkeletonID, clip: AnimationClip, tolerance: Double = 0.2) -> [AnimationTrack] {
        let limit = tolerance * .pi / 180
        return chain.bones.enumerated().map { i, bone in
            let turns = motion.turns.map { $0[i] }
            var keep = Set([0, turns.count - 1]), open = [(0, turns.count - 1)]
            while let (a, b) = open.popLast() {
                guard b - a > 1 else { continue }
                let worst = (a + 1..<b).map { ($0, turns[$0].angularDistanceRadians(to: .slerp(turns[a], turns[b], t: Double($0 - a) / Double(b - a)))) }.max { $0.1 < $1.1 }!
                guard worst.1 > limit else { continue }
                keep.insert(worst.0)
                open += [(a, worst.0), (worst.0, b)]
            }
            return AnimationTrack(target: .jointRotation(skeleton, bone.id), keyframes: keep.sorted().map { Keyframe(tick: clip.tick(atFrame: clip.startFrame + $0), value: .quat(turns[$0]), interpolation: .linear) })
        }
    }

    private static let leastBend = cos(75 * Double.pi / 180)

    // MARK: Measures

    /// How far two pieces of a line are apart, where along the first that is, and the way from the second to the first.
    private static func nearest(_ point: SIMD3<Double>, _ thing: Obstacle) -> SIMD3<Double> {
        let way = thing.b - thing.a
        return thing.a + way * min(1, max(0, simd_dot(point - thing.a, way) / max(simd_length_squared(way), 1e-18)))
    }

    static func gap(_ p: SIMD3<Double>, _ q: SIMD3<Double>, _ a: SIMD3<Double>, _ b: SIMD3<Double>) -> (far: Double, share: Double, out: SIMD3<Double>) {
        let d = q - p, e = b - a, r = p - a, dd = simd_dot(d, d), ee = simd_dot(e, e), f = simd_dot(e, r)
        var s = 0.0, t = 0.0
        if ee < 1e-18 { s = dd < 1e-18 ? 0 : min(1, max(0, -simd_dot(d, r) / dd)) } else {
            let c = simd_dot(d, r), de = simd_dot(d, e), whole = dd * ee - de * de
            s = whole > 1e-18 ? min(1, max(0, (de * f - c * ee) / whole)) : 0
            t = (de * s + f) / ee
            if t < 0 { t = 0; s = dd < 1e-18 ? 0 : min(1, max(0, -c / dd)) } else if t > 1 { t = 1; s = dd < 1e-18 ? 0 : min(1, max(0, (de - c) / dd)) }
        }
        let way = p + d * s - (a + e * t), far = simd_length(way)
        return (far, s, far > 1e-9 ? way / far : [0, 0, 1])
    }

    static func turning(_ m: simd_double4x4) -> simd_quatd {
        func axis(_ c: SIMD4<Double>) -> SIMD3<Double> { simd_normalize(SIMD3(c.x, c.y, c.z)) }
        return simd_quatd(simd_double3x3(axis(m.columns.0), axis(m.columns.1), axis(m.columns.2))).normalized
    }

    private static func between(_ a: simd_double4x4, _ b: simd_double4x4, _ t: Double, moved: SIMD3<Double>) -> simd_double4x4 {
        func size(_ m: simd_double4x4) -> SIMD3<Double> { [simd_length(m.columns.0), simd_length(m.columns.1), simd_length(m.columns.2)] }
        let turn = simd_double3x3(simd_slerp(turning(a), turning(b), t)), s = size(a) + (size(b) - size(a)) * t, at = a.columns.3 + (b.columns.3 - a.columns.3) * t
        return simd_double4x4(SIMD4(turn.columns.0 * s.x, 0), SIMD4(turn.columns.1 * s.y, 0), SIMD4(turn.columns.2 * s.z, 0), SIMD4(at.x + moved.x, at.y + moved.y, at.z + moved.z, 1))
    }

    /// The shortest turn from one direction to another.
    static func arc(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> simd_quatd {
        let c = simd_dot(a, b)
        if c > 1 - 1e-14 { return simd_quatd(ix: 0, iy: 0, iz: 0, r: 1) }
        if c < -1 + 1e-9 { return simd_quatd(angle: .pi, axis: simd_normalize(simd_cross(a, abs(a.x) < 0.8 ? [1, 0, 0] : [0, 0, 1]))) }
        return simd_quatd(from: a, to: b).normalized
    }
}

private extension Quatd { init(_ q: simd_quatd) { self.init(x: q.imag.x, y: q.imag.y, z: q.imag.z, w: q.real) } }
private extension simd_quatd { init(_ q: Quatd) { self.init(ix: q.x, iy: q.y, iz: q.z, r: q.w) } }
