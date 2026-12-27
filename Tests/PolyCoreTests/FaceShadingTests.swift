import PolyCore
import PolyAutomation
import PolyGeometry
import XCTest
import simd

final class FaceShadingTests: XCTestCase {
    private func cages(_ meshes: [MeshHandle], domain: ComponentDomain) throws -> (DocumentSnapshot, SelectionState) {
        let root = CollectionID()
        let objects = meshes.map { SceneObject(id: ObjectID(), name: "Cube", collectionID: root,
                                                kind: .mesh(MeshObjectData(meshID: $0.meshID))) }
        let ids = objects.map(\.id)
        let snapshot = DocumentSnapshot(rootCollectionID: root,
            collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: ids)],
            objects: Dictionary(uniqueKeysWithValues: objects.map { ($0.id, $0) }), objectOrder: ids,
            meshes: Dictionary(uniqueKeysWithValues: meshes.map { ($0.meshID, $0) }))
        var selection = SelectionState(domain: domain, selectedObjectIDs: ids, activeObjectID: ids.last)
        try selection.beginMeshEditing(in: snapshot)
        return (snapshot, selection)
    }

    @MainActor
    private func apply(_ action: MeshShadingAction, _ history: TransactionHistory) throws {
        let selection = history.currentSelection
        let edit = try MeshEditOperation.shading(action).prepare(label: action.title,
            snapshot: history.committedSnapshot, selection: selection)
        XCTAssertTrue(edit.remaps.isEmpty)
        XCTAssertTrue(history.commit(command: edit.command).isCommitted)
        XCTAssertEqual(history.currentSelection, selection)
    }

    @MainActor
    func testSmoothAndFlatAcrossTwoCagesUndoOnceAndKeepLayers() throws {
        let meshes = try (0..<2).map { i -> MeshHandle in
            let mesh = MeshHandle.cube()
            return try mesh.setFaceAttributes(faceIDs: [mesh.faces[i].id], materialSlot: 3).get().mesh
                .addingUVLayer(name: "Paint", coordinates: Array(repeating: [0.2, 0.7], count: mesh.cornerCount))
                .addingColorLayer(name: "Tint", colors: Array(repeating: [1, 0, 0, 1], count: mesh.cornerCount))
        }
        var (snapshot, selection) = try cages(meshes, domain: .face)
        for (i, id) in snapshot.objectOrder.enumerated() {
            var group = MeshComponentSelection()
            group.faces = [meshes[i].faces[i].id]
            group.active = group.faces.first
            selection.setComponents(group, for: id)
        }
        let history = TransactionHistory(initialSnapshot: snapshot, initialSelection: selection)
        try apply(.shadeSmooth, history)
        let smooth = history.committedSnapshot
        for (i, base) in meshes.enumerated() {
            let mesh = try XCTUnwrap(smooth.meshes[base.meshID])
            XCTAssertEqual(mesh.faces.filter { $0.flags & UInt32(PG_FACE_SMOOTH.rawValue) != 0 }.map(\.id), [base.faces[i].id])
            XCTAssertEqual(mesh.faces.map(\.materialSlot), base.faces.map(\.materialSlot))
            XCTAssertEqual(mesh.corners.map(\.id), base.corners.map(\.id))
            let paint = try XCTUnwrap(base.uvLayers.first { $0.name == "Paint" })
            let tint = try XCTUnwrap(base.colorLayers.first { $0.name == "Tint" })
            XCTAssertEqual(mesh.uvCoordinates(layerID: paint.id), base.uvCoordinates(layerID: paint.id))
            XCTAssertEqual(mesh.cornerColors(layerID: tint.id), base.cornerColors(layerID: tint.id))
        }
        XCTAssertEqual(try history.undo().get(), "Shade Smooth")
        XCTAssertEqual(history.committedSnapshot, snapshot)
        XCTAssertEqual(try history.redo().get(), "Shade Smooth")
        XCTAssertEqual(history.committedSnapshot, smooth)
        try apply(.shadeFlat, history)
        for base in meshes {
            let mesh = try XCTUnwrap(history.committedSnapshot.meshes[base.meshID])
            XCTAssertEqual(mesh.faces.map(\.flags), base.faces.map(\.flags))
        }
    }

    @MainActor
    func testMarkAndClearSharpSplitOnlySelectedSmoothFanWithoutRemovingSeamOrCrease() throws {
        let cube = MeshHandle.cube()
        let edge = cube.edges[0]
        let fan = cube.faces.filter { face in
            let start = Int(face.cornerStart)
            let vertices = Set(cube.corners[start..<(start + Int(face.cornerCount))].map(\.vertexID))
            return vertices.contains(edge.v0) && vertices.contains(edge.v1)
        }
        XCTAssertEqual(fan.count, 2)
        let flags = UInt32(PG_EDGE_SEAM.rawValue | PG_EDGE_CREASE.rawValue)
        let base = try cube.setFaceAttributes(faceIDs: fan.map(\.id), smooth: true).get().mesh
            .setEdgeFlags(edgeIDs: [edge.id], setFlags: flags).get().mesh
        var (snapshot, selection) = try cages([base], domain: .edge)
        selection.selectedEdgeIDs = [edge.id]
        let history = TransactionHistory(initialSnapshot: snapshot, initialSelection: selection)
        func normals(_ mesh: MeshHandle) throws -> [SIMD3<Double>] {
            let display = try mesh.triangulateDisplay().get().displayMesh
            return try fan.map { face in
                let v = try XCTUnwrap(display.vertices.first { $0.vertexID == edge.v0 && $0.faceID == face.id })
                return SIMD3(Double(v.normal.x), Double(v.normal.y), Double(v.normal.z))
            }
        }
        let before = try normals(base)
        XCTAssertLessThan(simd_distance(before[0], before[1]), 1e-6)
        try apply(.markSharp, history)
        let marked = try XCTUnwrap(history.committedSnapshot.meshes[base.meshID])
        XCTAssertEqual(marked.edges.filter { $0.flags & UInt32(PG_EDGE_SHARP.rawValue) != 0 }.map(\.id), [edge.id])
        let split = try normals(marked)
        for i in fan.indices {
            XCTAssertLessThan(simd_distance(split[i], base.faceNormal(faceID: fan[i].id)), 1e-6)
        }
        XCTAssertGreaterThan(simd_distance(split[0], split[1]), 1)
        try apply(.clearSharp, history)
        let cleared = try XCTUnwrap(history.committedSnapshot.meshes[base.meshID])
        XCTAssertEqual(cleared.findEdge(id: edge.id)?.flags, flags)
        XCTAssertEqual(try normals(cleared), before)
        XCTAssertEqual(try history.undo().get(), "Clear Sharp")
        let restored = try XCTUnwrap(history.committedSnapshot.meshes[base.meshID])
        XCTAssertEqual(try normals(restored), split)
    }

    func testEmptyStaleWrongDomainAndLockedSecondCageRejectBatch() throws {
        let meshes = [MeshHandle.cube(), MeshHandle.cube()]
        var (snapshot, selection) = try cages(meshes, domain: .face)
        func prepare() throws {
            _ = try MeshEditOperation.shading(.shadeSmooth).prepare(label: "Shade Smooth", snapshot: snapshot, selection: selection)
        }
        XCTAssertThrowsError(try prepare())
        selection.selectAllComponents(in: snapshot)
        try prepare()
        selection.domain = .edge
        XCTAssertThrowsError(try prepare())
        selection.domain = .face
        selection.selectedFaceIDs.insert(UInt64.max)
        XCTAssertThrowsError(try prepare())
        selection.selectedFaceIDs.remove(UInt64.max)
        snapshot.objects[snapshot.objectOrder[1]]?.locked = true
        XCTAssertThrowsError(try prepare())
        for mesh in meshes {
            XCTAssertEqual(snapshot.meshes[mesh.meshID]?.faces.map(\.flags), mesh.faces.map(\.flags))
        }
    }

    @MainActor
    func testPaletteCommandsRequireEditableSelectionInMatchingDomain() throws {
        let registry = CommandRegistry.makeStandard()
        for action in MeshShadingAction.allCases {
            XCTAssertTrue(registry.search(query: action.title).contains { $0.id == action.rawValue })
            var (snapshot, selection) = try cages([.cube()], domain: action.domain)
            var context = CommandContext(mode: .edit, domain: action.domain, selection: selection)
            func enabled() -> Bool {
                registry.evaluateAvailability(commandID: action.rawValue, context: context).isEnabled
            }
            XCTAssertFalse(enabled())
            selection.selectAllComponents(in: snapshot)
            context.selection = selection
            XCTAssertTrue(enabled())
            context.domain = .vertex
            XCTAssertFalse(enabled())
            context.domain = action.domain
            context.hasActivePreview = true
            XCTAssertFalse(enabled())
            context.hasActivePreview = false
            context.isReadOnly = true
            XCTAssertFalse(enabled())
        }
    }
}
