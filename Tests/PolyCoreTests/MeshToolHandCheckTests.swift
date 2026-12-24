@testable import PolyCore
import XCTest

/// Keeps the numbers in docs/TRY_MODELING_TOOLS.md true. Each step is the one the page
/// describes, on the cube of a new project, whole or with every face divided in 2.
final class MeshToolHandCheckTests: XCTestCase {
    private func check(_ name: String, _ tool: MeshTool, _ mesh: MeshHandle, _ domain: ComponentDomain, _ ids: [UInt64],
                       _ values: [String: Double] = [:], points: Int, faces: Int, line: UInt = #line) throws {
        let result = try mesh.run(tool, domain, ids, values).result.mesh
        XCTAssertEqual(result.vertices.count, points, "\(name) points", line: line)
        XCTAssertEqual(result.faces.count, faces, "\(name) faces", line: line)
        try assertSound(result, name, line: line)
    }

    func testStepsGiveTheNumbersInTheGuide() throws {
        let cube = MeshHandle.cube(), divided = try cube.subdivideFaces(faceIDs: nil, cuts: 1).get()
        XCTAssertEqual([divided.vertices.count, divided.faces.count], [26, 24])
        let middle = try divided.vertex(at: [0, 1, 0]), corner = try cube.vertex(at: [1, 1, 1])
        let line = try [divided.edge(from: [-1, 1, 0], to: middlePoint), divided.edge(from: middlePoint, to: [1, 1, 0])]
        let top = try XCTUnwrap(cube.faces.first { cube.faceNormal(faceID: $0.id).y > 0.9 }).id
        // The numbers that the on-screen tests type to find these parts.
        XCTAssertEqual([middle, corner, top], [91, 7, 13])
        XCTAssertEqual(line, [165, 169])

        try check("Push/Pull", .pushPull, cube, .face, [top], ["distance": 0.5], points: 8, faces: 6)
        try check("Shear", .shear, cube, .face, cube.faces.map(\.id), ["angle": 45], points: 8, faces: 6)
        try check("Solidify", .solidifyFaces, cube, .face, [top], ["thickness": 0.2], points: 16, faces: 11)
        try check("Bevel Points", .bevelVertices, cube, .vertex, [corner], ["width": 0.5], points: 10, faces: 7)
        try check("Bevel Points, 4 segments", .bevelVertices, cube, .vertex, [corner], ["width": 0.5, "segments": 4], points: 32, faces: 30)
        try check("Rip a point", .rip, divided, .vertex, [middle], ["distance": 0.2], points: 27, faces: 24)
        try check("Rip a line", .rip, divided, .edge, line, ["distance": 0.2], points: 27, faces: 24)
        XCTAssertThrowsError(try MeshTool.rip.run(on: divided, domain: .vertex, ids: [middle], values: MeshToolValues(["distance": 1.34]))) {
            XCTAssertEqual($0.localizedDescription, "The surface would fold over itself. Bring Distance closer to 0.")
        }
        try check("Rip and fill", .rip, divided, .vertex, [middle], ["distance": 0.2, "fill": 1], points: 27, faces: 26)
        try check("Offset Loops", .offsetEdgeLoops, divided, .edge, line, ["width": 0.2], points: 32, faces: 28)
        try check("Collapse", .collapse, cube, .face, [top], points: 5, faces: 5)
        try check("Flat Areas", .dissolveFlat, divided, .face, [], points: 8, faces: 6)
        try check("Coarser", .reduceSubdivision, divided, .face, [], points: 8, faces: 6)
        let triangles = try cube.commitTriangulate().get().mesh
        XCTAssertEqual(triangles.faces.count, 12)
        try check("Tris to Quads", .trianglesToQuads, triangles, .face, [], points: 8, faces: 6)
    }

    private let middlePoint: SIMD3<Double> = [0, 1, 0]
}
