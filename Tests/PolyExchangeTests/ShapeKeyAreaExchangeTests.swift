import XCTest
import PolyCore
import PolyEvaluation
import simd
@testable import PolyExchange

final class ShapeKeyAreaExchangeTests: XCTestCase {
    /// The screen and the files show the key in its area only, soft edge included.
    func testTheSceneAndFilesShowTheKeyInItsAreaOnly() throws {
        let mesh = MeshHandle.uvSphere(radius: 1, segments: 24, rings: 12), id = ObjectID()
        var doc = DocumentSnapshot.makeEmpty(name: "Face")
        doc.meshes[mesh.meshID] = mesh
        let key = ShapeKey(name: "Lift", weight: 1, vertexDeltas: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3(0, 1, 0)) }))
        doc.objects[id] = SceneObject(id: id, name: "Ball", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil], shapeKeys: [key])))
        doc.objectOrder = [id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [id]
        let top = Dictionary(uniqueKeysWithValues: mesh.vertices.filter { $0.position.y > 0.6 }.map { ($0.id, Float(1)) })
        doc = try DocumentReducer.apply(command: try doc.prepareShapeKeys(.limit(key.id, to: .points(top)), on: id).command, to: doc, selection: .init()).get().snapshot
        let data = try XCTUnwrap(doc.objects[id]?.kind.meshData), weights = data.vertexGroups[0].weights

        let evaluator = SceneEvaluator()
        func heights(_ scene: DocumentSnapshot) throws -> [UInt64: Double] {
            let packet = evaluator.evaluate(snapshot: scene, clipID: nil, frame: 0, quality: .full)
            let instance = try XCTUnwrap(packet.instances.first { $0.objectID == id }), shown = try XCTUnwrap(packet.meshes[instance.contentKey]).meshHandle
            return Dictionary(uniqueKeysWithValues: shown.vertices.map { ($0.id, $0.position.y) })
        }
        let shown = try heights(doc)
        for vertex in mesh.vertices { XCTAssertEqual(shown[vertex.id]!, vertex.position.y + Double(weights[vertex.id]), accuracy: 1e-6) }
        // Painting the area again reaches the screen, although the key itself did not change.
        var wider = data.vertexGroups
        wider[0].weights = weights.softer(on: mesh)
        let painted = try heights(DocumentReducer.apply(command: .setVertexGroups(objectID: id, groups: wider), to: doc, selection: .init()).get().snapshot)
        for vertex in mesh.vertices { XCTAssertEqual(painted[vertex.id]!, vertex.position.y + Double(wider[0].weights[vertex.id]), accuracy: 1e-6) }

        for format in ["glb", "fbx", "blend"] {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(format)"), chosen = SelectionState(selectedObjectIDs: [id])
            defer { try? FileManager.default.removeItem(at: file) }
            let back: DocumentSnapshot
            if let kind = ExchangeFormat(rawValue: format) {
                let report = ExchangeRegistry.preflight(kind, snapshot: doc, selection: chosen)
                XCTAssertEqual(report.errors.map(\.message), [], format)
                try ExchangeRegistry.write(kind, snapshot: doc, to: file, selection: chosen, approved: report.requiredLossCodes, overwrite: true)
                back = try ExchangeRegistry.read(kind, from: file).snapshot
            } else {
                _ = try BlendSave.write(snapshot: doc, to: file, acceptLosses: true)
                back = try BlendProject(from: file).convert(acceptLosses: true)
            }
            let object = try XCTUnwrap(back.objects.values.first { $0.kind.meshData?.shapeKeys.isEmpty == false }, format), read = try XCTUnwrap(object.kind.meshData)
            let points = try XCTUnwrap(back.meshes[read.meshID]).vertices, world = back.worldMatrix(objectID: object.id), key = read.shapeKeys[0]
            XCTAssertNil(key.area, format)
            // Files split points at seams, so each point is compared with the one that was at its place.
            var soft = 0, still = 0
            for point in points {
                let place = SIMD3<Double>(pgVec3d: point.position), at = world.transformPoint(place)
                let lift = world.transformPoint(place + (key.vertexDeltas[point.id] ?? .zero)) - at
                let source = try XCTUnwrap(mesh.vertices.min { simd_distance_squared(SIMD3(pgVec3d: $0.position), at) < simd_distance_squared(SIMD3(pgVec3d: $1.position), at) })
                XCTAssertLessThan(simd_distance(SIMD3(pgVec3d: source.position), at), 1e-3, "\(format) keeps the base shape")
                let weight = Double(weights[source.id])
                XCTAssertLessThan(simd_distance(lift, [0, weight, 0]), 1e-3, "\(format) at \(at)")
                if weight == 0 { still += 1 } else if weight < 0.99 { soft += 1 }
            }
            XCTAssertGreaterThan(soft, 0, "\(format) has a soft edge")
            XCTAssertGreaterThan(still, 0, "\(format) leaves the rest alone")
        }
    }
}
