import Foundation
import PolyCore
import PolyAutomation
import XCTest

final class SessionReportTests: XCTestCase {
    private func authority(count: Int = 1) -> TransactionHistory {
        var scene = DocumentSnapshot.makeEmpty()
        for i in 0..<count {
            let object = SceneObject(name:"Private asset \(i)",collectionID:scene.rootCollectionID,
                                     kind:.empty)
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        return TransactionHistory(initialSnapshot:scene)
    }

    func testPreviewCommitsOnceAndReplaysStableTargetsAsOneUndoStep() throws {
        let history = authority(count:3)
        let ids = history.committedSnapshot.objectOrder
        XCTAssertNil(history.reports)
        let log = history.enableReports()
        try history.beginPreview(label:"PRIVATE_PREVIEW").get()
        for n in 1...5 {
            let t = Transform(translation:[Double(n),0,0])
            _ = try history.updatePreview(command:.transformObjects(transforms:[ids[1]:t,ids[0]:t],label:"SECRET_LABEL")).get()
        }
        XCTAssertTrue(log.entries.isEmpty)
        XCTAssertTrue(history.commitPreview().isCommitted)
        let row = try XCTUnwrap(log.entries.first)
        XCTAssertEqual(log.entries.count,1)
        XCTAssertTrue(row.supportsReplay)
        XCTAssertFalse(row.copyText.contains("SECRET"))
        XCTAssertFalse(row.copyText.contains("PRIVATE"))
        var selection = history.currentSelection
        selection.selectSingleObject(ids[2])
        history.updateSelection(selection)
        let review = try history.reviewReplay(row.id)
        XCTAssertTrue(review.explanation.contains("Repeat local move"))
        let replay = try history.commandForReplay(review)
        XCTAssertTrue(history.commit(command:replay).isCommitted)
        XCTAssertEqual(history.undoCount,2)
        XCTAssertEqual(history.committedSnapshot.objects[ids[0]]?.transform.translation.x,10)
        XCTAssertEqual(history.committedSnapshot.objects[ids[1]]?.transform.translation.x,10)
        XCTAssertEqual(history.committedSnapshot.objects[ids[2]]?.transform.translation.x,0)
        XCTAssertEqual(history.currentSelection.activeObjectID,ids[2])
        XCTAssertThrowsError(try history.reviewReplay(row.id))
        XCTAssertThrowsError(try history.commandForReplay(review))
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.objects[ids[0]]?.transform.translation.x,5)
        XCTAssertEqual(history.committedSnapshot.objects[ids[1]]?.transform.translation.x,5)
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot.objects[ids[0]]?.transform.translation.x,10)
        XCTAssertEqual(log.entries.map(\.kind),[.operation,.operation,.undo,.redo])
        XCTAssertEqual(log.entries.map(\.number),[1,2,3,4])
    }

    func testReviewInvalidatedByOtherOwnerSelectionUndoPreviewAndClear() throws {
        let history = authority()
        let log = history.enableReports()
        XCTAssertTrue(history.commit(command:.setDisplayUnit(.millimeters)).isCommitted)
        let id = try XCTUnwrap(log.entries.first?.id)
        XCTAssertThrowsError(try history.reviewReplay(id))
        _ = try history.undo().get()
        let afterUndo = try history.reviewReplay(id)
        let other = TransactionHistory(initialSnapshot:history.committedSnapshot)
        let otherLog = other.enableReports()
        XCTAssertThrowsError(try other.commandForReplay(afterUndo))
        XCTAssertTrue(otherLog.entries.isEmpty)
        history.updateSelection(SelectionState())
        XCTAssertThrowsError(try history.commandForReplay(afterUndo))
        let beforePreview = try history.reviewReplay(id)
        try history.beginPreview(label:"Transient").get()
        XCTAssertThrowsError(try history.reviewReplay(id))
        history.cancelPreview()
        XCTAssertThrowsError(try history.commandForReplay(beforePreview))
        let beforeUndo = try history.reviewReplay(id)
        _ = try history.redo().get()
        _ = try history.undo().get()
        XCTAssertThrowsError(try history.commandForReplay(beforeUndo))
        let approved = try history.reviewReplay(id)
        let hash = history.committedSnapshot.semanticHash()
        let undoCount = history.undoCount
        log.clear()
        XCTAssertTrue(log.entries.isEmpty)
        XCTAssertEqual(history.undoCount,undoCount)
        XCTAssertEqual(history.committedSnapshot.semanticHash(),hash)
        XCTAssertThrowsError(try history.commandForReplay(approved))
    }

    func testPrimitiveFreshIdentityAndNoPrivatePayloads() throws {
        let history = authority(count:0)
        let log = history.enableReports()
        XCTAssertTrue(history.commit(command:.addPrimitive(name:"PRIVATE_CUBE",kind:.cube(size:[3,4,5]))).isCommitted)
        let row = try XCTUnwrap(log.entries.first)
        XCTAssertEqual(row.title,"Add Cube")
        let review = try history.reviewReplay(row.id)
        XCTAssertFalse(review.explanation.contains("PRIVATE"))
        XCTAssertTrue(history.commit(command:try history.commandForReplay(review)).isCommitted)
        let scene = history.committedSnapshot
        XCTAssertEqual(scene.objects.count,2)
        XCTAssertEqual(scene.meshes.count,2)
        XCTAssertNotEqual(scene.objects[scene.objectOrder[1]]?.name,"PRIVATE_CUBE")
        XCTAssertTrue(history.commit(command:.renameObject(objectID:scene.objectOrder[0],newName:"TOKEN_VALUE")).isCommitted)
        let rename = try XCTUnwrap(log.entries.last)
        XCTAssertFalse(rename.supportsReplay)
        XCTAssertThrowsError(try history.reviewReplay(rename.id))
        XCTAssertTrue(history.commit(command:.batch(commands:[.setDisplayUnit(.centimeters)],label:"SECRET_LABEL")).isCommitted)
        XCTAssertFalse(try XCTUnwrap(log.entries.last).supportsReplay)
        let text = log.entries.map(\.copyText).joined()
        for secret in ["PRIVATE_CUBE","TOKEN_VALUE","SECRET_LABEL"] {
            XCTAssertFalse(text.contains(secret))
        }
        XCTAssertEqual(log.search("cube",filter:.replayable).count,2)
    }

    func testReportsDeduplicateActiveDiagnosticsRedactAndPreserveChronology() throws {
        let history = authority()
        let log = history.enableReports(capacity:4)
        let scene = history.committedSnapshot
        let id = try XCTUnwrap(scene.objectOrder.first)
        func issue() -> DiagnosticItem {
            DiagnosticItem(code:"EVAL_MISSING_IMAGE",severity:.warning,message:"secret=key",
                           targetEntity:id.uuidString,suggestedAction:"/Private/User",rawDetails:"TOKEN")
        }
        let warning = issue()
        log.observeDiagnostics([warning,warning],scene:scene)
        let first = try XCTUnwrap(log.entries.first)
        let fresh = issue()
        log.observeDiagnostics([fresh],scene:scene)
        XCTAssertEqual(log.entries.count,1)
        XCTAssertEqual(first.objectID,id)
        XCTAssertEqual(log.resolveDiagnostic(first.id,in:[fresh])?.id,fresh.id)
        XCTAssertNil(log.resolveDiagnostic(first.id,in:[]))
        log.observeDiagnostics([],scene:scene)
        log.observeDiagnostics([fresh],scene:scene)
        XCTAssertEqual(log.search("missing",filter:.warnings).count,2)
        let privateItem = DiagnosticItem(code:"MOD_TOKEN",severity:.error,message:"secret",
                                         targetEntity:"TOKEN",suggestedAction:"/Private/User")
        log.observeDiagnostics([privateItem],scene:scene)
        XCTAssertEqual(log.search("",filter:.errors).first?.title,"SCENE_DIAGNOSTIC")
        XCTAssertTrue(log.search("TOKEN").isEmpty)
        XCTAssertTrue(log.search("Private").allSatisfy { !$0.copyText.contains("/Private/User") })
        XCTAssertTrue(log.search("secret").isEmpty)
        XCTAssertFalse(history.isDirty)
        XCTAssertFalse(history.commit(command:.renameObject(objectID:ObjectID(),newName:"TOKEN")).isCommitted)
        XCTAssertEqual(log.entries.last?.kind,.error)
        XCTAssertTrue(history.commit(command:.setDisplayUnit(.millimeters)).isCommitted)
        XCTAssertEqual(log.entries.map(\.number),[2,3,4,5])
        XCTAssertNil(log.entry(first.id))
    }

    func testDeletedLockedChangedAndUnsupportedTargetsCannotReplay() throws {
        let history = authority(count:2)
        let log = history.enableReports()
        let ids = history.committedSnapshot.objectOrder
        XCTAssertTrue(history.commit(command:.setVisibility(objectIDs:ids,viewportVisible:false)).isCommitted)
        let id = try XCTUnwrap(log.entries.first?.id)
        XCTAssertThrowsError(try history.reviewReplay(id))
        _ = try history.undo().get()
        let approved = try history.reviewReplay(id)
        XCTAssertTrue(history.commit(command:.setLocked(objectIDs:[ids[0]],locked:true)).isCommitted)
        XCTAssertThrowsError(try history.commandForReplay(approved))
        XCTAssertThrowsError(try history.reviewReplay(id))
        _ = try history.undo().get()
        XCTAssertTrue(history.commit(command:.deleteObjects(objectIDs:[ids[1]],keepChildren:false)).isCommitted)
        XCTAssertThrowsError(try history.reviewReplay(id))
        let deleted = try XCTUnwrap(log.entries.last)
        XCTAssertFalse(deleted.supportsReplay)
        XCTAssertThrowsError(try history.reviewReplay(deleted.id))
        let remaining = try XCTUnwrap(history.committedSnapshot.objects[ids[0]])
        XCTAssertTrue(remaining.viewportVisible)
    }

    func testMaterialReplayRequiresSameSlotAndPaletteEntryExists() throws {
        let history = TransactionHistory(initialSnapshot:.makeEmpty())
        let log = history.enableReports()
        let a = MaterialResource(name:"SECRET_A"), b = MaterialResource(name:"SECRET_B")
        XCTAssertTrue(history.commit(command:.createMaterial(material:a)).isCommitted)
        XCTAssertTrue(history.commit(command:.createMaterial(material:b)).isCommitted)
        XCTAssertTrue(history.commit(command:.addPrimitive(kind:.cube(),materialID:a.id)).isCommitted)
        let id = try XCTUnwrap(history.committedSnapshot.objectOrder.first)
        XCTAssertTrue(history.commit(command:.assignMaterial(objectID:id,slotIndex:0,materialID:b.id)).isCommitted)
        let row = try XCTUnwrap(log.entries.last)
        XCTAssertThrowsError(try history.reviewReplay(row.id))
        _ = try history.undo().get()
        let approved = try history.reviewReplay(row.id)
        XCTAssertTrue(history.commit(command:try history.commandForReplay(approved)).isCommitted)
        XCTAssertEqual(history.committedSnapshot.objects[id]?.kind.meshData?.materialSlots,[b.id])
        XCTAssertTrue(log.search("secret").isEmpty)
        let registry = CommandRegistry.makeStandard()
        XCTAssertTrue(registry.search(query:"Info").contains { $0.id == "view.infoReports" })
    }

    func testUnsupportedOversizeAndReadOnlyDoNotMutate() throws {
        var readOnly = DocumentSnapshot.makeEmpty()
        readOnly.isReadOnly = true
        let history = TransactionHistory(initialSnapshot:readOnly)
        let log = history.enableReports()
        XCTAssertFalse(history.commit(command:.setDisplayUnit(.millimeters)).isCommitted)
        XCTAssertEqual(log.entries.last?.kind,.error)
        XCTAssertThrowsError(try history.reviewReplay(try XCTUnwrap(log.entries.last?.id)))
        let small = TransactionHistory(initialSnapshot:.makeEmpty(),budgetBytes:1)
        let reports = small.enableReports()
        XCTAssertFalse(small.commit(command:.addPrimitive(kind:.cube())).isCommitted)
        XCTAssertEqual(reports.entries.last?.kind,.warning)
        XCTAssertFalse(small.isDirty)
        XCTAssertTrue(small.committedSnapshot.objects.isEmpty)
    }
}
