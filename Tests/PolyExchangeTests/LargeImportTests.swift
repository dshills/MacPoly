import Foundation
@testable import PolyCore
@testable import PolyExchange
import XCTest

/// Files larger than the whole undo budget. A tiny budget stands in for a huge file.
final class LargeImportTests: XCTestCase {
    private let budget = 64 << 10

    /// A figure that needs many times the budget.
    private func file(_ name: String = "Giant") throws -> ExchangeImportResult {
        var scene = DocumentSnapshot.makeEmpty(name: name)
        let mesh = MeshHandle.uvSphere(radius: 1, segments: 96, rings: 48)
        let object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
        scene = try DocumentReducer.apply(command: .addObject(object: object, mesh: mesh, meshName: name), to: scene, selection: .init()).get().snapshot
        XCTAssertGreaterThan(mesh.estimatedMemoryBytes, budget * 4)
        let folder = FileManager.default.temporaryDirectory.appending(path: "large-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "\(name).glb")
        try GLBExporter.exportGLB(snapshot: scene, to: url, options: GLBExportOptions(approvedLosses: Set(ExchangeLossCode.allCases)))
        return try SceneImportSettings().read(url)
    }

    func testAnImportLargerThanTheBudgetCanBeUndone() throws {
        for scene in [DocumentSnapshot.makeEmpty(), .makeDefault()] {
            let history = TransactionHistory(initialSnapshot: scene, budgetBytes: budget)
            if let first = scene.objectOrder.first {
                XCTAssertTrue(history.commit(command: .renameObject(objectID: first, newName: "Earlier")).isCommitted)
            }
            let before = history.committedSnapshot, steps = history.undoCount
            let result = history.commit(command: try file().appendCommand(to: before))
            guard result.isCommitted else { return XCTFail("\(result)") }
            XCTAssertEqual(history.undoCount, steps + 1, "Earlier steps stay")
            let giant = try XCTUnwrap(history.committedSnapshot.objects.values.first { before.objects[$0.id] == nil && $0.kind.meshData != nil })
            // More work on it, then all the way back and forth.
            XCTAssertTrue(history.commit(command: .renameObject(objectID: giant.id, newName: "Renamed")).isCommitted)
            let after = history.committedSnapshot
            for _ in 0..<(steps + 2) { _ = try history.undo().get() }
            XCTAssertEqual(history.committedSnapshot.semanticHash(), scene.semanticHash())
            for _ in 0..<(steps + 2) { _ = try history.redo().get() }
            XCTAssertEqual(history.committedSnapshot.semanticHash(), after.semanticHash())
        }
    }

    /// What later leaves the scene has to be kept for undo, so that step does count it.
    func testDeletingWhatWasImportedStillAsks() throws {
        let history = TransactionHistory(initialSnapshot: .makeEmpty(), budgetBytes: budget)
        XCTAssertTrue(history.commit(command: try file().appendCommand(to: history.committedSnapshot)).isCommitted)
        let scene = history.committedSnapshot, mesh = try XCTUnwrap(scene.meshes.first)
        var emptied = scene
        emptied.meshes = [:]
        XCTAssertGreaterThan(DocumentReducer.estimateReplacedBytes(from: scene, to: emptied), budget)
        XCTAssertGreaterThanOrEqual(DocumentReducer.estimateReplacedBytes(from: scene, to: emptied), mesh.value.estimatedMemoryBytes)
        XCTAssertLessThan(DocumentReducer.estimateReplacedBytes(from: emptied, to: scene), 4096)
    }

    func testTheWarningSaysTheSizePlainly() {
        XCTAssertEqual(OversizedEditWarning.size(626 << 20), "626 MB")
        XCTAssertEqual(OversizedEditWarning.size(2048), "2 KB")
        let warning = OversizedEditWarning(label: "Import Giant", estimatedBytes: 626 << 20, budgetBytes: 512 << 20)
        XCTAssertTrue(warning.message.contains("626 MB") && warning.message.contains("512 MB"), warning.message)
        XCTAssertTrue(warning.message.contains("Cancel"))
    }
}
