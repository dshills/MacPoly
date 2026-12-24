import XCTest
import simd
@testable import PolyCore

/// Inset with a border of its own for every face, for the app, agents and scripts.
final class InsetEachFaceTests: XCTestCase {
    private func editing(_ mesh: MeshHandle, faces: Set<UInt64>) -> (TransactionHistory, MeshID) {
        var scene = DocumentSnapshot.makeDefault()
        let id = MeshID(), object = SceneObject(name: "Box", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: id)))
        scene.meshes[id] = mesh
        scene.objects[object.id] = object
        scene.objectOrder.append(object.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        var selection = SelectionState(mode: .edit, domain: .face, selectedObjectIDs: [object.id], activeObjectID: object.id), parts = MeshComponentSelection()
        parts[.face] = faces
        selection.setComponents(parts, for: object.id)
        return (TransactionHistory(initialSnapshot: scene, initialSelection: selection), id)
    }

    func testEveryFaceOfACubeGetsItsOwnBorder() throws {
        let cube = MeshHandle.cube(size: SIMD3(repeating: 2)), faces = cube.faces.map(\.id)
        XCTAssertThrowsError(try cube.insetFaces(faceIDs: faces, thickness: 0.2).get(), "Faces around a corner have no common plane.")
        let made = try cube.insetFaces(faceIDs: faces, thickness: 0.2, depth: -0.1, individual: true).get()
        XCTAssertEqual([made.mesh.vertexCount, made.mesh.faceCount], [32, 30])
        XCTAssertTrue(made.mesh.validate().isValid)
        XCTAssertEqual(made.remap.selectedResult, faces, "The smaller faces keep their numbers.")
        XCTAssertEqual(Set(made.remap.createdVertices).count, 24)
        XCTAssertEqual(Set(made.remap.createdFaces).count, 24)
        for id in faces {
            let normal = cube.faceNormal(faceID: id)
            let points = made.mesh.corners.filter { corner in made.mesh.faces.first { $0.id == id }.map { face in
                Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount) }?.contains(made.mesh.corners.firstIndex { $0.id == corner.id }!) == true }
            XCTAssertEqual(points.count, 4)
            for point in points {
                let place = SIMD3<Double>(pgVec3d: try XCTUnwrap(made.mesh.findVertex(id: point.vertexID)).position)
                XCTAssertEqual(simd_dot(place, normal), 0.9, accuracy: 1e-9, "Every face sinks along its own direction.")
            }
        }
    }

    func testNeighborsInOnePlaneShareABorderOnlyWithoutIt() throws {
        let cube = MeshHandle.cube(size: SIMD3(repeating: 2))
        let cut = try XCTUnwrap(cube.edges.lazy.compactMap { try? cube.loopCut(startEdgeID: $0.id).get().mesh }.first)
        let pair = try XCTUnwrap(cut.faces.lazy.map { face in
            cut.faces.filter { simd_distance(cut.faceNormal(faceID: $0.id), cut.faceNormal(faceID: face.id)) < 1e-6 }.map(\.id)
        }.first { $0.count == 2 })
        let shared = try cut.insetFaces(faceIDs: pair, thickness: 0.1).get().mesh, each = try cut.insetFaces(faceIDs: pair, thickness: 0.1, individual: true).get().mesh
        XCTAssertEqual(shared.faceCount - cut.faceCount, 6)
        XCTAssertEqual(each.faceCount - cut.faceCount, 8)
    }

    func testOnePassEqualsInsettingOneFaceAfterAnother() throws {
        let ball = MeshHandle.uvSphere(radius: 1, segments: 12, rings: 7), faces = ball.faces.map(\.id)
        let once = try ball.insetFaces(faceIDs: faces.reversed(), thickness: 0.02, depth: 0.05, individual: true).get()
        var steps = ball
        for id in faces { steps = try steps.insetFaces(faceIDs: [id], thickness: 0.02, depth: 0.05).get().mesh }
        XCTAssertEqual([once.mesh.vertexCount, once.mesh.edgeCount, once.mesh.faceCount], [steps.vertexCount, steps.edgeCount, steps.faceCount])
        XCTAssertEqual(once.remap.selectedResult, faces)
        func places(_ mesh: MeshHandle) -> [SIMD3<Double>] { withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) } } }
        for (a, b) in zip(places(once.mesh), places(steps)) { XCTAssertLessThan(simd_distance(a, b), 1e-9) }
        XCTAssertTrue(once.mesh.validate().isValid)
    }

    /// Faces of sculpted and subdivided shapes are rarely quite flat.
    func testABentFaceWorksOnItsOwn() throws {
        let bent = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [1, 0, 0], [1, 0.1, 1], [0, 0, 1]], faceCornerCounts: [4], faceVertexIndices: [0, 3, 2, 1]).get().mesh
        XCTAssertEqual(bent.faceCount, 1)
        XCTAssertThrowsError(try bent.insetFaces(faceIDs: bent.faces.map(\.id), thickness: 0.1).get())
        let made = try bent.insetFaces(faceIDs: bent.faces.map(\.id), thickness: 0.1, individual: true).get().mesh
        XCTAssertEqual(made.faceCount, 5)
        XCTAssertTrue(made.validate().isValid)
    }

    func testItIsOneStepThatCanBeSwitchedAfterwards() throws {
        let cube = MeshHandle.cube(size: SIMD3(repeating: 2)), top = cube.faces.map(\.id)
        let (history, id) = editing(cube, faces: Set(top))
        let action = try LastAction(.inset(thickness: 0.2, depth: 0, individual: true), label: "Inset Faces")
        XCTAssertTrue(history.commit(command: try action.command(in: history.currentSnapshot, selection: history.currentSelection)).isCommitted)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.currentSnapshot.meshes[id]?.faceCount, 30)
        XCTAssertEqual(history.currentSelection.componentCount(in: .face), 6)
        XCTAssertEqual(MeshEditOperation.inset(thickness: 0.2, depth: 0).actionFields.last?.id, "individual")
        let off = try action.setting("individual", to: 0)
        XCTAssertThrowsError(try off.command(in: history.currentSnapshot, selection: SelectionState(mode: .edit, domain: .face)))
    }

    func testTooWideBordersAreRefused() throws {
        let cube = MeshHandle.cube(size: SIMD3(repeating: 2))
        XCTAssertThrowsError(try cube.insetFaces(faceIDs: cube.faces.map(\.id), thickness: 1.5, individual: true).get())
        XCTAssertThrowsError(try cube.insetFaces(faceIDs: [], thickness: 0.1, individual: true).get())
    }

    /// The live view repeats the whole edit for every move of the slider, so it must not grow with the square of the faces.
    func testManyFacesStayQuick() throws {
        let ball = MeshHandle.uvSphere(radius: 1, segments: 96, rings: 48), start = ContinuousClock.now
        let made = try ball.insetFaces(faceIDs: ball.faces.map(\.id), thickness: 0.0002, individual: true).get()
        let time = ContinuousClock.now - start
        print("INSET EACH \(ball.faceCount): \(time)")
        XCTAssertEqual(made.remap.selectedResult.count, ball.faceCount)
        XCTAssertLessThan(time, .seconds(20))
    }
}
