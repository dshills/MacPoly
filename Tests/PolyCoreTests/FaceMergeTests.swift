import PolyCore
import PolyAutomation
import PolyGeometry
import XCTest

final class FaceMergeTests: XCTestCase {
    private let uv: [SIMD2<Float>] = [[0,0], [1,0], [1,1], [0,0], [1,1], [0,1]]

    private func square(slot: UInt32 = 0, height: Double = 0, top: Double = 1) throws -> MeshHandle {
        try MeshHandle.buildFromRaw(
            positions: [[0,0,0], [1,0,0], [1,1,0], [0,top,height]],
            faceCornerCounts: [3,3], faceVertexIndices: [0,1,2, 0,2,3],
            cornerUVs: uv, faceMaterialSlots: [0,slot]).get().mesh
    }

    private func merge(_ mesh: MeshHandle, _ settings: FaceMergeSettings = .init(.trianglesToQuads)) throws -> MeshEditResult {
        try mesh.mergeFaces(faceIDs: mesh.faces.map(\.id), settings: settings).get()
    }

    func testRegionDropsOnlyInteriorVertexAndRemapsSelectedFaces() throws {
        var points: [SIMD3<Double>] = []
        for y in 0...2 { for x in 0...2 { points.append([Double(x), Double(y), 0]) } }
        points.append([7,8,9]) // Pre-existing loose vertex.
        let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [4,4,4,4],
            faceVertexIndices: [0,1,4,3, 1,2,5,4, 3,4,7,6, 4,5,8,7]).get().mesh
        let result = try merge(mesh, .init(.dissolveFaces))
        let out = result.mesh
        XCTAssertEqual(out.vertexCount, 9)
        XCTAssertEqual(out.edgeCount, 8)
        XCTAssertEqual(out.faceCount, 1)
        XCTAssertEqual(out.cornerCount, 8)
        XCTAssertEqual(out.faces[0].cornerCount, 8)
        XCTAssertEqual(out.faceArea(faceID: out.faces[0].id), 4, accuracy: 1e-8)
        XCTAssertEqual(out.faceNormal(faceID: out.faces[0].id), [0,0,1])
        XCTAssertEqual(try out.triangulateDisplay().get().displayMesh.indexCount, 18)
        XCTAssertNotNil(out.findVertex(id: mesh.vertices[9].id))
        XCTAssertEqual(result.remap.deletedVertices, [mesh.vertices[4].id])
        XCTAssertEqual(result.remap.deletedEdges.count, 4)
        XCTAssertEqual(result.remap.deletedFaces, mesh.faces.map(\.id))
        XCTAssertEqual(result.remap.createdFaces, [out.faces[0].id])
        XCTAssertEqual(result.remap.selectedResult, [out.faces[0].id])
        for f in mesh.faces { XCTAssertEqual(result.remap.faceRemaps[f.id], out.faces[0].id) }
    }

    func testTrianglePairKeepsBoundaryIDsEveryLayerAndUnmatchedSelection() throws {
        let triangles = try MeshHandle.plane(segX: 2, segZ: 1).commitTriangulate().get().mesh
        let map = try XCTUnwrap(triangles.uvCoordinates())
        let colors = map.map { SIMD4<Float>($0.x, $0.y, 1, 1) }
        let layers = try triangles.addingUVLayer(name: "Paint", coordinates: map.map { $0 * 2 })
            .addingColorLayer(name: "Tint", colors: colors)
        let paint = try XCTUnwrap(layers.uvLayers.first { $0.name == "Paint" })
        let tint = try XCTUnwrap(layers.colorLayers.first { $0.name == "Tint" })
        let ids = layers.faces.map(\.id)
        let out = try merge(layers).mesh
        XCTAssertEqual(out.faces.map(\.cornerCount), [4,4])
        XCTAssertEqual(out.contentHashHex, try layers.mergeFaces(faceIDs: ids.reversed(),
            settings: .init(.trianglesToQuads)).get().mesh.contentHashHex)
        let uvOut = try XCTUnwrap(out.uvCoordinates(layerID: paint.id))
        let colorsOut = try XCTUnwrap(out.cornerColors(layerID: tint.id))
        for (k, c) in out.corners.enumerated() {
            let old = try XCTUnwrap(layers.corners.firstIndex { $0.id == c.id })
            XCTAssertEqual(layers.corners[old].vertexID, c.vertexID)
            XCTAssertEqual(layers.corners[old].edgeID, c.edgeID)
            XCTAssertEqual(uvOut[k], map[old] * 2)
            XCTAssertEqual(colorsOut[k], colors[old])
        }
        var settings = FaceMergeSettings(.trianglesToQuads)
        settings.deselectJoined = true
        let partial = try layers.mergeFaces(faceIDs: Array(ids.prefix(3)), settings: settings).get()
        XCTAssertEqual(partial.mesh.faceCount, 3)
        XCTAssertEqual(partial.remap.selectedResult, [ids[2]])
        XCTAssertNotNil(partial.mesh.findFace(id: ids[3]))
    }

    func testBoundaryControlsWorkIndependentlyIncludingInactiveUVAndColor() throws {
        let mesh = try square()
        let diagonal = mesh.corners[2].edgeID
        var shifted = uv
        shifted[3] = [4,5]
        var colors = [SIMD4<Float>](repeating: [1,0,0,1], count: 6)
        colors[4] = [0,1,0,1]
        func check(_ source: MeshHandle, _ flag: WritableKeyPath<FaceMergeSettings, Bool>) throws {
            for mode in FaceMergeMode.allCases {
                var settings = FaceMergeSettings(mode)
                let blocked = try merge(source, settings)
                XCTAssertEqual(blocked.mesh.contentHashHex, source.contentHashHex)
                XCTAssertTrue(blocked.remap.deletedEdges.isEmpty)
                settings[keyPath: flag] = false
                let merged = try merge(source, settings)
                XCTAssertEqual(merged.mesh.faceCount, 1)
                XCTAssertEqual(merged.mesh.faces[0].materialSlot, source.faces[mode == .trianglesToQuads ? 1 : 0].materialSlot)
            }
        }
        try check(square(slot: 2), \.compareMaterials)
        try check(mesh.addingUVLayer(name: "Other", coordinates: shifted).activatingUVLayer(0), \.compareUVs)
        try check(mesh.addingColorLayer(name: "Tint", colors: colors), \.compareColors)
        try check(mesh.setEdgeFlags(edgeIDs: [diagonal], setFlags: UInt32(PG_EDGE_SEAM.rawValue)).get().mesh, \.compareSeams)
        try check(mesh.setEdgeFlags(edgeIDs: [diagonal], setFlags: UInt32(PG_EDGE_SHARP.rawValue)).get().mesh, \.compareSharp)
        try check(mesh.setEdgeFlags(edgeIDs: [diagonal], setFlags: UInt32(PG_EDGE_CREASE.rawValue)).get().mesh, \.compareSharp)
        try check(mesh.setFaceAttributes(faceIDs: [mesh.faces[0].id], smooth: true).get().mesh, \.compareSharp)
    }

    func testAnglesAndSelectionControlPairing() throws {
        let folded = try square(height: 0.5)
        var settings = FaceMergeSettings(.trianglesToQuads)
        settings.faceAngleDegrees = 20
        XCTAssertEqual(try merge(folded, settings).mesh.faceCount, 2)
        settings.faceAngleDegrees = 40
        XCTAssertEqual(try merge(folded, settings).mesh.faceCount, 1)
        let skew = try square(top: 0.5)
        settings.shapeAngleDegrees = 20
        XCTAssertEqual(try merge(skew, settings).mesh.faceCount, 2)
        settings.shapeAngleDegrees = 30
        XCTAssertEqual(try merge(skew, settings).mesh.faceCount, 1)
        let partial = try skew.mergeFaces(faceIDs: [skew.faces[0].id], settings: settings).get()
        XCTAssertTrue(partial.remap.createdFaces.isEmpty)
        for invalid in [-1, 181, Double.nan, Double.infinity] {
            settings.faceAngleDegrees = invalid
            XCTAssertThrowsError(try merge(skew, settings))
        }
        XCTAssertThrowsError(try skew.mergeFaces(faceIDs: [UInt64.max], settings: .init(.dissolveFaces)).get())
    }

    func testHoledOrInternallyProtectedRegionIsNeverSilentlyFilled() throws {
        let mesh = MeshHandle.plane(segX: 3, segZ: 3)
        let ids = mesh.faces.filter { $0.id != mesh.faces[4].id }.map(\.id)
        XCTAssertThrowsError(try mesh.mergeFaces(faceIDs: ids, settings: .init(.dissolveFaces)).get())
        let inside = mesh.corners[Int(mesh.faces[4].cornerStart)].edgeID
        let protected = try mesh.setEdgeFlags(edgeIDs: [inside], setFlags: UInt32(PG_EDGE_SEAM.rawValue)).get().mesh
        XCTAssertThrowsError(try merge(protected, .init(.dissolveFaces)))
        XCTAssertEqual(protected.faceCount, 9)
    }

    @MainActor
    func testMultipleCagesRemapSelectionsAndUndoOnce() throws {
        let meshes = [try square(), try square()]
        var snapshot = DocumentSnapshot.makeEmpty()
        for mesh in meshes {
            let obj = SceneObject(name: "Patch", collectionID: snapshot.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            snapshot.meshes[mesh.meshID] = mesh
            snapshot.objects[obj.id] = obj
            snapshot.objectOrder.append(obj.id)
            snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(obj.id)
        }
        var selection = SelectionState(domain: .face, selectedObjectIDs: snapshot.objectOrder, activeObjectID: snapshot.objectOrder.first)
        try selection.beginMeshEditing(in: snapshot)
        let operation = MeshEditOperation.mergeFaces(.init(.trianglesToQuads))
        XCTAssertThrowsError(try operation.prepare(label: "Join", snapshot: snapshot, selection: selection))
        selection.selectAllComponents(in: snapshot)
        let registry = CommandRegistry.makeStandard()
        for mode in FaceMergeMode.allCases {
            let context = CommandContext(mode: .edit, domain: .face, selection: selection)
            XCTAssertEqual(registry.evaluateAvailability(commandID: mode.rawValue, context: context), .enabled)
        }
        let edit = try operation.prepare(label: "Join", snapshot: snapshot, selection: selection)
        let history = TransactionHistory(initialSnapshot: snapshot, initialSelection: selection)
        XCTAssertTrue(history.commit(command: edit.command).isCommitted)
        XCTAssertEqual(history.currentSelection.totalComponentCount, 2)
        for id in snapshot.objectOrder {
            let remap = try XCTUnwrap(edit.remaps[id])
            XCTAssertEqual(history.currentSelection.components(for: id).faces, Set(remap.createdFaces))
        }
        XCTAssertEqual(try history.undo().get(), "Join")
        XCTAssertEqual(history.committedSnapshot, snapshot)
        XCTAssertEqual(history.currentSelection, selection)
        XCTAssertEqual(try history.redo().get(), "Join")
        XCTAssertEqual(history.currentSelection, edit.selection)
    }
}

extension FaceMergeTests {
    private struct Reference: Decodable {
        struct Options: Decodable {
            let face_threshold, shape_threshold: Double?
            let deselect_joined, seam, sharp, uvs, materials: Bool?
        }
        struct Face: Decodable, Equatable {
            let material: UInt32
            let selected: Bool
            let corners: [[Double]]
        }
        let name, boundary: String
        let points, uvs: [[Double]]
        let faces: [[UInt32]]
        let selected: [Int]
        let dissolve: Bool
        let options: Options
        let count: Int
        let edges: [[Int]]
        let output: [Face]
    }

    func testBlenderCornerCyclesMaterialsUVSelectionAndEdges() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/Parity/face-merge.json")
        let data = try JSONDecoder().decode([Reference].self, from: Data(contentsOf: file))
        XCTAssertEqual(data.count, 18)
        for item in data {
            var slots = [UInt32](repeating: 0, count: item.faces.count)
            if item.boundary == "materials" { slots[1] = 1 }
            let points = item.points.map { SIMD3<Double>($0[0], $0[1], $0[2]) }
            var mesh = try MeshHandle.buildFromRaw(positions: points,
                faceCornerCounts: item.faces.map { UInt32($0.count) }, faceVertexIndices: item.faces.flatMap { $0 },
                cornerUVs: item.uvs.map { SIMD2<Float>(Float($0[0]),Float($0[1])) },
                faceMaterialSlots: slots).get().mesh
            let seam = UInt32(PG_EDGE_SEAM.rawValue), sharp = UInt32(PG_EDGE_SHARP.rawValue)
            if item.boundary == "seam" || item.boundary == "sharp" {
                mesh = try mesh.setEdgeFlags(edgeIDs: [mesh.corners[2].edgeID],
                    setFlags: item.boundary == "seam" ? seam : sharp).get().mesh
            }
            var settings = FaceMergeSettings(item.dissolve ? .dissolveFaces : .trianglesToQuads)
            settings.compareUVs = item.options.uvs ?? true
            settings.compareMaterials = item.options.materials ?? true
            settings.compareSeams = item.options.seam ?? true
            settings.compareSharp = item.options.sharp ?? true
            settings.deselectJoined = item.options.deselect_joined ?? false
            if let angle = item.options.face_threshold { settings.faceAngleDegrees = angle * 180 / .pi }
            if let angle = item.options.shape_threshold { settings.shapeAngleDegrees = angle * 180 / .pi }
            let result = try mesh.mergeFaces(faceIDs: item.selected.map { mesh.faces[$0].id }, settings: settings).get()
            let out = result.mesh
            XCTAssertEqual(out.vertexCount, item.count, item.name)
            var indices = [UInt64: Int]()
            for v in out.vertices {
                let position = SIMD3(v.position.x, v.position.y, v.position.z)
                indices[v.id] = try XCTUnwrap(points.firstIndex(of: position), item.name)
            }
            var edges = [[Int]]()
            for edge in out.edges {
                let ends = [try XCTUnwrap(indices[edge.v0]), try XCTUnwrap(indices[edge.v1])].sorted()
                edges.append(ends + [edge.flags & seam != 0 ? 1 : 0, edge.flags & sharp != 0 ? 1 : 0])
            }
            XCTAssertEqual(edges.sorted { $0.lexicographicallyPrecedes($1) }, item.edges, item.name)
            var output = [Reference.Face]()
            for face in out.faces {
                var corners = [[Double]]()
                for k in 0..<face.cornerCount {
                    let c = out.corners[Int(face.cornerStart + k)]
                    corners.append([Double(try XCTUnwrap(indices[c.vertexID])), Double(c.uv.x), Double(c.uv.y)])
                }
                let minCorner = try XCTUnwrap(corners.indices.min { corners[$0][0] < corners[$1][0] })
                let loop = Array(corners[minCorner...] + corners[..<minCorner])
                output.append(.init(material: face.materialSlot, selected: result.remap.selectedResult.contains(face.id), corners: loop))
            }
            output.sort {
                $0.corners.flatMap { $0 }.lexicographicallyPrecedes($1.corners.flatMap { $0 })
            }
            XCTAssertEqual(output, item.output, item.name)
        }
    }
}
