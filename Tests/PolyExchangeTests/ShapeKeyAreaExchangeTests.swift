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
            let read = try XCTUnwrap(back.objects.values.compactMap(\.kind.meshData).first { !$0.shapeKeys.isEmpty }, format)
            let lifts = read.shapeKeys[0].vertexDeltas.values.map { simd_length($0) }
            XCTAssertEqual(lifts.max() ?? 0, 1, accuracy: 1e-4, "\(format)")
            XCTAssertTrue(lifts.contains { $0 > 0.01 && $0 < 0.99 }, "\(format) has a soft edge")
            XCTAssertLessThan(lifts.filter { $0 > 1e-6 }.count, mesh.vertexCount, "\(format) leaves the rest alone")
        }
    }
}
