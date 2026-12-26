import Foundation
import PolyCore
import XCTest
import simd
@testable import PolyEvaluation

/// Exact stand-ins, so that cloth is tested without the real shapes.
private struct StandInSolid: PhysicsCollider {
    enum Kind {
        case sphere(Double), box(SIMD3<Double>), floor
        /// A level square without any thickness. Its normal is always up, as an open mesh would report it.
        case sheet(Double)
    }
    var kind: Kind
    var center: SIMD3<Double> { .zero }
    var volume: Double { 1 }
    var inertiaPerMass: simd_double3x3 { matrix_identity_double3x3 }
    var isSurface: Bool { switch kind { case .floor, .sheet: true; default: false } }

    func bounds(_ pose: PhysicsPose) -> PhysicsBounds {
        switch kind {
        case .sphere(let r): return .init(lower: pose.position - r, upper: pose.position + r)
        case .floor: return .init(lower: .init(repeating: -1e12), upper: [1e12, pose.position.y, 1e12])
        case .sheet(let half): return .init(lower: pose.position - [half, 0, half], upper: pose.position + [half, 0, half])
        case .box(let half):
            let m = simd_double3x3(pose.rotation)
            let r = simd_abs(m.columns.0) * half.x + simd_abs(m.columns.1) * half.y + simd_abs(m.columns.2) * half.z
            return .init(lower: pose.position - r, upper: pose.position + r)
        }
    }

    func contacts(_ pose: PhysicsPose, with other: any PhysicsCollider, _ otherPose: PhysicsPose, margin: Double) -> [PhysicsManifold] { [] }

    func nearest(_ point: SIMD3<Double>, _ pose: PhysicsPose) -> PhysicsSurfacePoint {
        let p = pose.local(point)
        var n = SIMD3<Double>(0, 1, 0), q = p, d = 0.0
        switch kind {
        case .sphere(let r):
            let length = simd_length(p)
            if length > 1e-12 { n = p / length }
            q = n * r
            d = length - r
        case .floor:
            q.y = 0
            d = p.y
        case .sheet(let half):
            q = simd_clamp(p, [-half, 0, -half], [half, 0, half])
            d = simd_distance(p, q)
        case .box(let half):
            q = simd_clamp(p, -half, half)
            d = simd_distance(p, q)
            if d > 0 { n = (p - q) / d } else {
                let gap = half - simd_abs(p)
                let axis = gap.x <= gap.y && gap.x <= gap.z ? 0 : gap.y <= gap.z ? 1 : 2
                n = .zero
                n[axis] = p[axis] < 0 ? -1 : 1
                q[axis] = n[axis] * half[axis]
                d = -gap[axis]
            }
        }
        return .init(position: pose.point(q), normal: pose.rotation.act(n), distance: d)
    }

    func closest(to point: SIMD3<Double>, _ pose: PhysicsPose, limit: Double) -> PhysicsSurfacePoint? {
        let s = nearest(point, pose)
        return abs(s.distance) <= limit ? s : nil
    }

    func cast(from start: SIMD3<Double>, motion: SIMD3<Double>, radius: Double, _ pose: PhysicsPose) -> (fraction: Double, normal: SIMD3<Double>)? {
        let length = simd_length(motion)
        var t = 0.0
        for _ in 0..<200 {
            let s = nearest(start + motion * t, pose)
            if s.distance <= radius + 1e-9 { return (t, s.normal) }
            guard length > 0 else { return nil }
            t += (s.distance - radius) / length
            if t > 1 { return nil }
        }
        return (t, nearest(start + motion * t, pose).normal)
    }
}


private extension ClothObstacle {
    init(_ kind: StandInSolid.Kind, at p: SIMD3<Double> = .zero, friction: Double = 0.5, groups: UInt32 = 1) {
        self.init(collider: StandInSolid(kind: kind), start: .init(position: p), end: .init(position: p), friction: friction, groups: groups)
    }
}

/// Cloth and soft bodies on their own, against exact stand-in shapes.
final class PhysicsClothTests: XCTestCase {
    private typealias Mesh = (points: [SIMD3<Double>], faces: [[Int]])
    private let gravity: SIMD3<Double> = [0, -9.81, 0]
    private let frame = 1 / 24.0

    private func sheet(_ n: Int, size: Double = 1, triangles: Bool = false, _ place: (Double, Double) -> SIMD3<Double>) -> Mesh {
        var mesh: Mesh = ([], [])
        for j in 0...n { for i in 0...n { mesh.points.append(place((Double(i) / Double(n) - 0.5) * size, (Double(j) / Double(n) - 0.5) * size)) } }
        for j in 0..<n { for i in 0..<n {
            let a = j * (n + 1) + i, q = [a, a + n + 1, a + n + 2, a + 1]
            if triangles { mesh.faces += [[q[0], q[1], q[2]], [q[0], q[2], q[3]]] } else { mesh.faces.append(q) }
        } }
        return mesh
    }

    private func cube(_ n: Int, size: Double, bottom: Double) -> Mesh {
        var mesh: Mesh = ([], []), known = [SIMD3<Int>: Int]()
        func point(_ v: SIMD3<Int>) -> Int {
            if let i = known[v] { return i }
            known[v] = mesh.points.count
            mesh.points.append([Double(v.x) / Double(n) * size - size / 2, Double(v.y) / Double(n) * size + bottom, Double(v.z) / Double(n) * size - size / 2])
            return mesh.points.count - 1
        }
        for a in 0..<3 { for side in [0, n] { for i in 0..<n { for j in 0..<n {
            let ids = [[i, j], [i + 1, j], [i + 1, j + 1], [i, j + 1]].map { e in
                var v = SIMD3<Int>.zero
                v[a] = side; v[(a + 1) % 3] = e[0]; v[(a + 2) % 3] = e[1]
                return point(v)
            }
            mesh.faces.append(side == 0 ? ids.reversed() : ids)
        } } } }
        return mesh
    }

    private func cloth(_ mesh: Mesh, _ settings: ObjectPhysics = .init(kind: .cloth), pinned: [Int] = [], iterations: Int = 4) throws -> ClothBody {
        try ClothBody(name: "Fabric", positions: mesh.points, faces: mesh.faces, isSoft: settings.kind == .soft, settings: settings,
                      pinned: pinned, iterations: iterations)
    }

    private func run(_ body: inout ClothBody, frames: Int, steps: Int = 2, _ obstacles: [ClothObstacle] = [], pins: [SIMD3<Double>] = [],
                     wind: SIMD3<Double> = .zero, check: (ClothBody) -> Void = { _ in }) throws {
        for _ in 0..<frames {
            for _ in 0..<steps { try body.step(frame / Double(steps), obstacles: obstacles, pinTargets: pins, gravity: gravity, wind: wind) }
            check(body)
        }
    }

    /// Smallest distance from a shape to samples all over the surface, inner diagonals included.
    private func nearest(_ body: ClothBody, _ mesh: Mesh, _ solid: ClothObstacle, samples: Int = 6) -> Double {
        let collider = solid.collider as! StandInSolid, p = body.positions
        var least = Double.infinity
        for f in mesh.faces { for k in 1..<(f.count - 1) { for i in 0...samples { for j in 0...(samples - i) {
            let u = Double(i) / Double(samples), v = Double(j) / Double(samples)
            least = min(least, collider.nearest(p[f[0]] * (1 - u - v) + p[f[k]] * u + p[f[k + 1]] * v, solid.end).distance)
        } } } }
        return least
    }

    /// How often an edge goes through a triangle.
    private func crossings(_ p: [SIMD3<Double>], _ faces: [[Int]]) -> Int {
        let triangles = faces.flatMap { f in (1..<(f.count - 1)).map { [f[0], f[$0], f[$0 + 1]] } }
        let edges = Set(faces.flatMap { f in f.indices.map { SIMD2(min(f[$0], f[($0 + 1) % f.count]), max(f[$0], f[($0 + 1) % f.count])) } })
        var count = 0
        for t in triangles {
            let a = p[t[0]], b = p[t[1]], c = p[t[2]], n = simd_cross(b - a, c - a)
            let lower = simd_min(simd_min(a, b), c), upper = simd_max(simd_max(a, b), c)
            for e in edges where !t.contains(e.x) && !t.contains(e.y) {
                let from = p[e.x], to = p[e.y]
                guard all(simd_max(from, to) .>= lower), all(simd_min(from, to) .<= upper) else { continue }
                let s = simd_dot(from - a, n), u = simd_dot(to - a, n)
                guard s * u < 0 else { continue }
                let q = from + (to - from) * (s / (s - u))
                if simd_dot(simd_cross(b - a, q - a), n) > 0, simd_dot(simd_cross(c - b, q - b), n) > 0, simd_dot(simd_cross(a - c, q - c), n) > 0 { count += 1 }
            }
        }
        return count
    }

    private func speed(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> Double { zip(a, b).map { simd_distance($0, $1) }.max()! / frame }

    // MARK: Stiffness

    func testHangingClothHardlyStretchesAtAnyQualityOrDensity() throws {
        var lengths = [Double]()
        for (n, steps, iterations) in [(6, 1, 1), (6, 6, 8), (14, 1, 1)] {
            let mesh = sheet(n) { [$0, -$1, 0] }
            let pins = Array(0...n)
            var body = try cloth(mesh, pinned: pins, iterations: iterations)
            try run(&body, frames: 12, steps: steps, pins: pins.map { mesh.points[$0] })
            lengths.append(body.positions[n / 2].y - body.positions[n * (n + 1) + n / 2].y)
        }
        for length in lengths { XCTAssertEqual(length, 1, accuracy: 0.01) }
        XCTAssertLessThan(lengths.max()! - lengths.min()!, 0.006)
    }

    func testLooseFabricStretchesAlikeAtEveryQualityAndMass() throws {
        var lengths = [Double]()
        for (steps, iterations, mass) in [(1, 1, 1.0), (4, 16, 1.0), (1, 1, 1e6), (1, 1, 1e-4)] {
            let mesh = sheet(6) { [$0, -$1, 0] }
            var settings = ObjectPhysics(kind: .cloth, mass: mass)
            settings.fabric.stretch = 0.3
            settings.fabric.shear = 0
            settings.fabric.airDrag = 0
            settings.fabric.damping = 0.99
            var body = try cloth(mesh, settings, pinned: Array(0...6), iterations: iterations)
            try run(&body, frames: 36, steps: steps, pins: Array(mesh.points[0...6]))
            lengths.append(body.positions[3].y - body.positions[45].y)
        }
        XCTAssertGreaterThan(lengths[0], 1.04)
        XCTAssertLessThan(lengths[0], 1.25)
        for length in lengths { XCTAssertEqual(length, lengths[0], accuracy: 0.02) }
    }

    func testBendingHoldsUpLeatherAndLetsSilkFall() throws {
        var drops = [PhysicsFabric.Preset: Double]()
        for preset in [PhysicsFabric.Preset.silk, .leather] {
            // Held along two rows, so that the first row cannot turn.
            let mesh = sheet(8, size: 0.4) { [$1, 0, $0] }
            var settings = ObjectPhysics(kind: .cloth)
            settings.fabric = settings.fabric.applying(preset)
            settings.fabric.damping = 0.99
            let pins = Array(0..<18)
            var body = try cloth(mesh, settings, pinned: pins)
            try run(&body, frames: 48, pins: pins.map { mesh.points[$0] })
            drops[preset] = -body.positions[8 * 9 + 4].y
        }
        XCTAssertGreaterThan(drops[.silk]!, 0.2)
        XCTAssertLessThan(drops[.leather]!, 0.6 * drops[.silk]!)
    }

    // MARK: Obstacles

    func testDrapeOverSphereStaysOutside() throws {
        let ball = ClothObstacle(.sphere(0.35), at: [0, 0.5, 0]), floor = ClothObstacle(.floor)
        let mesh = sheet(9, size: 1.3) { [$0 + 0.02, 0.9, $1] }
        var body = try cloth(mesh), least = 1.0
        try run(&body, frames: 30, [ball, floor]) { least = min(least, self.nearest($0, mesh, ball, samples: 3), self.nearest($0, mesh, floor, samples: 1)) }
        XCTAssertGreaterThan(least, 0.004)
        XCTAssertGreaterThan(body.positions.map(\.y).max()!, 0.85, "It lies on the ball")
        XCTAssertLessThan(body.positions[0].y, 0.45, "Its corners hang down")
        XCTAssertGreaterThan(nearest(body, mesh, ball), 0.008)
    }

    func testCoarseClothRestsOnBoxCornersAndPole() throws {
        // Two large faces a side: no point ever touches the box or the pole.
        for solid in [ClothObstacle(.box([0.2, 0.2, 0.2]), at: [0.27, 0.3, 0.27]), ClothObstacle(.box([0.02, 0.3, 0.02]), at: [0.25, 0.35, 0.25])] {
            for triangles in [false, true] {
                let mesh = sheet(2, size: 1.0, triangles: triangles) { [$0 + 0.27, 0.75, $1 + 0.27] }
                var body = try cloth(mesh), least = 1.0
                try run(&body, frames: 24, [solid]) { least = min(least, self.nearest($0, mesh, solid)) }
                XCTAssertGreaterThan(least, 0.005)
            }
        }
    }

    func testFastClothDoesNotPassAThinPlate() throws {
        let plate = ClothObstacle(.box([1, 0.002, 1]))
        var settings = ObjectPhysics(kind: .cloth, velocity: [0, -60, 0])
        settings.fabric.airDrag = 0
        let mesh = sheet(5, size: 0.8) { [$0, 1, $1] }
        var body = try cloth(mesh, settings, iterations: 1)
        try run(&body, frames: 12, steps: 1, [plate]) { XCTAssertGreaterThan($0.positions.map(\.y).min()!, 0.002) }
    }

    func testFastClothStaysOnItsSideOfAnOpenSheet() throws {
        for (speed, height, n) in [(10.0, 0.3, 2), (60, 1, 5), (-10, -0.3, 5)] {
            var settings = ObjectPhysics(kind: .cloth, bounce: 0, velocity: [0, -speed, 0])
            settings.fabric.airDrag = 0
            let mesh = sheet(n, size: 0.8) { [$0, height, $1] }
            var body = try cloth(mesh, settings, iterations: 1), least = 1.0
            for _ in 0..<12 {
                // Gravity presses the cloth against the sheet from either side.
                try body.step(frame, obstacles: [.init(.sheet(0.5))], pinTargets: [], gravity: gravity * (height > 0 ? 1 : -1), wind: .zero)
                least = min(least, body.positions.map { $0.y * (height > 0 ? 1 : -1) }.min()!)
            }
            XCTAssertGreaterThan(least, 0.002, "At \(speed) m/s")
            XCTAssertLessThan(abs(body.positions[(n + 1) * (n / 2) + n / 2].y), 0.05, "It lands there")
        }
    }

    func testReboundFollowsTheBounceSetting() throws {
        for (bounce, height) in [(0.0, 0.01), (0.3, 0.01 + 0.81 / 19.62)] {
            var settings = ObjectPhysics(kind: .cloth, bounce: bounce, velocity: [0, -3, 0])
            settings.fabric.airDrag = 0
            settings.linearDamping = 0
            var body = try cloth(sheet(4, size: 0.4) { [$0, 0.012, $1] }, settings), top = 0.0
            for _ in 0..<40 {
                try body.step(frame / 8, obstacles: [.init(.floor)], pinTargets: [], gravity: gravity, wind: .zero)
                top = max(top, body.positions[12].y)
            }
            XCTAssertEqual(top, height, accuracy: 0.006)
        }
    }

    func testPlatformCarriesAndTurnsCloth() throws {
        let mesh = sheet(4, size: 0.6) { [$0, 0.115, $1] }
        var body = try cloth(mesh), time = 0.0
        func pose(_ t: Double) -> PhysicsPose {
            let s = max(0, t - 0.2)
            return .init(position: [0.4 * s * s, 0.3 * s * s, 0], rotation: simd_quatd(angle: s * s, axis: [0, 1, 0]))
        }
        let step = frame / 2
        for _ in 0..<56 {
            let solid = ClothObstacle(collider: StandInSolid(kind: .box([0.5, 0.1, 0.5])), start: pose(time), end: pose(time + step), friction: 1, groups: 1)
            try body.step(step, obstacles: [solid], pinTargets: [], gravity: gravity, wind: .zero)
            time += step
            XCTAssertGreaterThan(nearest(body, mesh, solid, samples: 1), 0.005)
        }
        for (now, start) in zip(body.positions, mesh.points) { XCTAssertLessThan(simd_distance(now, pose(time).point(start)), 0.03) }
    }

    func testSpinningRodAndRisingFloorPushCloth() throws {
        // The rod hits the hanging cloth at 10 metres per second.
        let mesh = sheet(6, size: 0.8) { [$0 + 0.6, -$1, 0] }, pins = Array(0...6)
        var body = try cloth(mesh, pinned: pins), angle = -0.6, farthest = 0.0
        for _ in 0..<12 {
            func pose(_ a: Double) -> PhysicsPose { .init(rotation: simd_quatd(angle: a, axis: [0, 1, 0])) }
            let next = angle + 10 * frame / 2
            let rod = ClothObstacle(collider: StandInSolid(kind: .box([1, 0.05, 0.02])), start: pose(angle), end: pose(next), friction: 0.2, groups: 1)
            try body.step(frame / 2, obstacles: [rod], pinTargets: pins.map { mesh.points[$0] }, gravity: gravity, wind: .zero)
            angle = next
            XCTAssertGreaterThan(nearest(body, mesh, rod, samples: 3), 0)
            farthest = max(farthest, body.positions.map { abs($0.z) }.max()!)
        }
        XCTAssertGreaterThan(farthest, 0.2, "It was swept along")

        let flat = sheet(3, size: 0.4) { [$0, 0.05, $1] }
        var lifted = try cloth(flat)
        for k in 0..<20 {
            func floor(_ k: Int) -> PhysicsPose { .init(position: [0, Double(k) * 0.05, 0]) }
            try lifted.step(frame, obstacles: [.init(collider: StandInSolid(kind: .floor), start: floor(k), end: floor(k + 1), friction: 0.5, groups: 1)],
                            pinTargets: [], gravity: gravity, wind: .zero)
        }
        for p in lifted.positions { XCTAssertEqual(p.y, 1.01, accuracy: 0.01) }
    }

    func testFrictionHoldsClothOnASlopeAndGroupsLetItThrough() throws {
        let turn = simd_quatd(angle: 0.35, axis: [0, 0, 1])
        let mesh = sheet(4, size: 0.4) { turn.act([$0, 0.111, $1]) }
        func moved(_ friction: Double, groups: UInt32 = 1) throws -> SIMD3<Double> {
            var settings = ObjectPhysics(kind: .cloth, friction: friction)
            settings.fabric.airDrag = 0
            var body = try cloth(mesh, settings)
            let pose = PhysicsPose(rotation: turn)
            try run(&body, frames: 12, [.init(collider: StandInSolid(kind: .box([2, 0.1, 2])), start: pose, end: pose, friction: friction, groups: groups)])
            return turn.inverse.act(body.positions[12] - mesh.points[12])
        }
        XCTAssertLessThan(simd_length(try moved(0.8)), 0.005)
        let slid = try moved(0.1)
        // Half of g (sin - 0.1 cos) t squared.
        XCTAssertEqual(slid.x, -0.5 * 9.81 * (sin(0.35) - 0.1 * cos(0.35)) * 0.25, accuracy: 0.03)
        XCTAssertLessThan(try moved(0.8, groups: 2).y, -1)
    }

    func testClothThatStartsInsideAnObstacleIsEasedOut() throws {
        let box = ClothObstacle(.box([1, 0.1, 1])), mesh = sheet(4, size: 0.5) { [$0, 0.06, $1] }
        var body = try cloth(mesh), top = 0.0
        try run(&body, frames: 18, [box]) { top = max(top, $0.positions.map(\.y).max()!) }
        XCTAssertGreaterThan(nearest(body, mesh, box), 0.008)
        XCTAssertLessThan(top, 0.13, "It does not jump")
    }

    // MARK: Self-collision

    func testFoldedLayersStayApart() throws {
        // A strip bent into a U that falls shut.
        let radius = 0.08, bend = Double.pi * radius, flat = (0.9 - bend) / 2
        let mesh = sheet(13, size: 0.9) { a, b in
            let s = a + 0.45, z = b * 0.3
            if s < flat { return [s - flat, 0.02, z] }
            if s < flat + bend { let t = (s - flat) / radius; return [radius * sin(t), 0.02 + radius - radius * cos(t), z] }
            return [flat + bend - s, 0.02 + 2 * radius, z * 0.97]
        }
        var settings = ObjectPhysics(kind: .cloth)
        settings.fabric.bend = 0.02
        var body = try cloth(mesh, settings)
        try run(&body, frames: 20, steps: 1, [.init(.floor)])
        XCTAssertEqual(crossings(body.positions, mesh.faces), 0)
        let gaps = (0...13).map { body.positions[$0 * 14 + 12].y - body.positions[$0 * 14 + 1].y }
        XCTAssertGreaterThan(gaps.min()!, 0.007)
        XCTAssertLessThan(gaps.max()!, 0.05, "The fold closed")

        settings.fabric.selfCollision = false
        var loose = try cloth(mesh, settings)
        try run(&loose, frames: 20, steps: 1, [.init(.floor)])
        let without = (0...13).map { loose.positions[$0 * 14 + 12].y - loose.positions[$0 * 14 + 1].y }
        XCTAssertLessThan(without.min()!, 0.005, "Only self-collision keeps the layers apart")
    }

    func testSelfCollisionLeavesDenseRestingMeshAlone() throws {
        // Points are closer together than the thickness.
        let mesh = sheet(8, size: 0.05) { [$0, 0, $1] }
        var body = try cloth(mesh)
        for _ in 0..<6 { try body.step(frame / 2, obstacles: [], pinTargets: [], gravity: .zero, wind: .zero) }
        XCTAssertLessThan(speed(body.positions, mesh.points) * frame, 1e-9)
    }

    // MARK: Air and pins

    /// A flat sheet with every vertex free should only translate. Assigning
    /// triangle loads to quad masses used to pull ripples into the corners.
    func testUniformWindDoesNotWrinkleAFreeSheet() throws {
        var settings = ObjectPhysics(kind: .cloth, mass: 0.1)
        settings.fabric.airDrag = 0.8
        settings.fabric.selfCollision = false
        settings.linearDamping = 0
        var heights = [Double]()
        for triangles in [false, true] {
            let mesh = sheet(6, triangles: triangles) { [$0, 0, $1] }
            var body = try cloth(mesh, settings)
            try run(&body, frames: 6, steps: 1, wind: [0, 6, 0])
            let y = body.positions.map(\.y)
            XCTAssertGreaterThan(y.min()!, 0.5)
            XCTAssertEqual(y.min()!, y.max()!, accuracy: 1e-7)
            heights.append(y[0])
        }
        XCTAssertEqual(heights[0], heights[1], accuracy: 1e-7)
    }

    func testWindLeavesPinsAndUnusedPointsAlone() throws {
        var mesh = sheet(4) { [$0, 0, $1] }
        mesh.points.append([3, 0, 2])
        let pins = Array(0...4)
        var body = try cloth(mesh, pinned: pins)
        try body.step(frame, obstacles: [], pinTargets: pins.map { mesh.points[$0] }, gravity: .zero, wind: [0, 6, 0])
        for i in pins { XCTAssertEqual(body.positions[i], mesh.points[i]) }
        XCTAssertEqual(body.positions.last, mesh.points.last)
        XCTAssertGreaterThan(body.positions[22].y, 0)
    }

    func testWindLiftsAFlagAndLightClothFallsSlower() throws {
        let mesh = sheet(8, size: 0.8) { [$1 + 0.4, 1 + $0, 0.01 * sin($1 * 8)] }
        let pins = Array(0...8)
        func tip(_ wind: SIMD3<Double>) throws -> SIMD3<Double> {
            var settings = ObjectPhysics(kind: .cloth, mass: 0.2)
            settings.fabric.airDrag = 0.4
            var body = try cloth(mesh, settings, pinned: pins)
            try run(&body, frames: 24, pins: pins.map { mesh.points[$0] }, wind: wind)
            return body.positions[8 * 9 + 4]
        }
        XCTAssertLessThan(try tip(.zero).x, 0.45)
        XCTAssertGreaterThan(try tip([8, 0, 2]).x, 0.5)
        XCTAssertGreaterThan(try tip([1, 0, 8]).z, 0.4)

        let flat = sheet(4) { [$0, 0, $1] }
        var falls = [Double]()
        for mass in [0.1, 100.0] {
            var body = try cloth(flat, .init(kind: .cloth, mass: mass))
            try run(&body, frames: 12)
            falls.append(-body.positions[12].y)
        }
        XCTAssertEqual(falls[1], 0.5 * 9.81 * 0.25, accuracy: 0.06)
        XCTAssertLessThan(falls[0], 0.8 * falls[1])
    }

    func testPinsFollowTheirTargetsEvenWhenFast() throws {
        let mesh = sheet(6) { [$0, -$1, 0] }, pins = [0, 6]
        var body = try cloth(mesh, pinned: pins)
        var targets = pins.map { mesh.points[$0] }
        for k in 0..<40 {
            for q in targets.indices { targets[q] += k < 10 ? [0, 0, 1] : .zero }   // 48 metres per second
            try body.step(frame / 2, obstacles: [], pinTargets: targets, gravity: gravity, wind: .zero)
            XCTAssertEqual(pins.map { body.positions[$0] }, targets)
        }
        for p in body.positions { XCTAssertLessThan(simd_distance(p, targets[0]), 1.6) }

        var held = try cloth(mesh, pinned: Array(mesh.points.indices))
        let moved = mesh.points.map { $0 + [1, 0, 0] }
        try run(&held, frames: 1, [.init(.sphere(0.5))], pins: moved)
        XCTAssertEqual(held.positions, moved)
    }

    // MARK: Soft bodies

    func testSoftBodyKeepsItsVolumeAndShapeOnTheFloor() throws {
        let mesh = cube(3, size: 0.5, bottom: 0.1), floor = ClothObstacle(.floor)
        var settings = ObjectPhysics(kind: .soft, mass: 5)
        settings.fabric = settings.fabric.applying(.jelly)
        var body = try cloth(mesh, settings)
        let start = body.volume
        XCTAssertEqual(start, 0.125, accuracy: 1e-9)
        try run(&body, frames: 48, steps: 1, [floor]) { XCTAssertEqual($0.volume, start, accuracy: 0.05 * start) }
        let before = body.positions
        try run(&body, frames: 1, [floor])
        XCTAssertLessThan(speed(before, body.positions), 0.15, "It comes to rest")
        let heights = body.positions.map(\.y)
        XCTAssertGreaterThan(heights.min()!, 0.008)
        XCTAssertEqual(heights.max()! - heights.min()!, 0.5, accuracy: 0.06)
    }

    func testSoftBodyInflates() throws {
        let mesh = cube(4, size: 0.4, bottom: 0)
        var settings = ObjectPhysics(kind: .soft)
        settings.fabric = settings.fabric.applying(.rubber)
        settings.fabric.volume = 2
        var body = try cloth(mesh, settings)
        for _ in 0..<48 { try body.step(frame / 2, obstacles: [], pinTargets: [], gravity: .zero, wind: .zero) }
        XCTAssertEqual(body.volume, 2 * 0.064, accuracy: 0.05 * 0.128)
    }

    func testOpenFlatAndInsideOutMeshesAreExplained() throws {
        var open = cube(2, size: 1, bottom: 0)
        open.faces.removeLast()
        var twisted = cube(2, size: 1, bottom: 0)
        twisted.faces[0].reverse()
        let soft = ObjectPhysics(kind: .soft)
        for (mesh, words) in [(open, "closed mesh"), (twisted, "Recalculate its normals"), (sheet(2) { [$0, 0, $1] }, "closed mesh"),
                              (([.zero, [1, 0, 0], [0, 0, 1]], [[0, 1, 2], [2, 1, 0]]), "volume")] as [(Mesh, String)] {
            XCTAssertThrowsError(try cloth(mesh, soft)) {
                XCTAssertTrue($0.localizedDescription.contains(words) && $0.localizedDescription.contains("Fabric"), $0.localizedDescription)
            }
        }
        // A mirrored object turns every face inward, which is as good.
        let whole = cube(2, size: 1, bottom: 0)
        var mirrored = try cloth((whole.points.map { $0 * [-1, 1, 1] }, whole.faces), soft)
        try run(&mirrored, frames: 6)
        XCTAssertEqual(mirrored.volume, 1, accuracy: 0.02)
    }

    // MARK: Reliability

    func testSameInputGivesTheSameBits() async throws {
        // Enough points for several threads.
        let mesh = sheet(17, size: 1.2) { [$0, 0.8 + 0.02 * sin($0 * 9), $1] }
        let start = try cloth(mesh, iterations: 1), step = frame
        @Sendable func result() throws -> [SIMD3<Double>] {
            var body = start
            for _ in 0..<7 {
                try body.step(step, obstacles: [.init(.sphere(0.3), at: [0, 0.45, 0]), .init(.floor)], pinTargets: [], gravity: [0, -9.81, 0], wind: .zero)
            }
            return body.positions
        }
        let first = try result()
        XCTAssertNotEqual(first, mesh.points)
        // Again while others compete for the same threads.
        try await withThrowingTaskGroup(of: [SIMD3<Double>].self) { group in
            for _ in 0..<4 { group.addTask { try result() } }
            for try await other in group { XCTAssertEqual(other, first) }
        }
    }

    func testOddMeshesAreHandled() throws {
        // A triangle, a pentagon, a zero-area face, a doubled corner, coincident linked points and a loose point.
        let points: [SIMD3<Double>] = [[0, 1, 0], [1, 1, 0], [0, 1, 1],
                                       [3, 1, 0], [4, 1, 0], [4.5, 1, 1], [3.5, 1, 1.6], [2.5, 1, 1],
                                       [6, 1, 0], [7, 1, 0], [8, 1, 0], [6, 1, 0], [10, 2, 0]]
        let faces = [[0, 1, 2], [3, 4, 5, 6, 7], [8, 9, 10], [8, 9, 11], [0, 0, 1, 2], [4, 5]]
        var body = try cloth((points, faces))
        try run(&body, frames: 24, [.init(.floor)])
        for p in body.positions { XCTAssertEqual(p.y, 0.01, accuracy: 0.02) }
        XCTAssertEqual(simd_distance(body.positions[3], body.positions[4]), 1, accuracy: 0.02)
        XCTAssertEqual(simd_distance(body.positions[4], body.positions[7]), simd_distance(points[4], points[7]), accuracy: 0.05)

        var loose = try cloth(([[0, 1, 0]], []))
        try run(&loose, frames: 24, [.init(.floor)])
        XCTAssertEqual(loose.positions[0].y, 0.01, accuracy: 0.001)
    }

    func testBadInputIsRefusedWithTheName() throws {
        let mesh = sheet(2) { [$0, 0, $1] }
        var infinite = mesh
        infinite.points[3].x = .nan
        var broken = mesh
        broken.faces[0][0] = 99
        var thick = ObjectPhysics(kind: .cloth)
        thick.fabric.thickness = .nan
        for attempt in [{ try self.cloth(([], [])) }, { try self.cloth(infinite) }, { try self.cloth(broken) },
                        { try self.cloth(mesh, pinned: [-1]) }, { try self.cloth(mesh, thick) }] {
            XCTAssertThrowsError(try attempt()) { XCTAssertTrue($0.localizedDescription.contains("Fabric"), $0.localizedDescription) }
        }
        var body = try cloth(mesh, pinned: [0])
        XCTAssertThrowsError(try body.step(0.01, obstacles: [], pinTargets: [], gravity: gravity, wind: .zero))
        XCTAssertThrowsError(try body.step(0.01, obstacles: [], pinTargets: [[.infinity, 0, 0]], gravity: gravity, wind: .zero))
        XCTAssertThrowsError(try body.step(.nan, obstacles: [], pinTargets: [mesh.points[0]], gravity: gravity, wind: .zero))
        XCTAssertEqual(body.positions, mesh.points, "A refused step changes nothing")
        try body.step(0, obstacles: [], pinTargets: [mesh.points[0]], gravity: gravity, wind: .zero)
        try body.step(0.01, obstacles: [], pinTargets: [mesh.points[0]], gravity: gravity, wind: .zero)
    }

    func testCancellingStopsAStep() async throws {
        let mesh = sheet(4) { [$0, 0, $1] }, start = try cloth(mesh)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            var body = start
            try body.step(0.01, obstacles: [], pinTargets: [], gravity: .zero, wind: .zero)
        }
        do { try await task.value; XCTFail("Expected cancellation") } catch { XCTAssertTrue(error is CancellationError) }
    }
}
