import XCTest
import PolyCore
import PolyEvaluation

final class GroomEvaluationTests: XCTestCase {
    func testLiveGroomRenderingCacheUndoAndDeletedSurfaceDiagnostics() throws {
        let doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let meshID = try XCTUnwrap(doc.objects[id]?.kind.meshData?.meshID)
        let mesh = try XCTUnwrap(doc.meshes[meshID])
        let groom = try GroomResource.bind(to: mesh, count: 128, length: 0.15, radius: 0.003)
        let history = TransactionHistory(initialSnapshot: doc)
        XCTAssertTrue(history.commit(command: .setGroom(objectID: id, groom: groom)).isCommitted)
        let bound = history.currentSnapshot
        let evaluator = SceneEvaluator()
        let first = evaluator.evaluate(snapshot: bound)
        XCTAssertFalse(first.hasBlockingErrors, "\(first.diagnostics)")
        let group = try XCTUnwrap(first.instanceBatches.first)
        XCTAssertEqual(group.prototype.objectID, id)
        XCTAssertEqual(first.meshes[group.prototype.contentKey]?.triangleCount, 128 * 4 * 6)
        let second = evaluator.evaluate(snapshot: bound)
        XCTAssertEqual(second.stats.meshEvaluations, 0)
        let differences = second.differences(from: SceneEvaluator(mode: .reference).evaluate(snapshot: bound))
        XCTAssertTrue(differences.isEmpty, "\(differences)")
        let deleted = try DocumentReducer.apply(command: .deleteObjects(objectIDs: [id], keepChildren: false),
                                                to: bound, selection: .init()).get()
        XCTAssertTrue(deleted.snapshot.grooms.isEmpty)
        XCTAssertTrue(deleted.diagnostics.contains { $0.code == "GROOM_SURFACE_DELETED" })
        var dangling = deleted.snapshot
        dangling.grooms[id] = groom
        let failure = evaluator.evaluate(snapshot: dangling)
        XCTAssertTrue(failure.hasBlockingErrors)
        XCTAssertTrue(failure.diagnostics.contains { $0.code == "GROOM_MISSING_SURFACE" })
        var damaged = bound
        damaged.meshes[meshID] = .plane(id: meshID)
        let lostFace = evaluator.evaluate(snapshot: damaged)
        XCTAssertTrue(lostFace.hasBlockingErrors)
        XCTAssertTrue(lostFace.diagnostics.contains { $0.code == "GROOM_EVALUATION_FAILED" })
        XCTAssertTrue(lostFace.instanceBatches.isEmpty)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), doc.semanticHash())
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), bound.semanticHash())
    }

    func testTheLiveViewShowsFewerHairsAndFinalPicturesShowAll() throws {
        let doc = DocumentSnapshot.makeDefault(), id = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let mesh = try XCTUnwrap(doc.objects[id]?.kind.meshData.flatMap { doc.meshes[$0.meshID] })
        let groom = try GroomResource.bind(to: mesh, count: 15_000, length: 0.15, radius: 0.003)
        XCTAssertEqual(groom.segmentCount, 60_000)
        let history = TransactionHistory(initialSnapshot: doc), evaluator = SceneEvaluator()
        XCTAssertTrue(history.commit(command: .setGroom(objectID: id, groom: groom)).isCommitted)
        func triangles(_ quality: EvaluationQuality) throws -> Int {
            let packet = evaluator.evaluate(snapshot: history.currentSnapshot, quality: quality)
            return try XCTUnwrap(packet.meshes[XCTUnwrap(packet.instanceBatches.first).prototype.contentKey]?.triangleCount)
        }
        XCTAssertEqual(try triangles(.viewport), 48_000 * 6, accuracy: 24)
        XCTAssertEqual(try triangles(.full), 60_000 * 6)
        XCTAssertEqual(try triangles(.viewport), 48_000 * 6, accuracy: 24, "each keeps its own copy")
    }
}
