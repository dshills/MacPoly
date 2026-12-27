import Foundation
import PolyCore
@testable import PolyEvaluation
import simd
import XCTest

/// Collision shapes against closed formulas and against slow searches that share no code with the engine.
final class PhysicsShapeTests: XCTestCase {
    typealias V = SIMD3<Double>

    // MARK: Independent answers

    /// A convex polyhedron in world space. Two points are a line.
    private struct Solid {
        var points: [V], faces: [[Int]], edges: [(Int, Int)]
        var normals: [V] { faces.map { f in simd_normalize(simd_cross(points[f[1]] - points[f[0]], points[f[2]] - points[f[0]])) } }

        init(_ points: [V], _ faces: [[Int]]) {
            self.points = points
            self.faces = faces
            var seen = Set<[Int]>()
            edges = []
            for f in faces { for k in f.indices {
                let a = f[k], b = f[(k + 1) % f.count]
                if seen.insert([min(a, b), max(a, b)]).inserted { edges.append((a, b)) }
            } }
        }

        init(line a: V, _ b: V) { points = [a, b]; faces = []; edges = [(0, 1)] }

        func moved(_ d: V) -> Solid { var s = self; s.points = points.map { $0 + d }; return s }
    }

    private static let cube = [[0, 4, 6, 2], [1, 3, 7, 5], [0, 1, 5, 4], [2, 6, 7, 3], [0, 2, 3, 1], [4, 5, 7, 6]]

    private func box(_ h: V, _ pose: PhysicsPose) -> Solid {
        Solid((0..<8).map { i in pose.point(h * V(i & 1 == 0 ? -1 : 1, i & 2 == 0 ? -1 : 1, i & 4 == 0 ? -1 : 1)) }, Self.cube)
    }

    private func prism(_ r: Double, _ h: Double, _ pose: PhysicsPose, _ n: Int = 180) -> Solid {
        let ring = (0..<n).map { k in V(cos(Double(k) * 2 * .pi / Double(n)) * r, 0, sin(Double(k) * 2 * .pi / Double(n)) * r) }
        return Solid((ring.map { $0 - [0, h, 0] } + ring.map { $0 + [0, h, 0] }).map(pose.point),
                     [Array(0..<n), (n..<(2 * n)).reversed()] + (0..<n).map { [$0, $0 + n, ($0 + 1) % n + n, ($0 + 1) % n] })
    }

    private func segmentDistance(_ a: V, _ b: V, _ c: V, _ d: V) -> Double {
        func point(_ p: V, _ q: V, _ r: V) -> Double {
            let e = r - q
            return simd_distance(p, q + e * min(max(simd_dot(p - q, e) / simd_length_squared(e), 0), 1))
        }
        var best = min(point(a, c, d), point(b, c, d), point(c, a, b), point(d, a, b))
        let u = b - a, v = d - c, n = simd_cross(u, v), l = simd_length_squared(n)
        if l > 1e-18 * simd_length_squared(u) * simd_length_squared(v) {
            let s = simd_dot(simd_cross(c - a, v), n) / l, t = simd_dot(simd_cross(c - a, u), n) / l
            if (0...1).contains(s), (0...1).contains(t) { best = min(best, abs(simd_dot(c - a, n)) / l.squareRoot()) }
        }
        return best
    }

    /// Exact gap of two solids by trying every pair of features, negative when they overlap.
    private func gap(_ a: Solid, _ b: Solid) -> Double {
        if a.faces.isEmpty, b.faces.isEmpty { return segmentDistance(a.points[0], a.points[1], b.points[0], b.points[1]) }
        var axes = a.normals + b.normals
        for (i, j) in a.edges { for (k, l) in b.edges {
            let n = simd_cross(a.points[j] - a.points[i], b.points[l] - b.points[k])
            if simd_length(n) > 1e-9 * simd_distance(a.points[i], a.points[j]) * simd_distance(b.points[k], b.points[l]) { axes.append(simd_normalize(n)) }
        } }
        var best = -Double.infinity
        for n in axes {
            var (a0, a1, b0, b1) = (Double.infinity, -Double.infinity, Double.infinity, -Double.infinity)
            for p in a.points { let d = simd_dot(p, n); a0 = min(a0, d); a1 = max(a1, d) }
            for p in b.points { let d = simd_dot(p, n); b0 = min(b0, d); b1 = max(b1, d) }
            best = max(best, b0 - a1, a0 - b1)
        }
        if best <= 0 { return best }
        var distance = Double.infinity
        for (i, j) in a.edges { for (k, l) in b.edges { distance = min(distance, segmentDistance(a.points[i], a.points[j], b.points[k], b.points[l])) } }
        for (s, o) in [(a, b), (b, a)] {
            for (f, n) in zip(s.faces, s.normals) {
                for p in o.points {
                    let d = simd_dot(p - s.points[f[0]], n)
                    guard d > 0, d < distance else { continue }
                    let q = p - n * d
                    if f.indices.allSatisfy({ simd_dot(simd_cross(s.points[f[($0 + 1) % f.count]] - s.points[f[$0]], q - s.points[f[$0]]), n) >= 0 }) { distance = d }
                }
            }
        }
        return distance
    }

    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9e37_79b9_7f4a_7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
            z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
            return z ^ (z >> 31)
        }
        mutating func value(_ a: Double, _ b: Double) -> Double { .random(in: a...b, using: &self) }
        mutating func direction() -> V {
            while true { let v = V(value(-1, 1), value(-1, 1), value(-1, 1)); if (0.01...1).contains(simd_length(v)) { return simd_normalize(v) } }
        }
        mutating func rotation() -> simd_quatd { simd_quatd(angle: value(0, 2 * .pi), axis: direction()) }
    }

    private func deepest(_ m: [PhysicsManifold]) -> (depth: Double, normal: V)? {
        m.compactMap { g in g.points.map(\.depth).max().map { ($0, g.normal) } }.max { $0.0 < $1.0 }
    }

    private func degrees(_ a: V, _ b: V) -> Double { atan2(simd_length(simd_cross(a, b)), simd_dot(a, b)) * 180 / .pi }

    /// The engine's depth has to equal the slow answer, and moving along its normal by that depth has to end the overlap.
    private func check(_ a: any PhysicsCollider, _ pa: PhysicsPose, _ sa: Solid, _ ra: Double, _ b: any PhysicsCollider, _ pb: PhysicsPose, _ sb: Solid,
                       _ rb: Double, margin: Double, size: Double, tolerance: Double, _ label: String, line: UInt = #line) {
        let truth = gap(sa, sb) - ra - rb
        let found = a.contacts(pa, with: b, pb, margin: margin)
        guard truth < margin - tolerance * size else {
            if truth > margin + tolerance * size { XCTAssertTrue(found.isEmpty, "\(label): found contacts at \(truth)", line: line) }
            return
        }
        guard let (depth, normal) = deepest(found) else { return XCTFail("\(label): nothing found, gap \(truth)", line: line) }
        XCTAssertEqual(simd_length(normal), 1, accuracy: 1e-9, label, line: line)
        XCTAssertEqual(depth, -truth, accuracy: tolerance * size + 1.1e-3 * abs(truth), "\(label): depth", line: line)
        // Along the exact normal, half a unit further apart must open exactly that much of a gap.
        let push = max(depth, 0) + 0.5 * size
        XCTAssertEqual(gap(sa, sb.moved(normal * push)) - ra - rb, push - depth, accuracy: 2e-4 * size, "\(label): normal", line: line)
        for m in found {
            XCTAssertLessThanOrEqual(m.points.count, 4, label, line: line)
            XCTAssertEqual(Set(m.points.map(\.feature)).count, m.points.count, "\(label): repeated feature", line: line)
        }
        let back = deepest(b.contacts(pb, with: a, pa, margin: margin))
        XCTAssertEqual(back?.depth ?? .nan, depth, accuracy: tolerance * size * 2 + 1.1e-3 * abs(truth), "\(label): order", line: line)
    }

    private func cloud(_ r: inout Random, _ n: Int, _ size: Double) -> [V] {
        let stretch = V(r.value(0.3, 1), r.value(0.3, 1), r.value(0.3, 1)) * size
        return (0..<n).map { _ in r.direction() * stretch * r.value(0.7, 1) }
    }

    private func solid(_ hull: PhysicsConvexCollider, _ pose: PhysicsPose) throws -> Solid {
        let h = try XCTUnwrap(hull.hull)
        return Solid((0..<h.vertexCount).map { pose.point(h.vertices[$0]) },
                     (0..<h.faceCount).map { f in (Int(h.starts[f])..<Int(h.starts[f + 1])).map { Int(h.loops[$0]) } })
    }

    // MARK: Pairs

    func testRandomPairsAgreeWithEveryFeaturePair() throws {
        var r = Random(state: 7)
        for scale in [1.0, 1e-3, 1e3] {
            for i in 0..<(scale == 1 ? 260 : 60) {
                let far = i % 5 == 0 ? r.direction() * 1000 : .zero
                let pa = PhysicsPose(position: far, rotation: r.rotation())
                // Exactly parallel, nearly parallel, and any other way.
                let turned = i % 7 == 0 ? pa.rotation : i % 7 == 1 ? pa.rotation * simd_quatd(angle: pow(10, r.value(-10, -2)), axis: r.direction()) : r.rotation()
                // From deep overlaps to just apart.
                let pb = PhysicsPose(position: far + r.direction() * r.value(0, 2.2) * scale, rotation: turned)
                let margin = 0.2 * scale
                func shape(_ kind: Int, _ pose: PhysicsPose) throws -> (any PhysicsCollider, Solid, Double) {
                    switch kind {
                    case 0:
                        // Every third one is a plate.
                        let h = V(r.value(0.1, 0.8), i % 3 == 0 ? 0.001 : r.value(0.1, 0.8), r.value(0.1, 0.8)) * scale
                        return (PhysicsConvexCollider.box(half: h), box(h, pose), 0)
                    case 1:
                        let hull = try PhysicsConvexCollider.hull(cloud(&r, 14, scale))
                        return (hull, try solid(hull, pose), 0)
                    default:
                        let radius = r.value(0.1, 0.4) * scale, line = r.value(0.1, 0.6) * scale
                        return (PhysicsConvexCollider.capsule(radius: radius, halfLine: line), Solid(line: pose.point([0, -line, 0]), pose.point([0, line, 0])), radius)
                    }
                }
                let kinds = [(0, 0), (0, 1), (1, 1), (0, 2), (2, 1)][i % 5]
                let (a, sa, ra) = try shape(kinds.0, pa), (b, sb, rb) = try shape(kinds.1, pb)
                check(a, pa, sa, ra, b, pb, sb, rb, margin: margin, size: scale, tolerance: 1e-6, "\(kinds) \(i) at \(scale)")
            }
        }
    }

    func testCylindersAgreeWithFinePrisms() throws {
        var r = Random(state: 11)
        for i in 0..<36 {
            let pa = PhysicsPose(rotation: r.rotation()), pb = PhysicsPose(position: r.direction() * r.value(0.4, 1.4), rotation: r.rotation())
            let radius = r.value(0.2, 0.6), half = r.value(0.1, 0.6), h = V(r.value(0.2, 0.6), r.value(0.2, 0.6), r.value(0.2, 0.6))
            // The prism is 1.5e-4 of the radius too small.
            check(PhysicsConvexCollider.cylinder(radius: radius, half: half), pa, prism(radius, half, pa), 0, PhysicsConvexCollider.box(half: h), pb, box(h, pb), 0,
                  margin: 0.2, size: 1, tolerance: 2e-4, "cylinder \(i)")
        }
    }

    func testCapsuleEndpointContactsInEitherOrder() {
        // The lower end of B projects into A. All three gaps were reported as separations in reverse order.
        func check(_ p: V, _ u: V, _ q: V, _ v: V, _ overlap: Double, line: UInt = #line) {
            func basis(_ axis: V) -> simd_double3x3 {
                let x = simd_normalize(simd_cross(axis, [0, 0, 1]))
                return simd_double3x3(columns: (x, axis, simd_cross(x, axis)))
            }
            let a = PhysicsConvexCollider.capsule(radius: 0.23, halfLine: 1.37, basis: basis(u))
            let b = PhysicsConvexCollider.capsule(radius: 0.36, halfLine: 0.81, basis: basis(v))
            let pa = PhysicsPose(position: p), pb = PhysicsPose(position: q)
            let y = q - v * 0.81, x = p + u * simd_dot(y - p, u)
            let normal = simd_normalize(y - x)
            let ab = a.contacts(pa, with: b, pb, margin: 0)
            let ba = b.contacts(pb, with: a, pa, margin: 0)
            for (hits, n) in [(ab, normal), (ba, -normal)] {
                guard let (depth, direction) = deepest(hits) else { XCTFail("Missed \(overlap) m along \(n)", line: line); continue }
                XCTAssertEqual(depth, overlap, accuracy: 1e-12, line: line)
                XCTAssertLessThan(simd_distance(direction, n), 1e-12, line: line)
                let middle = x + normal * (0.23 - overlap / 2)
                let error = hits.flatMap(\.points).map { simd_distance($0.position, middle) }.min() ?? .infinity
                XCTAssertLessThan(error, 1e-11, line: line)
            }
        }
        check(.zero, [0, 1, 0], [0.13500008100000002, 1.029999999999996, 0.5743474455414597],
              [9.999999999999984e-8, 0.999999999999995, 0], 1e-8)
        check(.zero, [0, 1, 0], [0.13500056700000002, 1.0299999999998015, 0.5743473225407076],
              [6.999999999999428e-7, 0.999999999999755, 0], 1.297375738620758e-7)
        check([14, -9, 5], [-0.5668603913821875, 0.8155919579927563, 0.1160993313485287],
              [13.16464580763613, -8.402413222496419, 5.5950406848713445],
              [-0.566861175179372, 0.815591467438733, 0.11609895053528863], 1.8533956907987596e-7)
    }

    func testClosestSegmentWitnessesInBothOrdersAndDirections() {
        func check(_ p: V, _ d: V, _ q: V, _ e: V, _ s: Double, _ t: Double, accuracy: Double = 1e-12, line: UInt = #line) {
            for (x, u, expectedS) in [(p, d, s), (p + d, -d, d == .zero ? 0 : 1 - s)] {
                for (y, v, expectedT) in [(q, e, t), (q + e, -e, e == .zero ? 0 : 1 - t)] {
                    let (a, b) = PhysicsConvexContacts.segments(x, u, y, v)
                    let (c, z) = PhysicsConvexContacts.segments(y, v, x, u)
                    for (i, j) in [(a, b), (z, c)] {
                        XCTAssertTrue((0...1).contains(i) && (0...1).contains(j), line: line)
                        XCTAssertEqual(i, expectedS, accuracy: accuracy, line: line)
                        XCTAssertEqual(j, expectedT, accuracy: accuracy, line: line)
                    }
                }
            }
        }
        // Parallel witnesses bisect the shared stretch, even for containment and opposite directions.
        let up = V(0, 1, 0)
        check(.zero, up * 4, [1, 3, 0], up * 2, 0.875, 0.25)
        check(.zero, up * 4, [1, 1, 0], up, 0.375, 0.5)
        check(.zero, up * 4, [1, 5, 0], up, 1, 0)
        check(.zero, up * 4, [1, 3, 0], .zero, 0.75, 0)
        check(.zero, .zero, [1, 3, 0], .zero, 0, 0)
        check(.zero, up, [1, 2, 0], [1, 1, 0], 1, 0)
        for tilt in [1e-12, 1e-7, 9.9e-7, 1.01e-6, 1e-4] {
            let e = V(tilt, 1, 0)
            check(.zero, up * 2, [0.25, 0.5, 0], e, 0.25, 0)
            check(.zero, up * 2, V(0, 0.7, 0.5) - e * 0.65, e, 0.35, 0.65)
        }
        // Both oblique directions are perpendicular to (1, -2, 1). The small tilt is exactly representable.
        let d = V(1.1, 1.3, 1.5), e = d + V(0, 0x1p-24, 0x1p-23)
        let q = d * 0.35 - e * 0.65 + V(0.25, -0.5, 0.25)
        check(.zero, d, q, e, 0.35, 0.65, accuracy: 1e-8)
    }

    func testGrazingCapsulesRespectTheMarginInEitherOrder() {
        let a = PhysicsConvexCollider.capsule(radius: 0.23, halfLine: 1.37)
        let b = PhysicsConvexCollider.capsule(radius: 0.36, halfLine: 0.81)
        let flip = simd_quatd(ix: 1, iy: 0, iz: 0, r: 0)
        for angle in [-1.01e-6, -1e-7, 0.0, 1e-12, 1e-7, 9.9e-7, 1.01e-6, 0.01] {
            let turn = simd_quatd(angle: angle, axis: [0, 0, 1])
            let axis = turn.act(V(0, 1, 0))
            // Known closest pairs. For a cap, the rest of B points away from the normal.
            let side = simd_normalize(V(0.135, 0, 0.574))
            for (offset, normal) in [(angle > 0 ? 0.81 : -0.81, side), (0.243, V(0, 0, 1))] {
                for (depth, margin) in [(1e-4, 0.0), (1e-8, 0.0), (-1e-8, 0.0), (-1e-8, 2e-8), (-3e-8, 2e-8)] {
                    let center = V(0, 0.22, 0) + normal * (0.59 - depth) - axis * offset
                    for (pa, rotation) in [(PhysicsPose(), turn * flip), (PhysicsPose(rotation: flip), turn)] {
                        let pb = PhysicsPose(position: center, rotation: rotation)
                        let ab = a.contacts(pa, with: b, pb, margin: margin)
                        let ba = b.contacts(pb, with: a, pa, margin: margin)
                        let label = "angle \(angle), offset \(offset), depth \(depth), margin \(margin)"
                        XCTAssertEqual(ab, a.contacts(pa, with: b, pb, margin: margin), label)
                        let forward = ab.flatMap(\.points), backward = ba.flatMap(\.points)
                        XCTAssertEqual(forward.count, backward.count, label)
                        for point in forward {
                            XCTAssertTrue(backward.contains { simd_distance($0.position, point.position) < 1e-11
                                && abs($0.depth - point.depth) < 1e-12 }, label)
                        }
                        for (hits, n) in [(ab, normal), (ba, -normal)] {
                            if depth < -margin { XCTAssertTrue(hits.isEmpty, label); continue }
                            guard let (actual, direction) = deepest(hits) else { XCTFail(label); continue }
                            XCTAssertEqual(actual, depth, accuracy: 1e-12, label)
                            XCTAssertLessThan(simd_distance(direction, n), 1e-12, label)
                        }
                    }
                }
            }
        }
    }

    func testZeroLengthCapsuleAndStrictMargin() throws {
        let point = PhysicsConvexCollider.capsule(radius: 0.25, halfLine: 0)
        let line = PhysicsConvexCollider.capsule(radius: 0.25, halfLine: 1)
        let atLimit = PhysicsPose(position: [0.625, 0.25, 0])
        XCTAssertTrue(point.contacts(atLimit, with: line, .init(), margin: 0.125).isEmpty)
        XCTAssertTrue(line.contacts(.init(), with: point, atLimit, margin: 0.125).isEmpty)
        let inside = PhysicsPose(position: [0.625 - 1e-8, 0.25, 0])
        let hit = try XCTUnwrap(point.contacts(inside, with: line, .init(), margin: 0.125).first)
        XCTAssertEqual(hit.points.count, 1)
        XCTAssertEqual(hit.points.first?.depth ?? .nan, -0.125 + 1e-8, accuracy: 1e-14)
        XCTAssertEqual(hit.normal, [-1, 0, 0])

        // A point lying on the axis has no direction of its own. Separate across the line.
        let horizontal = PhysicsPose(rotation: simd_quatd(angle: .pi / 2, axis: [0, 0, 1]))
        let centered = try XCTUnwrap(point.contacts(.init(), with: line, horizontal, margin: 0).first)
        XCTAssertEqual(simd_length(centered.normal), 1, accuracy: 1e-12)
        XCTAssertEqual(centered.normal.x, 0, accuracy: 1e-12)
    }

    func testCapsulePairsHaveClosedForms() throws {
        var r = Random(state: 3)
        for i in 0..<300 {
            let pa = PhysicsPose(rotation: r.rotation()), pb = PhysicsPose(position: r.direction() * r.value(0.05, 1.6), rotation: r.rotation())
            let a = PhysicsConvexCollider.capsule(radius: 0.2, halfLine: 0.5), b = PhysicsConvexCollider.capsule(radius: 0.3, halfLine: i % 9 == 0 ? 0 : 0.4)
            let line = b.half.y
            let truth = line == 0 ? segmentDistance(pa.point([0, -0.5, 0]), pa.point([0, 0.5, 0]), pb.position, pb.position + [1e-12, 0, 0])
                : segmentDistance(pa.point([0, -0.5, 0]), pa.point([0, 0.5, 0]), pb.point([0, -line, 0]), pb.point([0, line, 0]))
            let found = deepest(a.contacts(pa, with: b, pb, margin: 0.1))
            if truth < 0.6 { XCTAssertEqual(found?.depth ?? .nan, 0.5 - truth, accuracy: 1e-8, "\(i)") } else { XCTAssertNil(found) }
        }
        // Side by side they share a stretch and touch at both of its ends.
        let a = PhysicsConvexCollider.capsule(radius: 0.2, halfLine: 1)
        let m = a.contacts(.init(), with: a, .init(position: [0.39, 0.5, 0]), margin: 0.01)
        expectAll(m.first?.points.map(\.position.y).sorted() ?? [], [-0.5, 1], accuracy: 1e-9)
        expectAll(m.first?.points.map(\.depth) ?? [], [0.01, 0.01], accuracy: 1e-9)
    }

    private func expectAll(_ a: [Double], _ b: [Double], accuracy: Double, line: UInt = #line) {
        XCTAssertTrue(a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= accuracy }, "\(a) is not \(b)", line: line)
    }

    func testKnownContacts() throws {
        let unit = PhysicsConvexCollider.box(half: [0.5, 0.5, 0.5])
        func expect(_ a: any PhysicsCollider, _ pa: PhysicsPose, _ b: any PhysicsCollider, _ pb: PhysicsPose, _ normal: V, _ depth: Double, _ count: Int,
                    _ label: String, line: UInt = #line) {
            let m = a.contacts(pa, with: b, pb, margin: 0.02)
            XCTAssertEqual(m.count, 1, label, line: line)
            guard let m = m.first else { return }
            XCTAssertLessThan(degrees(m.normal, normal), 0.01, label, line: line)
            XCTAssertEqual(m.points.count, count, label, line: line)
            for p in m.points { XCTAssertEqual(p.depth, depth, accuracy: 1e-6, label, line: line) }
        }
        let up = V(0, 1, 0), lying = simd_quatd(angle: .pi / 2, axis: [0, 0, 1])
        let ball = PhysicsConvexCollider.sphere(radius: 0.5), rod = PhysicsConvexCollider.capsule(radius: 0.25, halfLine: 0.5)
        let drum = PhysicsConvexCollider.cylinder(radius: 0.4, half: 0.5)
        let hull = try PhysicsConvexCollider.hull((0..<8).map { i in V(i & 1 == 0 ? -0.5 : 0.5, i & 2 == 0 ? -0.5 : 0.5, i & 4 == 0 ? -0.5 : 0.5) })
        XCTAssertEqual(hull.hull?.faceCount, 6)
        for base in [unit, hull] {
            expect(base, .init(), unit, .init(position: [0.1, 0.99, 0.2]), up, 0.01, 4, "box on box")
            expect(base, .init(), unit, .init(position: [0.1, 1.01, 0.2]), up, -0.01, 4, "box over box")
            expect(base, .init(), unit, .init(position: [0, 0.99, 0], rotation: simd_quatd(angle: .pi / 4, axis: up)), up, 0.01, 4, "turned box on box")
            expect(base, .init(), hull, .init(position: [0.1, 1, 0.2]), up, 0, 4, "just touching")
            expect(base, .init(), ball, .init(position: [0.2, 0.98, 0]), up, 0.02, 1, "ball on box")
            expect(base, .init(), rod, .init(position: [0.2, 0.74, 0], rotation: lying), up, 0.01, 2, "lying capsule")
            expect(base, .init(), rod, .init(position: [0.2, 1.24, 0]), up, 0.01, 1, "standing capsule")
            expect(base, .init(), drum, .init(position: [0, 0.99, 0]), up, 0.01, 4, "standing cylinder")
            expect(base, .init(), drum, .init(position: [0, 0.89, 0], rotation: lying), up, 0.01, 2, "lying cylinder")
        }
        expect(ball, .init(), ball, .init(position: [0, 0, 0.99]), [0, 0, 1], 0.01, 1, "balls")
        expect(ball, .init(), ball, .init(), up, 1, 1, "equal balls")
        expect(drum, .init(), drum, .init(position: [0.79, 0, 0]), [1, 0, 0], 0.01, 2, "cylinders side by side")
        expect(drum, .init(), drum, .init(position: [0.1, 0.99, 0]), up, 0.01, 4, "cylinders stacked")
        // Edges across each other.
        let a = PhysicsPose(rotation: simd_quatd(angle: .pi / 4, axis: [0, 0, 1]))
        let b = PhysicsPose(position: [0, 2.squareRoot() - 0.01, 0], rotation: simd_quatd(angle: .pi / 4, axis: [1, 0, 0]))
        expect(unit, a, unit, b, up, 0.01, 1, "crossing edges")
        let ground = PhysicsColliders.ground(height: 0.5)
        for (shape, pose, count) in [(unit, PhysicsPose(position: [3, 0.99, 0]), 4), (hull, .init(position: [3, 0.99, 0]), 4), (ball, .init(position: [0, 0.99, 0]), 1),
                                     (rod, .init(position: [0, 0.74, 0], rotation: lying), 2), (drum, .init(position: [0, 0.99, 0]), 4),
                                     (drum, .init(position: [0, 0.89, 0], rotation: lying), 2)] {
            expect(ground, .init(), shape, pose, up, 0.01, count, "\(shape.kind) on the ground")
            XCTAssertLessThan(degrees(shape.contacts(pose, with: ground, .init(), margin: 0).first?.normal ?? .zero, -up), 1e-6)
        }
    }

    func testRestingContactsKeepTheirFeatures() throws {
        var r = Random(state: 5)
        let h = V(0.5, 0.3, 0.4)
        let corners = (0..<8).map { i in h * V(i & 1 == 0 ? -1 : 1, i & 2 == 0 ? -1 : 1, i & 4 == 0 ? -1 : 1) }
        for shape in [PhysicsConvexCollider.box(half: h), try .hull(corners), .cylinder(radius: 0.4, half: 0.3)] {
            let base = PhysicsConvexCollider.box(half: [2, 0.5, 2])
            for floor in [base as any PhysicsCollider, try grid(6, 0.5), PhysicsColliders.ground(height: 0)] {
                let level = floor is PhysicsConvexCollider ? 0.5 : 0
                var known: Set<UInt64>?
                for _ in 0..<40 {
                    // Noise as between two steps of a solver.
                    let pose = PhysicsPose(position: [0.1 + r.value(-1e-5, 1e-5), level + 0.3 + r.value(-1e-4, 1e-4), 0.05 + r.value(-1e-5, 1e-5)],
                                           rotation: simd_quatd(angle: r.value(0, 1e-7), axis: r.direction()))
                    let m = floor.contacts(.init(), with: shape, pose, margin: 0.01)
                    XCTAssertEqual(m.count, 1)
                    let ids = Set(m.flatMap(\.points).map(\.feature))
                    XCTAssertEqual(ids.count, 4)
                    if let known { XCTAssertEqual(known, ids, "\(shape.kind) on \(type(of: floor))") }
                    known = ids
                }
            }
        }
    }

    // MARK: Mass

    private func expectMass(_ c: any PhysicsCollider, volume: Double, moments: V, center: V = .zero, _ accuracy: Double, line: UInt = #line) {
        XCTAssertEqual(c.volume / volume, 1, accuracy: accuracy, line: line)
        XCTAssertLessThan(simd_distance(c.center, center), accuracy, line: line)
        for i in 0..<3 {
            for j in 0..<3 {
                XCTAssertEqual(c.inertiaPerMass[i][j], i == j ? moments[i] : 0, accuracy: accuracy * moments.max(), "\(i) \(j)", line: line)
            }
        }
    }

    /// The outline on the canvas is the shape that the solver uses, whatever the proportions.
    func testOutlinesMatchTheShapesOfTheSolver() throws {
        let meshes: [(String, MeshHandle, Int)] = [("table", .cylinder(radius: 0.6, height: 1), 1), ("coin", .cylinder(radius: 1, height: 0.1), 1),
                                                   ("rod", .cylinder(radius: 0.1, height: 2), 1), ("cube", .cube(size: .one), 1), ("beam", .cube(size: [5, 1, 1]), 0)]
        for (name, mesh, axis) in meshes {
            let points = withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) } }
            for shape in [ObjectPhysics.Shape.box, .sphere, .capsule, .cylinder, .hull] {
                let real = try PhysicsColliders.make(shape, isObstacle: false, points: points, triangles: [], gameAsset: [], scale: [1, 1, 1]).bounds(.init())
                let drawn = try PhysicsOutline.make(shape, isObstacle: false, mesh: mesh).segments
                let low = drawn.reduce(drawn[0], simd_min), high = drawn.reduce(drawn[0], simd_max)
                // Circles are drawn with 64 sides.
                XCTAssertLessThan(simd_distance(low, real.lower), 5e-3 * simd_distance(low, high), "\(name) \(shape)")
                XCTAssertLessThan(simd_distance(high, real.upper), 5e-3 * simd_distance(low, high), "\(name) \(shape)")
                if shape == .cylinder {
                    XCTAssertEqual((real.upper - real.lower)[axis], (points.reduce(points[0], simd_max) - points.reduce(points[0], simd_min))[axis], accuracy: 1e-6, "\(name) stands on its face")
                }
            }
        }
    }

    func testMassMatchesFormulas() throws {
        func make(_ s: ObjectPhysics.Shape, _ p: [V]) throws -> any PhysicsCollider {
            try PhysicsColliders.make(s, isObstacle: false, points: p, triangles: [], gameAsset: [], scale: [1, 1, 1])
        }
        let at = V(3, -2, 5), corners = box([1, 2, 3], .init(position: at)).points
        expectMass(try make(.box, corners), volume: 48, moments: V(13, 10, 5) / 3, center: at, 1e-9)
        expectMass(try make(.automatic, corners), volume: 48, moments: V(13, 10, 5) / 3, center: at, 1e-9)
        expectMass(try make(.sphere, [[1, 0, 0], [-1, 0, 0]]), volume: 4 / 3 * .pi, moments: V(repeating: 0.4), 1e-9)
        let r = 0.5, h = 1.5
        // Along the longest side, here X.
        let drum = prism(r, h, .init(rotation: simd_quatd(angle: .pi / 2, axis: [0, 0, 1]))).points
        let across = r * r / 4 + h * h / 3
        expectMass(try make(.cylinder, drum), volume: 2 * .pi * r * r * h, moments: [r * r / 2, across, across], 1e-6)
        expectMass(try make(.hull, box([1, 1, 1], .init()).points.map { $0 * 1e-3 }), volume: 8e-9, moments: V(repeating: 2e-6 / 3), 1e-6)
        // Capsules by summing thin slices.
        let rod = PhysicsConvexCollider.capsule(radius: 0.4, halfLine: 0.7)
        var volume = 0.0, along = 0.0, side = 0.0
        let n = 40_000, dy = 2.2 / Double(n)
        for i in 0..<n {
            let y = -1.1 + (Double(i) + 0.5) * dy, c = max(abs(y) - 0.7, 0), q = 0.16 - c * c, v = .pi * q * dy
            volume += v; along += v * q / 2; side += v * (q / 4 + y * y)
        }
        expectMass(rod, volume: volume, moments: V(side, along, side) / volume, 1e-6)
    }

    func testFittedHullsFollowScaleAndMirror() throws {
        let corners = (0..<8).map { V($0 & 1 == 0 ? 0 : 1, $0 & 2 == 0 ? 0 : 1, $0 & 4 == 0 ? 0 : 1) }
        let made = try PhysicsColliders.make(.gameAsset, isObstacle: false, points: [], triangles: [], gameAsset: [.init(geometry: .fittedHull(points: corners))], scale: [2, 1, -3])
        expectMass(made, volume: 6, moments: V(1 + 9, 4 + 9, 4 + 1) / 12, center: [1, 0.5, -1.5], 1e-9)
    }

    func testJoinedMassCountsOverlapsOnce() throws {
        func shape(_ g: CollisionGeometry, _ p: V = .zero, _ q: Quatd = .identity) -> CollisionShape { .init(geometry: g, transform: .init(translation: p, rotation: q)) }
        func make(_ s: [CollisionShape], _ scale: V = [1, 1, 1]) throws -> any PhysicsCollider {
            try PhysicsColliders.make(.gameAsset, isObstacle: false, points: [], triangles: [], gameAsset: s, scale: scale)
        }
        // Two boxes that overlap by half make one longer box.
        expectMass(try make([shape(.box(size: [2, 1, 1])), shape(.box(size: [2, 1, 1]), [1, 0, 0])]), volume: 3, moments: V(2, 10, 10) / 12, center: [0.5, 0, 0], 1e-4)
        // Side by side.
        expectMass(try make([shape(.box(size: [1, 1, 1])), shape(.box(size: [1, 1, 1]), [1, 0, 0])]), volume: 2, moments: V(2, 5, 5) / 12, center: [0.5, 0, 0], 1e-9)
        // A ball inside a box and a ball on the end of a rod: a capsule.
        let caps = try make([shape(.capsule(radius: 0.4, height: 2.2)), shape(.sphere(radius: 0.4), [0, 0.7, 0]), shape(.sphere(radius: 0.4), [0, -0.7, 0])])
        let rod = PhysicsConvexCollider.capsule(radius: 0.4, halfLine: 0.7)
        expectMass(caps, volume: rod.volume, moments: [rod.inertiaPerMass[0][0], rod.inertiaPerMass[1][1], rod.inertiaPerMass[2][2]], 2e-3)
        // Uneven scale of a turned box keeps its volume, a stretched ball becomes an ellipsoid.
        let turned = try make([shape(.box(size: [1, 1, 1]), .zero, Quatd(axis: [0, 0, 1], angleDegrees: 30))], [2, 1, -1])
        XCTAssertEqual(turned.volume, 2, accuracy: 1e-9)
        let egg = try make([shape(.sphere(radius: 0.5), [1, 0, 0])], [2, 1, 1])
        XCTAssertEqual(egg.volume, 4 / 3 * .pi * 0.25, accuracy: 1e-9)
        XCTAssertLessThan(simd_distance(egg.center, [2, 0, 0]), 1e-9)
        XCTAssertEqual(egg.inertiaPerMass[1][1], (1 + 0.25) / 5, accuracy: 0.0025)
    }

    // MARK: Meshes

    /// A flat floor of triangle pairs around the origin.
    private func grid(_ n: Int, _ cell: Double, height: (Double, Double) -> Double = { _, _ in 0 }) throws -> PhysicsMeshCollider {
        var points = [V](), triangles = [SIMD3<Int32>]()
        for z in 0...n { for x in 0...n {
            let a = (Double(x) - Double(n) / 2) * cell, b = (Double(z) - Double(n) / 2) * cell
            points.append([a, height(a, b), b])
        } }
        for z in 0..<n { for x in 0..<n {
            let a = Int32(z * (n + 1) + x), b = a + 1, c = a + Int32(n) + 1, d = c + 1
            triangles += (x + z) % 2 == 0 ? [[a, c, b], [b, c, d]] : [[a, c, d], [a, d, b]]
        } }
        return try PhysicsMeshCollider(points: points, triangles: triangles)
    }

    private func mesh(_ s: Solid, prefersHull: Bool = true) throws -> PhysicsMeshCollider {
        try PhysicsMeshCollider(points: s.points, triangles: s.faces.flatMap { f in (1..<(f.count - 1)).map { SIMD3(Int32(f[0]), Int32(f[$0]), Int32(f[$0 + 1])) } }, prefersHull: prefersHull)
    }

    /// The pose that puts a mesh back where its points were.
    private func home(_ c: any PhysicsCollider) -> PhysicsPose { .init(position: c.center) }

    func testNothingCatchesOnAFlatTriangulatedFloor() throws {
        let floor = try grid(20, 0.25), up = V(0, 1, 0)
        XCTAssertFalse(floor.isClosed)
        var r = Random(state: 21)
        let h = V(0.4, 0.2, 0.3)
        let shapes: [(any PhysicsCollider, Double, Int)] = [(PhysicsConvexCollider.box(half: h), 0.2, 4), (try PhysicsConvexCollider.hull(box(h, .init()).points), 0.2, 4),
                                                         (PhysicsConvexCollider.sphere(radius: 0.3), 0.3, 1), (PhysicsConvexCollider.cylinder(radius: 0.3, half: 0.2), 0.2, 4)]
        for (shape, rest, count) in shapes {
            for i in 0..<400 {
                let depth = r.value(-0.004, 0.02), yaw = simd_quatd(angle: i % 4 == 0 ? 0 : r.value(0, 6), axis: up)
                // Every fourth box lies exactly along the grid.
                let place = i % 4 == 0 ? V((r.value(-6, 6)).rounded() * 0.25, 0, r.value(-1.5, 1.5)) : V(r.value(-1.5, 1.5), 0, r.value(-1.5, 1.5))
                let m = floor.contacts(home(floor), with: shape, .init(position: place + [0, rest - depth, 0], rotation: yaw), margin: 0.005)
                XCTAssertEqual(m.count, 1)
                XCTAssertEqual(m.first?.points.count, count)
                XCTAssertLessThan(degrees(m.first?.normal ?? .zero, up), 0.01)
                for p in m.first?.points ?? [] { XCTAssertEqual(p.depth, depth, accuracy: 1e-9) }
            }
            // A moving sphere that already sinks in a little slides on.
            for _ in 0..<200 {
                let start = V(r.value(-1, 1), 0.099, r.value(-1, 1)), way = V(r.value(-1, 1), 0, r.value(-1, 1))
                XCTAssertNil(floor.cast(from: start, motion: way, radius: 0.1, home(floor)))
            }
        }
    }

    func testMeshOfAConvexSolidActsLikeTheSolid() throws {
        var r = Random(state: 31)
        for i in 0..<240 {
            let block = i % 2 == 0 ? box([0.8, 0.5, 0.6], .init()) : try solid(PhysicsConvexCollider.hull(cloud(&r, 16, 1)), .init())
            let hull = try PhysicsConvexCollider.hull(block.points), skin = try mesh(block), bare = try mesh(block, prefersHull: false)
            XCTAssertTrue(skin.isClosed)
            let pa = PhysicsPose(position: [5, 1, -2], rotation: r.rotation())
            let half = V(r.value(0.1, 0.4), r.value(0.1, 0.4), r.value(0.1, 0.4))
            let shape: PhysicsConvexCollider = [.box(half: half), .sphere(radius: half.x), .capsule(radius: half.x / 2, halfLine: half.y), .cylinder(radius: half.x, half: half.y)][i / 2 % 4]
            // Start touching from outside, then sink in or back off a little.
            var pb = PhysicsPose(position: pa.position, rotation: r.rotation())
            let way = r.direction()
            var low = 0.0, high = 4.0
            for _ in 0..<50 {
                let t = (low + high) / 2
                pb.position = pa.position + way * t
                let hit = deepest(hull.contacts(pa, with: shape, pb, margin: 0))
                if (hit?.depth ?? -1) > 0 { low = t } else { high = t }
            }
            pb.position = pa.position + way * (low + r.value(-0.02, 0.02))
            let truth = deepest(hull.contacts(pa, with: shape, pb, margin: 0.03))
            let place = PhysicsPose(position: pa.point(skin.center - hull.center), rotation: pa.rotation)
            let found = skin.contacts(place, with: shape, pb, margin: 0.03)
            // Without the shortcut every triangle is on its own. Gaps stay exact. Overlaps must end when the contacts are followed.
            let single = bare.contacts(place, with: shape, pb, margin: 0.03)
            if (truth?.depth ?? -1) < 0 {
                if let truth { XCTAssertEqual(deepest(single)?.depth ?? .nan, truth.depth, accuracy: 2e-5, "\(i) gap") }
                XCTAssertEqual(truth == nil, single.isEmpty, "\(i) gap")
            } else {
                var moved = pb, moves = 0.0
                for _ in 0..<12 {
                    guard let hit = deepest(bare.contacts(place, with: shape, moved, margin: 0)), hit.depth > 1e-6 else { break }
                    moved.position += hit.normal * hit.depth
                    moves += hit.depth
                }
                XCTAssertLessThan(deepest(hull.contacts(pa, with: shape, moved, margin: 0))?.depth ?? 0, 2e-4, "\(i) \(shape.kind) still inside")
                XCTAssertLessThan(moves, 0.08, "\(i) \(shape.kind) thrown out")
            }
            guard let truth else { XCTAssertTrue(found.isEmpty); continue }
            let match = found.filter { degrees($0.normal, truth.normal) < 1 }.compactMap { $0.points.map(\.depth).max() }.max()
            XCTAssertEqual(match ?? .nan, truth.depth, accuracy: 2e-5, "\(i) \(shape.kind) found \(found.map { ($0.normal, $0.points.map(\.depth)) }), expected \(truth)")
            if truth.depth < 0 { XCTAssertEqual(deepest(found)?.depth ?? .nan, truth.depth, accuracy: 2e-5, "\(i)") }
        }
    }

    func testUnevenGroundAgreesWithEveryTriangle() throws {
        var r = Random(state: 81)
        for scale in [1.0, 1e-3, 1e3] {
            func height(_ x: Double, _ z: Double) -> Double { scale * (0.25 * sin(3 * x / scale) * cos(2.3 * z / scale) + 0.04 * sin(9 * (x + z) / scale)) }
            let n = 12, cell = 0.25 * scale, land = try grid(n, cell, height: height)
            var tiles = [(Solid, V, Double)]()
            for z in 0..<n { for x in 0..<n {
                func p(_ i: Int, _ k: Int) -> V { let a = (Double(i) - Double(n) / 2) * cell, b = (Double(k) - Double(n) / 2) * cell; return [a, height(a, b), b] }
                let (a, b, c, d) = (p(x, z), p(x + 1, z), p(x, z + 1), p(x + 1, z + 1))
                for t in (x + z) % 2 == 0 ? [[a, c, b], [b, c, d]] : [[a, c, d], [a, d, b]] {
                    let middle = (t[0] + t[1] + t[2]) / 3
                    tiles.append((Solid(t, [[0, 1, 2], [2, 1, 0]]), middle, t.map { simd_distance($0, middle) }.max() ?? 0))
                }
            } }
            let at = PhysicsPose(position: scale == 1 ? [300, -20, 40] : .zero, rotation: r.rotation())
            for i in 0..<30 {
                let h = V(r.value(0.1, 0.4), r.value(0.1, 0.4), r.value(0.1, 0.4)) * scale
                // In the land's own frame.
                var place = PhysicsPose(position: V(r.value(-0.7, 0.7), 0, r.value(-0.7, 0.7)) * scale, rotation: r.rotation())
                let shape = i % 3 == 0 ? PhysicsConvexCollider.capsule(radius: h.x, halfLine: h.y) : i % 3 == 1 ? .box(half: h) : try .hull(box(h, .init()).points)
                func outline() -> (Solid, Double) { i % 3 == 0 ? (Solid(line: place.point([0, -h.y, 0]), place.point([0, h.y, 0])), h.x) : (box(h, place), 0) }
                func truth() -> Double {
                    let (o, radius) = outline(), reach = o.points.map { simd_distance($0, place.position) }.max() ?? 0
                    var best = Double.infinity
                    // Tiles that cannot be the closest one are left out.
                    for (tile, middle, size) in tiles where simd_distance(middle, place.position) - size - reach < best { best = min(best, gap(tile, o)) }
                    return best - radius
                }
                func world() -> PhysicsPose { .init(position: at.point(place.position), rotation: at.rotation * place.rotation) }
                let home = PhysicsPose(position: at.point(land.center), rotation: at.rotation), margin = 0.05 * scale
                // Down to just above the ground.
                var low = -0.5 * scale, high = 2 * scale
                for _ in 0..<22 { place.position.y = (low + high) / 2; if truth() > 0.02 * scale { high = place.position.y } else { low = place.position.y } }
                place.position.y = high
                let found = deepest(land.contacts(home, with: shape, world(), margin: margin)), exact = truth()
                XCTAssertEqual(found?.depth ?? .nan, -exact, accuracy: 1e-5 * scale, "\(i) \(shape.kind) at \(scale)")
                let normal = at.rotation.inverse.act(found?.normal ?? .zero)
                // A short way, since another triangle may be almost as close.
                place.position += normal * 1e-6 * scale
                XCTAssertEqual(truth(), exact + 1e-6 * scale, accuracy: 1e-9 * scale, "\(i) \(shape.kind) at \(scale): normal")
                // Pushed in, it comes out again where it went in.
                place.position -= normal * 0.04 * scale
                let deep = place.position
                for _ in 0..<40 {
                    guard let hit = deepest(land.contacts(home, with: shape, world(), margin: 0)), hit.depth > 1e-6 * scale else { break }
                    place.position += at.rotation.inverse.act(hit.normal) * hit.depth
                }
                XCTAssertGreaterThan(truth(), -1e-4 * scale, "\(i) \(shape.kind) at \(scale): still inside")
                XCTAssertLessThan(simd_distance(place.position, deep), 0.15 * scale, "\(i) \(shape.kind) at \(scale): thrown out")
            }
        }
    }

    func testLargeCloudsKeepTheirCorners() throws {
        var r = Random(state: 91)
        // A finely divided block, turned so that no direction is special.
        let turn = r.rotation(), h = V(0.5, 0.2, 0.9)
        var points = [V]()
        for a in 0...40 { for b in 0...40 {
            let u = Double(a) / 20 - 1, v = Double(b) / 20 - 1
            for s in [-1.0, 1] { points += [V(u, v, s), V(u, s, v), V(s, u, v)].map { turn.act($0 * h) } }
        } }
        let block = try PhysicsConvexCollider.hull(points)
        XCTAssertEqual(block.hull?.vertexCount, 8)
        XCTAssertEqual(block.hull?.faceCount, 6)
        XCTAssertEqual(block.volume, 8 * h.x * h.y * h.z, accuracy: 1e-9)
        let ball = try PhysicsConvexCollider.hull((0..<20_000).map { _ in r.direction() })
        XCTAssertLessThanOrEqual(ball.hull?.vertexCount ?? 0, 128)
        XCTAssertGreaterThan(ball.volume, 0.9 * 4 / 3 * .pi)
    }

    func testStepsSheetsAndSlabsPushOutward() throws {
        let unit = PhysicsConvexCollider.box(half: [0.5, 0.5, 0.5]), up = V(0, 1, 0)
        // Leaning a millimetre into the side of a low step.
        let step = try mesh(box([1, 0.1, 1], .init()))
        for z in stride(from: -1.2, through: 1.2, by: 0.1) {
            let m = step.contacts(.init(), with: unit, .init(position: [1.499, 0.4, z]), margin: 0.01)
            XCTAssertFalse(m.isEmpty)
            for g in m where g.points.contains(where: { $0.depth > 0 }) { XCTAssertLessThan(degrees(g.normal, [1, 0, 0]), 0.1, "z \(z)") }
        }
        // An open sheet: shallow overlaps leave at the front, also when the middle is a little below. From behind it holds too.
        let sheet = try grid(4, 1)
        for (y, normal, depth) in [(0.45, up, 0.05), (-0.05, up, 0.55), (-0.45, -up, 0.05), (-0.505, -up, -0.005)] {
            let m = sheet.contacts(home(sheet), with: unit, .init(position: [0.2, y, 0.3]), margin: 0.01)
            XCTAssertEqual(m.count, 1, "\(y)")
            XCTAssertLessThan(degrees(m.first?.normal ?? .zero, normal), 0.01, "\(y)")
            XCTAssertEqual(deepest(m)?.depth ?? .nan, depth, accuracy: 1e-9)
        }
        // A plate 2 cm thick with a box 5 mm deep in it.
        let plate = try mesh(box([2, 0.01, 2], .init()))
        let m = plate.contacts(.init(), with: unit, .init(position: [0.3, 0.505, 0.1]), margin: 0.01)
        XCTAssertEqual(m.count, 1)
        XCTAssertLessThan(degrees(m.first?.normal ?? .zero, up), 0.01)
        XCTAssertEqual(deepest(m)?.depth ?? .nan, 0.005, accuracy: 1e-9)
        // Deep inside a thick block the closest face is the way out.
        let block = try mesh(box([5, 5, 5], .init()))
        let sunk = block.contacts(.init(), with: PhysicsConvexCollider.box(half: [0.1, 0.1, 0.1]), .init(position: [1, 4, 0]), margin: 0.01)
        XCTAssertEqual(deepest(sunk)?.depth ?? .nan, 1.1, accuracy: 1e-9)
        XCTAssertLessThan(degrees(sunk.first?.normal ?? .zero, up), 0.01)
        // A floor and a wall give one contact each.
        let room = try PhysicsMeshCollider(points: [[-2, 0, -2], [2, 0, -2], [2, 0, 2], [-2, 0, 2], [-2, 3, -2], [-2, 3, 2]],
                                           triangles: [[0, 2, 1], [0, 3, 2], [0, 4, 5], [0, 5, 3]])
        let corner = room.contacts(home(room), with: unit, .init(position: [-1.499, 0.498, 0]), margin: 0.01)
        XCTAssertEqual(corner.count, 2)
        XCTAssertEqual(corner.map(\.points.count), [4, 4])
        // A ridge between two slopes carries a flat box by its edge.
        let roof = try grid(8, 0.5) { x, _ in -abs(x) }
        let ridge = roof.contacts(home(roof), with: unit, .init(position: [0.1, 0.499, 0.1]), margin: 0.001)
        XCTAssertLessThan(degrees(deepest(ridge)?.normal ?? .zero, up), 0.1)
        XCTAssertEqual(deepest(ridge)?.depth ?? .nan, 0.001, accuracy: 1e-6)
    }

    func testDamagedAndMirroredInput() throws {
        let unit = PhysicsConvexCollider.box(half: [0.5, 0.5, 0.5]), up = V(0, 1, 0)
        // A floor with a needle, a repeated corner and a doubled point across its middle.
        let points: [V] = [[-2, 0, -2], [2, 0, -2], [2, 0, 2], [-2, 0, 2], [0, 0, 0], [2, 0, 2]]
        let floor = try PhysicsMeshCollider(points: points, triangles: [[0, 2, 1], [0, 3, 4], [4, 3, 5], [0, 4, 2], [1, 1, 2]])
        XCTAssertEqual(floor.triangleCount, 3)
        for x in stride(from: -1.0, through: 1, by: 0.125) {
            let m = floor.contacts(home(floor), with: unit, .init(position: [x, 0.499, x]), margin: 0.01)
            XCTAssertEqual(m.count, 1, "\(x)")
            XCTAssertLessThan(degrees(m.first?.normal ?? .zero, up), 0.01)
        }
        // Mirrored points with the winding of the mesh still face outward.
        let cube = box([1, 1, 1], .init()), scale = V(-1, 2, 1)
        let triangles = cube.faces.flatMap { f in [SIMD3(Int32(f[0]), Int32(f[1]), Int32(f[2])), SIMD3(Int32(f[0]), Int32(f[2]), Int32(f[3]))] }
        let mirrored = try PhysicsColliders.make(.automatic, isObstacle: true, points: cube.points.map { $0 * scale }, triangles: triangles, gameAsset: [], scale: scale)
        XCTAssertTrue(mirrored.isSurface)
        XCTAssertEqual(mirrored.volume, 16, accuracy: 1e-9)
        XCTAssertEqual(mirrored.closest(to: .zero, .init(), limit: 5)?.distance ?? .nan, -1, accuracy: 1e-9)
        XCTAssertLessThan(degrees(mirrored.contacts(.init(), with: unit, .init(position: [0, 2.49, 0]), margin: 0.01).first?.normal ?? .zero, up), 0.01)
        // Flat, straight and hostile clouds.
        func make(_ s: ObjectPhysics.Shape, _ p: [V], _ t: [SIMD3<Int32>] = [], obstacle: Bool = false) throws -> any PhysicsCollider {
            try PhysicsColliders.make(s, isObstacle: obstacle, points: p, triangles: t, gameAsset: [], scale: [1, 1, 1])
        }
        let flat: [V] = [[-1, 0, -1], [1, 0, -1], [1, 0, 1], [-1, 0, 1], [0.2, 0, 0.1]]
        for shape in [ObjectPhysics.Shape.hull, .box] {
            let sheet = try make(shape, flat)
            XCTAssertEqual(sheet.volume, 4e-3, accuracy: 1e-9)
            for other in [sheet, unit] {
                let y = other.volume > 0.5 ? 0.5 : 0.0005
                let m = sheet.contacts(.init(), with: other, .init(position: [0.1, y, 0.2], rotation: simd_quatd(angle: 0.3, axis: up)), margin: 0.01)
                XCTAssertLessThan(degrees(m.first?.normal ?? .zero, up), 0.01)
                XCTAssertEqual(deepest(m)?.depth ?? .nan, 0.0005, accuracy: 1e-9)
            }
        }
        XCTAssertGreaterThan(try make(.hull, [[0, 0, 0], [1, 0, 0], [2, 0, 0]]).volume, 0)
        XCTAssertThrowsError(try make(.hull, []))
        XCTAssertThrowsError(try make(.box, [.zero, .zero]))
        XCTAssertThrowsError(try make(.sphere, [[.nan, 0, 0], .zero]))
        XCTAssertThrowsError(try make(.mesh, flat, [[0, 2, 1]]))
        XCTAssertThrowsError(try make(.mesh, flat, [[0, 2, 9]], obstacle: true))
        XCTAssertThrowsError(try make(.mesh, flat, [[0, 0, 1]], obstacle: true))
        XCTAssertThrowsError(try make(.gameAsset, flat))
    }

    // MARK: Closest points and moving spheres

    func testClosestPointsAgreeWithSearch() throws {
        var r = Random(state: 41)
        let pose = PhysicsPose(position: [1, 2, 3], rotation: r.rotation())
        // The surface of every convex shape from its outline, with a radius on top.
        let hull = try PhysicsConvexCollider.hull(cloud(&r, 40, 1))
        let h = V(0.5, 0.3, 0.7)
        let shapes: [(PhysicsConvexCollider, Solid, Double, Double)] = [
            (.box(half: h), box(h, pose), 0, 1e-9), (hull, try solid(hull, pose), 0, 1e-9),
            (.capsule(radius: 0.3, halfLine: 0.4), Solid(line: pose.point([0, -0.4, 0]), pose.point([0, 0.4, 0])), 0.3, 1e-9),
            (.sphere(radius: 0.6), Solid(line: pose.position, pose.position + [1e-13, 0, 0]), 0.6, 1e-9),
            (.cylinder(radius: 0.5, half: 0.4), prism(0.5, 0.4, pose), 0, 1e-4)]
        for (shape, outline, radius, tolerance) in shapes {
            for _ in 0..<150 {
                let x = pose.position + r.direction() * r.value(0.05, 2)
                let truth = gap(outline, Solid(line: x, x + [1e-10, 0, 0])) - radius
                guard let hit = shape.closest(to: x, pose, limit: 10) else { XCTFail("\(shape.kind)"); continue }
                XCTAssertEqual(hit.distance, truth, accuracy: tolerance + 1e-9, "\(shape.kind)")
                XCTAssertLessThan(simd_distance(hit.position + hit.normal * hit.distance, x), 1e-9)
                if truth > 0 { XCTAssertNil(shape.closest(to: x, pose, limit: truth * 0.99 - tolerance)) }
            }
        }
    }

    func testLargeMeshQueriesAgreeWithEveryTriangle() throws {
        // A bumpy ball of 200,000 triangles.
        let ball = try bumpyBall(rows: 250, columns: 401)
        XCTAssertGreaterThan(ball.mesh.triangleCount, 199_000)
        XCTAssertTrue(ball.mesh.isClosed)
        var r = Random(state: 51)
        let pose = PhysicsPose(position: [10, 0, -4], rotation: r.rotation())
        for i in 0..<40 {
            let x = r.direction() * r.value(0.6, 1.6)
            var best = Double.infinity
            for t in ball.triangles {
                let a = ball.points[Int(t.x)] - ball.mesh.center - x, b = ball.points[Int(t.y)] - ball.mesh.center - x, c = ball.points[Int(t.z)] - ball.mesh.center - x
                if min(simd_length(a), simd_length(b), simd_length(c)) - 0.05 < best {
                    best = min(best, segmentDistance(a, b, .zero, [1e-13, 0, 0]), segmentDistance(b, c, .zero, [1e-13, 0, 0]), segmentDistance(c, a, .zero, [1e-13, 0, 0]))
                    let n = simd_cross(b - a, c - a)
                    if simd_length(n) > 0, simd_dot(simd_cross(b - a, -a), n) >= 0, simd_dot(simd_cross(c - b, -b), n) >= 0, simd_dot(simd_cross(a - c, -c), n) >= 0 {
                        best = min(best, abs(simd_dot(a, simd_normalize(n))))
                    }
                }
            }
            let hit = ball.mesh.closest(to: pose.point(x), pose, limit: 10)
            XCTAssertEqual(abs(hit?.distance ?? .nan), best, accuracy: 1e-9)
            XCTAssertEqual((hit?.distance ?? 0) < 0, simd_length(x) < ball.radius(simd_normalize(x + ball.mesh.center)), "inside \(i)")
            XCTAssertNil(ball.mesh.closest(to: pose.point(x), pose, limit: best * 0.99))
        }
    }

    private func bumpyBall(rows: Int, columns: Int) throws -> (mesh: PhysicsMeshCollider, points: [V], triangles: [SIMD3<Int32>], radius: (V) -> Double) {
        let radius: (V) -> Double = { d in 1 + 0.05 * sin(6 * d.x) * cos(5 * d.y) }
        var points: [V] = [], triangles = [SIMD3<Int32>]()
        for i in 1..<rows { for k in 0..<columns {
            let a = Double.pi * Double(i) / Double(rows), b = 2 * Double.pi * Double(k) / Double(columns)
            let d = V(sin(a) * cos(b), cos(a), sin(a) * sin(b))
            points.append(d * radius(d))
        } }
        let top = Int32(points.count), n = Int32(columns)
        points += [V(0, radius([0, 1, 0]), 0), V(0, -radius([0, -1, 0]), 0)]
        for k in 0..<n {
            let l = (k + 1) % n
            triangles.append([top, l, k])
            for i in 0..<Int32(rows - 2) { let a = i * n; triangles += [[a + k, a + l, a + n + k], [a + l, a + n + l, a + n + k]] }
            let a = Int32(rows - 2) * n
            triangles.append([top + 1, a + k, a + l])
        }
        return (try PhysicsMeshCollider(points: points, triangles: triangles), points, triangles, radius)
    }

    func testMovingSpheresStopAtFirstTouch() throws {
        var r = Random(state: 61)
        let pose = PhysicsPose(position: [1, 2, 3], rotation: r.rotation())
        let cube = box([0.5, 0.3, 0.7], .init())
        let shapes: [any PhysicsCollider] = [PhysicsConvexCollider.box(half: [0.5, 0.3, 0.7]), try PhysicsConvexCollider.hull(cloud(&r, 30, 1)), PhysicsConvexCollider.sphere(radius: 0.5),
                                           PhysicsConvexCollider.capsule(radius: 0.3, halfLine: 0.4), PhysicsConvexCollider.cylinder(radius: 0.5, half: 0.3), try mesh(cube),
                                           try grid(6, 0.4) { x, z in 0.2 * sin(3 * x) * cos(2 * z) },
                                           PhysicsJoinedCollider([.box(half: [0.5, 0.1, 0.1]), .sphere(radius: 0.4, center: [0.6, 0, 0])])]
        for shape in shapes {
            var hits = 0
            for _ in 0..<150 {
                let start = pose.position + r.direction() * r.value(2, 3), radius = r.value(0, 0.3)
                let motion = (pose.position + r.direction() * r.value(0, 0.9) - start) * r.value(0.3, 2)
                func gap(_ t: Double) -> Double { (shape.closest(to: start + motion * t, pose, limit: 10)?.distance ?? .infinity) - radius }
                // No step of the slow search passes the surface unnoticed.
                var t = 0.0
                while t <= 1, gap(t) > 1e-7 { t += max(gap(t), 1e-7) / simd_length(motion) }
                let hit = shape.cast(from: start, motion: motion, radius: radius, pose)
                if let hit {
                    hits += 1
                    XCTAssertEqual(gap(hit.fraction), 0, accuracy: 1e-6)
                    XCTAssertLessThan(simd_dot(hit.normal, motion), 0)
                    XCTAssertEqual(hit.fraction, t, accuracy: 2e-3)
                } else if t < 1 {
                    // Only a graze may go unnoticed.
                    var low = Double.infinity
                    for k in 0...2000 { low = min(low, gap(Double(k) / 2000)) }
                    XCTAssertGreaterThan(low, -1e-5, "\(type(of: shape)) missed")
                }
            }
            XCTAssertGreaterThan(hits, 30)
            // Touching and leaving is not a hit.
            XCTAssertNil(shape.cast(from: pose.position + [0, 5, 0], motion: [0, 1, 0], radius: 0.1, pose))
        }
        let ground = PhysicsColliders.ground(height: 1)
        XCTAssertEqual(ground.cast(from: [0, 3, 0], motion: [0, -4, 0], radius: 0.5, .init())?.fraction ?? .nan, 0.375, accuracy: 1e-12)
        XCTAssertEqual(ground.closest(to: [7, 0.25, 0], .init(), limit: 1)?.distance ?? .nan, -0.75, accuracy: 1e-12)
        XCTAssertNil(ground.closest(to: [7, 3, 0], .init(), limit: 1))
    }

    func testJoinedShapesAnswerAsOne() throws {
        let bar = PhysicsJoinedCollider([.box(half: [1, 0.1, 0.1]), .box(half: [0.1, 1, 0.1])])
        // Inside both arms the way out has to end on the outside of the whole cross.
        for x in [V.zero, [0.05, 0.02, 0], [0.02, 0.09, 0.03], [0.5, 0.05, 0]] {
            let hit = try XCTUnwrap(bar.closest(to: x, .init(), limit: 1))
            XCTAssertLessThan(hit.distance, 0)
            XCTAssertLessThan(simd_distance(hit.position + hit.normal * hit.distance, x), 1e-9)
            XCTAssertGreaterThan(bar.closest(to: hit.position + hit.normal * 1e-6, .init(), limit: 1)?.distance ?? .nan, 1e-8)
        }
        let m = PhysicsColliders.ground(height: -0.1).contacts(.init(), with: bar, .init(rotation: simd_quatd(angle: .pi / 2, axis: [1, 0, 0])), margin: 0.01)
        XCTAssertEqual(m.count, 2)
        XCTAssertEqual(Set(m.flatMap(\.points).map(\.feature)).count, m.flatMap(\.points).count)
        let bounds = bar.bounds(.init(position: [1, 0, 0]))
        XCTAssertLessThan(simd_distance(bounds.lower, [0, -1, -0.1]) + simd_distance(bounds.upper, [2, 1, 0.1]), 1e-9)
        // Triangles and solids of an obstacle together.
        let cube = box([1, 1, 1], .init())
        let triangles = cube.faces.flatMap { f in [SIMD3(Int32(f[0]), Int32(f[1]), Int32(f[2])), SIMD3(Int32(f[0]), Int32(f[2]), Int32(f[3]))] }
        let both = try PhysicsColliders.make(.gameAsset, isObstacle: true, points: cube.points, triangles: triangles,
                                             gameAsset: [.init(geometry: .mesh()), .init(geometry: .sphere(radius: 0.5), transform: .init(translation: [0, 1.4, 0]))], scale: [1, 1, 1])
        XCTAssertTrue(both.isSurface)
        let ball = PhysicsConvexCollider.sphere(radius: 0.1), still = PhysicsPose(position: both.center)
        XCTAssertEqual(deepest(both.contacts(still, with: ball, .init(position: [0, 1.99, 0]), margin: 0.01))?.depth ?? .nan, 0.01, accuracy: 1e-9)
        XCTAssertEqual(deepest(both.contacts(still, with: ball, .init(position: [0.9, 1.09, 0]), margin: 0.01))?.depth ?? .nan, 0.01, accuracy: 1e-9)
    }

    func testBoundsHoldEveryPoint() throws {
        var r = Random(state: 71)
        let hull = try PhysicsConvexCollider.hull(cloud(&r, 30, 1))
        for _ in 0..<50 {
            let pose = PhysicsPose(position: r.direction() * 5, rotation: r.rotation())
            for (c, s, slack) in [(hull, try solid(hull, pose), 1e-9), (.box(half: [1, 2, 3]), box([1, 2, 3], pose), 1e-9), (.cylinder(radius: 1, half: 0.3), prism(1, 0.3, pose), 2e-4)] {
                let b = c.bounds(pose)
                let low = s.points.reduce(V(repeating: .infinity)) { simd_min($0, $1) }, high = s.points.reduce(V(repeating: -.infinity)) { simd_max($0, $1) }
                XCTAssertLessThan(simd_reduce_max(simd_abs(b.lower - low)) + simd_reduce_max(simd_abs(b.upper - high)), 2 * slack)
            }
        }
    }
}
