import PolyGeometry
import XCTest

/// A few seconds of random cuts. `Scripts/random_cuts.sh 1 100000` runs as many as you like.
final class RandomCutTests: XCTestCase {
    func testCappedCutsDoNotPublishOpenMeshes() throws {
        for seed in [56, 75] as [UInt64] {
            let example = RandomPlaneCuts.make(seed)
            let source = try XCTUnwrap(RandomPlaneCuts.body(example))
            defer { pg_mesh_release(source) }
            XCTAssertEqual(RandomCuts.measure(source).open, 0)
            let faults = RandomPlaneCuts.check(example)
            // The drilled sliver may be refused. Both sides of the nearly flush join must be recovered.
            XCTAssertTrue(faults.allSatisfy { seed == 56 && $0.rule == .refused && $0.operation == "below" }, "seed \(seed) \(faults)")
        }
    }

    func testTheSameSeedGivesTheSameCase() {
        for seed in 1...200 as ClosedRange<UInt64> { XCTAssertEqual(RandomCuts.make(seed), RandomCuts.make(seed)) }
    }

    /// The checks can only be trusted if the volume that they compare with is right.
    func testSharedVolumeIsRight() throws {
        let box = RandomCuts.Shape(kind: .box, size: SIMD3(2, 2, 2)), small = RandomCuts.Shape(kind: .box, size: SIMD3(1, 1, 1))
        func shared(_ a: RandomCuts.Shape, _ b: RandomCuts.Shape, turn: SIMD3<Double> = .zero, move: SIMD3<Double> = .zero) -> Double {
            RandomCuts.volume(behind: RandomCuts.planes(a) + RandomCuts.planes(b, turn: turn, move: move))
        }
        XCTAssertEqual(shared(box, small, move: SIMD3(1, 0, 0)), 0.5, accuracy: 1e-9)
        XCTAssertEqual(shared(box, box), 8, accuracy: 1e-9)
        XCTAssertEqual(shared(box, small, move: SIMD3(1.5, 0, 0)), 0, accuracy: 1e-9)
        XCTAssertEqual(shared(box, small, move: SIMD3(3, 0, 0)), 0, accuracy: 1e-9)
        // Two unit boxes, one turned by 45 degrees: an octagon.
        XCTAssertEqual(shared(small, small, turn: SIMD3(0, 45, 0)), 2 * (2.0.squareRoot() - 1), accuracy: 1e-9)
        for shape in [RandomCuts.Shape(kind: .cylinder, size: SIMD3(0.7, 1.3, 1), around: 12), .init(kind: .sphere, size: SIMD3(0.8, 1, 1), around: 12, rings: 6)] {
            let mesh = try XCTUnwrap(shape.make())
            let own = RandomCuts.measure(mesh)
            XCTAssertEqual(shared(shape, shape), own.volume, accuracy: 1e-9)
            XCTAssertEqual(own.open + own.flipped + own.tangled, 0)
        }
    }
}

/// Joining, cutting and intersecting. Closed shapes give a closed shape with the right volume, or a clear sentence.
final class CleanCutTests: XCTestCase {
    private typealias Shape = RandomCuts.Shape

    private func check(_ a: RandomCuts.Shape, _ b: RandomCuts.Shape, turn: SIMD3<Double> = .zero, move: SIMD3<Double> = .zero, line: UInt = #line) {
        var c = RandomCuts.Case(a: a, b: b)
        c.turn = turn
        c.move = move
        let faults = RandomCuts.check(c)
        XCTAssertTrue(faults.isEmpty, "\(c): \(faults.map(\.description).sorted().joined(separator: ", "))", line: line)
    }

    /// A short run every time. The seeds are fixed, so a failure can be repeated with `Scripts/random_cuts.sh <seed> 1 1`.
    func testRandomCutsComeOutClean() {
        let end = Date().addingTimeInterval(20)
        var count = 0
        for seed in 1...250 as ClosedRange<UInt64> where Date() < end {
            let c = RandomCuts.make(seed), faults = RandomCuts.check(c)
            XCTAssertTrue(faults.isEmpty, "seed \(seed), \(c): \(faults.map(\.description).sorted().joined(separator: ", "))")
            count += 1
        }
        XCTAssertGreaterThan(count, 50)
    }

    /// Two faces 0.0000002 apart. The overlap came out half too large, with eight open edges.
    func testBoxesWithNearlyEqualFaces() {
        check(Shape(kind: .box, size: SIMD3(2, 2, 0.6659070860318194)), Shape(kind: .box, size: SIMD3(1, 1.5847037133796078, 1)),
              turn: SIMD3(270, 0, 0), move: SIMD3(0, 0, 0.4594))
    }

    /// The ends of the cylinder lie in two sides of the box. The cut lost one corner piece.
    func testCylinderFlushWithBox() {
        check(Shape(kind: .box, size: SIMD3(1.7, 1.25, 0.85)), Shape(kind: .cylinder, size: SIMD3(0.85, 0.85, 1), around: 24),
              turn: SIMD3(90, 0, 0), move: SIMD3(0.08, -0.04, 0))
        check(Shape(kind: .box, size: SIMD3(2, 1, 0.85)), Shape(kind: .cylinder, size: SIMD3(0.9, 0.85, 1), around: 17),
              turn: SIMD3(90, 0, 0), move: SIMD3(0.1, 0, 0))
    }

    /// Drilled holes of every kind: through, flush at one end, blind, and along an edge.
    func testDrilledHoles() {
        let block = Shape(kind: .box, size: SIMD3(1, 0.5, 1))
        for sides in [6, 16, 32] {
            for height in [0.5, 0.6, 2] { check(block, Shape(kind: .cylinder, size: SIMD3(0.2, height, 1), around: sides), move: SIMD3(0.1, 0, 0.1)) }
            check(block, Shape(kind: .cylinder, size: SIMD3(0.2, 0.3, 1), around: sides), move: SIMD3(0, 0.1, 0))
            check(block, Shape(kind: .cylinder, size: SIMD3(0.2, 0.3, 1), around: sides), move: SIMD3(0, 0.2, 0))
            check(block, Shape(kind: .cylinder, size: SIMD3(0.2, 2, 1), around: sides), move: SIMD3(0.5, 0, 0))
            check(block, Shape(kind: .cylinder, size: SIMD3(0.2, 2, 1), around: sides), move: SIMD3(0.5, 0, 0.5))
        }
    }

    /// Shapes that touch in one face, along one line and at one point, and the same shape twice.
    func testShapesThatOnlyTouch() {
        let box = Shape(kind: .box, size: SIMD3(1, 1, 1))
        for move in [SIMD3<Double>(1, 0, 0), SIMD3(1, 1, 0), SIMD3(1, 1, 1), SIMD3(1, 0.3, 0.2), SIMD3(1, 1, 0.4), .zero] { check(box, box, move: move) }
        // The middle of a face right on the tip of a sphere.
        check(Shape(kind: .cylinder, size: SIMD3(0.25, 0.15, 1), around: 3), Shape(kind: .sphere, size: SIMD3(0.6, 1, 1), around: 12, rings: 6),
              turn: SIMD3(0, 30, 0), move: SIMD3(0, 0.675, 0))
    }

    /// The hardest cases of the random runs: nearly the same shape twice, turned by a hair.
    func testNearlyTheSameShapeTwice() {
        let tube = Shape(kind: .cylinder, size: SIMD3(0.2, 0.35, 1), around: 8), ball = Shape(kind: .sphere, size: SIMD3(0.4098350815638665, 1, 1), around: 16, rings: 8)
        check(tube, tube, turn: SIMD3(0, 0, 0.00034559590897162044), move: SIMD3(0, 0, -1e-06))
        check(ball, ball, turn: SIMD3(0.00042939828756317027, 0, 0))
        let long = Shape(kind: .cylinder, size: SIMD3(0.2, 1.35, 1), around: 8)
        check(long, long, turn: SIMD3(0, 0.0002473735053082591, 0), move: SIMD3(0, -0.01, 0))
        // Two edges that are nearly one crossed again and again, without end.
        let round = Shape(kind: .cylinder, size: SIMD3(0.6, 1.2, 1), around: 12)
        check(round, round, turn: SIMD3(0, 0, 0.00025624283996029723))
        let coarse = Shape(kind: .sphere, size: SIMD3(0.7718718021325021, 1, 1), around: 6, rings: 3)
        check(coarse, coarse, turn: SIMD3(0, 0, 5.108474195306546e-05), move: SIMD3(0, 0, 0.25))
    }

    /// The tolerance follows the size of the shapes, so a grain and a city give the same cut.
    func testSizeDoesNotMatter() throws {
        for scale in [1e-3, 1, 1e4] {
            let a = try XCTUnwrap(Shape(kind: .box, size: SIMD3(1.7, 1.25, 0.85) * scale).make())
            let b = try XCTUnwrap(Shape(kind: .cylinder, size: SIMD3(0.4 * scale, 0.85 * scale, 1), around: 24).make())
            defer { pg_mesh_release(a); pg_mesh_release(b) }
            var c = RandomCuts.Case(a: Shape(kind: .box, size: SIMD3(1, 1, 1)), b: Shape(kind: .box, size: SIMD3(1, 1, 1)))
            c.turn = SIMD3(90, 0, 0)
            var out: PGMeshRef?
            XCTAssertEqual(pg_mesh_boolean(a, b, c.placement, PG_BOOL_DIFFERENCE, &out, nil), PG_OK, "\(scale)")
            let made = RandomCuts.measure(try XCTUnwrap(out))
            defer { pg_mesh_release(out) }
            XCTAssertEqual(made.open, 0, "\(scale)")
            let hole = 12 * 0.16 * sin(.pi / 12) * 0.85
            XCTAssertEqual(made.volume / (scale * scale * scale), 1.7 * 1.25 * 0.85 - hole, accuracy: 1e-5, "\(scale)")
        }
    }

    /// A shape that is open on purpose may be cut too: a sheet gets a hole, and keeps its own rim.
    func testOpenSheetGetsAHole() throws {
        let box = try XCTUnwrap(Shape(kind: .box, size: SIMD3(2, 0.2, 2)).make())
        defer { pg_mesh_release(box) }
        let faces = try XCTUnwrap(pg_mesh_faces(box)), corners = try XCTUnwrap(pg_mesh_corners(box)), points = try XCTUnwrap(pg_mesh_vertices(box))
        var height: [UInt64: Double] = [:]
        for i in 0..<pg_mesh_vertex_count(box) { height[points[i].id] = points[i].position.y }
        let others = (0..<pg_mesh_face_count(box)).filter { f in
            (0..<Int(faces[f].cornerCount)).contains { height[corners[Int(faces[f].cornerStart) + $0].vertexID]! < 0 }
        }.map { faces[$0].id }
        var sheet: PGMeshRef?
        XCTAssertEqual(pg_mesh_delete_elements(box, PG_DOMAIN_FACE, others, others.count, &sheet, nil, nil), PG_OK)
        defer { pg_mesh_release(sheet) }
        let post = try XCTUnwrap(Shape(kind: .box, size: SIMD3(0.5, 1, 0.5)).make())
        defer { pg_mesh_release(post) }
        let c = RandomCuts.Case(a: Shape(kind: .box, size: SIMD3(1, 1, 1)), b: Shape(kind: .box, size: SIMD3(1, 1, 1)))
        for (operation, area, rim) in [(PG_BOOL_DIFFERENCE, 3.75, 10.0), (PG_BOOL_INTERSECTION, 0.25, 2.0)] {
            var out: PGMeshRef?
            XCTAssertEqual(pg_mesh_boolean(sheet, post, c.placement, operation, &out, nil), PG_OK)
            defer { pg_mesh_release(out) }
            let made = RandomCuts.measure(try XCTUnwrap(out))
            XCTAssertEqual(made.area, area, accuracy: 1e-9)
            XCTAssertEqual(made.gaps.reduce(0) { $0 + RandomCuts.length($1.0 - $1.1) }, rim, accuracy: 1e-9)
        }
    }
}
