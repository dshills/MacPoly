import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

final class OverlappingSurfacesTests: XCTestCase {
    /// A square in a plane of constant height, cut into `cuts` by `cuts` cells of two triangles.
    private func square(_ center: SIMD3<Float>, _ size: Float, cuts: Int = 1) -> OverlappingSurfaces.Part {
        var vertices: [PTVertex] = [], indices: [UInt32] = []
        for z in 0...cuts { for x in 0...cuts {
            let p = center + SIMD3(Float(x) / Float(cuts) - 0.5, 0, Float(z) / Float(cuts) - 0.5) * size
            vertices.append(PTVertex(positionAndU: SIMD4(p, 0), normalAndV: [0, 1, 0, 0]))
        } }
        for z in 0..<cuts { for x in 0..<cuts {
            let a = UInt32(z * (cuts + 1) + x), b = a + 1, c = a + UInt32(cuts) + 1, d = c + 1
            indices += [a, c, b, b, c, d]
        } }
        return .init(vertices: vertices, indices: indices[...], placements: [matrix_identity_float4x4])
    }

    private func count(_ marks: [UInt32]) -> Int { marks.reduce(0) { $0 + $1.nonzeroBitCount } }

    func testMarksOnlyWhatOverlaps() {
        // A small tile on a large floor, a neighbour that shares an edge, and one just above.
        let floor = square([0, 0, 0], 4, cuts: 40), tile = square([0.52, 0, 0.52], 0.1), beside = square([4, 0, 0], 4), above = square([0, 0.01, 0], 1)
        let marks = OverlappingSurfaces.marks([floor, tile, beside, above])
        XCTAssertEqual(count(marks[1]), 2)
        XCTAssertGreaterThan(count(marks[0]), 0)
        XCTAssertLessThan(count(marks[0]), 20)
        XCTAssertTrue(marks[2].isEmpty)
        XCTAssertTrue(marks[3].isEmpty)
        XCTAssertTrue(OverlappingSurfaces.marks([floor]).allSatisfy(\.isEmpty))
        XCTAssertTrue(OverlappingSurfaces.marks([]).isEmpty)
    }

    func testFindsOverlapsBetweenPlacementsAndOnTiltedPlanes() {
        let turn = simd_float4x4(simd_quatf(angle: 0.7, axis: simd_normalize([1, 2, 3])))
        var move = matrix_identity_float4x4
        move.columns.3 = [0.5, 0, 0, 1]
        let one = square([0, 3, 0], 1), copies = OverlappingSurfaces.Part(vertices: one.vertices, indices: one.indices, placements: [turn, turn * move])
        XCTAssertEqual(count(OverlappingSurfaces.marks([copies])[0]), 2)
        move.columns.3 = [1, 0, 0, 1]
        let apart = OverlappingSurfaces.Part(vertices: one.vertices, indices: one.indices, placements: [turn, turn * move])
        XCTAssertTrue(OverlappingSurfaces.marks([apart])[0].isEmpty)
    }

    /// Without the rule, each new structure may show either surface.
    func testFirstSurfaceInTheSceneWinsInEveryBuild() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        var doc = DocumentSnapshot.makeDefault()
        func add(_ name: String, _ mesh: MeshHandle, _ color: SIMD3<Double>) throws {
            let material = MaterialResource(name: name, baseColorFactor: SIMD4(color, 1))
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 1.4, 0]),
                                     kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
            doc = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: material), .addObject(object: object, mesh: mesh)], label: name),
                                            to: doc, selection: SelectionState()).get().snapshot
        }
        try add("Red", .cube(size: [1, 1, 1]), [0.9, 0.02, 0.02])
        try add("Green", MeshHandle.cube(size: [1, 1, 1]).applySubdivide(levels: 2, preserveBoundaries: true, pinBoundaryCorners: true).get().mesh, [0.02, 0.9, 0.02])
        let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, aspectRatio: 1)
        let settings = PathTracerSettings(samplesPerPixel: 2, maxBounces: 2, enableDenoiser: false, enableAOVExport: true)
        var first: PathTraceTile?
        for _ in 0..<6 {
            let tracer = try MetalPathTracer(device: device)
            _ = try tracer.renderTiles(packet: packet, settings: settings, plan: PathTraceTilePlan(width: 96, height: 96, transparentBackground: true)) { tile in
                if let first {
                    XCTAssertEqual(tile.beauty, first.beauty)
                    XCTAssertEqual(tile.albedo, first.albedo)
                }
                first = first ?? tile
            }
        }
    }
}
