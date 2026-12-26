import XCTest
import simd
import PolyCore
import PolyEvaluation

final class NewFigureTests: XCTestCase {
    private func add(_ body: CharacterBody, hair: LayeredCut? = NewFigure.usualHair) throws -> (scene: DocumentSnapshot, made: NewFigure.Made, id: ObjectID, start: DocumentSnapshot) {
        let start = DocumentSnapshot.makeEmpty(), id = ObjectID(), made = try NewFigure.add(body, name: "Mia", objectID: id, moves: .init(moves: [.idle, .walk]), hair: hair, to: start)
        return (try DocumentReducer.apply(command: made.command, to: start, selection: .init()).get().snapshot, made, id, start)
    }

    func testInitialExpressionIsEditableWithoutHairOrClothes() throws {
        let start = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let body = CharacterBody(.realistic, detail: .medium, face: FaceShape.Preset.defiant.face)
        let made = try NewFigure.add(body, name: "Ada", objectID: id, moves: .init(moves: []), hair: nil,
                                     expression: .smirk, intensity: 0.48, to: start)
        let scene = try DocumentReducer.apply(command: made.command, to: start, selection: .init()).get().snapshot
        let sliders = try XCTUnwrap(scene.objects[id]?.kind.meshData?.faceControls)
        XCTAssertEqual(sliders.filter { $0.value != .zero }.map { $0.name }, ["Smirk"])
        XCTAssertEqual(sliders.first { $0.name == "Smirk" }?.value, [0, 0.48])
        let reset = try scene.faceLookCommand(.calm, on: id)
        let calm = try DocumentReducer.apply(command: reset, to: scene, selection: .init()).get().snapshot
        XCTAssertEqual(calm.faceLook(of: id), .calm)
        XCTAssertEqual(calm.objects[id]?.figure?.face, body.face)
        XCTAssertThrowsError(try NewFigure.add(body, name: "Ada", expressions: false, expression: .smirk, to: start))
        XCTAssertThrowsError(try NewFigure.add(CharacterBody(), name: "Ada", expression: .fierce, to: start))
        for value in [Double.nan, -0.1, 1.1] {
            XCTAssertThrowsError(try NewFigure.add(body, name: "Ada", expression: .smirk, intensity: value, to: start))
        }
    }

    func testMalletFollowsOnlyTheTwoCarryLoops() throws {
        let start = DocumentSnapshot.makeEmpty()
        XCTAssertThrowsError(try NewFigure.add(CharacterBody(detail: .lowPoly), name: "Ada", mallet: true, to: start))
        let body = CharacterBody(.realistic, height: 1.72, head: 0.139, legs: 0.557, width: 0.818,
                                 detail: .medium, face: .init(.anime))
        let made = try NewFigure.add(body, name: "Ada", at: [1, 0, -2], turn: 25,
                                     moves: .init(moves: [.idle, .shoulderCarry]), hair: nil, mallet: true, to: start)
        let scene = try DocumentReducer.apply(command: made.command, to: start, selection: .init()).get().snapshot
        XCTAssertEqual(made.moves.map { $0.motion.move }, [.idle, .shoulderCarry, .carryWalk])
        let rig = try XCTUnwrap(scene.skeletons[made.skeletonID])
        let prop = try XCTUnwrap(made.malletID.flatMap { scene.objects[$0] })
        XCTAssertEqual(prop.name, "Ada Mallet")
        XCTAssertEqual(prop.kind.meshData?.materialSlots.count, 5)
        let right = try HumanBones(rig).right.hand
        let evaluator = SceneEvaluator()
        var grip: simd_double4x4?
        for clip in scene.clips.values {
            let carries = clip.name.contains("Carry")
            for frame in [0, clip.endFrame / 2, clip.endFrame] {
                let packet = evaluator.evaluate(snapshot: scene, clipID: clip.id, frame: frame)
                XCTAssertFalse(packet.hasBlockingErrors)
                let world = try XCTUnwrap(packet.worldMatrices[prop.id])
                if carries {
                    let bone = try XCTUnwrap(packet.skeletons.first { $0.id == rig.id }?.jointWorldMatrices[right])
                    let local = bone.inverse * world
                    if let grip {
                        for i in 0..<4 { XCTAssertLessThan(simd_distance(local[i], grip[i]), 1e-6, clip.name) }
                    } else { grip = local }
                    XCTAssertGreaterThan(world.columns.3.y, 0.8)
                } else {
                    XCTAssertEqual(world, prop.transform.matrix, clip.name)
                }
            }
        }
        XCTAssertNotNil(grip)
    }

    func testANewAnimeFigureHasHairThatFollowsItsMoves() throws {
        let (scene, made, id, _) = try add(CharacterBody(detail: .medium, face: FaceShape(.anime)))
        let hair = try XCTUnwrap(made.hairID.flatMap { scene.objects[$0] })
        XCTAssertEqual(hair.hair?.drawn, NewFigure.usualHair)
        XCTAssertEqual(hair.parentID, id)
        XCTAssertEqual(hair.kind.meshData?.skinBinding?.skeletonID, made.skeletonID)
        XCTAssertEqual(made.moves.count, 2)
        XCTAssertNil(made.pictureClipID)
        XCTAssertTrue(made.moves.allSatisfy { scene.clips[$0.clipID] != nil })
        XCTAssertEqual(made.command.undoLabel, "Add Mia")
    }

    func testSkirtAndBraidsShareTheRigAndAnimateTogether() throws {
        let start = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let fabric = SIMD3(0.69, 0.46, 0.34)
        var body = CharacterBody(.realistic, head: 0.139, legs: 0.557, width: 0.818,
                                 detail: .medium, face: .init(.anime), colors: [.bottom: fabric])
        body.bareLegs = true
        let made = try NewFigure.add(body, name: "Mia", objectID: id, expressions: false, blinks: false,
                                     moves: .init(moves: [.walk]), hair: .twinBraids, skirt: .cardSkirt, to: start)
        let scene = try DocumentReducer.apply(command: made.command, to: start, selection: .init()).get().snapshot
        XCTAssertEqual(scene.ruffles(on: id).count, 1)
        let cloth = try XCTUnwrap(scene.ruffles(on: id).first.flatMap { scene.objects[$0] })
        XCTAssertEqual(cloth.ruffle?.color, fabric)
        XCTAssertEqual(cloth.ruffle?.print, .cardSuits)
        XCTAssertEqual(cloth.kind.meshData?.skinBinding?.skeletonID, made.skeletonID)
        let hair = try XCTUnwrap(made.hairID.flatMap { scene.objects[$0] })
        XCTAssertEqual(hair.hair?.drawn, .twinBraids)
        XCTAssertEqual(hair.kind.meshData?.skinBinding?.skeletonID, made.skeletonID)
        let walk = try XCTUnwrap(made.moves.first.flatMap { scene.clips[$0.clipID] })
        let rig = try XCTUnwrap(scene.skeletons[made.skeletonID])
        let human = try HumanBones(rig)
        var withoutSkirt = scene
        withoutSkirt.objects[cloth.id] = nil
        let usual = BodyMeasure(human, in: withoutSkirt), dressed = BodyMeasure(human, in: scene)
        XCTAssertGreaterThan(dressed.clearance, usual.clearance)
        XCTAssertLessThanOrEqual(dressed.clearance, 0.55 * dressed.arm)
        XCTAssertEqual(usual.floor, dressed.floor)
        let bones = rig.joints.filter { $0.name.hasPrefix("Cloth ") }
        XCTAssertFalse(bones.isEmpty)
        for bone in bones {
            let track = try XCTUnwrap(walk.tracks.first { $0.target == .jointRotation(rig.id, bone.id) })
            XCTAssertGreaterThan(track.keyframes.count, 1)
        }
        let chains = try scene.hangingParts(on: rig.id).flatMap(\.chains)
        let expected = chains.flatMap { $0.bones.map { TrackTarget.jointRotation(rig.id, $0.id) } }
        XCTAssertEqual(walk.tracks.filter(\.isSwing).map(\.target), expected, "Parallel solves must publish in rig order")
        XCTAssertNil(try HairMotion.command(for: rig.id, in: scene), "Re-solving both hair and cloth preserves every key")
        XCTAssertEqual(made.command.undoLabel, "Add Mia")
    }

    func testPicturePoseKeysTheRaisedHandAndPlantsBothFeetWithoutChangingTheWalk() throws {
        let start = DocumentSnapshot.makeEmpty()
        let l = try XCTUnwrap(PicturePose.Arm(upper: [0.08, -0.11], lower: [-0.07, -0.09]))
        let r = try XCTUnwrap(PicturePose.Arm(upper: [-0.08, -0.11], lower: [-0.08, 0.10]))
        let pose = try XCTUnwrap(PicturePose(left: l, right: r, tiltDegrees: 8, stanceWidth: 0.33))
        let made = try NewFigure.add(CharacterBody(.realistic), name: "Mia", at: [2, 0, 1], turn: 40,
                                     moves: .init(moves: [.walk]), hair: nil, picturePose: pose, to: start)
        let scene = try DocumentReducer.apply(command: made.command, to: start, selection: .init()).get().snapshot
        XCTAssertEqual(made.command.undoLabel, "Add Mia")
        XCTAssertEqual(made.moves.map { $0.motion.move }, [.walk])
        XCTAssertEqual(scene.clips.count, 2)
        let clip = try XCTUnwrap(made.pictureClipID.flatMap { scene.clips[$0] })
        XCTAssertEqual(clip.name, "Mia Picture Pose")
        XCTAssertFalse(clip.tracks.isEmpty)
        XCTAssertTrue(clip.tracks.allSatisfy { $0.keyframes.count == 1 })
        let rig = try XCTUnwrap(scene.skeletons[made.skeletonID])
        let body = try HumanBones(rig)
        func positions(_ id: ClipID) throws -> [JointID: SIMD3<Double>] {
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: id, tick: 0).pose
            let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            let result = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: world, curves: scene.rigCurves, inOwnSpace: true)
            return result.jointWorldMatrices.mapValues { $0.transformPoint(.zero) }
        }
        let still = try positions(clip.id), walk = try positions(made.moves[0].clipID)
        let preview = rig.applying(try pose.change(body, height: CharacterBody(.realistic).height, size: BodyMeasure(body, in: scene)))
        let direct = SkinningEvaluator.evaluateSkeleton(preview, inOwnSpace: true).jointWorldMatrices
        for joint in rig.joints {
            let point = try XCTUnwrap(direct[joint.id]?.transformPoint(.zero))
            XCTAssertLessThan(simd_distance(point, still[joint.id]!), 1e-5, joint.name)
        }
        let left = body.left, right = body.right
        XCTAssertGreaterThan(still[right.hand]!.y, still[right.forearm]!.y + 0.08)
        XCTAssertLessThan(still[left.hand]!.y, still[left.forearm]!.y - 0.08)
        XCTAssertLessThan(simd_dot(still[left.hand]! - still[left.forearm]!, body.side), -0.04)
        XCTAssertGreaterThan(still[right.hand]!.y, walk[right.hand]!.y + 0.2)
        XCTAssertEqual(still[left.foot]!.y, still[right.foot]!.y, accuracy: 0.001)
        XCTAssertGreaterThan(simd_distance(still[left.foot]!, still[right.foot]!), 0.35)
    }

    func testPictureHandsAreIndependentAndLeaveTheExistingWalkAndRestAlone() throws {
        let start = DocumentSnapshot.makeEmpty()
        let l = try XCTUnwrap(PicturePose.Arm(upper: [0.08, -0.11], lower: [-0.07, -0.09]))
        let r = try XCTUnwrap(PicturePose.Arm(upper: [-0.08, -0.11], lower: [-0.08, 0.10]))
        let pose = try XCTUnwrap(PicturePose(left: l, right: r, tiltDegrees: 8, stanceWidth: 0.33))
        let hands = NewFigure.PictureHands(left: .hip, right: .hold)
        let body = CharacterBody(.realistic, detail: .medium)
        XCTAssertThrowsError(try NewFigure.add(body, name: "Test", pictureHands: hands, to: start))
        XCTAssertThrowsError(try NewFigure.add(CharacterBody(), name: "Test", picturePose: pose, pictureHands: hands, to: start))
        let made = try NewFigure.add(body, name: "Mia", moves: .init(moves: [.walk]), hair: nil, to: start)
        let base = try DocumentReducer.apply(command: made.command, to: start, selection: .init()).get().snapshot
        let id = made.skeletonID, walk = try XCTUnwrap(made.moves.first?.clipID)
        let (result, clipID) = try hands.addingPose(pose, to: base, skeletonID: id, height: body.height, name: "Mia")
        // The new key can promote a pole position to a target object.
        // Compare the resulting joint positions in rest and in motion.
        XCTAssertEqual(base.skeletons[id]?.poseOverrides, result.skeletons[id]?.poseOverrides)
        func worlds(_ scene: DocumentSnapshot, _ clip: ClipID?, _ frame: Int) throws -> [JointID: simd_double4x4] {
            let tick = clip.flatMap { scene.clips[$0] }?.tick(atFrame: frame) ?? 0
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip, tick: tick).pose
            let matrices = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            let rig = try XCTUnwrap(scene.skeletons[id])
            return SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: matrices, inOwnSpace: true).jointWorldMatrices
        }
        for (move, frame): (ClipID?, Int) in [(nil, 0), (walk, 0), (walk, 9)] {
            let before = try worlds(base, move, frame), after = try worlds(result, move, frame)
            let gap = try before.map { joint, m in
                simd_distance(m.transformPoint(.zero), try XCTUnwrap(after[joint]).transformPoint(.zero))
            }.max() ?? 0
            XCTAssertLessThan(gap, 1e-5)
        }
        XCTAssertEqual(base.clips[walk], result.clips[walk])
        XCTAssertEqual(result.revision, base.revision)
        let clip = try XCTUnwrap(result.clips[clipID])
        let rig = try XCTUnwrap(result.skeletons[id])
        let bones = try HumanBones(rig)
        let keyed = Set(clip.tracks.map(\.target))
        for name in ["Index 1.L", "Index 1.R", "Thumb.L", "Thumb.R"] {
            let digit = try XCTUnwrap(rig.joints.first { $0.name == name })
            XCTAssertTrue(keyed.contains(.jointRotation(id, digit.id)))
        }
        let held = try XCTUnwrap(HandPosing.hands(of: rig, .right).first)
        let expected = held.locals(HandPose.Ready.hold.pose, in: rig)
        let frame = AnimationEvaluator.evaluateWithDiagnostics(snapshot: result, clipID: clipID, tick: 0).pose
        let locals = PoseDrag.locals(of: rig, pose: frame)
        for (bone, local) in expected {
            let actual = try XCTUnwrap(locals[bone])
            XCTAssertLessThan(actual.rotation.angularDistanceRadians(to: local.rotation), 1e-5)
        }
        let solved = try worlds(result, clipID, 0)
        let waist = try XCTUnwrap(solved[bones.hips]?.transformPoint(.zero))
        let wrist = try XCTUnwrap(solved[bones.left.hand]?.transformPoint(.zero))
        XCTAssertLessThan(simd_distance(wrist, waist), body.height * 0.22)
    }

    func testFreeFingersClearTheMovingTrainWithoutChangingStillPoses() throws {
        try checkFreeFingers(CharacterBody(.realistic, height: 1.72, head: 0.139, legs: 0.557, width: 0.818,
                                           detail: .medium, face: FaceShape.Preset.defiant.face))
    }

    func testAtelierLegsKeepTheGlovedGripAndClearTheMovingTrain() throws {
        try checkFreeFingers(CharacterBody(.realistic, height: 1.72, head: 0.124, legs: 0.60, width: 0.8176034496533231,
                                           detail: .medium, face: FaceShape.Preset.atelier.face))
    }

    private func checkFreeFingers(_ original: CharacterBody) throws {
        let start = DocumentSnapshot.makeEmpty(), id = ObjectID()
        var body = original
        body.bareLegs = true
        let made = try NewFigure.add(body, name: "Ada", objectID: id, expressions: false, blinks: false,
                                     moves: .init(moves: [.carryWalk]), hair: nil, skirt: .storybook, mallet: true, to: start)
        let scene = try DocumentReducer.apply(command: made.command, to: start, selection: .init()).get().snapshot
        let rig = try XCTUnwrap(scene.skeletons[made.skeletonID]), human = try HumanBones(rig)
        let train = try XCTUnwrap(scene.ruffles(on: id).first { scene.objects[$0]?.ruffle?.place == .waist &&
            (scene.objects[$0]?.ruffle?.over ?? 0) > 0 })
        let layered = BodyMeasure(human, in: scene)
        var single = scene
        single.objects[train] = nil
        var base = BodyMeasure(human, in: single)
        base.clearance = layered.clearance
        for move in [HumanMove.idle, .shoulderCarry, .carryWalk, .walk] {
            let before = try human.motion(move, size: base).poses.map(\.change)
            let after = try human.motion(move, size: layered).poses.map(\.change)
            if move == .idle || move == .shoulderCarry {
                XCTAssertTrue(before == after, move.rawValue)
            } else {
                XCTAssertTrue(before != after, move.rawValue)
                if move == .carryWalk {
                    for joint in [human.right.upperArm, human.right.forearm, human.right.hand] {
                        XCTAssertEqual(before.map { $0.bones[joint] }, after.map { $0.bones[joint] })
                    }
                }
            }
        }

        // Evaluate the keyed clip, including IK and cloth motion, on both passes by the hip.
        let glove = try XCTUnwrap(scene.objects.values.first { $0.garment?.kind == .gloves })
        let skin = try XCTUnwrap(glove.kind.meshData?.skinBinding)
        let hand = Set([human.left.hand] + human.left.fingers.map(\.0))
        let ids = Set(skin.vertexWeights.compactMap { vertex, pull -> UInt64? in
            var total = 0.0
            for i in 0..<4 where hand.contains(rig.joints[Int(pull.jointIndices[i])].id) {
                total += Double(pull.weights[i])
            }
            return total >= 0.5 ? vertex : nil
        })
        let clip = try XCTUnwrap(made.moves.first { $0.motion.move == .carryWalk }?.clipID)
        let evaluator = SceneEvaluator()
        // Compare with the undeformed surface that an animated GLB skins.
        // A bent quad near a cuff must not uncover different skin as it folds.
        var rest = scene
        var plain = try XCTUnwrap(rest.objects[id]?.kind.meshData)
        plain.skinBinding = nil
        plain.shapeKeys = []
        rest.objects[id]?.kind = .mesh(plain)
        func skinPoints(_ packet: RenderPacket) throws -> Set<UInt64> {
            let skin = try XCTUnwrap(packet.instances.first { $0.objectID == id })
            let mesh = try XCTUnwrap(packet.meshes[skin.contentKey]?.meshHandle)
            return withExtendedLifetime(mesh) { Set(mesh.vertices.map(\.id)) }
        }
        let expected = try skinPoints(evaluator.evaluate(snapshot: rest, clipID: clip, frame: 0))
        XCTAssertLessThan(expected.count, try XCTUnwrap(scene.meshes[plain.meshID]).vertexCount)
        for frame in [5, 8, 21, 22, 23, 24] {
            let packet = evaluator.evaluate(snapshot: scene, clipID: clip, frame: frame)
            XCTAssertFalse(packet.hasBlockingErrors)
            XCTAssertTrue(try skinPoints(packet) == expected,
                          "The clothing mask changed at frame \(frame)")
            let skirt = try XCTUnwrap(packet.instances.first { $0.objectID == train })
            let surface = try XCTUnwrap(packet.meshes[skirt.contentKey]).meshHandle.makeSurfaceIndex(targetToSource: skirt.worldMatrix).get()
            let visible = try XCTUnwrap(packet.instances.first { $0.objectID == glove.id })
            let fingers = try XCTUnwrap(packet.meshes[visible.contentKey]).meshHandle.vertices.filter { ids.contains($0.id) }
            XCTAssertFalse(fingers.isEmpty)
            let touches = fingers.contains { vertex in
                let point = visible.worldMatrix.transformPoint(SIMD3(pgVec3d: vertex.position))
                return surface.nearest(to: point, maxDistance: 0.005) != nil
            }
            XCTAssertFalse(touches, "Hand within 5 mm of train at frame \(frame)")

            // The train swings back past the fingers over several frames.
            if frame > 21 { continue }
            let mallet = try XCTUnwrap(packet.instances.first { $0.objectID == made.malletID })
            let handle = try XCTUnwrap(packet.meshes[mallet.contentKey]).meshHandle.makeSurfaceIndex(targetToSource: mallet.worldMatrix).get()
            let right = try XCTUnwrap(human.right.fullHand)
            var nearest = [Double](repeating: .infinity, count: 5)
            for vertex in try XCTUnwrap(packet.meshes[visible.contentKey]).meshHandle.vertices {
                guard let w = skin.vertexWeights[vertex.id],
                      let k = (0..<4).max(by: { w.weights[$0] < w.weights[$1] }),
                      let i = right.digits.firstIndex(where: { $0.contains(rig.joints[Int(w.jointIndices[k])].id) }) else { continue }
                let point = visible.worldMatrix.transformPoint(SIMD3(pgVec3d: vertex.position))
                if let hit = handle.nearest(to: point, maxDistance: 0.006) {
                    nearest[i] = min(nearest[i], simd_dot(point - hit.point, hit.normal) < 0 ? -hit.distance : hit.distance)
                }
            }
            for gap in nearest {
                XCTAssertGreaterThan(gap, 0, "A gloved finger penetrated the handle at frame \(frame)")
                XCTAssertLessThan(gap, 0.001, "A gloved finger floats away from the handle at frame \(frame)")
            }
        }
        var changed = scene
        var uncovered = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        for i in uncovered.vertexGroups.indices {
            uncovered.vertexGroups[i].weights = VertexWeights([:])
        }
        changed.objects[id]?.kind = .mesh(uncovered)
        let shown = try skinPoints(evaluator.evaluate(snapshot: changed, clipID: clip, frame: 21))
        XCTAssertGreaterThan(shown.count, expected.count)
        XCTAssertTrue(try skinPoints(evaluator.evaluate(snapshot: scene, clipID: clip, frame: 21)) == expected)
    }

    func testStorybookFitsEditableLayersBeforeSolvingTheWalk() throws {
        let start = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let accent = SIMD3(0.15, 0.012, 0.03), cream = SIMD3(0.84, 0.66, 0.44)
        var body = CharacterBody(.realistic, head: 0.139, legs: 0.557, width: 0.818, detail: .medium,
                                 face: .init(.anime), colors: [.top: accent, .bottom: cream])
        body.bareLegs = true
        let made = try NewFigure.add(body, name: "Ada", objectID: id, expressions: false, blinks: false,
                                     moves: .init(moves: [.walk]), hair: .ribbonBraids, skirt: .storybook, to: start)
        let scene = try DocumentReducer.apply(command: made.command, to: start, selection: .init()).get().snapshot
        XCTAssertEqual(made.command.undoLabel, "Add Ada")
        let braids = try XCTUnwrap(made.hairID.flatMap { scene.objects[$0]?.hair })
        XCTAssertEqual(braids.drawn, .ribbonBraids)
        XCTAssertEqual(braids.tones, HairTones(shineHeight: 0.32, shineStrength: 0.18, darkness: 0.55))
        let layers = scene.ruffles(on: id).compactMap { scene.objects[$0]?.ruffle }
        XCTAssertEqual(layers.count, 4)
        XCTAssertEqual(layers.first { $0.place == .waist && $0.over > 0 }?.color, accent)
        XCTAssertEqual(layers.filter { $0.color == cream }.count, 3)
        let boots = try XCTUnwrap(scene.wardrobe(on: id).first { $0.kind == .boots })
        XCTAssertEqual(boots.bootShape, .heeled)
        XCTAssertLessThan(boots.length, 0.7)
        let skirt = try XCTUnwrap(layers.first { $0.place == .waist && $0.over == 0 })
        XCTAssertLessThan(skirt.length, 0.8)
        XCTAssertEqual(skirt.layers, 3)
        XCTAssertEqual(skirt.print, .cardSuits)
        let train = try XCTUnwrap(layers.first { $0.place == .waist && $0.over > 0 })
        XCTAssertGreaterThan(train.waves, RuffleStyle.overskirt.ruffle.waves)
        XCTAssertGreaterThan(train.depth, skirt.depth)
        XCTAssertGreaterThan(skirt.swing, 0.55)
        XCTAssertEqual(train.swing, 0, "Only the inner skirt drives the shared cloth bones")
        XCTAssertGreaterThan(try XCTUnwrap(braids.swing).swing, HairSwing().swing)
        XCTAssertEqual(scene.wardrobe(on: id).first { $0.kind == .shirt }?.shirtShape, .blouse)
        XCTAssertEqual(scene.wardrobe(on: id).first { $0.kind == .gloves }?.sleeves, 1)
        for set in [StrapSet.corset, .belt, .boots] { XCTAssertFalse(scene.straps(of: set, on: id).isEmpty) }
        let clip = try XCTUnwrap(made.moves.first.flatMap { scene.clips[$0.clipID] })
        let bones = try XCTUnwrap(scene.skeletons[made.skeletonID]).joints
        for prefix in ["Cloth ", "Hair "] {
            let joint = try XCTUnwrap(bones.first { $0.name.hasPrefix(prefix) })
            XCTAssertTrue(clip.tracks.contains { $0.target == .jointRotation(made.skeletonID, joint.id) && $0.keyframes.count > 1 })
        }
        XCTAssertThrowsError(try NewFigure.add(CharacterBody(), name: "Simple", skirt: .storybook, to: start))
    }

    func testOthersComeWithoutDrawnHair() throws {
        let bare = try add(CharacterBody(detail: .medium, face: FaceShape(.anime)), hair: nil)
        XCTAssertNil(bare.made.hairID)
        XCTAssertFalse(bare.scene.objects.values.contains { $0.hair != nil })
        let simple = try add(CharacterBody())
        XCTAssertNil(simple.made.hairID)
        XCTAssertFalse(simple.scene.objects.values.contains { $0.hair != nil })
    }
}
