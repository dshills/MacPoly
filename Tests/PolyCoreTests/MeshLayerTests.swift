import XCTest
import PolyCore

final class MeshLayerTests: XCTestCase {
    func testQ15LegacyMeshMigrationRoundTripWithNamedLayers() throws {
        let original = MeshHandle.plane(width: 4, depth: 3, segX: 2, segZ: 3)
        let legacy = try original.encodeMPMesh().get()
        XCTAssertEqual(legacy[4], 1)
        let restored = try MeshHandle.decodeMPMesh(data: legacy).get().mesh
        XCTAssertEqual(restored.uvLayers.map(\.name), ["UVMap"])
        XCTAssertFalse(restored.hasCustomLayers)
        XCTAssertEqual(try restored.encodeMPMesh().get(), legacy)
        let active = try XCTUnwrap(restored.uvCoordinates())
        let translated = active.map { $0 + SIMD2<Float>(1, 1) }
        let colors = active.map { SIMD4<Float>($0.x, $0.y, 0.47, 0.61) }
        let named = try restored.addingUVLayer(name: "Détail", coordinates: translated)
            .addingColorLayer(name: "Tint", colors: colors)
            .settingRenderUVLayer(1)
            .movingLayer(1, to: 0)
        XCTAssertTrue(named.hasCustomLayers)
        XCTAssertEqual(named.uvLayers.map(\.id), [1,0])
        XCTAssertEqual(named.uvCoordinates(), translated)
        XCTAssertEqual(named.uvCoordinates(layerID: 0), active)
        XCTAssertEqual(named.cornerColors(), colors)
        XCTAssertNotEqual(restored.contentHashHex, named.contentHashHex)
        let encoded = try named.encodeMPMesh().get()
        XCTAssertEqual(encoded[4], 2)
        let copy = try MeshHandle.decodeMPMesh(data: encoded).get().mesh
        XCTAssertEqual(copy.contentHashHex, named.contentHashHex)
        XCTAssertEqual(copy.uvLayers, named.uvLayers)
        XCTAssertEqual(copy.cornerColors(), colors)
        XCTAssertEqual(try copy.encodeMPMesh().get(), encoded)
        let display = try copy.triangulateDisplay().get().displayMesh
        XCTAssertEqual(display.vertices.map { SIMD2($0.uv.x, $0.uv.y) }, translated)
        XCTAssertEqual(copy.corners.map { SIMD2($0.uv.x, $0.uv.y) }, active)
        let renamed = try copy.renamingLayer(1, name: "Baked")
        XCTAssertEqual(renamed.uvCoordinates(layerID: 1), translated)
        XCTAssertNotEqual(copy.contentHashHex, renamed.contentHashHex)
        let changed = try renamed.removingLayer(1).addingUVLayer(name: "Next")
        XCTAssertEqual(changed.uvLayers.map(\.id), [0,2])
        XCTAssertEqual(changed.renderUVLayerID, 0)
        XCTAssertNil(changed.uvCoordinates(layerID: 1))
    }

    func testQ15PerLayerPinsAndHashing() throws {
        let mesh = MeshHandle.cube(size: SIMD3(repeating: 2))
        let uv = try XCTUnwrap(mesh.uvCoordinates())
        let pin = mesh.corners[1].id
        let pinned = try mesh.uvSetPins(cornerIDs: [pin], pinned: true).get().mesh
        let layers = try pinned.addingUVLayer(name: "Bake", coordinates: uv)
        let bake = try layers.activatingUVLayer(1)
        XCTAssertNotEqual(bake.corners[1].flags, pinned.corners[1].flags)
        let shifted = uv.map { $0 + SIMD2<Float>(0.25, 0.5) }
        let edited = try bake.replacingUVLayer(1, coordinates: shifted)
        let again = try MeshHandle.decodeMPMesh(data: edited.encodeMPMesh().get()).get().mesh.activatingUVLayer(0)
        XCTAssertEqual(again.corners[1].flags, pinned.corners[1].flags)
        XCTAssertEqual(again.uvCoordinates(), uv)
        XCTAssertEqual(again.uvCoordinates(layerID: 1), shifted)
        XCTAssertNotEqual(again.contentHashHex, layers.contentHashHex)
        let copy = try again.activatingUVLayer(1).activatingUVLayer(0)
        XCTAssertEqual(copy.contentHashHex, again.contentHashHex)
        XCTAssertEqual(copy.clone(withNewID: MeshID()).uvCoordinates(layerID: 1), shifted)
        XCTAssertThrowsError(try copy.addingUVLayer(name: "Bake"))
        XCTAssertThrowsError(try copy.movingLayer(1, to: -1))
        XCTAssertThrowsError(try mesh.removingLayer(0))
        XCTAssertThrowsError(try mesh.addingColorLayer(name: "Bad", colors: []))
        XCTAssertThrowsError(try copy.replacingUVLayer(0, coordinates: Array(repeating: SIMD2(.nan,0), count: mesh.cornerCount)))
    }

    func testQ15CorruptLayerMetadataIsRejected() throws {
        let layered = try MeshHandle.cube(size: SIMD3(repeating: 1)).addingUVLayer(name: "Lightmap")
        let bytes = try layered.encodeMPMesh().get()
        let offset = bytes[176..<184].enumerated().reduce(0) { $0 | Int($1.element) << ($1.offset * 8) }
        for (i, b) in [(4,1), (offset,63), (offset+8,99), (offset+20,255), (offset+24,0xff)] {
            var bad = bytes
            bad[i] = UInt8(b)
            XCTAssertThrowsError(try MeshHandle.decodeMPMesh(data: bad, allowReadOnlyFallback: true).get())
        }
        XCTAssertThrowsError(try MeshHandle.decodeMPMesh(data: bytes.dropLast(12)).get())
    }

    func testQ15SeamAwareTransferThroughTopologyChanges() throws {
        let original = MeshHandle.cube(size: SIMD3(repeating: 2))
        let alt = (0..<original.cornerCount).map { SIMD2<Float>(Float($0)/16, Float($0 % 3)/8) }
        let colors = alt.map { SIMD4<Float>($0.x, $0.y, 0.5, 1) }
        let mesh = try original.addingUVLayer(name: "Bake", coordinates: alt).addingColorLayer(name: "Tint", colors: colors)
        let active = try mesh.activatingUVLayer(1)
        for operation: (MeshHandle) throws -> MeshHandle in [
            { try $0.applyMirror(axis: .x, weldCenter: false, weldTolerance: 0.001, bisect: false).get().mesh },
            { try $0.applyArray(count: 3, offset: SIMD3(3,0,0), rotationDegrees: .zero, scale: SIMD3(-1,1,1)).get().mesh },
            { try $0.applySubdivide(levels: 2, preserveBoundaries: true).get().mesh },
            { try $0.commitTriangulate().get().mesh }
        ] {
            let produced = try operation(mesh)
            let expected = try operation(active)
            let uv = try XCTUnwrap(produced.uvCoordinates(layerID: 1))
            XCTAssertEqual(uv.count, produced.cornerCount)
            XCTAssertEqual(uv, expected.uvCoordinates(layerID: 1))
            XCTAssertEqual(produced.cornerColors(), uv.map { SIMD4<Float>($0.x, $0.y, 0.5, 1) })
            XCTAssertEqual(try MeshHandle.decodeMPMesh(data: produced.encodeMPMesh().get()).get().mesh, produced)
        }
    }

    func testQ15UndoRedoAndLayerLossGuard() throws {
        let doc = DocumentSnapshot.makeDefault(name: "Maps")
        let mesh = try XCTUnwrap(doc.meshes.values.first)
        let history = TransactionHistory(initialSnapshot: doc)
        let copy = try mesh.addingUVLayer(name: "Bake")
        XCTAssertTrue(history.commit(command: .replaceMesh(meshID: mesh.meshID, newMesh: copy, label: "Add UV")).isCommitted)
        XCTAssertEqual(history.committedSnapshot.meshes[mesh.meshID], copy)
        XCTAssertFalse(history.commit(command: .replaceMesh(meshID: mesh.meshID, newMesh: mesh, label: "Drop attributes")).isCommitted)
        XCTAssertEqual(history.committedSnapshot.meshes[mesh.meshID], copy)
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.meshes[mesh.meshID], mesh)
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot.meshes[mesh.meshID], copy)
    }

    func testQ15PackPreservesPinsAndFourPixelMargins() throws {
        var positions: [SIMD3<Double>] = []
        var uv: [SIMD2<Float>] = []
        for i in 0..<4 {
            let x = Double(i)*3
            positions += [SIMD3(x,0,0), SIMD3(x,0,1), SIMD3(x+1,0,1), SIMD3(x+1,0,0)]
            let width: Float = i == 0 ? 0.14 : (i == 2 ? 0.4 : 0.75)
            let height: Float = i == 0 ? 0.18 : (i == 2 ? 0.84 : 0.36)
            uv += [SIMD2(0.1,0.1), SIMD2(0.1,height), SIMD2(width,height), SIMD2(width,0.1)]
        }
        let source = try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: [4,4,4,4],
                                                 faceVertexIndices: Array(0..<16), cornerUVs: uv).get().mesh
        let pinned = try source.addingUVLayer(name: "Bake").activatingUVLayer(1)
            .uvSetPins(cornerIDs: [source.corners[0].id], pinned: true).get().mesh
        let packed = try pinned.uvPackIslands(textureSize: 2048, paddingPixels: 4).get().mesh
        let islands = try packed.uvGetIslands().get()
        XCTAssertEqual(islands.count, 4)
        XCTAssertEqual(islands.filter(\.pinned).count, 1)
        XCTAssertEqual(try XCTUnwrap(packed.uvCoordinates(layerID: 1)).prefix(4), uv.prefix(4))
        XCTAssertEqual(packed.uvCoordinates(layerID: 0), uv)
        XCTAssertTrue(try packed.uvAnalyze().get().overlappingFaces.isEmpty)
        for (i, a) in islands.enumerated() {
            for axis in 0..<2 {
                XCTAssertGreaterThanOrEqual(a.minUV[axis]*2048, 4)
                XCTAssertGreaterThanOrEqual((1-a.maxUV[axis])*2048, 4)
            }
            for b in islands.dropFirst(i+1) {
                let dx = max(a.minUV.x-b.maxUV.x, b.minUV.x-a.maxUV.x)
                let dy = max(a.minUV.y-b.maxUV.y, b.minUV.y-a.maxUV.y)
                XCTAssertGreaterThanOrEqual(max(dx,dy)*2048, 4)
            }
        }
    }
}

final class UVCanvasSelectionTests: XCTestCase {
    private func strip() throws -> MeshHandle {
        try MeshHandle.buildFromRaw(
            positions: [SIMD3(0,0,0), SIMD3(0,0,1), SIMD3(1,0,1), SIMD3(1,0,0), SIMD3(2,0,1), SIMD3(2,0,0)],
            faceCornerCounts: [4, 4], faceVertexIndices: [0,1,2,3, 3,2,4,5],
            cornerUVs: [SIMD2(0,0), SIMD2(0,1), SIMD2(0.5,1), SIMD2(0.5,0),
                        SIMD2(0.5,0), SIMD2(0.5,1), SIMD2(1,1), SIMD2(1,0)]
        ).get().mesh
    }

    func testIslandStopsAtSeamsAndSplitsOnEditMap() throws {
        let m = try strip()
        let seed = m.corners[0].id
        let linked = try m.linkedUVSelection(cornerIDs: [seed])
        XCTAssertEqual(linked.faces, Set(m.faces.map(\.id)))
        XCTAssertEqual(linked.corners, Set(m.corners.map(\.id)))
        let seam = try m.setEdgeFlags(edgeIDs: [m.corners[2].edgeID], setFlags: 1 << 1).get().mesh
        XCTAssertEqual(try seam.linkedUVSelection(cornerIDs: [seed]).faces, [m.faces[0].id])
        var uv = try XCTUnwrap(m.uvCoordinates())
        for i in 4..<8 { uv[i].x += 1 }
        let edited = try m.addingUVLayer(name: "Tiles", coordinates: uv).activatingUVLayer(1)
        XCTAssertEqual(try edited.linkedUVSelection(faceIDs: [m.faces[1].id]).corners, Set(m.corners[4...].map(\.id)))
        XCTAssertEqual(try edited.linkedUVSelection(faceIDs: [m.faces[1].id], cornerIDs: [seed]).faces, linked.faces)
        XCTAssertThrowsError(try edited.linkedUVSelection(faceIDs: [m.faces[1].id, .max]))
        XCTAssertThrowsError(try edited.linkedUVSelection())
        XCTAssertEqual(try edited.activatingUVLayer(0).linkedUVSelection(cornerIDs: [seed]), linked)
    }

    func testPointFaceAndIslandPickWithShift() throws {
        let m = try strip()
        let hit = SIMD2<Float>(0.49, 0.005)
        XCTAssertNil(try m.uvPick(at: hit, mode: .point, radius: 0.001))
        XCTAssertNil(try m.uvPick(at: SIMD2(2,2), mode: .island, radius: 0))
        let point = try XCTUnwrap(m.uvPick(at: hit, mode: .point, radius: 0.02))
        XCTAssertEqual(point.corners, [m.corners[3].id, m.corners[4].id])
        let seam = try m.setEdgeFlags(edgeIDs: [m.corners[2].edgeID], setFlags: 1 << 1).get().mesh
        XCTAssertEqual(try seam.uvPick(at: hit, mode: .point, radius: 0.02)?.corners, [m.corners[3].id])
        let face = try XCTUnwrap(m.uvPick(at: SIMD2(0.8,0.4), mode: .face, radius: 0))
        let island = try XCTUnwrap(m.uvPick(at: SIMD2(0.8,0.4), mode: .island, radius: 0))
        var sel = SelectionState(selectedFaceIDs: [m.faces[0].id])
        sel.selectUV(face, on: m, additive: true)
        XCTAssertEqual(sel.selectedCornerIDs, island.corners)
        sel.selectUV(face, on: m, additive: true)
        XCTAssertEqual(sel.selectedFaceIDs, [m.faces[0].id])
        sel.selectUV(island, on: m, additive: true)
        XCTAssertEqual(sel.selectedFaceIDs, island.faces)
        sel.selectUV(island, on: m, additive: true)
        XCTAssertTrue(sel.selectedCornerIDs.isEmpty)
        XCTAssertNil(sel.activeElementID)
        sel.selectUV(face, on: m, additive: false)
        sel.selectUV(point, on: m, additive: true)
        XCTAssertTrue(sel.selectedFaceIDs.isEmpty)
        XCTAssertEqual(sel.selectedCornerIDs, point.corners)
    }

    func testFlipAndAlignPreservePinsRenderLayerAndUntouchedCorners() throws {
        let base = try strip()
        let ids = base.corners.map(\.id)
        let uv = try XCTUnwrap(base.uvCoordinates())
        let mesh = try base.addingUVLayer(name: "Work").activatingUVLayer(1)
            .uvSetPins(cornerIDs: [ids[0]], pinned: true).get().mesh
        let first = Set(ids.prefix(4))
        let flipped = try mesh.transformingUVSelection(.flipU, cornerIDs: first)
        XCTAssertEqual(flipped.uvCoordinates(), uv)
        XCTAssertEqual(flipped.corners[0].flags, mesh.corners[0].flags)
        XCTAssertEqual(flipped.corners[0].uv.x, 0.5)
        XCTAssertEqual(flipped.corners[4].uv.x, 0.5)
        XCTAssertEqual(try flipped.transformingUVSelection(.flipU, cornerIDs: first), mesh)
        XCTAssertEqual(try mesh.transformingUVSelection(.flipV, cornerIDs: first).uvCoordinates(layerID: 1)?[0].y, 1)
        let pair: Set = [ids[0], ids[2]]
        let aligned = try mesh.transformingUVSelection(.alignU, cornerIDs: pair)
        XCTAssertEqual(aligned.corners[0].uv.x, 0.25)
        XCTAssertEqual(aligned.corners[2].uv.x, 0.25)
        XCTAssertEqual(aligned.corners[2].uv.y, 1)
        XCTAssertEqual(try mesh.transformingUVSelection(.alignV, cornerIDs: pair).uvCoordinates(layerID: 1)?[2].y, 0.5)
        XCTAssertThrowsError(try mesh.transformingUVSelection(.alignU, cornerIDs: first))
        XCTAssertThrowsError(try mesh.transformingUVSelection(.flipV, cornerIDs: []))
        XCTAssertThrowsError(try mesh.transformingUVSelection(.flipV, cornerIDs: [ids[0], ids[2], .max]))
    }

    func testIslandFlipIsOneUndoStep() throws {
        let doc = DocumentSnapshot.makeDefault()
        let m = try XCTUnwrap(doc.meshes.values.first)
        let history = TransactionHistory(initialSnapshot: doc)
        let island = try m.linkedUVSelection(faceIDs: [m.faces[0].id])
        let flipped = try m.transformingUVSelection(.flipV, cornerIDs: island.corners)
        XCTAssertNotEqual(m, flipped)
        XCTAssertTrue(history.commit(command: .replaceMesh(meshID: m.meshID, newMesh: flipped, label: "Flip V")).isCommitted)
        XCTAssertEqual(history.undoCount, 1)
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.meshes[m.meshID], m)
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot.meshes[m.meshID], flipped)
    }
}
