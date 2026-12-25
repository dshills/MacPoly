import Foundation
import simd

/// How strongly a constraint corrects its error in one small step, from a frequency and a damping ratio.
struct RigidSoftness {
    var rate: Double
    var mass: Double
    var impulse: Double

    init(hertz: Double, damping: Double, h: Double) {
        let omega = 2 * Double.pi * hertz
        let a = 2 * damping + h * omega, b = h * omega * a
        rate = omega / a
        mass = b / (1 + b)
        impulse = 1 / (1 + b)
    }
}

/// What the passes read and write for each body.
struct RigidMover {
    var velocity: SIMD3<Double>
    var spin: SIMD3<Double>
    /// Movement since the start of the step.
    var shift = SIMD3<Double>.zero
    var turn = matrix_identity_double3x3
    var inverseInertia: simd_double3x3
    var inverseMass: Double
}

struct RigidContactRow {
    var a: Int32
    var b: Int32
    var first: Int32
    var count: Int32
    var normal: SIMD3<Double>
    var tangent: SIMD3<Double>
    var friction: Double
    var bounce: Double
    var isAgainstHeld: Bool
    /// The corners of a face share a hard blow only after several rounds, and an uneven share would make it spin.
    var isImpact = false
    var pair: Int32 = 0
    /// The first of its points in the pair.
    var point: Int32 = 0
}

struct RigidPointRow {
    var armA: SIMD3<Double>
    var armB: SIMD3<Double>
    /// Gap when both bodies are at their start, less what the arms add.
    var gap: Double
    var normalMass: Double
    var tangentMass: SIMD2<Double>
    var normalImpulse: Double
    var tangentImpulse: SIMD2<Double>
    /// Whether the last small step ended with an impulse too. The blow of a first touch must not be dealt again.
    var isLoaded: Bool
    var warmth = 1.0
    var approach: Double
    var peak = 0.0
    var pair: Int32
    var point: Int32
}

extension RigidWorld {
    /// Contacts correct depth at this frequency, or slower with few steps. With a high damping ratio they never spring.
    private static let contactHertz = 240.0
    private static let contactDamping = 10.0
    /// Bodies that start inside each other part at this speed.
    private static let partingSpeed = 3.0
    private static let impactRounds = 16
    private static let jointRounds = 2

    mutating func solve(_ dt: Double) {
        // Long steps at the lowest quality still get enough small ones for a stack to stand.
        let passes = max(iterations, Int((dt * 190).rounded(.up)))
        let h = dt / Double(passes)
        let count = bodies.count, lumps = lumps()
        // Lumps come after the bodies. Their pieces stand still in here, and `slots` tells what moves them.
        var properties = properties, slots = [Int]()
        var movers = [RigidMover]()
        movers.reserveCapacity(count)
        var poses = current.map(\.pose)
        var starts = poses
        for index in 0..<count {
            let isFree = properties[index].inverseMass > 0 && !current[index].isAsleep
            movers.append(RigidMover(velocity: current[index].velocity, spin: current[index].angularVelocity,
                                     inverseInertia: isFree ? Self.inverseInertia(properties[index], poses[index].rotation) : simd_double3x3(),
                                     inverseMass: isFree ? properties[index].inverseMass : 0))
        }

        if !lumps.isEmpty {
            slots = Array(0..<count)
            for (n, lump) in lumps.enumerated() {
                for i in lump.members {
                    slots[i] = count + n
                    movers[i] = RigidMover(velocity: .zero, spin: .zero, inverseInertia: simd_double3x3(), inverseMass: 0)
                }
                properties.append(lump.properties)
                poses.append(PhysicsPose(position: lump.center, rotation: RigidMath.identity))
                movers.append(RigidMover(velocity: lump.velocity, spin: lump.spin,
                                         inverseInertia: Self.inverseInertia(lump.properties, RigidMath.identity), inverseMass: 1 / lump.mass))
            }
            starts = poses
        }
        var rows = [RigidContactRow](), points = [RigidPointRow]()
        var isTied = [Bool](repeating: false, count: movers.count)
        let carried = lastSmallStep > 0 ? h / lastSmallStep : 0
        gatherContacts(movers, starts, slots, carried, &rows, &points)
        var loads = RigidLumpLoads(push: slots.map { _ in .zero }, turn: slots.map { _ in .zero }, points: slots.isEmpty ? [] : points.map { _ in .zero })
        for row in rows { isTied[Int(row.a)] = true; isTied[Int(row.b)] = true }
        // The arms and masses of contacts count for the whole step, so the inertia they were made with has to as well.
        // Joints are set up anew in every small step and can follow a body that turns.
        let turning = movers.indices.filter { movers[$0].inverseMass > 0 && !isTied[$0] && !properties[$0].isRound }
        let active = joints.indices.filter { index in
            movers[joints[index].first].inverseMass > 0 || joints[index].second.map { movers[$0].inverseMass > 0 } ?? false
        }
        for index in joints.indices where slots.isEmpty || slots[joints[index].first] < count { joints[index].begin(isActive: false, carried: carried) }
        for index in active {
            joints[index].begin(isActive: true, carried: carried)
            isTied[joints[index].first] = true
            if let second = joints[index].second { isTied[second] = true }
        }

        let limit = 0.25 / h
        let soft = RigidSoftness(hertz: min(Self.contactHertz, limit), damping: Self.contactDamping, h: h)
        let firm = RigidSoftness(hertz: min(2 * Self.contactHertz, limit), damping: Self.contactDamping, h: h)
        let joint = RigidSoftness(hertz: limit, damping: 2, h: h)
        let free = movers.indices.filter { movers[$0].inverseMass > 0 }
        let held = (0..<count).filter { properties[$0].inverseMass == 0 && targets[$0] != nil }
        let decay = properties.map { SIMD2(exp($0.linearDecay * h), exp($0.angularDecay * h)) }

        movers.withUnsafeMutableBufferPointer { movers in
            points.withUnsafeMutableBufferPointer { points in
                rows.withUnsafeBufferPointer { rows in
                    for _ in 0..<passes {
                        for i in free {
                            let old = movers[i].velocity
                            movers[i].velocity = wind + (old + gravity * h - wind) * decay[i].x
                            if !forces.isEmpty, i >= count {
                                force(on: lumps[i - count], &movers[i], starts: starts, h: h, &loads)
                            } else if !forces.isEmpty {
                                let force = forces[i], grip = force.drag * h
                                movers[i].velocity += force.push * h
                                movers[i].velocity += (force.air - movers[i].velocity) * (grip / (1 + grip))
                            }
                            var spin = movers[i].spin * decay[i].y
                            var middle = spin
                            if !properties[i].isRound, spin != .zero {
                                (spin, middle) = precess(spin, poses[i].rotation * properties[i].axes, properties[i].inertia, h)
                            }
                            movers[i].spin = spin
                            guard !isTied[i] else { continue }
                            // Nothing else acts on this body, so its path can be exact.
                            poses[i].position += (old + movers[i].velocity) * (0.5 * h)
                            let turn = RigidMath.rotation(middle * h), before = poses[i].rotation
                            poses[i].rotation = (turn * before).normalized
                            movers[i].spin = poses[i].rotation.act(before.inverse.act(spin))
                        }
                        for i in turning where isTied[i] { movers[i].inverseInertia = Self.inverseInertia(properties[i], poses[i].rotation) }
                        for index in active {
                            joints[index].prepare(movers, poses, h: h, softness: joint)
                            joints[index].warmStart(movers)
                        }
                        Self.warmStart(rows, points, movers)
                        // Forward and back, so that a pull reaches both ends of a chain at once.
                        for _ in 0..<Self.jointRounds {
                            for index in active { joints[index].solve(movers, poses, h: h, softness: joint, isRelaxing: false) }
                            for index in active.reversed() { joints[index].solve(movers, poses, h: h, softness: joint, isRelaxing: false) }
                        }
                        Self.solve(rows, points, movers, h: h, soft: soft, firm: firm, isRelaxing: false)
                        for i in free where isTied[i] { Self.advance(&movers[i], &poses[i], starts[i], h) }
                        for i in held { Self.advance(&movers[i], &poses[i], starts[i], h) }
                        for index in active { joints[index].solve(movers, poses, h: h, softness: joint, isRelaxing: true) }
                        for index in active.reversed() { joints[index].solve(movers, poses, h: h, softness: joint, isRelaxing: true) }
                        Self.solve(rows, points, movers, h: h, soft: soft, firm: firm, isRelaxing: true)
                        for index in active { joints[index].endSmallStep() }
                        if !lumps.isEmpty { Self.add(rows, points, to: &loads, 1) }
                    }
                    if !lumps.isEmpty { Self.add(rows, points, to: &loads, -1) }
                    Self.bounce(rows, points, movers)
                    if !lumps.isEmpty { Self.add(rows, points, to: &loads, 1) }
                    if hasBonds {
                        pushed = rows.filter { row in points[Int(row.first)..<Int(row.first + row.count)].contains { $0.peak > 0 } }
                            .flatMap { [Int(pairs[Int($0.pair)].a), Int(pairs[Int($0.pair)].b)] }
                    }
                    storeImpulses(points, rows)
                }
            }
        }
        if !lumps.isEmpty {
            share(&loads, rows, starts: starts)
            settle(lumps, movers, poses, loads, dt: dt)
        }
        lastSmallStep = h
        for i in free where i < count {
            current[i].velocity = movers[i].velocity
            current[i].angularVelocity = movers[i].spin
            current[i].pose = poses[i]
        }
    }

    private static func inverseInertia(_ properties: RigidProperties, _ rotation: simd_quatd) -> simd_double3x3 {
        let frame = simd_double3x3(rotation * properties.axes)
        return frame * simd_double3x3(diagonal: properties.inverseMass / properties.inertia) * frame.transpose
    }

    private static func add(_ rows: UnsafeBufferPointer<RigidContactRow>, _ points: UnsafeMutableBufferPointer<RigidPointRow>, to loads: inout RigidLumpLoads,
                            _ share: Double) {
        for row in rows {
            let u = simd_cross(row.normal, row.tangent)
            for k in Int(row.first)..<Int(row.first + row.count) {
                loads.points[k] += (row.normal * points[k].normalImpulse + row.tangent * points[k].tangentImpulse.x + u * points[k].tangentImpulse.y) * share
            }
        }
    }

    @inline(__always)
    private static func advance(_ mover: inout RigidMover, _ pose: inout PhysicsPose, _ start: PhysicsPose, _ h: Double) {
        pose.position += mover.velocity * h
        pose.rotation = (RigidMath.rotation(mover.spin * h) * pose.rotation).normalized
        mover.shift = pose.position - start.position
        mover.turn = simd_double3x3(pose.rotation * start.rotation.inverse)
    }

    /// Turns the spin of a body that no torque acts on. The implicit midpoint rule keeps both its energy and the size
    /// of its angular momentum, so long thin bodies tumble without speeding up. Gives the new spin and the mean spin.
    private func precess(_ spin: SIMD3<Double>, _ frame: simd_quatd, _ inertia: SIMD3<Double>, _ h: Double)
        -> (SIMD3<Double>, SIMD3<Double>) {
        let w0 = frame.inverse.act(spin)
        let k = SIMD3((inertia.y - inertia.z) / inertia.x, (inertia.z - inertia.x) / inertia.y, (inertia.x - inertia.y) / inertia.z) * h
        // Solves m = w0 + (h/2) f(m) for the mean spin with f = k * (m.yzx * m.zxy).
        var m = w0
        for _ in 0..<8 {
            let e = m - w0 - 0.5 * k * SIMD3(m.y * m.z, m.z * m.x, m.x * m.y)
            if simd_length_squared(e) <= 1e-28 * simd_length_squared(w0) { break }
            let j = simd_double3x3(rows: [SIMD3(1, -0.5 * k.x * m.z, -0.5 * k.x * m.y), SIMD3(-0.5 * k.y * m.z, 1, -0.5 * k.y * m.x),
                                          SIMD3(-0.5 * k.z * m.y, -0.5 * k.z * m.x, 1)])
            m -= j.inverse * e
        }
        let e = m - w0 - 0.5 * k * SIMD3(m.y * m.z, m.z * m.x, m.x * m.y)
        guard simd_length_squared(e) <= 1e-12 * simd_length_squared(w0) else { return (spin, spin) }
        return (frame.act(2 * m - w0), frame.act(m))
    }

    // MARK: Contacts

    private func gatherContacts(_ movers: [RigidMover], _ poses: [PhysicsPose], _ slots: [Int], _ carried: Double, _ rows: inout [RigidContactRow],
                                _ points: inout [RigidPointRow]) {
        rows.reserveCapacity(pairs.count)
        points.reserveCapacity(pairs.count * 4)
        for (index, pair) in pairs.enumerated() where !pair.manifolds.isEmpty {
            let a = Int(pair.a), b = Int(pair.b)
            // What moves them, which is the lump for a piece of one.
            let sa = slots.isEmpty ? a : slots[a], sb = slots.isEmpty ? b : slots[b]
            guard sa != sb else { continue }
            let ma = movers[sa], mb = movers[sb]
            guard ma.inverseMass > 0 || mb.inverseMass > 0 else { continue }
            let friction = (bodies[a].friction * bodies[b].friction).squareRoot(), bounce = max(bodies[a].bounce, bodies[b].bounce)
            func arms(_ point: RigidContactPoint) -> (SIMD3<Double>, SIMD3<Double>) {
                var armA = poses[a].rotation.act(point.localA), armB = poses[b].rotation.act(point.localB)
                if sa != a { armA += poses[a].position - poses[sa].position }
                if sb != b { armB += poses[b].position - poses[sb].position }
                return (armA, armB)
            }
            for manifold in pair.manifolds {
                let n = pair.worldNormal(manifold, poses)
                // Along the sliding direction, where friction matters most.
                let (firstA, firstB) = arms(pair.points[manifold.first])
                let slip = mb.velocity + simd_cross(mb.spin, firstB) - ma.velocity - simd_cross(ma.spin, firstA)
                let flat = slip - n * simd_dot(slip, n), speed = simd_length(flat)
                let t = speed > 0.01 ? flat / speed : RigidMath.basis(n).0
                let u = simd_cross(n, t)
                rows.append(RigidContactRow(a: Int32(sa), b: Int32(sb), first: Int32(points.count), count: Int32(manifold.count), normal: n, tangent: t,
                                            friction: friction, bounce: bounce, isAgainstHeld: ma.inverseMass == 0 || mb.inverseMass == 0,
                                            pair: Int32(index), point: Int32(manifold.first)))
                var approach = 0.0
                for k in manifold.first..<manifold.first + manifold.count {
                    let point = pair.points[k]
                    let (armA, armB) = arms(point)
                    func mass(_ d: SIMD3<Double>) -> Double {
                        let x = simd_cross(armA, d), y = simd_cross(armB, d)
                        let k = ma.inverseMass + mb.inverseMass + simd_dot(x, ma.inverseInertia * x) + simd_dot(y, mb.inverseInertia * y)
                        return k > 0 ? 1 / k : 0
                    }
                    let relative = mb.velocity + simd_cross(mb.spin, armB) - ma.velocity - simd_cross(ma.spin, armA)
                    points.append(RigidPointRow(armA: armA, armB: armB,
                        gap: simd_dot(poses[sb].position - poses[sa].position, n),
                        normalMass: mass(n), tangentMass: SIMD2(mass(t), mass(u)), normalImpulse: point.normalImpulse * carried,
                        tangentImpulse: SIMD2(simd_dot(point.tangentImpulse, t), simd_dot(point.tangentImpulse, u)) * carried,
                        isLoaded: point.isLoaded, approach: simd_dot(relative, n), pair: Int32(index), point: Int32(k)))
                    approach = min(approach, points[points.count - 1].approach)
                }
                rows[rows.count - 1].isImpact = manifold.count > 1 && approach < -Self.bounceSpeed
            }
        }
    }

    @inline(__always)
    private static func push(_ impulse: SIMD3<Double>, _ point: RigidPointRow, _ a: inout RigidMover, _ b: inout RigidMover) {
        a.velocity -= impulse * a.inverseMass
        a.spin -= a.inverseInertia * simd_cross(point.armA, impulse)
        b.velocity += impulse * b.inverseMass
        b.spin += b.inverseInertia * simd_cross(point.armB, impulse)
    }

    private static func warmStart(_ rows: UnsafeBufferPointer<RigidContactRow>, _ points: UnsafeMutableBufferPointer<RigidPointRow>,
                                  _ movers: UnsafeMutableBufferPointer<RigidMover>) {
        for row in rows {
            var a = movers[Int(row.a)], b = movers[Int(row.b)]
            let u = simd_cross(row.normal, row.tangent)
            for k in Int(row.first)..<Int(row.first + row.count) {
                points[k].normalImpulse *= points[k].warmth
                points[k].tangentImpulse *= points[k].warmth
                let point = points[k]
                push(row.normal * point.normalImpulse + row.tangent * point.tangentImpulse.x + u * point.tangentImpulse.y, point, &a, &b)
            }
            store(a, b, row, movers)
        }
    }

    @inline(__always)
    private static func store(_ a: RigidMover, _ b: RigidMover, _ row: RigidContactRow, _ movers: UnsafeMutableBufferPointer<RigidMover>) {
        if a.inverseMass > 0 {
            movers[Int(row.a)].velocity = a.velocity
            movers[Int(row.a)].spin = a.spin
        }
        if b.inverseMass > 0 {
            movers[Int(row.b)].velocity = b.velocity
            movers[Int(row.b)].spin = b.spin
        }
    }

    private static func solve(_ rows: UnsafeBufferPointer<RigidContactRow>, _ points: UnsafeMutableBufferPointer<RigidPointRow>,
                              _ movers: UnsafeMutableBufferPointer<RigidMover>, h: Double, soft: RigidSoftness, firm: RigidSoftness,
                              isRelaxing: Bool) {
        for row in rows {
            var a = movers[Int(row.a)], b = movers[Int(row.b)]
            let n = row.normal, t = row.tangent, u = simd_cross(n, t)
            let softness = row.isAgainstHeld ? firm : soft
            let shift = simd_dot(b.shift - a.shift, n)
            for _ in 0..<(row.isImpact ? impactRounds : 1) {
                for k in Int(row.first)..<Int(row.first + row.count) {
                    let point = points[k]
                    // Friction first, so that the last word is not to sink in.
                    if row.friction > 0 {
                        let slip = b.velocity + simd_cross(b.spin, point.armB) - a.velocity - simd_cross(a.spin, point.armA)
                        var next = point.tangentImpulse - point.tangentMass * SIMD2(simd_dot(slip, t), simd_dot(slip, u))
                        let most = row.friction * point.normalImpulse, length = simd_length(next)
                        if length > most { next *= most / length }
                        let change = next - point.tangentImpulse
                        points[k].tangentImpulse = next
                        push(t * change.x + u * change.y, point, &a, &b)
                    }
                    let gap = point.gap + shift + simd_dot(b.turn * point.armB - a.turn * point.armA, n)
                    var bias = 0.0, mass = 1.0, give = 0.0
                    if gap > 0 {
                        bias = gap / h
                    } else if !isRelaxing {
                        bias = max(softness.rate * gap, -partingSpeed)
                        mass = softness.mass
                        give = softness.impulse
                    }
                    let relative = b.velocity + simd_cross(b.spin, point.armB) - a.velocity - simd_cross(a.spin, point.armA)
                    let next = max(point.normalImpulse - point.normalMass * mass * (simd_dot(relative, n) + bias) - give * point.normalImpulse, 0)
                    points[k].normalImpulse = next
                    points[k].peak = max(point.peak, next)
                    push(n * (next - point.normalImpulse), point, &a, &b)
                }
            }
            if isRelaxing {
                for k in Int(row.first)..<Int(row.first + row.count) {
                    points[k].warmth = points[k].isLoaded ? 1 : 0
                    points[k].isLoaded = points[k].normalImpulse > 0
                }
            }
            store(a, b, row, movers)
        }
    }

    /// Gives points that were hit hard enough their share of the speed back.
    private static func bounce(_ rows: UnsafeBufferPointer<RigidContactRow>, _ points: UnsafeMutableBufferPointer<RigidPointRow>,
                               _ movers: UnsafeMutableBufferPointer<RigidMover>) {
        guard rows.contains(where: { $0.bounce > 0 }) else { return }
        for _ in 0..<8 {
            for row in rows where row.bounce > 0 {
                var a = movers[Int(row.a)], b = movers[Int(row.b)]
                for _ in 0..<(row.isImpact ? impactRounds : 1) { for k in Int(row.first)..<Int(row.first + row.count) {
                    let point = points[k]
                    guard point.approach < -bounceSpeed, point.peak > 0 else { continue }
                    let relative = b.velocity + simd_cross(b.spin, point.armB) - a.velocity - simd_cross(a.spin, point.armA)
                    let next = max(point.normalImpulse - point.normalMass * (simd_dot(relative, row.normal) + row.bounce * point.approach), 0)
                    points[k].normalImpulse = next
                    // It leaves, so nothing carries over.
                    points[k].warmth = 0
                    points[k].isLoaded = false
                    push(row.normal * (next - point.normalImpulse), point, &a, &b)
                } }
                store(a, b, row, movers)
            }
        }
    }

    private mutating func storeImpulses(_ points: UnsafeMutableBufferPointer<RigidPointRow>, _ rows: UnsafeBufferPointer<RigidContactRow>) {
        for row in rows {
            let u = simd_cross(row.normal, row.tangent)
            for k in Int(row.first)..<Int(row.first + row.count) {
                let point = points[k]
                pairs[Int(point.pair)].points[Int(point.point)].isLoaded = point.isLoaded
                pairs[Int(point.pair)].points[Int(point.point)].normalImpulse = point.normalImpulse * point.warmth
                pairs[Int(point.pair)].points[Int(point.point)].tangentImpulse =
                    (row.tangent * point.tangentImpulse.x + u * point.tangentImpulse.y) * point.warmth
            }
        }
    }
}
