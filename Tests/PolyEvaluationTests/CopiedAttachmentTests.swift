import XCTest
import simd
@_spi(Automation) @testable import PolyCore
@testable import PolyEvaluation

/// What a duplicated character holds goes to the copy's hand, and copied alone it stays on the hand it had.
final class CopiedAttachmentTests: XCTestCase {
    private struct Figure {
        var id: ObjectID, rig: SkeletonID, hand: JointID, clip: ClipID
    }
    private let step = SIMD3<Double>(2, 0, 1), frames = [0, 5, 9, 14, 19]

    private func apply(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: SelectionState(), nextRevision: scene.revision + 1).get().snapshot
    }

    private func add(_ name: String, at place: SIMD3<Double> = .zero, turn: Double = 0, move: HumanMove = .walk, to scene: inout DocumentSnapshot) throws -> Figure {
        let id = ObjectID(), made = try scene.characterCommand(.init(), name: name, objectID: id, at: place, turn: turn, moves: .init(moves: [move]))
        scene = try apply(made.command, to: scene)
        let bone = try XCTUnwrap(scene.weaponGrip(skeletonID: made.skeletonID)).bone
        return Figure(id: id, rig: made.skeletonID, hand: try XCTUnwrap(scene.skeletons[made.skeletonID]?.joints.first { $0.name == bone }?.id), clip: made.moves[0].clipID)
    }

    private func addSword(in hero: Figure, to scene: inout DocumentSnapshot) throws -> ObjectID {
        let mesh = MeshHandle.cube(size: [0.05, 0.8, 0.02]), grip = try XCTUnwrap(scene.weaponGrip(skeletonID: hero.rig)).position
        let object = SceneObject(name: "Sword", collectionID: scene.rootCollectionID, transform: Transform(translation: grip, rotation: .fromEulerXYZDegrees([20, 30, 40])), kind: .mesh(.init(meshID: mesh.meshID)))
        scene = try apply(.addObject(object: object, mesh: mesh), to: scene)
        return object.id
    }

    private func attach(_ id: ObjectID, _ hero: Figure, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try apply(.changeAttachments(BoneAttachmentMotion.attach([id], to: BoneAttachmentMotion.link(hero.rig, hero.hand, in: scene), in: scene, at: .init(clipID: hero.clip, frame: 0))), to: scene)
    }

    private func world(_ id: ObjectID, _ clip: ClipID, _ frame: Int, _ scene: DocumentSnapshot, line: UInt = #line) throws -> simd_double4x4 {
        let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: clip, frame: frame)
        XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)", line: line)
        return try XCTUnwrap(packet.worldMatrices[id], line: line)
    }

    private func hand(_ hero: Figure, _ frame: Int, _ scene: DocumentSnapshot, clip: ClipID? = nil, line: UInt = #line) throws -> simd_double4x4 {
        let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: clip ?? hero.clip, frame: frame)
        return try XCTUnwrap(packet.skeletons.first { $0.id == hero.rig }?.jointWorldMatrices[hero.hand], line: line)
    }

    private func show(_ clip: ClipID, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        var render = scene.renderSettings
        render.activeClipID = clip
        return try apply(.updateRenderSettings(render), to: scene)
    }

    private func beside(_ matrix: simd_double4x4) -> simd_double4x4 { Transform(translation: step).matrix * matrix }

    /// Copies in one undo step, and says which copy belongs to which object.
    private func copy(_ ids: [ObjectID], in scene: DocumentSnapshot, linked: Bool = false, line: UInt = #line) throws -> (scene: DocumentSnapshot, copies: [ObjectID: ObjectID]) {
        let history = TransactionHistory(initialSnapshot: scene)
        if case .failed(let error) = history.commit(command: .duplicateObjects(objectIDs: ids, linked: linked, offset: step)) { throw error }
        let result = history.currentSnapshot, made = history.currentSelection.selectedObjectIDs
        XCTAssertEqual(made.count, ids.count, line: line)
        XCTAssertNoThrow(try result.validateBoneAttachments(), line: line)
        XCTAssertNoThrow(try result.propertyAnimation?.validate(in: result), line: line)
        XCTAssertEqual(history.undoCount, 1, line: line)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash(), "One undo step removes everything.", line: line)
        return (result, Dictionary(uniqueKeysWithValues: zip(ids, made)))
    }

    private func twin(of hero: Figure, _ made: (scene: DocumentSnapshot, copies: [ObjectID: ObjectID]), from old: DocumentSnapshot) throws -> Figure {
        let id = try XCTUnwrap(made.copies[hero.id]), rig = try XCTUnwrap(made.scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID)
        XCTAssertNotEqual(rig, hero.rig)
        let bone = old.skeletons[hero.rig]?.joints.first { $0.id == hero.hand }?.name
        let clips = made.scene.clips.values.filter { clip in old.clips[clip.id] == nil && clip.tracks.contains { if case .jointRotation(rig, _) = $0.target { true } else { false } } && clip.name.hasSuffix(old.clips[hero.clip]!.name.split(separator: " ").last!) }
        return Figure(id: id, rig: rig, hand: try XCTUnwrap(made.scene.skeletons[rig]?.joints.first { $0.name == bone }?.id), clip: try XCTUnwrap(clips.first).id)
    }

    func testHeroAndSwordTogether() throws {
        for linked in [false, true] {
            var scene = DocumentSnapshot.makeEmpty()
            let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene), sword = try addSword(in: hero, to: &scene)
            scene = try attach(sword, hero, scene)
            scene = try apply(.setTransform(objectID: hero.id, transform: Transform(translation: [2, 0, 1], rotation: .fromEulerXYZDegrees([10, 70, 5]), scale: SIMD3(repeating: 0.5))), to: scene)
            // The order of the choice makes no difference.
            for ids in [[hero.id, sword], [sword, hero.id]] {
                let made = try copy(ids, in: scene, linked: linked), second = try twin(of: hero, made, from: scene), blade = try XCTUnwrap(made.copies[sword])
                let link = try XCTUnwrap(made.scene.objects[blade]?.constraints.first?.kind.attachment?.bone)
                XCTAssertEqual(link, BoneLink(skeletonID: second.rig, jointID: second.hand, characterID: second.id))
                XCTAssertEqual(made.scene.objects[sword], scene.objects[sword])
                for frame in frames {
                    assertSamePlace(try world(blade, second.clip, frame, made.scene), beside(try world(sword, hero.clip, frame, scene)), 1e-8, "copy, frame \(frame)")
                    assertSamePlace(try world(sword, hero.clip, frame, made.scene), try world(sword, hero.clip, frame, scene), 1e-12, "first, frame \(frame)")
                }
                // Each of them is on its own from here on, also when the first one is gone.
                let grip = try hand(second, 0, made.scene).inverse * world(blade, second.clip, 0, made.scene)
                var later = try apply(.setTransform(objectID: second.id, transform: Transform(translation: [-3, 1, 0], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 200))), to: made.scene)
                assertSamePlace(try world(sword, hero.clip, 9, later), try world(sword, hero.clip, 9, scene), 1e-12)
                later = try apply(BoneAttachmentMotion.releasing(.deleteObjects(objectIDs: [hero.id], keepChildren: false), in: later, at: .init(clipID: hero.clip, frame: 0)), to: later)
                XCTAssertEqual(later.objects[sword]?.isAttachedToBone, false)
                for frame in frames { assertSamePlace(try world(blade, second.clip, frame, later), try hand(second, frame, later) * grip, 1e-8, "alone, frame \(frame)") }
            }
        }
    }

    /// A copied character keeps both what it holds and its face, also when the face is a mesh of its own on the same bones.
    func testAHeroKeepsItsSwordAndItsFace() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", to: &scene), sword = try addSword(in: hero, to: &scene)
        scene = try attach(sword, hero, scene)
        let rig = try XCTUnwrap(scene.skeletons[hero.rig]), bone = try XCTUnwrap(rig.joints.firstIndex { $0.name.hasPrefix("Head") })
        let cube = MeshHandle.cube(size: SIMD3(repeating: 0.2)), weight = VertexSkinInfluence(jointIndices: [UInt16(bone), 0, 0, 0], weights: [1, 0, 0, 0])
        let mask = SceneObject(name: "Mask", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: cube.meshID,
            skinBinding: .init(skeletonID: hero.rig, vertexWeights: Dictionary(uniqueKeysWithValues: cube.vertices.map { ($0.id, weight) })))))
        scene = try apply(.addObject(object: mask, mesh: cube), to: scene)
        let talk = AnimationClip(name: "Talk", startFrame: 0, endFrame: 24)
        scene.clips[talk.id] = talk
        var sliders = [ObjectID: FaceControl](), shapes = [ObjectID: [ShapeKeyID]]()
        for id in [hero.id, mask.id] {
            guard case .mesh(var data) = scene.objects[id]?.kind, let mesh = scene.meshes[data.meshID] else { return XCTFail("No mesh") }
            let tall = ShapeKey(name: "Tall", vertexDeltas: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3(0, 0.1, 0)) }), range: -1...2)
            let grin = ShapeKey(name: "Grin", vertexDeltas: tall.vertexDeltas, isMuted: true, basis: tall.id), slider = FaceControl(name: "Tall", position: .zero, links: [.init(tall.id, .up)], value: .zero)
            data.shapeKeys = [tall, grin]
            data.faceControls = [slider]
            scene.objects[id]?.kind = .mesh(data)
            sliders[id] = slider
            shapes[id] = [tall.id, grin.id]
            for clip in [hero.clip, talk.id] {
                for (frame, value) in [(0, 0.0), (14, 1.0)] {
                    let tick = try XCTUnwrap(scene.clips[clip]).tick(atFrame: frame)
                    scene = try apply(scene.movingFaceControl(slider.id, of: id, to: [0, value], key: (clip, tick)), to: scene)
                }
            }
        }
        func face(_ id: ObjectID, _ clip: ClipID, _ frame: Int, _ scene: DocumentSnapshot) throws -> [SIMD3<Double>] {
            let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: clip, frame: frame, quality: .full)
            XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)")
            let instance = try XCTUnwrap(packet.instances.first { $0.objectID == id }), mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh
            return withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3(Double($0.position.x), Double($0.position.y), Double($0.position.z)) } }
        }
        func off(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> Double { a.count == b.count && !a.isEmpty ? zip(a, b).map { simd_distance($0, $1) }.max()! : .infinity }

        let ids = [hero.id, sword, mask.id], names = ["Hero.001", "Sword.001", "Mask.001"]
        let paste = try scene.paste(try scene.copyObjects(ids), offset: step), pasted = try apply(paste.command, to: scene)
        let ways: [(String, (scene: DocumentSnapshot, copies: [ObjectID: ObjectID]))] = [("duplicated", try copy(ids, in: scene)),
                    ("pasted", (pasted, try Dictionary(uniqueKeysWithValues: zip(ids, names.map { name in try XCTUnwrap(paste.objects.first { pasted.objects[$0]?.name == name }) }))))]
        // The first face with its slider at rest, to see that the slider does something. Without keys the slider shows its own last value.
        var still = scene
        still.propertyAnimation = nil
        for id in [hero.id, mask.id] {
            guard case .mesh(var data) = still.objects[id]?.kind else { return XCTFail("No mesh") }
            for i in data.faceControls.indices { data.faceControls[i].value = .zero }
            still.objects[id]?.kind = .mesh(data)
        }
        for (way, made) in ways {
            let second = try twin(of: hero, made, from: scene), blade = try XCTUnwrap(made.copies[sword])
            let said = made.scene.clips.values.filter { $0.name == "Hero.001 Talk" }
            XCTAssertEqual(said.count, 1, way)
            XCTAssertEqual(made.scene.objects[blade]?.constraints.first?.kind.attachment?.bone, BoneLink(skeletonID: second.rig, jointID: second.hand, characterID: second.id), way)
            for frame in frames { assertSamePlace(try world(blade, second.clip, frame, made.scene), beside(try world(sword, hero.clip, frame, scene)), 1e-8, "\(way), frame \(frame)") }
            for id in [hero.id, mask.id] {
                let new = try XCTUnwrap(made.copies[id]), data = try XCTUnwrap(made.scene.objects[new]?.kind.meshData), tall = try XCTUnwrap(data.shapeKeys.first)
                XCTAssertEqual(data.shapeKeys.map(\.name), ["Tall", "Grin"], way)
                XCTAssertEqual(tall.range, -1...2, way)
                XCTAssertEqual(data.shapeKeys.last?.isMuted, true, way)
                XCTAssertEqual(data.shapeKeys.last?.basis, tall.id, way)
                XCTAssertTrue(Set(data.shapeKeys.map(\.id)).isDisjoint(with: shapes[id]!), way)
                XCTAssertEqual(data.faceControls.map { $0.links.map(\.shapeKeyID) }, [[tall.id]], way)
                let curves = made.scene.propertyAnimation?.curves.filter { $0.target.owner == new.rawValue && $0.target.channel.isFaceControl } ?? []
                XCTAssertEqual(Set(curves.map(\.clipID)), [second.clip, try XCTUnwrap(said.first).id], "\(way): the copy talks in clips of its own.")
                XCTAssertEqual(Set(curves.map(\.target.element)), [data.faceControls[0].id], way)
                for frame in frames { XCTAssertLessThan(off(try face(new, second.clip, frame, made.scene), try face(id, hero.clip, frame, scene)), 2e-5, "\(way), frame \(frame)") }
                XCTAssertGreaterThan(off(try face(new, second.clip, 14, made.scene), try face(id, hero.clip, 14, still)), 0.05, way)
                // The first one talks on without the copy.
                let tick = try XCTUnwrap(scene.clips[hero.clip]).tick(atFrame: 14)
                let later = try apply(made.scene.movingFaceControl(sliders[id]!.id, of: id, to: [0, 0], key: (hero.clip, tick)), to: made.scene)
                XCTAssertLessThan(off(try face(new, second.clip, 14, later), try face(new, second.clip, 14, made.scene)), 1e-9, way)
                XCTAssertGreaterThan(off(try face(id, hero.clip, 14, later), try face(id, hero.clip, 14, made.scene)), 0.05, way)
            }
        }
    }

    func testOnlyTheSwordOrOnlyTheHero() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene), sword = try addSword(in: hero, to: &scene)
        scene = try attach(sword, hero, scene)
        let blades = try copy([sword], in: scene), blade = try XCTUnwrap(blades.copies[sword])
        XCTAssertEqual(blades.scene.skeletons.count, 1)
        XCTAssertEqual(blades.scene.clips.count, scene.clips.count)
        XCTAssertEqual(blades.scene.objects[blade]?.constraints.first?.kind, scene.objects[sword]?.constraints.first?.kind, "The same bone, the same grip.")
        let grip = try hand(hero, 0, blades.scene).inverse * world(blade, hero.clip, 0, blades.scene)
        for frame in frames { assertSamePlace(try world(blade, hero.clip, frame, blades.scene), try hand(hero, frame, blades.scene) * grip, 1e-8) }

        let heroes = try copy([hero.id], in: scene), second = try twin(of: hero, heroes, from: scene)
        let own = try XCTUnwrap(heroes.scene.objects.values.first { $0.constraints.contains { $0.bone?.skeletonID == second.rig } }, "It brings its sword.")
        XCTAssertEqual(heroes.scene.objects.count, scene.objects.count * 2)
        XCTAssertEqual(heroes.scene.objects[sword], scene.objects[sword])
        for frame in frames {
            assertSamePlace(try world(sword, hero.clip, frame, heroes.scene), try world(sword, hero.clip, frame, scene), 1e-12)
            assertSamePlace(try world(sword, second.clip, frame, heroes.scene), try world(sword, hero.clip, frame, scene), 1e-9, "The first hero goes on with it.")
            let bare = heroes.scene.withoutCompanions()
            assertSamePlace(try world(sword, second.clip, frame, bare), try world(sword, second.clip, 0, bare), 1e-12, "The second hero does not move the first sword.")
            assertSamePlace(try world(own.id, second.clip, frame, heroes.scene), beside(try world(sword, hero.clip, frame, scene)), 1e-8, "its own, frame \(frame)")
        }
    }

    /// Picked up at frame 5 and dropped at frame 14, in the copy too.
    func testCuesGoAlong() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene), sword = try addSword(in: hero, to: &scene)
        let link = try BoneAttachmentMotion.link(hero.rig, hero.hand, in: scene)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.pickUp([sword], with: link, in: scene, at: .init(clipID: hero.clip, frame: 5))), to: scene)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.letGo([sword], in: scene, at: .init(clipID: hero.clip, frame: 14))), to: scene)
        let clip = try XCTUnwrap(scene.clips[hero.clip]), all = [0, 3, 5, 8, 13, 14, 17, 25]
        let made = try copy([hero.id, sword], in: scene), second = try twin(of: hero, made, from: scene), blade = try XCTUnwrap(made.copies[sword])
        let cues = made.scene.influenceCurves(of: [blade])
        XCTAssertEqual(cues.map(\.clipID), [second.clip], "In the copy's own clip, and in no other.")
        XCTAssertEqual(cues.first?.keys.map(\.tick), scene.influenceCurves(of: [sword]).first?.keys.map(\.tick))
        XCTAssertEqual(cues.first?.keys.last?.tick, clip.tick(atFrame: 14))
        // Its cues do not keep a sword from being deleted.
        XCTAssertNil(try apply(.deleteObjects(objectIDs: [sword], keepChildren: false), to: scene).propertyAnimation)
        XCTAssertEqual(try apply(.deleteObjects(objectIDs: [sword], keepChildren: false), to: made.scene).propertyAnimation?.curves, cues)
        XCTAssertEqual(made.scene.clips[hero.clip], clip)
        XCTAssertEqual(made.scene.influenceCurves(of: [sword]), scene.influenceCurves(of: [sword]))
        for frame in all {
            assertSamePlace(try world(blade, second.clip, frame, made.scene), beside(try world(sword, hero.clip, frame, scene)), 1e-6, "copy, frame \(frame)")
            assertSamePlace(try world(sword, hero.clip, frame, made.scene), try world(sword, hero.clip, frame, scene), 1e-12, "first, frame \(frame)")
        }

        // The sword alone: the same hand takes it at the same frame, and it falls where the hand held it, without a jump.
        let blades = try copy([sword], in: scene), other = try XCTUnwrap(blades.copies[sword])
        XCTAssertEqual(blades.scene.influenceCurves(of: [other]).map(\.clipID), [hero.clip])
        XCTAssertEqual(blades.scene.clips.count, scene.clips.count)
        for frame in [0, 3, 5] { assertSamePlace(try world(other, hero.clip, frame, blades.scene), beside(try world(sword, hero.clip, frame, scene)), 1e-6, "waiting, frame \(frame)") }
        let grip = try hand(hero, 5, blades.scene).inverse * world(other, hero.clip, 5, blades.scene)
        for frame in [8, 13, 14] { assertSamePlace(try world(other, hero.clip, frame, blades.scene), try hand(hero, frame, blades.scene) * grip, 1e-6, "held, frame \(frame)") }
        for frame in [17, 25] { assertSamePlace(try world(other, hero.clip, frame, blades.scene), try world(other, hero.clip, 14, blades.scene), 1e-9, "dropped, frame \(frame)") }
        for frame in all { assertSamePlace(try world(sword, hero.clip, frame, blades.scene), try world(sword, hero.clip, frame, scene), 1e-12, "first, frame \(frame)") }
    }

    /// The guard is on stage. The hero and its copy walk on by themselves, take their swords and drop them at their own frames.
    func testSwordsFollowTheClipTheirOwnCharacterPlays() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene), sword = try addSword(in: hero, to: &scene), lying = scene
        scene = try apply(.changeAttachments(BoneAttachmentMotion.pickUp([sword], with: BoneAttachmentMotion.link(hero.rig, hero.hand, in: scene), in: scene, at: .init(clipID: hero.clip, frame: 5))), to: scene)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.letGo([sword], in: scene, at: .init(clipID: hero.clip, frame: 14))), to: scene)
        let alone = scene, walk = try XCTUnwrap(scene.clips[hero.clip]), length = (walk.terminalKeyFrame ?? walk.endFrame + 1) - walk.startFrame
        let made = try copy([hero.id, sword], in: try show(hero.clip, scene)), second = try twin(of: hero, made, from: scene), blade = try XCTUnwrap(made.copies[sword])
        XCTAssertEqual(made.scene.skeletons[second.rig]?.carrier?.clipID, second.clip)
        scene = made.scene
        let guardsman = try add("Guard", at: [6, 0, 0], move: .run, to: &scene)
        for stage in [try show(guardsman.clip, scene), try show(hero.clip, scene), try show(second.clip, scene)] {
            for frame in [0, 3, 5, 9, 13, 14, 17, length + 3, length + 9, length + 14] {
                let shown = try XCTUnwrap(stage.renderSettings.activeClipID)
                // The shown clip does not repeat by itself. The others do.
                let first = shown == hero.clip ? frame : frame % length, other = shown == second.clip ? frame : frame % length
                assertSamePlace(try world(sword, shown, frame, stage), try world(sword, hero.clip, first, alone), 1e-6, "first, frame \(frame)")
                assertSamePlace(try world(blade, shown, frame, stage), beside(try world(sword, hero.clip, other, alone)), 1e-6, "copy, frame \(frame)")
            }
        }

        // A cue in the guard's clip would cut across the hero's own, so it says where to make it.
        let stage = try show(guardsman.clip, scene), now = BoneAttachmentMotion.Moment(clipID: guardsman.clip, frame: 9)
        XCTAssertThrowsError(try BoneAttachmentMotion.letGo([sword], in: stage, at: now)) { XCTAssertTrue($0.localizedDescription.contains("Show “Hero Walk” first"), $0.localizedDescription) }
        XCTAssertThrowsError(try BoneAttachmentMotion.pickUp([sword], with: BoneAttachmentMotion.link(guardsman.rig, guardsman.hand, in: stage), in: stage, at: now))

        // Without cues of its own, the sword is let go in the shown clip, where the walking hand is then.
        var plain = try attach(sword, hero, lying)
        let sentry = try add("Guard", at: [6, 0, 0], move: .run, to: &plain)
        plain = try show(sentry.clip, plain)
        let before = plain
        plain = try apply(.changeAttachments(BoneAttachmentMotion.letGo([sword], in: plain, at: .init(clipID: sentry.clip, frame: 9))), to: plain)
        for frame in [0, 4, 9] { assertSamePlace(try world(sword, sentry.clip, frame, plain), try world(sword, sentry.clip, frame, before), 1e-6, "held, frame \(frame)") }
        for frame in [12, 19] { assertSamePlace(try world(sword, sentry.clip, frame, plain), try world(sword, sentry.clip, 9, before), 1e-6, "dropped, frame \(frame)") }
        XCTAssertGreaterThan(simd_distance(try world(sword, sentry.clip, 0, before).columns.3, try world(sword, sentry.clip, 9, before).columns.3), 1e-3)
    }

    /// An animation made of strips has its cues on a layer of its own, which both swords share.
    func testCuesOnThePropsLayerStay() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", to: &scene), sword = try addSword(in: hero, to: &scene)
        var story = AnimationClip(name: "Story", fps: scene.clips[hero.clip]!.fps, startFrame: 0, endFrame: 30)
        story.action = ActionSettings(layers: [ActionLayer(name: "Moves", strips: [ActionStrip(clip: scene.clips[hero.clip]!)])])
        scene.clips[story.id] = story
        for (action, frame) in [(BoneAttachmentRequest.Action.pickUp, 5), (.letGo, 14)] {
            scene = try apply(BoneAttachmentMotion.command(for: .init(action: action, objectIDs: [sword], skeletonID: hero.rig, jointID: hero.hand, movesOntoBone: false, clipID: story.id, frame: frame), in: scene).command, to: scene)
        }
        let made = try copy([hero.id, sword], in: scene), second = try twin(of: hero, made, from: scene), blade = try XCTUnwrap(made.copies[sword])
        XCTAssertEqual(made.scene.influenceCurves(of: [blade]).map(\.clipID), scene.influenceCurves(of: [sword]).map(\.clipID))
        for frame in frames { assertSamePlace(try world(sword, story.id, frame, made.scene), try world(sword, story.id, frame, scene), 1e-12) }
        for frame in [0, 3, 5, 9, 14, 20] { assertSamePlace(try world(blade, story.id, frame, made.scene), beside(try world(sword, story.id, frame, scene)), 1e-6, "copy, frame \(frame)") }
        // The hero goes on with its strips, cues and all, while somebody else is shown.
        var busy = try show(story.id, scene)
        let guardsman = try add("Guard", at: [6, 0, 0], move: .run, to: &busy)
        XCTAssertEqual(busy.skeletons[hero.rig]?.carrier?.clipID, story.id)
        for frame in [0, 3, 5, 9, 14, 20] { assertSamePlace(try world(sword, guardsman.clip, frame, busy), try world(sword, story.id, frame, scene), 1e-9, "own strips, frame \(frame)") }
    }

    /// One clip moves both the horse and its rider, who gets off at frame 14.
    func testRiderHorseAndSwordBecomeASecondGroup() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let horse = try add("Horse", to: &scene), rider = try add("Rider", at: [0, 1, 0], to: &scene), sword = try addSword(in: rider, to: &scene)
        let steps = scene.clips[horse.clip]!.tracks
        scene.clips[rider.clip]?.tracks += steps
        scene = try attach(sword, rider, scene)
        let saddle = try XCTUnwrap(scene.skeletons[horse.rig]?.joints.first)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.attach([rider.id], to: BoneAttachmentMotion.link(horse.rig, saddle.id, in: scene), in: scene, at: .init(clipID: rider.clip, frame: 0))), to: scene)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.letGo([rider.id], in: scene, at: .init(clipID: rider.clip, frame: 14))), to: scene)

        scene = try show(rider.clip, scene)
        let ids = [horse.id, rider.id, sword], made = try copy(ids, in: scene), second = try twin(of: rider, made, from: scene)
        XCTAssertEqual(made.scene.skeletons.count, 4)
        XCTAssertEqual(made.scene.clips.count, scene.clips.count * 2, "A clip that moves two figures is copied once.")
        XCTAssertEqual(made.scene.clips[second.clip]?.name, "Rider.001 Walk")
        for frame in frames {
            for id in ids {
                assertSamePlace(try world(made.copies[id]!, second.clip, frame, made.scene), beside(try world(id, rider.clip, frame, scene)), 1e-6, "\(scene.objects[id]!.name), frame \(frame)")
                assertSamePlace(try world(id, rider.clip, frame, made.scene), try world(id, rider.clip, frame, scene), 1e-12, "first \(scene.objects[id]!.name), frame \(frame)")
            }
        }
        // Both play the one new clip, and go on with it while somebody else is shown.
        let steed = try XCTUnwrap(made.scene.objects[made.copies[horse.id]!]?.kind.meshData?.skinBinding?.skeletonID)
        XCTAssertEqual([steed, second.rig].map { made.scene.skeletons[$0]?.carrier?.clipID }, [second.clip, second.clip])
        XCTAssertEqual([horse.rig, rider.rig].map { made.scene.skeletons[$0]?.carrier?.clipID }, [rider.clip, rider.clip])
        var watched = made.scene
        let guardsman = try add("Guard", at: [9, 0, 0], move: .run, to: &watched)
        for frame in frames {
            for id in ids {
                assertSamePlace(try world(made.copies[id]!, guardsman.clip, frame, watched), try world(made.copies[id]!, second.clip, frame, made.scene), 1e-9, "beside the guard, copy of \(scene.objects[id]!.name), frame \(frame)")
                assertSamePlace(try world(id, guardsman.clip, frame, watched), try world(id, rider.clip, frame, scene), 1e-9, "beside the guard, \(scene.objects[id]!.name), frame \(frame)")
            }
        }
        // The second horse carries its own rider and sword, and needs nothing of the first group.
        let turned = try apply(.setTransform(objectID: made.copies[horse.id]!, transform: Transform(translation: [0, 0, 6], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 90))), to: made.scene)
        for frame in [0, 9] {
            let base = try world(made.copies[horse.id]!, second.clip, frame, turned), first = try world(horse.id, rider.clip, frame, scene)
            for id in [rider.id, sword] { assertSamePlace(try world(made.copies[id]!, second.clip, frame, turned), try base * first.inverse * world(id, rider.clip, frame, scene), 1e-6, "turned, frame \(frame)") }
        }
        let alone = try apply(BoneAttachmentMotion.releasing(.deleteObjects(objectIDs: ids, keepChildren: false), in: made.scene, at: .init(clipID: rider.clip, frame: 0)), to: made.scene)
        for id in ids { assertSamePlace(try world(made.copies[id]!, second.clip, 9, alone), try world(made.copies[id]!, second.clip, 9, made.scene), 1e-9) }
    }

    func testBonesAsTargetsPointToTheCopy() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", at: [1, 0, 2], turn: 40, to: &scene), lamp = SceneObject(name: "Lamp", collectionID: scene.rootCollectionID, transform: Transform(translation: [5, 5, 5]), kind: .empty)
        scene = try apply(.addObject(object: lamp, mesh: nil), to: scene)
        let full = try BoneAttachmentMotion.link(hero.rig, hero.hand, in: scene)
        for link in [full, BoneLink(skeletonID: hero.rig, jointID: hero.hand)] {
            let rule = ObjectConstraint(kind: .copyLocation(targetObjectID: nil, useX: true, useY: true, useZ: true, offset: .zero)).following(link)
            let ruled = try apply(.addConstraint(objectID: lamp.id, constraint: rule), to: scene)
            let both = try copy([hero.id, lamp.id], in: ruled), second = try twin(of: hero, both, from: ruled), light = try XCTUnwrap(both.copies[lamp.id])
            if link.characterID != nil {
                XCTAssertEqual(both.scene.objects[light]?.constraints.first?.targetBone, BoneLink(skeletonID: second.rig, jointID: second.hand, characterID: second.id))
                for frame in frames { XCTAssertLessThan(simd_distance(try world(light, second.clip, frame, both.scene).transformPoint(.zero), try hand(second, frame, both.scene).transformPoint(.zero)), 1e-8) }
            } else {
                XCTAssertEqual(both.scene.objects[light]?.constraints.first?.targetBone, BoneLink(skeletonID: second.rig, jointID: second.hand))
            }
            XCTAssertEqual(both.scene.objects[lamp.id], ruled.objects[lamp.id])
            let alone = try copy([lamp.id], in: ruled)
            XCTAssertEqual(alone.scene.objects[alone.copies[lamp.id]!]?.constraints.first?.targetBone, link)
        }
    }

    /// From another project, and as an asset of the open one.
    func testAKnightWithASwordFromTheLibrary() throws {
        var shop = DocumentSnapshot.makeEmpty()
        let hero = try add("Hero", to: &shop), sword = try addSword(in: hero, to: &shop)
        shop = try apply(.reparentObject(objectID: sword, newParentID: hero.id, preserveWorld: true), to: shop)
        shop = try attach(sword, hero, shop)
        shop = try apply(.changeAttachments(BoneAttachmentMotion.letGo([sword], in: shop, at: .init(clipID: hero.clip, frame: 14))), to: shop)
        let target = AssetTarget(kind: .object, id: hero.id.rawValue)
        func check(_ scene: DocumentSnapshot, _ id: ObjectID, _ was: DocumentSnapshot, line: UInt = #line) throws {
            let blade = try XCTUnwrap(scene.objects.values.first { $0.parentID == id && $0.isAttachedToBone }, line: line), link = try XCTUnwrap(blade.constraints.first?.kind.attachment?.bone, line: line)
            XCTAssertEqual(link.characterID, id, line: line)
            XCTAssertEqual(link.skeletonID, scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID, line: line)
            let clip = try XCTUnwrap(scene.influenceCurves(of: [blade.id]).first?.clipID, line: line)
            XCTAssertNil(was.clips[clip], "The cue is in a clip that came along.", line: line)
            XCTAssertEqual(scene.skeletons[link.skeletonID]?.carrier?.clipID, clip, "It plays that clip by itself.", line: line)
            for frame in frames {
                let shown = try world(id, clip, frame, scene).inverse * world(blade.id, clip, frame, scene)
                assertSamePlace(shown, try world(hero.id, hero.clip, frame, shop).inverse * world(sword, hero.clip, frame, shop), 1e-6, "frame \(frame)", line: line)
            }
        }
        var scene = DocumentSnapshot.makeEmpty()
        for place in [SIMD3<Double>(3, 0, 1), [-2, 0, 4]] {
            let was = scene, added = try AssetImport(target, from: shop, path: "Shop.macpoly", method: .reuse, into: scene, placement: Transform(translation: place, rotation: Quatd(axis: [0, 1, 0], angleDegrees: 50)).matrix)
            scene = try apply(added.command, to: scene)
            try check(scene, try XCTUnwrap(added.objectID), was)
        }
        let again = try AssetImport(target, from: shop, path: "", method: .reuse, into: shop, placement: Transform(translation: [0, 0, 5]).matrix)
        try check(try apply(again.command, to: shop), try XCTUnwrap(again.objectID), shop)
    }
}
