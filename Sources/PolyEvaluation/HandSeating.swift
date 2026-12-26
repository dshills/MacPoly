import Foundation
import PolyCore
import simd

/// Brings a palm and the thing it holds together before the fingers close. A thing that the hand carries settles into the palm.
/// To anything else the hand moves and turns, and its arm follows.
struct HandSeating {
    typealias V = SIMD3<Double>
    private static let palm = V(1.72, -0.36, 0)
    /// Places all over the thing, in its own space.
    let cloud: [V]

    init(_ shells: [[HandObstacle.Triangle]], unit: Double) {
        let area = shells.joined().reduce(0.0) { $0 + simd_length(simd_cross($1.1 - $1.0, $1.2 - $1.0)) / 2 }
        // Fine enough for a handle, and never too many for something as large as a wall.
        let gap = max(unit * 0.15, (area / 60_000).squareRoot())
        cloud = shells.joined().flatMap { t -> [V] in
            let sides = [t.1 - t.0, t.2 - t.1, t.0 - t.2].map(simd_length), longest = sides.firstIndex(of: sides.max()!)!
            // Along the longest side, and from there toward the corner across it.
            let (a, b, c) = longest == 0 ? (t.0, t.1, t.2) : longest == 1 ? (t.1, t.2, t.0) : (t.2, t.0, t.1)
            let n = max(1, Int((sides[longest] / gap).rounded(.up))), tall = simd_length(simd_cross(b - a, c - a)) / max(sides[longest], 1e-12), m = max(1, Int((tall / gap).rounded(.up)))
            return (0..<m).flatMap { j -> [V] in
                let v = (Double(j) + 0.5) / Double(m), row = max(1, Int((Double(n) * (1 - v)).rounded(.up)))
                return (0..<row).map { i in let u = (Double(i) + 0.5) / Double(row) * (1 - v); return a + (b - a) * u + (c - a) * v }
            }
        }
    }

    /// How the thing would have to move to lie in the palm, in the space of the resting hand. `place` takes the thing there.
    /// Nil when it is out of reach, which is `near` for a full move and fades out from there to half as far again.
    func settling(_ place: (V) -> V, size s: Double, near: Double) -> simd_double4x4? {
        let palm = Self.palm * s, points = cloud.map(place)
        guard let first = points.min(by: { simd_distance_squared($0, palm) < simd_distance_squared($1, palm) }) else { return nil }
        let far = simd_distance(first, palm) / s, share = min(max((near * 1.5 - far) / (near * 0.5), 0), 1)
        guard share > 0 else { return nil }
        var center = first, axis = V(0, 0, 1), radius = 0.0, isLong = false
        for _ in 0..<4 {
            let close = points.filter { simd_distance($0, center) < 2.4 * s }
            guard close.count > 8 else { break }
            let middle = close.reduce(V.zero, +) / Double(close.count)
            var spread = simd_double3x3(0)
            for p in close { let d = p - middle; spread += simd_double3x3(columns: (d * d.x, d * d.y, d * d.z)) }
            spread *= 1 / Double(close.count)
            var way = axis
            for _ in 0..<60 { way = (spread * way).normalized() ?? way }
            let along = simd_dot(way, spread * way), all = spread[0][0] + spread[1][1] + spread[2][2]
            // A handle is much longer than it is thick.
            isLong = along > 1.6 * (all - along)
            guard isLong else { break }
            axis = way
            center = middle + way * simd_dot(palm - middle, way)
            let thick = close.map { simd_length(($0 - middle) - way * simd_dot($0 - middle, way)) }.sorted()
            radius = thick[Int(Double(thick.count - 1) * 0.92)]
        }
        var turn = Quatd.identity, from = center, to = palm
        if isLong, radius < 2.2 * s {
            if axis.z < 0 { axis = -axis }
            // Flat in the palm, and only as slanted as the roots of the fingers allow.
            let slant = min(max(atan2(axis.x, max(axis.z, 1e-6)), HandGrip.leastSlant(radius / s)), 0.60), wanted = V(sin(slant), 0, cos(slant)), across = simd_cross(axis, wanted), sine = simd_length(across)
            if sine > 1e-9 { turn = Quatd(axis: across / sine, angleRadians: atan2(sine, simd_dot(axis, wanted))) }
            to.y -= radius
            to.x -= HandGrip.depth(radius / s) * s
        } else {
            // Anything else only comes up to the palm as it lies.
            from = first
            let under = points.filter { abs($0.x - palm.x) < 0.8 * s && abs($0.z) < 0.7 * s && $0.y < 1.5 * s }
            if let top = under.map(\.y).max() { from = V(0, top, 0); to = V(0, palm.y, 0) }
        }
        turn = Quatd.slerp(.identity, turn, t: share)
        to = from + (to - from) * share
        var result = Transform(translation: .zero, rotation: turn).matrix
        result[3] = SIMD4(to - turn.rotate(from), 1)
        return result
    }

    /// The directions in which places spread, the widest first, and how far they reach from their middle to both sides together.
    private static func spread(_ points: [V]) -> (middle: V, long: V, thin: V, reach: (long: Double, wide: Double, thin: Double))? {
        guard points.count > 8 else { return nil }
        let middle = points.reduce(V.zero, +) / Double(points.count)
        var m = simd_double3x3(0)
        for p in points { let d = p - middle; m += simd_double3x3(columns: (d * d.x, d * d.y, d * d.z)) }
        func top(_ m: simd_double3x3, _ start: V) -> V { var way = start; for _ in 0..<80 { way = (m * way).normalized() ?? way }; return way }
        let all = m[0][0] + m[1][1] + m[2][2]
        guard all > 1e-18 else { return nil }
        let long = top(m, simd_normalize(V(0.31, 0.52, 0.79))), rest = simd_double3x3(diagonal: V(repeating: all)) - m
        // The thinnest direction lies across the longest one.
        let from = simd_cross(long, abs(long.x) < 0.7 ? V(1, 0, 0) : V(0, 1, 0))
        let thin = (top(rest, simd_normalize(from + long * 0.01)) - long * simd_dot(top(rest, simd_normalize(from + long * 0.01)), long)).normalized() ?? simd_normalize(from)
        func reach(_ way: V) -> Double { let t = points.map { simd_dot($0 - middle, way) }.sorted(), cut = Int(Double(t.count - 1) * 0.04); return t[t.count - 1 - cut] - t[cut] }
        return (middle, long, thin, (reach(long), reach(simd_cross(long, thin)), reach(thin)))
    }

    /// How thick the thing is around the place closest to the palm, in the space of the resting hand.
    func thickness(_ place: (V) -> V, size s: Double, around: Double = 2.4) -> Double? {
        let palm = Self.palm * s, points = cloud.map(place)
        guard let first = points.min(by: { simd_distance_squared($0, palm) < simd_distance_squared($1, palm) }) else { return nil }
        return Self.spread(points.filter { simd_distance($0, first) < around * s })?.reach.thin
    }

    /// Like `settling`, for something thin that goes between two fingertips: its edge lies a little way in, and the rest points out of the hand.
    func settling(_ place: (V) -> V, into pinch: HandPinch, size s: Double, near: Double) -> simd_double4x4? {
        let (spot, across, out) = pinch.place, points = cloud.map(place), side = simd_cross(across, out)
        guard let first = points.min(by: { simd_distance_squared($0, spot) < simd_distance_squared($1, spot) }) else { return nil }
        let far = simd_distance(first, spot) / s, share = min(max((near * 1.5 - far) / (near * 0.5), 0), 1)
        guard share > 0 else { return nil }
        var from = first, turn = Quatd.identity
        func between(_ a: V, _ b: V) -> Quatd {
            let axis = simd_cross(a, b), sine = simd_length(axis)
            return sine > 1e-9 ? Quatd(axis: axis / sine, angleRadians: atan2(sine, simd_dot(a, b))) : .identity
        }
        // A flat prop may be tilted and the nearest edge can be a corner. Fit the whole
        // plane and line up its centerline, so both fingertips land inside the same edge.
        if let card = Self.spread(points), card.reach.wide > 0.65 * s,
           card.reach.thin < min(0.25 * s, 0.12 * card.reach.wide) {
            let along = simd_dot(card.long, out) < 0 ? -card.long : card.long
            let normal = simd_dot(card.thin, across) < 0 ? -card.thin : card.thin
            let source = simd_double3x3(columns: (along, normal, simd_cross(along, normal)))
            let goal = simd_double3x3(columns: (out, across, simd_cross(out, across)))
            turn = Quatd.fromRotationMatrix(goal * source.transpose)
            let extent = points.map { simd_dot($0 - card.middle, along) }
            let widths = points.map { simd_dot($0 - card.middle, normal) }
            let back = extent.min()!, inset = min(0.45 * s, (extent.max()! - back) * 0.5)
            from = card.middle + along * (back + inset) + normal * ((widths.min()! + widths.max()!) * 0.5)
        } else if let shape = Self.spread(points.filter { simd_distance($0, first) < 1.4 * s }) {
            let isRod = shape.reach.wide < 0.4 * s && shape.reach.long > 2 * shape.reach.wide
            if isRod {
                // A needle, a key or a stem lies across the way from finger to finger, turned as little as possible.
                let wanted = (shape.long - across * simd_dot(shape.long, across)).normalized() ?? out
                turn = between(shape.long, simd_dot(wanted, shape.long) < 0 ? -wanted : wanted)
                from = shape.middle + shape.long * simd_dot(first - shape.middle, shape.long)
                let ends = points.map { simd_dot($0 - from, shape.long) }, low = ends.min()!, high = ends.max()!, inset = min(0.25 * s, (high - low) / 2)
                from += shape.long * min(max(0, low + inset), high - inset)
            } else {
                turn = between(shape.thin, simd_dot(shape.thin, across) < 0 ? -across : across)
                from = first - shape.thin * simd_dot(first - shape.middle, shape.thin)
                // Seen from the hand, the card starts at the fingertips and does not run back into the palm.
                let seen = points.map { p in let q = turn.rotate(p - from); return SIMD2(simd_dot(q, out), simd_dot(q, side)) }
                let near = seen.filter { abs($0.y) < 0.8 * s }
                if let back = near.map(\.x).min(), let front = near.map(\.x).max() {
                    let left = seen.map(\.y).min()!, right = seen.map(\.y).max()!, edge = min(0.4 * s, (right - left) / 2)
                    let shift = out * (back + min(0.45 * s, (front - back) / 2)) + side * min(max(0, left + edge), right - edge)
                    from += turn.inverse.rotate(shift)
                }
            }
        }
        turn = Quatd.slerp(.identity, turn, t: share)
        let to = from + (spot - from) * share
        var result = Transform(translation: .zero, rotation: turn).matrix
        result[3] = SIMD4(to - turn.rotate(from), 1)
        return result
    }

    /// The hand's own space as a matrix, into the space of the resting armature.
    static func frame(_ hand: HandBones) -> simd_double4x4 {
        let a = hand.axes * hand.unit
        return simd_double4x4(columns: (SIMD4(a.columns.0, 0), SIMD4(a.columns.1, 0), SIMD4(a.columns.2, 0), SIMD4(hand.origin, 1)))
    }

    /// The constraint that lets this hand carry the thing, on it or on what it belongs to.
    static func carrier(of id: ObjectID, _ link: BoneLink, in scene: DocumentSnapshot) -> (object: ObjectID, constraint: ObjectConstraint)? {
        var now: ObjectID? = id, steps = 0
        while let object = now.flatMap({ scene.objects[$0] }), steps < 64 {
            let active = object.constraints.filter { $0.enabled && $0.influence > 0 && $0.kind.attachment != nil }
            if let last = active.last { return last.kind.attachment!.bone.jointID == link.jointID && last.kind.attachment!.bone.skeletonID == link.skeletonID ? (object.id, last) : nil }
            now = object.parentID
            steps += 1
        }
        return nil
    }

    /// The pose that brings a hand to `wanted`, both in the armature's own space, and how far it stays away. The elbow points at `elbow`, if it can be aimed.
    static func reach(_ hand: JointID, _ rig: SkeletonResource, _ shown: BoneAttachmentMotion.Shown, elbow: V? = nil, _ move: (simd_double4x4) -> simd_double4x4) throws -> (change: PoseChange, left: Double) {
        let own = rig.place(in: shown.plan.matrices)?.inverse, curves = shown.scene.rigCurves
        func place(_ id: ObjectID?) -> V? { id.flatMap { shown.plan.matrices[$0] }.map { let p = $0.transformPoint(.zero); return own?.transformPoint(p) ?? p } }
        // The pose of this moment without anything that still moves.
        var still = PoseChange(bones: PoseDrag.locals(of: rig, pose: shown.pose))
        for goal in rig.ikConstraints {
            if let p = place(goal.targetObjectID) { still.goals[goal.id] = p }
            if let p = place(goal.poleObjectID) { still.poles[goal.id] = p }
        }
        var change = PoseChange()
        if let elbow, let goal = rig.ikConstraints.first(where: { $0.endEffectorJointID == hand && $0.weight > 0 && $0.poleTargetPosition != nil }) {
            still.poles[goal.id] = elbow
            change.poles[goal.id] = elbow
        }
        var posed = rig.applying(still)
        func solved() throws -> simd_double4x4 {
            guard let m = try SkinningEvaluator.checkedSkeleton(posed, pose: .init(), objectWorldMatrices: [:], curves: curves, inOwnSpace: true).jointWorldMatrices[hand] else { throw PolyCoreError.invalidOperation("The hand is missing.") }
            return m
        }
        func add(_ motion: PoseDrag.Motion) throws {
            let hasGoal = rig.ikConstraints.contains { $0.endEffectorJointID == hand && $0.weight > 0 }
            var isMove = false
            if case .move = motion { isMove = true }
            let step = try PoseDrag(skeleton: posed, bones: [hand], curves: curves, chain: isMove && !hasGoal ? 2 : 0).change(motion)
            change.bones.merge(step.bones) { $1 }
            change.goals.merge(step.goals) { $1 }
            posed = posed.applying(step)
        }
        var now = try solved()
        let wanted = move(now)
        for _ in 0..<4 {
            let away = wanted.transformPoint(.zero) - now.transformPoint(.zero)
            if simd_length(away) > 1e-5 { try add(.move(away)); now = try solved() }
            let turn = (SkinningEvaluator.extractRotation(wanted) * SkinningEvaluator.extractRotation(now).inverse).normalized() ?? .identity
            if turn.angularDistanceRadians(to: .identity) > 1e-4 { try add(.rotate(turn)); now = try solved() }
            if simd_distance(wanted.transformPoint(.zero), now.transformPoint(.zero)) < 1e-4 { break }
        }
        return (change, simd_distance(wanted.transformPoint(.zero), now.transformPoint(.zero)))
    }

    /// Leaves out the keys that lie on an even way between others.
    static func thinned(_ keys: [(frame: Int, change: PoseChange)], unit: Double) -> [(frame: Int, change: PoseChange)] {
        guard keys.count > 2 else { return keys }
        func gap(_ i: Int, _ a: Int, _ b: Int) -> Double {
            let t = Double(keys[i].frame - keys[a].frame) / Double(keys[b].frame - keys[a].frame), x = keys[a].change, y = keys[b].change
            var worst = 0.0
            for (id, p) in keys[i].change.goals { if let u = x.goals[id], let v = y.goals[id] { worst = max(worst, simd_distance(p, simd_mix(u, v, V(repeating: t))) / (unit * 0.03)) } }
            for (id, local) in keys[i].change.bones { if let u = x.bones[id], let v = y.bones[id] { worst = max(worst, local.rotation.angularDistanceRadians(to: .slerp(u.rotation, v.rotation, t: t)) / 0.008) } }
            return worst
        }
        func split(_ a: Int, _ b: Int) -> [Int] {
            guard b - a > 1 else { return [] }
            let worst = (a + 1..<b).map { ($0, gap($0, a, b)) }.max { $0.1 < $1.1 }!
            return worst.1 > 1 ? split(a, worst.0) + [worst.0] + split(worst.0, b) : []
        }
        return ([0] + split(0, keys.count - 1) + [keys.count - 1]).map { keys[$0] }
    }
}
