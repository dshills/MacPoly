import Foundation
import XCTest
@testable import PolyCore

final class AutomationRegistryTests: XCTestCase {
    typealias Action = [String:Any]

    private func request(_ actions: [Action], version: Int = 1) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["version":version, "commands":actions, "label":"Build panel"])
    }

    func testSharedPlanIsDeterministicUndoableAndReadOnlyUntilCommitted() throws {
        let original = DocumentSnapshot.makeEmpty()
        let id = ObjectID(), mesh = MeshID()
        let payload = try request([
            ["op":"object.add","id":id.uuidString,"meshID":mesh.uuidString,"name":"Rough","primitive":"cube"],
            ["op":"object.transform","id":id.uuidString,"translation":[1,2,3]],
            ["op":"property.set","id":id.uuidString,"property":"scale.z","value":0.2],
            ["op":"object.rename","id":id.uuidString,"name":"Pane"],
            ["op":"selection.set","ids":[id.uuidString]],
            ["op":"property.get","id":id.uuidString,"property":"translation.y"],
            ["op":"objects.list"]
        ])
        var results = Set<String>()
        for _ in 0..<3 {
            let history = TransactionHistory(initialSnapshot: original)
            let plan = try AutomationRegistry.prepare(payload, snapshot: original)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? Action)
            let entries = try XCTUnwrap(json["results"] as? [Action])
            XCTAssertEqual(entries[5]["value"] as? Double, 2)
            XCTAssertEqual(json["undoSteps"] as? Int, 1)
            XCTAssertTrue(history.currentSnapshot.objects.isEmpty)
            XCTAssertTrue(history.commit(command: try XCTUnwrap(plan.command)).isCommitted)
            XCTAssertEqual(history.currentSnapshot.objects[id]?.transform.scale.z, 0.2)
            XCTAssertEqual(history.currentSnapshot.objects[id]?.name, "Pane")
            XCTAssertEqual(history.effectiveSelection.activeObjectID, id)
            XCTAssertEqual(history.undoCount, 1)
            XCTAssertEqual(history.undoLabel, "Build panel")
            let hash = history.currentSnapshot.semanticHash()
            results.insert(hash)
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), original.semanticHash())
            XCTAssertTrue(history.effectiveSelection.selectedObjectIDs.isEmpty)
            _ = try history.redo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), hash)
            XCTAssertEqual(history.effectiveSelection.activeObjectID, id)
        }
        XCTAssertEqual(results.count, 1)
    }

    func testBulkTriangleAndPositionReplacement() throws {
        let doc = DocumentSnapshot.makeEmpty()
        let id = ObjectID(), mid = MeshID()
        func blob<T>(_ values: [T]) -> String { values.withUnsafeBytes { Data($0).base64EncodedString() } }
        let points = [Double](arrayLiteral: 0,0,0, 1,0,0, 0,1,0)
        let faces: [UInt32] = [3], indices: [UInt32] = [0,1,2]
        let mesh: Action = ["op":"mesh.add","id":id.uuidString,"meshID":mid.uuidString,"name":"Imported",
                            "positions":blob(points),"counts":blob(faces),"indices":blob(indices)]
        let adjusted = points.map { $0 * 2 }
        let plan = try AutomationRegistry.prepare(request([mesh,
            ["op":"mesh.positions","id":id.uuidString,"positions":blob(adjusted)],
            ["op":"mesh.read","id":id.uuidString]]), snapshot: doc)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? Action)
        let result = try XCTUnwrap((json["results"] as? [Action])?.last)
        XCTAssertEqual(result["positions"] as? String, blob(adjusted))
        XCTAssertEqual(result["indices"] as? String, blob(indices))
        let history = TransactionHistory(initialSnapshot: doc)
        XCTAssertTrue(history.commit(command: try XCTUnwrap(plan.command)).isCommitted)
        XCTAssertEqual(history.currentSnapshot.meshes[mid]?.bounds.max, SIMD3(2,2,0))
        var invalid = mesh
        invalid["indices"] = blob([UInt32](arrayLiteral:0,1,4))
        XCTAssertThrowsError(try AutomationRegistry.prepare(request([invalid]), snapshot: doc))
        invalid["indices"] = blob(indices)
        invalid["positions"] = blob([Double](arrayLiteral:0,0,.infinity))
        XCTAssertThrowsError(try AutomationRegistry.prepare(request([invalid]), snapshot: doc))
    }

    func testFailedStepAndCancellationLeaveNoPartialEffects() throws {
        let scene = DocumentSnapshot.makeDefault()
        let history = TransactionHistory(initialSnapshot: scene)
        let rename: Action = ["op":"object.rename","id":scene.objectOrder[0].uuidString,"name":"Renamed"]
        for bad in [["op":"file.open","path":"/"],["op":"network.fetch"],
                    ["op":"object.rename","id":"unknown"],["op":"selection.get","extra":"field"]] {
            XCTAssertThrowsError(try AutomationRegistry.prepare(request([rename,bad]), snapshot: scene))
        }
        var calls = 0
        let row = try request([rename,rename])
        XCTAssertThrowsError(try AutomationRegistry.prepare(row, snapshot: scene, cancelled: { calls += 1; return calls > 2 })) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertThrowsError(try AutomationRegistry.prepare(request([rename], version: 99), snapshot: scene))
        XCTAssertThrowsError(try AutomationRegistry.prepare(request(Array(repeating: rename, count: 513)), snapshot: scene))
        XCTAssertEqual(history.undoCount, 0)
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
    }

    func testSelectionAndCapabilityQueriesDoNotDirtyDocument() throws {
        let doc = DocumentSnapshot.makeDefault()
        let plan = try AutomationRegistry.prepare(request([
            ["op":"selection.set","ids":doc.objectOrder.map(\.uuidString)],
            ["op":"selection.get"],["op":"capabilities"]]), snapshot: doc)
        XCTAssertNil(plan.command)
        XCTAssertEqual(plan.selection.selectedObjectIDs, doc.objectOrder)
        XCTAssertTrue(AutomationRegistry.operations.contains("mesh.add"))
    }
}

extension AutomationRegistryTests {
    func testStaleCommandCannotApplyToNewerRevision() throws {
        let original = DocumentSnapshot.makeDefault()
        let history = TransactionHistory(initialSnapshot: original)
        let id = original.objectOrder[0]
        let plan = try AutomationRegistry.prepare(request([["op":"object.rename","id":id.uuidString,"name":"Stale"]]), snapshot: original)
        XCTAssertTrue(history.commit(command: .renameObject(objectID: id, newName: "Current")).isCommitted)
        XCTAssertFalse(history.commit(command: try XCTUnwrap(plan.command)).isCommitted)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.currentSnapshot.objects[id]?.name, "Current")
    }
}
