import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

// Use an actual Studio shirt and carrier. A small mesh with the complete
// study control signature stands in for the separately distributed portrait.
func portraitFitFixture() throws -> (DocumentSnapshot, ObjectID, ObjectID, ObjectID) {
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

final class PortraitProportionsTests: XCTestCase {
    func testSignedBodyAndShirtShareTheFitWithoutReplacingKeys() throws {
        let (scene, head, body, shirt) = try portraitFitFixture()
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
        let (scene, head, body, shirt) = try portraitFitFixture()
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
        let (scene, head, body, shirt) = try portraitFitFixture()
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
        let (scene, head, body, shirt) = try portraitFitFixture()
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

    func testBreathingRefitsExistingAndNewClothingWithoutProportionKeys() throws {
        let (scene, head, body, shirt) = try portraitFitFixture()
        let history = TransactionHistory(initialSnapshot: scene)
        func commit(_ command: DocumentCommand) throws -> DocumentSnapshot {
            guard case .committed = history.commit(command: command) else {
                throw PolyCoreError.invalidOperation("Could not tailor breathing clothing.")
            }
            return history.committedSnapshot
        }
        let take = AnimationClip(name: "Breathe", fps: 30, startFrame: 0, endFrame: 77, terminalKeyFrame: 78)
        let breath = try PortraitBreath.prepare(in: scene, portrait: head, clip: take, strength: 0.75)
        let dressed = try commit(.batch(commands: breath.commands + [
            .createClip(clip: take), .setMotionKeys(clipID: take.id, tracks: breath.tracks)
        ], label: "Breathe"))
        let key = PortraitCut.breathID(on: shirt)
        let old = try XCTUnwrap(dressed.objects[shirt]?.kind.meshData?.shapeKeys.key(key))
        XCTAssertNotNil(dressed.portraitWeightRestriction(key, on: shirt))
        var piece = try XCTUnwrap(dressed.wardrobe(on: body).first { $0.kind == .shirt })
        piece.sleeves = 0.25
        let cropped = try commit(dressed.dressCommand([piece], on: body).command)
        let next = try XCTUnwrap(cropped.objects[shirt]?.kind.meshData?.shapeKeys.key(key))
        XCTAssertNotEqual(old.vertexDeltas, next.vertexDeltas)
        XCTAssertEqual(cropped.clips[take.id], dressed.clips[take.id])
        XCTAssertEqual(cropped.objects[shirt]?.kind.meshData?.shapeKeys.count, 1)
        let bare = try commit(cropped.dressCommand([], on: body).command)
        let redressed = try commit(bare.dressCommand([piece], on: body).command)
        let fresh = try XCTUnwrap(redressed.garments(on: body).first)
        let tracks = try XCTUnwrap(redressed.clips[take.id]).tracks
        let chest = try XCTUnwrap(tracks.first { $0.target.objectID == body })
        let cloth = try XCTUnwrap(tracks.first { $0.target == .shapeKeyWeight(fresh, PortraitCut.breathID(on: fresh)) })
        XCTAssertEqual(chest.keyframes.map(\.value), cloth.keyframes.map(\.value))
        XCTAssertEqual(chest.keyframes.map(\.tick), cloth.keyframes.map(\.tick))
        XCTAssertNotEqual(chest.id, cloth.id)
        XCTAssertTrue(Set(chest.keyframes.map(\.id)).isDisjoint(with: cloth.keyframes.map(\.id)))
        XCTAssertFalse(tracks.contains { $0.target.objectID == shirt })
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.clips, bare.clips)
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot.clips, redressed.clips)
    }
}

final class StudioPortraitOrbitTests: XCTestCase {
    private let stage = ObjectID(), front = ObjectID(), quarter = ObjectID(), side = ObjectID()
    private let clip = AnimationClip(name: "Portrait")
    private let pivot = SIMD3<Double>(0.12, 0.03, -0.01)

    private func cameras(mounted: Bool = true) -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeEmpty(name: "Turn")
        let base = scene.rootCollectionID
        if mounted {
            let mount = Transform(translation: [-0.3, 1.72, 0.52], rotation: Quatd(axis: [1, 2, 0], angleDegrees: 37),
                                  scale: SIMD3(repeating: 1.153))
            scene.objects[stage] = SceneObject(id: stage, name: "Portrait stage", collectionID: base,
                                               transform: mount, kind: .empty)
            scene.objectOrder.append(stage)
        }
        let names = mounted ? ["Front", "Three-quarter", "Profile"] : ["11   Gaze front", "", "13   Gaze profile"]
        for (i, id) in [front, quarter, side].enumerated() where !names[i].isEmpty {
            let offset = SIMD3<Double>(0, 0.005, mounted ? 1.23 : 0.62)
            let eye = pivot + Quatd(axis: [0, 1, 0], angleDegrees: Double(i) * 45).rotate(offset)
            scene.objects[id] = SceneObject(id: id, name: names[i], collectionID: base, parentID: mounted ? stage : nil,
                transform: CameraMath.cameraWorldTransform(eye: eye, target: pivot),
                kind: .camera(CameraData(projection: .perspective(focalLengthMM: 173))))
            scene.objectOrder.append(id)
        }
        scene.clips[clip.id] = clip
        return scene
    }

    func testMountedTurnMatchesAuthoredViewsAndWorldAim() throws {
        let scene = cameras()
        XCTAssertEqual(try StudioPortraitOrbit().preview(in: scene, camera: front, clipID: clip.id), scene)
        let mount = try XCTUnwrap(scene.objects[stage]?.transform.matrix)
        let center = mount.transformPoint(pivot)
        let radius = simd_distance(center, mount.transformPoint(try XCTUnwrap(scene.objects[front]?.transform.translation)))
        for params in [(45.0, 0.0, 1.0), (90, 0, 1), (-180, 50, 2.5), (180, -50, 0.65)] {
            let orbit = StudioPortraitOrbit(yaw: params.0, pitch: params.1, zoom: params.2)
            var copy = try orbit.preview(in: scene, camera: front, clipID: clip.id)
            let transform = try XCTUnwrap(copy.objects[front]?.transform)
            let world = mount * transform.matrix
            let eye = world.transformPoint(.zero), dir = simd_normalize(world.transformDirection([0, 0, -1]))
            XCTAssertLessThan(simd_distance(eye + dir * radius / params.2, center), 1e-10)
            if params.1 == 0 {
                let known = try XCTUnwrap(scene.objects[params.0 == 45 ? quarter : side]?.transform)
                XCTAssertLessThan(simd_distance(transform.translation, known.translation), 1e-10)
                XCTAssertLessThan(simd_distance(transform.rotation.rotate([0,1,0]), known.rotation.rotate([0,1,0])), 1e-10)
            }
            copy.objects[front]?.transform = try XCTUnwrap(scene.objects[front]?.transform)
            XCTAssertEqual(copy, scene)
        }
        let legacy = cameras(mounted: false)
        let turn = try StudioPortraitOrbit(yaw: -32, pitch: 8).preview(in: legacy, camera: front, clipID: clip.id)
        XCTAssertNil(turn.objects[front]?.parentID)
        XCTAssertNotEqual(turn.objects[front]?.transform, legacy.objects[front]?.transform)
    }

    func testRejectsBrokenOrDrivenRigEvenForZeroTurn() {
        let scene = cameras(), neutral = StudioPortraitOrbit()
        func refused(_ changed: DocumentSnapshot) {
            XCTAssertThrowsError(try neutral.preview(in: changed, camera: front, clipID: clip.id))
        }
        XCTAssertThrowsError(try neutral.preview(in: scene, camera: side, clipID: clip.id))
        for id in [front, quarter, side, stage] {
            var edit = scene
            edit.objects[id]?.transform.scale.z = 0.9
            refused(edit)
            edit = scene
            edit.objects[id]?.constraints = [.init(kind: .limitLocation(min: nil, max: .zero))]
            refused(edit)
            edit = scene
            edit.clips[clip.id]?.tracks = [.init(target: .objectTranslation(id),
                                                 keyframes: [.init(tick: 0, value: .vec3(.zero))])]
            refused(edit)
            edit = scene
            let path = AnimatedPath(id.rawValue, .locationX)
            edit.propertyAnimation = PropertyAnimation(drivers: [PropertyDriver(target: path, expression: "0.25")])
            refused(edit)
            edit.propertyAnimation = PropertyAnimation(curves: [PropertyCurve(clipID: clip.id, target: path,
                keys: [.init(tick: 0, value: .scalar(0.25))])])
            refused(edit)
        }
        var split = scene
        split.objects[side]?.parentID = nil
        refused(split)
        var shifted = scene
        shifted.objects[quarter]?.transform.translation.y += 0.02
        refused(shifted)
        var mismatch = scene
        mismatch.objects[side]?.kind = .camera(CameraData(projection: .orthographic(width: 1)))
        refused(mismatch)
    }
}

final class PortraitSculptDiscoveryTests: XCTestCase {
    func testExplicitSculptsAreIndependentOfTopologyAndAnimatedShapes() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube()
        let first = try XCTUnwrap(mesh.vertices.first)
        let deltas = [first.id: SIMD3<Double>(0, 0.002, 0)]
        let nose = ShapeKey(name: "Portrait • Nose projection", weight: -0.3, vertexDeltas: deltas, range: -1...1)
        let mouth = ShapeKey(name: "Portrait • Lip fullness", vertexDeltas: deltas)
        let blink = ShapeKey(name: "Portrait • Blink", vertexDeltas: deltas)
        let pad = ShapeKey(name: "Portrait • Lift", vertexDeltas: deltas)
        var body = MeshObjectData(meshID: mesh.meshID, shapeKeys: [
            ShapeKey(name: "Jaw width", vertexDeltas: deltas), nose, blink, pad, mouth,
            ShapeKey(name: "Portrait • ", vertexDeltas: deltas),
            ShapeKey(name: "Portrait • Missing offsets")
        ])
        body.faceControls = [FaceControl(name: "Brow", position: .zero, links: [.init(pad.id, .up)])]
        let obj = SceneObject(name: "Example", collectionID: scene.rootCollectionID, kind: .mesh(body))
        scene.objects[obj.id] = obj
        scene.objectOrder = [obj.id]
        scene.collections[scene.rootCollectionID]?.objectIDs = [obj.id]
        scene.meshes[mesh.meshID] = mesh
        let clip = AnimationClip(name: "Blink", tracks: [
            .init(target: .shapeKeyWeight(obj.id, blink.id), keyframes: [.init(tick: 0, value: .scalar(1))])
        ])
        scene.clips[clip.id] = clip
        func found() -> [ShapeKey] {
            StudioPortraitFoundation.authoredSculpts(in: scene, person: obj.id)
        }
        XCTAssertEqual(found(), [nose, mouth])
        XCTAssertTrue(StudioPortraitFoundation.studyControls(in: body.shapeKeys).isEmpty)
        body.shapeKeys.append(ShapeKey(name: nose.name, vertexDeltas: deltas))
        scene.objects[obj.id]?.kind = .mesh(body)
        XCTAssertEqual(found(), [mouth])
        body.shapeKeys[0].isSolo = true
        scene.objects[obj.id]?.kind = .mesh(body)
        XCTAssertTrue(found().isEmpty)
    }

    func testFittedHeadsKeepTheirOwnDiscoveryRules() throws {
        let (source, head, _, _) = try portraitFitFixture()
        var scene = source
        var body = try XCTUnwrap(scene.objects[head]?.kind.meshData)
        let mesh = try XCTUnwrap(scene.meshes[body.meshID])
        let vertex = try XCTUnwrap(mesh.vertices.first)
        let extra = ShapeKey(name: "Portrait • Jaw width", vertexDeltas: [vertex.id: [0.001, 0, 0]])
        let finish = ShapeKey(name: "Scan relief", vertexDeltas: extra.vertexDeltas)
        body.shapeKeys += [extra, finish]
        body.skinBinding = nil
        scene.objects[head]?.kind = .mesh(body)
        XCTAssertTrue(StudioPortraitFoundation.authoredSculpts(in: scene, person: head).isEmpty)
        XCTAssertEqual(StudioPortraitFoundation.studyFinishControls(in: scene, person: head), [finish])
        body.shapeKeys = [extra]
        body.skinBinding = source.objects[head]?.kind.meshData?.skinBinding
        scene.objects[head]?.kind = .mesh(body)
        XCTAssertTrue(StudioPortraitFoundation.authoredSculpts(in: scene, person: head).isEmpty)
    }
}
