import XCTest
import PolyCore
@testable import PolyEvaluation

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
        let groom = try GroomResource.bind(to: mesh, count: 18_000, length: 0.15, radius: 0.003)
        XCTAssertEqual(groom.segmentCount, 72_000)
        let history = TransactionHistory(initialSnapshot: doc), evaluator = SceneEvaluator()
        XCTAssertTrue(history.commit(command: .setGroom(objectID: id, groom: groom)).isCommitted)
        func triangles(_ quality: EvaluationQuality) throws -> Int {
            let packet = evaluator.evaluate(snapshot: history.currentSnapshot, quality: quality)
            return try XCTUnwrap(packet.meshes[XCTUnwrap(packet.instanceBatches.first).prototype.contentKey]?.triangleCount)
        }
        let live = try triangles(.viewport)
        XCTAssertLessThanOrEqual(live, LiveHair.pieces * 6)
        XCTAssertGreaterThanOrEqual(live, 18_000 * 6, "no hair is left out while leaving out bends is enough")
        XCTAssertEqual(try triangles(.full), 72_000 * 6)
        XCTAssertEqual(try triangles(.viewport), live, "each keeps its own copy")
    }

    func testSmallBendsGoFirstAndHairsLast() {
        func strands(_ count: Int, bend: Double) -> [GroomStrand] {
            (0..<count).map { k in GroomStrand(guideID: UInt64(k), childIndex: 0, points: (0...8).map { [Double(k), Double($0) * 0.1, $0 % 2 == 0 ? 0 : bend] }, radius: 0.001) }
        }
        let straight = strands(100, bend: 0.0005), wavy = strands(100, bend: 0.05)
        let less = LiveHair.thinned(straight, to: 400)
        XCTAssertEqual(less.count, 100)
        XCTAssertEqual(LiveHair.count(less), 100)
        XCTAssertEqual(less[7].radius, 0.001)
        XCTAssertEqual(less[7].points.last, straight[7].points.last)
        let fewer = LiveHair.thinned(wavy, to: 400)
        XCTAssertEqual(fewer.count, 50)
        XCTAssertEqual(fewer.first?.points.count, 9, "bends that show stay")
        XCTAssertGreaterThan(fewer[0].radius, 0.001)
        XCTAssertEqual(LiveHair.thinned(wavy, to: 800), wavy)
    }
}
