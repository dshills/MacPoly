import Foundation
@testable import PolyCore
import PolyEvaluation
import simd
import XCTest
@testable import PolyExchange

/// A character whose file changed takes the place of its earlier import. Moves, held things and settings made in the scene stay.
final class FigureReplacementTests: XCTestCase {
    /// How the arm of the test figure is built.
    private enum Rest { case out, down, outWithOtherAxes }
    private typealias Move = (name: String, elbow: Double, lift: Double)

    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: SelectionState()).get().snapshot
    }

    private func turn(_ axis: SIMD3<Double>, _ degrees: Double) -> Quatd { Quatd(axis: axis, angleDegrees: degrees) }

    /// Writes a figure with a body and one arm along X. `arm` is the length of its upper and of its lower half.
    private func figure(arm: Double = 0.3, rest: Rest = .out, moves: [Move] = [("Wave", 40, 0)], extraBone: Bool = false, names: [String: String] = [:], smile: Double? = nil) throws -> URL {
        var doc = DocumentSnapshot.makeEmpty(name: "Hero")
        let hips = JointID(), chest = JointID(), upper = JointID(), lower = JointID(), hand = JointID()
        // The arm bones point along their own Y axis, or along Z with other axes.
        let along: SIMD3<Double> = rest == .outWithOtherAxes ? [0, 0, 1] : [0, 1, 0]
        let raise = switch rest {
        case .out: turn([0, 0, 1], -90)
        case .down: turn([0, 0, 1], -135)
        case .outWithOtherAxes: turn([0, 1, 0], 90)
        }
        func bone(_ id: JointID, _ name: String, _ parent: JointID?, _ place: SIMD3<Double>, _ length: Double, _ rotation: Quatd = .identity) -> JointNode {
            JointNode(id: id, name: names[name] ?? name, parentJointID: parent, restLocalTransform: Transform(translation: place, rotation: rotation), boneLength: length)
        }
        var rig = SkeletonResource(name: "Bones", joints: [bone(hips, "Hips", nil, [0, 1, 0], 0.4), bone(chest, "Chest", hips, [0, 0.4, 0], 0.3), bone(upper, "UpperArm", chest, [0.2, 0.1, 0], arm, raise),
                                                          bone(lower, "LowerArm", upper, along * arm, arm), bone(hand, "Hand", lower, along * arm, 0.1)])
        if extraBone { rig.joints.append(bone(JointID(), "Feather", chest, [0, 0.4, 0], 0.1)) }
        rig.recomputeInverseBindMatrices()
        let places = rig.restWorldMatrices()
        func place(_ id: JointID) -> SIMD3<Double> { places[id].map { [$0.columns.3.x, $0.columns.3.y, $0.columns.3.z] } ?? .zero }
        doc.skeletons[rig.id] = rig
        let skin = MaterialResource(name: "Skin")
        doc.materials[skin.id] = skin
        let girth = 0.1
        /// A box from one bone to another, whose two ends follow them.
        func add(_ name: String, from a: Int, to b: Int) throws {
            let start = place(rig.joints[a].id), end = place(rig.joints[b].id), way = try XCTUnwrap((end - start).normalized()), side = try XCTUnwrap(simd_cross(way, [0, 0, 1]).normalized())
            let cube = MeshHandle.cube(), mesh = try cube.rebuildingWithPositions(cube.vertices.map { corner in
                (corner.position.x < 0 ? start : end) + side * (corner.position.y < 0 ? -girth : girth) + SIMD3(0, 0, corner.position.z < 0 ? -0.1 : 0.1)
            }).get()
            var weights = [UInt64: VertexSkinInfluence]()
            for (old, new) in zip(cube.vertices, mesh.vertices) { weights[new.id] = VertexSkinInfluence(jointIndices: [UInt16(old.position.x < 0 ? a : b), 0, 0, 0]) }
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [skin.id], skinBinding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: weights))))
            doc.meshes[mesh.meshID] = mesh
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        try add("Body", from: 0, to: 1)
        try add("Arm", from: 2, to: 4)
        if smile != nil, let body = doc.objects.values.first(where: { $0.name == "Body" }), var data = body.kind.meshData, let mesh = doc.meshes[data.meshID] {
            data.shapeKeys = [ShapeKey(name: "Smile", vertexDeltas: [mesh.vertices[0].id: [0, 0.1, 0]])]
            doc.objects[body.id]?.kind = .mesh(data)
        }
        for move in names.isEmpty ? moves : [] {
            var clip = clip(move.name, rig, elbow: move.elbow, lift: move.lift, with: raise)
            if let smile, let body = doc.objects.values.first(where: { $0.name == "Body" }), let key = body.kind.meshData?.shapeKeys.first?.id {
                let keys = [(0, 0.0), (24, smile)].map { Keyframe(tick: TimeClock.frameToTicks(frame: $0.0, fps: 24), value: .scalar($0.1)) }
                clip.tracks.append(AnimationTrack(target: .shapeKeyWeight(body.id, key), keyframes: keys))
            }
            doc.clips[clip.id] = clip
        }
        let losses = GLBExporter.preflightGLBExport(snapshot: doc).requiredLossCodes, file = folder.appendingPathComponent("Hero.glb")
        try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: losses)).data.write(to: file)
        return file
    }

    /// Bends the elbow in the plane of the body, with keys for the place of every arm bone, as most programs write them.
    private func clip(_ name: String, _ rig: SkeletonResource, elbow: Double, lift: Double, with raise: Quatd) -> AnimationClip {
        func bone(_ name: String) -> JointNode { rig.joints.first { $0.name == name }! }
        func keys(_ a: KeyframeValue, _ b: KeyframeValue) -> [Keyframe] { [Keyframe(tick: TimeClock.frameToTicks(frame: 0, fps: 24), value: a), Keyframe(tick: TimeClock.frameToTicks(frame: 24, fps: 24), value: b)] }
        let hips = bone("Hips"), upper = bone("UpperArm"), lower = bone("LowerArm"), hand = bone("Hand"), up: SIMD3<Double> = hips.restLocalTransform.translation
        var tracks = [AnimationTrack(target: .jointTranslation(rig.id, hips.id), keyframes: keys(.vec3(up), .vec3(up + [0, 0, lift]))),
                      AnimationTrack(target: .jointRotation(rig.id, upper.id), keyframes: keys(.quat(raise), .quat(turn([0, 0, 1], 20) * raise))),
                      AnimationTrack(target: .jointRotation(rig.id, lower.id), keyframes: keys(.quat(.identity), .quat(turn([1, 0, 0], elbow))))]
        for part in [upper, lower, hand] { let place = part.restLocalTransform.translation; tracks.append(AnimationTrack(target: .jointTranslation(rig.id, part.id), keyframes: keys(.vec3(place), .vec3(place)))) }
        return AnimationClip(name: name, fps: 24, startFrame: 0, endFrame: 24, tracks: tracks)
    }

    private func read(_ file: URL) throws -> ExchangeImportResult { try SceneImportSettings().read(file) }
    private func object(_ name: String, _ scene: DocumentSnapshot) throws -> SceneObject { try XCTUnwrap(scene.objects.values.first { $0.name == name }, name) }
    private func rig(_ scene: DocumentSnapshot) throws -> SkeletonResource { try XCTUnwrap(object("Arm", scene).kind.meshData?.skinBinding.flatMap { scene.skeletons[$0.skeletonID] }) }
    private func move(_ name: String, _ scene: DocumentSnapshot) throws -> AnimationClip { try XCTUnwrap(scene.clips.values.first { $0.name == name }, name) }

    /// Where a bone is at the end of a move.
    private func place(_ bone: String, _ clip: String, _ scene: DocumentSnapshot) throws -> SIMD3<Double> {
        let rig = try rig(scene), id = try XCTUnwrap(rig.joints.first { $0.name == bone }?.id)
        let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: AnimationEvaluator.evaluate(snapshot: scene, clipID: try move(clip, scene).id, frame: 24))
        return try XCTUnwrap(solved.jointWorldMatrices[id].map { [$0.columns.3.x, $0.columns.3.y, $0.columns.3.z] })
    }

    private func assertNear(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ text: String = "", tolerance: Double = 1e-4, line: UInt = #line) {
        XCTAssertLessThan(simd_distance(a, b), tolerance, "\(text) \(a) \(b)", line: line)
    }

    /// The scene with the figure, and one move that was made here: Greet bends the elbow further than Wave.
    private func stage(_ rest: Rest = .out) throws -> DocumentSnapshot {
        var scene = try SceneImportPlan.add([read(figure(rest: rest))], to: .makeEmpty(name: "Stage")).snapshot
        let rig = try rig(scene), raise = try XCTUnwrap(rig.joints.first { $0.name == "UpperArm" }).restLocalTransform.rotation, greet = clip("Greet", rig, elbow: 70, lift: 0.2, with: raise)
        scene.clips[greet.id] = greet
        return scene
    }

    /// The arm as it should be: shoulder, then the upper half raised by 20 degrees and the lower half, bent out of the plane by the elbow.
    private func expectedHand(arm: Double, elbow: Double, lift: Double, armRaise: Double = 20) -> SIMD3<Double> {
        let up = turn([0, 0, 1], armRaise), raise = turn([0, 0, 1], -90), shoulder: SIMD3<Double> = [0.2, 1.5, lift]
        return shoulder + up.rotate([arm, 0, 0]) + (up * raise * turn([1, 0, 0], elbow)).rotate([0, arm, 0])
    }

    private func replacement(_ file: URL, _ scene: DocumentSnapshot, _ choice: SceneImportReplace = .init()) throws -> ImportReplacement {
        try XCTUnwrap(read(file).replacement(in: scene, choice))
    }

    func testTheSameFileChangesNothing() throws {
        let scene = try stage(), result = try replacement(figure(), scene), figure = try XCTUnwrap(result.figures.first)
        XCTAssertFalse(result.changesAnything)
        XCTAssertTrue(result.left.isEmpty)
        XCTAssertEqual([figure.bones, figure.matched], [5, 5])
    }

    /// The case that goes wrong unseen: old keys would pull the hand back to the old length.
    func testAMoveMadeHereFitsLongerArms() throws {
        let scene = try stage()
        assertNear(try place("Hand", "Greet", scene), expectedHand(arm: 0.3, elbow: 70, lift: 0.2), "before")
        let result = try replacement(figure(arm: 0.5), scene), figure = try XCTUnwrap(result.figures.first), next = try run(result.command(), scene)
        XCTAssertTrue(figure.hasNewBody && figure.hasNewRest)
        XCTAssertTrue(result.edited.isEmpty)
        assertNear(try place("Hand", "Greet", next), expectedHand(arm: 0.5, elbow: 70, lift: 0.2), "made here")
        assertNear(try place("Hand", "Wave", next), expectedHand(arm: 0.5, elbow: 40, lift: 0), "from the file")
        XCTAssertEqual(try rig(next).joints.map(\.id), try rig(scene).joints.map(\.id))
        XCTAssertEqual(next.clips.count, scene.clips.count)
        // The skin reaches the hand at rest, and nothing is left behind.
        let arm = try object("Arm", next), mesh = try XCTUnwrap(arm.kind.meshData.flatMap { next.meshes[$0.meshID] })
        XCTAssertEqual(mesh.vertices.map { Double($0.position.x) }.max() ?? 0, 1.2, accuracy: 1e-5)
        XCTAssertEqual(next.skeletons.count, 1)
        XCTAssertEqual(next.meshes.count, scene.meshes.count)
        // Once more changes nothing.
        XCTAssertFalse(try replacement(self.figure(arm: 0.5), next).changesAnything)
    }

    func testAMoveKeepsItsDirectionWhenTheArmsRestElsewhere() throws {
        let scene = try stage(), before = try place("Hand", "Greet", scene)
        for rest in [Rest.down, .outWithOtherAxes] {
            let result = try replacement(figure(rest: rest), scene), next = try run(result.command(), scene)
            assertNear(try place("Hand", "Greet", next), before, "\(rest)")
        }
    }

    func testUntouchedMovesFollowTheFileAndOthersStay() throws {
        var scene = try stage()
        let file = try figure(moves: [("Wave", 60, 0), ("Jump", 10, 0.5)])
        var result = try replacement(file, scene), next = try run(result.command(), scene)
        XCTAssertEqual(result.figures.first?.updatedMoves, ["Wave"])
        XCTAssertEqual(result.figures.first?.newMoves, ["Jump"])
        XCTAssertEqual(result.figures.first?.hasNewBody, false)
        XCTAssertEqual(try move("Wave", next).id, try move("Wave", scene).id)
        assertNear(try place("Hand", "Wave", next), expectedHand(arm: 0.3, elbow: 60, lift: 0))
        assertNear(try place("Hand", "Jump", next), expectedHand(arm: 0.3, elbow: 10, lift: 0.5))
        assertNear(try place("Hand", "Greet", next), try place("Hand", "Greet", scene))
        XCTAssertFalse(try replacement(file, next).changesAnything)

        // Changed here too.
        var wave = try move("Wave", scene)
        let i = try XCTUnwrap(wave.tracks.firstIndex { if case .jointRotation = $0.target { true } else { false } })
        wave.tracks[i].keyframes[0].value = .quat(turn([0, 1, 0], 5))
        scene.clips[wave.id] = wave
        result = try replacement(file, scene, .init(addsNew: false))
        next = try run(result.command(), scene)
        XCTAssertEqual(result.figures.first?.keptMoves, ["Wave"])
        XCTAssertEqual(result.figures.first?.newMoves, [])
        XCTAssertEqual(try move("Wave", next).tracks, wave.tracks)
        XCTAssertNil(next.clips.values.first { $0.name == "Jump" })
        // The move that was not wanted is offered again.
        XCTAssertEqual(try replacement(file, next).figures.first?.newMoves, ["Jump"])
    }

    func testAMoveBringsItsFaceAlong() throws {
        let scene = try SceneImportPlan.add([read(figure(smile: 0.5))], to: .makeEmpty(name: "Stage")).snapshot
        let body = try object("Body", scene), key = try XCTUnwrap(body.kind.meshData?.shapeKeys.first?.id)
        func smile(_ scene: DocumentSnapshot) throws -> Double {
            try XCTUnwrap(AnimationEvaluator.evaluate(snapshot: scene, clipID: move("Wave", scene).id, frame: 24).shapeKeyWeights[key])
        }
        XCTAssertEqual(try smile(scene), 0.5, accuracy: 1e-4)
        XCTAssertFalse(try replacement(figure(smile: 0.5), scene).changesAnything)
        let result = try replacement(figure(smile: 0.9), scene), next = try run(result.command(), scene)
        XCTAssertEqual(result.figures.first?.updatedMoves, ["Wave"])
        XCTAssertEqual(result.figures.first?.hasNewBody, false)
        XCTAssertEqual(try smile(next), 0.9, accuracy: 1e-4)
        XCTAssertEqual(try move("Wave", next).tracks.count, try move("Wave", scene).tracks.count)
    }

    func testNewAndMissingBonesAndHeldThings() throws {
        var scene = try SceneImportPlan.add([read(figure(extraBone: true))], to: .makeEmpty(name: "Stage")).snapshot
        let bones = try rig(scene), hand = try XCTUnwrap(bones.joints.first { $0.name == "Hand" }), sword = ObjectID()
        scene = try run(.addPrimitive(name: "Sword", kind: .cube(), objectID: sword), scene)
        let held = BoneAttachment(bone: BoneLink(skeletonID: bones.id, jointID: hand.id))
        scene.objects[sword]?.constraints = [ObjectConstraint(kind: .attachToBone(held))]
        let result = try replacement(figure(arm: 0.4), scene), next = try run(result.command(), scene), figure = try XCTUnwrap(result.figures.first)
        XCTAssertEqual(figure.goneBones, ["Feather"])
        XCTAssertEqual(figure.newBones, [])
        XCTAssertEqual(try rig(next).joints.map(\.name), bones.joints.map(\.name))
        XCTAssertEqual(next.objects[sword]?.constraints.first?.kind.attachment, held)

        let plain = try SceneImportPlan.add([read(self.figure(arm: 0.4))], to: .makeEmpty(name: "Stage")).snapshot
        let back = try replacement(self.figure(arm: 0.4, extraBone: true, names: ["LowerArm": "Forearm"]), plain)
        XCTAssertEqual(back.figures.first?.newBones, ["Feather"])
        XCTAssertEqual(back.figures.first?.matched, 5, "A bone that was renamed in the file is still the same bone.")
        XCTAssertNoThrow(try back.command())
    }

    func testItAsksWhenBothSidesChangedTheBody() throws {
        var scene = try stage()
        var body = try object("Body", scene), data = try XCTUnwrap(body.kind.meshData), skin = try XCTUnwrap(data.skinBinding)
        for key in skin.vertexWeights.keys { skin.vertexWeights[key] = VertexSkinInfluence(jointIndices: [1, 0, 0, 0]) }
        data.skinBinding = skin
        body.kind = .mesh(data)
        scene.objects[body.id] = body
        // A new move alone is no reason to ask.
        XCTAssertTrue(try replacement(figure(moves: [("Wave", 40, 0), ("Jump", 10, 0.5)]), scene).edited.isEmpty)
        let file = try figure(arm: 0.5, moves: [("Wave", 60, 0)])
        XCTAssertThrowsError(try replacement(file, scene).command())
        let kept = try run(replacement(file, scene, .init(edited: .keep)).command(), scene)
        XCTAssertEqual(try object("Body", kept).kind, body.kind)
        XCTAssertEqual(try rig(kept).joints, try rig(scene).joints)
        // The new version of the move fits the arms that stayed.
        assertNear(try place("Hand", "Wave", kept), expectedHand(arm: 0.3, elbow: 60, lift: 0))
        let taken = try run(replacement(file, scene, .init(edited: .replace)).command(), scene)
        XCTAssertNotEqual(try object("Body", taken).kind.meshData?.skinBinding, skin)
        assertNear(try place("Hand", "Wave", taken), expectedHand(arm: 0.5, elbow: 60, lift: 0))
    }

    /// Writes a head. `smile` is how far the points on its right side move.
    private func head(smile: Double, width: Double = 1, frown: Bool = false, name: String = "Smile", subdivided: Bool = false) throws -> URL {
        var doc = DocumentSnapshot.makeEmpty(name: "Head")
        let base = subdivided ? MeshHandle.uvSphere(radius: 0.5, segments: 24, rings: 12) : MeshHandle.uvSphere(radius: 0.5, segments: 12, rings: 8)
        let mesh = try base.rebuildingWithPositions(base.vertices.map { SIMD3($0.position.x * width, $0.position.y, $0.position.z) }).get()
        func shape(_ name: String, _ way: SIMD3<Double>) -> ShapeKey {
            ShapeKey(name: name, vertexDeltas: Dictionary(uniqueKeysWithValues: mesh.vertices.filter { $0.position.x > 0.2 }.map { ($0.id, way) }))
        }
        let object = SceneObject(name: "Head", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, shapeKeys: [shape(name, [0, smile, 0])] + (frown ? [shape("Frown", [0, -0.1, 0])] : []))))
        doc.meshes[mesh.meshID] = mesh
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        let losses = GLBExporter.preflightGLBExport(snapshot: doc).requiredLossCodes, file = folder.appendingPathComponent("Head.glb")
        try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: losses)).data.write(to: file)
        return file
    }

    private func keys(_ scene: DocumentSnapshot) throws -> [ShapeKey] { try XCTUnwrap(object("Head", scene).kind.meshData).shapeKeys }
    private func reach(_ key: ShapeKey) -> Double { key.vertexDeltas.values.map(\.y).max { abs($0) < abs($1) } ?? 0 }

    func testShapeKeysTakeTheirNewFormAndKeepTheirSliders() throws {
        var scene = try SceneImportPlan.add([read(head(smile: 0.1))], to: .makeEmpty(name: "Stage")).snapshot
        XCTAssertFalse(try replacement(head(smile: 0.1), scene).changesAnything)
        // A slider that was moved, and a shape that was made here.
        var face = try object("Head", scene), data = try XCTUnwrap(face.kind.meshData)
        let smile = data.shapeKeys[0].id, wink = ShapeKey(name: "Wink", vertexDeltas: data.shapeKeys[0].vertexDeltas.mapValues { _ in [0, 0, -0.2] })
        data.shapeKeys[0].weight = 0.7
        data.shapeKeys.append(wink)
        face.kind = .mesh(data)
        scene.objects[face.id] = face

        var result = try replacement(head(smile: 0.3, frown: true), scene), now = try keys(run(result.command(), scene))
        XCTAssertTrue(result.edited.isEmpty)
        XCTAssertEqual(result.newShapes, ["Frown"])
        XCTAssertEqual(now.map(\.name), ["Smile", "Wink", "Frown"])
        XCTAssertEqual([now[0].id, now[1].id], [smile, wink.id])
        XCTAssertEqual(now[0].weight, 0.7)
        XCTAssertEqual(reach(now[0]), 0.3, accuracy: 1e-5)
        XCTAssertEqual(now[1].vertexDeltas, wink.vertexDeltas)

        // Another mesh altogether: the shape that was made here still sits on the same side.
        result = try replacement(head(smile: 0.3, width: 1.1, name: "Grin", subdivided: true), scene)
        let next = try run(result.command(), scene), mesh = try XCTUnwrap(object("Head", next).kind.meshData.flatMap { next.meshes[$0.meshID] })
        now = try keys(next)
        let fitted = try XCTUnwrap(now.first { $0.name == "Wink" })
        XCTAssertEqual(fitted.id, wink.id)
        XCTAssertEqual(fitted.vertexDeltas.values.map(\.z).min() ?? 0, -0.2, accuracy: 1e-3)
        XCTAssertTrue(fitted.vertexDeltas.allSatisfy { id, way in simd_length(way) < 1e-4 || (mesh.findVertex(id: id)?.position.x ?? 0) > 0 })
        XCTAssertGreaterThan(fitted.vertexDeltas.count, wink.vertexDeltas.count)

        // Reshaped on both sides.
        data.shapeKeys[0].vertexDeltas = data.shapeKeys[0].vertexDeltas.mapValues { $0 * 2 }
        face.kind = .mesh(data)
        scene.objects[face.id] = face
        let file = try head(smile: 0.3)
        XCTAssertThrowsError(try replacement(file, scene).command())
        XCTAssertEqual(try reach(keys(run(replacement(file, scene, .init(edited: .keep)).command(), scene))[0]), 0.2, accuracy: 1e-5)
        XCTAssertEqual(try reach(keys(run(replacement(file, scene, .init(edited: .replace)).command(), scene))[0]), 0.3, accuracy: 1e-5)
    }

    /// Writes a human figure from MacPoly itself, with bones that have the usual names.
    private func human(_ height: Double, legs: Double) throws -> URL {
        var body = CharacterBody(.hero, detail: .lowPoly)
        body.height = height
        body.legs = legs
        let empty = DocumentSnapshot.makeEmpty(name: "Human")
        var doc = try run(empty.characterCommand(body, name: "Human", objectID: ObjectID(), moves: .init(moves: [])).command, empty)
        for id in doc.skeletons.keys { doc.skeletons[id]?.ikConstraints = [] }
        let losses = GLBExporter.preflightGLBExport(snapshot: doc).requiredLossCodes, file = folder.appendingPathComponent("Human.glb")
        try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: losses)).data.write(to: file)
        return file
    }

    private func top(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> Double {
        let mesh = try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }), world = scene.worldMatrix(objectID: id)
        return try XCTUnwrap(mesh.vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)).y }.max())
    }

    func testClothesAndHairAreFittedAgain() throws {
        var scene = try SceneImportPlan.add([read(human(1.7, legs: 0.47))], to: .makeEmpty(name: "Stage")).snapshot
        let hero = try XCTUnwrap(scene.skeletons.keys.first.flatMap { scene.wearer(following: $0) })
        let hair = try scene.hairCommand(HairStyle(), on: hero)
        scene = try run(hair.command, scene)
        let dress = try scene.dressCommand([Garment(.shirt, color: [0.8, 0.1, 0.1]), Garment(.trousers)], on: hero)
        scene = try run(dress.command, scene)
        let shirt = try XCTUnwrap(dress.pieces.first { $0.kind == .shirt }).id, trousers = try XCTUnwrap(dress.pieces.first { $0.kind == .trousers }).id
        // The trousers get a shape of their own.
        let made = try XCTUnwrap(scene.objects[trousers]?.kind.meshData.flatMap { scene.meshes[$0.meshID] })
        scene = try run(.replaceMesh(meshID: made.meshID, newMesh: made.rebuildingWithPositions(made.vertices.map { SIMD3(pgVec3d: $0.position) * SIMD3(1.05, 1, 1.05) }).get(), label: "Widen"), scene)

        let result = try replacement(human(2, legs: 0.52), scene), next = try run(result.command(), scene), figure = try XCTUnwrap(result.figures.first)
        XCTAssertTrue(result.left.isEmpty, "\(result.left)")
        XCTAssertTrue(result.edited.isEmpty)
        XCTAssertEqual(figure.refitted.count, 2, "\(figure)")
        XCTAssertEqual(figure.movedAlong, [try XCTUnwrap(scene.objects[trousers]).name])
        XCTAssertEqual(Set(next.objects.keys), Set(scene.objects.keys))
        XCTAssertEqual(next.objects[shirt]?.garment?.color, scene.objects[shirt]?.garment?.color)
        XCTAssertEqual(next.objects[shirt]?.kind.meshData?.materialSlots.first, scene.objects[shirt]?.kind.meshData?.materialSlots.first)
        XCTAssertEqual(try top(hero, next) / top(hero, scene), 2 / 1.7, accuracy: 0.03)
        XCTAssertEqual(try top(hair.objectID, next) - top(hero, next), try top(hair.objectID, scene) - top(hero, scene), accuracy: 0.03)
        // The clothes are the ones that a new figure of this size would get.
        var fresh = try SceneImportPlan.add([read(human(2, legs: 0.52))], to: .makeEmpty(name: "Stage")).snapshot
        let other = try XCTUnwrap(fresh.skeletons.keys.first.flatMap { fresh.wearer(following: $0) }), same = try fresh.dressCommand(scene.wardrobe(on: hero), on: other)
        fresh = try run(same.command, fresh)
        XCTAssertEqual(try top(shirt, next), try top(XCTUnwrap(same.pieces.first { $0.kind == .shirt }).id, fresh), accuracy: 1e-4)
        // The trousers keep the shape they were given, and go up with the longer legs.
        XCTAssertEqual(next.objects[trousers]?.kind.meshData?.skinBinding?.vertexWeights, scene.objects[trousers]?.kind.meshData?.skinBinding?.vertexWeights)
        XCTAssertEqual(try top(trousers, next) / top(trousers, scene), 2 * 0.52 / (1.7 * 0.47), accuracy: 0.06)
        XCTAssertFalse(try replacement(human(2, legs: 0.52), next).changesAnything)
    }

    func testOtherSkeletonsAreRefusedWithAReason() throws {
        let scene = try stage(), names = Dictionary(uniqueKeysWithValues: ["Hips", "Chest", "UpperArm", "LowerArm", "Hand"].map { ($0, "Strange " + $0) })
        let result = try replacement(figure(arm: 0.7, rest: .down, names: names), scene)
        XCTAssertTrue(result.figures.isEmpty)
        XCTAssertEqual(result.left.count, 1)
        XCTAssertFalse(result.changesAnything)
    }
}
