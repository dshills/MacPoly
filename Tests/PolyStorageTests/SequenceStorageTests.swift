import PolyCore
import PolyStorage
import XCTest

final class SequenceStorageTests: XCTestCase {
    func testDocumentAndCheckpointPreserveRateMarkersAndTransforms() async throws {
        let initial = DocumentSnapshot.makeDefault()
        var strip = SequenceStrip("Title",source:.title("Production",color:.one,size:14),start:0,duration:64)
        strip.translation = SIMD2(12,15)
        strip.curves["x"] = [.init(0,12),.init(54,-7.5)]
        let edit = SequenceTimeline(width:64,height:64,rate:try RationalRate(24000,1001),
            root:.init(name:"Final",duration:72,strips:[strip],markers:[.init(10,"Pan")]))
        let transaction = try DocumentReducer.apply(command:.setSequenceTimeline(edit),to:initial,
            selection:initial.defaultInitialSelection).get()
        XCTAssertNil(transaction.inversePatch.previousSnapshot.sequenceTimeline)
        let doc = transaction.snapshot
        XCTAssertNotEqual(initial.semanticHash(),doc.semanticHash())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let file = folder.appendingPathComponent("Edit.macpoly")
        _ = try PackageWriter().write(snapshot:doc,to:file)
        let reopened = try PackageReader().read(at:file).snapshot
        XCTAssertFalse(reopened.isReadOnly)
        XCTAssertEqual(reopened.sequenceTimeline,edit)
        XCTAssertEqual(reopened.semanticHash(),doc.semanticHash())
        let manager = RecoveryManager(baseDirectory:folder.appendingPathComponent("Recovery"))
        _ = try await manager.writeCheckpoint(for:doc,isUntitled:true)
        let choices = try await manager.discoverRecoverableDocuments()
        let recovery = try await manager.openRecoveredCopy(from:XCTUnwrap(choices.first)).snapshot
        XCTAssertEqual(recovery.sequenceTimeline,edit)
    }
}
