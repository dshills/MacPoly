import Foundation
import PolyCore
import simd

// Rigid bodies. One call of `step` finds contacts once and then solves `iterations` small steps with soft contact and
// joint constraints, each followed by a pass without position correction so that the correction adds no energy
// (the method known as TGS Soft). Contacts and islands keep the order of the bodies, so results repeat exactly.

/// What the solver knows about a body besides its state.
struct RigidProperties: Sendable {
    var inverseMass: Double
    /// Principal frame and values of the inertia tensor per kilogram.
    var axes: simd_quatd
    var inertia: SIMD3<Double>
    /// No point of the shape is further from the centre of mass.
    var radius: Double
    /// Roughly the thinnest side. Endless for surfaces, which leave it to the other shape.
    var thickness: Double
    /// Natural logarithm of the share of speed that is left after a second.
    var linearDecay: Double
    var angularDecay: Double

    var isRound: Bool { inertia.max() - inertia.min() < 1e-9 * inertia.max() }

    init(_ body: PhysicsBody) {
        inverseMass = body.inverseMass
        linearDecay = log(1 - simd_clamp(body.linearDamping, 0, 1))
        angularDecay = log(1 - simd_clamp(body.angularDamping, 0, 1))
        let bounds = body.collider.bounds(PhysicsPose())
        radius = simd_length(simd_max(simd_abs(bounds.lower), simd_abs(bounds.upper)))
        // An endless floor may tell very large bounds instead of endless ones.
        if !(radius < 1e12) { radius = .infinity }
        let source = body.collider.inertiaPerMass
        let symmetric = (source + source.transpose) * 0.5
        var values = SIMD3<Double>(repeating: 0)
        axes = RigidMath.identity
        if simd_determinant(symmetric).isFinite, !body.collider.isSurface { (axes, values) = RigidMath.principal(symmetric) }
        if body.collider.isSurface {
            inertia = SIMD3(repeating: 1)
            thickness = .infinity
        } else {
            let largest = values.max()
            let size = radius.isFinite && radius > 0 ? radius : 1
            // A needle has almost no inertia about its length. A small floor keeps the solver from spinning it up.
            inertia = largest > 0 && largest.isFinite ? simd_max(values, SIMD3(repeating: largest * 1e-4)) : SIMD3(repeating: 0.4 * size * size)
            // Sides of the box with the same inertia, and the average depth of the shape, which finds thin joined shapes.
            let squares = SIMD3(inertia.y + inertia.z - inertia.x, inertia.x + inertia.z - inertia.y, inertia.x + inertia.y - inertia.z) * 6
            let side = max(squares.min(), 0).squareRoot()
            let extent = bounds.upper - bounds.lower
            let area = max(extent.x * extent.y, extent.y * extent.z, extent.x * extent.z)
            let depth = area > 0 ? body.collider.volume / area : side
            thickness = max(min(side, depth.isFinite && depth > 0 ? depth : side), 1e-4 * size)
        }
    }
}

/// What the force fields do to one body.
struct RigidForce: Hashable, Sendable {
    /// An acceleration.
    var push = SIMD3<Double>.zero
    /// How fast the air around it moves, and how quickly that takes it along, per second.
    var air = SIMD3<Double>.zero
    var drag = 0.0

    /// The acceleration of a body at rest.
    var pull: SIMD3<Double> { push + air * drag }
}

struct RigidWorld: Sendable {
    let bodies: [PhysicsBody]
    let gravity: SIMD3<Double>
    let wind: SIMD3<Double>
    let iterations: Int
    var properties: [RigidProperties]
    var joints: [RigidJointState]
    private(set) var brokenJoints = Set<UUID>()
    /// The body that made `step` throw, so that the caller can name its object.
    private(set) var failedBody: Int?

    var current: [PhysicsBodyState]
    /// Poses that held bodies reach at the end of the next step.
    var targets: [PhysicsPose?]
    /// Seconds that each body has been nearly still.
    var stillTime: [Double]
    var broad: RigidBroadPhase
    var pairs = [RigidPair]()
    /// Joined pairs that must not collide, and pairs that overlapped when their joint broke. Those do not collide
    /// until they are no deeper in each other than the distance given here.
    var apart: Set<UInt64>
    var overlapping = [UInt64: Double]()
    /// Bodies with the same number are held together by bonds, and never collide. Empty without bonds.
    private(set) var lumpOf = [Int]()
    /// Whether there were bonds at first.
    private(set) var hasPieces = false
    /// Bodies that a contact pushed in the last step. Only kept while there are bonds.
    var pushed = [Int]()
    /// Forces of fields, one for each body. Empty without fields.
    private(set) var forces = [RigidForce]()
    /// What each body felt when it last moved, and bodies that wait for something to touch them.
    private var felt = [SIMD3<Double>]()
    private var isWaiting = [Bool]()
    /// Where the bodies started, which is how the pieces of a lump belong together.
    let layout: [PhysicsPose]
    /// Length of the last small step. Impulses are reused in proportion.
    var lastSmallStep = 0.0

    static let sleepSpeed = 0.03
    static let sleepDelay = 0.5
    /// What waits closer than this above a body that is held at first stands on it, even if the solver does not call that touching.
    static let standingGap = 0.002
    /// Slower impacts do not bounce, or resting bodies would tremble for ever.
    static let bounceSpeed = 0.5

    var states: [PhysicsBodyState] { current }
    /// Nothing moves any more until something from outside wakes it.
    var isAtRest: Bool { current.indices.allSatisfy { properties[$0].inverseMass == 0 || current[$0].isAsleep } }

    /// What makes a body unusable, in words for the user, or nil. Lets the caller name the object before a run.
    static func problem(with body: PhysicsBody, _ state: PhysicsBodyState) -> String? {
        guard state.pose.isFinite, simd_length(state.pose.position) <= 1e12,
              simd_length(state.velocity).isFinite, simd_length(state.angularVelocity).isFinite else {
            return "Its place or speed is not a valid number. Reset its transform and starting speed."
        }
        guard body.inverseMass.isFinite, body.inverseMass >= 0, body.inverseMass <= 1e9 else {
            return "Its mass is not valid. Use a mass above zero."
        }
        guard body.friction.isFinite, body.friction >= 0, body.bounce.isFinite, (0...1).contains(body.bounce),
              (0...1).contains(body.linearDamping), (0...1).contains(body.angularDamping) else {
            return "Check its friction, bounce and damping."
        }
        guard body.inverseMass > 0 else { return nil }
        guard !body.collider.isSurface else { return "Only obstacles can use the exact surface. Choose Hull for something that moves." }
        let inertia = body.collider.inertiaPerMass
        let trace = inertia[0][0] + inertia[1][1] + inertia[2][2]
        guard trace.isFinite, trace > 0, simd_determinant(inertia).isFinite else {
            return "Its collision shape has no volume. Give it some thickness or choose another shape."
        }
        return nil
    }

    init(bodies: [PhysicsBody], states: [PhysicsBodyState], joints: [RigidJoint], gravity: SIMD3<Double>, wind: SIMD3<Double>,
         iterations: Int) throws {
        guard bodies.count == states.count, bodies.count < Int(Int32.max) else {
            throw SimulationCacheError("Physics needs one starting state for every body. Run it again.")
        }
        guard simd_length(gravity).isFinite, simd_length(wind).isFinite, (1...1024).contains(iterations) else {
            throw SimulationCacheError("Check the gravity, wind and quality of the physics scene.")
        }
        for index in bodies.indices {
            if let problem = Self.problem(with: bodies[index], states[index]) {
                throw SimulationCacheError("Physics body \(index + 1): " + problem)
            }
        }
        self.bodies = bodies
        self.gravity = gravity
        self.wind = wind
        self.iterations = iterations
        properties = bodies.map(RigidProperties.init)
        current = states
        for index in states.indices {
            current[index].pose.rotation = RigidMath.normalized(states[index].pose.rotation)
            current[index].isAsleep = bodies[index].inverseMass > 0 && (bodies[index].startsAsleep || states[index].isAsleep)
            if current[index].isAsleep {
                current[index].velocity = .zero
                current[index].angularVelocity = .zero
            }
        }
        layout = current.map(\.pose)
        targets = Array(repeating: nil, count: bodies.count)
        stillTime = Array(repeating: 0, count: bodies.count)
        broad = RigidBroadPhase(count: bodies.count)
        self.joints = []
        apart = []
        for joint in joints where joint.settings.isEnabled {
            self.joints.append(try RigidJointState(joint, states: current))
            if !joint.settings.connectedCollide, let second = joint.second { apart.insert(RigidPair.key(joint.first, second)) }
        }
        if self.joints.contains(where: { $0.bond != nil }) { lumpOf = findLumps(); hasPieces = true }
        isWaiting = current.map(\.isAsleep)
        keepPiecesFromBursting()
    }

    /// The hulls of hollow or curved pieces reach into their neighbours, which would throw them apart. Pieces of one
    /// object that overlap at first do not collide until they are clear of each other.
    private mutating func keepPiecesFromBursting() {
        guard hasBonds else { return }
        let bounds = bodies.indices.map { bodies[$0].collider.bounds(current[$0].pose) }
        for pieces in bonded() {
            for (n, a) in pieces.enumerated() {
                for b in pieces[(n + 1)...] where bounds[a].overlaps(bounds[b]) { overlapping[RigidPair.key(a, b)] = clearance(a, b) }
            }
        }
    }

    private func clearance(_ a: Int, _ b: Int) -> Double { min(0.005, 0.02 * min(properties[a].thickness, properties[b].thickness)) }

    /// Takes the fields for the next step. `sample` tells how the air moves and what else pushes at a place.
    /// A body that came to rest wakes when its force changes. One that waits for a touch wakes when the force moves it.
    mutating func feel(_ sample: (SIMD3<Double>) -> (air: SIMD3<Double>, push: SIMD3<Double>)) {
        var exposed = bodies.indices.map { index -> Double in
            guard properties[index].inverseMass > 0 else { return 0 }
            // About the size of its shadow, from any side.
            let bounds = bodies[index].collider.bounds(PhysicsPose()), size = bounds.upper - bounds.lower, box = size.x * size.y * size.z
            let filled = box > 0 ? simd_clamp(bodies[index].collider.volume / box, 0, 1) : 1
            return (size.x * size.y + size.y * size.z + size.z * size.x) / 3 * pow(filled, 2 / 3.0)
        }
        // Air cannot reach a face that is still joined. A shadow is a quarter of the surface on average.
        for joint in joints {
            guard let area = joint.bond, let second = joint.second else { continue }
            exposed[joint.first] -= area / 4
            exposed[second] -= area / 4
        }
        if felt.isEmpty { felt = Array(repeating: .zero, count: bodies.count) }
        forces = bodies.indices.map { index in
            guard properties[index].inverseMass > 0 else { return RigidForce() }
            let found = sample(current[index].pose.position)
            // Air of 1.2 kg/m³ and a drag coefficient of one. It fades with the field, so that its edge is never a wall.
            let drag = 0.6 * simd_length(found.air) * max(exposed[index], 0) * properties[index].inverseMass
            return RigidForce(push: found.push, air: found.air + wind, drag: drag)
        }
        let isChanged = bodies.indices.map { properties[$0].inverseMass > 0 && simd_distance(forces[$0].pull, felt[$0]) > 0.05 }
        let moved = Set(movedByFields(isWaiting, changed: isChanged))
        for index in bodies.indices where properties[index].inverseMass > 0 {
            let pull = forces[index].pull
            if current[index].isAsleep {
                guard isWaiting[index] ? moved.contains(index) : isChanged[index] else {
                    // Too weak. It is looked at again when the force changes.
                    if isChanged[index] { felt[index] = pull }
                    continue
                }
                current[index].isAsleep = false
                stillTime[index] = 0
            }
            isWaiting[index] = false
            felt[index] = pull
        }
    }

    /// Where a body with inverseMass 0 must be at the end of the next step. Its velocity follows from the motion.
    mutating func move(_ body: Int, to pose: PhysicsPose) {
        guard targets.indices.contains(body), properties[body].inverseMass == 0 else { return }
        // Kept even if it is not finite: `step` reports it.
        targets[body] = PhysicsPose(position: pose.position, rotation: pose.isFinite ? RigidMath.normalized(pose.rotation) : pose.rotation)
    }

    /// Lets a held body fall with the velocity it has.
    mutating func release(_ body: Int, inverseMass: Double) {
        guard targets.indices.contains(body), !bodies[body].collider.isSurface, inverseMass.isFinite, inverseMass > 0 else { return }
        properties[body].inverseMass = min(inverseMass, 1e9)
        targets[body] = nil
        stillTime[body] = 0
        current[body].isAsleep = false
        broad.isDirty = true
    }

    /// Solves `dt` seconds. After an error the state is that of the last good step, and `failedBody` tells which body it was.
    mutating func step(_ dt: Double) throws {
        try Task.checkCancellation()
        guard dt.isFinite, dt > 0, dt <= 10 else { throw SimulationCacheError("The physics step is not valid. Check the frame rate and time scale.") }
        for index in targets.indices where !(targets[index]?.isFinite ?? true) {
            failedBody = index
            throw SimulationCacheError("Physics body \(index + 1): Its animation has a place that is not a valid number. Check its keys.")
        }
        let before = current
        let starts = current.map(\.pose)
        let ends = predict(dt)
        updatePairs(starts: starts, ends: ends)
        collide(starts: starts, ends: ends, dt: dt)
        let island = connectIslands(dt)
        if hasBonds { solveBreaking(dt) } else { solve(dt) }
        for index in current.indices {
            let state = current[index]
            guard state.pose.isFinite, simd_length(state.velocity).isFinite, simd_length(state.angularVelocity).isFinite else {
                current = before
                failedBody = index
                throw SimulationCacheError("Physics body \(index + 1): Its motion became unstable. Raise the number of steps, or check its mass and joints.")
            }
        }
        stopFastBodies(starts: starts)
        alignLumps()
        for index in targets.indices {
            guard let target = targets[index] else { continue }
            current[index].pose = target
            targets[index] = nil
        }
        breakJoints(dt)
        sleep(dt, island: island)
        let left = Set(leftStanding(on: released(since: before), island: island).map { island[$0] })
        for index in current.indices where !left.isEmpty && current[index].isAsleep && left.contains(island[index]) {
            current[index].isAsleep = false
            stillTime[index] = 0
        }
    }

    /// Gives held bodies the velocity of their motion, and tells where everything goes if nothing is in the way.
    private mutating func predict(_ dt: Double) -> [PhysicsPose] {
        var ends = current.map(\.pose)
        for index in current.indices {
            if properties[index].inverseMass == 0 {
                guard let target = targets[index] else {
                    current[index].velocity = .zero
                    current[index].angularVelocity = .zero
                    continue
                }
                let start = current[index].pose
                current[index].velocity = (target.position - start.position) / dt
                current[index].angularVelocity = RigidMath.turn(target.rotation * start.rotation.inverse) / dt
                ends[index] = target
            } else if !current[index].isAsleep {
                let state = current[index]
                ends[index].position += (state.velocity + gravity * dt) * dt
                if !forces.isEmpty { ends[index].position += forces[index].pull * dt * dt }
                ends[index].rotation = (RigidMath.rotation(state.angularVelocity * dt) * state.pose.rotation).normalized
            }
        }
        return ends
    }

    // MARK: Islands

    /// Bodies that touch or are joined share a root. Wakes every group with a body that is awake or is being moved.
    private mutating func connectIslands(_ dt: Double) -> [Int32] {
        var parent = [Int32](repeating: 0, count: current.count)
        var isRoused = [Bool](repeating: false, count: current.count)
        for index in parent.indices {
            parent[index] = Int32(index)
            isRoused[index] = properties[index].inverseMass > 0 && !current[index].isAsleep
        }
        func root(_ index: Int) -> Int {
            var i = index
            while Int(parent[i]) != i {
                parent[i] = parent[Int(parent[i])]
                i = Int(parent[i])
            }
            return i
        }
        func isMoving(_ index: Int) -> Bool { targets[index] != nil && (current[index].velocity != .zero || current[index].angularVelocity != .zero) }
        func connect(_ a: Int, _ b: Int) {
            let isHeld = (properties[a].inverseMass == 0, properties[b].inverseMass == 0)
            switch isHeld {
            case (false, false):
                let (x, y) = (root(a), root(b))
                if x != y { parent[max(x, y)] = Int32(min(x, y)) }
            case (true, false): if isMoving(a) { isRoused[b] = true }
            case (false, true): if isMoving(b) { isRoused[a] = true }
            case (true, true): break
            }
        }
        for pair in pairs where pair.isTouching { connect(Int(pair.a), Int(pair.b)) }
        for joint in joints { if let second = joint.second { connect(joint.first, second) } }
        for index in parent.indices { parent[index] = Int32(root(index)) }
        for index in leftStanding(on: pulledAway(), island: parent, except: isRoused) { isRoused[index] = true }
        for index in parent.indices where isRoused[index] { isRoused[Int(parent[index])] = true }
        for index in current.indices where current[index].isAsleep && isRoused[Int(parent[index])] {
            current[index].isAsleep = false
            stillTime[index] = 0
        }
        return parent
    }

    /// Whether no point of a body in this pose is further than about `limit` from where it started.
    private func isAtStart(_ index: Int, _ pose: PhysicsPose, within limit: Double) -> Bool {
        let turn = pose.rotation == layout[index].rotation ? 0 : simd_length(RigidMath.turn(pose.rotation * layout[index].rotation.inverse))
        return simd_distance(pose.position, layout[index].position) + turn * min(properties[index].radius, 1e6) <= limit
    }

    /// Held bodies that move for the first time in this step.
    private func pulledAway() -> [Bool] {
        targets.indices.map { index in
            guard properties[index].inverseMass == 0, let target = targets[index] else { return false }
            // Rounding is no motion.
            return !isAtStart(index, target, within: 1e-6) && isAtStart(index, current[index].pose, within: 1e-6)
        }
    }

    /// Bodies that were held at first, were let go, and left their place in this step. One that rests where it was let go
    /// settles by less than this. Things that were never held are not looked at, because they settle by more.
    private func released(since before: [PhysicsBodyState]) -> [Bool] {
        current.indices.map { index in
            bodies[index].inverseMass == 0 && properties[index].inverseMass > 0 && !current[index].isAsleep
                && !isAtStart(index, current[index].pose, within: 1e-4) && isAtStart(index, before[index].pose, within: 1e-4)
        }
    }

    /// Bodies that have waited since the start closely above one that is leaving. Contacts of thin or small shapes count
    /// as touching only when they are much closer, and would leave them in the air. What stands as well without it is left out,
    /// and of each island only one is given.
    private func leftStanding(on isLeaving: [Bool], island: [Int32], except isRoused: [Bool]? = nil) -> [Int] {
        guard isLeaving.contains(true), simd_length(gravity) > 0 else { return [] }
        let isWaiting = current.indices.map { properties[$0].inverseMass > 0 && current[$0].isAsleep && isRoused?[$0] != true && current[$0].pose == layout[$0] }
        guard isWaiting.contains(true) else { return [] }

        // The list of neighbours leaves out what is this far from a tiny body, so that this has a sweep of its own.
        let near = current.indices.filter { isLeaving[$0] || isWaiting[$0] }.map { index in
            let bounds = bodies[index].collider.bounds(layout[index])
            return (index: index, bounds: isLeaving[index] ? bounds.expanded(by: Self.standingGap) : bounds)
        }
        let spread = near.reduce((lower: SIMD3(repeating: Double.infinity), upper: SIMD3(repeating: -Double.infinity))) {
            isWaiting[$1.index] ? (simd_min($0.lower, $1.bounds.lower), simd_max($0.upper, $1.bounds.lower)) : $0
        }
        let size = spread.upper - spread.lower, axis = size.x >= size.y && size.x >= size.z ? 0 : size.y >= size.z ? 1 : 2
        let sorted = near.sorted { ($0.bounds.lower[axis], $0.index) < ($1.bounds.lower[axis], $1.index) }
        var isLeft = [Bool](repeating: false, count: current.count)
        for i in sorted.indices {
            var j = i + 1
            while j < sorted.count, sorted[j].bounds.lower[axis] <= sorted[i].bounds.upper[axis] {
                let (body, support) = isWaiting[sorted[i].index] ? (sorted[i], sorted[j]) : (sorted[j], sorted[i])
                j += 1
                guard isWaiting[body.index], isLeaving[support.index], !isLeft[body.index], body.bounds.overlaps(support.bounds) else { continue }
                isLeft[body.index] = mayCollide(body.index, support.index) && landing(of: body.index, on: support.index) != nil
            }
        }
        let left = isLeft.indices.filter { isLeft[$0] }
        guard !left.isEmpty else { return [] }

        func placed(_ list: [Int]) -> [(index: Int, bounds: PhysicsBounds)] {
            list.map { ($0, bodies[$0].collider.bounds(layout[$0]).expanded(by: Self.standingGap)) }
        }
        let leaving = placed(current.indices.filter { isLeaving[$0] })
        let staying = placed(current.indices.filter { properties[$0].inverseMass == 0 && !isLeaving[$0] && isAtStart($0, current[$0].pose, within: 1e-6) })
        func landings(_ body: Int, _ supports: [(index: Int, bounds: PhysicsBounds)]) -> [Landing] {
            let bounds = bodies[body].collider.bounds(layout[body])
            return supports.compactMap { $0.index != body && bounds.overlaps($0.bounds) && mayCollide(body, $0.index) ? landing(of: body, on: $0.index) : nil }
        }
        let members = Dictionary(grouping: current.indices.filter { isWaiting[$0] }, by: { island[$0] })
        // One of a group is enough to wake all of it.
        return Dictionary(grouping: left, by: { island[$0] }).sorted { $0.key < $1.key }.compactMap { root, left in
            let group = members[root] ?? left, others = group.count > 1 ? placed(group) : []
            let fallen = left.first { body in
                let lost = landings(body, leaving), way = lost.map(\.way).min() ?? 0
                // What it touches of its own group wakes it when that goes.
                let kept = (landings(body, staying) + landings(body, others)).filter { $0.way <= way + 1e-4 }
                return !isSteady([body], on: kept, without: lost)
            }
            if let fallen { return fallen }
            guard group.count > 1 else { return nil }
            // They may also hold up what they carry or are joined to.
            return isSteady(group, on: group.flatMap { landings($0, staying) }, without: group.flatMap { landings($0, leaving) }) ? nil : left[0]
        }
    }

    /// Where a body comes down on another, after falling `way`.
    private struct Landing {
        var way: Double
        var points = [SIMD3<Double>]()
        var normals = [SIMD3<Double>]()
    }

    /// Whether what stays carries the load, covers all that goes, or even both together failed to carry it. If in doubt, it does not.
    private func isSteady(_ members: [Int], on kept: [Landing], without lost: [Landing]) -> Bool {
        guard !kept.isEmpty else { return false }
        // Something steeper may be what keeps it from sliding.
        let normals = kept.flatMap(\.normals)
        guard lost.allSatisfy({ $0.normals.allSatisfy { n in normals.contains { simd_dot($0, n) > 0.999 } } }) else { return false }
        // Project along the load, including fields that have not changed since the supports first held it.
        // A pull higher up the stack has a longer lever. Take moments about a nearby point so translating
        // the scene does not change the balance. The line of action passes through F × M / |F|² from there.
        let origin = layout[members[0]].position
        var force = SIMD3<Double>.zero, moment = SIMD3<Double>.zero
        for i in members {
            let m = 1 / properties[i].inverseMass
            let load = (gravity + (forces.isEmpty ? .zero : forces[i].pull)) * m
            force += load
            moment += simd_cross(layout[i].position - origin, load)
        }
        guard simd_length_squared(force) > 0 else { return moment == .zero }
        let center = origin + simd_cross(force, moment) / simd_length_squared(force)
        let up = -simd_normalize(force), x = simd_normalize(simd_cross(up, abs(up.x) < 0.5 ? [1, 0, 0] : [0, 0, 1])), y = simd_cross(up, x)
        func flat(_ landings: [Landing]) -> [SIMD2<Double>] { landings.flatMap(\.points).map { SIMD2(simd_dot($0 - center, x), simd_dot($0 - center, y)) } }
        let near = 1e-4, inner = flat(kept), outer = flat(lost), outline = Self.outline(inner)
        if Self.distance(.zero, outline) < -near || outer.allSatisfy({ Self.distance($0, outline) <= near }) { return true }
        return Self.distance(.zero, Self.outline(inner + outer)) > near
    }

    /// The corners around points, in order.
    private static func outline(_ points: [SIMD2<Double>]) -> [SIMD2<Double>] {
        let sorted = points.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        func half(_ points: [SIMD2<Double>]) -> [SIMD2<Double>] {
            var line = [SIMD2<Double>]()
            for p in points {
                while line.count > 1, simd_cross(line[line.count - 1] - line[line.count - 2], p - line[line.count - 2]).z <= 0 { line.removeLast() }
                if line.last != p { line.append(p) }
            }
            return line
        }
        let lower = half(sorted), upper = half(sorted.reversed())
        return lower.count < 2 ? lower : lower.dropLast() + upper.dropLast()
    }

    /// From a point to an outline, below zero inside.
    private static func distance(_ point: SIMD2<Double>, _ outline: [SIMD2<Double>]) -> Double {
        var nearest = Double.infinity, isInside = outline.count > 2
        for (i, a) in outline.enumerated() {
            let b = outline[(i + 1) % outline.count], edge = b - a, way = point - a, length = simd_length_squared(edge)
            nearest = min(nearest, simd_length(way - edge * (length > 0 ? simd_clamp(simd_dot(way, edge) / length, 0, 1) : 0)))
            if simd_cross(edge, way).z <= 0 { isInside = false }
        }
        return isInside ? -nearest : nearest
    }

    /// Where a body lands on one below it if it falls straight down from where it started, closer than `standingGap`.
    /// What is only beside it, or beside and lower, never carried it.
    private func landing(of body: Int, on support: Int) -> Landing? {
        let up = -simd_normalize(gravity)
        var pose = layout[body]
        for round in 0..<32 {
            var way = Double.infinity, found = Landing(way: simd_distance(pose.position, layout[body].position))
            for manifold in bodies[body].collider.contacts(pose, with: bodies[support].collider, layout[support], margin: Self.standingGap) {
                let rise = -simd_dot(manifold.normal, up), gap = -(manifold.points.map(\.depth).max() ?? -.infinity)
                // The limit itself is too far, however it is rounded.
                guard rise > 0.2, round > 0 || gap < Self.standingGap - 1e-7 else { continue }
                way = min(way, max(gap, 0) / rise)
                found.points += manifold.points.map(\.position)
                found.normals.append(manifold.normal)
            }
            guard way.isFinite else { return nil }
            if way < 1e-6 { return found }
            // It cannot reach the surface sooner than this.
            pose.position -= up * way
        }
        return nil
    }

    private mutating func sleep(_ dt: Double, island: [Int32]) {
        // Groups that something still drives must not stop, however slowly they go.
        var isDriven = [Bool](repeating: false, count: current.count)
        var isHeldByAnything = [Bool](repeating: false, count: current.count)
        func isMoving(_ index: Int) -> Bool { current[index].velocity != .zero || current[index].angularVelocity != .zero }
        func note(_ a: Int, _ b: Int?, drives: Bool) {
            for (body, other) in [(a, b), (b ?? a, Optional(a))] where properties[body].inverseMass > 0 {
                isHeldByAnything[Int(island[body])] = true
                if drives || (other.map { properties[$0].inverseMass == 0 && isMoving($0) } ?? false) { isDriven[Int(island[body])] = true }
            }
        }
        for pair in pairs where pair.isTouching { note(Int(pair.a), Int(pair.b), drives: false) }
        for joint in joints { note(joint.first, joint.second, drives: joint.isDriving) }

        var longest = [Double](repeating: .infinity, count: current.count)
        for index in current.indices where properties[index].inverseMass > 0 && !current[index].isAsleep {
            let state = current[index], group = Int(island[index])
            let spin = simd_length_squared(state.angularVelocity) * properties[index].inertia.max()
            let isStill = simd_length_squared(state.velocity) + spin < Self.sleepSpeed * Self.sleepSpeed
            // A body that drifts slowly through empty space goes on for ever.
            stillTime[index] = isStill && isHeldByAnything[group] && !isDriven[group] ? stillTime[index] + dt : 0
            longest[group] = min(longest[group], stillTime[index])
        }
        for index in current.indices where properties[index].inverseMass > 0 && !current[index].isAsleep {
            let still = longest[Int(island[index])]
            guard still.isFinite, still >= Self.sleepDelay else { continue }
            current[index].isAsleep = true
            current[index].velocity = .zero
            current[index].angularVelocity = .zero
        }
    }

    // MARK: Joints that break

    /// Solves a step again without the bonds that broke in it, so that what is hit gives way at once.
    private mutating func solveBreaking(_ dt: Double) {
        for round in 1...Self.breakingRounds {
            var before = (current, pairs, joints, lastSmallStep)
            solve(dt)
            // A blow can come at the very end of a step, before anything seemed to touch. What slept through it stood
            // like a wall, so it wakes and gets the blow itself.
            let struck = struckAsleep()
            if !struck.isEmpty {
                (current, pairs, joints, lastSmallStep) = before
                for index in struck {
                    current[index].isAsleep = false
                    stillTime[index] = 0
                }
                before.0 = current
                solve(dt)
            }
            guard round < Self.breakingRounds else { return }
            let broken = Set(joints.indices.filter { joints[$0].bond != nil && isOverloaded(joints[$0], dt) })
            guard !broken.isEmpty else { return }
            (current, pairs, joints, lastSmallStep) = before
            breakJoints(dt, broken)
        }
    }

    /// Sleeping bodies that something pushed in the last solution, each with everything it is bonded to.
    private func struckAsleep() -> [Int] {
        let lumps = Set(pushed.lazy.filter { properties[$0].inverseMass > 0 && current[$0].isAsleep }.map { lumpOf[$0] })
        return lumps.isEmpty ? [] : current.indices.filter { current[$0].isAsleep && properties[$0].inverseMass > 0 && lumps.contains(lumpOf[$0]) }
    }

    func isOverloaded(_ joint: RigidJointState, _ dt: Double) -> Bool {
        joint.settings.breakForce.map { joint.load(current) / dt > $0 } ?? false
    }

    private mutating func breakJoints(_ dt: Double, _ chosen: Set<Int>? = nil) {
        var isBroken = false
        for index in joints.indices {
            guard chosen?.contains(index) ?? isOverloaded(joints[index], dt) else { continue }
            isBroken = true
            joints[index].isBroken = true
            brokenJoints.insert(joints[index].settings.id)
            for body in [joints[index].first, joints[index].second].compactMap({ $0 }) where properties[body].inverseMass > 0 {
                current[body].isAsleep = false
                stillTime[body] = 0
            }
        }
        guard isBroken else { return }
        let gone = joints.filter(\.isBroken)
        joints.removeAll(where: \.isBroken)
        if hasBonds { lumpOf = joints.contains { $0.bond != nil } ? findLumps() : [] }
        apart = Set(joints.compactMap { joint in
            guard !joint.settings.connectedCollide, let second = joint.second else { return nil }
            return RigidPair.key(joint.first, second)
        })
        // Parts that were drawn into each other would burst apart, so they start to collide once they are clear.
        for joint in gone {
            guard let second = joint.second else { continue }
            let key = RigidPair.key(joint.first, second)
            if !joint.settings.connectedCollide, !apart.contains(key) { overlapping[key] = joint.bond == nil ? 0.005 : clearance(joint.first, second) }
        }
        broad.isDirty = true
    }
}
