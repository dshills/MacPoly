import PolyCore
import XCTest
import simd

final class BoundaryExtrudeTests: XCTestCase {
    private func source() throws -> MeshHandle {
        let samples = (0..<8).map { SIMD2<Float>(Float($0)+0.25,Float($0)/8) }
        let tint = samples.map { SIMD4<Float>($0.y,0.25,0.5,1) }
        var m = try MeshHandle.buildFromRaw(
            positions:[[0,0,0],[1,0,0],[2,0,0],[0,1,0],[1,1,0],[2,1,0]],
            faceCornerCounts:[4,4],faceVertexIndices:[0,1,4,3,1,2,5,4],cornerUVs:samples,
            cornerNormals:Array(repeating:[0,0,1],count:8)).get().mesh
        m = try m.invertMask().get()
        m = try m.setEdgeFlags(edgeIDs:m.edges.map(\.id),setFlags:7).get().mesh
        m = try m.uvSetPins(cornerIDs:[m.corners[0].id],pinned:true).get().mesh
        m = try m.addingUVLayer(name:"Paint",coordinates:samples.map { $0 * 2 })
        return try m.addingColorLayer(name:"RGBA",colors:tint)
    }

    func testConnectedBoundaryChainSharesTranslatedJoinAndPreservesLayers() throws {
        let mesh = try source()
        let bytes = try mesh.encodeMPMesh().get()
        let ids = [mesh.corners[0].edgeID,mesh.corners[4].edgeID]
        let delta = SIMD3<Double>(0.25,-0.5,0.125)
        try mesh.requireBoundaryEdges(Set(ids))
        let result = try mesh.extrudeBoundaryEdges(edgeIDs:ids,delta:delta).get()
        let edit = result.mesh
        let remap = result.remap
        XCTAssertEqual(edit.meshID,mesh.meshID)
        XCTAssertEqual([edit.vertexCount,edit.edgeCount,edit.faceCount,edit.cornerCount],[9,12,4,16])
        XCTAssertEqual([remap.createdVertices.count,remap.createdEdges.count,remap.createdFaces.count],[3,5,2])
        XCTAssertEqual(Set(remap.selectedResult),Set(ids.compactMap { remap.edgeRemaps[$0] }))
        XCTAssertEqual(remap.selectedResult.count,2)
        XCTAssertTrue(edit.validate().isValid)
        XCTAssertEqual(edit.vertices.prefix(6).map(\.id),mesh.vertices.map(\.id))
        XCTAssertEqual(edit.edges.prefix(7).map(\.id),mesh.edges.map(\.id))
        XCTAssertEqual(edit.faces.prefix(2).map(\.id),mesh.faces.map(\.id))
        XCTAssertEqual(edit.corners.prefix(8).map(\.id),mesh.corners.map(\.id))
        XCTAssertEqual(edit.corners.prefix(8).map(\.flags),mesh.corners.map(\.flags))
        XCTAssertTrue(edit.corners.dropFirst(8).allSatisfy { $0.flags & 1 == 0 })
        XCTAssertTrue(edit.vertices.allSatisfy { $0.mask == 1 })
        XCTAssertEqual(edit.edges.filter { $0.flags == 7 }.count,9)
        XCTAssertEqual(edit.uvLayers,mesh.uvLayers)
        XCTAssertEqual(edit.colorLayers,mesh.colorLayers)
        for (i,edge) in ids.enumerated() {
            let top = try XCTUnwrap(remap.edgeRemaps[edge])
            let face = try XCTUnwrap(edit.faces.first { f in
                let start = Int(f.cornerStart)
                return edit.corners[start..<start+4].contains { $0.edgeID == top }
            })
            let base = i*4
            let sources = [base+1,base,base,base+1]
            let from = Int(face.cornerStart)
            for map in mesh.uvLayers {
                let uv = try XCTUnwrap(mesh.uvCoordinates(layerID:map.id))
                let copied = try XCTUnwrap(edit.uvCoordinates(layerID:map.id))
                XCTAssertEqual(Array(copied[from..<from+4]),sources.map { uv[$0] })
            }
            let ink = try XCTUnwrap(mesh.cornerColors())
            let copied = try XCTUnwrap(edit.cornerColors())
            XCTAssertEqual(Array(copied[from..<from+4]),sources.map { ink[$0] })
            XCTAssertEqual(edit.corners[from+2].vertexID,remap.vertexRemaps[mesh.corners[base].vertexID])
        }
        XCTAssertEqual(try mesh.encodeMPMesh().get(),bytes)
        let data = try edit.encodeMPMesh().get()
        XCTAssertEqual(try mesh.extrudeBoundaryEdges(edgeIDs:ids.reversed(),delta:delta).get().mesh.encodeMPMesh().get(),data)
        XCTAssertEqual(try MeshHandle.decodeMPMesh(data:data).get().mesh.encodeMPMesh().get(),data)
    }

    func testDisjointSelectionsAndLoopsRetainEditableBoundaries() throws {
        let m = try source()
        let loop = try m.inspect().get().boundaryEdges
        for edges in [loop,[m.corners[0].edgeID,m.corners[6].edgeID]] {
            let first = try m.extrudeBoundaryEdges(edgeIDs:edges,delta:[0,0,-0.75]).get()
            XCTAssertEqual(first.mesh.faceCount,m.faceCount+edges.count)
            let ends = edges.count == loop.count ? 6 : 4
            XCTAssertEqual(first.mesh.vertexCount,m.vertexCount+ends)
            try first.mesh.requireBoundaryEdges(Set(first.remap.selectedResult))
            let second = try first.mesh.extrudeBoundaryEdges(edgeIDs:first.remap.selectedResult,delta:[0,0,-0.125]).get()
            XCTAssertTrue(second.mesh.validate().isValid)
            XCTAssertEqual(second.mesh.vertexCount,m.vertexCount+2*ends)
        }
    }

    func testInteriorStaleDuplicateAndCollapsedEdgesAreRejected() throws {
        let m = try source()
        let boundary = m.corners[0].edgeID, interior = m.corners[1].edgeID
        XCTAssertThrowsError(try m.requireBoundaryEdges([boundary,interior]))
        for ids in [[],[boundary,boundary],[boundary,interior],[0]] {
            XCTAssertThrowsError(try m.extrudeBoundaryEdges(edgeIDs:ids,delta:[0,0,1]).get())
        }
        for delta:SIMD3<Double> in [.zero,[0.5,0,0],[0,.nan,1],[.infinity,0,0]] {
            XCTAssertThrowsError(try m.extrudeBoundaryEdges(edgeIDs:[boundary],delta:delta).get())
        }
    }

    @MainActor
    func testWorldMovePreviewTwoObjectsInvalidationCancelUndoAndRedo() throws {
        var scene = DocumentSnapshot.makeEmpty()
        var selection = SelectionState(domain:.edge)
        let root = scene.rootCollectionID
        for i in 0..<2 {
            let m = try source()
            let object = SceneObject(name:"Strip \(i)",collectionID:root,transform:.init(
                translation:[Double(i)*4,2,0], rotation:Quatd(axis:[0,0,1],angleDegrees:Double(i)*90),
                scale:i == 0 ? [1,1,1] : [-2,1,3]),kind:.mesh(.init(meshID:m.meshID)))
            scene.meshes[m.meshID] = m
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[root]?.objectIDs.append(object.id)
        }
        selection.selectedObjectIDs = scene.objectOrder
        selection.activeObjectID = scene.objectOrder[0]
        try selection.beginMeshEditing(in:scene)
        for id in scene.objectOrder {
            let mesh = try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] })
            var components = MeshComponentSelection()
            components.edges = [mesh.corners[0].edgeID,mesh.corners[4].edgeID]
            components.active = mesh.corners[4].edgeID
            selection.setComponents(components,for:id)
        }
        let history = TransactionHistory(initialSnapshot:scene,initialSelection:selection)
        let delta = SIMD3<Double>(0.5,-0.25,0.25)
        let edit = MeshEditOperation.extrudeEdges(worldDelta:delta)
        try history.beginPreview(label:"Extrude Edges").get()
        _ = try edit.preview(in:history)
        XCTAssertThrowsError(try MeshEditOperation.extrudeEdges(worldDelta:[1,0,0]).preview(in:history))
        XCTAssertEqual(history.currentSnapshot,scene)
        history.cancelPreview()
        XCTAssertFalse(history.canUndo)
        try history.beginPreview(label:"Extrude Edges").get()
        _ = try MeshEditOperation.extrudeEdges(worldDelta:2*delta).preview(in:history)
        let output = try edit.preview(in:history)
        XCTAssertTrue(history.commitPreview().isCommitted)
        let committed = history.committedSnapshot
        for id in scene.objectOrder {
            let result = try XCTUnwrap(output.remaps[id])
            let before = try XCTUnwrap(selection.components(for:id).active)
            XCTAssertEqual(output.selection.components(for:id).active,result.edgeRemaps[before])
            XCTAssertEqual(output.selection.components(for:id).edges,Set(result.selectedResult))
            let m = try XCTUnwrap(committed.objects[id]?.kind.meshData.flatMap { committed.meshes[$0.meshID] })
            XCTAssertEqual(m.faceCount,4)
            for (old,new) in result.vertexRemaps {
                let a = try XCTUnwrap(m.findVertex(id:old)).position
                let b = try XCTUnwrap(m.findVertex(id:new)).position
                let actual = committed.worldMatrix(objectID:id).transformDirection([b.x-a.x,b.y-a.y,b.z-a.z])
                XCTAssertLessThan(simd_distance(actual,delta),1e-10)
            }
        }
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSelection,selection)
        XCTAssertEqual(history.committedSnapshot,scene)
        XCTAssertFalse(history.canUndo)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSelection,output.selection)
        XCTAssertEqual(history.committedSnapshot,committed)
    }
}
