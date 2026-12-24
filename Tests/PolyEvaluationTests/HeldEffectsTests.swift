import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

/// Particles, forces and smoke on things that a character holds, and on things that are painted or made lighter.
final class HeldEffectsTests: XCTestCase {
    private func swing(_ s: HeroScene, _ degrees: Double, name: String = "Swing") -> AnimationClip {
        AnimationClip(name: name, fps: 24, startFrame: 0, endFrame: 24, tracks: [AnimationTrack(target: .jointRotation(s.rig.id, s.arm), keyframes: [
            Keyframe(tick: 0, value: .quat(.fromEulerXYZDegrees([0, 0, -90])), interpolation: .linear),
            Keyframe(tick: TimeClock.frameToTicks(frame: 24, fps: 24), value: .quat(.fromEulerXYZDegrees([0, 0, -90 + degrees])), interpolation: .linear)])])
    }

    /// Sparks that stay where they were born, so that each one shows where the sword was.
    private let sparks = ParticleEmitter(endFrame: 24, rate: 240, speed: .init(0), life: .init(20), size: .init(0.02), gravity: 0, drag: 0, hit: .ignore)

    private func held() throws -> (scene: HeroScene, clip: ClipID) {
        var s = HeroScene()
        try s.attach()
        s.doc.objects[s.sword]?.particles = sparks
        let clip = swing(s, 120)
        s.doc.clips[clip.id] = clip
        s.doc.renderSettings.activeClipID = clip.id
        return (s, clip.id)
    }

    private func place(_ m: simd_double4x4) -> SIMD3<Double> { m.transformPoint(.zero) }

    func testSparksLeaveTheSwordWhereTheHandCarriesIt() throws {
        let (s, clip) = try held()
        let first = place(try s.world(s.sword, clip: clip, frame: 0)), last = place(try s.world(s.sword, clip: clip, frame: 20))
        XCTAssertGreaterThan(simd_distance(first, last), 1.5, "The arm swings")
        let shown = try ParticleStore(budget: 64 << 20).frame(s.doc, clipID: clip, emitter: s.sword, tick: TimeClock.frameToTicks(frame: 20, fps: 24), waits: true)
        let born = ParticleScene.places(shown).values
        XCTAssertGreaterThan(born.count, 150)
        for frame in [0, 7, 13, 19] {
            let back = try s.world(s.sword, clip: clip, frame: frame).inverse
            // The blade is a box of one unit in its own space.
            let near = born.count { simd_reduce_max(simd_abs(back.transformPoint($0))) < 1 }
            XCTAssertGreaterThan(near, 3, "Some were born at frame \(frame)")
        }
    }

    func testParticlesAndBodiesNoticeWhatCarriesTheirEmitterAndForces() throws {
        let made = try held(), clip = made.clip
        var s = made.scene
        let fan = SceneObject(name: "Fan", collectionID: s.doc.rootCollectionID, transform: Transform(translation: [2.3, 1.1, 0.2]), kind: .empty, forceField: ForceField(kind: .attraction, affects: [.rigid]))
        let mesh = MeshHandle.cube(size: .one), box = SceneObject(name: "Box", collectionID: s.doc.rootCollectionID, transform: Transform(translation: [0, 9, 0]), kind: .mesh(.init(meshID: mesh.meshID)), physics: .init(kind: .rigid))
        s.doc.meshes[mesh.meshID] = mesh
        for object in [fan, box] { s.doc.objects[object.id] = object; s.doc.objectOrder.append(object.id); s.doc.collections[s.doc.rootCollectionID]?.objectIDs.append(object.id) }
        try s.attach(fan.id)
        let rig = s.rig.id
        func digests(_ change: (inout DocumentSnapshot) -> Void) throws -> [String] {
            var doc = s.doc
            change(&doc)
            return [try ParticleInputs(doc, clipID: clip, emitter: s.sword).digest(), try PhysicsSetup(doc, sourceClipID: clip).digest()]
        }
        let first = try digests { _ in }
        XCTAssertEqual(first, try digests { _ in })
        let changes: [(String, (inout DocumentSnapshot) -> Void)] = [
            ("the swing", { $0.clips[clip]?.tracks = self.swing(s, 60).tracks }),
            ("the pose of the hips", { $0.skeletons[rig]?.poseOverrides[s.hips] = Transform(translation: [0, 2, 0]) }),
            ("the place of the character", { $0.objects[s.hero]?.transform.translation = [1, 0, 0] })
        ]
        for (name, change) in changes {
            let now = try digests(change)
            XCTAssertNotEqual(now[0], first[0], "Particles notice \(name)")
            XCTAssertNotEqual(now[1], first[1], "Bodies notice \(name)")
        }

        // Bones without a character still carry.
        for id in [s.sword, fan.id] {
            guard case .attachToBone(var attachment)? = s.doc.objects[id]?.constraints.first?.kind else { return XCTFail("It is not held.") }
            attachment.bone.characterID = nil
            s.doc.objects[id]?.constraints[0].kind = .attachToBone(attachment)
        }
        s.doc.objects[s.hero]?.kind = .empty
        let loose = try digests { _ in }, bent = try digests(changes[1].1)
        XCTAssertNotEqual(loose[0], bent[0])
        XCTAssertNotEqual(loose[1], bent[1])

        // Every step of the solver sees the places that the canvas shows.
        let setup = PhysicsSetup(s.doc, sourceClipID: clip)
        XCTAssertTrue(setup.isAnimated(setup.placing))
        var sampler = PhysicsSampler(setup.trimmed(to: setup.placing), clipID: clip)
        for frame in [0, 9, 20] {
            assertSamePlace(try XCTUnwrap(sampler.sample(TimeClock.frameToTicks(frame: frame, fps: 24)).worlds[fan.id]), try s.world(fan.id, clip: clip, frame: frame))
        }
    }

    /// Before the hand takes it, the hold has no influence yet. What the hand does later still counts from the first frame.
    func testParticlesAndBodiesNoticeAHandThatTakesTheirEmitterLater() throws {
        var s = HeroScene()
        let clip = swing(s, 120), sword = s.sword, hero = s.hero, rig = s.rig.id
        s.doc.clips[clip.id] = clip
        s.doc.renderSettings.activeClipID = clip.id
        s.doc.objects[sword]?.particles = sparks
        s.doc.objects[sword]?.physics = .init(kind: .obstacle)
        let mesh = MeshHandle.cube(size: .one), box = SceneObject(name: "Box", collectionID: s.doc.rootCollectionID, transform: Transform(translation: [0, 9, 0]), kind: .mesh(.init(meshID: mesh.meshID)), physics: .init(kind: .rigid))
        s.doc.meshes[mesh.meshID] = mesh
        s.doc.objects[box.id] = box
        s.doc.objectOrder.append(box.id)
        s.doc.collections[s.doc.rootCollectionID]?.objectIDs.append(box.id)
        try s.apply(.changeAttachments(BoneAttachmentMotion.pickUp([sword], with: s.link(s.hand), in: s.doc, at: .init(clipID: clip.id, frame: 8))))
        XCTAssertEqual(s.doc.objects[sword]?.constraints.first?.influence, 0)

        func digests(_ doc: DocumentSnapshot) throws -> [String] {
            [try ParticleInputs(doc, clipID: clip.id, emitter: sword).digest(), try PhysicsSetup(doc, sourceClipID: clip.id).digest()]
        }
        let first = try digests(s.doc)
        var moved = s.doc, bent = s.doc
        moved.objects[hero]?.transform.translation = [1, 0, 0]
        bent.skeletons[rig]?.poseOverrides[s.hips] = Transform(translation: [0, 2, 0])
        for (name, doc) in [("the place of the character", moved), ("the pose of the hips", bent)] {
            for (now, before) in zip(try digests(doc), first) { XCTAssertNotEqual(now, before, name) }
        }
        var sampler = try ParticleInputs(s.doc, clipID: clip.id, emitter: sword).places().sampler
        for frame in [0, 7, 8, 9, 20] {
            assertSamePlace(try XCTUnwrap(sampler.sample(TimeClock.frameToTicks(frame: frame, fps: 24)).worlds[sword]), try s.world(sword, clip: clip.id, frame: frame), 1e-9, "frame \(frame)")
        }
    }

    /// A character that goes on with a clip of its own while another is on show still carries its sparks.
    func testSparksFollowTheOwnClipOfTheCharacter() throws {
        let made = try held(), own = made.clip
        var s = made.scene
        let shot = AnimationClip(name: "Shot", fps: 24, startFrame: 0, endFrame: 24)
        s.doc.clips[shot.id] = shot
        s.doc.renderSettings.activeClipID = shot.id
        let rig = s.rig.id, carrier = RigCarrier(objectID: s.hero, clipID: own)
        s.doc.skeletons[rig]?.carrier = carrier
        let inputs = try ParticleInputs(s.doc, clipID: shot.id, emitter: s.sword)
        var (sampler, isAnimated) = inputs.places()
        XCTAssertTrue(isAnimated)
        for frame in [0, 9, 20] {
            assertSamePlace(try XCTUnwrap(sampler.sample(TimeClock.frameToTicks(frame: frame, fps: 24)).worlds[s.sword]), try s.world(s.sword, clip: shot.id, frame: frame))
        }
        var other = s.doc
        other.clips[own]?.tracks = swing(s, 60).tracks
        XCTAssertNotEqual(try inputs.digest(), try ParticleInputs(other, clipID: shot.id, emitter: s.sword).digest())
    }

    func testSmokeFollowsAnEmitterInAHand() throws {
        let made = try held(), clip = made.clip
        var s = made.scene
        var volume = SceneVolume(kind: .smoke, size: [6, 6, 6])
        volume.simulation = GasSettings(cells: 24, endFrame: 20)
        volume.simulation?.emitters = [GasEmitter(objectID: s.sword)]
        let plume = SceneObject(name: "Plume", collectionID: s.doc.rootCollectionID, transform: Transform(translation: [0, 2, 0]), kind: .empty, volume: volume)
        s.doc.objects[plume.id] = plume
        s.doc.objectOrder.append(plume.id)
        s.doc.collections[s.doc.rootCollectionID]?.objectIDs.append(plume.id)
        func digest(_ change: (inout DocumentSnapshot) -> Void = { _ in }) throws -> String {
            var doc = s.doc
            change(&doc)
            return try VolumeSetup(plume.id, in: doc).digest()
        }
        let first = try digest()
        XCTAssertNotEqual(first, try digest { $0.clips[clip]?.tracks = self.swing(s, 60).tracks })
        XCTAssertNotEqual(first, try digest { $0.skeletons[s.rig.id]?.poseOverrides[s.hips] = Transform(translation: [0, 2, 0]) })
        var shapes = try VolumeShapes(VolumeSetup(plume.id, in: s.doc))
        func middle(_ frame: Int) throws -> SIMD3<Float> {
            let points = try XCTUnwrap(shapes.frame(frame).shapes.first).points
            return points.reduce(SIMD3<Float>.zero) { $0 + SIMD3<Float>($1) } / Float(points.count)
        }
        XCTAssertGreaterThan(simd_distance(try middle(0), try middle(20)), 6, "In cells: 24 of them on 6 metres")
    }

    func testHeldEffectsArePastedOnTheHandOfTheirOwnCopy() throws {
        var s = try held().scene
        // Copying asks that a mesh knows its own ID.
        for (id, mesh) in s.doc.meshes { s.doc.meshes[id] = mesh.clone(withNewID: id) }
        let mesh = MeshHandle.cube(size: .one), drop = SceneObject(name: "Drop", collectionID: s.doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        let fan = SceneObject(name: "Fan", collectionID: s.doc.rootCollectionID, kind: .empty, forceField: ForceField(kind: .wind))
        s.doc.meshes[mesh.meshID] = mesh
        for object in [drop, fan] { s.doc.objects[object.id] = object; s.doc.objectOrder.append(object.id); s.doc.collections[s.doc.rootCollectionID]?.objectIDs.append(object.id) }
        s.doc.objects[s.sword]?.particles?.look = .objects([drop.id])
        try s.attach(fan.id)
        let clip = try s.doc.copyObjects([s.hero, s.sword, fan.id])
        for (name, target) in [("the same project", s.doc), ("another project", DocumentSnapshot.makeEmpty())] {
            let paste = try target.paste(clip), doc = try DocumentReducer.apply(command: paste.command, to: target, selection: SelectionState()).get().snapshot
            let copies = paste.objects.compactMap { doc.objects[$0] }
            let hero = try XCTUnwrap(copies.first { $0.kind.meshData?.skinBinding != nil }, name), sword = try XCTUnwrap(copies.first { $0.particles != nil }, name)
            let wind = try XCTUnwrap(copies.first { $0.forceField != nil }, name), rig = try XCTUnwrap(hero.kind.meshData?.skinBinding?.skeletonID)
            XCTAssertNotEqual(rig, target.skeletons.keys.first, name)
            for object in [sword, wind] {
                let bone = try XCTUnwrap(object.constraints.first?.bone, name)
                XCTAssertEqual(bone.skeletonID, rig, name)
                XCTAssertEqual(doc.bone(bone)?.name, "Hand.R", name)
                XCTAssertEqual(bone.characterID, hero.id, name)
            }
            guard case .objects(let looks)? = sword.particles?.look, let look = looks.first else { return XCTFail("\(name): the look is gone") }
            XCTAssertNotNil(doc.objects[look]?.kind.meshData, name)
            XCTAssertEqual(looks == [drop.id], target.documentID == s.doc.documentID, name)
        }
    }

    // MARK: Painted and lighter shapes

    private let red = SIMD4<Float>(1, 0, 0, 1)

    func testPaintedColorsStayOnParticlesAndPieces() throws {
        var scene = ParticleScene()
        let ball = MeshHandle.uvSphere(radius: 0.5, segments: 16, rings: 8)
        let painted = try ball.addingColorLayer(name: "Color", colors: Array(repeating: red, count: ball.cornerCount))
        let look = try scene.add("Look", painted), tap = try scene.add("Tap", particles: ParticleEmitter(look: .objects([look]), rate: 0, burst: 5, hit: .ignore))
        defer { ParticleStore.shared.forget(scene.doc.documentID) }
        let packet = SceneEvaluator().evaluate(snapshot: scene.doc, clipID: nil, frame: 1)
        let batch = try XCTUnwrap(packet.instanceBatches.first { $0.prototype.objectID == tap })
        XCTAssertTrue(batch.isParticles)
        XCTAssertEqual(batch.placements.count, 5)
        XCTAssertEqual(packet.meshes[batch.prototype.contentKey]?.meshHandle.cornerColors()?.allSatisfy { $0 == red }, true)

        let result = try Shatter.result(scene.doc, object: look, settings: .init(pieces: 4))
        XCTAssertGreaterThanOrEqual(result.meshes.count, 4)
        for mesh in result.meshes {
            let colors = try XCTUnwrap(mesh.cornerColors())
            XCTAssertTrue(colors.contains { simd_distance($0, red) < 1e-5 }, "The outside keeps its paint")
            XCTAssertTrue(colors.contains(.one), "Broken sides are new")
        }
    }

    func testFewerTrianglesLeaveParticlesAndPiecesInPlace() throws {
        var scene = ParticleScene()
        let look = try scene.add("Look", .uvSphere(radius: 0.5, segments: 32, rings: 16)), tap = try scene.add("Tap", particles: ParticleEmitter(look: .objects([look]), burst: 5, hit: .ignore))
        let before = try scene.places(tap, 10)
        try scene.run(scene.doc.triangleBudget(.init(triangles: 200), for: look).command)
        XCTAssertEqual(try scene.places(tap, 10), before, "A lighter look flies the same way")
        XCTAssertEqual(scene.doc.objects[tap]?.particles?.look, .objects([look]))

        let result = try Shatter.result(scene.doc, object: look, settings: .init(pieces: 4))
        try scene.run(.shatter(result))
        let group = try XCTUnwrap(scene.doc.shatterGroups.first), piece = try XCTUnwrap(group.pieces.max { a, b in
            func size(_ id: ObjectID) -> Int { scene.doc.objects[id]?.kind.meshData.flatMap { scene.doc.meshes[$0.meshID] }?.triangleCount ?? 0 }
            return size(a) < size(b)
        })
        let mesh = try XCTUnwrap(scene.doc.objects[piece]?.kind.meshData.flatMap { scene.doc.meshes[$0.meshID] }), physics = scene.doc.objects[piece]?.physics
        let digest = try PhysicsSetup(scene.doc, sourceClipID: nil).digest()
        try scene.run(scene.doc.triangleBudget(.init(triangles: mesh.triangleCount * 3 / 4), for: piece).command)
        XCTAssertEqual(scene.doc.shatterGroups, [group], "It still holds on to the others")
        XCTAssertEqual(scene.doc.objects[piece]?.physics, physics, "and weighs the same")
        let setup = PhysicsSetup(scene.doc, sourceClipID: nil)
        XCTAssertTrue(setup.problems().allSatisfy(\.isWarning), "\(setup.problems())")
        XCTAssertNotEqual(try setup.digest(), digest, "Its new shape collides differently")
    }
}
