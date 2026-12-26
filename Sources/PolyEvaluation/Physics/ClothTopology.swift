import Foundation
import PolyCore
import simd

/// Keeps two points a distance apart.
struct ClothLink: Sendable {
    var a: Int32
    var b: Int32
    var rest: Double
    /// Inverse stiffness, for masses measured in square metres of fabric.
    var compliance: Double
}

/// The angle between two triangles, `a b c` and `b a d`, that share the edge from a to b.
struct ClothHinge: Sendable {
    var a: Int32
    var b: Int32
    var c: Int32
    var d: Int32
    var rest: Double
    var compliance: Double
}

/// Holds a point within reach of the pin it hangs from, so that long cloth does not need many steps to stay short.
struct ClothTether: Sendable {
    var point: Int32
    var pin: Int32
    /// Along the surface.
    var length: Double
}

/// One connected part of the mesh.
struct ClothPiece: Sendable {
    var points: [Int32] = []
    var triangles: [Int32] = []
    var mass = 0.0
    /// Six times the signed volume at rest. Zero for cloth.
    var volume = 0.0
    var restCenter = SIMD3<Double>.zero
    /// Pull per second squared toward the resting shape. Zero for cloth.
    var shapeStrength = 0.0
}

/// Everything about a cloth that stays the same during a run.
///
/// Mass is measured in square metres of fabric and stiffness relative to the weight of the fabric. A heavier cloth
/// therefore hangs the same and is only moved less by air, and extreme masses cost no precision.
struct ClothTopology: Sendable {
    var name: String
    var rest: [SIMD3<Double>]
    var triangles: [SIMD3<Int32>] = []
    var triangleAreas: [Double] = []
    /// Fourth recipient of each air impulse when a quad's mass is shared
    /// equally among four corners. Other triangles have three recipients.
    var airFourth: [Int32] = []
    var mass: [Double]
    /// Zero for pinned points.
    var weight: [Double]
    /// Edges of the mesh first, then the diagonals that resist shear.
    var links: [ClothLink] = []
    var edges = 0
    var hinges: [ClothHinge] = []
    var tethers: [ClothTether] = []
    var pieces: [ClothPiece] = []
    var pinned: [Int]
    /// Kilograms per square metre.
    var density: Double
    /// Mean length of the mesh edges.
    var spacing = 0.0
    /// Squared speed of a stretch wave, for the reach of tethers.
    var stretchStrength: Double

    static let maximumPoints = 500_000
    static let maximumCorners = 4_000_000

    /// Squared wave speed in the fabric for a stiffness from 0 to 1. A strip of length L that hangs from one end
    /// stretches by about gL divided by this: half its length at 0, a thousandth at 0.95, and not at all at 1.
    static func strength(_ stiffness: Double) -> Double {
        20 * pow(10, 2.1 * stiffness) / max(1 - stiffness, 0).squareRoot()
    }

    /// Bending stiffness per weight of fabric. The base is the length that sags noticeably under its own weight,
    /// from about a centimetre for silk to decimetres for leather. The skin of a soft body has a filling behind it and
    /// counts as thicker, so that corners which were pushed in come out again.
    static func bendStrength(_ stiffness: Double, isSoft: Bool) -> Double {
        let length = (isSoft ? 0.05 : 0.014) * pow(10, 1.6 * stiffness)
        return 9.81 * length * length * length * min(1, stiffness / 0.02) / max(1 - stiffness, 0).squareRoot()
    }

    init(name: String, positions: [SIMD3<Double>], faces: [[Int]], isSoft: Bool, settings: ObjectPhysics, pinned: [Int]) throws {
        func fail(_ message: String) -> SimulationCacheError { .init("‘\(name)’: " + message) }
        let count = positions.count
        guard count > 0 else { throw fail("The mesh has no points. Add geometry or turn its physics off.") }
        guard count <= Self.maximumPoints, faces.reduce(0, { $0 + $1.count }) <= Self.maximumCorners else {
            throw fail("Use at most 500,000 points for cloth and soft bodies. Lower the subdivision level.")
        }
        guard positions.allSatisfy({ $0.isUsable }) else { throw fail("Some points are not at a valid position. Repair the mesh.") }
        guard pinned.allSatisfy(positions.indices.contains) else {
            throw fail("Some pinned points no longer exist. Pin the points again.")
        }
        guard faces.allSatisfy({ $0.allSatisfy(positions.indices.contains) }) else { throw fail("Some faces use missing points. Repair the mesh.") }
        let fabric = settings.fabric
        guard [fabric.stretch, fabric.shear, fabric.bend, fabric.damping, settings.linearDamping].allSatisfy((0...1).contains),
              ObjectPhysics.massRange.contains(settings.mass), (1e-5...10).contains(fabric.thickness),
              (0...10).contains(fabric.airDrag), (0.05...20).contains(fabric.volume), (0...10).contains(settings.friction),
              (0...1).contains(settings.bounce), settings.velocity.isUsable, settings.angularVelocity.isUsable else {
            throw fail("A fabric setting is out of range. Reset the fabric settings.")
        }
        self.name = name
        self.pinned = pinned
        rest = positions
        stretchStrength = Self.strength(fabric.stretch)
        let bend = fabric.bend > 0 ? Self.bendStrength(fabric.bend, isSoft: isSoft) : 0

        // Triangles, with the split of each quad chosen so that diagonals do not all run the same way.
        var diagonals = [Int32](repeating: 0, count: count)
        var masses = [Double](repeating: 0, count: count)
        var polygonEdges = [EdgeUse]()
        var braces = [EdgeUse]()
        for face in faces {
            var ids = [Int]()
            for id in face where ids.last != id { ids.append(id) }
            if ids.count > 1, ids.first == ids.last { ids.removeLast() }
            let n = ids.count
            guard n >= 3 else { continue }
            let first = triangles.count
            Self.triangulate(ids, positions, &diagonals, &triangles)
            var area = 0.0
            for tri in triangles[first...] {
                let value = Self.area(tri, positions)
                triangleAreas.append(value)
                if n == 4 && !isSoft {
                    let other = ids.first { $0 != tri.x && $0 != tri.y && $0 != tri.z }
                    airFourth.append(other.map(Int32.init) ?? -1)
                } else {
                    airFourth.append(-1)
                }
                area += value
            }
            // A quad has four corners. Assigning its mass after triangulation
            // would put twice the load on the arbitrary diagonal of a rectangle
            // and twist a ribbon on impact. Soft bodies retain volume weights.
            if n == 4 && !isSoft {
                for i in ids { masses[i] += area / 4 }
            } else {
                for k in first..<triangles.count {
                    for j in 0..<3 { masses[Int(triangles[k][j])] += triangleAreas[k] / 3 }
                }
            }
            let share = 2 * area / Double(n)
            for k in 0..<n {
                polygonEdges.append(.init(ids[k], ids[(k + 1) % n], share, n == 3 ? Int32(first) : -1))
                if n == 4, k < 2 { braces.append(.init(ids[k], ids[k + 2], share, -1)) }
                if n > 4 {
                    braces.append(.init(ids[k], ids[(k + 2) % n], share, -1))
                    if n > 5, k < n / 2 { braces.append(.init(ids[k], ids[(k + n / 2) % n], share, -1)) }
                }
            }
        }
        let total = triangleAreas.reduce(0, +)
        guard total.isFinite else { throw fail("The mesh is too large to simulate. Make it smaller.") }

        // Mass by area. Points without any area get a small share, so that nothing is weightless.
        let mean = total > 0 ? total / Double(count) : 1
        for i in 0..<count { masses[i] = max(masses[i], mean * 0.05) }
        mass = masses
        density = settings.mass / masses.reduce(0, +)
        weight = masses.map { 1 / $0 }
        for i in pinned { weight[i] = 0 }

        // A long edge between two triangles is the diagonal of a quad that was split, and only resists shear.
        polygonEdges.sort()
        var isDiagonal = [Bool](repeating: false, count: polygonEdges.count)
        var hasDiagonal = [Bool](repeating: false, count: triangles.count)
        func length(_ a: Int32, _ b: Int32) -> Double { simd_distance(positions[Int(a)], positions[Int(b)]) }
        func opposite(_ triangle: Int32, _ edge: EdgeUse) -> Int32 {
            let tri = triangles[Int(triangle)]
            for k in 0..<3 where tri[k] != edge.low && tri[k] != edge.high { return tri[k] }
            return tri.x
        }
        for k in polygonEdges.indices.dropLast() {
            let edge = polygonEdges[k], other = polygonEdges[k + 1]
            guard edge.isSame(other), edge.triangle >= 0, other.triangle >= 0, edge.triangle != other.triangle,
                  !hasDiagonal[Int(edge.triangle)], !hasDiagonal[Int(other.triangle)] else { continue }
            let c = opposite(edge.triangle, edge), d = opposite(other.triangle, other)
            let sides = [length(edge.low, c), length(edge.high, c), length(edge.low, d), length(edge.high, d)]
            guard c != d, length(edge.low, edge.high) > 1.15 * sides.max()! else { continue }
            isDiagonal[k] = true
            isDiagonal[k + 1] = true
            hasDiagonal[Int(edge.triangle)] = true
            hasDiagonal[Int(other.triangle)] = true
            braces.append(.init(Int(c), Int(d), triangleAreas[Int(edge.triangle)] + triangleAreas[Int(other.triangle)], -1))
        }
        var sheets = [EdgeUse]()
        for (k, edge) in polygonEdges.enumerated() {
            var edge = edge
            if isDiagonal[k] {
                edge.area = triangleAreas[Int(edge.triangle)] / 2
                braces.append(edge)
            } else {
                if edge.triangle >= 0, hasDiagonal[Int(edge.triangle)] { edge.area = triangleAreas[Int(edge.triangle)] }
                sheets.append(edge)
            }
        }
        links = Self.links(sheets, positions, stretchStrength)
        edges = links.count
        var known = Set<UInt64>()
        for link in links { known.insert(EdgeUse(Int(link.a), Int(link.b), 0, -1).key) }
        spacing = links.isEmpty ? 0 : links.reduce(0) { $0 + $1.rest } / Double(links.count)
        links += Self.links(braces.sorted().filter { !known.contains($0.key) }, positions, Self.strength(fabric.shear))

        // Hinges across every inner edge of the triangles.
        var sides = [EdgeUse]()
        for (t, tri) in triangles.enumerated() {
            for k in 0..<3 { sides.append(.init(Int(tri[k]), Int(tri[(k + 1) % 3]), 0, Int32(t))) }
        }
        sides.sort()
        var isClosed = true, isOriented = true
        var k = 0
        while k < sides.count {
            var end = k + 1
            while end < sides.count, sides[end].isSame(sides[k]) { end += 1 }
            if end - k != 2 { isClosed = false } else if sides[k].isForward == sides[k + 1].isForward { isOriented = false }
            // Where more than two faces meet, each is hinged to the next one.
            for m in k..<(end - 1) where bend > 0 && sides[m].triangle != sides[m + 1].triangle {
                let c = opposite(sides[m].triangle, sides[m]), d = opposite(sides[m + 1].triangle, sides[m + 1])
                let area = triangleAreas[Int(sides[m].triangle)] + triangleAreas[Int(sides[m + 1].triangle)]
                let span = length(sides[m].low, sides[m].high)
                var hinge = ClothHinge(a: sides[m].low, b: sides[m].high, c: c, d: d, rest: 0, compliance: 0)
                guard c != d, let angle = ClothMath.angle(hinge, positions) else { continue }
                hinge.rest = angle
                hinge.compliance = area / (3 * bend * span * span)
                hinges.append(hinge)
            }
            k = end
        }

        buildPieces(isSoft: isSoft)
        if isSoft {
            guard !triangles.isEmpty, isClosed else {
                throw fail("A soft body needs a closed mesh. Fill its holes, merge points that lie on top of each other, or choose Cloth.")
            }
            guard isOriented else { throw fail("Some faces of this soft body point inward. Recalculate its normals.") }
            for p in pieces.indices where !pieces[p].triangles.isEmpty {
                let volume = ClothMath.volume(pieces[p].triangles, triangles, positions, around: pieces[p].restCenter)
                let area = pieces[p].triangles.reduce(0) { $0 + triangleAreas[Int($1)] }
                guard abs(volume) > 1e-6 * pow(area, 1.5) else { throw fail("A soft body needs some volume. Give the mesh thickness, or choose Cloth.") }
                pieces[p].volume = volume
                let shear = fabric.shear
                pieces[p].shapeStrength = 15 * min(1, shear * 10) * min(Self.strength(shear), 1e6) / area
            }
        }
        if !pinned.isEmpty { buildTethers() }
    }

    private static func area(_ tri: SIMD3<Int32>, _ p: [SIMD3<Double>]) -> Double {
        simd_length(simd_cross(p[Int(tri.y)] - p[Int(tri.x)], p[Int(tri.z)] - p[Int(tri.x)])) / 2
    }

    /// `edges` must be sorted. Uses of the same edge become one link with the area of all of them.
    private static func links(_ edges: [EdgeUse], _ p: [SIMD3<Double>], _ strength: Double) -> [ClothLink] {
        var result = [ClothLink]()
        var k = 0
        while k < edges.count {
            var end = k, area = 0.0
            while end < edges.count, edges[end].isSame(edges[k]) { area += edges[end].area; end += 1 }
            let rest = simd_distance(p[Int(edges[k].low)], p[Int(edges[k].high)])
            let square = rest * rest
            let compliance = square > 0 && strength.isFinite ? square / (strength * max(area, square * 0.05)) : 0
            result.append(.init(a: edges[k].low, b: edges[k].high, rest: rest, compliance: compliance))
            k = end
        }
        return result
    }

    private static func triangulate(_ ids: [Int], _ p: [SIMD3<Double>], _ diagonals: inout [Int32], _ out: inout [SIMD3<Int32>]) {
        func add(_ a: Int, _ b: Int, _ c: Int) { out.append([Int32(a), Int32(b), Int32(c)]) }
        let n = ids.count
        if n == 3 { return add(ids[0], ids[1], ids[2]) }
        var normal = SIMD3<Double>.zero
        for k in 1..<(n - 1) { normal += simd_cross(p[ids[k]] - p[ids[0]], p[ids[k + 1]] - p[ids[0]]) }
        func turn(_ a: Int, _ b: Int, _ c: Int) -> Double { simd_dot(simd_cross(p[b] - p[a], p[c] - p[b]), normal) }
        if n == 4 {
            let first = min(turn(ids[0], ids[1], ids[2]), turn(ids[0], ids[2], ids[3])) > 0
            let second = min(turn(ids[0], ids[1], ids[3]), turn(ids[1], ids[2], ids[3])) > 0
            var useFirst = first || !second
            if first && second { useFirst = diagonals[ids[0]] + diagonals[ids[2]] <= diagonals[ids[1]] + diagonals[ids[3]] }
            if useFirst {
                add(ids[0], ids[1], ids[2]); add(ids[0], ids[2], ids[3])
                diagonals[ids[0]] += 1; diagonals[ids[2]] += 1
            } else {
                add(ids[0], ids[1], ids[3]); add(ids[1], ids[2], ids[3])
                diagonals[ids[1]] += 1; diagonals[ids[3]] += 1
            }
            return
        }
        // Ear clipping, and a plain fan for what is too large or too twisted for it.
        var left = ids
        while left.count > 3, n <= 512 {
            var ear: Int?, best = 0.0
            for k in left.indices {
                let a = left[(k + left.count - 1) % left.count], b = left[k], c = left[(k + 1) % left.count]
                guard turn(a, b, c) > 0 else { continue }
                let isFree = left.allSatisfy { q in
                    q == a || q == b || q == c || min(turn(a, b, q), turn(b, c, q), turn(c, a, q)) < 0
                }
                // The roundest ear first.
                let sides = simd_distance_squared(p[a], p[b]) + simd_distance_squared(p[b], p[c]) + simd_distance_squared(p[c], p[a])
                let quality = turn(a, b, c) / max(sides, 1e-300)
                if isFree, quality > best { ear = k; best = quality }
            }
            guard let ear else { break }
            add(left[(ear + left.count - 1) % left.count], left[ear], left[(ear + 1) % left.count])
            left.remove(at: ear)
        }
        for k in 1..<(left.count - 1) { add(left[0], left[k], left[k + 1]) }
    }

    private mutating func buildPieces(isSoft: Bool) {
        var parent = Array(rest.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        for link in links {
            let a = root(Int(link.a)), b = root(Int(link.b))
            if a != b { parent[max(a, b)] = min(a, b) }
        }
        var index = [Int](repeating: -1, count: rest.count)
        for i in rest.indices {
            let r = root(i)
            if index[r] < 0 { index[r] = pieces.count; pieces.append(.init()) }
            pieces[index[r]].points.append(Int32(i))
            pieces[index[r]].mass += mass[i]
            pieces[index[r]].restCenter += rest[i] * mass[i]
        }
        for (t, tri) in triangles.enumerated() { pieces[index[root(Int(tri.x))]].triangles.append(Int32(t)) }
        for p in pieces.indices { pieces[p].restCenter /= pieces[p].mass }
    }

    /// The nearest pin of every point along the links.
    private mutating func buildTethers() {
        var starts = [Int](repeating: 0, count: rest.count + 1)
        for link in links { starts[Int(link.a) + 1] += 1; starts[Int(link.b) + 1] += 1 }
        for i in rest.indices { starts[i + 1] += starts[i] }
        var fill = starts
        var neighbors = [(Int32, Double)](repeating: (0, 0), count: links.count * 2)
        for link in links {
            neighbors[fill[Int(link.a)]] = (link.b, link.rest); fill[Int(link.a)] += 1
            neighbors[fill[Int(link.b)]] = (link.a, link.rest); fill[Int(link.b)] += 1
        }
        var distance = [Double](repeating: .infinity, count: rest.count)
        var pin = [Int32](repeating: -1, count: rest.count)
        var heap = ClothHeap()
        for i in pinned where pin[i] < 0 { distance[i] = 0; pin[i] = Int32(i); heap.push(0, Int32(i)) }
        while let (d, i) = heap.pop() {
            guard d <= distance[Int(i)] else { continue }
            for k in starts[Int(i)]..<starts[Int(i) + 1] {
                let (j, length) = neighbors[k]
                if d + length < distance[Int(j)] {
                    distance[Int(j)] = d + length
                    pin[Int(j)] = pin[Int(i)]
                    heap.push(d + length, j)
                }
            }
        }
        for i in rest.indices where weight[i] > 0 && pin[i] >= 0 {
            tethers.append(.init(point: Int32(i), pin: pin[i], length: distance[i]))
        }
    }

    /// One use of an edge by a face.
    private struct EdgeUse: Comparable {
        var low: Int32
        var high: Int32
        var area: Double
        /// -1 when the face is not a triangle.
        var triangle: Int32
        var isForward: Bool

        init(_ a: Int, _ b: Int, _ area: Double, _ triangle: Int32) {
            low = Int32(min(a, b))
            high = Int32(max(a, b))
            self.area = area
            self.triangle = triangle
            isForward = a < b
        }

        var key: UInt64 { UInt64(UInt32(low)) << 32 | UInt64(UInt32(high)) }
        func isSame(_ other: Self) -> Bool { low == other.low && high == other.high }
        static func < (l: Self, r: Self) -> Bool { l.key != r.key ? l.key < r.key : l.triangle < r.triangle }
    }
}

private struct ClothHeap {
    private var items = [(Double, Int32)]()

    private func isBefore(_ a: Int, _ b: Int) -> Bool {
        items[a].0 != items[b].0 ? items[a].0 < items[b].0 : items[a].1 < items[b].1
    }

    mutating func push(_ distance: Double, _ point: Int32) {
        items.append((distance, point))
        var i = items.count - 1
        while i > 0, isBefore(i, (i - 1) / 2) { items.swapAt(i, (i - 1) / 2); i = (i - 1) / 2 }
    }

    mutating func pop() -> (Double, Int32)? {
        guard let first = items.first else { return nil }
        let last = items.removeLast()
        if !items.isEmpty {
            items[0] = last
            var i = 0
            while true {
                var least = i
                for child in [2 * i + 1, 2 * i + 2] where child < items.count && isBefore(child, least) { least = child }
                if least == i { break }
                items.swapAt(i, least)
                i = least
            }
        }
        return first
    }
}

extension SIMD3<Double> {
    /// Finite and small enough to compute with.
    var isUsable: Bool { abs(x) <= 1e9 && abs(y) <= 1e9 && abs(z) <= 1e9 }
}

enum ClothMath {
    /// Zero when flat. Nil when a side has no area.
    static func angle(_ h: ClothHinge, _ p: [SIMD3<Double>]) -> Double? {
        let a = p[Int(h.a)], c = p[Int(h.c)] - a, d = p[Int(h.d)] - a
        let edge = p[Int(h.b)] - a
        let n = simd_cross(edge, c), m = simd_cross(d, edge)
        let length = simd_length(edge)
        let floor = 1e-6 * length * length
        guard length > 0, simd_length(n) > floor, simd_length(m) > floor else { return nil }
        return arc(simd_dot(simd_cross(n, m), edge) / length, simd_dot(n, m))
    }

    /// `atan2` to about a millionth of a radian, in a fraction of the time.
    @inline(__always)
    static func arc(_ y: Double, _ x: Double) -> Double {
        let ay = abs(y), ax = abs(x), large = max(ax, ay)
        guard large > 0 else { return 0 }
        // Reduce to a slope of at most tan(22.5°), where the series is short.
        var t = min(ax, ay) / large, base = 0.0
        if t > 0.41421356237309503 { t = (t - 1) / (t + 1); base = .pi / 4 }
        let s = t * t
        var angle = base + t * (1 - s * (1.0 / 3 - s * (0.2 - s * (1.0 / 7 - s * (1.0 / 9 - s * (1.0 / 11 - s / 13))))))
        if ay > ax { angle = .pi / 2 - angle }
        if x < 0 { angle = .pi - angle }
        return y < 0 ? -angle : angle
    }

    /// Six times the signed volume.
    static func volume(_ which: [Int32], _ triangles: [SIMD3<Int32>], _ p: [SIMD3<Double>], around center: SIMD3<Double>) -> Double {
        var sum = 0.0
        for t in which {
            let tri = triangles[Int(t)]
            sum += simd_dot(p[Int(tri.x)] - center, simd_cross(p[Int(tri.y)] - center, p[Int(tri.z)] - center))
        }
        return sum
    }

    /// Weights of the three corners at the point of a triangle closest to `p`.
    @inline(__always)
    static func closest(_ p: SIMD3<Double>, _ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) -> SIMD3<Double> {
        let ab = b - a, ac = c - a, ap = p - a
        let d1 = simd_dot(ab, ap), d2 = simd_dot(ac, ap)
        if d1 <= 0 && d2 <= 0 { return [1, 0, 0] }
        let bp = p - b
        let d3 = simd_dot(ab, bp), d4 = simd_dot(ac, bp)
        if d3 >= 0 && d4 <= d3 { return [0, 1, 0] }
        let vc = d1 * d4 - d3 * d2
        if vc <= 0 && d1 >= 0 && d3 <= 0 { let v = d1 / max(d1 - d3, 1e-300); return [1 - v, v, 0] }
        let cp = p - c
        let d5 = simd_dot(ab, cp), d6 = simd_dot(ac, cp)
        if d6 >= 0 && d5 <= d6 { return [0, 0, 1] }
        let vb = d5 * d2 - d1 * d6
        if vb <= 0 && d2 >= 0 && d6 <= 0 { let w = d2 / max(d2 - d6, 1e-300); return [1 - w, 0, w] }
        let va = d3 * d6 - d5 * d4
        if va <= 0 && d4 - d3 >= 0 && d5 - d6 >= 0 {
            let w = (d4 - d3) / max((d4 - d3) + (d5 - d6), 1e-300)
            return [0, 1 - w, w]
        }
        let sum = va + vb + vc
        guard sum > 0 else { return [1, 0, 0] }
        return [va / sum, vb / sum, vc / sum]
    }
}
