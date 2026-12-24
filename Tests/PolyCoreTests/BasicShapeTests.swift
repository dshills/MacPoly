@testable import PolyCore
import simd
import XCTest

final class BasicShapeTests: XCTestCase {
    private let odd: [PrimitiveKind] = [
        .cube(size: [1, 2.5, 0.3]), .plane(width: 3, depth: 1, segX: 4, segZ: 7), .circle(radius: 0.7, segments: 9), .circle(segments: 6, fan: true),
        .uvSphere(radius: 0.4, segments: 5, rings: 2), .uvSphere(segments: 4, rings: 9), .geoSphere(radius: 2, divisions: 1), .geoSphere(divisions: 7),
        .cylinder(radius: 0.2, height: 3, segments: 3), .cylinder(capEnds: false), .cone(), .cone(capEnds: false), .cone(radiusBottom: 0, radiusTop: 1),
        .cone(radiusBottom: 1, radiusTop: 0.4, height: 1, segments: 12), .torus(), .torus(majorRadius: 2, minorRadius: 0.5, majorSegments: 5, minorSegments: 3)
    ]

    func testShapesAreValidAndFaceOutward() throws {
        for kind in odd {
            let mesh = try kind.makeMesh(id: MeshID())
            XCTAssertTrue(mesh.validate().isValid, "\(kind)")
            for corner in mesh.corners { XCTAssertTrue(corner.uv.x.isFinite && corner.uv.y.isFinite, "\(kind)") }
        }
        let ball = try PrimitiveKind.geoSphere(radius: 2, divisions: 12).makeMesh(id: MeshID())
        XCTAssertEqual(ball.faceCount, 2880)
        XCTAssertEqual(ball.vertexCount, 1442) // closed: V - E + F = 2
        XCTAssertEqual(ball.surfaceVolume, 4.0 / 3 * .pi * 8, accuracy: 0.4)
        for vertex in ball.vertices { XCTAssertEqual(simd_length(SIMD3(pgVec3d: vertex.position)), 2, accuracy: 1e-9) }
        // No face runs across the whole map.
        for face in ball.faces {
            let u = ball.corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].map(\.uv.x)
            XCTAssertLessThan(u.max()! - u.min()!, 0.5)
        }
        for kind in [PrimitiveKind.circle(), .circle(fan: true)] {
            let disc = try kind.makeMesh(id: MeshID())
            XCTAssertTrue(disc.faces.allSatisfy { disc.faceNormal(faceID: $0.id).y > 0.99 })
        }
    }

    func testAShapeKeepsItsSettingsUntilItIsEdited() throws {
        for kind in odd { XCTAssertEqual(PrimitiveKind.recognize(try kind.makeMesh(id: MeshID())), kind) }
        for shape in PrimitiveKind.basicShapes {
            XCTAssertEqual(shape.kind.shapeName, shape.name)
            let mesh = try shape.kind.makeMesh(id: MeshID())
            // Any change of the surface counts, here a longer edge.
            let moved = try mesh.setting(.init(length: mesh.edgeSummary([mesh.edges[0].id], world: matrix_identity_double4x4)!.lengths.lowerBound * 1.02), edgeIDs: [mesh.edges[0].id], world: matrix_identity_double4x4)
            XCTAssertNil(PrimitiveKind.recognize(moved), shape.name)
            let creased = try mesh.settingCreases(edgeIDs: [mesh.edges[0].id], weights: [0.5])
            XCTAssertNil(PrimitiveKind.recognize(creased), shape.name)
        }
    }

    func testShadingAndMaterialSlotSurviveAChange() throws {
        let start = try PrimitiveKind.cylinder(segments: 8).makeMesh(id: MeshID())
        let flat = try start.setFaceAttributes(faceIDs: start.faces.map(\.id), smooth: false, materialSlot: 1).get().mesh
        XCTAssertEqual(PrimitiveKind.recognize(flat), .cylinder(segments: 8))
        let next = try PrimitiveKind.cylinder(height: 4, segments: 20).replacement(for: flat)
        XCTAssertEqual(next.meshID, flat.meshID)
        XCTAssertTrue(next.faces.allSatisfy { $0.materialSlot == 1 && $0.flags & 1 == 0 })
        XCTAssertEqual(PrimitiveKind.recognize(next), .cylinder(height: 4, segments: 20))
        // Without a choice of shading, round sides stay smooth and ends flat.
        let plain = try PrimitiveKind.cylinder(segments: 20).replacement(for: start)
        XCTAssertEqual(plain.faces.filter { $0.flags & 1 == 0 }.count, 2)
    }

    func testSplittingAndTriangulatingKeepEveryLayerAndEdgeMark() throws {
        let plain = try PrimitiveKind.plane(segX: 3, segZ: 3).makeMesh(id: MeshID()), inner = plain.edges.filter { edge in
            [edge.v0, edge.v1].allSatisfy { let p = plain.findVertex(id: $0)!.position; return abs(p.x) < 0.9 && abs(p.z) < 0.9 }
        }.map(\.id)
        let uv = (0..<plain.cornerCount).map { SIMD2(Float($0), 1) }, colors = (0..<plain.cornerCount).map { SIMD4(Float($0) / 100, 0, 0, 1) }
        let mesh = try plain.settingCreases(edgeIDs: inner, weights: Array(repeating: 0.4, count: inner.count))
            .addingUVLayer(name: "Second", coordinates: uv).addingColorLayer(name: "Paint", colors: colors)
        for made in [try mesh.splitEdges(edgeIDs: inner).get().mesh, try mesh.commitTriangulate().get().mesh] {
            XCTAssertTrue(made.validate().isValid)
            XCTAssertEqual(made.uvLayers.count, 2)
            XCTAssertEqual(made.colorLayers.count, 1)
            XCTAssertGreaterThanOrEqual(made.edges.filter { made.edgeSummary([$0.id], world: matrix_identity_double4x4)!.creases.upperBound > 0.39 }.count, inner.count)
        }
        XCTAssertGreaterThan(try mesh.splitEdges(edgeIDs: inner).get().mesh.vertexCount, mesh.vertexCount)
    }

    func testWrongSettingsAreRefusedWithAReason() {
        let wrong: [(PrimitiveKind, [String: Double])] = [
            (.cube(), ["radius": 1]), (.circle(), ["segments": 2]), (.circle(), ["segments": 4.5]), (.geoSphere(), ["divisions": 0]), (.cube(), ["width": -1]), (.cube(), ["width": .nan])
        ]
        for (kind, changes) in wrong { XCTAssertThrowsError(try kind.setting(changes)) }
        for kind in [PrimitiveKind.torus(majorRadius: 1, minorRadius: 1), .cube(size: [0, 1, 1]), .circle(radius: 0), .geoSphere(divisions: 5000)] {
            XCTAssertThrowsError(try kind.makeMesh(id: MeshID()))
        }
    }
}
