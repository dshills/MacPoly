import PolyCore
import PolyStorage
import XCTest

final class SequenceStorageTests: XCTestCase {
    func testFramingRequiresANewReaderAndSurvivesResave() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let asset = SequenceAsset("Wide.png", kind: .still)
        var strip = SequenceStrip("Wide", source: .asset(asset.id), start: 0, duration: 8)
        strip.framing = .fit
        var edit = SequenceTimeline(width: 64, height: 64, rate: try RationalRate(24),
                                    root: .init(name: "Wide", duration: 8, strips: [strip]), assets: [asset])
        edit.formatVersion = 2
        let initial = DocumentSnapshot.makeDefault()
        var doc = try DocumentReducer.apply(command: .setSequenceTimeline(edit), to: initial,
                                             selection: initial.defaultInitialSelection).get().snapshot
        for name in ["First.macpoly", "Saved.macpoly"] {
            let url = folder.appendingPathComponent(name)
            let saved = try PackageWriter().write(snapshot: doc, to: url)
            XCTAssertEqual(saved.manifest.minimumReaderVersion, "1.11.0")
            XCTAssertEqual(saved.manifest.requiredFeatures, ["sequence-timeline.v2"])
            doc = try PackageReader().read(at: url).snapshot
            XCTAssertEqual(doc.sequenceTimeline, edit)
            XCTAssertFalse(doc.isReadOnly)
        }
    }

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
        let saved = try PackageWriter().write(snapshot:doc,to:file)
        XCTAssertEqual(saved.manifest.minimumReaderVersion, "1.10.0")
        XCTAssertEqual(saved.manifest.requiredFeatures, ["sequence-timeline.v1"])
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
