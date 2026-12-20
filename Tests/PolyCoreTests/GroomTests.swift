import XCTest
import simd
import PolyCore

final class GroomTests: XCTestCase {
    func testQ18TenThousandStableRootsOverDeformingEmitter() throws {
        let mesh = MeshHandle.plane(width: 2, depth: 2, segX: 24, segZ: 24)
        let groom = try GroomResource.bind(to: mesh, count: 10_000, length: 0.1, radius: 0.001, seed: 18)
        let saved = groom.encoded()
        let restored = try GroomResource(encoded: saved)
        XCTAssertEqual(restored.encoded(), saved)
        XCTAssertEqual(restored.guides, groom.guides)
        XCTAssertThrowsError(try GroomResource(encoded: saved.dropLast()))
        XCTAssertThrowsError(try GroomResource(encoded: saved + Data([0])))
        let vertices = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        var worst = 0.0
        for t in [0.0, 0.4, 2.1, 1.1, 4.5, 0.0] {
            let positions = vertices.map { SIMD3($0.x, 0.25 * sin(3 * $0.x + t) * cos(2 * $0.z), $0.z) }
            let surface = try mesh.rebuildingWithPositions(positions).get()
            let table = Dictionary(uniqueKeysWithValues: zip(surface.vertices.map(\.id), positions))
            let strands = try restored.deformed(on: surface)
            XCTAssertEqual(strands.count, 10_000)
            for (k, strand) in strands.enumerated() {
                let guide = groom.guides[k], ids = guide.root.vertexIDs, weights = guide.root.barycentric
                let expected = table[ids.x]! * weights.x + table[ids.y]! * weights.y + table[ids.z]! * weights.z
                guard strand.guideID == guide.id else { return XCTFail("Guide ID changed at frame \(t)") }
                worst = max(worst, simd_distance(expected, strand.points[0]))
            }
        }
        print("Q18 roots=10000 poses=6 worstRootDriftMetres=\(worst)")
        XCTAssertLessThanOrEqual(worst, 0.0001)
        XCTAssertThrowsError(try groom.deformed(on: .cube()))
    }

    func testPressureSymmetryClumpAndBoundedRebind() throws {
        let mesh = MeshHandle.plane()
        let groom = try GroomResource.bind(to: mesh, count: 64, length: 0.1, radius: 0.001, children: 2, clump: 1)
        let strands = try groom.deformed(on: mesh)
        XCTAssertEqual(strands.count, 192)
        for i in stride(from: 0, to: strands.count, by: 3) {
            XCTAssertEqual(strands[i].points.last, strands[i+1].points.last)
            XCTAssertNotEqual(strands[i].points.first, strands[i+1].points.first)
        }
        var sample = SculptSample(position: SIMD3(0.5, 0, 0), normal: SIMD3(0, 1, 0), pressure: 0, delta: SIMD3(0.2, 0, 0))
        let comb = GroomBrush(kind: .comb, radius: 1.5, strength: 1, symmetryX: true)
        XCTAssertEqual(try groom.applying(comb, samples: [sample], on: mesh), groom)
        sample.pressure = 0.7
        let combed = try groom.applying(comb, samples: [sample], on: mesh)
        let poses = try combed.deformed(on: mesh, includeChildren: false)
        for strand in poses {
            let root = strand.points[0]
            XCTAssertGreaterThan((strand.points.last!.x - root.x) * root.x, 0)
        }
        for kind in [GroomBrushKind.trim, .grow, .smooth, .density, .radius] {
            let brush = GroomBrush(kind: kind, radius: 2, strength: 1, invert: kind == .density)
            let updated = try combed.applying(brush, samples: [sample], on: mesh)
            XCTAssertNotEqual(updated, combed)
            XCTAssertEqual(updated.guides.map(\.root), groom.guides.map(\.root))
        }
        let dense = MeshHandle.plane(segX: 4, segZ: 4)
        let shifted = try dense.rebuildingWithPositions(dense.vertices.map { SIMD3($0.position.x, 0.01, $0.position.z) }).get()
        XCTAssertThrowsError(try combed.rebound(to: shifted, maxDistance: 0.001))
        let result = try combed.rebound(to: shifted, maxDistance: 0.02)
        XCTAssertEqual(result.maximumDistance, 0.01, accuracy: 1e-9)
        XCTAssertEqual(result.meanDistance, 0.01, accuracy: 1e-9)
        XCTAssertEqual(result.groom.guides.map(\.id), groom.guides.map(\.id))
        XCTAssertEqual(result.groom.guides.map(\.points), combed.guides.map(\.points))
        XCTAssertEqual(try result.groom.deformed(on: shifted).count, 192)
    }
}
