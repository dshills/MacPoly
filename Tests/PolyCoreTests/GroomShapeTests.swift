import XCTest
import simd
@testable import PolyCore

final class GroomShapeTests: XCTestCase {
    private func fur(_ shape: GroomShape, children: Int = 6) throws -> (GroomResource, MeshHandle) {
        let mesh = MeshHandle.uvSphere(radius: 1, segments: 16, rings: 8)
        return (try GroomResource.bind(to: mesh, count: 40, length: 1, radius: 0.004, segments: 6, seed: 4).configured(children: children, clump: 0.2, materialSlot: 0, shape: shape), mesh)
    }

    func testPlainHairKeepsItsStoredFormAndShapesComeBack() throws {
        let (plain, _) = try fur(.plain), old = plain.encoded()
        XCTAssertEqual(old.prefix(4), Data([0x4D, 0x52, 0x47, 0x31]))
        for shape in [GroomShape(curl: 0.4), GroomShape(frizz: 1), GroomShape(curl: 0.1, frizz: 0.2, braid: 0.9)] {
            let shaped = try plain.configured(children: 6, clump: 0.2, materialSlot: 0, shape: shape), back = try GroomResource(encoded: shaped.encoded())
            XCTAssertEqual(back.shape, shape)
            XCTAssertEqual(back, shaped)
            XCTAssertNotEqual(back, plain)
            XCTAssertEqual(try back.configured(children: 6, clump: 0.2, materialSlot: 0, shape: .plain).encoded(), old, "taking the shape away gives the old hair")
            XCTAssertThrowsError(try GroomResource(encoded: shaped.encoded().dropLast()))
        }
        XCTAssertThrowsError(try plain.configured(children: 6, clump: 0.2, materialSlot: 0, shape: GroomShape(curl: 2)))
        XCTAssertThrowsError(try plain.configured(children: 6, clump: 0.2, materialSlot: 0, shape: GroomShape(frizz: .nan)))
    }

    func testCurlsWindFrizzStraysAndRootsStay() throws {
        let (plain, mesh) = try fur(.plain), straight = try plain.deformed(on: mesh)
        func long(_ points: [SIMD3<Double>]) -> Double { zip(points, points.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) } }
        for shape in [GroomShape(curl: 0.6), GroomShape(frizz: 0.8), GroomShape(braid: 0.6)] {
            let groom = try plain.configured(children: 6, clump: 0.2, materialSlot: 0, shape: shape), strands = try groom.deformed(on: mesh)
            XCTAssertEqual(strands.count, straight.count)
            XCTAssertEqual(strands.reduce(0) { $0 + $1.points.count - 1 }, groom.segmentCount)
            for (a, b) in zip(strands, straight) {
                XCTAssertEqual(a.points[0], b.points[0])
                XCTAssertTrue(a.points.allSatisfy { $0.isFinite })
                XCTAssertGreaterThan(long(a.points), long(b.points), "\(shape)")
                XCTAssertLessThan(simd_distance(a.points.last!, b.points.last!), 0.45, "the hair keeps its place")
            }
            let all = { (strands: [GroomStrand]) in strands.reduce(0) { $0 + long($1.points) } }
            XCTAssertGreaterThan(all(strands), all(straight) * 1.015, "\(shape) shows")
            XCTAssertEqual(try groom.deformed(on: mesh), strands, "always the same")
            XCTAssertEqual(try groom.deformed(on: mesh, includeChildren: false).map(\.points), try plain.deformed(on: mesh, includeChildren: false).map(\.points), "guides stay as combed")
        }
    }

    func testABraidHasThreeStrandsThatCross() throws {
        let line = (0...8).map { SIMD3<Double>(0, -Double($0) / 8, 0) }, shape = GroomShape(braid: 1)
        var sampler = GroomSampler(state: 1)
        let strands = (0..<3).map { shape.bend(line, around: line, strand: $0, sampler: &sampler) }
        // Each strand is in front at some place, and they do not run into each other.
        var fronts = Set<Int>()
        for i in 6..<strands[0].count {
            let gaps = [(0, 1), (1, 2), (0, 2)].map { simd_distance(strands[$0.0][i], strands[$0.1][i]) }
            XCTAssertGreaterThan(gaps.min()!, 0.01)
            fronts.insert((0..<3).max { strands[$0][i].x < strands[$1][i].x }!)
        }
        XCTAssertEqual(fronts, [0, 1, 2])
    }

    func testCombingKeepsTheShape() throws {
        let (groom, mesh) = try fur(GroomShape(curl: 0.5, braid: 0.2)), hit = try XCTUnwrap(mesh.makeSurfaceIndex().get().nearest(to: [0, 1.1, 0]))
        XCTAssertEqual(try groom.planting(on: mesh, hits: [hit], length: 1, radius: 0.01).shape, groom.shape)
        XCTAssertEqual(try groom.addingGuides(on: mesh, count: 5, length: 1, radius: 0.01).shape, groom.shape)
        XCTAssertEqual(try groom.rebound(to: mesh, maxDistance: 1).groom.shape, groom.shape)
    }
}
