import XCTest
import PolyCore

/// Independent indices from Scripts/Parity/topology_selection.py on Blender 5.3.0 and 5.3.1.
final class TopologyQueryTests: XCTestCase {
    private func study() throws -> MeshHandle {
        try MeshHandle.buildFromRaw(
            positions: [[0,0,0],[1,0,0],[1,1,0],[0,1,0],[0,0,1],[1,0,1],[2,0,0],[3,0,0],[2,1,0],[4,4,0]],
            faceCornerCounts: [4,4,3], faceVertexIndices: [0,1,2,3,1,0,4,5,6,7,8]).get().mesh
    }

    private func edgePairs(_ mesh: MeshHandle, _ query: MeshTopologyQuery) throws -> [[Int]] {
        let selected = Set(try mesh.selectTopology(query))
        let lookup = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($0.element.id, $0.offset) })
        return mesh.edges.filter { selected.contains($0.id) }.map {
            [lookup[$0.v0]!,lookup[$0.v1]!].sorted()
        }.sorted { $0.lexicographicallyPrecedes($1) }
    }

    func testNonManifoldBoundaryAndClosedFan() throws {
        let mesh = try study()
        XCTAssertEqual(try edgePairs(mesh,.nonManifold(.edge)),[[0,3],[0,4],[1,2],[1,5],[2,3],[4,5],[6,7],[6,8],[7,8]])
        XCTAssertEqual(try mesh.selectTopology(.nonManifold(.vertex)),mesh.vertices.map(\.id).sorted())
        XCTAssertThrowsError(try mesh.selectTopology(.nonManifold(.face)))
        let cube = MeshHandle.cube(size:[1,1,1])
        XCTAssertEqual(try cube.selectTopology(.nonManifold(.vertex)),[])
        XCTAssertEqual(try cube.selectTopology(.nonManifold(.edge)),[])
    }

    func testTwoClosedShellsSharingOnlyAVertexRemainInspectable() throws {
        let mesh = try MeshHandle.buildFromRaw(
            positions:[[0,0,0],[1,0,0],[0,1,0],[0,0,1],[-1,0,0],[0,-1,0],[0,0,-1]],
            faceCornerCounts:Array(repeating:3,count:8),
            faceVertexIndices:[0,1,2, 0,2,3, 0,3,1, 1,3,2, 0,4,5, 0,5,6, 0,6,4, 4,6,5],
            allowReadOnlyFallback:true).get().mesh
        XCTAssertTrue(mesh.isReadOnlyPreview)
        XCTAssertEqual(try mesh.selectTopology(.nonManifold(.edge)),[])
        XCTAssertEqual(try mesh.selectTopology(.nonManifold(.vertex)),[mesh.vertices[0].id])
    }

    func testLooseInAllDomains() throws {
        let mesh = try study()
        XCTAssertEqual(mesh.vertexCount,10)
        XCTAssertEqual(try mesh.selectTopology(.loose(.vertex)),[try XCTUnwrap(mesh.vertices.last?.id)])
        XCTAssertEqual(try mesh.selectTopology(.loose(.face)),[mesh.faces[2].id])
        XCTAssertEqual(try mesh.selectTopology(.loose(.edge)),[])
    }

    func testFaceSidesComparisons() throws {
        let mesh = try study()
        XCTAssertEqual(try mesh.selectTopology(.faceSides(.equal,4)),mesh.faces.prefix(2).map(\.id).sorted())
        XCTAssertEqual(try mesh.selectTopology(.faceSides(.notEqual,4)),[mesh.faces[2].id])
        XCTAssertEqual(try mesh.selectTopology(.faceSides(.less,4)),[mesh.faces[2].id])
        XCTAssertEqual(try mesh.selectTopology(.faceSides(.greater,4)),[])
        XCTAssertThrowsError(try mesh.selectTopology(.faceSides(.equal,2)))
    }

    func testSharpEdgesStrictDihedral() throws {
        let mesh = try study()
        for degrees in [0.0,30,89,90,91,180] {
            XCTAssertEqual(try edgePairs(mesh,.sharpEdges(radians:degrees * .pi / 180)),degrees < 90 ? [[0,1]] : [])
        }
        for invalid in [Double.nan, -Double.infinity, -1, 4] {
            XCTAssertThrowsError(try mesh.selectTopology(.sharpEdges(radians:invalid)))
        }
    }

    func testMultiCageReplacementExtensionAndAtomicFailure() throws {
        var scene = DocumentSnapshot.makeEmpty()
        for mesh in [try study(),MeshHandle.cube(size:[1,1,1])] {
            let item = SceneObject(name:"Sheet",collectionID:scene.rootCollectionID,kind:.mesh(.init(meshID:mesh.meshID)))
            scene.meshes[mesh.meshID] = mesh
            scene.objects[item.id] = item
            scene.objectOrder.append(item.id)
        }
        var s = SelectionState(mode:.edit,domain:.vertex,selectedObjectIDs:scene.objectOrder,
                               activeObjectID:scene.objectOrder.first,selectedVertexIDs:[123])
        try s.selectTopology(.faceSides(.equal,4),in:scene)
        XCTAssertTrue(s.selectedVertexIDs.isEmpty)
        XCTAssertEqual(s.totalComponentCount,8)
        try s.selectTopology(.loose(.face),in:scene,extend:true)
        XCTAssertEqual(s.totalComponentCount,9)
        let original = s
        scene.objects.removeValue(forKey:scene.objectOrder[1])
        XCTAssertThrowsError(try s.selectTopology(.nonManifold(.edge),in:scene))
        XCTAssertEqual(s,original)
    }
}
