import PolyCore
import simd
import XCTest

final class DynamicTopologyTests: XCTestCase {
    private func mappedPlane(count: UInt32 = 6) throws -> MeshHandle {
        let plane = MeshHandle.plane(width: 4, depth: 4, segX: count, segZ: count)
        let uv = try XCTUnwrap(plane.uvCoordinates())
        return try plane.addingUVLayer(name: "Detail", coordinates: uv.map { $0 * 2 })
            .addingColorLayer(name: "Tint", colors: uv.map { SIMD4($0.x, $0.y, 0.25, 0.7) })
    }

    private func checkAttributes(_ mesh: MeshHandle) throws {
        XCTAssertTrue(mesh.validate().isValid)
        let map = try XCTUnwrap(mesh.uvCoordinates(layerID: 1))
        let colors = try XCTUnwrap(mesh.cornerColors())
        XCTAssertEqual(map.count, mesh.cornerCount)
        XCTAssertEqual(colors.count, mesh.cornerCount)
        for (index, c) in mesh.corners.enumerated() {
            XCTAssertEqual(map[index], SIMD2(c.uv.x, c.uv.y)*2)
            XCTAssertEqual(colors[index], SIMD4(c.uv.x, c.uv.y, 0.25, 0.7))
        }
    }

    func testQ18DynamicTopologyRefineCollapseAndAttributeInterpolation() throws {
        let original = try mappedPlane().commitTriangulate().get().mesh
        let mask = try original.beginSculptSession().get()
        _ = try mask.dab(brush: .mask, worldPos: .zero, prevWorldPos: .zero,
                         surfaceNormal: SIMD3(0,1,0), radius: 1.5, strength: 0.8, frontFaceOnly: false).get()
        let masked = try mask.finish().get().mesh
        let id = masked.corners[0].id
        let pinned = try masked.uvSetPins(cornerIDs: [id], pinned: true).get().mesh
        let session = try DynamicTopologySession(mesh: pinned, detailSize: 0.15)
        try session.remesh(around: .zero, radius: 0.84)
        let refined = try session.finish()
        XCTAssertGreaterThan(session.splitCount, 0)
        XCTAssertGreaterThan(refined.faceCount, pinned.faceCount)
        XCTAssertEqual(refined.corners.first(where: { $0.id == id })?.flags, pinned.corners[0].flags)
        let oldIDs = Set(pinned.vertices.map(\.id))
        XCTAssertTrue(refined.vertices.contains { !oldIDs.contains($0.id) && $0.mask > 0 && $0.mask < 0.8 })
        let distant = pinned.vertices[0]
        XCTAssertEqual(refined.findVertex(id: distant.id)?.position.x, distant.position.x)
        try checkAttributes(refined)
        let coarsen = try DynamicTopologySession(mesh: refined, detailSize: 0.55)
        try coarsen.remesh(around: .zero, radius: 0.65)
        let simplified = try coarsen.finish()
        XCTAssertGreaterThan(coarsen.collapseCount, 0)
        XCTAssertLessThan(simplified.faceCount, refined.faceCount)
        try checkAttributes(simplified)
        let decoded = try MeshHandle.decodeMPMesh(data: simplified.encodeMPMesh().get()).get().mesh
        XCTAssertEqual(decoded, simplified)
    }

    func testQ18ReplayOneHundredPressureStrokesAndUndoEveryStep() throws {
        let base = try mappedPlane(count: 5)
        var doc = DocumentSnapshot.makeEmpty(name: "Pressure")
        let object = SceneObject(name: "Patch", collectionID: doc.rootCollectionID,
                                 kind: .mesh(MeshObjectData(meshID: base.meshID)))
        doc.meshes[base.meshID] = base
        doc.objects[object.id] = object
        doc.objectOrder.append(object.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        let history = TransactionHistory(initialSnapshot: doc)
        func replay() throws -> [String] {
            var hashes = [base.contentHashHex]
            for i in 0..<100 {
                let source = try XCTUnwrap(history.committedSnapshot.meshes[base.meshID])
                let session = try DynamicTopologySession(mesh: source, detailSize: 0.19)
                let point = SIMD3(Double(i % 10)*0.21-0.945, 0, Double(i / 10)*0.21-0.945)
                let sample = SculptSample(position: point, normal: SIMD3(0,1,0),
                    pressure: 0.1 + Double(i % 17) * 0.05, tilt: SIMD2(0.2, -0.1))
                try session.dab(brush: MultiresBrush(kind: .draw, radius: 0.32, strength: 0.23), sample: sample)
                let mesh = try session.finish()
                XCTAssertNotEqual(mesh.contentHashHex, source.contentHashHex)
                let applied = history.commit(command: .replaceMesh(meshID: base.meshID, newMesh: mesh, label: "Stroke"))
                XCTAssertTrue(applied.isCommitted)
                hashes.append(mesh.contentHashHex)
            }
            return hashes
        }
        let first = try replay()
        XCTAssertEqual(history.undoCount, 100)
        let final = try XCTUnwrap(history.committedSnapshot.meshes[base.meshID])
        XCTAssertGreaterThan(final.faceCount, base.faceCount*2)
        XCTAssertGreaterThan(final.vertices.map { $0.position.y }.max() ?? 0, 0)
        try checkAttributes(final)
        for i in (0..<100).reversed() {
            _ = try history.undo().get()
            XCTAssertEqual(history.committedSnapshot.meshes[base.meshID]?.contentHashHex, first[i])
        }
        XCTAssertEqual(try history.committedSnapshot.meshes[base.meshID]?.encodeMPMesh().get(), try base.encodeMPMesh().get())
        XCTAssertEqual(try replay(), first)
    }

    func testQ18InvalidPressureNoContactAndCancelAreAtomic() throws {
        let base = try mappedPlane()
        XCTAssertThrowsError(try DynamicTopologySession(mesh: base, detailSize: .nan))
        let session = try DynamicTopologySession(mesh: base, detailSize: 0.18)
        let brush = MultiresBrush(kind: .inflate, radius: 0.4, strength: 0.3)
        let up = SIMD3<Double>(0,1,0)
        try session.dab(brush: brush, sample: SculptSample(position: .zero, normal: up, pressure: 0))
        XCTAssertEqual(try session.snapshot(), base)
        XCTAssertThrowsError(try session.dab(brush: brush, sample: SculptSample(position: .zero, normal: up, pressure: 2)))
        XCTAssertEqual(try session.snapshot(), base)
        try session.dab(brush: brush, sample: SculptSample(position: SIMD3(repeating: 40), normal: up))
        XCTAssertEqual(try session.snapshot(), base)
        let refused = try DynamicTopologySession(mesh: base, detailSize: 0.1,
            resourceBroker: ResourceBroker(limits: .init(cpuScratchBytes: 128)))
        XCTAssertThrowsError(try refused.remesh(around: .zero, radius: 1))
        XCTAssertEqual(try refused.finish(), base)
        session.cancel()
        XCTAssertThrowsError(try session.finish())
        XCTAssertThrowsError(try session.snapshot())
    }

    func testQ18SplitSeamPreservesIndependentChartsAndMaterialSlots() throws {
        let uv: [SIMD2<Float>] = [SIMD2(0,0), SIMD2(0,1), SIMD2(1,1), SIMD2(3,0), SIMD2(4,1), SIMD2(4,0)]
        let detail: [SIMD2<Float>] = uv.map { SIMD2($0.y, $0.x) }
        let colors: [SIMD4<Float>] = uv.map { $0.x < 2 ? SIMD4(1,0,0,1) : SIMD4(0,1,0,1) }
        let raw = try MeshHandle.buildFromRaw(positions: [SIMD3(-1,0,-1), SIMD3(-1,0,1), SIMD3(1,0,1), SIMD3(1,0,-1)],
            faceCornerCounts: [3,3], faceVertexIndices: [0,1,2, 0,2,3],
            cornerUVs: uv, faceMaterialSlots: [0,1]).get().mesh
        let source = try raw.setEdgeFlags(edgeIDs: [raw.corners[2].edgeID], setFlags: 7).get().mesh
            .addingUVLayer(name: "Paint", coordinates: detail).addingColorLayer(name: "Paint", colors: colors)
        let session = try DynamicTopologySession(mesh: source, detailSize: 0.7)
        try session.remesh(around: .zero, radius: 0.35)
        let edited = try session.finish()
        XCTAssertGreaterThan(edited.edges.filter { $0.flags == 7 }.count, 1)
        let rgba = try XCTUnwrap(edited.cornerColors())
        let alt = try XCTUnwrap(edited.uvCoordinates(layerID: 1))
        XCTAssertEqual(Set(edited.faces.map(\.materialSlot)), [0,1])
        for face in edited.faces {
            for i in Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount) {
                let uv = edited.corners[i].uv
                XCTAssertEqual(alt[i], SIMD2(uv.y, uv.x))
                if face.materialSlot == 0 {
                    XCTAssertLessThanOrEqual(uv.x, 1)
                    XCTAssertEqual(rgba[i], SIMD4(1,0,0,1))
                } else {
                    XCTAssertGreaterThanOrEqual(uv.x, 3)
                    XCTAssertEqual(rgba[i], SIMD4(0,1,0,1))
                }
            }
        }
    }
}
