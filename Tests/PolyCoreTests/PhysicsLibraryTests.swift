@testable import PolyCore
import XCTest
import simd

final class PhysicsLibraryTests: XCTestCase {
    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    private func id(_ name: String, in doc: DocumentSnapshot) throws -> ObjectID {
        try XCTUnwrap(doc.objects.values.first { $0.name == name }?.id, name)
    }

    private func boxes(_ names: [String], in start: DocumentSnapshot = .makeEmpty()) throws -> DocumentSnapshot {
        try names.reduce(start) { doc, name in
            let mesh = MeshHandle.cube()
            return try run(doc, .addObject(object: SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID))), mesh: mesh))
        }
    }

    private func bake(_ doc: DocumentSnapshot, _ name: String, lift: Double = 1, clip: ClipID = ClipID()) throws -> PhysicsBake {
        let id = try id(name, in: doc), mesh = doc.meshes[doc.objects[id]!.kind.meshData!.meshID]!
        let rest = mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
        let motion = try MeshMotion(mesh: mesh, fps: 24, startFrame: 0, frames: [rest, rest.map { $0 + [0, lift, 0] }])
        return PhysicsBake(clip: AnimationClip(id: clip, name: "Physics", endFrame: 1), inputs: "\(lift)", motions: [id: motion])
    }

    /// A flag held by a pole, a door on a hinge at the pole, and a solved run.
    private func library(solved: Bool = true) throws -> DocumentSnapshot {
        var doc = try boxes(["Flag", "Pole", "Door"])
        let flag = try id("Flag", in: doc), pole = try id("Pole", in: doc), door = try id("Door", in: doc)
        doc = try run(doc, .setObjectPhysics(settings: [
            flag: ObjectPhysics(kind: .cloth, mass: 0.2, fabric: .init(pinnedVertexIDs: [doc.meshes.values.first!.vertices[0].id], pinTarget: pole)),
            door: ObjectPhysics(mass: 7)]))
        doc = try run(doc, .setScenePhysics(world: .init(gravity: [0, -1.6, 0]), joints: [PhysicsJoint(name: "Hinge", kind: .hinge, first: door, second: pole)]))
        return solved ? try run(doc, .setPhysicsResult(try bake(doc, "Flag"))) : doc
    }

    private func add(_ mode: LibraryImport, _ source: DocumentSnapshot, to shot: DocumentSnapshot,
                     take: LibraryResolution? = nil) throws -> (doc: DocumentSnapshot, plan: LibraryPlan) {
        var plan = try LibraryService.prepare(mode, source: source, path: "/library.macpoly", destination: shot)
        if let take {
            XCTAssertFalse(plan.conflicts.isEmpty)
            plan = try LibraryService.prepare(mode, source: source, path: "/library.macpoly", destination: shot,
                                              resolutions: Dictionary(uniqueKeysWithValues: plan.conflicts.map { ($0.id, take) }))
        }
        return (try run(shot, plan.command()), plan)
    }

    func testAppendedPhysicsPointsAtItsOwnCopies() throws {
        var source = try library(solved: false)
        var rope = try XCTUnwrap(source.physics?.joints.first)
        (rope.name, rope.kind, rope.position, rope.secondPosition) = ("Rope", .distance, [0, 0.5, 0], [0.1, -0.25, 2])
        source = try run(source, .setScenePhysics(world: source.physics!.world, joints: [rope]))
        source = try run(source, .setPhysicsResult(try bake(source, "Flag")))
        let (one, plan) = try add(.append, source, to: .makeEmpty())
        XCTAssertEqual(plan.notes, [])
        let flag = try id("Flag", in: one), pole = try id("Pole", in: one), door = try id("Door", in: one)
        XCTAssertNil(source.objects[flag])
        XCTAssertEqual(one.objects[flag]?.physics?.fabric.pinTarget, pole)
        XCTAssertEqual(one.objects[door]?.physics?.mass, 7)
        XCTAssertEqual(one.physics?.world, source.physics?.world)
        let joint = try XCTUnwrap(one.physics?.joints.first)
        XCTAssertEqual([joint.first, joint.second], [door, pole])
        // Attachment points are local to their objects, so they arrive unchanged.
        XCTAssertEqual([joint.position, joint.secondPosition], [[0, 0.5, 0], [0.1, -0.25, 2]])
        XCTAssertNotEqual(joint.id, source.physics?.joints[0].id)
        // The solved motion plays with the copied action.
        let clip = try XCTUnwrap(one.physics?.result?.clipID)
        XCTAssertNotNil(one.clips[clip])
        XCTAssertNotEqual(clip, source.physics?.result?.clipID)
        XCTAssertEqual(one.meshMotion(for: flag, clipID: clip), source.meshMotions.values.first)
        let mesh = try XCTUnwrap(one.meshes[one.objects[flag]!.kind.meshData!.meshID])
        XCTAssertEqual(one.meshMotions[flag]?.matches(mesh), true)

        // A second copy cannot bring a second result, and says so.
        let (two, second) = try add(.append, source, to: one)
        XCTAssertEqual(second.notes.count, 1)
        XCTAssertTrue(second.notes[0].contains("‘Flag’"), second.notes[0])
        XCTAssertEqual(two.physics?.joints.count, 2)
        XCTAssertEqual(Set(two.physics!.joints.map(\.id)).count, 2)
        XCTAssertEqual(two.physics?.joints[0], joint)
        XCTAssertEqual(two.physics?.result, one.physics?.result)
        XCTAssertEqual(two.meshMotions, one.meshMotions)
        XCTAssertEqual(two.clips.count, 2)
        XCTAssertNoThrow(try two.validatePhysics())
    }

    func testShotKeepsItsWorldAndResult() throws {
        var shot = try boxes(["Curtain"])
        shot = try run(shot, .setScenePhysics(world: .init(wind: [3, 0, 0]), joints: []))
        shot = try run(shot, .setPhysicsResult(try bake(shot, "Curtain")))
        let (next, plan) = try add(.append, library(), to: shot)
        XCTAssertEqual(plan.notes.count, 2, "\(plan.notes)")
        XCTAssertEqual(next.physics?.world, shot.physics?.world)
        XCTAssertEqual(next.physics?.result, shot.physics?.result)
        XCTAssertEqual(next.meshMotions, shot.meshMotions)
        XCTAssertEqual(next.physics?.joints.map(\.name), ["Hinge"])
    }

    func testResyncFollowsTheLibraryAndKeepsLocalChanges() throws {
        var source = try library()
        var (shot, _) = try add(.link, source, to: .makeEmpty())
        let link = shot.libraryLinks[0].id
        let own = PhysicsJoint(name: "Own", kind: .fixed, first: try id("Curtain", in: { shot = try boxes(["Curtain"], in: shot); return shot }()))
        shot = try run(shot, .setScenePhysics(world: shot.physics!.world, joints: [own] + shot.physics!.joints))
        XCTAssertEqual(try add(.resync(link), source, to: shot).doc.semanticHash(), shot.semanticHash(), "Nothing changed upstream.")

        source = try run(source, .setObjectPhysics(settings: [id("Door", in: source): ObjectPhysics(mass: 9)]))
        var joints = source.physics!.joints
        joints[0].upperLimit = 1
        source = try run(source, .setScenePhysics(world: source.physics!.world, joints: joints))
        source = try run(source, .setPhysicsResult(try bake(source, "Flag", lift: 2, clip: source.physics!.result!.clipID)))
        shot = try add(.resync(link), source, to: shot).doc
        XCTAssertEqual(shot.objects[try id("Door", in: shot)]?.physics?.mass, 9)
        XCTAssertEqual(shot.physics?.joints.map(\.name), ["Own", "Hinge"])
        XCTAssertEqual(shot.physics?.joints[1].upperLimit, 1)
        XCTAssertEqual(shot.physics?.result?.inputs, "2.0")
        XCTAssertEqual(shot.meshMotions.values.first, source.meshMotions.values.first)

        // A local run and a local mass survive an update that does not touch them.
        shot = try run(shot, .setPhysicsResult(try bake(shot, "Flag", lift: 5, clip: shot.physics!.result!.clipID)))
        shot = try run(shot, .setObjectPhysics(settings: [id("Door", in: shot): ObjectPhysics(mass: 11)]))
        XCTAssertEqual(try add(.resync(link), source, to: shot).doc.semanticHash(), shot.semanticHash())
        source = try run(source, .setObjectPhysics(settings: [id("Door", in: source): ObjectPhysics(mass: 10)]))
        let plan = try LibraryService.prepare(.resync(link), source: source, path: "/library.macpoly", destination: shot)
        XCTAssertEqual(plan.conflicts.map(\.field), ["physics"])
        XCTAssertEqual(try add(.resync(link), source, to: shot, take: .upstream).doc.objects[try id("Door", in: shot)]?.physics?.mass, 10)
        // Solving again under a new action takes the result out of the library's hands.
        let mine = try run(shot, .setPhysicsResult(try bake(shot, "Flag", lift: 6)))
        XCTAssertEqual(try add(.resync(link), source, to: mine, take: .local).doc.physics?.result, mine.physics?.result)
        // A library that wrote its new run under another action asks about the removed one, then brings the new run.
        source = try run(source, .setPhysicsResult(try bake(source, "Flag", lift: 3)))
        let (last, _) = try add(.resync(link), source, to: shot, take: .upstream)
        XCTAssertEqual(last.clips.count, 1)
        XCTAssertEqual(last.renderSettings.activeClipID, last.physics?.result?.clipID, "The shot played the old run.")
        XCTAssertEqual(last.physics?.result?.inputs, "3.0")
        XCTAssertEqual(last.meshMotions.values.first, source.meshMotions.values.first)
    }

    func testMissingObjectsAreDroppedWithANote() throws {
        var source = try library(solved: false)
        var (shot, _) = try add(.link, source, to: .makeEmpty())
        let link = shot.libraryLinks[0].id
        shot = try run(shot, .deleteObjects(objectIDs: [id("Pole", in: shot)], keepChildren: false))
        XCTAssertEqual(shot.physics?.joints, [])
        var flag = source.objects[try id("Flag", in: source)]!
        flag.physics?.mass = 0.4
        source = try run(source, .setObjectPhysics(settings: [flag.id: flag.physics]))
        var joints = source.physics!.joints
        joints[0].breakForce = 50
        source = try run(source, .setScenePhysics(world: source.physics!.world, joints: joints))
        let (next, plan) = try add(.resync(link), source, to: shot, take: .upstream)
        XCTAssertEqual(next.objects[try id("Flag", in: next)]?.physics?.mass, 0.4)
        XCTAssertNil(next.objects[try id("Flag", in: next)]?.physics?.fabric.pinTarget)
        XCTAssertEqual(next.physics?.joints, [])
        XCTAssertTrue(plan.notes.contains { $0.contains("‘Hinge’") }, "\(plan.notes)")
        XCTAssertTrue(plan.notes.contains { $0.contains("‘Flag’") }, "\(plan.notes)")
    }

    func testLinksFromBeforePhysicsStillResync() throws {
        var source = try boxes(["Flag"])
        var (shot, _) = try add(.link, source, to: .makeEmpty())
        // Records without physics are what earlier versions wrote.
        XCTAssertFalse(shot.libraryLinks[0].records.contains { $0.fields["physics"] != nil || $0.kind == .properties })
        XCTAssertNil(shot.physics)
        source = try run(source, .setObjectPhysics(settings: [id("Flag", in: source): ObjectPhysics(kind: .cloth)]))
        source = try run(source, .setPhysicsResult(try bake(source, "Flag")))
        shot = try add(.resync(shot.libraryLinks[0].id), source, to: shot).doc
        XCTAssertEqual(shot.objects[try id("Flag", in: shot)]?.physics?.kind, .cloth)
        XCTAssertEqual(shot.meshMotions.values.first, source.meshMotions.values.first)
        // And the library can take it away again.
        source = try run(source, .setPhysicsResult(nil))
        source = try run(source, .setObjectPhysics(settings: [id("Flag", in: source): nil]))
        shot = try add(.resync(shot.libraryLinks[0].id), source, to: shot, take: .upstream).doc
        XCTAssertNil(shot.objects[try id("Flag", in: shot)]?.physics)
        XCTAssertTrue(shot.meshMotions.isEmpty)
        XCTAssertNil(shot.physics?.result)
    }

    func testBrokenPhysicsCannotEnterAShot() throws {
        var source = try library()
        source.objects[try id("Door", in: source)]?.physics?.mass = -1
        XCTAssertThrowsError(try LibraryService.prepare(.append, source: source, path: "/library.macpoly", destination: .makeEmpty())) {
            XCTAssertTrue($0.localizedDescription.contains("‘Door’"))
        }
    }
}
