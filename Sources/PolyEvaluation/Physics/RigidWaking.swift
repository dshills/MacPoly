import Foundation
import simd

// Something that waits for a touch stands still for free: neither its weight nor its bonds are worked out. A field that is
// strong enough to move it counts as a touch. How strong that is follows from what holds a resting body in this engine.

extension RigidWorld {
    /// What a resting body has to gain so as not to fall asleep again at once.
    static var leastPull: Double { sleepSpeed / sleepDelay }

    /// Of bodies that wait, those that the fields move: together with everything they are bonded to, or not at all.
    /// `changed` tells which feel something else than when they were last looked at.
    func movedByFields(_ waiting: [Bool], changed: [Bool]) -> [Int] {
        guard changed.contains(true) else { return [] }
        let groups = hasBonds ? Dictionary(grouping: bodies.indices, by: { lumpOf[$0] }).sorted { $0.key < $1.key }.map(\.value) : bodies.indices.map { [$0] }
        // Where everything is. Few ever need it, and those share it.
        lazy var places = bodies.indices.map { bodies[$0].collider.bounds(current[$0].pose) }
        return groups.flatMap { group -> [Int] in
            let free = group.filter { properties[$0].inverseMass > 0 }
            guard free.contains(where: { changed[$0] }), free.allSatisfy({ waiting[$0] && current[$0].isAsleep }) else { return [] }
            let isHeld = free.count < group.count
            return !isHeld && isMoved(free, places: { places }) || isTorn(free, isHeld: isHeld) ? free : []
        }
    }

    /// Whether the fields push the pieces harder than friction and their weight can hold on level ground.
    /// What they stand on is not known while they sleep, so it counts as just as rough as they are.
    private func isMoved(_ members: [Int], places: () -> [PhysicsBounds]) -> Bool {
        var mass = 0.0, center = SIMD3<Double>.zero, pull = SIMD3<Double>.zero, friction = 0.0
        for i in members {
            let m = 1 / properties[i].inverseMass
            mass += m
            center += current[i].pose.position * m
            pull += forces[i].pull * m
            friction += bodies[i].friction * m
        }
        center /= mass
        pull /= mass
        friction /= mass
        let weight = simd_length(gravity), up = weight > 0 ? -gravity / weight : .zero
        let pressed = weight - simd_dot(pull, up)
        guard pressed > 0 else { return simd_length(pull + gravity) > Self.leastPull }
        let across = pull - up * simd_dot(pull, up), sideways = simd_length(across)
        if sideways - friction * pressed > Self.leastPull { return true }
        return weight > 0 && isTipped(members, mass: mass, center: center, up: up, pull: pull, pressed: pressed, places: places)
    }

    /// Pieces that stand on something, which presses against them along `normal`. `depth` is how far they reach against it.
    private struct Foot {
        var members: [Int]
        var normal: SIMD3<Double>
        var depth: Double
    }

    /// Something tall falls over before it slides: about the edge of what it stands on that the push reaches first.
    /// So it falls if there is any level direction in which the fields turn it harder than its weight holds it on that side.
    private func isTipped(_ members: [Int], mass: Double, center: SIMD3<Double>, up: SIMD3<Double>, pull: SIMD3<Double>, pressed: Double, places: () -> [PhysicsBounds]) -> Bool {
        /// How far pieces reach from the middle of all along any vector, times its length. Bounds are exact along their own
        /// axes, so the pieces are turned until the vector is one of them.
        func reach(_ pieces: [Int], _ way: SIMD3<Double>) -> Double {
            let length = simd_length(way), x = way / length
            let y = simd_normalize(simd_cross(x, abs(x.x) < 0.5 ? [1, 0, 0] : [0, 1, 0]))
            let frame = simd_double3x3(rows: [x, y, simd_cross(x, y)]), turn = simd_quatd(frame)
            return length * pieces.reduce(-Double.infinity) { most, i in
                let pose = current[i].pose
                return max(most, bodies[i].collider.bounds(PhysicsPose(position: frame * (pose.position - center), rotation: turn * pose.rotation)).upper.x)
            }
        }
        let height = reach(members, -up)
        // What turns them about their middle on the ground, for each kilogram.
        var turning = SIMD3<Double>.zero
        for i in members {
            let r = current[i].pose.position - center, all = forces[i].pull + gravity
            turning += (all * (simd_dot(r, up) + height) - r * simd_dot(all, up)) / (properties[i].inverseMass * mass)
        }
        turning -= up * simd_dot(turning, up)
        let most = simd_length(turning)
        guard most > Self.leastPull * height, most.isFinite else { return false }

        /// Whether they fall in any direction, if they can turn about nothing that is further out than `edge` tells.
        func falls(over edge: (SIMD3<Double>) -> Double) -> Bool {
            /// Above zero if they fall that way. It grows with the length of `way`, which makes it concave between any two directions.
            func excess(_ way: SIMD3<Double>) -> Double {
                let length = simd_length(way), out = edge(way / length)
                return simd_dot(turning, way) - length * (pressed * out + Self.leastPull * simd_length(SIMD2(height, max(out, 0))))
            }
            let ahead = turning / most, straight = excess(ahead)
            if straight > 0 { return true }
            let left = simd_cross(up, ahead)
            for side in [left, -left] {
                func probe(_ t: Double) -> (t: Double, value: Double) { (t, excess(ahead + (side - ahead) * t)) }
                var low = (t: 0.0, value: straight), high = probe(1), middle = probe(0.5)
                for _ in 0..<48 {
                    if middle.value > 0 { return true }
                    // A concave line stays below the straight one through two of its points, before and behind them.
                    let before = middle.value - (high.value - middle.value) / (high.t - middle.t) * (middle.t - low.t)
                    let behind = middle.value + (middle.value - low.value) / (middle.t - low.t) * (high.t - middle.t)
                    guard max(before, behind) > 0 else { break }
                    let next = probe(((before > behind ? low.t : high.t) + middle.t) / 2)
                    if next.value > middle.value {
                        if next.t < middle.t { high = middle } else { low = middle }
                        middle = next
                    } else if next.t < middle.t { low = next } else { high = next }
                }
            }
            return false
        }
        // Tilted by a hair, the lowest point moves to the edge of the face, line or point they stand on.
        let hair = 1e-3
        func edge(_ foot: Foot, _ way: SIMD3<Double>) -> Double { (reach(foot.members, way * hair - foot.normal) - foot.depth) / hair }
        // On level ground that is all that carries them. It is never wider than their outline, so most need no second look.
        let level = Foot(members: members, normal: up, depth: height)
        guard falls(over: { edge(level, $0) }) else { return false }
        if falls(over: { reach(members, $0) }) { return true }

        // Slopes, walls and several supports carry them elsewhere: what they really touch decides.
        guard simd_length(pull) > Self.leastPull, let ground = ground(under: members, up: up, pull: pull, places: places()) else { return false }
        let feet = ground.touches.map { Foot(members: [$0.member], normal: $0.normal, depth: reach([$0.member], -$0.normal)) }
        let points = ground.points.map { $0 - center }
        return falls { (way: SIMD3<Double>) -> Double in
            // An edge that lies higher gives the push less of a lever.
            let lever = simd_dot(pull, way) / pressed, along = way + up * lever
            var out = -Double.infinity
            for foot in feet { out = max(out, edge(foot, along)) }
            for point in points { out = max(out, simd_dot(point, along)) }
            return out + lever * height
        }
    }

    /// What carries the pieces, or nil if nothing does or if the fields press them against something beside them.
    private func ground(under members: [Int], up: SIMD3<Double>, pull: SIMD3<Double>, places: [PhysicsBounds]) -> (touches: [(member: Int, normal: SIMD3<Double>)], points: [SIMD3<Double>])? {
        var touches = [(member: Int, normal: SIMD3<Double>)](), points = [SIMD3<Double>]()
        for i in members {
            // As close as the solver looks for contacts, which is never more than a centimetre and a half.
            let near = places[i].expanded(by: 0.015)
            for j in places.indices where j != i && near.overlaps(places[j]) && mayCollide(i, j) {
                let margin = 1.5 * min(0.01, 0.1 * min(properties[i].thickness, properties[j].thickness))
                for manifold in bodies[i].collider.contacts(current[i].pose, with: bodies[j].collider, current[j].pose, margin: margin) {
                    let normal = -manifold.normal, rise = simd_dot(normal, up)
                    if rise > 0.2 {
                        touches.append((i, normal))
                        points += manifold.points.map(\.position)
                    } else if rise > -0.2, simd_dot(normal, pull - up * simd_dot(pull, up)) < 0 {
                        return nil
                    }
                }
            }
        }
        guard !touches.isEmpty else { return nil }
        return (touches, points)
    }

    /// Whether the fields pull so unevenly that a bond gives way, although the whole stays where it is.
    private func isTorn(_ members: [Int], isHeld: Bool) -> Bool {
        guard hasBonds, members.count > 1 || isHeld else { return false }
        let inside = Set(members), bonds = joints.indices.filter { index in
            joints[index].bond != nil && (inside.contains(joints[index].first) || joints[index].second.map(inside.contains) ?? false)
        }
        // Pieces that hang on something held pass everything on to it. Awake, their joints tell exactly.
        guard !isHeld else {
            let whole = members.reduce(0) { $0 + simd_length(forces[$1].pull) / properties[$1].inverseMass }
            return bonds.contains { joints[$0].settings.breakForce.map { whole > $0 } ?? false }
        }
        guard let lump = lump(members) else { return false }
        var loads = RigidLumpLoads(push: Array(repeating: .zero, count: bodies.count), turn: Array(repeating: .zero, count: bodies.count), points: [])
        for i in members { loads.push[i] = forces[i].pull / properties[i].inverseMass }
        var trial = self
        trial.spread(loads, over: lump, bonds, current.map(\.pose), 1)
        return bonds.contains { trial.isOverloaded(trial.joints[$0], 1) }
    }
}
