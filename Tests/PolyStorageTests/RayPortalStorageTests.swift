import Foundation
import PolyCore
@testable import PolyStorage
import XCTest

final class RayPortalStorageTests: XCTestCase {
    func testGateRoundTripUndoAndRejection() throws {
        let initial = DocumentSnapshot.makeDefault()
        let history = TransactionHistory(initialSnapshot: initial)
        var material = try XCTUnwrap(initial.materials.values.first)
        let portal = try RayPortal(tint: [0,0.75,1],scale: [.zero,-2,1],offset: [12,30,40],direction: [-2,0,3])
        material.shaderGraph = RayPortal.graph(tint: portal.tint, scale: portal.scale, offset: portal.offset,
                                              direction: portal.direction)
        XCTAssertTrue(history.commit(command: .updateMaterial(material: material)).isCommitted)
        let saved = history.currentSnapshot
        XCTAssertNotEqual(saved.semanticHash(), initial.semanticHash())
        material.alphaMode = .blend
        XCTAssertFalse(history.commit(command: .updateMaterial(material: material)).isCommitted)
        material.alphaMode = .opaque
        material.shaderGraph?.program?.baked = true
        XCTAssertFalse(history.commit(command: .updateMaterial(material: material)).isCommitted)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(),initial.semanticHash())
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(),saved.semanticHash())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at:url) }
        var manifest = try PackageWriter().write(snapshot:saved,to:url).manifest
        XCTAssertEqual(manifest.requiredFeatures,["material-programs.v2","ray-portal.v1"])
        XCTAssertEqual(manifest.minimumReaderVersion,"1.12.0")
        let read = try PackageReader().read(at:url).snapshot
        XCTAssertFalse(read.isReadOnly)
        XCTAssertEqual(read.semanticHash(), saved.semanticHash())
        XCTAssertEqual(try read.materials[material.id]?.shaderGraph?.program?.rayPortal(),portal)
        manifest.requiredFeatures.removeAll { $0 == "ray-portal.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest:manifest,snapshot:saved,limits:.default))
    }
}
