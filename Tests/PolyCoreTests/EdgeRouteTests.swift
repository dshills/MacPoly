import PolyCore
import PolyGeometry
import XCTest

final class EdgeRouteTests: XCTestCase {
    private struct Reference: Decodable {
        let name: String
        let points, uvs: [[Double]]
        let faces: [[UInt32]]
        let slots: [UInt32]
        let edge, path, seam: [Int]?
        let ccw: Bool
        let count: Int
        let edges, output: [[Int]]
    }

    private let sharp = UInt32(PG_EDGE_SHARP.rawValue)
    private let seam = UInt32(PG_EDGE_SEAM.rawValue)
    private func edge(_ mesh: MeshHandle, _ a: Int, _ b: Int) throws -> UInt64 {
        let ends = Set([mesh.vertices[a].id, mesh.vertices[b].id])
        return try XCTUnwrap(mesh.edges.first { Set([$0.v0, $0.v1]) == ends }?.id)
    }

    func testBlenderEdgeRotationAndVertexPaths() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/Parity/edge-route.json")
        let data = try JSONDecoder().decode([Reference].self, from: Data(contentsOf: file))
        XCTAssertEqual(data.count, 17)
        for row in data {
            var mesh = try MeshHandle.buildFromRaw(positions: row.points.map { SIMD3($0[0], $0[1], $0[2]) },
                faceCornerCounts: row.faces.map { UInt32($0.count) }, faceVertexIndices: row.faces.flatMap { $0 },
                cornerUVs: row.uvs.map { SIMD2(Float($0[0]), Float($0[1])) }, faceMaterialSlots: row.slots).get().mesh
            if let tagged = row.edge ?? row.seam {
                let id = try edge(mesh, tagged[0], tagged[1])
                mesh = try mesh.setEdgeFlags(edgeIDs: [id], setFlags: seam | sharp).get().mesh
            }
            let result: MeshEditResult
            if let selected = row.edge {
                let id = try edge(mesh, selected[0], selected[1])
                if row.name == "mixed_ccw" {
                    // Both Blender builds join the collinear lower row into a zero-area triangle.
                    let triangle = try XCTUnwrap(row.output.first { $0.count == 16 })
                    XCTAssertEqual([triangle[1], triangle[6], triangle[11]], [0,100000,200000])
                    XCTAssertEqual([triangle[2], triangle[7], triangle[12]], [0,0,0])
                    XCTAssertThrowsError(try mesh.rotateEdges(edgeIDs: [id], counterClockwise: row.ccw).get())
                    continue
                }
                result = try mesh.rotateEdges(edgeIDs: [id], counterClockwise: row.ccw).get()
                XCTAssertEqual(result.remap.deletedEdges, [id])
                XCTAssertEqual(result.remap.edgeRemaps[id], result.remap.createdEdges.first)
            } else {
                let ids = try XCTUnwrap(row.path).map { mesh.vertices[$0].id }
                result = try mesh.connectPath(vertexIDs: ids).get()
            }
            let out = result.mesh
            XCTAssertEqual(out.vertexCount, row.count, row.name)
            var positions = [UInt64: [Int]]()
            for v in out.vertices {
                positions[v.id] = [v.position.x, v.position.y, v.position.z].map { Int(($0 * 100000).rounded()) }
            }
            var edges = [[Int]]()
            for e in out.edges {
                let ends = [try XCTUnwrap(positions[e.v0]), try XCTUnwrap(positions[e.v1])].sorted { $0.lexicographicallyPrecedes($1) }
                edges.append(ends[0] + ends[1] + [e.flags & seam == 0 ? 0 : 1, e.flags & sharp == 0 ? 0 : 1,
                                                 result.remap.selectedResult.contains(e.id) ? 1 : 0])
            }
            XCTAssertEqual(edges.sorted { $0.lexicographicallyPrecedes($1) }, row.edges, row.name)
            var faces = [[Int]]()
            for f in out.faces {
                var corners = [[Int]]()
                for k in 0..<f.cornerCount {
                    let c = out.corners[Int(f.cornerStart + k)]
                    let uv = [c.uv.x, c.uv.y].map { Int((Double($0) * 100000).rounded()) }
                    corners.append(try XCTUnwrap(positions[c.vertexID]) + uv)
                }
                let start = try XCTUnwrap(corners.indices.min { corners[$0].lexicographicallyPrecedes(corners[$1]) })
                let cycle = Array(corners[start...] + corners[..<start])
                faces.append([Int(f.materialSlot)] + cycle.flatMap { $0 })
            }
            XCTAssertEqual(faces.sorted { $0.lexicographicallyPrecedes($1) }, row.output, row.name)
        }
    }
}

extension EdgeRouteTests {
    private func strip(_ width: Int) throws -> MeshHandle {
        var points = [SIMD3<Double>]()
        var indices = [UInt32]()
        for y in 0...1 {
            for x in 0...width { points.append([Double(x), Double(y), 0]) }
        }
        for i in 0..<width { indices += [i,i+1,i+width+2,i+width+1].map(UInt32.init) }
        let uv = indices.map { SIMD2<Float>(Float(points[Int($0)].x), Float(points[Int($0)].y)) }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: width),
            faceVertexIndices: indices, cornerUVs: uv,
            cornerNormals: Array(repeating: [0,0,1], count: indices.count)).get().mesh
    }

    func testRotateTwoDisjointEdgesRemapsAndRejectsBoundaryConflictOrDiscontinuity() throws {
        let base = try strip(4)
        let mesh = try base.setFaceAttributes(faceIDs: [base.faces[1].id], materialSlot: 1).get().mesh
        let ids = [try edge(mesh, 1, 6), try edge(mesh, 3, 8)]
        let rotated = try mesh.rotateEdges(edgeIDs: ids, counterClockwise: true).get()
        let out = rotated.mesh
        XCTAssertEqual(rotated.remap.deletedEdges, ids)
        XCTAssertEqual(rotated.remap.createdEdges, rotated.remap.selectedResult)
        XCTAssertEqual(rotated.remap.edgeRemaps[ids[0]], try edge(out, 2, 5))
        XCTAssertEqual(rotated.remap.edgeRemaps[ids[1]], try edge(out, 4, 7))
        XCTAssertEqual(out.faces.map(\.materialSlot), [0,1,0,0])
        XCTAssertEqual(out.faces.map(\.id), mesh.faces.map(\.id))
        XCTAssertEqual(Set(out.corners.map(\.id)), Set(mesh.corners.map(\.id)))
        XCTAssertEqual(out.contentHashHex, try mesh.rotateEdges(edgeIDs: ids.reversed(), counterClockwise: true).get().mesh.contentHashHex)
        let adjacent = try edge(mesh, 2, 7)
        for invalid in [[], [UInt64.max], [ids[0], ids[0]], [ids[0], adjacent], [try edge(mesh, 0, 1)]] {
            XCTAssertThrowsError(try mesh.rotateEdges(edgeIDs: invalid, counterClockwise: false).get())
        }
        var map = try XCTUnwrap(mesh.uvCoordinates())
        map[1] = [8,9]
        let discontinuous = try mesh.addingUVLayer(name: "Decal", coordinates: map).activatingUVLayer(0)
        XCTAssertThrowsError(try discontinuous.rotateEdges(edgeIDs: [ids[0]], counterClockwise: true).get())
    }

    func testConnectPathInterpolatesInactiveUVColorAndSplitNormalsOnBothSides() throws {
        let base = try strip(2)
        var map = try XCTUnwrap(base.uvCoordinates())
        for i in 4..<8 { map[i].x += 10 }
        let mesh = try base.addingUVLayer(name: "Paint", coordinates: map).activatingUVLayer(0)
            .addingColorLayer(name: "Color", colors: map.map { [$0.x / 16, $0.y, 0, 1] })
        let result = try mesh.connectPath(vertexIDs: [mesh.vertices[0].id, mesh.vertices[5].id]).get()
        XCTAssertEqual(result.remap.createdVertices.count, 1)
        XCTAssertEqual(result.remap.createdFaces.count, 2)
        XCTAssertEqual(result.remap.createdEdges.count, 3)
        XCTAssertEqual(result.remap.selectedResult.count, 2)
        let middle = try XCTUnwrap(result.remap.createdVertices.first)
        let out = result.mesh
        let paint = try XCTUnwrap(out.uvLayers.first { $0.name == "Paint" })
        let uv = try XCTUnwrap(out.uvCoordinates(layerID: paint.id))
        let color = try XCTUnwrap(out.cornerColors())
        let indices = out.corners.indices.filter { out.corners[$0].vertexID == middle }
        XCTAssertEqual(indices.map { uv[$0].x }.sorted(), [1,1,11,11])
        for k in indices {
            XCTAssertEqual(color[k], [uv[k].x / 16, 0.5, 0, 1])
            XCTAssertEqual(out.corners[k].splitNormal.z, 1)
            XCTAssertNotEqual(out.corners[k].flags & UInt32(PG_CORNER_HAS_SPLIT_NORMAL.rawValue), 0)
        }
        XCTAssertTrue(Set(mesh.corners.map(\.id)).isSubset(of: Set(out.corners.map(\.id))))
        XCTAssertEqual(Set(out.corners.map(\.id)).count, out.cornerCount)
    }

    func testPathRejectsCrossingAndDisconnectedWaypoints() throws {
        let base = try strip(1)
        let islands = try base.join(secondary: base, secondaryToPrimary: Transform(translation: [2,0,0]).matrix).get().mesh
        let ids = islands.vertices.map(\.id)
        for invalid in [[], [ids[0]], [ids[0], UInt64.max], [ids[0],ids[0]], [ids[0],ids[4]], [ids[0],ids[3],ids[1],ids[2]]] {
            XCTAssertThrowsError(try islands.connectPath(vertexIDs: invalid).get())
        }
        let long = try strip(256)
        XCTAssertThrowsError(try long.connectPath(vertexIDs: long.vertices.prefix(257).map(\.id)).get())
    }

    @MainActor
    func testOrderedPathBothCagesUndoRedoAndStalePreview() throws {
        var snapshot = DocumentSnapshot.makeEmpty()
        let meshes = [try strip(3), try strip(3)]
        for mesh in meshes {
            let obj = SceneObject(name: "Strip", collectionID: snapshot.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            snapshot.meshes[mesh.meshID] = mesh
            snapshot.objects[obj.id] = obj
            snapshot.objectOrder.append(obj.id)
            snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(obj.id)
        }
        var selection = SelectionState(domain: .vertex, selectedObjectIDs: snapshot.objectOrder, activeObjectID: snapshot.objectOrder.first)
        try selection.beginMeshEditing(in: snapshot)
        var paths = [ObjectID: [UInt64]]()
        for (i, id) in snapshot.objectOrder.enumerated() {
            let order = (i == 0 ? [0,5,2,7] : [0,7]).map { meshes[i].vertices[$0].id }
            paths[id] = order
            var group = MeshComponentSelection()
            group.vertices = Set(order)
            selection.setComponents(group, for: id)
        }
        let route = MeshEditOperation.edgeRoute(.connectPath, paths: paths)
        let registry = CommandRegistry.makeStandard()
        let context = CommandContext(mode: .edit, domain: .vertex, selection: selection)
        XCTAssertTrue(registry.evaluateAvailability(commandID: "model.connectPath", context: context).isEnabled)
        XCTAssertFalse(registry.evaluateAvailability(commandID: "model.rotateEdgeClockwise", context: context).isEnabled)
        XCTAssertThrowsError(try MeshEditOperation.edgeRoute(.connectPath).prepare(label: "Path", snapshot: snapshot, selection: selection))
        XCTAssertThrowsError(try MeshEditOperation.edgeRoute(.rotateClockwise).prepare(label: "Rotate", snapshot: snapshot, selection: selection))
        var locked = snapshot
        locked.objects[snapshot.objectOrder[1]]?.locked = true
        XCTAssertThrowsError(try route.prepare(label: "Path", snapshot: locked, selection: selection))
        let history = TransactionHistory(initialSnapshot: snapshot, initialSelection: selection)
        let stamp = history.request
        try history.beginPreview(label: "Path").get()
        XCTAssertThrowsError(try route.preview(in: history, for: stamp))
        let edit = try route.preview(in: history)
        XCTAssertEqual(edit.remaps.count, 2)
        XCTAssertEqual(history.committedSnapshot, snapshot)
        XCTAssertTrue(history.commitPreview().isCommitted)
        XCTAssertEqual(history.currentSelection.domain, .edge)
        XCTAssertEqual(history.currentSelection.totalComponentCount, 6)
        XCTAssertEqual(try history.undo().get(), "Path")
        XCTAssertEqual(history.committedSnapshot, snapshot)
        XCTAssertFalse(history.accepts(stamp))
        XCTAssertEqual(try history.redo().get(), "Path")
        XCTAssertEqual(history.currentSelection, edit.selection)
    }
}
