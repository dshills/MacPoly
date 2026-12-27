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
        return groups.flatMap { group -> [Int] in
            let free = group.filter { properties[$0].inverseMass > 0 }
            guard free.contains(where: { changed[$0] }), free.allSatisfy({ waiting[$0] && current[$0].isAsleep }) else { return [] }
            let isHeld = free.count < group.count
            return !isHeld && isMoved(free) || isTorn(free, isHeld: isHeld) ? free : []
        }
    }

    /// Whether the fields push the pieces harder than friction and their weight can hold on level ground.
    /// What they stand on is not known while they sleep, so it counts as just as rough as they are.
    private func isMoved(_ members: [Int]) -> Bool {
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
        return weight > 0 && isTipped(members, mass: mass, center: center, up: up, pressed: pressed)
    }

    /// Something tall falls over before it slides: about the edge of its outline, seen from above, that the push reaches first.
    /// So it falls if there is any level direction in which the fields turn it harder than its weight holds it on that side.
    private func isTipped(_ members: [Int], mass: Double, center: SIMD3<Double>, up: SIMD3<Double>, pressed: Double) -> Bool {
        /// How far the pieces reach from their middle along a level unit vector, and how far down. The bounds are exact
        /// along their own axes, so the pieces are turned until the direction is one of them.
        func reach(_ way: SIMD3<Double>) -> (out: Double, down: Double) {
            let frame = simd_double3x3(rows: [way, up, simd_cross(way, up)]), turn = simd_quatd(frame)
            var out = -Double.infinity, down = -Double.infinity
            for i in members {
                let pose = current[i].pose
                let bounds = bodies[i].collider.bounds(PhysicsPose(position: frame * (pose.position - center), rotation: turn * pose.rotation))
                out = max(out, bounds.upper.x)
                down = max(down, -bounds.lower.y)
            }
            return (out, down)
        }
        let height = reach(simd_normalize(simd_cross(up, abs(up.x) < 0.5 ? [1, 0, 0] : [0, 1, 0]))).down
        // What turns them about their middle on the ground, for each kilogram.
        var turning = SIMD3<Double>.zero
        for i in members {
            let r = current[i].pose.position - center, all = forces[i].pull + gravity
            turning += (all * (simd_dot(r, up) + height) - r * simd_dot(all, up)) / (properties[i].inverseMass * mass)
        }
        turning -= up * simd_dot(turning, up)
        let most = simd_length(turning)
        guard most > Self.leastPull * height, most.isFinite else { return false }

        /// Above zero if they fall that way. It grows with the length of `way`, which makes it concave between any two directions.
        func excess(_ way: SIMD3<Double>) -> Double {
            let length = simd_length(way), out = reach(way / length).out
            return simd_dot(turning, way) - length * (pressed * out + Self.leastPull * simd_length(SIMD2(height, out)))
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
