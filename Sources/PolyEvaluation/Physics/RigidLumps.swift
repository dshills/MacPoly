import Foundation
import simd

// Pieces that unbroken bonds hold together move as one body. Solving hundreds of bonds as joints would let a lump give
// way under a blow and spring back like rubber. The bonds only tell afterwards how the blow spread through the lump.
// Where that is more than a bond can take, it breaks, and the step is solved again without it.

/// Pieces that move as one body during a step.
struct RigidLump: Sendable {
    /// Bodies, in order.
    var members: [Int]
    var mass = 0.0
    var center = SIMD3<Double>.zero
    var velocity = SIMD3<Double>.zero
    var spin = SIMD3<Double>.zero
    var properties: RigidProperties
}

/// What acted on the pieces of lumps during a step, besides their bonds and what acts on all of them alike.
struct RigidLumpLoads {
    /// One for each body.
    var push: [SIMD3<Double>]
    var turn: [SIMD3<Double>]
    /// Sum of the impulses of each contact point.
    var points: [SIMD3<Double>]
}

extension RigidWorld {
    /// Rounds of the bonds, forward and back, in which a blow spreads through a lump.
    private static let bondRounds = 12
    /// How often one step is solved again because bonds broke in it.
    static let breakingRounds = 4

    var hasBonds: Bool { !lumpOf.isEmpty }

    /// Gives bodies that bonds connect the same number.
    func findLumps() -> [Int] {
        var group = Array(bodies.indices)
        func root(_ index: Int) -> Int {
            var i = index
            while group[i] != i { group[i] = group[group[i]]; i = group[i] }
            return i
        }
        for joint in joints where joint.bond != nil {
            guard let second = joint.second else { continue }
            let (x, y) = (root(joint.first), root(second))
            if x != y { group[max(x, y)] = min(x, y) }
        }
        return group.indices.map(root)
    }

    /// Bodies that bonds connect, in order. A body without bonds is left out.
    func bonded() -> [[Int]] {
        var members = [Int: [Int]]()
        for (index, lump) in lumpOf.enumerated() { members[lump, default: []].append(index) }
        return members.filter { $0.value.count > 1 }.sorted { $0.key < $1.key }.map(\.value)
    }

    /// The lumps that move freely. Bonds to a held piece, and lumps that hang on other joints, are solved as joints.
    func lumps() -> [RigidLump] {
        guard hasBonds else { return [] }
        var isJoined = [Bool](repeating: false, count: bodies.count)
        for joint in joints where joint.bond == nil {
            isJoined[joint.first] = true
            if let second = joint.second { isJoined[second] = true }
        }
        return bonded().compactMap { members in
            guard members.allSatisfy({ properties[$0].inverseMass > 0 && !current[$0].isAsleep && !isJoined[$0] }) else { return nil }
            return lump(members)
        }
    }

    private func lump(_ members: [Int]) -> RigidLump? {
        var lump = RigidLump(members: members, properties: properties[members[0]])
        var momentum = SIMD3<Double>.zero, linear = 0.0, angular = 0.0
        for i in members {
            let m = 1 / properties[i].inverseMass
            lump.mass += m
            lump.center += current[i].pose.position * m
            momentum += current[i].velocity * m
            linear += properties[i].linearDecay * m
            angular += properties[i].angularDecay * m
        }
        lump.center /= lump.mass
        lump.velocity = momentum / lump.mass
        var turning = SIMD3<Double>.zero, inertia = simd_double3x3()
        for i in members {
            let m = 1 / properties[i].inverseMass, r = current[i].pose.position - lump.center
            let frame = simd_double3x3(current[i].pose.rotation * properties[i].axes)
            let own = frame * simd_double3x3(diagonal: properties[i].inertia * m) * frame.transpose
            turning += simd_cross(r, current[i].velocity) * m + own * current[i].angularVelocity
            let square = simd_length_squared(r)
            inertia += own + simd_double3x3(columns: (m * ([square, 0, 0] - r * r.x), m * ([0, square, 0] - r * r.y), m * ([0, 0, square] - r * r.z)))
        }
        lump.spin = inertia.inverse * turning
        let (axes, values) = RigidMath.principal(inertia * (1 / lump.mass))
        guard simd_length(lump.spin).isFinite, values.min() > 0, values.max().isFinite else { return nil }
        lump.properties.inverseMass = 1 / lump.mass
        lump.properties.axes = axes
        lump.properties.inertia = simd_max(values, SIMD3(repeating: values.max() * 1e-4))
        lump.properties.linearDecay = linear / lump.mass
        lump.properties.angularDecay = angular / lump.mass
        return lump
    }

    /// What the fields do to a lump in one small step. Each piece feels its own place.
    func force(on lump: RigidLump, _ mover: inout RigidMover, starts: [PhysicsPose], h: Double, _ loads: inout RigidLumpLoads) {
        var push = SIMD3<Double>.zero, turn = SIMD3<Double>.zero
        for i in lump.members {
            let force = forces[i], grip = force.drag * h, r = mover.turn * (starts[i].position - lump.center)
            var change = force.push * h
            change += (force.air - mover.velocity - simd_cross(mover.spin, r) - change) * (grip / (1 + grip))
            change /= properties[i].inverseMass
            loads.push[i] += change
            push += change
            turn += simd_cross(r, change)
        }
        mover.velocity += push * mover.inverseMass
        mover.spin += mover.inverseInertia * turn
    }

    /// Hands the impulses of contacts to the pieces they touched.
    func share(_ loads: inout RigidLumpLoads, _ rows: [RigidContactRow], starts: [PhysicsPose]) {
        for row in rows {
            for k in Int(row.first)..<Int(row.first + row.count) {
                let impulse = loads.points[k]
                guard impulse != .zero else { continue }
                let pair = pairs[Int(row.pair)], point = pair.points[Int(row.point) + k - Int(row.first)], a = Int(pair.a), b = Int(pair.b)
                loads.push[a] -= impulse
                loads.turn[a] -= simd_cross(starts[a].rotation.act(point.localA), impulse)
                loads.push[b] += impulse
                loads.turn[b] += simd_cross(starts[b].rotation.act(point.localB), impulse)
            }
        }
    }

    /// Places the pieces of a lump, and finds what its bonds had to pass on: the impulses that take each piece from
    /// the speed it would have had alone to a common motion.
    mutating func settle(_ lumps: [RigidLump], _ movers: [RigidMover], _ poses: [PhysicsPose], _ loads: RigidLumpLoads, passes: Int, carried: Double, dt: Double) {
        var alone = Array(movers.prefix(bodies.count)), ends = Array(poses.prefix(bodies.count)), isInLump = [Bool](repeating: false, count: bodies.count)
        for (n, lump) in lumps.enumerated() {
            let mover = movers[bodies.count + n], pose = poses[bodies.count + n]
            for i in lump.members {
                isInLump[i] = true
                let r = current[i].pose.position - lump.center, m = properties[i].inverseMass
                let end = PhysicsPose(position: pose.position + pose.rotation.act(r), rotation: (pose.rotation * current[i].pose.rotation).normalized)
                let frame = simd_double3x3(end.rotation * properties[i].axes)
                let inertia = frame * simd_double3x3(diagonal: m / properties[i].inertia) * frame.transpose
                alone[i] = RigidMover(velocity: lump.velocity + simd_cross(lump.spin, r) + loads.push[i] * m, spin: lump.spin + inertia * loads.turn[i],
                                      inverseInertia: inertia, inverseMass: m)
                ends[i] = end
                current[i].velocity = mover.velocity + simd_cross(mover.spin, end.position - pose.position)
                current[i].angularVelocity = mover.spin
            }
        }
        for i in ends.indices where isInLump[i] { current[i].pose = ends[i] }
        let bonds = joints.indices.filter { joints[$0].bond != nil && isInLump[joints[$0].first] }
        // The impulses of one small step are kept, as for other joints.
        let softness = RigidSoftness(hertz: 1, damping: 1, h: dt)
        for index in bonds { joints[index].begin(isActive: true, carried: carried * Double(passes)) }
        alone.withUnsafeMutableBufferPointer { alone in
            for index in bonds {
                joints[index].prepare(alone, ends, h: dt, softness: softness)
                joints[index].warmStart(alone)
            }
            for _ in 0..<Self.bondRounds {
                for index in bonds { joints[index].solve(alone, ends, h: dt, softness: softness, isRelaxing: true) }
                for index in bonds.reversed() { joints[index].solve(alone, ends, h: dt, softness: softness, isRelaxing: true) }
            }
        }
        for index in bonds {
            joints[index].endSmallStep()
            joints[index].scaleImpulses(1 / Double(passes))
        }
    }

    /// Puts pieces that rounding or an early stop moved back to their places in the lump.
    mutating func alignLumps() {
        for lump in lumps() {
            let first = lump.members[0], pose = current[first].pose
            for i in lump.members.dropFirst() { current[i].pose = pose.placing(layout[i].relative(to: layout[first])) }
        }
    }
}
