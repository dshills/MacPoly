import XCTest
@testable import PolyCore
import PolyAutomation

final class AutomationRiggingTests: XCTestCase {
    private var cube: ObjectID { base.objectOrder.first { base.objects[$0]?.kind.meshData != nil }! }
    private let base = DocumentSnapshot.makeDefault()
    private let hip = JointNode(name: "Hip", boneLength: 1), knee = JointNode(name: "Knee", boneLength: 0.5)

    /// A cube with a shape, bound to an armature with a hip and a knee.
    private func rigged() throws -> (scene: DocumentSnapshot, rig: SkeletonResource, shape: ShapeKeyID) {
        let hip = hip, knee = JointNode(id: knee.id, name: "Knee.L", parentJointID: hip.id, restLocalTransform: Transform(translation: [0.2, 1, 0]), boneLength: 0.5)
        var rig = SkeletonResource(name: "Legs", joints: [hip, knee])
        try rig.repairBindMatrices()
        try rig.capturePose(name: "Stand")
        rig.ikConstraints = [IKConstraint(name: "Foot", endEffectorJointID: knee.id, targetWorldPosition: [0, 1, 0])]
        let shape = ShapeKey(name: "Bend")
        let binding = MeshSkinBinding(skeletonID: rig.id)
        let edits: [DocumentCommand] = [.createSkeleton(skeleton: rig), .bindMeshToSkeleton(objectID: cube, binding: binding), .addShapeKey(objectID: cube, shapeKey: shape)]
        let history = TransactionHistory(initialSnapshot: base)
        XCTAssertTrue(history.commit(command: .batch(commands: edits, label: "Rig")).isCommitted)
        return (history.currentSnapshot, rig, shape.id)
    }

    private func run(_ commands: [[String: Any]], on scene: DocumentSnapshot, services: AutomationServices = .init()) throws -> (results: [[String: Any]], scene: DocumentSnapshot) {
        let request = try JSONSerialization.data(withJSONObject: ["version": 1, "commands": commands] as [String: Any])
        let plan = try AutomationRegistry.prepare(request, snapshot: scene, services: services)
        let history = TransactionHistory(initialSnapshot: scene)
        if let command = plan.command {
            XCTAssertTrue(history.commit(command: command).isCommitted)
            XCTAssertEqual(history.undoCount, 1)
        }
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? [String: Any])
        return (try XCTUnwrap(reply["results"] as? [[String: Any]]), history.currentSnapshot)
    }

    func testBlinkingCanBeSwitchedByScripts() throws {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let made = try empty.characterCommand(.init(), name: "Hero", objectID: id, moves: .init(moves: [])).command
        let scene = try DocumentReducer.apply(command: made, to: empty, selection: .init()).get().snapshot
        let (replies, off) = try run([["op": "character.blink", "id": id.uuidString, "enabled": false]], on: scene)
        XCTAssertEqual(replies[0]["enabled"] as? Bool, false)
        XCTAssertFalse(off.hasBlinking)
        let (again, on) = try run([["op": "character.blink", "id": id.uuidString]], on: off)
        XCTAssertEqual(again[0]["enabled"] as? Bool, true)
        XCTAssertEqual(on.objects[id], scene.objects[id])
        // A cube has no shape that closes eyes.
        XCTAssertThrowsError(try run([["op": "character.blink", "id": cube.uuidString]], on: base)) { XCTAssertTrue("\($0)".contains("blink"), "\($0)") }
        XCTAssertThrowsError(try run([["op": "character.blink", "id": UUID().uuidString]], on: scene))
    }

    func testAnArmatureCanBeReadLockedMirroredAndTidied() throws {
        let (scene, rig, shape) = try rigged(), id = rig.id.uuidString, leg = knee.id.uuidString
        let pose = try XCTUnwrap(rig.rigAuthoring?.poses.first?.id.uuidString), foot = rig.ikConstraints[0].id.uuidString
        let read = try run([["op": "rigs.list"], ["op": "rig.get", "skeletonID": id]], on: scene).results
        XCTAssertEqual((read[0]["rigs"] as? [[String: Any]])?.first?["name"] as? String, "Legs")
        XCTAssertEqual((read[1]["bones"] as? [[String: Any]])?.count, 2)
        XCTAssertEqual((read[1]["poses"] as? [[String: Any]])?.first?["id"] as? String, pose)

        let (_, after) = try run([
            ["op": "rig.lockBone", "skeletonID": id, "boneID": leg, "locked": true],
            ["op": "rig.driveShape", "skeletonID": id, "id": cube.uuidString, "shapeKeyID": shape.uuidString, "boneID": leg, "falloffDegrees": 30],
            ["op": "rig.mirrorBone", "skeletonID": id, "boneID": leg],
            ["op": "rig.removePose", "skeletonID": id, "poseID": pose],
            ["op": "rig.removeIK", "skeletonID": id, "ikID": foot]
        ], on: scene)
        let next = try XCTUnwrap(after.skeletons[rig.id]), settings = try XCTUnwrap(next.rigAuthoring)
        XCTAssertEqual(settings.lockedJoints, [knee.id])
        XCTAssertEqual(settings.correctives.map(\.shapeKeyID), [shape])
        XCTAssertEqual(settings.correctives.first?.falloffDegrees, 30)
        XCTAssertEqual(next.joints.map(\.name), ["Hip", "Knee.L", "Knee.R"])
        XCTAssertTrue(settings.poses.isEmpty)
        XCTAssertTrue(next.ikConstraints.isEmpty)

        let (_, freed) = try run([["op": "rig.driveShape", "skeletonID": id, "id": cube.uuidString, "shapeKeyID": shape.uuidString, "enabled": false],
                                  ["op": "rig.lockBone", "skeletonID": id, "boneID": leg, "locked": false]], on: after)
        XCTAssertEqual(freed.skeletons[rig.id]?.rigAuthoring?.correctives, [])
        XCTAssertEqual(freed.skeletons[rig.id]?.rigAuthoring?.lockedJoints, [])
    }

    func testBoneGroupsCanBeMadeColoredHiddenAndRemoved() throws {
        let (scene, rig, _) = try rigged(), id = rig.id.uuidString, leg = knee.id.uuidString
        func groups(_ reply: [String: Any]) throws -> [[String: Any]] { try XCTUnwrap(reply["groups"] as? [[String: Any]]) }
        let (first, added) = try run([["op": "rig.group", "skeletonID": id, "operation": "add", "name": "Mine", "bones": [leg], "groupColor": "teal"]], on: scene)
        let made = try XCTUnwrap(try groups(first[0]).last), group = try XCTUnwrap(made["id"] as? String)
        XCTAssertEqual(made["color"] as? String, "teal")
        XCTAssertEqual(made["bones"] as? [String], [leg])
        XCTAssertEqual(made["visible"] as? Bool, true)

        let (second, hidden) = try run([["op": "rig.group", "skeletonID": id, "groupID": group, "visible": false, "groupColor": "none"], ["op": "rig.get", "skeletonID": id]], on: added)
        XCTAssertEqual(hidden.skeletons[rig.id]?.hiddenBones, [knee.id])
        let read = try XCTUnwrap(try groups(second[1]).last)
        XCTAssertEqual(read["name"] as? String, "Mine", "What is not given stays.")
        XCTAssertEqual(read["color"] as? String, "none")
        XCTAssertEqual(read["bones"] as? [String], [leg])

        let (_, shown) = try run([["op": "rig.group", "skeletonID": id, "operation": "showAll"], ["op": "rig.group", "skeletonID": id, "operation": "colors"]], on: hidden)
        XCTAssertEqual(shown.skeletons[rig.id]?.hiddenBones, [])
        XCTAssertFalse(try XCTUnwrap(shown.skeletons[rig.id]).boneColors.isEmpty)
        let (_, ready) = try run([["op": "rig.group", "skeletonID": id, "operation": "ready"], ["op": "rig.group", "skeletonID": id, "operation": "remove", "groupID": group]], on: hidden)
        XCTAssertFalse(try XCTUnwrap(ready.skeletons[rig.id]?.rigAuthoring).collections.contains { $0.id.uuidString == group })
        XCTAssertFalse(try XCTUnwrap(ready.skeletons[rig.id]?.rigAuthoring).collections.isEmpty)

        for (wrong, word) in [(["operation": "add"], "bones"), (["operation": "add", "bones": [UUID().uuidString]], "bones"), (["groupID": UUID().uuidString], "groupID"),
                              (["groupID": group, "groupColor": "pink"], "groupColor"), (["operation": "paint"], "operation")] as [([String: Any], String)] {
            XCTAssertThrowsError(try run([wrong.merging(["op": "rig.group", "skeletonID": id]) { a, _ in a }], on: hidden)) { XCTAssertTrue("\($0)".contains(word), "\($0)") }
        }
    }

    func testABoneKeepsItsPlaceUnderANewParentAndTheArmatureCanGo() throws {
        let (scene, rig, _) = try rigged(), id = rig.id.uuidString
        let place = try XCTUnwrap(rig.restWorldMatrices()[knee.id])
        let (_, loose) = try run([["op": "rig.parentBone", "skeletonID": id, "boneID": knee.id.uuidString]], on: scene)
        let next = try XCTUnwrap(loose.skeletons[rig.id])
        XCTAssertNil(next.joints[1].parentJointID)
        XCTAssertEqual(try XCTUnwrap(next.restWorldMatrices()[knee.id]).columns.3.y, place.columns.3.y, accuracy: 1e-9)

        let (_, gone) = try run([["op": "rig.remove", "skeletonID": id]], on: scene)
        XCTAssertTrue(gone.skeletons.isEmpty)
        XCTAssertNil(gone.objects[cube]?.kind.meshData?.skinBinding)
        XCTAssertThrowsError(try run([["op": "rig.get", "skeletonID": UUID().uuidString]], on: scene))
        XCTAssertThrowsError(try run([["op": "rig.matchIK", "skeletonID": id, "ikID": rig.ikConstraints[0].id.uuidString]], on: scene), "needs the evaluator")
    }

    func testClothGetsEnoughFacesToFold() throws {
        var physics = ObjectPhysics()
        physics.kind = .cloth
        XCTAssertThrowsError(try run([["op": "physics.refine", "id": cube.uuidString]], on: base), "a shape without physics")
        let history = TransactionHistory(initialSnapshot: base)
        XCTAssertTrue(history.commit(command: .setObjectPhysics(settings: [cube: physics])).isCommitted)
        let (results, after) = try run([["op": "physics.refine", "id": cube.uuidString]], on: history.currentSnapshot)
        let faces = try XCTUnwrap(results[0]["faces"] as? Int), id = try XCTUnwrap(after.objects[cube]?.kind.meshData?.meshID)
        XCTAssertGreaterThanOrEqual(faces, MeshHandle.fewFacesToFold)
        XCTAssertEqual(after.meshes[id]?.faceCount, faces)
    }

    func testUVMapsAndColorLayersCanBeManaged() throws {
        let id = cube.uuidString
        let first = try XCTUnwrap(base.meshes[try XCTUnwrap(base.objects[cube]?.kind.meshData?.meshID)]?.uvLayers.first)
        let (results, after) = try run([["op": "mesh.addLayer", "id": id, "layer": "uv", "name": "Light"],
                                        ["op": "mesh.addLayer", "id": id, "layer": "color", "name": "Tint"], ["op": "mesh.layers", "id": id]], on: base)
        let added = try XCTUnwrap(results[0]["layerID"] as? Int), color = try XCTUnwrap(results[1]["layerID"] as? Int)
        let uv = try XCTUnwrap(results[2]["uv"] as? [[String: Any]])
        XCTAssertEqual(uv.map { $0["name"] as? String }, [first.name, "Light"])
        XCTAssertEqual(uv.map { $0["active"] as? Bool }, [false, true])

        let (final, _) = try run([
            ["op": "mesh.setLayer", "id": id, "layer": "uv", "layerID": added, "name": "Lightmap", "index": 0, "render": true],
            ["op": "mesh.removeLayer", "id": id, "layer": "uv", "layerID": Int(first.id)],
            ["op": "mesh.removeLayer", "id": id, "layer": "color", "layerID": color], ["op": "mesh.layers", "id": id]
        ], on: after)
        XCTAssertEqual((final[3]["uv"] as? [[String: Any]])?.map { $0["name"] as? String }, ["Lightmap"])
        XCTAssertEqual((final[3]["color"] as? [[String: Any]])?.count, 0)
        XCTAssertThrowsError(try run([["op": "mesh.removeLayer", "id": id, "layer": "uv", "layerID": Int(first.id)]], on: base), "the last map stays")
    }
}
