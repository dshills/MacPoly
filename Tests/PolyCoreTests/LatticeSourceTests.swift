import XCTest
import PolyCore
import PolyGeometry
import simd

final class LatticeSourceTests: XCTestCase {
    func testFitEditAndRoundTripAnAsymmetricCage() throws {
        let mesh = MeshHandle.cube(size: SIMD3(6, 4, 1))
        let fitted = try LatticeSource.fitting(mesh, resolutionU: 4, resolutionV: 3, resolutionW: 2)
        var lattice = fitted.lattice
        let transform = fitted.transform
        XCTAssertEqual(transform.scale, SIMD3(2, 2, 1))
        XCTAssertEqual(lattice.offsets.count, 24)
        XCTAssertEqual(lattice.restPoint(at: 0), SIMD3(-1.5, -1, -0.5))
        XCTAssertEqual(lattice.restPoint(at: 1), SIMD3(-0.5, -1, -0.5))
        XCTAssertEqual(lattice.restPoint(at: 4), SIMD3(-1.5, 0, -0.5))
        XCTAssertEqual(lattice.restPoint(at: 12), SIMD3(-1.5, -1, 0.5))
        XCTAssertNil(lattice.restPoint(at: 24))
        XCTAssertEqual(try mesh.applyLattice(lattice, latticeToSource: transform.matrix).get().mesh.contentHashHex,
                       mesh.contentHashHex)
        lattice.offsets[17] = SIMD3(0, 0.125, 0.05)
        lattice.interpolationV = .cardinal
        let decoded = try JSONDecoder().decode(LatticeSource.self, from: JSONEncoder().encode(lattice))
        XCTAssertNoThrow(try decoded.validate())
        XCTAssertEqual(lattice, decoded)
        let flat = try LatticeSource.fitting(MeshHandle.plane())
        XCTAssertGreaterThan(flat.transform.scale.y, 0)
        XCTAssertNoThrow(try flat.transform.validate())
    }

    func testAffineShearPreservesEditableAttributesAndTransformsNormals() throws {
        let pts: [SIMD3<Double>] = [SIMD3(-0.5,0,-0.5), SIMD3(-0.5,0,0.5),
                                    SIMD3(0.5,0,0.5), SIMD3(0.5,0,-0.5)]
        let base = try MeshHandle.buildFromRaw(
            positions: pts, faceCornerCounts: [4], faceVertexIndices: [0,1,2,3],
            cornerUVs: [SIMD2(0,0), SIMD2(0,1), SIMD2(1,1), SIMD2(1,0)],
            cornerNormals: Array(repeating: SIMD3(0,1,0), count: 4), faceMaterialSlots: [3]
        ).get().mesh.invertMask().get()
        let source = try base.setEdgeFlags(edgeIDs: [base.edges[0].id], setFlags: PG_EDGE_SEAM.rawValue).get().mesh
        let original = source.contentHashHex
        var lattice = LatticeSource(interpolationU: .linear)
        for i in lattice.offsets.indices {
            lattice.offsets[i].y = 0.2 * (try XCTUnwrap(lattice.restPoint(at: i))).x
        }
        let matrix = Transform(scale: SIMD3(2, 1, 2)).matrix
        let result = try source.applyLattice(lattice, latticeToSource: matrix).get().mesh
        XCTAssertEqual(result.validate().status, .ok)
        XCTAssertEqual(result.meshID, source.meshID)
        XCTAssertEqual(result.vertices.map(\.id), source.vertices.map(\.id))
        XCTAssertEqual(result.edges.map(\.flags), source.edges.map(\.flags))
        XCTAssertEqual(result.faces.map(\.materialSlot), [3])
        XCTAssertEqual(result.corners.map(\.id), source.corners.map(\.id))
        let normal = simd_normalize(SIMD3<Double>(-0.1, 1, 0))
        for v in result.vertices {
            XCTAssertEqual(v.position.y, 0.1 * v.position.x, accuracy: 1e-12)
            XCTAssertEqual(v.mask, 1)
        }
        for (i,c) in result.corners.enumerated() {
            XCTAssertEqual(c.uv.x, source.corners[i].uv.x)
            XCTAssertEqual(c.uv.y, source.corners[i].uv.y)
            XCTAssertEqual(Double(c.splitNormal.x), normal.x, accuracy: 1e-6)
            XCTAssertEqual(Double(c.splitNormal.y), normal.y, accuracy: 1e-6)
        }
        XCTAssertEqual(source.contentHashHex, original)
    }

    func testUniformTranslationInsideAndBeyondCageForEveryBasis() throws {
        let mesh = MeshHandle.plane(width: 6, depth: 6, segX: 8, segZ: 8)
        for mode in LatticeSource.Interpolation.allCases {
            var lattice = LatticeSource(resolutionU: 4, resolutionV: 1, resolutionW: 3,
                                        interpolationU: mode, interpolationV: mode, interpolationW: mode)
            lattice.offsets = Array(repeating: SIMD3(0, 0.5, 0), count: 12)
            let result = try mesh.applyLattice(lattice, strength: 0.75).get().mesh
            for v in result.vertices { XCTAssertEqual(v.position.y, 0.375, accuracy: 1e-10) }
            let muted = try mesh.applyLattice(lattice, strength: 0).get().mesh
            XCTAssertEqual(muted.contentHashHex, mesh.contentHashHex)
        }
    }

    func testCoarseCageFoldBetweenSamplesAndRoundoff() throws {
        let plane = MeshHandle.plane(width: 1.5, depth: 1.5)
        var lattice = LatticeSource(interpolationU: .linear)
        var frame = matrix_identity_double4x4
        frame.columns.3.w = Double(1).nextUp
        XCTAssertNoThrow(try plane.applyLattice(lattice, latticeToSource: frame).get())
        XCTAssertNoThrow(try plane.makeSurfaceIndex(targetToSource: frame).get())
        frame.columns.2.w = 0.125
        XCTAssertThrowsError(try plane.applyLattice(lattice, latticeToSource: frame).get())
        XCTAssertThrowsError(try plane.makeSurfaceIndex(targetToSource: frame).get())
        // All sampled vertices lie outside the lattice. The local gradient is
        // identity there, but opposite endpoints of the quad swap sides.
        for i in lattice.offsets.indices { lattice.offsets[i].x = i.isMultiple(of: 2) ? 1 : -1 }
        XCTAssertThrowsError(try plane.applyLattice(lattice).get()) { error in
            guard case PolyCoreError.geometryFailure(.collision, _, _) = error else {
                return XCTFail("The inverted quad should be rejected.")
            }
        }
    }

    func testInvalidCageCapacityAndFoldRefuseWithoutMutatingInput() throws {
        let source = MeshHandle.plane(width: 0.5, depth: 0.5)
        let before = source.contentHashHex
        for bad in [LatticeSource(resolutionU: Int.max), LatticeSource(resolutionV: 0),
                    LatticeSource(resolutionW: 65), LatticeSource(offsets: [])] {
            XCTAssertThrowsError(try source.applyLattice(bad).get())
        }
        var lattice = LatticeSource(interpolationU: .linear)
        lattice.offsets[0].x = .nan
        XCTAssertThrowsError(try source.applyLattice(lattice).get())
        for i in lattice.offsets.indices {
            lattice.offsets[i].x = i.isMultiple(of: 2) ? 1 : -1
        }
        XCTAssertThrowsError(try source.applyLattice(lattice).get()) { error in
            guard case PolyCoreError.geometryFailure(.collision, _, _) = error else {
                return XCTFail("A cage fold should return a collision diagnostic.")
            }
        }
        let singular = Transform(scale: SIMD3(0,1,1)).matrix
        XCTAssertThrowsError(try source.applyLattice(lattice, latticeToSource: singular).get())
        let broker = ResourceBroker(limits: ResourceRequest(cpuScratchBytes: 1))
        XCTAssertThrowsError(try source.applyLattice(lattice, resourceBroker: broker).get())
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
        XCTAssertEqual(source.contentHashHex, before)
    }
}
