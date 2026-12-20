import XCTest
import PolyCore
import simd

final class IndividualExtrudeTests: XCTestCase {
    private func strip(_ folded: Bool) throws -> MeshHandle {
        let x = folded ? 1.0 : 2.0, z = folded ? 1.0 : 0.0
        let uv = (0..<8).map { SIMD2(Float($0),Float($0)+0.25) }
        let colors = (0..<8).map { SIMD4<Float>(Float($0)/8,0.5,0.25,1) }
        var mesh = try MeshHandle.buildFromRaw(
            positions: [[0,0,0],[1,0,0],[x,0,z],[0,1,0],[1,1,0],[x,1,z]],
            faceCornerCounts: [4,4], faceVertexIndices: [0,1,4,3, 1,2,5,4],
            cornerUVs: uv, cornerNormals: Array(repeating: [0,0,1], count: 8), faceMaterialSlots: [2,4]).get().mesh
        mesh = try mesh.invertMask().get()
        mesh = try mesh.setFaceAttributes(faceIDs: [mesh.faces[1].id], smooth: true).get().mesh
        mesh = try mesh.setEdgeFlags(edgeIDs: mesh.edges.map(\.id), setFlags: 7).get().mesh
        mesh = try mesh.uvSetPins(cornerIDs: [mesh.corners[0].id], pinned: true).get().mesh
        mesh = try mesh.addingUVLayer(name: "Paint", coordinates: uv.map { $0 * 2 })
        mesh = try mesh.settingRenderUVLayer(mesh.uvLayers[1].id)
        return try mesh.addingColorLayer(name: "Ink", colors: colors)
    }

    func testFoldedAndCoplanarFacesRetainEveryCornerLayerAndStableIDs() throws {
        for folded in [true,false] {
            let source = try strip(folded)
            let ids = source.faces.map(\.id)
            let before = try source.encodeMPMesh().get()
            let edit = try source.extrudeIndividualFaces(faceIDs: ids.reversed(), distance: 0.25).get()
            let result = edit.mesh
            XCTAssertEqual([result.vertexCount,result.edgeCount,result.faceCount,result.cornerCount], [14,23,10,40])
            XCTAssertTrue(result.validate().isValid)
            XCTAssertEqual(result.meshID,source.meshID)
            XCTAssertEqual(edit.remap.selectedResult,ids)
            XCTAssertEqual(edit.remap.createdVertices.count,8)
            XCTAssertEqual(edit.remap.createdEdges.count,16)
            XCTAssertEqual(edit.remap.createdFaces.count,8)
            XCTAssertEqual(result.uvLayers,source.uvLayers)
            XCTAssertEqual(result.colorLayers,source.colorLayers)
            XCTAssertEqual(result.vertices.prefix(6).map(\.id),source.vertices.map(\.id))
            XCTAssertEqual(result.edges.prefix(7).map(\.id),source.edges.map(\.id))
            XCTAssertEqual(result.corners.prefix(8).map(\.id),source.corners.map(\.id))
            XCTAssertEqual(Set(result.corners.prefix(8).map(\.vertexID)).count,8)
            XCTAssertTrue(result.vertices.allSatisfy { $0.mask == 1 })
            XCTAssertEqual(result.edges.filter { $0.flags == 7 }.count,15)
            XCTAssertFalse(edit.remap.discardedSplitNormals)
            XCTAssertEqual(result.corners.prefix(8).map(\.flags),source.corners.map(\.flags))
            XCTAssertTrue(result.corners.dropFirst(8).allSatisfy { $0.flags & 1 == 0 })
            var origins = Array(0..<8)
            for i in 0..<8 {
                let next = i/4*4 + (i+1)%4
                origins += [next,next,i,i]
                XCTAssertEqual(result.faces[2+i].materialSlot,source.faces[i/4].materialSlot)
                XCTAssertEqual(result.faces[2+i].flags,source.faces[i/4].flags)
                let a = try XCTUnwrap(source.findVertex(id: source.corners[i].vertexID))
                let b = try XCTUnwrap(result.findVertex(id: result.corners[i].vertexID))
                let d = SIMD3(b.position.x-a.position.x,b.position.y-a.position.y,b.position.z-a.position.z)
                XCTAssertEqual(d,source.faceNormal(faceID: ids[i/4])*0.25)
            }
            for layer in result.uvLayers {
                let uvs = try XCTUnwrap(source.uvCoordinates(layerID: layer.id))
                XCTAssertEqual(result.uvCoordinates(layerID: layer.id),origins.map { uvs[$0] })
            }
            let colors = try XCTUnwrap(source.cornerColors())
            XCTAssertEqual(result.cornerColors(),origins.map { colors[$0] })
            let bytes = try result.encodeMPMesh().get()
            let repeatEdit = try source.extrudeIndividualFaces(faceIDs: ids, distance: 0.25).get()
            XCTAssertEqual(try repeatEdit.mesh.encodeMPMesh().get(),bytes)
            let restored = try MeshHandle.decodeMPMesh(data: bytes).get().mesh
            XCTAssertEqual(try restored.encodeMPMesh().get(),bytes)
            XCTAssertEqual(try source.encodeMPMesh().get(),before)
        }
    }

    func testRejectInvalidInputAndPreserveUnselectedFace() throws {
        let mesh = try strip(true)
        let id = mesh.faces[0].id
        for ids in [[], [id,id], [id,0]] {
            XCTAssertThrowsError(try mesh.extrudeIndividualFaces(faceIDs: ids, distance: 1).get())
        }
        for distance: Double in [0,.nan,.infinity,1e-16] {
            XCTAssertThrowsError(try mesh.extrudeIndividualFaces(faceIDs: [id], distance: distance).get())
        }
        let result = try mesh.extrudeIndividualFaces(faceIDs:[id],distance:-0.125).get().mesh
        XCTAssertEqual(result.faces[1].id,mesh.faces[1].id)
        XCTAssertEqual(result.corners[4..<8].map(\.vertexID),mesh.corners[4..<8].map(\.vertexID))
        XCTAssertEqual(result.corners[4..<8].map(\.edgeID),mesh.corners[4..<8].map(\.edgeID))
        XCTAssertEqual(result.vertices[6].position.z,-0.125)
    }

    @MainActor
    func testClosedCagesPreviewCancelAndSingleUndoRedo() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        for name in ["A","B"] {
            let cube = MeshHandle.cube(size: [2,2,2])
            let obj = SceneObject(name:name,collectionID:root,kind:.mesh(.init(meshID:cube.meshID)))
            scene.meshes[cube.meshID] = cube
            scene.objects[obj.id] = obj
            scene.objectOrder.append(obj.id)
            scene.collections[root]?.objectIDs.append(obj.id)
        }
        var selection = SelectionState(domain:.face,selectedObjectIDs:scene.objectOrder,activeObjectID:scene.objectOrder.first)
        try selection.beginMeshEditing(in:scene)
        selection.selectAllComponents(in:scene)
        let history = TransactionHistory(initialSnapshot:scene,initialSelection:selection)
        func preview(_ d:Double) throws {
            let result = try MeshEditOperation.extrude(distance:d,individual:true).preview(in:history)
            XCTAssertEqual(result.remaps.count,2)
            for id in scene.objectOrder {
                let source = selection.components(for:id)
                XCTAssertEqual(result.selection.components(for:id).faces,source.faces)
                if let active = source.active { XCTAssertEqual(result.selection.components(for:id).active,active) }
            }
        }
        try history.beginPreview(label:"Extrude Individual Faces").get()
        try preview(0.125)
        history.cancelPreview()
        XCTAssertEqual(history.currentSnapshot,scene)
        try history.beginPreview(label:"Extrude Individual Faces").get()
        try preview(0.125)
        try preview(0.25)
        XCTAssertTrue(history.commitPreview().isCommitted)
        let committed = history.committedSnapshot
        for mesh in committed.meshes.values {
            XCTAssertTrue(try mesh.inspect().get().isWatertight)
            XCTAssertEqual(mesh.faceCount,30)
            XCTAssertEqual(mesh.vertexCount,32)
            XCTAssertEqual(mesh.bounds.max.x,1.25,accuracy:1e-8)
        }
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSelection,selection)
        XCTAssertEqual(history.committedSnapshot,scene)
        XCTAssertFalse(history.canUndo)
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot,committed)
    }
}
