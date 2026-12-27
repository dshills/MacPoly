import PolyCore
import PolyAutomation
import PolyGeometry
import XCTest

final class VertexDissolveTests: XCTestCase {
    private struct Case: Decodable {
        var label: String
        var positions: [SIMD3<Double>]
        var faces: [[Int]]
        var selected: [Int]
        var vertices: [Int]
        var output: [[Int]]
        var edges: Int
        var after: [Int]

        func makeMesh() throws -> MeshHandle {
            try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: faces.map { UInt32($0.count) },
                faceVertexIndices: faces.flatMap { $0.map(UInt32.init) }).get().mesh
        }
    }

    private func references() throws -> [Case] {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Parity/vertex-dissolve.json")
        return try JSONDecoder().decode([Case].self, from: Data(contentsOf: path))
    }

    private func canonical(_ faces: [[Int]]) -> [[Int]] {
        // Preserve winding. Only face order and the cyclic starting point are irrelevant.
        faces.map { face -> [Int] in
            let start = face.firstIndex(of: face.min()!)!
            return Array(face[start...] + face[..<start])
        }.sorted { $0.lexicographicallyPrecedes($1) }
    }

    func testDefaultBlenderDissolve() throws {
        let rows = try references()
        XCTAssertEqual(rows.count, 14)
        for row in rows {
            let mesh = try row.makeMesh()
            let ids = row.selected.map { mesh.vertices[$0].id }
            let result: MeshEditResult
            do { result = try mesh.dissolveVertices(vertexIDs: ids) }
            catch { XCTFail("\(row.label) failed with \(error)"); continue }
            let output = result.mesh
            XCTAssertTrue(output.validate().isValid)
            XCTAssertEqual(output.meshID, mesh.meshID)
            XCTAssertEqual(try mesh.dissolveVertices(vertexIDs: ids.reversed()).mesh, output, row.label)
            XCTAssertEqual(Set(result.remap.deletedVertices), Set(ids), row.label)
            XCTAssertEqual(result.remap.selectedResult, row.after.map { mesh.vertices[$0].id }, row.label)
            XCTAssertEqual(output.edgeCount, row.edges, row.label)
            XCTAssertEqual(output.vertices.map(\.id), row.vertices.map { mesh.vertices[$0].id }, row.label)
            for (i, index) in row.vertices.enumerated() {
                let p = output.vertices[i].position
                XCTAssertEqual(SIMD3(p.x, p.y, p.z), row.positions[index], row.label)
            }
            let lookup = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
            let faces = output.faces.map { f in
                (0..<f.cornerCount).map { k in lookup[output.corners[Int(f.cornerStart+k)].vertexID]! }
            }
            XCTAssertEqual(canonical(faces), canonical(row.output), row.label)
            XCTAssertEqual(Set(result.remap.deletedFaces), Set(result.remap.faceRemaps.keys))
            XCTAssertEqual(Set(result.remap.createdFaces), Set(result.remap.faceRemaps.values))
            XCTAssertEqual(Set(result.remap.createdEdges), Set(result.remap.edgeRemaps.values))
            XCTAssertTrue(Set(result.remap.edgeRemaps.keys).isSubset(of: Set(result.remap.deletedEdges)))
            if row.label == "chain" { XCTAssertEqual(result.remap.edgeRemaps.count, 3) }
            if row.label == "twoSided" { XCTAssertEqual(result.remap.edgeRemaps.count, 2) }
            XCTAssertEqual(Set(mesh.edges.map(\.id)).subtracting(output.edges.map(\.id)), Set(result.remap.deletedEdges))
            XCTAssertEqual(Set(output.edges.map(\.id)).subtracting(mesh.edges.map(\.id)), Set(result.remap.createdEdges))
        }
    }

    private func patch(split: Bool = false) throws -> MeshHandle {
        let sample = try XCTUnwrap(references().first { $0.label == "grid" })
        let indices = sample.faces.flatMap { $0 }
        let uvs = indices.map { SIMD2<Float>(Float(sample.positions[$0].x)/2, Float(sample.positions[$0].y)/2) }
        var normals = [SIMD3<Float>](repeating: [0,0,1], count: indices.count)
        if split { normals[2] = [0,1,0] }
        return try MeshHandle.buildFromRaw(positions: sample.positions,
            faceCornerCounts: [4,4,4,4], faceVertexIndices: indices.map(UInt32.init), cornerUVs: uvs,
            cornerNormals: normals).get().mesh
    }

    func testProtectSeamsPinsAndDiscontinuousLayers() throws {
        let base = try patch()
        let center = base.vertices[4].id
        let spoke = try XCTUnwrap(base.edges.first { $0.v0 == center || $0.v1 == center })
        func blocked(_ source: MeshHandle, _ reason: String) throws {
            let data = try source.encodeMPMesh().get()
            XCTAssertThrowsError(try source.dissolveVertices(vertexIDs: [source.vertices[4].id])) { error in
                XCTAssertTrue(error.localizedDescription.contains(reason), error.localizedDescription)
            }
            XCTAssertEqual(try source.encodeMPMesh().get(), data)
        }
        for flag in [PG_EDGE_SEAM, PG_EDGE_SHARP, PG_EDGE_CREASE] {
            try blocked(base.setEdgeFlags(edgeIDs: [spoke.id], setFlags: UInt32(flag.rawValue)).get().mesh, "seam")
        }
        try blocked(base.setFaceAttributes(faceIDs: [base.faces[0].id], smooth: true).get().mesh, "shading")
        try blocked(base.setFaceAttributes(faceIDs: [base.faces[0].id], materialSlot: 2).get().mesh, "materials")
        try blocked(patch(split: true), "shading")
        let pinned = try base.uvSetPins(cornerIDs: [base.corners[2].id], pinned: true).get().mesh
        try blocked(pinned, "pinned")
        let pinMaps = try pinned.addingUVLayer(name: "Second", coordinates: XCTUnwrap(base.uvCoordinates()))
        let inactivePin = try pinMaps.activatingUVLayer(XCTUnwrap(pinMaps.uvLayers.last?.id))
        XCTAssertEqual(inactivePin.corners[2].flags & UInt32(PG_CORNER_UV_PINNED.rawValue), 0)
        try blocked(inactivePin, "pinned")
        var map = try XCTUnwrap(base.uvCoordinates())
        map[1] = [7,8]
        let seam = try base.addingUVLayer(name: "Other", coordinates: map)
        try blocked(seam, "UV")
        try blocked(seam.activatingUVLayer(XCTUnwrap(seam.uvLayers.last?.id)), "UV")
        var color = [SIMD4<Float>](repeating: [0,0,0,1], count: base.cornerCount)
        color[2] = [0.1,0.2,0.3,1]
        try blocked(base.addingColorLayer(name: "Color", colors: color), "color")
    }

    func testPreserveSurvivingSamplesAndRoundTrip() throws {
        let base = try patch()
        let map = try XCTUnwrap(base.uvCoordinates())
        let color = map.map { SIMD4<Float>($0.x, $0.y, 0.2, 1) }
        let source = try base.setFaceAttributes(faceIDs: base.faces.map(\.id), smooth: true, materialSlot: 3).get().mesh
            .uvSetPins(cornerIDs: [base.corners[0].id], pinned: true).get().mesh
            .addingUVLayer(name: "Other", coordinates: map.map { $0 * 3 })
            .addingColorLayer(name: "Tint", colors: color)
            .setEdgeFlags(edgeIDs: [base.corners[0].edgeID], setFlags: UInt32(PG_EDGE_SEAM.rawValue)).get().mesh
            .invertMask().get()
        let out = try source.dissolveVertices(vertexIDs: [source.vertices[4].id]).mesh
        XCTAssertTrue(out.vertices.allSatisfy { $0.mask == 1 })
        XCTAssertEqual(out.faces[0].materialSlot, 3)
        XCTAssertEqual(out.faces[0].flags, UInt32(PG_FACE_SMOOTH.rawValue))
        XCTAssertEqual(out.edges.first { $0.id == base.corners[0].edgeID }?.flags, UInt32(PG_EDGE_SEAM.rawValue))
        XCTAssertEqual(source.uvLayers, out.uvLayers)
        XCTAssertEqual(source.colorLayers, out.colorLayers)
        for (k, corner) in out.corners.enumerated() {
            let old = try XCTUnwrap(source.corners.firstIndex { $0.id == corner.id })
            XCTAssertEqual(source.corners[old].flags, corner.flags)
            XCTAssertEqual(source.corners[old].splitNormal.z, corner.splitNormal.z)
            XCTAssertEqual(out.cornerColors()?[k], color[old])
            for layer in source.uvLayers {
                XCTAssertEqual(out.uvCoordinates(layerID: layer.id)?[k], source.uvCoordinates(layerID: layer.id)?[old])
            }
        }
        XCTAssertEqual(try MeshHandle.decodeMPMesh(data: out.encodeMPMesh().get()).get().mesh, out)
    }

    func testInvalidSelectionsAndRefusal() throws {
        let base = try patch()
        let id = base.vertices[4].id
        let bytes = try base.encodeMPMesh().get()
        for ids: [UInt64] in [[], [id,id], [.max], base.vertices.map(\.id)] {
            XCTAssertThrowsError(try base.dissolveVertices(vertexIDs: ids))
        }
        XCTAssertThrowsError(try base.dissolveVertices(vertexIDs: [id], broker: ResourceBroker(limits: .init(cpuScratchBytes: 1))))
        let quad = MeshHandle.plane()
        XCTAssertThrowsError(try quad.dissolveVertices(vertexIDs: quad.vertices.prefix(2).map(\.id)))
        XCTAssertEqual(try base.encodeMPMesh().get(), bytes)
    }

    @MainActor
    func testAtomicEditAndSelection() throws {
        var scene = DocumentSnapshot.makeEmpty()
        var selection = SelectionState(mode: .edit, domain: .vertex)
        for _ in 0..<2 {
            let mesh = try patch()
            let obj = SceneObject(name: "Grid", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            scene.meshes[mesh.meshID] = mesh
            scene.objects[obj.id] = obj
            scene.objectOrder.append(obj.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(obj.id)
            selection.selectedObjectIDs.append(obj.id)
            if selection.activeObjectID == nil { selection.activeObjectID = obj.id }
            var group = MeshComponentSelection()
            group.vertices = [mesh.vertices[4].id]
            selection.setComponents(group, for: obj.id)
        }
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: selection)
        let op = MeshEditOperation.dissolveVertices
        let label = "Dissolve Vertices"
        let registry = CommandRegistry.makeStandard()
        let context = CommandContext(mode: .edit, domain: .vertex, selection: selection)
        XCTAssertEqual(registry.evaluateAvailability(commandID: "model.dissolveVertices", context: context), .enabled)
        var wrong = selection
        wrong.domain = .edge
        XCTAssertThrowsError(try op.prepare(label: label, snapshot: scene, selection: wrong))
        let last = try XCTUnwrap(scene.objects[scene.objectOrder.last!]?.kind.meshData?.meshID)
        let mesh = try XCTUnwrap(scene.meshes[last])
        var unsafe = scene
        unsafe.meshes[last] = try mesh.uvSetPins(cornerIDs: [mesh.corners[2].id], pinned: true).get().mesh
        XCTAssertThrowsError(try op.prepare(label: label, snapshot: unsafe, selection: selection))
        XCTAssertEqual(unsafe.meshes.values.map(\.faceCount), [4,4])
        let result = try op.prepare(label: label, snapshot: scene, selection: selection)
        XCTAssertTrue(history.commit(command: result.command).isCommitted)
        XCTAssertEqual(history.currentSelection.domain, .vertex)
        XCTAssertEqual(history.currentSelection.totalComponentCount, 0)
        let after = history.committedSnapshot
        XCTAssertEqual(after.meshes.values.map(\.faceCount), [1,1])
        XCTAssertEqual(try history.undo().get(), label)
        XCTAssertEqual(history.committedSnapshot, scene)
        XCTAssertEqual(history.currentSelection, selection)
        XCTAssertEqual(try history.redo().get(), label)
        XCTAssertEqual(history.committedSnapshot, after)
        XCTAssertEqual(history.currentSelection, result.selection)
    }
}
