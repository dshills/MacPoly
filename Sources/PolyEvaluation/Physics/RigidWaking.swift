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
        // Few ever need it, and those share it.
        lazy var beside = neighbours()
        return groups.flatMap { group -> [Int] in
            let free = group.filter { properties[$0].inverseMass > 0 }
            guard free.contains(where: { changed[$0] }), free.allSatisfy({ waiting[$0] && current[$0].isAsleep }) else { return [] }
            let isHeld = free.count < group.count
            return !isHeld && isMoved(free, beside: { beside }) || isTorn(free, isHeld: isHeld) ? free : []
        }
    }

    /// Whether the fields push the pieces harder than friction and their weight can hold on level ground.
    /// What they stand on is not known while they sleep, so it counts as just as rough as they are.
    private func isMoved(_ members: [Int], beside: () -> Neighbours) -> Bool {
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
        return weight > 0 && isTipped(members, mass: mass, center: center, up: up, pull: pull, pressed: pressed, beside: beside)
    }

    /// Pieces that stand on something, which presses against them along `normal`. `depth` is how far they reach against it.
    private struct Foot {
        var members: [Int]
        var normal: SIMD3<Double>
        var depth: Double
    }

    /// Something tall falls over before it slides: about the edge of what it stands on that the push reaches first.
    /// So it falls if there is any level direction in which the fields turn it harder than its weight holds it on that side.
    private func isTipped(_ members: [Int], mass: Double, center: SIMD3<Double>, up: SIMD3<Double>, pull: SIMD3<Double>, pressed: Double, beside: () -> Neighbours) -> Bool {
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
        /// Their middle is above any outline of their own, so that they fall about where the push goes. On what really carries them,
        /// such as a slope or an edge, their weight may win against the push, so that they fall any way.
        /// They never fall against `walls`, which tell the ways that lead away from something beside them.
        func falls(anyWay: Bool = false, walls: [SIMD3<Double>] = [], over edge: (SIMD3<Double>) -> Double) -> Bool {
            /// Above zero if they fall that way. It grows with the length of `way`, which makes it concave between any two directions.
            func excess(_ way: SIMD3<Double>) -> Double {
                let length = simd_length(way), out = edge(way / length)
                return simd_dot(turning, way) - length * (pressed * out + Self.leastPull * simd_length(SIMD2(height, max(out, 0))))
            }
            let ahead = turning / most, left = simd_cross(up, ahead)
            for ahead in anyWay ? [ahead, -ahead] : [ahead] {
                let straight = excess(ahead)
                if straight > 0, walls.allSatisfy({ simd_dot($0, ahead) >= -1e-3 }) { return true }
                for side in [left, -left] {
                    func probe(_ t: Double) -> (t: Double, value: Double) { (t, excess(ahead + (side - ahead) * t)) }
                    var from = 0.0, to = 1.0
                    for wall in walls {
                        let a = simd_dot(wall, ahead) + 1e-3, b = simd_dot(wall, side) + 1e-3
                        if a < 0, b < 0 { to = -1 } else if a < 0 { from = max(from, a / (a - b)) } else if b < 0 { to = min(to, a / (a - b)) }
                    }
                    guard to - from > 1e-9 else { continue }
                    var low = from > 0 ? probe(from) : (t: 0.0, value: straight), high = probe(to), middle = probe((from + to) / 2)
                    if from > 0 && low.value > 0 || to < 1 && high.value > 0 { return true }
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
            }
            return false
        }
        // Tilted by a hair, the lowest point moves to the edge of the face, line or point they stand on.
        let hair = 1e-3
        func edge(_ foot: Foot, _ way: SIMD3<Double>) -> Double { (reach(foot.members, way * hair - foot.normal) - foot.depth) / hair }
        // On level ground that is all that carries them. It is never wider than their outline.
        let level = Foot(members: members, normal: up, depth: height), isNarrow = falls(over: { edge(level, $0) })
        if isNarrow, falls(over: { reach(members, $0) }) { return true }

        // Slopes, walls, ledges and several supports carry them elsewhere: what they really touch decides.
        guard simd_length(pull) > Self.leastPull else { return false }
        return grounds(under: members, up: up, pull: pull, beside: beside()).contains { ground in
            // What stands well goes on waiting in the air.
            guard isNarrow || ground.isTouching else { return false }
            let feet = ground.touches.map { Foot(members: [$0.member], normal: $0.normal, depth: reach([$0.member], -$0.normal)) }
            let points = ground.points.map { $0 - center }, levels = points.map { simd_dot($0, up) }, lowest = levels.min() ?? 0, highest = levels.max() ?? 0
            // Whatever is above the edge they turn about goes the way they fall, and whatever is below it goes back.
            let walls = ground.walls.flatMap { wall in
                (wall.points.contains { simd_dot($0 - center, up) > highest + hair } ? [wall.normal] : [])
                    + (wall.points.contains { simd_dot($0 - center, up) < lowest - hair } ? [-wall.normal] : [])
            }
            /// How far the face of what is below reaches. All of it that is higher than where they touch counts as endless.
            func shelf(_ touch: Ground.Touch, _ way: SIMD3<Double>) -> Double {
                (reach([touch.below], touch.normal + way * hair) - touch.level + simd_dot(center, touch.normal)) / hair
            }
            func fallsOff(_ carried: (Int, SIMD3<Double>) -> Double) -> Bool {
                falls(anyWay: true, walls: walls, over: { (way: SIMD3<Double>) -> Double in
                    // An edge that lies higher gives the push less of a lever.
                    let lever = simd_dot(pull, way) / pressed, along = way + up * lever
                    var out = -Double.infinity
                    for k in feet.indices { out = max(out, carried(k, along)) }
                    for point in points { out = max(out, simd_dot(point, along)) }
                    return out + lever * height
                })
            }
            if fallsOff({ edge(feet[$0], $1) }) { return true }
            // Only where both faces are can one press on the other. So they also fall if they leave the face below, and with
            // several supports if they leave the smaller face of each.
            let bounded = ground.touches.map { properties[$0.below].radius.isFinite }
            guard ground.isTouching, bounded.contains(true) else { return false }
            let ahead = turning / most, along = ahead + up * (simd_dot(pull, ahead) / pressed)
            let isSmaller = feet.indices.map { bounded[$0] && shelf(ground.touches[$0], along) < edge(feet[$0], along) }
            if isSmaller.contains(true), fallsOff({ isSmaller[$0] ? shelf(ground.touches[$0], $1) : edge(feet[$0], $1) }) { return true }
            return !bounded.contains(false) && isSmaller.contains(false) && fallsOff({ shelf(ground.touches[$0], $1) })
        }
    }

    /// Those of body `i` are in `list` from `start[i]` up to `start[i + 1]`.
    private struct Neighbours {
        var start: [Int]
        var list: [Int]

        subscript(_ i: Int) -> ArraySlice<Int> { list[start[i]..<start[i + 1]] }
    }

    /// For each sleeping body, the others whose bounds come as close as contacts are looked for. The same sweep as for pairs,
    /// which are not known before the first step.
    private func neighbours() -> Neighbours {
        let places = bodies.indices.map { bodies[$0].collider.bounds(current[$0].pose) }
        let sleeps = bodies.indices.map { properties[$0].inverseMass > 0 && current[$0].isAsleep }
        var lower = SIMD3<Double>(repeating: .infinity), upper = -lower
        for i in places.indices where sleeps[i] {
            lower = simd_min(lower, current[i].pose.position)
            upper = simd_max(upper, current[i].pose.position)
        }
        let spread = upper - lower, axis = spread.x >= spread.y && spread.x >= spread.z ? 0 : spread.y >= spread.z ? 1 : 2
        let order = places.indices.map { (lower: places[$0].lower[axis], body: $0) }.sorted { $0.lower < $1.lower }
        var pairs = [(Int, Int)](), start = [Int](repeating: 0, count: places.count + 1)
        for n in order.indices {
            // Contacts are never looked for farther than a centimetre and a half.
            let i = order[n].body, near = places[i].expanded(by: 0.015), end = near.upper[axis]
            var next = n + 1
            while next < order.count, order[next].lower <= end {
                let j = order[next].body
                next += 1
                guard sleeps[i] || sleeps[j], near.overlaps(places[j]) else { continue }
                pairs.append((i, j))
                if sleeps[i] { start[i] += 1 }
                if sleeps[j] { start[j] += 1 }
            }
        }
        // From how many each has to where the last of them goes, and by filling in from behind to where the first is.
        for i in places.indices.dropFirst() { start[i] += start[i - 1] }
        start[places.count] = start[places.count - 1]
        var list = [Int](repeating: 0, count: start[places.count])
        for (i, j) in pairs {
            if sleeps[i] { start[i] -= 1; list[start[i]] = j }
            if sleeps[j] { start[j] -= 1; list[start[j]] = i }
        }
        return Neighbours(start: start, list: list)
    }

    /// Where pieces touch what carries them.
    private struct Ground {
        struct Touch {
            var member: Int
            var below: Int
            /// Which way it presses, and how far along that the face below is where they touch.
            var normal: SIMD3<Double>
            var level: Double
        }

        var isTouching: Bool
        var touches = [Touch]()
        var points = [SIMD3<Double>]()
        /// What touches them from the side.
        var walls = [(normal: SIMD3<Double>, points: [SIMD3<Double>])]()

        mutating func add(_ member: Int, _ below: Int, _ normal: SIMD3<Double>, _ manifold: PhysicsManifold) {
            let level = manifold.points.reduce(Double.infinity) { min($0, simd_dot($1.position, normal) + $1.depth / 2) }
            points += manifold.points.map(\.position)
            // Many triangles of one face are one support.
            if let last = touches.last, last.member == member, last.below == below, simd_dot(last.normal, normal) > 1 - 1e-12 {
                touches[touches.count - 1].level = min(last.level, level)
            } else {
                touches.append(Touch(member: member, below: below, normal: normal, level: level))
            }
        }
    }

    /// What carries the pieces: all that touches them together. If nothing does, they hover, and each body close below them
    /// counts alone, so that one ahead cannot hold them in place of the floor. None if the fields press them against something.
    private func grounds(under members: [Int], up: SIMD3<Double>, pull: SIMD3<Double>, beside: Neighbours) -> [Ground] {
        var touching = Ground(isTouching: true), near = [Int: Ground](), walls = [(normal: SIMD3<Double>, points: [SIMD3<Double>])]()
        let across = pull - up * simd_dot(pull, up)
        for i in members {
            for j in beside[i] where mayCollide(i, j) {
                // As close as the solver looks for contacts.
                let thickness = min(properties[i].thickness, properties[j].thickness), margin = 1.5 * min(0.01, 0.1 * thickness)
                for manifold in bodies[i].collider.contacts(current[i].pose, with: bodies[j].collider, current[j].pose, margin: margin) {
                    let normal = -manifold.normal, rise = simd_dot(normal, up)
                    // Only what the solver is sure to call touching holds them: if that ever leaves, it wakes them.
                    // Behind a wider gap nothing would, so they go and find out.
                    let isTouching = manifold.points.contains { -$0.depth < 0.9 * min(0.002, 0.02 * thickness) }
                    if rise > 0.2 {
                        if isTouching {
                            touching.add(i, j, normal, manifold)
                        } else if touching.touches.isEmpty {
                            near[j, default: Ground(isTouching: false)].add(i, j, normal, manifold)
                        }
                    } else if isTouching, rise > -0.2 {
                        // What lies right beside their way never holds them.
                        if simd_dot(normal, across) < -1e-3 * simd_length(across) { return [] }
                        walls.append((normal, manifold.points.map(\.position)))
                    }
                }
            }
        }
        var found = touching.touches.isEmpty ? Array(near.values) : [touching]
        for i in found.indices { found[i].walls = walls }
        return found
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
