import XCTest
import simd
@testable import PolyCore
import PolyAutomation
@testable import PolyEvaluation

/// Held objects while many objects change at once, and while rows move in the scene list.
final class EditManyAttachmentTests: XCTestCase {
    /// A hero with a sword in the hand and a dagger on the hips, a turned and enlarged crate, and a second collection.
    private struct Stage {
        var s = HeroScene()
        let dagger = ObjectID(), crate = ObjectID(), props = CollectionID()
        let clip: ClipID

        init() throws {
            var walk = AnimationClip(name: "Walk", startFrame: 0, endFrame: 48)
            let rest = s.rig.joints[1].restLocalTransform
            walk.tracks = [AnimationTrack(target: .jointRotation(s.rig.id, s.arm), keyframes: [
                Keyframe(tick: 0, value: .quat(rest.rotation)), Keyframe(tick: walk.tick(atFrame: 48), value: .quat(rest.rotation * .fromEulerXYZDegrees([30, 60, 40])))])]
            clip = walk.id
            s.doc.clips[clip] = walk
            s.doc.renderSettings.activeClipID = clip
            let home = s.doc.rootCollectionID
            func add(_ id: ObjectID, _ name: String, _ place: Transform) throws { try s.apply(.addObject(object: SceneObject(id: id, name: name, collectionID: home, transform: place, kind: .empty))) }
            try add(dagger, "Dagger", Transform(translation: [0.2, 1.3, 0.4], rotation: .fromEulerXYZDegrees([5, 70, 0])))
            try add(crate, "Crate", Transform(translation: [3, 0, -1], rotation: .fromEulerXYZDegrees([20, 50, 10]), scale: [2, 2, 2]))
            try s.apply(.createCollection(name: "Props", parentID: home, id: props))
            try s.attach(at: moment(0))
            try s.attach(dagger, to: s.hips, at: moment(0))
        }

        func moment(_ frame: Int) -> BoneAttachmentMotion.Moment { .init(clipID: clip, frame: frame) }
        func places(_ id: ObjectID) throws -> [simd_double4x4] { try [0, 11, 30, 48].map { try s.world(id, clip: clip, frame: $0) } }
        /// Where an object stands without its bone.
        func loose(_ id: ObjectID) throws -> simd_double4x4 {
            var free = s
            for index in free.doc.objects[id]!.constraints.indices { free.doc.objects[id]!.constraints[index].enabled = false }
            return try free.world(id, clip: clip, frame: 11)
        }
        func frames(_ ids: [ObjectID], _ frame: Int) -> [ObjectID: simd_double4x4] { BoneAttachmentMotion.frames(of: ids, in: s.doc, at: moment(frame)) }
    }

    func testRowsOfHeldObjectsMoveWithoutLosingTheirGrip() throws {
        let first = try Stage(), both = [first.s.sword, first.dagger]
        let under: [(String, DocumentCommand)] = [
            ("under a crate", .arrangeScene(items: both.map { .object($0) }, place: .inside(.object(first.crate)))),
            ("under the hero", .arrangeScene(items: both.map { .object($0) }, place: .inside(.object(first.s.hero)))),
            ("into a collection", .arrangeScene(items: both.map { .object($0) }, place: .inside(.collection(first.props)))),
            ("parent menu", .batch(commands: both.map { .reparentObject(objectID: $0, newParentID: first.crate, preserveWorld: true) }, label: "Parent"))
        ]
        for (name, command) in under {
            var stage = first
            let history = TransactionHistory(initialSnapshot: first.s.doc)
            if case .failed(let error) = history.commit(command: command) { throw error }
            XCTAssertEqual(history.undoCount, 1, name)
            stage.s.doc = history.currentSnapshot
            for id in both {
                for (now, before) in zip(try stage.places(id), try first.places(id)) { assertSamePlace(now, before, 1e-9, name) }
                assertSamePlace(try stage.loose(id), try first.loose(id), 1e-9, "\(name): and it would lie where it lay")
                XCTAssertNotNil(BoneAttachmentMotion.holder(of: id, in: stage.s.doc, at: stage.moment(11)), name)
            }
            // Out again. Numbers may round, places stay.
            try stage.s.apply(.arrangeScene(items: both.map { .object($0) }, place: .inside(.collection(stage.s.doc.rootCollectionID))))
            for id in both { for (now, before) in zip(try stage.places(id), try first.places(id)) { assertSamePlace(now, before, 1e-9, "\(name), and back") } }
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), first.s.doc.semanticHash(), name)
        }
    }

    func testRowsThatCannotMoveSayWhy() throws {
        var stage = try Stage()
        XCTAssertThrowsError(try stage.s.doc.arranging([.object(stage.s.hero)], at: .inside(.object(stage.s.sword))), "While the row is dragged, not only after.") {
            XCTAssertTrue($0.localizedDescription.contains("“Hero”") && $0.localizedDescription.contains("“Sword”"), $0.localizedDescription)
        }
        let history = TransactionHistory(initialSnapshot: stage.s.doc)
        func step(_ change: BoneAttachmentChange) throws {
            let count = history.undoCount
            if case .failed(let error) = history.commit(command: .changeAttachments(change)) { throw error }
            XCTAssertEqual(history.undoCount, count + 1, "Several objects at once are one step.")
            stage.s.doc = history.currentSnapshot
        }
        let both = [stage.s.sword, stage.dagger]
        try step(BoneAttachmentMotion.letGo(both, in: stage.s.doc, at: stage.moment(20)))
        try step(BoneAttachmentMotion.pickUp(both, with: stage.s.link(stage.s.hand), in: stage.s.doc, at: stage.moment(30)))
        let before = try both.map { try stage.places($0) }
        for command in [DocumentCommand.arrangeScene(items: [.object(stage.s.sword)], place: .inside(.object(stage.crate))), .reparentObject(objectID: stage.s.sword, newParentID: stage.crate, preserveWorld: true)] {
            XCTAssertThrowsError(try stage.s.apply(command)) { XCTAssertTrue($0.localizedDescription.contains("“Sword” has keys for its place"), $0.localizedDescription) }
        }
        // Without another parent it goes anywhere in the list.
        try stage.s.apply(.arrangeScene(items: both.map { .object($0) }, place: .inside(.collection(stage.props))))
        XCTAssertEqual(stage.s.doc.objects[stage.dagger]?.collectionID, stage.props)
        for (id, old) in zip(both, before) { for (now, then) in zip(try stage.places(id), old) { assertSamePlace(now, then, 1e-9) } }
    }

    func testNumbersInTheWorldReachSeveralHeldObjects() throws {
        let stage = try Stage(), both = [stage.s.sword, stage.dagger], frame = 30
        for id in both {
            let shown = try TransformFields(snapshot: stage.s.doc, object: stage.s.doc.objects[id]!, world: true, frame: stage.frames([id], frame)[id])
            let real = try stage.s.world(id, clip: stage.clip, frame: frame)
            XCTAssertEqual(try XCTUnwrap(Double(shown.position.y)), real.columns.3.y, accuracy: 1e-4)
        }
        // Alone, and with the hero that holds them.
        for ids in [both, both + [stage.s.hero], [stage.s.hero] + both] {
            var next = stage
            let frames = stage.frames(ids, frame), old = try Dictionary(uniqueKeysWithValues: ids.map { ($0, try stage.s.world($0, clip: stage.clip, frame: frame).columns.3) })
            XCTAssertEqual(Set(frames.keys), Set(both))
            var cells = try SharedTransformFields(scene: stage.s.doc, objects: ids, world: true, frames: frames)
            cells[.position, 0] = "1.5"
            try next.s.apply(.transformObjects(transforms: cells.transforms(in: stage.s.doc) { BoneAttachmentMotion.frames(of: $1, in: $0, movedFrom: stage.s.doc, at: stage.moment(frame)) }, label: "Move"))
            // Only x was typed. The hand of this rig does not simply shift with its hero, so it takes y and z of the swords along.
            var led = stage
            if ids.contains(stage.s.hero) { led.s.doc.objects[stage.s.hero]!.transform = next.s.doc.objects[stage.s.hero]!.transform }
            for id in ids {
                let place = try next.s.world(id, clip: stage.clip, frame: frame).columns.3, carried = try led.s.world(id, clip: stage.clip, frame: frame).columns.3
                XCTAssertEqual(place.x, 1.5, accuracy: 1e-9, "\(ids.count) \(next.s.doc.objects[id]!.name)")
                XCTAssertEqual(place.y, carried.y, accuracy: 1e-9)
                XCTAssertEqual(place.z, carried.z, accuracy: 1e-9)
                if !ids.contains(stage.s.hero) { XCTAssertLessThan(simd_distance(carried, old[id]!), 1e-9) }
            }
        }
        // Its own numbers move each one on its bone.
        var next = stage, cells = try SharedTransformFields(scene: stage.s.doc, objects: both, world: false)
        cells[.scale, 1] = "2"
        try next.s.apply(.transformObjects(transforms: cells.transforms(in: stage.s.doc), label: "Scale"))
        for id in both {
            XCTAssertEqual(simd_length(try next.s.world(id, clip: stage.clip, frame: frame).columns.1), 2, accuracy: 1e-9)
            XCTAssertEqual(next.s.doc.objects[id]?.constraints, stage.s.doc.objects[id]?.constraints)
        }
    }

    /// A character that takes its bones along shifts as one piece: x was typed, so y and z stay.
    func testNumbersInTheWorldMoveACharacterWithItsSword() throws {
        let id = ObjectID(), empty = DocumentSnapshot.makeEmpty()
        let made = try empty.characterCommand(.init(), name: "Hero", objectID: id, at: [2, 0, -1], turn: 65, moves: .init(moves: [.walk]))
        func apply(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: SelectionState()).get().snapshot }
        var scene = try apply(made.command, empty)
        let clip = made.moves[0].clipID, moment = BoneAttachmentMotion.Moment(clipID: clip, frame: 7), grip = try XCTUnwrap(scene.weaponGrip(skeletonID: made.skeletonID))
        let hand = try XCTUnwrap(scene.skeletons[made.skeletonID]?.joints.first { $0.name == grip.bone }?.id)
        let sword = SceneObject(name: "Sword", collectionID: scene.rootCollectionID, transform: Transform(translation: grip.position, rotation: .fromEulerXYZDegrees([20, 30, 40])), kind: .empty)
        scene = try apply(.addObject(object: sword), scene)
        scene = try apply(.changeAttachments(BoneAttachmentMotion.attach([sword.id], to: BoneAttachmentMotion.link(made.skeletonID, hand, in: scene), in: scene, at: moment)), scene)
        func world(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> simd_double4x4 { try XCTUnwrap(SceneEvaluator().evaluate(snapshot: scene, clipID: clip, frame: 7).worldMatrices[id]) }
        for ids in [[sword.id], [id, sword.id], [sword.id, id]] {
            var cells = try SharedTransformFields(scene: scene, objects: ids, world: true, frames: BoneAttachmentMotion.frames(of: ids, in: scene, at: moment))
            cells[.position, 0] = "1.5"
            let next = try apply(.transformObjects(transforms: cells.transforms(in: scene) { BoneAttachmentMotion.frames(of: $1, in: $0, movedFrom: scene, at: moment) }, label: "Move"), scene)
            for id in ids {
                var wanted = try world(id, scene)
                wanted.columns.3.x = 1.5
                assertSamePlace(try world(id, next), wanted, 1e-9, "\(ids.count)")
            }
        }
    }

    func testScriptsPlaceHeldObjectsOnTheirBones() throws {
        let stage = try Stage(), both = [stage.s.sword, stage.dagger]
        func plan(_ settings: [String: Any]) throws -> AutomationPlan {
            let command: [String: Any] = ["op": "objects.set", "ids": both.map(\.uuidString), "part": "place", "settings": settings]
            return try AutomationRegistry.prepare(JSONSerialization.data(withJSONObject: ["version": 1, "commands": [command]] as [String: Any]), snapshot: stage.s.doc)
        }
        XCTAssertThrowsError(try plan(["positionX": 1, "world": true])) { XCTAssertTrue($0.localizedDescription.contains("a bone holds “Sword”"), $0.localizedDescription) }
        var next = stage
        try next.s.apply(XCTUnwrap(plan(["positionX": 1]).command))
        for id in both { XCTAssertEqual(next.s.doc.objects[id]?.transform.translation.x, 1) }
    }
}
