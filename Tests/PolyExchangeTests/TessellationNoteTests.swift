import PolyCore
import PolyExchange
import XCTest

final class TessellationNoteTests: XCTestCase {
    func testEditableGeometryAdvisoryFollowsSelectionAndConversion() throws {
        let empty = DocumentSnapshot.makeEmpty()
        let history = TransactionHistory(initialSnapshot: empty)
        let loft = LoftSource(sections: [CurveSource.circle(), CurveSource.circle().translated(by: SIMD3(0,0,1))],
                              intervals: 32, capEnds: true)
        let shell = SceneObject(name: "Cabinet", collectionID: empty.rootCollectionID,
                                kind: .mesh(.init(meshID: MeshID())))
        let rail = SceneObject(name: "Bail", collectionID: empty.rootCollectionID,
                               kind: .mesh(.init(meshID: MeshID())))
        XCTAssertTrue(history.commit(command: .addGeometry(object: shell, source: .loft(loft))).isCommitted)
        XCTAssertTrue(history.commit(command: .addGeometry(object: rail, source: .curve(.circle()))).isCommitted)
        func reports(_ ids: Set<ObjectID>?) -> [ExchangeConversionReport] {
            let snapshot = history.committedSnapshot
            return [
                preflightGLBExport(snapshot: snapshot, options: .init(selectedObjectIDs: ids)),
                USDExporter.preflightUSDExport(snapshot: snapshot, options: .init(selectedObjectIDs: ids)),
                preflightOBJExport(snapshot: snapshot, options: .init(selectedObjectIDs: ids))
            ]
        }
        let all = reports(nil)
        for report in all {
            XCTAssertFalse(report.isBlocked)
            let notes = report.informationalNotes.filter { $0.contains("tessellated") }
            XCTAssertEqual(notes.count, 2)
            XCTAssertTrue(notes.contains { $0.contains("Loft") && $0.contains("Cabinet") })
            XCTAssertTrue(notes.contains { $0.contains("Curve") && $0.contains("Bail") })
        }
        for report in reports([shell.id]) {
            let notes = report.informationalNotes.filter { $0.contains("tessellated") }
            XCTAssertEqual(notes.count, 1)
            XCTAssertTrue(notes.contains { $0.contains("Cabinet") && !$0.contains("Bail") })
        }
        XCTAssertTrue(history.commit(command: .convertGeometry(objectID: shell.id, duplicate: false)).isCommitted)
        for report in reports([shell.id]) {
            XCTAssertFalse(report.informationalNotes.contains { $0.contains("tessellated") })
        }
        for (before, after) in zip(all, reports(nil)) {
            XCTAssertEqual(before.requiredLossCodes, after.requiredLossCodes)
        }
    }
}
