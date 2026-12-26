import Foundation
import PolyGeometry

/// Straight cuts through random shapes, some of them joined or drilled first. Uses the pairs of `RandomCuts`.
enum RandomPlaneCuts {
    enum Body: String, CaseIterable { case whole, joined, drilled }
    enum Family: String, CaseIterable { case anywhere, corner, face, nearlyFace, tilted }
    struct Case: CustomStringConvertible {
        var seed: UInt64, pair: RandomCuts.Case, body: Body, family: Family
        var normal: SIMD3<Double>, distance: Double
        var description: String {
            "\(body.rawValue): \(body == .whole ? pair.a.description : pair.description)  plane \(family.rawValue) (\(normal.x), \(normal.y), \(normal.z)) at \(distance)"
        }
    }

    static func make(_ seed: UInt64) -> Case {
        var random = RandomCuts.Random(state: seed &* 0x9FB2_1C65_1E98_DF25)
        let pair = RandomCuts.make(seed), body = random.pick([Body.whole, .joined, .drilled, .drilled]), family = random.pick(Family.allCases)
        let second = body != .whole && random.chance(0.5)
        let planes = second ? RandomCuts.planes(pair.b, turn: pair.turn, move: pair.move) : RandomCuts.planes(pair.a)
        let points = second ? RandomCuts.points(pair.b, turn: pair.turn).map { $0 + pair.move } : RandomCuts.points(pair.a)
        let face = random.pick(planes), point = random.pick(points)
        var free = SIMD3(random.from(-1, 1), random.from(-1, 1), random.from(-1, 1))
        if random.chance(0.4) { free = .zero; free[Int(random.next() % 3)] = 1 }
        free = RandomCuts.length(free) > 0 ? free / RandomCuts.length(free) : [1, 0, 0]
        var normal = free, distance = RandomCuts.dot(free, point)
        switch family {
        case .corner: break
        case .anywhere:
            let reach = RandomCuts.points(pair.a).map { RandomCuts.dot($0, free) }
            distance = random.from(reach.min()!, reach.max()!)
        case .face, .nearlyFace, .tilted:
            normal = face.normal
            distance = face.distance
            if family == .nearlyFace { distance += pow(10, random.from(-9, -3)) * (random.chance(0.5) ? 1 : -1) }
            if family == .tilted {
                normal += free * pow(10, random.from(-7, -1))
                normal /= RandomCuts.length(normal)
                distance = RandomCuts.dot(normal, point)
            }
        }
        if random.chance(0.5) { normal = -normal; distance = -distance }
        return Case(seed: seed, pair: pair, body: body, family: family, normal: normal, distance: distance)
    }

    static func body(_ c: Case) -> PGMeshRef? {
        guard let a = c.pair.a.make() else { return nil }
        guard c.body != .whole else { return a }
        guard let b = c.pair.b.make() else { pg_mesh_release(a); return nil }
        defer { pg_mesh_release(a); pg_mesh_release(b) }
        var out: PGMeshRef?
        return pg_mesh_boolean(a, b, c.pair.placement, c.body == .joined ? PG_BOOL_UNION : PG_BOOL_DIFFERENCE, &out, nil) == PG_OK ? out : nil
    }

    static func cut(_ mesh: PGMeshRef, _ c: Case, inner: Bool, outer: Bool, cap: Bool) -> (PGStatus, PGMeshRef?, String) {
        let at = c.normal * c.distance
        var out: PGMeshRef?, notes = PGDiagnosticList()
        defer { pg_diagnostic_list_free(&notes) }
        let s = pg_mesh_bisect(mesh, PGVec3d(x: at.x, y: at.y, z: at.z), PGVec3d(x: c.normal.x, y: c.normal.y, z: c.normal.z), inner, outer, cap, &out, &notes)
        let why = notes.count > 0 ? withUnsafeBytes(of: notes.items[0].message) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } : ""
        return (s, out, why)
    }

    static let operations = ["split", "above", "below"]

    static func check(_ c: Case) -> [RandomCuts.Fault] {
        guard let mesh = body(c) else { return [] }  // Making the shape is the business of the other test.
        defer { pg_mesh_release(mesh) }
        let whole = RandomCuts.measure(mesh)
        guard whole.faces > 0, whole.open + whole.flipped + whole.tangled == 0 else { return [] }
        let a = RandomCuts.planes(c.pair.a), b = RandomCuts.planes(c.pair.b, turn: c.pair.turn, move: c.pair.move)
        func volume(_ half: RandomCuts.Plane) -> Double {
            let one = max(0, RandomCuts.volume(behind: a + [half]))
            if c.body == .whole { return one }
            let both = max(0, RandomCuts.volume(behind: a + b + [half]))
            return c.body == .drilled ? one - both : one + max(0, RandomCuts.volume(behind: b + [half])) - both
        }
        let expected = ["split": whole.volume, "below": volume(.init(normal: c.normal, distance: c.distance)), "above": volume(.init(normal: -c.normal, distance: -c.distance))]
        let far = RandomCuts.points(c.pair.a) + RandomCuts.points(c.pair.b, turn: c.pair.turn).map { $0 + c.pair.move }
        let size = RandomCuts.length(far.reduce(far[0]) { pointwiseMax($0, $1) } - far.reduce(far[0]) { pointwiseMin($0, $1) }), slack = 8e-6 * size * max(whole.area, size * size)
        var faults: [RandomCuts.Fault] = []
        for name in operations {
            func run() -> (PGStatus, RandomCuts.Measured?, String) {
                let (s, made, why) = cut(mesh, c, inner: name == "above", outer: name == "below", cap: name != "split")
                defer { if let made { pg_mesh_release(made) } }
                return (s, made.map(RandomCuts.measure), why)
            }
            let (status, made, why) = run()
            guard status == PG_OK, let m = made else { faults.append(.init(operation: name, rule: .refused, note: "status \(status.rawValue) \(why)")); continue }
            if run().1?.fingerprint != m.fingerprint { faults.append(.init(operation: name, rule: .changing)) }
            if m.open > 0 { faults.append(.init(operation: name, rule: .open, note: "\(m.open) edges with one face, longest \(m.longestGap)")) }
            if m.flipped > 0 { faults.append(.init(operation: name, rule: .flipped, note: "\(m.flipped) edges")) }
            if m.tangled > 0 { faults.append(.init(operation: name, rule: .tangled, note: "\(m.tangled) edges")) }
            if abs(m.volume - expected[name]!) > slack { faults.append(.init(operation: name, rule: .volume, note: String(format: "%.9g instead of %.9g", m.volume, expected[name]!))) }
        }
        return faults
    }
}
