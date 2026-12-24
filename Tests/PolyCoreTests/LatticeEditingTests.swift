import CoreGraphics
import simd
import XCTest
@testable import PolyCore

final class LatticeEditingTests: XCTestCase {
    private let lens: CanvasLens = {
        let projection = CameraData(projection: .perspective(focalLengthMM: 50)).projectionMatrix(aspectRatio: 1)
        return CanvasLens(viewProjection: projection * Transform(translation: [0, 0, -10]).matrix, size: [800, 800])
    }()
    private let world = Transform(translation: [1, 0, 0], scale: [2, 1, 1]).matrix

    func testMoveIsMeasuredInTheScene() throws {
        let lattice = LatticeSource(resolutionU: 3, resolutionV: 2, resolutionW: 2)
        let next = try lattice.moving([0, 4], by: .init(.move([1, 0.5, 0]), pivot: .zero), world: world)
        XCTAssertEqual(next.offsets[0], [0.5, 0.5, 0])
        XCTAssertEqual(next.offsets[4], [0.5, 0.5, 0])
        XCTAssertEqual(next.offsets.filter { $0 != .zero }.count, 2)
        XCTAssertEqual(try lattice.moving([0], by: .init(.move(.zero), pivot: .zero), world: world), lattice)
    }

    func testScaleTurnTypedNumbersAndFalloff() throws {
        let lattice = LatticeSource(resolutionU: 3, resolutionV: 1, resolutionW: 1), unit = matrix_identity_double4x4
        let wide = try lattice.moving([0, 2], by: .init(.scale(.one), pivot: .zero, constraint: .axis(.x), numericOverride: 3), world: unit)
        XCTAssertEqual(wide.offsets, [[-2, 0, 0], .zero, [2, 0, 0]])
        let turned = try lattice.moving([2], by: .init(.rotate(degrees: 90, axis: [0, 0, 1]), pivot: .zero), world: unit)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(turned.place(at: 2)), [0, 1, 0]), 1e-12)
        let soft = try lattice.moving([2], by: .init(.move([0, 1, 0]), pivot: .zero, proportionalRadius: 1.5, falloff: .linear), world: unit)
        XCTAssertEqual(soft.offsets[2].y, 1)
        XCTAssertEqual(soft.offsets[1].y, 1.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(soft.offsets[0], .zero)
    }

    func testRefusals() {
        let lattice = LatticeSource(), move = MeshEditTransform(.move([1, 0, 0]), pivot: .zero)
        XCTAssertThrowsError(try lattice.moving([], by: move, world: world))
        XCTAssertThrowsError(try lattice.moving([8], by: move, world: world))
        XCTAssertThrowsError(try lattice.moving([-1], by: move, world: world))
        XCTAssertThrowsError(try lattice.moving([0], by: move, world: Transform(scale: [0, 1, 1]).matrix))
        XCTAssertThrowsError(try lattice.moving([0], by: .init(.move([.nan, 0, 0]), pivot: .zero), world: world))
        XCTAssertThrowsError(try LatticeSource(offsets: [.zero]).moving([0], by: move, world: world))
        let big = LatticeSource(resolutionU: 64, resolutionV: 64, resolutionW: 64)
        XCTAssertThrowsError(try big.moving(Set(0..<100_000), by: .init(.move([1, 0, 0]), pivot: .zero, proportionalRadius: 1), world: world))
    }

    func testPickingPrefersTheNearerPoint() throws {
        let lattice = LatticeSource(), front = 4 // The same corner of the front layer, W = 1.
        let p = try XCTUnwrap(lens.screen(try XCTUnwrap(lattice.place(at: front))))
        XCTAssertEqual(lattice.point(at: p, world: matrix_identity_double4x4, lens: lens), front)
        XCTAssertNil(lattice.point(at: [5, 5], world: matrix_identity_double4x4, lens: lens))
        XCTAssertEqual(lattice.points(in: CGRect(x: 0, y: 0, width: 400, height: 800), world: matrix_identity_double4x4, lens: lens), [0, 2, 4, 6])
        let lasso = ScreenRegion(rect: CGRect(x: 0, y: 0, width: 400, height: 800))
        XCTAssertEqual(lattice.points(world: matrix_identity_double4x4, lens: lens, where: lasso.contains), [0, 2, 4, 6])
        // In one line of sight the front one wins.
        let line = LatticeSource(resolutionU: 1, resolutionV: 1, resolutionW: 5)
        XCTAssertEqual(line.point(at: [400, 400], world: matrix_identity_double4x4, lens: lens), 4)
    }

    func testEdgesOfTheCage() {
        XCTAssertEqual(LatticeSource().edges.count, 12)
        XCTAssertEqual(LatticeSource(resolutionU: 3, resolutionV: 1, resolutionW: 1).edges.count, 2)
    }
}
