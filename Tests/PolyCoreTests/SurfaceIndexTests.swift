import XCTest
import PolyCore
import PolyGeometry
import simd

final class SurfaceIndexTests: XCTestCase {
    private func moved(_ y: Double, xScale: Double = 1) -> simd_double4x4 {
        var transform = matrix_identity_double4x4
        transform.columns.0.x = xScale
        transform.columns.3.y = y
        return transform
    }

    func testSignedOffsetBidirectionalProjectionSelectionAndFailureAtomicity() throws {
        let source = MeshHandle.plane(segX: 4, segZ: 4)
        let original = source.contentHashHex
        let target = MeshHandle.plane(width: 4, depth: 4)
        let index = try target.makeSurfaceIndex(targetToSource: moved(-1, xScale: -2)).get()
        XCTAssertEqual(try XCTUnwrap(index.nearest(to: .zero)).normal.y, 1, accuracy: 1e-10)
        XCTAssertThrowsError(try source.shrinkwrap(to: index, direction: SIMD3(0, 1, 0)).get())
        XCTAssertThrowsError(try source.shrinkwrap(to: index, maxDistance: 0.999).get())
        XCTAssertThrowsError(try source.shrinkwrap(to: index, strength: .nan).get())
        XCTAssertThrowsError(try source.shrinkwrap(to: index, direction: .zero).get())
        XCTAssertThrowsError(try source.shrinkwrap(to: index, vertexIDs: []).get())
        XCTAssertThrowsError(try source.shrinkwrap(to: index, vertexIDs: [UInt64.max]).get())
        let selected = source.vertices[12].id
        XCTAssertThrowsError(try source.shrinkwrap(to: index, vertexIDs: [selected, selected]).get())

        let projection = try source.shrinkwrap(to: index, direction: SIMD3(0, 3, 0), bidirectional: true,
                                              offset: 0.25, maxDistance: 1, strength: 0.5).get()
        XCTAssertEqual(projection.matchedCount, source.vertexCount)
        XCTAssertEqual(projection.missedCount, 0)
        XCTAssertEqual(projection.mesh.validate().status, .ok)
        XCTAssertEqual(projection.mesh.meshID, source.meshID)
        XCTAssertEqual(projection.mesh.nextElementID, source.nextElementID)
        XCTAssertEqual(projection.mesh.corners.map(\.id), source.corners.map(\.id))
        for v in projection.mesh.vertices { XCTAssertEqual(v.position.y, -0.375, accuracy: 1e-10) }

        let subset = try source.shrinkwrap(to: index, strength: 0.1, vertexIDs: [selected]).get()
        XCTAssertEqual(subset.matchedCount, 1)
        for v in subset.mesh.vertices {
            XCTAssertEqual(v.position.y, v.id == selected ? -0.1 : 0, accuracy: 1e-10)
        }
        let small = try MeshHandle.plane(width: 0.5, depth: 0.5).makeSurfaceIndex(targetToSource: moved(-0.1)).get()
        let partial = try source.shrinkwrap(to: small, direction: SIMD3(0, -1, 0)).get()
        XCTAssertEqual(partial.matchedCount, 1)
        XCTAssertEqual(partial.missedCount, 24)
        XCTAssertEqual(partial.diagnostics.map(\.severity), [.warning])
        XCTAssertEqual(source.contentHashHex, original)
    }

    func testWeldedMirrorBoundaryDoesNotIntroduceCracks() throws {
        let half = try MeshHandle.buildFromRaw(
            positions: [SIMD3(0, 0, -1), SIMD3(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 0, -1)],
            faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3]).get().mesh
        let target = try half.applyMirror(axis: .x, weldCenter: true, weldTolerance: 1e-6, bisect: false).get().mesh
        let index = try target.makeSurfaceIndex(targetToSource: moved(0.5)).get()
        let point = try XCTUnwrap(index.raycast(origin: .zero, direction: SIMD3(0, 1, 0)))
        XCTAssertEqual(point.point.y, 0.5, accuracy: 1e-12)
        XCTAssertEqual(point.faceID, target.faces.map(\.id).min())
        let cage = MeshHandle.plane(segX: 8, segZ: 8)
        let wrapped = try cage.shrinkwrap(to: index, direction: SIMD3(0, 1, 0)).get()
        XCTAssertEqual(wrapped.matchedCount, 81)
        XCTAssertEqual(wrapped.mesh.edges.map(\.id), cage.edges.map(\.id))
        XCTAssertEqual(wrapped.mesh.faces.map(\.id), cage.faces.map(\.id))
        XCTAssertEqual(wrapped.mesh.validate().status, .ok)
    }

    func testTransferRespectsFaceVaryingUVSeamNormalsAndMaterialSlots() throws {
        let pts: [SIMD3<Double>] = [SIMD3(-1, 0, -1), SIMD3(0, 0, -1), SIMD3(1, 0, -1),
                                    SIMD3(-1, 0, 1), SIMD3(0, 0, 1), SIMD3(1, 0, 1)]
        let indices: [UInt32] = [0,3,4,1, 1,4,5,2]
        let uv: [SIMD2<Float>] = [SIMD2(0,0), SIMD2(0,1), SIMD2(1,1), SIMD2(1,0),
                                  SIMD2(0.125,0), SIMD2(0.125,1), SIMD2(1,1), SIMD2(1,0)]
        let target = try MeshHandle.buildFromRaw(
            positions: pts, faceCornerCounts: [4,4], faceVertexIndices: indices, cornerUVs: uv,
            cornerNormals: Array(repeating: SIMD3(0.6,0.8,0), count: 8), faceMaterialSlots: [1,3]
        ).get().mesh.invertMask().get()
        let source = try MeshHandle.buildFromRaw(
            positions: pts, faceCornerCounts: [4,4], faceVertexIndices: indices
        ).get().mesh
        let index = try target.makeSurfaceIndex(targetToSource: moved(0.25)).get()
        let result = try source.transferAttributes(from: index, channels: [.mask, .normal, .uv, .materialSlot]).get()
        XCTAssertEqual(result.matchedCount, 6 + 8 + 2)
        XCTAssertEqual(result.missedCount, 0)
        XCTAssertEqual(result.mesh.validate().status, .ok)
        XCTAssertEqual(result.mesh.faces.map(\.materialSlot), [1,3])
        XCTAssertTrue(result.mesh.vertices.allSatisfy { $0.mask == 1 && $0.position.y == 0 })
        for (i, c) in result.mesh.corners.enumerated() {
            XCTAssertEqual(c.uv.x, uv[i].x, accuracy: 1e-6)
            XCTAssertEqual(c.uv.y, uv[i].y, accuracy: 1e-6)
            XCTAssertEqual(c.flags & UInt32(PG_CORNER_UNMAPPED_UV.rawValue), 0)
            XCTAssertNotEqual(c.flags & UInt32(PG_CORNER_HAS_SPLIT_NORMAL.rawValue), 0)
            XCTAssertEqual(c.splitNormal.x, 0.6, accuracy: 1e-6)
            XCTAssertEqual(c.splitNormal.y, 0.8, accuracy: 1e-6)
        }
        XCTAssertThrowsError(try source.transferAttributes(from: index, channels: []).get())
        XCTAssertThrowsError(try source.transferAttributes(from: index, channels: .uv, maxDistance: 0.2).get())
        XCTAssertTrue(source.vertices.allSatisfy { $0.mask == 0 })
    }

    func testDeletedTargetFailsOnLiveSnapshotAndUndoRestoresIt() throws {
        let target = MeshHandle.plane()
        let root = CollectionID()
        let obj = SceneObject(name: "Target", collectionID: root, kind: .mesh(MeshObjectData(meshID: target.meshID)))
        let scene = DocumentSnapshot(rootCollectionID: root,
                                     collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [obj.id])],
                                     objects: [obj.id: obj], objectOrder: [obj.id], meshes: [target.meshID: target])
        let history = TransactionHistory(initialSnapshot: scene)
        let source = MeshHandle.plane()
        func resolve() throws -> MeshSurfaceIndex? {
            let snapshot = history.currentSnapshot
            guard case .mesh(let data) = snapshot.objects[obj.id]?.kind else { return nil }
            return try snapshot.meshes[data.meshID]?.makeSurfaceIndex(targetToSource: moved(1)).get()
        }
        let previous = try XCTUnwrap(resolve())
        XCTAssertTrue(history.commit(command: .deleteObjects(objectIDs: [obj.id], keepChildren: false)).isCommitted)
        XCTAssertNotNil(previous.nearest(to: .zero))
        XCTAssertNil(try resolve())
        XCTAssertThrowsError(try source.shrinkwrap(to: resolve()).get())
        XCTAssertThrowsError(try source.transferAttributes(from: resolve(), channels: .mask).get())
        _ = try history.undo().get()
        XCTAssertEqual(try source.shrinkwrap(to: resolve()).get().matchedCount, 4)
    }

    func testResourceLeaseFollowsIndexLifetimeAndRejectsExcess() throws {
        let target = MeshHandle.plane(segX: 16, segZ: 16)
        let broker = ResourceBroker()
        let doc = DocumentID()
        var index: MeshSurfaceIndex? = try target.makeSurfaceIndex(resourceBroker: broker, documentID: doc).get()
        let bytes = try XCTUnwrap(index?.estimatedMemoryBytes)
        XCTAssertEqual(broker.usage(for: doc).cpuScratchBytes, bytes)
        XCTAssertTrue(try target.shrinkwrap(to: index).get().mesh.validate().status.isOK)
        XCTAssertEqual(broker.snapshot.activeLeases, 1)
        index = nil
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
        let limited = ResourceBroker(limits: ResourceRequest(cpuScratchBytes: bytes))
        let tiny = try target.makeSurfaceIndex(resourceBroker: limited).get()
        XCTAssertThrowsError(try target.shrinkwrap(to: tiny).get())
        XCTAssertThrowsError(try target.makeSurfaceIndex(resourceBroker: limited).get())
    }
}
