import PolyGeometry
import simd
import XCTest
@testable import PolyCore

/// Drives the knife the way the viewport does: with screen points.
final class KnifeSessionTests: XCTestCase {
    private static let size = SIMD2(1200.0, 800.0)

    private func camera(from eye: SIMD3<Double>, orthographic: Bool = false, meshToWorld: simd_double4x4 = matrix_identity_double4x4) -> QuadDrawView {
        let look = CameraMath.lookAt(eye: eye, target: .zero, up: abs(eye.x) + abs(eye.z) < 1e-9 ? [0, 0, -1] : [0, 1, 0])
        let aspect = Self.size.x / Self.size.y
        let lens = orthographic ? CameraMath.orthographic(width: 4, aspectRatio: aspect, near: 0.1, far: 100)
            : CameraMath.perspective(focalLengthMM: 35, aspectRatio: aspect, near: 0.1, far: 100)
        return QuadDrawView(viewProjection: lens * look, cageToWorld: meshToWorld, viewport: Self.size)
    }

    private func screen(_ p: SIMD3<Double>, _ view: QuadDrawView) throws -> SIMD2<Double> { try XCTUnwrap(view.screen(p)) }

    func testEyeOfPerspectiveAndParallelViews() throws {
        let place = SIMD3(1.0, 2, 3)
        guard case .position(let eye)? = camera(from: place).eye else { return XCTFail("perspective") }
        XCTAssertLessThan(simd_distance(eye, place), 1e-6)
        guard case .direction(let sight)? = camera(from: place, orthographic: true).eye else { return XCTFail("parallel") }
        XCTAssertLessThan(simd_distance(sight, -simd_normalize(place)), 1e-6)
        // A moved, turned and stretched object sees the eye in its own space.
        let toWorld = Transform(translation: [0.4, 0.1, -0.2], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 30), scale: [2, 1, 0.5]).matrix
        guard case .position(let local)? = camera(from: place, meshToWorld: toWorld).eye else { return XCTFail("object") }
        XCTAssertLessThan(simd_distance(toWorld.transformPoint(local), place), 1e-6)
    }

    func testSnapsToPointsThenMiddlesThenEdgesThenFaces() throws {
        let mesh = MeshHandle.cube(size: [2, 2, 2]), view = camera(from: [2, 3, 4]), session = KnifeSession(mesh: mesh)
        func target(_ p: SIMD3<Double>, _ offset: SIMD2<Double> = .zero, _ options: KnifeSession.Options = .init()) throws -> KnifeSession.Target? {
            session.target(at: try screen(p, view) + offset, in: view, options: options)
        }
        XCTAssertEqual(try target([1, 1, 1], [4, 3])?.snap, .vertex)
        XCTAssertEqual(try target([0, 1, 1], [3, 3])?.snap, .midpoint)
        XCTAssertEqual(try target([0, 1, 1], [3, 3])?.position ?? .zero, [0, 1, 1])
        XCTAssertEqual(try target([0, 1, 1], [3, 3], .init(snapsToMidpoints: false))?.snap, .edge)
        let edge = try XCTUnwrap(target([0.5, 1, 1], [0, 2]))
        XCTAssertEqual(edge.snap, .edge)
        XCTAssertLessThan(simd_distance(edge.position, [0.5, 1, 1]), 0.02, "Perspective must not shift the place on the edge")
        XCTAssertEqual(try target([0.4, 1, 0.3])?.snap, .face)
        XCTAssertNil(session.target(at: [2, 2], in: view), "Beside the mesh")
        // The far corner is hidden, so the face in front takes the click.
        XCTAssertEqual(try target([-1, -1, -1])?.snap, .face)
    }

    func testClicksMakeAPathThatPreviewsAppliesAndSteps() throws {
        let cube = MeshHandle.cube(size: [2, 2, 2]), mesh = try cube.subdivideFaces(faceIDs: cube.faces.map(\.id), cuts: 2).get()
        for orthographic in [false, true] {
            let view = camera(from: [2, 3, 4], orthographic: orthographic)
            var session = KnifeSession(mesh: mesh)
            try session.click(screen([-0.8, 1, 0.2], view), in: view)
            XCTAssertFalse(session.canApply)
            // The preview crosses the top and the front.
            try session.hover(screen([0.2, -0.5, 1], view), in: view)
            XCTAssertNil(session.problem)
            XCTAssertGreaterThanOrEqual(session.live.count, 4)
            for (a, b) in zip(session.live, session.live.dropFirst()) { XCTAssertLessThan(simd_distance(a.end, b.start), 1e-9, "One unbroken line") }
            let previewed = session.live
            try session.click(screen([0.2, -0.5, 1], view), in: view)
            XCTAssertEqual(session.segments, previewed)
            try session.click(screen([1, 0.1, 0.4], view), in: view)
            XCTAssertEqual(session.points.count, 3)
            let count = session.segments.count
            try session.close(in: view)
            XCTAssertTrue(session.isClosed)
            XCTAssertThrowsError(try session.click(screen([0, 1, 0], view), in: view))
            let closed = try mesh.cut(along: session.segments).get().mesh
            XCTAssertEqual(closed.signedVolume, mesh.signedVolume, accuracy: 1e-9)
            XCTAssertEqual(try closed.tJunctions(), 0)
            // Delete first opens the loop, then takes points back.
            session.removeLast()
            XCTAssertEqual(session.segments.count, count)
            session.removeLast()
            XCTAssertEqual(session.segments, previewed)
            session.removeLast()
            XCTAssertEqual(session.points.count, 1)
            XCTAssertFalse(session.canApply)
            session.removeLast()
            XCTAssertFalse(session.removeLast())
        }
    }

    func testClickingTheFirstPointClosesTheLoop() throws {
        let mesh = MeshHandle.cube(size: [2, 2, 2]), view = camera(from: [0, 6, 0])
        var session = KnifeSession(mesh: mesh)
        for p in [[-0.5, 1, -0.5], [0.5, 1, -0.5], [0.4, 1, 0.5], [-0.5, 1, -0.5]] as [SIMD3<Double>] { try session.click(screen(p, view), in: view) }
        XCTAssertTrue(session.isClosed)
        XCTAssertEqual(session.points.count, 3)
        let result = try mesh.cut(along: session.segments).get()
        XCTAssertEqual(result.mesh.faceCount, 8)
        XCTAssertEqual(result.remap.selectedResult.count, 3)
    }

    func testCutThroughReachesTheHiddenSide() throws {
        let mesh = MeshHandle.cube(size: [2, 2, 2]), view = camera(from: [0, 0, 8])
        for through in [false, true] {
            var session = KnifeSession(mesh: mesh)
            for x in [-1.0, 1] { try session.click(screen([x, 0, 1], view), in: view, options: .init(cutsThrough: through)) }
            let result = try mesh.cut(along: session.segments).get().mesh
            let back = result.faces.filter { result.faceNormal(faceID: $0.id).z < -0.9 }.count
            XCTAssertEqual(back, through ? 2 : 1)
        }
    }

    func testAQuickPreviewOnADenseMesh() throws {
        let mesh = MeshHandle.uvSphere(radius: 1, segments: 256, rings: 128), view = camera(from: [0, 0, 4])
        var session = KnifeSession(mesh: mesh)
        try session.click(screen([-0.6, 0.3, 0.74], view), in: view)
        let start = ContinuousClock.now
        for i in 0..<10 { try session.hover(screen([0.6, 0.03 * Double(i), 0.79], view), in: view) }
        print("knife hover on \(mesh.faceCount) faces", (ContinuousClock.now - start) / 10)
        XCTAssertGreaterThan(session.live.count, 30)
        XCTAssertNoThrow(try mesh.cut(along: session.live).get())
    }

    func testNearestPlaceNamesAVertexAnEdgeOrAFace() throws {
        let mesh = MeshHandle.cube(size: [2, 2, 2])
        guard case .vertex(let id)? = try mesh.knifePoint(near: [1, 1, 1]) else { return XCTFail("vertex") }
        XCTAssertEqual(mesh.position(id), [1, 1, 1])
        guard case .edge? = try mesh.knifePoint(near: [0.5, 1, 1]) else { return XCTFail("edge") }
        guard case .face? = try mesh.knifePoint(near: [0.5, 1.001, 0.2]) else { return XCTFail("face") }
        XCTAssertNil(try mesh.knifePoint(near: [0, 0, 0]))
        // Points on different faces are joined over the edge between them.
        let path = try mesh.knifePath([.edge(try XCTUnwrap(edgeID(mesh, [-1, 1, 0])), fraction: 0.5),
                                       try XCTUnwrap(mesh.knifePoint(near: [0.9, 1, 0])), try XCTUnwrap(mesh.knifePoint(near: [1, 0.2, 0]))])
        XCTAssertEqual(path.count, 3)
        XCTAssertNoThrow(try mesh.cut(along: path).get())
    }

    private func edgeID(_ mesh: MeshHandle, _ middle: SIMD3<Double>) -> UInt64? {
        mesh.edges.first { simd_distance((mesh.position($0.v0) + mesh.position($0.v1)) / 2, middle) < 1e-9 }?.id
    }

    @MainActor
    func testTheDocumentGetsOneUndoStepAndTheCutSelected() throws {
        let mesh = MeshHandle.cube(size: [2, 2, 2]), root = CollectionID(), id = ObjectID()
        func scene(locked: Bool = false) -> DocumentSnapshot {
            var object = SceneObject(id: id, name: "Cube", collectionID: root, kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
            object.locked = locked
            return DocumentSnapshot(rootCollectionID: root, collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [id])],
                                    objects: [id: object], objectOrder: [id], meshes: [mesh.meshID: mesh])
        }
        let selection = SelectionState(mode: .edit, domain: .face, selectedObjectIDs: [id], activeObjectID: id)
        let path = try mesh.knifePath([.edge(try XCTUnwrap(edgeID(mesh, [-1, 1, 0])), fraction: 0.5), .edge(try XCTUnwrap(edgeID(mesh, [1, 1, 0])), fraction: 0.5)])
        let output = try MeshEditOperation.cutPath(id, path).prepare(label: "Knife", snapshot: scene(), selection: selection)
        let history = TransactionHistory(initialSnapshot: scene(), initialSelection: selection)
        XCTAssertTrue(history.commit(command: output.command).isCommitted)
        XCTAssertEqual(history.committedSnapshot.meshes[mesh.meshID]?.faceCount, 7)
        XCTAssertEqual(history.currentSelection.domain, .edge)
        XCTAssertEqual(history.currentSelection.components(for: id).edges.count, 1)
        XCTAssertEqual(try history.undo().get(), "Knife")
        XCTAssertEqual(history.committedSnapshot.meshes[mesh.meshID]?.contentHashHex, mesh.contentHashHex)
        XCTAssertFalse(history.canUndo)
        XCTAssertThrowsError(try MeshEditOperation.cutPath(id, path).prepare(label: "Knife", snapshot: scene(locked: true), selection: selection))
        XCTAssertThrowsError(try MeshEditOperation.cutPath(id, []).prepare(label: "Knife", snapshot: scene(), selection: selection))
    }
}
