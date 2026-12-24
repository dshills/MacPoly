import XCTest
import simd
@testable import PolyCore

final class PrecisionTests: XCTestCase {
    private let size = SIMD2<Double>(800, 600)
    private let camera = CameraMath.perspective(focalLengthMM: 36, aspectRatio: 800.0 / 600, near: 0.1, far: 100)
        * CameraMath.lookAt(eye: SIMD3(3, 4, 6), target: .zero, up: SIMD3(0, 1, 0))

    /// A box of 2 m at the center, and what `edit` adds.
    private func makeScene(_ edit: (inout DocumentSnapshot, (Transform, ObjectID?) -> SceneObject) -> Void = { _, _ in }) -> (DocumentSnapshot, SceneObject) {
        var scene = DocumentSnapshot.makeDefault()
        scene.objects = [:]
        scene.objectOrder = []
        scene.collections[scene.rootCollectionID]?.objectIDs = []
        let root = scene.rootCollectionID, key = MeshID()
        scene.meshes[key] = .cube(size: SIMD3(repeating: 2))
        scene.meshNames[key] = "Box"
        let make = { (transform: Transform, parent: ObjectID?) in
            SceneObject(name: UUID().uuidString, collectionID: root, parentID: parent, transform: transform, kind: .mesh(.init(meshID: key)))
        }
        let box = make(Transform(), nil)
        add(box, to: &scene)
        edit(&scene, make)
        return (scene, box)
    }

    private func add(_ object: SceneObject, to scene: inout DocumentSnapshot) {
        scene.objects[object.id] = object
        scene.objectOrder.append(object.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
    }

    private func pointer(at world: SIMD3<Double>) throws -> SIMD2<Double> {
        let point = try XCTUnwrap(CameraMath.project(worldPoint: world, viewProjection: camera, viewportSize: size))
        return SIMD2(point.x, point.y)
    }

    private func near(_ a: SIMD3<Double>?, _ b: SIMD3<Double>, _ accuracy: Double = 1e-6, line: UInt = #line) {
        guard let a else { return XCTFail("No result", line: line) }
        XCTAssertLessThan(simd_distance(a, b), accuracy, "\(a) is not \(b)", line: line)
    }

    func testEachTargetIsFound() throws {
        let (scene, box) = makeScene()
        func snap(_ kind: SnapTargetKind, pointAt world: SIMD3<Double>, from pivot: SIMD3<Double> = SIMD3(5, 0, 0)) throws -> SnapResult? {
            try SnapScene(snapshot: scene, excluding: [], settings: SnapSettings(enabled: true, targets: [kind]))
                .snap(raw: world, pivot: pivot, cursor: pointer(at: world), viewProjection: camera, viewport: size)
        }
        let beside = 0.02
        for (kind, aim, expected) in [
            (SnapTargetKind.vertex, SIMD3(1 - beside, 1, 1), SIMD3<Double>(1, 1, 1)),
            (.edgeMidpoint, SIMD3(beside, 1, 1), SIMD3(0, 1, 1)),
            (.faceCenter, SIMD3(beside, 1, 0), SIMD3(0, 1, 0)),
            (.faceSurface, SIMD3(0.3, 1, 0.4), SIMD3(0.3, 1, 0.4)),
            (.edge, SIMD3(0.37, 1, 1), SIMD3(0.37, 1, 1))
        ] {
            let found = try snap(kind, pointAt: aim)
            XCTAssertEqual(found?.targetKind, kind)
            XCTAssertEqual(found?.sourceObjectID, box.id)
            near(found?.snappedPosition, expected, 1e-5)
        }
        // From x = 0.25, the shortest way to the front edge meets it at x = 0.25.
        let foot = try snap(.perpendicular, pointAt: SIMD3(0.25 + beside, 1, 1), from: SIMD3(0.25, 3, 4))
        XCTAssertEqual(foot?.targetKind, .perpendicular)
        near(foot?.snappedPosition, SIMD3(0.25, 1, 1))
        XCTAssertNil(try snap(.perpendicular, pointAt: SIMD3(0.6, 1, 1), from: SIMD3(0.25, 3, 4)), "Only near the right angle")
        XCTAssertNil(try snap(.vertex, pointAt: SIMD3(0.5, 1, 1)))
    }

    func testExactPointsWinOverEdgesAndSurfaces() throws {
        let (scene, _) = makeScene()
        let magnets = try SnapScene(snapshot: scene, excluding: [], settings: SnapSettings(enabled: true, targets: Set(SnapTargetKind.allCases)))
        func kind(_ world: SIMD3<Double>) throws -> SnapTargetKind? {
            magnets.snap(raw: world, pivot: SIMD3(9, 9, 9), cursor: try pointer(at: world), viewProjection: camera, viewport: size)?.targetKind
        }
        XCTAssertEqual(try kind(SIMD3(0.99, 1, 1)), .vertex)
        XCTAssertEqual(try kind(SIMD3(0.5, 1, 1)), .edge)
        XCTAssertEqual(try kind(SIMD3(0.4, 1, 0.4)), .faceSurface)
        XCTAssertEqual(try kind(SIMD3(9, 3, -9)), .grid)
    }

    func testAnEditSnapsToTheRestOfItsOwnMeshButNotToHiddenOrMovingParts() throws {
        var (scene, box) = makeScene()
        let key = try XCTUnwrap(box.kind.meshData?.meshID), mesh = try XCTUnwrap(scene.meshes[key])
        func vertex(_ place: SIMD3<Double>) throws -> UInt64 {
            try XCTUnwrap(mesh.vertices.first { simd_distance(SIMD3<Double>(pgVec3d: $0.position), place) < 1e-9 }).id
        }
        let moved = try vertex(SIMD3(1, 1, 1))
        func snap(_ target: SnapTargetKind, _ world: SIMD3<Double>) throws -> SnapResult? {
            try SnapScene(snapshot: scene, excluding: [box.id], moving: [box.id: [moved]], settings: SnapSettings(enabled: true, targets: [target]))
                .snap(raw: world, pivot: SIMD3(1, 1, 1), cursor: pointer(at: world), viewProjection: camera, viewport: size)
        }
        XCTAssertNil(try snap(.vertex, SIMD3(1, 1, 1)))
        near(try snap(.vertex, SIMD3(-1, 1, 1))?.snappedPosition, SIMD3(-1, 1, 1))
        XCTAssertNil(try snap(.faceCenter, SIMD3(0, 1, 0)), "The top moves with its corner")

        // Hide the faces around one corner. Its point no longer attracts anything.
        let corner = try vertex(SIMD3(-1, 1, 1))
        scene.meshes[key] = try mesh.hidingParts([corner], in: .vertex)
        XCTAssertNil(try snap(.vertex, SIMD3(-1, 1, 1)))
    }

    func testStepsCountFromTheStartAlongTheChosenDirections() {
        let start = SIMD3<Double>(0.13, 0, 0)
        near(SnapEngine.snapToGrid(position: SIMD3(0.62, 0, 0), increment: 0.25), SIMD3(0.5, 0, 0))
        near(SnapEngine.snapToGrid(position: SIMD3(0.62, 0, 0), increment: 0.25, referenceOrigin: start, fromStart: true), SIMD3(0.63, 0, 0))
        let turned = Transform(rotation: Quatd(axis: SIMD3(0, 1, 0), angleDegrees: 45)).matrix.upperLeft3x3
        let along = SnapEngine.snapToGrid(position: start + turned.columns.0 * 0.9, increment: 0.5, constraint: .axis(.x),
                                          referenceOrigin: start, basis: turned, fromStart: true)
        near(along, start + turned.columns.0)
    }

    func testDirections() throws {
        let turn = Quatd(axis: SIMD3(0, 0, 1), angleDegrees: 90)
        var child: SceneObject!
        var (scene, box) = makeScene { scene, make in
            let parent = make(Transform(rotation: turn, scale: SIMD3(2, 2, 2)), nil)
            child = make(Transform(translation: SIMD3(1, 0, 0), rotation: turn), parent.id)
            self.add(parent, to: &scene)
            self.add(child, to: &scene)
        }
        var selection = SelectionState(selectedObjectIDs: [child.id], activeObjectID: child.id)
        near(scene.transformAxes(.world, selection: selection).columns.0, SIMD3(1, 0, 0))
        near(scene.transformAxes(.parent, selection: selection).columns.0, SIMD3(0, 1, 0))
        near(scene.transformAxes(.local, selection: selection).columns.0, SIMD3(-1, 0, 0))
        near(scene.transformAxes(.normal, selection: selection).columns.0, SIMD3(-1, 0, 0))
        selection.cursorRotation = turn
        near(scene.transformAxes(.cursor, selection: selection).columns.1, SIMD3(-1, 0, 0))
        let view = simd_double3x3(columns: (SIMD3(0, 0, -1), SIMD3(0, 1, 0), SIMD3(1, 0, 0)))
        near(scene.transformAxes(.view, selection: selection, view: view).columns.2, SIMD3(1, 0, 0))

        // On parts, Z points out of the surface. An edge lies along Y.
        let key = try XCTUnwrap(box.kind.meshData?.meshID), mesh = try XCTUnwrap(scene.meshes[key])
        let top = try XCTUnwrap(mesh.faces.first { mesh.faceNormal(faceID: $0.id).y > 0.9 }).id
        scene.objects[box.id]?.transform.rotation = Quatd(axis: SIMD3(1, 0, 0), angleDegrees: 90)
        var parts = SelectionState(mode: .edit, domain: .face, selectedObjectIDs: [box.id], activeObjectID: box.id, selectedFaceIDs: [top], activeElementID: top)
        near(scene.transformAxes(.normal, selection: parts).columns.2, SIMD3(0, 0, 1))
        for domain in ComponentDomain.allCases {
            parts.domain = domain
            parts.selectedVertexIDs = [mesh.vertices[0].id]
            parts.selectedEdgeIDs = [mesh.edges[0].id]
            parts.activeElementID = nil
            let axes = scene.transformAxes(.normal, selection: parts)
            XCTAssertEqual(axes.determinant, 1, accuracy: 1e-9)
            if domain == .edge {
                let ends = [mesh.edges[0].v0, mesh.edges[0].v1].map { scene.worldMatrix(objectID: box.id).transformPoint(SIMD3<Double>(pgVec3d: mesh.findVertex(id: $0)!.position)) }
                XCTAssertEqual(abs(simd_dot(axes.columns.1, simd_normalize(ends[1] - ends[0]))), 1, accuracy: 1e-9)
            }
        }
    }

    func testTurningPoints() throws {
        var other: SceneObject!
        let (scene, box) = makeScene { scene, make in
            other = make(Transform(translation: SIMD3(6, 0, 0), scale: SIMD3(2, 1, 1)), nil)
            self.add(other, to: &scene)
        }
        var both = SelectionState(selectedObjectIDs: [box.id, other.id], activeObjectID: other.id, cursor3D: SIMD3(1, 2, 3))
        near(scene.transformPivot(.median, selection: both), SIMD3(3, 0, 0))
        near(scene.transformPivot(.bounds, selection: both), SIMD3(3.5, 0, 0))
        near(scene.transformPivot(.activeElement, selection: both), SIMD3(6, 0, 0))
        near(scene.transformPivot(.cursor3D, selection: both), SIMD3(1, 2, 3))
        both.selectedObjectIDs = []
        XCTAssertNil(scene.transformPivot(.cursor3D, selection: both))

        let mesh = try XCTUnwrap(scene.meshes[box.kind.meshData!.meshID])
        let picked = mesh.vertices.filter { $0.position.y > 0 || ($0.position.x > 0 && $0.position.z > 0) }
        let parts = SelectionState(mode: .edit, domain: .vertex, selectedObjectIDs: [box.id], activeObjectID: box.id, selectedVertexIDs: Set(picked.map(\.id)))
        near(scene.transformPivot(.bounds, selection: parts), .zero)
        near(scene.transformPivot(.median, selection: parts), SIMD3(0.2, 0.6, 0.2))
    }

    func testObjectsMoveTurnAndResizeAroundThePivot() throws {
        var parent: SceneObject!, child: SceneObject!
        let (scene, box) = makeScene { scene, make in
            parent = make(Transform(translation: SIMD3(2, 0, 0), rotation: Quatd(axis: SIMD3(0, 1, 0), angleDegrees: 90), scale: SIMD3(2, 2, 2)), nil)
            child = make(Transform(translation: SIMD3(1, 0, 0)), parent.id)
            self.add(parent, to: &scene)
            self.add(child, to: &scene)
        }
        func result(_ request: MeshEditTransform, _ ids: [ObjectID]) throws -> DocumentSnapshot {
            var next = scene
            for (id, transform) in try request.objectTransforms(ids, in: scene) { next.objects[id]?.transform = transform }
            return next
        }
        let pivot = SIMD3<Double>(1, 1, 0)
        let spin = Transform(translation: pivot).matrix * Transform(rotation: Quatd(axis: SIMD3(0, 0, 1), angleDegrees: 30)).matrix
            * Transform(translation: -pivot).matrix
        for (motion, expected) in [
            (MeshEditTransform.Motion.move(SIMD3(0, 1, 2)), Transform(translation: SIMD3(0, 1, 2)).matrix),
            (.rotate(degrees: 30, axis: SIMD3(0, 0, 1)), spin),
            (.scale(SIMD3(repeating: 3)), Transform(translation: pivot).matrix * Transform(scale: SIMD3(repeating: 3)).matrix * Transform(translation: -pivot).matrix)
        ] {
            // A child whose parent is selected too follows its parent once, not twice.
            for ids in [[box.id], [child.id], [parent.id, child.id]] {
                let after = try result(MeshEditTransform(motion, pivot: pivot), ids)
                for id in ids {
                    let point = SIMD3<Double>(0.3, -0.7, 0.9)
                    near(after.worldMatrix(objectID: id).transformPoint(point), expected.transformPoint(scene.worldMatrix(objectID: id).transformPoint(point)), 1e-9)
                }
            }
        }
        // Each around its own center: the places stay.
        let own = try result(MeshEditTransform(.scale(SIMD3(repeating: 2)), pivot: pivot, individualOrigins: true), [box.id, child.id])
        near(own.worldMatrix(objectID: child.id).transformPoint(.zero), scene.worldMatrix(objectID: child.id).transformPoint(.zero))
        // World X is the turned parent's own Z.
        let wide = try result(MeshEditTransform(.scale(SIMD3(2, 1, 1)), pivot: SIMD3(2, 0, 0)), [parent.id])
        near(wide.objects[parent.id]?.transform.scale, SIMD3(2, 2, 4), 1e-9)
    }

    func testAnObjectMoveIsAdjustedAndRepeated() throws {
        let (scene, box) = makeScene()
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: SelectionState(selectedObjectIDs: [box.id], activeObjectID: box.id))
        var action = try LastAction(MeshEditTransform(.move(SIMD3(2, 0, 0)), pivot: .zero, constraint: .axis(.x)), objects: [box.id], label: "Move")
        XCTAssertTrue(history.commit(command: try action.command(in: scene, selection: history.currentSelection)).isCommitted)
        action = try action.setting("moveY", to: 1)
        XCTAssertTrue(history.replaceNewestStep(try XCTUnwrap(history.newestStep)) { try action.command(in: $0, selection: $1) }.isCommitted)
        XCTAssertEqual(history.undoCount, 1)
        near(history.currentSnapshot.objects[box.id]?.transform.translation, SIMD3(2, 1, 0))
        let next = try action.again(selection: history.currentSelection, pivot: SIMD3(2, 1, 0))
        XCTAssertTrue(history.commit(command: try next.command(in: history.currentSnapshot, selection: history.currentSelection)).isCommitted)
        near(history.currentSnapshot.objects[box.id]?.transform.translation, SIMD3(4, 2, 0))
        XCTAssertEqual(history.undoCount, 2)
        XCTAssertThrowsError(try action.again(selection: SelectionState(mode: .edit)))
    }

    func testSurfacesBehindHiddenFacesAttract() throws {
        var (scene, box) = makeScene()
        let key = box.kind.meshData!.meshID, mesh = scene.meshes[key]!
        let top = try XCTUnwrap(mesh.faces.first { mesh.faceNormal(faceID: $0.id).y > 0.9 }).id
        scene.meshes[key] = try mesh.hidingParts([top], in: .face)
        let aim = SIMD3<Double>(0, 1, 0)
        let found = try SnapScene(snapshot: scene, excluding: [], settings: SnapSettings(enabled: true, targets: [.faceSurface]))
            .snap(raw: aim, pivot: .zero, cursor: pointer(at: aim), viewProjection: camera, viewport: size)
        // The line from the eye goes on through the opening to the inside of the far walls or the floor.
        let place = try XCTUnwrap(found?.snappedPosition)
        XCTAssertLessThan(place.y, 1 - 1e-6)
        XCTAssertEqual(max(abs(place.x), abs(place.y), abs(place.z)), 1, accuracy: 1e-6)
    }

    func testAMoveToNowhereIsRefused() {
        let (scene, box) = makeScene()
        XCTAssertThrowsError(try MeshEditTransform(.move(SIMD3(.nan, 0, 0)), pivot: .zero).objectTransforms([box.id], in: scene))
    }
}
