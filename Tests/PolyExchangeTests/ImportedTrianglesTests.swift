import PolyCore
import PolyGeometry
@testable import PolyExchange
import XCTest

/// A triangle mesh from a file becomes quads without losing what was marked on it.
final class ImportedTrianglesTests: XCTestCase {
    func testTrianglesToQuadsKeepsSeamsSharpEdgesAndMaterials() throws {
        // Five by five points, bent up along the middle, in two materials that meet one column earlier.
        var lines: [String] = []
        for y in 0...4 { for x in 0...4 { lines.append("v \(min(x, 2)) \(y) \(max(0, x - 2))") } }
        for y in 0...4 { for x in 0...4 { lines.append("vt \(Double(x) / 4) \(Double(y) / 4)") } }
        for (name, columns) in [("Brick", 0..<1), ("Plaster", 1..<4)] {
            lines.append("usemtl \(name)")
            for y in 0..<4 { for x in columns {
                let a = y * 5 + x + 1, b = a + 1, c = a + 6, d = a + 5
                lines += ["f \(a)/\(a) \(b)/\(b) \(c)/\(c)", "f \(a)/\(a) \(c)/\(c) \(d)/\(d)"]
            } }
        }
        let scene = try OBJExchange.importOBJ(data: Data(lines.joined(separator: "\n").utf8), name: "Wall").snapshot
        var mesh = try XCTUnwrap(scene.meshes.values.first)
        XCTAssertEqual(mesh.faceCount, 32)
        XCTAssertEqual(Set(mesh.faces.map(\.materialSlot)).count, 2)

        typealias Point = SIMD3<Double>
        func ends(_ m: MeshHandle, _ edge: PGEdgeRecord) throws -> Set<Point> {
            // Whole numbers, so that points of both meshes compare exactly.
            func place(_ id: UInt64) throws -> Point { let p = try XCTUnwrap(m.findVertex(id: id)).position; return Point(p.x.rounded(), p.y.rounded(), p.z.rounded()) }
            return [try place(edge.v0), try place(edge.v1)]
        }
        func edges(_ m: MeshHandle, _ flag: UInt32) throws -> Set<Set<Point>> {
            try Set(m.edges.filter { $0.flags & flag != 0 }.map { try ends(m, $0) })
        }
        let seam = UInt32(PG_EDGE_SEAM.rawValue), sharp = UInt32(PG_EDGE_SHARP.rawValue)
        // A seam runs up beside the bend, a sharp edge along it, and another seam cuts one square across.
        var seams: [UInt64] = [], sharps: [UInt64] = []
        for edge in mesh.edges {
            let pair = Array(try ends(mesh, edge))
            if pair.allSatisfy({ $0.x == 2 && $0.z == 1 }) || Set(pair) == [Point(0, 0, 0), Point(1, 1, 0)] { seams.append(edge.id) }
            if pair.allSatisfy({ $0.x == 2 && $0.z == 0 }) { sharps.append(edge.id) }
        }
        XCTAssertEqual(seams.count, 5)
        XCTAssertEqual(sharps.count, 4)
        mesh = try mesh.setEdgeFlags(edgeIDs: seams, setFlags: seam).get().mesh
        mesh = try mesh.setEdgeFlags(edgeIDs: sharps, setFlags: sharp).get().mesh

        func materials(_ m: MeshHandle) throws -> [UInt32: Double] {
            var area: [UInt32: Double] = [:]
            for face in m.faces { area[face.materialSlot, default: 0] += m.faceArea(faceID: face.id) }
            return area
        }
        func textures(_ m: MeshHandle) throws -> [Point: SIMD2<Float>] {
            let uv = try XCTUnwrap(m.uvCoordinates())
            var found: [Point: SIMD2<Float>] = [:]
            for (corner, value) in zip(m.corners, uv) {
                let p = try XCTUnwrap(m.findVertex(id: corner.vertexID)).position
                found[Point(p.x.rounded(), p.y.rounded(), p.z.rounded())] = value
            }
            return found
        }
        let made = try mesh.mergeFaces(faceIDs: mesh.faces.map(\.id), settings: .init(.trianglesToQuads)).get().mesh
        XCTAssertTrue(made.validate().isValid)
        // Every square is one face, except the one that the seam cuts across.
        XCTAssertEqual(made.faces.filter { $0.cornerCount == 4 }.count, 15)
        XCTAssertEqual(made.faceCount, 17)
        XCTAssertEqual(try edges(made, seam), try edges(mesh, seam))
        XCTAssertEqual(try edges(made, sharp), try edges(mesh, sharp))
        XCTAssertEqual(try materials(made), try materials(mesh))
        XCTAssertEqual(try textures(made), try textures(mesh))
    }
}
