import XCTest
import simd
import PolyCore
import PolyGeometry
import PolyEvaluation

final class BrushOperatorTests: XCTestCase {
    struct Reference: Decodable {
        struct Mesh: Decodable {
            let levels, active, vertices, quads: Int
            let peak: Double
        }
        let initialGuides, guides: Int
        let before, after: Mesh
    }
    private func reference() throws -> Reference {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Fixtures/Parity/BrushGaps/reference.json")
        return try JSONDecoder().decode(Reference.self, from: Data(contentsOf: file))
    }

    func testSubdivideExistingDetailFromCage() throws {
        let expected = try reference()
        let base = MeshHandle.plane(width: 2, depth: 2, segX: 1, segZ: 1)
        let seam = UInt32(PG_EDGE_SEAM.rawValue)
        let cage = try base.setEdgeFlags(edgeIDs: [base.edges[0].id], setFlags: seam).get().mesh
        let original = try MultiresSculpt(cage: cage, levels: 2)
        XCTAssertEqual(original.activeMesh.vertexCount, expected.before.vertices)
        XCTAssertEqual(original.activeMesh.faceCount, expected.before.quads)
        let positions = original.activeMesh.vertices.map { vertex -> SIMD3<Double> in
            var p = SIMD3<Double>(pgVec3d: vertex.position)
            p.y += 0.125 * max(0, 1 - p.x * p.x - p.z * p.z)
            return p
        }
        let surface = try original.activeMesh.rebuildingWithPositions(positions).get()
        let brush = MultiresBrush(kind: .mask, radius: 0.3, strength: 1)
        let relief = try original.reshaped(to: surface, cage: cage)
            .applying(brush, samples: [.init(position: [0,0.125,0], normal: [0,1,0])], cage: cage)
            .savingBrush(brush, name: "Stay", cage: cage)
            .settingFaceSet("Protect", indices: [1,7], hidden: true, cage: cage)
        XCTAssertEqual(try XCTUnwrap(relief.activeMesh.vertices.map { $0.position.y }.max()), expected.before.peak, accuracy: 1e-7)
        let coarse = try relief.switching(to: 0, cage: cage)
        let empty = DocumentSnapshot.makeEmpty()
        let host = SceneObject(name: "Patch", collectionID: empty.rootCollectionID,
                               kind: .mesh(.init(meshID: cage.meshID)))
        let history = TransactionHistory(initialSnapshot: empty)
        XCTAssertTrue(history.commit(command: .addObject(object: host, mesh: cage)).isCommitted)
        XCTAssertTrue(history.commit(command: .setMultires(meshID: cage.meshID, sculpt: coarse)).isCommitted)
        let before = history.currentSnapshot.semanticHash()
        let command = try history.currentSnapshot.subdivideSculpt(meshID: cage.meshID)
        XCTAssertTrue(history.commit(command: command).isCommitted)
        let after = history.currentSnapshot.semanticHash()
        XCTAssertNotEqual(before, after)
        let extended = try XCTUnwrap(history.currentSnapshot.sculpts[cage.meshID])
        XCTAssertEqual(extended.levels, expected.after.levels)
        XCTAssertEqual(extended.activeLevel, expected.after.active)
        XCTAssertEqual(extended.activeMesh.faceCount, expected.after.quads)
        XCTAssertEqual(extended.activeMesh.vertexCount, expected.after.vertices)
        XCTAssertEqual(extended.record.levels.dropLast(), relief.record.levels[...])
        XCTAssertEqual(extended.record.brushes, relief.record.brushes)
        XCTAssertEqual(extended.current?.patches.count, 0)
        XCTAssertEqual(extended.current?.faceSets[0].faces, [4,5,6,7,28,29,30,31])
        XCTAssertEqual(extended.visibleMesh.faceCount, extended.activeMesh.faceCount - 8)
        XCTAssertEqual(extended.activeMesh.edges.filter { $0.flags & seam != 0 }.count, 8)
        XCTAssertTrue(extended.activeMesh.vertices.contains { $0.mask > 0.99 })
        let peak = try XCTUnwrap(extended.activeMesh.vertices.map { $0.position.y }.max())
        XCTAssertGreaterThan(peak, 0.1)
        print("Q17 native peak \(peak) m, Blender \(expected.after.peak) m, delta \(peak - expected.after.peak) m")
        let independent = try relief.activeMesh.applySubdivide(levels: 1, preserveBoundaries: true, pinBoundaryCorners: true).get().mesh
        XCTAssertEqual(extended.activeMesh.contentHashHex, independent.contentHashHex)
        let warm = try relief.subdivided(cage: cage)
        XCTAssertEqual(warm.activeMesh.contentHashHex, extended.activeMesh.contentHashHex)
        XCTAssertEqual(try extended.switching(to: 2, cage: cage).activeMesh.contentHashHex, relief.activeMesh.contentHashHex)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), before)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), after)
        XCTAssertThrowsError(try coarse.subdivided(cage: MeshHandle.cube()))
        XCTAssertThrowsError(try MultiresSculpt(cage: cage, levels: 6).subdivided(cage: cage))
        var bound = history.currentSnapshot
        bound.grooms[host.id] = try .bind(to: extended.visibleMesh, count: 2, length: 0.2, radius: 0.001)
        XCTAssertThrowsError(try bound.subdivideSculpt(meshID: cage.meshID))
    }

    func testEmptyGroomThenPlantAndAppend() throws {
        let expected = try reference()
        let scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        let meshID = try XCTUnwrap(scene.objects[id]?.kind.meshData?.meshID)
        let mesh = try XCTUnwrap(scene.meshes[meshID])
        let history = TransactionHistory(initialSnapshot: scene)
        let evaluator = SceneEvaluator()
        let empty = try GroomResource.empty(on: mesh, children: 1, clump: 0.25)
        XCTAssertEqual(empty.guides.count, expected.initialGuides)
        XCTAssertTrue(history.commit(command: .setGroom(objectID: id, groom: empty)).isCommitted)
        let emptyHash = history.currentSnapshot.semanticHash()
        XCTAssertNotEqual(emptyHash, scene.semanticHash())
        let packet = evaluator.evaluate(snapshot: history.currentSnapshot)
        XCTAssertFalse(packet.hasBlockingErrors)
        XCTAssertTrue(packet.instanceBatches.isEmpty)
        XCTAssertThrowsError(try SolidSolver(snapshot: history.currentSnapshot, objectIDs: [id], mode: .groom))
        XCTAssertThrowsError(try empty.rebound(to: mesh, maxDistance: 1))
        XCTAssertThrowsError(try empty.applying(.init(), samples: [], on: mesh))
        XCTAssertThrowsError(try GroomResource.empty(on: MeshHandle.empty()))
        XCTAssertThrowsError(try GroomResource.bind(to: mesh, count: 0, length: 1, radius: 0.001))
        let index = try mesh.makeSurfaceIndex().get()
        let first = try XCTUnwrap(index.raycast(origin: [0.2,2,0], direction: [0,-1,0]))
        let second = try XCTUnwrap(index.nearest(to: [-0.2,1,0.3], maxDistance: 0.1))
        let planted = try empty.planting(on: mesh, hits: [first, second], length: 0.2, radius: 0.001)
        XCTAssertEqual(planted.guides.count, expected.guides)
        XCTAssertEqual(planted.guides.map(\.id), [1,2])
        XCTAssertTrue(history.commit(command: .setGroom(objectID: id, groom: planted)).isCommitted)
        let grown = evaluator.evaluate(snapshot: history.currentSnapshot)
        XCTAssertFalse(grown.hasBlockingErrors, "\(grown.diagnostics)")
        XCTAssertEqual(grown.instanceBatches.count, 1)
        let moved = try mesh.rebuildingWithPositions(mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) * 2 }).get()
        let strands = try planted.deformed(on: moved, includeChildren: false)
        let drift = zip(strands, [first,second]).map { simd_distance($0.points[0], $1.point * 2) }.max() ?? .infinity
        XCTAssertLessThan(drift, 1e-9)
        print("Q18 \(strands.count) planted roots, maximum drift \(drift) m")
        XCTAssertThrowsError(try planted.planting(on: moved, hits: [first], length: 1, radius: 0.01))
        let styled = try planted.applying(.init(kind: .comb, radius: 1, strength: 0.5),
            samples: [.init(position: first.point, normal: first.normal, delta: [0.1,0,0])], on: mesh)
        XCTAssertNotEqual(styled, planted)
        let added = try styled.addingGuides(on: mesh, count: 16, length: 0.2, radius: 0.001)
        XCTAssertEqual(added.guides.prefix(2), styled.guides[...])
        XCTAssertEqual(added.guides.map(\.id), Array(1...18).map(UInt64.init))
        XCTAssertEqual(added.children, 1)
        XCTAssertEqual(added.clump, 0.25)
        XCTAssertEqual(added, try styled.addingGuides(on: mesh, count: 16, length: 0.2, radius: 0.001))
        let repeated = try added.addingGuides(on: mesh, count: 16, length: 0.2, radius: 0.001)
        XCTAssertNotEqual(repeated.guides[2].root, repeated.guides[18].root)
        XCTAssertThrowsError(try added.addingGuides(on: mesh, count: Int.max, length: 1, radius: 0.001))
        XCTAssertThrowsError(try added.addingGuides(on: mesh, count: 65_000, length: 1, radius: 0.001))
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), emptyHash)
        _ = try history.undo().get()
        XCTAssertNil(history.currentSnapshot.grooms[id])
        _ = try history.redo().get()
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.grooms[id], planted)
    }
}
