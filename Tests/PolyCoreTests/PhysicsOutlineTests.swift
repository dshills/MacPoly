import XCTest
import simd
@testable import PolyCore

final class PhysicsOutlineTests: XCTestCase {
    private func assertClose(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ tolerance: Double = 1e-9, _ note: String = "", line: UInt = #line) {
        XCTAssertLessThan(simd_distance(a, b), tolerance, "\(a) is not \(b) \(note)", line: line)
    }

    private func bounds(_ points: [SIMD3<Double>]) -> SIMD3<Double> { BoundingBox3d(points: points).extents }

    private func make(_ shape: ObjectPhysics.Shape, _ mesh: MeshHandle, obstacle: Bool = false, scale: SIMD3<Double> = .one) throws -> PhysicsOutline {
        try .make(shape, isObstacle: obstacle, mesh: mesh, scale: simd_double3x3(diagonal: scale))
    }

    // MARK: - Placement and joints

    func testPlacementKeepsScaleApartFromTheTurn() throws {
        let turn = Quatd(axis: [1, 2, 3], angleRadians: 1.1)
        let world = Transform(translation: [4, 5, 6], rotation: turn, scale: [2, 3, 0.5]).matrix
        let place = try XCTUnwrap(PhysicsPlacement(world))
        assertClose(place.origin, [4, 5, 6])
        XCTAssertLessThan(place.rotation.angularDistanceRadians(to: turn), 1e-7)
        assertClose(place.scale * [1, 1, 1], [2, 3, 0.5])
        let p = SIMD3(0.3, -0.7, 1.2)
        assertClose(place.matrix.transformPoint(place.scale * p), world.transformPoint(p))
    }

    /// Mirrored and sheared objects still get a real turn, and their points end up where the matrix puts them.
    func testPlacementOfMirroredAndShearedObjects() throws {
        let parent = Transform(rotation: Quatd(axis: [0, 0, 1], angleRadians: 0.6), scale: [3, 1, 1]).matrix
        let sheared = parent * Transform(translation: [1, 0, 0], rotation: Quatd(axis: [0, 0, 1], angleRadians: 0.9)).matrix
        for world in [Transform(rotation: Quatd(axis: [0, 1, 0], angleRadians: 0.4), scale: [-1, 2, 1]).matrix, sheared] {
            let place = try XCTUnwrap(PhysicsPlacement(world)), turn = place.rotation.toMatrix3x3()
            XCTAssertEqual(simd_determinant(turn), 1, accuracy: 1e-9)
            for p in [SIMD3(1.0, 0, 0), [0, 1, 0], [0, 0, 1], [0.2, 0.4, -0.9]] {
                assertClose(place.matrix.transformPoint(place.scale * p), world.transformPoint(p), 1e-7)
            }
        }
        XCTAssertNil(PhysicsPlacement(Transform(scale: [1, 0, 1]).matrix))
    }

    /// The place takes the object's scale, the direction does not.
    func testJointPoseGoesToTheWorldAndBack() throws {
        for scale in [SIMD3(2.0, 3, 4), [-2, 1, 1]] {
            let world = Transform(translation: [1, 2, 3], rotation: Quatd(axis: [0, 1, 0], angleRadians: .pi / 2), scale: scale).matrix
            var joint = PhysicsJoint(name: "Hinge", kind: .hinge, first: ObjectID(), position: [0.5, 1, 0],
                                     rotation: Quatd(axis: [0, 0, 1], angleRadians: 0.3))
            let pose = try XCTUnwrap(joint.pose(on: world)), before = joint
            assertClose(pose.position, world.transformPoint([0.5, 1, 0]))
            XCTAssertTrue(joint.setPose(position: pose.position, rotation: pose.rotation, on: world))
            assertClose(joint.position, before.position)
            XCTAssertLessThan(joint.rotation.angularDistanceRadians(to: before.rotation), 1e-6)

            let target = SIMD3(-4.0, 0.25, 7), turn = Quatd(axis: [1, 1, 0], angleRadians: 2)
            XCTAssertTrue(joint.setPose(position: target, rotation: turn, on: world))
            let moved = try XCTUnwrap(joint.pose(on: world))
            assertClose(moved.position, target)
            XCTAssertLessThan(moved.rotation.angularDistanceRadians(to: turn), 1e-6)
            XCTAssertFalse(joint.setPose(position: .zero, rotation: turn, on: Transform(scale: .zero).matrix))
            assertClose(try XCTUnwrap(joint.pose(on: world)).position, target, 1e-9, "A refused change leaves the joint alone")
        }
    }

    /// Mirrored objects turn the same way here as in every other part of the app.
    func testPlacementTurnsLikeDecompose() throws {
        for scale in [SIMD3(1.0, 2, 3), [-1, 2, 1], [1, -2, 1], [1, 1, -3], [-1, -1, -1]] {
            let world = Transform(rotation: Quatd(axis: [1, 2, -1], angleRadians: 2.1), scale: scale).matrix
            let known = try Transform.decompose(matrix: world).rotation
            XCTAssertLessThan(try XCTUnwrap(PhysicsPlacement(world)).rotation.angularDistanceRadians(to: known), 1e-9)
        }
    }

    func testSecondEndOfSpringsAndDistanceJoints() throws {
        let world = Transform(translation: [1, 2, 3], rotation: Quatd(axis: [0, 0, 1], angleRadians: 1), scale: [2, 2, 4]).matrix
        var spring = PhysicsJoint(name: "Spring", kind: .spring, first: ObjectID(), second: ObjectID())
        XCTAssertEqual(spring.secondEnd(on: world, centre: [9, 9, 9], start: nil), [9, 9, 9], "The middle, until a point is chosen")
        XCTAssertTrue(spring.setSecondEnd([4, 0, 1], on: world))
        assertClose(try XCTUnwrap(spring.secondEnd(on: world, centre: [9, 9, 9], start: nil)), [4, 0, 1])
        XCTAssertFalse(spring.setSecondEnd([4, 0, 1], on: nil))
        spring.second = nil
        spring.secondPosition = nil
        XCTAssertEqual(spring.secondEnd(on: nil, centre: nil, start: [5, 5, 5]), [5, 5, 5])
        XCTAssertTrue(spring.setSecondEnd([4, 0, 1], on: nil))
        XCTAssertEqual(spring.secondPosition, [4, 0, 1], "A place in the world")
        var hinge = PhysicsJoint(name: "Hinge", kind: .hinge, first: ObjectID())
        XCTAssertNil(hinge.secondEnd(on: world, centre: .zero, start: .zero))
        XCTAssertFalse(hinge.setSecondEnd(.zero, on: nil))
    }

    // MARK: - Shapes

    func testBoxHasTwelveEdgesAroundTheMesh() throws {
        let box = try make(.box, .uvSphere(radius: 0.5))
        XCTAssertEqual(box.segments.count, 24)
        assertClose(bounds(box.segments), .one, 1e-6)
        XCTAssertTrue(box.followsObjectScale)
        // Flat geometry gets a thin box instead of nothing.
        XCTAssertEqual(try make(.hull, .plane(width: 2, depth: 2)).segments.count, 24)
    }

    /// A stretched sphere is a sphere to the solver, so its outline must not stretch.
    func testRoundShapesIncludeTheScale() throws {
        let sphere = try make(.sphere, .cube(size: .one), scale: [4, 1, 1])
        XCTAssertFalse(sphere.followsObjectScale)
        let radius = simd_length(SIMD3(2, 0.5, 0.5))
        XCTAssertTrue(sphere.segments.allSatisfy { abs(simd_length($0) - radius) < 1e-9 })

        let capsule = try make(.capsule, .cube(size: .one), scale: [6, 1, 1]), size = bounds(capsule.segments)
        XCTAssertGreaterThan(size.x, 6 - 1e-9, "Along the longest side")
        XCTAssertEqual(size.y, size.z, accuracy: 1e-6)
        XCTAssertEqual(size.y, 2 * 0.5.squareRoot(), accuracy: 1e-6)

        let cylinder = try make(.cylinder, .cube(size: .one), scale: [1, 1, 5])
        assertClose(bounds(cylinder.segments), [2 * 0.5.squareRoot(), 2 * 0.5.squareRoot(), 5], 1e-6)
    }

    /// Only real edges, no lines across flat faces.
    func testHullOfACubeShowsTwelveEdges() throws {
        XCTAssertEqual(try make(.hull, .cube(size: [1, 2, 3])).segments.count, 24)
        XCTAssertEqual(try make(.automatic, .cube(size: [1, 2, 3])), try make(.hull, .cube(size: [1, 2, 3])))
        // A ring has a hole that its hull closes.
        let ring = MeshHandle.torus(majorRadius: 1, minorRadius: 0.2)
        XCTAssertTrue(try make(.hull, ring).segments.allSatisfy { simd_length(SIMD2($0.x, $0.z)) > 0.9 || simd_length(SIMD2($0.x, $0.y)) > 0.9 })
    }

    func testObstaclesShowTheExactSurface() throws {
        let ball = MeshHandle.uvSphere(radius: 1)
        XCTAssertEqual(try make(.automatic, ball, obstacle: true).segments.count, ball.edgeCount * 2)
        XCTAssertEqual(try make(.mesh, ball, obstacle: true), try make(.automatic, ball, obstacle: true))
    }

    /// Of a dense surface the sharp edges stay.
    func testDenseSurfacesKeepTheirSharpEdges() throws {
        let cylinder = MeshHandle.cylinder(radius: 1, height: 2), rims = PhysicsOutline.edges(of: cylinder, limit: 64)
        XCTAssertEqual(rims.count, 128)
        for i in stride(from: 0, to: rims.count, by: 2) { XCTAssertEqual(rims[i].y, rims[i + 1].y, accuracy: 1e-6, "A rim, not a side") }
    }

    func testAuthoredShapesAreJoined() throws {
        let other = ObjectID(), cube = MeshHandle.cube(size: .one)
        let shapes = [CollisionShape(geometry: .box(size: [1, 1, 1]), transform: Transform(translation: [5, 0, 0])),
                      CollisionShape(geometry: .convexHull()), CollisionShape(geometry: .mesh(source: other)), CollisionShape(geometry: .sphere(radius: 1))]
        let all = try PhysicsOutline.make(.gameAsset, isObstacle: false, mesh: cube, gameAsset: shapes) { $0 == other ? cube : nil }
        XCTAssertEqual(all.segments.count, 24 * 3 + 3 * 128)
        XCTAssertEqual(all.segments.prefix(24).map(\.x).min() ?? 0, 4.5, accuracy: 1e-9)
        XCTAssertTrue(all.followsObjectScale)
        // A missing source is left out, not replaced by the owner.
        XCTAssertEqual(try PhysicsOutline.make(.gameAsset, isObstacle: false, mesh: cube, gameAsset: shapes).segments.count, 24 * 2 + 3 * 128)
    }
}
