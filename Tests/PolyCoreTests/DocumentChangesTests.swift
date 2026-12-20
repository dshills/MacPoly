import XCTest
import simd
@testable import PolyCore

final class DocumentChangesTests: XCTestCase {
    func testLinkedEditReportsDirtyRangeAndReversibleHistory() throws {
        var document = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(document.objectOrder.first)
        let mid = try XCTUnwrap(document.objects[id]?.kind.meshData?.meshID)
        let cube = try XCTUnwrap(document.meshes[mid])
        // A corner displaced out of a cube face causes a real triangulation.
        let warped = try cube.transformVertices(vertexIDs: [cube.vertices[1].id],
            transform: Transform(translation: SIMD3(0, 0.1, 0)).matrix, pivot: .zero).get()
        XCTAssertGreaterThan(warped.mesh.faceCount, cube.faceCount)
        XCTAssertTrue(MeshChange.compare(cube, warped.mesh, revision: 1).domains.contains(.topology))
        document.meshes[mid] = MeshHandle.plane(id: mid)
        let history = TransactionHistory(initialSnapshot: document)
        let base = try XCTUnwrap(document.meshes[mid])
        guard case .committed(_, _, let link) = history.commit(command:
            .duplicateObjects(objectIDs: [id], linked: true, offset: SIMD3(5, 0, 0))) else {
            return XCTFail("Link failed")
        }
        let other = try XCTUnwrap(link.createdObjectIDs.first)
        let before = history.currentSnapshot.semanticHash()
        let edit = try base.transformVertices(vertexIDs: [base.vertices[1].id],
            transform: Transform(translation: SIMD3(0.1, 0, 0)).matrix, pivot: .zero).get()
        guard case .committed(_, _, let edited) = history.commit(command:
            .replaceMesh(meshID: mid, newMesh: edit.mesh, label: "Move linked vertex")) else {
            return XCTFail("Edit failed")
        }
        XCTAssertEqual(edited.changes.objects, [id, other])
        XCTAssertTrue(edited.changes.domains.contains(.positions))
        XCTAssertFalse(edited.changes.domains.contains(.topology))
        XCTAssertEqual(edited.changes.meshes[mid]?.vertices, 1..<2)
        XCTAssertEqual(edited.changes.fromRevision, link.snapshot.revision)
        XCTAssertEqual(edited.changes.toRevision, edited.snapshot.revision)
        let after = edited.snapshot.semanticHash()
        XCTAssertNotEqual(before, after)
        let token = history.request
        history.markSaved(revision: edited.snapshot.revision, newGeneration: 7)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.generation, 7)
        XCTAssertEqual(history.currentSnapshot.semanticHash(), before)
        XCTAssertEqual(history.lastChanges?.meshes[mid]?.vertices, 1..<2)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), after)
        XCTAssertFalse(history.accepts(token))
        XCTAssertEqual(history.domainGenerations[.positions], 3)
        XCTAssertFalse(history.isDirty)
        let replacement = MeshHandle.cube(id: mid)
        XCTAssertTrue(history.commit(command: .replaceMesh(meshID: mid, newMesh: replacement, label: "Retopology")).isCommitted)
        XCTAssertTrue(history.lastChanges?.domains.contains(.topology) == true)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), after)
    }

    func testStablePropertyAndIndependentPreviewOwners() throws {
        let doc = DocumentSnapshot.makeDefault()
        let a = TransactionHistory(initialSnapshot: doc)
        let b = TransactionHistory(initialSnapshot: doc)
        let id = try XCTUnwrap(doc.objectOrder.first)
        let ref = PropertyReference(documentID: doc.documentID, kind: .object, entityID: id.rawValue, property: .transform)
        XCTAssertTrue(ref.resolves(in: doc))
        XCTAssertFalse(ref.resolves(in: DocumentSnapshot.makeDefault()))
        XCTAssertEqual(try JSONDecoder().decode(PropertyReference.self, from: JSONEncoder().encode(ref)), ref)
        try a.beginPreview(label: "Move").get()
        try b.beginPreview(label: "Move").get()
        let token = a.request
        let edit = DocumentCommand.setTransform(objectID: id, transform: Transform(translation: SIMD3(9, 8, 7)))
        XCTAssertThrowsError(try b.updatePreview(command: edit, for: token).get())
        let preview = try a.updatePreview(command: edit, for: token).get()
        XCTAssertEqual(preview.changes.properties, [ref])
        XCTAssertEqual(preview.changes.domains, [.transforms])
        XCTAssertFalse(a.commitPreview(for: token).isCommitted)
        a.cancelPreview(for: b.request)
        XCTAssertTrue(a.hasActivePreview)
        XCTAssertTrue(a.commitPreview(for: a.request).isCommitted)
        XCTAssertEqual(a.currentSnapshot.objects[id]?.transform.translation, SIMD3(9, 8, 7))
        XCTAssertEqual(b.currentSnapshot.semanticHash(), doc.semanticHash())
        XCTAssertTrue(a.commit(command: .renameObject(objectID: id, newName: "Renamed")).isCommitted)
        XCTAssertTrue(ref.resolves(in: a.committedSnapshot))
        _ = try a.undo().get()
        _ = try a.undo().get()
        XCTAssertEqual(a.currentSnapshot.semanticHash(), doc.semanticHash())
        b.cancelPreview()
        XCTAssertFalse(b.hasActivePreview)
    }
}
