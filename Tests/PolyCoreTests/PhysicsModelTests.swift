@testable import PolyCore
import XCTest
import simd

final class PhysicsModelTests: XCTestCase {
    private func scene(_ count: Int = 2) -> (doc: DocumentSnapshot, ids: [ObjectID]) {
        var doc = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        for i in 0..<count {
            let mesh = MeshHandle.cube()
            doc = try! run(doc, .addObject(object: SceneObject(name: "Box \(i)", collectionID: doc.rootCollectionID,
                                                               kind: .mesh(.init(meshID: mesh.meshID))), mesh: mesh))
            ids.append(doc.objectOrder.last!)
        }
        return (doc, ids)
    }

    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    private func bake(_ doc: DocumentSnapshot, _ id: ObjectID, clip: ClipID = ClipID(), source: ClipID? = nil) throws -> PhysicsBake {
        let mesh = doc.meshes[doc.objects[id]!.kind.meshData!.meshID]!
        let rest = mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
        let motion = try MeshMotion(mesh: mesh, fps: 24, startFrame: 0, frames: [rest, rest.map { $0 + [0, 1, 0] }])
        return PhysicsBake(clip: AnimationClip(id: clip, name: "Physics", fps: 24, startFrame: 0, endFrame: 1), sourceClipID: source,
                           inputs: "a", motions: [id: motion])
    }

    func testSettingsChangeTheHashAndAreValidated() throws {
        let (doc, ids) = scene()
        let next = try run(doc, .setObjectPhysics(settings: [ids[0]: ObjectPhysics(mass: 4)]))
        XCTAssertEqual(next.objects[ids[0]]?.physics?.mass, 4)
        XCTAssertNotEqual(next.semanticHash(), doc.semanticHash())
        XCTAssertEqual(try run(next, .setObjectPhysics(settings: [ids[0]: nil])).semanticHash(), doc.semanticHash())
        for bad in [ObjectPhysics(mass: 0), ObjectPhysics(shape: .mesh), ObjectPhysics(shape: .gameAsset), ObjectPhysics(bounce: 2),
                    ObjectPhysics(mass: .nan), ObjectPhysics(kind: .cloth, fabric: .init(pinTarget: ids[0])),
                    ObjectPhysics(kind: .cloth, fabric: .init(pinTarget: ObjectID()))] {
            XCTAssertThrowsError(try run(doc, .setObjectPhysics(settings: [ids[0]: bad])))
        }
    }

    func testWorldLimitsAreValidated() throws {
        let doc = scene(1).doc
        XCTAssertNoThrow(try run(doc, .setScenePhysics(world: .init(startFrame: -50, endFrame: 9_949), joints: [])))
        for bad in [PhysicsWorld(startFrame: -1, endFrame: .max), PhysicsWorld(startFrame: .min, endFrame: 1), PhysicsWorld(startFrame: 5, endFrame: 5),
                    PhysicsWorld(endFrame: 10_000), PhysicsWorld(gravity: [0, .nan, 0]), PhysicsWorld(substeps: 0), PhysicsWorld(timeScale: 0)] {
            XCTAssertThrowsError(try run(doc, .setScenePhysics(world: bad, joints: [])))
        }
    }

    func testJointsFollowTheirObjects() throws {
        var (doc, ids) = scene()
        let joint = PhysicsJoint(name: "Hinge", kind: .hinge, first: ids[0], second: ids[1], lowerLimit: -1, upperLimit: 1)
        doc = try run(doc, .setScenePhysics(world: .init(), joints: [joint, PhysicsJoint(name: "Nail", kind: .fixed, first: ids[0]),
            PhysicsJoint(name: "Rope", kind: .distance, first: ids[0], second: ids[1], secondPosition: [0, 1, 0])]))
        let copied = try run(doc, .duplicateObjects(objectIDs: ids, linked: false, offset: .zero))
        XCTAssertEqual(copied.physics?.joints.count, 6)
        XCTAssertFalse(ids.contains(copied.physics!.joints[3].first))
        // Copying one end of a joint leaves the joint alone.
        XCTAssertEqual(try run(doc, .duplicateObjects(objectIDs: [ids[1]], linked: false, offset: .zero)).physics?.joints.count, 3)
        XCTAssertEqual(try run(doc, .deleteObjects(objectIDs: [ids[1]], keepChildren: false)).physics?.joints.map(\.name), ["Nail"])
        for bad in [PhysicsJoint(name: "A", kind: .ball, first: ids[0], second: ids[0]), PhysicsJoint(name: "", kind: .ball, first: ids[0]),
                    PhysicsJoint(name: "A", kind: .hinge, first: ids[0], lowerLimit: 1, upperLimit: 0),
                    PhysicsJoint(name: "A", kind: .hinge, first: ids[0], secondPosition: .zero),
                    PhysicsJoint(name: "A", kind: .ball, first: ObjectID())] {
            XCTAssertThrowsError(try run(doc, .setScenePhysics(world: .init(), joints: [bad])))
        }
    }

    func testResultReplacesOnlyItsOwnClip() throws {
        var (doc, ids) = scene()
        let source = AnimationClip(name: "Source")
        doc = try run(doc, .createClip(clip: source))
        let first = try bake(doc, ids[0], source: source.id)
        doc = try run(doc, .setPhysicsResult(first))
        XCTAssertEqual(doc.renderSettings.activeClipID, first.clip.id)
        XCTAssertNotNil(doc.meshMotion(for: ids[0], clipID: first.clip.id))
        XCTAssertNil(doc.meshMotion(for: ids[0], clipID: source.id))
        doc = try run(doc, .setPhysicsResult(try bake(doc, ids[1], source: source.id)))
        XCTAssertEqual(doc.clips.count, 2)
        XCTAssertEqual(Array(doc.meshMotions.keys), [ids[1]])
        XCTAssertThrowsError(try run(doc, .setPhysicsResult(try bake(doc, ids[1], clip: source.id))))
        let cleared = try run(doc, .setPhysicsResult(nil))
        XCTAssertEqual(Array(cleared.clips.keys), [source.id])
        XCTAssertEqual(cleared.renderSettings.activeClipID, source.id)
        XCTAssertTrue(cleared.meshMotions.isEmpty)
        // Deleting the clip by hand takes the motion with it.
        let deleted = try run(doc, .deleteClip(clipID: doc.physics!.result!.clipID))
        XCTAssertNil(deleted.physics?.result)
        XCTAssertTrue(deleted.meshMotions.isEmpty)
    }

    func testMotionKeepsPositionsAndRejectsAnotherMesh() throws {
        let mesh = MeshHandle.cube(), other = MeshHandle.plane()
        let rest = mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
        let moved = rest.enumerated().map { $1 * 1.7 + [Double($0) * 0.01, 3, -2] }
        let motion = try MeshMotion(mesh: mesh, fps: 24, startFrame: 10, frames: [rest, moved])
        for (frame, wanted) in [(0.0, rest), (10, rest), (11, moved), (99, moved), (10.5, zip(rest, moved).map { ($0 + $1) / 2 })] {
            for (a, b) in zip(motion.positions(at: frame), wanted) { XCTAssertLessThan(simd_distance(a, b), 1e-4) }
        }
        XCTAssertTrue(motion.matches(mesh))
        XCTAssertFalse(motion.matches(other))
        XCTAssertThrowsError(try MeshMotion(mesh: other, fps: 24, startFrame: 0, frames: [rest]))
        XCTAssertThrowsError(try MeshMotion(fps: 24, startFrame: 0, vertexCount: 8, topology: motion.topology, lower: motion.lower,
                                            upper: motion.upper, samples: motion.samples.dropLast()))
        let copy = try MeshMotion(fps: 24, startFrame: 10, vertexCount: motion.vertexCount, topology: motion.topology,
                                  lower: motion.lower, upper: motion.upper, samples: motion.samples)
        XCTAssertEqual(copy, motion)
    }
}
