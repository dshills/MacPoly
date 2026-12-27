import XCTest
@testable import PolyCore
import PolyAutomation

final class ExactWeightTests: XCTestCase {
    private func run(_ commands: [[String: Any]], on scene: DocumentSnapshot) throws -> (scene: DocumentSnapshot, results: [[String: Any]]) {
        let data = try JSONSerialization.data(withJSONObject: ["version": 1, "commands": commands]), plan = try AutomationRegistry.prepare(data, snapshot: scene)
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? [String: Any])
        return (try plan.command.map { try DocumentReducer.apply(command: $0, to: scene, selection: .init()).get().snapshot } ?? scene, try XCTUnwrap(reply["results"] as? [[String: Any]]))
    }

    private func arm() -> (scene: DocumentSnapshot, arm: ObjectID, rig: SkeletonResource) {
        var scene = DocumentSnapshot.makeEmpty()
        let rig = SkeletonResource.makeTwoBoneRig(), mesh = MeshHandle.cube(size: [0.4, 2, 0.4])
        scene.skeletons[rig.id] = rig
        scene.meshes[mesh.meshID] = mesh
        let object = SceneObject(name: "Arm", collectionID: scene.rootCollectionID, transform: .identity, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil])))
        scene.objects[object.id] = object
        scene.objectOrder = [object.id]
        scene.collections[scene.rootCollectionID]?.objectIDs = [object.id]
        return (scene, object.id, rig)
    }

    private func words(_ values: [UInt32]) -> String { values.map(\.littleEndian).withUnsafeBytes { Data($0) }.base64EncodedString() }
    private func shares(_ values: [Float]) -> String { words(values.map(\.bitPattern)) }

    func testAScriptReadsChangesAndSetsWeights() throws {
        let (plain, id, rig) = arm(), bones = rig.joints.prefix(2).map(\.id.uuidString), count = 8
        let base: [String: Any] = ["op": "rig.setWeights", "id": id.uuidString, "skeletonID": rig.id.uuidString, "bones": bones]
        // Shares that do not add up to one are brought there.
        let bound = try run([base.merging(["joints": words((0..<count).flatMap { _ in [0, 1, 0, 0] }), "weights": shares((0..<count).flatMap { _ in [3, 1, 0, 0] })]) { $1 }], on: plain)
        XCTAssertEqual(bound.results[0]["changed"] as? Int, count)
        let binding = try XCTUnwrap(bound.scene.objects[id]?.kind.meshData?.skinBinding)
        XCTAssertEqual(binding.vertexWeights.count, count)
        XCTAssertTrue(binding.vertexWeights.values.allSatisfy { $0.weights == [0.75, 0.25, 0, 0] && $0.jointIndices == [0, 1, 0, 0] })
        // One point gets others, and the rest keep theirs.
        let one = try run([base.merging(["joints": words([1, 0, 0, 0]), "weights": shares([1, 0, 0, 0]), "indices": words([2])]) { $1 }], on: bound.scene)
        XCTAssertEqual(one.results[0]["changed"] as? Int, 1)
        let read = try run([["op": "rig.getWeights", "id": id.uuidString]], on: one.scene).results[0]
        XCTAssertEqual(read["bones"] as? [String], rig.joints.map(\.id.uuidString))
        let values = try XCTUnwrap((read["weights"] as? String).flatMap { Data(base64Encoded: $0) }), joints = try XCTUnwrap((read["joints"] as? String).flatMap { Data(base64Encoded: $0) })
        XCTAssertEqual(values.count, count * 16)
        XCTAssertEqual(Array(joints[32..<48]), [1, 0, 0, 0] + Array(repeating: 0, count: 12))
        // What was read goes back as it was.
        let back = try run([["op": "rig.setWeights", "id": id.uuidString, "skeletonID": rig.id.uuidString, "bones": read["bones"]!, "joints": read["joints"]!, "weights": read["weights"]!]], on: one.scene)
        XCTAssertEqual(back.results[0]["changed"] as? Int, 0)
        XCTAssertEqual(back.scene.objects[id]?.kind.meshData?.skinBinding, one.scene.objects[id]?.kind.meshData?.skinBinding)

        let good: [String: Any] = ["joints": words([0, 0, 0, 0]), "weights": shares([1, 0, 0, 0]), "indices": words([0])]
        XCTAssertThrowsError(try run([base.merging(good) { $1 }], on: plain), "an unbound mesh needs all points")
        for wrong: [String: Any] in [["indices": words([8])], ["weights": shares([0, 0, 0, 0])], ["weights": shares([-1, 2, 0, 0])], ["weights": shares([.nan, 0, 0, 0])], ["joints": words([2, 0, 0, 0])],
                                     ["bones": [UUID().uuidString]], ["weights": shares([1])], ["indices": words([0, 1])]] {
            XCTAssertThrowsError(try run([base.merging(good) { $1 }.merging(wrong) { $1 }], on: bound.scene), "\(wrong)")
        }
        XCTAssertThrowsError(try run([["op": "rig.getWeights", "id": id.uuidString]], on: plain))
        // The first of the four places can be empty.
        let second = try run([base.merging(good) { $1 }.merging(["joints": words([0, 1, 0, 0]), "weights": shares([0, 1, 0, 0])]) { $1 }], on: bound.scene).scene.objects[id]?.kind.meshData?.skinBinding
        let point = try XCTUnwrap(bound.scene.meshes.values.first?.vertices.first?.id)
        XCTAssertEqual(second?.weight(forVertexID: point, jointIndex: 1), 1)
        XCTAssertEqual(second?.weight(forVertexID: point, jointIndex: 0), 0)
    }

    /// Bones five to eight have fields of their own, so scripts that know four numbers for each point keep working.
    func testAScriptReadsAndSetsEightBones() throws {
        var (scene, id, rig) = arm()
        for i in 0..<6 { rig.joints.append(JointNode(name: "Face \(i)", parentJointID: rig.joints[0].id, restLocalTransform: Transform(translation: [0, 0.1 * Double(i + 1), 0]), boneLength: 0.1)) }
        rig.recomputeInverseBindMatrices()
        scene.skeletons[rig.id] = rig
        let bones = rig.joints.map(\.id.uuidString), count = 8
        func every(_ values: [UInt32]) -> [UInt32] { (0..<count).flatMap { _ in values } }
        let base: [String: Any] = ["op": "rig.setWeights", "id": id.uuidString, "skeletonID": rig.id.uuidString, "bones": bones,
                                   "joints": words(every([0, 1, 2, 3])), "weights": shares(every([1, 2, 3, 4]).map { Float($0) })]
        let more: [String: Any] = ["moreJoints": words(every([4, 5, 6, 0])), "moreWeights": shares(every([5, 6, 7, 0]).map { Float($0) })]
        let bound = try run([base.merging(more) { $1 }], on: scene), binding = try XCTUnwrap(bound.scene.objects[id]?.kind.meshData?.skinBinding)
        XCTAssertEqual(binding.pointsWithMoreBones, count)
        for point in binding.vertexWeights.values {
            XCTAssertEqual(point.shares.map(\.bone), [6, 5, 4, 3, 2, 1, 0], "The strongest come first, whichever field they came in.")
            XCTAssertEqual(point.total(of: 6), 7 / 28, accuracy: 1e-6)
        }
        // What was read goes back as it was.
        let read = try run([["op": "rig.getWeights", "id": id.uuidString]], on: bound.scene).results[0]
        var again: [String: Any] = ["op": "rig.setWeights", "id": id.uuidString, "skeletonID": rig.id.uuidString]
        for field in ["bones", "joints", "weights", "moreJoints", "moreWeights"] { again[field] = try XCTUnwrap(read[field], field) }
        let back = try run([again], on: bound.scene)
        XCTAssertEqual(back.results[0]["changed"] as? Int, 0)
        // Without the second half a point follows four again, and the reply has no second half either.
        let four = try run([base, ["op": "rig.getWeights", "id": id.uuidString]], on: bound.scene)
        XCTAssertEqual(four.scene.objects[id]?.kind.meshData?.skinBinding?.usesMoreBones, false)
        XCTAssertNil(four.results[1]["moreJoints"])
        for wrong: [String: Any] in [["moreJoints": more["moreJoints"]!], ["moreWeights": more["moreWeights"]!], ["moreJoints": words([4, 5, 6, 0]), "moreWeights": shares([1, 1, 1, 0])],
                                     ["moreJoints": words(every([9, 0, 0, 0])), "moreWeights": shares(every([1, 0, 0, 0]).map { Float($0) })]] {
            XCTAssertThrowsError(try run([base.merging(wrong) { $1 }], on: scene), "\(wrong.keys)")
        }
    }

    func testLockedBonesKeepTheirShare() throws {
        var (scene, id, rig) = arm()
        let all = [VertexSkinInfluence](repeating: .init(jointIndices: [0, 1, 0, 0], weights: [0.5, 0.5, 0, 0]), count: 8)
        scene = try DocumentReducer.apply(command: scene.exactWeightsCommand(all, on: id, rig: rig.id).command, to: scene, selection: .init()).get().snapshot
        var authoring = rig.rigAuthoring ?? RigAuthoring()
        authoring.lockedJoints = [rig.joints[0].id]
        scene.skeletons[rig.id]?.rigAuthoring = authoring
        XCTAssertThrowsError(try scene.exactWeightsCommand([.init(jointIndices: [1, 0, 0, 0], weights: [1, 0, 0, 0])], points: [0], on: id, rig: rig.id))
        XCTAssertEqual(try scene.exactWeightsCommand([.init(jointIndices: [0, 2, 0, 0], weights: [0.5, 0.5, 0, 0])], points: [0], on: id, rig: rig.id).changed, 1)
    }
}
