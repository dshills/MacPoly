import Foundation
import PolyCore
import PolyStorage
import XCTest

final class CompositeGraphStorageTests: XCTestCase {
    func testPackageAndRecoveryRestoreGraphAndLegacyGrade() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let package = folder.appendingPathComponent("Shot.macpoly")
        let canvas = CompositeCanvas(width: 120, height: 72)
        var doc = DocumentSnapshot.makeDefault()
        doc.compositeGraph = .legacy(.studioDefault, canvas: canvas)
        let output = try PackageWriter().write(snapshot: doc, to: package)
        XCTAssertEqual(output.manifest.minimumReaderVersion, "1.9.0")
        XCTAssertTrue(output.manifest.requiredFeatures.contains("composite-graph.v1"))
        let first = try PackageReader().read(at: package).snapshot
        XCTAssertEqual(first.compositeGraph, doc.compositeGraph)
        XCTAssertFalse(first.isReadOnly)
        XCTAssertEqual(first.semanticHash(), doc.semanticHash())
        doc.compositeGraph = .shot(canvas: canvas)
        let mgr = RecoveryManager(baseDirectory: folder.appendingPathComponent("Recovery"))
        _ = try await mgr.writeCheckpoint(for: doc, isUntitled: true)
        let candidates = try await mgr.discoverRecoverableDocuments()
        let restored = try await mgr.openRecoveredCopy(from: XCTUnwrap(candidates.first)).snapshot
        XCTAssertEqual(restored.compositeGraph, doc.compositeGraph)
        doc.compositeGraph?.formatVersion = 100
        XCTAssertThrowsError(try PackageWriter().write(snapshot: doc, to: package))
        XCTAssertEqual(try PackageReader().read(at: package).snapshot.compositeGraph, first.compositeGraph)
    }
}
