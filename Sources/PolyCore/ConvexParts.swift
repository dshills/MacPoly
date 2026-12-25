import Foundation
import simd

/// Splits a hollow shape into a few convex hulls, so that physics keeps doorways, seats and gaps open.
///
/// A coarse grid tells solid space from the space around it. The part whose hull blocks most free space
/// is cut in two along the plane that frees most of it, until little is blocked or the hulls run out.
/// Every hull wraps the original surface inside its part, so nothing solid is lost at a cut.
public struct ConvexParts: Sendable {
    public struct Options: Sendable, Hashable {
        /// The most hulls to make.
        public var limit: Int
        /// Free space that one hull may still block, as a share of the hull around everything.
        public var tolerance: Double
        /// About how many cells the grid has. Tests without optimisation take fewer.
        var cells = 200_000.0
        public init(limit: Int = 16, tolerance: Double = 0.004) {
            self.limit = limit
            self.tolerance = tolerance
        }
    }

    public let hulls: [ConvexHull]
    /// Free space that the hulls still block, as a share of what one hull around everything would block.
    public let blocked: Double

    /// Triangles count counterclockwise from outside, though a shell built inside out is turned. Holes and loose pieces are fine.
    /// `covering` takes the points of a finer version of the shape, which the hulls then also enclose.
    public init(points: [SIMD3<Double>], triangles: [SIMD3<Int>], covering all: [SIMD3<Double>] = [], options: Options = .init()) throws {
        guard (1...256).contains(options.limit), options.tolerance.isFinite, options.tolerance >= 0 else {
            throw PolyCoreError.invalidOperation("Choose between 1 and 256 hulls.")
        }
        guard points.count >= 3, !triangles.isEmpty, points.allSatisfy(\.isFinite),
              triangles.allSatisfy({ simd_reduce_min($0) >= 0 && simd_reduce_max($0) < points.count }) else {
            throw PolyCoreError.invalidOperation("Add geometry before fitting a collision shape.")
        }
        let soup = triangles.map { Triangle(points[$0.x], points[$0.y], points[$0.z]) }.filter { $0.area > 0 }
        guard !soup.isEmpty else { throw PolyCoreError.invalidOperation("Add geometry before fitting a collision shape.") }
        let grid = Grid(soup, cells: options.cells)
        let whole = try Part(soup, grid)
        let total = Double(max(1, whole.blocked.count))
        // Small notches, such as the steps of a stair, count by their own size.
        let allowed = max(1, min(options.tolerance * whole.hull.volume / grid.cellVolume, 0.02 * total))
        // A door in a thin wall is little of a large hut, so every hull is also judged by its own size.
        func enough(_ part: Part) -> Double { min(allowed, max(Self.fewest, Self.share * part.hull.volume / grid.cellVolume)) }

        // Shells that never touch are parts already, unless there are far too many of them.
        var parts = Self.shells(points, triangles)
        if parts.count > options.limit * 4 { parts = [parts.flatMap { $0 }] }
        var open = try parts.map { try Part($0, grid) }, done = [Part]()
        // Cuts may use some hulls more, because neighbors often fit into one again afterwards.
        let budget = options.limit + max(4, options.limit / 2)
        while let worst = open.indices.max(by: { open[$0].blocked.count < open[$1].blocked.count }) {
            try Task.checkCancellation()
            let part = open.remove(at: worst)
            guard Double(part.blocked.count) > enough(part), open.count + done.count + 2 <= budget,
                  let pieces = try part.split(grid, room: budget - open.count - done.count) else {
                done.append(part)
                continue
            }
            open += pieces
        }
        done = try Self.merged(done, grid, limit: options.limit, enough: enough)
        done.sort { ($0.hull.volume, $0.low.x, $0.low.y, $0.low.z) > ($1.hull.volume, $1.low.x, $1.low.y, $1.low.z) }
        hulls = try Self.covering(all, done.map(\.hull), slack: grid.cell * 1e-3)
        var still = Set<Int>()
        for part in done { still.formUnion(part.blocked) }
        blocked = Double(still.count) / total
    }

    /// How much of a hull may be free space, and how many cells of it are too few to tell.
    private static let share = 0.03, fewest = 6.0

    // MARK: - Geometry

    struct Triangle {
        var a, b, c: SIMD3<Double>
        init(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) { (self.a, self.b, self.c) = (a, b, c) }
        var cross: SIMD3<Double> { simd_cross(b - a, c - a) }
        var area: Double { simd_length(cross) / 2 }
    }

    struct Plane {
        var normal: SIMD3<Double>, offset: Double
        /// Runs along a face of the shape, so it leaves blocks instead of wedges.
        var alongFace = false
        func distance(_ p: SIMD3<Double>) -> Double { simd_dot(normal, p) - offset }
    }

    /// Solid, surface and free cells of a box around the shape.
    struct Grid {
        let origin: SIMD3<Double>, cell: Double, size: SIMD3<Int>
        /// Reached from outside without crossing the surface.
        private(set) var free: [Bool]
        var cellVolume: Double { cell * cell * cell }

        init(_ soup: [Triangle], cells: Double) {
            var low = soup[0].a, high = low
            for t in soup { low = simd_min(low, simd_min(t.a, simd_min(t.b, t.c))); high = simd_max(high, simd_max(t.a, simd_max(t.b, t.c))) }
            let extent = high - low, longest = simd_reduce_max(extent)
            // As fine as the number of cells allows, but never coarser than 24 along the longest side.
            var step = longest / 24
            for count in stride(from: 128.0, to: 24, by: -4) {
                let n = extent / (longest / count)
                if (n.x.rounded(.up) + 3) * (n.y.rounded(.up) + 3) * (n.z.rounded(.up) + 3) <= cells { step = longest / count; break }
            }
            cell = step
            // Off the usual round numbers, so that walls do not lie exactly between two cells.
            origin = low - step * SIMD3(1.37, 1.41, 1.43)
            let count = (extent / step + 3).rounded(.up)
            size = SIMD3(Int(count.x), Int(count.y), Int(count.z))
            var wall = [Bool](repeating: false, count: size.x * size.y * size.z)
            for t in soup { Self.cells(t, origin, step, size) { wall[$0] = true } }
            var outside = [Bool](repeating: false, count: wall.count), stack = [0]
            outside[0] = true
            while let index = stack.popLast() {
                for next in Self.neighbors(index, size) where !wall[next] && !outside[next] {
                    outside[next] = true
                    stack.append(next)
                }
            }
            free = outside
        }

        func center(_ index: Int) -> SIMD3<Double> {
            let x = index % size.x, y = index / size.x % size.y, z = index / (size.x * size.y)
            return origin + (SIMD3(Double(x), Double(y), Double(z)) + 0.5) * cell
        }

        func isFree(_ p: SIMD3<Double>) -> Bool {
            let q = ((p - origin) / cell).rounded(.down), x = Int(q.x), y = Int(q.y), z = Int(q.z)
            guard x >= 0, y >= 0, z >= 0, x < size.x, y < size.y, z < size.z else { return true }
            return free[x + size.x * (y + size.y * z)]
        }

        func neighbors(_ index: Int) -> [Int] { Self.neighbors(index, size) }
        func cells(_ t: Triangle, _ visit: (Int) -> Void) { Self.cells(t, origin, cell, size, visit) }

        private static func neighbors(_ index: Int, _ size: SIMD3<Int>) -> [Int] {
            let x = index % size.x, y = index / size.x % size.y, z = index / (size.x * size.y), row = size.x, layer = size.x * size.y
            var result = [Int]()
            result.reserveCapacity(6)
            if x > 0 { result.append(index - 1) }
            if x < size.x - 1 { result.append(index + 1) }
            if y > 0 { result.append(index - row) }
            if y < size.y - 1 { result.append(index + row) }
            if z > 0 { result.append(index - layer) }
            if z < size.z - 1 { result.append(index + layer) }
            return result
        }

        /// Every cell that a triangle touches, by the separating axis test.
        private static func cells(_ t: Triangle, _ origin: SIMD3<Double>, _ step: Double, _ size: SIMD3<Int>, _ visit: (Int) -> Void) {
            let a = (t.a - origin) / step, b = (t.b - origin) / step, c = (t.c - origin) / step
            let low = simd_min(a, simd_min(b, c)), high = simd_max(a, simd_max(b, c))
            let edges = [b - a, c - b, a - c], normal = simd_cross(edges[0], edges[1])
            var axes = [normal]
            for e in edges { axes += [SIMD3(0, -e.z, e.y), SIMD3(e.z, 0, -e.x), SIMD3(-e.y, e.x, 0)] }
            let tests = axes.map { axis -> (axis: SIMD3<Double>, low: Double, high: Double) in
                let p = simd_dot(axis, a), q = simd_dot(axis, b), r = simd_dot(axis, c), reach = simd_reduce_add(abs(axis)) / 2 + 1e-9
                return (axis, min(p, min(q, r)) - reach, max(p, max(q, r)) + reach)
            }
            func range(_ k: Int) -> ClosedRange<Int> { max(0, Int(low[k].rounded(.down)))...max(0, min(size[k] - 1, Int(high[k].rounded(.down)))) }
            for z in range(2) { for y in range(1) { for x in range(0) {
                let center = SIMD3(Double(x), Double(y), Double(z)) + 0.5
                if tests.allSatisfy({ let d = simd_dot($0.axis, center); return d >= $0.low && d <= $0.high }) { visit(x + size.x * (y + size.y * z)) }
            } } }
        }
    }

    // MARK: - Parts

    struct Part {
        let soup: [Triangle]
        let hull: ConvexHull
        /// Free cells inside the hull.
        let blocked: [Int]
        let low, high: SIMD3<Double>
        /// Where the part was cut off. The soup has no faces there, only their outline.
        let caps: [Plane]

        init(_ soup: [Triangle], _ grid: Grid, within candidates: [Int]? = nil, caps: [Plane] = []) throws {
            self.soup = soup
            self.caps = caps
            hull = try ConvexParts.hull(soup.flatMap { [$0.a, $0.b, $0.c] })
            var low = hull.points[0], high = low
            for p in hull.points { low = simd_min(low, p); high = simd_max(high, p) }
            (self.low, self.high) = (low, high)
            blocked = Self.blocked(hull, low, high, grid, candidates)
        }

        /// Free cells that share space with a hull. No surface runs through a free cell, so one that the hull reaches at all
        /// is blocked. Its middle alone would miss thin walls.
        private static func blocked(_ hull: ConvexHull, _ low: SIMD3<Double>, _ high: SIMD3<Double>, _ grid: Grid, _ candidates: [Int]?) -> [Int] {
            let planes = planes(hull), half = grid.cell / 2, box = half * 0.98
            let reach = planes.map { (abs($0.normal.x) + abs($0.normal.y) + abs($0.normal.z)) * half }
            var result = [Int]()
            func test(_ index: Int) {
                let p = grid.center(index)
                if p.x <= low.x - half || p.y <= low.y - half || p.z <= low.z - half || p.x >= high.x + half || p.y >= high.y + half || p.z >= high.z + half { return }
                var worst = -Double.infinity
                for i in 0..<planes.count {
                    let d = planes[i].distance(p)
                    if d >= reach[i] { return }
                    if d > worst { worst = d }
                }
                if worst < 0 || reaches(planes, into: p, half: box) { result.append(index) }
            }
            if let candidates {
                for index in candidates { test(index) }
            } else {
                // Only the cells around the hull, in the order of the grid.
                let first = simd_max(((low - grid.origin) / grid.cell).rounded(.down) - 1, .zero), last = ((high - grid.origin) / grid.cell).rounded(.down) + 1
                let end = SIMD3(min(Int(last.x), grid.size.x - 1), min(Int(last.y), grid.size.y - 1), min(Int(last.z), grid.size.z - 1))
                for z in Int(first.z)...end.z { for y in Int(first.y)...end.y { for x in Int(first.x)...end.x {
                    let index = x + grid.size.x * (y + grid.size.y * z)
                    if grid.free[index] { test(index) }
                } } }
            }
            return result
        }

        /// Whether a cell and a hull share space. A point walks between the two until it is in both.
        private static func reaches(_ planes: [Plane], into middle: SIMD3<Double>, half: Double) -> Bool {
            var p = middle
            for _ in 0..<12 {
                var worst = -Double.infinity, normal = SIMD3<Double>.zero
                for plane in planes {
                    let d = plane.distance(p)
                    if d > worst { (worst, normal) = (d, plane.normal) }
                }
                if worst < half * 1e-4 { return true }
                p = simd_clamp(p - normal * worst, middle - half, middle + half)
            }
            return false
        }

        static func planes(_ hull: ConvexHull) -> [Plane] {
            hull.triangles.compactMap { t in
                let normal = simd_cross(hull.points[t.y] - hull.points[t.x], hull.points[t.z] - hull.points[t.x]), length = simd_length(normal)
                guard length > 0 else { return nil }
                return Plane(normal: normal / length, offset: simd_dot(normal / length, hull.points[t.x]))
            }
        }

        /// The cut that frees most space, or nil when no cut helps.
        func split(_ grid: Grid, room: Int) throws -> [Part]? {
            try Task.checkCancellation()
            let planes = cuts(grid), results = Results(planes.count)
            DispatchQueue.concurrentPerform(iterations: planes.count) { results.set($0, attempt(planes[$0], grid, room: room)) }
            // The first of equals wins, so the same shape always gives the same hulls.
            return results.list.compactMap { $0 }.min { $0.score < $1.score }?.parts
        }

        private final class Results: @unchecked Sendable {
            private(set) var list: [(score: Double, parts: [Part])?]
            private let lock = NSLock()
            init(_ count: Int) { list = .init(repeating: nil, count: count) }
            func set(_ index: Int, _ value: (score: Double, parts: [Part])?) { lock.withLock { list[index] = value } }
        }

        private func attempt(_ plane: Plane, _ grid: Grid, room: Int) -> (score: Double, parts: [Part])? {
            let now = Double(blocked.count)
            guard let (above, below) = cut(plane, grid) else { return nil }
            var parts = [Part]()
            for (number, side) in [above, below].enumerated() {
                for piece in pieces(side, grid, side: number == 0 ? plane : Plane(normal: -plane.normal, offset: -plane.offset)) {
                    if let part = try? Part(piece, grid, within: blocked, caps: caps + [plane]) { parts.append(part) }
                }
            }
            guard parts.count >= 2, parts.count <= room else { return nil }
            // Hulls hold everything solid, so whatever volume they save was free space.
            let volumes = parts.map(\.hull.volume), filled = volumes.reduce(0, +), waste = now * grid.cellVolume
            let soon = parts.reduce(0) { $0 + $1.halved(grid) }
            guard soon < hull.volume - 0.05 * waste else { return nil }
            let uneven = (volumes.max() ?? 0) / max(filled, 1e-300), corners = Double(parts.reduce(0) { $0 + $1.hull.points.count }) / Double(parts.count)
            return (filled + soon + waste * (0.01 * Double(parts.count) + 0.02 * uneven + 0.005 * corners + (plane.alongFace ? 0 : 0.15)), parts)
        }

        /// Both sides of a cut. Where it crosses an earlier cut, no face tells how far the solid reaches,
        /// so an edge without area marks it on both sides.
        private func cut(_ plane: Plane, _ grid: Grid) -> (above: [Triangle], below: [Triangle])? {
            let extent = simd_length(high - low), near = extent * 1e-7
            var above = [Triangle](), below = [Triangle]()
            for t in soup { ConvexParts.clip(t, plane, extent * 1e-9, &above, &below) }
            guard !above.isEmpty, !below.isEmpty else { return nil }
            guard !caps.isEmpty else { return (above, below) }
            let edge = (above + below).flatMap { [$0.a, $0.b, $0.c] }.filter { abs(plane.distance($0)) < near }
            for cap in caps {
                let line = simd_cross(plane.normal, cap.normal)
                guard simd_length(line) > 1e-6 else { continue }
                let along = edge.filter { abs(cap.distance($0)) < near }.map { (simd_dot($0, line), $0) }.sorted { $0.0 < $1.0 }.map(\.1)
                for (p, q) in zip(along, along.dropFirst()) where simd_distance(p, q) > near {
                    let steps = max(2, Int((simd_distance(p, q) / grid.cell).rounded(.up)))
                    guard (1..<steps).allSatisfy({ !grid.isFree(p + (q - p) * (Double($0) / Double(steps))) }) else { continue }
                    above.append(Triangle(p, q, q))
                    below.append(Triangle(p, q, q))
                }
            }
            return (above, below)
        }

        /// The volume left after the best cut through the middle. Half a ring covers as much of its opening
        /// as the whole ring, and only the next cut shows that halving it was right.
        private func halved(_ grid: Grid) -> Double {
            guard !blocked.isEmpty else { return hull.volume }
            return (0..<3).reduce(hull.volume) { best, axis in
                var normal = SIMD3<Double>.zero
                normal[axis] = 1
                let plane = Plane(normal: normal, offset: (low[axis] + high[axis]) / 2)
                guard let (above, below) = cut(plane, grid) else { return best }
                let sides = [above, below].compactMap { try? ConvexParts.hull($0.flatMap { [$0.a, $0.b, $0.c] }).volume }
                return sides.count == 2 ? min(best, sides[0] + sides[1]) : best
            }
        }

        /// Along the faces beside each inner corner, halfway between them, and evenly across the part.
        private func cuts(_ grid: Grid) -> [Plane] {
            struct Key: Hashable { let x, y, z, d: Int }
            struct Spot: Hashable { let x, y, z: Int }
            struct Edge: Hashable { let a, b: Spot }
            let extent = simd_length(high - low), middle = (low + high) / 2
            func spot(_ p: SIMD3<Double>) -> Spot { let q = ((p - low) / (extent * 1e-6)).rounded(.toNearestOrAwayFromZero); return Spot(x: Int(q.x), y: Int(q.y), z: Int(q.z)) }
            var weights = [Key: (weight: Double, plane: Plane)]()
            func add(_ normal: SIMD3<Double>, _ point: SIMD3<Double>, _ weight: Double, alongFace: Bool) {
                let length = simd_length(normal)
                guard length > 1e-9 else { return }
                var n = normal / length
                let lead = abs(n.x) > 1e-6 ? n.x : abs(n.y) > 1e-6 ? n.y : n.z
                if lead < 0 { n = -n }
                let q: SIMD3<Double> = (n * 50).rounded(.toNearestOrAwayFromZero), d: Double = simd_dot(n, point - middle) / extent
                let key = Key(x: Int(q.x), y: Int(q.y), z: Int(q.z), d: Int((d * 60).rounded()))
                weights[key] = ((weights[key]?.weight ?? 0) + weight, weights[key]?.plane ?? Plane(normal: n, offset: simd_dot(n, point), alongFace: alongFace))
            }
            var sides = [Edge: (normal: SIMD3<Double>, tip: SIMD3<Double>)]()
            for t in soup {
                let normal = simd_normalize(t.cross)
                guard normal.isFinite else { continue }
                for (a, b, c) in [(t.a, t.b, t.c), (t.b, t.c, t.a), (t.c, t.a, t.b)] {
                    let from = spot(a), to = spot(b)
                    guard let other = sides[Edge(a: to, b: from)] else { sides[Edge(a: from, b: to)] = (normal, c); continue }
                    // The tip of the neighbor rises above this face at an inner corner.
                    let rise = simd_dot(normal, other.tip - a)
                    guard rise > extent * 1e-5, simd_dot(normal, other.normal) < 0.9995 else { continue }
                    let weight = simd_length(b - a) * min(1, rise / extent * 8)
                    add(normal, a, weight, alongFace: true)
                    add(other.normal, a, weight, alongFace: true)
                    add(normal - other.normal, a, weight, alongFace: false)
                }
            }
            var result = weights.sorted { ($0.value.weight, $0.key.d, $0.key.x, $0.key.y, $0.key.z) > ($1.value.weight, $1.key.d, $1.key.x, $1.key.y, $1.key.z) }.prefix(28).map(\.value.plane)
            for axis in 0..<3 where high[axis] - low[axis] > grid.cell * 2 {
                var normal = SIMD3<Double>.zero
                normal[axis] = 1
                for step in 1...7 { result.append(Plane(normal: normal, offset: low[axis] + (high[axis] - low[axis]) * Double(step) / 8)) }
            }
            return result
        }

        /// Pieces of one side that hang together through solid space.
        private func pieces(_ soup: [Triangle], _ grid: Grid, side plane: Plane) -> [[Triangle]] {
            var label = [Int: Int](), cellsOf = [Int](), first = [Int](repeating: -1, count: soup.count)
            for (number, t) in soup.enumerated() {
                grid.cells(t) { index in
                    if first[number] < 0 { first[number] = index }
                    if label.updateValue(-1, forKey: index) == nil { cellsOf.append(index) }
                }
            }
            var count = 0
            for start in cellsOf where label[start] == -1 {
                var stack = [start]
                label[start] = count
                while let index = stack.popLast() {
                    for next in grid.neighbors(index) {
                        if let known = label[next] {
                            guard known == -1 else { continue }
                        } else {
                            // Through the inside of the shape, but not across the cut.
                            let p = grid.center(next)
                            guard !grid.free[next], plane.distance(p) > grid.cell / 2, simd_reduce_min(p - low) > 0, simd_reduce_min(high - p) > 0 else { continue }
                        }
                        label[next] = count
                        stack.append(next)
                    }
                }
                count += 1
            }
            guard count > 1 else { return [soup] }
            var result = [[Triangle]](repeating: [], count: count)
            for (number, t) in soup.enumerated() where first[number] >= 0 { result[label[first[number]] ?? 0].append(t) }
            return result.filter { !$0.isEmpty }
        }
    }

    /// Keeps the part of a triangle on each side of a plane.
    static func clip(_ t: Triangle, _ plane: Plane, _ slack: Double, _ above: inout [Triangle], _ below: inout [Triangle]) {
        let p = [t.a, t.b, t.c], d = p.map(plane.distance)
        if d.allSatisfy({ $0 >= -slack }) {
            // A face that lies in the plane belongs to the side it closes.
            if d.allSatisfy({ $0 <= slack }), simd_dot(t.cross, plane.normal) > 0 { below.append(t) } else { above.append(t) }
            return
        }
        if d.allSatisfy({ $0 <= slack }) { below.append(t); return }
        var upper = [SIMD3<Double>](), lower = [SIMD3<Double>]()
        for i in 0..<3 {
            let j = (i + 1) % 3
            if d[i] >= -slack { upper.append(p[i]) }
            if d[i] <= slack { lower.append(p[i]) }
            if d[i] > slack && d[j] < -slack || d[i] < -slack && d[j] > slack {
                let x = p[i] + (p[j] - p[i]) * (d[i] / (d[i] - d[j]))
                upper.append(x)
                lower.append(x)
            }
        }
        for i in stride(from: 2, to: upper.count, by: 1) { above.append(Triangle(upper[0], upper[i - 1], upper[i])) }
        for i in stride(from: 2, to: lower.count, by: 1) { below.append(Triangle(lower[0], lower[i - 1], lower[i])) }
    }

    /// A hull of any triangles. Flat ones get a thickness of a millimetre, or less for tiny shapes.
    static func hull(_ cloud: [SIMD3<Double>]) throws -> ConvexHull {
        if let hull = try? ConvexHull(of: cloud), hull.volume > 0 { return hull }
        var normal = SIMD3<Double>.zero
        for i in stride(from: 0, to: cloud.count - 2, by: 3) {
            let n = simd_cross(cloud[i + 1] - cloud[i], cloud[i + 2] - cloud[i])
            normal += simd_dot(n, normal) < 0 ? -n : n
        }
        guard simd_length(normal) > 0 else { throw PolyCoreError.invalidOperation("A part of the shape has no surface.") }
        var low = cloud[0], high = low
        for p in cloud { low = simd_min(low, p); high = simd_max(high, p) }
        let half = simd_normalize(normal) * min(5e-4, simd_length(high - low) * 5e-3)
        return try ConvexHull(of: cloud.map { $0 + half } + cloud.map { $0 - half })
    }

    /// Grows the nearest hull around every point that no hull holds.
    private static func covering(_ points: [SIMD3<Double>], _ hulls: [ConvexHull], slack: Double) throws -> [ConvexHull] {
        guard !points.isEmpty else { return hulls }
        let planes = hulls.map(Part.planes)
        var extra = [[SIMD3<Double>]](repeating: [], count: hulls.count)
        for p in points where p.isFinite {
            var nearest = (distance: Double.infinity, hull: 0)
            for (i, sides) in planes.enumerated() {
                var out = -Double.infinity
                for side in sides {
                    out = max(out, side.distance(p))
                    if out >= nearest.distance { break }
                }
                if out < nearest.distance { nearest = (out, i) }
                if out <= slack { break }
            }
            if nearest.distance > slack { extra[nearest.hull].append(p) }
        }
        return try hulls.indices.map { extra[$0].isEmpty ? hulls[$0] : try hull(hulls[$0].points + extra[$0]) }
    }

    private static func shells(_ points: [SIMD3<Double>], _ triangles: [SIMD3<Int>]) -> [[Triangle]] {
        struct Spot: Hashable { let x, y, z: Double }
        var root = Array(points.indices), seen = [Spot: Int]()
        func find(_ i: Int) -> Int {
            var i = i
            while root[i] != i { root[i] = root[root[i]]; i = root[i] }
            return i
        }
        for (i, p) in points.enumerated() {
            let key = Spot(x: p.x, y: p.y, z: p.z)
            if let first = seen[key] { root[i] = first } else { seen[key] = i }
        }
        for t in triangles {
            root[find(t.y)] = find(t.x)
            root[find(t.z)] = find(t.x)
        }
        var order = [Int](), groups = [Int: [Triangle]]()
        for t in triangles {
            let made = Triangle(points[t.x], points[t.y], points[t.z]), key = find(t.x)
            guard made.area > 0 else { continue }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(made)
        }
        return order.compactMap { key in
            guard let shell = groups[key], let middle = shell.first?.a else { return nil }
            // A shell that was built inside out holds a negative volume.
            let volume = shell.reduce(0) { $0 + simd_dot($1.a - middle, $1.cross) }
            return volume < 0 ? shell.map { Triangle($0.a, $0.c, $0.b) } : shell
        }
    }

    /// Joins parts that fit one hull almost as well, and more of them while there are too many.
    private static func merged(_ parts: [Part], _ grid: Grid, limit: Int, enough: (Part) -> Double) throws -> [Part] {
        var parts = parts
        struct Pair: Hashable { let a, b: Int }
        var ids = Array(parts.indices), next = parts.count, known = [Pair: (cost: Double, part: Part)]()
        while parts.count > 1 {
            try Task.checkCancellation()
            var best: (cost: Double, i: Int, j: Int, part: Part)?
            for i in parts.indices { for j in parts.indices where j > i {
                let key = Pair(a: ids[i], b: ids[j])
                if known[key] == nil {
                    // Corners of both hulls span the hull of both.
                    let part = try Part(parts[i].soup + parts[j].soup, grid)
                    let own = Set(parts[i].blocked).union(parts[j].blocked).count
                    known[key] = (Double(part.blocked.count - own), part)
                }
                if let entry = known[key], entry.cost < best?.cost ?? .infinity { best = (entry.cost, i, j, entry.part) }
            } }
            guard let best, parts.count > limit || Double(best.part.blocked.count) <= enough(best.part) && best.cost <= enough(best.part) / 4 else { break }
            parts.remove(at: best.j); ids.remove(at: best.j)
            parts[best.i] = best.part; ids[best.i] = next
            next += 1
        }
        return parts
    }
}
