import Foundation
import XCTest
import simd
@testable import PolyCore

final class ReferencePictureTests: XCTestCase {
    private func image(_ name: String = "Side.png", width: Int = 400, height: Int = 200) -> PolyCore.ImageResource {
        PolyCore.ImageResource(name: name, format: .png, width: width, height: height, encodedBytes: Data(name.utf8))
    }

    private func picture(_ image: PolyCore.ImageResource, _ change: (inout ReferencePicture) -> Void = { _ in }) -> ReferencePicture {
        var result = ReferencePicture(name: "Side", imageID: image.id, size: SIMD2(4, 2))
        change(&result)
        return result
    }

    private func history(_ pictures: [(picture: ReferencePicture, image: PolyCore.ImageResource)]) throws -> TransactionHistory {
        let history = TransactionHistory(initialSnapshot: .makeDefault())
        XCTAssertTrue(history.commit(command: try ReferencePicture.add(pictures, in: history.currentSnapshot)).isCommitted)
        return history
    }

    // MARK: - REF-01

    func testAddUndoRedoDuplicateAndRemove() throws {
        let file = image(), first = picture(file)
        let start = DocumentSnapshot.makeDefault(), history = TransactionHistory(initialSnapshot: start)
        let command = try ReferencePicture.add([(first, file)], in: start)
        guard case .batch(_, "Add Reference Picture") = command else { return XCTFail("Named for the Undo menu") }
        XCTAssertTrue(history.commit(command: command).isCommitted)
        XCTAssertEqual(history.undoCount, 1, "Picture and file arrive in one step")
        XCTAssertEqual(history.currentSnapshot.referencePictures, [first])
        XCTAssertEqual(history.currentSnapshot.images[file.id], file)
        XCTAssertNotEqual(history.currentSnapshot.semanticHash(), start.semanticHash())
        XCTAssertEqual(history.currentSnapshot.objects, start.objects)

        XCTAssertTrue(history.commit(command: try ReferencePicture.duplicate(first.id, in: history.currentSnapshot)).isCommitted)
        let both = history.currentSnapshot.referencePictures
        XCTAssertEqual(both.map(\.name), ["Side", "Side 2"])
        XCTAssertEqual(both[1].imageID, file.id, "The copy shares the stored file")
        XCTAssertNotEqual(both[1].id, first.id)
        XCTAssertNotEqual(both[1].position, first.position)

        XCTAssertTrue(history.commit(command: try ReferencePicture.remove(first.id, in: history.currentSnapshot)).isCommitted)
        XCTAssertNotNil(history.currentSnapshot.images[file.id], "The copy still uses the file")
        XCTAssertTrue(history.commit(command: try ReferencePicture.remove(both[1].id, in: history.currentSnapshot)).isCommitted)
        XCTAssertNil(history.currentSnapshot.images[file.id])
        XCTAssertEqual(history.currentSnapshot.semanticHash(), start.semanticHash())

        for _ in 0..<2 { _ = try history.undo().get() }
        XCTAssertEqual(history.currentSnapshot.referencePictures, both)
        XCTAssertEqual(history.currentSnapshot.images[file.id], file)
        for _ in 0..<2 { _ = try history.undo().get() }
        XCTAssertEqual(history.currentSnapshot.semanticHash(), start.semanticHash())
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.referencePictures, [first])
    }

    func testImagesSharedWithMaterialsAreKept() throws {
        let file = image(), history = try history([(picture(file), file)])
        let material = MaterialResource(name: "Paint", baseColorTexture: TextureBinding(imageID: file.id))
        XCTAssertTrue(history.commit(command: .createMaterial(material: material)).isCommitted)
        let id = history.currentSnapshot.referencePictures[0].id
        XCTAssertTrue(history.commit(command: try ReferencePicture.remove(id, in: history.currentSnapshot)).isCommitted)
        XCTAssertNotNil(history.currentSnapshot.images[file.id])
    }

    func testRemovingUnusedResourcesKeepsReferenceFiles() throws {
        let file = image(), stray = image("Stray.png"), history = try history([(picture(file), file)])
        XCTAssertTrue(history.commit(command: .addImage(image: stray)).isCommitted)
        XCTAssertTrue(history.commit(command: .removeUnusedResources).isCommitted)
        XCTAssertNotNil(history.currentSnapshot.images[file.id])
        XCTAssertNil(history.currentSnapshot.images[stray.id])
        XCTAssertFalse(history.currentSnapshot.referencedImages().contains(file.id), "Render and export checks read this set")
    }

    func testUndoAcrossObjectEditsRestoresPictures() throws {
        let file = image(), history = try history([(picture(file), file)])
        let object = try XCTUnwrap(history.currentSnapshot.objectOrder.first), id = history.currentSnapshot.referencePictures[0].id
        let move = try ReferencePicture.edit(id, in: history.currentSnapshot) { $0.position.x = 3 }
        XCTAssertTrue(history.commit(command: .batch(commands: [
            .setTransform(objectID: object, transform: Transform(translation: SIMD3(1, 2, 3))), move], label: "Both")).isCommitted)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.referencePictures[0].position.x, 0)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.referencePictures[0].position.x, 3)
    }

    func testRejectsInvalidPicturesAndLeavesTheSceneAlone() throws {
        let file = image(), history = TransactionHistory(initialSnapshot: .makeEmpty())
        XCTAssertTrue(history.commit(command: .addImage(image: file)).isCommitted)
        let sky = PolyCore.ImageResource(name: "Sky.hdr", format: .hdr, width: 2, height: 1, encodedBytes: Data([1]))
        XCTAssertTrue(history.commit(command: .addImage(image: sky)).isCommitted)
        let good = picture(file), before = history.currentSnapshot.semanticHash(), steps = history.undoCount
        let bad: [[ReferencePicture]] = [
            [good, good], [picture(image("Absent.png"))], [picture(sky)],
            [picture(file) { $0.name = "" }], [picture(file) { $0.name = "a\nb" }],
            [picture(file) { $0.size.x = 0 }], [picture(file) { $0.size.y = .nan }], [picture(file) { $0.size.x = 1e6 }],
            [picture(file) { $0.position.z = .infinity }], [picture(file) { $0.position.z = 1e8 }],
            [picture(file) { $0.opacity = 1.1 }], [picture(file) { $0.rotation = Quatd(x: 0, y: 0, z: 0, w: 0) }],
            (0...ReferencePicture.maximumCount).map { _ in picture(file) }
        ]
        for pictures in bad {
            XCTAssertFalse(history.commit(command: .setReferencePictures(pictures)).isCommitted)
        }
        XCTAssertEqual(history.currentSnapshot.semanticHash(), before)
        XCTAssertEqual(history.undoCount, steps)
    }

    // MARK: - REF-02

    func testFacingMatchesNamedViews() {
        let normals: [ReferencePicture.Facing: SIMD3<Double>] = [
            .front: SIMD3(0, 0, 1), .back: SIMD3(0, 0, -1), .right: SIMD3(1, 0, 0),
            .left: SIMD3(-1, 0, 0), .top: SIMD3(0, 1, 0), .bottom: SIMD3(0, -1, 0)]
        for facing in ReferencePicture.Facing.allCases {
            let item = picture(image()) { $0.rotation = facing.rotation; $0.onlyStraightOn = true }
            XCTAssertLessThan(simd_distance(item.normal, normals[facing]!), 1e-12)
            XCTAssertEqual(item.facing, facing)
            // The same right and up directions as a camera on that side.
            let camera = CameraMath.cameraWorldTransform(eye: normals[facing]! * 5, target: .zero)
            if facing != .top, facing != .bottom {
                XCTAssertLessThan(camera.rotation.angularDistanceDegrees(to: facing.rotation), 1e-6)
            }
            XCTAssertTrue(item.isShown(forward: -item.normal))
            XCTAssertFalse(item.isShown(forward: item.normal), "Not from behind")
            let turned = Quatd(axis: item.rotation.rotate(SIMD3(0, 1, 0)), angleDegrees: 5).rotate(-item.normal)
            XCTAssertFalse(item.isShown(forward: turned))
        }
        XCTAssertNil(picture(image()) { $0.rotation = Quatd(axis: SIMD3(0, 1, 0), angleDegrees: 20) }.facing)
    }

    func testVisibilityOpacityAndRayHit() throws {
        let item = picture(image()) { $0.position = SIMD3(1, 2, 3) }
        let hit = try XCTUnwrap(item.hit(origin: SIMD3(2, 2.5, 10), direction: SIMD3(0, 0, -1)))
        XCTAssertEqual(hit.distance, 7, accuracy: 1e-12)
        XCTAssertEqual(hit.point.x, 0.75, accuracy: 1e-12)
        XCTAssertEqual(hit.point.y, 0.25, accuracy: 1e-12)
        XCTAssertLessThan(simd_distance(item.worldPoint(hit.point), SIMD3(2, 2.5, 3)), 1e-12)
        XCTAssertNil(item.hit(origin: SIMD3(4, 2, 10), direction: SIMD3(0, 0, -1)))
        XCTAssertNil(item.hit(origin: SIMD3(1, 2, 10), direction: SIMD3(0, 0, 1)))
        XCTAssertNil(item.hit(origin: SIMD3(1, 2, 10), direction: SIMD3(1, 0, 0)))
        XCTAssertFalse(picture(image()) { $0.isVisible = false }.isShown(forward: SIMD3(0, 0, -1)))
        XCTAssertFalse(picture(image()) { $0.opacity = 0 }.isShown(forward: SIMD3(0, 0, -1)))
        XCTAssertTrue(picture(image()).isShown(forward: SIMD3(0, 0, 1)))
    }

    func testLockedPictureKeepsItsPlace() throws {
        let file = image(), history = try history([(picture(file) { $0.isLocked = true }, file)])
        let id = history.currentSnapshot.referencePictures[0].id
        XCTAssertThrowsError(try ReferencePicture.edit(id, in: history.currentSnapshot) { $0.position.x = 1 }) {
            XCTAssertTrue($0.localizedDescription.contains("locked"))
        }
        XCTAssertThrowsError(try ReferencePicture.remove(id, in: history.currentSnapshot))
        XCTAssertFalse(history.commit(command: .setReferencePictures([])).isCommitted, "The document refuses it too")
        XCTAssertTrue(history.commit(command: try ReferencePicture.edit(id, in: history.currentSnapshot) { $0.isVisible = false }).isCommitted)
        XCTAssertTrue(history.commit(command: try ReferencePicture.edit(id, in: history.currentSnapshot) {
            $0.isLocked = false
            $0.position.x = 1
        }).isCommitted)
        XCTAssertEqual(history.currentSnapshot.referencePictures[0].position.x, 1)
    }

    // MARK: - REF-03

    func testCalibrationMatchesTheMeasuredDistance() throws {
        let item = picture(image()) {
            $0.position = SIMD3(1, 2, 3)
            $0.rotation = Quatd(axis: SIMD3(1, 1, 0), angleDegrees: 33)
        }
        let a = SIMD2(0.2, 0.7), b = SIMD2(0.9, 0.1), fixed = item.worldPoint(a)
        let result = try item.calibrated(from: a, to: b, distance: 0.85)
        XCTAssertEqual(simd_distance(result.worldPoint(a), result.worldPoint(b)), 0.85, accuracy: 1e-12)
        XCTAssertLessThan(simd_distance(result.worldPoint(a), fixed), 1e-12, "The first mark stays put")
        XCTAssertEqual(result.size.x / result.size.y, 2, accuracy: 1e-12)
        XCTAssertEqual(result.rotation, item.rotation)
    }

    func testAPictureIsLaidOverTwoPlacesAndTurnsOnlyInItsPlane() throws {
        let item = picture(image()) { $0.position = SIMD3(1, 2, 3) }, a = SIMD2(0.6, 0.3), b = SIMD2(0.55, 0.7)
        let right = simd_normalize(SIMD3(1, 0, -1.0)), up = SIMD3(0.0, 1, 0), p = SIMD3(0, 1.6, 0) + right * 0.02, q = SIMD3(0, 1.45, 0) - right * 0.03
        let result = try item.laid(a, b, onto: p, q, right: right, up: up)
        XCTAssertLessThan(simd_distance(result.worldPoint(a), p), 1e-12)
        XCTAssertLessThan(simd_distance(result.worldPoint(b), q), 1e-12)
        XCTAssertEqual(result.size.x / result.size.y, 2, accuracy: 1e-12)
        XCTAssertLessThan(simd_distance(result.normal, simd_cross(right, up)), 1e-12, "It still faces the viewer")
        XCTAssertThrowsError(try item.laid(a, a, onto: p, q, right: right, up: up))
        XCTAssertThrowsError(try item.laid(a, b, onto: p, p, right: right, up: up))
    }

    func testCalibrationRejectsUnusableMarks() {
        let item = picture(image()), a = SIMD2(0.2, 0.2), b = SIMD2(0.8, 0.8)
        for (from, to, distance) in [(a, a, 1.0), (a, b, 0), (a, b, -1), (a, b, .nan), (a, b, .infinity),
                                     (a, SIMD2(1.2, 0.5), 1), (a, SIMD2(.nan, 0.5), 1), (a, b, 1e7), (a, b, 1e-7)] {
            XCTAssertThrowsError(try item.calibrated(from: from, to: to, distance: distance))
        }
    }

    func testNamesStayDistinctAndClean() {
        let used = ["Side", "Side 2"].map { name in picture(image()) { $0.name = name } }
        XCTAssertEqual(ReferencePicture.uniqueName("Side", among: used), "Side 3")
        XCTAssertEqual(ReferencePicture.uniqueName("Side 2", among: used), "Side 3")
        XCTAssertEqual(ReferencePicture.uniqueName(" \n", among: []), "Reference")
        XCTAssertLessThanOrEqual(ReferencePicture.uniqueName(String(repeating: "é", count: 200), among: []).utf8.count, 150)
    }
}

extension ReferencePictureTests {
    func testNewPictureMatchesTheModelAndTheView() {
        let file = PolyCore.ImageResource(name: "Side.png", format: .png, width: 400, height: 200, encodedBytes: Data([1]))
        let bounds = BoundingBox3d(min: SIMD3(-1, 0, -3), max: SIMD3(1, 4, 3))
        let side = ReferencePicture.placed(name: "Side", image: file, facing: .right, around: bounds)
        XCTAssertEqual(side.size, SIMD2(8, 4))
        XCTAssertEqual(side.position, SIMD3(0, 2, 0))
        XCTAssertEqual(ReferencePicture.placed(name: "Plan", image: file, facing: .top, around: bounds).size.y, 6, accuracy: 1e-9)
        let alone = ReferencePicture.placed(name: "Side", image: file, facing: .front, around: .empty)
        XCTAssertEqual(alone.position, SIMD3(0, 1, 0), "Stands on the ground")
        var strip = file
        strip.width = 30_000
        strip.height = 1
        XCTAssertNoThrow(try ReferencePicture.placed(name: "Strip", image: strip, facing: .front, around: .empty).validate())
        strip.width = 1
        strip.height = 30_000
        XCTAssertNoThrow(try ReferencePicture.placed(name: "Strip", image: strip, facing: .front, around: .empty).validate())

        XCTAssertEqual(ReferencePicture.facing(forward: SIMD3(0.1, -0.2, -1)), .front)
        XCTAssertEqual(ReferencePicture.facing(forward: SIMD3(-1, -0.2, -0.3)), .right)
        XCTAssertEqual(ReferencePicture.facing(forward: SIMD3(0, -1, 0)), .top)

        let eye = SIMD3(4.0, 3, 6), camera = CameraMath.cameraWorldTransform(eye: eye, target: .zero)
        let right = camera.rotation.rotate(SIMD3(1, 0, 0)), up = camera.rotation.rotate(SIMD3(0, 1, 0))
        var turned = alone
        turned.face(eye: eye, right: right, up: up, distance: 5)
        let forward = camera.rotation.rotate(SIMD3(0, 0, -1))
        XCTAssertTrue(turned.isStraightOn(forward: forward))
        XCTAssertNil(turned.facing)
        XCTAssertEqual(simd_dot(turned.position - eye, forward), simd_dot(alone.position - eye, forward), accuracy: 1e-9)
        XCTAssertLessThan(simd_length(simd_cross(turned.position - eye, forward)), 1e-9, "In the middle of the view")
        turned.position = eye - forward
        turned.face(eye: eye, right: right, up: up, distance: 5)
        XCTAssertEqual(simd_distance(turned.position, eye), 5, accuracy: 1e-9, "Never behind the viewer")
    }
}

extension ReferencePictureTests {
    func testPickingSkipsLockedAndHiddenPicturesAndRespectsTheModel() {
        func picture(_ z: Double, _ depth: ReferencePicture.Depth = .inScene) -> ReferencePicture {
            ReferencePicture(name: "P", imageID: ImageID(), position: SIMD3(0, 0, z), size: SIMD2(2, 2), depth: depth)
        }
        let forward = SIMD3(0.0, 0, -1)
        func pick(_ pictures: [ReferencePicture], nearest: Double? = nil, x: Double = 0) -> UUID? {
            ReferencePicture.pick(pictures, origin: SIMD3(x, 0, 10), direction: forward, forward: forward, nearest: nearest)
        }
        let near = picture(2), far = picture(-3), behind = picture(5, .behind)
        XCTAssertEqual(pick([far, near]), near.id)
        XCTAssertEqual(pick([far, near, behind]), near.id, "A picture in the scene covers one that stays behind")
        XCTAssertEqual(pick([behind]), behind.id)
        XCTAssertNil(pick([behind], nearest: 9), "The model covers it, however far away the model is")
        XCTAssertEqual(pick([near, far], nearest: 9), near.id, "In front of the model")
        XCTAssertNil(pick([far], nearest: 9))
        XCTAssertNil(pick([near], x: 3))

        var locked = near
        locked.isLocked = true
        XCTAssertNil(pick([locked]), "A locked picture cannot be picked")
        XCTAssertEqual(pick([locked, far]), far.id)
        var hidden = near
        hidden.isVisible = false
        XCTAssertNil(pick([hidden]))
        var side = near
        side.rotation = ReferencePicture.Facing.right.rotation
        side.onlyStraightOn = true
        XCTAssertNil(pick([side]))
    }

    func testTurningAndResizingKeepTheShape() throws {
        var picture = ReferencePicture(name: "P", imageID: ImageID(), position: SIMD3(1, 0, 0), size: SIMD2(4, 2))
        picture.turn(axis: SIMD3(0, 1, 0), radians: .pi / 2, around: .zero)
        XCTAssertLessThan(simd_distance(picture.position, SIMD3(0, 0, -1)), 1e-12)
        XCTAssertEqual(picture.facing, .right)
        picture.resize(by: 1.5)
        XCTAssertEqual(picture.size, SIMD2(6, 3))
        XCTAssertEqual(picture.corners.count, 4)
        XCTAssertEqual(simd_distance(picture.corners[0], picture.corners[1]), 6, accuracy: 1e-9)
        for factor in [0, -2, 1e30, -1e30, .infinity, .nan] {
            var edge = picture
            edge.resize(by: factor)
            XCTAssertNoThrow(try edge.validate(), "\(factor)")
        }
    }
}

extension ReferencePictureTests {
    func testAnotherPictureOnTheSameSideGoesBesideTheFirst() {
        func picture(_ x: Double = 0, width: Double = 2, facing: ReferencePicture.Facing = .right) -> ReferencePicture {
            var result = ReferencePicture(name: "P", imageID: ImageID(), size: SIMD2(width, 1))
            result.rotation = facing.rotation
            result.position = facing.rotation.rotate(SIMD3(x, 0, 0))
            return result
        }
        func offset(_ others: [ReferencePicture]) -> Double {
            simd_dot(picture().beside(others).position, picture().frame.columns.0)
        }
        XCTAssertEqual(offset([]), 0)
        XCTAssertEqual(offset([picture(facing: .front)]), 0, "Another side is free")
        XCTAssertEqual(offset([picture()]), 2.2, accuracy: 1e-9)
        XCTAssertEqual(offset([picture(), picture(2.2)]), 4.4, accuracy: 1e-9)
        XCTAssertEqual(offset([picture(1, width: 4)]), 4.3, accuracy: 1e-9)
    }
}
