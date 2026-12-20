import PolyCore
import PolyGeometry
import XCTest

final class ModifierCertificateTests: XCTestCase {
    private func setupStack() throws -> (TransactionHistory, ObjectID, ModifierSpec, MeshHandle) {
        let scene = DocumentSnapshot.makeEmpty()
        let grid = MeshHandle.plane(segX: 8, segZ: 8)
        let modifier = ModifierSpec(kind: .mirror(axis: .x, weldCenter: false, weldTolerance: 0.001, bisect: false))
        let object = SceneObject(name: "Sheet", collectionID: scene.rootCollectionID,
                                 kind: .mesh(.init(meshID: grid.meshID, modifiers: [modifier])))
        let history = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(history.commit(command: .addObject(object: object, mesh: grid)).isCommitted)
        let output = try grid.applyMirror(axis: .x, weldCenter: false, weldTolerance: 0.001, bisect: false).get().mesh
        return (history, object.id, modifier, output)
    }

    func testCertifiedOutputCanBeAppliedAndUndoneWithoutSharingTheEditableMesh() throws {
        let (history,id,modifier,result) = try setupStack()
        XCTAssertTrue(pg_mesh_has_validation_certificate(result.rawRef))
        let before = history.committedSnapshot.semanticHash()
        XCTAssertTrue(history.commit(command: .applyModifiersThrough(
            objectID: id, modifierID: modifier.id, evaluatedMesh: result)).isCommitted)
        let applied = history.committedSnapshot
        let data = try XCTUnwrap(applied.objects[id]?.kind.meshData)
        let committed = try XCTUnwrap(applied.meshes[data.meshID])
        XCTAssertTrue(data.modifiers.isEmpty)
        XCTAssertFalse(committed === result)
        XCTAssertEqual(committed.faceCount, 128)
        XCTAssertTrue(committed.validate().isValid)
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.semanticHash(), before)
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot.semanticHash(), applied.semanticHash())
    }

    func testUncertifiedCloneUsesFullDiagnosticsAndFailureIsAtomic() throws {
        let (history,id,modifier,result) = try setupStack()
        let before = history.committedSnapshot.semanticHash()
        let bad = result.clone()
        XCTAssertFalse(pg_mesh_has_validation_certificate(bad.rawRef))
        // Inject a malformed edge into a private unpublished copy. No index or
        // geometry writes are made to the original certified modifier output.
        let edges = try XCTUnwrap(UnsafeMutablePointer(mutating: pg_mesh_edges(bad.rawRef)))
        edges[0].v1 = edges[0].v0
        let response = history.commit(command: .applyModifiersThrough(
            objectID: id, modifierID: modifier.id, evaluatedMesh: bad))
        guard case .failed(.geometryFailure(let status, _, let diagnostics)) = response else {
            return XCTFail("Invalid mesh was applied or diagnostics were dropped")
        }
        let full = bad.validate()
        XCTAssertFalse(full.isValid)
        XCTAssertFalse(diagnostics.isEmpty)
        XCTAssertEqual(status, full.status)
        // Diagnostic IDs are allocated afresh on every call.
        XCTAssertEqual(diagnostics.map(\.code), full.diagnostics.map(\.code))
        XCTAssertEqual(diagnostics.map(\.message), full.diagnostics.map(\.message))
        XCTAssertEqual(diagnostics.map(\.targetEntity), full.diagnostics.map(\.targetEntity))
        XCTAssertFalse(pg_mesh_has_validation_certificate(bad.rawRef))
        XCTAssertTrue(pg_mesh_has_validation_certificate(result.rawRef))
        XCTAssertEqual(history.committedSnapshot.semanticHash(), before)
    }

    func testFirstUseOfValidCloneRunsCompleteValidator() throws {
        let (history,id,modifier,result) = try setupStack()
        let copy = result.clone()
        XCTAssertFalse(pg_mesh_has_validation_certificate(copy.rawRef))
        XCTAssertTrue(history.commit(command: .applyModifiersThrough(
            objectID: id, modifierID: modifier.id, evaluatedMesh: copy)).isCommitted)
        XCTAssertTrue(pg_mesh_has_validation_certificate(copy.rawRef))
        XCTAssertFalse(pg_mesh_has_validation_certificate(nil))
    }
}
