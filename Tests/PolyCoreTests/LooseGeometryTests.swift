import XCTest
import PolyCore

final class LooseGeometryTests: XCTestCase {
    private func study() throws -> MeshHandle {
        // Two unused points, one isolated face and two joined polygons.
        try MeshHandle.buildFromRaw(
            positions:[[0,0,0],[1,0,0],[0,1,0],[2,0,0],[3,0,0],[3,1,0],[2,1,0],[4,0,0],[4,1,0],[6,0,0],[7,0,0]],
            faceCornerCounts:[3,4,4],faceVertexIndices:[0,1,2,3,4,5,6,4,7,8,5]).get().mesh
    }

    func testDeleteOnlyOneUnusedPoint() throws {
        let original = try study()
        let points = try original.selectTopology(.loose(.vertex))
        XCTAssertEqual(points.count,2)
        let edit = try original.deleteElements(domain:.vertex,elementIDs:[points[0]]).get()
        XCTAssertEqual(edit.remap.deletedVertices,[points[0]])
        XCTAssertEqual(try edit.mesh.selectTopology(.loose(.vertex)),[points[1]])
        XCTAssertEqual(edit.mesh.faceCount,3)
    }

    func testDeleteFaceKeepsOtherIslandsAndLayerSamples() throws {
        let uv = (0..<11).map { SIMD2<Float>(Float($0)/11,0.41) }
        let color = (0..<11).map { SIMD4<Float>(0.3,0.1,Float($0)/11,1) }
        let mesh = try study().addingUVLayer(name:"Decals",coordinates:uv).addingColorLayer(name:"Tint",colors:color)
        let edit = try mesh.deleteElements(domain:.face,elementIDs:[mesh.faces[0].id]).get()
        let after = edit.mesh
        XCTAssertTrue(after.validate().isValid)
        XCTAssertEqual(after.vertexCount,8)
        XCTAssertEqual(after.corners.map(\.id),mesh.corners.dropFirst(3).map(\.id))
        XCTAssertEqual(try after.selectTopology(.loose(.vertex)),try mesh.selectTopology(.loose(.vertex)))
        let layer = try XCTUnwrap(after.uvLayers.first { $0.name == "Decals" })
        XCTAssertEqual(after.uvCoordinates(layerID:layer.id),Array(uv.dropFirst(3)))
        XCTAssertEqual(after.cornerColors(),Array(color.dropFirst(3)))
    }

    @MainActor func testDeleteLooseSelectionOnlyUndoAndNoOp() throws {
        var doc = DocumentSnapshot.makeEmpty()
        var selection = SelectionState(mode:.edit,domain:.face)
        for _ in 0..<2 {
            let mesh = try study()
            let root = doc.rootCollectionID
            let item = SceneObject(name:"Sheet",collectionID:root,kind:.mesh(.init(meshID:mesh.meshID)))
            doc.objects[item.id] = item
            doc.objectOrder.append(item.id)
            doc.meshes[mesh.meshID] = mesh
            doc.collections[root]?.objectIDs.append(item.id)
        }
        selection.selectedObjectIDs = doc.objectOrder
        selection.activeObjectID = doc.objectOrder[0]
        selection.selectAllComponents(in:doc)
        let history = TransactionHistory(initialSnapshot:doc,initialSelection:selection)
        let edit = try MeshEditOperation.deleteLoose.prepare(label:"Cleanup",snapshot:doc,selection:selection)
        XCTAssertEqual(edit.remaps.count,2)
        XCTAssertEqual(edit.selection.totalComponentCount,4)
        XCTAssertTrue(history.commit(command:edit.command).isCommitted)
        XCTAssertEqual(history.currentSelection,edit.selection)
        XCTAssertThrowsError(try MeshEditOperation.deleteLoose.prepare(label:"Cleanup",
            snapshot:history.committedSnapshot,selection:history.currentSelection))
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.semanticHash(),doc.semanticHash())
        XCTAssertEqual(history.currentSelection,selection)
    }
}
