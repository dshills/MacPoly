import PolyCore
import XCTest

final class NestedTransactionTests: XCTestCase {
    func testNestedEditsPreserveOrderSingleUndoAndRollback() throws {
        let doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.objectOrder.first)
        let initial = doc.semanticHash()
        var nested = DocumentCommand.renameObject(objectID: id, newName: "Middle")
        for _ in 0..<128 {
            nested = .batch(commands: [nested], label: "Child")
        }
        let history = TransactionHistory(initialSnapshot: doc)
        let rename = DocumentCommand.renameObject(objectID: id, newName: "Last")
        let bad = DocumentCommand.renameObject(objectID: ObjectID(), newName: "Invalid")
        XCTAssertFalse(history.commit(command: .batch(commands: [nested,bad], label: "Rejected")).isCommitted)
        XCTAssertEqual(history.undoCount, 0)
        XCTAssertEqual(history.currentSnapshot.semanticHash(), initial)
        XCTAssertTrue(history.commit(command: .batch(commands: [nested,rename], label: "Outer")).isCommitted)
        XCTAssertEqual(history.currentSnapshot.objects[id]?.name, "Last")
        XCTAssertEqual(history.currentSnapshot.revision, doc.revision + 1)
        XCTAssertEqual(history.undoCount, 1)
        try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), initial)
    }
}
