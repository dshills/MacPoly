import XCTest
import PolyCore
import PolyEvaluation
import PolyGeometry
import simd

final class MultiresTests: XCTestCase {
    private let dab = SculptSample(position: .zero, normal: SIMD3(0,1,0))

    func testFourLevelsSeamsPressureTiltAndCompatibleDeformation() throws {
        let base = MeshHandle.plane(width: 2, depth: 2, segX: 2, segZ: 2)
        let seam = UInt32(PG_EDGE_SEAM.rawValue)
        let cage = try base.setEdgeFlags(edgeIDs: [base.edges[0].id], setFlags: seam).get().mesh
        let sculpt = try MultiresSculpt(cage: cage)
        XCTAssertEqual(sculpt.activeMesh.faceCount, 4 * 256)
        XCTAssertEqual(sculpt.activeMesh.edges.filter { $0.flags & seam != 0 }.count, 16)
        let brush = MultiresBrush(kind: .draw, radius: 0.35, strength: 0.4)
        let sample = SculptSample(position: .zero, normal: SIMD3(0,1,0), pressure: 0.5, tilt: SIMD2(0.6,0))
        let detail = try sculpt.applying(brush, samples: [sample], cage: cage)
        let edits = try XCTUnwrap(detail.current?.patches)
        XCTAssertGreaterThan(edits.count, 0)
        XCTAssertLessThan(edits.count, 150)
        XCTAssertTrue(detail.activeMesh.faces.allSatisfy { $0.cornerCount == 4 })
        let coarse = try detail.switching(to: 0, cage: cage)
        XCTAssertEqual(coarse.activeMesh.contentHashHex, cage.contentHashHex)
        let offset = SIMD3<Double>(0.1,0.2,0.3)
        let moved = try cage.rebuildingWithPositions(cage.vertices.map { SIMD3<Double>(pgVec3d: $0.position) + offset }).get()
        let raised = try coarse.switching(to: 4, cage: moved)
        let error = zip(detail.activeMesh.vertices, raised.activeMesh.vertices).map { a, b in
            simd_distance(SIMD3<Double>(pgVec3d: a.position) + offset, SIMD3<Double>(pgVec3d: b.position))
        }.max() ?? 1
        XCTAssertLessThan(error, 1e-8)
        XCTAssertEqual(raised.activeMesh.edges.filter { $0.flags & seam != 0 }.count, 16)
        let restored = try raised.switching(to: 4, cage: cage)
        XCTAssertEqual(restored.activeMesh.contentHashHex, detail.activeMesh.contentHashHex)
        let session = try MultiresSession(sculpt: detail, cage: cage)
        try session.dab(brush: brush, sample: sample)
        session.cancel()
        XCTAssertThrowsError(try session.finish())
    }

    func testMasksFaceSetsAndProjectionRollback() throws {
        let cage = MeshHandle.plane(width: 2, depth: 2, segX: 2, segZ: 2)
        let sculpt = try MultiresSculpt(cage: cage)
        let mask = try sculpt.applying(.init(kind: .mask, radius: 0.3, strength: 1), samples: [dab], cage: cage)
        let brush = MultiresBrush(kind: .draw, radius: 0.25, strength: 0.4)
        let detail = try mask.applying(brush, samples: [dab], cage: cage)
        let center = try XCTUnwrap(detail.activeMesh.vertices.first { $0.mask == 1 })
        XCTAssertEqual(center.position.y, 0, accuracy: 1e-9)
        let hidden = try detail.settingFaceSet("Border", indices: [0], hidden: true, cage: cage)
        XCTAssertEqual(hidden.visibleMesh.faceCount + 1, detail.activeMesh.faceCount)
        let recovered = try hidden.settingFaceSet("Border", indices: [0], hidden: false, cage: cage)
        // The part has its color back. Apart from that nothing changed.
        XCTAssertEqual(recovered.visibleMesh.faceSetValues.filter { $0 != 0 }, [1 << 8])
        let plain = try recovered.visibleMesh.settingFaceSetValues(.init(repeating: 0, count: recovered.visibleMesh.faceCount))
        XCTAssertEqual(plain.contentHashHex, detail.activeMesh.contentHashHex)
        let target = MeshHandle.plane(width: 2, depth: 2, segX: 3, segZ: 3)
        let projected = try detail.reprojected(from: cage, to: target, tolerance: 0.03)
        XCTAssertEqual(projected.activeMesh.faceCount, 9 * 256)
        XCTAssertTrue(projected.activeMesh.vertices.contains { $0.mask > 0.9 })
        let far = try target.rebuildingWithPositions(target.vertices.map { SIMD3<Double>(pgVec3d: $0.position) + SIMD3(0,2,0) }).get()
        XCTAssertThrowsError(try detail.reprojected(from: cage, to: far, tolerance: 0.04))
        XCTAssertThrowsError(try detail.switching(to: 4, cage: target))
        XCTAssertThrowsError(try MultiresSculpt(cage: cage, levels: Int.max))
    }

    func testReducerHistoryAndFullEvaluation() throws {
        let cage = MeshHandle.plane(width: 2, depth: 2, segX: 2, segZ: 2)
        let empty = DocumentSnapshot.makeEmpty()
        let object = SceneObject(name: "Quad", collectionID: empty.rootCollectionID,
                                 kind: .mesh(.init(meshID: cage.meshID)))
        let history = TransactionHistory(initialSnapshot: empty)
        XCTAssertTrue(history.commit(command: .addObject(object: object, mesh: cage)).isCommitted)
        let first = try MultiresSculpt(cage: cage)
        XCTAssertTrue(history.commit(command: .setMultires(meshID: cage.meshID, sculpt: first)).isCommitted)
        let brush = MultiresBrush(kind: .draw, radius: 0.4, strength: 0.5)
        let changed = try first.applying(brush, samples: [dab], cage: cage)
        XCTAssertTrue(history.commit(command: .setMultires(meshID: cage.meshID, sculpt: changed)).isCommitted)
        let hash = history.currentSnapshot.semanticHash()
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.sculpts[cage.meshID], first)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), hash)
        let incompatible = try cage.commitTriangulate().get().mesh
        XCTAssertFalse(history.commit(command: .replaceMesh(meshID: cage.meshID, newMesh: incompatible, label: "Break")).isCommitted)
        XCTAssertEqual(history.currentSnapshot.semanticHash(), hash)
        let packet = SceneEvaluator(mode: .differential).evaluate(snapshot: history.currentSnapshot, frame: 0, quality: .full)
        let evaluated = try XCTUnwrap(packet.meshes.values.first?.meshHandle)
        XCTAssertEqual(evaluated.contentHashHex, changed.activeMesh.contentHashHex)
        XCTAssertEqual(history.currentSnapshot.meshes[cage.meshID]?.faceCount, 4)
    }

    /// Shape keys hold offsets for the points of the cage only, so points that a level adds would stay behind.
    /// Until levels pass offsets on to new points, the two are turned away together, in either order.
    func testSculptLevelsAndShapeKeysAreTurnedAwayTogether() throws {
        let cage = MeshHandle.plane(width: 2, depth: 2, segX: 2, segZ: 2)
        var scene = DocumentSnapshot.makeEmpty()
        let head = SceneObject(name: "Head", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: cage.meshID)))
        scene = try DocumentReducer.apply(command: .addObject(object: head, mesh: cage), to: scene, selection: .init()).get().snapshot
        let lift = Dictionary(uniqueKeysWithValues: cage.vertices.map { ($0.id, SIMD3<Double>(0, 1, 0)) })
        let key = ShapeKey(name: "Smile", weight: 1, vertexDeltas: lift)
        let addLevels = DocumentCommand.setMultires(meshID: cage.meshID, sculpt: try MultiresSculpt(cage: cage, levels: 2))
        let addKey = DocumentCommand.addShapeKey(objectID: head.id, shapeKey: key)
        for pair in [[addLevels, addKey], [addKey, addLevels]] {
            let first = try DocumentReducer.apply(command: pair[0], to: scene, selection: .init()).get().snapshot
            XCTAssertThrowsError(try DocumentReducer.apply(command: pair[1], to: first, selection: .init()).get()) {
                XCTAssertTrue($0.localizedDescription.contains("Make a Detail Copy"), $0.localizedDescription)
            }
        }

        // What it would look like without that rule: the whole plane should rise by 1.
        var forced = try DocumentReducer.apply(command: addLevels, to: scene, selection: .init()).get().snapshot
        guard var object = forced.objects[head.id], var data = object.kind.meshData else { return XCTFail("The head is gone") }
        data.shapeKeys = [key]
        object.kind = .mesh(data)
        forced.objects[head.id] = object
        let packet = SceneEvaluator(mode: .differential).evaluate(snapshot: forced, frame: 0, quality: .full)
        let points = try XCTUnwrap(packet.meshes.values.first?.meshHandle).vertices
        let behind = points.filter { abs($0.position.y - 1) > 1e-6 }.count
        print("LEVELS AND SHAPES: \(behind) of \(points.count) points stay behind, the cage has \(cage.vertices.count)")
    }
}
