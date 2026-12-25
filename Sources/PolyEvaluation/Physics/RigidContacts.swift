import Foundation
import simd

// Finds which bodies touch: roomy boxes that change rarely, then manifolds that are kept while a pair hardly moves,
// then the moment of impact for pairs that would otherwise jump through each other.

/// Boxes with some room around every body, so that most steps need no new list of neighbours.
struct RigidBroadPhase: Sendable {
    var bounds: [PhysicsBounds?]
    var isDirty = true

    init(count: Int) { bounds = Array(repeating: nil, count: count) }
}

struct RigidContactPoint: Sendable {
    /// On the surface of each body, in the frame of that body.
    var localA: SIMD3<Double>
    var localB: SIMD3<Double>
    var feature: UInt64
    /// Impulses of the last small step.
    var normalImpulse = 0.0
    var tangentImpulse = SIMD3<Double>.zero
    var isLoaded = false
}

struct RigidManifold: Sendable {
    /// From the first to the second body, in the frame of the body that `RigidPair.normalInA` tells.
    var normal: SIMD3<Double>
    var first: Int
    var count: Int
}

struct RigidPair: Sendable {
    var a: Int32
    var b: Int32
    var isNew = true
    var isTouching = false
    /// Would pass a good part of the thinner body in this step.
    var isFast = false
    /// The normal turns with the body that cannot be pushed.
    var normalInA: Bool
    var manifolds = [RigidManifold]()
    var points = [RigidContactPoint]()
    /// The last entries come from the moment of impact and serve one step only.
    var impactManifolds = 0
    /// How the bodies lay when the manifolds were found, and how far apart contacts were searched.
    var relative = PhysicsPose()
    var margin = 0.0

    var key: UInt64 { Self.pack(a, b) }

    static func pack(_ a: Int32, _ b: Int32) -> UInt64 { UInt64(UInt32(bitPattern: a)) << 32 | UInt64(UInt32(bitPattern: b)) }
    static func key(_ first: Int, _ second: Int) -> UInt64 { pack(Int32(min(first, second)), Int32(max(first, second))) }
}

extension RigidWorld {
    func mayCollide(_ a: Int, _ b: Int) -> Bool {
        if !lumpOf.isEmpty, lumpOf[a] == lumpOf[b] { return false }
        return (properties[a].inverseMass > 0 || properties[b].inverseMass > 0) && bodies[a].groups & bodies[b].groups != 0
            && !(bodies[a].collider.isSurface && bodies[b].collider.isSurface) && !apart.contains(RigidPair.key(a, b))
    }

    /// The space a body needs for its way from start to end.
    private func sweptBounds(_ index: Int, _ start: PhysicsPose, _ end: PhysicsPose) -> PhysicsBounds {
        let collider = bodies[index].collider, radius = properties[index].radius
        guard start != end else { return collider.bounds(start) }
        if radius.isFinite, abs(simd_dot(start.rotation.vector, end.rotation.vector)) < 0.995 {
            return PhysicsBounds(lower: simd_min(start.position, end.position), upper: simd_max(start.position, end.position)).expanded(by: radius)
        }
        // In between, a small turn reaches past both ends by next to nothing.
        return collider.bounds(start).union(collider.bounds(end)).expanded(by: radius.isFinite ? 0.005 * radius : 0)
    }

    // MARK: Neighbours

    mutating func updatePairs(starts: [PhysicsPose], ends: [PhysicsPose]) {
        for index in bodies.indices {
            if let known = broad.bounds[index] {
                guard starts[index] != ends[index] else { continue }
                let swept = sweptBounds(index, starts[index], ends[index])
                if all(known.lower .<= swept.lower), all(swept.upper .<= known.upper) { continue }
            }
            let swept = sweptBounds(index, starts[index], ends[index])
            let size = properties[index].radius.isFinite ? properties[index].radius : 0
            let room = properties[index].inverseMass > 0 || starts[index] != ends[index]
                ? 0.1 * size + 2 * simd_length(ends[index].position - starts[index].position) : 0.02 * size
            broad.bounds[index] = swept.expanded(by: room)
            broad.isDirty = true
        }
        guard broad.isDirty else { return }
        broad.isDirty = false

        let bounds = broad.bounds.map { $0! }
        // Sweep along the axis on which the moving bodies are spread the most.
        var sum = SIMD3<Double>.zero, squares = SIMD3<Double>.zero, count = 0.0
        for index in bodies.indices where properties[index].inverseMass > 0 {
            let p = starts[index].position
            sum += p; squares += p * p; count += 1
        }
        let spread = squares - sum * sum / max(count, 1)
        let axis = spread.x >= spread.y && spread.x >= spread.z ? 0 : spread.y >= spread.z ? 1 : 2
        let order = bodies.indices.sorted { a, b in
            let x = bounds[a].lower[axis], y = bounds[b].lower[axis]
            return x == y ? a < b : x < y
        }
        let sorted = order.map { bounds[$0] }
        var keys = [UInt64]()
        keys.reserveCapacity(pairs.count + 64)
        for i in order.indices {
            let one = sorted[i], end = one.upper[axis], a = order[i]
            var j = i + 1
            while j < sorted.count, sorted[j].lower[axis] <= end {
                if one.overlaps(sorted[j]), mayCollide(a, order[j]) { keys.append(RigidPair.key(a, order[j])) }
                j += 1
            }
        }
        keys.sort()

        var next = [RigidPair]()
        next.reserveCapacity(keys.count)
        var old = 0
        for key in keys {
            while old < pairs.count, pairs[old].key < key { old += 1 }
            if old < pairs.count, pairs[old].key == key {
                next.append(pairs[old])
            } else {
                let a = Int32(truncatingIfNeeded: key >> 32), b = Int32(truncatingIfNeeded: key)
                next.append(RigidPair(a: a, b: b, normalInA: properties[Int(a)].inverseMass == 0))
            }
        }
        pairs = next
    }

    // MARK: Manifolds

    mutating func collide(starts: [PhysicsPose], ends: [PhysicsPose], dt: Double) {
        var busy = [Int]()
        for index in pairs.indices {
            let a = Int(pairs[index].a), b = Int(pairs[index].b)
            let isActive = [a, b].contains { properties[$0].inverseMass > 0 ? !current[$0].isAsleep : starts[$0] != ends[$0] }
            if pairs[index].isNew || isActive { busy.append(index) }
        }
        // Every pair writes only its own slot, so the result does not depend on the threads.
        let world = self
        var updated = [RigidPair?](repeating: nil, count: busy.count)
        updated.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let slots = buffer
            let list = busy
            let work: @Sendable (Int) -> Void = { slots[$0] = world.updated(world.pairs[list[$0]], starts: starts, ends: ends) }
            let size = 16
            if list.count < 4 * size {
                for i in list.indices { work(i) }
            } else {
                DispatchQueue.concurrentPerform(iterations: (list.count + size - 1) / size) { chunk in
                    for i in chunk * size..<min(chunk * size + size, list.count) { work(i) }
                }
            }
        }
        for (slot, index) in busy.enumerated() { if let pair = updated[slot] { pairs[index] = pair } }
        guard !overlapping.isEmpty else { return }
        for index in pairs.indices {
            guard let allowed = overlapping[pairs[index].key] else { continue }
            let pair = pairs[index], a = starts[Int(pair.a)], b = starts[Int(pair.b)]
            let isDeep = pair.manifolds.contains { manifold in
                let normal = pair.worldNormal(manifold, starts)
                return pair.points[manifold.first..<manifold.first + manifold.count].contains {
                    simd_dot(a.point($0.localA) - b.point($0.localB), normal) > allowed
                }
            }
            if isDeep {
                pairs[index].clear()
            } else {
                overlapping[pairs[index].key] = nil
            }
        }
    }

    private func updated(_ old: RigidPair, starts: [PhysicsPose], ends: [PhysicsPose]) -> RigidPair {
        var pair = old
        let a = Int(pair.a), b = Int(pair.b)
        pair.dropImpact()
        let start = starts[a].relative(to: starts[b])
        let travel = travel(a, b, starts: starts, ends: ends)
        let thickness = min(properties[a].thickness, properties[b].thickness)
        pair.isFast = travel > 0.25 * thickness
        let base = min(0.01, 0.1 * thickness)
        let margin = base + min(travel, 0.25 * thickness)

        // Pairs that rest keep their manifolds. The points move with the bodies, so depths stay exact.
        let tolerance = min(2e-4, 0.002 * thickness)
        let isKept = !pair.isNew && margin <= pair.margin
            && simd_distance_squared(start.position, pair.relative.position) < tolerance * tolerance
            && abs(simd_dot(start.rotation.vector, pair.relative.rotation.vector)) > 1 - 2.5e-7
        if !isKept {
            pair.isNew = false
            pair.relative = start
            pair.margin = margin * 1.5
            let found = bodies[a].collider.contacts(starts[a], with: bodies[b].collider, starts[b], margin: pair.margin)
            pair.replace(with: found, starts[a], starts[b], size: thickness)
        }
        if pair.isFast, let impact = impact(a, b, starts: starts, ends: ends, isDeepOnly: false), impact.fraction > 0 {
            let known = pair.manifolds.count
            for manifold in impact.manifolds { pair.append(manifold, impact.poseA, impact.poseB) }
            pair.impactManifolds = pair.manifolds.count - known
        }
        let nearly = min(0.002, 0.02 * thickness)
        pair.isTouching = pair.manifolds.contains { manifold in
            let normal = pair.worldNormal(manifold, starts)
            return pair.points[manifold.first..<manifold.first + manifold.count].contains { point in
                let gap = simd_dot(starts[b].point(point.localB) - starts[a].point(point.localA), normal)
                let after = simd_dot(ends[b].point(point.localB) - ends[a].point(point.localA), normal)
                return min(gap, after) < nearly
            }
        }
        return pair
    }

    // MARK: Fast bodies

    struct Impact {
        var fraction: Double
        /// Where the bodies are at that moment.
        var poseA: PhysicsPose
        var poseB: PhysicsPose
        var manifolds: [PhysicsManifold]
    }

    /// No two points of the bodies move further against each other than this.
    private func travel(_ a: Int, _ b: Int, starts: [PhysicsPose], ends: [PhysicsPose]) -> Double {
        let sweepA = RigidSweep(from: starts[a], to: ends[a]), sweepB = RigidSweep(from: starts[b], to: ends[b])
        let slide = simd_length(sweepA.motion - sweepB.motion)
        let world = slide + spin(a, b, sweepA, sweepB, simd_distance(starts[a].position, starts[b].position) + slide)
        // Bodies that ride on a turning one hardly move against it.
        let (m, s) = properties[a].radius.isFinite ? (a, b) : (b, a)
        guard world > 0, simd_length(s == a ? sweepA.turn : sweepB.turn) < 0.5 else { return world }
        return min(world, RigidSweep(from: starts[m].relative(to: starts[s]), to: ends[m].relative(to: ends[s])).travel(radius: properties[m].radius))
    }

    /// How far turning alone can bring two bodies together that are no further apart than `distance`.
    private func spin(_ a: Int, _ b: Int, _ sweepA: RigidSweep, _ sweepB: RigidSweep, _ distance: Double) -> Double {
        // Only places where the other body can be count, so an endless or very large body may turn as well.
        let x = simd_length(sweepA.turn), y = simd_length(sweepB.turn), ra = properties[a].radius, rb = properties[b].radius
        return (x > 0 ? x * min(ra, distance + rb) : 0) + (y > 0 ? y * min(rb, distance + ra) : 0)
    }

    /// The first moment at which two moving shapes meet, by steps that can never jump over a surface: a gap cannot
    /// close faster than the bodies approach along its normal. `isDeepOnly` ignores contact that hardly goes deeper.
    func impact(_ a: Int, _ b: Int, starts: [PhysicsPose], ends: [PhysicsPose], isDeepOnly: Bool) -> Impact? {
        let sweepA = RigidSweep(from: starts[a], to: ends[a]), sweepB = RigidSweep(from: starts[b], to: ends[b])
        let motion = sweepA.motion - sweepB.motion, slide = simd_length(motion)
        // A ball around one shape finds most misses and gives a head start.
        let isSwapped = !properties[a].radius.isFinite || bodies[a].collider.isSurface
        let (m, s) = isSwapped ? (b, a) : (a, b)
        guard properties[m].radius.isFinite else { return nil }
        let turning = simd_length(isSwapped ? sweepA.turn : sweepB.turn)
        let reach = simd_distance(starts[a].position, starts[b].position) + slide + properties[m].radius
        let ball = properties[m].radius * 1.001 + (turning > 0 ? turning * min(properties[s].radius, reach) : 0)
        var t = 0.0
        if bodies[s].collider.closest(to: starts[m].position, starts[s], limit: ball) == nil {
            guard let first = bodies[s].collider.cast(from: starts[m].position, motion: isSwapped ? -motion : motion, radius: ball, starts[s]) else { return nil }
            t = first.fraction.isFinite ? simd_clamp(first.fraction, 0, 1) : 0
        }
        let thickness = min(properties[a].thickness, properties[b].thickness)
        let target = min(1e-3, 0.02 * thickness), deep = isDeepOnly ? 0.25 * thickness : target
        for turn in 0..<48 {
            let poseA = sweepA.pose(at: t), poseB = sweepB.pose(at: t), left = 1 - t
            let spin = spin(a, b, sweepA, sweepB, simd_distance(poseA.position, poseB.position) + slide * left)
            let found = bodies[a].collider.contacts(poseA, with: bodies[b].collider, poseB, margin: (slide + spin) * left + 2 * target)
            guard !found.isEmpty else { return nil }
            var advance = Double.infinity, hits = [PhysicsManifold]()
            for manifold in found {
                guard let gap = manifold.points.lazy.map({ -$0.depth }).min() else { continue }
                let approach = simd_dot(motion, manifold.normal) + spin
                guard approach > 0 else { continue }
                if gap > target {
                    advance = min(advance, (gap - 0.5 * target) / approach)
                    continue
                }
                func speed(_ point: PhysicsContactPoint) -> Double {
                    simd_dot(motion + simd_cross(sweepA.turn, point.position - poseA.position)
                        - simd_cross(sweepB.turn, point.position - poseB.position), manifold.normal)
                }
                if hasPieces {
                    // Pieces spin fast. A corner that is still on its way must not count as if it touched, or a piece that
                    // rolls over the ground would be held where it is for ever.
                    var isHit = false
                    for point in manifold.points {
                        if -point.depth > target {
                            advance = min(advance, max(-point.depth / approach, 1.0 / 32))
                        } else if speed(point) * left > deep {
                            isHit = true
                        }
                    }
                    if isHit { hits.append(manifold) } else { advance = min(advance, 1.0 / 32) }
                    continue
                }
                if (manifold.points.lazy.map(speed).max() ?? 0) * left > deep { hits.append(manifold) } else { advance = min(advance, 1.0 / 32) }
            }
            if !hits.isEmpty { return Impact(fraction: t, poseA: poseA, poseB: poseB, manifolds: hits) }
            // Too many small steps: stopping early is safe, going on is not.
            if turn == 47 { return Impact(fraction: t, poseA: poseA, poseB: poseB, manifolds: isDeepOnly ? [] : found) }
            t += max(advance, 1e-4)
            if t >= 1 { return nil }
        }
        return nil
    }

    /// Gives bodies that joints connect the same number, leaving out held ones.
    private func assemblies() -> [Int] {
        var group = Array(bodies.indices)
        func root(_ index: Int) -> Int {
            var i = index
            while group[i] != i {
                group[i] = group[group[i]]
                i = group[i]
            }
            return i
        }
        for joint in joints {
            guard let second = joint.second, properties[joint.first].inverseMass > 0, properties[second].inverseMass > 0 else { continue }
            let (x, y) = (root(joint.first), root(second))
            if x != y { group[max(x, y)] = min(x, y) }
        }
        return group.indices.map(root)
    }

    /// Bodies that would still end up inside or behind something, because an impact changed their way, stop where they
    /// meet it. Their speed stays, so the next step solves the contact.
    mutating func stopFastBodies(starts: [PhysicsPose]) {
        var ends = current.map(\.pose)
        for index in targets.indices { if let target = targets[index] { ends[index] = target } }
        var candidates = [UInt64]()
        var isQuick = [Bool](repeating: false, count: bodies.count)
        for index in bodies.indices where properties[index].inverseMass > 0 && !current[index].isAsleep {
            let sweep = RigidSweep(from: starts[index], to: ends[index])
            guard sweep.travel(radius: properties[index].radius) > 0.25 * properties[index].thickness else { continue }
            isQuick[index] = true
            let swept = sweptBounds(index, starts[index], ends[index])
            if let known = broad.bounds[index], all(known.lower .<= swept.lower), all(swept.upper .<= known.upper) { continue }
            // An impact threw it out of the space that was searched for neighbours.
            for other in bodies.indices where other != index && mayCollide(index, other) {
                if let bounds = broad.bounds[other], bounds.overlaps(swept) { candidates.append(RigidPair.key(index, other)) }
            }
        }
        for pair in pairs where pair.isFast || isQuick[Int(pair.a)] || isQuick[Int(pair.b)] { candidates.append(pair.key) }
        guard !candidates.isEmpty else { return }
        candidates = Array(Set(candidates.filter { overlapping[$0] == nil })).sorted()
        let assembly = joints.isEmpty ? [] : assemblies()
        for _ in 0..<4 {
            var isChanged = false
            for key in candidates {
                let a = Int(key >> 32), b = Int(key & 0xffff_ffff)
                guard let hit = impact(a, b, starts: starts, ends: ends, isDeepOnly: true) else { continue }
                let isFree = (properties[a].inverseMass > 0, properties[b].inverseMass > 0)
                // Joined bodies stop at the same moment, or the joint would be torn open for one step.
                for (body, moves) in [(a, isFree.0), (b, isFree.1)] where moves && !assembly.isEmpty {
                    for other in assembly.indices where assembly[other] == assembly[body] && other != a && other != b
                        && properties[other].inverseMass > 0 {
                        ends[other] = RigidSweep(from: starts[other], to: ends[other]).pose(at: hit.fraction)
                    }
                }
                if isFree.0, isFree.1 {
                    ends[a] = RigidSweep(from: starts[a], to: ends[a]).pose(at: hit.fraction)
                    ends[b] = RigidSweep(from: starts[b], to: ends[b]).pose(at: hit.fraction)
                } else if isFree.0 {
                    ends[a] = ends[b].placing(hit.poseA.relative(to: hit.poseB))
                } else {
                    ends[b] = ends[a].placing(hit.poseB.relative(to: hit.poseA))
                }
                isChanged = true
            }
            guard isChanged else { break }
        }
        for index in current.indices where properties[index].inverseMass > 0 && !current[index].isAsleep {
            current[index].pose = PhysicsPose(position: ends[index].position, rotation: RigidMath.normalized(ends[index].rotation))
        }
    }
}

extension RigidPair {
    func worldNormal(_ manifold: RigidManifold, _ poses: [PhysicsPose]) -> SIMD3<Double> {
        poses[Int(normalInA ? a : b)].rotation.act(manifold.normal)
    }

    mutating func clear() {
        manifolds.removeAll()
        points.removeAll()
        impactManifolds = 0
        isTouching = false
        isNew = true
    }

    mutating func dropImpact() {
        guard impactManifolds > 0 else { return }
        manifolds.removeLast(impactManifolds)
        points.removeLast(points.count - (manifolds.last.map { $0.first + $0.count } ?? 0))
        impactManifolds = 0
    }

    mutating func append(_ manifold: PhysicsManifold, _ poseA: PhysicsPose, _ poseB: PhysicsPose) {
        let length = simd_length(manifold.normal)
        guard length > 0.5, length.isFinite else { return }
        let normal = manifold.normal / length
        let first = points.count
        for point in manifold.points where point.depth.isFinite && simd_length(point.position).isFinite {
            points.append(RigidContactPoint(localA: poseA.local(point.position + normal * (point.depth / 2)),
                                            localB: poseB.local(point.position - normal * (point.depth / 2)), feature: point.feature))
        }
        guard points.count > first else { return }
        manifolds.append(RigidManifold(normal: (normalInA ? poseA : poseB).rotation.inverse.act(normal), first: first, count: points.count - first))
    }

    /// Takes new manifolds and hands the impulses of the old points to the same features.
    mutating func replace(with found: [PhysicsManifold], _ poseA: PhysicsPose, _ poseB: PhysicsPose, size: Double) {
        let old = points, oldManifolds = manifolds
        manifolds.removeAll(keepingCapacity: true)
        points.removeAll(keepingCapacity: true)
        for manifold in found { append(manifold, poseA, poseB) }
        guard !old.isEmpty else { return }
        var isUsed = [Bool](repeating: false, count: old.count)
        let near = 0.1 * (size.isFinite ? size : 0)
        for manifold in manifolds {
            for index in manifold.first..<manifold.first + manifold.count {
                var best: Int?, distance = near * near
                for candidate in oldManifolds where simd_dot(candidate.normal, manifold.normal) > 0.9 {
                    for k in candidate.first..<candidate.first + candidate.count where !isUsed[k] {
                        if old[k].feature == points[index].feature { best = k; distance = -1; break }
                        let d = simd_distance_squared(old[k].localA, points[index].localA)
                        if d < distance { (best, distance) = (k, d) }
                    }
                    if distance < 0 { break }
                }
                guard let best else { continue }
                isUsed[best] = true
                points[index].normalImpulse = old[best].normalImpulse
                points[index].tangentImpulse = old[best].tangentImpulse
                points[index].isLoaded = old[best].isLoaded
            }
        }
    }
}
