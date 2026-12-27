import XCTest
@testable import PolyCore
import PolyAutomation

final class AutomationOrganizingTests: XCTestCase {
    private let scene = DocumentSnapshot.makeDefault()
    private var cube: ObjectID { scene.objectOrder.first { scene.objects[$0]?.kind.meshData != nil }! }

    private func run(_ commands: [[String: Any]], on scene: DocumentSnapshot? = nil) throws -> (results: [[String: Any]], history: TransactionHistory) {
        let start = scene ?? self.scene
        let request = try JSONSerialization.data(withJSONObject: ["version": 1, "commands": commands] as [String: Any])
        let plan = try AutomationRegistry.prepare(request, snapshot: start)
        let history = TransactionHistory(initialSnapshot: start)
        if let command = plan.command { XCTAssertTrue(history.commit(command: command).isCommitted) }
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? [String: Any])
        return (try XCTUnwrap(reply["results"] as? [[String: Any]]), history)
    }

    func testCollectionsAreMadeNestedAndFilledInOneUndoStep() throws {
        let house = UUID().uuidString, roof = UUID().uuidString
        let (results, history) = try run([
            ["op": "collection.add", "collectionID": house, "name": "House"],
            ["op": "collection.add", "collectionID": roof, "name": "Top"],
            ["op": "collection.set", "collectionID": roof, "name": "Roof", "parentCollectionID": house, "renderVisible": false, "locked": true],
            ["op": "object.collection", "ids": [cube.uuidString], "collectionID": house],
            ["op": "collections.list"]
        ])
        let after = history.currentSnapshot
        let houseID = try XCTUnwrap(CollectionID(uuidString: house)), roofID = try XCTUnwrap(CollectionID(uuidString: roof))
        XCTAssertEqual(after.objects[cube]?.collectionID, houseID)
        XCTAssertEqual(after.collections[houseID]?.childCollectionIDs, [roofID])
        XCTAssertEqual(after.collections[roofID]?.name, "Roof")
        XCTAssertEqual(after.collections[roofID]?.locked, true)
        XCTAssertEqual(after.collections[roofID]?.renderVisible, false)
        XCTAssertEqual(results.last?["total"] as? Int, scene.collections.count + 2)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
    }

    func testUnlockingComesBeforeRenaming() throws {
        let id = UUID().uuidString
        let locked = try run([["op": "collection.add", "collectionID": id, "name": "Old"],
                              ["op": "collection.set", "collectionID": id, "locked": true]]).history.currentSnapshot
        XCTAssertThrowsError(try run([["op": "collection.set", "collectionID": id, "name": "New"]], on: locked))
        let after = try run([["op": "collection.set", "collectionID": id, "name": "New", "locked": false]], on: locked).history.currentSnapshot
        XCTAssertEqual(after.collections[try XCTUnwrap(CollectionID(uuidString: id))]?.name, "New")
    }

    func testLockedObjectsStayInPlace() throws {
        let lock: [String: Any] = ["op": "object.lock", "ids": [cube.uuidString], "locked": true]
        let move: [String: Any] = ["op": "object.transform", "id": cube.uuidString, "translation": [1, 2, 3]]
        XCTAssertThrowsError(try run([lock, move]))
        var unlock = lock
        unlock["locked"] = false
        XCTAssertEqual(try run([lock, unlock, move]).history.currentSnapshot.objects[cube]?.transform.translation.y, 2)
    }

    func testOnlyUnusedMaterialsAreRemoved() throws {
        let used = UUID().uuidString, copy = UUID().uuidString
        let setup: [[String: Any]] = [["op": "material.add", "materialID": used, "name": "Oak"],
                                      ["op": "material.assign", "id": cube.uuidString, "materialID": used],
                                      ["op": "material.copy", "materialID": used, "newMaterialID": copy, "name": "Dark Oak"]]
        XCTAssertThrowsError(try run(setup + [["op": "material.remove", "materialID": used]]))
        let copied = try run(setup).history.currentSnapshot
        XCTAssertEqual(copied.materials[try XCTUnwrap(MaterialID(uuidString: copy))]?.name, "Dark Oak")
        let (results, history) = try run([["op": "materials.removeUnused"]], on: copied)
        let left = Set(history.currentSnapshot.materials.keys)
        XCTAssertEqual(left, copied.referencedMaterials().intersection(copied.materials.keys))
        XCTAssertTrue((results[0]["materialIDs"] as? [String])?.contains(try XCTUnwrap(MaterialID(uuidString: copy)).uuidString) == true)
        XCTAssertNil(try run([["op": "materials.removeUnused"]], on: history.currentSnapshot).history.undoLabel)
    }

    func testWrongNamesAreRefused() {
        for command in [["op": "collection.set", "collectionID": UUID().uuidString, "name": "A"], ["op": "collection.add", "name": "A"],
                        ["op": "object.lock", "ids": [String](), "locked": true], ["op": "object.collection", "ids": [cube.uuidString], "collectionID": UUID().uuidString],
                        ["op": "material.remove", "materialID": UUID().uuidString]] as [[String: Any]] {
            XCTAssertThrowsError(try run([command]), "\(command)")
        }
    }
}
