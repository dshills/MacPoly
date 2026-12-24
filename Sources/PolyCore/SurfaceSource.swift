import Foundation
import PolyGeometry
import simd

public struct SurfacePoint: Codable, Sendable, Hashable {
    public var position: SIMD3<Double>
    /// How strongly the surface is drawn to this point.
    public var weight: Double

    public init(_ position: SIMD3<Double>, weight: Double = 1) {
        self.position = position
        self.weight = weight
    }

    var homogeneous: SIMD4<Double> { SIMD4(position * weight, weight) }
    init(homogeneous p: SIMD4<Double>) { self.init(SIMD3(p.x, p.y, p.z) / p.w, weight: p.w) }
}

/// The two directions of the control points of a surface.
public enum SurfaceDirection: String, CaseIterable, Codable, Sendable { case u, v }

/// A smooth surface shaped by a grid of control points (NURBS). The mesh is made from it.
/// Its front is where the U direction crossed with the V direction points.
public struct SurfaceSource: Codable, Sendable, Hashable {
    /// How one direction runs.
    public struct Axis: Codable, Sendable, Hashable {
        /// Stored control points.
        public var count: Int
        public var degree: Int
        public var knots: [Double]
        /// Points at the start that are used again at the end: 0 for an open side,
        /// 1 for a side that closes, the degree for one that closes without a seam.
        public var wrap: Int

        public init(count: Int, degree: Int, knots: [Double]? = nil, wrap: Int = 0) {
            self.count = count
            self.degree = degree
            self.wrap = wrap
            self.knots = knots ?? Self.even(count: count, degree: degree, wrap: wrap)
        }

        /// Evenly spaced spans. Open and closed sides reach their end points.
        static func even(count: Int, degree: Int, wrap: Int) -> [Double] {
            let total = count + wrap
            guard degree >= 1, total > degree, total <= SurfaceSource.maxPoints else { return [] }
            return (0...(total + degree)).map { wrap == degree && degree > 1 ? Double($0 - degree) : Double(min(max($0 - degree, 0), total - degree)) }
        }

        var total: Int { count + wrap }
        var start: Double { knots[degree] }
        var end: Double { knots[total] }
        var repeats: Bool {
            guard wrap == degree else { return false }
            let period = end - start
            return (0...(2 * degree)).allSatisfy { abs(knots[$0 + count] - knots[$0] - period) <= 1e-9 * max(1, abs(period)) }
        }

        public func validate() throws {
            guard count >= 2, count <= SurfaceSource.maxPoints, (1...8).contains(degree), [0, 1, degree].contains(wrap), total > degree, wrap == 0 || count >= 3 else {
                throw PolyCoreError.invalidOperation("Each direction of a surface needs more control points than its degree, and a degree from 1 to 8.")
            }
            guard knots.count == total + degree + 1, knots.allSatisfy(\.isFinite), zip(knots, knots.dropFirst()).allSatisfy({ $0 <= $1 }), end > start else {
                throw PolyCoreError.invalidOperation("A surface needs one rising list of knots per direction, with as many knots as points plus its degree plus 1.")
            }
        }

        /// The values where the surface is sampled: every span divided evenly.
        func samples(_ detail: Int) -> [Double] {
            var result = [start]
            for i in degree..<total where knots[i + 1] > knots[i] {
                for k in 1...detail { result.append(k == detail ? knots[i + 1] : knots[i] + (knots[i + 1] - knots[i]) * Double(k) / Double(detail)) }
            }
            return result
        }

        func span(at t: Double) -> Int {
            var i = degree
            while i < total - 1, knots[i + 1] <= t { i += 1 }
            while i > degree, knots[i + 1] <= knots[i] { i -= 1 }
            return i
        }

        /// The first stored point and the share of each point that shapes the surface at `t`.
        func basis(at t: Double) -> (first: Int, shares: [Double]) {
            let i = span(at: t)
            var shares = [1.0]
            for d in 1...degree {
                var next = [Double](repeating: 0, count: d + 1)
                for k in 0..<d {
                    let low = knots[i + 1 - d + k], high = knots[i + 1 + k], width = high - low
                    let part = width > 0 ? shares[k] / width : 0
                    next[k] += (high - t) * part
                    next[k + 1] += (t - low) * part
                }
                shares = next
            }
            return (i - degree, shares)
        }
    }

    public static let maxPoints = 1024
    public var u: Axis
    public var v: Axis
    /// U runs fastest.
    public var points: [SurfacePoint]
    /// Mesh faces along each span between two knots.
    public var detail: Int
    public var flipped: Bool

    public init(u: Axis, v: Axis, points: [SurfacePoint], detail: Int = 8, flipped: Bool = false) {
        self.u = u
        self.v = v
        self.points = points
        self.detail = detail
        self.flipped = flipped
    }

    public subscript(axis: SurfaceDirection) -> Axis {
        get { axis == .u ? u : v }
        set { if axis == .u { u = newValue } else { v = newValue } }
    }

    public func index(_ i: Int, _ j: Int) -> Int { j % v.count * u.count + i % u.count }

    public func validate() throws {
        try u.validate()
        try v.validate()
        guard points.count == u.count * v.count, points.count <= 65_536 else {
            throw PolyCoreError.invalidOperation("A surface needs one control point for each place in its grid, at most 65,536.")
        }
        guard points.allSatisfy({ $0.position.isFinite && $0.weight.isFinite && $0.weight > 0 }) else {
            throw PolyCoreError.invalidOperation("Control points must be finite and their weights greater than zero.")
        }
        guard (1...64).contains(detail) else { throw PolyCoreError.invalidOperation("Detail must be from 1 to 64.") }
        let faces = Double(u.total - u.degree) * Double(v.total - v.degree) * Double(detail * detail)
        guard faces <= 1_000_000 else { throw PolyCoreError.invalidOperation("Reduce the detail or the number of control points to keep the surface below one million faces.") }
    }

    public func position(u s: Double, v t: Double) -> SIMD3<Double> {
        let a = u.basis(at: s), b = v.basis(at: t)
        var sum = SIMD4<Double>.zero
        for (j, y) in b.shares.enumerated() { for (i, x) in a.shares.enumerated() { sum += points[index(a.first + i, b.first + j)].homogeneous * (x * y) } }
        return SIMD3(sum.x, sum.y, sum.z) / sum.w
    }

    // MARK: - Mesh

    public func generateMesh(id: MeshID = MeshID()) throws -> MeshHandle {
        try validate()
        let across = u.samples(detail), along = v.samples(detail), a = across.map(u.basis), b = along.map(v.basis)
        let width = across.count, height = along.count
        var grid = [SIMD3<Double>]()
        grid.reserveCapacity(width * height)
        for row in b {
            // Blends the rows once, then every place along them.
            var line = [SIMD4<Double>](repeating: .zero, count: u.count)
            for (j, share) in row.shares.enumerated() { for i in 0..<u.count { line[i] += points[index(i, row.first + j)].homogeneous * share } }
            for column in a {
                var sum = SIMD4<Double>.zero
                for (i, share) in column.shares.enumerated() { sum += line[(column.first + i) % u.count] * share }
                grid.append(SIMD3(sum.x, sum.y, sum.z) / sum.w)
            }
        }
        guard let first = grid.first, grid.allSatisfy(\.isFinite) else { throw PolyCoreError.invalidOperation("The surface runs to infinity. Check its weights.") }
        let size = grid.reduce(first, simd_max) - grid.reduce(first, simd_min), near = max(size.max() * 1e-7, 1e-12)
        func same(_ a: Int, _ b: Int) -> Bool { simd_distance(grid[a], grid[b]) <= near }
        // Sides that meet share points, and a side drawn together to one place becomes one point.
        var owner = Array(grid.indices)
        let last = width - 1, top = (height - 1) * width
        if (0..<height).allSatisfy({ same($0 * width, $0 * width + last) }) { for j in 0..<height { owner[j * width + last] = j * width } }
        if (0..<width).allSatisfy({ same($0, top + $0) }) { for i in 0..<width { owner[top + i] = owner[i] } }
        for row in [0, top] where (1..<width).allSatisfy({ same(row, row + $0) }) { for i in 0..<width { owner[row + i] = owner[row] } }
        for column in [0, last] where (1..<height).allSatisfy({ same(column, column + $0 * width) }) { for j in 0..<height { owner[column + j * width] = owner[column] } }

        var slots = [Int: UInt32](), positions = [SIMD3<Double>](), counts = [UInt32](), corners = [UInt32](), uvs = [SIMD2<Float>]()
        let span = SIMD2(across[last] - across[0], along[height - 1] - along[0])
        for j in 0..<(height - 1) { for i in 0..<last {
            var loop = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
            if flipped { loop.reverse() }
            var kept = [(slot: UInt32, uv: SIMD2<Float>)]()
            for (x, y) in loop {
                let place = owner[y * width + x]
                let slot = slots[place] ?? { let next = UInt32(positions.count); positions.append(grid[place]); slots[place] = next; return next }()
                if kept.contains(where: { $0.slot == slot }) { continue }
                kept.append((slot, SIMD2(Float((across[x] - across[0]) / span.x), Float((along[y] - along[0]) / span.y))))
            }
            guard kept.count > 2 else { continue }
            counts.append(UInt32(kept.count))
            corners += kept.map(\.slot)
            uvs += kept.map(\.uv)
        } }
        guard !counts.isEmpty else { throw PolyCoreError.invalidOperation("The control points lie in one line or place, so there is no surface yet. Move some apart.") }
        let mesh = try MeshHandle.buildFromRaw(id: id, positions: positions, faceCornerCounts: counts, faceVertexIndices: corners, cornerUVs: uvs).get().mesh
        return try mesh.setFaceAttributes(faceIDs: mesh.faces.map(\.id), smooth: true).get().mesh
    }

    // MARK: - Editing

    /// Adds a row of points after `row` without changing the shape. Returns the first added row.
    public func insertingRow(after row: Int, along axis: SurfaceDirection) throws -> (surface: SurfaceSource, row: Int) {
        try validate()
        let old = self[axis], n = old.count, p = old.degree
        guard (0..<n).contains(row), n < Self.maxPoints else { throw PolyCoreError.invalidOperation("Choose a row from 1 to \(n).") }
        // The span whose points lie around the gap after this row, or the widest one if that is empty.
        let spans = (p..<old.total).filter { old.knots[$0 + 1] > old.knots[$0] }, wanted = min(max(row + (p + 1) / 2, p), old.total - 1)
        let chosen = spans.min { (abs($0 - wanted), $0) < (abs($1 - wanted), $1) }!
        let t = (old.knots[chosen] + old.knots[chosen + 1]) / 2
        guard t > old.knots[chosen], t < old.knots[chosen + 1] else { throw PolyCoreError.invalidOperation("The points here are already too close together.") }
        var result = self
        if old.repeats {
            // One period of points and knots, with one more of each.
            let period = old.end - old.start
            func knot(_ i: Int) -> Double { let turn = Int((Double(i) / Double(n)).rounded(.down)); return old.knots[i - turn * n] + Double(turn) * period }
            var at = t
            while at >= old.knots[0] + period { at -= period }
            let k = (0..<n).last { old.knots[$0] <= at }!
            var once = (0..<n).map { old.knots[$0] }
            once.insert(at, at: k + 1)
            // A knot before the start would move it, and the UV map with it. Counting from one point later keeps it.
            let shift = k < p ? 1 : 0
            result[axis] = Axis(count: n + 1, degree: p, knots: (shift...(n + 1 + 2 * p + shift)).map { once[$0 % (n + 1)] + Double($0 / (n + 1)) * period }, wrap: p)
            result.points = rebuilt(axis, count: n + 1) { line in
                var next = [SIMD4<Double>](repeating: .zero, count: n + 1)
                func old(_ i: Int) -> SIMD4<Double> { line[((i % n) + n) % n] }
                for i in (k - p + 1)...(k - p + 1 + n) {
                    let share = i <= k ? (at - knot(i)) / (knot(i + p) - knot(i)) : 0
                    next[(((i - shift) % (n + 1)) + n + 1) % (n + 1)] = old(i) * share + old(i - 1) * (1 - share)
                }
                return next
            }
            try result.validate()
            let added = ((k - p + 1 + p / 2 - shift) % (n + 1) + n + 1) % (n + 1)
            return (result, added)
        }
        let closes = old.wrap == 1, count = old.total + 1 - (closes ? 1 : 0)
        var knots = old.knots
        knots.insert(t, at: chosen + 1)
        result[axis] = Axis(count: count, degree: p, knots: knots, wrap: closes ? 1 : 0)
        result.points = rebuilt(axis, count: count) { line in
            (0..<count).map { i in
                func old(_ i: Int) -> SIMD4<Double> { line[i % n] }
                if i <= chosen - p { return old(i) }
                if i > chosen { return old(i - 1) }
                let share = (t - self[axis].knots[i]) / (self[axis].knots[i + p] - self[axis].knots[i])
                return old(i) * share + old(i - 1) * (1 - share)
            }
        }
        try result.validate()
        return (result, min(count - 1, chosen - p + 1 + p / 2))
    }

    /// Takes out a row of points. The surface settles on the ones that stay.
    public func removingRow(_ row: Int, along axis: SurfaceDirection) throws -> SurfaceSource {
        try validate()
        let old = self[axis], count = old.count - 1
        guard (0..<old.count).contains(row) else { throw PolyCoreError.invalidOperation("Choose a row from 1 to \(old.count).") }
        guard count >= (old.wrap == 0 ? 2 : 3), count + old.wrap > old.degree else {
            throw PolyCoreError.invalidOperation("This direction needs at least \(old.count) rows. Lower its smoothness first.")
        }
        var knots = old.knots
        if old.repeats { knots = Axis.even(count: count, degree: old.degree, wrap: old.wrap) } else {
            // Only knots between the ends may go.
            let inner = (old.degree + 1)..<old.total
            knots.remove(at: min(max(row + (old.degree + 1) / 2, inner.lowerBound), inner.upperBound - 1))
        }
        var result = self
        result[axis] = Axis(count: count, degree: old.degree, knots: knots, wrap: old.wrap)
        result.points = rebuilt(axis, count: count) { line in line.enumerated().filter { $0.offset != row }.map(\.element) }
        try result.validate()
        return result
    }

    /// Straight between points at 1, smoother with every step. The points stay.
    public func smoothness(_ degree: Int, along axis: SurfaceDirection) throws -> SurfaceSource {
        try validate()
        let old = self[axis], wrap = old.wrap == 0 ? 0 : old.wrap == old.degree && old.degree > 1 ? degree : 1
        guard (1...8).contains(degree), old.count + wrap > degree else {
            throw PolyCoreError.invalidOperation("Smoothness \(degree) needs at least \(degree + 1) rows. Add rows first.")
        }
        var result = self
        result[axis] = Axis(count: old.count, degree: degree, wrap: wrap)
        try result.validate()
        return result
    }

    /// The point numbers of one row across `axis`.
    public func row(_ k: Int, along axis: SurfaceDirection) -> [Int] {
        axis == .u ? (0..<v.count).map { index(k, $0) } : (0..<u.count).map { index($0, k) }
    }

    public func transformed(by matrix: simd_double4x4) -> SurfaceSource {
        var result = self
        for i in points.indices { let p = matrix * SIMD4(points[i].position, 1); result.points[i].position = SIMD3(p.x, p.y, p.z) }
        if simd_determinant(matrix) < 0 { result.flipped.toggle() }
        return result
    }

    /// Runs `change` on every line of points along `axis`, before the new size is stored.
    private func rebuilt(_ axis: SurfaceDirection, count: Int, _ change: ([SIMD4<Double>]) -> [SIMD4<Double>]) -> [SurfacePoint] {
        let lines = (0..<(axis == .u ? v.count : u.count)).map { k in
            change((0..<self[axis].count).map { points[axis == .u ? index($0, k) : index(k, $0)].homogeneous }).map(SurfacePoint.init(homogeneous:))
        }
        return axis == .u ? lines.flatMap { $0 } : (0..<count).flatMap { j in lines.map { $0[j] } }
    }

    // MARK: - Starting shapes

    public enum Start: String, CaseIterable, Sendable {
        case patch, cylinder, sphere, torus

        public var title: String {
            switch self {
            case .patch: "Patch"
            case .cylinder: "Barrel"
            case .sphere: "Smooth Ball"
            case .torus: "Smooth Ring"
            }
        }
    }

    public init(_ start: Start) {
        let corner = 0.5.squareRoot()
        /// Eight points make an exact circle.
        let circle = (0..<8).map { k -> (SIMD2<Double>, Double) in
            let turn = Double(k) * .pi / 4, reach = k % 2 == 0 ? 1 : 1 / corner
            return (SIMD2(sin(turn), cos(turn)) * reach, k % 2 == 0 ? 1 : corner)
        }
        let around = Axis(count: 8, degree: 2, knots: [0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 4], wrap: 1)
        func turned(_ profile: [(SIMD2<Double>, Double)]) -> [SurfacePoint] { // x: distance from the middle, y: height
            profile.flatMap { side in circle.map { SurfacePoint([$0.0.x * side.0.x, side.0.y, $0.0.y * side.0.x], weight: $0.1 * side.1) } }
        }
        switch start {
        case .patch:
            let points = (0..<4).flatMap { j in (0..<4).map { i in
                SurfacePoint([Double(i) * 2 / 3 - 1, (1...2).contains(i) && (1...2).contains(j) ? 0.8 : 0, 1 - Double(j) * 2 / 3])
            } }
            self.init(u: Axis(count: 4, degree: 3), v: Axis(count: 4, degree: 3), points: points)
        case .cylinder:
            self.init(u: around, v: Axis(count: 4, degree: 3), points: turned([0.7, 1.05, 1.05, 0.7].enumerated().map { ([$1, Double($0) * 2 / 3 - 1], 1) }))
        case .sphere:
            self.init(u: around, v: Axis(count: 5, degree: 2, knots: [0, 0, 0, 1, 1, 2, 2, 2]),
                      points: turned([([0, -1], 1), ([1, -1], corner), ([1, 0], 1), ([1, 1], corner), ([0, 1], 1)]))
        case .torus:
            self.init(u: around, v: around, points: turned(circle.map { ([1 + 0.35 * $0.0.y, 0.35 * $0.0.x], $0.1) }))
        }
    }
}
