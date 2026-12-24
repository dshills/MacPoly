import XCTest
import simd
@testable import PolyCore

final class AreaPaintTests: XCTestCase {
    private func grid() throws -> MeshHandle {
        try MeshHandle.plane().applySubdivide(levels: 4, preserveBoundaries: true, pinBoundaryCorners: true).get().mesh
    }

    private func painted(_ mesh: MeshHandle, _ start: VertexWeights = .empty, world: simd_double4x4 = matrix_identity_double4x4,
                         at point: SIMD3<Double>, _ brush: WeightStroke.Brush) throws -> VertexWeights {
        let paint = AreaPaint(start, on: mesh, world: world)
        let stroke = try WeightStroke(binding: paint.binding, mesh: mesh, world: world, skeleton: paint.skeleton)
        stroke.dab(at: point, joint: AreaPaint.joint, brush: brush)
        return AreaPaint.weights(from: stroke.finished())
    }

    func testAnUntouchedGroupComesBackAsItWas() throws {
        let mesh = try grid()
        let start = VertexWeights(Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, Float($0 % 5) / 4) }))
        let back = AreaPaint.weights(from: AreaPaint(start, on: mesh, world: matrix_identity_double4x4).binding)
        for v in mesh.vertices { XCTAssertEqual(back[v.id], start[v.id], accuracy: 1e-5) }
        XCTAssertTrue(AreaPaint.weights(from: AreaPaint(.empty, on: mesh, world: matrix_identity_double4x4).binding).isEmpty)
    }

    func testPaintsAndErasesOnlyUnderTheBrush() throws {
        let mesh = try grid(), spot = SIMD3<Double>(0.25, 0, 0.25)
        let added = try painted(mesh, at: spot, .init(radius: 0.2, strength: 1, mode: .add))
        XCTAssertGreaterThan(added.values.max() ?? 0, 0.9)
        for v in mesh.vertices where simd_distance(SIMD3(pgVec3d: v.position), spot) > 0.2 { XCTAssertEqual(added[v.id], 0) }
        let erased = try painted(mesh, added, at: spot, .init(radius: 0.6, strength: 1, mode: .subtract))
        XCTAssertLessThan(erased.values.max() ?? 0, 0.6)
    }

    func testMirrorPaintsTheOtherSideOfAMovedObject() throws {
        let mesh = try grid(), world = Transform(translation: [5, 0, 0]).matrix
        let both = try painted(mesh, world: world, at: [5.3, 0, 0], .init(radius: 0.15, strength: 1, mode: .add, mirrored: true))
        func strongest(_ side: Double) -> Float { mesh.vertices.filter { $0.position.x * side > 0.1 }.map { both[$0.id] }.max() ?? 0 }
        XCTAssertGreaterThan(strongest(1), 0.5)
        XCTAssertEqual(strongest(1), strongest(-1), accuracy: 1e-4)
    }

    /// The brush and the tool each look at the group on their own.
    func testAGradientStartedOnOneLookAtTheGroupWorksOnTheNext() throws {
        let mesh = try grid(), world = matrix_identity_double4x4
        let first = AreaPaint(.empty, on: mesh, world: world), next = AreaPaint(.empty, on: mesh, world: world)
        let result = try next.binding.applying(.gradient(bone: first.bone, start: [-0.5, 0, 0], end: [0.5, 0, 0], radial: false),
                                               mesh: mesh, world: world, skeleton: next.skeleton)
        XCTAssertGreaterThan(AreaPaint.weights(from: result.binding).values.max() ?? 0, 0.9)
    }

    func testGradientFadesAcrossTheMesh() throws {
        let mesh = try grid(), world = matrix_identity_double4x4, paint = AreaPaint(.empty, on: mesh, world: world)
        let result = try paint.binding.applying(.gradient(bone: paint.bone, start: [-0.5, 0, 0], end: [0.5, 0, 0], radial: false),
                                                mesh: mesh, world: world, skeleton: paint.skeleton)
        let weights = AreaPaint.weights(from: result.binding)
        for v in mesh.vertices {
            if v.position.x < -0.499 { XCTAssertEqual(weights[v.id], 1, accuracy: 0.01) }
            if v.position.x > 0.499 { XCTAssertEqual(weights[v.id], 0, accuracy: 0.01) }
        }
    }
}
