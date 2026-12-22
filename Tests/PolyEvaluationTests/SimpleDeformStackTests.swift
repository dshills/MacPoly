import XCTest
import simd
import PolyCore
import PolyEvaluation
import PolyGeometry

final class SimpleDeformStackTests: XCTestCase {
    private func grid() -> MeshHandle {
        MeshHandle.sinusoidGrid(quadsX:11,quadsZ:6,sizeX:20,sizeZ:10,amplitude:0.15,seed:421)
    }

    func testTwistPreservesIDsLayersHardEdgesAndSource() throws {
        var mesh = grid()
        let corners = mesh.cornerCount
        let coordinates = (0..<corners).map { SIMD2<Float>(Float($0)/Float(corners),0.75) }
        let colors = (0..<corners).map { SIMD4<Float>(1,0.1,Float($0)/Float(corners),1) }
        let face = mesh.faces[7].id, edge = mesh.edges[16].id
        mesh = try mesh.setFaceAttributes(faceIDs:[face],smooth:false,materialSlot:3).get().mesh
        mesh = try mesh.setEdgeFlags(edgeIDs:[edge],setFlags:PG_EDGE_SEAM.rawValue | PG_EDGE_SHARP.rawValue).get().mesh
        mesh = try mesh.addingUVLayer(name:"Text",coordinates:coordinates).addingColorLayer(name:"Ink",colors:colors)
        let before = mesh.contentHashHex
        let twist = ModifierSpec(kind:.simpleDeform(mode:.twist,axis:.x,angleDegrees:67,factor:0.1))
        let result = ModifierStackEvaluator.evaluate(baseMesh:mesh,modifiers:[twist],quality:.full)
        XCTAssertTrue(result.isValid)
        XCTAssertEqual(result.triangleCount,132)
        let deformed = result.mesh
        XCTAssertNotEqual(deformed.contentHashHex,before)
        XCTAssertEqual(deformed.vertices.map(\.id),mesh.vertices.map(\.id))
        XCTAssertEqual(deformed.vertices.map(\.mask),mesh.vertices.map(\.mask))
        XCTAssertEqual(deformed.edges.map(\.id),mesh.edges.map(\.id))
        XCTAssertEqual(deformed.edges.map(\.flags),mesh.edges.map(\.flags))
        XCTAssertEqual(deformed.corners.map(\.id),mesh.corners.map(\.id))
        XCTAssertEqual(deformed.corners.map(\.vertexID),mesh.corners.map(\.vertexID))
        XCTAssertEqual(deformed.corners.map(\.edgeID),mesh.corners.map(\.edgeID))
        XCTAssertEqual(deformed.faces.map(\.id),mesh.faces.map(\.id))
        XCTAssertEqual(deformed.faces.map(\.flags),mesh.faces.map(\.flags))
        XCTAssertEqual(deformed.findFace(id:face)?.materialSlot,3)
        XCTAssertEqual(deformed.uvLayers,mesh.uvLayers)
        XCTAssertEqual(deformed.colorLayers,mesh.colorLayers)
        for layer in mesh.uvLayers {
            XCTAssertEqual(deformed.uvCoordinates(layerID:layer.id),mesh.uvCoordinates(layerID:layer.id))
        }
        XCTAssertEqual(deformed.cornerColors(layerID:mesh.activeColorLayerID),colors)
        let center = (mesh.bounds.min+mesh.bounds.max)*0.5
        for (src,dst) in zip(mesh.vertices,deformed.vertices) {
            let p = SIMD3<Double>(pgVec3d:src.position) - center
            let a = p.x / 20 * 67 * .pi / 180
            let expected = SIMD3(p.x,p.y*cos(a)-p.z*sin(a),p.y*sin(a)+p.z*cos(a)) + center
            XCTAssertLessThan(simd_distance(expected,SIMD3<Double>(pgVec3d:dst.position)),1e-12)
        }
        XCTAssertTrue(deformed.validate().isValid)
        let baked = try ModifierStackEvaluator.applyThrough(modifierID:twist.id,in:[twist],baseMesh:mesh)
        XCTAssertNotEqual(baked.mesh.meshID,mesh.meshID)
        XCTAssertEqual(baked.mesh.clone(withNewID:mesh.meshID).contentHashHex,deformed.contentHashHex)
        XCTAssertEqual(mesh.contentHashHex,before)
    }

    func testChangingTwistKeepsFullDisplayAndRejectsStalePackets() throws {
        let mesh = grid()
        let empty = DocumentSnapshot.makeEmpty()
        let obj = SceneObject(name:"Twist",collectionID:empty.rootCollectionID,kind:.mesh(.init(meshID:mesh.meshID)))
        let added = try DocumentReducer.apply(command:.addObject(object:obj,mesh:mesh,meshName:"Twist"),
                                              to:empty,selection:.init()).get()
        var doc = added.snapshot
        let evaluator = SceneEvaluator(mode:.differential)
        var hashes = Set<String>()
        for angle in [0.5, 12, -19, 34, 150] {
            var data = try XCTUnwrap(doc.objects[obj.id]?.kind.meshData)
            data.modifiers = [.init(kind:.simpleDeform(mode:.twist,axis:.x,angleDegrees:angle,factor:0.1))]
            doc.objects[obj.id]?.kind = .mesh(data)
            doc.revision += 1
            let packet = evaluator.evaluate(snapshot:doc,frame:0,quality:.full)
            XCTAssertFalse(packet.hasBlockingErrors)
            XCTAssertTrue(packet.stats.replayDifferences.isEmpty)
            XCTAssertEqual(packet.documentRevision,doc.revision)
            let display = try XCTUnwrap(packet.meshes.values.first)
            XCTAssertEqual(display.displayMesh.indexCount,396)
            XCTAssertTrue(hashes.insert(display.evaluatedMeshHash).inserted)
            XCTAssertEqual(display.meshHandle.faces.first?.id,mesh.faces.first?.id)
        }
    }

    func testCertifiedGridStillRejectsCollapsedEdgesAndNonFiniteCoordinates() throws {
        let mesh = grid()
        let original = mesh.contentHashHex
        XCTAssertTrue(pg_mesh_supports_triangle_deform(mesh.rawRef))
        var points = mesh.vertices.map { SIMD3<Double>(pgVec3d:$0.position) }
        XCTAssertNoThrow(try mesh.rebuildingWithPositions(points).get())
        points[1] = points[0]
        XCTAssertThrowsError(try mesh.rebuildingWithPositions(points).get())
        points[1].x = .nan
        XCTAssertThrowsError(try mesh.rebuildingWithPositions(points).get())
        XCTAssertEqual(mesh.contentHashHex,original)
    }

    func testAuthoredSplitNormalsAndPolygonsKeepTheirExistingRebuildPath() throws {
        let normals = [SIMD3<Float>](repeating:[0,1,0],count:3)
        let split = try MeshHandle.buildFromRaw(positions:[[0,0,0],[0,0,1],[1,0,1]],
            faceCornerCounts:[3],faceVertexIndices:[0,1,2],cornerNormals:normals).get().mesh
        XCTAssertFalse(pg_mesh_supports_triangle_deform(split.rawRef))
        let polygon = MeshHandle.cube()
        XCTAssertFalse(pg_mesh_supports_triangle_deform(polygon.rawRef))
        XCTAssertFalse(pg_mesh_supports_triangle_deform(nil))
    }

    func testPolygonFallbackAndTriangleModesStayValid() throws {
        let cube = MeshHandle.cube()
        for mode in [SimpleDeformMode.twist,.bend,.taper] {
            let operation = ModifierSpec(kind:.simpleDeform(mode:mode,axis:.y,angleDegrees:30,factor:0.1))
            let result = ModifierStackEvaluator.evaluate(baseMesh:cube,modifiers:[operation])
            XCTAssertTrue(result.isValid)
            XCTAssertEqual(result.mesh.faceCount,12)
            let repeated = ModifierStackEvaluator.evaluate(baseMesh:result.mesh,modifiers:[operation])
            XCTAssertTrue(repeated.isValid)
            XCTAssertTrue(repeated.mesh.validate().isValid)
        }
    }

    func testDisplaceAndSmoothKeepLayersAndSharpEdges() throws {
        let operations: [ModifierKind] = [
            .displace(strength:0.1,scale:1.7,octaves:3,seed:421),
            .smooth(factor:0.4,iterations:3),
        ]
        for source in [grid(),MeshHandle.cube()] {
            let layered = try source.setEdgeFlags(edgeIDs:source.edges.map(\.id),setFlags:PG_EDGE_SHARP.rawValue).get().mesh
                .addingUVLayer(name:"Text").addingColorLayer(name:"Ink")
            for kind in operations {
                let result = ModifierStackEvaluator.evaluate(baseMesh:layered,modifiers:[ModifierSpec(kind:kind)],quality:.full)
                XCTAssertTrue(result.isValid,"\(kind): \(result.allDiagnostics)")
                XCTAssertEqual(result.mesh.uvLayers,layered.uvLayers)
                XCTAssertEqual(result.mesh.colorLayers,layered.colorLayers)
                XCTAssertGreaterThanOrEqual(result.mesh.edges.filter { $0.flags & PG_EDGE_SHARP.rawValue != 0 }.count,layered.edgeCount)
                XCTAssertFalse(zip(result.mesh.vertices,layered.vertices).allSatisfy { SIMD3<Double>(pgVec3d:$0.position) == SIMD3<Double>(pgVec3d:$1.position) })
                XCTAssertTrue(result.mesh.validate().isValid)
            }
        }
        let marked = MeshHandle.cube(), edges = marked.edges.map(\.id)
        let sharp = try marked.setEdgeFlags(edgeIDs:edges,setFlags:PG_EDGE_SHARP.rawValue).get().mesh
        for kind in operations {
            let result = ModifierStackEvaluator.evaluate(baseMesh:sharp,modifiers:[ModifierSpec(kind:kind)]).mesh
            XCTAssertEqual(result.faceCount,12)
            XCTAssertEqual(result.edges.filter { $0.flags & PG_EDGE_SHARP.rawValue != 0 }.count,edges.count)
        }
    }

    func testDeformingAMarkedMeshRebuildsAuthoredNormals() throws {
        let quad = try MeshHandle.buildFromRaw(positions:[[0,0,0],[0,0,1],[1,0,1],[1,0,0]],faceCornerCounts:[4],
            faceVertexIndices:[0,1,2,3],cornerNormals:Array(repeating:[0,1,0],count:4)).get().mesh
        let marked = try quad.setEdgeFlags(edgeIDs:quad.edges.map(\.id),setFlags:PG_EDGE_SHARP.rawValue).get().mesh
        XCTAssertTrue(marked.corners.contains { $0.flags & PG_CORNER_HAS_SPLIT_NORMAL.rawValue != 0 })
        let result = ModifierStackEvaluator.evaluate(baseMesh:marked,modifiers:[ModifierSpec(kind:.displace(strength:0.3,scale:1.7,octaves:2,seed:1))])
        XCTAssertTrue(result.isValid)
        XCTAssertFalse(result.mesh.corners.contains { $0.flags & PG_CORNER_HAS_SPLIT_NORMAL.rawValue != 0 })
    }

    func testDisplaceAcceptsCoordinatesBeyondTheNoiseLattice() {
        let far = MeshHandle.cube(size:SIMD3(repeating:1e18))
        let result = ModifierStackEvaluator.evaluate(baseMesh:far,modifiers:[ModifierSpec(kind:.displace(strength:1,scale:1000,octaves:8,seed:1))])
        XCTAssertTrue(result.isValid)
    }
}
