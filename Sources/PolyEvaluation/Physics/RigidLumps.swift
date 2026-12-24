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
    /// How exactly the loads of bonds are found, and in how many rounds at most.
    private static let loadAccuracy = 1e-3
    private static let mostLoadRounds = 200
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
        for joint in joints where joint.bond == nil || joint.second == nil {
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

    /// Places the pieces of a lump, and finds what its bonds had to pass on.
    mutating func settle(_ lumps: [RigidLump], _ movers: [RigidMover], _ poses: [PhysicsPose], _ loads: RigidLumpLoads, dt: Double) {
        let starts = current.map(\.pose)
        var bonds = [Int: [Int]]()
        for index in joints.indices where joints[index].bond != nil { bonds[lumpOf[joints[index].first], default: []].append(index) }
        for (n, lump) in lumps.enumerated() {
            let mover = movers[bodies.count + n], pose = poses[bodies.count + n]
            spread(loads, over: lump, bonds[lumpOf[lump.members[0]]] ?? [], starts, dt)
            for i in lump.members {
                let r = starts[i].position - lump.center, position = pose.position + pose.rotation.act(r)
                current[i].pose = PhysicsPose(position: position, rotation: (pose.rotation * starts[i].rotation).normalized)
                current[i].velocity = mover.velocity + simd_cross(mover.spin, position - pose.position)
                current[i].angularVelocity = mover.spin
            }
        }
    }

    /// Spreads what acted on the pieces of a lump over its bonds, as in a block that gives a little everywhere: a bond is
    /// as stiff as its area is large, so that a splinter does not have to carry the weight of the whole.
    private mutating func spread(_ loads: RigidLumpLoads, over lump: RigidLump, _ bonds: [Int], _ starts: [PhysicsPose], _ dt: Double) {
        let members = lump.members, count = members.count
        var place = [Int: Int](minimumCapacity: count)
        for (k, i) in members.enumerated() { place[i] = k }
        // What the bonds have to give each piece, so that it takes part in the motion of the lump: along, then about its
        // middle. First what the spin asks for, less what the piece got itself.
        var wanted = [SIMD3<Double>](repeating: .zero, count: 2 * count)
        let parts = members.map { i -> (mass: Double, arm: SIMD3<Double>, inertia: simd_double3x3) in
            let m = 1 / properties[i].inverseMass, frame = simd_double3x3(starts[i].rotation * properties[i].axes)
            return (m, starts[i].position - lump.center, frame * simd_double3x3(diagonal: properties[i].inertia * m) * frame.transpose)
        }
        for (k, i) in members.enumerated() {
            let (m, r, inertia) = parts[k]
            wanted[k] = simd_cross(lump.spin, simd_cross(lump.spin, r)) * (m * dt) - loads.push[i]
            wanted[count + k] = simd_cross(lump.spin, inertia * lump.spin) * dt - loads.turn[i]
        }
        // Then the change of motion that all of them share. Bonds only pass things on, so nothing may be left over in sum:
        // there would be no solution, and the search for it would run away. The second pass takes away what rounding left.
        let whole = simd_double3x3(lump.properties.axes)
        for _ in 0..<2 {
            var push = SIMD3<Double>.zero, turn = SIMD3<Double>.zero
            for k in 0..<count {
                push += wanted[k]
                turn += wanted[count + k] + simd_cross(parts[k].arm, wanted[k])
            }
            let speed = push / lump.mass, spin = whole * ((whole.transpose * turn) / (lump.properties.inertia * lump.mass))
            for k in 0..<count {
                wanted[k] -= parts[k].mass * (speed + simd_cross(spin, parts[k].arm))
                wanted[count + k] -= parts[k].inertia * spin
            }
        }

        struct Link { var a: Int, b: Int, armA: SIMD3<Double>, armB: SIMD3<Double>, stiffness: Double, bending: Double }
        let links = bonds.map { index -> Link in
            let a = joints[index].first, b = joints[index].second!, area = joints[index].bond!, anchor = joints[index].anchor(starts)
            let stiffness = area / max(simd_distance(starts[a].position, starts[b].position), 1e-9)
            return Link(a: place[a]!, b: place[b]!, armA: anchor - starts[a].position, armB: anchor - starts[b].position,
                        stiffness: stiffness, bending: stiffness * area / 12)
        }
        func stretch(_ link: Link, _ x: [SIMD3<Double>]) -> SIMD3<Double> {
            x[link.b] + simd_cross(x[count + link.b], link.armB) - x[link.a] - simd_cross(x[count + link.a], link.armA)
        }
        // Conjugate gradients. The scale of each unknown is that of everything that holds it.
        var scale = [SIMD3<Double>](repeating: .zero, count: 2 * count)
        for link in links {
            for (k, arm) in [(link.a, link.armA), (link.b, link.armB)] {
                scale[k] += SIMD3(repeating: link.stiffness)
                scale[count + k] += link.stiffness * (SIMD3(repeating: simd_length_squared(arm)) - arm * arm) + SIMD3(repeating: link.bending)
            }
        }
        for k in scale.indices { scale[k] = 1 / simd_max(scale[k], SIMD3(repeating: 1e-300)) }
        var x = [SIMD3<Double>](repeating: .zero, count: 2 * count), rest = wanted, step = zip(rest, scale).map { $0 * $1 }, answer = x
        var size = zip(rest, step).reduce(0) { $0 + simd_dot($1.0, $1.1) }
        let enough = size * Self.loadAccuracy * Self.loadAccuracy
        for _ in 0..<Self.mostLoadRounds where size > enough {
            for k in answer.indices { answer[k] = .zero }
            for link in links {
                let force = stretch(link, step) * link.stiffness, bend = (step[count + link.b] - step[count + link.a]) * link.bending
                answer[link.b] += force
                answer[link.a] -= force
                answer[count + link.b] += simd_cross(link.armB, force) + bend
                answer[count + link.a] -= simd_cross(link.armA, force) + bend
            }
            let work = zip(step, answer).reduce(0) { $0 + simd_dot($1.0, $1.1) }
            guard work > 0 else { break }
            let length = size / work
            for k in x.indices { x[k] += step[k] * length; rest[k] -= answer[k] * length }
            let next = rest.indices.reduce(0) { $0 + simd_dot(rest[$1], rest[$1] * scale[$1]) }, keep = next / size
            for k in step.indices { step[k] = rest[k] * scale[k] + step[k] * keep }
            size = next
        }
        for (index, link) in zip(bonds, links) { joints[index].pass(stretch(link, x) * link.stiffness) }
    }

    /// Puts pieces that rounding or an early stop moved back to their places in the lump.
    mutating func alignLumps() {
        for lump in lumps() {
            let first = lump.members[0], pose = current[first].pose
            for i in lump.members.dropFirst() { current[i].pose = pose.placing(layout[i].relative(to: layout[first])) }
        }
    }
}
