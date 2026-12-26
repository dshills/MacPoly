import XCTest
import PolyCore
import PolyGeometry
import simd

final class GridFillTests: XCTestCase {
    private struct Oracle: Decodable {
        let label: String
        let span: UInt32
        let offset: Int32
        let simple, tube: Bool
        let contour, added: [SIMD3<Double>]
        let quads: [[Int]]
    }

    private func cases() throws -> [Oracle] {
        let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Fixtures/Parity/grid-fill.json")
        return try JSONDecoder().decode([Oracle].self, from: Data(contentsOf:file))
    }

    private func rim(_ row: Oracle) throws -> (MeshHandle,[UInt64]) {
        let n = row.contour.count
        let outside = row.contour.map { p -> SIMD3<Double> in
            row.tube ? p - SIMD3(0,0,2) : SIMD3(p.x*2,p.y*2,p.z)
        }
        var indices = [UInt32]()
        for i in 0..<n {
            let j = (i+1)%n
            indices += [UInt32(i), UInt32(n+i), UInt32(n+j), UInt32(j)]
        }
        let mesh = try MeshHandle.buildFromRaw(positions: row.contour + outside,
            faceCornerCounts:Array(repeating:4,count:n),faceVertexIndices:indices,
            cornerUVs:Array(repeating:[0.25,0.5],count:indices.count),
            cornerNormals:Array(repeating:[0,0,1],count:indices.count)).get().mesh
        let ids = Set(mesh.vertices.prefix(n).map(\.id))
        let edges = mesh.edges.filter { ids.contains($0.v0) && ids.contains($0.v1) }.map(\.id)
        return (mesh,edges)
    }

    func testBlenderRimsSpanOffsetInterpolationAndWinding() throws {
        let rows = try cases()
        XCTAssertEqual(rows.count,15)
        for row in rows {
            let (base,edges) = try rim(row)
            let result = try base.gridFill(edgeIDs:edges.reversed(),span:row.span,offset:row.offset,simple:row.simple)
            let mesh = result.mesh
            XCTAssertTrue(mesh.validate().isValid)
            XCTAssertEqual(mesh.meshID,base.meshID)
            XCTAssertEqual(mesh.vertexCount,base.vertexCount+row.added.count,row.label)
            XCTAssertEqual(mesh.faceCount,base.faceCount+row.quads.count,row.label)
            XCTAssertEqual(mesh.edgeCount-base.edgeCount,row.added.count+row.quads.count-1,row.label)
            let lookup = Dictionary(uniqueKeysWithValues:mesh.vertices.enumerated().map { ($1.id,$0) })
            let quads = mesh.faces.dropFirst(base.faceCount).map { face in
                (0..<face.cornerCount).map { lookup[mesh.corners[Int(face.cornerStart + $0)].vertexID]! }
            }
            XCTAssertEqual(quads,row.quads,row.label)
            XCTAssertEqual(result.remap.selectedResult,mesh.faces.dropFirst(base.faceCount).map(\.id))
            XCTAssertEqual(result.remap.createdVertices,mesh.vertices.dropFirst(base.vertexCount).map(\.id))
            XCTAssertEqual(result.remap.createdEdges,mesh.edges.dropFirst(base.edgeCount).map(\.id))
            var maxError = 0.0
            for (vertex, expected) in zip(mesh.vertices.dropFirst(base.vertexCount),row.added) {
                let p = vertex.position
                maxError = max(maxError, simd_distance(SIMD3(p.x,p.y,p.z),expected))
            }
            XCTAssertLessThan(maxError,1e-6,row.label)
            print("Grid fill \(row.label), maximum vertex deviation \(maxError)")
            let replay = try base.gridFill(edgeIDs:edges,span:row.span,
                offset:row.offset+Int32(edges.count),simple:row.simple)
            XCTAssertEqual(mesh,replay.mesh)
        }
    }

    func testSmoothFillMovesWithTheOpeningAndKeepsTheRimFixed() throws {
        let sample = try XCTUnwrap(cases().first { $0.label == "ellipse-smooth" })
        let rotation = simd_quatd(angle:1.03,axis:simd_normalize(SIMD3<Double>(3,2,5)))
        func move(_ point: SIMD3<Double>) -> SIMD3<Double> {
            rotation.act(point * 0.23) + SIMD3(14,-21,30)
        }
        let moved = Oracle(label:sample.label,span:sample.span,offset:sample.offset,
                           simple:false,tube:true,contour:sample.contour.map(move),added:[],quads:[])
        let (base,edges) = try rim(moved)
        let grid = try base.gridFill(edgeIDs:edges,span:moved.span,simple:false).mesh
        XCTAssertTrue(grid.validate().isValid)
        XCTAssertEqual(grid.vertexCount,base.vertexCount+sample.added.count)
        for (result,expected) in zip(grid.vertices.prefix(base.vertexCount),base.vertices) {
            XCTAssertEqual(result.id,expected.id)
            XCTAssertEqual(result.position.x,expected.position.x)
            XCTAssertEqual(result.position.y,expected.position.y)
            XCTAssertEqual(result.position.z,expected.position.z)
        }
        for (vertex,expected) in zip(grid.vertices.dropFirst(base.vertexCount),sample.added) {
            let p = vertex.position
            XCTAssertLessThan(simd_distance(SIMD3(p.x,p.y,p.z),move(expected)),1e-6)
        }
    }

    @MainActor
    func testAttributePreservationAndOneUndoForBothHoles() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let sample = try XCTUnwrap(cases().first { $0.label == "square" })
        var selection = SelectionState(mode:.edit,domain:.edge)
        for _ in 0..<2 {
            let (mesh,edges) = try rim(sample)
            let edited = try mesh.setFaceAttributes(faceIDs:mesh.faces.map(\.id),smooth:true,materialSlot:2).get().mesh
                .setEdgeFlags(edgeIDs:edges,setFlags:UInt32(PG_EDGE_SEAM.rawValue | PG_EDGE_CREASE.rawValue)).get().mesh
                .invertMask().get()
                .uvSetPins(cornerIDs:[mesh.corners[0].id],pinned:true).get().mesh
                .addingUVLayer(name:"Secondary",coordinates:Array(repeating:[0.2,0.7],count:mesh.cornerCount))
                .addingColorLayer(name:"Tint",colors:Array(repeating:[0.1,0.4,0.7,1],count:mesh.cornerCount))
            let obj = SceneObject(name:"Hole",collectionID:scene.rootCollectionID,
                                  kind:.mesh(.init(meshID:edited.meshID)))
            scene.meshes[edited.meshID] = edited
            scene.objects[obj.id] = obj
            scene.objectOrder.append(obj.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(obj.id)
            selection.selectedObjectIDs.append(obj.id)
            if selection.activeObjectID == nil { selection.activeObjectID = obj.id }
            var group = MeshComponentSelection()
            group.edges = Set(edges)
            selection.setComponents(group,for:obj.id)
        }
        let history = TransactionHistory(initialSnapshot:scene,initialSelection:selection)
        let result = try MeshEditOperation.gridFill().prepare(label:"Grid Fill",snapshot:scene,selection:selection)
        XCTAssertTrue(history.commit(command:result.command).isCommitted)
        let after = history.committedSnapshot
        XCTAssertEqual(history.currentSelection.domain,.face)
        XCTAssertEqual(history.currentSelection.totalComponentCount,8)
        for (id,original) in scene.meshes {
            let mesh = try XCTUnwrap(after.meshes[id])
            XCTAssertEqual(mesh.edgeCount,original.edgeCount+4)
            XCTAssertTrue(mesh.faces.allSatisfy { $0.materialSlot == 2 && $0.flags == UInt32(PG_FACE_SMOOTH.rawValue) })
            XCTAssertEqual(mesh.edges.prefix(original.edgeCount).map(\.flags),original.edges.map(\.flags))
            XCTAssertEqual(mesh.corners.prefix(original.cornerCount).map(\.flags),original.corners.map(\.flags))
            XCTAssertEqual(mesh.corners.prefix(original.cornerCount).map(\.id),original.corners.map(\.id))
            XCTAssertTrue(mesh.vertices.allSatisfy { $0.mask == 1 })
            XCTAssertEqual(mesh.uvLayers,original.uvLayers)
            XCTAssertEqual(mesh.colorLayers,original.colorLayers)
            for layer in mesh.uvLayers {
                let uv = try XCTUnwrap(original.uvCoordinates(layerID:layer.id)?.first)
                XCTAssertEqual(mesh.uvCoordinates(layerID:layer.id),Array(repeating:uv,count:mesh.cornerCount))
            }
            XCTAssertEqual(mesh.cornerColors(),Array(repeating:[0.1,0.4,0.7,1],count:mesh.cornerCount))
            let roundtrip = try MeshHandle.decodeMPMesh(data:mesh.encodeMPMesh().get()).get().mesh
            XCTAssertEqual(mesh,roundtrip)
        }
        XCTAssertEqual(try history.undo().get(),"Grid Fill")
        XCTAssertEqual(history.committedSnapshot,scene)
        XCTAssertEqual(history.currentSelection,selection)
        XCTAssertEqual(try history.redo().get(),"Grid Fill")
        XCTAssertEqual(history.committedSnapshot,after)
        XCTAssertEqual(history.currentSelection,result.selection)
    }

    func testFoldedSmoothGridLeavesTheRimAvailableForSimpleFill() throws {
        var contour = try XCTUnwrap(cases().first { $0.label == "sixteen-smooth" }).contour
        contour[2] *= 0.8
        contour[2].z = 0.1
        let row = Oracle(label:"dent",span:6,offset:0,simple:false,tube:true,
                         contour:contour,added:[],quads:[])
        let (mesh,edges) = try rim(row)
        let original = try mesh.encodeMPMesh().get()
        XCTAssertThrowsError(try mesh.gridFill(edgeIDs:edges,span:row.span,simple:false))
        XCTAssertEqual(try mesh.encodeMPMesh().get(),original)
        let simple = try mesh.gridFill(edgeIDs:edges,span:row.span,simple:true)
        XCTAssertTrue(simple.mesh.validate().isValid)
        XCTAssertEqual(simple.mesh.faceCount,mesh.faceCount+12)
    }

    func testAutomaticCornersAndOffsetExtremes() throws {
        let row = try XCTUnwrap(cases().first { $0.label == "aligned_rectangle" })
        let (rectangle,edges) = try rim(row)
        let automatic = try rectangle.gridFill(edgeIDs:edges)
        XCTAssertEqual(automatic.mesh,try rectangle.gridFill(edgeIDs:edges,span:row.span).mesh)
        let (tube,rimEdges) = try rim(XCTUnwrap(cases().first { $0.label == "tube" }))
        for offset in [Int32.min,Int32.max] {
            let reduced = offset % Int32(rimEdges.count)
            XCTAssertEqual(try tube.gridFill(edgeIDs:rimEdges,offset:offset).mesh,
                           try tube.gridFill(edgeIDs:rimEdges,offset:reduced).mesh)
        }
    }

    func testRejectsInvalidEdgesAndOversizedRequests() throws {
        let (base,edges) = try rim(XCTUnwrap(cases().first { $0.label == "tube" }))
        let before = try base.encodeMPMesh().get()
        XCTAssertThrowsError(try base.gridFill(edgeIDs:Array(edges.dropFirst())))
        XCTAssertThrowsError(try base.gridFill(edgeIDs:Array(edges.dropFirst(2))))
        XCTAssertThrowsError(try base.gridFill(edgeIDs:edges,span:4))
        XCTAssertThrowsError(try base.gridFill(edgeIDs:edges+Array(edges.prefix(2))))
        XCTAssertThrowsError(try base.gridFill(edgeIDs:[1,2,3,4]))
        XCTAssertThrowsError(try base.gridFill(edgeIDs:edges,broker:ResourceBroker(limits:.init(cpuScratchBytes:1))))
        XCTAssertEqual(try base.encodeMPMesh().get(),before)
    }
}
