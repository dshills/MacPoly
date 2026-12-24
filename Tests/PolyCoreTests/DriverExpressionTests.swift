import XCTest
import PolyCore

final class DriverExpressionTests: XCTestCase {
    func testGrammarLimitsAndInvalidArithmetic() throws {
        let expression = try DriverExpression("clamp(-2 + 3 * (a - 1e-1), 0, 1) + cos(pi) / 2")
        XCTAssertEqual(expression.variables, ["a"])
        XCTAssertEqual(try expression.evaluate(["a": 1]), 0.2, accuracy: 1e-12)
        for source in ["", "a.x", "eval(1)", "min(1)", "1 2", "1e309", "1+)", "1e+", "abs(0,1)",
                       String(repeating: "+", count: 25) + "1", String(repeating: "1+", count: 160) + "1"] {
            XCTAssertThrowsError(try DriverExpression(source), source)
        }
        for source in ["sqrt(-1)", "1 / (3 - 3)", "1e300 * 1e300", "clamp(1,2,0)", "unknown"] {
            XCTAssertThrowsError(try DriverExpression(source).evaluate([:]), source)
        }
    }

    func testDriverEditsAndBlockedPathDeletionAreAtomic() throws {
        let doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let path = AnimatedPath(id.rawValue, .locationZ)
        let driver = PropertyDriver(target: path, expression: "sin(time)")
        // An object's own driver goes with it. One on the camera that reads the object still holds it.
        let camera = try XCTUnwrap(doc.objects.values.first { $0.kind.cameraData != nil }).id
        let reader = PropertyDriver(target: .init(camera.rawValue, .locationX), expression: "z", variables: ["z": path])
        let history = TransactionHistory(initialSnapshot: doc)
        XCTAssertTrue(history.commit(command: .setPropertyAnimation(.init(drivers: [driver, reader]))).isCommitted)
        let edited = history.currentSnapshot.semanticHash()
        XCTAssertNotEqual(edited, doc.semanticHash())
        XCTAssertFalse(history.commit(command: .deleteObjects(objectIDs: [id], keepChildren: false)).isCommitted)
        XCTAssertEqual(history.currentSnapshot.semanticHash(), edited)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), doc.semanticHash())
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), edited)

        // With only its own driver the object can go, and comes back with it.
        let own = TransactionHistory(initialSnapshot: doc)
        XCTAssertTrue(own.commit(command: .setPropertyAnimation(.init(drivers: [driver]))).isCommitted)
        let driven = own.currentSnapshot.semanticHash()
        XCTAssertTrue(own.commit(command: .deleteObjects(objectIDs: [id], keepChildren: false)).isCommitted)
        XCTAssertNil(own.currentSnapshot.objects[id])
        XCTAssertNil(own.currentSnapshot.propertyAnimation)
        _ = try own.undo().get()
        XCTAssertEqual(own.currentSnapshot.semanticHash(), driven)
    }
}
