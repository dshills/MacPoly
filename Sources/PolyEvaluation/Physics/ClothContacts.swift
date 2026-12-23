import Foundation
import simd

/// A place on the cloth that must stay on one side of a plane for the next short while.
struct ClothContact: Sendable {
    /// The point itself, or the point count plus the triangle.
    var element: Int32
    var obstacle: Int32
    var corners: SIMD3<Int32>
    /// Shares of the three corners. A single point uses the first only.
    var shares: SIMD3<Double>
    /// The plane at the start and end of the interval. It moves with the obstacle.
    var from: SIMD3<Double>
    var to: SIMD3<Double>
    var normalFrom: SIMD3<Double>
    var normalTo: SIMD3<Double>
    /// Distance to keep.
    var gap: Double
    /// Part of the way to the gap that was missing from the start. Moving it must not count as speed.
    var ease: Double
    var friction: Double
    /// Set while solving: whether it pushed, and the speed to leave with.
    var isPushing = false
    var leaving = 0.0
}

/// A point of the cloth near one of its own triangles.
struct ClothSelfContact: Sendable {
    var point: Int32
    var triangle: Int32
    var shares: SIMD3<Double>
    /// From the triangle to the point.
    var normal: SIMD3<Double>
    var gap: Double
    var ease: Double
    /// Whether the point is on the front of the triangle, for contacts away from its border.
    var side: Int8
    var isPushing = false
}

struct ClothPair: Sendable {
    var point: Int32
    var triangle: Int32
    var gap: Double
}

/// Lets work on separate ranges write to one buffer.
struct ClothShared<T>: @unchecked Sendable {
    let base: UnsafeMutablePointer<T>
    init(_ base: UnsafeMutablePointer<T>) { self.base = base }
    subscript(i: Int) -> T {
        get { base[i] }
        nonmutating _modify { yield &base[i] }
    }
}

enum ClothParallel {
    /// Results in the order of the ranges, whatever the number of threads. `body` must only read shared data.
    static func collect<T: Sendable>(_ count: Int, grain: Int, _ body: @Sendable (Range<Int>, inout [T]) -> Void) -> [T] {
        let chunks = (count + grain - 1) / grain
        if chunks <= 1 {
            var result = [T]()
            if count > 0 { body(0..<count, &result) }
            return result
        }
        var parts = [[T]](repeating: [], count: chunks)
        parts.withUnsafeMutableBufferPointer { buffer in
            let shared = ClothShared(buffer.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: chunks) { k in
                body(k * grain..<min(count, (k + 1) * grain), &shared[k])
            }
        }
        var result = [T]()
        result.reserveCapacity(parts.reduce(0) { $0 + $1.count })
        for part in parts { result += part }
        return result
    }
}

/// An obstacle during one interval.
struct ClothTarget: Sendable {
    var index: Int32
    var collider: any PhysicsCollider
    var from: PhysicsPose
    var to: PhysicsPose
    var box: PhysicsBounds
    var friction: Double
    var isMoving: Bool
    /// The most that the motion moves anything on or near the obstacle.
    var travel: Double

    /// Where a point that is fixed to the obstacle ends up.
    @inline(__always)
    func carry(_ p: SIMD3<Double>) -> SIMD3<Double> { isMoving ? to.point(from.local(p)) : p }
    @inline(__always)
    func turn(_ n: SIMD3<Double>) -> SIMD3<Double> { isMoving ? to.rotation.act(from.rotation.inverse.act(n)) : n }
}

/// The highest of several planes over a triangle.
struct ClothFloor {
    /// Height at the first corner, and how it changes toward the second and third.
    private var planes = [SIMD3<Double>]()

    mutating func add(_ height: Double, _ u: Double, _ v: Double) { planes.append([height, u, v]) }

    /// Its lowest height, and the shares of the second and third corner there.
    func lowest() -> (Double, Double, Double) {
        var best = (Double.infinity, 0.0, 0.0)
        for (i, plane) in planes.enumerated() {
            func height(_ p: SIMD2<Double>, _ q: SIMD3<Double>) -> Double { q.x + q.y * p.x + q.z * p.y }
            // The part of the triangle where this plane is the highest.
            var area: [SIMD2<Double>] = [[0, 0], [1, 0], [0, 1]]
            for (j, other) in planes.enumerated() where j != i && !area.isEmpty {
                var rest = [SIMD2<Double>]()
                for k in area.indices {
                    let p = area[k], q = area[(k + 1) % area.count]
                    let s = height(p, plane) - height(p, other), t = height(q, plane) - height(q, other)
                    if s >= -1e-12 { rest.append(p) }
                    if (s > 1e-12 && t < -1e-12) || (s < -1e-12 && t > 1e-12) { rest.append(p + (q - p) * (s / (s - t))) }
                }
                area = rest
            }
            for p in area where height(p, plane) < best.0 { best = (height(p, plane), p.x, p.y) }
        }
        return best
    }
}

struct ClothQuery: Sendable {
    var topology: ClothTopology
    var thickness: Double
    var friction: Double
    /// Seconds until contacts are looked for again.
    var time: Double
    var targets: [ClothTarget]
    /// Contacts of the interval before, in order of element, and where those of each element begin.
    var old: [ClothContact]
    var oldStarts: [Int32]
    /// Looks further inside obstacles, for cloth that starts in one.
    var searchDepth: Double
    /// Looks for new touching places from several starts.
    var isThorough: Bool

    private struct Hit {
        var position: SIMD3<Double>
        var normal: SIMD3<Double>
        var distance: Double
    }

    private func closest(_ p: SIMD3<Double>, _ target: ClothTarget, _ limit: Double) -> Hit? {
        guard let s = target.collider.closest(to: p, target.from, limit: limit) else { return nil }
        // The given normal decides inside. Outside, the direction to the point is exact at edges and corners too.
        if s.distance > 1e-9 {
            let away = p - s.position, length = simd_length(away)
            if length > 1e-12 { return .init(position: s.position, normal: away / length, distance: length) }
        }
        return .init(position: s.position, normal: s.normal, distance: s.distance)
    }

    /// Keeps the side of a thin wall that the cloth was on before.
    private func keepSide(_ hit: Hit, _ p: SIMD3<Double>, _ before: ClothContact?) -> Hit {
        guard let before, simd_dot(hit.normal, before.normalTo) < -0.5 else { return hit }
        let distance = simd_dot(p - before.to, before.normalTo)
        guard distance < thickness * 0.5, simd_distance(hit.position, before.to) < 3 * thickness + 2 * abs(distance) else { return hit }
        return .init(position: p - before.normalTo * distance, normal: before.normalTo, distance: distance)
    }

    private func contact(_ element: Int, _ corners: SIMD3<Int32>, _ shares: SIMD3<Double>, _ hit: Hit, _ target: ClothTarget) -> ClothContact {
        // Cloth that is already too close is eased out, so that it does not jump.
        let missing = max(0, thickness - hit.distance)
        let gap = min(thickness, hit.distance + time * (0.5 + 10 * missing))
        return .init(element: Int32(element), obstacle: target.index, corners: corners, shares: shares,
                     from: hit.position, to: target.carry(hit.position), normalFrom: hit.normal, normalTo: target.turn(hit.normal),
                     gap: gap, ease: max(0, gap - hit.distance), friction: (friction * target.friction).squareRoot())
    }

    private func before(_ element: Int, _ obstacle: Int32) -> ClothContact? {
        guard !oldStarts.isEmpty else { return nil }
        for k in Int(oldStarts[element])..<Int(oldStarts[element + 1]) where old[k].obstacle == obstacle { return old[k] }
        return nil
    }

    /// Calls `body` for a few elements at a time, with the obstacles that are within reach of any of them.
    private func batches(_ range: Range<Int>, _ x: ClothShared<SIMD3<Double>>, isPoint: Bool, reach: (Int) -> Double,
                         _ body: (Range<Int>, [ClothTarget]) -> Void) {
        guard targets.count > 3 else { return body(range, targets) }
        for start in stride(from: range.lowerBound, to: range.upperBound, by: 32) {
            let part = start..<min(start + 32, range.upperBound)
            var lower = SIMD3<Double>(repeating: .infinity), upper = -lower, most = 0.0
            func add(_ i: Int) {
                lower = simd_min(lower, x[i])
                upper = simd_max(upper, x[i])
                most = max(most, reach(i))
            }
            for e in part {
                if isPoint { add(e) } else { for k in 0..<3 { add(Int(topology.triangles[e][k])) } }
            }
            lower -= most
            upper += most
            let near = targets.filter { all($0.box.lower - $0.travel .<= upper) && all(lower .<= $0.box.upper + $0.travel) }
            if !near.isEmpty { body(part, near) }
        }
    }

    func points(_ range: Range<Int>, _ x: ClothShared<SIMD3<Double>>, _ v: ClothShared<SIMD3<Double>>, _ out: inout [ClothContact]) {
        batches(range, x, isPoint: true, reach: { 1.25 * thickness + 1.3 * simd_length(v[$0]) * time }) { points($0, $1, x, v, &out) }
    }

    /// Touching places inside triangles, so that corners, edges and poles hold up coarse cloth.
    func triangles(_ range: Range<Int>, _ x: ClothShared<SIMD3<Double>>, _ v: ClothShared<SIMD3<Double>>, _ out: inout [ClothContact]) {
        batches(range, x, isPoint: false, reach: { 1.25 * thickness + 1.3 * simd_length(v[$0]) * time }) { triangles($0, $1, x, v, &out) }
    }

    /// Sweeps points that moved far along their way, in case they went through something that no contact stood for.
    /// Gives where they stop and how fast they may go on.
    func escapes(_ range: Range<Int>, from: ClothShared<SIMD3<Double>>, _ x: ClothShared<SIMD3<Double>>, _ v: ClothShared<SIMD3<Double>>,
                 _ out: inout [(point: Int, position: SIMD3<Double>, velocity: SIMD3<Double>)]) {
        let radius = thickness * 0.5
        batches(range, x, isPoint: true, reach: { radius + simd_distance(from[$0], x[$0]) }) { part, targets in
            for i in part where topology.weight[i] > 0 {
                var end = x[i], speed = v[i], isCaught = false
                for target in targets {
                    let start = target.carry(from[i]), motion = end - start
                    guard simd_length_squared(motion) > radius * radius else { continue }
                    let lower = simd_min(start, end) - radius, upper = simd_max(start, end) + radius
                    guard all(upper .>= target.box.lower), all(lower .<= target.box.upper),
                          let hit = target.collider.cast(from: start, motion: motion, radius: radius, target.to) else { continue }
                    guard simd_dot(motion, hit.normal) < 0, hit.fraction < 1, hit.fraction > 0 else { continue }
                    end = start + motion * hit.fraction
                    let surface = target.isMoving ? end - target.from.point(target.to.local(end)) : .zero
                    let into = simd_dot(speed - surface / time, hit.normal)
                    if into < 0 { speed -= hit.normal * into }
                    isCaught = true
                }
                if isCaught { out.append((i, end, speed)) }
            }
        }
    }

    private func points(_ range: Range<Int>, _ targets: [ClothTarget], _ x: ClothShared<SIMD3<Double>>, _ v: ClothShared<SIMD3<Double>>, _ out: inout [ClothContact]) {
        let slack = thickness * 0.25
        for i in range where topology.weight[i] > 0 {
            let p = x[i], motion = v[i] * time
            let reach = thickness + slack + 1.3 * simd_length(motion)
            for target in targets {
                if target.box.lower.x > p.x + reach { break }
                guard all(p + reach .>= target.box.lower), all(p - reach .<= target.box.upper) else { continue }
                let relative = simd_length(motion - (target.carry(p) - p))
                let last = before(i, target.index)
                let depth = last.map { max(0, -simd_dot(p - $0.to, $0.normalTo)) } ?? searchDepth
                let limit = thickness + slack + 1.3 * relative + depth
                guard var hit = closest(p, target, limit) else { continue }
                hit = keepSide(hit, p, last)
                if hit.distance > thickness + slack + 1.3 * relative { continue }
                out.append(contact(i, .init(repeating: Int32(i)), [1, 0, 0], hit, target))
            }
        }
    }

    private func triangles(_ range: Range<Int>, _ targets: [ClothTarget], _ x: ClothShared<SIMD3<Double>>, _ v: ClothShared<SIMD3<Double>>,
                           _ out: inout [ClothContact]) {
        let slack = thickness * 0.25, count = topology.rest.count
        for t in range {
            let tri = topology.triangles[t], i = Int(tri.x), j = Int(tri.y), k = Int(tri.z)
            guard topology.weight[i] + topology.weight[j] + topology.weight[k] > 0 else { continue }
            let a = x[i], b = x[j], c = x[k]
            let cross = simd_cross(b - a, c - a), area = simd_length(cross)
            let longest = max(simd_distance(a, b), simd_distance(b, c), simd_distance(c, a))
            guard area > 1e-9 * longest * longest else { continue }
            let plane = cross / area
            let speed = max(simd_length(v[i]), simd_length(v[j]), simd_length(v[k]))
            let reach = thickness + slack + 1.3 * speed * time
            let lower = simd_min(simd_min(a, b), c) - reach, upper = simd_max(simd_max(a, b), c) + reach
            let center = (a + b + c) / 3
            let radius = max(simd_distance(a, center), simd_distance(b, center), simd_distance(c, center))
            for target in targets {
                if target.box.lower.x > upper.x { break }
                guard all(upper .>= target.box.lower), all(lower .<= target.box.upper) else { continue }
                let moved = target.isMoving
                    ? max(simd_distance(target.carry(a), a), simd_distance(target.carry(b), b), simd_distance(target.carry(c), c)) : 0
                let near = reach + 1.3 * moved
                let limit = near + radius + searchDepth
                let element = count + t
                var kept = [(SIMD3<Double>, Hit)]()
                func at(_ s: SIMD3<Double>) -> SIMD3<Double> { a * s.x + b * s.y + c * s.z }
                func add(_ shares: SIMD3<Double>, _ hit: Hit) {
                    guard hit.distance < near, shares.max() < 0.98, kept.count < 6 else { return }
                    let p = at(shares)
                    for other in kept where simd_distance(at(other.0), p) < 0.2 * longest { return }
                    kept.append((shares, hit))
                }
                // Places that touched before keep touching while others are found, which holds a triangle at several corners.
                var best: (SIMD3<Double>, Hit)?
                var held = [(SIMD3<Double>, Hit)]()
                if !oldStarts.isEmpty {
                    for q in Int(oldStarts[element])..<Int(oldStarts[element + 1]) where old[q].obstacle == target.index {
                        let p = at(old[q].shares)
                        guard var hit = closest(p, target, limit) else { continue }
                        hit = keepSide(hit, p, old[q])
                        held.append((old[q].shares, hit))
                        if hit.distance < best?.1.distance ?? .infinity { best = held.last }
                    }
                }
                let isNew = best == nil
                if isNew || isThorough {
                    guard let hit = closest(center, target, limit) else { continue }
                    if hit.distance < best?.1.distance ?? .infinity { best = (.init(repeating: 1.0 / 3), hit) }
                    if isThorough, target.collider.isSurface, longest > 2 * thickness {
                        for corner in 0..<3 {
                            var shares = SIMD3<Double>(repeating: 0.2)
                            shares[corner] = 0.6
                            if let hit = closest(at(shares), target, limit), hit.distance < best!.1.distance { best = (shares, hit) }
                        }
                    }
                }
                guard let start = best else { continue }
                // Walk along the triangle to the place that is closest or deepest. The step follows from how the slope changes.
                func descend(_ start: (SIMD3<Double>, Hit), _ rounds: Int) -> (SIMD3<Double>, Hit) {
                    var found = start, current = start
                    var p = at(current.0)
                    var slope = current.1.normal - plane * simd_dot(current.1.normal, plane)
                    var step = 0.0
                    for round in 0..<rounds {
                        guard simd_length_squared(slope) > 1e-6 else { break }
                        let goal = round > 0 ? p - slope * step
                            : current.1.distance > 0 ? current.1.position : p - slope * (0.5 * longest)
                        let shares = ClothMath.closest(goal, a, b, c)
                        let next = at(shares), moved = next - p
                        guard simd_length(moved) > 2e-3 * longest, let hit = closest(next, target, limit) else { break }
                        let newSlope = hit.normal - plane * simd_dot(hit.normal, plane)
                        let bend = simd_dot(moved, newSlope - slope)
                        step = bend > 1e-12 * longest ? min(simd_length_squared(moved) / bend, 2 * longest) : 2 * longest
                        current = (shares, hit)
                        p = next
                        slope = newSlope
                        if hit.distance < found.1.distance { found = current }
                    }
                    return found
                }
                let isLarge = longest > 10 * thickness
                let found = descend(start, isNew ? 8 : 3)
                if isLarge {
                    // Descending gets lost along the edge of a box. Around a convex shape each look also tells how close
                    // every other place can be at best, so the next look goes where that is least.
                    var looks = [(SIMD3<Double>, Hit)](), floor = ClothFloor()
                    func look(_ shares: SIMD3<Double>, _ hit: Hit) {
                        looks.append((shares, hit))
                        let p = at(shares), n = hit.normal
                        floor.add(hit.distance + simd_dot(n, a - p), simd_dot(n, b - a), simd_dot(n, c - a))
                    }
                    look(start.0, start.1)
                    look(found.0, found.1)
                    for other in held { look(other.0, other.1) }
                    var least = min(start.1.distance, found.1.distance)
                    for _ in 0..<12 {
                        let (bound, u, v) = floor.lowest()
                        guard bound < near, bound < least - 0.05 * thickness,
                              let hit = closest(at([1 - u - v, u, v]), target, limit) else { break }
                        look([1 - u - v, u, v], hit)
                        least = min(least, hit.distance)
                    }
                    looks.sort { $0.1.distance < $1.1.distance }
                    for other in looks { add(other.0, other.1) }
                } else { add(found.0, found.1) }
                if isLarge, !kept.isEmpty {
                    // A large triangle can lie on a long edge or on several corners. Starts in each of its corners find them.
                    for corner in 0..<3 {
                        var shares = SIMD3<Double>(repeating: 0.1)
                        shares[corner] = 0.8
                        guard let hit = closest(at(shares), target, limit) else { continue }
                        let other = descend((shares, hit), 6)
                        add(other.0, other.1)
                    }
                }
                for other in held { add(other.0, other.1) }
                for (shares, hit) in kept { out.append(contact(element, tri, shares, hit, target)) }
            }
        }
    }
}

/// Places sorted by a hash of the cell they lie in.
struct ClothGrid: Sendable {
    private var width: Double
    private var mask: UInt64
    private var starts: [Int32]
    private var items: [Int32]
    private var cells: [SIMD3<Int64>]

    init(_ count: Int, width: Double, _ place: (Int) -> SIMD3<Double>) {
        self.width = width
        var size = 1024
        while size < count * 2 { size *= 2 }
        mask = UInt64(size - 1)
        starts = .init(repeating: 0, count: size + 1)
        items = .init(repeating: 0, count: count)
        cells = .init(repeating: .zero, count: count)
        var slots = [Int32](repeating: 0, count: count)
        for i in 0..<count {
            cells[i] = cell(place(i))
            let s = slot(cells[i])
            slots[i] = Int32(s)
            starts[s + 1] += 1
        }
        for s in 0..<size { starts[s + 1] += starts[s] }
        var fill = starts
        for i in 0..<count { let s = Int(slots[i]); items[Int(fill[s])] = Int32(i); fill[s] += 1 }
    }

    @inline(__always)
    private func cell(_ p: SIMD3<Double>) -> SIMD3<Int64> {
        .init(Int64(floor(p.x / width)), Int64(floor(p.y / width)), Int64(floor(p.z / width)))
    }

    @inline(__always)
    private func slot(_ c: SIMD3<Int64>) -> Int {
        var h = UInt64(bitPattern: c.x) &* 0x9E37_79B9_7F4A_7C15
        h = (h ^ (h >> 32) ^ UInt64(bitPattern: c.y)) &* 0xC2B2_AE3D_27D4_EB4F
        h = (h ^ (h >> 32) ^ UInt64(bitPattern: c.z)) &* 0x1656_67B1_9E37_79F9
        return Int((h ^ (h >> 32)) & mask)
    }

    /// Calls `body` once for every item in the cells of a box. Some lie outside the box itself.
    @inline(__always)
    func visit(_ lower: SIMD3<Double>, _ upper: SIMD3<Double>, _ body: (Int) -> Void) {
        let from = cell(lower), to = cell(upper), span = to &- from &+ 1
        if Double(span.x) * Double(span.y) * Double(span.z) > Double(items.count) {
            for i in items.indices { body(i) }
            return
        }
        for x in from.x...to.x { for y in from.y...to.y { for z in from.z...to.z {
            let here = SIMD3(x, y, z), s = slot(here)
            for k in Int(starts[s])..<Int(starts[s + 1]) where cells[Int(items[k])] == here { body(Int(items[k])) }
        } } }
    }
}

/// An edge that goes through a triangle.
struct ClothCrossing: Sendable {
    var link: Int32
    var triangle: Int32
    /// Share of the edge's second point at the crossing.
    var along: Double
    var shares: SIMD3<Double>
}

/// Finds points near triangles of the same cloth.
struct ClothSelfQuery: Sendable {
    var topology: ClothTopology
    var thickness: Double

    static let maximumPairs = 8_000_000

    /// Pairs that can touch within `time`, as long as no two parts come closer by more than `farthest`.
    func pairs(_ x: ClothShared<SIMD3<Double>>, _ v: ClothShared<SIMD3<Double>>, time: Double, farthest: Double) -> [ClothPair] {
        let count = topology.rest.count, reach = 1.3 * thickness + farthest
        let width = max(reach * 2, topology.spacing * 1.5, 1e-6)
        let grid = ClothGrid(count, width: width) { x[$0] }
        return ClothParallel.collect(topology.triangles.count, grain: 512) { range, out in
            for t in range {
                if out.count > Self.maximumPairs { return }
                let tri = topology.triangles[t], i = Int(tri.x), j = Int(tri.y), k = Int(tri.z)
                let a = x[i], b = x[j], c = x[k]
                let isFixed = topology.weight[i] + topology.weight[j] + topology.weight[k] == 0
                let lower = simd_min(simd_min(a, b), c) - reach, upper = simd_max(simd_max(a, b), c) + reach
                func test(_ n: Int) {
                    let p = x[n]
                    guard all(p .>= lower), all(p .<= upper), n != i, n != j, n != k, !(isFixed && topology.weight[n] == 0) else { return }
                    let s = ClothMath.closest(p, a, b, c)
                    let distance = simd_distance(p, a * s.x + b * s.y + c * s.z)
                    let motion = 1.5 * simd_distance(v[n], v[i] * s.x + v[j] * s.y + v[k] * s.z) * time
                    guard distance < min(reach, 1.3 * thickness + motion) else { return }
                    // What starts closer than the thickness may stay as close as it is.
                    let ra = topology.rest[i], rb = topology.rest[j], rc = topology.rest[k], rp = topology.rest[n]
                    let r = ClothMath.closest(rp, ra, rb, rc)
                    let resting = simd_distance(rp, ra * r.x + rb * r.y + rc * r.z)
                    let gap = min(thickness, 0.75 * resting)
                    if gap > 0, distance < 1.3 * gap + motion { out.append(.init(point: Int32(n), triangle: Int32(t), gap: gap)) }
                }
                grid.visit(lower, upper, test)
            }
        }
    }

    /// Where the cloth goes through itself. Only the first `edges` links are edges of the mesh.
    func crossings(_ x: ClothShared<SIMD3<Double>>, edges: Int) -> [ClothCrossing] {
        guard edges > 0 else { return [] }
        var longest = 0.0
        for link in topology.links[0..<edges] { longest = max(longest, simd_distance_squared(x[Int(link.a)], x[Int(link.b)])) }
        let half = longest.squareRoot() / 2
        let grid = ClothGrid(edges, width: max(half * 2, 1e-6)) { (x[Int(topology.links[$0].a)] + x[Int(topology.links[$0].b)]) / 2 }
        return ClothParallel.collect(topology.triangles.count, grain: 512) { range, out in
            for t in range {
                let tri = topology.triangles[t]
                let a = x[Int(tri.x)], b = x[Int(tri.y)], c = x[Int(tri.z)], n = simd_cross(b - a, c - a), size = simd_length_squared(n)
                guard size > 1e-30 else { continue }
                let lower = simd_min(simd_min(a, b), c), upper = simd_max(simd_max(a, b), c)
                grid.visit(lower - half, upper + half) { q in
                    let link = topology.links[q], from = x[Int(link.a)], to = x[Int(link.b)]
                    guard all(simd_max(from, to) .>= lower), all(simd_min(from, to) .<= upper),
                          !any(tri .== link.a), !any(tri .== link.b) else { return }
                    let s = simd_dot(from - a, n), u = simd_dot(to - a, n)
                    guard s * u < 0 else { return }
                    let along = s / (s - u), p = from + (to - from) * along
                    let shares = SIMD3(simd_dot(simd_cross(c - b, p - b), n), simd_dot(simd_cross(a - c, p - c), n), simd_dot(simd_cross(b - a, p - a), n)) / size
                    if shares.min() > 0 { out.append(.init(link: Int32(q), triangle: Int32(t), along: along, shares: shares)) }
                }
            }
        }
    }

    /// `old` is in order of triangle and point, like `pairs` once that is sorted. Tangled places may pass each other.
    func contacts(_ pairs: [ClothPair], _ old: [ClothSelfContact], tangled: [Bool], _ x: ClothShared<SIMD3<Double>>, _ v: ClothShared<SIMD3<Double>>,
                  time: Double) -> [ClothSelfContact] {
        ClothParallel.collect(pairs.count, grain: 4096) { range, out in
            // The contacts of the last interval run along with the pairs.
            var last = 0, end = old.count
            let begin = pairs[range.lowerBound]
            while last < end {
                let middle = (last + end) / 2
                if Self.isBefore(old[middle].triangle, old[middle].point, begin.triangle, begin.point) { last = middle + 1 } else { end = middle }
            }
            for q in range {
                let pair = pairs[q]
                while last < old.count, Self.isBefore(old[last].triangle, old[last].point, pair.triangle, pair.point) { last += 1 }
                let tri = topology.triangles[Int(pair.triangle)], n = Int(pair.point)
                let i = Int(tri.x), j = Int(tri.y), k = Int(tri.z)
                if !tangled.isEmpty, tangled[n], tangled[i] || tangled[j] || tangled[k] { continue }
                let a = x[i], b = x[j], c = x[k], p = x[n]
                let s = ClothMath.closest(p, a, b, c)
                let away = p - (a * s.x + b * s.y + c * s.z), distance = simd_length(away)
                let motion = simd_length(v[n] - (v[i] * s.x + v[j] * s.y + v[k] * s.z)) * time
                guard distance < pair.gap * 1.25 + 1.5 * motion else { continue }
                let isInside = s.min() > 0
                let front = simd_cross(b - a, c - a), size = simd_length(front)
                var side: Int8 = !isInside || size == 0 ? 0 : simd_dot(away, front) >= 0 ? 1 : -1
                var normal = distance > 1e-12 ? away / distance : size > 0 ? front / size : [0, 1, 0]
                var depth = distance
                // A point that changed sides since the last look went through.
                if last < old.count, old[last].triangle == pair.triangle, old[last].point == pair.point,
                   old[last].side != 0, side != 0, old[last].side != side {
                    side = old[last].side
                    normal = front / size * Double(side)
                    depth = -distance
                }
                let missing = max(0, pair.gap - depth)
                let gap = min(pair.gap, depth + time * (0.5 + 10 * missing))
                out.append(.init(point: pair.point, triangle: pair.triangle, shares: s, normal: normal, gap: gap, ease: max(0, gap - depth), side: side))
            }
        }
    }

    static func isBefore(_ t: Int32, _ p: Int32, _ u: Int32, _ q: Int32) -> Bool { t != u ? t < u : p < q }
}
