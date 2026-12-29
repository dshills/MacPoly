import Foundation
import simd

/// Finds surfaces that lie in the same place, such as a lid whose top is level with the box below it. A ray hits both at
/// the same distance, so the tracer needs a fixed rule for which one it shows. Everything else can skip that rule.
struct OverlappingSurfaces {
    /// One part of an object. Its triangles are moved by each of `placements`.
    struct Part {
        let vertices: [PTVertex]
        let indices: ArraySlice<UInt32>
        var placements: [simd_float4x4]
        /// Particles touch each other by chance, and only a short while.
        var isCrowd = false
    }

    /// Beyond this many triangles nothing is searched, because it would take too long.
    static let limit = 24_000_000
    /// Beyond this many triangles of particles, only the other surfaces are searched. The search runs for every rendered frame.
    static let crowdLimit = 1_000_000

    private struct Entry { var key: UInt64, part: UInt32, placement: UInt32, triangle: UInt32 }
    private struct Flat { var a, b, c, low, high: SIMD2<Float>; var entry: Entry, marked = false }
    private final class Shared<T>: @unchecked Sendable {
        let values: UnsafeMutableBufferPointer<T>
        init(_ count: Int, _ value: T) { values = .allocate(capacity: count); values.initialize(repeating: value) }
        deinit { values.deinitialize(); values.deallocate() }
    }

    /// One bit for each triangle that another one overlaps, for each part. Empty for a part without any.
    static func marks(_ parts: [Part]) -> [[UInt32]] {
        var parts = parts
        if parts.reduce(0, { $1.isCrowd ? $0 + $1.indices.count / 3 * $1.placements.count : $0 }) > crowdLimit {
            for i in parts.indices where parts[i].isCrowd { parts[i].placements = [] }
        }
        return search(parts)
    }

    /// Local to one tracer and one ordered set of immutable submesh ranges.
    /// Retain only the previous pass. The interleaved words share storage with
    /// the returned masks and the extra input bits are bounded by the work budget.
    struct Refinements: Sendable {
        fileprivate struct Result: Sendable {
            let bits, words: [UInt32]
            let work, planes: Int
        }
        fileprivate var results: [Int: Result] = [:]
        fileprivate(set) var reused = 0
    }

    /// Interleave the original overlap word with a conservative mask for crossings
    /// between marked and unmarked interiors. Either face can win the first hit.
    static func transportMarks(_ parts: [Part]) -> [[UInt32]] {
        var none: Refinements?
        return transportMarks(parts, refinements: &none)
    }

    /// The caller must clear refinements when the geometry or range order changes.
    /// Recompute the world-space bits even for stationary parts. A moving neighbour
    /// may have entered or left their plane. Only crossings() is in object space.
    static func transportMarks(_ parts: [Part], refinements: inout Refinements?) -> [[UInt32]] {
        let previous = refinements
        if previous != nil { refinements = Refinements() }
        let original = marks(parts)
        var budget = 8_000_000
        // Once this optional refinement runs out, keep the broad-phase results.
        var planeChecks = 100_000
        return parts.indices.map { index in
            let bits = original[index]
            guard !bits.isEmpty else { return [] }
            if let result = previous?.results[index], result.bits == bits,
               result.work <= budget, result.planes <= planeChecks {
                // A hit must leave precisely the same budget for later parts.
                budget -= result.work
                planeChecks -= result.planes
                refinements?.results[index] = result
                refinements?.reused += 1
                return result.words
            }
            var words = [UInt32](repeating: 0, count: 2 * bits.count)
            for i in bits.indices { words[2*i] = bits[i] }
            let part = parts[index], count = part.indices.count / 3
            let marked = bits.reduce(0) { $0 + $1.nonzeroBitCount }
            guard marked < count else { return words }
            // Dense or oversized parts must fall back to querying every hit,
            // never to a partial mask. Keep padding bits clear.
            let work = budget, planes = planeChecks
            if count > 524_288 || budget < count ||
                !crossings(part, bits, marked, &words, &budget, &planeChecks) {
                for i in bits.indices { words[2*i+1] = .max }
                words[words.count-1] >>= (32 - count % 32) % 32
            } else if planeChecks > 0 {
                // Never retain a fallback or a partially refined result that
                // might have omitted plane tests because of an exhausted budget.
                refinements?.results[index] = .init(bits: bits, words: words,
                                                    work: work - budget, planes: planes - planeChecks)
            }
            return words
        }
    }

    private struct Box {
        let low, high: SIMD3<Float>
        let triangle: Int
        let flatAxis: Int
    }

    /// Large flat walls can share a corner but cover nearly identical boxes.
    /// Only refine pairs in exactly the same axis-aligned plane. Test their
    /// padded interiors along the six in-plane edge normals.
    private static func separated(_ part: Part, _ a: Box, _ b: Box) -> Bool {
        let axis = a.flatAxis
        func vertex(_ triangle: Int, _ corner: Int) -> SIMD4<Float> {
            let i = part.indices.startIndex + 3 * triangle + corner
            return part.vertices[Int(part.indices[i])].positionAndU
        }
        guard vertex(a.triangle, 0)[axis] == vertex(b.triangle, 0)[axis] else { return false }
        typealias Point = SIMD2<Double>
        typealias Face = (Point, Point, Point)
        func face(_ triangle: Int) -> Face {
            func point(_ corner: Int) -> Point {
                let p = vertex(triangle, corner)
                return Point(Double(p[(axis + 1) % 3]), Double(p[(axis + 2) % 3]))
            }
            return (point(0), point(1), point(2))
        }
        func padding(_ f: Face) -> Point {
            let extent = simd_max(abs(f.0), simd_max(abs(f.1), abs(f.2)))
            return extent * (16 * Double(Float.ulpOfOne)) + Point(repeating: 1e-6)
        }
        let p = face(a.triangle), q = face(b.triangle)
        let pad = padding(p) + padding(q)
        func gap(_ edge: Point) -> Bool {
            let normal = Point(-edge.y, edge.x)
            func interval(_ f: Face) -> (low: Double, high: Double) {
                let values = SIMD3(simd_dot(f.0, normal), simd_dot(f.1, normal), simd_dot(f.2, normal))
                // Same barycentric inset as the boxes. Each projected vertex
                // gets 0.00025 of the other two and retains 0.9995 of itself.
                let shift = values.sum() * 0.00025
                return (values.min() * 0.99925 + shift, values.max() * 0.99925 + shift)
            }
            let x = interval(p), y = interval(q)
            let margin = simd_dot(pad, abs(normal)) + 0.0005 * simd_length(normal)
            return x.low - y.high > margin || y.low - x.high > margin
        }
        return gap(p.1 - p.0) || gap(p.2 - p.1) || gap(p.0 - p.2) ||
               gap(q.1 - q.0) || gap(q.2 - q.1) || gap(q.0 - q.2)
    }

    private static func crossings(_ part: Part, _ bits: [UInt32], _ marked: Int,
                                  _ words: inout [UInt32], _ budget: inout Int, _ planeChecks: inout Int) -> Bool {
        let count = part.indices.count / 3
        budget -= count
        var on: [Box] = [], off: [Box] = []
        on.reserveCapacity(marked)
        off.reserveCapacity(count - marked)
        var minimum = SIMD3<Float>(repeating: .infinity), maximum = -minimum
        for t in 0..<count {
            let start = part.indices.startIndex + 3*t
            func vertex(_ i: Int) -> SIMD3<Float> {
                let p = part.vertices[Int(part.indices[start+i])].positionAndU
                return [p.x, p.y, p.z]
            }
            let a = vertex(0), b = vertex(1), c = vertex(2)
            let lo = simd_min(a, simd_min(b, c)), hi = simd_max(a, simd_max(b, c))
            // Each extremum moves toward the centroid. Keep weights >= 0.00025
            // (the shader needs > 0.001), expanding outward for float rounding.
            let pad = simd_max(abs(lo), abs(hi)) * (16 * Float.ulpOfOne) + SIMD3<Float>(repeating: 1e-6)
            let low = lo + ((a-lo) + (b-lo) + (c-lo)) * 0.00025 - pad
            let high = hi - ((hi-a) + (hi-b) + (hi-c)) * 0.00025 + pad
            guard all(low .<= high), all(abs(low) .<= Float.greatestFiniteMagnitude),
                  all(abs(high) .<= Float.greatestFiniteMagnitude) else { return false }
            let flatAxis = lo.x == hi.x ? 0 : lo.y == hi.y ? 1 : lo.z == hi.z ? 2 : -1
            let box = Box(low: low, high: high, triangle: t, flatAxis: flatAxis)
            if bits[t >> 5] & (1 << (t & 31)) != 0 { on.append(box) } else { off.append(box) }
            minimum = simd_min(minimum, low)
            maximum = simd_max(maximum, high)
        }
        let span = maximum - minimum
        let axis = span.x >= max(span.y, span.z) ? 0 : span.y >= span.z ? 1 : 2
        on.sort { $0.low[axis] < $1.low[axis] }
        off.sort { $0.low[axis] < $1.low[axis] }
        // Visit each opposite-class pair once, from the earlier lower bound.
        var i = 0, j = 0
        while i < on.count && j < off.count {
            let first = on[i].low[axis] <= off[j].low[axis]
            let a = first ? on[i] : off[j]
            let others = first ? off[j...] : on[i...]
            if first { i += 1 } else { j += 1 }
            for b in others {
                if b.low[axis] > a.high[axis] { break }
                guard budget > 0 else { return false }
                budget -= 1
                if all(a.low .<= b.high) && all(b.low .<= a.high) {
                    if a.flatAxis >= 0 && a.flatAxis == b.flatAxis && planeChecks > 0 {
                        planeChecks -= 1
                        if separated(part, a, b) { continue }
                    }
                    words[2 * (a.triangle >> 5) + 1] |= 1 << (a.triangle & 31)
                    words[2 * (b.triangle >> 5) + 1] |= 1 << (b.triangle & 31)
                }
            }
        }
        return true
    }

    private static func search(_ parts: [Part]) -> [[UInt32]] {
        let total = parts.reduce(0) { $0 + $1.indices.count / 3 * $1.placements.count }
        guard total > 1, total <= limit else { return parts.map { _ in [] } }

        var jobs: [(part: Int, placement: Int, triangles: Range<Int>)] = []
        for (p, part) in parts.enumerated() {
            for m in part.placements.indices {
                for start in stride(from: 0, to: part.indices.count / 3, by: 65_536) {
                    jobs.append((p, m, start..<min(start + 65_536, part.indices.count / 3)))
                }
            }
        }
        let work = jobs, reach = parts.reduce(Float(1)) { far, part in
            part.placements.reduce(far) { max($0, abs($1.columns.3.x), abs($1.columns.3.y), abs($1.columns.3.z)) }
        }
        let step = max(1e-5, reach * 4e-6), bins = 256
        let lanes = max(1, min(work.count, ProcessInfo.processInfo.activeProcessorCount * 4))
        let sorted = Shared<[[Entry]]>(lanes, [])
        DispatchQueue.concurrentPerform(iterations: lanes) { lane in
            var out = [[Entry]](repeating: [], count: bins)
            for job in stride(from: lane, to: work.count, by: lanes).map({ work[$0] }) {
                let part = parts[job.part], matrix = part.placements[job.placement]
                part.vertices.withUnsafeBufferPointer { vertices in part.indices.withUnsafeBufferPointer { indices in
                    for t in job.triangles {
                        // Subtract in object space. Rounding the translated corners
                        // first can send opposite triangulations of the same small
                        // face to different plane bins, bypassing Metal's tie rule.
                        let (a, b, c) = corners(vertices, indices, t, matrix_identity_float4x4)
                        let u = matrix * SIMD4(b - a, 0), v = matrix * SIMD4(c - a, 0)
                        let center = matrix * SIMD4((a + b + c) / 3, 1)
                        var n = simd_cross(SIMD3(u.x, u.y, u.z), SIMD3(v.x, v.y, v.z))
                        let size = simd_length(n)
                        guard size > 1e-20, size.isFinite else { continue }
                        n /= size
                        let m = abs(n), lead = m.x >= m.y && m.x >= m.z ? n.x : m.y >= m.z ? n.y : n.z
                        if lead < 0 { n = -n }
                        let q = SIMD3<Int32>((n * 64).rounded(.toNearestOrAwayFromZero)), d = simd_dot(n, SIMD3(center.x, center.y, center.z)) / step
                        guard abs(d) < 1e9 else { continue }
                        let facing = UInt64(UInt32(bitPattern: q.x &* 16_641 &+ q.y &* 129 &+ q.z))
                        // Two grids half a step apart, so that neighbours never fall on two sides of a line in both.
                        for grid in 0..<2 {
                            let shift: Float = grid == 0 ? 0 : 0.5
                            var key = facing << 32 ^ UInt64(UInt32(bitPattern: Int32((d + shift).rounded(.down)))) << 1 ^ UInt64(grid)
                            key = (key ^ key >> 30) &* 0xBF58476D1CE4E5B9
                            key = (key ^ key >> 27) &* 0x94D049BB133111EB
                            key ^= key >> 31
                            out[Int(key >> 56)].append(Entry(key: key, part: UInt32(job.part), placement: UInt32(job.placement), triangle: UInt32(t)))
                        }
                    }
                } }
            }
            sorted.values[lane] = out
        }

        let found = Shared<[SIMD2<UInt32>]>(bins, [])
        DispatchQueue.concurrentPerform(iterations: bins) { bin in
            var entries: [Entry] = [], hits: [SIMD2<UInt32>] = []
            for lane in 0..<lanes { entries += sorted.values[lane][bin] }
            entries.sort { $0.key < $1.key }
            var start = 0
            while start < entries.count {
                var end = start + 1
                while end < entries.count, entries[end].key == entries[start].key { end += 1 }
                if end - start > 1 { search(entries[start..<end], parts, &hits) }
                start = end
            }
            found.values[bin] = hits
        }
        var marks = [[UInt32]](repeating: [], count: parts.count)
        for hits in found.values {
            for hit in hits {
                let part = Int(hit.x)
                if marks[part].isEmpty { marks[part] = [UInt32](repeating: 0, count: (parts[part].indices.count / 3 + 31) / 32) }
                marks[part][Int(hit.y >> 5)] |= 1 << (hit.y & 31)
            }
        }
        return marks
    }

    private static func corners(_ vertices: UnsafeBufferPointer<PTVertex>, _ indices: UnsafeBufferPointer<UInt32>, _ triangle: Int,
                                _ m: simd_float4x4) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) {
        func place(_ i: Int) -> SIMD3<Float> {
            let p = vertices[Int(indices[triangle * 3 + i])].positionAndU, w = m.columns.0 * p.x + m.columns.1 * p.y + m.columns.2 * p.z + m.columns.3
            return SIMD3(w.x, w.y, w.z)
        }
        return (place(0), place(1), place(2))
    }

    /// Triangles in one plane, from left to right.
    private static func search(_ group: ArraySlice<Entry>, _ parts: [Part], _ found: inout [SIMD2<UInt32>]) {
        var axis = -1
        var flat = group.map { entry in
            let part = parts[Int(entry.part)]
            let (a, b, c) = part.vertices.withUnsafeBufferPointer { v in part.indices.withUnsafeBufferPointer { corners(v, $0, Int(entry.triangle), part.placements[Int(entry.placement)]) } }
            if axis < 0 { let n = abs(simd_cross(b - a, c - a)); axis = n.x >= n.y && n.x >= n.z ? 0 : n.y >= n.z ? 1 : 2 }
            func drop(_ p: SIMD3<Float>) -> SIMD2<Float> { axis == 0 ? [p.y, p.z] : axis == 1 ? [p.x, p.z] : [p.x, p.y] }
            let p = drop(a), q = drop(b), r = drop(c)
            return Flat(a: p, b: q, c: r, low: simd_min(p, simd_min(q, r)), high: simd_max(p, simd_max(q, r)), entry: entry)
        }
        flat.sort { $0.low.x < $1.low.x }
        for i in flat.indices {
            var one = flat[i]
            for j in flat.index(after: i)..<flat.endIndex {
                let two = flat[j]
                if two.low.x >= one.high.x { break }
                if two.low.y >= one.high.y || two.high.y <= one.low.y || (one.marked && two.marked) { continue }
                if overlap(one, two) { one.marked = true; flat[j].marked = true }
            }
            if one.marked { found.append([one.entry.part, one.entry.triangle]) }
        }
    }

    /// Neighbours that only share an edge or a corner do not overlap.
    private static func overlap(_ one: Flat, _ two: Flat) -> Bool {
        let p = (one.a, one.b, one.c), q = (two.a, two.b, two.c)
        func meets(_ edge: SIMD2<Float>) -> Bool {
            let axis = SIMD2(-edge.y, edge.x)
            let u = SIMD3(simd_dot(p.0, axis), simd_dot(p.1, axis), simd_dot(p.2, axis)), v = SIMD3(simd_dot(q.0, axis), simd_dot(q.1, axis), simd_dot(q.2, axis))
            let shared = min(u.max(), v.max()) - max(u.min(), v.min())
            return !(shared <= 1e-3 * min(u.max() - u.min(), v.max() - v.min()))
        }
        return meets(p.1 - p.0) && meets(p.2 - p.1) && meets(p.0 - p.2) &&
               meets(q.1 - q.0) && meets(q.2 - q.1) && meets(q.0 - q.2)
    }
}
