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
        guard weight > 0, sideways > 0 else { return false }

        // Something tall falls over before it slides: about its lowest edge on the side to which it is pushed.
        let ahead = across / sideways
        let bounds = members.dropFirst().reduce(bodies[members[0]].collider.bounds(current[members[0]].pose)) { $0.union(bodies[$1].collider.bounds(current[$1].pose)) }
        func reach(_ way: SIMD3<Double>) -> Double {
            simd_dot(way, SIMD3(way.x > 0 ? bounds.upper.x : bounds.lower.x, way.y > 0 ? bounds.upper.y : bounds.lower.y, way.z > 0 ? bounds.upper.z : bounds.lower.z) - center)
        }
        let edge = center + ahead * reach(ahead) - up * reach(-up), arm = simd_distance(center, edge)
        guard arm > 0, arm.isFinite else { return false }
        var turn = 0.0
        for i in members {
            let r = current[i].pose.position - edge, all = forces[i].pull + gravity
            turn += (simd_dot(r, up) * simd_dot(all, ahead) - simd_dot(r, ahead) * simd_dot(all, up)) / properties[i].inverseMass
        }
        return turn / (mass * arm) > Self.leastPull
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
