import Foundation
import PolyGeometry

/// Random boxes, cylinders and spheres that are joined, cut and intersected, with rules every result must keep.
/// One seed is one case and always gives the same one. All three shapes are convex, so the volume they share
/// is worked out a second way, without the code under test.
/// `Scripts/random_cuts.sh` runs many seeds outside Xcode; `RandomCutTests` runs a few in the normal tests.
enum RandomCuts {
    struct Random {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Double { Double(next() >> 11) * 0x1p-53 }
        mutating func from(_ low: Double, _ high: Double) -> Double { low + (high - low) * unit() }
        mutating func pick<T>(_ list: [T]) -> T { list[Int(next() % UInt64(list.count))] }
        mutating func chance(_ p: Double) -> Bool { unit() < p }
    }

    struct Shape: Equatable, CustomStringConvertible {
        enum Kind: String, CaseIterable { case box, cylinder, sphere }
        var kind: Kind
        /// Box: width, height, depth. Cylinder: radius, height. Sphere: radius. Unused values are 1.
        var size: SIMD3<Double>
        var around = 8, rings = 4

        func make() -> PGMeshRef? {
            var id: [UInt8] = Array(repeating: 7, count: 16)
            switch kind {
            case .box: return pg_mesh_create_cube(&id, size.x, size.y, size.z)
            case .cylinder: return pg_mesh_create_cylinder(&id, size.x, size.y, UInt32(around), true)
            case .sphere: return pg_mesh_create_uv_sphere(&id, size.x, UInt32(around), UInt32(rings))
            }
        }
        var description: String {
            switch kind {
            case .box: "box \(size.x) x \(size.y) x \(size.z)"
            case .cylinder: "cylinder radius \(size.x) height \(size.y) sides \(around)"
            case .sphere: "sphere radius \(size.x) around \(around) rings \(rings)"
            }
        }
    }

    enum Family: String, CaseIterable {
        case anywhere, touching, nearlyTouching, flush, thinWall, through, almostSame
    }

    struct Case: Equatable, CustomStringConvertible {
        var a: Shape, b: Shape
        /// Degrees about x, then y, then z, and then the move.
        var turn = SIMD3<Double>.zero, move = SIMD3<Double>.zero
        var family = Family.anywhere

        var placement: PGMat4d {
            let r = RandomCuts.rotation(turn)
            var m = PGMat4d()
            withUnsafeMutableBytes(of: &m.m) {
                let p = $0.bindMemory(to: Double.self)
                for column in 0..<3 { for row in 0..<3 { p[column * 4 + row] = r[column][row] } }
                for row in 0..<3 { p[12 + row] = move[row] }
                p[15] = 1
            }
            return m
        }
        var description: String { "\(a)  with  \(b)  turned (\(turn.x), \(turn.y), \(turn.z))  moved (\(move.x), \(move.y), \(move.z))" }
    }

    /// The worst comes first: a broken mesh that is handed out as a good one, then a refusal without need.
    /// `pinched` is a refusal with a reason: the true result touches itself along a line or at a point,
    /// and a mesh with two faces at every edge cannot hold that.
    enum Rule: String, CaseIterable {
        case volume, open, flipped, tangled, changing, refused, pinched
    }
    struct Fault: Hashable, CustomStringConvertible {
        var operation: String, rule: Rule
        var note = ""
        static func == (x: Self, y: Self) -> Bool { x.operation == y.operation && x.rule == y.rule }
        func hash(into h: inout Hasher) { h.combine(operation); h.combine(rule) }
        var description: String { note.isEmpty ? "\(operation) \(rule.rawValue)" : "\(operation) \(rule.rawValue): \(note)" }
    }

    // MARK: Making a case

    static func rotation(_ degrees: SIMD3<Double>) -> [SIMD3<Double>] {
        // Whole quarter turns are exact, so that faces that should lie in one plane do.
        func turn(_ d: Double) -> (Double, Double) {
            let q = d / 90
            if q == q.rounded() { return [(1, 0), (0, 1), (-1, 0), (0, -1)][((Int(q) % 4) + 4) % 4] }
            return (cos(d * .pi / 180), sin(d * .pi / 180))
        }
        let (cx, sx) = turn(degrees.x), (cy, sy) = turn(degrees.y), (cz, sz) = turn(degrees.z)
        return [SIMD3(cz * cy, sz * cy, -sy),
                SIMD3(cz * sy * sx - sz * cx, sz * sy * sx + cz * cx, cy * sx),
                SIMD3(cz * sy * cx + sz * sx, sz * sy * cx - cz * sx, cy * cx)]
    }
    static func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { (a * b).sum() }
    static func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }
    static func length(_ a: SIMD3<Double>) -> Double { dot(a, a).squareRoot() }

    static func points(_ shape: Shape, turn: SIMD3<Double> = .zero) -> [SIMD3<Double>] {
        guard let mesh = shape.make(), let v = pg_mesh_vertices(mesh) else { return [] }
        defer { pg_mesh_release(mesh) }
        let r = rotation(turn)
        return (0..<pg_mesh_vertex_count(mesh)).map { let p = v[$0].position; return r[0] * p.x + r[1] * p.y + r[2] * p.z }
    }

    static func make(_ seed: UInt64) -> Case {
        var random = Random(state: seed &* 0x2545_F491_4F6C_DD1D)
        let typed = random.chance(0.5)  // sizes and places as a person types them, or any number
        func number(_ low: Double, _ high: Double, _ r: inout Random) -> Double {
            let v = r.from(low, high)
            return typed ? max((v * 20).rounded(), 1) / 20 : v
        }
        func shape(_ r: inout Random) -> Shape {
            let kind = r.pick([Shape.Kind.box, .box, .cylinder, .cylinder, .sphere])
            var s = Shape(kind: kind, size: SIMD3(1, 1, 1))
            switch kind {
            case .box: s.size = SIMD3(number(0.1, 2, &r), number(0.1, 2, &r), number(0.1, 2, &r))
            case .cylinder: s.size = SIMD3(number(0.05, 1, &r), number(0.1, 2, &r), 1); s.around = r.pick([3, 6, 8, 12, 16, 24, 32])
            case .sphere: s.size = SIMD3(number(0.1, 1, &r), 1, 1); (s.around, s.rings) = r.pick([(6, 3), (8, 4), (12, 6), (16, 8)])
            }
            return s
        }
        var c = Case(a: shape(&random), b: shape(&random))
        c.family = random.pick(Family.allCases)
        let axis = Int(random.next() % 3), side = random.chance(0.5) ? 1.0 : -1.0
        var d = SIMD3<Double>.zero
        d[axis] = side
        let quarter = { (r: inout Random) in Double(r.next() % 4) * 90 }
        let free = random.chance(0.5)
        c.turn = SIMD3(quarter(&random), quarter(&random), quarter(&random))
        if free { c.turn = .zero; c.turn[axis] = random.pick([15, 30, 45, 60, random.from(0, 360)]) }

        func reach(_ s: Shape, _ turn: SIMD3<Double>, _ d: SIMD3<Double>) -> Double { points(s, turn: turn).map { dot($0, d) }.max() ?? 0 }
        func sideways(_ r: inout Random) {
            for k in 0..<3 where k != axis {
                var e = SIMD3<Double>.zero
                e[k] = 1
                let room = (reach(c.a, .zero, e) + reach(c.b, c.turn, e)) * 0.8
                c.move[k] = r.chance(0.3) ? 0 : (typed ? (r.from(-room, room) * 20).rounded() / 20 : r.from(-room, room))
            }
        }
        switch c.family {
        case .anywhere:
            c.turn = SIMD3(random.from(0, 360), random.from(0, 360), random.from(0, 360))
            if typed { c.turn = SIMD3((c.turn.x / 5).rounded() * 5, (c.turn.y / 5).rounded() * 5, (c.turn.z / 5).rounded() * 5) }
            sideways(&random)
            let room = (reach(c.a, .zero, d) + reach(c.b, c.turn, -d)) * 0.9
            c.move[axis] = side * (typed ? (random.from(0, room) * 20).rounded() / 20 : random.from(0, room))
        case .touching, .nearlyTouching:
            sideways(&random)
            let gap = c.family == .touching ? 0 : pow(10, random.from(-9, -3)) * (random.chance(0.5) ? 1 : -1)
            c.move[axis] = side * (reach(c.a, .zero, d) + reach(c.b, c.turn, -d) + gap)
        case .flush, .thinWall:
            sideways(&random)
            let wall = c.family == .flush ? 0 : pow(10, random.from(-5, -2))
            c.move[axis] = side * (reach(c.a, .zero, d) - reach(c.b, c.turn, d) - wall)
            if c.family == .flush, random.chance(0.4) {
                let other = (axis + 1) % 3
                var e = SIMD3<Double>.zero
                e[other] = 1
                c.move[other] = reach(c.a, .zero, e) - reach(c.b, c.turn, e)
            }
        case .through:
            // The usual hole: a cutter along one axis, as long as the body or a little longer.
            sideways(&random)
            c.move *= 0.4
            if c.b.kind == .sphere { c.b.kind = .cylinder; c.b.size.y = 1 }
            c.turn = [SIMD3(0, 0, 90), .zero, SIMD3(90, 0, 0)][axis]
            if c.b.kind == .box { c.turn = .zero }
            let long = 2 * reach(c.a, .zero, d) * random.pick([1, 1.1, 2])
            if c.b.kind == .box { c.b.size[axis] = long } else { c.b.size.y = long }
        case .almostSame:
            c.b = c.a
            c.turn = .zero
            c.turn[axis] = random.pick([0, 45, 90, 180, 360 / Double(c.a.around), pow(10, random.from(-6, 0))])
            if random.chance(0.5) { c.move[axis] = random.pick([1e-6, 1e-4, 1e-2, 0.25]) * side }
        }
        return c
    }

    // MARK: The volume two convex shapes share

    struct Plane { var normal: SIMD3<Double>, distance: Double }

    static func planes(_ shape: Shape, turn: SIMD3<Double> = .zero, move: SIMD3<Double> = .zero) -> [Plane] {
        guard let mesh = shape.make(), let faces = pg_mesh_faces(mesh), let corners = pg_mesh_corners(mesh), let v = pg_mesh_vertices(mesh) else { return [] }
        defer { pg_mesh_release(mesh) }
        let r = rotation(turn)
        return (0..<pg_mesh_face_count(mesh)).map { f in
            let ps = (0..<Int(faces[f].cornerCount)).map { k -> SIMD3<Double> in
                let p = v[Int(pg_mesh_vertex_index(mesh, corners[Int(faces[f].cornerStart) + k].vertexID))].position
                return r[0] * p.x + r[1] * p.y + r[2] * p.z + move
            }
            var n = SIMD3<Double>.zero
            for i in 1..<(ps.count - 1) { n += cross(ps[i] - ps[0], ps[i + 1] - ps[0]) }
            n /= length(n)
            return Plane(normal: n, distance: ps.map { dot($0, n) }.reduce(0, +) / Double(ps.count))
        }
    }

    /// Volume of the space behind all planes: every plane's own piece of the surface is a big square cut by all the others.
    static func volume(behind all: [Plane]) -> Double {
        var total = 0.0
        for (i, p) in all.enumerated() {
            let helper: SIMD3<Double> = abs(p.normal.x) < 0.6 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)
            var u = cross(p.normal, helper)
            u /= length(u)
            let w = cross(p.normal, u), middle = p.normal * p.distance, big = 100.0
            var ring = [middle - u * big - w * big, middle + u * big - w * big, middle + u * big + w * big, middle - u * big + w * big]
            for (j, q) in all.enumerated() where j != i {
                if length(p.normal - q.normal) < 1e-12, abs(p.distance - q.distance) < 1e-12 {
                    if j < i { ring = []; break }  // the same plane twice counts once
                    continue
                }
                // Two shapes flush against each other: nothing fits between planes that look at each other from the same place.
                if length(p.normal + q.normal) < 1e-12, p.distance + q.distance < 1e-12 { return 0 }
                var out: [SIMD3<Double>] = []
                for k in ring.indices {
                    let s = ring[k], e = ring[(k + 1) % ring.count]
                    let ds = dot(s, q.normal) - q.distance, de = dot(e, q.normal) - q.distance
                    if ds <= 0 { out.append(s) }
                    if (ds < 0 && de > 0) || (ds > 0 && de < 0) { out.append(s + (e - s) * (ds / (ds - de))) }
                }
                ring = out
                if ring.count < 3 { ring = []; break }
            }
            guard ring.count > 2 else { continue }
            var area = SIMD3<Double>.zero
            for k in 1..<(ring.count - 1) { area += cross(ring[k] - ring[0], ring[k + 1] - ring[0]) }
            total += p.distance * dot(area, p.normal) / 6
        }
        return total
    }

    // MARK: Checking a result

    struct Measured {
        var volume = 0.0, area = 0.0, faces = 0
        var open = 0, flipped = 0, tangled = 0, longestGap = 0.0
        /// The ends of every edge where the surface is not closed.
        var gaps: [(SIMD3<Double>, SIMD3<Double>)] = []
        var fingerprint: UInt64 = 0xCBF2_9CE4_8422_2325
    }
    struct Edge: Hashable { var low: UInt64, high: UInt64 }

    static func measure(_ mesh: PGMeshRef) -> Measured {
        var m = Measured()
        m.faces = pg_mesh_face_count(mesh)
        guard m.faces > 0, let faces = pg_mesh_faces(mesh), let corners = pg_mesh_corners(mesh), let v = pg_mesh_vertices(mesh) else { return m }
        func mix(_ x: UInt64) { m.fingerprint = (m.fingerprint ^ x) &* 0x100_0000_01B3 }
        var uses: [Edge: (forward: Int, back: Int)] = [:]
        var places: [UInt64: SIMD3<Double>] = [:]
        for i in 0..<pg_mesh_vertex_count(mesh) {
            let p = v[i].position
            places[v[i].id] = SIMD3(p.x, p.y, p.z)
            for x in [p.x, p.y, p.z] { mix(x.bitPattern) }
        }
        for f in 0..<m.faces {
            let start = Int(faces[f].cornerStart), count = Int(faces[f].cornerCount)
            let ids = (0..<count).map { corners[start + $0].vertexID }
            for k in 0..<count {
                mix(ids[k])
                let s = ids[k], e = ids[(k + 1) % count]
                if s < e { uses[Edge(low: s, high: e), default: (0, 0)].forward += 1 } else { uses[Edge(low: e, high: s), default: (0, 0)].back += 1 }
            }
            let ps = ids.map { places[$0]! }
            for k in 1..<(count - 1) {
                let n = cross(ps[k] - ps[0], ps[k + 1] - ps[0])
                m.volume += dot(ps[0], n) / 6
                m.area += length(n) / 2
            }
        }
        for (edge, n) in uses where n.forward != n.back {
            m.gaps.append((places[edge.low]!, places[edge.high]!))
            m.longestGap = max(m.longestGap, length(places[edge.low]! - places[edge.high]!))
            if n.forward + n.back == 1 { m.open += 1 } else if n.forward + n.back == 2 { m.flipped += 1 } else { m.tangled += 1 }
        }
        return m
    }

    static let operations: [(String, PGBooleanOp)] = [("union", PG_BOOL_UNION), ("difference", PG_BOOL_DIFFERENCE), ("intersection", PG_BOOL_INTERSECTION)]

    static func check(_ c: Case) -> [Fault] {
        guard let a = c.a.make(), let b = c.b.make() else { return [Fault(operation: "make", rule: .refused)] }
        defer { pg_mesh_release(a); pg_mesh_release(b) }
        let ma = measure(a), mb = measure(b)
        let shared = max(0, volume(behind: planes(c.a) + planes(c.b, turn: c.turn, move: c.move)))
        let expected = ["union": ma.volume + mb.volume - shared, "difference": ma.volume - shared, "intersection": shared]
        // The cut may move a face by its own tolerance, a millionth of the size of both shapes.
        let far = points(c.a) + points(c.b, turn: c.turn).map { $0 + c.move }
        let low = far.reduce(far[0]) { pointwiseMin($0, $1) }, high = far.reduce(far[0]) { pointwiseMax($0, $1) }
        let size = length(high - low), slack = 4e-6 * size * (ma.area + mb.area)

        var faults: [Fault] = []
        for (name, operation) in operations {
            func run() -> (PGStatus, Measured?, String) {
                var made: PGMeshRef?
                var notes = PGDiagnosticList()
                defer { pg_diagnostic_list_free(&notes) }
                let status = pg_mesh_boolean(a, b, c.placement, operation, &made, &notes)
                var why = ""
                if status != PG_OK, notes.count > 0 {
                    why = withUnsafeBytes(of: notes.items[0].message) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                }
                defer { if let made { pg_mesh_release(made) } }
                return (status, made.map(measure), why)
            }
            let (status, result, why) = run()
            guard status == PG_OK, let m = result else {
                faults.append(Fault(operation: name, rule: isPinched(c, operation, size: size) ? .pinched : .refused, note: "status \(status.rawValue) \(why)"))
                continue
            }
            if run().1?.fingerprint != m.fingerprint { faults.append(Fault(operation: name, rule: .changing)) }
            let gap = String(format: "longest edge %.2g of %.3g", m.longestGap, size)
            if m.open > 0 { faults.append(Fault(operation: name, rule: .open, note: "\(m.open) edges with one face, \(gap)")) }
            if m.flipped > 0 { faults.append(Fault(operation: name, rule: .flipped, note: "\(m.flipped) edges between faces that look opposite ways, \(gap)")) }
            if m.tangled > 0 { faults.append(Fault(operation: name, rule: .tangled, note: "\(m.tangled) edges with an odd number of faces or uneven sides, \(gap)")) }
            if abs(m.volume - expected[name]!) > slack {
                faults.append(Fault(operation: name, rule: .volume, note: String(format: "%.9g instead of %.9g", m.volume, expected[name]!)))
            }
        }
        let order = Rule.allCases
        return faults.enumerated().sorted { (order.firstIndex(of: $0.element.rule)!, $0.offset) < (order.firstIndex(of: $1.element.rule)!, $1.offset) }.map(\.element)
    }

    // MARK: Results that touch themselves

    static func edges(_ shape: Shape, turn: SIMD3<Double> = .zero, move: SIMD3<Double> = .zero) -> [(SIMD3<Double>, SIMD3<Double>)] {
        let ps = points(shape, turn: turn).map { $0 + move }
        guard let mesh = shape.make(), let e = pg_mesh_edges(mesh) else { return [] }
        defer { pg_mesh_release(mesh) }
        return (0..<pg_mesh_edge_count(mesh)).map { (ps[Int(pg_mesh_vertex_index(mesh, e[$0].v0))], ps[Int(pg_mesh_vertex_index(mesh, e[$0].v1))]) }
    }

    /// Looks at small circles and spheres around the places where an edge of one shape meets the other shape.
    /// Shapes closer than the cut's own tolerance count as touching.
    static func isPinched(_ c: Case, _ operation: PGBooleanOp, size: Double) -> Bool {
        let pa = planes(c.a), pb = planes(c.b, turn: c.turn, move: c.move)
        let near = 2e-6 * size, radius = 1e-4 * size
        func inside(_ p: SIMD3<Double>, _ all: [Plane]) -> Bool { all.allSatisfy { dot(p, $0.normal) <= $0.distance } }
        func solid(_ p: SIMD3<Double>) -> Bool {
            let a = inside(p, pa), b = inside(p, pb)
            return operation == PG_BOOL_UNION ? a || b : operation == PG_BOOL_DIFFERENCE ? a && !b : a && b
        }
        func acrossEdge(_ p: SIMD3<Double>, _ along: SIMD3<Double>) -> Bool {
            var u = cross(along, abs(along.x) < 0.6 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0))
            u /= length(u)
            let w = cross(along, u), n = 360
            let ring = (0..<n).map { k -> Bool in
                let t = (Double(k) + 0.37) * 2 * .pi / Double(n)
                return solid(p + (u * cos(t) + w * sin(t)) * radius)
            }
            return (0..<n).filter { ring[$0] != ring[($0 + 1) % n] }.count > 2
        }
        func aroundPoint(_ p: SIMD3<Double>) -> Bool {
            let rows = 36, columns = 72
            let grid = (0..<rows * columns).map { k -> Bool in
                let up = (Double(k / columns) + 0.5) * .pi / Double(rows), t = (Double(k % columns) + 0.37) * 2 * .pi / Double(columns)
                return solid(p + SIMD3(sin(up) * cos(t), cos(up), sin(up) * sin(t)) * radius)
            }
            var seen = [Bool](repeating: false, count: grid.count), parts = [true: 0, false: 0]
            for start in grid.indices where !seen[start] {
                parts[grid[start]]! += 1
                var stack = [start]
                seen[start] = true
                while let k = stack.popLast() {
                    let row = k / columns, column = k % columns
                    var next = [row * columns + (column + 1) % columns, row * columns + (column + columns - 1) % columns]
                    // Every place in the first and the last row lies at a pole.
                    next.append(row > 0 ? k - columns : (column + columns / 2) % columns)
                    next.append(row < rows - 1 ? k + columns : row * columns + (column + columns / 2) % columns)
                    for n in next where !seen[n] && grid[n] == grid[k] { seen[n] = true; stack.append(n) }
                }
            }
            return parts[true]! > 1 || parts[false]! > 1
        }
        for (own, other) in [(edges(c.a), pb), (edges(c.b, turn: c.turn, move: c.move), pa)] {
            for (s, e) in own {
                var low = 0.0, high = 1.0
                for q in other {
                    let ds = dot(s, q.normal) - q.distance - near, de = dot(e, q.normal) - q.distance - near
                    if ds > 0 && de > 0 { high = -1; break }
                    if ds > 0 { low = max(low, ds / (ds - de)) } else if de > 0 { high = min(high, ds / (ds - de)) }
                }
                guard low <= high else { continue }
                let along = (e - s) / length(e - s)
                if (high - low) * length(e - s) > 4 * radius {
                    for k in 1...7 where acrossEdge(s + (e - s) * (low + (high - low) * Double(k) / 8), along) { return true }
                }
                if aroundPoint(s + (e - s) * low) || aroundPoint(s + (e - s) * high) { return true }
            }
        }
        return false
    }

    // MARK: Making a failing case small

    /// The simplest case nearby that still breaks the same rule in the same operation.
    static func reduce(_ start: Case, keeping fault: Fault) -> Case {
        var best = start
        func attempt(_ change: (inout Case) -> Void) -> Bool {
            var c = best
            change(&c)
            guard c != best, check(c).contains(fault) else { return false }
            best = c
            return true
        }
        func rounded(_ x: Double, _ digits: Double) -> Double { (x * digits).rounded() / digits }
        for _ in 0..<6 {
            var changed = false
            for path in [\Case.a, \Case.b] {
                changed = attempt { $0[keyPath: path] = Shape(kind: .box, size: SIMD3(1, 1, 1)) } || changed
                if best[keyPath: path].kind != .box {
                    let s = best[keyPath: path]
                    let wide = 2 * s.size.x
                    changed = attempt { $0[keyPath: path] = Shape(kind: .box, size: s.kind == .sphere ? SIMD3(wide, wide, wide) : SIMD3(wide, s.size.y, wide)) } || changed
                }
                if best[keyPath: path].kind == .sphere {
                    let r = best[keyPath: path].size.x
                    changed = attempt { $0[keyPath: path] = Shape(kind: .cylinder, size: SIMD3(r, 2 * r, 1), around: $0[keyPath: path].around) } || changed
                    for n in 3..<max(3, best[keyPath: path].rings) where attempt({ $0[keyPath: path].rings = n }) { changed = true; break }
                }
                if best[keyPath: path].kind != .box {
                    for n in 3..<max(3, best[keyPath: path].around) where attempt({ $0[keyPath: path].around = n }) { changed = true; break }
                }
                for k in 0..<3 {
                    for digits in [1.0, 2, 10, 100, 1000] where attempt({
                        let v = rounded($0[keyPath: path].size[k], digits)
                        if v > 0 { $0[keyPath: path].size[k] = v }
                    }) { changed = true; break }
                }
            }
            for k in 0..<3 {
                if best.turn[k] != 0, attempt({ $0.turn[k] = 0 }) { changed = true }
                for step in [90.0, 45, 15, 5, 1, 0.1, 0.01] where attempt({ $0.turn[k] = ($0.turn[k] / step).rounded() * step }) { changed = true; break }
                if best.move[k] != 0, attempt({ $0.move[k] = 0 }) { changed = true }
                for digits in [1.0, 2, 10, 100, 1000, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9] where attempt({ $0.move[k] = rounded($0.move[k], digits) }) { changed = true; break }
            }
            if !changed { break }
        }
        return best
    }
}
