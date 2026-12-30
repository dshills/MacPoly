import XCTest
import PolyCore
@testable import PolyEvaluation

final class PortraitProportionsTests: XCTestCase {
    // Use an actual Studio shirt and carrier. A small mesh with the complete
    // study control signature stands in for the separately distributed portrait.
    private func fixture() throws -> (DocumentSnapshot, ObjectID, ObjectID, ObjectID) {
        let made = try StudioCharacter.portraitBody.make(at: [0.4, 0.2, -0.3])
        var scene = made.scene
        let body = made.bodyID, head = ObjectID()
        let shirt = try XCTUnwrap(scene.garments(on: body).first { scene.objects[$0]?.garment?.kind == .shirt })
        var data = try XCTUnwrap(scene.objects[body]?.kind.meshData)
        let seam = VertexGroup(name: "Portrait neckline")
        data.vertexGroups.append(seam)
        data.modifiers.append(.init(kind: .shape(.hide), reach: .init(.group(seam.id))))
        scene.objects[body]?.kind = .mesh(data)

        let signed = ["Skull depth", "Crown", "Temple width", "Cheek plane", "Jaw width", "Chin projection",
                      "Chin breadth", "Lower face length", "Nose projection", "Bridge arch", "Alar width",
                      "Brow ridge", "Eye spacing", "Eye size", "Lid opening", "Eye tilt", "Orbital depth",
                      "Mouth width", "Lip fullness", "Nasal length", "Malar volume", "Neck width", "Photo contours"]
        let extra = ["Brow contour", "Orbital shape", "Cheeks and folds", "Alar structure", "Lip contour",
                     "Jaw and pinna", "Profile relief", "Nose planes", "Ear anatomy", "Lid softness",
                     "Nostril rims", "Inner ear folds", "Cheekbone arc", "Midface volume", "Mouth surround",
                     "Lip anatomy", "Dental character", "Skin transitions", "Skin relief", "Lower lid roll",
                     "Cheek compression lines", "Helix span"]
        let cube = MeshHandle.cube()
        let headData = MeshObjectData(meshID: cube.meshID, skinBinding: .init(skeletonID: made.skeletonID),
                                      shapeKeys: signed.map { ShapeKey(name: $0, range: -1...1) } + extra.map { ShapeKey(name: $0) })
        scene.objects[head] = SceneObject(id: head, name: "Study", collectionID: scene.rootCollectionID,
                                         parentID: body, kind: .mesh(headData))
        scene.objectOrder.append(head)
        scene.meshes[cube.meshID] = cube
        return (scene, head, body, shirt)
    }

    func testSignedBodyAndShirtShareTheFitWithoutReplacingKeys() throws {
        let (scene, head, body, shirt) = try fixture()
        let start = try XCTUnwrap(PortraitProportions(in: scene, portrait: head))
        XCTAssertNil(PortraitProportions(in: scene, portrait: body))
        var fit = start
        fit.shoulders = 1
        fit.chest = 0.6
        fit.waist = -1
        fit.hips = 0.75
        let command = try fit.command(in: scene, portrait: head)
        let artist = ShapeKey(name: "Roll cuff", weight: 0.2)
        let edit = DocumentCommand.batch(commands: [.addShapeKey(objectID: shirt, shapeKey: artist), command], label: "Fit")
        let history = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(history.commit(command: edit).isCommitted)
        let next = history.committedSnapshot
        XCTAssertEqual(PortraitProportions(in: next, portrait: head), fit)
        XCTAssertEqual(next.objects[head], scene.objects[head])
        XCTAssertEqual(next.clips, scene.clips)
        XCTAssertEqual(next.skeletons, scene.skeletons)
        XCTAssertEqual(next.objects[shirt]?.kind.meshData?.shapeKeys.first, artist)
        let reset = try start.command(in: next, portrait: head)
        XCTAssertTrue(history.commit(command: reset).isCommitted)
        let neutral = history.committedSnapshot
        XCTAssertEqual(PortraitProportions(in: neutral, portrait: head), start)
        for owner in [body, shirt] {
            let data = try XCTUnwrap(next.objects[owner]?.kind.meshData)
            let shapes = data.shapeKeys.suffix(4)
            XCTAssertEqual(shapes.map(\.weight), [1, 0.6, -1, 0.75])
            XCTAssertTrue(shapes.allSatisfy { PortraitProportions.isManaged($0.id, on: owner) && !$0.vertexDeltas.isEmpty })
            XCTAssertEqual(next.meshes[data.meshID], scene.meshes[data.meshID])
            XCTAssertEqual(next.objects[owner]?.kind.meshData?.skinBinding, scene.objects[owner]?.kind.meshData?.skinBinding)
            XCTAssertEqual(neutral.objects[owner]?.kind.meshData?.shapeKeys.map(\.id), data.shapeKeys.map(\.id))
        }
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.objects, next.objects)
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.objects, scene.objects)
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot.objects, next.objects)
    }

    func testRejectsInvalidLockedEditedAndDrivenFits() throws {
        let (scene, head, body, shirt) = try fixture()
        var fit = try XCTUnwrap(PortraitProportions(in: scene, portrait: head))
        for value in [Double.nan, -.infinity, 1.1, -1.1] {
            fit.waist = value
            XCTAssertThrowsError(try fit.command(in: scene, portrait: head))
        }
        fit.waist = -0.7
        for owner in [body, head, shirt] {
            var copy = scene
            copy.objects[owner]?.locked = true
            XCTAssertThrowsError(try fit.command(in: copy, portrait: head))
        }
        let next = try DocumentReducer.apply(command: fit.command(in: scene, portrait: head), to: scene, selection: .init()).get().snapshot
        let data = try XCTUnwrap(next.objects[shirt]?.kind.meshData)
        let hips = try XCTUnwrap(data.shapeKeys.last)
        fit.hips = 0.4
        var detached = next, detachedShirt = data
        detachedShirt.skinBinding = nil
        detached.objects[shirt]?.kind = .mesh(detachedShirt)
        XCTAssertThrowsError(try fit.command(in: detached, portrait: head))
        for change in 0...4 {
            var changed = next, copy = data, key = hips
            switch change {
            case 0: key.isMuted = true
            case 1: key.vertexDeltas.removeAll()
            case 2: key.weight = 0.2
            case 3: key.range = 0...1
            default: break
            }
            copy.shapeKeys.removeLast()
            if change < 4 { copy.shapeKeys.append(key) }
            changed.objects[shirt]?.kind = .mesh(copy)
            XCTAssertThrowsError(try fit.command(in: changed, portrait: head))
        }
        var driven = next
        let clip = try XCTUnwrap(next.clips.keys.first)
        let keys = [Keyframe(tick: 0, value: .scalar(0.2))]
        driven.clips[clip]?.tracks.append(.init(target: .shapeKeyWeight(shirt, hips.id), keyframes: keys))
        XCTAssertThrowsError(try fit.command(in: driven, portrait: head))
        driven = next
        driven.propertyAnimation = .init(curves: [.init(clipID: clip, target: AnimatedPath(shirt.rawValue, .shapeWeight,
                                                                                           element: hips.id.rawValue), keys: keys)])
        XCTAssertThrowsError(try fit.command(in: driven, portrait: head))
    }

    func testChangingTheCutAndReaddingAfterResetKeepSignedProportionsEditable() throws {
        let (scene, head, body, shirt) = try fixture()
        let start = try XCTUnwrap(PortraitProportions(in: scene, portrait: head))
        var fit = start
        fit.shoulders = 0.7
        fit.waist = -0.6
        let history = TransactionHistory(initialSnapshot: scene)
        func commit(_ command: DocumentCommand) throws -> DocumentSnapshot {
            guard case .committed = history.commit(command: command) else {
                throw PolyCoreError.invalidOperation("Failed to apply the fitted garment edit.")
            }
            return history.committedSnapshot
        }
        let fitted = try commit(fit.command(in: scene, portrait: head))
        let original = try XCTUnwrap(fitted.objects[shirt]?.kind.meshData)
        var pieces = fitted.wardrobe(on: body)
        let index = try XCTUnwrap(pieces.firstIndex { $0.kind == .shirt })
        pieces[index].sleeves = 0.25
        pieces.append(Garment(.trousers))
        let cut = try commit(fitted.dressCommand(pieces, on: body).command)
        let cropped = try XCTUnwrap(cut.objects[shirt]?.kind.meshData)
        XCTAssertEqual(cropped.meshID, original.meshID)
        XCTAssertEqual(cropped.shapeKeys.map(\.id), original.shapeKeys.map(\.id))
        XCTAssertEqual(cropped.shapeKeys.map(\.weight), original.shapeKeys.map(\.weight))
        XCTAssertNotEqual(cropped.shapeKeys, original.shapeKeys)
        let pants = try XCTUnwrap(cut.garments(on: body).first { cut.objects[$0]?.garment?.kind == .trousers })
        XCTAssertTrue(try XCTUnwrap(cut.objects[pants]?.kind.meshData).shapeKeys.contains { $0.name == "Portrait hips" })
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.objects, fitted.objects)
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot.objects, cut.objects)
        let zero = try commit(start.command(in: cut, portrait: head))
        let stripped = try commit(zero.dressCommand([], on: body).command)
        XCTAssertNil(stripped.objects[shirt])
        let redressed = try commit(stripped.dressCommand([pieces[index]], on: body).command)
        let freshID = try XCTUnwrap(redressed.garments(on: body).first)
        XCTAssertNotEqual(shirt, freshID)
        let neutral = try XCTUnwrap(redressed.objects[freshID]?.kind.meshData)
        XCTAssertEqual(neutral.shapeKeys.map(\.weight), [0, 0, 0, 0])
        let final = try commit(fit.command(in: redressed, portrait: head))
        XCTAssertEqual(final.objects[freshID]?.kind.meshData?.shapeKeys.map(\.weight), [0.7, 0, -0.6, 0])
        XCTAssertEqual(final.objects[head], scene.objects[head])
        XCTAssertEqual(final.skeletons, scene.skeletons)
    }

    func testProtectedOrEditedGarmentsCannotBeSilentlyRecut() throws {
        let (scene, head, body, shirt) = try fixture()
        var fit = try XCTUnwrap(PortraitProportions(in: scene, portrait: head))
        fit.hips = 0.5
        let fitted = try DocumentReducer.apply(command: fit.command(in: scene, portrait: head), to: scene, selection: .init()).get().snapshot
        let data = try XCTUnwrap(fitted.objects[shirt]?.kind.meshData)
        let key = try XCTUnwrap(data.shapeKeys.first)
        let clip = try XCTUnwrap(fitted.clips.keys.first)
        var duplicate = fitted
        var carrier = try XCTUnwrap(fitted.objects[body]?.kind.meshData)
        carrier.shapeKeys.append(ShapeKey(name: "Portrait chest", range: -1...1))
        duplicate.objects[body]?.kind = .mesh(carrier)
        XCTAssertNil(PortraitProportions(in: duplicate, portrait: head))
        carrier.shapeKeys.removeAll { PortraitProportions.isManaged($0.id, on: body) }
        duplicate.objects[body]?.kind = .mesh(carrier)
        XCTAssertNil(PortraitProportions(in: duplicate, portrait: head))
        XCTAssertThrowsError(try duplicate.dressCommand([], on: body))
        for edit in 0...3 {
            var copy = fitted, layer = data
            switch edit {
            case 0: copy.objects[shirt]?.locked = true
            case 1: layer.shapeKeys[0].vertexDeltas.removeAll()
            case 2: layer.shapeKeys.append(ShapeKey(name: "Hand cuff"))
            default:
                copy.clips[clip]?.tracks.append(.init(target: .shapeKeyWeight(shirt, key.id),
                                                      keyframes: [.init(tick: 0, value: .scalar(0.8))]))
            }
            copy.objects[shirt]?.kind = .mesh(layer)
            let before = copy
            XCTAssertThrowsError(try copy.dressCommand([Garment(.shirt, sleeves: 0.2)], on: body))
            XCTAssertThrowsError(try copy.dressCommand([], on: body))
            XCTAssertEqual(copy.objects, before.objects)
        }
    }
}
