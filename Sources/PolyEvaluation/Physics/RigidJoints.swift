import Foundation
import PolyCore
import simd

/// Joins two bodies, or one body and the world. The frames are relative to each body's centre of mass and rotation,
/// and X is the joint axis.
struct RigidJoint: Sendable {
    var settings: PhysicsJoint
    var first: Int
    /// Nil makes `frameB` a world pose.
    var second: Int?
    var frameA: PhysicsPose
    var frameB: PhysicsPose
    /// Square metres of broken face that this holds together, for the pieces of a shattered object.
    var bond: Double?
}

/// One direction in which a joint acts. Its speed is `push · (vB - vA) + armB · spinB - armA · spinA`.
struct RigidJointRow: Sendable {
    var push = SIMD3<Double>.zero
    var armA = SIMD3<Double>.zero
    var armB = SIMD3<Double>.zero
    var turnA = SIMD3<Double>.zero
    var turnB = SIMD3<Double>.zero
}

/// A joint while it is solved.
///
/// Angles and distances are those of the first object against the second: a positive motor speed turns or moves the
/// first object about or along the axis, seen from the second object or the world.
struct RigidJointState: Sendable {
    let settings: PhysicsJoint
    let first: Int
    let second: Int?
    let bond: Double?
    private let frameA: PhysicsPose
    private let frameB: PhysicsPose
    var isBroken = false
    /// Sum of the impulses on the anchor during the step, for the breaking force.
    private(set) var reaction = SIMD3<Double>.zero

    /// Rows that must not move, solved together.
    private var rows = [RigidJointRow](repeating: .init(), count: 6)
    private var errors = [Double](repeating: 0, count: 6)
    private var impulses = [Double](repeating: 0, count: 6)
    /// Lower triangle of the factors of the 6 by 6 matrix, with the inverted pivots on the diagonal.
    private var factors = [Double](repeating: 0, count: 36)
    private var rowCount = 0
    private var linearCount = 0
    /// The free direction that limits and the motor act on.
    private var free = RigidJointRow()
    private var freeMass = 0.0
    private var hasFree = false
    private var lowerImpulse = 0.0
    private var upperImpulse = 0.0
    private var motorImpulse = 0.0
    private var angle = 0.0
    private let startLength: Double
    private let lower: Double?
    private let upper: Double?
    /// Springs: how much the row gives and how far it is pulled back per second.
    private var give = 0.0
    private var pull = 0.0
    private var axisMemory = SIMD3<Double>(1, 0, 0)

    /// Keeps its group awake.
    var isDriving: Bool { (settings.kind == .hinge || settings.kind == .slider) && settings.motorSpeed ?? 0 != 0 && settings.motorStrength > 0 }

    init(_ joint: RigidJoint, states: [PhysicsBodyState]) throws {
        settings = joint.settings
        first = joint.first
        second = joint.second
        bond = joint.bond
        func fail(_ message: String) -> SimulationCacheError { SimulationCacheError("Joint ‘\(joint.settings.name)’: " + message) }
        guard states.indices.contains(joint.first), joint.second.map({ states.indices.contains($0) }) ?? true, joint.first != joint.second else {
            throw fail("Choose two different objects that take part in physics.")
        }
        guard joint.frameA.isFinite, joint.frameB.isFinite else { throw fail("Its position or direction is not valid. Reset it.") }
        let s = joint.settings
        let numbers = [s.lowerLimit ?? 0, s.upperLimit ?? 0, s.motorSpeed ?? 0, s.motorStrength, s.springStiffness, s.springDamping]
        guard numbers.allSatisfy(\.isFinite), s.motorStrength >= 0, s.springStiffness >= 0, s.springDamping >= 0, s.breakForce.map({ $0 >= 0 }) ?? true else {
            throw fail("Check its limits, motor, spring and breaking force.")
        }
        if let low = s.lowerLimit, let high = s.upperLimit, low > high { throw fail("The lower limit is above the upper limit.") }
        frameA = PhysicsPose(position: joint.frameA.position, rotation: RigidMath.normalized(joint.frameA.rotation))
        frameB = PhysicsPose(position: joint.frameB.position, rotation: RigidMath.normalized(joint.frameB.rotation))
        let a = states[joint.first].pose.placing(frameA)
        let b = joint.second.map { states[$0].pose.placing(joint.frameB) } ?? frameB
        startLength = simd_distance(a.position, b.position)
        switch s.kind {
        case .hinge, .slider: (lower, upper) = (s.lowerLimit, s.upperLimit)
        case .ball: (lower, upper) = (nil, s.upperLimit.map { max($0, 0) })
        case .distance:
            // A missing limit keeps the starting length, unless the other limit rules that out.
            let low = max(s.lowerLimit ?? min(startLength, s.upperLimit ?? startLength), 0)
            // Every length is at least zero. As a limit it would stop the ends from passing through each other.
            let high = max(s.upperLimit ?? max(startLength, low), 0)
            (lower, upper) = (low > 1e-9 || high <= 1e-9 ? low : nil, high)
        case .fixed, .spring: (lower, upper) = (nil, nil)
        }
        if s.kind == .hinge { angle = Self.twist(a.rotation, b.rotation) }
    }

    /// Angle of `a` about its X axis, seen from `b`.
    private static func twist(_ a: simd_quatd, _ b: simd_quatd) -> Double {
        let q = (b.inverse * a).vector
        let angle = 2 * atan2(q.x, q.w)
        return angle > .pi ? angle - 2 * .pi : angle <= -.pi ? angle + 2 * .pi : angle
    }

    mutating func begin(isActive: Bool, carried: Double) {
        reaction = .zero
        let share = isActive ? carried : 0
        for index in 0..<6 { impulses[index] *= share }
        lowerImpulse *= share
        upperImpulse *= share
        motorImpulse *= share
    }

    /// Notes what a bond passed on to its second piece while a lump moved as one.
    mutating func pass(_ impulse: SIMD3<Double>) {
        begin(isActive: false, carried: 0)
        reaction = impulse
    }

    func anchor(_ poses: [PhysicsPose]) -> SIMD3<Double> { poses[first].placing(frameA).position }

    private func mover(_ movers: UnsafeMutableBufferPointer<RigidMover>) -> (RigidMover, RigidMover) {
        let world = RigidMover(velocity: .zero, spin: .zero, inverseInertia: simd_double3x3(), inverseMass: 0)
        return (movers[first], second.map { movers[$0] } ?? world)
    }

    private func frames(_ poses: [PhysicsPose]) -> (PhysicsPose, PhysicsPose) {
        (poses[first].placing(frameA), second.map { poses[$0].placing(frameB) } ?? frameB)
    }

    // MARK: Preparing

    mutating func prepare(_ movers: UnsafeMutableBufferPointer<RigidMover>, _ poses: [PhysicsPose], h: Double, softness: RigidSoftness) {
        let (a, b) = frames(poses), (ma, mb) = mover(movers)
        let gap = b.position - a.position
        let armA = a.position - poses[first].position, armB = second.map { b.position - poses[$0].position } ?? .zero
        let axes = simd_double3x3(a.rotation)
        rowCount = 0
        linearCount = 0
        hasFree = false

        func linear(_ d: SIMD3<Double>, reach: SIMD3<Double> = .zero) -> RigidJointRow {
            RigidJointRow(push: d, armA: simd_cross(armA + reach, d), armB: simd_cross(armB, d))
        }
        func add(_ row: RigidJointRow, _ error: Double) {
            var row = row
            row.turnA = ma.inverseInertia * row.armA
            row.turnB = mb.inverseInertia * row.armB
            rows[rowCount] = row
            errors[rowCount] = error
            rowCount += 1
        }
        func addPoint() {
            for k in 0..<3 {
                var d = SIMD3<Double>.zero
                d[k] = 1
                add(linear(d), gap[k])
            }
        }
        func addLock() {
            let error = RigidMath.turn(b.rotation * a.rotation.inverse)
            for k in 0..<3 {
                var d = SIMD3<Double>.zero
                d[k] = 1
                add(RigidJointRow(armA: d, armB: d), error[k])
            }
        }
        func setFree(_ row: RigidJointRow) {
            free = row
            free.turnA = ma.inverseInertia * row.armA
            free.turnB = mb.inverseInertia * row.armB
            let k = (ma.inverseMass + mb.inverseMass) * simd_length_squared(row.push) + simd_dot(row.armA, free.turnA) + simd_dot(row.armB, free.turnB)
            freeMass = k > 0 ? 1 / k : 0
            hasFree = k > 0
        }

        switch settings.kind {
        case .fixed:
            addPoint()
            addLock()
        case .ball:
            addPoint()
            if upper != nil {
                // Turning the first body about this direction opens the angle between the two axes.
                let cross = simd_cross(b.rotation.act([1, 0, 0]), axes[0]), length = simd_length(cross)
                if length > 1e-9 { axisMemory = cross / length } else { axisMemory = RigidMath.basis(axes[0]).0 }
                setFree(RigidJointRow(armA: -axisMemory, armB: -axisMemory))
            }
        case .hinge:
            addPoint()
            let error = simd_cross(axes[0], b.rotation.act([1, 0, 0]))
            for k in 1..<3 { add(RigidJointRow(armA: axes[k], armB: axes[k]), simd_dot(error, axes[k])) }
            setFree(RigidJointRow(armA: -axes[0], armB: -axes[0]))
        case .slider:
            for k in 1..<3 { add(linear(axes[k], reach: gap), simd_dot(gap, axes[k])) }
            addLock()
            setFree(linear(-axes[0], reach: gap))
        case .distance, .spring:
            let length = simd_length(gap)
            if length > 1e-9 { axisMemory = gap / length }
            if settings.kind == .spring {
                if startLength > 1e-6 { add(linear(axisMemory), length - startLength) } else { addPoint() }
            } else if let lower, let upper, lower == upper {
                if upper > 1e-9 { add(linear(axisMemory), length - upper) } else { addPoint() }
            } else {
                setFree(linear(axisMemory))
            }
        }
        linearCount = rows[0..<rowCount].count { $0.push != .zero }

        if settings.kind == .spring {
            let stiffness = settings.springStiffness, damping = settings.springDamping
            let total = h * (damping + h * stiffness)
            guard total > 0 else { rowCount = 0; linearCount = 0; return }
            give = 1 / total
            pull = h * stiffness / total
        }
        factorize(ma, mb)
        // An error of a whole metre must not turn into a shot.
        let k = settings.kind == .spring ? pull : softness.rate
        var linearSize = 0.0, angularSize = 0.0
        for index in 0..<rowCount {
            errors[index] *= k
            if index < linearCount { linearSize += errors[index] * errors[index] } else { angularSize += errors[index] * errors[index] }
        }
        guard settings.kind != .spring else { return }
        for index in 0..<rowCount {
            let size = (index < linearCount ? linearSize : angularSize).squareRoot(), most = index < linearCount ? 10.0 : 20.0
            if size > most { errors[index] *= most / size }
        }
    }

    private mutating func factorize(_ ma: RigidMover, _ mb: RigidMover) {
        let mass = ma.inverseMass + mb.inverseMass
        for i in 0..<rowCount {
            for j in 0...i {
                var value = mass * simd_dot(rows[i].push, rows[j].push) + simd_dot(rows[i].armA, rows[j].turnA) + simd_dot(rows[i].armB, rows[j].turnB)
                if i == j { value += (settings.kind == .spring ? give : 0) + 1e-12 * value }
                for k in 0..<j { value -= factors[i * 6 + k] * factors[j * 6 + k] }
                if i == j {
                    factors[i * 6 + i] = value > 0 ? 1 / value.squareRoot() : 0
                } else {
                    factors[i * 6 + j] = value * factors[j * 6 + j]
                }
            }
        }
    }

    // MARK: Solving

    @inline(__always)
    private func apply(_ row: RigidJointRow, _ impulse: Double, _ a: inout RigidMover, _ b: inout RigidMover) {
        a.velocity -= row.push * (impulse * a.inverseMass)
        a.spin -= row.turnA * impulse
        b.velocity += row.push * (impulse * b.inverseMass)
        b.spin += row.turnB * impulse
    }

    @inline(__always)
    private func speed(_ row: RigidJointRow, _ a: RigidMover, _ b: RigidMover) -> Double {
        simd_dot(row.push, b.velocity - a.velocity) + simd_dot(row.armB, b.spin) - simd_dot(row.armA, a.spin)
    }

    private func store(_ a: RigidMover, _ b: RigidMover, _ movers: UnsafeMutableBufferPointer<RigidMover>) {
        if a.inverseMass > 0 {
            movers[first].velocity = a.velocity
            movers[first].spin = a.spin
        }
        if let second, b.inverseMass > 0 {
            movers[second].velocity = b.velocity
            movers[second].spin = b.spin
        }
    }

    func warmStart(_ movers: UnsafeMutableBufferPointer<RigidMover>) {
        var (a, b) = mover(movers)
        for index in 0..<rowCount { apply(rows[index], impulses[index], &a, &b) }
        if hasFree { apply(free, lowerImpulse - upperImpulse + motorImpulse, &a, &b) }
        store(a, b, movers)
    }

    /// Where the free direction stands: an angle, or a distance.
    private mutating func position(_ poses: [PhysicsPose]) -> Double {
        let (a, b) = frames(poses)
        switch settings.kind {
        case .hinge:
            // Counted on from the last angle, so that a limit near half a turn does not flip over.
            let raw = Self.twist(a.rotation, b.rotation)
            angle = raw + 2 * .pi * ((angle - raw) / (2 * .pi)).rounded()
            return angle
        case .slider: return simd_dot(a.position - b.position, a.rotation.act([1, 0, 0]))
        case .ball:
            let x = a.rotation.act([1, 0, 0]), y = b.rotation.act([1, 0, 0])
            return atan2(simd_length(simd_cross(x, y)), simd_dot(x, y))
        case .distance: return simd_distance(a.position, b.position)
        case .fixed, .spring: return 0
        }
    }

    mutating func solve(_ movers: UnsafeMutableBufferPointer<RigidMover>, _ poses: [PhysicsPose], h: Double, softness: RigidSoftness, isRelaxing: Bool) {
        var (a, b) = mover(movers)
        if hasFree {
            if let target = settings.motorSpeed, settings.kind == .hinge || settings.kind == .slider {
                let most = settings.motorStrength * h
                let next = simd_clamp(motorImpulse - freeMass * (speed(free, a, b) - target), -most, most)
                apply(free, next - motorImpulse, &a, &b)
                motorImpulse = next
            }
            if lower != nil || upper != nil {
                let place = position(poses)
                if let lower {
                    let next = limited(lowerImpulse, room: place - lower, speed: speed(free, a, b), h: h, softness, isRelaxing)
                    apply(free, next - lowerImpulse, &a, &b)
                    lowerImpulse = next
                }
                if let upper {
                    let next = limited(upperImpulse, room: upper - place, speed: -speed(free, a, b), h: h, softness, isRelaxing)
                    apply(free, upperImpulse - next, &a, &b)
                    upperImpulse = next
                }
            }
        }
        if rowCount > 0 {
            let isSpring = settings.kind == .spring
            let useBias = isSpring || !isRelaxing
            let mass = isSpring || isRelaxing ? 1 : softness.mass
            var change = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
            withUnsafeMutableBytes(of: &change) { bytes in
                let x = bytes.bindMemory(to: Double.self)
                for i in 0..<rowCount {
                    var value = speed(rows[i], a, b) + (useBias ? errors[i] : 0) + (isSpring ? give * impulses[i] : 0)
                    for k in 0..<i { value -= factors[i * 6 + k] * x[k] }
                    x[i] = value * factors[i * 6 + i]
                }
                for i in stride(from: rowCount - 1, through: 0, by: -1) {
                    var value = x[i]
                    for k in i + 1..<max(rowCount, i + 1) { value -= factors[k * 6 + i] * x[k] }
                    x[i] = value * factors[i * 6 + i]
                }
                for i in 0..<rowCount {
                    let delta = -mass * x[i] - (isSpring || isRelaxing ? 0 : softness.impulse * impulses[i])
                    impulses[i] += delta
                    apply(rows[i], delta, &a, &b)
                }
            }
        }
        store(a, b, movers)
    }

    private func limited(_ impulse: Double, room: Double, speed: Double, h: Double, _ softness: RigidSoftness, _ isRelaxing: Bool) -> Double {
        var bias = 0.0, mass = 1.0, giving = 0.0
        if room > 0 {
            bias = room / h
        } else if !isRelaxing {
            bias = max(softness.rate * room, -10)
            mass = softness.mass
            giving = softness.impulse
        }
        return max(impulse - freeMass * mass * (speed + bias) - giving * impulse, 0)
    }

    /// What counts toward the breaking force. Broken pieces are far stronger against pressure than against a pull, so
    /// only a tenth of what presses two of them together counts. Else a tall object would crumble under its own weight.
    func load(_ states: [PhysicsBodyState]) -> Double {
        guard bond != nil, let second else { return simd_length(reaction) }
        let between = states[second].pose.position - states[first].pose.position, distance = simd_length(between)
        guard distance > 1e-12 else { return simd_length(reaction) }
        // As in stone: faces that are pressed together hold against sliding, and crushing takes ten times what tearing does.
        let along = between / distance, push = simd_dot(reaction, along), slide = simd_length(reaction - along * push)
        guard push > 0 else { return simd_length(reaction) }
        return simd_length(SIMD2(max(slide - 0.8 * push, 0), 0.1 * push))
    }

    /// Adds the force on the anchor. The passes leave the impulse of one small step.
    mutating func endSmallStep() {
        for index in 0..<linearCount { reaction += rows[index].push * impulses[index] }
        if hasFree { reaction += free.push * (lowerImpulse - upperImpulse + motorImpulse) }
    }
}
