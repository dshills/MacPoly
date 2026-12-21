import PolyCore
import XCTest
import simd

final class MeshSlideTests: XCTestCase {
    private func grid() throws -> MeshHandle {
        var mesh = try MeshHandle.plane(width: 4, depth: 4, segX: 4, segZ: 4).invertMask().get()
        mesh = try mesh.setEdgeFlags(edgeIDs: [mesh.edges[0].id], setFlags: 7).get().mesh
        mesh = try mesh.uvSetPins(cornerIDs: [mesh.corners[0].id], pinned: true).get().mesh
        mesh = try mesh.addingUVLayer(name: "Paint", coordinates: (0..<mesh.cornerCount).map { [Float($0), 0.5] })
        return try mesh.addingColorLayer(name: "Tint", colors: (0..<mesh.cornerCount).map { [0, 1, Float($0)/64, 1] })
    }

    private func checkAttributes(_ mesh: MeshHandle, _ source: MeshHandle) throws {
        XCTAssertTrue(mesh.validate().isValid)
        XCTAssertEqual(mesh.meshID, source.meshID)
        XCTAssertEqual(mesh.vertices.map(\.id), source.vertices.map(\.id))
        XCTAssertEqual(mesh.vertices.map(\.mask), source.vertices.map(\.mask))
        XCTAssertEqual(mesh.edges.map(\.flags), source.edges.map(\.flags))
        XCTAssertEqual(mesh.corners.map(\.flags), source.corners.map(\.flags))
        XCTAssertEqual(mesh.corners.map(\.id), source.corners.map(\.id))
        XCTAssertEqual(mesh.uvLayers, source.uvLayers)
        for layer in source.uvLayers {
            XCTAssertEqual(mesh.uvCoordinates(layerID: layer.id), source.uvCoordinates(layerID: layer.id))
        }
        XCTAssertEqual(mesh.cornerColors(), source.cornerColors())
        let bytes = try mesh.encodeMPMesh().get()
        XCTAssertEqual(try MeshHandle.decodeMPMesh(data: bytes).get().mesh.encodeMPMesh().get(), bytes)
    }

    func testVertexSlideUsesChosenIncidentEdgeAndKeepsLayers() throws {
        let mesh = try grid()
        let center = try XCTUnwrap(mesh.vertices.first { $0.position.x == 0 && $0.position.z == 0 }).id
        let targets = mesh.slideNeighbors(vertexID: center)
        XCTAssertEqual(targets, targets.sorted())
        XCTAssertEqual(targets.count, 4)
        for (i, target) in targets.enumerated() {
            let edit = try mesh.slideVertices(vertexIDs: [center], factor: 0.375, neighborIndex: i)
            XCTAssertEqual(edit.remap.selectedResult, [center])
            let end = SIMD3<Double>(pgVec3d: try XCTUnwrap(mesh.findVertex(id: target)).position)
            let moved = SIMD3<Double>(pgVec3d: try XCTUnwrap(edit.mesh.findVertex(id: center)).position)
            XCTAssertEqual(moved, end * 0.375)
            try checkAttributes(edit.mesh, mesh)
        }
        let pair = [center, targets[0]]
        XCTAssertFalse(mesh.slideNeighbors(vertexID: center, excluding: Set(pair)).contains(targets[0]))
        XCTAssertEqual(mesh.slideNeighborCount(vertexIDs: Set(pair)), 3)
        let edit = try mesh.slideVertices(vertexIDs: pair, factor: 0.1, neighborIndex: 2)
        XCTAssertEqual(try mesh.slideVertices(vertexIDs: pair.reversed(), factor: 0.1, neighborIndex: 2).mesh, edit.mesh)
        XCTAssertThrowsError(try mesh.slideVertices(vertexIDs: pair, factor: 0.1, neighborIndex: 3))
        XCTAssertEqual(mesh.slideNeighborCount(vertexIDs: Set(targets + [center])), 0)
    }

    func testVertexSlideRefusesInvertedFacesAndInvalidTargets() throws {
        let mesh = try MeshHandle.buildFromRaw(positions: [[0,0,0],[1,0,0],[0,1,0],[4,-1,0]],
            faceCornerCounts: [3,3], faceVertexIndices: [0,1,2, 0,3,1]).get().mesh
        let before = try mesh.encodeMPMesh().get()
        let id = mesh.vertices[0].id
        let rail = try XCTUnwrap(mesh.slideNeighbors(vertexID: id).firstIndex(of: mesh.vertices[3].id))
        XCTAssertThrowsError(try mesh.slideVertices(vertexIDs: [id], factor: 0.5, neighborIndex: rail))
        for factor in [-0.1, .nan, .infinity, 1] {
            XCTAssertThrowsError(try mesh.slideVertices(vertexIDs: [id], factor: factor))
        }
        for ids in [[], [id, id], [UInt64.max], mesh.vertices.map(\.id)] {
            XCTAssertThrowsError(try mesh.slideVertices(vertexIDs: ids, factor: 0.25))
        }
        XCTAssertEqual(try mesh.encodeMPMesh().get(), before)
    }

    func testDisjointEdgeStripsResolveTogetherAndKeepSingleStripDirection() throws {
        let mesh = try grid()
        let positions = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, $0.position) })
        func row(_ z: Double) -> [UInt64] {
            mesh.edges.filter { positions[$0.v0]?.z == z && positions[$0.v1]?.z == z }.map(\.id)
        }
        let a = row(-1), b = row(1)
        XCTAssertEqual(a.count, 4)
        XCTAssertEqual(b.count, 4)
        for f in [-0.25, 0.25] {
            let edit = try mesh.slideEdgeStrips(edgeIDs: (a + b).reversed(), factor: f)
            let first = try mesh.slideEdges(edgeIDs: a, factor: f).get()
            let both = try first.mesh.slideEdges(edgeIDs: b, factor: f).get()
            XCTAssertEqual(edit.mesh, both.mesh)
            XCTAssertEqual(edit.remap.selectedResult, (a + b).sorted())
            try checkAttributes(edit.mesh, mesh)
        }
        // An adjacent strip cannot also be a stationary rail.
        XCTAssertThrowsError(try mesh.slideEdgeStrips(edgeIDs: a + row(0), factor: 0.25))
        XCTAssertThrowsError(try mesh.slideEdgeStrips(edgeIDs: mesh.edges.map(\.id), factor: 0.25))
    }

    func testOpenChainAndClosedLoopSlideInOneOperation() throws {
        let cube = MeshHandle.cube(size: [2,2,2])
        let loop = try cube.loopCut(startEdgeID: cube.edges[0].id).get()
        let plane = MeshHandle.plane(width: 2, depth: 2, segX: 2, segZ: 2)
        let mesh = try loop.mesh.join(secondary: plane, secondaryToPrimary: Transform(translation: [5,0,0]).matrix).get().mesh
        let positions = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, $0.position) })
        let chain = mesh.edges.filter { edge in
            guard let a = positions[edge.v0], let b = positions[edge.v1] else { return false }
            return a.x > 3 && b.x > 3 && a.z == 0 && b.z == 0
        }.map(\.id)
        XCTAssertEqual(chain.count, 2)
        let selected = loop.remap.selectedResult + chain
        let slid = try mesh.slideEdgeStrips(edgeIDs: selected, factor: 0.3)
        let expected = try mesh.slideEdges(edgeIDs: chain, factor: 0.3).get().mesh
            .slideEdges(edgeIDs: loop.remap.selectedResult, factor: 0.3).get().mesh
        XCTAssertEqual(slid.mesh, expected)
        XCTAssertEqual(slid.remap.selectedResult, selected.sorted())
    }

    @MainActor
    func testVertexSlidePreviewReplacesPriorValueAndUndoesOnce() throws {
        let scene = DocumentSnapshot.makeDefault()
        var selection = scene.defaultInitialSelection
        try selection.beginMeshEditing(in: scene)
        selection.domain = .vertex
        let object = try XCTUnwrap(selection.activeObjectID)
        let mesh = try XCTUnwrap(scene.objects[object]?.kind.meshData.flatMap { scene.meshes[$0.meshID] })
        let id = mesh.vertices[0].id
        selection.selectedVertexIDs = [id]
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: selection)
        try history.beginPreview(label: "Vertex Slide").get()
        _ = try MeshEditOperation.vertexSlide(factor: 0.1, neighborIndex: 0).preview(in: history)
        let result = try MeshEditOperation.vertexSlide(factor: 0.25, neighborIndex: 1).preview(in: history)
        XCTAssertEqual(result.selection.selectedVertexIDs, [id])
        XCTAssertTrue(history.commitPreview().isCommitted)
        let expected = try mesh.slideVertices(vertexIDs: [id], factor: 0.25, neighborIndex: 1)
        XCTAssertEqual(history.committedSnapshot.meshes[mesh.meshID], expected.mesh)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.meshes[mesh.meshID], expected.mesh)
    }
}
