import Foundation
import PolyCore
import simd

/// A solid as cloth sees it during one step.
struct ClothObstacle: Sendable {
    var collider: any PhysicsCollider
    var start: PhysicsPose
    var end: PhysicsPose
    var friction: Double
    var groups: UInt32
}

/// A cloth or soft body.
///
/// Extended position based dynamics with many small steps and one pass over the constraints in each. Obstacles and the
/// cloth itself are looked for every two milliseconds and stand in as moving planes in between.
struct ClothBody: Sendable {
    private let topology: ClothTopology
    private let settings: ObjectPhysics
    private let isSoft: Bool
    private let iterations: Int
    private(set) var positions: [SIMD3<Double>]
    private var velocities: [SIMD3<Double>]
    /// Contacts of the last interval, to recognise places that keep touching.
    private var contacts = [ClothContact]()
    private var contactStarts = [Int32]()
    private var selfContacts = [ClothSelfContact]()
    /// Points near triangles, and for how many more seconds they are complete.
    private var pairs = [ClothPair]()
    private var pairTime = 0.0
    /// Where the cloth went through itself when last looked, and the points around. Empty when there is nothing.
    private var crossings = [ClothCrossing]()
    private var tangled = [Bool]()
    private var crossingTime = 0.0
    /// Share of the starting volume that a soft body fills at the moment. It grows to the setting over the first moments.
    private var fill = 1.0
    private var hasStarted = false
    /// How far each piece of a soft body has turned.
    private var turns: [simd_quatd]
    /// Scratch shared by two disjoint passes, air impulses and volume gradients.
    private var scratch: [SIMD3<Double>]

    /// Longest inner step, whatever quality is chosen, so that fabric does not turn to rubber at low settings.
    private static let longestStep = 0.0013
    private static let maximumInnerSteps = 512
    /// Seconds between looking for contacts.
    private static let interval = 0.002
    /// Seconds between looking for points near triangles.
    private static let pairLife = 0.01
    private static let maximumSpeed = 1000.0

    init(name: String, positions: [SIMD3<Double>], faces: [[Int]], isSoft: Bool, settings: ObjectPhysics, pinned: [Int], iterations: Int) throws {
        topology = try ClothTopology(name: name, positions: positions, faces: faces, isSoft: isSoft, settings: settings, pinned: pinned)
        self.settings = settings
        self.isSoft = isSoft
        self.iterations = min(max(iterations, 1), 64)
        self.positions = positions
        turns = .init(repeating: simd_quatd(ix: 0, iy: 0, iz: 0, r: 1), count: isSoft ? topology.pieces.count : 0)
        scratch = .init(repeating: .zero, count: isSoft || settings.fabric.airDrag > 0 ? positions.count : 0)
        let mass = topology.mass.reduce(0, +)
        let center = zip(positions, topology.mass).reduce(SIMD3<Double>.zero) { $0 + $1.0 * $1.1 } / mass
        velocities = positions.map { settings.velocity + simd_cross(settings.angularVelocity, $0 - center) }
        for i in pinned { velocities[i] = .zero }
    }

    /// Volume of all closed pieces, for soft bodies.
    var volume: Double {
        topology.pieces.reduce(0) { $0 + abs(ClothMath.volume($1.triangles, topology.triangles, positions, around: $1.restCenter)) / 6 }
    }

    /// What force fields do at a place: how fast the air moves, and an acceleration.
    typealias Forces = (SIMD3<Double>) -> (air: SIMD3<Double>, push: SIMD3<Double>)

    /// `pinTargets` are the world positions of the pinned points at the end of the step.
    mutating func step(_ dt: Double, obstacles: [ClothObstacle], pinTargets: [SIMD3<Double>], gravity: SIMD3<Double>, wind: SIMD3<Double>,
                       forces: Forces? = nil) throws {
        func fail(_ message: String) -> SimulationCacheError { .init("‘\(topology.name)’: " + message) }
        guard dt.isFinite, dt >= 0, gravity.isUsable, wind.isUsable else { throw fail("Check the gravity, wind and time scale.") }
        guard pinTargets.count == topology.pinned.count, pinTargets.allSatisfy(\.isUsable) else {
            throw fail("The pinned points have no valid place to go. Check the object that holds them.")
        }
        try Task.checkCancellation()
        guard dt > 0 else { return }

        let steps = min(max(iterations, Int(min(dt / Self.longestStep, 1e6).rounded(.up))), Self.maximumInnerSteps)
        let h = dt / Double(steps)
        let perInterval = min(steps, max(1, Int(Self.interval / h)))
        let solids = obstacles.enumerated().filter { $0.element.groups & settings.collisionGroups != 0 }
        let pinStarts = topology.pinned.map { positions[$0] }

        // The buffers are moved out for the time of the step, so that they can be shared without copies.
        var x = positions, v = velocities, before = positions
        positions = []
        velocities = []
        defer { positions = x; velocities = v }

        var done = 0
        while done < steps {
            try Task.checkCancellation()
            let count = min(perInterval, steps - done)
            let time = h * Double(count)
            x.withUnsafeMutableBufferPointer { x in v.withUnsafeMutableBufferPointer { v in
                resist(x.baseAddress!, v.baseAddress!, time, wind, forces)
                if let forces {
                    for i in 0..<topology.rest.count where topology.weight[i] > 0 { v[i] += forces(x[i]).push * time }
                }
            } }
            if settings.fabric.selfCollision, topology.triangles.count > 1 {
                if pairTime < time * 0.999 {
                    pairs = try collectPairs(&x, &v)
                    pairTime = max(Self.pairLife, time)
                }
                pairTime -= time
                if crossingTime < time * 0.999 {
                    findCrossings(&x)
                    crossingTime = crossings.isEmpty ? 0.05 : 0.005
                }
                crossingTime -= time
            }
            let targets = Self.targets(solids, from: Double(done) / Double(steps), to: Double(done + count) / Double(steps), x,
                                       solids.isEmpty ? 0 : settings.fabric.thickness + 2 * Self.fastest(v) * time)
            try findContacts(&x, &v, targets, pairs, time, isThorough: done == 0)
            var origin = targets.isEmpty ? [] : x

            try x.withUnsafeMutableBufferPointer { x in try v.withUnsafeMutableBufferPointer { v in try before.withUnsafeMutableBufferPointer { before in
                for k in 0..<count {
                    try Task.checkCancellation()
                    let part = Double(done + k + 1) / Double(steps)
                    advance(x.baseAddress!, before.baseAddress!, v.baseAddress!, h, gravity)
                    for (q, i) in topology.pinned.enumerated() { x[i] = pinStarts[q] + (pinTargets[q] - pinStarts[q]) * part }
                    solve(x.baseAddress!, before.baseAddress!, v.baseAddress!, h, isForward: (done + k) % 2 == 0,
                          gravity: gravity, share: Double(k + 1) / Double(count), count: count)
                }
            } } }
            if !targets.isEmpty { catchEscapes(&origin, &x, &v, targets, time) }
            calm(x, &v, time)
            done += count
            guard x.allSatisfy(\.isUsable) else { throw fail("The cloth became unstable. Raise the physics steps, or slow down what moves it.") }
        }
        hasStarted = true
    }

    // MARK: Forces

    private static func fastest(_ v: [SIMD3<Double>]) -> Double { v.reduce(0) { max($0, simd_length_squared($1)) }.squareRoot() }

    private func relativeSpeed(_ v: [SIMD3<Double>]) -> Double {
        let mean = v.reduce(.zero, +) / Double(v.count)
        return v.reduce(0) { max($0, simd_distance_squared($1, mean)) }.squareRoot()
    }

    /// Air pushes on each triangle along its normal and drags a little along it.
    private mutating func resist(_ x: UnsafeMutablePointer<SIMD3<Double>>, _ v: UnsafeMutablePointer<SIMD3<Double>>, _ time: Double, _ wind: SIMD3<Double>,
                        _ forces: Forces?) {
        // A closed body has a front and a back that both catch the air.
        let strength = 1.2 * settings.fabric.airDrag * time / topology.density * (isSoft ? 0.5 : 1)
        guard strength > 0 else { return }
        // Evaluate the whole pressure field at the start of the interval.
        // Updating velocities in place makes later faces see a different wind.
        for i in scratch.indices { scratch[i] = .zero }
        for (t, tri) in topology.triangles.enumerated() {
            let i = Int(tri.x), j = Int(tri.y), k = Int(tri.z)
            var air = wind - (v[i] + v[j] + v[k]) / 3
            if let forces { air += forces((x[i] + x[j] + x[k]) / 3).air }
            let speed = simd_length(air)
            let cross = simd_cross(x[j] - x[i], x[k] - x[i]), size = simd_length(cross)
            guard speed > 1e-9, size > 1e-30 else { continue }
            let normal = cross / size
            let across = normal * simd_dot(air, normal)
            let force = strength * speed
            // Never more than bringing the triangle to the speed of the air, however light it is.
            let change = across * (force / (1 + force)) + (air - across) * (0.03 * force / (1 + 0.03 * force))
            // Quad mass is distributed before triangulation. Distribute each
            // half's load the same way to avoid twisting along a diagonal.
            let fourth = Int(topology.airFourth[t])
            let impulse = change * (topology.triangleAreas[t] / (fourth < 0 ? 3 : 4))
            scratch[i] += impulse
            scratch[j] += impulse
            scratch[k] += impulse
            if fourth >= 0 { scratch[fourth] += impulse }
        }
        for i in scratch.indices where topology.weight[i] > 0 {
            v[i] += scratch[i] * topology.weight[i]
        }
    }

    private func advance(_ x: UnsafeMutablePointer<SIMD3<Double>>, _ before: UnsafeMutablePointer<SIMD3<Double>>, _ v: UnsafeMutablePointer<SIMD3<Double>>,
                         _ h: Double, _ gravity: SIMD3<Double>) {
        for i in 0..<topology.rest.count {
            before[i] = x[i]
            guard topology.weight[i] > 0 else { continue }
            v[i] += gravity * h
            x[i] += v[i] * h
        }
    }

    /// Takes away motion inside each piece and, as slowly as air would, motion of the whole.
    private func calm(_ x: [SIMD3<Double>], _ v: inout [SIMD3<Double>], _ time: Double) {
        let loss = -log(1 - min(settings.fabric.damping, 0.9999))
        let outer = pow(1 - min(settings.linearDamping, 0.9999), time)
        for piece in topology.pieces {
            // A filling wobbles a few times and settles. The faster it swings, the faster it loses the motion.
            let wobble = piece.volume == 0 ? 0 : 2 * (0.04 + 0.4 * settings.fabric.damping) * max(12, piece.shapeStrength.squareRoot())
            let inner = 1 - exp(-(loss + wobble) * time)
            if inner > 0, piece.points.count > 1 {
                var center = SIMD3<Double>.zero, mean = SIMD3<Double>.zero
                for q in piece.points { let i = Int(q); center += x[i] * topology.mass[i]; mean += v[i] * topology.mass[i] }
                center /= piece.mass
                mean /= piece.mass
                var spin = SIMD3<Double>.zero, inertia = simd_double3x3(0)
                for q in piece.points {
                    let i = Int(q), r = x[i] - center, m = topology.mass[i]
                    spin += simd_cross(r, v[i]) * m
                    let square = simd_length_squared(r)
                    inertia.columns.0 += (SIMD3(square, 0, 0) - r * r.x) * m
                    inertia.columns.1 += (SIMD3(0, square, 0) - r * r.y) * m
                    inertia.columns.2 += (SIMD3(0, 0, square) - r * r.z) * m
                }
                let trace = inertia.columns.0.x + inertia.columns.1.y + inertia.columns.2.z
                var turn = SIMD3<Double>.zero
                if trace > 1e-30 {
                    let floor = trace * 1e-6
                    inertia.columns.0.x += floor; inertia.columns.1.y += floor; inertia.columns.2.z += floor
                    turn = inertia.inverse * spin
                }
                for q in piece.points {
                    let i = Int(q)
                    v[i] += (mean + simd_cross(turn, x[i] - center) - v[i]) * inner
                }
            }
            if outer < 1 { for q in piece.points { v[Int(q)] *= outer } }
        }
    }

    // MARK: Constraints

    private mutating func solve(_ x: UnsafeMutablePointer<SIMD3<Double>>, _ before: UnsafeMutablePointer<SIMD3<Double>>, _ v: UnsafeMutablePointer<SIMD3<Double>>,
                                _ h: Double, isForward: Bool, gravity: SIMD3<Double>, share: Double, count: Int) {
        let perSquare = 1 / (h * h)
        topology.weight.withUnsafeBufferPointer { w in
            bend(x, w.baseAddress!, perSquare, isForward)
            if isSoft { keepShape(x, w.baseAddress!, h) }
            stretch(x, w.baseAddress!, perSquare, isForward)
            for tether in topology.tethers {
                let i = Int(tether.point), pin = x[Int(tether.pin)]
                let away = x[i] - pin, distance = simd_length(away)
                let longest = tether.length * (1.005 + 2 * simd_length(gravity) * tether.length / topology.stretchStrength)
                if distance > longest, distance > 0 { x[i] = pin + away * (longest / distance) }
            }
        }
        separate(x, before)
        collide(x, before, v, h, share, count)
        let limit = Self.maximumSpeed
        for i in 0..<topology.rest.count {
            v[i] = (x[i] - before[i]) / h
            let speed = simd_length_squared(v[i])
            if speed > limit * limit { v[i] *= limit / speed.squareRoot() }
        }
        settle(v, h, count)
    }

    private func stretch(_ x: UnsafeMutablePointer<SIMD3<Double>>, _ w: UnsafePointer<Double>, _ perSquare: Double, _ isForward: Bool) {
        topology.links.withUnsafeBufferPointer { links in
            let n = links.count
            for q in 0..<n {
                let link = links[isForward ? q : n - 1 - q]
                let a = Int(link.a), b = Int(link.b)
                let weight = w[a] + w[b]
                guard weight > 0 else { continue }
                let away = x[b] - x[a], length = simd_length(away)
                guard length > 1e-12 else { continue }
                let push = away * ((length - link.rest) / (length * (weight + link.compliance * perSquare)))
                x[a] += push * w[a]
                x[b] -= push * w[b]
            }
        }
    }

    private func bend(_ x: UnsafeMutablePointer<SIMD3<Double>>, _ w: UnsafePointer<Double>, _ perSquare: Double, _ isForward: Bool) {
        topology.hinges.withUnsafeBufferPointer { hinges in
            let count = hinges.count
            for q in 0..<count {
                let hinge = hinges[isForward ? q : count - 1 - q]
                let a = Int(hinge.a), b = Int(hinge.b), c = Int(hinge.c), d = Int(hinge.d)
                let edge = x[b] - x[a], ac = x[c] - x[a], ad = x[d] - x[a]
                let n = simd_cross(edge, ac), m = simd_cross(ad, edge)
                let square = simd_length_squared(edge), nn = simd_length_squared(n), mm = simd_length_squared(m)
                guard min(nn, mm) > 1e-8 * square * square, square > 1e-24 else { continue }
                let length = square.squareRoot()
                var angle = ClothMath.arc(simd_dot(simd_cross(n, m), edge) / length, simd_dot(n, m)) - hinge.rest
                if angle > .pi { angle -= 2 * .pi } else if angle < -.pi { angle += 2 * .pi }
                // How the angle changes with each point. Lifting c or d along the normals closes it.
                let gc = n * (-length / nn), gd = m * (-length / mm)
                let alongC = simd_dot(ac, edge) / square, alongD = simd_dot(ad, edge) / square
                let ga = -(gc * (1 - alongC) + gd * (1 - alongD)), gb = -(gc * alongC + gd * alongD)
                let sum = w[a] * simd_length_squared(ga) + w[b] * simd_length_squared(gb)
                    + w[c] * simd_length_squared(gc) + w[d] * simd_length_squared(gd)
                guard sum > 0 else { continue }
                let lambda = -angle / (sum + hinge.compliance * perSquare)
                x[a] += ga * (lambda * w[a])
                x[b] += gb * (lambda * w[b])
                x[c] += gc * (lambda * w[c])
                x[d] += gd * (lambda * w[d])
            }
        }
    }

    /// Volume and the pull toward the resting shape of soft bodies.
    private mutating func keepShape(_ x: UnsafeMutablePointer<SIMD3<Double>>, _ w: UnsafePointer<Double>, _ h: Double) {
        let goal = settings.fabric.volume
        fill += (goal - fill) * (1 - exp(-h / 0.15))
        let grow = cbrt(fill)
        for (index, piece) in topology.pieces.enumerated() where piece.volume != 0 {
            var center = SIMD3<Double>.zero
            for q in piece.points { center += x[Int(q)] * topology.mass[Int(q)] }
            center /= piece.mass
            if piece.shapeStrength > 0 {
                var now = simd_double3x3(0)
                for q in piece.points {
                    let i = Int(q), r = topology.rest[i] - piece.restCenter, p = (x[i] - center) * topology.mass[i]
                    now.columns.0 += p * r.x; now.columns.1 += p * r.y; now.columns.2 += p * r.z
                }
                turns[index] = Self.align(turns[index], to: now)
                let rotation = simd_double3x3(turns[index])
                let pull = piece.shapeStrength * h * h
                let share = pull / (1 + pull)
                for q in piece.points {
                    let i = Int(q)
                    guard w[i] > 0 else { continue }
                    x[i] += (center + rotation * ((topology.rest[i] - piece.restCenter) * grow) - x[i]) * share
                }
            }
            for q in piece.points { scratch[Int(q)] = .zero }
            var volume = 0.0
            for t in piece.triangles {
                let tri = topology.triangles[Int(t)], i = Int(tri.x), j = Int(tri.y), k = Int(tri.z)
                let a = x[i] - center, b = x[j] - center, c = x[k] - center
                let bc = simd_cross(b, c)
                volume += simd_dot(a, bc)
                scratch[i] += bc
                scratch[j] += simd_cross(c, a)
                scratch[k] += simd_cross(a, b)
            }
            var sum = 0.0
            for q in piece.points { sum += w[Int(q)] * simd_length_squared(scratch[Int(q)]) }
            guard sum > 1e-30 else { continue }
            let lambda = (piece.volume * fill - volume) / sum
            for q in piece.points { x[Int(q)] += scratch[Int(q)] * (lambda * w[Int(q)]) }
        }
    }

    /// Turns `q` to the rotation in `m`, which maps resting to present offsets (Müller and others, 2016).
    private static func align(_ q: simd_quatd, to m: simd_double3x3) -> simd_quatd {
        let size = simd_length(m.columns.0) + simd_length(m.columns.1) + simd_length(m.columns.2)
        guard size > 1e-30 else { return q }
        var q = q
        for _ in 0..<12 {
            let r = simd_double3x3(q)
            let turn = simd_cross(r.columns.0, m.columns.0) + simd_cross(r.columns.1, m.columns.1) + simd_cross(r.columns.2, m.columns.2)
            let match = simd_dot(r.columns.0, m.columns.0) + simd_dot(r.columns.1, m.columns.1) + simd_dot(r.columns.2, m.columns.2)
            let step = turn / (abs(match) + 1e-9 * size), angle = simd_length(step)
            if angle < 1e-10 { break }
            q = (simd_quatd(angle: angle, axis: step / angle) * q).normalized
        }
        return q
    }

    // MARK: Contacts

    private static func targets(_ solids: [(offset: Int, element: ClothObstacle)], from: Double, to: Double, _ x: [SIMD3<Double>],
                                _ reach: Double) -> [ClothTarget] {
        guard !solids.isEmpty else { return [] }
        var bounds = PhysicsBounds(lower: x[0], upper: x[0])
        for p in x { bounds.lower = simd_min(bounds.lower, p); bounds.upper = simd_max(bounds.upper, p) }
        bounds = bounds.expanded(by: reach)
        var result = [ClothTarget]()
        for (index, solid) in solids {
            let isMoving = solid.start != solid.end
            func pose(_ s: Double) -> PhysicsPose {
                if !isMoving || s <= 0 { return solid.start }
                if s >= 1 { return solid.end }
                return .init(position: solid.start.position + (solid.end.position - solid.start.position) * s,
                             rotation: simd_slerp(solid.start.rotation, solid.end.rotation, s))
            }
            let first = pose(from), last = pose(to)
            var travel = 0.0
            var box = solid.collider.bounds(first)
            if isMoving {
                let turned = 2 * acos(min(1, abs(simd_dot(first.rotation, last.rotation))))
                // An endless floor moves without turning.
                let around = turned > 1e-7 ? turned * simd_distance(box.lower, box.upper) : 0
                travel = turned < 0.5 ? (simd_distance(first.position, last.position) + around) / (1 - turned) : .infinity
                // Corners bulge out between the two poses.
                box = box.union(solid.collider.bounds(last)).expanded(by: around * min(turned, 4) / 4)
            }
            guard box.overlaps(bounds) else { continue }
            result.append(.init(index: Int32(index), collider: solid.collider, from: first, to: last, box: box,
                                friction: solid.friction, isMoving: isMoving, travel: travel))
        }
        return result.sorted { $0.box.lower.x != $1.box.lower.x ? $0.box.lower.x < $1.box.lower.x : $0.index < $1.index }
    }

    private func collectPairs(_ x: inout [SIMD3<Double>], _ v: inout [SIMD3<Double>]) throws -> [ClothPair] {
        let query = ClothSelfQuery(topology: topology, thickness: settings.fabric.thickness)
        let farthest = min(2 * relativeSpeed(v) * Self.pairLife, max(topology.spacing, settings.fabric.thickness))
        var pairs = x.withUnsafeMutableBufferPointer { x in v.withUnsafeMutableBufferPointer { v in
            query.pairs(.init(x.baseAddress!), .init(v.baseAddress!), time: Self.pairLife, farthest: farthest)
        } }
        guard pairs.count <= ClothSelfQuery.maximumPairs else {
            throw SimulationCacheError("‘\(topology.name)’: Too many points lie closer together than the thickness. Lower the thickness or turn self-collision off.")
        }
        // Triangles are in order already. Points inside each follow the hash.
        var k = 0
        while k < pairs.count {
            var end = k + 1
            while end < pairs.count, pairs[end].triangle == pairs[k].triangle { end += 1 }
            if end - k > 1 { pairs[k..<end].sort { $0.point < $1.point } }
            k = end
        }
        return pairs
    }

    /// Self-collision would hold a tangle in place. Around crossings it lets go until they are gone.
    private mutating func findCrossings(_ x: inout [SIMD3<Double>]) {
        let query = ClothSelfQuery(topology: topology, thickness: settings.fabric.thickness)
        crossings = x.withUnsafeMutableBufferPointer { query.crossings(.init($0.baseAddress!), edges: topology.edges) }
        tangled = []
        guard !crossings.isEmpty else { return }
        tangled = .init(repeating: false, count: topology.rest.count)
        for crossing in crossings {
            let link = topology.links[Int(crossing.link)], tri = topology.triangles[Int(crossing.triangle)]
            for i in [link.a, link.b, tri.x, tri.y, tri.z] { tangled[Int(i)] = true }
        }
    }

    private mutating func findContacts(_ x: inout [SIMD3<Double>], _ v: inout [SIMD3<Double>], _ targets: [ClothTarget], _ pairs: [ClothPair],
                                       _ time: Double, isThorough: Bool) throws {
        let topology = topology, old = contacts, oldSelf = selfContacts, tangled = tangled
        let count = topology.rest.count, elements = count + topology.triangles.count
        var searchDepth = 0.0
        if !hasStarted {
            var bounds = PhysicsBounds(lower: x[0], upper: x[0])
            for p in x { bounds.lower = simd_min(bounds.lower, p); bounds.upper = simd_max(bounds.upper, p) }
            searchDepth = max(simd_distance(bounds.lower, bounds.upper), settings.fabric.thickness)
        }
        let query = ClothQuery(topology: topology, thickness: settings.fabric.thickness, friction: settings.friction, time: time, targets: targets,
                               old: old, oldStarts: contactStarts, searchDepth: searchDepth, isThorough: isThorough)
        let selfQuery = ClothSelfQuery(topology: topology, thickness: settings.fabric.thickness)
        (contacts, selfContacts) = x.withUnsafeMutableBufferPointer { x in v.withUnsafeMutableBufferPointer { v in
            let x = ClothShared(x.baseAddress!), v = ClothShared(v.baseAddress!)
            var found = [ClothContact]()
            if !targets.isEmpty {
                found = ClothParallel.collect(count, grain: 256) { query.points($0, x, v, &$1) }
                found += ClothParallel.collect(topology.triangles.count, grain: 256) { query.triangles($0, x, v, &$1) }
            }
            return (found, selfQuery.contacts(pairs, oldSelf, tangled: tangled, x, v, time: time))
        } }
        guard !contacts.isEmpty else { contactStarts = []; return }
        var starts = [Int32](repeating: 0, count: elements + 1)
        for contact in contacts { starts[Int(contact.element) + 1] += 1 }
        for e in 0..<elements { starts[e + 1] += starts[e] }
        contactStarts = starts
    }

    private mutating func separate(_ x: UnsafeMutablePointer<SIMD3<Double>>, _ before: UnsafeMutablePointer<SIMD3<Double>>) {
        let topology = topology, friction = settings.friction
        selfContacts.withUnsafeMutableBufferPointer { contacts in topology.weight.withUnsafeBufferPointer { w in
            for q in contacts.indices {
                let contact = contacts[q]
                let tri = topology.triangles[Int(contact.triangle)], s = contact.shares
                let p = Int(contact.point), i = Int(tri.x), j = Int(tri.y), k = Int(tri.z)
                let along = x[p] - (x[i] * s.x + x[j] * s.y + x[k] * s.z)
                let missing = contact.gap - simd_dot(along, contact.normal)
                contacts[q].isPushing = missing > 0
                guard missing > 0 else { continue }
                let sum = w[p] + s.x * s.x * w[i] + s.y * s.y * w[j] + s.z * s.z * w[k]
                guard sum > 0 else { continue }
                let slide = along - (before[p] - (before[i] * s.x + before[j] * s.y + before[k] * s.z))
                let side = slide - contact.normal * simd_dot(slide, contact.normal)
                let length = simd_length(side)
                let ease = min(missing, contact.ease)
                let hold = length > 0 ? min(1, friction * (missing - ease) / length) : 0
                let push = (contact.normal * missing - side * hold) / sum
                if ease > 0 {
                    contacts[q].ease -= ease
                    let shift = contact.normal * (ease / sum)
                    before[p] += shift * w[p]
                    before[i] -= shift * (w[i] * s.x)
                    before[j] -= shift * (w[j] * s.y)
                    before[k] -= shift * (w[k] * s.z)
                }
                x[p] += push * w[p]
                x[i] -= push * (w[i] * s.x)
                x[j] -= push * (w[j] * s.y)
                x[k] -= push * (w[k] * s.z)
            }
        } }
    }

    /// Obstacles come last, so that nothing ends a step inside one.
    private mutating func collide(_ x: UnsafeMutablePointer<SIMD3<Double>>, _ before: UnsafeMutablePointer<SIMD3<Double>>, _ v: UnsafeMutablePointer<SIMD3<Double>>,
                                  _ h: Double, _ share: Double, _ count: Int) {
        let topology = topology, bounce = settings.bounce
        let rounds = topology.spacing > 10 * settings.fabric.thickness ? 6 : 1
        contacts.withUnsafeMutableBufferPointer { contacts in topology.weight.withUnsafeBufferPointer { w in
            // Triangles first, so that points have the last word. Large ones lie on several places and need more rounds.
            for round in 1...rounds { for q in contacts.indices.reversed() {
                if round < rounds, contacts[q].shares.x == 1 { break }
                let contact = contacts[q], s = contact.shares
                let i = Int(contact.corners.x), j = Int(contact.corners.y), k = Int(contact.corners.z)
                let isPoint = s.x == 1
                let place = isPoint ? x[i] : x[i] * s.x + x[j] * s.y + x[k] * s.z
                let normal = contact.normalFrom + (contact.normalTo - contact.normalFrom) * share
                let plane = contact.from + (contact.to - contact.from) * share, move = (contact.to - contact.from) / Double(count)
                let missing = contact.gap - simd_dot(place - plane, normal)
                if isPoint {
                    // Also bounces when a triangle has already kept the point from arriving.
                    let speed = simd_dot(v[i] - move / h, normal)
                    let isArriving = speed < -0.5 && simd_dot(before[i] + v[i] * h - plane, normal) < contact.gap
                    contacts[q].leaving = isArriving ? -speed * bounce : 0
                    contacts[q].isPushing = isArriving
                }
                guard missing > 0 else { continue }
                contacts[q].isPushing = true
                let sum = isPoint ? w[i] : s.x * s.x * w[i] + s.y * s.y * w[j] + s.z * s.z * w[k]
                guard sum > 0 else { continue }
                let old = isPoint ? before[i] : before[i] * s.x + before[j] * s.y + before[k] * s.z
                let slide = place - old - move
                let side = slide - normal * simd_dot(slide, normal)
                let length = simd_length(side)
                let ease = min(missing, contact.ease)
                let hold = length > 0 ? min(1, contact.friction * (missing - ease) / length) : 0
                let push = (normal * missing - side * hold) / sum
                if ease > 0 {
                    contacts[q].ease -= ease
                    let shift = normal * (ease / sum)
                    before[i] += shift * (w[i] * s.x)
                    if !isPoint {
                        before[j] += shift * (w[j] * s.y)
                        before[k] += shift * (w[k] * s.z)
                    }
                }
                x[i] += push * (w[i] * s.x)
                if !isPoint {
                    x[j] += push * (w[j] * s.y)
                    x[k] += push * (w[k] * s.z)
                }
            } }
        } }
    }

    /// Being pushed out of something must not throw the cloth off it.
    private mutating func settle(_ v: UnsafeMutablePointer<SIMD3<Double>>, _ h: Double, _ count: Int) {
        let w = topology.weight
        for q in contacts.indices.reversed() where contacts[q].isPushing {
            contacts[q].isPushing = false
            let contact = contacts[q], s = contact.shares, i = Int(contact.corners.x), j = Int(contact.corners.y), k = Int(contact.corners.z)
            let sum = s.x * s.x * w[i] + s.y * s.y * w[j] + s.z * s.z * w[k]
            guard sum > 0 else { continue }
            let normal = contact.normalTo
            let speed = simd_dot(v[i] * s.x + v[j] * s.y + v[k] * s.z, normal) - simd_dot(contact.to - contact.from, normal) / (h * Double(count))
            // Only points bounce. Triangles share them and would add the speed several times.
            guard speed > contact.leaving || contact.leaving > 0 else { continue }
            let change = normal * ((contact.leaving - speed) / sum)
            v[i] += change * (w[i] * s.x)
            v[j] += change * (w[j] * s.y)
            v[k] += change * (w[k] * s.z)
        }
        for contact in selfContacts where contact.isPushing {
            let s = contact.shares, tri = topology.triangles[Int(contact.triangle)]
            let p = Int(contact.point), i = Int(tri.x), j = Int(tri.y), k = Int(tri.z)
            let sum = w[p] + s.x * s.x * w[i] + s.y * s.y * w[j] + s.z * s.z * w[k]
            let speed = simd_dot(v[p] - (v[i] * s.x + v[j] * s.y + v[k] * s.z), contact.normal)
            guard sum > 0, speed > 0 else { continue }
            let change = contact.normal * (speed / sum)
            v[p] -= change * w[p]
            v[i] += change * (w[i] * s.x)
            v[j] += change * (w[j] * s.y)
            v[k] += change * (w[k] * s.z)
        }
    }

    private func catchEscapes(_ from: inout [SIMD3<Double>], _ x: inout [SIMD3<Double>], _ v: inout [SIMD3<Double>], _ targets: [ClothTarget],
                              _ time: Double) {
        let query = ClothQuery(topology: topology, thickness: settings.fabric.thickness, friction: 0, time: time, targets: targets,
                               old: [], oldStarts: [], searchDepth: 0, isThorough: false)
        let caught = from.withUnsafeMutableBufferPointer { from in x.withUnsafeMutableBufferPointer { x in v.withUnsafeMutableBufferPointer { v in
            let from = ClothShared(from.baseAddress!), x = ClothShared(x.baseAddress!), v = ClothShared(v.baseAddress!)
            return ClothParallel.collect(topology.rest.count, grain: 1024) { query.escapes($0, from: from, x, v, &$1) }
        } } }
        for (i, position, velocity) in caught { x[i] = position; v[i] = velocity }
    }
}

// MARK: Contacts between distinct deformables

extension ClothBody {
    /// Enclose the complete motion of every vertex since the last shared substep.
    func sweptBounds(from old: [SIMD3<Double>]) -> PhysicsBounds {
        var bounds = PhysicsBounds(lower: old[0], upper: old[0])
        for i in positions.indices {
            bounds.lower = simd_min(bounds.lower, simd_min(old[i], positions[i]))
            bounds.upper = simd_max(bounds.upper, simd_max(old[i], positions[i]))
        }
        return bounds.expanded(by: settings.fabric.thickness)
    }

    /// Test both meshes as the finer one may be either the support or the load.
    mutating func couple(with other: inout ClothBody, from old: [SIMD3<Double>], otherFrom prior: [SIMD3<Double>]) throws {
        guard settings.collisionGroups & other.settings.collisionGroups != 0 else { return }
        let gap = settings.fabric.thickness + other.settings.fabric.thickness
        try press(on: &other, from: old, otherFrom: prior, gap: gap)
        try other.press(on: &self, from: prior, otherFrom: old, gap: gap)
        try catchEdges(&other, old, prior, gap)
    }

    /// Contacts between interiors of real mesh edges. Quads' shear braces do not
    /// bound the fabric. A vertex against an edge is already handled by press.
    private struct EdgeHit {
        let ends: SIMD4<Int32>
        let shares: SIMD4<Double>
        let normal: SIMD3<Double>
        var push = 0.0
        var impulse = 0.0
        var delta = SIMD3<Double>.zero
        var speed = SIMD3<Double>.zero

        static func find(_ first: ClothLink, _ second: ClothLink, _ old: [SIMD3<Double>], _ prior: [SIMD3<Double>],
                         _ x: [SIMD3<Double>], _ y: [SIMD3<Double>], _ gap: Double) -> Self? {
            let a = Int(first.a), b = Int(first.b), c = Int(second.a), d = Int(second.b)
            let s = x[b] - x[a], t = y[d] - y[c], r = x[a] - y[c]
            let n = simd_cross(s, t), end = simd_dot(r, n)
            let u = old[b] - old[a], v = prior[d] - prior[c], q = old[a] - prior[c]
            let start = simd_dot(q, simd_cross(u, v))
            var ds = s, dt = t, offset = r, perpendicular = n
            if start * end < 0 {
                // Locate the crossing on the moving segments. The intersection
                // may already be beyond the ends by the end of a fast step.
                var lo = 0.0, hi = 1.0
                for _ in 0..<20 {
                    let time = (lo + hi) * 0.5
                    ds = u + (s - u) * time
                    dt = v + (t - v) * time
                    offset = q + (r - q) * time
                    perpendicular = simd_cross(ds, dt)
                    if simd_dot(offset, perpendicular) * start > 0 { lo = time } else { hi = time }
                }
            } else if end * end >= gap * gap * simd_length_squared(n) { return nil }
            let area = simd_length_squared(perpendicular)
            guard area > 1e-12 * simd_length_squared(ds) * simd_length_squared(dt) else { return nil }
            let f = simd_dot(simd_cross(dt, offset), perpendicular) / area
            let g = simd_dot(simd_cross(ds, offset), perpendicular) / area
            guard f > 1e-6, f < 1 - 1e-6, g > 1e-6, g < 1 - 1e-6 else { return nil }
            if start * end < 0 {
                // Rotation through parallel can also flip the signed volume.
                // Require coincidence within the bisection's travel tolerance.
                let travel = simd_length(s - u) + simd_length(t - v) + simd_length(r - q)
                guard simd_length(offset + ds * f - dt * g) <= gap + travel * 1e-6 else { return nil }
            }
            let side = start == 0 ? end : start
            guard side != 0 else { return nil }
            return .init(ends: [first.a, first.b, second.a, second.b], shares: [1-f, f, g-1, -g],
                         normal: perpendicular * ((side < 0 ? -1.0 : 1.0) / area.squareRoot()))
        }
    }

    private func edgeSweeps(_ old: [SIMD3<Double>], _ padding: Double) throws -> (boxes: [PhysicsBounds], size: SIMD3<Double>) {
        var boxes = [PhysicsBounds]()
        boxes.reserveCapacity(topology.edges)
        var size = SIMD3<Double>.zero
        for i in 0..<topology.edges {
            if i % 4096 == 0 { try Task.checkCancellation() }
            let edge = topology.links[i], a = Int(edge.a), b = Int(edge.b)
            guard positions[a].isUsable, positions[b].isUsable else {
                throw SimulationCacheError("The fabric became unstable. Increase the number of substeps.")
            }
            let lo = simd_min(simd_min(old[a], old[b]), simd_min(positions[a], positions[b])) - padding
            let hi = simd_max(simd_max(old[a], old[b]), simd_max(positions[a], positions[b])) + padding
            boxes.append(.init(lower: lo, upper: hi))
            size = simd_max(size, hi - lo)
        }
        return (boxes, size)
    }

    private mutating func catchEdges(_ other: inout ClothBody, _ old: [SIMD3<Double>], _ prior: [SIMD3<Double>], _ gap: Double) throws {
        guard topology.edges > 0, other.topology.edges > 0 else { return }
        let first = try edgeSweeps(old, settings.fabric.thickness)
        let second = try other.edgeSweeps(prior, other.settings.fabric.thickness)
        // Normalize each axis independently so even a long thin ribbon has
        // a search box of at most three cells across in each direction.
        let scale = simd_max(first.size, second.size)
        let grid = first.boxes.count * second.boxes.count <= 256 ? nil : ClothGrid(first.boxes.count, width: 1) { i in
            (first.boxes[i].lower + first.boxes[i].upper) * 0.5 / scale
        }
        var hits = [EdgeHit]()
        var budget = max(100_000, (first.boxes.count + second.boxes.count) * 96)
        for (j, box) in second.boxes.enumerated() {
            if j % 512 == 0 { try Task.checkCancellation() }
            func test(_ i: Int) {
                budget -= 1
                guard budget >= 0, hits.count < 500_000, first.boxes[i].overlaps(box) else { return }
                if let hit = EdgeHit.find(topology.links[i], other.topology.links[j], old, prior, positions, other.positions, gap) {
                    hits.append(hit)
                }
            }
            if let grid {
                grid.visit((box.lower - first.size * 0.5) / scale, (box.upper + first.size * 0.5) / scale, test)
            } else {
                for i in first.boxes.indices { test(i) }
            }
            guard budget >= 0, hits.count < 500_000 else {
                throw SimulationCacheError("Too many overlapping fabric edges. Use more substeps or separate the layers.")
            }
        }
        if !hits.isEmpty { try separateEdges(&other, &hits, gap) }
    }

    private mutating func separateEdges(_ other: inout ClothBody, _ hits: inout [EdgeHit], _ gap: Double) throws {
        // Solve together so the first crossing on a long edge cannot take
        // the whole load. Bound the coupled response by the sum of shares at
        // each end. Movable ends share the reaction. Pins never move.
        var left = [Double](repeating: 0, count: positions.count)
        var right = [Double](repeating: 0, count: other.positions.count)
        for hit in hits {
            let e = hit.ends, h = hit.shares
            left[Int(e.x)] += h.x
            left[Int(e.y)] += h.y
            right[Int(e.z)] -= h.z
            right[Int(e.w)] -= h.w
        }
        let friction = sqrt(settings.friction * other.settings.friction)
        let passes = min(8, max(2, iterations, other.iterations))
        for pass in 0..<passes {
            for i in hits.indices {
                let e = hits[i].ends, h = hits[i].shares
                let a = Int(e.x), b = Int(e.y), c = Int(e.z), d = Int(e.w)
                hits[i].delta = positions[a]*h.x + positions[b]*h.y + other.positions[c]*h.z + other.positions[d]*h.w
                hits[i].speed = velocities[a]*h.x + velocities[b]*h.y + other.velocities[c]*h.z + other.velocities[d]*h.w
            }
            for i in hits.indices {
                if i % 4096 == 0 { try Task.checkCancellation() }
                let hit = hits[i], e = hit.ends, h = hit.shares, n = hit.normal
                let a = Int(e.x), b = Int(e.y), c = Int(e.z), d = Int(e.w)
                let weights = SIMD4(topology.weight[a] / topology.density, topology.weight[b] / topology.density,
                                    other.topology.weight[c] / other.topology.density, other.topology.weight[d] / other.topology.density)
                let w = weights * h
                let total = max(simd_dot(w, SIMD4(left[a], left[b], -right[c], -right[d])), simd_abs(w).max() * 0.25)
                guard total > 0 else { continue }
                let delta = hit.delta
                let depth = max(-hit.push, (gap - simd_dot(n, delta)) / total)
                hits[i].push += depth
                positions[a] += n * (depth * w.x)
                positions[b] += n * (depth * w.y)
                other.positions[c] += n * (depth * w.z)
                other.positions[d] += n * (depth * w.w)
                let speed = hit.speed
                let closing = simd_dot(n, speed)
                let impulse = max(-hit.impulse, -closing / total)
                hits[i].impulse += impulse
                var change = n * impulse
                if pass == passes - 1 {
                    let slip = speed - n * closing
                    change -= slip * min(1 / total, hits[i].impulse * friction / max(1e-12, simd_length(slip)))
                }
                velocities[a] += change * w.x
                velocities[b] += change * w.y
                other.velocities[c] += change * w.z
                other.velocities[d] += change * w.w
            }
        }
    }

    private struct LayerHit {
        let triangle: SIMD3<Int32>
        let shares: SIMD3<Double>
        let normal: SIMD3<Double>
        /// Crossings have priority, then the nearest surface.
        let rank: Double
    }

    /// Select one contact per vertex. Shared edges must not multiply the reaction.
    private mutating func press(on sheet: inout ClothBody, from old: [SIMD3<Double>], otherFrom prior: [SIMD3<Double>], gap: Double) throws {
        var travel = 0.0
        for i in positions.indices { travel = max(travel, simd_distance_squared(positions[i], old[i])) }
        let reach = gap + travel.squareRoot()
        let grid = ClothGrid(positions.count, width: max(topology.spacing, reach)) { positions[$0] }
        var hits = [LayerHit?](repeating: nil, count: positions.count)
        for (index, tri) in sheet.topology.triangles.enumerated() {
            if index % 256 == 0 { try Task.checkCancellation() }
            let i = Int(tri.x), j = Int(tri.y), k = Int(tri.z)
            let a = sheet.positions[i], b = sheet.positions[j], c = sheet.positions[k]
            let u = prior[i], v = prior[j], w = prior[k]
            let lower = simd_min(simd_min(a, simd_min(b, c)), simd_min(u, simd_min(v, w))) - reach
            let upper = simd_max(simd_max(a, simd_max(b, c)), simd_max(u, simd_max(v, w))) + reach
            let n = simd_cross(b - a, c - a), before = simd_cross(v - u, w - u)
            guard simd_length_squared(n) > 1e-24 else { continue }
            grid.visit(lower, upper) { point in
                let p = positions[point], q = old[point]
                guard all(p .>= lower), all(p .<= upper) else { return }
                let start = simd_dot(q - u, before), end = simd_dot(p - a, n)
                if start * end < 0 {
                    // Bisect on the moving triangle, using the original side even when the point
                    // has gone farther through the surface than either material's thickness.
                    var lo = 0.0, hi = 1.0
                    for _ in 0..<14 {
                        let t = (lo + hi) * 0.5
                        let x = u + (a - u) * t, y = v + (b - v) * t, z = w + (c - w) * t
                        let side = simd_dot(q + (p - q) * t - x, simd_cross(y - x, z - x))
                        if side * start > 0 { lo = t } else { hi = t }
                    }
                    let t = (lo + hi) * 0.5
                    let x = u + (a - u) * t, y = v + (b - v) * t, z = w + (c - w) * t
                    let hit = q + (p - q) * t
                    let s = ClothMath.closest(hit, x, y, z)
                    if simd_distance(hit, x * s.x + y * s.y + z * s.z) < gap, t - 1 < hits[point]?.rank ?? .infinity {
                        hits[point] = .init(triangle: tri, shares: s, normal: simd_normalize(n) * (start < 0 ? -1 : 1), rank: t - 1)
                    }
                }
                let s = ClothMath.closest(p, a, b, c)
                let delta = p - (a * s.x + b * s.y + c * s.z), distance = simd_length(delta)
                guard distance < gap, distance < hits[point]?.rank ?? .infinity else { return }
                let normal = distance > 1e-12 ? delta / distance : simd_normalize(n) * (start < 0 ? -1 : 1)
                hits[point] = .init(triangle: tri, shares: s, normal: normal, rank: distance)
            }
        }
        let friction = sqrt(settings.friction * sheet.settings.friction)
        for (point, hit) in hits.enumerated() {
            guard let hit else { continue }
            let i = Int(hit.triangle.x), j = Int(hit.triangle.y), k = Int(hit.triangle.z)
            let s = hit.shares, n = hit.normal
            let surface = sheet.positions[i] * s.x + sheet.positions[j] * s.y + sheet.positions[k] * s.z
            let depth = gap - simd_dot(positions[point] - surface, n)
            guard depth > 0 else { continue }
            // Topology weights are inverse areas. Convert to inverse kilograms before
            // sharing momentum between different densities. Pins always have zero weight.
            let wp = topology.weight[point] / topology.density
            let weights = SIMD3(sheet.topology.weight[i], sheet.topology.weight[j], sheet.topology.weight[k])
            let w = weights * s / sheet.topology.density
            // A pin brushing a fixed edge can give the free corner vanishing
            // leverage. Limit the correction there instead of launching that corner.
            let total = max(wp + simd_dot(w, s), w.max() * 0.25)
            guard total > 0 else { continue }
            let push = n * (depth / total)
            positions[point] += push * wp
            sheet.positions[i] -= push * w.x
            sheet.positions[j] -= push * w.y
            sheet.positions[k] -= push * w.z
            let relative = velocities[point] - (sheet.velocities[i] * s.x + sheet.velocities[j] * s.y + sheet.velocities[k] * s.z)
            let speed = simd_dot(relative, n)
            guard speed < 0 else { continue }
            let slip = relative - speed * n
            let impulse = (-speed * n - slip * min(1, -speed * friction / max(1e-12, simd_length(slip)))) / total
            velocities[point] += impulse * wp
            sheet.velocities[i] -= impulse * w.x
            sheet.velocities[j] -= impulse * w.y
            sheet.velocities[k] -= impulse * w.z
        }
    }
}
