import Foundation
import simd

/// The surface of a figure at rest, in the figure's own axes, with the bones that move each point.
struct FittingBody {
    typealias V = SIMD3<Double>

    let points: [V], pulls: [VertexSkinInfluence]
    /// The faces of the mesh, and what clothes are cut from: the same, with pairs of triangles made whole again.
    let skin: [[Int]], faces: [[Int]]
    /// How far each face reaches from its first corner.
    private let sizes: [Double]
    var hasBroadFaces: Bool {
        let limit = height * 0.03
        return sizes.reduce(0) { $0 + ($1 >= limit ? 1 : 0) } > sizes.count / 2
    }
    let ids: [UInt64]
    /// A file splits a point where faces meet at a hard edge or a seam. For clothes those are one, and these are the others, by the one in `ids`.
    private let twins: [UInt64: [UInt64]]
    /// Outward, at each point.
    let normals: [V]
    /// How much of each point follows an arm, a leg or the head.
    let arm: [Double], leg: [Double], head: [Double]
    private let armBones: Set<Int>, legBones: Set<Int>
    /// The bones of each leg, left before right.
    let legSides: [Set<Int>]
    /// The head and everything that grows from it, such as the bones of long hair.
    let headBones: Set<Int>
    /// Shoulder, elbow and wrist, then hip, knee and ankle, left before right.
    let arms: [[V]], legs: [[V]]
    let neck: V, up: V, forward: V, across: V
    /// The joints and tips of each finger, thumb first, left hand before right. Empty when a hand has no bones for its fingers.
    let fingers: [[[V]]]
    /// How high the legs part, and how far it is from there to the neck.
    let crotch: Double, trunk: Double
    /// From the soles to the crown.
    let height: Double
    let headBone: Int
    /// How high the underside of the chin is, along `up`. Clothes end below it.
    let chin: Double
    /// How far the chin reaches out in front of the neck.
    let chinAhead: Double
    /// Where the sleeves of the figure's own top end, counted along the arm as in `along`.
    let ownSleeve: Double?
    /// The shape of the head, and the points of the hair on it, for a hat.
    let skull: HairHead?, hair: [V]

    init(_ mesh: MeshHandle, binding: MeshSkinBinding, rig: SkeletonResource, world: simd_double4x4, skull: HairHead? = nil, hair: [V] = [], slots: [UInt32] = []) throws {
        self.skull = skull
        self.hair = hair
        let bones = try HumanBones.found(in: rig), rest = rig.restWorldMatrices(), back = world.inverse
        headBone = rig.joints.firstIndex { $0.id == bones.head } ?? 0
        func place(_ id: JointID) -> V { back.transformPoint(rest[id]?.transformPoint(.zero) ?? .zero) }
        func below(_ first: [JointID]) -> Set<Int> {
            var all = Set(first)
            for _ in 0..<8 { for bone in rig.joints { if let parent = bone.parentJointID, all.contains(parent) { all.insert(bone.id) } } }
            return Set(rig.joints.indices.filter { all.contains(rig.joints[$0].id) })
        }
        up = simd_normalize(back.transformDirection(bones.up))
        forward = simd_normalize(back.transformDirection(bones.forward))
        neck = place(bones.neck ?? bones.head)
        arms = [bones.left, bones.right].map { [place($0.upperArm), place($0.forearm), place($0.hand)] }
        legs = [bones.left, bones.right].map { [place($0.thigh), place($0.shin), place($0.foot)] }
        fingers = [bones.left, bones.right].map { side in side.fullHand.map { hand in hand.model.chains.map { $0.points.map { back.transformPoint(hand.outward($0)) } } } ?? [] }

        let vertices = mesh.vertices, places = vertices.map { V(pgVec3d: $0.position) }
        let known = try vertices.map { vertex in
            guard let pull = binding.vertexWeights[vertex.id] else { throw PolyCoreError.invalidOperation("Some points of the character follow no bone. Bind it again first.") }
            return pull
        }
        let index = Dictionary(uniqueKeysWithValues: vertices.enumerated().map { ($1.id, $0) }), corners = mesh.corners
        let split = mesh.faces.map { face in (0..<Int(face.cornerCount)).map { index[corners[Int(face.cornerStart) + $0].vertexID]! } }
        let (first, into) = Self.joined(places, known, split)
        ids = first.map { vertices[$0].id }
        var others = [UInt64: [UInt64]]()
        for (i, vertex) in vertices.enumerated() where first[into[i]] != i { others[vertices[first[into[i]]].id, default: []].append(vertex.id) }
        twins = others
        points = first.map { places[$0] }
        let pulls = first.map { known[$0] }
        self.pulls = pulls
        let skin = split.map { $0.map { into[$0] } }
        self.skin = skin
        faces = Self.paired(skin, points, slots: mesh.faces.map(\.materialSlot))
        normals = Self.normals(points, faces)
        sizes = faces.map { [points] face in face.reduce(0) { max($0, simd_distance(points[$1], points[face[0]])) } }
        func share(_ set: Set<Int>) -> [Double] { pulls.map { pull in pull.slots.reduce(0) { set.contains(Int(pull.joint($1))) ? $0 + Double(pull.share($1)) : $0 } } }
        armBones = below([bones.left.upperArm, bones.right.upperArm])
        legBones = below([bones.left.thigh, bones.right.thigh])
        legSides = [below([bones.left.thigh]), below([bones.right.thigh])]
        arm = share(armBones)
        leg = share(legBones)
        headBones = below([bones.head])
        head = share(headBones)
        let tall = points.map { [up] in simd_dot($0, up) }
        height = (tall.max() ?? 1) - (tall.min() ?? 0)
        let side = simd_normalize(back.transformDirection(bones.side))
        across = side
        // The front of the lower face hangs over the neck, and the chin is its lowest place.
        let face = points.indices.filter { [head] in head[$0] > 0.5 }, ahead = face.map { [points, forward, neck] in simd_dot(points[$0] - neck, forward) }, most = ahead.max() ?? 0
        let under = zip(face, ahead).filter { $0.1 > most * 0.62 }.map { tall[$0.0] }.min() ?? .infinity
        chin = under
        chinAhead = zip(face, ahead).filter { [height] in tall[$0.0] < under + height * 0.012 }.map(\.1).max() ?? 0
        // Whatever covers the upper arm in another material than the forearm is a sleeve.
        var ends = [UInt32: Double](), lower = [UInt32: Int]()
        if slots.count == skin.count {
            for (face, slot) in zip(skin, slots) where face.allSatisfy({ [arm] in arm[$0] > 0.5 }) {
                let middle = face.reduce(V.zero) { [points] in $0 + points[$1] } / Double(face.count), limb = simd_distance(middle, arms[0][1]) < simd_distance(middle, arms[1][1]) ? arms[0] : arms[1], t = Self.along(limb, middle)
                if (1.3...1.8).contains(t) { lower[slot, default: 0] += 1 }
                ends[slot] = max(ends[slot] ?? -.infinity, t)
            }
        }
        let skinSlot = lower.max { $0.value < $1.value }?.key
        ownSleeve = ends.filter { $0.key != skinSlot && (0.2...1.3).contains($0.value) }.values.max()
        let middle = simd_dot(neck, side), joint = legs.map { [up] in simd_dot($0[0], up) }.reduce(0, +) / 2, near = height * 0.012, deepest = joint - height * 0.12
        // Points between the legs lie in the middle, below the hip joints or little above them. The thighs alone do not count.
        var low = Double.infinity
        for i in points.indices where abs(simd_dot(points[i], side) - middle) < near && arm[i] < 0.1 && leg[i] < 0.6 && tall[i] > deepest { low = min(low, tall[i]) }
        crotch = low.isFinite ? low : joint - height * 0.045
        trunk = simd_dot(neck, up) - crotch
        guard trunk > height * 0.05 else { throw PolyCoreError.invalidOperation("The character has no trunk to dress.") }
        guard height > 1e-9 else { throw PolyCoreError.invalidOperation("The character has no height.") }
    }

    /// Files hold triangles, where most figures were drawn with four-sided faces. Two that follow each other and share an edge are the halves of one.
    /// Without this, every cut would cross the diagonals too, and cloth would bend in other places than the skin below it.
    private static func paired(_ faces: [[Int]], _ points: [V], slots: [UInt32]) -> [[Int]] {
        guard faces.allSatisfy({ $0.count == 3 }) else { return faces }
        func normal(_ a: Int, _ b: Int, _ c: Int) -> V { simd_cross(points[b] - points[a], points[c] - points[a]).normalized() ?? .zero }
        var result = [[Int]](), i = 0
        while i < faces.count {
            let one = faces[i]
            i += 1
            guard i < faces.count, slots[i] == slots[i - 1], let k = (0..<3).first(where: { k in
                let two = faces[i]
                return (0..<3).contains { two[$0] == one[(k + 1) % 3] && two[($0 + 1) % 3] == one[k] }
            }), let far = faces[i].first(where: { !one.contains($0) }) else { result.append(one); continue }
            var whole = one
            whole.insert(far, at: k + 1)
            // Not when it would fold over itself.
            guard simd_dot(normal(whole[0], whole[1], whole[2]), normal(whole[0], whole[2], whole[3])) > 0.3,
                  simd_dot(normal(whole[1], whole[2], whole[3]), normal(whole[1], whole[3], whole[0])) > 0.3 else { result.append(one); continue }
            result.append(whole)
            i += 1
        }
        return result
    }

    /// These points with all others of the mesh that are one with them.
    func whole(_ some: Set<UInt64>) -> Set<UInt64> { twins.isEmpty ? some : some.union(some.flatMap { twins[$0] ?? [] }) }

    /// Closes the seams of a mesh whose points were split: two open edges in the same place, in opposite directions and with the same bones, become one.
    /// Points that only touch, such as closed lips or a hand on a hip, stay apart. Gives the point that stands for each place, and the place of each point.
    private static func joined(_ points: [V], _ pulls: [VertexSkinInfluence], _ faces: [[Int]]) -> (first: [Int], into: [Int]) {
        var edges = Set<SIMD2<Int>>(), spots = [V: Int]()
        let spot = points.indices.map { i in
            if let known = spots[points[i]] { return known }
            spots[points[i]] = i
            return i
        }
        for face in faces { for k in face.indices { edges.insert([face[k], face[(k + 1) % face.count]]) } }
        var open = [SIMD2<Int>: [SIMD2<Int>]]()
        for edge in edges where !edges.contains([edge.y, edge.x]) { open[[spot[edge.x], spot[edge.y]], default: []].append(edge) }
        func areAlike(_ a: Int, _ b: Int) -> Bool {
            [pulls[a], pulls[b]].allSatisfy { pull in pull.slots.allSatisfy { let bone = pull.joint($0); return abs(pulls[a].total(of: bone) - pulls[b].total(of: bone)) < 0.01 } }
        }
        var leader = Array(points.indices)
        func top(_ i: Int) -> Int { var i = i; while leader[i] != i { leader[i] = leader[leader[i]]; i = leader[i] }; return i }
        func join(_ a: Int, _ b: Int) { let a = top(a), b = top(b); leader[max(a, b)] = min(a, b) }
        for (place, some) in open where place.x < place.y {
            // More than two sheets in one place are no seam.
            guard some.count == 1, let other = open[[place.y, place.x]], other.count == 1, areAlike(some[0].x, other[0].y), areAlike(some[0].y, other[0].x) else { continue }
            join(some[0].x, other[0].y)
            join(some[0].y, other[0].x)
        }
        let first = points.indices.filter { leader[$0] == $0 }, number = Dictionary(uniqueKeysWithValues: first.enumerated().map { ($1, $0) })
        return (first, points.indices.map { number[top($0)]! })
    }

    /// How much a point of a garment follows an arm, and a leg.
    func shares(_ pull: VertexSkinInfluence) -> (arm: Double, leg: Double) {
        pull.slots.reduce(into: (0, 0)) { sum, k in
            if armBones.contains(Int(pull.joint(k))) { sum.0 += Double(pull.share(k)) }
            if legBones.contains(Int(pull.joint(k))) { sum.1 += Double(pull.share(k)) }
        }
    }

    /// What moves the skin nearest to a place.
    func pull(near p: V, among some: [Int]) -> VertexSkinInfluence? {
        var best = (Double.infinity, [Int](), V.zero)
        let far = height * 0.12
        for f in some {
            let face = faces[f]
            // A face whose first corner is far away has nothing nearer than its size allows.
            let away = simd_distance(points[face[0]], p)
            guard away < far, away - sizes[f] < best.0.squareRoot() else { continue }
            for k in 1..<(face.count - 1) {
                let ring = [face[0], face[k], face[k + 1]], share = Self.nearest(p, points[ring[0]], points[ring[1]], points[ring[2]])
                let spot = points[ring[0]] * share.x + points[ring[1]] * share.y + points[ring[2]] * share.z, away = simd_distance_squared(spot, p)
                if away < best.0 { best = (away, ring, share) }
            }
        }
        guard !best.1.isEmpty else { return nil }
        var pull = DetailedBody.Pull()
        for (n, i) in best.1.enumerated() where best.2[n] > 1e-9 { pull.add(pulls[i], best.2[n]) }
        return pull.influence(limit: VertexSkinInfluence.room(best.1.lazy.map { pulls[$0] }))
    }

    /// The faces in and around the box of these places.
    func faces(around places: [V]) -> [Int] {
        guard let first = places.first else { return [] }
        let far = V(repeating: height * 0.12), low = places.reduce(first, simd_min) - far, high = places.reduce(first, simd_max) + far
        return faces.indices.filter { let p = points[faces[$0][0]]; return all(p .>= low) && all(p .<= high) }
    }

    /// The nearest place on a triangle, as shares of its corners.
    private static func nearest(_ p: V, _ a: V, _ b: V, _ c: V) -> V {
        let ab = b - a, ac = c - a, n = simd_cross(ab, ac), size = simd_length_squared(n)
        if size > 1e-30 {
            let v = simd_dot(simd_cross(p - a, ac), n) / size, w = simd_dot(simd_cross(ab, p - a), n) / size
            if v >= 0, w >= 0, v + w <= 1 { return [1 - v - w, v, w] }
        }
        func edge(_ x: V, _ y: V) -> (Double, Double) {
            let t = max(0, min(1, simd_dot(p - x, y - x) / max(simd_length_squared(y - x), 1e-30)))
            return (t, simd_distance_squared(p, x + (y - x) * t))
        }
        let one = edge(a, b), two = edge(b, c), three = edge(c, a)
        if one.1 <= two.1, one.1 <= three.1 { return [1 - one.0, one.0, 0] }
        return two.1 <= three.1 ? [0, 1 - two.0, two.0] : [three.0, 0, 1 - three.0]
    }

    static func normals(_ points: [V], _ faces: [[Int]]) -> [V] {
        var sums = [V](repeating: .zero, count: points.count)
        for face in faces where face.count > 2 {
            // Each corner counts by its angle, so that how a face is divided makes no difference.
            for k in face.indices {
                let p = points[face[k]], a = points[face[(k + 1) % face.count]] - p, b = points[face[(k + face.count - 1) % face.count]] - p, n = simd_cross(a, b), l = simd_length(n)
                if l > 1e-18 { sums[face[k]] += n / l * atan2(l, simd_dot(a, b)) }
            }
        }
        return sums.map { $0.normalized() ?? [0, 1, 0] }
    }

    /// Where a collar goes: the lowest place at which the neck is about as slim as it gets, so that it does not lie on the shoulders.
    func collar(square way: V) -> (place: V, size: Double) {
        let steps = (0...12).map { neck + up * (height * (0.006 + 0.004 * Double($0))) }
        let sizes = steps.map { spot -> Double in
            var sum = 0.0, count = 0.0
            for face in faces {
                for k in face.indices {
                    let i = face[k], j = face[(k + 1) % face.count]
                    guard arm[i] < 0.5, arm[j] < 0.5 else { continue }
                    let a = simd_dot(points[i] - spot, way), b = simd_dot(points[j] - spot, way)
                    guard a * b < 0 else { continue }
                    let p = points[i] + (points[j] - points[i]) * (a / (a - b)) - spot
                    sum += simd_length(p - way * simd_dot(p, way))
                    count += 1
                }
            }
            return count > 0 ? sum / count : .infinity
        }
        let least = sizes.min() ?? 0
        let at = sizes.firstIndex { $0 <= least * 1.2 } ?? 0
        return (steps[at], sizes[at].isFinite ? sizes[at] : height * 0.04)
    }

    /// How far along a limb a point lies: 0 at its start, 1 at the joint in the middle, 2 at its end.
    static func along(_ limb: [V], _ p: V) -> Double {
        func share(_ a: V, _ b: V) -> Double { simd_dot(p - a, b - a) / max(simd_length_squared(b - a), 1e-18) }
        let first = share(limb[0], limb[1]), second = share(limb[1], limb[2])
        return second > 0 && first > 0.5 ? 1 + second : min(first, 1)
    }
}

/// A piece of clothing made for one body.
struct FittedGarment {
    typealias V = SIMD3<Double>
    var points = [V](), pulls = [VertexSkinInfluence](), faces = [[Int]]()
    /// 0 is cloth, 1 is trim.
    var slots = [UInt32]()
}

extension Garment {
    typealias V = SIMD3<Double>

    /// Width of the lower trim on a shirt or jacket, relative to figure height.
    private static let hemWidth = 0.014

    /// How far outside the piece a place lies, in units of the body. Zero is the edge, and less is under the cloth.
    /// It takes the place and how much of it follows an arm and a leg.
    func cut(_ body: FittingBody, coveringSkin: Bool = false) -> (V, Double, Double) -> Double {
        let u = body.height, up = body.up
        func tall(_ p: V) -> Double { simd_dot(p, up) }
        func nearest(_ limbs: [[V]], _ p: V) -> [V] { simd_distance(p, limbs[0][1]) < simd_distance(p, limbs[1][1]) ? limbs[0] : limbs[1] }
        switch kind {
        case .shirt, .jacket:
            let isJacket = kind == .jacket, lean = simd_normalize(up + body.forward * 0.15)
            var collar = body.collar(square: lean)
            // The band at the neck ends below the chin, also where a jacket rises over a shirt. Chin and mouth stay free.
            // On coarse meshes the jacket lifts over broad shoulder faces by the
            // full fabric thickness. Reserve the extra rise below the jaw.
            let coarse = isJacket && body.hasBroadFaces
            let rise = u * (isJacket ? (coarse ? 0.036 : 0.030) + 0.012 * looseness : 0.022)
            // Under a large head the chin reaches out over the collar, which hides nothing there.
            let front = collar.size + u * (isJacket ? 0.040 : 0.018), hides = 1 - ease((body.chinAhead - front) / (u * 0.03))
            collar.place -= up * max(0, min(u * 0.045, tall(collar.place) + rise - (body.chin - u * 0.008))) * hides
            // A jacket opens lower and wider than a shirt, whose collar looks out.
            let open = isJacket ? u * 0.008 : 0, slope = isJacket ? 1.25 : 1.4
            var reach = 0.16 + sleeves * (isJacket ? 1.75 : 1.72)
            // The figure's own sleeve does not look out below this one.
            if let own = body.ownSleeve, own + 0.05 > reach, own - reach < 0.22 { reach = own + 0.05 }
            // A broad face can span the entire waist. Measure coverage to the
            // middle of the turned hem so removing trousers doesn't expose the
            // next row of chest vertices. The outer half still overlaps skin.
            let allowance = coveringSkin && body.hasBroadFaces ? u * Self.hemWidth / 2 : 0
            // A blouse ends inside the corset, above the belt.
            let hemLevel = isBlouse ? 0.52 - 0.13 * (length - 1) : (isJacket ? 0.115 : 0.12) - (isJacket ? 0.20 : 0.10) * (length - 1)
            let hem = body.crotch - allowance + body.trunk * hemLevel
            return { p, arm, _ in
                let limb = nearest(body.arms, p), size = simd_distance(limb[0], limb[1])
                var t = FittingBody.along(limb, p)
                if arm < 0.5 { t = min(t, 0) }
                let sleeve = (t - reach) * size
                guard arm < 0.5 else { return sleeve }
                // Shoulders are nearly level, so what lies under the shirt there is told by how far out it is as well.
                // The neckline runs up with the slope of the shoulders, so that it stays close to the neck however low it starts.
                let off = p - collar.place, level = simd_dot(off, lean), out = max(0, simd_length(off - lean * level) - collar.size * 1.15), ahead = simd_dot(off, body.forward), aside = simd_dot(off, body.across)
                // It climbs toward the shoulders and the back. In front it stays low, since the chin hangs over there.
                let climbs = ahead > 0 ? aside * aside / max(aside * aside + ahead * ahead, 1e-18) : 1, slant = level + open - out * slope * climbs
                // The slope would run on under a head that reaches out over the shoulders. Nothing above the chin belongs to the piece.
                let above = tall(p) - body.chin + u * 0.004, isHead = above > slant, high = max(slant, above)
                // The hem rises a little at the sides and falls at the back.
                let flat = p - body.neck, x = simd_dot(flat, body.across), z = simd_dot(flat, body.forward), wide = max(x * x + z * z, 1e-18)
                let beside = x * x / wide, back = z < 0 ? z * z / wide : 0, line = hem + body.trunk * (0.035 * beside * beside - 0.025 * back * back)
                // The chin limits the height of the collar, but the shoulder extends
                // well beyond it. Measure the overlap across that surface too.
                let shoulder = coveringSkin ? max(0, abs(aside) - collar.size * 1.15) : 0
                let span = isHead ? shoulder : out
                return max(sleeve, high < 0 ? -hypot(high, span) : high, line - tall(p))
            }
        case .trousers:
            let waist = body.crotch + body.trunk * 0.27, reach = 0.02 + length * 1.80
            return { p, arm, leg in
                guard arm < 0.2 else { return u }
                let limb = nearest(body.legs, p), size = simd_distance(limb[1], limb[2])
                var t = FittingBody.along(limb, p)
                if leg < 0.5 { t = min(t, 0.2) }
                return max((t - reach) * size, tall(p) - waist)
            }
        case .boots:
            let reach = 2 - bootHeight
            return { p, _, leg in
                guard leg > 0.5 else { return u }
                let limb = nearest(body.legs, p)
                return (reach - FittingBody.along(limb, p)) * simd_distance(limb[1], limb[2])
            }
        case .gloves:
            // The edge lies at the knuckles or beyond the webs between the fingers, never across a web. The thumb has one joint less.
            let cuff = 2 - 0.30 * length, open = sleeves > 0.95 ? Double.infinity : sleeves < 0.08 ? 0.02 : max(0.62, sleeves * 3.1)
            return { p, arm, _ in
                guard arm > 0.5 else { return u }
                let side = simd_distance(p, body.arms[0][2]) < simd_distance(p, body.arms[1][2]) ? 0 : 1, limb = body.arms[side], wrist = (cuff - FittingBody.along(limb, p)) * simd_distance(limb[1], limb[2])
                guard open.isFinite, !body.fingers[side].isEmpty else { return wrist }
                var best = (Double.infinity, -Double.infinity)
                for (f, joints) in body.fingers[side].enumerated() {
                    let first = f == 0 ? 1 : 0, end = f == 0 ? 1 + max(0.45, open * 0.68) : open
                    for k in first..<3 {
                        let a = joints[k], way = joints[k + 1] - a, l = simd_length(way), t = simd_dot(p - a, way) / (l * l), off = simd_distance(p, a + way * min(max(t, 0), 1))
                        if off < best.0 { best = (off, (Double(k) + (k == first ? min(t, 1) : k == 2 ? max(t, 0) : min(max(t, 0), 1)) - end) * l) }
                    }
                }
                return max(wrist, best.1)
            }
        case .hat:
            guard let line = body.skull.map(HatLine.init) else { return { _, _, _ in u } }
            return { p, _, _ in -line.height(p) }
        }
    }

    /// Where a distance is zero between 0 and 1. The guess stays when it is good enough.
    static func crossing(_ guess: Double, within: Double, _ off: (Double) -> Double) -> Double {
        guard abs(off(guess)) > within else { return guess }
        var low = 0.0, high = 1.0
        let starts = off(0) < 0
        for _ in 0..<24 { let t = (low + high) / 2; if (off(t) < 0) == starts { low = t } else { high = t } }
        return (low + high) / 2
    }

    /// Cuts the piece out of the body, moves it outward and finishes its edges.
    func fitted(to body: FittingBody, over worn: [FittedGarment] = []) throws -> FittedGarment {
        if let problem { throw PolyCoreError.invalidOperation(problem) }
        if kind == .hat { return try fittedHat(to: body) }
        let u = body.height, isTop = kind == .shirt || kind == .jacket
        let place = cut(body)
        var side = body.points.indices.map { place(body.points[$0], body.arm[$0], body.leg[$0]) }, slid = [Int: (Int, Double)]()
        struct Edge: Hashable { let a, b: Int; init(_ a: Int, _ b: Int) { self.a = min(a, b); self.b = max(a, b) } }

        // How far from i to j the cut lies. On a very coarse body one edge can reach from the chest to the hips, and the distance to the cut does not grow evenly along it.
        func crossing(_ i: Int, _ j: Int) -> Double {
            func off(_ t: Double) -> Double {
                place(body.points[i] + (body.points[j] - body.points[i]) * t, body.arm[i] * (1 - t) + body.arm[j] * t, body.leg[i] * (1 - t) + body.leg[j] * t)
            }
            return Self.crossing(side[i] / (side[i] - side[j]), within: u * 0.02, off)
        }

        // A point that almost lies on the cut slides onto it, which saves a row of slivers.
        for face in body.faces {
            for k in face.indices {
                let a = face[k], b = face[(k + 1) % face.count]
                for (i, j) in [(a, b), (b, a)] where side[i] * side[j] < 0 {
                    let share = crossing(i, j)
                    if share < 0.22, share > (slid[i]?.1 ?? -1) { slid[i] = (j, share) }
                }
            }
        }
        var points = [V](), pulls = [VertexSkinInfluence](), normals = [V](), made = [Int: Int](), between = [Edge: Int]()
        for i in slid.keys { side[i] = 0 }
        func mixed(_ i: Int, _ j: Int, _ t: Double) -> Int {
            points.append(body.points[i] + (body.points[j] - body.points[i]) * t)
            normals.append((body.normals[i] * (1 - t) + body.normals[j] * t).normalized() ?? body.normals[i])
            pulls.append(Self.mix(body.pulls[i], body.pulls[j], t))
            return points.count - 1
        }
        func corner(_ i: Int) -> Int {
            if let known = made[i] { return known }
            let new = slid[i].map { mixed(i, $0.0, $0.1) } ?? mixed(i, i, 0)
            made[i] = new
            return new
        }
        var faces = [[Int]]()
        for face in body.faces where face.contains(where: { side[$0] < 0 }) {
            var part = [Int]()
            for k in face.indices {
                let a = face[k], b = face[(k + 1) % face.count]
                if side[a] <= 0 { part.append(corner(a)) }
                if side[a] * side[b] < 0 {
                    let edge = Edge(a, b)
                    if between[edge] == nil { between[edge] = mixed(edge.a, edge.b, crossing(edge.a, edge.b)) }
                    part.append(between[edge]!)
                }
            }
            if part.count > 2 { faces.append(part) }
        }
        // Nails are pieces of their own, and a glove has none.
        if kind == .gloves { faces = Self.largePieces(faces, points.count) }
        guard !faces.isEmpty else { throw PolyCoreError.invalidOperation("The character has no surface where the \(kind.title.lowercased()) would be.") }

        Self.closeShortEdges(&faces, points)

        // The edges of the cut, each as a loop that runs with the faces.
        var after = [Int: Int](), owned = [Edge: Int](), around = [Set<Int>](repeating: [], count: points.count)
        for face in faces { for k in face.indices { let a = face[k], b = face[(k + 1) % face.count]; owned[Edge(a, b), default: 0] += 1; around[a].insert(b); around[b].insert(a) } }
        for face in faces { for k in face.indices { let a = face[k], b = face[(k + 1) % face.count]; if owned[Edge(a, b)] == 1 { after[a] = b } } }
        var loops = [[Int]](), left = Set(after.keys)
        while let start = left.min() {
            var loop = [Int](), at = start
            while left.remove(at) != nil { loop.append(at); at = after[at] ?? at }
            if loop.count > 2 { loops.append(loop) }
        }
        let onEdge = Set(after.keys), center = points.reduce(V.zero) { $0 + $1 } / Double(points.count)
        // At an edge, outward is square to the limb, also where the skin turns away, such as under a chin.
        var lift = [Int: V]()
        // Few points leave big flat faces at the neck, which need all of the room.
        let climb = Self.usualEdge(faces, points) < u * 0.016 ? 0.5 : 1
        let ways = loops.map { loop in
            let middle = loop.reduce(V.zero) { $0 + points[$1] } / Double(loop.count)
            var way = V.zero
            for k in loop.indices { way += simd_cross(points[loop[k]] - middle, points[loop[(k + 1) % loop.count]] - middle) }
            way = way.normalized() ?? body.up
            if simd_dot(way, middle - center) < 0 { way = -way }
            for i in loop {
                // Where the neck runs into the shoulders, a jacket has to clear the shirt upward as well.
                if kind == .jacket, simd_dot(way, body.up) > 0.5 { lift[i] = way * max(0, simd_dot(normals[i], way)) * climb }
                func flat(_ v: V) -> V { (v - way * simd_dot(v, way)).normalized() ?? .zero }
                normals[i] = (flat(normals[i]) * 0.5 + flat(points[i] - middle)).normalized() ?? normals[i]
            }
            return way
        }

        // Outward, then drawn tight like cloth: hollows and steps fill up, and nothing comes closer to the skin than it should.
        // On a small hand, a glove has less room as well, or the leather would fold between the fingers.
        let small = zip(body.arms, body.fingers).compactMap { arm, fingers in fingers.count > 1 ? simd_distance(arm[2], fingers[1][0]) / (u * 0.0476) : nil }.min().map { min($0, 1) } ?? 1
        let isGlove = kind == .gloves, least = u * (isGlove ? small * (0.0009 + 0.0014 * looseness) : 0.006 + 0.004 * looseness), room = least + u * (isGlove ? 0.0006 * small : 0.012) * looseness, skin = points
        // What is worn already lies between the skin and this piece.
        let under = ClothSearch(worn.map { ($0.points, $0.faces) }, cell: u * 0.03)
        var below = worn.isEmpty ? [Double](repeating: 0, count: points.count) : points.indices.map { i in
            // Only a shirt hangs far from the body. Anywhere else, cloth that far out belongs to the other leg or the shoulder.
            let isWaist = isTop && body.shares(pulls[i]).arm < 0.5 && simd_dot(skin[i], body.up) < body.crotch + body.trunk * 0.7
            // Between fingers, the sleeve of the other side is no layer below.
            if isGlove, FittingBody.along(body.arms[simd_distance(skin[i], body.arms[0][2]) < simd_distance(skin[i], body.arms[1][2]) ? 0 : 1], skin[i]) > 2.15 { return 0 }
            return under.reach(from: skin[i], along: normals[i], within: u * (isWaist ? 0.08 : 0.03))
        }
        var near = around.map { $0.sorted() }
        // The edge of a band below must not cut through, so the room it needs reaches a little further.
        if !worn.isEmpty {
            let size = Self.usualEdge(faces, points)
            for _ in 0..<max(1, min(4, Int((u * 0.025 / size).rounded()))) { below = below.indices.map { i in near[i].reduce(below[i]) { max($0, below[$1]) } } }
        }
        // The hem of a shirt or jacket stands off a little, which leaves room for thighs that are drawn up.
        if isTop && !isBlouse { for (loop, way) in zip(loops, ways) where simd_dot(way, body.up) < -0.5 { for i in loop { below[i] += u * (kind == .jacket ? 0.012 : 0.006) } } }
        if kind == .jacket { for (loop, way) in zip(loops, ways) where simd_dot(way, body.up) > 0.5 { for i in loop { below[i] += u * 0.006 } } }
        for i in onEdge { near[i] = near[i].filter { onEdge.contains($0) && (after[i] == $0 || after[$0] == i) } }
        for i in points.indices { points[i] += normals[i] * (room + below[i]) }
        for (i, way) in lift { points[i] += way * (room + below[i]) }
        // Smoothing would flatten the curve of a hem, and that of a jacket differently from that of the shirt under it.
        var held = [Int: Double]()
        if isTop { for (loop, way) in zip(loops, ways) where simd_dot(way, body.up) < -0.5 { for i in loop { held[i] = simd_dot(skin[i], body.up) } } }
        if isTop && !isBlouse { hang(&points, body) }
        // The cuff of a wide glove opens toward the elbow.
        if isGlove {
            for i in points.indices {
                let limb = body.arms[simd_distance(skin[i], body.arms[0][2]) < simd_distance(skin[i], body.arms[1][2]) ? 0 : 1], t = FittingBody.along(limb, skin[i])
                let open = min(max((1.94 - t) / max(0.30 * length - 0.06, 0.02), 0), 1)
                // Around the wrist the leather stands off a little, so that the hand does not look pinched.
                let ease = max(0, 1 - abs(t - 1.97) / 0.14)
                let more = u * small * looseness * (0.0055 * open + 0.0030 * ease * ease * (3 - 2 * ease))
                below[i] += more
                points[i] += normals[i] * more
            }
        }
        // A boot stands on the ground that the foot stood on.
        let floor = kind == .boots ? body.points.map { simd_dot($0, body.up) }.min()! : -.infinity
        func stand(_ p: V) -> V { p + body.up * max(0, floor - simd_dot(p, body.up)) }
        if kind == .boots { points = points.map(stand) }
        for _ in 0..<max(4, min(24, Int((u * 0.16 / Self.usualEdge(faces, skin)).rounded()))) {
            let old = points
            for i in points.indices where !near[i].isEmpty {
                let middle = near[i].reduce(V.zero) { $0 + old[$1] } / Double(near[i].count)
                var p = old[i] + (middle - old[i]) * 0.5
                let out = simd_dot(p - skin[i], normals[i])
                if out < least + below[i] { p += normals[i] * (least + below[i] - out) }
                if let level = held[i] { p += body.up * (level - simd_dot(p, body.up)) }
                points[i] = kind == .boots ? stand(p) : p
            }
        }

        if isGlove { showHand(in: &points, faces: faces, skin: skin, normals: normals, least: least, body: body) }
        let heeled = isHeeled ? HeeledBoot(points, body: body, floor: floor) : nil
        heeled?.shape(&points, skin: skin, normals: normals, closest: below.map { $0 + least * 0.6 })
        if isTop {
            let edge = Self.usualEdge(faces, skin)
            for (i, h) in folds(points, pulls, body, edge: edge).enumerated() where h != 0 {
                // A crease goes in as far as the skin and what is worn below allow.
                points[i] += normals[i] * max(h, min(0, least * 0.8 + below[i] - simd_dot(points[i] - skin[i], normals[i])))
            }
        }

        var result = FittedGarment(points: points, pulls: pulls, faces: faces, slots: [UInt32](repeating: 0, count: faces.count))
        for (loop, way) in zip(loops, ways) { finish(loop, way, skin: skin, normals: normals, height: u, body: body, into: &result) }
        if isBlouse { result.buttonFront(on: body) }
        if let heeled {
            result.paint(heeled.worn(result.points), slot: 2)
            heeled.addSoles(to: &result, slot: 1)
        } else if kind == .boots { result.paint(result.points.map { simd_dot($0, body.up) - floor - u * 0.011 }) }
        // A band around the wrist.
        if isGlove, length > 0.45 {
            result.paint(result.points.map { p in
                let limb = body.arms[simd_distance(p, body.arms[0][2]) < simd_distance(p, body.arms[1][2]) ? 0 : 1]
                return (abs(FittingBody.along(limb, p) - 1.965) - 0.028) * simd_distance(limb[1], limb[2])
            })
        }
        if kind == .jacket {
            result.paint(result.points.map { p in simd_dot(p - body.neck, body.forward) < 0 ? u : abs(simd_dot(p - body.neck, body.across)) - u * 0.0065 })
        }
        result.dropLoosePoints()
        result.splitBentFaces()
        return result
    }

    /// What leather shows of the hand in it: the knuckles with the dips between them, the ball of the thumb, and folds where the wrist bends.
    /// Drawn tight, it would be a smooth bag.
    private func showHand(in points: inout [V], faces: [[Int]], skin: [V], normals: [V], least: Double, body: FittingBody) {
        let out = FittingBody.normals(points, faces)
        for (side, fingers) in body.fingers.enumerated() where fingers.count == 5 {
            let wrist = body.arms[side][2], roots = fingers.dropFirst().map { $0[0] }, wide = roots[0] - roots[3]
            guard let along = ((roots[1] + roots[2]) / 2 - wrist).normalized(), let thumb = (wide - along * simd_dot(wide, along)).normalized() else { continue }
            let back = simd_cross(thumb, along) * (side == 0 ? 1 : -1), s = simd_length(wide) / 1.35
            func inHand(_ p: V) -> V { let d = p - wrist; return V(simd_dot(d, along), simd_dot(d, back), simd_dot(d, thumb)) / s }
            let knuckles = roots.map(inHand)
            func bump(_ x: Double, _ z: Double, _ long: Double, _ wide: Double) -> Double { exp(-x * x / (long * long) - z * z / (wide * wide)) }
            for i in points.indices {
                let q = inHand(skin[i])
                guard simd_length(q) < 3.2, q.x > -1.2, simd_distance(skin[i], wrist) <= simd_distance(skin[i], body.arms[1 - side][2]) else { continue }
                let up = simd_dot(out[i], back), top = min(max(up * 1.6, 0), 1), under = min(max(-up * 1.6, 0), 1)
                var move = 0.0
                for k in knuckles { move += 0.135 * top * bump(q.x - k.x, q.z - k.z, 0.21, 0.165) }
                for (a, b) in zip(knuckles, knuckles.dropFirst()) { move -= 0.06 * top * bump(q.x - (a.x + b.x) / 2 - 0.04, q.z - (a.z + b.z) / 2, 0.24, 0.09) }
                move += under * (0.11 * bump(q.x - 0.88, q.z - 0.52, 0.52, 0.34) + 0.055 * bump(q.x - 0.78, q.z + 0.56, 0.62, 0.26) - 0.05 * bump(q.x - 1.24, q.z + 0.06, 0.42, 0.30))
                // The web beside the thumb stretches most, so the leather has more room there.
                let web = (q - (inHand(fingers[0][1]) + knuckles[0]) / 2) / 0.42
                move += 0.075 * exp(-simd_dot(web, web))
                // No fold goes all the way around, and none is quite straight.
                let turn = atan2(simd_dot(out[i], back), simd_dot(out[i], thumb))
                for (n, fold) in [(-0.40, 0.10, 0.4), (-0.03, -0.12, 2.6), (0.34, 0.09, -0.9)].enumerated() {
                    let x = q.x - fold.0 - fold.1 * sin(turn + Double(n)), share = 0.35 + 0.65 * (0.5 + 0.5 * cos(turn - fold.2))
                    move += share * (0.115 * bump(x, 0, 0.125, 1) - 0.030 * bump(x - 0.185, 0, 0.09, 1))
                }
                points[i] += out[i] * (move * s)
                let gap = simd_dot(points[i] - skin[i], normals[i])
                if gap < least { points[i] += normals[i] * (least - gap) }
            }
        }
    }

    /// Whether an edge goes around the wrist or the arm, and not around a finger.
    private func isWrist(_ loop: [Int], _ skin: [V], _ body: FittingBody) -> Bool {
        let middle = loop.reduce(V.zero) { $0 + skin[$1] } / Double(loop.count)
        return body.arms.contains { FittingBody.along($0, middle) < 2.05 && simd_distance(middle, $0[2]) < simd_distance($0[1], $0[2]) }
    }

    /// Leaves out the pieces that are far smaller than the largest one.
    private static func largePieces(_ faces: [[Int]], _ count: Int) -> [[Int]] {
        var leader = Array(0..<count), size = [Int: Int]()
        func top(_ i: Int) -> Int { var i = i; while leader[i] != i { leader[i] = leader[leader[i]]; i = leader[i] }; return i }
        for face in faces { for i in face.dropFirst() { leader[top(i)] = top(face[0]) } }
        for face in faces { size[top(face[0]), default: 0] += 1 }
        let most = size.values.max() ?? 0
        return faces.filter { size[top($0[0])]! * 4 > most }
    }

    private static func usualEdge(_ faces: [[Int]], _ points: [V]) -> Double {
        let sizes = faces.flatMap { f in f.indices.map { simd_distance(points[f[$0]], points[f[($0 + 1) % f.count]]) } }.sorted()
        return max(sizes[sizes.count / 2], 1e-12)
    }

    /// How far folds lift or sink each point: around the elbow, out of the armpit, at the waist and down to the hem.
    private func folds(_ points: [V], _ pulls: [VertexSkinInfluence], _ body: FittingBody, edge: Double) -> [Double] {
        let u = body.height, wide = max(u * 0.0085, edge * 1.1), high = u * (0.0042 + 0.0040 * looseness)
        // Few points cannot show a fold, and the simple figure is meant to be plain.
        guard edge < u * 0.016 else { return [Double](repeating: 0, count: points.count) }
        typealias Fold = (from: SIMD2<Double>, to: SIMD2<Double>, size: Double)
        // Along the arm as in `along`, then around it: 0 is in front, and a quarter turn is on top.
        let arm: [Fold] = [([0.95, 0.0], [0.80, 1.5], 1), ([1.03, 0.1], [1.03, 1.8], 0.8), ([1.10, 0.0], [1.27, 1.4], 0.9), ([0.96, -0.2], [0.84, -1.6], 0.9), ([1.09, -0.2], [1.24, -1.5], 0.8),
                           ([0.10, -1.3], [0.34, -0.1], 1), ([0.20, -1.5], [0.50, -0.7], 0.8), ([0.14, -1.9], [0.40, -2.8], 0.9), ([1.66, 0.3], [1.56, 1.6], 0.7), ([1.72, -0.4], [1.60, -1.6], 0.6)]
        // How high on the trunk, then around it: 0 is in front, and the left side is a quarter turn. The two sides are alike, not the same.
        let trunk: [Fold] = [([0.80, 1.20], [0.68, 0.72], 1), ([0.72, 1.35], [0.60, 0.95], 0.7), ([0.46, 1.50], [0.36, 0.75], 1), ([0.38, 1.55], [0.26, 1.00], 0.8), ([0.44, 1.75], [0.36, 2.45], 1), ([0.36, 1.70], [0.25, 2.15], 0.7), ([0.80, 1.95], [0.66, 2.40], 0.8),
                             ([0.80, -1.22], [0.66, -0.80], 0.9), ([0.43, -1.45], [0.35, -0.85], 0.9), ([0.36, -1.55], [0.22, -1.10], 0.9), ([0.46, -1.75], [0.37, -2.35], 0.9), ([0.79, -1.95], [0.68, -2.50], 0.8)]
        func fold(_ p: SIMD2<Double>, _ folds: [Fold], _ scale: SIMD2<Double>) -> Double {
            var sum = 0.0
            for f in folds {
                let a = f.from * scale, way = (f.to - f.from) * scale, long = simd_length(way), off = p * scale - a, t = simd_dot(off, way) / (long * long)
                guard t > -0.15, t < 1.15 else { continue }
                // It begins at once and runs out softly. Beside the ridge lies a narrower crease.
                let x = (off.x * way.y - off.y * way.x) / long / wide * (way.y * way.x < 0 ? -1 : 1), run = ease((t + 0.15) / 0.3) * ease((1.15 - t) / 0.75)
                guard abs(x) < 4 else { continue }
                sum += f.size * run * (exp(-(x + 0.55) * (x + 0.55)) - 0.75 * exp(-(x - 0.75) * (x - 0.75) * 2.2))
            }
            return sum
        }
        return points.indices.map { i in
            let p = points[i], share = body.shares(pulls[i]).arm
            var h = 0.0
            if share > 0.02 {
                let limb = simd_distance(p, body.arms[0][1]) < simd_distance(p, body.arms[1][1]) ? body.arms[0] : body.arms[1], t = FittingBody.along(limb, p)
                let from = t > 1 ? limb[1] : limb[0], way = simd_normalize(t > 1 ? limb[2] - limb[1] : limb[1] - limb[0]), off = (p - from) - way * simd_dot(p - from, way)
                h += share * fold([t, atan2(simd_dot(off, body.up), simd_dot(off, body.forward))], arm, [simd_distance(limb[0], limb[1]), max(simd_length(off), u * 0.01)])
            }
            if share < 0.98 {
                let flat = p - body.neck, x = simd_dot(flat, body.across), z = simd_dot(flat, body.forward), level = (simd_dot(p, body.up) - body.crotch) / body.trunk, turn = atan2(x, z)
                h += (1 - share) * fold([level, turn], trunk, [body.trunk, max((x * x + z * z).squareRoot(), u * 0.01)])
                // The hem falls in soft waves, not in a ring.
                let low = 1 - ease((level - 0.02) / 0.30)
                h += (1 - share) * low * (0.9 * sin(5 * turn + 0.7) + 0.5 * sin(8 * turn + 2.1))
            }
            return h * high
        }
    }

    /// A shirt hangs from the chest to the hem and does not follow the waist all the way in.
    private func hang(_ points: inout [V], _ body: FittingBody) {
        let up = body.up, bins = 24, foot = body.neck - up * simd_dot(body.neck, up)
        func round(_ p: V) -> (level: Double, angle: Double, size: Double) {
            let flat = p - foot, x = simd_dot(flat, body.across), z = simd_dot(flat, body.forward)
            return ((simd_dot(p, up) - body.crotch) / body.trunk, (atan2(z, x) / (2 * .pi) + 1) * Double(bins), (x * x + z * z).squareRoot())
        }
        let places = points.map(round)
        var chest = [Double](repeating: 0, count: bins), hip = chest
        for p in places {
            let bin = Int(p.angle.rounded()) % bins
            for near in [bin, (bin + 1) % bins, (bin + bins - 1) % bins] {
                if (0.50...0.72).contains(p.level) { chest[near] = max(chest[near], p.size) }
                if p.level < 0.30 { hip[near] = max(hip[near], p.size) }
            }
        }
        for (i, p) in places.enumerated() where p.level < 0.62 && p.size > 1e-9 {
            let a = Int(p.angle), t = p.angle - Double(a), b = (a + 1) % bins, c = a % bins
            let top = chest[c] * (1 - t) + chest[b] * t, low = hip[c] * (1 - t) + hip[b] * t, share = max(0, min(1, (p.level - 0.12) / 0.45))
            // An arm that hangs down counts for nothing here, so a chest never gives more than a little beyond the hips.
            let goal = low + (min(top, low * 1.25) - low) * share, more = (goal - p.size) * (0.12 + 0.75 * looseness)
            guard more > 0 else { continue }
            let flat = points[i] - foot, out = flat - up * simd_dot(flat, up)
            points[i] += out / p.size * more * min(1, (0.62 - p.level) / 0.12)
        }
    }

    /// Where a cut passes close to a corner, its edge would have a stub that a band cannot follow. Both ends become one point.
    private static func closeShortEdges(_ faces: inout [[Int]], _ points: [V]) {
        for _ in 0..<4 {
            var directed = Set<SIMD2<Int>>(), rim = [(a: Int, b: Int, size: Double)]()
            for face in faces { for k in face.indices { directed.insert([face[k], face[(k + 1) % face.count]]) } }
            for face in faces { for k in face.indices { let a = face[k], b = face[(k + 1) % face.count]; if !directed.contains([b, a]) { rim.append((a, b, simd_distance(points[a], points[b]))) } } }
            guard !rim.isEmpty else { return }
            let usual = rim.map(\.size).sorted()[rim.count / 2]
            var into = [Int: Int](), busy = Set<Int>()
            for edge in rim.sorted(by: { ($0.size, $0.a) < ($1.size, $1.a) }) where edge.size < usual * 0.35 && !busy.contains(edge.a) && !busy.contains(edge.b) {
                into[edge.b] = edge.a
                busy.formUnion([edge.a, edge.b])
            }
            guard !into.isEmpty else { return }
            faces = faces.compactMap { face in
                var kept = [Int]()
                for i in face.map({ into[$0] ?? $0 }) where kept.last != i { kept.append(i) }
                if kept.count > 1, kept.first == kept.last { kept.removeLast() }
                return kept.count > 2 ? kept : nil
            }
        }
    }

    /// A band around an edge, thicker than the cloth, that turns inward and ends just above the skin.
    private func finish(_ loop: [Int], _ way: V, skin: [V], normals: [V], height u: Double, body: FittingBody, into cloth: inout FittedGarment) {
        let n = loop.count
        let isGlove = kind == .gloves, thick = u * (isGlove ? isWrist(loop, skin, body) ? 0.0012 : 0.0004 : 0.0035), wide = u * (isGlove ? isWrist(loop, skin, body) ? 0.006 : 0.0016 : simd_dot(way, body.up) > 0.5 ? kind == .shirt ? 0.018 : kind == .jacket ? 0.011 : 0.014 : Self.hemWidth), inside = u * (isGlove ? 0.0003 : 0.0015)
        // The far end of the band bends with the skin that it lies over, not with the skin at the cut.
        let ends = loop.map { skin[$0] + way * wide }, near = body.faces(around: ends)
        let further = Dictionary(uniqueKeysWithValues: zip(loop, ends).map { ($0, body.pull(near: $1, among: near) ?? cloth.pulls[$0]) })
        func row(_ isFar: Bool, _ place: (Int) -> V) -> [Int] {
            loop.map { i in
                cloth.points.append(place(i))
                cloth.pulls.append(isFar ? further[i]! : cloth.pulls[i])
                return cloth.points.count - 1
            }
        }
        func strip(_ a: [Int], _ b: [Int], _ slot: UInt32) {
            for k in 0..<n { let m = (k + 1) % n; cloth.faces.append([a[m], a[k], b[k], b[m]]); cloth.slots.append(slot) }
        }
        let base = cloth.points
        let step = row(false) { base[$0] + normals[$0] * thick }, rim = row(true) { base[$0] + normals[$0] * thick + way * wide }
        let turn = row(true) { skin[$0] + normals[$0] * inside + way * wide }, deep = row(false) { skin[$0] + normals[$0] * inside }
        strip(loop, step, 1)
        strip(step, rim, 1)
        strip(rim, turn, 1)
        strip(turn, deep, 1)
    }

    static func mix(_ a: VertexSkinInfluence, _ b: VertexSkinInfluence, _ t: Double) -> VertexSkinInfluence {
        guard t > 0 else { return a }
        var pull = DetailedBody.Pull()
        for (part, amount) in [(a, 1 - t), (b, t)] { pull.add(part, amount) }
        return pull.influence(limit: VertexSkinInfluence.room([a, b]))
    }
}

extension FittedGarment {
    /// Leaves away what lies deeper than `depth` under other pieces.
    mutating func end(under pieces: [Garment], on body: FittingBody, depth: Double) {
        guard !pieces.isEmpty else { return }
        let fields = pieces.map { $0.cut(body) }
        let deep = points.indices.map { i in let share = body.shares(pulls[i]); return -depth - fields.map { $0(points[i], share.arm, share.leg) }.min()! }
        keep(deep)
        // An edge that the band of the outer piece covers all around is never seen, such as a cuff inside a sleeve.
        var leader = Array(points.indices), seen = Set<Int>()
        func top(_ i: Int) -> Int { var i = i; while leader[i] != i { leader[i] = leader[leader[i]]; i = leader[i] }; return i }
        for face in faces { for i in face.dropFirst() { leader[top(i)] = top(face[0]) } }
        for i in Set(faces.joined()) {
            let share = body.shares(pulls[i])
            if fields.map({ $0(points[i], share.arm, share.leg) }).min()! > body.height * 0.0155 { seen.insert(top(i)) }
        }
        let shown = faces.map { seen.contains(top($0[0])) }
        slots = zip(slots, shown).filter(\.1).map(\.0)
        faces = zip(faces, shown).filter(\.1).map(\.0)
        dropLoosePoints()
    }

    /// Cuts everything away where the value is above zero.
    /// `crossing` finds the place along an edge where the value is not even between its ends.
    mutating func keep(_ value: [Double], crossing: ((V, V, VertexSkinInfluence, VertexSkinInfluence, Double) -> Double)? = nil) {
        var between = [SIMD2<Int>: Int](), kept = [[Int]](), parts = [UInt32]()
        for (face, slot) in zip(faces, slots) where face.contains(where: { value[$0] < 0 }) {
            var part = [Int]()
            for k in face.indices {
                let a = face[k], b = face[(k + 1) % face.count]
                if value[a] <= 0 { part.append(a) }
                guard value[a] * value[b] < 0 else { continue }
                let edge = SIMD2(min(a, b), max(a, b))
                if between[edge] == nil {
                    // Not quite at a corner, or two points would lie in one place.
                    let even = value[edge.x] / (value[edge.x] - value[edge.y])
                    let t = min(0.98, max(0.02, crossing?(points[edge.x], points[edge.y], pulls[edge.x], pulls[edge.y], even) ?? even))
                    between[edge] = points.count
                    points.append(points[edge.x] + (points[edge.y] - points[edge.x]) * t)
                    pulls.append(Garment.mix(pulls[edge.x], pulls[edge.y], t))
                }
                part.append(between[edge]!)
            }
            if part.count > 2 { kept.append(part); parts.append(slot) }
        }
        faces = kept
        slots = parts
    }

    /// Everything where the value is below zero becomes trim. Faces are cut there.
    mutating func paint(_ value: [Double], slot new: UInt32 = 1) {
        var between = [SIMD2<Int>: Int](), all = [[Int]](), parts = [UInt32]()
        func paintPart(_ face: [Int], _ slot: UInt32) {
            guard face.contains(where: { value[$0] < 0 }) else { all.append(face); parts.append(slot); return }
            guard face.contains(where: { value[$0] > 0 }) else { all.append(face); parts.append(new); return }
            var low = [Int](), high = [Int]()
            for k in face.indices {
                let a = face[k], b = face[(k + 1) % face.count]
                if value[a] <= 0 { low.append(a) }
                if value[a] >= 0 { high.append(a) }
                guard value[a] * value[b] < 0 else { continue }
                let edge = SIMD2(min(a, b), max(a, b))
                if between[edge] == nil {
                    let t = min(0.98, max(0.02, value[edge.x] / (value[edge.x] - value[edge.y])))
                    between[edge] = points.count
                    points.append(points[edge.x] + (points[edge.y] - points[edge.x]) * t)
                    pulls.append(Garment.mix(pulls[edge.x], pulls[edge.y], t))
                }
                low.append(between[edge]!)
                high.append(between[edge]!)
            }
            if low.count > 2 { all.append(low); parts.append(new) }
            if high.count > 2 { all.append(high); parts.append(slot) }
        }
        for (face, slot) in zip(faces, slots) {
            // An alternating cut (for example across a glove cuff) has more
            // than two crossings. Joining both sets of corners into polygons
            // would paint the center twice. Split along one diagonal first,
            // keeping the average color at the center of a saddle quad.
            if face.count >= 4 {
                var crossings = 0
                for k in face.indices where (value[face[k]] < 0) != (value[face[(k + 1) % face.count]] < 0) {
                    crossings += 1
                }
                if crossings > 2 {
                    let trim = face.reduce(0.0) { $0 + value[$1] } < 0
                    let start = face.firstIndex { (value[$0] < 0) == trim }!
                    for i in 1..<(face.count - 1) {
                        paintPart([face[start], face[(start + i) % face.count], face[(start + i + 1) % face.count]], slot)
                    }
                    continue
                }
            }
            paintPart(face, slot)
        }
        faces = all
        slots = parts
    }

    /// Whether opposite edges of a quad cross or nearly do, seen the way a mesh is checked. Its two triangles never can.
    private static func crosses(_ p: [V]) -> Bool {
        let n = simd_cross(p[2] - p[0], p[3] - p[1]), m = simd_abs(n), axis = m.x >= m.y && m.x >= m.z ? 0 : m.y >= m.z ? 1 : 2, u = (axis + 1) % 3, v = (axis + 2) % 3, least = 0.01 * m[axis]
        func side(_ a: Int, _ b: Int, _ c: Int) -> Double { (p[b][u] - p[a][u]) * (p[c][v] - p[a][v]) - (p[b][v] - p[a][v]) * (p[c][u] - p[a][u]) }
        func isClear(_ a: Int, _ b: Int, _ c: Int, _ d: Int) -> Bool { let one = side(a, b, c), two = side(a, b, d); return min(abs(one), abs(two)) > least && one * two > 0 }
        return !(isClear(0, 1, 2, 3) || isClear(2, 3, 0, 1)) || !(isClear(1, 2, 3, 0) || isClear(3, 0, 1, 2))
    }

    /// A four-sided face that folds over itself becomes two triangles.
    mutating func splitBentFaces() {
        var all = [[Int]](), parts = [UInt32]()
        for (face, slot) in zip(faces, slots) {
            func normal(_ a: Int, _ b: Int, _ c: Int) -> V { simd_cross(points[face[b]] - points[face[a]], points[face[c]] - points[face[a]]).normalized() ?? .zero }
            guard face.count == 4, simd_dot(normal(0, 1, 2), normal(0, 2, 3)) < 0.3 || simd_dot(normal(1, 2, 3), normal(1, 3, 0)) < 0.3 || Self.crosses(face.map { points[$0] }) else { all.append(face); parts.append(slot); continue }
            let first = simd_dot(normal(0, 1, 2), normal(0, 2, 3)) >= simd_dot(normal(1, 2, 3), normal(1, 3, 0))
            all += (first ? [[0, 1, 2], [0, 2, 3]] : [[1, 2, 3], [1, 3, 0]]).map { $0.map { face[$0] } }
            parts += [slot, slot]
        }
        faces = all
        slots = parts
    }

    /// Cut faces that fold over themselves, or that have more than four corners, become triangles, and those without area go. Such cloth is never refused.
    mutating func useWholeFaces(_ height: Double) {
        var all = [[Int]](), parts = [UInt32]()
        let least = height * height * 1e-10
        for (face, slot) in zip(faces, slots) {
            func area(_ t: [Int]) -> V { simd_cross(points[t[1]] - points[t[0]], points[t[2]] - points[t[0]]) / 2 }
            let whole = (0..<face.count).reduce(V.zero) { $0 + simd_cross(points[face[$1]], points[face[($1 + 1) % face.count]]) }.normalized() ?? .zero
            // A corner that turns the other way, or hardly at all, makes a face that no triangle fan fills.
            let isPlain = face.count == 3 || face.count == 4 && Ruffle.whole(face, points).count == 1 && (0..<4).allSatisfy { k in simd_dot(area([face[k], face[(k + 1) % 4], face[(k + 2) % 4]]), whole) > max(least, 0.02 * simd_length(area([face[k], face[(k + 1) % 4], face[(k + 2) % 4]]))) }
            var pieces = [face]
            if !isPlain {
                // The fan whose smallest triangle faces most clearly the way of the whole face.
                let fans = face.indices.map { k in (1..<(face.count - 1)).map { [face[k], face[(k + $0) % face.count], face[(k + $0 + 1) % face.count]] } }
                pieces = fans.max { a, b in a.map { simd_dot(area($0), whole) }.min()! < b.map { simd_dot(area($0), whole) }.min()! }!
            }
            for piece in pieces where piece.count > 3 || simd_length(area(piece)) > least { all.append(piece); parts.append(slot) }
        }
        faces = all
        slots = parts
        dropLoosePoints()
    }

    /// Leaves out what no mesh can have: edges without length, faces that lie on each other, and corners that fold over.
    mutating func tidy(_ size: Double) {
        var place = [SIMD3<Int64>: Int](), into = Array(points.indices)
        for i in points.indices {
            let p = points[i] / (size * 1e-6), cell = SIMD3(Int64(p.x.rounded()), Int64(p.y.rounded()), Int64(p.z.rounded()))
            if let first = place[cell] { into[i] = first } else { place[cell] = i }
        }
        /// Whether two edges at a corner nearly lie on each other.
        func isPinched(_ ring: [Int]) -> Bool {
            ring.indices.contains { k in
                let p = points[ring[k]], a = points[ring[(k + 1) % ring.count]] - p, b = points[ring[(k + ring.count - 1) % ring.count]] - p
                return simd_length(simd_cross(a, b)) < 0.02 * simd_length(a) * simd_length(b)
            }
        }
        var known = Set<Set<Int>>(), all = [[Int]](), parts = [UInt32]()
        for (face, slot) in zip(faces, slots) {
            var ring = [Int]()
            for i in face.map({ into[$0] }) where ring.last != i { ring.append(i) }
            if ring.count > 1, ring.first == ring.last { ring.removeLast() }
            guard ring.count > 2, Set(ring).count == ring.count else { continue }
            // Many corners in a fold can cross. Triangles cannot.
            var pieces = [ring]
            if ring.count > 4 || ring.count == 4 && isPinched(ring) {
                let n = ring.indices.reduce(V.zero) { $0 + simd_cross(points[ring[$1]] - points[ring[0]], points[ring[($1 + 1) % ring.count]] - points[ring[0]]) }.normalized() ?? .zero
                func fan(_ s: Int) -> [[Int]] { (1..<(ring.count - 1)).map { [ring[s], ring[(s + $0) % ring.count], ring[(s + $0 + 1) % ring.count]] } }
                func worst(_ fan: [[Int]]) -> Double { fan.map { simd_dot(simd_cross(points[$0[1]] - points[$0[0]], points[$0[2]] - points[$0[0]]).normalized() ?? .zero, n) }.min()! }
                pieces = ring.indices.map(fan).max { worst($0) < worst($1) }!
            }
            for piece in pieces where known.insert(Set(piece)).inserted { all.append(piece); parts.append(slot) }
        }
        faces = all
        slots = parts
        dropLoosePoints()
    }

    /// Adjacent skin triangles can belong to different garments. After clipping and
    /// welding, two patches on this piece may share only a point. Give each fan
    /// connected by edges its own vertex, preserving the position and skin weights.
    mutating func separateSkinFans(firstSlot: UInt32) {
        var corners = [(face: Int, corner: Int)](), links = [Int](), ends = [SIMD2<Int>: Int]()
        func root(_ i: Int) -> Int {
            var i = i
            while links[i] != i { links[i] = links[links[i]]; i = links[i] }
            return i
        }
        for f in faces.indices where slots[f] >= firstSlot {
            let face = faces[f]
            for k in face.indices {
                let i = corners.count
                corners.append((f, k))
                links.append(i)
                for other in [face[(k + face.count - 1) % face.count], face[(k + 1) % face.count]] {
                    let end = SIMD2(face[k], other)
                    if let earlier = ends.updateValue(i, forKey: end) {
                        let fan = root(earlier)
                        links[fan] = i
                    }
                }
            }
        }
        var used = Set<Int>(), vertex = [Int: Int]()
        for (i, (f, k)) in corners.enumerated() {
            let fan = root(i), point = faces[f][k]
            if let known = vertex[fan] { faces[f][k] = known }
            else if used.insert(point).inserted { vertex[fan] = point }
            else {
                vertex[fan] = points.count
                faces[f][k] = points.count
                points.append(points[point])
                pulls.append(pulls[point])
            }
        }
    }

    mutating func dropLoosePoints() {
        var place = [Int: Int](), kept = [Int]()
        for i in Set(faces.joined()).sorted() { place[i] = kept.count; kept.append(i) }
        points = kept.map { points[$0] }
        pulls = kept.map { pulls[$0] }
        faces = faces.map { $0.map { place[$0]! } }
    }

    var triangleCount: Int { faces.reduce(0) { $0 + $1.count - 2 } }

    /// The same piece with fewer triangles, or the least that it can have.
    func reduced(to triangles: Int, bones count: Int, poses: [Double]) -> (fit: FittedGarment?, least: Int?) {
        guard let mesh = try? mesh(id: MeshID(), smooth: false) else { return (nil, nil) }
        // The reduction weighs the four strongest bones. The finished points keep all of theirs.
        let four = pulls.map(\.four), joints = four.flatMap { pull in (0..<4).map { pull.jointIndices[$0] } }, shares = four.flatMap { pull in (0..<4).map { pull.weights[$0] } }
        let made = mesh.reduce(to: triangles, symmetric: true, bones: (joints, shares), poses: poses, poseCount: poses.count / (16 * max(count, 1)), boneCount: count)
        guard let small = made.mesh else { return (nil, Int(made.report.after)) }
        let place = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
        var mixed = [UInt64: DetailedBody.Pull]()
        let room = VertexSkinInfluence.room(pulls)
        for source in made.sources {
            guard let i = place[source.sourceID] else { continue }
            mixed[source.vertexID, default: .init()].add(pulls[i], source.weight)
        }
        let vertices = small.vertices, index = Dictionary(uniqueKeysWithValues: vertices.enumerated().map { ($1.id, $0) }), corners = small.corners
        var fit = FittedGarment()
        fit.points = vertices.map { SIMD3(pgVec3d: $0.position) }
        // A point without sources is one that stayed as it was.
        fit.pulls = vertices.compactMap { vertex in mixed[vertex.id]?.influence(limit: room) ?? place[vertex.id].map { pulls[$0] } }
        guard fit.pulls.count == fit.points.count else { return (nil, triangleCount) }
        fit.faces = small.faces.map { face in (0..<Int(face.cornerCount)).map { index[corners[Int(face.cornerStart) + $0].vertexID]! } }
        fit.slots = small.faces.map(\.materialSlot)
        return (fit, nil)
    }

    func mesh(id: MeshID, smooth: Bool) throws -> MeshHandle {
        let mesh = try MeshHandle.buildFromRaw(id: id, positions: points, faceCornerCounts: faces.map { UInt32($0.count) }, faceVertexIndices: faces.flatMap { $0.map(UInt32.init) }, cornerUVs: nil, faceMaterialSlots: slots).get().mesh
        return smooth ? try mesh.smoothlyShaded() : mesh
    }
}

/// Finds how far clothes reach out from a point of the skin.
struct ClothSearch {
    private typealias V = SIMD3<Double>
    struct Hit {
        let face: Int, corner: Int
        let u: Double, v: Double

        /// The same location on the original fan triangle, before it was posed.
        func position(on ring: [Int], in points: [SIMD3<Double>]) -> SIMD3<Double> {
            points[ring[0]] * (1 - u - v) + points[ring[corner]] * u + points[ring[corner + 1]] * v
        }
    }

    private var triangles = [(V, V, V)](), cells = [SIMD3<Int32>: [Int32]]()
    private var owners = [(face: Int, corner: Int)]()
    private let cell: Double

    init(_ worn: [(points: [SIMD3<Double>], faces: [[Int]])], cell: Double) {
        self.cell = cell
        for piece in worn {
            for (f, face) in piece.faces.enumerated() {
                for k in 1..<(face.count - 1) {
                    let t = (piece.points[face[0]], piece.points[face[k]], piece.points[face[k + 1]]), index = Int32(triangles.count)
                    triangles.append(t)
                    owners.append((f, k))
                    let low = place(simd_min(t.0, simd_min(t.1, t.2))), high = place(simd_max(t.0, simd_max(t.1, t.2)))
                    for x in low.x...high.x { for y in low.y...high.y { for z in low.z...high.z { cells[[x, y, z], default: []].append(index) } } }
                }
            }
        }
    }

    private func place(_ p: SIMD3<Double>) -> SIMD3<Int32> { SIMD3<Int32>(floor(p.x / cell).int32, floor(p.y / cell).int32, floor(p.z / cell).int32) }

    /// The farthest crossing within the distance, or zero.
    func reach(from p: SIMD3<Double>, along way: SIMD3<Double>, within limit: Double) -> Double {
        var best = 0.0
        crossings(p, way, limit) { t, _, _ in best = max(best, t) }
        return best
    }

    /// The nearest crossing with cloth that faces the other way, which means that it is seen from its inside.
    func nearest(from p: SIMD3<Double>, along way: SIMD3<Double>, within limit: Double, where fits: (Hit) -> Bool) -> Double? {
        var best: Double?
        crossings(p, way, limit) { t, n, hit in
            if simd_dot(n, way) < -0.35 * simd_length(n), t < best ?? .infinity, fits(hit) { best = t }
        }
        return best
    }

    private func crossings(_ p: SIMD3<Double>, _ way: SIMD3<Double>, _ limit: Double, _ hit: (Double, SIMD3<Double>, Hit) -> Void) {
        guard !triangles.isEmpty else { return }
        let end = p + way * limit, low = place(simd_min(p, end)), high = place(simd_max(p, end))
        for x in low.x...high.x { for y in low.y...high.y { for z in low.z...high.z {
            for i in cells[[x, y, z]] ?? [] {
                let (a, b, c) = triangles[Int(i)], e = b - a, f = c - a, h = simd_cross(way, f), d = simd_dot(e, h)
                guard abs(d) > 1e-18 else { continue }
                let s = p - a, u = simd_dot(s, h) / d, q = simd_cross(s, e), v = simd_dot(way, q) / d, t = simd_dot(f, q) / d
                if u >= -1e-6, v >= -1e-6, u + v <= 1 + 1e-6, t > 0, t <= limit {
                    let owner = owners[Int(i)]
                    hit(t, simd_cross(e, f), Hit(face: owner.face, corner: owner.corner, u: u, v: v))
                }
            }
        } } }
    }
}

private extension Double { var int32: Int32 { Int32(clamping: Int(self)) } }

/// What clothes do to the body below them: which points it leaves out, and pieces of skin that end under the edge of the cloth.
struct CoveredBody {
    var points = Set<UInt64>()
    /// Points beside them on a figure of triangles. A long triangle with one covered corner has to go as well, or it would come out of a short sleeve when the arm moves.
    var rim = Set<UInt64>()
    /// Three of these stay in sight, and one covered point with two of these does not.
    static let rimWeight: Float = 0.26
    /// By the piece that they go with. The slots are those of the body.
    var skin = [Int: FittedGarment]()

    init(_ body: FittingBody, slots: [UInt32], pieces: [Garment]) {
        guard !pieces.isEmpty else { return }
        let u = body.height, fields = pieces.map { $0.cut(body, coveringSkin: true) }, all = body.points.indices
        let sides = fields.map { field in all.map { field(body.points[$0], body.arm[$0], body.leg[$0]) } }
        let side = all.map { i in sides.map { $0[i] }.min()! }
        let long = body.skin.flatMap { f in f.indices.map { simd_distance(body.points[f[$0]], body.points[f[($0 + 1) % f.count]]) } }.sorted()
        // Small faces can simply go. A long one may reach from the knee to the ankle, and has to be cut.
        guard !long.isEmpty, long[long.count / 2] > u * 0.022 else {
            // A glove is tight and ends close to every joint, so only a narrow strip of skin stays below its edges.
            let strips = pieces.map { u * ($0.kind == .gloves ? 0.007 : 0.028) }
            points = Set(all.filter { i in sides.indices.contains { sides[$0][i] < -strips[$0] } }.map { body.ids[$0] })
            return
        }
        let tuck = u * 0.012
        points = Set(all.filter { side[$0] < -tuck }.map { body.ids[$0] })
        // Hide Part leaves out a face once half of its corners are covered.
        let isTriangles = body.skin.allSatisfy { $0.count == 3 }
        for (face, slot) in zip(body.skin, slots) where face.contains(where: { side[$0] > -tuck }) && (isTriangles ? 3 : 2) * face.count(where: { side[$0] < -tuck }) >= face.count {
            if isTriangles { rim.formUnion(face.filter { side[$0] >= -tuck }.map { body.ids[$0] }) }
            let owner = sides.indices.min { a, b in face.map { sides[a][$0] }.min()! < face.map { sides[b][$0] }.min()! }!
            var part = skin[owner] ?? FittedGarment()
            part.faces.append(face.indices.map { part.points.count + $0 })
            part.points += face.map { body.points[$0] }
            part.pulls += face.map { body.pulls[$0] }
            part.slots.append(slot)
            skin[owner] = part
        }
        for owner in skin.keys {
            var part = skin[owner]!
            // Corners in the same place are one point again.
            var known = [SIMD3<Double>: Int](), into = [Int]()
            for (i, p) in part.points.enumerated() { if known[p] == nil { known[p] = i }; into.append(known[p]!) }
            part.faces = part.faces.map { $0.map { into[$0] } }
            let share = part.pulls.map(body.shares)
            func off(_ p: SIMD3<Double>, _ arm: Double, _ leg: Double) -> Double { -tuck - fields.map { $0(p, arm, leg) }.min()! }
            let cutStart = part.points.count
            part.keep(part.points.indices.map { off(part.points[$0], share[$0].arm, share[$0].leg) }) { a, b, one, two, even in
                let first = body.shares(one), second = body.shares(two)
                return Garment.crossing(even, within: u * 0.02) { off(a + (b - a) * $0, first.arm * (1 - $0) + second.arm * $0, first.leg * (1 - $0) + second.leg * $0) }
            }
            // Clipping a broad shoulder leaves a free edge under the collar.
            // Turn just that new edge inward by half the overlap to give it room
            // when the arm lifts. The original skin and its weights stay intact.
            if pieces[owner].kind == .shirt || pieces[owner].kind == .jacket {
                let normals = FittingBody.normals(part.points, part.faces)
                for i in cutStart..<part.points.count {
                    let p = part.points[i] - body.neck
                    if simd_dot(p, body.up) > -u * 0.08 && abs(simd_dot(p, body.across)) < u * 0.15 {
                        part.points[i] -= normals[i] * (tuck / 2)
                    }
                }
            }
            part.dropLoosePoints()
            skin[owner] = part
        }
    }
}

private extension FittedGarment {
    /// Follow the cloth itself down the center front. The braid and buttons
    /// inherit the skin weights of the face beneath them, including at bends.
    mutating func buttonFront(on body: FittingBody) {
        let up = body.up, front = body.forward, side = simd_normalize(simd_cross(up, front))
        let unit = body.height / 1.75
        guard body.trunk > 0, unit > 0 else { return }
        let local = points.map { p -> V in
            let q = p - body.neck
            return [simd_dot(q, side), simd_dot(q, up), simd_dot(q, front)]
        }
        var patch = [(Int, Int, Int)]()
        for face in faces where face.count > 2 {
            guard face.contains(where: { local[$0].x >= 0 }), face.contains(where: { local[$0].x <= 0 }) else { continue }
            for i in 1..<(face.count - 1) { patch.append((face[0], face[i], face[i + 1])) }
        }
        var samples = [(point: V, pull: VertexSkinInfluence)]()
        let count = 48
        for k in 0...count {
            let y = body.trunk * (-0.35 + 0.32 * Double(k) / Double(count))
            var best = 0.0, pull: VertexSkinInfluence?
            for (a, b, c) in patch {
                let p = local[a], e = local[b] - p, f = local[c] - p
                let d = e.x * f.y - e.y * f.x
                guard abs(d) > 1e-14 else { continue }
                let u = (-p.x * f.y - (y - p.y) * f.x) / d, v = (e.x * (y - p.y) + e.y * p.x) / d
                guard u >= -1e-7, v >= -1e-7, u + v <= 1.0000001 else { continue }
                let z = p.z + e.z * u + f.z * v
                guard z > best else { continue }
                best = z
                let ab = v < 1 ? Garment.mix(pulls[a], pulls[b], min(1, u / (1 - v))) : pulls[a]
                pull = Garment.mix(ab, pulls[c], min(1, v))
            }
            guard let pull else {
                if !samples.isEmpty { break }
                continue
            }
            let p = body.neck + up * y + front * best
            if let last = samples.last, simd_distance(last.point, p) > unit * 0.03 { break }
            samples.append((p, pull))
        }
        guard samples.count > 8 else { return }

        // Fold the band back at the edges and give each side a gathered frill.
        let profile: [(width: Double, lift: Double)] = [(0, 2.8), (8, 3), (10, 5), (12, 1.5), (16, 5), (22, 8), (24, 6)]
        var previous = [Int]()
        for (i, sample) in samples.enumerated() {
            let wave = sin(Double(i) * .pi / 3), fold = cos(Double(i) * .pi / 3)
            var row = [Int]()
            for j in (1 - profile.count)..<profile.count {
                let p = profile[abs(j)], flare = max(0, p.width - 12) / 12
                let x = Double(j.signum()) * (p.width + 3 * flare * wave), z = p.lift + 4 * flare * fold
                row.append(points.count)
                points.append(sample.point + (side * x + front * z) * (unit / 1000))
                pulls.append(sample.pull)
            }
            if !previous.isEmpty {
                for j in 1..<row.count {
                    faces.append([previous[j - 1], previous[j], row[j], row[j - 1]])
                    let offset = abs(Double(j - profile.count) + 0.5)
                    slots.append(offset < 1 || offset > 5 ? 1 : 0)
                }
            }
            previous = row
        }

        // Low domed buttons with a narrow rim, all moving with the band.
        for i in stride(from: samples.count - 5, through: 3, by: -10) {
            let sample = samples[i], tangent = simd_normalize(samples[i + 1].point - samples[i - 1].point)
            let normal = simd_normalize(simd_cross(side, tangent)), center = sample.point + front * (0.003 * unit)
            let steps = 12
            var ring = [Int]()
            for (radius, z) in [(5.3, -1.5), (6.8, 1.5), (6.3, 3.2), (4.8, 2.5), (3.2, 4.4)] {
                var next = [Int]()
                for j in 0..<steps {
                    let angle = Double(j) * 2 * Double.pi / Double(steps)
                    let radial = side * cos(angle) + tangent * sin(angle)
                    next.append(points.count)
                    points.append(center + (radial * radius + normal * z) * (unit / 1000))
                    pulls.append(sample.pull)
                }
                if ring.isEmpty {
                    faces.append(Array(next.reversed()))
                    slots.append(2)
                } else {
                    for j in 0..<steps {
                        let k = (j + 1) % steps
                        faces.append([ring[j], ring[k], next[k], next[j]])
                        slots.append(2)
                    }
                }
                ring = next
            }
            faces.append(ring)
            slots.append(2)
        }
    }
}
