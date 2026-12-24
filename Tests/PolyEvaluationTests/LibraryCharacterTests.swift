@testable import PolyCore
import PolyEvaluation
import simd
import XCTest

/// A pose names bones and shapes by their own ids only. Two figures from one library must still move apart.
final class LibraryCharacterTests: XCTestCase {
    private struct Hero {
        var scene = DocumentSnapshot.makeEmpty(name: "Cast")
        let figure = ObjectID(), smile = ShapeKeyID(), flex = ShapeKeyID(), blink = ShapeKeyID()
        let rig: SkeletonID, elbow: JointID
    }

    /// Bones, a held pose, a saved pose, a corrective, a driver and a move, so that every kind of reference has to follow.
    private func hero() throws -> Hero {
        var rig = SkeletonResource.makeTwoBoneRig()
        let elbow = rig.joints[1].id, bent = Transform(translation: [0, 1, 0], rotation: .init(axis: [0, 0, 1], angleDegrees: 80))
        rig.poseOverrides[elbow] = bent
        _ = try rig.capturePose(name: "Bent")
        rig.poseOverrides[elbow] = Transform(translation: [0, 1, 0], rotation: .init(axis: [0, 0, 1], angleDegrees: 15))
        var hero = Hero(rig: rig.id, elbow: elbow)
        rig.rigAuthoring?.correctives = [RigCorrective(shapeKeyID: hero.flex, jointID: elbow, rotation: bent.rotation)]
        let mesh = MeshHandle.cube(), corner = try XCTUnwrap(mesh.vertices.first).id
        let data = MeshObjectData(meshID: mesh.meshID,
                                  skinBinding: .computeAutomaticWeights(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig),
                                  shapeKeys: [ShapeKey(id: hero.smile, name: "Smile", vertexDeltas: [corner: [0, 1, 0]]),
                                              ShapeKey(id: hero.flex, name: "Flex", vertexDeltas: [corner: [1, 0, 0]]),
                                              ShapeKey(id: hero.blink, name: "Blink", vertexDeltas: [corner: [0, 0, 1]])])
        hero.scene.skeletons[rig.id] = rig
        hero.scene.meshes[mesh.meshID] = mesh
        hero.scene.objects[hero.figure] = SceneObject(id: hero.figure, name: "Hero", collectionID: hero.scene.rootCollectionID, kind: .mesh(data))
        hero.scene.objectOrder = [hero.figure]
        let home = hero.scene.rootCollectionID, figure = hero.figure
        hero.scene.collections[home]?.objectIDs = [figure]
        func keys(_ from: KeyframeValue, _ to: KeyframeValue) -> [Keyframe] {
            [Keyframe(tick: 0, value: from), Keyframe(tick: TimeClock.frameToTicks(frame: 24, fps: 24), value: to)]
        }
        let clip = AnimationClip(name: "Wave", tracks: [
            AnimationTrack(target: .jointRotation(rig.id, elbow), keyframes: keys(.quat(.identity), .quat(bent.rotation))),
            AnimationTrack(target: .shapeKeyWeight(hero.figure, hero.smile), keyframes: keys(.scalar(0), .scalar(1)))
        ])
        hero.scene.clips[clip.id] = clip
        hero.scene.propertyAnimation = PropertyAnimation(drivers: [
            PropertyDriver(target: AnimatedPath(hero.figure.rawValue, .shapeWeight, element: hero.blink.rawValue), expression: "bend / 2",
                           variables: ["bend": AnimatedPath(rig.id.rawValue, .jointAngle, element: elbow.rawValue)])
        ])
        return hero
    }

    private func applied(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func bring(_ hero: Hero, _ method: AssetMethod, into scene: DocumentSnapshot) throws -> (scene: DocumentSnapshot, id: ObjectID) {
        let result = try AssetImport(.object(hero.figure), from: hero.scene, path: "Cast.macpoly", method: method, into: scene)
        return (try applied(result.command, to: scene), try XCTUnwrap(result.objectID))
    }

    private func rig(of id: ObjectID, in scene: DocumentSnapshot) throws -> SkeletonResource {
        try XCTUnwrap(scene.objects[id]?.kind.meshData?.skinBinding.flatMap { scene.skeletons[$0.skeletonID] })
    }

    /// The bend of the elbow and the shape weights, as they reach the screen.
    private func look(_ id: ObjectID, in scene: DocumentSnapshot, clip: ClipID?, frame: Int) throws -> [Double] {
        let rig = try rig(of: id, in: scene), pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: clip, frame: frame)
        let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose)
        XCTAssertNil(solved.failure)
        let hand = try XCTUnwrap(solved.jointWorldMatrices[rig.joints[2].id]).columns.3
        let shapes = try XCTUnwrap(scene.objects[id]?.kind.meshData).shapeKeys
        return [hand.x, hand.y] + SkinningEvaluator.correctedWeights(shapeKeys: shapes, skeleton: rig, evaluated: solved, pose: pose)
    }

    private func clip(of id: ObjectID, in scene: DocumentSnapshot) throws -> ClipID {
        try XCTUnwrap(scene.clips.values.first { $0.tracks.contains { $0.target.objectID == id } }).id
    }

    private func assertClose(_ a: [Double], _ b: [Double], _ note: String = "", line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, line: line)
        for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: 1e-9, note, line: line) }
    }

    func testTheSameCharacterTwiceMovesApart() throws {
        let hero = try hero(), own = try XCTUnwrap(hero.scene.clips.keys.first)
        for (one, two) in [(AssetMethod.reuse, AssetMethod.reuse), (.append, .append), (.link, .append), (.link, .reuse)] {
            let note = "\(one), \(two)"
            let (start, first) = try bring(hero, one, into: .makeEmpty(name: "Set"))
            let (scene, second) = try bring(hero, two, into: start)
            let ours = try rig(of: first, in: scene), theirs = try rig(of: second, in: scene)
            XCTAssertNotEqual(ours.id, theirs.id, note)
            XCTAssertTrue(Set(ours.joints.map(\.id)).isDisjoint(with: theirs.joints.map(\.id)), note)
            let shapes = [first, second].map { Set(scene.objects[$0]?.kind.meshData?.shapeKeys.map(\.id) ?? []) }
            XCTAssertTrue(shapes[0].isDisjoint(with: shapes[1]), note)
            for (moving, still) in [(first, second), (second, first)] {
                let wave = try clip(of: moving, in: scene)
                for frame in [0, 12, 24] {
                    assertClose(try look(moving, in: scene, clip: wave, frame: frame), try look(hero.figure, in: hero.scene, clip: own, frame: frame), note)
                    assertClose(try look(still, in: scene, clip: wave, frame: frame), try look(hero.figure, in: hero.scene, clip: nil, frame: 0), note)
                }
            }
            // The saved pose bends the new bones.
            var posed = theirs
            try posed.applyPose(XCTUnwrap(posed.rigAuthoring?.poses.first).id)
            XCTAssertNotNil(posed.poseOverrides[theirs.joints[1].id], note)
        }
    }

    /// A second link, and an asset of the open project itself, are made from the character that is already here.
    func testACharacterThatIsAlreadyHereMovesApartFromItsCopy() throws {
        let empty = DocumentSnapshot.makeEmpty(name: "Cast"), id = ObjectID()
        let made = try empty.characterCommand(.init(), name: "Hero", objectID: id, at: .zero, turn: 0, moves: .init(moves: [.attack]))
        let cast = try applied(made.command, to: empty)
        func add(_ method: AssetMethod, to scene: DocumentSnapshot) throws -> (DocumentSnapshot, ObjectID) {
            let result = try AssetImport(.object(id), from: cast, path: "Cast.macpoly", method: method, into: scene)
            return (try applied(result.command, to: scene), try XCTUnwrap(result.objectID))
        }
        let (start, linked) = try add(.link, to: .makeEmpty(name: "Set"))
        for (note, first, (scene, second)) in [("linked twice", linked, try add(.link, to: start)), ("in its own project", id, try add(.reuse, to: cast))] {
            XCTAssertNotEqual(first, second, note)
            let ours = try rig(of: first, in: scene), theirs = try rig(of: second, in: scene)
            XCTAssertNotEqual(ours.id, theirs.id, note)
            XCTAssertTrue(Set(ours.joints.map(\.id)).isDisjoint(with: theirs.joints.map(\.id)), note)
            XCTAssertEqual(theirs.carrier?.objectID, second, note)
        }
    }

    /// Only what changes the place of a model puts it below an empty, or keeps it from being placed again in its own project.
    func testADrivenSmileDoesNotCountAsMoving() throws {
        var hero = try hero()
        XCTAssertEqual(try AssetExtract(.object(hero.figure), from: hero.scene).root, hero.figure)
        XCTAssertNoThrow(try AssetImport(.object(hero.figure), from: hero.scene, path: "", method: .reuse, into: hero.scene))
        let push = PropertyDriver(target: AnimatedPath(hero.figure.rawValue, .locationX), expression: "1", variables: [:])
        hero.scene.propertyAnimation?.drivers.append(push)
        XCTAssertNotEqual(try AssetExtract(.object(hero.figure), from: hero.scene).root, hero.figure)
        XCTAssertThrowsError(try AssetImport(.object(hero.figure), from: hero.scene, path: "", method: .reuse, into: hero.scene))
    }

    /// The armature waits for the mesh that was cut. Its bones, correctives and drivers still fit when the mesh comes back.
    func testACharacterThatWasCutComesBackOntoItsBones() throws {
        let hero = try hero()
        var scene = hero.scene
        scene.skeletons[hero.rig]?.poseOverrides[hero.elbow] = Transform(translation: [0, 1, 0], rotation: .init(axis: [0, 0, 1], angleDegrees: 80))
        let before = try look(hero.figure, in: scene, clip: nil, frame: 0)
        XCTAssertGreaterThan(before[3], 0.5, "The corrective is at work")
        XCTAssertGreaterThan(abs(before[4]), 0.1, "The driver is at work")
        let clip = try scene.copyObjects([hero.figure]), left = try applied(scene.cutObjects([hero.figure]), to: scene)
        let paste = try left.paste(clip), back = try applied(paste.command, to: left), id = try XCTUnwrap(paste.objects.first)
        XCTAssertEqual(try rig(of: id, in: back).id, hero.rig)
        assertClose(try look(id, in: back, clip: nil, frame: 0), before)
    }

    func testALinkedCharacterStillUpdatesWithoutQuestions() throws {
        var hero = try hero()
        var (scene, id) = try bring(hero, .link, into: .makeEmpty(name: "Set"))
        let link = try XCTUnwrap(scene.libraryLinks.first), bones = try rig(of: id, in: scene).joints.map(\.id)
        try change(&hero, &scene, id)
        let plan = try LibraryService.prepare(.resync(link.id), source: hero.scene, path: "Cast.macpoly", destination: scene)
        XCTAssertEqual(plan.conflicts.map(\.field), [])
        try checkUpdate(try applied(plan.command(), to: scene), id, bones: bones)
    }

    /// Links from earlier versions carry the bones and shapes of the library itself, and whatever was animated here refers to those.
    func testALinkFromBeforeKeepsTheBonesItHas() throws {
        var hero = try hero()
        var (scene, id) = try bring(hero, .link, into: .makeEmpty(name: "Set"))
        let link = try XCTUnwrap(scene.libraryLinks.first), source = try XCTUnwrap(hero.scene.skeletons[hero.rig])
        var names = Dictionary(uniqueKeysWithValues: zip(try rig(of: id, in: scene).joints, source.joints).map { ($0.id.uuidString, $1.id.uuidString) })
        for (new, old) in zip(scene.objects[id]!.kind.meshData!.shapeKeys, [hero.smile, hero.flex, hero.blink]) { names[new.id.uuidString] = old.uuidString }
        func old<T: Codable>(_ value: T) throws -> T {
            var text = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
            // Paths of animated values write the same identities in capitals.
            for (from, to) in names { text = text.replacingOccurrences(of: from, with: to, options: .caseInsensitive) }
            return try JSONDecoder().decode(T.self, from: Data(text.utf8))
        }
        scene.skeletons = try scene.skeletons.mapValues(old)
        scene.clips = try scene.clips.mapValues(old)
        scene.objects = try scene.objects.mapValues(old)
        scene.propertyAnimation = try scene.propertyAnimation.map(old)
        // The first update writes the baseline that an earlier version would have written.
        scene = try applied(LibraryService.prepare(.resync(link.id), source: hero.scene, path: "Cast.macpoly", destination: scene).command(), to: scene)
        XCTAssertEqual(try rig(of: id, in: scene).joints.map(\.id), source.joints.map(\.id))

        try change(&hero, &scene, id)
        let plan = try LibraryService.prepare(.resync(link.id), source: hero.scene, path: "Cast.macpoly", destination: scene)
        XCTAssertEqual(plan.conflicts.map(\.field), [])
        try checkUpdate(try applied(plan.command(), to: scene), id, bones: source.joints.map(\.id))

        // A new copy beside it still gets bones of its own.
        let (both, second) = try bring(hero, .append, into: scene)
        XCTAssertTrue(Set(try rig(of: second, in: both).joints.map(\.id)).isDisjoint(with: source.joints.map(\.id)))
    }

    /// The library renames the armature and slows the wave. Here the elbow is bent by hand.
    private func change(_ hero: inout Hero, _ scene: inout DocumentSnapshot, _ id: ObjectID) throws {
        hero.scene.generation += 1
        hero.scene.skeletons[hero.rig]?.name = "Hero Bones"
        for clip in hero.scene.clips.keys { hero.scene.clips[clip]?.endFrame = 95 }
        let rig = try rig(of: id, in: scene)
        scene.skeletons[rig.id]?.poseOverrides[rig.joints[1].id] = Transform(translation: [0, 1, 0], rotation: .init(axis: [0, 0, 1], angleDegrees: 40))
    }

    private func checkUpdate(_ scene: DocumentSnapshot, _ id: ObjectID, bones: [JointID]) throws {
        let rig = try rig(of: id, in: scene)
        XCTAssertEqual(rig.name, "Hero Bones")
        XCTAssertEqual(rig.joints.map(\.id), bones)
        XCTAssertEqual(Set(rig.poseOverrides.keys), [bones[1]])
        XCTAssertLessThan(try XCTUnwrap(rig.poseOverrides[bones[1]]).rotation.angularDistanceRadians(to: .init(axis: [0, 0, 1], angleDegrees: 40)), 1e-9)
        let wave = try clip(of: id, in: scene)
        XCTAssertEqual(scene.clips[wave]?.endFrame, 95)
        XCTAssertEqual(try look(id, in: scene, clip: wave, frame: 24)[2], 1, accuracy: 1e-9)
    }
}
