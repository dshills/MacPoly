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

extension MeshLayerTests {
    func testTransformsAndWindingRemapEveryCornerLayer() throws {
        let raw = MeshHandle.cube()
        let pinned = try raw.uvSetPins(cornerIDs: [raw.corners[0].id, raw.corners[9].id], pinned: true).get().mesh
        let uv = (0..<raw.cornerCount).map { SIMD2<Float>(Float($0) / 24, 0.5) }
        let mesh = try pinned.addingUVLayer(name: "Detail", coordinates: uv)
            .addingColorLayer(name: "Tint", colors: uv.map { [$0.x, $0.y, 0.1, 1] })
            .settingRenderUVLayer(1)
        let initial = mesh.contentHashHex
        let indices = Dictionary(uniqueKeysWithValues: mesh.corners.enumerated().map { ($1.id, $0) })
        let reflected = try mesh.applyTransform(Transform(scale: [-1, 2, 3]).matrix).get().mesh
        let flipped = try mesh.flipNormals().get().mesh
        for edit in [reflected, flipped, try flipped.recalculateNormals().get().mesh,
                     try mesh.applyTransform(Transform(scale: [1, 2, 3]).matrix).get().mesh] {
            XCTAssertTrue(edit.validate().isValid)
            XCTAssertEqual(edit.uvLayers, mesh.uvLayers)
            XCTAssertEqual(edit.colorLayers, mesh.colorLayers)
            let order = try edit.corners.map { try XCTUnwrap(indices[$0.id]) }
            for layer in mesh.uvLayers {
                let samples = try XCTUnwrap(mesh.uvCoordinates(layerID: layer.id))
                XCTAssertEqual(edit.uvCoordinates(layerID: layer.id), order.map { samples[$0] })
            }
            let tint = try XCTUnwrap(mesh.cornerColors())
            XCTAssertEqual(edit.cornerColors(), order.map { tint[$0] })
            XCTAssertEqual(edit.corners.map(\.flags), order.map { mesh.corners[$0].flags })
            XCTAssertEqual(try MeshHandle.decodeMPMesh(data: edit.encodeMPMesh().get()).get().mesh, edit)
        }
        XCTAssertEqual(mesh.contentHashHex, initial)
    }

    func testWarpedQuadKeepsLayersAcrossNewDiagonal() throws {
        let base = MeshHandle.plane()
        let mesh = try base.addingUVLayer(name: "Decal", coordinates: [[2,1],[3,1],[3,2],[2,2]])
            .addingColorLayer(name: "RGBA", colors: [[1,0,0,1],[0,1,0,1],[0,0,1,1],[1,1,0,1]])
        let original = Dictionary(uniqueKeysWithValues: mesh.corners.enumerated().map { ($1.vertexID, $0) })
        let warped = try mesh.transformVertices(vertexIDs: [mesh.vertices[0].id],
            transform: Transform(translation: [0,0.25,0]).matrix, pivot: .zero).get().mesh
        XCTAssertEqual(warped.faceCount, 2)
        let order = try warped.corners.map { try XCTUnwrap(original[$0.vertexID]) }
        let uv = try XCTUnwrap(mesh.uvCoordinates(layerID: 1)), tint = try XCTUnwrap(mesh.cornerColors())
        XCTAssertEqual(warped.uvCoordinates(layerID: 1), order.map { uv[$0] })
        XCTAssertEqual(warped.cornerColors(), order.map { tint[$0] })
    }
}

extension MeshLayerTests {
    func testLayeredExtrudeAndInsetCarryMappedCapsAndSampleWallColors() throws {
        // The adjacent faces deliberately disagree at their two shared vertices.
        let raw = try MeshHandle.buildFromRaw(
            positions: [[0,0,0],[1,0,0],[2,0,0],[0,1,0],[1,1,0],[2,1,0],[8,9,10]],
            faceCornerCounts: [4,4], faceVertexIndices: [0,1,4,3,1,2,5,4],
            cornerUVs: [[0,0],[1,0],[1,1],[0,1],[2,0],[3,0],[3,1],[2,1]], faceMaterialSlots: [2,3]
        ).get().mesh
        let tint = (0..<8).map { SIMD4<Float>(Float($0)/8, 0, 0.25, 1) }
        let uv = try XCTUnwrap(raw.uvCoordinates()).map { $0 + SIMD2<Float>(2,3) }
        let marked = try raw.setEdgeFlags(edgeIDs: [raw.corners[1].edgeID], setFlags: 1).get().mesh
        let base = try marked.uvSetPins(cornerIDs: [marked.corners[0].id], pinned: true).get().mesh
        let mesh = try base.addingUVLayer(name: "Decal", coordinates: uv)
            .addingColorLayer(name: "Tint", colors: tint)
            .addingColorLayer(name: "Other", colors: Array(tint.reversed()))
            .activatingUVLayer(1).settingRenderUVLayer(0)
            .uvSetPins(cornerIDs: [base.corners[4].id], pinned: true).get().mesh
        let before = mesh.contentHashHex
        let ids = mesh.faces.map(\.id)
        for result in [try mesh.extrudeRegion(faceIDs: ids, distance: -0.4).get(),
                       try mesh.insetFaces(faceIDs: ids, thickness: 0.1, depth: 0.05).get()] {
            let out = result.mesh
            XCTAssertTrue(out.validate().isValid)
            XCTAssertEqual(out.uvLayers, mesh.uvLayers)
            XCTAssertEqual(out.colorLayers, mesh.colorLayers)
            XCTAssertEqual(try out.selectTopology(.loose(.vertex)), try mesh.selectTopology(.loose(.vertex)))
            XCTAssertEqual(out.faceCount, 8)
            XCTAssertEqual(out.corners.prefix(8).map(\.id), mesh.corners.map(\.id))
            XCTAssertEqual(out.findEdge(id: out.corners[1].edgeID)?.flags, 1)
            for layer in mesh.uvLayers {
                let old = try mesh.activatingUVLayer(layer.id)
                let new = try out.activatingUVLayer(layer.id)
                XCTAssertEqual(new.corners.prefix(8).map(\.flags), old.corners.map(\.flags))
                XCTAssertTrue(new.corners.dropFirst(8).allSatisfy { $0.flags == 0 })
                let data = try XCTUnwrap(new.uvCoordinates(layerID: layer.id))
                XCTAssertEqual(Array(data.prefix(8)), old.uvCoordinates(layerID: layer.id))
                for start in stride(from: 8, to: data.count, by: 4) {
                    let u = data[start+1] - data[start], v = data[start+3] - data[start]
                    XCTAssertGreaterThan(u.x * v.y - u.y * v.x, 0)
                }
            }
            for layer in mesh.colorLayers {
                let input = try XCTUnwrap(mesh.cornerColors(layerID: layer.id))
                let output = try XCTUnwrap(out.cornerColors(layerID: layer.id))
                XCTAssertEqual(Array(output.prefix(8)), input)
                for wall in out.faces.dropFirst(2) {
                    let start = Int(wall.cornerStart)
                    let vertex = out.corners[start].vertexID
                    let face = try XCTUnwrap(mesh.faces.first { $0.materialSlot == wall.materialSlot })
                    let offset = Int(face.cornerStart)
                    let k = try XCTUnwrap((0..<4).first { mesh.corners[offset+$0].vertexID == vertex })
                    let a = input[offset+k], b = input[offset+(k+1)%4]
                    XCTAssertEqual(Array(output[start..<(start+4)]), [a,b,b,a])
                }
            }
            XCTAssertEqual(try MeshHandle.decodeMPMesh(data: out.encodeMPMesh().get()).get().mesh, out)
        }
        XCTAssertEqual(mesh.contentHashHex, before)
    }

    @MainActor func testLayeredRegionEditsCommitAndUndo() throws {
        var doc = DocumentSnapshot.makeDefault()
        let source = try XCTUnwrap(doc.meshes.values.first)
        let mesh = try source.addingUVLayer(name: "Atlas").addingColorLayer(name: "Ink")
        doc.meshes[mesh.meshID] = mesh
        var selection = doc.defaultInitialSelection
        selection.mode = .edit
        selection.domain = .face
        selection.selectedFaceIDs = [mesh.faces[0].id]
        let history = TransactionHistory(initialSnapshot: doc, initialSelection: selection)
        for edit in [MeshEditOperation.extrude(distance: 0.25), .inset(thickness: 0.05, depth: 0)] {
            let output = try edit.prepare(label: "Layered edit", snapshot: doc, selection: selection)
            XCTAssertTrue(history.commit(command: output.command).isCommitted)
            XCTAssertEqual(history.undoCount, 1)
            let edited = history.currentSnapshot.semanticHash()
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), doc.semanticHash())
            _ = try history.redo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), edited)
            _ = try history.undo().get()
        }
    }
}

extension MeshLayerTests {
    func testLoopCutInterpolatesPerFaceAtSeamsAndPreservesPins() throws {
        // The two sides share positions along x=1 but have different map offsets.
        let mesh = try MeshHandle.buildFromRaw(
            positions: [[0,0,0],[1,0,0],[1,1,0],[0,1,0],[2,0,0],[2,1,0],[8,9,0]],
            faceCornerCounts: [4,4], faceVertexIndices: [0,1,2,3, 1,4,5,2],
            cornerUVs: [[0,0],[1,0],[1,1],[0,1], [2,0],[3,0],[3,1],[2,1]],
            faceMaterialSlots: [1,2]
        ).get().mesh
        let seam = mesh.corners[1].edgeID
        let detail = (0..<8).map { i in SIMD2<Float>(i < 4 ? 4 : 7, Float((i%4)/2)) }
        let tint = detail.map { SIMD4<Float>($0.x/8, $0.y, 0.25, 1 - $0.y) }
        let first = try mesh.setEdgeFlags(edgeIDs: [seam], setFlags: 2).get().mesh
            .uvSetPins(cornerIDs: [mesh.corners[1].id], pinned: true).get().mesh
            .addingUVLayer(name: "Lightmap", coordinates: detail)
            .addingColorLayer(name: "Paint", colors: tint)
            .activatingUVLayer(1)
        let source = try first.uvSetPins(cornerIDs: [first.corners[7].id], pinned: true).get().mesh
        let result = try source.loopCut(startEdgeID: seam, cutCount: 2, slide: 0.5).get()
        let cut = result.mesh
        XCTAssertTrue(cut.validate().isValid)
        XCTAssertEqual(cut.faceCount, 6)
        XCTAssertEqual(cut.vertexCount, 13)
        XCTAssertEqual(cut.edges.filter { $0.flags & 2 != 0 }.count, 3)
        XCTAssertEqual(cut.uvLayers, source.uvLayers)
        XCTAssertEqual(cut.colorLayers, source.colorLayers)
        XCTAssertEqual(try cut.selectTopology(.loose(.vertex)), try source.selectTopology(.loose(.vertex)))
        let original = try cut.activatingUVLayer(0)
        let tintAfter = try XCTUnwrap(cut.cornerColors())
        let positions = Dictionary(uniqueKeysWithValues: cut.vertices.map { ($0.id, $0.position) })
        for face in cut.faces {
            let left = face.materialSlot == 1
            for i in Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount) {
                let c = cut.corners[i]
                let p = try XCTUnwrap(positions[c.vertexID])
                XCTAssertEqual(c.uv.x, left ? 4 : 7)
                XCTAssertEqual(c.uv.y, Float(p.y), accuracy: 1e-6)
                XCTAssertEqual(original.corners[i].uv.x, Float(p.x) + (left ? 0 : 1))
                XCTAssertEqual(original.corners[i].uv.y, Float(p.y), accuracy: 1e-6)
                XCTAssertEqual(tintAfter[i].x, c.uv.x/8)
                XCTAssertEqual(tintAfter[i].y, Float(p.y), accuracy: 1e-6)
                XCTAssertEqual(tintAfter[i].w, Float(1-p.y), accuracy: 1e-6)
                XCTAssertEqual(c.flags & 4 != 0, !left && p.x == 1 && p.y == 1)
                XCTAssertEqual(original.corners[i].flags & 4 != 0, left && p.x == 1 && p.y == 0)
            }
        }
        XCTAssertEqual(try MeshHandle.decodeMPMesh(data: cut.encodeMPMesh().get()).get().mesh, cut)
    }

    func testLoopCutInterpolatesTriangulatedEndFaces() throws {
        let mesh = try MeshHandle.buildFromRaw(
            positions: [[0,0,0],[1,0,0],[1,1,0],[0,1,0],[0,2,0]],
            faceCornerCounts: [4,3], faceVertexIndices: [0,1,2,3, 3,2,4],
            faceMaterialSlots: [0,1]
        ).get().mesh
        let uv: [SIMD2<Float>] = [[0,0],[1,0],[1,1],[0,1], [5,1],[6,1],[5,2]]
        let meshWithMaps = try mesh.addingUVLayer(name: "Bake", coordinates: uv)
            .addingColorLayer(name: "Mask", colors: uv.map { SIMD4($0.x/8, 0, 0, 1) })
        let result = try meshWithMaps.loopCut(startEdgeID: mesh.corners[0].edgeID, cutCount: 2, slide: -0.5).get().mesh
        XCTAssertTrue(result.validate().isValid)
        let triangles = result.faces.filter { $0.materialSlot == 1 }
        XCTAssertEqual(triangles.count, 3)
        let map = try XCTUnwrap(result.uvCoordinates(layerID: 1))
        let color = try XCTUnwrap(result.cornerColors())
        for f in triangles {
            XCTAssertEqual(f.cornerCount, 3)
            for i in Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount) {
                let p = try XCTUnwrap(result.findVertex(id: result.corners[i].vertexID)).position
                XCTAssertEqual(map[i].x, Float(p.x) + 5, accuracy: 1e-6)
                XCTAssertEqual(color[i].x, Float(p.x+5)/8, accuracy: 1e-6)
            }
        }
    }
}

extension MeshLayerTests {
    func testBevelPreservesIndependentPinsAndInterpolatesCornerColors() throws {
        let base = MeshHandle.cube()
        let uv = (0..<base.cornerCount).map { SIMD2<Float>(Float($0), Float($0)/24) }
        let colors = (0..<base.cornerCount).map { SIMD4<Float>(Float($0),0.5,0.6,1) }
        let ink = SIMD4<Float>(0.1,0.3,0.2,0.9)
        let mesh = try base.uvSetPins(cornerIDs: [base.corners[0].id], pinned: true).get().mesh
            .addingUVLayer(name: "Decal", coordinates: uv)
            .activatingUVLayer(1)
            .uvSetPins(cornerIDs: [base.corners[2].id], pinned: true).get().mesh
            .settingRenderUVLayer(1).activatingUVLayer(0)
            .addingColorLayer(name: "Tint", colors: colors)
            .addingColorLayer(name: "Ink", colors: Array(repeating: ink, count: base.cornerCount))
            .settingRenderColorLayer(1)
        let alternate = try mesh.activatingUVLayer(1)
        let srcHash = mesh.contentHashHex
        for segments: UInt32 in [1,4] {
            let result = try mesh.applyBevel(width: 0.15, segments: segments, filter: .all, angleDegrees: 30).get().mesh
            XCTAssertTrue(result.validate().isValid)
            XCTAssertEqual(result.uvLayers, mesh.uvLayers)
            XCTAssertEqual(result.colorLayers, mesh.colorLayers)
            XCTAssertEqual(Array(result.corners.prefix(24)).map(\.id), mesh.corners.map(\.id))
            XCTAssertEqual(Array(result.corners.prefix(24)).map(\.flags), mesh.corners.map(\.flags))
            let decal = try result.activatingUVLayer(1)
            XCTAssertEqual(Array(decal.corners.prefix(24)).map(\.flags), alternate.corners.map(\.flags))
            let decalUV = try XCTUnwrap(decal.uvCoordinates())
            XCTAssertEqual(Array(decalUV.prefix(24)), uv)
            XCTAssertEqual(decalUV.dropFirst(24), try XCTUnwrap(result.uvCoordinates()).dropFirst(24))
            let tint = try XCTUnwrap(result.cornerColors(layerID: 0))
            XCTAssertEqual(Array(tint.prefix(24)), colors)
            XCTAssertEqual(result.cornerColors(layerID: 1), Array(repeating: ink, count: result.cornerCount))
            XCTAssertEqual(try MeshHandle.decodeMPMesh(data: result.encodeMPMesh().get()).get().mesh, result)
        }
        let edge = mesh.edges[0]
        let partial = try mesh.bevelEdges(edgeIDs: [edge.id], width: 0.15, segments: 2).get().mesh
        let paint = try XCTUnwrap(partial.cornerColors(layerID: 0))
        let strip = Int(partial.faces[6].cornerStart)
        XCTAssertNotEqual(paint[strip], paint[strip + 5])
        XCTAssertEqual(paint[strip + 1], (paint[strip] + paint[strip + 5]) / 2)
        XCTAssertEqual(paint[strip + 2], (paint[strip + 3] + paint[strip + 6]) / 2)
        XCTAssertEqual(mesh.contentHashHex, srcHash)
    }

    func testBevelKeepsUnrelatedLooseVertex() throws {
        let mesh = try MeshHandle.buildFromRaw(
            positions: [[1,1,1],[-1,-1,1],[-1,1,-1],[1,-1,-1],[4,5,6]],
            faceCornerCounts: [3,3,3,3],
            faceVertexIndices: [0,1,2, 1,0,3, 0,2,3, 2,1,3]).get().mesh
        let loose = try mesh.selectTopology(.loose(.vertex))
        XCTAssertEqual(loose.count, 1)
        let output = try mesh.bevelEdges(edgeIDs: [mesh.edges[0].id], width: 0.1, segments: 2).get().mesh
        XCTAssertEqual(try output.selectTopology(.loose(.vertex)), loose)
        XCTAssertTrue(output.validate().isValid)
    }
}

extension MeshLayerTests {
    @MainActor func testLayeredSeparateAndJoinTravelThroughHistory() throws {
        var scene = DocumentSnapshot.makeDefault()
        let raw = try XCTUnwrap(scene.meshes.values.first)
        let coords = raw.corners.indices.map { SIMD2<Float>(Float($0), 0.4) }
        let colors = coords.map { SIMD4<Float>($0.x / 24, 0.7, 0.5, 0.3) }
        let mesh = try raw.addingUVLayer(name: "Decal", coordinates: coords)
            .addingColorLayer(name: "Tint", colors: colors).settingRenderUVLayer(1)
            .uvSetPins(cornerIDs: [raw.corners[1].id], pinned: true).get().mesh
        scene.meshes[mesh.meshID] = mesh
        var selection = scene.defaultInitialSelection
        let active = try XCTUnwrap(selection.activeObjectID)
        selection.mode = .edit
        selection.domain = .face
        selection.selectedFaceIDs = [mesh.faces[0].id]
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: selection)
        let split = try MeshEditOperation.separate(snapshot: scene, selection: selection)
        XCTAssertTrue(history.commit(command: split).isCommitted)
        let parts = history.committedSnapshot
        XCTAssertEqual(parts.meshes.count, 2)
        for part in parts.meshes.values {
            XCTAssertEqual(part.uvLayers, mesh.uvLayers)
            XCTAssertEqual(part.renderUVLayerID, 1)
            let indices = try part.corners.map { c in try XCTUnwrap(mesh.corners.firstIndex { $0.id == c.id }) }
            XCTAssertEqual(part.uvCoordinates(), indices.map { coords[$0] })
            XCTAssertEqual(part.cornerColors(), indices.map { colors[$0] })
            XCTAssertEqual(part.corners.map(\.flags), indices.map { mesh.corners[$0].flags })
        }
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot, scene)
        _ = try history.redo().get()
        let ids = parts.objects.values.filter { $0.kind.meshData != nil }.map(\.id)
        let pair = SelectionState(selectedObjectIDs: ids, activeObjectID: active)
        let join = try MeshEditOperation.join(snapshot: parts, selection: pair)
        let edit = TransactionHistory(initialSnapshot: parts, initialSelection: pair)
        XCTAssertTrue(edit.commit(command: join).isCommitted)
        let joined = try XCTUnwrap(edit.committedSnapshot.meshes[mesh.meshID])
        XCTAssertEqual(joined.uvLayers, mesh.uvLayers)
        XCTAssertEqual(joined.cornerColors(), Array(colors.dropFirst(4)) + colors.prefix(4))
        _ = try edit.undo().get()
        XCTAssertEqual(edit.committedSnapshot, parts)

        // Explicitly bound textures must not silently sample a different map
        // when two meshes have both used the same local ID.
        var conflict = parts
        let second = try XCTUnwrap(ids.first { $0 != active })
        var data = try XCTUnwrap(parts.objects[second]?.kind.meshData)
        let paint = MaterialResource(name: "Paint", baseColorTexture: TextureBinding(imageID: ImageID(), uvLayerID: 1))
        conflict.materials[paint.id] = paint
        data.materialSlots = [paint.id]
        conflict.objects[second]?.kind = .mesh(data)
        conflict.meshes[data.meshID] = try MeshHandle.cube(id: data.meshID).addingUVLayer(name: "Mask")
        XCTAssertThrowsError(try MeshEditOperation.join(snapshot: conflict, selection: pair)) {
            XCTAssertTrue(String(describing: $0).contains("Paint"))
        }
    }

    func testMirroredJoinUnifiesNamesAndFillsMissingMaps() throws {
        let plane = MeshHandle.plane(width: 2, depth: 2, segX: 1, segZ: 1)
        let left = try plane.addingUVLayer(name: "Left").settingRenderUVLayer(1)
        let coords: [SIMD2<Float>] = [[2,1],[3,1],[3,2],[2,2]]
        let colors = coords.map { SIMD4<Float>($0.x / 4, $0.y / 4, 0.2, 0.8) }
        let right = try plane.addingUVLayer(name: "Right", coordinates: coords)
            .addingColorLayer(name: "Ink", colors: colors).activatingUVLayer(0)
        let reflection = Transform(translation: [4,0,0], scale: [-1,1,1]).matrix
        let result = try left.join(secondary: right, secondaryToPrimary: reflection).get().mesh
        XCTAssertEqual(result.uvLayers.map(\.name), ["UVMap", "Left", "Right"])
        XCTAssertEqual(result.renderUVLayerID, 1)
        XCTAssertEqual(result.uvCoordinates(layerID: 2), Array(repeating: .zero, count: 4) + coords.reversed())
        XCTAssertEqual(result.cornerColors(), Array(repeating: .one, count: 4) + colors.reversed())
        XCTAssertTrue(result.validate().isValid)
        var full = left
        for i in 2..<8 { full = try full.addingUVLayer(name: "Map \(i)") }
        XCTAssertThrowsError(try full.join(secondary: right, secondaryToPrimary: reflection).get())
    }
}

extension MeshLayerTests {
    // A rigid move cannot bend a flat selected face. Start just inside the
    // planarity tolerance and scale the height of one corner about y = 0.
    private func bentStrip(lifted: Int, hideNeighbor: Bool = false) throws -> (DocumentSnapshot, MeshHandle, SelectionState) {
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.meshes.keys.first)
        let grid = MeshHandle.plane(id: id, segX: 2, segZ: 1)
        var points = grid.vertices.map { SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) }
        points[lifted].y = 2e-7
        let uv = (0..<8).map { SIMD2<Float>(Float($0) / 8, Float($0 % 3) / 4) }
        let mesh = try grid.rebuildingWithPositions(points).get()
            .setEdgeFlags(edgeIDs: [grid.corners[2].edgeID], setFlags: 1).get().mesh
            .replacingUVLayer(0, coordinates: uv)
            .uvSetPins(cornerIDs: [grid.corners[1].id], pinned: true).get().mesh
            .addingUVLayer(name: "Decal", coordinates: uv.map { $0 + SIMD2<Float>(2, 1) })
            .activatingUVLayer(1)
            .uvSetPins(cornerIDs: [grid.corners[3].id], pinned: true).get().mesh
            .activatingUVLayer(0).settingRenderUVLayer(1)
            .addingColorLayer(name: "Tint", colors: uv.map { [$0.x, $0.y, 1, 0.75] })
        let source = hideNeighbor ? try mesh.hidingParts([mesh.faces[1].id], in: .face) : mesh
        doc.meshes[id] = source
        var selection = doc.defaultInitialSelection
        selection.mode = .edit
        selection.domain = .face
        selection.selectedFaceIDs = [source.faces[0].id]
        selection.activeElementID = source.faces[0].id
        selection.selectedCornerIDs = [source.corners[3].id]
        return (doc, source, selection)
    }

    @MainActor func testWarpedFaceSelectionAcrossThresholdAndHistory() throws {
        let (doc, source, before) = try bentStrip(lifted: 0)
        let object = try XCTUnwrap(before.activeObjectID)
        let parent = source.faces[0].id, neighbor = source.faces[1].id
        let history = TransactionHistory(initialSnapshot: doc, initialSelection: before)
        try history.beginPreview(label: "Lift").get()
        for scale in [1.995, 2, 2.005, 1.995, 2.005] {
            let edit = MeshEditOperation.transform(.init(.scale([1, scale, 1]), pivot: .zero))
            let output = try edit.preview(in: history)
            let map = try XCTUnwrap(output.remaps[object])
            let mesh = try XCTUnwrap(history.effectiveSnapshot.meshes[source.meshID])
            XCTAssertEqual(output.selection, history.effectiveSelection)
            if scale <= 2 {
                XCTAssertEqual(mesh.faceCount, 2)
                XCTAssertTrue(map.faceDescendants.isEmpty)
                XCTAssertEqual(output.selection, before)
                continue
            }
            let children = try XCTUnwrap(map.faceDescendants[parent])
            XCTAssertEqual(children.count, 2)
            XCTAssertEqual(children, map.createdFaces)
            XCTAssertEqual(map.faceRemaps[parent], children.last)
            XCTAssertEqual(output.selection.selectedFaceIDs, Set(children))
            XCTAssertEqual(output.selection.activeElementID, children.first)
            XCTAssertNil(mesh.findFace(id: parent))
            XCTAssertNotNil(mesh.findFace(id: neighbor))

            // Identify each original corner by its face and vertex, including both sides of the seam.
            var order = [Int]()
            for face in mesh.faces {
                let range = face.id == neighbor ? 4..<8 : 0..<4
                let start = Int(face.cornerStart)
                for corner in mesh.corners[start..<(start + Int(face.cornerCount))] {
                    order.append(try XCTUnwrap(range.first { source.corners[$0].vertexID == corner.vertexID }))
                }
            }
            let selected = order.indices.filter { order[$0] == 3 }.map { mesh.corners[$0].id }
            XCTAssertEqual(selected.count, 2)
            XCTAssertEqual(output.selection.selectedCornerIDs, Set(selected))
            XCTAssertEqual(mesh.uvLayers, source.uvLayers)
            for layer in source.uvLayers {
                let original = try source.activatingUVLayer(layer.id)
                let result = try mesh.activatingUVLayer(layer.id)
                let uv = try XCTUnwrap(source.uvCoordinates(layerID: layer.id))
                XCTAssertEqual(result.uvCoordinates(layerID: layer.id), order.map { uv[$0] })
                XCTAssertEqual(result.corners.map(\.flags), order.map { original.corners[$0].flags })
            }
            let colors = try XCTUnwrap(source.cornerColors())
            XCTAssertEqual(mesh.cornerColors(), order.map { colors[$0] })
        }
        let after = history.effectiveSelection
        let hash = history.effectiveSnapshot.meshes[source.meshID]?.contentHashHex
        XCTAssertTrue(history.commitPreview().isCommitted)
        XCTAssertEqual(history.currentSelection, after)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSelection, before)
        XCTAssertEqual(history.currentSnapshot.meshes[source.meshID], source)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSelection, after)
        XCTAssertEqual(history.currentSnapshot.meshes[source.meshID]?.contentHashHex, hash)
        try history.beginPreview(label: "Move again").get()
        try MeshEditOperation.transform(.init(.move([0, 0.01, 0]), pivot: .zero)).preview(in: history)
        history.cancelPreview()
        XCTAssertEqual(history.currentSelection, after)
        XCTAssertEqual(history.currentSnapshot.meshes[source.meshID]?.contentHashHex, hash)
        XCTAssertEqual(history.undoCount, 1)
    }

    @MainActor func testSplitNeighborKeepsItsOwnVisibilityAndSeamSelection() throws {
        // Just past the split threshold the 3D ear scores tie and the diagonal
        // includes the picked seam vertex. A larger lift makes it an ear tip.
        for hidden in [false, true] {
            try checkSplitNeighbor(hidden: hidden, scale: 2.005, expectedCorners: 2)
            try checkSplitNeighbor(hidden: hidden, scale: 10, expectedCorners: 1)
        }
    }

    @MainActor private func checkSplitNeighbor(hidden: Bool, scale: Double, expectedCorners: Int) throws {
        let (doc, source, before) = try bentStrip(lifted: 1, hideNeighbor: hidden)
        let history = TransactionHistory(initialSnapshot: doc, initialSelection: before)
        try history.beginPreview(label: "Shared lift").get()
        let output = try MeshEditOperation.transform(.init(.scale([1, scale, 1]), pivot: .zero)).preview(in: history)
        let split = try XCTUnwrap(output.remaps.values.first).faceDescendants
        let left = try XCTUnwrap(split[source.faces[0].id]), right = try XCTUnwrap(split[source.faces[1].id])
        let mesh = try XCTUnwrap(history.effectiveSnapshot.meshes[source.meshID])
        XCTAssertEqual(mesh.hiddenComponents(in: .face), hidden ? Set(right) : [])
        XCTAssertEqual(history.effectiveSelection.selectedFaceIDs, Set(left))
        XCTAssertEqual(history.effectiveSelection.activeElementID, left.first)
        XCTAssertEqual(left.count, 2)
        XCTAssertEqual(right.count, 2)
        XCTAssertEqual(Set(left + right), Set(mesh.faces.map(\.id)))
        XCTAssertEqual(mesh.faceCount, 4)

        // The same vertex has different UVs on the two sides of the seam.
        let seamVertex = source.corners[3].vertexID
        XCTAssertEqual(source.corners[4].vertexID, seamVertex)
        let uv = try XCTUnwrap(mesh.uvCoordinates())
        let original = try XCTUnwrap(source.uvCoordinates())
        XCTAssertNotEqual(original[3], original[4])
        func seamCorners(_ children: [UInt64], sourceIndex: Int) throws -> Set<UInt64> {
            var ids = Set<UInt64>()
            for id in children {
                let face = try XCTUnwrap(mesh.findFace(id: id))
                XCTAssertEqual(face.cornerCount, 3)
                let start = Int(face.cornerStart)
                for i in start..<(start + Int(face.cornerCount)) where mesh.corners[i].vertexID == seamVertex {
                    XCTAssertEqual(uv[i], original[sourceIndex])
                    ids.insert(mesh.corners[i].id)
                }
            }
            return ids
        }
        let picked = try seamCorners(left, sourceIndex: 3)
        let neighbor = try seamCorners(right, sourceIndex: 4)
        XCTAssertEqual(picked.count, expectedCorners)
        XCTAssertFalse(neighbor.isEmpty)
        XCTAssertTrue(picked.isDisjoint(with: neighbor))
        XCTAssertEqual(history.effectiveSelection.selectedCornerIDs, picked)
        XCTAssertEqual(output.selection, history.effectiveSelection)
        XCTAssertTrue(history.commitPreview().isCommitted)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSelection, before)
        XCTAssertEqual(history.currentSnapshot.meshes[source.meshID], source)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSelection, output.selection)
        XCTAssertEqual(history.currentSnapshot.meshes[source.meshID], mesh)
    }

    func testTransformPreservesSurvivingActiveFaceAndVertexSelection() throws {
        let (doc, mesh, before) = try bentStrip(lifted: 0)
        var both = before
        both.selectedFaceIDs.insert(mesh.faces[1].id)
        both.selectedCornerIDs.insert(mesh.corners[4].id)
        both.activeElementID = mesh.faces[1].id
        let rigid = MeshEditOperation.transform(.init(.move([1, 0, 0]), pivot: .zero))
        XCTAssertEqual(try rigid.prepare(label: "Rigid", snapshot: doc, selection: both).selection, both)
        let scale = MeshEditOperation.transform(.init(.scale([1, 10, 1]), pivot: .zero))
        let output = try scale.prepare(label: "Scale", snapshot: doc, selection: both)
        let created = try XCTUnwrap(output.remaps.values.first).createdFaces
        XCTAssertEqual(output.selection.selectedFaceIDs, Set(created + [mesh.faces[1].id]))
        XCTAssertEqual(output.selection.activeElementID, both.activeElementID)
        XCTAssertTrue(output.selection.selectedCornerIDs.contains(mesh.corners[4].id))

        var vertex = before
        vertex.clearComponentSelection()
        vertex.domain = .vertex
        vertex.selectedVertexIDs = [mesh.vertices[0].id]
        vertex.activeElementID = mesh.vertices[0].id
        let moved = try scale.prepare(label: "Vertex", snapshot: doc, selection: vertex)
        XCTAssertEqual(moved.remaps.values.first?.createdFaces.count, 2)
        XCTAssertEqual(moved.selection, vertex)

        vertex.selectedCornerIDs = before.selectedCornerIDs
        let uv = try scale.prepare(label: "Vertex with UV selection", snapshot: doc, selection: vertex)
        XCTAssertTrue(uv.selection.selectedFaceIDs.isEmpty)
        XCTAssertEqual(uv.selection.activeElementID, vertex.activeElementID)
        XCTAssertEqual(uv.selection.selectedCornerIDs.count, 2)
        XCTAssertTrue(uv.selection.selectedCornerIDs.isDisjoint(with: vertex.selectedCornerIDs))
    }
}
