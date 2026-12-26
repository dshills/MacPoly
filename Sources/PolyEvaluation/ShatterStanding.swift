import Foundation
import os
import PolyCore
import simd

// Whether the pieces of a shattered object can carry themselves. No formula is right for every shape, so the real solver sets the
// pieces down on a flat floor. The numbers here come from measuring 19 shapes from a cup of 9 cm to a wall of 10 by 4 m.

extension Shatter {
    /// What a trial has to survive: standing, and landing from a gap that nobody sees when placing an object.
    /// The largest comes first: it is the hardest for most shapes, so a strength that is too low is found out soon.
    static let gaps = [0.001, 0, 0.0001]
    /// How much more than the most loaded bond takes is enough. With it all shapes stood, also with half and twice as many steps, while
    /// a ball fell apart with nine tenths of its load. Others have far more to spare: a thick wall, columns, a cube, a table and a flat
    /// sheet still held with three tenths.
    static let margin = 1.3

    /// Nil when nothing pulls the pieces down onto a floor, or when none of them can fall.
    /// Runs synchronously and stops when its task is cancelled.
    public static func footing(of group: ShatterGroup, in snapshot: DocumentSnapshot) throws -> ShatterFooting? {
        guard let trial = try ShatterTrial(group, snapshot) else { return nil }
        return ShatterFooting(strength: group.strength, enough: try trial.stands(at: group.strength) ? group.strength : trial.enough(above: group.strength))
    }

    /// The strength for an object when nobody chose one: the usual, or more when standing alone takes more. It has to survive the gaps
    /// as well, but only has to grow for them when it does not. The loads of a landing are too careful a guide here: most shapes hold
    /// with far less, and with that much more a hit would hardly break them.
    /// Its `strength` is the one to use. Nil keeps the usual, as there is nothing to find out.
    static func ownFooting(of group: ShatterGroup, in snapshot: DocumentSnapshot) throws -> ShatterFooting? {
        guard let trial = try ShatterTrial(group, snapshot) else { return nil }
        let restingLoad = try trial.load(from: 0)
        let strength = max(group.strength, ShatterFooting.rounded(restingLoad * margin))
        let enough = try trial.stands(at: strength) ? strength : trial.enough(above: strength, restingLoad: restingLoad)
        return ShatterFooting(strength: enough ?? strength, enough: enough)
    }
}

/// The pieces alone, standing free and awake. Where the object is and what is around it do not count.
struct ShatterTrial: Sendable {
    private let bodies: [PhysicsBody], states: [PhysicsBodyState], joints: [RigidJoint]
    private let floor: Double, height: Double, world: PhysicsWorld, dt: Double, factor: Double

    /// Nil when there is nothing to find out.
    init?(_ group: ShatterGroup, _ snapshot: DocumentSnapshot) throws {
        try Task.checkCancellation()
        let pieces = Set(group.pieces)
        factor = group.sizeFactor ?? 1
        guard factor > 0, !group.bonds.isEmpty, (snapshot.physics?.world ?? PhysicsWorld()).gravity.y < 0 else { return nil }
        var alone = snapshot, physics = snapshot.physics ?? ScenePhysics()
        physics.joints = []
        physics.result = nil
        physics.world.groundHeight = nil
        physics.world.wind = .zero
        alone.physics = physics
        alone.shatterGroups = [group]
        for (id, object) in snapshot.objects where object.physics != nil && !pieces.contains(id) { alone.objects[id]?.physics = nil }
        for id in pieces {
            guard var own = snapshot.objects[id]?.physics, own.isEnabled, own.kind == .rigid else { return nil }
            (own.startsAsleep, own.releaseFrame, own.velocity, own.angularVelocity) = (false, nil, .zero, .zero)
            alone.objects[id]?.physics = own
        }
        let setup = PhysicsSetup(alone, sourceClipID: PhysicsSetup.sourceClipID(nil, in: snapshot))
        guard setup.solids.count == pieces.count else { return nil }
        let runner = try PhysicsRunner(setup), bounds = zip(runner.bodies, runner.states).map { $0.collider.bounds($1.pose) }
        (bodies, states, joints, world) = (runner.bodies, runner.states, runner.joints, setup.world)
        floor = bounds.map(\.lower.y).min() ?? 0
        height = (bounds.map(\.upper.y).max() ?? 0) - floor
        dt = TimeClock.ticksToSeconds(setup.tick(world.startFrame + 1) - setup.tick(world.startFrame)) * world.timeScale / Double(world.substeps)
        guard dt > 0, dt.isFinite, height > 0, height.isFinite else { return nil }
    }

    /// Sets the pieces down from a height in meters and lets them stand for a while. `look` ends it early by returning false.
    /// - Parameter strength: Nil makes bonds that never break.
    func run(from gap: Double, for seconds: Double, strength: Double?, _ look: (RigidWorld) -> Bool) throws {
        try Task.checkCancellation()
        let ground = PhysicsBody(object: nil, collider: PhysicsColliders.ground(height: floor - gap), inverseMass: 0, friction: 0.5, bounce: 0,
                                 linearDamping: 0, angularDamping: 0, groups: .max, startsAsleep: false)
        let held = joints.map { joint in
            var bond = joint
            bond.settings.breakForce = strength.flatMap { strength in joint.bond.map { strength * factor * $0 } }
            return bond
        }
        var engine = try RigidWorld(bodies: bodies + [ground], states: states + [PhysicsBodyState(pose: PhysicsPose())], joints: held,
                                    gravity: world.gravity, wind: .zero, iterations: world.iterations)
        let time = seconds + (2 * gap / -world.gravity.y).squareRoot()
        for _ in 0..<max(1, Int(min(4000, time / dt).rounded(.up))) {
            try Task.checkCancellation()
            try engine.step(dt)
            guard look(engine) else { return }
        }
    }

    /// The most that a bond has to take in the first half second, as a strength. What follows from it is tried for longer, in `stands`.
    func load(from gap: Double) throws -> Double {
        var most = 0.0
        try run(from: gap, for: 0.5, strength: nil) { engine in
            for joint in engine.joints { if let area = joint.bond { most = max(most, joint.load(engine.current) / dt / area) } }
            return !engine.isAtRest
        }
        return most.isFinite ? most / factor : .infinity
    }

    /// Whether the pieces are still together after a second, or once they all rest: what sleeps does not move again by itself. A crack that nobody can see does not count: two joined pieces have
    /// to move apart, or into each other, by more than a two thousandth of the height.
    func stands(at strength: Double, parallel: Bool = true) throws -> Bool {
        // RigidWorld removes broken joints. Measure the original neighbours, including the
        // two sides of a crack that have no joint left. A connected lump moves as one.
        let neighbours = joints.compactMap { joint -> (Int, Int, Double)? in
            guard let b = joint.second else { return nil }
            let a = joint.first
            return (a, b, simd_distance(states[a].pose.position, states[b].pose.position))
        }
        // Keep small trials serial. Large, intact objects otherwise pay for three full landings in sequence.
        return try ShatterLandings.check(Shatter.gaps, parallel: parallel && bodies.count >= 20) { [self] gap, stop in
            guard !stop() else { return false }
            var most = 0.0
            try run(from: gap, for: 1, strength: strength) { engine in
                guard !stop() else { return false }
                // Unattached pieces can balance against each other on a level floor.
                // Once every bond has snapped, their final spacing cannot certify a sound object.
                if engine.joints.isEmpty && !joints.isEmpty {
                    most = .infinity
                    return false
                }
                if engine.joints.count < joints.count {
                    most = 0
                    for (a, b, initial) in neighbours {
                        if !engine.lumpOf.isEmpty, engine.lumpOf[a] == engine.lumpOf[b] { continue }
                        let distance = simd_distance(engine.current[a].pose.position, engine.current[b].pose.position)
                        most = max(most, abs(distance - initial))
                        if most >= 0.05 * height { return false }
                    }
                }
                return !engine.isAtRest
            }
            return most <= 0.0005 * height
        }
    }

    /// Just as much as it takes, tried out. A larger gap does not always need more, so the largest load of all counts.
    func enough(above strength: Double, restingLoad: Double? = nil) throws -> Double? {
        let most = ShatterGroup.strengthRange.upperBound
        guard strength < most else { return nil }
        var next = max(strength, 0.001), step = Shatter.margin, tries = 0
        for gap in Shatter.gaps {
            if gap == 0, let restingLoad { next = max(next, restingLoad) }
            else { next = max(next, try load(from: gap)) }
        }
        repeat {
            next = ShatterFooting.rounded(min(most, next * step))
            if try stands(at: next) { return next }
            // Something odd is in the way. Large steps find out soon whether any strength helps.
            tries += 1
            if tries == 4 { step = 10 }
        } while next < most
        return nil
    }
}

private enum ShatterLandings {
    // The first gap runs on the caller. At most two more independent worlds can run ahead.
    private static let queue = DispatchQueue(label: "com.macpoly.shatter.landings", qos: .userInitiated, attributes: .concurrent)

    static func check(_ gaps: [Double], parallel: Bool,
                      _ test: @escaping @Sendable (Double, () -> Bool) throws -> Bool) throws -> Bool {
        try Task.checkCancellation()
        guard parallel, gaps.count > 1 else {
            for gap in gaps {
                if try !test(gap, { false }) { return false }
            }
            return true
        }
        let jobs = DispatchGroup()
        let state = OSAllocatedUnfairLock(initialState: (
            stopAfter: gaps.count, answers: [Result<Bool, any Error>?](repeating: nil, count: gaps.count)
        ))
        let solve: @Sendable (Int) -> Void = { index in
            let result = Result { try test(gaps[index], { state.withLock { $0.stopAfter < index } }) }
            state.withLock { progress in
                progress.answers[index] = result
                if case .success(true) = result { return }
                progress.stopAfter = min(progress.stopAfter, index)
            }
        }
        for index in gaps.indices.dropFirst() {
            queue.async(group: jobs) { solve(index) }
        }
        solve(0)
        // Dispatch work does not inherit task cancellation. Relay it between solver steps and join every worker.
        while jobs.wait(timeout: .now() + .milliseconds(10)) == .timedOut {
            if Task.isCancelled {
                state.withLock { $0.stopAfter = -1 }
                jobs.wait()
                break
            }
        }
        try Task.checkCancellation()
        // Consume results in trial order, so a later error cannot hide an earlier failure.
        for answer in state.withLock({ $0.answers }) {
            guard let answer, try answer.get() else { return false }
        }
        return true
    }
}
