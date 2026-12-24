import Foundation
import PolyCore
import simd

/// Exact triangles for obstacles, in a bounding volume tree.
///
/// A closed surface is solid behind its faces. An open one stops things from both sides and pushes shallow overlaps out
/// at the front.
final class PhysicsMeshCollider: PhysicsCollider, @unchecked Sendable {
    let center: SIMD3<Double>
    let volume: Double
    let inertiaPerMass: simd_double3x3
    let isClosed: Bool
    let triangleCount: Int
    var isSurface: Bool { true }

    private struct Node {
        var lower: SIMD3<Double>, upper: SIMD3<Double>
        /// First triangle of a leaf. For others the second child, while the first one follows directly.
        var first: Int32
        var count: Int32
    }

    private struct Triangle {
        var a: SIMD3<Double>, b: SIMD3<Double>, c: SIMD3<Double>, n: SIMD3<Double>
        var ids: SIMD3<Int32>
        /// The triangle across each edge, or -1 at a border.
        var across: SIMD3<Int32>
        /// 1 for a ridge, 0 for flat, -1 for a valley, 2 for a border.
        var bend: SIMD3<Int8>
        var source: Int32

        subscript(k: Int) -> SIMD3<Double> { k == 0 ? a : k == 1 ? b : c }
    }

    private let nodes: UnsafeMutablePointer<Node>
    private let triangles: UnsafeMutablePointer<Triangle>
    private let vertices: UnsafeMutablePointer<SIMD3<Double>>
    /// Angle-weighted normals, which tell inside from outside at corners.
    private let vertexNormals: UnsafeMutablePointer<SIMD3<Double>>
    /// The corners joined to each corner.
    private let ringStarts: UnsafeMutablePointer<Int32>
    private let rings: UnsafeMutablePointer<Int32>
    private let lower: SIMD3<Double>, upper: SIMD3<Double>
    /// The same solid when it is convex and simple. It gives exact answers for overlaps that span several triangles.
    private let hull: PhysicsConvexCollider?
    /// The faces point into the hollow, so that everything outside is solid.
    private let isInsideOut: Bool

    deinit {
        nodes.deallocate()
        triangles.deallocate()
        vertices.deallocate()
        vertexNormals.deallocate()
        ringStarts.deallocate()
        rings.deallocate()
    }

    /// Faces are counterclockwise seen from outside. Triangles without area only connect their neighbors.
    /// - Parameter prefersHull: Answers contacts with a hull where that is the same solid.
    init(points: [SIMD3<Double>], triangles source: [SIMD3<Int32>], prefersHull: Bool = true) throws {
        var slot = [SIMD3<Double>: Int32](minimumCapacity: points.count), welded = [SIMD3<Double>](), map = [Int32](repeating: 0, count: points.count)
        for (i, p) in points.enumerated() {
            let key = p + 0 // Makes -0 and 0 equal.
            if let known = slot[key] { map[i] = known } else {
                map[i] = Int32(welded.count)
                slot[key] = map[i]
                welded.append(key)
            }
        }
        var corners = [SIMD3<Int32>](), origins = [Int32]()
        corners.reserveCapacity(source.count)
        origins.reserveCapacity(source.count)
        for (i, t) in source.enumerated() {
            guard points.indices.contains(Int(t.x)), points.indices.contains(Int(t.y)), points.indices.contains(Int(t.z)) else {
                throw SimulationCacheError("The mesh has a face with missing points. Clean up the mesh and try again.")
            }
            let c = SIMD3(map[Int(t.x)], map[Int(t.y)], map[Int(t.z)])
            if c.x != c.y, c.y != c.z, c.z != c.x { corners.append(c); origins.append(Int32(i)) }
        }
        func p(_ i: Int32) -> SIMD3<Double> { welded[Int(i)] }
        try Task.checkCancellation()

        // Neighbors
        let edgeCount = corners.count * 3
        var edges = [(key: UInt64, id: Int32)]()
        edges.reserveCapacity(edgeCount)
        for (i, t) in corners.enumerated() {
            for k in 0..<3 {
                let a = UInt64(t[k]), b = UInt64(t[(k + 1) % 3])
                edges.append((min(a, b) << 32 | max(a, b), Int32(i * 3 + k)))
            }
        }
        edges.sort { $0.key != $1.key ? $0.key < $1.key : $0.id < $1.id }
        try Task.checkCancellation()
        var across = [Int32](repeating: -1, count: edgeCount), closed = corners.count >= 4
        var start = 0
        while start < edges.count {
            var end = start, balance = 0
            while end < edges.count, edges[end].key == edges[start].key {
                let e = Int(edges[end].id), t = corners[e / 3]
                balance += t[e % 3] < t[(e % 3 + 1) % 3] ? 1 : -1
                end += 1
            }
            if balance != 0 { closed = false }
            if end - start == 2, balance == 0 {
                across[Int(edges[start].id)] = edges[start + 1].id
                across[Int(edges[start + 1].id)] = edges[start].id
            }
            start = end
        }

        var normals = [SIMD3<Double>](repeating: .zero, count: corners.count), solid = [Int32]()
        for (i, t) in corners.enumerated() {
            let u = p(t.y) - p(t.x), v = p(t.z) - p(t.x), w = p(t.z) - p(t.y)
            let n = simd_cross(u, v), l = simd_length(n)
            let longest = max(simd_length_squared(u), simd_length_squared(v), simd_length_squared(w))
            if l > 1e-10 * longest, l > 0 { normals[i] = n / l; solid.append(Int32(i)) }
        }
        guard let firstSolid = solid.first else {
            throw SimulationCacheError("The mesh has no faces to collide with. Add faces or choose Hull.")
        }
        var low = p(corners[Int(firstSolid)].x), high = low
        for i in solid { for k in 0..<3 { let q = p(corners[Int(i)][k]); low = simd_min(low, q); high = simd_max(high, q) } }

        // Triangles may be many, so the mass is worked out about the middle of the bounds.
        var mass: PhysicsMass?
        if closed {
            mass = .closed(welded, corners.lazy.map { SIMD3(Int($0.x), Int($0.y), Int($0.z)) })
            if mass == nil { closed = false }
        }
        isClosed = closed
        let middle = mass?.center ?? (low + high) / 2
        center = middle
        volume = mass?.volume ?? 0
        let q = (high - low) * (high - low) / 12
        inertiaPerMass = mass?.inertia ?? simd_double3x3(diagonal: SIMD3(q.y + q.z, q.x + q.z, q.x + q.y) + 1e-12)
        var signed = 0.0
        if closed { for t in corners { signed += simd_dot(p(t.x) - middle, simd_cross(p(t.y) - middle, p(t.z) - middle)) } }
        isInsideOut = signed < 0
        lower = low - middle
        upper = high - middle

        // Not later: a stop would leave the memory behind.
        try Task.checkCancellation()
        vertices = .allocate(capacity: welded.count)
        for (i, q) in welded.enumerated() { (vertices + i).initialize(to: q - middle) }
        vertexNormals = .allocate(capacity: welded.count)
        vertexNormals.initialize(repeating: .zero, count: welded.count)
        for i in solid {
            let t = corners[Int(i)]
            for k in 0..<3 {
                let o = p(t[k]), u = simd_normalize(p(t[(k + 1) % 3]) - o), v = simd_normalize(p(t[(k + 2) % 3]) - o)
                vertexNormals[Int(t[k])] += normals[Int(i)] * acos(min(max(simd_dot(u, v), -1), 1))
            }
        }
        ringStarts = .allocate(capacity: welded.count + 1)
        ringStarts.initialize(repeating: 0, count: welded.count + 1)
        // Each edge is listed once per side it has. Repeats do no harm.
        for i in solid { for k in 0..<3 { ringStarts[Int(corners[Int(i)][k]) + 1] += 2 } }
        for i in 0..<welded.count { ringStarts[i + 1] += ringStarts[i] }
        rings = .allocate(capacity: max(solid.count * 6, 1))
        var cursor = [Int32](UnsafeBufferPointer(start: ringStarts, count: welded.count))
        for i in solid {
            let t = corners[Int(i)]
            for k in 0..<3 {
                let v = Int(t[k]), c = Int(cursor[v])
                (rings + c).initialize(to: t[(k + 1) % 3])
                (rings + c + 1).initialize(to: t[(k + 2) % 3])
                cursor[v] += 2
            }
        }

        // Tree. Halving by count bounds its depth.
        let count = solid.count
        triangleCount = count
        var order = solid
        let middles = corners.map { (p($0.x) + p($0.y) + p($0.z)) / 3 }
        var tree = [Node]()
        tree.reserveCapacity(count)
        func build(_ from: Int, _ to: Int) {
            let index = tree.count
            var a = SIMD3(repeating: Double.infinity), b = -a, ma = a, mb = b
            for i in from..<to {
                let t = corners[Int(order[i])]
                for k in 0..<3 { let q = p(t[k]) - middle; a = simd_min(a, q); b = simd_max(b, q) }
                let m = middles[Int(order[i])]
                ma = simd_min(ma, m); mb = simd_max(mb, m)
            }
            tree.append(Node(lower: a, upper: b, first: Int32(from), count: Int32(to - from)))
            if to - from <= 4 { return }
            let size = mb - ma, axis = size.x >= size.y ? (size.x >= size.z ? 0 : 2) : (size.y >= size.z ? 1 : 2)
            let half = (from + to) / 2
            order.withUnsafeMutableBufferPointer { o in
                middles.withUnsafeBufferPointer { m in
                    Self.select(o, from, to, half) { x, y in
                        let u = m[Int(x)][axis], v = m[Int(y)][axis]
                        return u != v ? u < v : x < y
                    }
                }
            }
            build(from, half)
            tree[index].count = 0
            tree[index].first = Int32(tree.count)
            build(half, to)
        }
        build(0, count)
        nodes = .allocate(capacity: tree.count)
        nodes.initialize(from: tree, count: tree.count)

        var place = [Int32](repeating: -1, count: corners.count)
        for (i, t) in order.enumerated() { place[Int(t)] = Int32(i) }
        triangles = .allocate(capacity: count)
        for (i, id) in order.enumerated() {
            let t = corners[Int(id)], n = normals[Int(id)]
            var next = SIMD3<Int32>(repeating: -1), bend = SIMD3<Int8>(repeating: 2)
            for k in 0..<3 {
                var twin = across[Int(id) * 3 + k], hops = 0
                // Step over triangles without area.
                while twin >= 0, place[Int(twin) / 3] < 0, hops < 16 {
                    let e = Int(twin), base = e / 3 * 3
                    let u = across[base + (e % 3 + 1) % 3], v = across[base + (e % 3 + 2) % 3]
                    twin = u >= 0 && place[Int(u) / 3] >= 0 ? u : v >= 0 ? v : u
                    hops += 1
                }
                guard twin >= 0, place[Int(twin) / 3] >= 0, Int(twin) / 3 != Int(id) else { continue }
                let other = Int(twin) / 3, far = p(corners[other][(Int(twin) % 3 + 2) % 3])
                next[k] = place[other]
                bend[k] = simd_dot(n, normals[other]) > Self.flat ? 0 : simd_dot(n, far - p(t[k])) < 0 ? 1 : -1
            }
            (triangles + i).initialize(to: Triangle(a: p(t.x) - middle, b: p(t.y) - middle, c: p(t.z) - middle, n: n, ids: t, across: next,
                                                    bend: bend, source: origins[Int(id)]))
        }

        // Only ridges carry corners of a convex solid. Valleys rule it out.
        var same: PhysicsConvexCollider?, ridge = [SIMD3<Double>](), convex = prefersHull && closed && signed > 0
        for i in 0..<count where convex {
            let t = triangles[i]
            for k in 0..<3 where t.bend[k] != 0 {
                if t.bend[k] != 1 || ridge.count > 6000 { convex = false }
                ridge.append(t[k])
            }
        }
        if convex, ridge.count >= 4, let candidate = try? PhysicsConvexCollider.hull(ridge), abs(candidate.volume - volume) <= 1e-7 * volume,
           simd_length(candidate.center) <= 1e-7 * simd_length(high - low) {
            same = candidate.moved(to: candidate.center)
        }
        hull = same
    }

    /// Faces within half a degree count as one flat surface.
    private static let flat = 0.99996

    /// Moves the smallest entries before `middle`.
    private static func select(_ o: UnsafeMutableBufferPointer<Int32>, _ from: Int, _ to: Int, _ middle: Int, _ less: (Int32, Int32) -> Bool) {
        var low = from, high = to - 1
        while low < high {
            let pivot = o[(low + high) / 2]
            var i = low, j = high
            while i <= j {
                while less(o[i], pivot) { i += 1 }
                while less(pivot, o[j]) { j -= 1 }
                if i <= j { o.swapAt(i, j); i += 1; j -= 1 }
            }
            if middle <= j { high = j } else if middle >= i { low = i } else { return }
        }
    }

    // MARK: Queries

    func bounds(_ pose: PhysicsPose) -> PhysicsBounds {
        let m = simd_double3x3(pose.rotation), c = pose.position + m * ((lower + upper) / 2), h = (upper - lower) / 2
        let e = simd_abs(m.columns.0) * h.x + simd_abs(m.columns.1) * h.y + simd_abs(m.columns.2) * h.z
        return .init(lower: c - e, upper: c + e)
    }

    /// Visits the triangles of every leaf that touches the box.
    @inline(__always)
    private func visit(_ low: SIMD3<Double>, _ high: SIMD3<Double>, _ body: (Int) -> Void) {
        withUnsafeTemporaryAllocation(of: Int32.self, capacity: 64) { stack in
            var top = 1
            stack[0] = 0
            while top > 0 {
                top -= 1
                let i = Int(stack[top]), node = nodes[i]
                guard all(node.lower .<= high), all(low .<= node.upper) else { continue }
                if node.count > 0 {
                    for t in Int(node.first)..<Int(node.first + node.count) { body(t) }
                } else {
                    stack[top] = node.first
                    stack[top + 1] = Int32(i + 1)
                    top += 2
                }
            }
        }
    }

    func closest(to point: SIMD3<Double>, _ pose: PhysicsPose, limit: Double) -> PhysicsSurfacePoint? {
        let m = simd_double3x3(pose.rotation), x = m.transpose * (point - pose.position)
        guard let hit = nearest(x, limit: limit) else { return nil }
        return .init(position: point + m * (hit.point - x), normal: m * hit.normal, distance: hit.distance)
    }

    private func nearest(_ x: SIMD3<Double>, limit: Double) -> (point: SIMD3<Double>, normal: SIMD3<Double>, distance: Double)? {
        var best = limit * limit, found = -1, weights = SIMD3<Double>.zero
        func gap(_ node: Node) -> Double { simd_length_squared(simd_max(simd_max(node.lower - x, x - node.upper), .zero)) }
        withUnsafeTemporaryAllocation(of: (index: Int32, gap: Double).self, capacity: 64) { stack in
            var top = 1
            stack[0] = (0, gap(nodes[0]))
            while top > 0 {
                top -= 1
                let (index, distance) = stack[top]
                guard distance <= best else { continue }
                let node = nodes[Int(index)]
                if node.count > 0 {
                    for t in Int(node.first)..<Int(node.first + node.count) {
                        let a = triangles[t].a - x, b = triangles[t].b - x, c = triangles[t].c - x
                        let w = PhysicsGJK.triangle(a, b, c), d = simd_length_squared(a * w.x + b * w.y + c * w.z)
                        if d < best || (found < 0 && d <= best) { best = d; found = t; weights = w }
                    }
                } else {
                    let near = (index + 1, gap(nodes[Int(index) + 1])), far = (node.first, gap(nodes[Int(node.first)]))
                    let swapped = far.1 < near.1
                    stack[top] = swapped ? near : far
                    stack[top + 1] = swapped ? far : near
                    top += 2
                }
            }
        }
        guard found >= 0 else { return nil }
        let t = triangles[found], q = t.a * weights.x + t.b * weights.y + t.c * weights.z
        let delta = x - q, distance = simd_length(delta)
        let zero = distance <= 1e-12 * (simd_length(x) + simd_reduce_max(upper - lower))
        var outward = t.n
        let zeros = (weights.x > 0 ? 0 : 1) + (weights.y > 0 ? 0 : 1) + (weights.z > 0 ? 0 : 1)
        if zeros == 2 {
            outward = simd_normalize(vertexNormals[Int(weights.x > 0 ? t.ids.x : weights.y > 0 ? t.ids.y : t.ids.z)])
        } else if zeros == 1 {
            let edge = weights.z > 0 ? (weights.x > 0 ? 2 : 1) : 0
            if t.across[edge] >= 0 { outward = simd_normalize(t.n + triangles[Int(t.across[edge])].n) }
        }
        if !outward.x.isFinite { outward = t.n }
        if zero { return (q, outward, 0) }
        if isClosed, simd_dot(delta, outward) < 0 { return (q, delta / -distance, -distance) }
        return (q, delta / distance, distance)
    }

    func cast(from start: SIMD3<Double>, motion: SIMD3<Double>, radius: Double, _ pose: PhysicsPose) -> (fraction: Double, normal: SIMD3<Double>)? {
        let m = simd_double3x3(pose.rotation), x = m.transpose * (start - pose.position), v = m.transpose * motion
        let size = simd_length(v) + radius
        var best = 1.0, normal: SIMD3<Double>?
        func entry(_ node: Node) -> Double {
            var low = 0.0, high = best
            for k in 0..<3 {
                let a = node.lower[k] - radius - x[k], b = node.upper[k] + radius - x[k]
                if v[k] == 0 { if a > 0 || b < 0 { return .infinity } } else {
                    let s = a / v[k], e = b / v[k]
                    low = max(low, min(s, e))
                    high = min(high, max(s, e))
                }
            }
            return low <= high ? low : .infinity
        }
        withUnsafeTemporaryAllocation(of: (index: Int32, entry: Double).self, capacity: 64) { stack in
            var top = 1
            stack[0] = (0, entry(nodes[0]))
            while top > 0 {
                top -= 1
                let (index, start) = stack[top]
                guard start <= best else { continue }
                let node = nodes[Int(index)]
                if node.count == 0 {
                    let near = (index + 1, entry(nodes[Int(index) + 1])), far = (node.first, entry(nodes[Int(node.first)]))
                    let swapped = far.1 < near.1
                    stack[top] = swapped ? near : far
                    stack[top + 1] = swapped ? far : near
                    top += 2
                    continue
                }
                for i in Int(node.first)..<Int(node.first + node.count) {
                    let t = triangles[i], speed = simd_dot(t.n, v)
                    // Leaving a solid is always possible.
                    if isClosed, speed >= 0 { continue }
                    let height = simd_dot(t.n, x - t.a), end = height + speed * best
                    if min(height, end) > radius || max(height, end) < -radius { continue }
                    if isClosed, height < -radius { continue }
                    var weights = SIMD3<Double>.zero
                    let hit = PhysicsCast.advance(motion: v, radius: radius, size: size) { f in
                        let c = x + v * f, a = t.a - c, b = t.b - c, d = t.c - c
                        weights = PhysicsGJK.triangle(a, b, d)
                        let q = a * weights.x + b * weights.y + d * weights.z, l = simd_length(q)
                        return (l, l > 0 ? q / -l : (speed > 0 ? -t.n : t.n))
                    }
                    guard let hit, hit.fraction < best || (normal == nil && hit.fraction <= best) else { continue }
                    let corners = (weights.x > 0 ? 1 : 0) | (weights.y > 0 ? 2 : 0) | (weights.z > 0 ? 4 : 0)
                    // Edges inside a flat stretch cannot be hit from the side.
                    guard allows(i, hit.normal, corners: corners, slack: 1e-6) else { continue }
                    best = hit.fraction
                    normal = hit.normal
                }
            }
        }
        return normal.map { (best, m * $0) }
    }

    /// Whether a surface can push along `m` at these corners of a triangle: no edge or face beside them may rise that way.
    private func allows(_ index: Int, _ m: SIMD3<Double>, corners: Int, slack: Double = 0.01) -> Bool {
        let t = triangles[index]
        func rises(_ d: SIMD3<Double>) -> Bool { simd_dot(m, d) > slack * simd_length(d) }
        switch corners {
        case 1, 2, 4:
            let v = Int(corners == 1 ? t.ids.x : corners == 2 ? t.ids.y : t.ids.z)
            for r in Int(ringStarts[v])..<Int(ringStarts[v + 1]) where rises(vertices[Int(rings[r])] - vertices[v]) { return false }
            return true
        case 3, 5, 6:
            let k = corners == 3 ? 0 : corners == 6 ? 1 : 2
            let p = t[k], e = simd_normalize(t[(k + 1) % 3] - p)
            func inward(_ q: SIMD3<Double>) -> SIMD3<Double> { let d = q - p; return d - e * simd_dot(d, e) }
            if rises(inward(t[(k + 2) % 3])) { return false }
            guard t.across[k] >= 0 else { return true }
            let other = triangles[Int(t.across[k])]
            // The corner of the neighbor farthest from the edge.
            var far = SIMD3<Double>.zero
            for q in [other.a, other.b, other.c] { let d = inward(q); if simd_length_squared(d) > simd_length_squared(far) { far = d } }
            return !rises(far)
        default: return true
        }
    }

    // MARK: Contacts

    func contacts(_ pose: PhysicsPose, with other: any PhysicsCollider, _ otherPose: PhysicsPose, margin: Double) -> [PhysicsManifold] {
        if let other = other as? PhysicsConvexCollider {
            return hull?.contacts(pose, with: other, otherPose, margin: margin) ?? contacts(pose, convex: other, otherPose, margin)
        }
        return other.isSurface ? [] : other.contacts(otherPose, with: self, pose, margin: margin).map(\.flipped)
    }

    private struct Group {
        var normal: SIMD3<Double>
        var depth: Double
        var count: Int
    }

    /// Contacts gathered triangle by triangle, joined where the normals agree.
    private struct Gathered {
        static let groupLimit = 24, pointLimit = 24
        var groups: UnsafeMutablePointer<Group>
        var points: PhysicsClipping.Contacts
        var count = 0
        let size: Double
        /// The deepest overlap that no face or edge of the mesh answered for.
        var missed: (hit: PhysicsConvexContacts.Hit, source: Int32)?

        mutating func miss(_ hit: PhysicsConvexContacts.Hit, source: Int32) {
            if hit.depth > missed?.hit.depth ?? 0 { missed = (hit, source) }
        }

        /// Used only when the contacts that were found do not come near that depth.
        mutating func addMissed(_ spare: PhysicsClipping.Contacts) {
            guard let missed else { return }
            for g in 0..<count where groups[g].depth > missed.hit.depth / 2 { return }
            spare.initialize(to: .init(position: (missed.hit.a + missed.hit.b) / 2, depth: missed.hit.depth, feature: PhysicsFeature.deepest))
            add(missed.hit.normal, spare, 1, source: missed.source)
        }

        mutating func add(_ normal: SIMD3<Double>, _ new: PhysicsClipping.Contacts, _ newCount: Int, source: Int32) {
            var n = newCount
            if n > Self.pointLimit - 4 { n = PhysicsClipping.reduce(new, n, normal: normal, size: size) }
            guard n > 0 else { return }
            var deep = -Double.infinity
            for i in 0..<n {
                deep = max(deep, new[i].depth)
                // A corner of the moving shape is the same contact on every triangle.
                if !PhysicsFeature.belongsToSecond(new[i].feature) { new[i].feature = PhysicsFeature.mixed(new[i].feature, UInt64(source)) }
            }
            var g = 0
            while g < count, simd_dot(groups[g].normal, normal) < 1 - 1e-5 { g += 1 }
            if g == count {
                if count == Self.groupLimit {
                    g = 0
                    for i in 1..<count where groups[i].depth < groups[g].depth { g = i }
                    if groups[g].depth >= deep { return }
                } else { count += 1 }
                (groups + g).initialize(to: Group(normal: normal, depth: deep, count: 0))
            }
            let list = points + g * Self.pointLimit
            if groups[g].count + n > Self.pointLimit { groups[g].count = PhysicsClipping.reduce(list, groups[g].count, normal: normal, size: size) }
            for i in 0..<n { (list + groups[g].count + i).initialize(to: new[i]) }
            groups[g].count += n
            groups[g].depth = max(groups[g].depth, deep)
        }
    }

    private func contacts(_ pose: PhysicsPose, convex: PhysicsConvexCollider, _ otherPose: PhysicsPose, _ margin: Double) -> [PhysicsManifold] {
        let axes = simd_double3x3(pose.rotation)
        let world = PlacedConvex(convex, otherPose, from: pose.position)
        // Everything below is in the mesh's axes, measured from the middle of the convex shape.
        let o = axes.transpose * world.p
        let shape = PlacedConvex(world, in: axes, p: .zero)
        let (low, high) = shape.extent
        guard all(o + low - margin .<= upper), all(lower .<= o + high + margin) else { return [] }
        let size = convex.reach, room = shape.largestFace + 6
        return withUnsafeTemporaryAllocation(of: PhysicsContactPoint.self, capacity: Gathered.groupLimit * Gathered.pointLimit + 2 * room) { buffer in
            withUnsafeTemporaryAllocation(of: Group.self, capacity: Gathered.groupLimit) { groups in
                let spare = buffer.baseAddress! + Gathered.groupLimit * Gathered.pointLimit
                var all = Gathered(groups: groups.baseAddress!, points: buffer.baseAddress!, size: size)
                let a = o + low - margin, b = o + high + margin
                withFloors(shape, a, b, o, size, margin, spare, &all) { gathered, covered in
                    visit(a, b) { if !covered($0) { touch($0, shape, o, size, margin, spare, &gathered) } }
                }
                all.addMissed(spare)
                if all.count == 0, isClosed { sunk(shape, o, size, spare, &all) }
                return finish(&all, shape, size) { n, p in (axes * n, pose.position + axes * (p + o)) }
            }
        }
    }

    /// A flat stretch of the mesh below the shape.
    private struct Floor {
        var n: SIMD3<Double>, height: Double
        var frame: PhysicsContactFrame
        /// Bits of the shape's lowest corners that still need a triangle below them.
        var open: UInt32
        var count: Int
    }

    /// Most contacts rest on flat ground. When every corner of the shape's lower face stands on triangles of one plane,
    /// the corners are the whole answer and nothing has to be clipped.
    private func withFloors(_ shape: PlacedConvex, _ low: SIMD3<Double>, _ high: SIMD3<Double>, _ o: SIMD3<Double>, _ size: Double, _ margin: Double,
                            _ out: PhysicsClipping.Contacts, _ all: inout Gathered, _ rest: (inout Gathered, (Int) -> Bool) -> Void) {
        let room = shape.largestFace, limit = 3
        guard room >= 2, room <= 32 else { rest(&all) { _ in false }; return }
        withUnsafeTemporaryAllocation(of: Floor.self, capacity: limit) { floors in
            withUnsafeTemporaryAllocation(of: PhysicsClipVertex.self, capacity: limit * room) { corners in
                var count = 0, others = false
                @inline(__always) func find(_ t: Triangle, _ height: Double) -> Int {
                    var f = 0
                    while f < count, abs(floors[f].height - height) > 1e-9 * size || simd_dot(floors[f].n, t.n) < 1 - 1e-14 { f += 1 }
                    return f
                }
                visit(low, high) { index in
                    let t = triangles[index]
                    let height = simd_dot(o - t.a, t.n)
                    if height < 0 || t.bend.x > 0 || t.bend.y > 0 || t.bend.z > 0 { others = true; return }
                    let f = find(t, height)
                    if f == count {
                        let depth = shape.rounding - height - simd_dot(shape.support(-t.n).point, t.n)
                        if depth <= -margin { return }
                        guard count < limit, depth <= 0.01 * size else { others = true; return }
                        let frame = PhysicsContactFrame(t.n), list = corners.baseAddress! + f * room
                        let n = shape.face(along: -t.n, frame, list).count
                        var open: UInt32 = 0
                        for k in 0..<n where shape.rounding - height - list[k].h > -margin { open |= 1 << UInt32(k) }
                        (floors.baseAddress! + f).initialize(to: Floor(n: t.n, height: height, frame: frame, open: n < 2 ? 1 << 31 : open, count: n))
                        count += 1
                    }
                    if floors[f].open == 0 { return }
                    let frame = floors[f].frame
                    let a = frame.vertex(t.a - o, 0), b = frame.vertex(t.b - o, 0), c = frame.vertex(t.c - o, 0)
                    for k in 0..<floors[f].count where floors[f].open & 1 << UInt32(k) != 0 {
                        let p = corners[f * room + k]
                        func left(_ s: PhysicsClipVertex, _ e: PhysicsClipVertex) -> Bool {
                            let area = (e.x - s.x) * (p.y - s.y) - (e.y - s.y) * (p.x - s.x)
                            return area >= -1e-7 * size * (abs(e.x - s.x) + abs(e.y - s.y))
                        }
                        if left(a, b), left(b, c), left(c, a) { floors[f].open &= ~(1 << UInt32(k)) }
                    }
                }
                for f in 0..<count {
                    let floor = floors[f]
                    if floor.open != 0 { others = true; continue }
                    var n = 0, deepest = -margin
                    for k in 0..<floor.count {
                        let p = corners[f * room + k], depth = shape.rounding - floor.height - p.h
                        guard depth > -margin else { continue }
                        deepest = max(deepest, depth)
                        (out + n).initialize(to: .init(position: floor.frame.point(p.x, p.y, p.h - shape.rounding + depth / 2), depth: depth,
                                                       feature: PhysicsFeature.corner(Int(p.leaving), second: true)))
                        n += 1
                    }
                    if shape.isCurved {
                        let foot = shape.support(-floor.n).point, depth = -floor.height - simd_dot(foot, floor.n)
                        if depth > deepest + 1e-6 * size {
                            (out + n).initialize(to: .init(position: foot + floor.n * (depth / 2), depth: depth, feature: PhysicsFeature.corner(42, second: true)))
                            n += 1
                        }
                    }
                    all.add(floor.n, out, n, source: 0)
                }
                if !others { return }
                rest(&all) { index in
                    let t = triangles[index]
                    if t.bend.x > 0 || t.bend.y > 0 || t.bend.z > 0 { return false }
                    let height = simd_dot(o - t.a, t.n)
                    guard height >= 0 else { return false }
                    let f = find(t, height)
                    return f < count && floors[f].open == 0
                }
            }
        }
    }

    private func touch(_ index: Int, _ shape: PlacedConvex, _ o: SIMD3<Double>, _ size: Double, _ margin: Double,
                       _ out: PhysicsClipping.Contacts, _ all: inout Gathered) {
        let t = triangles[index]
        var tri = PhysicsTriangleSupport(a: t.a - o, b: t.b - o, c: t.c - o, normal: t.n)
        var height = -simd_dot(tri.a, tri.normal), side: Int8 = 1
        if height < 0 {
            // Seen from behind. A solid pushes at its front only. An open surface does so until the shape is well past it.
            let reach = simd_dot(shape.support(tri.normal).point, tri.normal) + shape.rounding
            if isClosed || height + reach < -margin { return }
            if height < -0.25 * reach {
                tri = .init(a: tri.a, b: tri.c, c: tri.b, normal: -tri.normal)
                height = -height
                side = -1
            }
        }
        let n = tri.normal
        if shape.shape.kind == .sphere {
            let w = PhysicsGJK.triangle(tri.a, tri.b, tri.c), q = tri.a * w.x + tri.b * w.y + tri.c * w.z
            let l = simd_length(q), r = shape.shape.radius
            guard l < r + margin else { return }
            var m = l > 1e-12 * size ? q / -l : n
            var corners = (w.x > 0 ? 1 : 0) | (w.y > 0 ? 2 : 0) | (w.z > 0 ? 4 : 0)
            if corners == 7, height >= 0 { m = n } else {
                if side < 0 { corners = corners & 1 | (corners & 2) << 1 | (corners & 4) >> 1 }
                // A valley or a flat neighbor touches the ball itself.
                guard height >= 0, corners != 7, allows(index, m, corners: corners, slack: 1e-6) else {
                    if height < 0, corners == 7 {
                        out.initialize(to: .init(position: (q - n * r) / 2, depth: r - height, feature: PhysicsFeature.deepest))
                        all.add(n, out, 1, source: t.source)
                    }
                    return
                }
            }
            out.initialize(to: .init(position: (q - m * r) / 2, depth: r - l, feature: PhysicsFeature.deepest))
            // One ball has one contact per direction, whatever triangle it rolls over.
            all.add(m, out, 1, source: 0)
            return
        }
        if let cage = shape.cage {
            // Beside the shape's own box, though within the upright one.
            let x = shape.local(tri.a), y = shape.local(tri.b), z = shape.local(tri.c)
            if any(simd_min(simd_min(x, y), z) .> cage + margin) || any(simd_max(simd_max(x, y), z) .< -cage - margin) { return }
        }
        let foot = shape.support(-n).point - n * shape.rounding
        let depth = -(height + simd_dot(foot, n))
        if depth <= -margin { return }
        var count = PhysicsClipping.contacts(tri, shape, normal: n, size: size, margin: margin, out)
        if shape.isCurved {
            // The flat end of a cylinder is a polygon while clipping, so its lowest point is added.
            var highest = -Double.infinity
            for i in 0..<count { highest = max(highest, out[i].depth) }
            if depth > highest + 1e-6 * size, contains(tri, foot) {
                (out + count).initialize(to: .init(position: foot + n * (depth / 2), depth: depth, feature: PhysicsFeature.corner(42, second: true)))
                count += 1
            }
        }
        var active = false
        for k in 0..<3 where t.bend[k] == 2 || t.bend[k] * side == 1 { active = true }
        let shallow = depth <= 0.01 * size
        if !active, shallow { all.add(n, out, count, source: t.source); return }

        // Beside a ridge or a border the way out may be sideways, unless the lowest part is safely within the face.
        var sum = SIMD3<Double>.zero, lowest = 0.0
        for i in 0..<count where out[i].depth >= depth - 1e-6 * size { sum += out[i].position; lowest += 1 }
        if active, shallow, lowest > 0 {
            if depth <= 0 { all.add(n, out, count, source: t.source); return }
            let p = sum / lowest
            var room = Double.infinity
            for k in 0..<3 where t.bend[k] == 2 || t.bend[k] * side == 1 {
                let a = t[k] - o, e = simd_normalize(t[(k + 1) % 3] - t[k])
                room = min(room, simd_dot(simd_cross(t.n, e), p - a))
            }
            if room >= depth { all.add(n, out, count, source: t.source); return }
        }
        let middle = (tri.a + tri.b + tri.c) / 3
        var overlaps = false
        guard let hit = PhysicsConvexContacts.separation(tri, shape, guess: middle, size: size, margin: margin, overlaps: &overlaps) else {
            // A flat overlap that only the face can answer.
            if overlaps { all.add(n, out, count, source: t.source) }
            return
        }
        // The height below the face says nothing about a tilted shape that passes beside it.
        if !overlaps, depth > 1e-6 * size { count = 0 }
        let m = hit.normal
        if overlaps, count == 0, simd_dot(m, n) > 0 { all.miss(hit, source: t.source) }
        if overlaps && !active { all.add(n, out, count, source: t.source); return }
        if simd_dot(m, n) > Self.flat {
            for i in 0..<count where out[i].depth >= hit.depth - 1e-5 * size { all.add(n, out, count, source: t.source); return }
        }
        let x = simd_dot(tri.a, m), y = simd_dot(tri.b, m), z = simd_dot(tri.c, m), top = max(x, y, z) - 1e-6 * size
        var corners = (x >= top ? 1 : 0) | (y >= top ? 2 : 0) | (z >= top ? 4 : 0)
        if side < 0 { corners = corners & 1 | (corners & 2) << 1 | (corners & 4) >> 1 }
        if corners == 7 || simd_dot(m, n) < -0.01 || !allows(index, m, corners: corners) {
            all.add(n, out, count, source: t.source)
            return
        }
        count = PhysicsConvexContacts.spread(tri, shape, hit, size: size, margin: margin, out)
        all.add(m, out, count, source: t.source)
    }

    private func contains(_ t: PhysicsTriangleSupport, _ p: SIMD3<Double>) -> Bool {
        simd_dot(simd_cross(t.b - t.a, p - t.a), t.normal) >= 0 && simd_dot(simd_cross(t.c - t.b, p - t.b), t.normal) >= 0
            && simd_dot(simd_cross(t.a - t.c, p - t.c), t.normal) >= 0
    }

    /// A shape whose middle is already inside a solid leaves through the closest face.
    private func sunk(_ shape: PlacedConvex, _ o: SIMD3<Double>, _ size: Double, _ out: PhysicsClipping.Contacts, _ all: inout Gathered) {
        guard Swift.min((o - lower).min(), (upper - o).min()) >= 0,
              let hit = nearest(o, limit: isInsideOut ? size : .infinity), hit.distance < 0 else { return }
        let foot = shape.support(-hit.normal).point - hit.normal * shape.rounding
        let depth = -hit.distance - simd_dot(foot, hit.normal)
        out.initialize(to: .init(position: foot + hit.normal * (depth / 2), depth: depth, feature: PhysicsFeature.deepest))
        all.add(hit.normal, out, 1, source: 0)
    }

    private func finish(_ all: inout Gathered, _ shape: PlacedConvex, _ size: Double,
                        _ place: (SIMD3<Double>, SIMD3<Double>) -> (SIMD3<Double>, SIMD3<Double>)) -> [PhysicsManifold] {
        guard all.count > 0 else { return [] }
        let groups = all.groups, points = all.points
        var result = [PhysicsManifold]()
        result.reserveCapacity(all.count)
        func append(_ g: Int) {
            let list = points + g * Gathered.pointLimit
            let count = PhysicsClipping.reduce(list, groups[g].count, normal: groups[g].normal, size: size)
            let normal = place(groups[g].normal, .zero).0
            result.append(.init(normal: normal, points: (0..<count).map {
                .init(position: place(.zero, list[$0].position).1, depth: list[$0].depth, feature: list[$0].feature)
            }))
        }
        if all.count == 1 { append(0); return result }
        // Shallow contacts first. A deep one that the way out of those also resolves is not real: a box that leans into
        // the side of a step does not have to climb it.
        let order = (0..<all.count).sorted { groups[$0].depth != groups[$1].depth ? groups[$0].depth < groups[$1].depth : $0 < $1 }
        var shift = SIMD3<Double>.zero, shallow = 0.0
        for g in order {
            let n = groups[g].normal, depth = groups[g].depth
            if depth > 0 {
                if shallow > 0, depth > 1.5 * shallow, depth > 1e-3 * size {
                    let list = points + g * Gathered.pointLimit
                    var real = false
                    for i in 0..<groups[g].count where !real && list[i].depth > 0 {
                        var moved = shape
                        moved.p = shift - (list[i].position + n * (list[i].depth / 2))
                        real = (moved.closestToOrigin(limit: 0)?.distance ?? 0) < -0.02 * depth
                    }
                    if !real { continue }
                }
                if shallow == 0 { shallow = depth }
                shift += n * max(0, depth - simd_dot(shift, n))
            }
            append(g)
        }
        return result
    }
}
